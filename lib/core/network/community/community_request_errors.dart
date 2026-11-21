import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../pm_html_parser.dart';

/// Bangumi's generic 500 text. The write may already have been stored.
const bangumiInternalErrorNotice = 'Bangumi 服务器处理失败。请先确认内容是否已经发出，再重新操作。';

bool isBangumiInternalError(Object error) {
  final text = error.toString();
  final lower = text.toLowerCase();
  return text.contains(bangumiInternalErrorNotice) ||
      (lower.contains('internal error') && lower.contains('contact admin'));
}

/// Strong signals that a classic website page is actually the login form.
bool looksLikeWebsiteLoginPage(String source) {
  return PmHtmlParser().looksLikeLoginPage(source);
}

/// An explicit P1 membership rejection. Some server versions disagree with the
/// classic website's membership check; only this refusal permits its fallback.
class PrivateGroupMembershipException implements Exception {
  const PrivateGroupMembershipException(this.groupName);

  final String groupName;

  @override
  String toString() => '「$groupName」是私密小组，需要先加入小组后再发帖或回复';
}

/// Extracts the group name from a NOT_JOIN_PRIVATE_GROUP_ERROR response,
/// or null for any other error.
String? privateCommunityGroupName(Object? data) {
  if (data is! Map || data['code'] != 'NOT_JOIN_PRIVATE_GROUP_ERROR') {
    return null;
  }
  final message = data['message']?.toString() ?? '';
  return RegExp(r"'([^']+)'").firstMatch(message)?.group(1) ?? '';
}

String communityPostErrorMessage(DioException error) {
  final status = error.response?.statusCode;
  final response = error.response?.data;
  if (response is Map) {
    final detail =
        response['message'] ??
        response['error'] ??
        response['description'] ??
        response['title'];
    if (detail != null && detail.toString().trim().isNotEmpty) {
      final text = detail.toString().trim();
      // Turnstile failures are otherwise opaque.
      if (isBangumiInternalError(text)) {
        return bangumiInternalErrorNotice;
      }
      if (text.toLowerCase().contains('turnstile') ||
          text.toLowerCase().contains('captcha')) {
        // Debug builds surface the raw server response so token-rejection
        // reports can distinguish expired/duplicate/malformed failures.
        if (kDebugMode) {
          return '人机验证失败或已过期，请重新点击发送并完成验证'
              '（HTTP $status: ${jsonEncode(response)}）';
        }
        return '人机验证失败或已过期，请重新点击发送并完成验证';
      }
      return text;
    }
  }
  if (response is String && response.trim().isNotEmpty) {
    return response.trim();
  }
  return communityErrorMessage(status);
}

String communityErrorMessage(int? status) => switch (status) {
  401 => '社区授权已过期，请重新登录',
  403 => '当前账号没有执行此操作的权限',
  404 => 'Bangumi 社区内容不存在或不可见',
  429 => '请求过于频繁，请稍后再试',
  null => '无法连接 Bangumi 社区',
  _ => 'Bangumi 社区请求失败（$status）',
};
