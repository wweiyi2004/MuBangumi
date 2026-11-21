import 'dart:convert';
import 'community_models.dart';

/// The request may have committed. Only read-back or an explicit user decision
/// can unlock another submission; this is not a normal retryable failure.
class CommunitySubmissionUncertain extends FormatException {
  const CommunitySubmissionUncertain([
    super.message = '发帖结果未知，内容已保留，请先核对发布结果，避免重复发帖',
  ]);
}

class CommunitySubmissionRejected extends FormatException {
  const CommunitySubmissionRejected(super.message);
}

/// Stored with the existing account/group draft, including across app restarts.
/// Older plain-text drafts remain readable; no credentials are stored here.
class CommunityTopicDraft {
  CommunityTopicDraft({this.kind = 'group-topic'});
  final String kind;
  Set<String> baselineIds = {};
  DateTime? attemptedAt;
  int? confirmedId;
  bool get pending => attemptedAt != null;

  /// Unknown targets and ambiguous read-backs leave the durable draft pending.
  CommunityPost? confirmedReply({
    required Iterable<CommunityPost> posts,
    required String username,
    required String content,
    required int replyTo,
  }) {
    final attempted = attemptedAt;
    if (attempted == null || username.isEmpty) return null;
    final baseline = baselineIds.map(CommunityPost.canonicalPostId).toSet();
    String normalize(String text) => text.replaceAll('\r\n', '\n').trim();
    final matches = posts.where((row) {
      final user = Uri.tryParse(row.userUrl)?.pathSegments;
      return !row.isOriginal &&
          row.replyTo == replyTo &&
          !baseline.contains(row.canonicalId) &&
          user != null &&
          user.length == 2 &&
          user.first == 'user' &&
          user.last.toLowerCase() == username.toLowerCase() &&
          normalize(row.rawBody.isEmpty ? row.body : row.rawBody) ==
              normalize(content) &&
          row.mayHaveBeenCreatedSince(
            attempted.subtract(const Duration(seconds: 5)),
          );
    }).toList();
    return matches.length == 1 ? matches.single : null;
  }

  void clearAttempt() {
    attemptedAt = null;
    confirmedId = null;
  }

  String encode(String body) => jsonEncode({
    'mubangumi_draft': kind,
    'version': 1,
    'body': body,
    'attempted_at': attemptedAt?.toUtc().toIso8601String(),
    'confirmed_id': confirmedId,
    'baseline_ids': baselineIds.toList(),
  });

  String restore(String encoded) {
    Object? value;
    try {
      value = jsonDecode(encoded);
    } on FormatException {
      clearAttempt();
      return encoded;
    }
    if (value is! Map || value['mubangumi_draft'] != kind) {
      clearAttempt();
      return encoded;
    }
    if (value['version'] != 1 ||
        value['body'] is! String ||
        (value['attempted_at'] != null &&
            DateTime.tryParse(value['attempted_at'].toString()) == null)) {
      throw const FormatException('发帖草稿记录不完整');
    }
    attemptedAt = DateTime.tryParse(value['attempted_at']?.toString() ?? '');
    confirmedId = value['confirmed_id'] is int && value['confirmed_id'] > 0
        ? value['confirmed_id'] as int
        : null;
    final ids = value['baseline_ids'];
    if (ids is List && ids.every((id) => id is String)) {
      baselineIds = Set<String>.from(ids);
    }
    return value['body'] as String;
  }
}
