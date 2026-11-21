import '../../../models/community_models.dart';
import '../bangumi_smiles.dart';
import '../community_website_client.dart';
import 'community_account.dart';
import 'community_request_errors.dart';
import 'community_requests.dart';

class CommunityTopicWrites {
  CommunityTopicWrites({
    required this._account,
    required this._requests,
    required this._canManagePost,
    required this._resolveTopicId,
    required this._parseReplyId,
  });

  final CommunityAccount _account;
  final CommunityRequests _requests;
  final bool Function(CommunityTopic, CommunityPost) _canManagePost;
  final int? Function(CommunityTopic) _resolveTopicId;
  final int? Function(String) _parseReplyId;

  Future<void> createSubjectTopic({
    required int subjectId,
    required String title,
    required String content,
    required String turnstileToken,
  }) async {
    _account.requireAuthentication();
    if (subjectId <= 0 || title.trim().isEmpty || content.trim().isEmpty) {
      throw const FormatException('请填写标题和正文');
    }
    await _requests.postJson(
      '/subjects/$subjectId/topics',
      data: {
        'title': title.trim(),
        'content': content.trim(),
        'turnstileToken': requireCommunityTurnstileToken(turnstileToken),
      },
    );
    _requests.removeJsonWhere((key) => key.contains('/topics'));
  }

  /// Read-back never interprets an absent match as permission to post again.
  Future<int?> findSubmittedSubjectTopic({
    required int subjectId,
    required String title,
    required String content,
    required DateTime? attemptedAt,
  }) async {
    _account.requireAuthentication();
    final identity = _account.identityRevision;
    final username = _account.requireCurrentUsername().toLowerCase();
    final moment = attemptedAt?.toUtc() ?? DateTime.now().toUtc();
    final lower = attemptedAt == null
        ? moment.subtract(const Duration(hours: 24))
        : moment.subtract(const Duration(seconds: 5));
    final upper = moment.add(const Duration(minutes: 5));
    final page = await _requests.getJson(
      '/subjects/$subjectId/topics',
      query: {'limit': 100},
      refresh: true,
    );
    _account.checkIdentity(identity);
    final rows = page['data'];
    if (rows is! List) throw const FormatException('暂时无法核对讨论列表');
    final matches = <int>{};
    var inspected = 0;
    for (final row in rows.whereType<Map>()) {
      if (row['title'] != title.trim()) continue;
      final id = parseCreatedCommunityTopicId(row);
      if (id == null || ++inspected > 5) continue;
      final detail = await _requests.getJson(
        '/subjects/-/topics/$id',
        refresh: true,
      );
      _account.checkIdentity(identity);
      final seconds = detail['createdAt'];
      final created = seconds is num
          ? DateTime.fromMillisecondsSinceEpoch(
              (seconds * 1000).round(),
              isUtc: true,
            )
          : null;
      final posts = detail['replies'];
      final original = posts is List
          ? posts.whereType<Map>().firstOrNull
          : null;
      final creator = original?['creator'];
      if (detail['title'] == title.trim() &&
          created != null &&
          !created.isBefore(lower) &&
          !created.isAfter(upper) &&
          creator is Map &&
          creator['username']?.toString().toLowerCase() == username &&
          original?['content']?.toString().replaceAll('\r\n', '\n').trim() ==
              content.replaceAll('\r\n', '\n').trim()) {
        matches.add(id);
      }
    }
    return matches.length == 1 ? matches.single : null;
  }

  bool canManagePost(CommunityTopic topic, CommunityPost post) {
    final username = _account.username;
    final author = Uri.tryParse(post.userUrl)?.pathSegments;
    return _account.isAuthenticated &&
        username != null &&
        post.canEdit &&
        topic.kind.apiArea != null &&
        author != null &&
        author.length == 2 &&
        author.first == 'user' &&
        author.last.toLowerCase() == username.toLowerCase();
  }

