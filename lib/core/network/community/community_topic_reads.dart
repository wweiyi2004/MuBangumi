import '../../../models/community_models.dart';
import '../../auth/website_identity.dart';
import '../community_html_parser.dart';
import '../community_p1_parser.dart';
import 'community_account.dart';
import 'community_request_errors.dart';
import 'community_requests.dart';
import 'community_snapshots.dart';

class CommunityTopicReads {
  CommunityTopicReads({
    required this._account,
    required this._requests,
    required this._snapshots,
    required this._p1Parser,
    required this._htmlParser,
    required this._readGroupContext,
    required this._checkGroupContext,
    required this._resolveTopicId,
  });

  final CommunityAccount _account;
  final CommunityRequests _requests;
  final CommunitySnapshots _snapshots;
  final CommunityP1Parser _p1Parser;
  final CommunityHtmlParser _htmlParser;
  final (int, int, int) Function() _readGroupContext;
  final void Function((int, int, int)) _checkGroupContext;
  final int? Function(CommunityTopic) _resolveTopicId;

  Future<CommunityPageResult<CommunityTopic>?> readCachedTopics(
    RakuenMode mode,
  ) async {
    final json = await _snapshots.read(_topicCacheKey(mode));
    if (json == null) return null;
    if (mode.aggregateType != null) return _aggregatePage(json, 0, 20);
    return _parseTopicPage(mode, json);
  }

  Future<CommunityPageResult<CommunityTopic>> loadTopicPage(
    RakuenMode mode, {
    int limit = 20,
    int offset = 0,
    bool refresh = false,
  }) async {
    final identity = _account.identityRevision;
    if (mode.aggregateType case final type?) {
      // This API has a limit but no offset. Keep a fixed recent window and
      // paginate that snapshot locally rather than repeatedly fetching page 1.
      final json = await _requests.getJson(
        '/rakuen/topics',
        query: {'type': type, 'limit': 200},
        refresh: refresh,
      );
      if (offset == 0) {
        await _snapshots.write(
          _topicCacheKey(mode),
          json,
          identity: identity,
          accountScoped: true,
        );
      }
      return _aggregatePage(json, offset, limit);
    }
    final path = switch (mode) {
      RakuenMode.subjectTrending => '/trending/subjects/topics',
      RakuenMode.subjectLatest => '/subjects/-/topics',
      _ => '/groups/-/topics',
    };
    final query = <String, dynamic>{
      if (!mode.isSubject) 'mode': mode.apiMode,
      'limit': limit,
      'offset': offset,
    };
    final json = await _requests.getJson(path, query: query, refresh: refresh);
    if (offset == 0) {
      await _snapshots.write(
        _topicCacheKey(mode),
        json,
        identity: identity,
        accountScoped: mode.requiresLogin,
      );
    }
    return _parseTopicPage(mode, json);
  }

  CommunityPageResult<CommunityTopic> _aggregatePage(
    Map<String, dynamic> json,
    int offset,
    int limit,
  ) {
    final topics = _p1Parser.parseRakuenTopics(json);
    return CommunityPageResult(
      data: topics.skip(offset).take(limit).toList(),
      total: topics.length,
    );
  }

  CommunityPageResult<CommunityTopic> _parseTopicPage(
    RakuenMode mode,
    Map<String, dynamic> json,
  ) => CommunityPageResult(
    data: mode.isSubject
        ? _p1Parser.parseSubjectTopics(json)
        : _p1Parser.parseGroupTopics(json),
    total: communityPageTotal(json),
  );

  String _topicCacheKey(RakuenMode mode) => 'topics:${mode.name}';

  Future<CommunityTopicDetail> loadTopic(
    CommunityTopic topic, {
    bool refresh = false,
  }) async {
    final identity = _account.identityRevision;
    if (topic.kind == CommunityTopicKind.group) {
      return _loadGroupTopic(topic, refresh: refresh);
    }
    if (!topic.kind.isDiscussion && topic.kind.apiArea != null) {
      final id = _resolveTopicId(topic);
      if (id == null) throw const FormatException('无法识别讨论编号');
      final comments = await _requests.getJsonList(
        '/${topic.kind.apiArea}/$id/comments',
        refresh: refresh,
      );
      final thread = _p1Parser.parseCommentThread(comments, topic);
      if (topic.kind == CommunityTopicKind.blog) {
        final blog = await _requests.getJson('/blogs/$id', refresh: refresh);
        final user = blog['user'] is Map ? blog['user'] as Map : const {};
        final username = user['username']?.toString() ?? '';
        return CommunityTopicDetail(
          title: blog['title']?.toString() ?? topic.title,
          posts: [
            CommunityPost(
              id: 'entry',
              author: user['nickname']?.toString() ?? topic.author,
              userUrl: username.isEmpty
                  ? ''
                  : 'https://bgm.tv/user/${Uri.encodeComponent(username)}',
              body: blog['content']?.toString() ?? '',
              rawBody: blog['content']?.toString() ?? '',
              isOriginal: true,
            ),
            ...thread.posts,
          ],
        );
      }
      return thread;
    }
    if (topic.kind == CommunityTopicKind.subject) {
      final id = _resolveTopicId(topic);
      if (id == null) throw const FormatException('无法识别话题编号');
      try {
        final json = await _requests.getJson(
          '/subjects/-/topics/$id',
          refresh: refresh,
        );
        if (json['replies'] is! List) throw const FormatException('话题数据不完整');
        final detail = _p1Parser.parseTopicDetail(json, topic);
        if (!_hasDiscussionBody(detail)) {
          throw const FormatException('话题正文暂时不可见');
        }
        return detail;
      } catch (_) {
        _account.checkIdentity(identity);
        // The private API has no compatibility guarantee. The public page
        // parser remains a transparent fallback if its schema changes.
      }
    }
    final path = topic.kind == CommunityTopicKind.subject
        ? '/subject/topic/${_resolveTopicId(topic)}'
        : topic.webUrl;
    final html = await _requests.getHtml(path, refresh: refresh);
    _account.checkIdentity(identity);
    final detail = _htmlParser.parseTopicDetail(html, topic);
    if (looksLikeWebsiteLoginPage(html) ||
        WebsiteIdentityProbe.isChallenge(html) ||
        detail.posts.isEmpty) {
      throw const FormatException('暂时无法读取话题正文，请稍后重试或在官网核对');
    }
    return detail;
  }

