import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'app_database.dart';

class LegacyMigrationReport {
  const LegacyMigrationReport({
    this.alreadyCompleted = false,
    this.scheduleItemsImported = 0,
    this.rssSourcesImported = 0,
    this.rssBindingsImported = 0,
    this.peopleImported = 0,
    this.draftsImported = 0,
  });

  final bool alreadyCompleted;
  final int scheduleItemsImported;
  final int rssSourcesImported;
  final int rssBindingsImported;
  final int peopleImported;
  final int draftsImported;

  int get totalImported =>
      scheduleItemsImported +
      rssSourcesImported +
      rssBindingsImported +
      peopleImported +
      draftsImported;
}

/// One-time, read-only, non-destructive migrator that detects MuBangumi v2.x
/// split SQLite databases (`mubangumi_schedule.sqlite`, `mubangumi_rss.sqlite`,
/// `mubangumi_user_preferences.sqlite`, `mubangumi_community_drafts.sqlite`,
/// `mubangumi_browsing.sqlite`) in the same app data folder and imports their
/// data cleanly into the unified `mubangumi_v3.sqlite`.
class LegacyV2Migrator {
  static const _kDoneKey = 'legacy_v2_migration_done_v1';

  static Future<LegacyMigrationReport> runIfNeeded(
    AppDatabase targetDb, {
    Directory? legacyDir,
  }) async {
    final done = await targetDb.getKv(_kDoneKey);
    if (done == '1') {
      return const LegacyMigrationReport(alreadyCompleted: true);
    }

    final dirPath = legacyDir?.path ?? await appSqliteFactory.getDatabasesPath();
    final dir = Directory(dirPath);
    if (!await dir.exists()) {
      await targetDb.setKv(_kDoneKey, '1');
      return const LegacyMigrationReport();
    }

    final schedRes = await _migrateSchedules(targetDb, dir);
    final rssRes = await _migrateRss(targetDb, dir);
    final peopleRes = await _migrateUserPreferences(targetDb, dir);
    final draftsRes = await _migrateCommunityDrafts(targetDb, dir);
    final browsingOk = await _migrateBrowsing(targetDb, dir);

    final allSucceeded = schedRes.ok &&
        rssRes.ok &&
        peopleRes.ok &&
        draftsRes.ok &&
        browsingOk;
    if (allSucceeded) {
      await targetDb.setKv(_kDoneKey, '1');
    }
    return LegacyMigrationReport(
      scheduleItemsImported: schedRes.count,
      rssSourcesImported: rssRes.sources,
      rssBindingsImported: rssRes.bindings,
      peopleImported: peopleRes.count,
      draftsImported: draftsRes.count,
    );
  }

  static bool _isMissingTableError(Object error) {
    final msg = error.toString().toLowerCase();
    return msg.contains('no such table');
  }

