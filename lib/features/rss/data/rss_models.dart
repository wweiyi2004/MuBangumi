// Local RSS update sources & keyword bindings (reminder/tracker only; no torrent engine).

class RssSource {
  const RssSource({
    required this.id,
    required this.name,
    required this.url,
    this.enabled = true,
    this.etag = '',
    this.lastModified = '',
    this.lastFetchAt,
    this.lastError = '',
    this.createdAt,
    this.position = 0,
  });

  final int id;
  final String name;
  final String url;
  final bool enabled;
  final String etag;
  final String lastModified;
  final DateTime? lastFetchAt;
  final String lastError;
  final DateTime? createdAt;
  final int position;

  RssSource copyWith({
    int? id,
    String? name,
    String? url,
    bool? enabled,
    String? etag,
    String? lastModified,
    DateTime? lastFetchAt,
    String? lastError,
    DateTime? createdAt,
    int? position,
    bool clearError = false,
  }) =>
      RssSource(
        id: id ?? this.id,
        name: name ?? this.name,
        url: url ?? this.url,
        enabled: enabled ?? this.enabled,
        etag: etag ?? this.etag,
        lastModified: lastModified ?? this.lastModified,
        lastFetchAt: lastFetchAt ?? this.lastFetchAt,
        lastError: clearError ? '' : (lastError ?? this.lastError),
        createdAt: createdAt ?? this.createdAt,
        position: position ?? this.position,
      );

  Map<String, Object?> toRow() => {
        if (id > 0) 'id': id,
        'name': name,
        'url': url,
        'enabled': enabled ? 1 : 0,
        'etag': etag,
        'last_modified': lastModified,
        'last_fetch_at': lastFetchAt?.millisecondsSinceEpoch,
        'last_error': lastError,
        'created_at': (createdAt ?? DateTime.now()).millisecondsSinceEpoch,
        'position': position,
      };

  factory RssSource.fromRow(Map<String, Object?> row) => RssSource(
        id: (row['id'] as num?)?.toInt() ?? 0,
        name: row['name']?.toString() ?? '',
        url: row['url']?.toString() ?? '',
        enabled: (row['enabled'] as num?)?.toInt() != 0,
        etag: row['etag']?.toString() ?? '',
        lastModified: row['last_modified']?.toString() ?? '',
        lastFetchAt: _ms(row['last_fetch_at']),
        lastError: row['last_error']?.toString() ?? '',
        createdAt: _ms(row['created_at']),
        position: (row['position'] as num?)?.toInt() ?? 0,
      );
}

/// Binds one RSS source to one Bangumi subject with include/exclude keyword rules.
class RssBinding {
  const RssBinding({
    required this.id,
    required this.sourceId,
    required this.subjectId,
    required this.subjectName,
    this.seasonKey = '',
    this.matchKeywords = '',
    this.excludeKeywords = '合集,NC-OP,NC-ED,NCOP,NCED,SP,特典',
    this.enabled = true,
    this.createdAt,
    this.position = 0,
  });

  final int id;
  final int sourceId;
  final int subjectId;
  final String subjectName;
  final String seasonKey;
  final String matchKeywords;
  final String excludeKeywords;
  final bool enabled;
  final DateTime? createdAt;
  final int position;

  List<String> get matchTokens =>
      _tokens(matchKeywords.trim().isEmpty ? subjectName : matchKeywords);

  List<String> get excludeTokens => _tokens(excludeKeywords);

  /// Case-insensitive multi-token AND matcher with word-boundary Latin exclusion.
  bool matchesTitle(String title) {
    final lower = title.toLowerCase();
    for (final token in excludeTokens) {
      final word = token.toLowerCase();
      final matches = RegExp(r'^[a-z-]+$').hasMatch(word)
          ? RegExp('(^|[^a-z])${RegExp.escape(word)}(?=\$|[^a-z])')
              .hasMatch(lower)
          : lower.contains(word);
      if (matches) return false;
    }
    final includes = matchTokens;
    if (includes.isEmpty) return false;
    for (final token in includes) {
      if (!lower.contains(token.toLowerCase())) return false;
    }
    return true;
  }

