import '../../../models/bangumi_index.dart';
import '../../../models/community_models.dart';
import '../../../models/community_topic_submission.dart';
import 'community_account.dart';
import 'community_requests.dart';

class CommunityIndexes {
  CommunityIndexes({required this._account, required this._requests});

  final CommunityAccount _account;
  final CommunityRequests _requests;

  Future<CommunityPageResult<BangumiIndex>> loadIndexes({
    BangumiIndexMode mode = BangumiIndexMode.hot,
    String? username,
    int offset = 0,
    int limit = 24,
    bool refresh = false,
  }) async {
    final personal =
        mode == BangumiIndexMode.created || mode == BangumiIndexMode.collected;
    final owner = username?.trim() ?? _account.username;
    if (personal && (owner == null || owner.isEmpty)) {
      throw const FormatException('请先登录后查看自己的番剧单');
    }
    final path = personal
        ? '/users/${Uri.encodeComponent(owner!)}/${mode == BangumiIndexMode.created ? 'indexes' : 'collections/indexes'}'
        : '/indexes';
    final page = await _requests.getJson(
      path,
      query: {
        'offset': offset,
        'limit': limit.clamp(1, 100),
        if (!personal) 'order': mode == BangumiIndexMode.hot ? 'hot' : 'latest',
      },
      refresh: refresh,
    );
    final rows = (page['data'] as List? ?? const []).whereType<Map>().toList();
    return CommunityPageResult(
      data: [
        for (final row in rows)
          BangumiIndex.fromJson(Map<String, dynamic>.from(row)),
      ],
      total: communityPageTotal(page),
      rawCount: rows.length,
    );
  }

  Future<BangumiIndex> loadIndex(int id, {bool refresh = false}) async {
    if (id <= 0) throw const FormatException('目录编号无效');
    return BangumiIndex.fromJson(
      await _requests.getJson('/indexes/$id', refresh: refresh),
    );
  }

  Future<CommunityPageResult<BangumiIndexEntry>> loadIndexEntries(
    int id, {
    int offset = 0,
    int limit = 24,
    bool animeOnly = true,
    bool refresh = false,
  }) async {
    final page = await _requests.getJson(
      '/indexes/$id/related',
      query: {
        'cat': 0,
        if (animeOnly) 'type': 2,
        'offset': offset,
        'limit': limit.clamp(1, 100),
      },
      refresh: refresh,
    );
    final rows = (page['data'] as List? ?? const []).whereType<Map>().toList();
    return CommunityPageResult(
      data: [
        for (final row in rows)
          BangumiIndexEntry.fromJson(Map<String, dynamic>.from(row)),
      ],
      total: communityPageTotal(page),
      rawCount: rows.length,
    );
  }

  Future<int> saveIndex({
    BangumiIndex? original,
    required String title,
    required String description,
    required bool isPrivate,
  }) async {
    _account.requireAuthentication();
    if (title.trim().isEmpty || title.trim().runes.length > 80) {
      throw const FormatException('目录标题需为 1 至 80 个字');
    }
    final data = {
      'title': title.trim(),
      'desc': description,
      'private': isPrivate,
    };
    if (original != null) {
      await _requests.nativeWrite(
        'PATCH',
        '/indexes/${original.id}',
        data: data,
      );
      _requests.clearJson();
      return original.id;
    }
    final result = await _requests.postJson('/indexes', data: data);
    final id = result is Map ? (result['id'] as num?)?.toInt() : null;
    if (id == null || id <= 0) throw const CommunitySubmissionUncertain();
    _requests.clearJson();
    return id;
  }

  Future<void> collectIndex(int id, bool collected) async {
    await _requests.nativeWrite(
      collected ? 'PUT' : 'DELETE',
      '/collections/indexes/$id',
    );
    _requests.clearJson();
  }

  Future<void> addIndexSubject(
    int id,
    int subjectId, {
    String comment = '',
  }) async {
    final identity = _account.identityRevision;
    final page = await _requests.getJson(
      '/indexes/$id/related',
      query: const {'limit': 1, 'offset': 0},
    );
    var order = 0;
    final total = communityPageTotal(page);
    if (total > 0) {
      final last = await _requests.getJson(
        '/indexes/$id/related',
        query: {'limit': 1, 'offset': total - 1},
      );
      final rows = last['data'] as List? ?? const [];
      if (rows.isNotEmpty && rows.last is Map) {
        order = ((rows.last as Map)['order'] as num?)?.toInt() ?? 0;
      }
      order++;
    }
    _account.checkIdentity(identity);
    await _requests.nativeWrite(
      'PUT',
      '/indexes/$id/related',
      data: {'cat': 0, 'sid': subjectId, 'order': order, 'comment': comment},
    );
    _requests.clearJson();
  }

  Future<void> updateIndexEntry(
    int id,
    BangumiIndexEntry entry, {
    required int order,
    required String comment,
  }) async {
    await _requests.nativeWrite(
      'PATCH',
      '/indexes/$id/related/${entry.id}',
      data: {'order': order, 'comment': comment},
    );
    _requests.clearJson();
  }

  Future<void> removeIndexEntry(int id, int entryId) async {
    await _requests.nativeWrite('DELETE', '/indexes/$id/related/$entryId');
    _requests.clearJson();
  }

  Future<void> deleteIndex(int id) async {
    await _requests.nativeWrite('DELETE', '/indexes/$id');
    _requests.clearJson();
  }
}
