part of '../community_service.dart';

mixin _CommunityContentMixin on _CommunityServiceBase {
  // --- Account content preferences ---

  Future<AccountContentPreferences> loadContentPreferences() async {
    _requireAuthentication();
    final identity = _identityRevision;
    // Account settings must never be inferred from a stale content cache.
    final json = await _fetchP1<Map<String, dynamic>>('/privacy');
    if (identity != _identityRevision || !isAuthenticated) {
      throw const FormatException('登录账号已变化，请重新读取设置');
    }
    return AccountContentPreferences.fromJson(json);
  }

  Future<AccountContentPreferences> setNsfwPreference(bool enabled) async {
    final identity = _identityRevision;
    final response = await _nativeWrite(
      'PATCH',
      '/privacy',
      data: {
        'preferences': {'showNsfwSubject': enabled},
      },
      accountPreferences: true,
    );
    if (identity != _identityRevision || !isAuthenticated) {
      throw const FormatException('登录账号已变化，请重新读取设置');
    }
    await refreshContentAfterPreferenceChange();
    if (identity != _identityRevision || !isAuthenticated) {
      throw const FormatException('登录账号已变化，请重新读取设置');
    }
    if (response is! Map) {
      throw const FormatException('设置提交后未收到完整结果，请重新读取');
    }
    return AccountContentPreferences.fromJson(
      Map<String, dynamic>.from(response),
    );
  }

  // --- Bangumi indexes ---

  Future<CommunityPageResult<BangumiIndex>> loadIndexes({
    BangumiIndexMode mode = BangumiIndexMode.hot,
    String? username,
    int offset = 0,
    int limit = 24,
    bool refresh = false,
  }) async {
    final personal =
        mode == BangumiIndexMode.created || mode == BangumiIndexMode.collected;
    final owner = username?.trim() ?? _currentUsername;
    if (personal && (owner == null || owner.isEmpty)) {
      throw const FormatException('请先登录后查看自己的番剧单');
    }
    final path = personal
        ? '/users/${Uri.encodeComponent(owner!)}/${mode == BangumiIndexMode.created ? 'indexes' : 'collections/indexes'}'
        : '/indexes';
    final page = await _getJson(
      path,
      query: {
        'offset': offset,
        'limit': limit.clamp(1, 100),
        if (!personal) 'order': mode == BangumiIndexMode.hot ? 'hot' : 'latest',
      },
      refresh: refresh,
    );
    final rows = jsonList(page['data']).whereType<Map>().toList();
    return CommunityPageResult(
      data: [
        for (final row in rows)
          BangumiIndex.fromJson(Map<String, dynamic>.from(row)),
      ],
      total: _communityPageTotal(page),
      rawCount: rows.length,
    );
  }

  Future<BangumiIndex> loadIndex(int id, {bool refresh = false}) async {
    if (id <= 0) throw const FormatException('目录编号无效');
    return BangumiIndex.fromJson(
      await _getJson('/indexes/$id', refresh: refresh),
    );
  }

  Future<CommunityPageResult<BangumiIndexEntry>> loadIndexEntries(
    int id, {
    int offset = 0,
    int limit = 24,
    bool animeOnly = true,
    bool refresh = false,
  }) async {
    final page = await _getJson(
      '/indexes/$id/related',
      query: {
        'cat': 0,
        if (animeOnly) 'type': 2,
        'offset': offset,
        'limit': limit.clamp(1, 100),
      },
      refresh: refresh,
    );
    final rows = jsonList(page['data']).whereType<Map>().toList();
    return CommunityPageResult(
      data: [
        for (final row in rows)
          BangumiIndexEntry.fromJson(Map<String, dynamic>.from(row)),
      ],
      total: _communityPageTotal(page),
      rawCount: rows.length,
    );
  }

  Future<int> saveIndex({
    BangumiIndex? original,
    required String title,
    required String description,
    required bool isPrivate,
  }) async {
    _requireAuthentication();
    if (title.trim().isEmpty || title.trim().runes.length > 80) {
      throw const FormatException('目录标题需为 1 至 80 个字');
    }
    final data = {
      'title': title.trim(),
      'desc': description,
      'private': isPrivate,
    };
    if (original != null) {
      await _nativeWrite('PATCH', '/indexes/${original.id}', data: data);
      _jsonCache.clear();
      return original.id;
    }
    final result = await _postJson('/indexes', data: data);
    final id = result is Map ? (result['id'] as num?)?.toInt() : null;
    if (id == null || id <= 0) throw const CommunitySubmissionUncertain();
    _jsonCache.clear();
    return id;
  }

  Future<void> collectIndex(int id, bool collected) async {
    await _nativeWrite(
      collected ? 'PUT' : 'DELETE',
      '/collections/indexes/$id',
    );
    _jsonCache.clear();
  }

  Future<void> addIndexSubject(
    int id,
    int subjectId, {
    String comment = '',
  }) async {
    final identity = _identityRevision;
    final page = await _getJson(
      '/indexes/$id/related',
      query: const {'limit': 1, 'offset': 0},
    );
    var order = 0;
    final total = _communityPageTotal(page);
    if (total > 0) {
      final last = await _getJson(
        '/indexes/$id/related',
        query: {'limit': 1, 'offset': total - 1},
      );
      final rows = jsonList(last['data']);
      if (rows.isNotEmpty && rows.last is Map) {
        order = ((rows.last as Map)['order'] as num?)?.toInt() ?? 0;
      }
      order++;
    }
    _checkIdentity(identity);
    await _nativeWrite(
      'PUT',
      '/indexes/$id/related',
      data: {'cat': 0, 'sid': subjectId, 'order': order, 'comment': comment},
    );
    _jsonCache.clear();
  }

  Future<void> updateIndexEntry(
    int id,
    BangumiIndexEntry entry, {
    required int order,
    required String comment,
  }) async {
    await _nativeWrite(
      'PATCH',
      '/indexes/$id/related/${entry.id}',
      data: {'order': order, 'comment': comment},
    );
    _jsonCache.clear();
  }

  Future<void> removeIndexEntry(int id, int entryId) async {
    await _nativeWrite('DELETE', '/indexes/$id/related/$entryId');
    _jsonCache.clear();
  }

  Future<void> deleteIndex(int id) async {
    await _nativeWrite('DELETE', '/indexes/$id');
    _jsonCache.clear();
  }

  // --- Mono collections ---

  String _monoArea(CommunityTimelineTargetKind kind) => switch (kind) {
    CommunityTimelineTargetKind.character => 'characters',
    CommunityTimelineTargetKind.person => 'persons',
    _ => throw const FormatException('不是人物或角色'),
  };

  Future<CommunityMonoCollection> loadMonoCollection(
    CommunityTimelineTargetKind kind,
    int id, {
    bool refresh = false,
  }) async {
    _requireAuthentication();
    if (id <= 0) throw const FormatException('编号无效');
    final json = await _getJson('/${_monoArea(kind)}/$id', refresh: refresh);
    return CommunityMonoCollection(
      collected: (json['collectedAt'] as num? ?? 0) > 0,
      count: (json['collects'] as num? ?? 0).toInt(),
    );
  }

  Future<void> setMonoCollection(
    CommunityTimelineTargetKind kind,
    int id, {
    required bool collected,
  }) async {
    if (id <= 0) throw const FormatException('编号无效');
    await _nativeWrite(
      collected ? 'PUT' : 'DELETE',
      '/collections/${_monoArea(kind)}/$id',
    );
    _jsonCache.clear();
    await _removeTimelineSnapshots();
  }

  // --- Blogs ---

  Future<CommunityPageResult<CommunityBlog>> loadUserBlogs(
    String username, {
    int offset = 0,
    int limit = 20,
    bool refresh = false,
  }) async {
    final name = username.trim();
    if (name.isEmpty) throw const FormatException('用户名不能为空');
    final page = await _getJson(
      '/users/${Uri.encodeComponent(name)}/blogs',
      query: {'offset': offset, 'limit': limit.clamp(1, 100)},
      refresh: refresh,
    );
    final rows = jsonList(page['data']);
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
      total: _communityPageTotal(page),
      rawCount: rows.length,
    );
  }

  Future<CommunityBlog> loadBlog(int id, {bool refresh = false}) async {
    if (id <= 0) throw const FormatException('日志编号无效');
    return _p1Parser.parseBlog(await _getJson('/blogs/$id', refresh: refresh));
  }

  bool canEditBlog(CommunityBlog blog) =>
      isAuthenticated &&
      _currentUsername != null &&
      blog.user.username.toLowerCase() == _currentUsername!.toLowerCase();

  Future<void> saveBlog({
    CommunityBlog? original,
    required String title,
    required String content,
    required List<String> tags,
    required bool isPublic,
    String? turnstileToken,
  }) async {
    _requireAuthentication();
    final identity = _identityRevision;
    void guard() {
      if (identity != _identityRevision || !isAuthenticated) {
        throw const CommunitySubmissionUncertain('登录已变化，请返回原账号核对日志提交结果，避免重复发布');
      }
    }

    if (title.trim().isEmpty || title.trim().runes.length > 80) {
      throw const FormatException('标题需为 1 至 80 个字');
    }
    if (content.trim().isEmpty || content.trim().runes.length > 100000) {
      throw const FormatException('正文需为 1 至 100000 个字');
    }
    if (original != null && !canEditBlog(original)) {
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
      if (original == null)
        'turnstileToken': _requireTurnstileToken(turnstileToken ?? ''),
    };
    // Omitting subjectIDs preserves existing associations on PATCH.
    try {
      await _nativeWrite(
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
    _jsonCache.clear();
    await _removeTimelineSnapshots();
    guard();
  }

  Future<bool> _ownBlogWasJustCreated(String title, String content) async {
    final username = _currentUsername;
    if (username == null) throw const FormatException('请先确认当前账号');
    final page = await loadUserBlogs(username, limit: 5, refresh: true);
    final earliest = DateTime.now().toUtc().subtract(
      const Duration(minutes: 3),
    );
    var matches = 0;
    for (final blog in page.data.where((blog) => blog.title == title).take(3)) {
      final detail = await loadBlog(blog.id, refresh: true);
      final created = detail.createdAt?.toUtc();
      if (created == null || created.isBefore(earliest)) continue;
      if (detail.content.trim() == content) matches++;
    }
    return matches == 1;
  }
}
