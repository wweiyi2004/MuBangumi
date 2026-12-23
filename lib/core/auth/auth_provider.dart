import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../api/bgm_html_parser.dart';
import '../api/koma_http.dart';
import '../models/bangumi_models.dart';
import 'native_cookie_bridge.dart';

const String komaUserAgent =
    'MuBangumi/3.0.0 (https://github.com/wweiyi2004/MuBangumi)';
const String komaDefaultWebUserAgent =
    'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

class AuthState {
  final String? accessToken;
  final String? webCookie;

  /// Exact browser User-Agent captured from the WebView during website login.
  /// Cloudflare binds `cf_clearance` & session cookies to this exact User-Agent!
  final String? webUserAgent;

  final BgmUser? user;
  final bool isLoading;
  final String? error;

  /// Monotonically increases whenever the signed-in account changes or logs out,
  /// preventing stale in-flight responses from polluting a different account.
  final int accountRevision;

  const AuthState({
    this.accessToken,
    this.webCookie,
    this.webUserAgent,
    this.user,
    this.isLoading = false,
    this.error,
    this.accountRevision = 0,
  });

  bool get isAuthenticated =>
      (accessToken != null && accessToken!.isNotEmpty) ||
      (webCookie != null && webCookie!.isNotEmpty);

  /// Normalized account key for SQLite namespacing (`''` when guest).
  String get accountKey => user?.handle.trim().toLowerCase() ?? '';

  /// True if we hold a real Bangumi web cookie (`chii_auth` or `chiiNextSessionID`).
  bool get hasWebSession => webCookie != null && webCookie!.isNotEmpty;

  /// True specifically if classic `bgm.tv` `chii_auth` cookie is present (required for PMs).
  bool get hasPmCookie => NativeCookieBridge.hasClassicAuth(webCookie);

  /// True if `next.bgm.tv` `chiiNextSessionID` cookie is present.
  bool get hasNextSessionCookie => NativeCookieBridge.hasNextSession(webCookie);

  /// Effective User-Agent sent on classic `bgm.tv` HTML / PM requests.
  String get effectiveWebUserAgent {
    final ua = webUserAgent?.trim();
    if (ua != null &&
        ua.isNotEmpty &&
        ua.length <= 1024 &&
        !RegExp(r'[\x00-\x1f\x7f]').hasMatch(ua)) {
      return ua;
    }
    return komaDefaultWebUserAgent;
  }

  AuthState copyWith({
    String? accessToken,
    String? webCookie,
    String? webUserAgent,
    BgmUser? user,
    bool? isLoading,
    String? error,
    int? accountRevision,
    bool clearError = false,
    bool clearWebSession = false,
    bool clearAll = false,
  }) {
    if (clearAll) {
      return AuthState(accountRevision: accountRevision ?? this.accountRevision);
    }
    return AuthState(
      accessToken: accessToken ?? this.accessToken,
      webCookie: clearWebSession ? null : (webCookie ?? this.webCookie),
      webUserAgent: clearWebSession ? null : (webUserAgent ?? this.webUserAgent),
      user: user ?? this.user,
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : (error ?? this.error),
      accountRevision: accountRevision ?? this.accountRevision,
    );
  }
}

class AuthNotifier extends Notifier<AuthState> {
  static const _kToken = 'mubangumi_access_token';
  static const _kCookie = 'mubangumi_web_cookie';
  static const _kWebUa = 'mubangumi_web_ua';
  static const _kLastUser = 'mubangumi_last_user';
  // Legacy key names kept solely for one-time silent migration on upgrade.
  static const _legacyKeyAliases = <String, String>{
    _kToken: 'koma_bgm_access_token',
    _kCookie: 'koma_bgm_web_cookie',
    _kWebUa: 'koma_bgm_web_ua',
    _kLastUser: 'koma_bgm_last_user',
  };
  final _secure = const FlutterSecureStorage();
  Future<void> _secretWriteChain = Future<void>.value();