  RssBinding copyWith({
    int? id,
    int? sourceId,
    int? subjectId,
    String? subjectName,
    String? seasonKey,
    String? matchKeywords,
    String? excludeKeywords,
    bool? enabled,
    DateTime? createdAt,
    int? position,
  }) =>
      RssBinding(
        id: id ?? this.id,
        sourceId: sourceId ?? this.sourceId,
        subjectId: subjectId ?? this.subjectId,
        subjectName: subjectName ?? this.subjectName,
        seasonKey: seasonKey ?? this.seasonKey,
        matchKeywords: matchKeywords ?? this.matchKeywords,
        excludeKeywords: excludeKeywords ?? this.excludeKeywords,
        enabled: enabled ?? this.enabled,
        createdAt: createdAt ?? this.createdAt,
        position: position ?? this.position,
      );

  Map<String, Object?> toRow() => {
        if (id > 0) 'id': id,
        'source_id': sourceId,
        'subject_id': subjectId,
        'subject_name': subjectName,
        'season_key': seasonKey,
        'match_keywords': matchKeywords,
        'exclude_keywords': excludeKeywords,
        'enabled': enabled ? 1 : 0,
        'created_at': (createdAt ?? DateTime.now()).millisecondsSinceEpoch,
        'position': position,
      };

  factory RssBinding.fromRow(Map<String, Object?> row) => RssBinding(
        id: (row['id'] as num?)?.toInt() ?? 0,
        sourceId: (row['source_id'] as num?)?.toInt() ?? 0,
        subjectId: (row['subject_id'] as num?)?.toInt() ?? 0,
        subjectName: row['subject_name']?.toString() ?? '',
        seasonKey: row['season_key']?.toString() ?? '',
        matchKeywords: row['match_keywords']?.toString() ?? '',
        excludeKeywords: row['exclude_keywords']?.toString() ?? '',
        enabled: (row['enabled'] as num?)?.toInt() != 0,
        createdAt: _ms(row['created_at']),
        position: (row['position'] as num?)?.toInt() ?? 0,
      );
}

class RssItem {
  const RssItem({
    required this.id,
    required this.sourceId,
    required this.bindingId,
    required this.subjectId,
    required this.guid,
    required this.title,
    required this.link,
    this.magnet = '',
    this.publishedAt,
    this.isRead = false,
    this.fetchedAt,
  });

  final int id;
  final int sourceId;
  final int bindingId;
  final int subjectId;
  final String guid;
  final String title;
  final String link;
  final String magnet;
  final DateTime? publishedAt;
  final bool isRead;
  final DateTime? fetchedAt;

  RssItem copyWith({bool? isRead}) => RssItem(
        id: id,
        sourceId: sourceId,
        bindingId: bindingId,
        subjectId: subjectId,
        guid: guid,
        title: title,
        link: link,
        magnet: magnet,
        publishedAt: publishedAt,
        isRead: isRead ?? this.isRead,
        fetchedAt: fetchedAt,
      );

  factory RssItem.fromRow(Map<String, Object?> row) => RssItem(
        id: (row['id'] as num?)?.toInt() ?? 0,
        sourceId: (row['source_id'] as num?)?.toInt() ?? 0,
        bindingId: (row['binding_id'] as num?)?.toInt() ?? 0,
        subjectId: (row['subject_id'] as num?)?.toInt() ?? 0,
        guid: row['guid']?.toString() ?? '',
        title: row['title']?.toString() ?? '',
        link: row['link']?.toString() ?? '',
        magnet: row['magnet']?.toString() ?? '',
        publishedAt: _ms(row['published_at']),
        isRead: (row['is_read'] as num?)?.toInt() != 0,
        fetchedAt: _ms(row['fetched_at']),
      );
}

class RssFeedEntry {
  const RssFeedEntry({
    required this.guid,
    required this.title,
    required this.link,
    this.magnet = '',
    this.publishedAt,
  });

  final String guid;
  final String title;
  final String link;
  final String magnet;
  final DateTime? publishedAt;
}

DateTime? _ms(Object? raw) {
  if (raw is num) {
    final value = raw.toInt();
    if (value <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(value);
  }
  return null;
}

List<String> _tokens(String raw) {
  return raw
      .split(RegExp(r'[,，;；\s]+'))
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .toList();
}
