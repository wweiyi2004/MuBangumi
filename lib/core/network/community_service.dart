import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/account_content_preferences.dart';
import '../../models/bangumi_index.dart';
import '../../models/bangumi_models.dart';
import '../../models/community_models.dart';
import '../../models/community_topic_submission.dart';
import '../auth/website_identity.dart';
import '../auth/website_session.dart';
import '../diagnostics/account_diagnostics.dart';
import '../json_parse.dart';
import '../storage/community_cache.dart';
import 'account_diagnostics_interceptor.dart';
import 'async_cache.dart';
import 'bangumi_smiles.dart';
import 'bangumi_user_agent.dart';
import 'community/community_request_errors.dart';
import 'community_html_parser.dart';
import 'community_p1_parser.dart';
import 'community_timeline_html_parser.dart';
import 'community_website_client.dart';
import 'community_write_client.dart';
import 'pm_html_parser.dart';

export 'community/community_request_errors.dart'
    show
        bangumiInternalErrorNotice,
        isBangumiInternalError,
        looksLikeWebsiteLoginPage,
        PrivateGroupMembershipException;

part 'community/community_content.dart';
part 'community/community_groups.dart';
part 'community/community_social.dart';
part 'community/community_timeline.dart';
part 'community/community_topics.dart';

abstract class _CommunityServiceBase {
  _CommunityServiceBase({
    Dio? htmlDio,
    Dio? p1Dio,
    WebsiteSessionStore? sessionStore,
    CommunityCache? cache,
    AccountDiagnostics? diagnostics,
  }) : _diagnostics = diagnostics ?? AccountDiagnostics(),
       _sessionStore = sessionStore ?? WebsiteSessionStore(),
       _persistentCache = cache ?? CommunityCache.shared,
       _htmlDio =
           htmlDio ??
           Dio(
             BaseOptions(
               baseUrl: 'https://bgm.tv',
               connectTimeout: const Duration(seconds: 12),
               receiveTimeout: const Duration(seconds: 20),
               responseType: ResponseType.plain,
               headers: const {
                 'User-Agent': muBangumiUserAgent,
                 'Accept': 'text/html,application/xhtml+xml',
               },
             ),
           ),
       _p1Dio =
           p1Dio ??
           Dio(
             BaseOptions(
               baseUrl: 'https://next.bgm.tv',
               connectTimeout: const Duration(seconds: 12),
               receiveTimeout: const Duration(seconds: 20),
               responseType: ResponseType.json,
               headers: const {
                 'User-Agent': muBangumiUserAgent,
                 'Accept': 'application/json',
               },
             ),
           ) {
    _htmlDio.interceptors.add(
      AccountDiagnosticsInterceptor(_diagnostics, AccountArea.communityWebsite),
    );
    _p1Dio.interceptors.add(
      AccountDiagnosticsInterceptor(_diagnostics, AccountArea.communityApi),
    );
  }

  Future<WebsiteSessionSnapshot> Function()? websiteSessionGuard;
  WebsiteSessionFailureReporter? onWebsiteSessionFailure;

  /// Called once on HTTP 401; return true if a new token was applied.
  Future<bool> Function()? onUnauthorizedRefresh;

  final Dio _htmlDio;
  final Dio _p1Dio;
  final AccountDiagnostics _diagnostics;
  final WebsiteSessionStore _sessionStore;
  final CommunityCache _persistentCache;

  final _htmlParser = CommunityHtmlParser();
  final _p1Parser = CommunityP1Parser();
  final _accountChanges = ValueNotifier<String?>(null);
  final _contentPreferencesChanges = ValueNotifier<int>(0);
  final _cacheOwners = <String>{};
  final _htmlCache = AsyncCache<String>(
    maxAge: const Duration(minutes: 2),
    maxEntries: 400,
    maxWeight: 8 * 1024 * 1024,
    weightOf: estimateJsonCacheWeight,
  );
  final _jsonCache = AsyncCache<Object>(
    maxAge: const Duration(minutes: 2),
    maxEntries: 400,
    maxWeight: 8 * 1024 * 1024,
    weightOf: estimateJsonCacheWeight,
  );

  int _identityRevision = 0;
  int _contentRevision = 0;
  int _groupMembershipRevision = 0;
  String? _currentUsername;
  String _currentNickname = '';
  String _currentAvatarUrl = '';

