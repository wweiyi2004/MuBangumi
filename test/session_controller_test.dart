import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/core/auth/bangumi_oauth.dart';
import 'package:mubangumi/core/auth/website_session.dart';
import 'package:mubangumi/core/auth/website_identity.dart';
import 'package:mubangumi/core/network/bangumi_api.dart';
import 'package:mubangumi/core/network/bangumi_endpoints.dart';
import 'package:mubangumi/core/storage/bangumi_sync_store.dart';
import 'package:mubangumi/core/storage/snapshot_cache.dart';
import 'package:mubangumi/core/storage/token_store.dart';
import 'package:mubangumi/models/bangumi_models.dart';
import 'package:mubangumi/models/episode_edit.dart';
import 'package:mubangumi/state/session_controller.dart';

void main() {
  const config = OAuthConfig(clientId: 'client', clientSecret: 'secret');

  SessionController buildController({
    required TokenStore store,
    required BangumiOAuth oauth,
    BangumiApi? api,
    SnapshotCache? snapshotCache,
    BangumiSyncStore? syncStore,
    WebsiteSessionStore? websiteSessionStore,
  }) => SessionController(
    api ?? _FakeBangumiApi(),
    oauth,
    store,
    snapshotCache: snapshotCache ?? _MemorySnapshotCache(),
    syncStore: syncStore ?? _MemorySyncStore(),
    websiteSessionStore: websiteSessionStore ?? _MemoryWebsiteSessionStore(),
  );

  testWidgets(
    'initial home preparation is bounded and late data still arrives',
    (tester) async {
      final store = _MemoryTokenStore(config: null)
        ..accessToken = null
        ..refreshToken = null
        ..expiresAt = null;
      final api = _DelayedRefreshBangumiApi()..delayNextAnimeLoad = true;
      final controller = buildController(
        store: store,
        oauth: BangumiOAuth(),
        api: api,
      );
      await tester.pump();
      expect(await controller.signIn('personal-token'), isTrue);
      expect(controller.state.isPreparingHome, isTrue);
      await tester.pump(const Duration(seconds: 7));
      expect(controller.state.isPreparingHome, isTrue);
      await tester.pump(const Duration(seconds: 1));
      expect(controller.state.isPreparingHome, isFalse);
      expect(controller.state.isLoadingCollections, isTrue);
      api.pendingAnimeLoad!.complete(const [_testCollection]);
      await tester.pump();
      expect(controller.state.collections, contains(_testCollection));
      controller.dispose();
      await tester.pump(const Duration(seconds: 1));
    },
  );

  test(
    'first collection page releases home preparation before final page',
    () async {
      final api = _PagedCollectionsApi();
      final controller = buildController(
        store: _MemoryTokenStore(config: null)
          ..accessToken = null
          ..refreshToken = null,
        oauth: BangumiOAuth(),
        api: api,
      );
      addTearDown(controller.dispose);
      await _waitFor(() => controller.state.phase == SessionPhase.signedOut);
      expect(await controller.signIn('token'), isTrue);
      await api.started.future;
      expect(controller.state.collectionFor(99), isNotNull);
      expect(controller.state.isPreparingHome, isFalse);
      expect(controller.state.isLoadingCollections, isTrue);
      expect(api.lastPage.isCompleted, isFalse);
      api.lastPage.complete(const [_testCollection]);
      await _waitFor(() => !controller.state.isLoadingCollections);
    },
  );

  test(
    'partial pages retain old items and logout rejects later pages',
    () async {
      final oldItem = UserCollection.fromJson({
        ..._testCollection.toJson(),
        'subject_id': 101,
      });
      final api = _PagedCollectionsApi();
      final snapshot = _MemorySnapshotCache()
        ..collections['tester'] = [oldItem];
      final controller = buildController(
        store: _MemoryTokenStore(config: null)..refreshToken = null,
        oauth: BangumiOAuth(),
        api: api,
        snapshotCache: snapshot,
      );
      addTearDown(controller.dispose);
      await api.started.future;
      expect(controller.state.collectionFor(101), isNotNull);
      expect(controller.state.collectionFor(99), isNotNull);
      await controller.signOut();
      expect(await api.publish!(const [_testCollection]), isFalse);
      api.lastPage.complete(const [_testCollection]);
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.collections, isEmpty);
      expect(controller.state.phase, SessionPhase.signedOut);
    },
  );

  test(
    'later collection pages preserve edits and final result removes stale items',
    () async {
      final api = _PagedCollectionsApi();
      final oldItem = UserCollection.fromJson({
        ..._testCollection.toJson(),
        'subject_id': 101,
      });
      final controller = buildController(
        store: _MemoryTokenStore(config: null)..refreshToken = null,
        oauth: BangumiOAuth(),
        api: api,
        snapshotCache: _MemorySnapshotCache()
          ..collections['tester'] = [oldItem],
      );
      addTearDown(controller.dispose);
      await api.started.future;
      expect(
        await controller.changeCollection(_testSubject, CollectionType.wish),
        isNull,
      );
      expect(await api.publish!(const [_testCollection]), isTrue);
      expect(controller.state.collectionFor(99)?.type, CollectionType.wish);
      expect(controller.state.collectionFor(101), isNotNull);
      api.lastPage.complete(const [_testCollection]);
      await _waitFor(
        () =>
            !controller.state.isLoadingCollections &&
            !controller.state.isSyncing,
      );
      expect(controller.state.collectionFor(99)?.type, CollectionType.wish);
      expect(controller.state.collectionFor(101), isNull);
    },
  );

  test('slow pending uploads do not block initial home collections', () async {
    final queue = _MemorySyncStore();
    await queue.enqueue(
      username: 'tester',
      kind: BangumiMutationKind.episode,
      mutationKey: 'episode:7',
      payload: {'subject_id': _testSubject.id, 'episode_id': 7, 'type': 2},
    );
    final api = _ControlledReplayApi();
    final controller = buildController(
      store: _MemoryTokenStore(config: null)..refreshToken = null,
      oauth: BangumiOAuth(),
      api: api,
      syncStore: queue,
    );
    addTearDown(controller.dispose);
    await api.firstUploadStarted.future;
    await _waitFor(() => controller.state.collections.isNotEmpty);
    expect(api.releaseFirstUpload.isCompleted, isFalse);
    expect(controller.state.isPreparingHome, isFalse);
    api.releaseFirstUpload.complete();
    await _waitFor(() => !controller.state.isSyncing);
  });

  test(
    'first screen is ready before slow non-anime collections finish',
    () async {
      final store = _MemoryTokenStore(config: null)
        ..accessToken = null
        ..refreshToken = null
        ..expiresAt = null;
      final api = _DelayedOtherTypeBangumiApi()..delayNextOtherTypeLoad = true;
      final controller = buildController(
        store: store,
        oauth: BangumiOAuth(),
        api: api,
      );
      addTearDown(controller.dispose);
      await _waitFor(() => controller.state.phase == SessionPhase.signedOut);
      expect(await controller.signIn('personal-token'), isTrue);
      await _waitFor(() => api.pendingOtherTypeLoad != null);
      expect(controller.state.isPreparingHome, isFalse);
      expect(controller.state.isLoadingCollections, isTrue);
      api.pendingOtherTypeLoad!.complete(const []);
      await _waitFor(() => !controller.state.isLoadingCollections);
    },
  );

  test(
    'skip and logout cannot be undone by late initial collections',
    () async {
      final store = _MemoryTokenStore(config: null)
        ..accessToken = null
        ..refreshToken = null
        ..expiresAt = null;
      final api = _DelayedRefreshBangumiApi()..delayNextAnimeLoad = true;
      final controller = buildController(
        store: store,
        oauth: BangumiOAuth(),
        api: api,
      );
      addTearDown(controller.dispose);
      await _waitFor(() => controller.state.phase == SessionPhase.signedOut);
      await controller.signIn('personal-token');
      expect(controller.state.isPreparingHome, isTrue);
      controller.enterHomeNow();
      expect(controller.state.isPreparingHome, isFalse);
      await controller.signOut();
      api.pendingAnimeLoad!.complete(const [_testCollection]);
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.phase, SessionPhase.signedOut);
      expect(controller.state.collections, isEmpty);
      expect(controller.state.isPreparingHome, isFalse);
    },
  );

  test(
    'a cancelled OAuth result cannot replace a successful token login',
    () async {
      final store = _MemoryTokenStore(config: null)
        ..accessToken = null
        ..refreshToken = null
        ..expiresAt = null;
      final oauth = _HangingAuthorizeOAuth();
      final controller = buildController(store: store, oauth: oauth);
      addTearDown(controller.dispose);
      await _waitFor(() => controller.state.phase == SessionPhase.signedOut);
      final pending = controller.signInWithOAuth(config);
      expect(await controller.signIn('Bearer manual-token'), isTrue);
      oauth.completer.complete(
        OAuthTokenBundle(
          accessToken: 'stale-oauth-token',
          refreshToken: 'stale-refresh',
          expiresAt: DateTime.now().add(const Duration(days: 1)),
        ),
      );
      expect(await pending, isFalse);
      expect(store.accessToken, 'manual-token');
      expect(store.refreshToken, isNull);
      expect(store.config, isNull);
      expect(controller.state.phase, SessionPhase.signedIn);
    },
  );

  test(
    'logout while /me is pending cannot restore or persist that login',
    () async {
      final store = _MemoryTokenStore(config: null)
        ..accessToken = null
        ..refreshToken = null
        ..expiresAt = null;
      final api = _DelayedMeApi();
      final controller = buildController(
        store: store,
        oauth: BangumiOAuth(),
        api: api,
      );
      addTearDown(controller.dispose);
      await _waitFor(() => controller.state.phase == SessionPhase.signedOut);
      final login = controller.signIn('manual-token');
      expect(controller.state.phase, SessionPhase.signedOut);
      expect(controller.state.authActivity, AuthActivity.verifying);
      await controller.signOut();
      api.completer.complete(
        const BangumiUser(
          id: 1,
          username: 'tester',
          nickname: 'Tester',
          avatarUrl: '',
        ),
      );
      expect(await login, isFalse);
      expect(store.accessToken, isNull);
      expect(controller.state.user, isNull);
      expect(controller.state.phase, SessionPhase.signedOut);
    },
  );

  for (final fails in [false, true]) {
    test(
      'late OAuth refresh cannot change a replacement login (failure: $fails)',
      () async {
        final store = _MemoryTokenStore(config: config)
          ..expiresAt = DateTime.now().add(const Duration(days: 1));
        final oauth = _DeferredRefreshOAuth();
        final controller = buildController(store: store, oauth: oauth);
        addTearDown(controller.dispose);
        await _waitFor(() => controller.state.phase == SessionPhase.signedIn);
        final refresh = controller.tryRefreshAccessToken();
        await controller.signOut();
        expect(await controller.signIn('replacement-token'), isTrue);
        if (fails) {
          oauth.result.completeError(
            const BangumiOAuthException(
              'invalid_grant',
              invalidatesSession: true,
            ),
          );
        } else {
          oauth.result.complete(
            OAuthTokenBundle(
              accessToken: 'old-account-token',
              refreshToken: 'old-refresh',
              expiresAt: DateTime.now().add(const Duration(days: 1)),
            ),
          );
        }
        expect(await refresh, isFalse);
        expect(store.accessToken, 'replacement-token');
        expect(controller.state.phase, SessionPhase.signedIn);
      },
    );
  }

  test('logout is ordered after an already-running credential write', () async {
    final store = _DelayedTokenWriteStore(config)
      ..expiresAt = DateTime.now().add(const Duration(days: 1));
    final oauth = _DeferredRefreshOAuth();
    final controller = buildController(store: store, oauth: oauth);
    addTearDown(controller.dispose);
    await _waitFor(() => controller.state.phase == SessionPhase.signedIn);
    final refresh = controller.tryRefreshAccessToken();
    oauth.result.complete(
      OAuthTokenBundle(
        accessToken: 'rotated-token',
        refreshToken: 'rotated-refresh',
        expiresAt: DateTime.now().add(const Duration(days: 1)),
      ),
    );
    await store.entered.future;
    final logout = controller.signOut();
    expect(controller.state.authActivity, AuthActivity.signingOut);
    store.release.complete();
    await logout;
    expect(await refresh, isFalse);
    expect(store.accessToken, isNull);
    expect(store.refreshToken, isNull);
    expect(controller.state.authActivity, AuthActivity.idle);
  });

  test(
    'failed logout cleanup exposes a retry and clears it after success',
    () async {
      final store = _MemoryTokenStore(config: config)
        ..expiresAt = DateTime.now().add(const Duration(days: 1));
      final controller = buildController(store: store, oauth: BangumiOAuth());
      addTearDown(controller.dispose);
      await _waitFor(() => controller.state.phase == SessionPhase.signedIn);
      store.failClear = true;
      await controller.signOut();
      expect(controller.state.phase, SessionPhase.signedOut);
      expect(controller.state.authActivity, AuthActivity.idle);
      expect(controller.state.canRetrySignOut, isTrue);
      expect(store.accessToken, isNotNull);
      store.failClear = false;
      await controller.signOut();
      expect(store.accessToken, isNull);
      expect(controller.state.canRetrySignOut, isFalse);
    },
  );

  test(
    'transient startup failure retries saved credentials without authorizing',
    () async {
      final store = _MemoryTokenStore(config: config)
        ..expiresAt = DateTime.now().add(const Duration(days: 1));
      final api = _RecoverableMeApi();
      final controller = buildController(
        store: store,
        oauth: BangumiOAuth(),
        api: api,
      );
      addTearDown(controller.dispose);
      await _waitFor(() => controller.state.phase == SessionPhase.signedOut);
      expect(controller.state.canRetrySignIn, isTrue);
      expect(store.accessToken, 'stored-access-token');
      api.offline = false;
      await controller.retrySavedSignIn();
      expect(controller.state.phase, SessionPhase.signedIn);
      expect(controller.state.canRetrySignIn, isFalse);
    },
  );

  test('cache write failure cannot reject a verified token login', () async {
    final store = _MemoryTokenStore(config: null)
      ..accessToken = null
      ..refreshToken = null
      ..expiresAt = null;
    final controller = buildController(
      store: store,
      oauth: BangumiOAuth(),
      snapshotCache: _FailedSnapshotWrites(),
    );
    addTearDown(controller.dispose);
    await _waitFor(() => controller.state.phase == SessionPhase.signedOut);
    expect(await controller.signIn('verified-token'), isTrue);
    expect(store.accessToken, 'verified-token');
    expect(controller.state.phase, SessionPhase.signedIn);
  });

  test(
    'OAuth credentials are committed only after identity verification',
    () async {
      final store = _MemoryTokenStore(config: null)
        ..accessToken = null
        ..refreshToken = null
        ..expiresAt = null;
      final oauth = _HangingAuthorizeOAuth();
      final api = _DelayedMeApi();
      final website = _MemoryWebsiteSessionStore();
      final controller = buildController(
        store: store,
        oauth: oauth,
        api: api,
        websiteSessionStore: website,
      );
      addTearDown(controller.dispose);
      await _waitFor(() => controller.state.phase == SessionPhase.signedOut);
      final login = controller.signInWithOAuth(
        config,
        websiteCookies: () => const [
          WebsiteCookie(name: 'chii_auth', value: 'website-login'),
        ],
      );
      oauth.completer.complete(
        OAuthTokenBundle(
          accessToken: 'verified-oauth-token',
          refreshToken: 'verified-refresh',
          expiresAt: DateTime.now().add(const Duration(days: 1)),
        ),
      );
      await _waitFor(() => api.meCalls == 1);
      expect(controller.state.phase, SessionPhase.signedOut);
      expect(controller.state.authActivity, AuthActivity.verifying);
      expect(store.accessToken, isNull);
      expect(store.config, isNull);
      expect(website.snapshot, isNull);
      api.completer.complete(
        const BangumiUser(
          id: 1,
          username: 'tester',
          nickname: 'Tester',
          avatarUrl: '',
        ),
      );
      expect(await login, isTrue);
      expect(store.accessToken, 'verified-oauth-token');
      expect(store.config, config);
      expect(website.snapshot!.cookieHeader, 'chii_auth=website-login');
      // OAuth validates the API identity; the website Cookie is verified separately.
      expect(website.snapshot!.verifiedUserId, isNull);
    },
  );

  for (final owner in ['tester', 'other-user']) {
    test(
      'OAuth retains captured browser identity and binds only matching website owner: $owner',
      () async {
        final store = _MemoryTokenStore(config: null)
          ..accessToken = null
          ..refreshToken = null
          ..expiresAt = null;
        final oauth = _HangingAuthorizeOAuth();
        final website = _MemoryWebsiteSessionStore();
        final controller = buildController(
          store: store,
          oauth: oauth,
          websiteSessionStore: website,
        );
        addTearDown(controller.dispose);
        await _waitFor(() => controller.state.phase == SessionPhase.signedOut);
        final login = controller.signInWithOAuth(
          config,
          websiteCookies: () => const [
            WebsiteCookie(name: 'chii_auth', value: 'oauth-cookie'),
          ],
          websiteIdentity: () => WebsiteBrowserIdentity(
            url: 'https://bgm.tv/oauth/authorize',
            html:
                '<div id="badgeUserPanel"><a class="avatar" href="/user/$owner">User</a></div>',
            authenticationKey: 'chii_auth=oauth-cookie',
            userAgent: 'Android-WebView/test',
          ),
        );
        oauth.completer.complete(
          OAuthTokenBundle(
            accessToken: 'token',
            refreshToken: 'refresh',
            expiresAt: DateTime.now().add(const Duration(days: 1)),
          ),
        );
        expect(await login, true);
        expect(
          website.snapshot!.requestHeaders['User-Agent'],
          'Android-WebView/test',
        );
        expect(website.snapshot!.verifiedUserId, owner == 'tester' ? 1 : null);
      },
    );
  }

  test('OAuth failure never persists captured website cookies', () async {
    final website = _MemoryWebsiteSessionStore();
    final controller = buildController(
      store: _MemoryTokenStore(config: null)
        ..accessToken = null
        ..refreshToken = null,
      oauth: _AuthorizeFailingOAuth(
        const BangumiOAuthException('cancelled', isCancelled: true),
      ),
      websiteSessionStore: website,
    );
    addTearDown(controller.dispose);
    await _waitFor(() => controller.state.phase == SessionPhase.signedOut);
    expect(
      await controller.signInWithOAuth(
        config,
        websiteCookies: () => const [
          WebsiteCookie(name: 'chii_auth', value: 'unverified'),
        ],
      ),
      isFalse,
    );
    expect(website.snapshot, isNull);
  });

  test('transient OAuth refresh failure keeps stored credentials', () async {
    final store = _MemoryTokenStore(config: config);
    final controller = buildController(
      store: store,
      oauth: _FailingOAuth(const BangumiOAuthException('网络暂时不可用')),
    );
    addTearDown(controller.dispose);

    await _waitFor(() => controller.state.phase == SessionPhase.signedIn);

    expect(store.clearCalls, 0);
    expect(store.accessToken, 'stored-access-token');
    expect(store.refreshToken, 'stored-refresh-token');
  });

  test('invalid grant clears stored credentials', () async {
    final store = _MemoryTokenStore(config: config);
    final controller = buildController(
      store: store,
      oauth: _FailingOAuth(
        const BangumiOAuthException(
          'refresh token 已失效',
          invalidatesSession: true,
        ),
      ),
    );
    addTearDown(controller.dispose);

    await _waitFor(() => controller.state.phase == SessionPhase.signedOut);

    expect(store.clearCalls, 1);
    expect(store.accessToken, isNull);
    expect(store.refreshToken, isNull);
    expect(controller.state.message, contains('登录已过期'));
  });

  test('cancelling OAuth returns to login without an error message', () async {
    final store = _MemoryTokenStore(config: null)
      ..accessToken = null
      ..refreshToken = null
      ..expiresAt = null;
    final controller = buildController(
      store: store,
      oauth: _AuthorizeFailingOAuth(
        const BangumiOAuthException('已取消 Bangumi 授权', isCancelled: true),
      ),
    );
    addTearDown(controller.dispose);

    await _waitFor(() => controller.state.phase == SessionPhase.signedOut);
    final signedIn = await controller.signInWithOAuth(config);

    expect(signedIn, isFalse);
    expect(controller.state.phase, SessionPhase.signedOut);
    expect(controller.state.message, isNull);
    // A cancelled attempt must not replace the saved credential configuration.
    expect(store.config, isNull);
  });

  test(
    'OAuth authorize keeps signedOut so the auth UI can host launchers',
    () async {
      final store = _MemoryTokenStore(config: null)
        ..accessToken = null
        ..refreshToken = null
        ..expiresAt = null;
      final oauth = _PhaseObservingOAuth();
      final controller = buildController(store: store, oauth: oauth);
      addTearDown(controller.dispose);

      await _waitFor(() => controller.state.phase == SessionPhase.signedOut);

      late SessionPhase phaseDuringAuthorize;
      late bool refreshingDuringAuthorize;
      oauth.onAuthorize = () {
        phaseDuringAuthorize = controller.state.phase;
        refreshingDuringAuthorize = controller.state.isAuthenticating;
      };

      var launcherCalled = false;
      final signedIn = await controller.signInWithOAuth(
        config,
        launchAuthorization: (uri, callback) async {
          launcherCalled = true;
          // AuthScreen must still be the host route (signedOut, not booting).
          expect(controller.state.phase, SessionPhase.signedOut);
          return false;
        },
      );

      expect(signedIn, isFalse);
      expect(launcherCalled, isTrue);
      expect(phaseDuringAuthorize, SessionPhase.signedOut);
      expect(refreshingDuringAuthorize, isTrue);
      expect(controller.state.phase, SessionPhase.signedOut);
    },
  );

  test(
    'late collection refresh cannot repopulate a signed-out session',
    () async {
      final api = _DelayedRefreshBangumiApi();
      final controller = buildController(
        store: _MemoryTokenStore(config: config),
        oauth: _FailingOAuth(const BangumiOAuthException('网络暂时不可用')),
        api: api,
      );
      addTearDown(controller.dispose);

      await _waitFor(
        () =>
            controller.state.phase == SessionPhase.signedIn &&
            !controller.state.isLoadingCollections,
      );
      api.delayNextAnimeLoad = true;
      final refresh = controller.refresh();
      await _waitFor(() => api.pendingAnimeLoad != null);

      await controller.signOut();
      api.pendingAnimeLoad!.complete(const [_testCollection]);
      await refresh;

      expect(controller.state.phase, SessionPhase.signedOut);
      expect(controller.state.collections, isEmpty);
    },
  );

  test(
    'late other-type collection load cannot repopulate a signed-out session',
    () async {
      final api = _DelayedOtherTypeBangumiApi();
      final controller = buildController(
        store: _MemoryTokenStore(config: config),
        oauth: _FailingOAuth(const BangumiOAuthException('网络暂时不可用')),
        api: api,
      );
      addTearDown(controller.dispose);

      await _waitFor(
        () =>
            controller.state.phase == SessionPhase.signedIn &&
            !controller.state.isLoadingCollections,
      );
      api.delayNextOtherTypeLoad = true;
      final refresh = controller.refresh();
      await _waitFor(() => api.pendingOtherTypeLoad != null);

      await controller.signOut();
      api.pendingOtherTypeLoad!.complete(const [_testCollection]);
      await refresh;

      expect(controller.state.phase, SessionPhase.signedOut);
      expect(controller.state.collections, isEmpty);
      expect(controller.state.isLoadingCollections, isFalse);
    },
  );

  test(
    'network-route persistence failure does not strand busy flags',
    () async {
      final api = _DelayedRefreshBangumiApi();
      final controller = buildController(
        store: _MemoryTokenStore(config: config)..failWriteNetworkRoute = true,
        oauth: _FailingOAuth(const BangumiOAuthException('网络暂时不可用')),
        api: api,
      );
      addTearDown(controller.dispose);

      await _waitFor(
        () =>
            controller.state.phase == SessionPhase.signedIn &&
            !controller.state.isLoadingCollections,
      );
      api.delayNextAnimeLoad = true;
      final refresh = controller.refresh();
      await _waitFor(() => api.pendingAnimeLoad != null);
      expect(controller.state.isRefreshing, isTrue);

      final error = await controller.setNetworkRoute(
        BangumiNetworkRoute.reverseProxy,
      );
      api.pendingAnimeLoad!.complete(const [_testCollection]);
      await refresh;

      expect(error, isNotNull);
      expect(error, contains('未能保存到本机'));
      expect(controller.state.networkRoute, BangumiNetworkRoute.reverseProxy);
      expect(controller.state.isRefreshing, isFalse);
      expect(controller.state.isLoadingCollections, isFalse);
    },
  );

  test('bootstrap shows cached collections before /me returns', () async {
    final api = _DelayedMeApi();
    final savedAt = DateTime(2026, 1, 2);
    const cachedUser = BangumiUser(
      id: 1,
      username: 'tester',
      nickname: '旧昵称',
      avatarUrl: '',
    );
    final cache = _MemorySnapshotCache()
      ..lastUser = cachedUser
      ..collections['tester'] = SnapshotItems([
        _testCollection,
      ], savedAt: savedAt);
    final controller = buildController(
      store: _MemoryTokenStore(config: config)..verifiedUser = cachedUser,
      oauth: _FailingOAuth(const BangumiOAuthException('网络暂时不可用')),
      api: api,
      snapshotCache: cache,
    );
    addTearDown(controller.dispose);

    await _waitFor(() => controller.state.phase == SessionPhase.signedIn);

    expect(controller.state.user?.nickname, '旧昵称');
    expect(controller.state.collections, isNotEmpty);
    expect(controller.state.isRefreshing, isFalse);
    expect(api.meCalls, 1);
    expect(api.completer.isCompleted, isFalse);
    expect(controller.state.isUsingCachedCollections, isTrue);
    expect(controller.state.collectionsSavedAt, savedAt);

    api.completer.complete(
      const BangumiUser(
        id: 1,
        username: 'tester',
        nickname: '新昵称',
        avatarUrl: '',
      ),
    );
    await _waitFor(() => controller.state.user?.nickname == '新昵称');
    expect(cache.lastUser?.nickname, '新昵称');
    await _waitFor(() => !controller.state.isLoadingCollections);
    expect(controller.state.isUsingCachedCollections, isFalse);
    expect(controller.state.collectionsSavedAt, isNull);
  });

  test(
    'a saved session appears before a slow token refresh finishes',
    () async {
      final api = _DelayedMeApi();
      final oauth = _DeferredRefreshOAuth();
      const cachedUser = BangumiUser(
        id: 1,
        username: 'tester',
        nickname: '维依',
        avatarUrl: '',
      );
      final cache = _MemorySnapshotCache()
        ..lastUser = cachedUser
        ..collections['tester'] = const [_testCollection];
      final store = _MemoryTokenStore(config: config)
        ..verifiedUser = cachedUser
        // Inside the five-minute refresh window, so bootstrap wants to refresh.
        ..expiresAt = DateTime.now().add(const Duration(minutes: 1));
      final controller = buildController(
        store: store,
        oauth: oauth,
        api: api,
        snapshotCache: cache,
      );
      addTearDown(controller.dispose);

      // Neither the token refresh nor /me has answered, yet the saved session
      // must already be usable: waiting on the refresh left the user on the
      // restore screen for the whole network timeout on a weak link.
      await _waitFor(() => controller.state.phase == SessionPhase.signedIn);
      expect(controller.state.user?.nickname, '维依');
      expect(controller.state.collections, isNotEmpty);
      expect(oauth.result.isCompleted, isFalse);
      expect(api.completer.isCompleted, isFalse);

      oauth.result.complete(
        OAuthTokenBundle(
          accessToken: 'refreshed-token',
          refreshToken: 'refreshed-refresh-token',
          expiresAt: DateTime.now().add(const Duration(days: 7)),
        ),
      );
      await _waitFor(() => store.accessToken == 'refreshed-token');

      api.completer.complete(cachedUser);
      await _waitFor(() => controller.state.user?.nickname == '维依');
    },
  );

  test('snapshot survives a transient /me failure', () async {
    final cache = _MemorySnapshotCache()
      ..lastUser = const BangumiUser(
        id: 1,
        username: 'tester',
        nickname: '维依',
        avatarUrl: '',
      )
      ..collections['tester'] = const [_testCollection];
    final controller = buildController(
      store: _MemoryTokenStore(config: config)..verifiedUser = cache.lastUser,
      oauth: _FailingOAuth(const BangumiOAuthException('网络暂时不可用')),
      api: _FailingMeApi(const BangumiApiException('网络错误')),
      snapshotCache: cache,
    );
    addTearDown(controller.dispose);

    await _waitFor(
      () =>
          controller.state.phase == SessionPhase.signedIn &&
          (controller.state.message?.isNotEmpty ?? false),
    );

    expect(controller.state.collections, isNotEmpty);
    expect(controller.state.user?.username, 'tester');
    expect(controller.state.message, contains('本地缓存'));
  });

  test('account-switching /me drops the previous user snapshot', () async {
    final cache = _MemorySnapshotCache()
      ..lastUser = const BangumiUser(
        id: 1,
        username: 'old-user',
        nickname: '旧号',
        avatarUrl: '',
      )
      ..collections['old-user'] = const [_testCollection];
    final controller = buildController(
      store: _MemoryTokenStore(config: config)..verifiedUser = cache.lastUser,
      oauth: _FailingOAuth(const BangumiOAuthException('网络暂时不可用')),
      api: _FakeBangumiApi(),
      snapshotCache: cache,
    );
    addTearDown(controller.dispose);

    await _waitFor(
      () =>
          controller.state.phase == SessionPhase.signedIn &&
          controller.state.user?.username == 'tester',
    );

    expect(controller.state.collections, isEmpty);
    expect(cache.lastUser?.username, 'tester');
  });

  test('sign-out clears the persisted last user', () async {
    final cache = _MemorySnapshotCache()
      ..lastUser = const BangumiUser(
        id: 1,
        username: 'tester',
        nickname: 'Tester',
        avatarUrl: '',
      )
      ..collections['tester'] = const [_testCollection];
    final controller = buildController(
      store: _MemoryTokenStore(config: config),
      oauth: _FailingOAuth(const BangumiOAuthException('网络暂时不可用')),
      api: _FakeBangumiApi(),
      snapshotCache: cache,
    );
    addTearDown(controller.dispose);

    await _waitFor(() => controller.state.phase == SessionPhase.signedIn);
    cache.accessCheckUser = controller.state.user!.id;
    await controller.signOut();

    expect(controller.state.phase, SessionPhase.signedOut);
    expect(cache.lastUser, isNull);
    expect(cache.accessCheckUser, isNull);
  });

  test(
    'a new login keeps the access check across restarts until passed',
    () async {
      final store = _MemoryTokenStore(config: null)
        ..accessToken = null
        ..refreshToken = null
        ..expiresAt = null;
      final cache = _MemorySnapshotCache();
      SessionController start() => buildController(
        store: store,
        oauth: BangumiOAuth(),
        snapshotCache: cache,
      );

      final first = start();
      await _waitFor(() => first.state.phase == SessionPhase.signedOut);
      expect(await first.signIn('personal-token'), isTrue);
      final user = first.state.user!;
      expect(first.state.requiresAccessCheck, isTrue);
      expect(cache.accessCheckUser, user.id);
      first.dispose();

      // Quitting during the check resumes it instead of entering home.
      final resumed = start();
      await _waitFor(
        () =>
            resumed.state.phase == SessionPhase.signedIn &&
            resumed.state.authActivity == AuthActivity.idle &&
            !resumed.state.isRefreshing,
      );
      expect(resumed.state.requiresAccessCheck, isTrue);
      await resumed.completeAccessCheck();
      expect(resumed.state.requiresAccessCheck, isFalse);
      expect(cache.accessCheckUser, isNull);
      resumed.dispose();

      final later = start();
      addTearDown(later.dispose);
      await _waitFor(() => later.state.phase == SessionPhase.signedIn);
      expect(later.state.requiresAccessCheck, isFalse);
    },
  );

  test('network route switch keeps OAuth busy flags intact', () async {
    final oauth = _HangingAuthorizeOAuth();
    final store = _MemoryTokenStore(config: null)
      ..accessToken = null
      ..refreshToken = null
      ..expiresAt = null;
    final controller = buildController(store: store, oauth: oauth);
    addTearDown(controller.dispose);

    await _waitFor(() => controller.state.phase == SessionPhase.signedOut);
    final signIn = controller.signInWithOAuth(config);
    await _waitFor(() => controller.state.isAuthenticating);

    final error = await controller.setNetworkRoute(
      BangumiNetworkRoute.reverseProxy,
    );
    expect(error, isNull);
    expect(controller.state.networkRoute, BangumiNetworkRoute.reverseProxy);
    // The OAuth wait UI (spinner + cancel) must survive the switch.
    expect(controller.state.authActivity, AuthActivity.authorizing);

    oauth.completer.completeError(
      const BangumiOAuthException('已取消 Bangumi 授权', isCancelled: true),
    );
    expect(await signIn, isFalse);
  });

  test(
    'offline collection edits stay local and coalesce until reconnect',
    () async {
      final api = _OfflineReplayApi();
      final syncStore = _MemorySyncStore();
      final snapshot = _MemorySnapshotCache();
      final controller = buildController(
        store: _MemoryTokenStore(config: config),
        oauth: _FailingOAuth(const BangumiOAuthException('网络暂时不可用')),
        api: api,
        snapshotCache: snapshot,
        syncStore: syncStore,
      );
      addTearDown(controller.dispose);

      await _waitFor(() => controller.state.phase == SessionPhase.signedIn);
      expect(
        await controller.changeCollection(
          _testSubject,
          CollectionType.wish,
          completeEpisodesWhenDone: false,
        ),
        isNull,
      );
      expect(
        await controller.changeCollection(
          _testSubject,
          CollectionType.done,
          completeEpisodesWhenDone: false,
        ),
        isNull,
      );
      await _waitFor(() => controller.state.pendingSyncCount == 1);
      await _waitFor(() => !controller.state.isSyncing);

      expect(
        controller.state.collectionFor(_testSubject.id)?.type,
        CollectionType.done,
      );
      expect(snapshot.collections['tester']?.single.type, CollectionType.done);
      final queued = await syncStore.pendingFor('tester');
      expect(queued, hasLength(1));
      expect(
        queued.single.payload['collection_type'],
        CollectionType.done.value,
      );

      await controller.refresh();
      expect(
        controller.state.collectionFor(_testSubject.id)?.type,
        CollectionType.done,
      );
      await _waitFor(() => !controller.state.isSyncing);

      api.offline = false;
      await controller.syncPendingChanges();

      expect(controller.state.pendingSyncCount, 0);
      expect(api.replayed, hasLength(1));
      expect(api.replayed.single['collection_type'], CollectionType.done.value);
    },
  );

  test(
    'mark next episode revalidates a stale snapshot before choosing',
    () async {
      final api = _FreshEpisodeApi();
      final snapshot = _MemorySnapshotCache()
        ..episodeCollections[_testSubject.id] = [
          _testEpisodeCollection(7, 1),
          _testEpisodeCollection(8, 2),
        ];
      final controller = buildController(
        store: _MemoryTokenStore(config: config),
        oauth: _FailingOAuth(const BangumiOAuthException('网络暂时不可用')),
        api: api,
        snapshotCache: snapshot,
      );
      addTearDown(controller.dispose);

      await _waitFor(() => controller.state.phase == SessionPhase.signedIn);
      final collection = controller.state.collectionFor(_testSubject.id)!;

      expect(await controller.markNextEpisode(collection), isNull);
      await _waitFor(() => api.replayed.isNotEmpty);

      expect(api.episodeCollectionCalls, 1);
      expect(api.replayed.single['episode_id'], 8);
      expect(
        snapshot.episodeCollections[_testSubject.id]!.map((item) => item.type),
        [2, 2],
      );
    },
  );

  test('newer local edit survives an older in-flight upload', () async {
    final api = _ControlledReplayApi();
    final syncStore = _MemorySyncStore();
    final controller = buildController(
      store: _MemoryTokenStore(config: config),
      oauth: _FailingOAuth(const BangumiOAuthException('网络暂时不可用')),
      api: api,
      syncStore: syncStore,
    );
    addTearDown(controller.dispose);

    await _waitFor(() => controller.state.phase == SessionPhase.signedIn);
    await controller.changeCollection(
      _testSubject,
      CollectionType.wish,
      completeEpisodesWhenDone: false,
    );
    await api.firstUploadStarted.future;
    await controller.changeCollection(
      _testSubject,
      CollectionType.done,
      completeEpisodesWhenDone: false,
    );
    api.releaseFirstUpload.complete();

    await _waitFor(
      () => api.replayed.length == 2 && controller.state.pendingSyncCount == 0,
    );
    expect(api.replayed.map((item) => item['collection_type']), [
      CollectionType.wish.value,
      CollectionType.done.value,
    ]);
  });

  test(
    'episode snapshot keeps the local edit after its upload lands',
    () async {
      final api = _ControlledReplayApi();
      final snapshot = _MemorySnapshotCache();
      final controller = buildController(
        store: _MemoryTokenStore(config: config),
        oauth: _FailingOAuth(const BangumiOAuthException('网络暂时不可用')),
        api: api,
        snapshotCache: snapshot,
      );
      addTearDown(controller.dispose);

      await _waitFor(() => controller.state.phase == SessionPhase.signedIn);
      snapshot.episodeCollections[_testSubject.id] = [
        _testEpisodeCollection(7, 1),
      ];

      expect(
        await controller.setEpisode(
          subjectId: _testSubject.id,
          episodeId: 7,
          type: 2,
          previousType: 0,
          trackGlobalBusy: false,
        ),
        isNull,
      );

      // Let the in-flight upload finish and remove the queue entry; the
      // snapshot must still carry the watch mark for a later offline read.
      api.releaseFirstUpload.complete();
      await _waitFor(() => controller.state.pendingSyncCount == 0);

      final cached = snapshot.episodeCollections[_testSubject.id];
      expect(cached, isNotNull);
      expect(cached!.single.type, 2);
    },
  );

  test(
    'edits enqueued during a drain upload without another trigger',
    () async {
      final api = _ControlledReplayApi();
      final snapshot = _MemorySnapshotCache();
      final controller = buildController(
        store: _MemoryTokenStore(config: config),
        oauth: _FailingOAuth(const BangumiOAuthException('网络暂时不可用')),
        api: api,
        snapshotCache: snapshot,
      );
      addTearDown(controller.dispose);

      await _waitFor(() => controller.state.phase == SessionPhase.signedIn);
      snapshot.episodeCollections[_testSubject.id] = [
        _testEpisodeCollection(7, 1),
        _testEpisodeCollection(8, 2),
      ];

      expect(
        await controller.setEpisode(
          subjectId: _testSubject.id,
          episodeId: 7,
          type: 2,
          previousType: 0,
          trackGlobalBusy: false,
        ),
        isNull,
      );
      await api.firstUploadStarted.future;
      // A different key enqueued mid-drain is outside the snapshot the running
      // drain already fetched; it must still upload without any new trigger.
      expect(
        await controller.setEpisode(
          subjectId: _testSubject.id,
          episodeId: 8,
          type: 2,
          previousType: 0,
          trackGlobalBusy: false,
        ),
        isNull,
      );
      api.releaseFirstUpload.complete();

      await _waitFor(
        () =>
            api.replayed.length == 2 && controller.state.pendingSyncCount == 0,
      );
      expect(api.replayed.map((item) => item['episode_id']), [7, 8]);
    },
  );

  test('manual retry runs even while a drain is already in flight', () async {
    final api = _ControlledReplayApi();
    final syncStore = _MemorySyncStore();
    // Seed a blocked entry left over from an earlier non-retryable failure.
    await syncStore.enqueue(
      username: 'tester',
      kind: BangumiMutationKind.episode,
      mutationKey: 'episode:99',
      payload: {'subject_id': _testSubject.id, 'episode_id': 99, 'type': 2},
    );
    final seeded = (await syncStore.pendingFor(
      'tester',
      includeBlocked: true,
    )).single;
    expect(
      await syncStore.markFailure(seeded, 'HTTP 400', blocked: true),
      isTrue,
    );

    final controller = buildController(
      store: _MemoryTokenStore(config: config),
      oauth: _FailingOAuth(const BangumiOAuthException('网络暂时不可用')),
      api: api,
      syncStore: syncStore,
    );
    addTearDown(controller.dispose);

    await _waitFor(() => controller.state.phase == SessionPhase.signedIn);
    await _waitFor(() => controller.state.blockedSyncCount == 1);
    await _waitFor(() => !controller.state.isSyncing);

    expect(
      await controller.setEpisode(
        subjectId: _testSubject.id,
        episodeId: 7,
        type: 2,
        previousType: 0,
        trackGlobalBusy: false,
      ),
      isNull,
    );
    await api.firstUploadStarted.future;

    // The manual retry must chain past the hanging drain instead of joining
    // it and returning without ever unblocking the seeded entry.
    final manualRetry = controller.syncPendingChanges(retryBlocked: true);
    api.releaseFirstUpload.complete();
    await manualRetry;

    expect(controller.state.pendingSyncCount, 0);
    expect(controller.state.blockedSyncCount, 0);
    expect(api.replayed.map((item) => item['episode_id']), [7, 99]);
  });

  test('blocked sync issues expose errors and reject stale actions', () async {
    final syncStore = _MemorySyncStore();
    final snapshot = _MemorySnapshotCache()
      ..collections['tester'] = const [_testCollection]
      ..episodeCollections[_testSubject.id] = [
        _testEpisodeCollection(99, 1).copyWith(type: 2),
      ];
    await syncStore.enqueue(
      username: 'tester',
      kind: BangumiMutationKind.episode,
      mutationKey: 'episode:99',
      payload: {'subject_id': _testSubject.id, 'episode_id': 99, 'type': 2},
    );
    final seeded = (await syncStore.pendingFor('tester')).single;
    expect(
      await syncStore.markFailure(seeded, '章节状态无效', blocked: true),
      isTrue,
    );
    final controller = buildController(
      store: _MemoryTokenStore(config: config),
      oauth: _FailingOAuth(const BangumiOAuthException('网络暂时不可用')),
      api: _OfflineReplayApi(),
      snapshotCache: snapshot,
      syncStore: syncStore,
    );
    addTearDown(controller.dispose);

    await _waitFor(() => controller.state.phase == SessionPhase.signedIn);
    await _waitFor(() => controller.state.blockedSyncCount == 1);
    final issue = (await controller.blockedSyncMutations()).single;
    expect(issue.lastError, '章节状态无效');

    // A newer edit makes the old sheet row stale and therefore untouchable.
    await syncStore.enqueue(
      username: 'tester',
      kind: BangumiMutationKind.episode,
      mutationKey: 'episode:99',
      payload: {'subject_id': _testSubject.id, 'episode_id': 99, 'type': 3},
    );
    expect(await controller.discardBlockedMutation(issue), '同步记录已变化，请刷新列表后重试');
    expect(await syncStore.countFor('tester'), 1);

    final latest = (await syncStore.pendingFor('tester')).single;
    expect(await syncStore.markFailure(latest, '仍然无效', blocked: true), isTrue);
    final current = (await controller.blockedSyncMutations()).single;
    expect(await controller.discardBlockedMutation(current), isNull);
    expect(controller.state.pendingSyncCount, 0);
    expect(controller.state.blockedSyncCount, 0);
    expect(snapshot.collections, isEmpty);
    expect(snapshot.episodeCollections, isEmpty);
  });

  for (final completeEpisodes in [true, false]) {
    test(
      'discarded collection clears episode cache only when completing episodes: $completeEpisodes',
      () async {
        final syncStore = _MemorySyncStore();
        final snapshot = _MemorySnapshotCache()
          ..collections['tester'] = const [_testCollection]
          ..episodeCollections[_testSubject.id] = [
            _testEpisodeCollection(99, 1).copyWith(type: 2),
          ];
        await syncStore.enqueue(
          username: 'tester',
          kind: BangumiMutationKind.collection,
          mutationKey: 'collection:99',
          payload: {
            'subject_id': 99,
            'subject': _testSubject.toJson(),
            'collection_type': CollectionType.done.value,
            'complete_episodes': completeEpisodes,
          },
        );
        final mutation = (await syncStore.pendingFor('tester')).single;
        await syncStore.markFailure(mutation, '服务器拒绝上传', blocked: true);
        final controller = buildController(
          store: _MemoryTokenStore(config: config),
          oauth: _FailingOAuth(const BangumiOAuthException('网络暂时不可用')),
          api: _OfflineReplayApi(),
          snapshotCache: snapshot,
          syncStore: syncStore,
        );
        addTearDown(controller.dispose);
        await _waitFor(() => controller.state.phase == SessionPhase.signedIn);
        final issue = (await controller.blockedSyncMutations()).single;
        expect(await controller.discardBlockedMutation(issue), isNull);
        expect(await syncStore.countFor('tester'), 0);
        expect(snapshot.collections, isEmpty);
        expect(snapshot.episodeCollections.isEmpty, completeEpisodes);
      },
    );
  }

  test(
    'single issue retry leaves other accounts and issues untouched',
    () async {
      final syncStore = _MemorySyncStore();
      for (final episodeId in [91, 92]) {
        await syncStore.enqueue(
          username: 'tester',
          kind: BangumiMutationKind.episode,
          mutationKey: 'episode:$episodeId',
          payload: {
            'subject_id': _testSubject.id,
            'episode_id': episodeId,
            'type': 2,
          },
        );
        final mutation = (await syncStore.pendingFor('tester')).last;
        expect(
          await syncStore.markFailure(
            mutation,
            '章节 $episodeId 上传失败',
            blocked: true,
          ),
          isTrue,
        );
      }
      await syncStore.enqueue(
        username: 'another',
        kind: BangumiMutationKind.collection,
        mutationKey: 'collection:8',
        payload: {'subject_id': 8, 'collection_type': 3},
      );
      final other = (await syncStore.pendingFor('another')).single;
      expect(
        await syncStore.markFailure(other, '其他账号失败', blocked: true),
        isTrue,
      );

      final api = _OfflineReplayApi()..offline = false;
      final controller = buildController(
        store: _MemoryTokenStore(config: config),
        oauth: _FailingOAuth(const BangumiOAuthException('网络暂时不可用')),
        api: api,
        syncStore: syncStore,
      );
      addTearDown(controller.dispose);

      await _waitFor(() => controller.state.phase == SessionPhase.signedIn);
      await _waitFor(() => controller.state.blockedSyncCount == 2);
      final issues = await controller.blockedSyncMutations();

      expect(await controller.retryBlockedMutation(issues.first), isNull);
      expect(api.replayed, hasLength(1));
      expect(controller.state.pendingSyncCount, 1);
      expect(controller.state.blockedSyncCount, 1);
      expect(await syncStore.blockedFor('tester'), hasLength(1));
      expect(await syncStore.blockedFor('another'), hasLength(1));
    },
  );

  Future<SessionController> undoController({
    BangumiApi? api,
    _MemorySnapshotCache? snapshot,
    BangumiSyncStore? queue,
  }) async {
    final controller = buildController(
      store: _MemoryTokenStore(config: config),
      oauth: _FailingOAuth(const BangumiOAuthException('网络暂时不可用')),
      api: api ?? _EpisodeReadApi(),
      snapshotCache: snapshot,
      syncStore: queue,
    );
    addTearDown(controller.dispose);
    await _waitFor(
      () =>
          controller.state.phase == SessionPhase.signedIn &&
          !controller.state.isLoadingCollections,
    );
    return controller;
  }

  Future<EpisodeUndo> mark(
    SessionController controller, {
    int episodeId = 7,
    int type = 2,
    int previousType = 0,
    Episode? episode,
  }) async {
    EpisodeUndo? undo;
    expect(
      await controller.setEpisode(
        subjectId: 99,
        episodeId: episodeId,
        type: type,
        previousType: previousType,
        episode:
            episode ?? _testEpisodeCollection(episodeId, episodeId - 6).episode,
        onUndoReady: (value) => undo = value,
        trackGlobalBusy: false,
      ),
      isNull,
    );
    return undo!;
  }

  test(
    'offline undo restores snapshot count and the durable queue final value',
    () async {
      final queue = _MemorySyncStore();
      final snapshot = _MemorySnapshotCache()
        ..episodeCollections[99] = [_testEpisodeCollection(7, 1)];
      final controller = await undoController(snapshot: snapshot, queue: queue);
      final undo = await mark(controller);
      expect(controller.state.collectionFor(99)!.episodeStatus, 1);
      expect(undo.message, contains('第 1 话'));
      expect(await controller.undoEpisode(undo), isNull);
      expect(controller.state.collectionFor(99)!.episodeStatus, 0);
      expect(snapshot.episodeCollections[99]!.single.type, 0);
      expect(
        (await queue.pendingFor(
          'tester',
          includeBlocked: true,
        )).single.payload['type'],
        0,
      );
      final revision = queue.mutations.single.revision;
      expect(await controller.undoEpisode(undo), isNotNull);
      expect(queue.mutations.single.revision, revision);
    },
  );

  test(
    'undo during upload survives acknowledgement and uploads compensation',
    () async {
      final api = _ControlledReplayApi();
      final queue = _MemorySyncStore();
      final controller = await undoController(api: api, queue: queue);
      final undo = await mark(controller);
      await api.firstUploadStarted.future;
      expect(await controller.undoEpisode(undo), isNull);
      expect(queue.mutations.single.payload['type'], 0);
      api.releaseFirstUpload.complete();
      await _waitFor(
        () =>
            api.replayed.length == 2 && controller.state.pendingSyncCount == 0,
      );
      expect(api.replayed.map((item) => item['type']), [2, 0]);
      expect(controller.state.collectionFor(99)!.episodeStatus, 0);
    },
  );

  test(
    'undo after upload creates a new compensation and preserves collection metadata',
    () async {
      final api = _EpisodeReadApi()..offline = false;
      final controller = await undoController(api: api);
      final undo = await mark(controller);
      await _waitFor(() => controller.state.pendingSyncCount == 0);
      expect(await controller.undoEpisode(undo), isNull);
      await _waitFor(
        () =>
            api.replayed.length == 2 && controller.state.pendingSyncCount == 0,
      );
      expect(api.replayed.map((item) => item['type']), [2, 0]);
      expect(controller.state.collectionFor(99)!.type, CollectionType.doing);
    },
  );

  test(
    'simultaneous episode edits accumulate counts and only the latest is undoable',
    () async {
      final controller = await undoController();
      final changes = await Future.wait([
        mark(controller),
        mark(controller, episodeId: 8),
      ]);
      expect(controller.state.collectionFor(99)!.episodeStatus, 2);
      expect(await controller.undoEpisode(changes.first), isNotNull);
      expect(controller.state.collectionFor(99)!.episodeStatus, 2);
      expect(await controller.undoEpisode(changes.last), isNull);
      expect(controller.state.collectionFor(99)!.episodeStatus, 1);
    },
  );

  test(
    'later modification of the same episode invalidates the earlier undo',
    () async {
      final controller = await undoController();
      final first = await mark(controller);
      final second = await mark(controller, type: 1, previousType: 2);
      expect(await controller.undoEpisode(first), isNotNull);
      expect(controller.state.lastEpisodeEdit!.type, 1);
      expect(await controller.undoEpisode(second), isNull);
      expect(controller.state.lastEpisodeEdit!.type, 2);
      expect(controller.state.collectionFor(99)!.episodeStatus, 1);
    },
  );

  test('completing a collection invalidates an earlier episode undo', () async {
    final controller = await undoController();
    final undo = await mark(controller);
    expect(
      await controller.changeCollection(
        _testSubject,
        CollectionType.done,
        rate: 9,
      ),
      isNull,
    );
    expect(await controller.undoEpisode(undo), isNotNull);
    expect(controller.state.collectionFor(99)!.type, CollectionType.done);
    expect(controller.state.collectionFor(99)!.rate, 9);
    expect(controller.state.collectionFor(99)!.episodeStatus, 1);
  });

  test(
    'special episode edits and undo never inflate main episode progress',
    () async {
      final controller = await undoController();
      const special = Episode(
        id: 77,
        type: 1,
        number: 1,
        sort: 1,
        name: 'SP',
        nameCn: '',
        airDate: '',
        description: '',
      );
      final undo = await mark(controller, episodeId: 77, episode: special);
      expect(controller.state.collectionFor(99)!.episodeStatus, 0);
      expect(await controller.undoEpisode(undo), isNull);
      expect(controller.state.collectionFor(99)!.episodeStatus, 0);
      expect(controller.state.lastEpisodeEdit!.type, 0);
    },
  );

  test('failed undo persistence retains the edit and allows retry', () async {
    final queue = _RejectingSyncStore();
    final controller = await undoController(queue: queue);
    final undo = await mark(controller);
    queue.fail = true;
    expect(await controller.undoEpisode(undo), isNotNull);
    expect(controller.state.collectionFor(99)!.episodeStatus, 1);
    expect(controller.pendingEpisodeUndo, same(undo));
    queue.fail = false;
    expect(await controller.undoEpisode(undo), isNull);
    expect(controller.state.collectionFor(99)!.episodeStatus, 0);
  });

  test(
    'late network chapters cannot replace an undo after both uploads complete',
    () async {
      final api = _EpisodeReadApi()..offline = false;
      final snapshot = _MemorySnapshotCache()
        ..episodeCollections[99] = [_testEpisodeCollection(7, 1)];
      final controller = await undoController(api: api, snapshot: snapshot);
      final undo = await mark(controller);
      await _waitFor(() => controller.state.pendingSyncCount == 0);
      final pending = Completer<List<UserEpisodeCollection>>();
      api.pending = pending.future;
      final loading = controller.loadEpisodeCollections(99);
      await controller.undoEpisode(undo);
      await _waitFor(() => controller.state.pendingSyncCount == 0);
      pending.complete([_testEpisodeCollection(7, 1).copyWith(type: 2)]);
      expect((await loading).single.type, 0);
      expect(snapshot.episodeCollections[99]!.single.type, 0);
    },
  );

  test(
    'old next-episode response cannot enqueue work for a replacement account',
    () async {
      final api = _EpisodeReadApi();
      final queue = _MemorySyncStore();
      final controller = await undoController(api: api, queue: queue);
      final pending = Completer<List<UserEpisodeCollection>>();
      api.pending = pending.future;
      final edit = controller.markNextEpisode(
        controller.state.collectionFor(99)!,
      );
      await Future<void>.delayed(Duration.zero);
      await controller.signOut();
      api.otherUser = true;
      expect(await controller.signIn('replacement-token'), isTrue);
      pending.complete([_testEpisodeCollection(7, 1)]);
      expect(await edit, isNotNull);
      expect(queue.mutations, isEmpty);
      expect(controller.state.user!.id, 2);
    },
  );

  test(
    'undo from before logout stays invalid after signing in as the same user',
    () async {
      final controller = await undoController();
      final undo = await mark(controller);
      await controller.signOut();
      expect(await controller.signIn('replacement-token'), isTrue);
      expect(await controller.undoEpisode(undo), isNotNull);
      expect(controller.pendingEpisodeUndo, isNull);
    },
  );

  test(
    'dismissed undo cannot be replayed through an old button callback',
    () async {
      final controller = await undoController();
      final undo = await mark(controller);
      controller.dismissEpisodeUndo(undo);
      expect(await controller.undoEpisode(undo), isNotNull);
      expect(controller.state.collectionFor(99)!.episodeStatus, 1);
    },
  );
  test(
    'coalescing an earlier episode key keeps the latest count after refresh and undo',
    () async {
      final controller = await undoController();
      await mark(controller);
      await mark(controller, episodeId: 8);
      final last = await mark(controller, type: 1, previousType: 2);
      expect(controller.state.collectionFor(99)!.episodeStatus, 1);
      await controller.refresh();
      expect(controller.state.collectionFor(99)!.episodeStatus, 1);
      expect(await controller.undoEpisode(last), isNull);
      await controller.refresh();
      expect(controller.state.collectionFor(99)!.episodeStatus, 2);
    },
  );
  test(
    'concurrent edits to different subjects keep a valid revision for the latest undo',
    () async {
      final controller = await undoController();
      const other = Subject(
        id: 100,
        name: 'Other',
        nameCn: '',
        imageUrl: '',
        summary: '',
        episodeCount: 12,
        score: 0,
        rank: 0,
        date: '',
      );
      await controller.changeCollection(other, CollectionType.doing);
      await Future.wait([
        controller.setEpisode(
          subjectId: 99,
          episodeId: 7,
          type: 2,
          previousType: 0,
        ),
        controller.setEpisode(
          subjectId: 100,
          episodeId: 70,
          type: 2,
          previousType: 0,
        ),
      ]);
      final undo = controller.pendingEpisodeUndo!;
      expect(await controller.undoEpisode(undo), isNull);
      expect(
        controller.state.collectionFor(undo.change.subjectId)!.episodeStatus,
        0,
      );
      expect(
        controller.state
            .collectionFor(undo.change.subjectId == 99 ? 100 : 99)!
            .episodeStatus,
        1,
      );
    },
  );
  test(
    'discarding a rejected edit invalidates undo and removes its local overlay',
    () async {
      final queue = _MemorySyncStore();
      final controller = await undoController(queue: queue);
      await mark(controller);
      await _waitFor(() => !controller.state.isSyncing);
      final mutation = queue.mutations.single;
      await queue.markFailure(mutation, 'rejected', blocked: true);
      final issue = (await queue.blockedFor('tester')).single;
      expect(await controller.discardBlockedMutation(issue), isNull);
      expect(controller.pendingEpisodeUndo, isNull);
      final episodes = await controller.applyPendingEpisodeChanges(99, [
        _testEpisodeCollection(7, 1),
      ], afterRevision: 0);
      expect(episodes.single.type, 0);
      await controller.refresh();
      expect(controller.state.collectionFor(99)!.episodeStatus, 0);
    },
  );
  test(
    'new-account pending edits resume after the previous account upload settles',
    () async {
      final api = _SwitchingControlledApi();
      final controller = await undoController(api: api);
      await controller.changeCollection(_testSubject, CollectionType.wish);
      await api.firstUploadStarted.future;
      await controller.signOut();
      api.secondAccount = true;
      expect(await controller.signIn('new-token'), isTrue);
      expect(
        await controller.setEpisode(
          subjectId: 99,
          episodeId: 7,
          type: 2,
          previousType: 0,
        ),
        isNull,
      );
      expect(api.replayed, hasLength(1));
      api.releaseFirstUpload.complete();
      await _waitFor(
        () =>
            api.replayed.length == 2 && controller.state.pendingSyncCount == 0,
      );
      expect(controller.state.user!.id, 2);
      expect(api.replayed.last['episode_id'], 7);
    },
  );

  test(
    'queued manual retry from previous account does not unblock next account',
    () async {
      final api = _SwitchingControlledApi();
      final syncStore = _MemorySyncStore();
      await syncStore.enqueue(
        username: 'second',
        kind: BangumiMutationKind.episode,
        mutationKey: 'episode:99',
        payload: {'subject_id': _testSubject.id, 'episode_id': 99, 'type': 2},
      );
      final seeded = (await syncStore.pendingFor(
        'second',
        includeBlocked: true,
      )).single;
      expect(
        await syncStore.markFailure(seeded, 'HTTP 400', blocked: true),
        isTrue,
      );

      final controller = await undoController(api: api, queue: syncStore);
      await controller.changeCollection(_testSubject, CollectionType.wish);
      await api.firstUploadStarted.future;

      final staleManualRetry = controller.syncPendingChanges(
        retryBlocked: true,
      );
      await controller.signOut();
      api.secondAccount = true;
      expect(await controller.signIn('new-token'), isTrue);

      api.releaseFirstUpload.complete();
      await staleManualRetry;

      expect(controller.state.user!.username, 'second');
      expect(controller.state.blockedSyncCount, 1);
      expect(await syncStore.blockedFor('second'), hasLength(1));
      expect(api.replayed, hasLength(1));
    },
  );

  test(
    'a completed authorization survives a transient account-check failure',
    () async {
      final store = _MemoryTokenStore(config: null)
        ..accessToken = null
        ..refreshToken = null
        ..expiresAt = null;
      final api = _RecoverableMeApi(); // offline by default
      final controller = buildController(
        store: store,
        oauth: _StubAuthorizeOAuth(),
        api: api,
      );
      addTearDown(controller.dispose);
      await _waitFor(() => controller.state.phase == SessionPhase.signedOut);

      expect(await controller.signInWithOAuth(config), isFalse);
      // The browser step already succeeded; the user must not repeat it.
      expect(controller.state.phase, SessionPhase.signedOut);
      expect(controller.state.canRetrySignIn, isTrue);
      expect(controller.state.hasPendingVerification, isTrue);
      // An unverified token must never replace a saved login.
      expect(store.accessToken, isNull);
      expect(store.config, isNull);

      api.offline = false;
      await controller.retrySavedSignIn();
      expect(controller.state.phase, SessionPhase.signedIn);
      expect(controller.state.hasPendingVerification, isFalse);
      expect(store.accessToken, 'oauth-access-token');
      expect(store.config, config);
    },
  );

  test(
    'a newly verified login repairs an unreadable old credential record',
    () async {
      final store = _CorruptCredentialStore();
      final controller = buildController(store: store, oauth: BangumiOAuth());
      addTearDown(controller.dispose);
      await _waitFor(() => controller.state.phase == SessionPhase.signedOut);
      expect(await controller.signIn('replacement-token'), isTrue);
      expect(store.accessToken, 'replacement-token');
      expect(store.verifiedUser?.username, 'tester');
    },
  );

  test('a retryable 401 preserves a saved personal credential', () async {
    final store = _MemoryTokenStore(config: null)..refreshToken = null;
    final controller = buildController(
      store: store,
      oauth: BangumiOAuth(),
      api: _FailingMeApi(
        const BangumiApiException('线路未能验证登录', statusCode: 401, retryable: true),
      ),
    );
    addTearDown(controller.dispose);
    await _waitFor(() => controller.state.phase == SessionPhase.signedOut);
    expect(store.accessToken, 'stored-access-token');
    expect(store.clearCalls, 0);
    expect(controller.state.canRetrySignIn, isTrue);
  });

  test(
    'a retryable 401 retains completed OAuth for verification retry',
    () async {
      final store = _MemoryTokenStore(config: null)
        ..accessToken = null
        ..refreshToken = null;
      final controller = buildController(
        store: store,
        oauth: _StubAuthorizeOAuth(),
        api: _FailingMeApi(
          const BangumiApiException(
            '线路未能验证登录',
            statusCode: 401,
            retryable: true,
          ),
        ),
      );
      addTearDown(controller.dispose);
      await _waitFor(() => controller.state.phase == SessionPhase.signedOut);
      expect(await controller.signInWithOAuth(config), isFalse);
      expect(controller.state.hasPendingVerification, isTrue);
      expect(controller.state.canRetrySignIn, isTrue);
      expect(store.accessToken, isNull);
    },
  );

  test('an authorization whose token is rejected is not kept', () async {
    final store = _MemoryTokenStore(config: null)
      ..accessToken = null
      ..refreshToken = null
      ..expiresAt = null;
    final controller = buildController(
      store: store,
      oauth: _StubAuthorizeOAuth(),
      api: _RejectingMeApi(),
    );
    addTearDown(controller.dispose);
    await _waitFor(() => controller.state.phase == SessionPhase.signedOut);

    expect(await controller.signInWithOAuth(config), isFalse);
    // A 401 means the credential itself is bad; retrying it is pointless and
    // the user genuinely needs to authorize again.
    expect(controller.state.hasPendingVerification, isFalse);
    expect(controller.state.canRetrySignIn, isFalse);
    expect(store.accessToken, isNull);
  });

  test(
    'a bundled account snapshot cannot sign in an unbound saved token',
    () async {
      final cache = _MemorySnapshotCache()
        ..lastUser = const BangumiUser(
          id: 999,
          username: 'bundled-developer',
          nickname: 'Developer',
          avatarUrl: '',
        )
        ..collections['bundled-developer'] = const [_testCollection];
      final store = _MemoryTokenStore(config: null)..refreshToken = null;
      final controller = buildController(
        store: store,
        oauth: BangumiOAuth(),
        api: _FailingMeApi(const BangumiApiException('offline')),
        snapshotCache: cache,
      );
      addTearDown(controller.dispose);
      final users = <String>[];
      controller.addListener((state) {
        if (state.user != null) users.add(state.user!.username);
      });
      await _waitFor(() => controller.state.phase == SessionPhase.signedOut);
      expect(users, isEmpty);
      expect(controller.state.collections, isEmpty);
      expect(controller.state.canRetrySignIn, isTrue);
      expect(store.accessToken, 'stored-access-token');
      expect(store.verifiedUser, isNull);
    },
  );

  test(
    'trusted identity wins over an unrelated bundled last-user snapshot',
    () async {
      const owner = BangumiUser(
        id: 1,
        username: 'tester',
        nickname: 'Owner',
        avatarUrl: '',
      );
      final cache = _MemorySnapshotCache()
        ..lastUser = const BangumiUser(
          id: 999,
          username: 'bundled',
          nickname: 'Bundled',
          avatarUrl: '',
        )
        ..collections['bundled'] = const [_testCollection];
      final controller = buildController(
        store: _MemoryTokenStore(config: null)..verifiedUser = owner,
        oauth: BangumiOAuth(),
        api: _FailingMeApi(const BangumiApiException('offline')),
        snapshotCache: cache,
      );
      addTearDown(controller.dispose);
      await _waitFor(() => controller.state.phase == SessionPhase.signedIn);
      expect(controller.state.user?.username, 'tester');
      expect(controller.state.collections, isEmpty);
    },
  );

  test(
    'successful legacy verification binds identity for the next offline start',
    () async {
      final store = _MemoryTokenStore(config: null)..refreshToken = null;
      final cache = _MemorySnapshotCache();
      final first = buildController(
        store: store,
        oauth: BangumiOAuth(),
        snapshotCache: cache,
      );
      await _waitFor(() => first.state.phase == SessionPhase.signedIn);
      expect(store.verifiedUser?.username, 'tester');
      first.dispose();
      final next = buildController(
        store: store,
        oauth: BangumiOAuth(),
        snapshotCache: cache,
        api: _FailingMeApi(const BangumiApiException('offline')),
      );
      addTearDown(next.dispose);
      await _waitFor(() => next.state.phase == SessionPhase.signedIn);
      expect(next.state.user?.username, 'tester');
    },
  );

  test('a bundled snapshot without any credential stays signed out', () async {
    final controller = buildController(
      store: _MemoryTokenStore(config: null)
        ..accessToken = null
        ..refreshToken = null,
      oauth: BangumiOAuth(),
      snapshotCache: _MemorySnapshotCache()
        ..lastUser = const BangumiUser(
          id: 999,
          username: 'bundled',
          nickname: 'Bundled',
          avatarUrl: '',
        ),
    );
    addTearDown(controller.dispose);
    await _waitFor(() => controller.state.phase == SessionPhase.signedOut);
    expect(controller.state.user, isNull);
  });
}

