import '../../../models/community_models.dart';
import '../../auth/website_identity.dart';
import '../bangumi_smiles.dart';
import '../community_p1_parser.dart';
import '../community_timeline_html_parser.dart';
import '../pm_html_parser.dart';
import 'community_account.dart';
import 'community_requests.dart';
import 'community_snapshots.dart';

class CommunityTimeline {
  CommunityTimeline({
    required this._account,
    required this._requests,
    required this._snapshots,
    required this._p1Parser,
    required this._canDeleteTimeline,
    required this._decodeCachedTimeline,
    required this._loadFreshTimelinePage,
    required this._loadTimeline,
    required this._loadUserTimeline,
  });

  final CommunityAccount _account;
  final CommunityRequests _requests;
  final CommunitySnapshots _snapshots;
  final CommunityP1Parser _p1Parser;
  final bool Function(CommunityTimelineItem) _canDeleteTimeline;
  final List<CommunityTimelineItem> Function(
    CommunityTimelineMode,
    List<dynamic>,
  )
  _decodeCachedTimeline;
  final Future<CommunityTimelinePageResult> Function(
    CommunityTimelineMode, {
    required String username,
    required bool refresh,
  })
  _loadFreshTimelinePage;
  final Future<List<CommunityTimelineItem>> Function(
    CommunityTimelineMode, {
    required int? until,
    required bool refresh,
  })
  _loadTimeline;
  final Future<List<CommunityTimelineItem>> Function(
    String, {
    required int limit,
    required int? until,
    required bool refresh,
  })
  _loadUserTimeline;

  Future<void> updateTimelineReaction(
    CommunityTimelineItem item,
    int? value,
  ) async {
    if (!item.isStatus || item.id <= 0) throw const FormatException('此动态不支持贴贴');
    if (value != null && !BangumiReactions.accepts(value)) {
      throw const FormatException('不支持这个贴贴表情');
    }
    await _requests.nativeWrite(
      value == null ? 'DELETE' : 'PUT',
      '/timeline/${item.id}/like',
      data: value == null ? const {} : {'value': value},
    );
    _requests.clearJson();
    await _snapshots.removeTimeline();
  }

  bool canDeleteTimeline(CommunityTimelineItem item) =>
      _account.isAuthenticated &&
      _account.username != null &&
      item.user.username.toLowerCase() == _account.username!.toLowerCase();

  Future<void> deleteTimeline(CommunityTimelineItem item) async {
    if (item.id <= 0 || !_canDeleteTimeline(item)) {
      throw const FormatException('只能删除自己的动态');
    }
    await _requests.nativeWrite('DELETE', '/timeline/${item.id}');
    _requests.clearJson();
    await _snapshots.removeTimeline();
  }

  Future<int?> findSubmittedTimeline({
    required String content,
    required DateTime? attemptedAt,
  }) async {
    _account.requireAuthentication();
    final identity = _account.identityRevision;
    final username = _account.requireCurrentUsername();
    final page = await _loadFreshTimelinePage(
      CommunityTimelineMode.me,
      username: username,
      refresh: true,
    );
    _account.checkIdentity(identity);
    final moment = attemptedAt?.toUtc() ?? DateTime.now().toUtc();
    final lower = attemptedAt == null
        ? moment.subtract(const Duration(hours: 24))
        : moment.subtract(const Duration(seconds: 5));
    final upper = moment.add(const Duration(minutes: 5));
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
  ) async => (await _readCachedTimelinePage(mode))?.items;

  Future<CommunityTimelinePageResult?> readCachedTimelinePage(
    CommunityTimelineMode mode,
  ) => _readCachedTimelinePage(mode);

  Future<CommunityTimelinePageResult?> _readCachedTimelinePage(
    CommunityTimelineMode mode,
  ) async {
    final json = await _snapshots.read('timeline:${mode.name}');
    final website = json?['html'];
    if (website is String) {
      try {
        return CommunityTimelineHtmlParser().parse(
          website,
          page: 1,
          owner: mode == CommunityTimelineMode.me
              ? _timelineOwner(_account.requireCurrentUsername())
              : null,
        );
      } catch (_) {
        return null;
      }
    }
    final data = json?['data'];
    if (data is! List) return null;
    return CommunityTimelinePageResult.api(_decodeCachedTimeline(mode, data));
  }

