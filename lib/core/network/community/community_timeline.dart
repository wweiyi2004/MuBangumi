part of '../community_service.dart';

mixin _CommunityTimelineMixin on _CommunityServiceBase {
  Future<void> updateTimelineReaction(
    CommunityTimelineItem item,
    int? value,
  ) async {
    if (!item.isStatus || item.id <= 0) throw const FormatException('此动态不支持贴贴');
    if (value != null && !BangumiReactions.accepts(value)) {
      throw const FormatException('不支持这个贴贴表情');
    }
    await _nativeWrite(
      value == null ? 'DELETE' : 'PUT',
      '/timeline/${item.id}/like',
      data: value == null ? const {} : {'value': value},
    );
    _jsonCache.clear();
    await _removeTimelineSnapshots();
  }

  bool canDeleteTimeline(CommunityTimelineItem item) =>
      isAuthenticated &&
      _currentUsername != null &&
      item.user.username.toLowerCase() == _currentUsername!.toLowerCase();

  Future<void> deleteTimeline(CommunityTimelineItem item) async {
    if (item.id <= 0 || !canDeleteTimeline(item)) {
      throw const FormatException('只能删除自己的动态');
    }
    await _nativeWrite('DELETE', '/timeline/${item.id}');
    _jsonCache.clear();
    await _removeTimelineSnapshots();
  }

  Future<int?> findSubmittedTimeline({
    required String content,
    required DateTime? attemptedAt,
  }) async {
    _requireAuthentication();
    final identity = _identityRevision;
    final username = _requireCurrentUsername();
    final page = await loadFreshTimelinePage(
      CommunityTimelineMode.me,
      username: username,
      refresh: true,
    );
    _checkIdentity(identity);
    final (lower, upper) = _submissionMatchWindow(attemptedAt);
    final matches = page.items
        .where(
          (item) =>
              item.user.username.toLowerCase() == username.toLowerCase() &&
              !item.createdAt.toUtc().isBefore(lower) &&
              !item.createdAt.toUtc().isAfter(upper) &&
              item.content.replaceAll('\r\n', '\n').trim() ==
                  content.replaceAll('\r\n', '\n').trim(),
        )
        .toList();
    return matches.length == 1 ? matches.single.id : null;
  }

  Future<List<CommunityTimelineItem>?> readCachedTimeline(
    CommunityTimelineMode mode,
  ) async => (await readCachedTimelinePage(mode))?.items;

  Future<CommunityTimelinePageResult?> readCachedTimelinePage(
    CommunityTimelineMode mode,
  ) async {
    final json = await _readSnapshot('timeline:${mode.name}');
    final website = json?['html'];
    if (website is String) {
      try {
        return CommunityTimelineHtmlParser().parse(
          website,
          page: 1,
          owner: mode == CommunityTimelineMode.me
              ? _timelineOwner(_requireCurrentUsername())
              : null,
        );
      } catch (_) {
        return null;
      }
    }
    final data = json?['data'];
    if (data is! List) return null;
    return CommunityTimelinePageResult.api(decodeCachedTimeline(mode, data));
  }

  CommunityUser _timelineOwner(String owner) => CommunityUser(
    id: int.tryParse(owner) ?? 0,
    username: owner,
    nickname: owner == _currentUsername ? _currentNickname : owner,
    avatarUrl: owner == _currentUsername ? _currentAvatarUrl : '',
  );

  /// Website snapshots are authoritative; a lagging P1 fallback may only
  /// replace one when it actually carries a newer first event.
  Future<void> _writeTimelineSnapshot(
    CommunityTimelineMode mode,
    Map<String, dynamic> value, {
    required int identity,
    required int newest,
    required bool website,
  }) async {
    final key = 'timeline:${mode.name}';
    if (!website) {
      final existing = await _readSnapshot(key);
      final stored = existing?['newest'];
      if (existing?['html'] is String && stored is int && stored >= newest) {
        return;
      }
    }
    await _writeSnapshot(
      key,
      {...value, 'newest': newest},
      identity: identity,
      accountScoped: mode != CommunityTimelineMode.all,
    );
  }

  /// Cached own-timeline rows omit `user`; rebuild identity the same way
  /// [loadTimeline] does for a live `/users/{username}/timeline` response.
  @visibleForTesting
  List<CommunityTimelineItem> decodeCachedTimeline(
    CommunityTimelineMode mode,
    List<dynamic> data,
  ) => _p1Parser.parseTimeline(
    data,
    fallbackUsername: mode == CommunityTimelineMode.me
        ? _currentUsername
        : null,
    fallbackNickname: mode == CommunityTimelineMode.me
        ? _currentNickname
        : null,
    fallbackAvatarUrl: mode == CommunityTimelineMode.me
        ? _currentAvatarUrl
        : null,
  );

  /// Read the classic site first: P1 inboxes can remain days behind the site.
  /// On a failed first-page read, keep API data explicitly marked as stale.
  /// A website pagination failure must not jump into a different API history.
  Future<CommunityTimelinePageResult> loadFreshTimelinePage(
    CommunityTimelineMode mode, {
    String? username,
    int? until,
    int? websitePage,
    bool refresh = false,
  }) async {
    final identity = _identityRevision;
    final contentRevision = _contentRevision;
    void check() {
      _checkIdentity(identity);
      if (contentRevision != _contentRevision) {
        throw const FormatException('内容偏好已变化，请刷新动态');
      }
    }

    Future<List<CommunityTimelineItem>> api() =>
        username?.trim().isNotEmpty == true
        ? loadUserTimeline(
            username!,
            limit: 20,
            until: until,
            refresh: refresh,
          )
        : loadTimeline(mode, until: until, refresh: refresh);
    if (until != null) return CommunityTimelinePageResult.api(await api());
    try {
      final page = websitePage ?? 1;
      final owner = username?.trim().isNotEmpty == true
          ? username!.trim()
          : mode == CommunityTimelineMode.me
          ? _requireCurrentUsername()
          : null;
      final String source;
      if (owner == null && mode == CommunityTimelineMode.friends) {
        final guard = websiteSessionGuard;
        if (guard == null) {
          throw const _TimelineWebsiteLoginRequired('好友最新动态需要验证网页登录');
        }
        final session = await guard();
        check();
        source = await _website.fetchHtml(
          '/ajax/timeline?type=all&page=$page&ajax=1',
          session,
        );
        check();
        _website.checkLoginPage(source, session);
        final home = await _website.fetchHtml('/', session);
        check();
        _website.checkLoginPage(home, session);
        final signedIn = PmHtmlParser().parseSignedInUser(home);
        if (signedIn == null ||
            (signedIn != _currentUsername &&
                signedIn != '${session.verifiedUserId}')) {
          throw const _TimelineWebsiteLoginRequired('无法确认好友动态的网页登录身份，请重新验证');
        }
        final current = await guard();
        check();
        if (current.authenticationKey != session.authenticationKey) {
          throw const FormatException('网页登录已变化，请刷新好友动态');
        }
      } else {
        final path = owner == null
            ? '/timeline'
            : '/user/${Uri.encodeComponent(owner)}/timeline';
        source = await _getHtml(
          path,
          query: {'type': 'all', 'page': page},
          refresh: true,
        );
      }
      check();
      final parser = CommunityTimelineHtmlParser();
      final fragment = parser.extractTimeline(source);
      final result = parser.parse(
        fragment,
        page: page,
        owner: owner == null ? null : _timelineOwner(owner),
      );
      if (page == 1 && username?.trim().isNotEmpty != true) {
        try {
          await _writeTimelineSnapshot(
            mode,
            {'html': fragment},
            identity: identity,
            newest: result.items.firstOrNull?.id ?? 0,
            website: true,
          );
        } catch (_) {
          // A cache write failure must not discard a fresh website page.
        }
        check();
      }
      return result;
    } catch (error) {
      check();
      if (websitePage != null) rethrow;
      final items = await api();
      check();
      final loginRequired =
          error is _TimelineWebsiteLoginRequired ||
          error is WebsiteAccessException &&
              (error.status.requiresLogin ||
                  error.status == WebsiteAccessStatus.unverified);
      return CommunityTimelinePageResult.api(
        items,
        websiteLoginRequired: loginRequired,
        notice: '未能读取网站最新动态，当前内容可能滞后。${cleanErrorMessage(error)}',
      );
    }
  }

  Future<List<CommunityTimelineItem>> loadTimeline(
    CommunityTimelineMode mode, {
    int limit = 20,
    int? until,
    bool refresh = false,
  }) async {
    final identity = _identityRevision;
    final contentRevision = _contentRevision;
    final path = mode == CommunityTimelineMode.me
        ? '/users/${Uri.encodeComponent(_requireCurrentUsername())}/timeline'
        : '/timeline';
    final data = await _getJsonList(
      path,
      query: {
        if (mode != CommunityTimelineMode.me) 'mode': mode.name,
        'limit': limit,
        'until': ?until,
      },
      refresh: refresh,
    );
    if (identity != _identityRevision || contentRevision != _contentRevision) {
      throw const FormatException('账号或内容偏好已变化，请刷新动态');
    }
    if (until == null) {
      final first = data.firstOrNull;
      await _writeTimelineSnapshot(
        mode,
        {'data': data},
        identity: identity,
        newest: first is Map && first['id'] is int ? first['id'] as int : 0,
        website: false,
      );
      if (identity != _identityRevision ||
          contentRevision != _contentRevision) {
        await _removeTimelineSnapshots();
        throw const FormatException('账号或内容偏好已变化，请刷新动态');
      }
    }
    return decodeCachedTimeline(mode, data);
  }

  /// Public timeline for any username (user profile surface).
  Future<List<CommunityTimelineItem>> loadUserTimeline(
    String username, {
    int limit = 12,
    int? until,
    bool refresh = false,
    String? fallbackAvatarUrl,
    String? fallbackNickname,
  }) async {
    final identity = _identityRevision;
    final contentRevision = _contentRevision;
    final value = username.trim();
    if (value.isEmpty) return const [];
    final data = await _getJsonList(
      '/users/${Uri.encodeComponent(value)}/timeline',
      query: {'limit': limit.clamp(1, 30), 'until': ?until},
      refresh: refresh,
    );
    if (identity != _identityRevision || contentRevision != _contentRevision) {
      throw const FormatException('账号或内容偏好已变化，请刷新动态');
    }
    return _p1Parser.parseTimeline(
      data,
      fallbackUsername: value,
      fallbackNickname: fallbackNickname,
      fallbackAvatarUrl: fallbackAvatarUrl,
    );
  }

  Future<List<CommunityTimelineReply>> loadTimelineReplies(
    int timelineId, {
    bool refresh = false,
  }) async => _p1Parser.parseTimelineReplies(
    await _getJsonList('/timeline/$timelineId/replies', refresh: refresh),
  );

  Future<void> postTimeline({
    required String content,
    required String turnstileToken,
  }) async {
    _requireAuthentication();
    await _postJson(
      '/timeline',
      data: {
        'content': content,
        'turnstileToken': _requireTurnstileToken(turnstileToken),
      },
    );
  }

  Future<void> replyToTimeline({
    required int timelineId,
    required String content,
    required String turnstileToken,
    int? replyTo,
  }) async {
    _requireAuthentication();
    await _postJson(
      '/timeline/$timelineId/replies',
      data: {
        'content': content,
        'turnstileToken': _requireTurnstileToken(turnstileToken),
        'replyTo': ?replyTo,
      },
    );
  }
}

/// Friends timeline fallback that the user resolves by verifying web login.
class _TimelineWebsiteLoginRequired implements Exception {
  const _TimelineWebsiteLoginRequired(this.message);
  final String message;
  @override
  String toString() => message;
}
