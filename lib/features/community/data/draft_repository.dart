import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';

import '../../../core/storage/app_database.dart';

class DraftRecord {
  const DraftRecord({
    required this.draftKey,
    required this.accountKey,
    required this.kind,
    this.title = '',
    this.body = '',
    this.meta = const {},
    this.revision = 0,
    required this.updatedAt,
  });

  final String draftKey;
  final String accountKey;
  final String kind;
  final String title;
  final String body;
  final Map<String, dynamic> meta;
  final int revision;
  final int updatedAt;

  bool get isEmpty => title.trim().isEmpty && body.trim().isEmpty;

  factory DraftRecord.fromRow(Map<String, Object?> row) {
    Map<String, dynamic> parsedMeta = const {};
    try {
      final raw = jsonDecode(row['meta_json']?.toString() ?? '{}');
      if (raw is Map<String, dynamic>) parsedMeta = raw;
    } catch (_) {}
    return DraftRecord(
      draftKey: row['draft_key']?.toString() ?? '',
      accountKey: row['account_key']?.toString() ?? '',
      kind: row['kind']?.toString() ?? 'community',
      title: row['title']?.toString() ?? '',
      body: row['body']?.toString() ?? '',
      meta: parsedMeta,
      revision: (row['revision'] as num?)?.toInt() ?? 1,
      updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Unified persistent draft repository for community topics, replies, timeline,
/// and private message composers.
class DraftRepository {
  DraftRepository(this._db);

  final AppDatabase _db;

  static String communityKey(String accountKey, List<Object> target) =>
      jsonEncode([accountKey.trim().toLowerCase(), ...target]);

  static String pmReplyKey(String accountKey, String peerKey) =>
      'pm_reply:${accountKey.trim().toLowerCase()}:${peerKey.trim().toLowerCase()}';

  Future<DraftRecord?> load(String draftKey) async {
    if (draftKey.isEmpty) return null;
    return _db.read((db) async {
      final rows = await db.query(
        'drafts',
        where: 'draft_key = ?',
        whereArgs: [draftKey],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return DraftRecord.fromRow(rows.first);
    });
  }

  Future<int> save({
    required String draftKey,
    required String accountKey,
    required String kind,
    String title = '',
    String body = '',
    Map<String, dynamic> meta = const {},
  }) async {
    if (draftKey.isEmpty) return 0;
    if (title.trim().isEmpty && body.trim().isEmpty) {
      await delete(draftKey);
      return 0;
    }
    return _db.write((db) async {
      final existing = await db.query(
        'drafts',
        columns: const ['revision'],
        where: 'draft_key = ?',
        whereArgs: [draftKey],
        limit: 1,
      );
      final nextRev =
          existing.isEmpty ? 1 : ((existing.first['revision'] as num).toInt() + 1);
      await db.insert(
        'drafts',
        {
          'draft_key': draftKey,
          'account_key': accountKey.trim().toLowerCase(),
          'kind': kind,
          'title': title,
          'body': body,
          'meta_json': jsonEncode(meta),
          'revision': nextRev,
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return nextRev;
    });
  }

  Future<void> delete(String draftKey) async {
    if (draftKey.isEmpty) return;
    await _db.write((db) async {
      await db.delete('drafts', where: 'draft_key = ?', whereArgs: [draftKey]);
    });
  }

  Future<List<DraftRecord>> listByKind(String accountKey, String kind) async {
    return _db.read((db) async {
      final rows = await db.query(
        'drafts',
        where: 'account_key = ? AND kind = ?',
        whereArgs: [accountKey.trim().toLowerCase(), kind],
        orderBy: 'updated_at DESC',
      );
      return [for (final r in rows) DraftRecord.fromRow(r)];
    });
  }
}

final draftRepositoryProvider = Provider<DraftRepository>((ref) {
  return DraftRepository(ref.watch(appDatabaseProvider));
});