const _testSubject = Subject(
  id: 99,
  name: 'late',
  nameCn: '迟到结果',
  imageUrl: '',
  summary: '',
  episodeCount: 1,
  score: 0,
  rank: 0,
  date: '',
);

const _testCollection = UserCollection(
  subjectId: 99,
  type: CollectionType.doing,
  rate: 0,
  episodeStatus: 0,
  updatedAt: null,
  subject: _testSubject,
);

UserEpisodeCollection _testEpisodeCollection(int id, int number) =>
    UserEpisodeCollection(
      episode: Episode(
        id: id,
        type: 0,
        number: number.toDouble(),
        sort: number.toDouble(),
        name: 'Episode $number',
        nameCn: '第$number话',
        airDate: '',
        description: '',
      ),
      type: 0,
      updatedAt: 0,
    );

Future<void> _waitFor(bool Function() condition) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('Timed out waiting for asynchronous session state');
}

class _FailingOAuth extends BangumiOAuth {
  _FailingOAuth(this.error);

  final BangumiOAuthException error;

  @override
  Future<OAuthTokenBundle> refresh(
    OAuthConfig config,
    String refreshToken,
  ) async {
    throw error;
  }
}

class _AuthorizeFailingOAuth extends BangumiOAuth {
  _AuthorizeFailingOAuth(this.error);