  late final _writes = CommunityWriteClient(
    dio: _p1Dio,
    readIdentity: () => _identityRevision,
    isAuthenticated: () => isAuthenticated,
    refresh: () async => await onUnauthorizedRefresh?.call() ?? false,
    diagnostics: _diagnostics,
  );
  late final _website = CommunityWebsiteClient(
    dio: _htmlDio,
    readIdentity: () => _identityRevision,
    requireSession: _requireWebsiteSession,
    readFailureReporter: () => onWebsiteSessionFailure,
  );

  int get identityRevision => _identityRevision;
  ValueListenable<String?> get accountChanges => _accountChanges;
  ValueListenable<int> get contentPreferencesChanges =>
      _contentPreferencesChanges;
  bool get isAuthenticated =>
      _p1Dio.options.headers['Authorization']?.toString().isNotEmpty == true;
  String? get currentUsername => _currentUsername;

  void _clearFriendsCache();

  void dispose() {
    _identityRevision++;
    _htmlDio.close(force: true);
    _p1Dio.close(force: true);
    _htmlCache.clear();
    _jsonCache.clear();
    _clearFriendsCache();
    _accountChanges.dispose();
    _contentPreferencesChanges.dispose();
  }

  void releaseMemory() {
    _htmlCache.clearCompleted();
    _jsonCache.clearCompleted();
    _clearFriendsCache();
  }

  void setAccessToken(String? token) {
    final wasAuthenticated = isAuthenticated;
    if (token == null || token.trim().isEmpty) {
      _p1Dio.options.headers.remove('Authorization');
    } else {
      _p1Dio.options.headers['Authorization'] = 'Bearer ${token.trim()}';
    }
    if (wasAuthenticated != isAuthenticated) _identityRevision++;
    _jsonCache.clear();
    _clearFriendsCache();
  }

  void setCurrentUsername(
    String? username, {
    String nickname = '',
    String avatarUrl = '',
  }) {
    final value = username?.trim() ?? '';
    if ((_currentUsername ?? '') != value) {
      _identityRevision++;
      _jsonCache.clear();
      _htmlCache.clear();
      _clearFriendsCache();
    }
    _currentUsername = value.isEmpty ? null : value;
    if (value.isNotEmpty) _cacheOwners.add(value);
    _currentNickname = value.isEmpty ? '' : nickname.trim();
    _currentAvatarUrl = value.isEmpty ? '' : avatarUrl.trim();
    _accountChanges.value = _currentUsername;
  }

  Future<void> clearAccountCache() async {
    _jsonCache.clear();
    _htmlCache.clear();
    for (final owner in _cacheOwners) {
      await _persistentCache.removePrefix(_cachePrefix(owner));
    }
    _cacheOwners.clear();
    await _persistentCache.clearAccountData();
    _clearFriendsCache();
  }

  /// Also used after the user saves through the official website fallback.
  Future<void> refreshContentAfterPreferenceChange() async {
    _requireAuthentication();
    final identity = _identityRevision;
    _contentRevision++;
    _jsonCache.clear();
    _htmlCache.clear();
    await _removeTimelineSnapshots();
    if (identity == _identityRevision && isAuthenticated) {
      _contentPreferencesChanges.value++;
    }
  }

  void _checkIdentity(int identity) {
    if (identity != _identityRevision) {
      throw const FormatException('登录账号已变化，请重新操作');
    }
  }

  void _requireAuthentication() {
    if (!isAuthenticated) throw Exception('请先登录 Bangumi');
  }

  String _requireCurrentUsername() {
    final username = _currentUsername;
    if (username == null) throw Exception('无法识别当前登录用户');
    return username;
  }

  Future<WebsiteSessionSnapshot> _requireWebsiteSession() async {
    if (websiteSessionGuard case final guard?) return await guard();
    final snapshot = await _sessionStore.read();
    final header = snapshot?.cookieHeader.trim() ?? '';
    if (snapshot == null || header.isEmpty || !snapshot.hasSessionCookies) {
      throw const WebsiteAccessException(
        WebsiteAccessStatus.missing,
        '该小组为私密小组，需要走网站通道发帖或回复：请先在「我的 → 设置 → Bangumi 账号」中完成登录后重试',
      );
    }
    return snapshot;
  }

  // --- Persistent snapshot helpers ---

  String _cachePrefix(String owner) =>
      'community-v2:${Uri.encodeComponent(owner.toLowerCase())}:';

  String _snapshotKey(String key) =>
      '${_cachePrefix(_currentUsername ?? 'public')}$key';

  Future<Map<String, dynamic>?> _readSnapshot(String key) async {
    if (isAuthenticated && _currentUsername == null) return null;
    final revision = _identityRevision;
    final value = await _persistentCache.readJson(_snapshotKey(key));
    return revision == _identityRevision ? value : null;
  }