  CommunityUser _timelineOwner(String owner) => CommunityUser(
    id: int.tryParse(owner) ?? 0,
    username: owner,
    nickname: owner == _account.username ? _account.nickname : owner,
    avatarUrl: owner == _account.username ? _account.avatarUrl : '',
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
      final existing = await _snapshots.read(key);
      final stored = existing?['newest'];
      if (existing?['html'] is String && stored is int && stored >= newest) {
        return;
      }
    }
    await _snapshots.write(
      key,
      {...value, 'newest': newest},
      identity: identity,
      accountScoped: mode != CommunityTimelineMode.all,
    );
  }

  /// Cached own-timeline rows omit `user`; rebuild identity the same way
  /// [loadTimeline] does for a live `/users/{username}/timeline` response.
  List<CommunityTimelineItem> decodeCachedTimeline(
    CommunityTimelineMode mode,
    List<dynamic> data,
  ) {
    return _p1Parser.parseTimeline(
      data,
      fallbackUsername: mode == CommunityTimelineMode.me
          ? _account.username
          : null,
      fallbackNickname: mode == CommunityTimelineMode.me
          ? _account.nickname
          : null,
      fallbackAvatarUrl: mode == CommunityTimelineMode.me
          ? _account.avatarUrl
          : null,
    );
  }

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
    final identity = _account.identityRevision;
    final contentRevision = _account.contentRevision;
    void check() {
      _account.checkIdentity(identity);
      if (contentRevision != _account.contentRevision) {
        throw const FormatException('内容偏好已变化，请刷新动态');
      }
    }

    Future<List<CommunityTimelineItem>> api() =>
        username?.trim().isNotEmpty == true
        ? _loadUserTimeline(
            username!,
            limit: 20,
            until: until,
            refresh: refresh,
          )
        : _loadTimeline(mode, until: until, refresh: refresh);
    // Existing notification links and API fallback pagination use ID cursors.
    if (until != null) return CommunityTimelinePageResult.api(await api());
    try {
      final page = websitePage ?? 1;
      final owner = username?.trim().isNotEmpty == true
          ? username!.trim()
          : mode == CommunityTimelineMode.me
          ? _account.requireCurrentUsername()
          : null;
      final String source;
      if (owner == null && mode == CommunityTimelineMode.friends) {
        // Never send an unverified stored cookie, or treat the anonymous
        // homepage's all-site feed as the signed-in user's friends.
        final guard = _account.websiteSessionGuard;
        if (guard == null) {
          throw const _TimelineWebsiteLoginRequired('好友最新动态需要验证网页登录');
        }
        final session = await guard();
        check();
        source = await _requests.website.fetchHtml(
          '/ajax/timeline?type=all&page=$page&ajax=1',
          session,
        );
        check();
        _requests.website.checkLoginPage(source, session);
        // The AJAX endpoint silently serves the public feed for expired
        // cookies. Verify account chrome after reading it, on every page.
        final home = await _requests.website.fetchHtml('/', session);
        check();
        _requests.website.checkLoginPage(home, session);
        final signedIn = PmHtmlParser().parseSignedInUser(home);
        if (signedIn == null ||
            (signedIn != _account.username &&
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
        source = await _requests.getHtml(
          path,
          query: {'type': 'all', 'page': page},
          // Offset pages shift when new events arrive; never reuse an older
          // page 2 beneath a fresh page 1.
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
      // Restore the website's first page on the next launch, rather than the
      // last (possibly days-old) P1 fallback.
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
        notice:
            '未能读取网站最新动态，当前内容可能滞后。${error.toString().replaceFirst('Exception: ', '')}',
      );
    }
  }

  Future<List<CommunityTimelineItem>> loadTimeline(
    CommunityTimelineMode mode, {
    int limit = 20,
    int? until,
    bool refresh = false,
  }) async {
    final identity = _account.identityRevision;
    final contentRevision = _account.contentRevision;
    final path = mode == CommunityTimelineMode.me
        ? '/users/${Uri.encodeComponent(_account.requireCurrentUsername())}/timeline'
        : '/timeline';
    final data = await _requests.getJsonList(
      path,
      query: {
        if (mode != CommunityTimelineMode.me) 'mode': mode.name,
        'limit': limit,
        'until': ?until,
      },
      refresh: refresh,
    );
    if (identity != _account.identityRevision ||
        contentRevision != _account.contentRevision) {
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
      if (identity != _account.identityRevision ||
          contentRevision != _account.contentRevision) {
        await _snapshots.removeTimeline();
        throw const FormatException('账号或内容偏好已变化，请刷新动态');
      }
    }
    return _decodeCachedTimeline(mode, data);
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
    final identity = _account.identityRevision;
    final contentRevision = _account.contentRevision;
    final value = username.trim();
    if (value.isEmpty) return const [];
    final data = await _requests.getJsonList(
      '/users/${Uri.encodeComponent(value)}/timeline',
      query: {'limit': limit.clamp(1, 30), 'until': ?until},
      refresh: refresh,
    );
    if (identity != _account.identityRevision ||
        contentRevision != _account.contentRevision) {
      throw const FormatException('账号或内容偏好已变化，请刷新动态');
    }
    // Same shape as the own-timeline endpoint: no `user` object per item.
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
  }) async {
    final data = await _requests.getJsonList(
      '/timeline/$timelineId/replies',
      refresh: refresh,
    );
    return _p1Parser.parseTimelineReplies(data);
  }

  Future<void> postTimeline({
    required String content,
    required String turnstileToken,
  }) async {
    _account.requireAuthentication();
    final token = requireCommunityTurnstileToken(turnstileToken);
    await _requests.postJson(
      '/timeline',
      data: {'content': content, 'turnstileToken': token},
    );
  }

  Future<void> replyToTimeline({
    required int timelineId,
    required String content,
    required String turnstileToken,
    int? replyTo,
  }) async {
    _account.requireAuthentication();
    final token = requireCommunityTurnstileToken(turnstileToken);
    await _requests.postJson(
      '/timeline/$timelineId/replies',
      data: {'content': content, 'turnstileToken': token, 'replyTo': ?replyTo},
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