  final BangumiOAuthException error;

  @override
  Future<OAuthTokenBundle> authorize(
    OAuthConfig config, {
    OAuthAuthorizationLauncher? launchAuthorization,
  }) async {
    throw error;
  }
}

/// Invokes [onAuthorize] while still inside authorize so the session phase
/// can be asserted before tokens exist.
class _PhaseObservingOAuth extends BangumiOAuth {
  void Function()? onAuthorize;

  @override
  Future<OAuthTokenBundle> authorize(
    OAuthConfig config, {
    OAuthAuthorizationLauncher? launchAuthorization,
  }) async {
    onAuthorize?.call();
    // Never-completing callback: this test only cares about the session phase
    // around the launcher call, not a full code exchange.
    final pendingCallback = Completer<Uri>().future;
    final opened = launchAuthorization == null
        ? true
        : await launchAuthorization(
            Uri.parse('https://bgm.tv/oauth/authorize'),
            pendingCallback,
          );
    if (!opened) {
      throw const BangumiOAuthException('已取消 Bangumi 授权', isCancelled: true);
    }
    throw const BangumiOAuthException('unexpected open');
  }
}

class _DelayedMeApi extends _FakeBangumiApi {
  final completer = Completer<BangumiUser>();
  int meCalls = 0;

  @override
  Future<BangumiUser> getMe() {
    meCalls++;
    return completer.future;
  }
}