  static Future<({Database? db, bool exists})> _openLegacyReadOnly(
    Directory dir,
    String name,
  ) async {
    final file = File(p.join(dir.path, name));
    if (!await file.exists()) return (db: null, exists: false);
    try {
      final db = await appSqliteFactory.openDatabase(
        file.path,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      return (db: db, exists: true);
    } catch (_) {
      return (db: null, exists: true);
    }
  }

  static Future<({int count, bool ok})> _migrateSchedules(
    AppDatabase targetDb,
    Directory dir,
  ) async {
    final opened = await _openLegacyReadOnly(dir, 'mubangumi_schedule.sqlite');
    if (!opened.exists) return (count: 0, ok: true);
    final legacy = opened.db;
    if (legacy == null) return (count: 0, ok: false);
    var imported = 0;
    var ok = true;
    try {
      final rows = await legacy.query('season_schedule');
      await targetDb.write((db) async {
        await db.transaction((txn) async {
          for (final row in rows) {
            final seasonKey = row['season_key']?.toString() ?? '';
            final rawPayload = row['payload']?.toString() ?? '';
            if (seasonKey.isEmpty || rawPayload.isEmpty) continue;
            try {
              final decoded = jsonDecode(rawPayload);
              if (decoded is! Map || decoded['items'] is! List) continue;
              final now = (row['updated_at'] as num?)?.toInt() ??
                  DateTime.now().millisecondsSinceEpoch;
              for (final item in decoded['items'] as List) {
                if (item is! Map) continue;
                final subjectId = (item['subjectId'] as num?)?.toInt() ?? 0;
                if (subjectId <= 0) continue;
                final inserted = await txn.insert(
                  'schedule_items',
                  {
                    'season_key': seasonKey,
                    'subject_id': subjectId,
                    'type': (item['type'] as num?)?.toInt() ?? 2,
                    'name': item['name']?.toString() ?? '',
                    'name_cn': item['nameCn']?.toString() ?? '',
                    'image_url': item['imageUrl']?.toString() ?? '',
                    'weekday': (item['weekday'] as num?)?.toInt(),
                    'sort_order': (item['sortOrder'] as num?)?.toInt() ?? 0,
                    'note': item['note']?.toString() ?? '',
                    'episode_count': (item['episodeCount'] as num?)?.toInt() ?? 0,
                    'reminder_enabled': item['reminderEnabled'] == true ? 1 : 0,
                    'reminder_hour':
                        (item['reminderHour'] as num?)?.toInt() ?? 21,
                    'reminder_minute':
                        (item['reminderMinute'] as num?)?.toInt() ?? 0,
                    'updated_at': now,
                  },
                  conflictAlgorithm: ConflictAlgorithm.ignore,
                );
                if (inserted > 0) imported++;
              }
            } catch (_) {
              // Skip malformed season entry without aborting other seasons.
            }
          }
        });
      });
    } catch (e) {
      if (!_isMissingTableError(e)) ok = false;
    } finally {
      await legacy.close();
    }
    return (count: imported, ok: ok);
  }

  static Future<({int sources, int bindings, bool ok})> _migrateRss(
    AppDatabase targetDb,
    Directory dir,
  ) async {
    final opened = await _openLegacyReadOnly(dir, 'mubangumi_rss.sqlite');
    if (!opened.exists) return (sources: 0, bindings: 0, ok: true);
    final legacy = opened.db;
    if (legacy == null) return (sources: 0, bindings: 0, ok: false);
    var sourcesImported = 0;
    var bindingsImported = 0;
    var ok = true;
    try {
      List<Map<String, Object?>> oldSources = const [];
      try {
        oldSources = await legacy.query('rss_sources', orderBy: 'id ASC');
      } catch (e) {
        if (!_isMissingTableError(e)) ok = false;
      }

      List<Map<String, Object?>> oldBindings = const [];
      try {
        oldBindings = await legacy.query('rss_bindings', orderBy: 'id ASC');
      } catch (e) {
        if (!_isMissingTableError(e)) ok = false;
      }

      if (oldSources.isNotEmpty || oldBindings.isNotEmpty) {
        final idMap = <int, int>{};
        await targetDb.write((db) async {
          await db.transaction((txn) async {
            var pos = 0;
            for (final src in oldSources) {
              final oldId = (src['id'] as num?)?.toInt() ?? 0;
              final url = src['url']?.toString().trim() ?? '';
              final name = src['name']?.toString().trim() ?? '';
              if (url.isEmpty || name.isEmpty) continue;
              final existing = await txn.query(
                'rss_sources',
                columns: const ['id'],
                where: 'url = ?',
                whereArgs: [url],
                limit: 1,
              );
              int newId;
              if (existing.isNotEmpty) {
                newId = (existing.first['id'] as num).toInt();
              } else {
                newId = await txn.insert('rss_sources', {
                  'url': url,
                  'name': name,
                  'enabled': (src['enabled'] as num?)?.toInt() ?? 1,
                  'etag': src['etag']?.toString() ?? '',
                  'last_modified': src['last_modified']?.toString() ?? '',
                  'last_fetch_at': (src['last_fetch_at'] as num?)?.toInt(),
                  'last_error': src['last_error']?.toString() ?? '',
                  'created_at': (src['created_at'] as num?)?.toInt() ??
                      DateTime.now().millisecondsSinceEpoch,
                  'position': pos++,
                });
                sourcesImported++;
              }
              if (oldId > 0) idMap[oldId] = newId;
            }

            var bPos = 0;
            for (final b in oldBindings) {
              final mappedSourceId =
                  idMap[(b['source_id'] as num?)?.toInt() ?? 0];
              final subjectId = (b['subject_id'] as num?)?.toInt() ?? 0;
              if (mappedSourceId == null || subjectId <= 0) continue;
              final inserted = await txn.insert(
                'rss_bindings',
                {
                  'source_id': mappedSourceId,
                  'subject_id': subjectId,
                  'subject_name': b['subject_name']?.toString() ?? '',
                  'season_key': b['season_key']?.toString() ?? '',
                  'match_keywords': b['match_keywords']?.toString() ?? '',
                  'exclude_keywords': b['exclude_keywords']?.toString() ?? '',
                  'enabled': (b['enabled'] as num?)?.toInt() ?? 1,
                  'created_at': (b['created_at'] as num?)?.toInt() ??
                      DateTime.now().millisecondsSinceEpoch,
                  'position': bPos++,
                },
                conflictAlgorithm: ConflictAlgorithm.ignore,
              );
              if (inserted > 0) bindingsImported++;
            }
          });
        });
      }
    } catch (_) {
      ok = false;
    } finally {
      await legacy.close();
    }
    return (sources: sourcesImported, bindings: bindingsImported, ok: ok);
  }

  static Future<({int count, bool ok})> _migrateUserPreferences(
    AppDatabase targetDb,
    Directory dir,
  ) async {
    final opened =
        await _openLegacyReadOnly(dir, 'mubangumi_user_preferences.sqlite');
    if (!opened.exists) return (count: 0, ok: true);
    final legacy = opened.db;
    if (legacy == null) return (count: 0, ok: false);
    var imported = 0;
    var ok = true;
    try {
      final rows = await legacy.query('user_preference');
      await targetDb.write((db) async {
        await db.transaction((txn) async {
          for (final row in rows) {
            final username =
                row['username']?.toString().trim().toLowerCase() ?? '';
            if (username.isEmpty) continue;
            final inserted = await txn.insert(
              'user_people',
              {
                'username': username,
                'note': row['note']?.toString() ?? '',
                'blocked': (row['blocked'] as num?)?.toInt() == 1 ? 1 : 0,
                'updated_at': (row['updated_at'] as num?)?.toInt() ??
                    DateTime.now().millisecondsSinceEpoch,
              },
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
            if (inserted > 0) imported++;
          }
        });
      });
    } catch (e) {
      if (!_isMissingTableError(e)) ok = false;
    } finally {
      await legacy.close();
    }
    return (count: imported, ok: ok);
  }

  static Future<({int count, bool ok})> _migrateCommunityDrafts(
    AppDatabase targetDb,
    Directory dir,
  ) async {
    final opened =
        await _openLegacyReadOnly(dir, 'mubangumi_community_drafts.sqlite');
    if (!opened.exists) return (count: 0, ok: true);
    final legacy = opened.db;
    if (legacy == null) return (count: 0, ok: false);
    var imported = 0;
    var ok = true;
    try {
      final rows = await legacy.query('draft');
      await targetDb.write((db) async {
        await db.transaction((txn) async {
          for (final row in rows) {
            if ((row['deleted'] as num?)?.toInt() == 1) continue;
            final key = row['draft_key']?.toString() ?? '';
            final title = row['title']?.toString() ?? '';
            final content = row['content']?.toString() ?? '';
            if (key.isEmpty || (title.isEmpty && content.isEmpty)) continue;
            var account = '';
            try {
              final parsed = jsonDecode(key);
              if (parsed is List && parsed.isNotEmpty) {
                account = parsed.first.toString().toLowerCase();
              }
            } catch (_) {}
            final inserted = await txn.insert(
              'drafts',
              {
                'draft_key': key,
                'account_key': account,
                'kind': 'community',
                'title': title,
                'body': content,
                'meta_json': '{}',
                'revision': (row['revision'] as num?)?.toInt() ?? 1,
                'updated_at': (row['updated_at'] as num?)?.toInt() ??
                    DateTime.now().millisecondsSinceEpoch,
              },
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
            if (inserted > 0) imported++;
          }
        });
      });
    } catch (e) {
      if (!_isMissingTableError(e)) ok = false;
    } finally {
      await legacy.close();
    }
    return (count: imported, ok: ok);
  }

  static Future<bool> _migrateBrowsing(
    AppDatabase targetDb,
    Directory dir,
  ) async {
    final opened = await _openLegacyReadOnly(dir, 'mubangumi_browsing.sqlite');
    if (!opened.exists) return true;
    final legacy = opened.db;
    if (legacy == null) return false;
    var ok = true;
    try {
      final searches = await legacy.query(
        'recent_search',
        orderBy: 'id DESC',
        limit: 12,
      );
      if (searches.isNotEmpty) {
        final history = [
          for (final s in searches)
            if ((s['keyword']?.toString().trim() ?? '').isNotEmpty)
              s['keyword'].toString().trim(),
        ];
        if (history.isNotEmpty) {
          final existing = await targetDb.getKv('recent_search_v1');
          if (existing == null || existing.isEmpty) {
            await targetDb.setKv('recent_search_v1', jsonEncode(history));
          }
        }
      }
    } catch (e) {
      if (!_isMissingTableError(e)) ok = false;
    } finally {
      await legacy.close();
    }
    return ok;
  }
}