  Future<T> _serializeSecretWrite<T>(Future<T> Function() action) {
    final next = _secretWriteChain.then((_) => action());
    _secretWriteChain = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<void> _saveLastUser(BgmUser? user) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (user == null || (user.id <= 0 && user.username.isEmpty)) {
        await prefs.remove(_kLastUser);
        final legacyKey = _legacyKeyAliases[_kLastUser];
        if (legacyKey != null) await prefs.remove(legacyKey);
        return;
      }
      await prefs.setString(
        _kLastUser,
        jsonEncode({
          'id': user.id,
          'username': user.username,
          'nickname': user.nickname,
          'avatar': user.avatar,
        }),
      );
    } catch (_) {}
  }

  Future<BgmUser?> _readLastUser() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final legacyKey = _legacyKeyAliases[_kLastUser];
      var raw = prefs.getString(_kLastUser);
      if ((raw == null || raw.isEmpty) && legacyKey != null) {
        raw = prefs.getString(legacyKey);
        if (raw != null && raw.isNotEmpty) {
          await prefs.setString(_kLastUser, raw);
          await prefs.remove(legacyKey);
        }
      }
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final username = decoded['username']?.toString().trim() ?? '';
      final id = (decoded['id'] as num?)?.toInt() ?? 0;
      if (id <= 0 && username.isEmpty) return null;
      final nickname = decoded['nickname']?.toString().trim() ?? '';
      return BgmUser(
        id: id,
        username: username,
        nickname: nickname.isNotEmpty ? nickname : username,
        avatar: decoded['avatar']?.toString() ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  @override
  AuthState build() {
    const initial = AuthState(isLoading: true);
    _restoreSession(startRev: initial.accountRevision);
    return initial;
  }

  /// Reads sensitive credentials strictly from [FlutterSecureStorage] on native
  /// platforms. Performs a one-time migration & scrub if legacy keys or
  /// plaintext values exist from earlier releases.
  Future<String?> _readSecret(String key) async {
    final legacyKey = _legacyKeyAliases[key];
    if (!kIsWeb) {
      try {
        final secureVal = await _secure.read(key: key);
        if (secureVal != null && secureVal.isNotEmpty) {
          await _scrubLegacyPref(key);
          if (legacyKey != null) {
            await _scrubLegacyPref(legacyKey);
            try {
              await _secure.delete(key: legacyKey);
            } catch (_) {}
          }
          return secureVal;
        }
        if (legacyKey != null) {
          final legacySecureVal = await _secure.read(key: legacyKey);
          if (legacySecureVal != null && legacySecureVal.isNotEmpty) {
            try {
              await _secure.write(key: key, value: legacySecureVal);
              await _secure.delete(key: legacyKey);
            } catch (_) {}
            await _scrubLegacyPref(key);
            await _scrubLegacyPref(legacyKey);
            return legacySecureVal;
          }
        }
      } catch (_) {}
      // One-time migration from legacy SharedPreferences plaintext storage
      try {
        final prefs = await SharedPreferences.getInstance();
        final candidateKey = prefs.containsKey(key) ? key : legacyKey;
        final legacy =
            candidateKey != null ? prefs.getString(candidateKey) : null;
        if (legacy != null && legacy.isNotEmpty) {
          try {
            await _secure.write(key: key, value: legacy);
            await prefs.remove(key);
            if (legacyKey != null) await prefs.remove(legacyKey);
          } catch (_) {
            // Keep legacy value only if secure keystore is unavailable on host.
          }
          return legacy;
        }
      } catch (_) {}
      return null;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final val = prefs.getString(key);
      if (val != null && val.isNotEmpty) return val;
      if (legacyKey != null) {
        final oldVal = prefs.getString(legacyKey);
        if (oldVal != null && oldVal.isNotEmpty) {
          await prefs.setString(key, oldVal);
          await prefs.remove(legacyKey);
          return oldVal;
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _scrubLegacyPref(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey(key)) {
        await prefs.remove(key);
      }
    } catch (_) {}
  }

  /// Persists secrets strictly to [FlutterSecureStorage] on native platforms
  /// and ensures no plaintext copy remains in [SharedPreferences].
  Future<void> _writeSecret(String key, String? value) async {
    final legacyKey = _legacyKeyAliases[key];
    if (!kIsWeb) {
      try {
        if (value == null || value.isEmpty) {
          await _secure.delete(key: key);
        } else {
          await _secure.write(key: key, value: value);
        }
        if (legacyKey != null) {
          await _secure.delete(key: legacyKey);
        }
      } catch (_) {}
      await _scrubLegacyPref(key);
      if (legacyKey != null) await _scrubLegacyPref(legacyKey);
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (value == null || value.isEmpty) {
        await prefs.remove(key);
      } else {
        await prefs.setString(key, value);
      }
      if (legacyKey != null) await prefs.remove(legacyKey);
    } catch (_) {}
  }

  Future<void> _restoreSession({required int startRev}) async {
    final token = await _readSecret(_kToken);
    final cookie = await _readSecret(_kCookie);
    final webUa = await _readSecret(_kWebUa);
    final lastUser = await _readLastUser();
    if (!ref.mounted || state.accountRevision != startRev) return;
    if ((token == null || token.isEmpty) && (cookie == null || cookie.isEmpty)) {
      state = AuthState(
        isLoading: false,
        accountRevision: state.accountRevision,
      );
      return;
    }
    state = AuthState(
      accessToken: token,
      webCookie: cookie,
      webUserAgent: webUa,
      user: lastUser,
      isLoading: true,
      accountRevision: startRev,
    );
    final user = await _fetchMe(
      token: token,
      cookie: cookie,
      webUserAgent: webUa,
    );
    if (!ref.mounted || state.accountRevision != startRev) return;
    final effectiveUser = user ?? lastUser;
    if (user != null) {
      await _saveLastUser(user);
      if (!ref.mounted || state.accountRevision != startRev) return;
    }
    state = AuthState(
      accessToken: token,
      webCookie: cookie,
      webUserAgent: webUa,
      user: effectiveUser,
      isLoading: false,
      accountRevision: startRev,
    );
  }

  Future<bool> loginWithToken(String rawToken) async {
    final token = rawToken.trim();
    if (token.isEmpty) {
      state = state.copyWith(error: '请输入有效的 Bangumi Access Token');
      return false;
    }
    final rev = state.accountRevision;
    state = state.copyWith(isLoading: true, clearError: true);
    // Strictly verify PAT via API domain without mixing web cookies.
    final user = await _fetchMeViaApi(token);
    if (state.accountRevision != rev) return false;
    if (user == null) {
      state = state.copyWith(
        isLoading: false,
        error: 'Token 验证失败，请确认令牌未过期且网络通畅',
      );
      return false;
    }

    final switchedAccount = state.user != null &&
        state.user!.handle.isNotEmpty &&
        user.handle.isNotEmpty &&
        state.user!.handle.toLowerCase() != user.handle.toLowerCase();

    final nextRev = rev + 1;
    // Bump revision synchronously before persisting so concurrent responses abort.
    state = state.copyWith(
      accessToken: token,
      user: user,
      isLoading: false,
      clearError: true,
      clearWebSession: switchedAccount,
      accountRevision: nextRev,
    );

    await _serializeSecretWrite(() async {
      if (state.accountRevision != nextRev) return;
      if (switchedAccount) {
        await _writeSecret(_kCookie, null);
        await _writeSecret(_kWebUa, null);
        await NativeCookieBridge.clearBangumiCookies();
      }
      if (state.accountRevision != nextRev) return;
      await _writeSecret(_kToken, token);
      await _saveLastUser(user);
    });
    return state.accountRevision == nextRev;
  }

  /// Verifies and merges Bangumi Web Cookies (`chii_auth`, `chii_sid`, `chiiNextSessionID`)
  /// together with the exact WebView [userAgent] so Cloudflare/PM requests match seamlessly.
  Future<bool> loginWithWebCookie(
    String rawCookie, {
    String? userAgent,
    String? browserVerifiedHandle,
  }) async {
    final incoming = rawCookie.trim();
    if (incoming.isEmpty) {
      state = state.copyWith(error: '未获取到有效的 Bangumi 会话 Cookie');
      return false;
    }

    final hasIncomingAuth = NativeCookieBridge.hasClassicAuth(incoming) ||
        NativeCookieBridge.hasNextSession(incoming);
    if (!hasIncomingAuth) {
      state = state.copyWith(
        error: '未检测到有效登录凭证（缺少 chii_auth 或 chiiNextSessionID），请先在网页中完成登录',
      );
      return false;
    }

    final effectiveUa =
        (userAgent != null && userAgent.trim().isNotEmpty)
            ? userAgent.trim()
            : state.webUserAgent;

    final rev = state.accountRevision;
    final previousUser = state.user;
    final previousCookie = state.webCookie;
    state = state.copyWith(isLoading: true, clearError: true);

    // Strictly verify the INCOMING cookie alone first (never mix with old account cookies).
    BgmUser? user = await _fetchMeViaWebCookie(
      cookie: incoming,
      webUserAgent: effectiveUa,
    );
    if (state.accountRevision != rev) return false;

    if (user == null &&
        browserVerifiedHandle != null &&
        browserVerifiedHandle.trim().isNotEmpty) {
      final handle = browserVerifiedHandle.trim();
      final publicDio = KomaHttpPool.createPooledDio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 12),
          headers: {'User-Agent': komaUserAgent, 'Accept': 'application/json'},
        ),
      );
      user = await _enrichUserByHandle(publicDio, handle) ??
          BgmUser(
            id: 0,
            username: handle,
            nickname: handle,
          );
      if (state.accountRevision != rev) return false;
    }

    if (user == null && previousUser == null) {
      state = state.copyWith(
        isLoading: false,
        error: '会话验证未通过，请在网页中确认已显示个人头像后再点同步',
      );
      return false;
    }

    // Reject if verified web login belongs to a different account handle.
    // Never let fallback id == 0 bypass a handle mismatch.
    if (previousUser != null &&
        user != null &&
        previousUser.handle.isNotEmpty &&
        user.handle.isNotEmpty &&
        previousUser.handle.toLowerCase() != user.handle.toLowerCase()) {
      state = state.copyWith(
        isLoading: false,
        error:
            '网页登录账号 (@${user.handle}) 与当前账号 (@${previousUser.handle}) 不一致，请登录同一个 Bangumi 账号',
      );
      return false;
    }

    // Merge with existing cookies only when confirmed to belong to the same account.
    final sameAccount = previousUser != null &&
        user != null &&
        previousUser.handle.isNotEmpty &&
        previousUser.handle.toLowerCase() == user.handle.toLowerCase();
    final effectiveCookie = sameAccount
        ? NativeCookieBridge.mergeCookies(previousCookie, incoming)
        : incoming;
    final effectiveUser = user ?? previousUser;
    final nextRev = rev + 1;

    state = state.copyWith(
      webCookie: effectiveCookie,
      webUserAgent: effectiveUa,
      user: effectiveUser,
      isLoading: false,
      clearError: true,
      accountRevision: nextRev,
    );

    await _serializeSecretWrite(() async {
      if (state.accountRevision != nextRev) return;
      await _writeSecret(_kCookie, effectiveCookie);
      if (state.accountRevision != nextRev) return;
      if (effectiveUa != null && effectiveUa.isNotEmpty) {
        await _writeSecret(_kWebUa, effectiveUa);
      }
      if (effectiveUser != null) {
        await _saveLastUser(effectiveUser);
      }
    });
    return state.accountRevision == nextRev;
  }

  /// Clears only the website cookie session without signing out the API token.
  Future<void> clearWebSessionOnly() async {
    final nextRev = state.accountRevision + 1;
    state = state.copyWith(
      clearWebSession: true,
      accountRevision: nextRev,
    );
    await _serializeSecretWrite(() async {
      if (state.accountRevision != nextRev) return;
      await _writeSecret(_kCookie, null);
      await _writeSecret(_kWebUa, null);
      await NativeCookieBridge.clearBangumiCookies();
    });
  }

  /// Absorbs rotated `Set-Cookie` headers from `bgm.tv` responses so sessions stay fresh.
  Future<void> absorbSetCookies(
    List<String>? setCookieHeaders, {
    int? expectedRevision,
  }) async {
    final rev = expectedRevision ?? state.accountRevision;
    if (rev != state.accountRevision) return;
    if (setCookieHeaders == null || setCookieHeaders.isEmpty) return;
    final currentMap = NativeCookieBridge.parseCookieMap(state.webCookie ?? '');
    var changed = false;
    final expandedHeaders =
        NativeCookieBridge.splitCombinedSetCookies(setCookieHeaders);
    for (final raw in expandedHeaders) {
      final firstPart = raw.split(';').first.trim();
      final eq = firstPart.indexOf('=');
      if (eq <= 0) continue;
      final name = firstPart.substring(0, eq).trim();
      final value = firstPart.substring(eq + 1).trim();
      if (name.isEmpty) continue;
      if (value.isEmpty || value.toLowerCase() == 'deleted') {
        if (currentMap.remove(name) != null) changed = true;
      } else if (currentMap[name] != value) {
        currentMap[name] = value;
        changed = true;
      }
    }
    if (!changed) return;
    final merged =
        currentMap.entries.map((e) => '${e.key}=${e.value}').join('; ');
    if (state.accountRevision != rev) return;
    state = state.copyWith(
      webCookie: merged.isEmpty ? null : merged,
      clearWebSession: merged.isEmpty,
    );
    await _serializeSecretWrite(() async {
      if (state.accountRevision != rev) return;
      await _writeSecret(_kCookie, merged.isEmpty ? null : merged);
    });
  }

  Future<void> refreshProfile() async {
    if (!state.isAuthenticated) return;
    final rev = state.accountRevision;
    final user = await _fetchMe(
      token: state.accessToken,
      cookie: state.webCookie,
      webUserAgent: state.webUserAgent,
    );
    if (user != null && state.accountRevision == rev) {
      state = state.copyWith(user: user);
      await _saveLastUser(user);
    }
  }

  Future<void> logout() async {
    final nextRev = state.accountRevision + 1;
    // Bump revision & clear in-memory state synchronously before async wipes.
    state = AuthState(accountRevision: nextRev);
    await _serializeSecretWrite(() async {
      if (state.accountRevision != nextRev) return;
      await _writeSecret(_kToken, null);
      await _writeSecret(_kCookie, null);
      await _writeSecret(_kWebUa, null);
      await _saveLastUser(null);
      await NativeCookieBridge.clearBangumiCookies();
    });
  }

  Future<BgmUser?> _fetchMe({
    String? token,
    String? cookie,
    String? webUserAgent,
  }) async {
    if (token != null && token.isNotEmpty) {
      final apiUser = await _fetchMeViaApi(token);
      if (apiUser != null) return apiUser;
    }
    if (cookie != null && cookie.isNotEmpty) {
      return _fetchMeViaWebCookie(
        cookie: cookie,
        webUserAgent: webUserAgent,
      );
    }
    return null;
  }

  /// Verifies API credentials strictly via Bearer token (no website cookies).
  Future<BgmUser?> _fetchMeViaApi(String token) async {
    final apiDio = KomaHttpPool.createPooledDio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 12),
        headers: {
          'User-Agent': komaUserAgent,
          'Accept': 'application/json',
          'Authorization': 'Bearer $token',
        },
      ),
    );
    try {
      final res = await apiDio.get<Map<String, dynamic>>(
        'https://next.bgm.tv/p1/me',
      );
      if (res.data != null) {
        final basic = BgmUser.fromJson(res.data!);
        return await _enrichUserByHandle(apiDio, basic.handle) ?? basic;
      }
    } catch (_) {}

    try {
      final res = await apiDio.get<Map<String, dynamic>>(
        'https://api.bgm.tv/v0/me',
      );
      if (res.data != null) {
        final basic = BgmUser.fromJson(res.data!);
        return await _enrichUserByHandle(apiDio, basic.handle) ?? basic;
      }
    } catch (_) {}

    return null;
  }

  /// Verifies website session strictly via Cookie (no API Bearer token).
  Future<BgmUser?> _fetchMeViaWebCookie({
    required String cookie,
    String? webUserAgent,
  }) async {
    final ua = (webUserAgent != null && webUserAgent.isNotEmpty)
        ? webUserAgent
        : komaDefaultWebUserAgent;

    if (NativeCookieBridge.hasNextSession(cookie)) {
      final nextDio = KomaHttpPool.createPooledDio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 12),
          headers: {
            'User-Agent': ua,
            'Accept': 'application/json',
            'Cookie': cookie,
          },
        ),
      );
      try {
        final res = await nextDio.get<Map<String, dynamic>>(
          'https://next.bgm.tv/p1/me',
        );
        if (res.data != null) {
          final basic = BgmUser.fromJson(res.data!);
          return await _enrichUserByHandle(nextDio, basic.handle) ?? basic;
        }
      } catch (_) {}
    }

    if (NativeCookieBridge.hasClassicAuth(cookie)) {
      try {
        final webDio = KomaHttpPool.createPooledDio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 12),
            responseType: ResponseType.plain,
            followRedirects: true,
            validateStatus: (s) => s != null && s < 400,
            headers: {
              'User-Agent': ua,
              'Accept': 'text/html,application/xhtml+xml',
              'Cookie': cookie,
            },
          ),
        );
        final res = await webDio.get<String>('https://bgm.tv/pm/inbox.chii');
        final page = BgmHtmlPage(res.data ?? '');
        if (page.looksLikeLoginPage ||
            page.isCloudflareChallenge(
              cfMitigated: res.headers.value('cf-mitigated'),
            )) {
          return null;
        }
        final handle = page.signedInUser;
        if (handle != null && handle.isNotEmpty) {
          final publicDio = KomaHttpPool.createPooledDio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 12),
              headers: {'User-Agent': komaUserAgent, 'Accept': 'application/json'},
            ),
          );
          final enriched = await _enrichUserByHandle(publicDio, handle);
          if (enriched != null) return enriched;
          return BgmUser(id: 0, username: handle, nickname: handle);
        }
      } catch (_) {}
    }
    return null;
  }

  Future<BgmUser?> _enrichUserByHandle(Dio dio, String handle) async {
    try {
      final full = await dio.get<Map<String, dynamic>>(
        'https://next.bgm.tv/p1/users/${Uri.encodeComponent(handle)}',
      );
      if (full.data != null) return BgmUser.fromJson(full.data!);
    } catch (_) {}
    return null;
  }
}

final authProvider = NotifierProvider<AuthNotifier, AuthState>(
  AuthNotifier.new,
);
