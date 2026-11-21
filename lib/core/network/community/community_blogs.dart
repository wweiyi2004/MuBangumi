import '../../../models/community_models.dart';
import '../../../models/community_topic_submission.dart';
import '../community_p1_parser.dart';
import 'community_account.dart';
import 'community_request_errors.dart';
import 'community_requests.dart';
import 'community_snapshots.dart';

class CommunityBlogs {
  CommunityBlogs({
    required this._account,
    required this._requests,
    required this._snapshots,
    required this._p1Parser,
    required this._canEditBlog,
    required this._loadUserBlogs,
    required this._loadBlog,
  });

  final CommunityAccount _account;
  final CommunityRequests _requests;
  final CommunitySnapshots _snapshots;
  final CommunityP1Parser _p1Parser;
  final bool Function(CommunityBlog) _canEditBlog;
  final Future<CommunityPageResult<CommunityBlog>> Function(
    String, {
    required int limit,
    required bool refresh,
  })
  _loadUserBlogs;
  final Future<CommunityBlog> Function(int, {required bool refresh}) _loadBlog;

  Future<CommunityPageResult<CommunityBlog>> loadUserBlogs(
    String username, {
    int offset = 0,
    int limit = 20,
    bool refresh = false,
  }) async {
    final name = username.trim();
    if (name.isEmpty) throw const FormatException('用户名不能为空');
    final page = await _requests.getJson(
      '/users/${Uri.encodeComponent(name)}/blogs',
      query: {'offset': offset, 'limit': limit.clamp(1, 100)},
      refresh: refresh,
    );
    final rows = page['data'] as List? ?? const [];
    return CommunityPageResult(
      data: rows
          .whereType<Map>()
          .map(
            (row) => _p1Parser.parseBlog(
              Map<String, dynamic>.from(row),
              fallbackUsername: name,
            ),
          )
          .toList(),
      total: communityPageTotal(page),
      rawCount: rows.length,
    );
  }

  Future<CommunityBlog> loadBlog(int id, {bool refresh = false}) async {
    if (id <= 0) throw const FormatException('日志编号无效');
    return _p1Parser.parseBlog(
      await _requests.getJson('/blogs/$id', refresh: refresh),
    );
  }

  bool canEditBlog(CommunityBlog blog) =>
      _account.isAuthenticated &&
      _account.username != null &&
      blog.user.username.toLowerCase() == _account.username!.toLowerCase();

  Future<void> saveBlog({
    CommunityBlog? original,
    required String title,
    required String content,
    required List<String> tags,
    required bool isPublic,
    String? turnstileToken,
  }) async {
    _account.requireAuthentication();
    final identity = _account.identityRevision;
    void guard() {
      if (identity != _account.identityRevision || !_account.isAuthenticated) {
        throw const CommunitySubmissionUncertain('登录已变化，请返回原账号核对日志提交结果，避免重复发布');
      }
    }

    if (title.trim().isEmpty || title.trim().runes.length > 80) {
      throw const FormatException('标题需为 1 至 80 个字');
    }
    if (content.trim().isEmpty || content.trim().runes.length > 100000) {
      throw const FormatException('正文需为 1 至 100000 个字');
    }
    if (original != null && !_canEditBlog(original)) {
      throw const FormatException('只能编辑自己的日志');
    }
    final cleanedTags = tags
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .toSet()
        .toList();
    if (cleanedTags.length > 10) throw const FormatException('最多填写 10 个标签');
    final data = <String, dynamic>{
      'title': title.trim(),
      'content': content.trim(),
      'tags': cleanedTags,
      'public': isPublic,
    };
    if (original == null) {
      data['turnstileToken'] = requireCommunityTurnstileToken(
        turnstileToken ?? '',
      );
    }
    // Omitting subjectIDs preserves existing associations on PATCH.
    try {
      await _requests.nativeWrite(
        original == null ? 'POST' : 'PATCH',
        original == null ? '/blogs' : '/blogs/${original.id}',
        data: data,
      );
    } catch (error) {
      guard();
      // Bangumi sometimes inserts the entry and then fails while serializing
      // the response, so the editor sees a 500 even though the blog exists.
      if (original != null || !isBangumiInternalError(error)) rethrow;
      final bool created;
      try {
        created = await _ownBlogWasJustCreated(title.trim(), content.trim());
      } catch (_) {
        guard();
        throw const CommunitySubmissionUncertain(
          '日志提交结果未知，暂时无法核对，请先查看「我的日志」，避免重复发布',
        );
      }
      guard();
      if (!created) {
        throw const CommunitySubmissionUncertain(
          '日志可能已发布，请核对「我的日志」；暂未找到记录不会自动重发',
        );
      }
    }
    guard();
    _requests.clearJson();
    await _snapshots.removeTimeline();
    guard();
  }

  /// A just-created entry with the same title and body. Older blogs with the
  /// same text are ignored so a failed publish is not reported as success.
  Future<bool> _ownBlogWasJustCreated(String title, String content) async {
    final username = _account.username;
    if (username == null) throw const FormatException('请先确认当前账号');
    final page = await _loadUserBlogs(username, limit: 5, refresh: true);
    final earliest = DateTime.now().toUtc().subtract(
      const Duration(minutes: 3),
    );
    var matches = 0;
    for (final blog in page.data.where((blog) => blog.title == title).take(3)) {
      final detail = await _loadBlog(blog.id, refresh: true);
      final created = detail.createdAt?.toUtc();
      if (created == null || created.isBefore(earliest)) continue;
      if (detail.content.trim() == content) matches++;
    }
    return matches == 1;
  }
}
