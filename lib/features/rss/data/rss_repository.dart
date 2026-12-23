import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';

import '../../../core/storage/app_database.dart';
import 'rss_models.dart';

/// Persists RSS sources, subject bindings, and matched items in [AppDatabase].
class RssRepository {
  RssRepository(this._db);

  final AppDatabase _db;

  Future<List<RssSource>> listSources() async {
    return _db.read((db) async {
      final rows = await db.query('rss_sources', orderBy: 'position ASC, id ASC');
      return [for (final r in rows) RssSource.fromRow(r)];
    });
  }

  Future<RssSource> upsertSource(RssSource source) async {
    return _db.write((db) async {
      if (source.id == 0) {
        final existing = await db.query(
          'rss_sources',
          columns: const ['id'],
          where: 'url = ?',
          whereArgs: [source.url],
          limit: 1,
        );
        if (existing.isNotEmpty) {
          final existingId = (existing.first['id'] as num).toInt();
          await db.update(
            'rss_sources',
            {
              'name': source.name,
              'enabled': source.enabled ? 1 : 0,
              'position': source.position,
            },
            where: 'id = ?',
            whereArgs: [existingId],
          );
          final updated = await db.query(
            'rss_sources',
            where: 'id = ?',
            whereArgs: [existingId],
            limit: 1,
          );
          return RssSource.fromRow(updated.first);
        }
        final id = await db.insert('rss_sources', source.toRow());
        return source.copyWith(id: id);
      }
      await db.update(
        'rss_sources',
        source.toRow()..remove('id'),
        where: 'id = ?',
        whereArgs: [source.id],
      );
      return source;
    });
  }

  /// Updates fetch timestamp/error and writes new HTTP validators only if they
  /// were not cleared by a concurrent binding edit while fetching.
  Future<void> recordFetchSuccess({
    required int sourceId,
    required String expectedEtag,
    required String expectedLastModified,
    required String newEtag,
    required String newLastModified,
    required DateTime fetchedAt,
  }) async {
    await _db.write((db) async {
      final rows = await db.query(
        'rss_sources',
        columns: const ['etag', 'last_modified'],
        where: 'id = ?',
        whereArgs: [sourceId],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final currentEtag = rows.first['etag']?.toString() ?? '';
      final currentLastMod = rows.first['last_modified']?.toString() ?? '';
      final validatorsUnchanged =
          currentEtag == expectedEtag && currentLastMod == expectedLastModified;
      await db.update(
        'rss_sources',
        {
          'last_fetch_at': fetchedAt.millisecondsSinceEpoch,
          'last_error': '',
          if (validatorsUnchanged) 'etag': newEtag,
          if (validatorsUnchanged) 'last_modified': newLastModified,
        },
        where: 'id = ?',
        whereArgs: [sourceId],
      );
    });
  }

  Future<void> deleteSource(int sourceId) async {
    await _db.write((db) async {
      await db.delete('rss_sources', where: 'id = ?', whereArgs: [sourceId]);
    });
  }

  Future<List<RssBinding>> listBindings({int? sourceId, int? subjectId}) async {
    return _db.read((db) async {
      final where = <String>[];
      final args = <Object?>[];
      if (sourceId != null) {
        where.add('source_id = ?');
        args.add(sourceId);
      }
      if (subjectId != null) {
        where.add('subject_id = ?');
        args.add(subjectId);
      }
      final rows = await db.query(
        'rss_bindings',
        where: where.isEmpty ? null : where.join(' AND '),
        whereArgs: args.isEmpty ? null : args,
        orderBy: 'position ASC, id ASC',
      );
      return [for (final r in rows) RssBinding.fromRow(r)];
    });
  }

  Future<RssBinding> upsertBinding(RssBinding binding) async {
    return _db.write((db) async {
      return db.transaction((txn) async {
        final RssBinding saved;
        if (binding.id == 0) {
          final existing = await txn.query(
            'rss_bindings',
            columns: const ['id'],
            where: 'source_id = ? AND subject_id = ?',
            whereArgs: [binding.sourceId, binding.subjectId],
            limit: 1,
          );
          if (existing.isNotEmpty) {
            final existingId = (existing.first['id'] as num).toInt();
            await txn.update(
              'rss_bindings',
              binding.toRow()
                ..remove('id')
                ..remove('created_at'),
              where: 'id = ?',
              whereArgs: [existingId],
            );
            saved = binding.copyWith(id: existingId);
          } else {
            final id = await txn.insert('rss_bindings', binding.toRow());
            saved = binding.copyWith(id: id);
          }
        } else {
          await txn.update(
            'rss_bindings',
            binding.toRow()..remove('id'),
            where: 'id = ?',
            whereArgs: [binding.id],
          );
          saved = binding;
        }
        // Reset ETag/Last-Modified so the next refresh evaluates updated rules.
        await txn.update(
          'rss_sources',
          {'etag': '', 'last_modified': ''},
          where: 'id = ?',
          whereArgs: [binding.sourceId],
        );
        return saved;
      });
    });
  }

  Future<void> deleteBinding(int bindingId) async {
    await _db.write((db) async {
      await db.delete('rss_bindings', where: 'id = ?', whereArgs: [bindingId]);
    });
  }

  Future<int> saveMatchedItems({
    required int sourceId,
    required RssBinding binding,
    required List<RssFeedEntry> entries,
  }) async {
    if (entries.isEmpty) return 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    var insertedCount = 0;
    await _db.write((db) async {
      await db.transaction((txn) async {
        for (final entry in entries) {
          if (!binding.matchesTitle(entry.title)) continue;
          final id = await txn.insert(
            'rss_items',
            {
              'source_id': sourceId,
              'binding_id': binding.id,
              'subject_id': binding.subjectId,
              'guid': entry.guid,
              'title': entry.title,
              'link': entry.link,
              'magnet': entry.magnet,
              'published_at': entry.publishedAt?.millisecondsSinceEpoch ?? now,
              'is_read': 0,
              'fetched_at': now,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
          if (id > 0) insertedCount++;
        }
      });
    });
    return insertedCount;
  }

  Future<List<RssItem>> listItems({int? subjectId, int limit = 120}) async {
    return _db.read((db) async {
      final rows = await db.query(
        'rss_items',
        where: subjectId == null ? null : 'subject_id = ?',
        whereArgs: subjectId == null ? null : [subjectId],
        orderBy: 'is_read ASC, published_at DESC, id DESC',
        limit: limit,
      );
      return [for (final r in rows) RssItem.fromRow(r)];
    });
  }

  Future<Map<int, int>> unreadCountBySubject() async {
    return _db.read((db) async {
      final rows = await db.rawQuery(
        'SELECT subject_id, COUNT(*) AS c FROM rss_items WHERE is_read = 0 GROUP BY subject_id',
      );
      return {
        for (final r in rows)
          (r['subject_id'] as num).toInt(): (r['c'] as num).toInt(),
      };
    });
  }

  Future<void> markRead(int itemId) async {
    await _db.write((db) async {
      await db.update(
        'rss_items',
        {'is_read': 1},
        where: 'id = ?',
        whereArgs: [itemId],
      );
    });
  }

  Future<void> markAllRead({int? subjectId}) async {
    await _db.write((db) async {
      await db.update(
        'rss_items',
        {'is_read': 1},
        where: subjectId == null ? null : 'subject_id = ?',
        whereArgs: subjectId == null ? null : [subjectId],
      );
    });
  }
}

final rssRepositoryProvider = Provider<RssRepository>((ref) {
  return RssRepository(ref.watch(appDatabaseProvider));
});
