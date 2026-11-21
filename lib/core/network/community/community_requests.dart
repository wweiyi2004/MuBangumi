import 'package:dio/dio.dart';

import '../../../models/account_content_preferences.dart';
import '../../../models/community_topic_submission.dart';
import '../../auth/website_identity.dart';
import '../../auth/website_session.dart';
import '../../diagnostics/account_diagnostics.dart';
import '../async_cache.dart';
import '../community_website_client.dart';
import '../community_write_client.dart';
import 'community_request_errors.dart';

class CommunityRequests {
  CommunityRequests({
    required this._htmlDio,
    required this._p1Dio,
    required this._diagnostics,
    required this._readIdentity,
    required this._checkIdentity,
    required this._requireAuthentication,
    required this._isAuthenticated,
    required this._requireSession,
    required this._readUnauthorizedRefresh,
    required this._readFailureReporter,
  });

  final Dio _htmlDio;
  final Dio _p1Dio;
  final AccountDiagnostics _diagnostics;
  final int Function() _readIdentity;
  final void Function(int) _checkIdentity;
  final void Function() _requireAuthentication;
  final bool Function() _isAuthenticated;
  final Future<WebsiteSessionSnapshot> Function() _requireSession;
  final Future<bool> Function()? Function() _readUnauthorizedRefresh;
  final WebsiteSessionFailureReporter? Function() _readFailureReporter;

  late final writes = CommunityWriteClient(
    dio: _p1Dio,
    readIdentity: _readIdentity,
    isAuthenticated: _isAuthenticated,
    refresh: () async => await _readUnauthorizedRefresh()?.call() ?? false,
    diagnostics: _diagnostics,
  );
  late final website = CommunityWebsiteClient(
    dio: _htmlDio,
    readIdentity: _readIdentity,
    requireSession: _requireSession,
    readFailureReporter: _readFailureReporter,
  );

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

  void clearJson() => _jsonCache.clear();
  void clearHtml() => _htmlCache.clear();
  void removeJsonWhere(bool Function(String) predicate) =>
      _jsonCache.removeWhere(predicate);
  void removeHtmlWhere(bool Function(String) predicate) =>
      _htmlCache.removeWhere(predicate);
  void releaseMemory() {
    _htmlCache.clearCompleted();
    _jsonCache.clearCompleted();
  }

