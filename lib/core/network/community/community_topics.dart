part of '../community_service.dart';

mixin _CommunityTopicsMixin on _CommunityServiceBase {
  // --- Topic reads ---

  Future<CommunityPageResult<CommunityTopic>?> readCachedTopics(
    RakuenMode mode,
  ) async {
    final json = await _readSnapshot('topics:${mode.name}');
    if (json == null) return null;
    if (mode.aggregateType != null) return _aggregateTopicPage(json, 0, 20);
    return _parseTopicPage(mode, json);
  }

  Future<CommunityPageResult<CommunityTopic>> loadTopicPage(
    RakuenMode mode, {
    int limit = 20,
    int offset = 0,
    bool refresh = false,
  }) async {
    final identity = _identityRevision;
    if (mode.aggregateType case final type?) {
      final json = await _getJson(
        '/rakuen/topics',
        query: {'type': type, 'limit': 200},
        refresh: refresh,
      );
      if (offset == 0) {
        await _writeSnapshot(
          'topics:${mode.name}',
          json,
          identity: identity,
          accountScoped: true,
        );
      }
      return _aggregateTopicPage(json, offset, limit);
    }
    final path = switch (mode) {
      RakuenMode.subjectTrending => '/trending/subjects/topics',
      RakuenMode.subjectLatest => '/subjects/-/topics',
      _ => '/groups/-/topics',
    };
    final json = await _getJson(
      path,
      query: {
        if (!mode.isSubject) 'mode': mode.apiMode,
        'limit': limit,
        'offset': offset,
      },
      refresh: refresh,
    );
    if (offset == 0) {
      await _writeSnapshot(
        'topics:${mode.name}',
        json,
        identity: identity,
        accountScoped: mode.requiresLogin,
      );
    }
    return _parseTopicPage(mode, json);
  }

  CommunityPageResult<CommunityTopic> _aggregateTopicPage(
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
    total: _communityPageTotal(json),
  );

  @override
  Future<CommunityTopicDetail> loadTopic(
    CommunityTopic topic, {
    bool refresh = false,
  }) async {
    final identity = _identityRevision;
    if (topic.kind == CommunityTopicKind.group) {
      return _loadGroupTopic(topic, refresh: refresh);
    }
    if (!topic.kind.isDiscussion && topic.kind.apiArea != null) {
      final id = resolveTopicId(topic);
      if (id == null) throw const FormatException('无法识别讨论编号');
      final comments = await _getJsonList(
        '/${topic.kind.apiArea}/$id/comments',
        refresh: refresh,
      );
      final thread = _p1Parser.parseCommentThread(comments, topic);
      if (topic.kind == CommunityTopicKind.blog) {
        final blog = await _getJson('/blogs/$id', refresh: refresh);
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
      final id = resolveTopicId(topic);
      if (id == null) throw const FormatException('无法识别话题编号');
      try {
        final json = await _getJson('/subjects/-/topics/$id', refresh: refresh);
        if (json['replies'] is! List) throw const FormatException('话题数据不完整');
        final detail = _p1Parser.parseTopicDetail(json, topic);
        if (!_hasDiscussionBody(detail)) {
          throw const FormatException('话题正文暂时不可见');
        }
        return detail;
      } catch (_) {
        _checkIdentity(identity);
      }
    }
    final path = topic.kind == CommunityTopicKind.subject
        ? '/subject/topic/${resolveTopicId(topic)}'
        : topic.webUrl;
    final html = await _getHtml(path, refresh: refresh);
    _checkIdentity(identity);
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
    final context = _groupContext;
    final id = resolveTopicId(topic);
    if (id == null) throw const FormatException('无法识别话题编号');
    try {
      final json = await _getJson('/groups/-/topics/$id', refresh: refresh);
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
    final path = '/group/topic/$id';
    try {
      final html = await _getHtml(path, refresh: refresh);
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
    if (!isAuthenticated) {
      throw const FormatException('话题暂时不可见，请登录后重试或在官网核对');
    }
    final session = await _requireWebsiteSession();
    _checkGroupContext(context);
    final html = await _website.fetchHtml(path, session);
    _checkGroupContext(context);
    _website.checkLoginPage(html, session);
    final current = await _requireWebsiteSession();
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
    final page = await _getJson(
      '/subjects/$subjectId/topics',
      query: {'limit': limit, 'offset': offset},
      refresh: refresh,
    );
    return _p1Parser.parseSubjectTopics(page);
  }

  /// Prefer the numeric topic id; fall back to parsing web/rakuen URLs.
  int? resolveTopicId(CommunityTopic topic) {
    if (topic.id > 0) return topic.id;
    for (final raw in [topic.webUrl, topic.url]) {
      final uri = Uri.tryParse(raw.trim());
      if (uri == null) continue;
      for (var i = uri.pathSegments.length - 1; i >= 0; i--) {
        final value = int.tryParse(uri.pathSegments[i]);
        if (value != null && value > 0) return value;
      }
    }
    return null;
  }

  // --- Topic writes ---

  Future<void> createSubjectTopic({
    required int subjectId,
    required String title,
    required String content,
    required String turnstileToken,
  }) async {
    _requireAuthentication();
    if (subjectId <= 0 || title.trim().isEmpty || content.trim().isEmpty) {
      throw const FormatException('请填写标题和正文');
    }
    await _postJson(
      '/subjects/$subjectId/topics',
      data: {
        'title': title.trim(),
        'content': content.trim(),
        'turnstileToken': _requireTurnstileToken(turnstileToken),
      },
    );
    _jsonCache.removeWhere((key) => key.contains('/topics'));
  }

  /// Read-back never interprets an absent match as permission to post again.
  Future<int?> findSubmittedSubjectTopic({
    required int subjectId,
    required String title,
    required String content,
    required DateTime? attemptedAt,
  }) async {
    _requireAuthentication();
    final identity = _identityRevision;
    final username = _requireCurrentUsername().toLowerCase();
    final (lower, upper) = _submissionMatchWindow(attemptedAt);
    final page = await _getJson(
      '/subjects/$subjectId/topics',
      query: {'limit': 100},
      refresh: true,
    );
    _checkIdentity(identity);
    final rows = page['data'];
    if (rows is! List) throw const FormatException('暂时无法核对讨论列表');
    final matches = <int>{};
    var inspected = 0;
    for (final row in rows.whereType<Map>()) {
      if (row['title'] != title.trim()) continue;
      final id = parseCreatedCommunityTopicId(row);
      if (id == null || ++inspected > 5) continue;
      final detail = await _getJson('/subjects/-/topics/$id', refresh: true);
      _checkIdentity(identity);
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
    final username = _currentUsername;
    final author = Uri.tryParse(post.userUrl)?.pathSegments;
    return isAuthenticated &&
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
    _requireAuthentication();
    if (!canManagePost(topic, post)) throw const FormatException('只能编辑自己的内容');
    if (content.trim().isEmpty) throw const FormatException('正文不能为空');
    final area = topic.kind.apiArea!;
    if (post.isOriginal && topic.kind.isDiscussion) {
      final id = resolveTopicId(topic);
      if (id == null || title == null || title.trim().isEmpty) {
        throw const FormatException('请填写话题标题');
      }
      await _putJson(
        '/$area/-/topics/$id',
        data: {'title': title.trim(), 'content': content.trim()},
      );
    } else {
      final id = CommunityService.parseReplyId(post.id);
      if (id == null) throw const FormatException('无法识别回复编号');
      final resource = topic.kind.isDiscussion ? 'posts' : 'comments';
      await _putJson(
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
    _requireAuthentication();
    if (!canManagePost(topic, post)) throw const FormatException('只能删除自己的回复');
    if (post.isOriginal) throw const FormatException('请在官网删除整个话题');
    final id = CommunityService.parseReplyId(post.id);
    if (id == null) throw const FormatException('无法识别回复编号');
    final resource = topic.kind.isDiscussion ? 'posts' : 'comments';
    await _deleteJson('/${topic.kind.apiArea}/-/$resource/$id');
    _invalidateThread(topic);
  }

  void _invalidateThread(CommunityTopic topic) {
    _jsonCache.clear();
    _htmlCache.removeWhere(
      (key) => key.contains(topic.webUrl) || key.contains('/topic/'),
    );
  }

  Future<void> replyToTopic({
    required CommunityTopic topic,
    required String content,
    required String turnstileToken,
    int? replyTo,
  }) async {
    _requireAuthentication();
    final identity = _identityRevision;
    final area = topic.kind.apiArea;
    if (area == null) throw const FormatException('请在官网回复此类话题');
    final id = resolveTopicId(topic);
    if (id == null) {
      throw const FormatException('无法识别话题编号，请从话题列表重新打开后再试');
    }
    final trimmed = content.trim();
    if (trimmed.isEmpty) throw const FormatException('回复内容不能为空');
    final token = _requireTurnstileToken(turnstileToken);
    try {
      await _postJson(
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
      if (identity != _identityRevision) {
        throw const FormatException('账号已变化，请重新回复');
      }
      await _website.replyToGroupTopic(
        topicId: id,
        content: trimmed,
        replyTo: replyTo,
      );
    }
    _invalidateThread(topic);
  }

  /// Adds, changes, or removes the signed-in user's reaction on a reply.
  Future<void> updatePostReaction({
    required CommunityTopic topic,
    required CommunityPost post,
    required int? value,
  }) async {
    _requireAuthentication();
    if (!topic.kind.supportsReactions) {
      throw const FormatException('此类讨论暂不支持贴贴');
    }
    final area = topic.kind.apiArea!;
    final postId = CommunityService.parseReplyId(post.id);
    if (postId == null) throw const FormatException('无法识别回复编号');
    if (value != null && !BangumiReactions.accepts(value)) {
      throw const FormatException('不支持这个贴贴表情');
    }
    final resource = topic.kind.isDiscussion ? 'posts' : 'comments';
    final path = '/$area/-/$resource/$postId/like';
    if (value == null) {
      await _deleteJson(path);
    } else {
      await _putJson(path, data: {'value': value});
    }
    _invalidateThread(topic);
  }
}