  bool _hasDiscussionBody(CommunityTopicDetail detail) => detail.posts.any(
    (post) =>
        post.isOriginal &&
        (int.tryParse(post.id) ?? 0) > 0 &&
        (post.rawBody.isNotEmpty ||
            post.body.isNotEmpty ||
            post.images.isNotEmpty),
  );

  Future<CommunityTopicDetail> _loadGroupTopic(
    CommunityTopic topic, {
    required bool refresh,
  }) async {
    final context = _readGroupContext();
    final id = _resolveTopicId(topic);
    if (id == null) throw const FormatException('无法识别话题编号');
    try {
      final json = await _requests.getJson(
        '/groups/-/topics/$id',
        refresh: refresh,
      );
      _checkGroupContext(context);
      if (json['replies'] is! List) throw const FormatException('话题数据不完整');
      final detail = _p1Parser.parseTopicDetail(json, topic);
      if (!_hasDiscussionBody(detail)) {
        throw const FormatException('话题正文暂时不可见');
      }
      return detail;
    } catch (_) {
      _checkGroupContext(context);
    }
    // Public content can still be read without a website login. Never send
    // website cookies to a URL supplied by a feed or to an unrelated host.
    final path = '/group/topic/$id';
    try {
      final html = await _requests.getHtml(path, refresh: refresh);
      _checkGroupContext(context);
      final detail = _htmlParser.parseTopicDetail(html, topic);
      if (!looksLikeWebsiteLoginPage(html) &&
          !WebsiteIdentityProbe.isChallenge(html) &&
          detail.posts.isNotEmpty) {
        return detail;
      }
    } catch (_) {
      _checkGroupContext(context);
    }
    if (!_account.isAuthenticated) {
      throw const FormatException('话题暂时不可见，请登录后重试或在官网核对');
    }
    final session = await _account.requireWebsiteSession();
    _checkGroupContext(context);
    final html = await _requests.website.fetchHtml(path, session);
    _checkGroupContext(context);
    _requests.website.checkLoginPage(html, session);
    final current = await _account.requireWebsiteSession();
    _checkGroupContext(context);
    if (current.authenticationKey != session.authenticationKey) {
      throw const FormatException('网页登录已变化，请重新打开话题');
    }
    final detail = _htmlParser.parseTopicDetail(html, topic);
    if (detail.posts.isEmpty) {
      throw const FormatException('暂时无法读取话题正文，请在官网核对小组权限或稍后重试');
    }
    return detail;
  }

  /// Topics under a single subject (条目讨论).
  Future<List<CommunityTopic>> loadTopicsForSubject(
    int subjectId, {
    int limit = 20,
    int offset = 0,
    bool refresh = false,
  }) async {
    if (subjectId <= 0) return const [];
    final page = await _requests.getJson(
      '/subjects/$subjectId/topics',
      query: {'limit': limit, 'offset': offset},
      refresh: refresh,
    );
    // Preserve failures so the detail section can offer retry instead of
    // claiming that a subject has no discussions.
    return _p1Parser.parseSubjectTopics(page);
  }

  /// Prefer the numeric topic id; fall back to parsing web/rakuen URLs.
  int? resolveTopicId(CommunityTopic topic) {
    if (topic.id > 0) return topic.id;
    for (final raw in [topic.webUrl, topic.url]) {
      final id = _topicIdFromUrl(raw);
      if (id != null) return id;
    }
    return null;
  }

  int? _topicIdFromUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.pathSegments.isEmpty) return null;
    for (var index = uri.pathSegments.length - 1; index >= 0; index--) {
      final value = int.tryParse(uri.pathSegments[index]);
      if (value != null && value > 0) return value;
    }
    return null;
  }
}