class _FailingMeApi extends _FakeBangumiApi {
  _FailingMeApi(this.error);

  final BangumiApiException error;

  @override
  Future<BangumiUser> getMe() async => throw error;
}

class _MemorySnapshotCache extends SnapshotCache {
  BangumiUser? lastUser;
  int? accessCheckUser;

  @override
  Future<bool> readAccessCheckPending(int userId) async =>
      accessCheckUser == userId;

  @override
  Future<void> writeAccessCheckPending(int? userId) async {
    accessCheckUser = userId;
  }

  final Map<String, List<UserCollection>> collections = {};
  final Map<int, List<UserEpisodeCollection>> episodeCollections = {};

  @override
  Future<void> invalidateCollection(String username, int subjectId) async {
    final key = username.trim().toLowerCase();
    final current = collections[key];
    if (current == null) return;
    final retained = current
        .where((item) => item.subjectId != subjectId)
        .toList();
    if (retained.isEmpty) {
      collections.remove(key);
    } else {
      collections[key] = retained;
    }
  }

  @override
  Future<BangumiUser?> readLastUser() async => lastUser;

  @override
  Future<void> writeLastUser(BangumiUser user) async {
    lastUser = user;
  }

  @override
  Future<void> clearLastUser() async {
    lastUser = null;
  }

