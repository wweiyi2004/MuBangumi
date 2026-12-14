part of '../community_service.dart';

mixin _CommunityGroupsMixin on _CommunityServiceBase {
  /// A website membership operation must not reuse a pre-operation API read.
  void invalidateGroupMembership() {
    _groupMembershipRevision++;
    _jsonCache.removeWhere((key) => key.startsWith('/groups'));
    _htmlCache.removeWhere((key) => key.contains('/group'));
  }

  Future<CommunityPageResult<CommunityGroup>?> readCachedGroups(
    CommunityGroupMode mode,
    CommunityGroupSort sort,
  ) async {
    if (mode.requiresLogin && !isAuthenticated) return null;
    final context = _groupContext;
    final json = await _readSnapshot('groups:${mode.name}:${sort.name}');
    if (json == null ||
        context != _groupContext ||
        (mode.requiresLogin && !isAuthenticated)) {
      return null;
    }
    return CommunityPageResult(
      data: _p1Parser.parseGroups(json),
      total: _communityPageTotal(json),
      rawCount: (json['data'] as List?)?.length ?? 0,
    );
  }

  Future<CommunityPageResult<CommunityGroup>> loadGroupPage({
    CommunityGroupMode mode = CommunityGroupMode.all,
    CommunityGroupSort sort = CommunityGroupSort.members,
    int limit = 20,
    int offset = 0,
    bool refresh = false,
  }) async {
    if (mode.requiresLogin) _requireAuthentication();
    final identity = _identityRevision;
    final context = _groupContext;
    final json = await _getJson(
      '/groups',
      query: {
        'mode': mode.name,
        'sort': sort.name,
        'limit': limit,
        'offset': offset,
      },
      refresh: refresh,
    );
    _checkGroupContext(context);
    if (mode.requiresLogin) _requireAuthentication();
    if (offset == 0) {
      await _writeSnapshot(
        'groups:${mode.name}:${sort.name}',
        json,
        identity: identity,
        accountScoped: mode.requiresLogin,
      );
    }
    _checkGroupContext(context);
    if (mode.requiresLogin) _requireAuthentication();
    return CommunityPageResult(
      data: _p1Parser.parseGroups(json),
      total: _communityPageTotal(json),
      rawCount: (json['data'] as List?)?.length ?? 0,
    );
  }

  Future<CommunityGroupDetail?> readCachedGroupDetail(String slug) async {
    final context = _groupContext;
    final bundle = await _readSnapshot('group:$slug');
    if (bundle == null || context != _groupContext) return null;
    return _parseGroupBundle(bundle);
  }

  Future<CommunityGroupDetail> loadGroupPreview(String slug) async {
    final context = _groupContext;
    final json = await _getJson(
      '/groups/${Uri.encodeComponent(slug)}',
      refresh: true,
    );
    _checkGroupContext(context);
    return _p1Parser.parseGroupDetail(json);
  }

  Future<CommunityPageResult<CommunityTopic>> loadGroupTopics(
    String slug, {
    int offset = 0,
    int limit = 20,
    bool refresh = false,
  }) async {
    final context = _groupContext;
    final page = await _getJson(
      '/groups/${Uri.encodeComponent(slug)}/topics',
      query: {'limit': limit.clamp(1, 100), 'offset': offset},
      refresh: refresh,
    );
    _checkGroupContext(context);
    return CommunityPageResult(
      data: _p1Parser.parseGroupTopics(page),
      total: _communityPageTotal(page),
      rawCount: (page['data'] as List?)?.length ?? 0,
    );
  }

  Future<CommunityPageResult<CommunityUser>> loadGroupMembers(
    String slug, {
    int offset = 0,
    int limit = 20,
    int? role,
    bool refresh = false,
  }) async {
    final context = _groupContext;
    final page = await _getJson(
      '/groups/${Uri.encodeComponent(slug)}/members',
      query: {'limit': limit.clamp(1, 100), 'offset': offset, 'role': ?role},
      refresh: refresh,
    );
    _checkGroupContext(context);
    return CommunityPageResult(
      data: _p1Parser.parseMembers(page),
      total: _communityPageTotal(page),
      rawCount: (page['data'] as List?)?.length ?? 0,
    );
  }

  Future<CommunityGroupDetail> loadGroupDetail(
    String slug, {
    bool refresh = false,
  }) async {
    final identity = _identityRevision;
    final context = _groupContext;
    final encoded = Uri.encodeComponent(slug);
    Future<Map<String, dynamic>?> optionalPage(
      String path,
      Map<String, dynamic> query,
    ) async {
      try {
        final page = await _getJson(
          path,
          query: query,
          refresh: refresh,
        ).timeout(const Duration(seconds: 12));
        return page['data'] is List ? page : null;
      } catch (_) {
        return null;
      }
    }

    final values = await Future.wait([
      _getJson('/groups/$encoded', refresh: refresh),
      optionalPage('/groups/$encoded/members', {
        'role': CommunityGroupRole.member.value,
        'limit': 20,
        'offset': 0,
      }),
      optionalPage('/groups/$encoded/members', {
        'role': CommunityGroupRole.creator.value,
        'limit': 10,
        'offset': 0,
      }),
      optionalPage('/groups/$encoded/members', {
        'role': CommunityGroupRole.moderator.value,
        'limit': 10,
        'offset': 0,
      }),
      optionalPage('/groups/$encoded/topics', const {'limit': 20, 'offset': 0}),
    ]);
    _checkGroupContext(context);
    final bundle = <String, dynamic>{
      'group': values[0],
      'members': values[1],
      'moderators': {
        'data': [
          ...jsonList(values[2]?['data']),
          ...jsonList(values[3]?['data']),
        ],
      },
      'topics': values[4],
      'unavailable_sections': [
        if (values[1] == null) CommunityGroupSection.members.name,
        if (values[2] == null || values[3] == null)
          CommunityGroupSection.moderators.name,
        if (values[4] == null) CommunityGroupSection.topics.name,
      ],
    };
    await _writeSnapshot(
      'group:$slug',
      bundle,
      identity: identity,
      accountScoped: true,
    );
    _checkGroupContext(context);
    return _parseGroupBundle(bundle);
  }

  CommunityGroupDetail _parseGroupBundle(Map<String, dynamic> bundle) {
    final group = jsonMapOrNull(bundle['group']);
    if (group == null) throw const FormatException('小组缓存损坏');
    final unavailable = jsonList(bundle['unavailable_sections']);
    return _p1Parser.parseGroupDetail(
      group,
      membersPage: jsonMapOrNull(bundle['members']),
      moderatorsPage: jsonMapOrNull(bundle['moderators']),
      topicsPage: jsonMapOrNull(bundle['topics']),
      unavailableSections: {
        for (final section in CommunityGroupSection.values)
          if (unavailable.contains(section.name)) section,
      },
    );
  }

  // --- Group topic publication ---

  Future<CommunityTopic> createGroupTopic({
    required String slug,
    required String title,
    required String content,
    required String turnstileToken,
  }) async {
    _requireAuthentication();
    final identity = _identityRevision;
    final trimmedTitle = title.trim();
    final trimmedContent = content.trim();
    if (trimmedTitle.isEmpty) throw const FormatException('标题不能为空');
    if (trimmedContent.isEmpty) throw const FormatException('正文不能为空');
    final token = _requireTurnstileToken(turnstileToken);
    final encoded = Uri.encodeComponent(slug);
    int? topicId;
    try {
      final result = await _writes.send(
        'POST',
        '/groups/$encoded/topics',
        data: {
          'title': trimmedTitle,
          'content': trimmedContent,
          'turnstileToken': token,
        },
      );
      topicId = parseCreatedCommunityTopicId(result);
      if (topicId == null) throw const CommunitySubmissionUncertain();
    } on DioException catch (error) {
      if (_isPrivateGroupError(error)) {
        if (identity != _identityRevision) {
          throw const FormatException('账号已变化，请重新发起讨论');
        }
        topicId = await _website.createGroupTopic(
          slug: slug,
          title: trimmedTitle,
          content: trimmedContent,
        );
      } else if (_responseIsBangumiInternalError(error)) {
        // A 500 can follow a committed write. Read-back cannot prove absence.
        if (identity != _identityRevision) {
          throw const FormatException('账号已变化，请重新发起讨论');
        }
        final existing = await _findExistingGroupTopic(
          slug: slug,
          title: trimmedTitle,
          content: trimmedContent,
        );
        if (existing == null) {
          throw const CommunitySubmissionUncertain(
            '帖子可能已发布，请先核对结果；暂未找到记录不会自动重发',
          );
        }
        topicId = existing.id;
      } else if (error.response == null ||
          (error.response?.statusCode ?? 0) >= 500) {
        throw const CommunitySubmissionUncertain('提交结果暂未确认，请先核对结果，避免重复发送');
      } else {
        throw CommunitySubmissionRejected(communityPostErrorMessage(error));
      }
    }
    _jsonCache.removeWhere(
      (key) => key.contains('/groups/$encoded') || key.contains('/topics'),
    );
    return createdGroupTopic(slug: slug, title: trimmedTitle, id: topicId);
  }

  Future<CommunityTopic?> _findExistingGroupTopic({
    required String slug,
    required String title,
    required String content,
  }) async {
    try {
      return await findSubmittedGroupTopic(
        slug: slug,
        title: title,
        content: content,
        attemptedAt: DateTime.now().toUtc(),
      );
    } on FormatException catch (error) {
      if (error.message.contains('账号已变化')) rethrow;
      throw const CommunitySubmissionUncertain(
        '发帖结果未知，暂时无法核对，请先查看已发表话题，避免重复发送',
      );
    } catch (_) {
      throw const CommunitySubmissionUncertain(
        '发帖结果未知，暂时无法核对，请先查看已发表话题，避免重复发送',
      );
    }
  }

  bool _responseIsBangumiInternalError(DioException error) {
    if ((error.response?.statusCode ?? 0) < 500) return false;
    final data = error.response?.data;
    if (data is Map) {
      return isBangumiInternalError(
        data['message'] ?? data['error'] ?? data['description'] ?? '',
      );
    }
    return data is String && isBangumiInternalError(data);
  }

  CommunityTopic createdGroupTopic({
    required String slug,
    required String title,
    required int id,
  }) => CommunityTopic(
    id: id,
    kind: CommunityTopicKind.group,
    title: title,
    url: 'https://bgm.tv/rakuen/topic/group/$id',
    webUrl: 'https://bgm.tv/group/topic/$id',
    sourceUrl: 'https://bgm.tv/group/${Uri.encodeComponent(slug)}',
  );

  /// Read-only reconciliation. A missing match is inconclusive (moderation,
  /// indexing delay, or an older page), never permission to replay the POST.
  Future<CommunityTopic?> findSubmittedGroupTopic({
    required String slug,
    required String title,
    required String content,
    required DateTime? attemptedAt,
  }) async {
    _requireAuthentication();
    final identity = _identityRevision;
    final username = _currentUsername;
    if (username == null) throw const FormatException('请先确认当前账号');
    void guard() {
      if (identity != _identityRevision ||
          !isAuthenticated ||
          username != _currentUsername) {
        throw const FormatException('账号已变化，请返回原账号核对发帖结果');
      }
    }

    String normalize(String value) => value.replaceAll('\r\n', '\n').trim();
    final (lower, upper) = _submissionMatchWindow(attemptedAt);
    bool matches(Map value) {
      final creator = value['creator'];
      final seconds = value['createdAt'];
      final created = seconds is num
          ? DateTime.fromMillisecondsSinceEpoch(
              (seconds * 1000).round(),
              isUtc: true,
            )
          : null;
      return creator is Map &&
          creator['username']?.toString().toLowerCase() ==
              username.toLowerCase() &&
          value['title'] == title.trim() &&
          created != null &&
          !created.isBefore(lower) &&
          !created.isAfter(upper);
    }

    final found = <int>{};
    var inspected = 0;
    for (var offset = 0; offset < 100; offset += 50) {
      guard();
      final page = await _getJson(
        '/groups/-/topics',
        query: {'mode': 'created', 'limit': 50, 'offset': offset},
        refresh: true,
      );
      guard();
      final rows = page['data'];
      if (rows is! List) throw const FormatException('无法读取已发表话题，请稍后核对');
      for (final row in rows.whereType<Map>()) {
        final id = parseCreatedCommunityTopicId(row);
        if (id == null || !matches(row)) continue;
        if (++inspected > 5) return null;
        final detail = await _getJson('/groups/-/topics/$id', refresh: true);
        guard();
        final group = detail['group'];
        final replies = detail['replies'];
        if (!matches(detail) ||
            group is! Map ||
            group['name'] != slug ||
            replies is! List ||
            replies.isEmpty ||
            replies.first is! Map) {
          continue;
        }
        final original = replies.first as Map;
        final author = original['creator'];
        if (author is Map &&
            author['username']?.toString().toLowerCase() ==
                username.toLowerCase() &&
            original['content'] is String &&
            normalize(original['content'] as String) == normalize(content)) {
          found.add(id);
        }
      }
      if (rows.length < 50) break;
    }
    guard();
    return found.length == 1
        ? createdGroupTopic(slug: slug, title: title.trim(), id: found.single)
        : null;
  }
}