  Future<void> editPost({
    required CommunityTopic topic,
    required CommunityPost post,
    required String content,
    String? title,
  }) async {
    _account.requireAuthentication();
    if (!_canManagePost(topic, post)) throw const FormatException('只能编辑自己的内容');
    if (content.trim().isEmpty) throw const FormatException('正文不能为空');
    final area = topic.kind.apiArea!;
    if (post.isOriginal && topic.kind.isDiscussion) {
      final id = _resolveTopicId(topic);
      if (id == null || title == null || title.trim().isEmpty) {
        throw const FormatException('请填写话题标题');
      }
      await _requests.putJson(
        '/$area/-/topics/$id',
        data: {'title': title.trim(), 'content': content.trim()},
      );
    } else {
      final id = _parseReplyId(post.id);
      if (id == null) throw const FormatException('无法识别回复编号');
      final resource = topic.kind.isDiscussion ? 'posts' : 'comments';
      await _requests.putJson(
        '/$area/-/$resource/$id',
        data: {'content': content.trim()},
      );
    }
    _invalidateThread(topic);
  }

  Future<void> deletePost({
    required CommunityTopic topic,
    required CommunityPost post,
  }) async {
    _account.requireAuthentication();
    if (!_canManagePost(topic, post)) throw const FormatException('只能删除自己的回复');
    // Deleting a topic's first post does not delete the topic itself.
    if (post.isOriginal) throw const FormatException('请在官网删除整个话题');
    final id = _parseReplyId(post.id);
    if (id == null) throw const FormatException('无法识别回复编号');
    final resource = topic.kind.isDiscussion ? 'posts' : 'comments';
    await _requests.deleteJson('/${topic.kind.apiArea}/-/$resource/$id');
    _invalidateThread(topic);
  }

  void _invalidateThread(CommunityTopic topic) {
    _requests.clearJson();
    _requests.removeHtmlWhere(
      (key) => key.contains(topic.webUrl) || key.contains('/topic/'),
    );
  }

  Future<void> replyToTopic({
    required CommunityTopic topic,
    required String content,
    required String turnstileToken,
    int? replyTo,
  }) => _replyToTopicViaP1(
    topic: topic,
    content: content,
    turnstileToken: turnstileToken,
    replyTo: replyTo,
  );

  /// Adds, changes, or removes the signed-in user's reaction on a reply.
  Future<void> updatePostReaction({
    required CommunityTopic topic,
    required CommunityPost post,
    required int? value,
  }) async {
    _account.requireAuthentication();
    if (!topic.kind.supportsReactions) {
      throw const FormatException('此类讨论暂不支持贴贴');
    }
    final area = topic.kind.apiArea!;
    final postId = _parseReplyId(post.id);
    if (postId == null) throw const FormatException('无法识别回复编号');
    if (value != null && !BangumiReactions.accepts(value)) {
      throw const FormatException('不支持这个贴贴表情');
    }
    final resource = topic.kind.isDiscussion ? 'posts' : 'comments';
    final path = '/$area/-/$resource/$postId/like';
    if (value == null) {
      await _requests.deleteJson(path);
    } else {
      await _requests.putJson(path, data: {'value': value});
    }
    _invalidateThread(topic);
  }

  Future<void> _replyToTopicViaP1({
    required CommunityTopic topic,
    required String content,
    required String turnstileToken,
    int? replyTo,
  }) async {
    _account.requireAuthentication();
    final identity = _account.identityRevision;
    final area = topic.kind.apiArea;
    if (area == null) throw const FormatException('请在官网回复此类话题');
    final id = _resolveTopicId(topic);
    if (id == null) {
      throw const FormatException('无法识别话题编号，请从话题列表重新打开后再试');
    }
    final trimmed = content.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('回复内容不能为空');
    }
    final token = requireCommunityTurnstileToken(turnstileToken);
    try {
      await _requests.postJson(
        topic.kind.isDiscussion
            ? '/$area/-/topics/$id/replies'
            : '/$area/$id/comments',
        data: {
          'content': trimmed,
          'turnstileToken': token,
          'replyTo': replyTo ?? 0,
        },
      );
    } on PrivateGroupMembershipException {
      if (identity != _account.identityRevision) {
        throw const FormatException('账号已变化，请重新回复');
      }
      // Only an explicit private-group refusal can fall back to the classic
      // website's independent membership check.
      await _requests.website.replyToGroupTopic(
        topicId: id,
        content: trimmed,
        replyTo: replyTo,
      );
    }
    _invalidateThread(topic);
  }
}