  @override
  Future<List<UserCollection>?> readCollections(String username) async =>
      collections[username.trim().toLowerCase()];

  @override
  Future<void> writeCollections(
    String username,
    List<UserCollection> items,
  ) async {
    collections[username.trim().toLowerCase()] = items;
  }

  @override
  Future<void> clearCollections(String username) async {
    collections.remove(username.trim().toLowerCase());
  }

  @override
  Future<List<UserEpisodeCollection>?> readEpisodeCollections(
    int subjectId, {
    String? username,
  }) async => episodeCollections[subjectId];

  @override
  Future<void> writeEpisodeCollections(
    int subjectId,
    List<UserEpisodeCollection> episodes, {
    String? username,
  }) async {
    episodeCollections[subjectId] = episodes;
  }

  @override
  Future<void> clearEpisodeCollections(
    int subjectId, {
    String? username,
  }) async {
    episodeCollections.remove(subjectId);
  }
}

class _MemorySyncStore extends BangumiSyncStore {
  @override
  Future<Map<String, int>> episodeActivityDays(String username) async =>
      const {};

  @override
  Future<bool> recordBulkActivity(
    PendingBangumiMutation mutation,
    List<Map<String, int>> episodes,
  ) async => false;

  final List<PendingBangumiMutation> mutations = [];
  var _nextId = 1;