  /// Business error mapping stays here; the client owns account guards and retry.
  Future<Object?> nativeWrite(
    String method,
    String path, {
    Map<String, dynamic> data = const {},
    bool accountPreferences = false,
  }) async {
    _requireAuthentication();
    try {
      return await writes.send(method, path, data: data);
    } on DioException catch (error) {
      if (method == 'POST' &&
          (error.response == null ||
              (error.response?.statusCode ?? 0) >= 500)) {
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

  Future<String> getHtml(
    String path, {
    Map<String, dynamic>? query,
    bool refresh = false,
  }) async {
    final uri = Uri.parse(
      path,
    ).replace(queryParameters: _stringQueryParameters(query));
    return await _htmlCache.get(
      '$uri',
      () => _fetchHtml(path, query: query),
      refresh: refresh,
    );
  }

  Future<String> _fetchHtml(String path, {Map<String, dynamic>? query}) async {
    try {
      final response = await _htmlDio.get<String>(path, queryParameters: query);
      final html = response.data ?? '';
      if (html.isEmpty) throw const FormatException('Bangumi 返回了空页面');
      return html;
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      throw Exception(
        status == null ? '无法连接 Bangumi 社区' : 'Bangumi 社区请求失败（$status）',
      );
    }
  }

  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, dynamic>? query,
    bool refresh = false,
  }) async {
    final identity = _readIdentity();
    final uri = Uri.parse(
      path,
    ).replace(queryParameters: _stringQueryParameters(query));
    final result =
        await _jsonCache.get(
              '$uri',
              () => fetchJson(path, query: query),
              refresh: refresh,
            )
            as Map<String, dynamic>;
    _checkIdentity(identity);
    return result;
  }

  Future<Map<String, dynamic>> fetchJson(
    String path, {
    Map<String, dynamic>? query,
  }) => _fetchP1<Map<String, dynamic>>(path, query: query);

  Future<T> _fetchP1<T>(
    String path, {
    Map<String, dynamic>? query,
    bool retriedAuth = false,
    int? identity,
  }) async {
    identity ??= _readIdentity();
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
            _isRefreshableAuthFailure(error) &&
            _readUnauthorizedRefresh() != null) {
          final refreshed = await _readUnauthorizedRefresh()!();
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
        if (!_shouldRetry(error, attempt)) break;
        await Future<void>.delayed(Duration(milliseconds: 250 * (attempt + 1)));
      }
    }
    final status = lastError?.response?.statusCode;
    throw Exception(communityErrorMessage(status));
  }

  Future<List<dynamic>> getJsonList(
    String path, {
    Map<String, dynamic>? query,
    bool refresh = false,
  }) async {
    final identity = _readIdentity();
    final uri = Uri.parse(
      path,
    ).replace(queryParameters: _stringQueryParameters(query));
    final result =
        await _jsonCache.get(
              'list:$uri',
              () => _fetchJsonList(path, query: query),
              refresh: refresh,
            )
            as List<dynamic>;
    _checkIdentity(identity);
    return result;
  }

  Future<List<dynamic>> _fetchJsonList(
    String path, {
    Map<String, dynamic>? query,
  }) => _fetchP1<List<dynamic>>(path, query: query);

  Future<Object?> postJson(
    String path, {
    Map<String, dynamic> data = const {},
  }) async {
    try {
      return await writes.send('POST', path, data: data);
    } on DioException catch (error) {
      final privateGroup = privateCommunityGroupName(error.response?.data);
      final responseData = error.response?.data;
      final joinGroupFirst =
          const [401, 403].contains(error.response?.statusCode) &&
          path.startsWith('/groups/') &&
          responseData is Map &&
          responseData['code'] == 'NOT_ALLOWED' &&
          (responseData['message']?.toString().toLowerCase().contains(
                'join group first',
              ) ??
              false);
      if ((privateGroup != null &&
              const [401, 403].contains(error.response?.statusCode)) ||
          joinGroupFirst) {
        throw PrivateGroupMembershipException(privateGroup ?? '');
      }
      if (error.response == null || (error.response?.statusCode ?? 0) >= 500) {
        throw const CommunitySubmissionUncertain('提交结果暂未确认，请先核对结果，避免重复发送');
      }
      throw CommunitySubmissionRejected(communityPostErrorMessage(error));
    }
  }

  Future<void> putJson(
    String path, {
    Map<String, dynamic> data = const {},
  }) async {
    try {
      await writes.send('PUT', path, data: data);
    } on DioException catch (error) {
      throw Exception(communityPostErrorMessage(error));
    }
  }

  Future<void> deleteJson(String path) async {
    try {
      await writes.send('DELETE', path);
    } on DioException catch (error) {
      throw Exception(communityPostErrorMessage(error));
    }
  }

  bool _isRefreshableAuthFailure(DioException error, {bool oneShot = false}) =>
      CommunityWriteClient.isCredentialFailure(error, oneShot: oneShot);

  bool _shouldRetry(DioException error, int attempt) {
    if (attempt >= 2) return false;
    final status = error.response?.statusCode;
    return status == null ||
        status == 429 ||
        status >= 500 ||
        error.type == DioExceptionType.unknown;
  }

  Map<String, String>? _stringQueryParameters(Map<String, dynamic>? query) =>
      query?.map((key, value) => MapEntry(key, value.toString()));
}

int communityPageTotal(Map<String, dynamic> page) =>
    (page['total'] as num?)?.toInt() ?? 0;

String requireCommunityTurnstileToken(String token) {
  final value = token.trim();
  if (value.isEmpty) {
    throw const FormatException('人机验证未完成，请重新点击发送');
  }
  return value;
}
