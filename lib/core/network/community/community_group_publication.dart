import 'package:dio/dio.dart';

import '../../../models/community_models.dart';
import '../../../models/community_topic_submission.dart';
import '../community_website_client.dart';
import 'community_account.dart';
import 'community_request_errors.dart';
import 'community_requests.dart';

class CommunityGroupPublication {
  CommunityGroupPublication({
    required this._account,
    required this._requests,
    required this._createdGroupTopic,
    required this._findSubmittedGroupTopic,
  });

  final CommunityAccount _account;
  final CommunityRequests _requests;
  final CommunityTopic Function({
    required String slug,
    required String title,
    required int id,
  })
  _createdGroupTopic;
  final Future<CommunityTopic?> Function({
    required String slug,
    required String title,
    required String content,
    required DateTime? attemptedAt,
  })
  _findSubmittedGroupTopic;

  Future<CommunityTopic> createGroupTopic({
    required String slug,
    required String title,
    required String content,
    required String turnstileToken,
  }) async {
    _account.requireAuthentication();
    final identity = _account.identityRevision;
    final trimmedTitle = title.trim();
    final trimmedContent = content.trim();
    if (trimmedTitle.isEmpty) {
      throw const FormatException('标题不能为空');
    }
    if (trimmedContent.isEmpty) {
      throw const FormatException('正文不能为空');
    }
    final token = requireCommunityTurnstileToken(turnstileToken);
    final encoded = Uri.encodeComponent(slug);
    int? topicId;
    try {
      final result = await _requests.writes.send(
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
      final privateGroup = privateCommunityGroupName(error.response?.data);
      final responseData = error.response?.data;
      final joinGroupFirst =
          const [401, 403].contains(error.response?.statusCode) &&
          responseData is Map &&
          responseData['code'] == 'NOT_ALLOWED' &&
          (responseData['message']?.toString().toLowerCase().contains(
                'join group first',
              ) ??
              false);
      if ((privateGroup != null &&
              const [401, 403].contains(error.response?.statusCode)) ||
          joinGroupFirst) {
        if (identity != _account.identityRevision) {
          throw const FormatException('账号已变化，请重新发起讨论');
        }
        topicId = await _requests.website.createGroupTopic(
          slug: slug,
          title: trimmedTitle,
          content: trimmedContent,
        );
      } else if (_responseIsBangumiInternalError(error)) {
        // A 500 can follow a committed write. Read-back cannot prove absence.
        if (identity != _account.identityRevision) {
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
    _requests.removeJsonWhere(
      (key) => key.contains('/groups/$encoded') || key.contains('/topics'),
    );
    return _createdGroupTopic(slug: slug, title: trimmedTitle, id: topicId);
  }

  Future<CommunityTopic?> _findExistingGroupTopic({
    required String slug,
    required String title,
    required String content,
  }) async {
    try {
      return await _findSubmittedGroupTopic(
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
    final status = error.response?.statusCode ?? 0;
    if (status < 500) return false;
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
    _account.requireAuthentication();
    final identity = _account.identityRevision;
    final username = _account.username;
    if (username == null) throw const FormatException('请先确认当前账号');
    void guard() {
      if (identity != _account.identityRevision ||
          !_account.isAuthenticated ||
          username != _account.username) {
        throw const FormatException('账号已变化，请返回原账号核对发帖结果');
      }
    }

    String normalize(String value) => value.replaceAll('\r\n', '\n').trim();
    final now = DateTime.now().toUtc();
    final lower =
        attemptedAt?.subtract(const Duration(seconds: 5)) ??
        now.subtract(const Duration(hours: 24));
    final upper = attemptedAt?.add(const Duration(minutes: 5)) ?? now;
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
      final page = await _requests.getJson(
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
        final detail = await _requests.getJson(
          '/groups/-/topics/$id',
          refresh: true,
        );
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
        ? _createdGroupTopic(slug: slug, title: title.trim(), id: found.single)
        : null;
  }
}
