import 'dart:convert';

/// Optional in-memory draft for callers without a persistent account key.
class CommunityDraft {
  String title = '';
  String content = '';
  void clear() {
    title = '';
    content = '';
  }
}

/// Blog-only fields share the same versioned draft write as its BBCode body.
class CommunityBlogDraft {
  CommunityBlogDraft({this.tags = const [], this.isPublic = true});
  List<String> tags;
  bool isPublic;
  String encode(String content) => jsonEncode({
    'version': 1,
    'body': content,
    'tags': tags,
    'public': isPublic,
  });
  String restore(String encoded) {
    final json = jsonDecode(encoded);
    if (json is! Map ||
        json['version'] != 1 ||
        json['body'] is! String ||
        json['tags'] is! List ||
        !(json['tags'] as List).every((tag) => tag is String) ||
        json['public'] is! bool) {
      throw const FormatException('日志草稿格式无效');
    }
    tags = List<String>.from(json['tags'] as List);
    isPublic = json['public'] as bool;
    return json['body'] as String;
  }
}