  Future<void> _writeSnapshot(
    String key,
    Map<String, dynamic> value, {
    required int identity,
    bool accountScoped = false,
  }) async {
    if (identity != _identityRevision) return;
    if (isAuthenticated && _currentUsername == null) return;
    final scoped = _snapshotKey(key);
    await _persistentCache.writeJson(
      scoped,
      value,
      accountScoped: accountScoped,
    );
    if (identity != _identityRevision) await _persistentCache.remove(scoped);
  }

  Future<void> _removeTimelineSnapshots() async {
    final keys = [
      for (final mode in CommunityTimelineMode.values)
        _snapshotKey('timeline:${mode.name}'),
    ];
    for (final key in keys) {
      await _persistentCache.remove(key);
    }
  }

  Future<void> _removeSnapshotPrefix(String key) => _persistentCache
      .removePrefix('${_cachePrefix(_currentUsername ?? 'public')}$key');

  // --- Shared HTTP / P1 / HTML request helpers ---

  Future<Object?> _nativeWrite(
    String method,
    String path, {
    Map<String, dynamic> data = const {},
    bool accountPreferences = false,
  }) async {
    _requireAuthentication();
    try {
      return await _writes.send(method, path, data: data);
    } on DioException catch (error) {
      if (method == 'POST' &&
          (error.response == null || (error.response?.statusCode ?? 0) >= 500)) {
        throw CommunitySubmissionUncertain(communityPostErrorMessage(error));
      }
      if (accountPreferences) {
        throw AccountContentPreferencesException(error.response?.statusCode);
      }
      if (method == 'POST') {
        throw CommunitySubmissionRejected(communityPostErrorMessage(error));
      }
      throw Exception(communityPostErrorMessage(error));
    }
  }

  Future<String> _getHtml(
    String path, {
    Map<String, dynamic>? query,
    bool refresh = false,
  }) async {
    final uri = Uri.parse(
      path,
    ).replace(queryParameters: _stringQuery(query));
    return _htmlCache.get('$uri', () async {
      try {
        final response = await _htmlDio.get<String>(
          path,
          queryParameters: query,
        );
        final html = response.data ?? '';
        if (html.isEmpty) throw const FormatException('Bangumi 返回了空页面');
        return html;
      } on DioException catch (error) {
        final status = error.response?.statusCode;
        throw Exception(
          status == null ? '无法连接 Bangumi 社区' : 'Bangumi 社区请求失败（$status）',
        );
      }
    }, refresh: refresh);
  }

  Future<Map<String, dynamic>> _getJson(
    String path, {
    Map<String, dynamic>? query,
    bool refresh = false,
  }) async {
    final identity = _identityRevision;
    final uri = Uri.parse(
      path,
    ).replace(queryParameters: _stringQuery(query));
    final result =
        await _jsonCache.get(
              '$uri',
              () => _fetchP1<Map<String, dynamic>>(path, query: query),
              refresh: refresh,
            )
            as Map<String, dynamic>;
    _checkIdentity(identity);
    return result;
  }

  Future<List<dynamic>> _getJsonList(
    String path, {
    Map<String, dynamic>? query,
    bool refresh = false,
  }) async {
    final identity = _identityRevision;
    final uri = Uri.parse(
      path,
    ).replace(queryParameters: _stringQuery(query));
    final result =
        await _jsonCache.get(
              'list:$uri',
              () => _fetchP1<List<dynamic>>(path, query: query),
              refresh: refresh,
            )
            as List<dynamic>;
    _checkIdentity(identity);
    return result;
  }

  Future<T> _fetchP1<T>(
    String path, {
    Map<String, dynamic>? query,
    bool retriedAuth = false,
    int? identity,
  }) async {
    identity ??= _identityRevision;
    DioException? lastError;
    for (var attempt = 0; attempt < 3; attempt++) {
      _checkIdentity(identity);
      try {
        final response = await _p1Dio.get<T>(
          '/p1$path',
          queryParameters: query,
        );
        _checkIdentity(identity);
        final json = response.data;
        if (json == null) throw const FormatException('Bangumi 返回了空数据');
        return json;
      } on DioException catch (error) {
        _checkIdentity(identity);
        lastError = error;
        if (!retriedAuth &&
            CommunityWriteClient.isCredentialFailure(error) &&
            onUnauthorizedRefresh != null) {
          final refreshed = await onUnauthorizedRefresh!();
          _checkIdentity(identity);
          if (refreshed) {
            return _fetchP1<T>(
              path,
              query: query,
              retriedAuth: true,
              identity: identity,
            );
          }
        }
        final status = error.response?.statusCode;
        if (attempt >= 2 ||
            !(status == null ||
                status == 429 ||
                status >= 500 ||
                error.type == DioExceptionType.unknown)) {
          break;
        }
        await Future<void>.delayed(Duration(milliseconds: 250 * (attempt + 1)));
      }
    }
    throw Exception(communityErrorMessage(lastError?.response?.statusCode));
  }