  @override
  Future<void> enqueue({
    required String username,
    required BangumiMutationKind kind,
    required String mutationKey,
    required Map<String, dynamic> payload,
  }) async {
    final index = mutations.indexWhere(
      (item) => item.username == username && item.mutationKey == mutationKey,
    );
    if (index < 0) {
      mutations.add(
        PendingBangumiMutation(
          id: _nextId++,
          username: username,
          kind: kind,
          mutationKey: mutationKey,
          payload: Map<String, dynamic>.from(payload),
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          revision: 1,
          attempts: 0,
          blocked: false,
        ),
      );
      return;
    }
    final existing = mutations[index];
    mutations.removeAt(index);
    mutations.add(
      PendingBangumiMutation(
        id: _nextId++,
        username: username,
        kind: kind,
        mutationKey: mutationKey,
        payload: Map<String, dynamic>.from(payload),
        createdAt: existing.createdAt,
        updatedAt: DateTime.now(),
        revision: existing.revision + 1,
        attempts: 0,
        blocked: false,
      ),
    );
  }

  @override
  Future<List<PendingBangumiMutation>> pendingFor(
    String username, {
    bool includeBlocked = false,
  }) async => [
    for (final item in mutations)
      if (item.username == username && (includeBlocked || !item.blocked)) item,
  ];

