import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../../models/account_content_preferences.dart';
import '../../auth/website_identity.dart';
import '../../auth/website_session.dart';
import 'community_requests.dart';

class CommunityAccount {
  CommunityAccount({
    required this._p1Dio,
    required this._sessionStore,
    required this._isAuthenticated,
    required this._readWebsiteSessionGuard,
  });

  final Dio _p1Dio;
  final WebsiteSessionStore _sessionStore;
  final bool Function() _isAuthenticated;
  final Future<WebsiteSessionSnapshot> Function()? Function()
  _readWebsiteSessionGuard;
  final _accountChanges = ValueNotifier<String?>(null);
  final _contentPreferencesChanges = ValueNotifier<int>(0);
  int _identityRevision = 0;
  int _contentRevision = 0;
  String? _currentUsername;
  String _currentNickname = '';
  String _currentAvatarUrl = '';

  int get identityRevision => _identityRevision;
  int get contentRevision => _contentRevision;
  String? get username => _currentUsername;
  String get nickname => _currentNickname;
  String get avatarUrl => _currentAvatarUrl;
  bool get isAuthenticated => _isAuthenticated();
  bool get hasAccessToken =>
      _p1Dio.options.headers['Authorization']?.toString().isNotEmpty == true;
  ValueListenable<String?> get accountChanges => _accountChanges;
  ValueListenable<int> get contentPreferencesChanges =>
      _contentPreferencesChanges;
  Future<WebsiteSessionSnapshot> Function()? get websiteSessionGuard =>
      _readWebsiteSessionGuard();

  void setAccessToken(String? token) {
    final wasAuthenticated = isAuthenticated;
    if (token == null || token.trim().isEmpty) {
      _p1Dio.options.headers.remove('Authorization');
    } else {
      _p1Dio.options.headers['Authorization'] = 'Bearer ${token.trim()}';
    }
    if (wasAuthenticated != isAuthenticated) _identityRevision++;
  }

  void setCurrentUsername(
    String? username, {
    String nickname = '',
    String avatarUrl = '',
    required VoidCallback invalidateCaches,
    required void Function(String) rememberOwner,
  }) {
    final value = username?.trim() ?? '';
    if ((_currentUsername ?? '') != value) {
      _identityRevision++;
      invalidateCaches();
    }
    _currentUsername = value.isEmpty ? null : value;
    if (value.isNotEmpty) rememberOwner(value);
    _currentNickname = value.isEmpty ? '' : nickname.trim();
    _currentAvatarUrl = value.isEmpty ? '' : avatarUrl.trim();
    _accountChanges.value = _currentUsername;
  }

  void checkIdentity(int identity) {
    if (identity != _identityRevision) {
      throw const FormatException('登录账号已变化，请重新操作');
    }
  }

  Future<WebsiteSessionSnapshot> requireWebsiteSession() async {
    if (websiteSessionGuard case final guard?) {
      return await guard();
    }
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

  void requireAuthentication() {
    if (!isAuthenticated) throw Exception('请先登录 Bangumi');
  }

  String requireCurrentUsername() {
    final username = _currentUsername;
    if (username == null) throw Exception('无法识别当前登录用户');
    return username;
  }

  void invalidateIdentity() => _identityRevision++;
  void invalidateContent() => _contentRevision++;
  void notifyContentPreferencesChanged() => _contentPreferencesChanges.value++;

  void dispose() {
    _accountChanges.dispose();
    _contentPreferencesChanges.dispose();
  }
}

class CommunityAccountPreferences {
  CommunityAccountPreferences({
    required this._account,
    required this._requests,
    required this._refreshContent,
  });

  final CommunityAccount _account;
  final CommunityRequests _requests;
  final Future<void> Function() _refreshContent;

  Future<AccountContentPreferences> loadContentPreferences() async {
    _account.requireAuthentication();
    final identity = _account.identityRevision;
    // Account settings must never be inferred from a stale content cache.
    final json = await _requests.fetchJson('/privacy');
    if (identity != _account.identityRevision || !_account.isAuthenticated) {
      throw const FormatException('登录账号已变化，请重新读取设置');
    }
    return AccountContentPreferences.fromJson(json);
  }

  Future<AccountContentPreferences> setNsfwPreference(bool enabled) async {
    final identity = _account.identityRevision;
    final response = await _requests.nativeWrite(
      'PATCH',
      '/privacy',
      data: {
        'preferences': {'showNsfwSubject': enabled},
      },
      accountPreferences: true,
    );
    if (identity != _account.identityRevision || !_account.isAuthenticated) {
      throw const FormatException('登录账号已变化，请重新读取设置');
    }
    await _refreshContent();
    if (identity != _account.identityRevision || !_account.isAuthenticated) {
      throw const FormatException('登录账号已变化，请重新读取设置');
    }
    if (response is! Map) {
      throw const FormatException('设置提交后未收到完整结果，请重新读取');
    }
    return AccountContentPreferences.fromJson(
      Map<String, dynamic>.from(response),
    );
  }
}