  Future<Object?> _postJson(
    String path, {
    Map<String, dynamic> data = const {},
  }) async {
    try {
      return await _writes.send('POST', path, data: data);
    } on DioException catch (error) {
      if (_isPrivateGroupError(error, requireGroupsPath: true, path: path)) {
        throw PrivateGroupMembershipException(
          privateCommunityGroupName(error.response?.data) ?? '',
        );
      }
      if (error.response == null || (error.response?.statusCode ?? 0) >= 500) {
        throw const CommunitySubmissionUncertain('提交结果暂未确认，请先核对结果，避免重复发送');
      }
      throw CommunitySubmissionRejected(communityPostErrorMessage(error));
    }
  }

  Future<void> _putJson(
    String path, {
    Map<String, dynamic> data = const {},
  }) async {
    try {
      await _writes.send('PUT', path, data: data);
    } on DioException catch (error) {
      throw Exception(communityPostErrorMessage(error));
    }
  }

  Future<void> _deleteJson(String path) async {
    try {
      await _writes.send('DELETE', path);
    } on DioException catch (error) {
      throw Exception(communityPostErrorMessage(error));
    }
  }

  bool _isPrivateGroupError(
    DioException error, {
    bool requireGroupsPath = false,
    String path = '',
  }) {
    final status = error.response?.statusCode;
    if (status != 401 && status != 403) return false;
    final data = error.response?.data;
    if (privateCommunityGroupName(data) != null) return true;
    return (!requireGroupsPath || path.startsWith('/groups/')) &&
        data is Map &&
        data['code'] == 'NOT_ALLOWED' &&
        (data['message']?.toString().toLowerCase().contains(
              'join group first',
            ) ??
            false);
  }

  (int, int, int) get _groupContext =>
      (_identityRevision, _groupMembershipRevision, _contentRevision);

  void _checkGroupContext((int, int, int) context) {
    if (context != _groupContext) {
      throw const FormatException('账号或小组状态已变化，请刷新小组');
    }
  }

  Map<String, String>? _stringQuery(Map<String, dynamic>? query) =>
      query?.map((key, value) => MapEntry(key, value.toString()));

  // Forward declarations used across domain mixins so overrides dispatch via this.
  Future<CommunityTopicDetail> loadTopic(
    CommunityTopic topic, {
    bool refresh = false,
  });
}

/// Per-account entry point for the community network operations.
class CommunityService extends _CommunityServiceBase
    with
        _CommunityContentMixin,
        _CommunityGroupsMixin,
        _CommunityTopicsMixin,
        _CommunitySocialMixin,
        _CommunityTimelineMixin {
  /// Hard stop so two large public friend lists cannot walk unbounded P1 pages.
  static const maxFriendPages = 100;

  CommunityService({
    super.htmlDio,
    super.p1Dio,
    super.sessionStore,
    super.cache,
    super.diagnostics,
  });

  @visibleForTesting
  CommunityService.test({
    super.htmlDio,
    super.p1Dio,
    super.sessionStore,
    super.cache,
  });

  /// HTML posts use ids like `post_3999409`; P1 uses bare integers.
  static int? parseReplyId(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return null;
    final direct = int.tryParse(value);
    if (direct != null && direct > 0) return direct;
    final match = RegExp(r'(\d+)').firstMatch(value);
    return match == null ? null : int.tryParse(match.group(1)!);
  }
}

int _communityPageTotal(Map<String, dynamic> page) =>
    (page['total'] as num?)?.toInt() ?? 0;

String _requireTurnstileToken(String token) {
  final value = token.trim();
  if (value.isEmpty) throw const FormatException('人机验证未完成，请重新点击发送');
  return value;
}

(DateTime, DateTime) _submissionMatchWindow(DateTime? attemptedAt) {
  final now = DateTime.now().toUtc();
  final moment = attemptedAt?.toUtc() ?? now;
  return (
    attemptedAt == null
        ? moment.subtract(const Duration(hours: 24))
        : moment.subtract(const Duration(seconds: 5)),
    attemptedAt == null ? now : moment.add(const Duration(minutes: 5)),
  );
}