  @override
  Future<List<PendingBangumiMutation>> blockedFor(String username) async => [
    for (final item in mutations.reversed)
      if (item.username == username && item.blocked) item,
  ];

  @override
  Future<int> countFor(String username) async =>
      mutations.where((item) => item.username == username).length;

  @override
  Future<int> blockedCountFor(String username) async => mutations
      .where((item) => item.username == username && item.blocked)
      .length;

  @override
  Future<bool> removeIfUnchanged(PendingBangumiMutation mutation) async {
    final before = mutations.length;
    mutations.removeWhere(
      (item) => item.id == mutation.id && item.revision == mutation.revision,
    );
    return mutations.length < before;
  }

  @override
  Future<bool> markFailure(
    PendingBangumiMutation mutation,
    String message, {
    required bool blocked,
  }) async {
    final index = mutations.indexWhere(
      (item) => item.id == mutation.id && item.revision == mutation.revision,
    );
    if (index < 0) return false;
    final item = mutations[index];
    mutations[index] = PendingBangumiMutation(
      id: item.id,
      username: item.username,
      kind: item.kind,
      mutationKey: item.mutationKey,
      payload: item.payload,
      createdAt: item.createdAt,
      updatedAt: DateTime.now(),
      revision: item.revision,
      attempts: item.attempts + 1,
      blocked: blocked,
      lastError: message,
    );
    return true;
  }

  @override
  Future<void> retryBlocked(String username) async {
    for (var index = 0; index < mutations.length; index++) {
      final item = mutations[index];
      if (item.username != username || !item.blocked) continue;
      mutations[index] = PendingBangumiMutation(
        id: item.id,
        username: item.username,
        kind: item.kind,
        mutationKey: item.mutationKey,
        payload: item.payload,
        createdAt: item.createdAt,
        updatedAt: DateTime.now(),
        revision: item.revision,
        attempts: 0,
        blocked: false,
      );
    }
  }

  @override
  Future<bool> retryIfUnchanged(PendingBangumiMutation mutation) async {
    final index = mutations.indexWhere(
      (item) =>
          item.id == mutation.id &&
          item.username == mutation.username &&
          item.revision == mutation.revision &&
          item.blocked,
    );
    if (index < 0) return false;
    final item = mutations[index];
    mutations[index] = PendingBangumiMutation(
      id: item.id,
      username: item.username,
      kind: item.kind,
      mutationKey: item.mutationKey,
      payload: item.payload,
      createdAt: item.createdAt,
      updatedAt: DateTime.now(),
      revision: item.revision,
      attempts: 0,
      blocked: false,
    );
    return true;
  }

  @override
  Future<bool> discardIfUnchanged(PendingBangumiMutation mutation) async {
    final before = mutations.length;
    mutations.removeWhere(
      (item) =>
          item.id == mutation.id &&
          item.username == mutation.username &&
          item.revision == mutation.revision &&
          item.blocked,
    );
    return mutations.length < before;
  }
}

