import '../../../models/community_models.dart';
import '../community_p1_parser.dart';
import 'community_account.dart';
import 'community_requests.dart';

class CommunityNotices {
  CommunityNotices({
    required this._account,
    required this._requests,
    required this._p1Parser,
    required this._loadTopic,
    required this._parseReplyId,
  });

  final CommunityAccount _account;
  final CommunityRequests _requests;
  final CommunityP1Parser _p1Parser;
  final Future<CommunityTopicDetail> Function(
    CommunityTopic, {
    required bool refresh,
  })
  _loadTopic;
  final int? Function(String) _parseReplyId;

  /// 电波提醒（P1 OAuth，无需网站 Cookie）。
  Future<CommunityPageResult<BangumiNotice>> loadNotices({
    int limit = 40,
    bool unreadOnly = false,
    bool refresh = false,
  }) async {
    _account.requireAuthentication();
    final page = await _requests.getJson(
      '/notify',
      query: {'limit': limit.clamp(1, 40), if (unreadOnly) 'unread': true},
      refresh: refresh,
    );
    return CommunityPageResult(
      data: _p1Parser.parseNotices(page),
      total: communityPageTotal(page),
    );
  }

  /// Loads the reply excerpts referenced by a page of notices.
  ///
  /// Notices for the same topic share one request. Unsupported notice types,
  /// deleted replies without visible content, and transient failures are
  /// omitted so the notification list itself remains usable.
  Future<Map<int, String>> loadNoticeContents(
    Iterable<BangumiNotice> notices, {
    bool refresh = false,
    void Function(Map<int, String> contents, Set<int> completedIds)? onProgress,
  }) async {
    final identity = _account.identityRevision;
    final batches = <String, _NoticeTopicBatch>{};
    for (final notice in notices) {
      final topic = notice.nativeTopic;
      if (topic == null || !notice.canLoadReplyContent) continue;
      final key = '${topic.kind.name}:${notice.mainId}';
      final batch = batches.putIfAbsent(
        key,
        () => _NoticeTopicBatch(topic: topic, notices: []),
      );
      batch.notices.add(notice);
    }

    final contents = <int, String>{};
    final pending = batches.values.toList();
    const concurrency = 4;
    for (var index = 0; index < pending.length; index += concurrency) {
      final end = (index + concurrency).clamp(0, pending.length);
      await Future.wait(
        pending.sublist(index, end).map((batch) async {
          try {
            final detail = await _loadTopic(batch.topic, refresh: refresh);
            final postsById = <int, CommunityPost>{};
            for (final post in detail.posts) {
              final id = _parseReplyId(post.id);
              if (id != null) postsById[id] = post;
            }
            for (final notice in batch.notices) {
              final post = postsById[notice.relatedId];
              if (post == null) continue;
              final body = post.body.trim();
              if (body.isNotEmpty) {
                contents[notice.id] = body;
              } else if (post.images.isNotEmpty) {
                contents[notice.id] = '（图片回复）';
              }
            }
          } catch (_) {
            // A detail failure must not hide or fail the parent notice list.
          }
          if (identity == _account.identityRevision) {
            onProgress?.call(Map.unmodifiable(contents), {
              for (final notice in batch.notices) notice.id,
            });
          }
        }),
      );
    }
    return identity == _account.identityRevision ? contents : {};
  }

  /// Mark notices read. Empty [ids] clears all unread.
  Future<void> clearNotices({List<int> ids = const []}) async {
    _account.requireAuthentication();
    await _requests.postJson(
      '/clear-notify',
      data: {if (ids.isNotEmpty) 'id': ids},
    );
    _requests.removeJsonWhere((key) => key.contains('/notify'));
  }
}

class _NoticeTopicBatch {
  _NoticeTopicBatch({required this.topic, required this.notices});

  final CommunityTopic topic;
  final List<BangumiNotice> notices;
}
