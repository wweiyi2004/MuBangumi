import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';

import '../../../core/models/bangumi_models.dart';
import '../../../core/storage/app_database.dart';

enum SyncActionType {
  episodeStatus,
  episodeBatch,
  bookProgress,
  collectionUpdate,
}

class SyncQueueItem {
  const SyncQueueItem({
    required this.id,
    required this.accountKey,
    required this.dedupKey,
    required this.subjectId,
    required this.actionType,
    required this.payload,
    this.retryCount = 0,
    this.lastError = '',
    required this.createdAt,
    required this.updatedAt,
  });

  final int id;
  final String accountKey;
  final String dedupKey;
  final int subjectId;
  final SyncActionType actionType;
  final Map<String, dynamic> payload;
  final int retryCount;
  final String lastError;
  final int createdAt;
  final int updatedAt;

  factory SyncQueueItem.fromRow(Map<String, Object?> row) {
    final typeName = row['action_type']?.toString() ?? '';
    final actionType = SyncActionType.values.firstWhere(
      (e) => e.name == typeName,
      orElse: () => SyncActionType.episodeStatus,
    );
    Map<String, dynamic> parsed = const {};
    try {
      final raw = jsonDecode(row['payload']?.toString() ?? '{}');
      if (raw is Map<String, dynamic>) parsed = raw;
    } catch (_) {}
    return SyncQueueItem(
      id: (row['id'] as num?)?.toInt() ?? 0,
      accountKey: row['account_key']?.toString() ?? '',
      dedupKey: row['dedup_key']?.toString() ?? '',
      subjectId: (row['subject_id'] as num?)?.toInt() ?? 0,
      actionType: actionType,
      payload: parsed,
      retryCount: (row['retry_count'] as num?)?.toInt() ?? 0,
      lastError: row['last_error']?.toString() ?? '',
      createdAt: (row['created_at'] as num?)?.toInt() ?? 0,
      updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Manages offline snapshots and deduplicated write-sync queue in [AppDatabase].
class SyncRepository {
  SyncRepository(this._db);

  final AppDatabase _db;

  // ==================== OFFLINE SNAPSHOTS ====================

  String _collectionKey(String accountKey, int status, int? subjectType) =>
      'col:$accountKey:$status:${subjectType ?? 0}';

  String _episodesKey(String accountKey, int subjectId) =>
      'eps:$accountKey:$subjectId';

  Future<void> saveCollectionSnapshot({
    required String accountKey,
    required int status,
    int? subjectType,
    required List<BgmSubject> subjects,
    String completeness = 'complete',
  }) async {
    if (accountKey.isEmpty) return;
    final list = [
      for (final s in subjects.take(200))
        {
          'id': s.id,
          'type': s.type,
          'name': s.name,
          'nameCN': s.nameCn,
          'summary': s.summary,
          'date': s.airdate,
          'eps': s.eps,
          'volumes': s.volumes,
          'platform': s.platform,
          'images': {'large': s.images.best},
          'metaTags': s.metaTags,
          'rating': {
            'score': s.rating.score,
            'total': s.rating.total,
            'rank': s.rating.rank,
          },
          if (s.interest != null)
            'interest': {
              'type': s.interest!.type,
              'epStatus': s.interest!.epStatus,
              'volStatus': s.interest!.volStatus,
              'rate': s.interest!.rate,
              'comment': s.interest!.comment,
              'tags': s.interest!.tags,
              'private': s.interest!.isPrivate,
            },
        },
    ];
    await _db.putSnapshot(
      cacheKey: _collectionKey(accountKey, status, subjectType),
      accountKey: accountKey,
      category: 'collections',
      payload: jsonEncode(list),
      completeness: completeness,
    );
  }

  Future<({List<BgmSubject> items, int updatedAt, String completeness})?>
      loadCollectionSnapshot({
    required String accountKey,
    required int status,
    int? subjectType,
  }) async {
    if (accountKey.isEmpty) return null;
    final snap =
        await _db.getSnapshot(_collectionKey(accountKey, status, subjectType));
    if (snap == null) return null;
    try {
      final raw = jsonDecode(snap.payload);
      if (raw is! List) return null;
      final items = raw
          .whereType<Map<String, dynamic>>()
          .map(BgmSubject.fromJson)
          .toList();
      return (
        items: items,
        updatedAt: snap.updatedAt,
        completeness: snap.completeness,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> saveEpisodesSnapshot({
    required String accountKey,
    required int subjectId,
    required List<BgmEpisode> episodes,
  }) async {
    if (accountKey.isEmpty || subjectId <= 0) return;
    final list = [
      for (final e in episodes)
        {
          'id': e.id,
          'subjectID': e.subjectId,
          'sort': e.sort,
          'type': e.type,
          'name': e.name,
          'nameCN': e.nameCn,
          'airdate': e.airdate,
          'duration': e.duration,
          'comment': e.commentCount,
          'desc': e.desc,
          'collection': {'status': e.status.code},
        },
    ];
    await _db.putSnapshot(
      cacheKey: _episodesKey(accountKey, subjectId),
      accountKey: accountKey,
      category: 'episodes',
      payload: jsonEncode(list),
      completeness: 'complete',
    );
  }

  Future<List<BgmEpisode>?> loadEpisodesSnapshot({
    required String accountKey,
    required int subjectId,
  }) async {
    if (accountKey.isEmpty || subjectId <= 0) return null;
    final snap = await _db.getSnapshot(_episodesKey(accountKey, subjectId));
    if (snap == null) return null;
    try {
      final raw = jsonDecode(snap.payload);
      if (raw is! List) return null;
      return raw
          .whereType<Map<String, dynamic>>()
          .map(BgmEpisode.fromJson)
          .toList();
    } catch (_) {
      return null;
    }
  }

  // ==================== WRITE SYNC QUEUE ====================

  Future<void> enqueue({
    required String accountKey,
    required String dedupKey,
    required int subjectId,
    required SyncActionType actionType,
    required Map<String, dynamic> payload,
  }) async {
    if (accountKey.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.write((db) async {
      await db.insert(
        'sync_queue',
        {
          'account_key': accountKey,
          'dedup_key': dedupKey,
          'subject_id': subjectId,
          'action_type': actionType.name,
          'payload': jsonEncode(payload),
          'retry_count': 0,
          'last_error': '',
          'created_at': now,
          'updated_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  Future<void> enqueueEpisodeStatus({
    required String accountKey,
    required int subjectId,
    required int episodeId,
    required BgmEpisodeStatus status,
  }) {
    return enqueue(
      accountKey: accountKey,
      dedupKey: 'ep:$subjectId:$episodeId',
      subjectId: subjectId,
      actionType: SyncActionType.episodeStatus,
      payload: {
        'subjectId': subjectId,
        'episodeId': episodeId,
        'status': status.code,
      },
    );
  }

  Future<void> enqueueEpisodeBatch({
    required String accountKey,
    required int subjectId,
    required int targetEpisodeId,
    required List<int> episodeIds,
  }) {
    return enqueue(
      accountKey: accountKey,
      dedupKey: 'ep_batch:$subjectId',
      subjectId: subjectId,
      actionType: SyncActionType.episodeBatch,
      payload: {
        'subjectId': subjectId,
        'episodeId': targetEpisodeId,
        'episodeIds': episodeIds,
      },
    );
  }

  Future<void> enqueueBookProgress({
    required String accountKey,
    required int subjectId,
    int? epStatus,
    int? volStatus,
  }) {
    return enqueue(
      accountKey: accountKey,
      dedupKey: 'book:$subjectId',
      subjectId: subjectId,
      actionType: SyncActionType.bookProgress,
      payload: {
        'subjectId': subjectId,
        'epStatus': epStatus,
        'volStatus': volStatus,
      },
    );
  }

  Future<void> enqueueCollectionUpdate({
    required String accountKey,
    required int subjectId,
    required BgmCollectionType type,
    int? rate,
    String? comment,
    List<String>? tags,
    bool? isPrivate,
  }) {
    return enqueue(
      accountKey: accountKey,
      dedupKey: 'col:$subjectId',
      subjectId: subjectId,
      actionType: SyncActionType.collectionUpdate,
      payload: {
        'subjectId': subjectId,
        'type': type.code,
        'rate': rate,
        'comment': comment,
        'tags': tags,
        'private': isPrivate,
      },
    );
  }

  Future<List<SyncQueueItem>> listPending(String accountKey) async {
    if (accountKey.isEmpty) return const [];
    return _db.read((db) async {
      final rows = await db.query(
        'sync_queue',
        where: 'account_key = ?',
        whereArgs: [accountKey],
        orderBy: 'created_at ASC, id ASC',
      );
      return [for (final r in rows) SyncQueueItem.fromRow(r)];
    });
  }

  Future<int> countPending(String accountKey) async {
    if (accountKey.isEmpty) return 0;
    return _db.read((db) async {
      final res = await db.rawQuery(
        'SELECT COUNT(*) AS c FROM sync_queue WHERE account_key = ?',
        [accountKey],
      );
      return (res.first['c'] as num?)?.toInt() ?? 0;
    });
  }

  Future<void> removeItem(int id) async {
    await _db.write((db) async {
      await db.delete('sync_queue', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<void> removeByDedupKey(String accountKey, String dedupKey) async {
    if (accountKey.isEmpty || dedupKey.isEmpty) return;
    await _db.write((db) async {
      await db.delete(
        'sync_queue',
        where: 'account_key = ? AND dedup_key = ?',
        whereArgs: [accountKey, dedupKey],
      );
    });
  }

  Future<void> markFailed(int id, String error) async {
    await _db.write((db) async {
      await db.rawUpdate(
        'UPDATE sync_queue SET retry_count = retry_count + 1, last_error = ?, updated_at = ? WHERE id = ?',
        [error, DateTime.now().millisecondsSinceEpoch, id],
      );
    });
  }

  Future<void> markDeadLetter(int id, String error, int retryCount) async {
    await _db.write((db) async {
      await db.update(
        'sync_queue',
        {
          'retry_count': retryCount,
          'last_error': error,
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  }
}

final syncRepositoryProvider = Provider<SyncRepository>((ref) {
  return SyncRepository(ref.watch(appDatabaseProvider));
});