class _FakeBangumiApi extends BangumiApi {
  @override
  Future<BangumiUser> getMe() async => const BangumiUser(
    id: 1,
    username: 'tester',
    nickname: 'Tester',
    avatarUrl: '',
  );

  @override
  Future<List<UserCollection>> getUserCollections(
    String username, {
    SubjectType? subjectType,
    CollectionType? collectionType,
    int? maxItems,
    Future<bool> Function(List<UserCollection> items)? onPage,
  }) async => const [];
}

class _PagedCollectionsApi extends _FakeBangumiApi {
  final started = Completer<void>();
  final lastPage = Completer<List<UserCollection>>();
  Future<bool> Function(List<UserCollection>)? publish;

  @override
  Future<void> replayPendingMutation(
    BangumiMutationKind kind,
    Map<String, dynamic> payload,
  ) async => throw const BangumiApiException('offline', retryable: true);

  @override
  Future<List<UserCollection>> getUserCollections(
    String username, {
    SubjectType? subjectType,
    CollectionType? collectionType,
    int? maxItems,
    Future<bool> Function(List<UserCollection> items)? onPage,
  }) async {
    if (subjectType != SubjectType.anime) return const [];
    publish = onPage;
    await onPage?.call(const [_testCollection]);
    started.complete();
    return lastPage.future;
  }
}

class _OfflineReplayApi extends _FakeBangumiApi {
  bool offline = true;
  final List<Map<String, dynamic>> replayed = [];

  @override
  Future<List<UserCollection>> getUserCollections(
    String username, {
    SubjectType? subjectType,
    CollectionType? collectionType,
    int? maxItems,
    Future<bool> Function(List<UserCollection> items)? onPage,
  }) async =>
      subjectType == SubjectType.anime ? const [_testCollection] : const [];

  @override
  Future<void> replayPendingMutation(
    BangumiMutationKind kind,
    Map<String, dynamic> payload,
  ) async {
    if (offline) {
      throw const BangumiApiException('没有网络', retryable: true);
    }
    replayed.add(Map<String, dynamic>.from(payload));
  }
}

class _FreshEpisodeApi extends _OfflineReplayApi {
  _FreshEpisodeApi() {
    offline = false;
  }

  int episodeCollectionCalls = 0;

  @override
  Future<List<UserEpisodeCollection>> getEpisodeCollections(
    int subjectId, {
    int? episodeType = 0,
  }) async {
    episodeCollectionCalls++;
    return [
      _testEpisodeCollection(7, 1).copyWith(type: 2),
      _testEpisodeCollection(8, 2),
    ];
  }
}

class _ControlledReplayApi extends _OfflineReplayApi {
  _ControlledReplayApi() {
    offline = false;
  }

  final firstUploadStarted = Completer<void>();
  final releaseFirstUpload = Completer<void>();

  @override
  Future<void> replayPendingMutation(
    BangumiMutationKind kind,
    Map<String, dynamic> payload,
  ) async {
    replayed.add(Map<String, dynamic>.from(payload));
    if (replayed.length == 1) {
      firstUploadStarted.complete();
      await releaseFirstUpload.future;
    }
  }
}

class _DelayedRefreshBangumiApi extends _FakeBangumiApi {
  bool delayNextAnimeLoad = false;
  Completer<List<UserCollection>>? pendingAnimeLoad;

  @override
  Future<List<UserCollection>> getUserCollections(
    String username, {
    SubjectType? subjectType,
    CollectionType? collectionType,
    int? maxItems,
    Future<bool> Function(List<UserCollection> items)? onPage,
  }) {
    if (delayNextAnimeLoad && subjectType == SubjectType.anime) {
      delayNextAnimeLoad = false;
      final completer = Completer<List<UserCollection>>();
      pendingAnimeLoad = completer;
      return completer.future;
    }
    return Future.value(const []);
  }
}

class _DelayedOtherTypeBangumiApi extends _FakeBangumiApi {
  bool delayNextOtherTypeLoad = false;
  Completer<List<UserCollection>>? pendingOtherTypeLoad;

  @override
  Future<List<UserCollection>> getUserCollections(
    String username, {
    SubjectType? subjectType,
    CollectionType? collectionType,
    int? maxItems,
    Future<bool> Function(List<UserCollection> items)? onPage,
  }) {
    if (delayNextOtherTypeLoad &&
        subjectType != null &&
        subjectType != SubjectType.anime) {
      delayNextOtherTypeLoad = false;
      final completer = Completer<List<UserCollection>>();
      pendingOtherTypeLoad = completer;
      return completer.future;
    }
    return Future.value(const []);
  }
}

class _HangingAuthorizeOAuth extends BangumiOAuth {
  final Completer<OAuthTokenBundle> completer = Completer<OAuthTokenBundle>();

  @override
  Future<OAuthTokenBundle> authorize(
    OAuthConfig config, {
    OAuthAuthorizationLauncher? launchAuthorization,
  }) => completer.future;
}

class _DeferredRefreshOAuth extends BangumiOAuth {
  final result = Completer<OAuthTokenBundle>();
  @override
  Future<OAuthTokenBundle> refresh(OAuthConfig config, String refreshToken) =>
      result.future;
}

class _DelayedTokenWriteStore extends _MemoryTokenStore {
  _DelayedTokenWriteStore(OAuthConfig config) : super(config: config);
  final entered = Completer<void>();
  final release = Completer<void>();
  @override
  Future<void> writeTokens(OAuthTokenBundle tokens) async {
    entered.complete();
    await release.future;
    await super.writeTokens(tokens);
  }
}

class _RecoverableMeApi extends _FakeBangumiApi {
  bool offline = true;
  @override
  Future<BangumiUser> getMe() async {
    if (offline) throw const BangumiApiException('offline', retryable: true);
    return super.getMe();
  }
}

class _FailedSnapshotWrites extends _MemorySnapshotCache {
  @override
  Future<void> writeLastUser(BangumiUser user) async =>
      throw StateError('cache unavailable');
}

class _MemoryWebsiteSessionStore extends WebsiteSessionStore {
  WebsiteSessionSnapshot? snapshot;

  @override
  Future<WebsiteSessionSnapshot?> read() async => snapshot;

  @override
  Future<void> write(WebsiteSessionSnapshot snapshot) async {
    this.snapshot = snapshot;
  }

  @override
  Future<void> clear() async {
    snapshot = null;
  }
}

class _MemoryTokenStore extends TokenStore {
  _MemoryTokenStore({required this.config});

  String? accessToken = 'stored-access-token';
  String? refreshToken = 'stored-refresh-token';
  DateTime? expiresAt = DateTime.now().subtract(const Duration(minutes: 1));
  OAuthConfig? config;
  int clearCalls = 0;
  bool failClear = false;
  BangumiUser? verifiedUser;

  @override
  Future<BangumiUser?> readVerifiedUser(String token) async =>
      token == accessToken ? verifiedUser : null;

  @override
  Future<void> bindVerifiedUser(String expectedToken, BangumiUser user) async {
    if (accessToken != expectedToken) throw StateError('Changed credential');
    verifiedUser = user;
  }

  @override
  Future<void> write(String token) async {
    verifiedUser = null;
    accessToken = token;
    refreshToken = null;
    expiresAt = null;
  }

  @override
  Future<void> writeOAuthSession(
    OAuthConfig config,
    OAuthTokenBundle tokens,
  ) async {
    verifiedUser = null;
    await writeTokens(tokens);
    this.config = config;
  }

  @override
  Future<String?> read() async => accessToken;

  @override
  Future<String?> readRefreshToken() async => refreshToken;

  @override
  Future<DateTime?> readExpiresAt() async => expiresAt;

  @override
  Future<OAuthConfig?> readOAuthConfig() async => config;

  @override
  Future<BangumiNetworkRoute> readNetworkRoute() async =>
      BangumiNetworkRoute.official;

  bool failWriteNetworkRoute = false;
  BangumiNetworkRoute? storedNetworkRoute;

  @override
  Future<void> writeNetworkRoute(BangumiNetworkRoute route) async {
    if (failWriteNetworkRoute) {
      throw StateError('secure storage unavailable');
    }
    storedNetworkRoute = route;
  }

  @override
  Future<void> writeTokens(OAuthTokenBundle tokens) async {
    accessToken = tokens.accessToken;
    refreshToken = tokens.refreshToken;
    expiresAt = tokens.expiresAt;
  }

  @override
  Future<void> clear() async {
    clearCalls++;
    if (failClear) throw StateError('storage unavailable');
    verifiedUser = null;
    accessToken = null;
    refreshToken = null;
    expiresAt = null;
  }
}

class _EpisodeReadApi extends _OfflineReplayApi {
  Future<List<UserEpisodeCollection>>? pending;
  bool otherUser = false;
  @override
  Future<BangumiUser> getMe() => otherUser
      ? Future.value(
          const BangumiUser(
            id: 2,
            username: 'second',
            nickname: 'Second',
            avatarUrl: '',
          ),
        )
      : super.getMe();
  @override
  Future<List<UserEpisodeCollection>> getEpisodeCollections(
    int subjectId, {
    int? episodeType = 0,
  }) async => pending ?? [_testEpisodeCollection(7, 1)];
}

class _RejectingSyncStore extends _MemorySyncStore {
  bool fail = false;
  @override
  Future<void> enqueue({
    required String username,
    required BangumiMutationKind kind,
    required String mutationKey,
    required Map<String, dynamic> payload,
  }) {
    if (fail) throw StateError('disk full');
    return super.enqueue(
      username: username,
      kind: kind,
      mutationKey: mutationKey,
      payload: payload,
    );
  }
}

class _CorruptCredentialStore extends _MemoryTokenStore {
  _CorruptCredentialStore() : super(config: null);
  bool corrupt = true;

  @override
  Future<String?> read() async {
    if (corrupt) throw const FormatException('damaged saved credentials');
    return super.read();
  }

  @override
  Future<void> write(String token) async {
    await super.write(token);
    corrupt = false;
  }
}

class _StubAuthorizeOAuth extends BangumiOAuth {
  @override
  Future<OAuthTokenBundle> authorize(
    OAuthConfig config, {
    OAuthAuthorizationLauncher? launchAuthorization,
  }) async => OAuthTokenBundle(
    accessToken: 'oauth-access-token',
    refreshToken: 'oauth-refresh-token',
    expiresAt: DateTime.now().add(const Duration(days: 7)),
  );
}

class _RejectingMeApi extends _FakeBangumiApi {
  @override
  Future<BangumiUser> getMe() async =>
      throw const BangumiApiException('Access Token 无效', statusCode: 401);
}

class _SwitchingControlledApi extends _ControlledReplayApi {
  bool secondAccount = false;
  @override
  Future<BangumiUser> getMe() => secondAccount
      ? Future.value(
          const BangumiUser(
            id: 2,
            username: 'second',
            nickname: 'Second',
            avatarUrl: '',
          ),
        )
      : super.getMe();
}
