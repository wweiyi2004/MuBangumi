import 'dart:math' as math;

/// Helper to read ints safely from Bangumi JSON.
int _toInt(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? fallback;
  return fallback;
}

double _toDouble(dynamic v, [double fallback = 0.0]) {
  if (v is double) return v;
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v) ?? fallback;
  return fallback;
}

String _toStr(dynamic v, [String fallback = '']) {
  if (v == null) return fallback;
  return v.toString();
}

String _ensureHttps(String url) {
  if (url.isEmpty) return '';
  if (url.startsWith('//')) return 'https:$url';
  if (url.startsWith('http://')) return url.replaceFirst('http://', 'https://');
  return url;
}

Map<String, dynamic>? _asMap(dynamic v) {
  if (v is Map<String, dynamic>) return v;
  if (v is Map) return Map<String, dynamic>.from(v);
  return null;
}

/// Subject type codes in Bangumi (1=书籍, 2=动画, 3=音乐, 4=游戏, 6=三次元).
enum BgmSubjectType {
  book(1, '书籍', '本', '话'),
  anime(2, '动画', '部', '话'),
  music(3, '音乐', '张', '曲'),
  game(4, '游戏', '部', '章'),
  real(6, '三次元', '部', '集');

  final int code;
  final String label;
  final String unit;
  final String epUnit;
  const BgmSubjectType(this.code, this.label, this.unit, this.epUnit);

  static BgmSubjectType fromCode(int code) {
    return BgmSubjectType.values.firstWhere(
      (e) => e.code == code,
      orElse: () => BgmSubjectType.anime,
    );
  }
}

/// Collection status codes in Bangumi (1=想看, 2=看过, 3=在看, 4=搁置, 5=抛弃).
enum BgmCollectionType {
  wish(1, '想看', '想读', '想听', '想玩'),
  done(2, '看过', '读过', '听过', '玩过'),
  doing(3, '在看', '在读', '在听', '在玩'),
  onHold(4, '搁置', '搁置', '搁置', '搁置'),
  dropped(5, '抛弃', '抛弃', '抛弃', '抛弃');

  final int code;
  final String animeLabel;
  final String bookLabel;
  final String musicLabel;
  final String gameLabel;

  const BgmCollectionType(
    this.code,
    this.animeLabel,
    this.bookLabel,
    this.musicLabel,
    this.gameLabel,
  );

  String labelFor(int subjectType) {
    return switch (subjectType) {
      1 => bookLabel,
      3 => musicLabel,
      4 => gameLabel,
      _ => animeLabel,
    };
  }

  static BgmCollectionType fromCode(int code) {
    return BgmCollectionType.values.firstWhere(
      (e) => e.code == code,
      orElse: () => BgmCollectionType.doing,
    );
  }
}

/// Episode collection status (0=未收藏, 1=想看, 2=看过, 3=抛弃).
enum BgmEpisodeStatus {
  none(0, '未看'),
  wish(1, '想看'),
  done(2, '看过'),
  dropped(3, '抛弃');

  final int code;
  final String label;
  const BgmEpisodeStatus(this.code, this.label);

  static BgmEpisodeStatus fromCode(int code) {
    return BgmEpisodeStatus.values.firstWhere(
      (e) => e.code == code,
      orElse: () => BgmEpisodeStatus.none,
    );
  }
}

class BgmImages {
  final String large;
  final String common;
  final String medium;
  final String small;
  final String grid;

  const BgmImages({
    this.large = '',
    this.common = '',
    this.medium = '',
    this.small = '',
    this.grid = '',
  });

  factory BgmImages.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const BgmImages();
    return BgmImages(
      large: _ensureHttps(_toStr(json['large'])),
      common: _ensureHttps(_toStr(json['common'])),
      medium: _ensureHttps(_toStr(json['medium'])),
      small: _ensureHttps(_toStr(json['small'])),
      grid: _ensureHttps(_toStr(json['grid'])),
    );
  }

  String get best => large.isNotEmpty
      ? large
      : common.isNotEmpty
          ? common
          : medium.isNotEmpty
              ? medium
              : small;

  String get card => common.isNotEmpty
      ? common
      : medium.isNotEmpty
          ? medium
          : large;

  String get thumb => medium.isNotEmpty
      ? medium
      : small.isNotEmpty
          ? small
          : grid;
}

class BgmRating {
  final double score;
  final int total;
  final int rank;

  /// Index 0 => 1分, Index 9 => 10分
  final List<int> counts;

  const BgmRating({
    this.score = 0.0,
    this.total = 0,
    this.rank = 0,
    this.counts = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  });

  factory BgmRating.fromJson(Map<String, dynamic>? json, {int? fallbackRank}) {
    if (json == null) return BgmRating(rank: fallbackRank ?? 0);
    final rawCount = json['count'];
    final counts = List<int>.filled(10, 0);
    if (rawCount is List) {
      for (var i = 0; i < math.min(10, rawCount.length); i++) {
        counts[i] = _toInt(rawCount[i]);
      }
    } else if (rawCount is Map) {
      for (var i = 1; i <= 10; i++) {
        counts[i - 1] = _toInt(rawCount['$i'] ?? rawCount[i]);
      }
    }
    final total = _toInt(
      json['total'],
      counts.fold(0, (sum, e) => sum + e),
    );
    return BgmRating(
      score: _toDouble(json['score']),
      total: total,
      rank: _toInt(json['rank'], fallbackRank ?? 0),
      counts: counts,
    );
  }

  /// Standard deviation of ratings (Bangumi 争议度).
  double get standardDeviation {
    if (total <= 1 || score <= 0) return 0.0;
    double varianceSum = 0;
    for (var i = 0; i < counts.length; i++) {
      final diff = (i + 1) - score;
      varianceSum += counts[i] * diff * diff;
    }
    return math.sqrt(varianceSum / total);
  }

  String get controversyLabel {
    final sd = standardDeviation;
    if (total < 30) return '样本较少';
    if (sd < 1.15) return '共识极高';
    if (sd < 1.45) return '评价稳定';
    if (sd < 1.75) return '略有争议';
    return '两极分化';
  }
}

class BgmTag {
  final String name;
  final int count;
  final bool isMeta;

  const BgmTag({
    required this.name,
    this.count = 0,
    this.isMeta = false,
  });

  factory BgmTag.fromJson(Map<String, dynamic> json) {
    return BgmTag(
      name: _toStr(json['name']),
      count: _toInt(json['count']),
      isMeta: json['meta'] == true,
    );
  }
}

class BgmInterest {
  final int id;
  final int type;
  final int rate;
  final String comment;
  final List<String> tags;
  final int epStatus;
  final int volStatus;
  final bool isPrivate;
  final int updatedAt;

  const BgmInterest({
    this.id = 0,
    this.type = 0,
    this.rate = 0,
    this.comment = '',
    this.tags = const [],
    this.epStatus = 0,
    this.volStatus = 0,
    this.isPrivate = false,
    this.updatedAt = 0,
  });

  factory BgmInterest.fromJson(Map<String, dynamic> json) {
    final rawTags = json['tags'];
    final tags = rawTags is List
        ? rawTags.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : <String>[];
    int updated = _toInt(json['updatedAt']);
    if (updated == 0 && json['updated_at'] is String) {
      final dt = DateTime.tryParse(json['updated_at'] as String);
      if (dt != null) updated = dt.millisecondsSinceEpoch ~/ 1000;
    }
    return BgmInterest(
      id: _toInt(json['id']),
      type: _toInt(json['type']),
      rate: _toInt(json['rate']),
      comment: _toStr(json['comment']),
      tags: tags,
      epStatus: _toInt(json['epStatus'] ?? json['ep_status']),
      volStatus: _toInt(json['volStatus'] ?? json['vol_status']),
      isPrivate: json['private'] == true,
      updatedAt: updated,
    );
  }

  BgmInterest copyWith({
    int? type,
    int? rate,
    String? comment,
    List<String>? tags,
    int? epStatus,
    int? volStatus,
    bool? isPrivate,
    int? updatedAt,
  }) {
    return BgmInterest(
      id: id,
      type: type ?? this.type,
      rate: rate ?? this.rate,
      comment: comment ?? this.comment,
      tags: tags ?? this.tags,
      epStatus: epStatus ?? this.epStatus,
      volStatus: volStatus ?? this.volStatus,
      isPrivate: isPrivate ?? this.isPrivate,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class BgmSubject {
  final int id;
  final int type;
  final String name;
  final String nameCn;
  final String summary;
  final String info;
  final int eps;
  final int volumes;
  final String airdate;
  final int weekday;
  final String platform;
  final BgmImages images;
  final BgmRating rating;
  final List<BgmTag> tags;
  final List<String> metaTags;
  final Map<int, int> collectionCounts;
  final List<MapEntry<String, String>> infobox;
  final BgmInterest? interest;

  const BgmSubject({
    required this.id,
    this.type = 2,
    required this.name,
    this.nameCn = '',
    this.summary = '',
    this.info = '',
    this.eps = 0,
    this.volumes = 0,
    this.airdate = '',
    this.weekday = 0,
    this.platform = '',
    this.images = const BgmImages(),
    this.rating = const BgmRating(),
    this.tags = const [],
    this.metaTags = const [],
    this.collectionCounts = const {},
    this.infobox = const [],
    this.interest,
  });

  String get displayName => nameCn.isNotEmpty ? nameCn : name;
  String get subtitleName => nameCn.isNotEmpty && name != nameCn ? name : '';
  BgmSubjectType get subjectType => BgmSubjectType.fromCode(type);

  factory BgmSubject.fromJson(Map<String, dynamic> json) {
    final airtime = _asMap(json['airtime']);
    final platformObj = json['platform'];
    String platformStr = '';
    if (platformObj is String) {
      platformStr = platformObj;
    } else if (platformObj is Map) {
      platformStr = _toStr(platformObj['typeCN'] ?? platformObj['type']);
    }

    final rawMeta = json['metaTags'] ?? json['meta_tags'];
    final metaTags = rawMeta is List
        ? rawMeta.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : <String>[];

    final rawTags = json['tags'];
    final tags = <BgmTag>[];
    if (rawTags is List) {
      for (final t in rawTags) {
        if (t is Map<String, dynamic>) {
          tags.add(BgmTag.fromJson(t));
        }
      }
    }

    final colMap = <int, int>{};
    final rawCol = json['collection'];
    if (rawCol is Map) {
      if (rawCol.containsKey('1') || rawCol.containsKey('2')) {
        for (final k in [1, 2, 3, 4, 5]) {
          colMap[k] = _toInt(rawCol['$k'] ?? rawCol[k]);
        }
      } else {
        colMap[1] = _toInt(rawCol['wish']);
        colMap[2] = _toInt(rawCol['collect']);
        colMap[3] = _toInt(rawCol['doing']);
        colMap[4] = _toInt(rawCol['on_hold']);
        colMap[5] = _toInt(rawCol['dropped']);
      }
    }

    final infoEntries = <MapEntry<String, String>>[];
    final rawInfobox = json['infobox'];
    if (rawInfobox is Map) {
      rawInfobox.forEach((k, v) {
        if (v is List) {
          final vals = v
              .map((item) => item is Map ? _toStr(item['v']) : _toStr(item))
              .where((s) => s.isNotEmpty)
              .join(' / ');
          if (vals.isNotEmpty) infoEntries.add(MapEntry(k.toString(), vals));
        } else if (v != null && v.toString().isNotEmpty) {
          infoEntries.add(MapEntry(k.toString(), v.toString()));
        }
      });
    } else if (rawInfobox is List) {
      for (final item in rawInfobox) {
        if (item is Map) {
          final key = _toStr(item['key']);
          final val = item['value'];
          String valStr = '';
          if (val is String) {
            valStr = val;
          } else if (val is List) {
            valStr = val
                .map((e) => e is Map ? _toStr(e['v']) : _toStr(e))
                .where((s) => s.isNotEmpty)
                .join(' / ');
          }
          if (key.isNotEmpty && valStr.isNotEmpty) {
            infoEntries.add(MapEntry(key, valStr));
          }
        }
      }
    }

    final rawInterest = _asMap(json['interest']);
    final interest =
        rawInterest != null ? BgmInterest.fromJson(rawInterest) : null;

    final ratingJson = _asMap(json['rating']);
    final rankFallback = _toInt(json['rank']);

    return BgmSubject(
      id: _toInt(json['id']),
      type: _toInt(json['type'], 2),
      name: _toStr(json['name']),
      nameCn: _toStr(json['nameCN'] ?? json['name_cn']),
      summary: _toStr(json['summary']),
      info: _toStr(json['info'] ?? json['short_summary']),
      eps: _toInt(json['eps'] ?? json['total_episodes']),
      volumes: _toInt(json['volumes']),
      airdate: _toStr(airtime?['date'] ?? json['date'] ?? json['air_date']),
      weekday: _toInt(airtime?['weekday'] ?? json['air_weekday']),
      platform: platformStr,
      images: BgmImages.fromJson(_asMap(json['images'])),
      rating: BgmRating.fromJson(ratingJson, fallbackRank: rankFallback),
      tags: tags,
      metaTags: metaTags,
      collectionCounts: colMap,
      infobox: infoEntries,
      interest: interest,
    );
  }

  BgmSubject copyWith({
    BgmInterest? interest,
    int? eps,
    BgmRating? rating,
  }) {
    return BgmSubject(
      id: id,
      type: type,
      name: name,
      nameCn: nameCn,
      summary: summary,
      info: info,
      eps: eps ?? this.eps,
      volumes: volumes,
      airdate: airdate,
      weekday: weekday,
      platform: platform,
      images: images,
      rating: rating ?? this.rating,
      tags: tags,
      metaTags: metaTags,
      collectionCounts: collectionCounts,
      infobox: infobox,
      interest: interest ?? this.interest,
    );
  }
}

class BgmEpisode {
  final int id;
  final int subjectId;
  final double sort;
  final int type; // 0=本篇, 1=SP, 2=OP, 3=ED
  final String name;
  final String nameCn;
  final String duration;
  final String airdate;
  final int commentCount;
  final String desc;
  final BgmEpisodeStatus status;

  const BgmEpisode({
    required this.id,
    this.subjectId = 0,
    required this.sort,
    this.type = 0,
    this.name = '',
    this.nameCn = '',
    this.duration = '',
    this.airdate = '',
    this.commentCount = 0,
    this.desc = '',
    this.status = BgmEpisodeStatus.none,
  });

  String get sortLabel {
    final numStr = sort == sort.roundToDouble()
        ? sort.toInt().toString()
        : sort.toString();
    return switch (type) {
      1 => 'SP$numStr',
      2 => 'OP$numStr',
      3 => 'ED$numStr',
      _ => numStr,
    };
  }

  String get displayName => nameCn.isNotEmpty
      ? nameCn
      : name.isNotEmpty
          ? name
          : '第 $sortLabel 话';

  bool get isAired {
    if (airdate.isEmpty) return true;
    final parsed = DateTime.tryParse(airdate);
    if (parsed == null) return true;
    return !parsed.isAfter(DateTime.now());
  }

  factory BgmEpisode.fromJson(Map<String, dynamic> json) {
    // Handles both p1 (nested collection.status) and v0 (wrapper {episode, type})
    final epMap = (json['episode'] is Map<String, dynamic>)
        ? json['episode'] as Map<String, dynamic>
        : json;
    int statusCode = 0;
    if (json['episode'] is Map && json['type'] != null) {
      statusCode = _toInt(json['type']);
    } else if (epMap['collection'] is Map) {
      statusCode = _toInt((epMap['collection'] as Map)['status']);
    }
    return BgmEpisode(
      id: _toInt(epMap['id']),
      subjectId: _toInt(epMap['subjectID'] ?? epMap['subject_id']),
      sort: _toDouble(epMap['sort'], _toDouble(epMap['ep'], 1)),
      type: _toInt(epMap['type']),
      name: _toStr(epMap['name']),
      nameCn: _toStr(epMap['nameCN'] ?? epMap['name_cn']),
      duration: _toStr(epMap['duration']),
      airdate: _toStr(epMap['airdate']),
      commentCount: _toInt(epMap['comment']),
      desc: _toStr(epMap['desc']),
      status: BgmEpisodeStatus.fromCode(statusCode),
    );
  }

  BgmEpisode copyWith({BgmEpisodeStatus? status}) {
    return BgmEpisode(
      id: id,
      subjectId: subjectId,
      sort: sort,
      type: type,
      name: name,
      nameCn: nameCn,
      duration: duration,
      airdate: airdate,
      commentCount: commentCount,
      desc: desc,
      status: status ?? this.status,
    );
  }
}

class BgmCharacter {
  final int id;
  final String name;
  final String nameCn;
  final String relation;
  final String avatar;
  final String actorName;

  const BgmCharacter({
    required this.id,
    required this.name,
    this.nameCn = '',
    this.relation = '',
    this.avatar = '',
    this.actorName = '',
  });

  String get displayName => nameCn.isNotEmpty ? nameCn : name;

  factory BgmCharacter.fromJson(Map<String, dynamic> json) {
    final ch = _asMap(json['character']) ?? json;
    final imgs = _asMap(ch['images']);
    String actor = '';
    final actors = json['actors'] ?? ch['actors'];
    if (actors is List && actors.isNotEmpty && actors.first is Map) {
      final first = actors.first as Map;
      actor = _toStr(first['nameCN'] ?? first['name']);
    }
    return BgmCharacter(
      id: _toInt(ch['id']),
      name: _toStr(ch['name']),
      nameCn: _toStr(ch['nameCN'] ?? ch['name_cn']),
      relation: _toStr(json['relation'] ?? json['type']),
      avatar: _ensureHttps(
        _toStr(imgs?['medium'] ?? imgs?['grid'] ?? imgs?['small']),
      ),
      actorName: actor,
    );
  }
}

class BgmPerson {
  final int id;
  final String name;
  final String nameCn;
  final String role;
  final String avatar;

  const BgmPerson({
    required this.id,
    required this.name,
    this.nameCn = '',
    this.role = '',
    this.avatar = '',
  });

  String get displayName => nameCn.isNotEmpty ? nameCn : name;

  factory BgmPerson.fromJson(Map<String, dynamic> json) {
    final p = _asMap(json['staff']) ?? _asMap(json['person']) ?? json;
    final imgs = _asMap(p['images']);
    String roleStr = _toStr(json['relation']);
    if (roleStr.isEmpty && json['positions'] is List) {
      roleStr = (json['positions'] as List)
          .map((e) => e is Map ? _toStr((e['type'] as Map?)?['cn'] ?? e['name']) : e.toString())
          .where((s) => s.isNotEmpty)
          .take(2)
          .join(' · ');
    }
    return BgmPerson(
      id: _toInt(p['id']),
      name: _toStr(p['name']),
      nameCn: _toStr(p['nameCN'] ?? p['name_cn']),
      role: roleStr,
      avatar: _ensureHttps(_toStr(imgs?['medium'] ?? imgs?['grid'] ?? imgs?['small'])),
    );
  }
}

class BgmRelation {
  final BgmSubject subject;
  final String relation;

  const BgmRelation({required this.subject, required this.relation});

  factory BgmRelation.fromJson(Map<String, dynamic> json) {
    if (json['subject'] is Map<String, dynamic>) {
      final relObj = json['relation'];
      final relLabel = relObj is Map
          ? _toStr(relObj['cn'] ?? relObj['en'])
          : _toStr(relObj);
      return BgmRelation(
        subject: BgmSubject.fromJson(json['subject'] as Map<String, dynamic>),
        relation: relLabel,
      );
    }
    return BgmRelation(
      subject: BgmSubject.fromJson(json),
      relation: _toStr(json['relation']),
    );
  }
}

class BgmUserStats {
  /// Nested stats keyed by SubjectType (1=书籍, 2=动画, 3=音乐, 4=游戏, 6=三次元)
  /// -> CollectionType (1=想看, 2=看过, 3=在看, 4=搁置, 5=抛弃).
  final Map<int, Map<int, int>> subjectByType;

  final int collectCount;
  final int doingCount;
  final int wishCount;
  final int onHoldCount;
  final int droppedCount;
  final int friendsCount;
  final int groupsCount;
  final int blogCount;
  final int monoCharacterCount;
  final int monoPersonCount;
  final int indexCreatedCount;
  final int indexCollectedCount;

  const BgmUserStats({
    this.subjectByType = const {},
    this.collectCount = 0,
    this.doingCount = 0,
    this.wishCount = 0,
    this.onHoldCount = 0,
    this.droppedCount = 0,
    this.friendsCount = 0,
    this.groupsCount = 0,
    this.blogCount = 0,
    this.monoCharacterCount = 0,
    this.monoPersonCount = 0,
    this.indexCreatedCount = 0,
    this.indexCollectedCount = 0,
  });

  int get totalSubjects =>
      collectCount + doingCount + wishCount + onHoldCount + droppedCount;

  /// Exact count for a specific SubjectType (2 = 动画) & CollectionType (2 = 看过, 3 = 在看).
  int countFor(int subjectType, int collectionType) {
    return subjectByType[subjectType]?[collectionType] ?? 0;
  }

  int totalForType(int subjectType) {
    final map = subjectByType[subjectType];
    if (map == null) return 0;
    return map.values.fold(0, (a, b) => a + b);
  }

  /// Exact anime-specific counts (动画 = type 2).
  int get animeWishCount => countFor(2, 1);
  int get animeCollectCount =>
      subjectByType.containsKey(2) ? countFor(2, 2) : collectCount;
  int get animeDoingCount =>
      subjectByType.containsKey(2) ? countFor(2, 3) : doingCount;
  int get animeOnHoldCount => countFor(2, 4);
  int get animeDroppedCount => countFor(2, 5);
  int get animeTotalCount => totalForType(2);

  bool get hasCategoryBreakdown => subjectByType.isNotEmpty;

  factory BgmUserStats.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const BgmUserStats();
    final sub = json['subject'];
    final nested = <int, Map<int, int>>{};
    int wish = 0;
    int collect = 0;
    int doing = 0;
    int onHold = 0;
    int dropped = 0;

    if (sub is Map) {
      // Detect Bangumi p1 real 2-level nested structure:
      // {"1": {"1": 39, "2": 141, ...}, "2": {"1": 168, "2": 251, ...}, ...}
      bool isNested = false;
      for (final entry in sub.entries) {
        if (entry.value is Map) {
          isNested = true;
          final subjectType = int.tryParse(entry.key.toString());
          if (subjectType != null) {
            final innerMap = <int, int>{};
            (entry.value as Map).forEach((k, v) {
              final colCode = _parseCollectionKey(k.toString());
              final cnt = _toInt(v);
              if (colCode != null) {
                innerMap[colCode] = cnt;
              }
            });
            nested[subjectType] = innerMap;
            wish += innerMap[1] ?? 0;
            collect += innerMap[2] ?? 0;
            doing += innerMap[3] ?? 0;
            onHold += innerMap[4] ?? 0;
            dropped += innerMap[5] ?? 0;
          }
        }
      }
      if (!isNested) {
        // Fallback flat structure
        wish = _toInt(sub['wish'] ?? sub['1']);
        collect = _toInt(sub['collect'] ?? sub['2']);
        doing = _toInt(sub['doing'] ?? sub['3']);
        onHold = _toInt(sub['onHold'] ?? sub['on_hold'] ?? sub['4']);
        dropped = _toInt(sub['dropped'] ?? sub['5']);
      }
    }

    final mono = _asMap(json['mono']);
    final index = _asMap(json['index']);

    return BgmUserStats(
      subjectByType: nested,
      wishCount: wish,
      collectCount: collect,
      doingCount: doing,
      onHoldCount: onHold,
      droppedCount: dropped,
      friendsCount: _toInt(json['friend']),
      groupsCount: _toInt(json['group']),
      blogCount: _toInt(json['blog']),
      monoCharacterCount: _toInt(mono?['character']),
      monoPersonCount: _toInt(mono?['person']),
      indexCreatedCount: _toInt(index?['create']),
      indexCollectedCount: _toInt(index?['collect']),
    );
  }

  static int? _parseCollectionKey(String key) {
    return switch (key) {
      '1' || 'wish' => 1,
      '2' || 'collect' || 'done' => 2,
      '3' || 'doing' => 3,
      '4' || 'onHold' || 'on_hold' => 4,
      '5' || 'dropped' => 5,
      _ => int.tryParse(key),
    };
  }
}

class BgmUser {
  final int id;
  final String username;
  final String nickname;
  final String avatar;
  final String sign;
  final String bio;
  final String location;
  final String site;
  final int joinedAt;
  final bool isFriend;
  final BgmUserStats stats;

  const BgmUser({
    required this.id,
    required this.username,
    required this.nickname,
    this.avatar = '',
    this.sign = '',
    this.bio = '',
    this.location = '',
    this.site = '',
    this.joinedAt = 0,
    this.isFriend = false,
    this.stats = const BgmUserStats(),
  });

  String get handle => username.isNotEmpty ? username : '$id';
  String get profileUrl => 'https://bgm.tv/user/$handle';
  String get komaQrUri => 'mubangumi://user/$handle?action=add_friend';
  String get bestBio =>
      sign.trim().isNotEmpty ? sign.trim() : bio.trim();

  int? get joinedYear => joinedAt > 0
      ? DateTime.fromMillisecondsSinceEpoch(joinedAt * 1000).year
      : null;

  factory BgmUser.fromJson(Map<String, dynamic> json) {
    // Bangumi `/p1/friends` wraps each item as `{user: SlimUser, grade, createdAt, description}`
    // whereas `/p1/users/{username}/friends` returns `SlimUser` directly.
    final rawWrapped = json['user'];
    final isWrappedFriend = rawWrapped is Map && json['id'] == null;
    final Map<String, dynamic> u =
        isWrappedFriend ? Map<String, dynamic>.from(rawWrapped) : json;

    final av = u['avatar'];
    String avatarUrl = '';
    if (av is Map) {
      avatarUrl = _ensureHttps(_toStr(av['large'] ?? av['medium'] ?? av['small']));
    } else if (av is String) {
      avatarUrl = _ensureHttps(av);
    }

    final username = _toStr(u['username']);
    final rawNickname = _toStr(u['nickname']);
    final rawSign = _toStr(u['sign']);
    final friendNote = isWrappedFriend ? _toStr(json['description']) : '';

    return BgmUser(
      id: _toInt(u['id']),
      username: username,
      nickname: rawNickname.isNotEmpty ? rawNickname : username,
      avatar: avatarUrl,
      sign: rawSign.isNotEmpty ? rawSign : friendNote,
      bio: _toStr(u['bio']),
      location: _toStr(u['location']),
      site: _toStr(u['site']),
      joinedAt: _toInt(u['joinedAt'] ?? json['joinedAt']),
      isFriend: isWrappedFriend ? true : u['isFriend'] == true,
      stats: BgmUserStats.fromJson(
        _asMap(u['stats'] ?? json['stats']),
      ),
    );
  }
}

class BgmReaction {
  final int value;
  final int count;
  final List<String> usernames;

  const BgmReaction({
    required this.value,
    required this.count,
    this.usernames = const [],
  });

  String get emoji => switch (value) {
        0 => '👍',
        79 => '❤️',
        140 => '😂',
        85 => '🤯',
        90 => '✨',
        122 => '😭',
        54 => '👀',
        104 => '🎉',
        _ => '🌸',
      };

  factory BgmReaction.fromJson(Map<String, dynamic> json) {
    final users = json['users'] as List? ?? const [];
    return BgmReaction(
      value: _toInt(json['value']),
      count: users.length,
      usernames: users
          .whereType<Map>()
          .map((u) => _toStr(u['nickname'] ?? u['username']))
          .toList(),
    );
  }
}

class BgmComment {
  final int id;
  final BgmUser? user;
  final String content;
  final int createdAt;
  final int rate;
  final List<BgmComment> replies;
  final List<BgmReaction> reactions;

  const BgmComment({
    required this.id,
    this.user,
    required this.content,
    required this.createdAt,
    this.rate = 0,
    this.replies = const [],
    this.reactions = const [],
  });

  factory BgmComment.fromJson(Map<String, dynamic> json) {
    final userJson = _asMap(json['user'] ?? json['creator']);
    final rawReplies = json['replies'] as List? ?? const [];
    final rawReactions = json['reactions'] as List? ?? const [];
    return BgmComment(
      id: _toInt(json['id']),
      user: userJson != null ? BgmUser.fromJson(userJson) : null,
      content: _toStr(json['content'] ?? json['comment']),
      createdAt: _toInt(json['createdAt'] ?? json['updatedAt']),
      rate: _toInt(json['rate']),
      replies: rawReplies
          .whereType<Map<String, dynamic>>()
          .map(BgmComment.fromJson)
          .toList(),
      reactions: rawReactions
          .whereType<Map<String, dynamic>>()
          .map(BgmReaction.fromJson)
          .toList(),
    );
  }
}

class BgmTimelineItem {
  final int id;
  final int uid;
  final BgmUser? user;
  final int cat; // 1=日常 2=维基 3=收藏 4=进度 5=状态 6=日志 7=目录 8=人物
  final int type;
  final String actionText;
  final String bodyText;
  final BgmSubject? subject;
  final BgmEpisode? episode;
  final int? collectId;
  final int rate;
  final int repliesCount;
  final int createdAt;
  final List<BgmReaction> reactions;
  final bool likedByMe;
  final List<String> extraImages;

  const BgmTimelineItem({
    required this.id,
    required this.uid,
    this.user,
    required this.cat,
    this.type = 0,
    required this.actionText,
    this.bodyText = '',
    this.subject,
    this.episode,
    this.collectId,
    this.rate = 0,
    this.repliesCount = 0,
    required this.createdAt,
    this.reactions = const [],
    this.likedByMe = false,
    this.extraImages = const [],
  });

  /// Bangumi P1 API supports reactions on status/tsukkomi (`cat == 5`) via
  /// `/p1/timeline/{id}/like` and on subject collections (`cat == 3`) with a
  /// valid `collectId` via `/p1/subjects/-/collects/{collectId}/like`.
  bool get supportsReactions =>
      cat == 5 || (cat == 3 && collectId != null && collectId! > 0);

  static String _entityTitle(Map<String, dynamic> map) {
    final cn = _toStr(map['nameCN'] ?? map['name_cn']).trim();
    if (cn.isNotEmpty) return cn;
    final name = _toStr(map['name'] ?? map['title']).trim();
    return name;
  }

  static String _entityThumb(Map<String, dynamic> map) {
    final imgs = map['images'];
    if (imgs is Map) {
      return _ensureHttps(
        _toStr(imgs['medium'] ?? imgs['small'] ?? imgs['large'] ?? imgs['grid']),
      );
    }
    return '';
  }

  factory BgmTimelineItem.fromJson(
    Map<String, dynamic> json, {
    BgmUser? fallbackUser,
  }) {
    final userJson = _asMap(json['user']);
    final cat = _toInt(json['cat']);
    final type = _toInt(json['type']);
    final batch = json['batch'] == true;
    final rawMemo = json['memo'];
    final memo = rawMemo is Map
        ? Map<String, dynamic>.from(rawMemo)
        : const <String, dynamic>{};

    String action = '更新了动态';
    String body = '';
    BgmSubject? subject;
    BgmEpisode? episode;
    int? collectId;
    int rate = 0;
    final extraImages = <String>[];

    if (cat == 3 && memo['subject'] is List && (memo['subject'] as List).isNotEmpty) {
      final rawList = (memo['subject'] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final first = rawList.first;
      if (first['subject'] is Map<String, dynamic>) {
        subject = BgmSubject.fromJson(first['subject'] as Map<String, dynamic>);
      }
      body = _toStr(first['comment']);
      rate = _toInt(first['rate']);
      final cid = _toInt(first['collectID'] ?? first['collect_id']);
      if (cid > 0) collectId = cid;
      action = switch (type) {
        1 => '想读',
        2 => '想看',
        3 => '想听',
        4 => '想玩',
        5 => '读过',
        6 => '看过',
        7 => '听过',
        8 => '玩过',
        9 => '在读',
        10 => '在看',
        11 => '在听',
        12 => '在玩',
        13 => '搁置了',
        14 => '抛弃了',
        _ => '收藏了条目',
      };
      if (batch && rawList.length > 1) {
        final names = rawList
            .map((e) => e['subject'] is Map
                ? _entityTitle(Map<String, dynamic>.from(e['subject'] as Map))
                : '')
            .where((n) => n.isNotEmpty)
            .toList();
        if (body.isEmpty && names.length > 1) {
          body = '${names.take(3).join('、')} 等 ${rawList.length} 个条目';
        }
        for (final entry in rawList.skip(1).take(4)) {
          if (entry['subject'] is Map) {
            final img = _entityThumb(
              Map<String, dynamic>.from(entry['subject'] as Map),
            );
            if (img.isNotEmpty) extraImages.add(img);
          }
        }
      }
    } else if (cat == 4 && memo['progress'] is Map<String, dynamic>) {
      final prog = memo['progress'] as Map<String, dynamic>;
      if (prog['single'] is Map<String, dynamic>) {
        final s = prog['single'] as Map<String, dynamic>;
        if (s['subject'] is Map<String, dynamic>) {
          subject = BgmSubject.fromJson(s['subject'] as Map<String, dynamic>);
        }
        if (s['episode'] is Map<String, dynamic>) {
          episode = BgmEpisode.fromJson(s['episode'] as Map<String, dynamic>);
        }
        final verb = switch (type) {
          1 => '想看',
          3 => '抛弃了',
          _ => '完成了',
        };
        action = episode != null
            ? '$verb第 ${episode.sortLabel} 话'
            : (type == 1 ? '标记了想看剧集' : '推进了观看进度');
      } else if (prog['batch'] is Map<String, dynamic>) {
        final b = prog['batch'] as Map<String, dynamic>;
        if (b['subject'] is Map<String, dynamic>) {
          subject = BgmSubject.fromJson(b['subject'] as Map<String, dynamic>);
        }
        final epUp = _toInt(b['epsUpdate']);
        final epTot = _toStr(b['epsTotal']);
        final volUp = _toInt(b['volsUpdate']);
        final volTot = _toStr(b['volsTotal']);
        if (subject?.type == 1 && volUp > 0) {
          final volStr = '第 $volUp${volTot.isNotEmpty && volTot != '0' ? "/$volTot" : ""} 卷';
          final epStr = epUp > 0 ? ' 第 $epUp 话' : '';
          action = '读过 $volStr$epStr';
        } else if (epUp > 0) {
          action =
              '完成了 $epUp${epTot.isNotEmpty && epTot != '0' ? "/$epTot" : ""} 话';
        } else {
          action = '推进了进度';
        }
      }
    } else if (cat == 5 && memo['status'] is Map<String, dynamic>) {
      final st = memo['status'] as Map<String, dynamic>;
      if (_toStr(st['tsukkomi']).isNotEmpty) {
        action = '发表了吐槽';
        body = _toStr(st['tsukkomi']);
      } else if (_toStr(st['sign']).isNotEmpty) {
        action = '更新了签名';
        body = _toStr(st['sign']);
      } else if (st['nickname'] is Map) {
        action = '修改了昵称';
        body =
            '${(st['nickname'] as Map)['before']} → ${(st['nickname'] as Map)['after']}';
      }
    } else if (cat == 1) {
      final d = memo['daily'] is Map
          ? Map<String, dynamic>.from(memo['daily'] as Map)
          : memo;
      if (type == 1) {
        action = '注册成为了班友';
        body = '加入了 Bangumi 大家庭';
      } else if (d['groups'] is List && (d['groups'] as List).isNotEmpty) {
        final titles = (d['groups'] as List)
            .whereType<Map>()
            .map((g) => _toStr(g['title']).trim())
            .where((t) => t.isNotEmpty)
            .take(3)
            .toList();
        action = type == 4 ? '创建了小组' : '加入了小组';
        body = titles.join('、');
      } else if (d['users'] is List && (d['users'] as List).isNotEmpty) {
        final names = (d['users'] as List)
            .whereType<Map>()
            .map((u) => _toStr(u['nickname'] ?? u['username']).trim())
            .where((n) => n.isNotEmpty)
            .take(3)
            .toList();
        action = '成为了好友';
        body = names.isNotEmpty ? '与 ${names.join('、')} 结为班友' : '结识了新班友';
      } else {
        action = '日常动态';
      }
    } else if (cat == 2) {
      final w = memo['wiki'] is Map
          ? Map<String, dynamic>.from(memo['wiki'] as Map)
          : memo;
      if (w['subject'] is Map<String, dynamic>) {
        subject = BgmSubject.fromJson(w['subject'] as Map<String, dynamic>);
      }
      action = '编辑了维基条目';
      if (subject == null) {
        body = _toStr(w['title'] ?? w['name']);
      }
    } else if (cat == 6) {
      final b = memo['blog'] is Map
          ? Map<String, dynamic>.from(memo['blog'] as Map)
          : memo;
      action = '发表了日志';
      body = _toStr(b['title']);
    } else if (cat == 7) {
      final idx = memo['index'] is Map
          ? Map<String, dynamic>.from(memo['index'] as Map)
          : memo;
      action = type == 0 ? '创建了目录' : '收藏了目录';
      body = _toStr(idx['title']);
    } else if (cat == 8) {
      final mono = memo['mono'] is Map
          ? Map<String, dynamic>.from(memo['mono'] as Map)
          : memo;
      final chars = (mono['characters'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final persons = (mono['persons'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final charNames =
          chars.map(_entityTitle).where((n) => n.isNotEmpty).toList();
      final personNames =
          persons.map(_entityTitle).where((n) => n.isNotEmpty).toList();
      final verb = type == 0 ? '创建了' : '收藏了';
      if (charNames.isNotEmpty && personNames.isEmpty) {
        action = '$verb角色';
        body = charNames.take(4).join('、');
      } else if (personNames.isNotEmpty && charNames.isEmpty) {
        action = '$verb人物';
        body = personNames.take(4).join('、');
      } else if (charNames.isNotEmpty || personNames.isNotEmpty) {
        action = '$verb人物与角色';
        final parts = <String>[
          if (charNames.isNotEmpty) '角色：${charNames.take(3).join('、')}',
          if (personNames.isNotEmpty) '人物：${personNames.take(3).join('、')}',
        ];
        body = parts.join('\n');
      } else {
        action = '$verb人物或角色';
        body = '相关人物/角色详情暂不可用';
      }
      for (final entry in [...chars, ...persons].take(5)) {
        final img = _entityThumb(entry);
        if (img.isNotEmpty) extraImages.add(img);
      }
    } else if (cat == 9) {
      action = '天窗联盟动态';
      final doujin = memo['doujin'] is Map
          ? Map<String, dynamic>.from(memo['doujin'] as Map)
          : memo;
      body = _toStr(doujin['title'] ?? doujin['name'] ?? '参与了同人活动');
    }

    final resolvedUser = userJson != null
        ? BgmUser.fromJson(userJson)
        : fallbackUser;
    final rawReactions = json['reactions'] as List? ?? const [];
    return BgmTimelineItem(
      id: _toInt(json['id']),
      uid: _toInt(json['uid']),
      user: resolvedUser,
      cat: cat,
      type: type,
      actionText: action,
      bodyText: body,
      subject: subject,
      episode: episode,
      collectId: collectId,
      rate: rate,
      repliesCount: _toInt(json['replies']),
      createdAt: _toInt(json['createdAt']),
      reactions: rawReactions
          .whereType<Map<String, dynamic>>()
          .map(BgmReaction.fromJson)
          .toList(),
      extraImages: extraImages,
    );
  }

  BgmTimelineItem copyWith({
    BgmUser? user,
    int? repliesCount,
    List<BgmReaction>? reactions,
    bool? likedByMe,
    List<String>? extraImages,
  }) {
    return BgmTimelineItem(
      id: id,
      uid: uid,
      user: user ?? this.user,
      cat: cat,
      type: type,
      actionText: actionText,
      bodyText: bodyText,
      subject: subject,
      episode: episode,
      collectId: collectId,
      rate: rate,
      repliesCount: repliesCount ?? this.repliesCount,
      createdAt: createdAt,
      reactions: reactions ?? this.reactions,
      likedByMe: likedByMe ?? this.likedByMe,
      extraImages: extraImages ?? this.extraImages,
    );
  }
}

class BgmGroup {
  final int id;
  final String name; // slug
  final String title;
  final String icon;
  final String description;
  final int members;
  final int topicsCount;
  final int postsCount;
  final bool joined;
  final int? memberRole;

  const BgmGroup({
    required this.id,
    required this.name,
    required this.title,
    this.icon = '',
    this.description = '',
    this.members = 0,
    this.topicsCount = 0,
    this.postsCount = 0,
    this.joined = false,
    this.memberRole,
  });

  factory BgmGroup.fromJson(Map<String, dynamic> json) {
    final ic = json['icon'];
    String iconUrl = '';
    if (ic is Map) {
      iconUrl = _ensureHttps(_toStr(ic['large'] ?? ic['medium'] ?? ic['small']));
    } else if (ic is String) {
      iconUrl = _ensureHttps(ic);
    }
    final membership = json['membership'];
    int? memberRole;
    bool joined = false;
    if (membership is Map) {
      final rawRole = membership['role'];
      if (rawRole is int) {
        memberRole = rawRole;
      } else if (rawRole is num) {
        memberRole = rawRole.toInt();
      } else if (rawRole is String) {
        memberRole = int.tryParse(rawRole);
      }
      // Bangumi P1 group membership roles:
      // 0 = member, 1 = creator, 2 = moderator;
      // -2 = guest, -1 = visitor, 3 = blocked.
      joined = memberRole == 0 || memberRole == 1 || memberRole == 2;
    }
    return BgmGroup(
      id: _toInt(json['id']),
      name: _toStr(json['name']),
      title: _toStr(json['title']),
      icon: iconUrl,
      description: _toStr(json['description']),
      members: _toInt(json['members']),
      topicsCount: _toInt(json['topics']),
      postsCount: _toInt(json['posts']),
      joined: joined,
      memberRole: memberRole,
    );
  }
}

class BgmRakuenTopic {
  final int id;
  final String kind; // group, subject, episode, character, person
  final String title;
  final String sourceTitle;
  final String sourceSlug;
  final int sourceId;
  final String avatar;
  final BgmUser? creator;
  final int replyCount;
  final int updatedAt;

  const BgmRakuenTopic({
    required this.id,
    required this.kind,
    required this.title,
    this.sourceTitle = '',
    this.sourceSlug = '',
    this.sourceId = 0,
    this.avatar = '',
    this.creator,
    this.replyCount = 0,
    this.updatedAt = 0,
  });

  String get kindLabel => switch (kind) {
        'group' => '小组',
        'subject' => '条目',
        'episode' => '章节',
        'character' => '角色',
        'person' => '人物',
        _ => '讨论',
      };

  factory BgmRakuenTopic.fromJson(Map<String, dynamic> json) {
    final kind = _toStr(json['type'], 'group');
    final creatorJson = _asMap(json['creator']);
    final creator = creatorJson != null ? BgmUser.fromJson(creatorJson) : null;

    if (kind == 'group') {
      final g = _asMap(json['group']);
      final rawGIcon = g?['icon'];
      String groupIconUrl = '';
      if (rawGIcon is Map) {
        groupIconUrl = _ensureHttps(_toStr(rawGIcon['medium'] ?? rawGIcon['small']));
      } else if (rawGIcon is String) {
        groupIconUrl = _ensureHttps(rawGIcon);
      }
      return BgmRakuenTopic(
        id: _toInt(json['id']),
        kind: 'group',
        title: _toStr(json['title']),
        sourceTitle: _toStr(g?['title']),
        sourceSlug: _toStr(g?['name']),
        sourceId: _toInt(g?['id']),
        avatar: creator?.avatar.isNotEmpty == true
            ? creator!.avatar
            : groupIconUrl,
        creator: creator,
        replyCount: _toInt(json['replyCount']),
        updatedAt: _toInt(json['updatedAt']),
      );
    }
    if (kind == 'subject') {
      final s = _asMap(json['subject']);
      final imgs = _asMap(s?['images']);
      return BgmRakuenTopic(
        id: _toInt(json['id']),
        kind: 'subject',
        title: _toStr(json['title']),
        sourceTitle: _toStr(s?['nameCN'], _toStr(s?['name'])),
        sourceId: _toInt(s?['id']),
        avatar: creator?.avatar.isNotEmpty == true
            ? creator!.avatar
            : _ensureHttps(_toStr(imgs?['medium'] ?? imgs?['small'])),
        creator: creator,
        replyCount: _toInt(json['replyCount']),
        updatedAt: _toInt(json['updatedAt']),
      );
    }
    if (kind == 'episode') {
      final s = _asMap(json['subject']);
      final ep = _asMap(json['episode']);
      final imgs = _asMap(s?['images']);
      final sort = _toStr(ep?['sort']);
      final epTitle = _toStr(ep?['nameCN'], _toStr(ep?['name']));
      return BgmRakuenTopic(
        id: _toInt(ep?['id'] ?? json['id']),
        kind: 'episode',
        title: 'ep.$sort ${epTitle.isNotEmpty ? epTitle : _toStr(s?['nameCN'])}',
        sourceTitle: _toStr(s?['nameCN'], _toStr(s?['name'])),
        sourceId: _toInt(s?['id']),
        avatar: _ensureHttps(_toStr(imgs?['medium'] ?? imgs?['small'])),
        replyCount: _toInt(ep?['comment']),
        updatedAt: _toInt(json['updatedAt']),
      );
    }
    // character or person
    final imgs = _asMap(json['images']);
    return BgmRakuenTopic(
      id: _toInt(json['id']),
      kind: kind,
      title: _toStr(json['nameCN'], _toStr(json['name'])),
      sourceTitle: kind == 'character' ? '角色讨论' : '人物讨论',
      sourceId: _toInt(json['id']),
      avatar: _ensureHttps(_toStr(imgs?['medium'] ?? imgs?['grid'] ?? imgs?['small'])),
      replyCount: _toInt(json['comment']),
      updatedAt: _toInt(json['updatedAt']),
    );
  }
}

class BgmTopicDetail {
  final int id;
  final String kind; // group or subject
  final String title;
  final String sourceTitle;
  final BgmUser? creator;
  final int createdAt;
  final String content;
  final List<BgmComment> replies;

  const BgmTopicDetail({
    required this.id,
    required this.kind,
    required this.title,
    this.sourceTitle = '',
    this.creator,
    required this.createdAt,
    required this.content,
    this.replies = const [],
  });

  factory BgmTopicDetail.fromJson(Map<String, dynamic> json, String kind) {
    final rawReplies = json['replies'] as List? ?? const [];
    final allReplies = rawReplies
        .whereType<Map<String, dynamic>>()
        .map(BgmComment.fromJson)
        .toList();
    // In Bangumi p1, the first reply or main text is often inside replies[0] or content.
    String mainContent = _toStr(json['content']);
    List<BgmComment> floorReplies = allReplies;
    if (mainContent.isEmpty && allReplies.isNotEmpty) {
      mainContent = allReplies.first.content;
      floorReplies = allReplies.skip(1).toList();
    }
    final group = _asMap(json['group']);
    final subject = _asMap(json['subject']);
    final creatorMap = _asMap(json['creator']);
    return BgmTopicDetail(
      id: _toInt(json['id']),
      kind: kind,
      title: _toStr(json['title']),
      sourceTitle: _toStr(
        group?['title'] ?? subject?['nameCN'] ?? subject?['name'],
      ),
      creator: creatorMap != null
          ? BgmUser.fromJson(creatorMap)
          : (allReplies.isNotEmpty ? allReplies.first.user : null),
      createdAt: _toInt(json['createdAt']),
      content: mainContent,
      replies: floorReplies,
    );
  }
}

class BgmCalendarEntry {
  final BgmSubject subject;
  final int watchers;

  const BgmCalendarEntry({required this.subject, this.watchers = 0});
}

class BgmChatMessage {
  final String id;
  final String senderUsername;
  final bool isMe;
  final String text;
  final int createdAt;
  final String? quoteText;
  final BgmSubject? sharedSubject;
  final bool isRead;

  const BgmChatMessage({
    required this.id,
    required this.senderUsername,
    required this.isMe,
    required this.text,
    required this.createdAt,
    this.quoteText,
    this.sharedSubject,
    this.isRead = true,
  });
}

class BgmChatConversation {
  final String id;
  final BgmUser peer;
  final String lastMessage;
  final int updatedAt;
  final int unreadCount;
  final bool isOnline;
  final bool isSyncedFromPm;
  final List<BgmChatMessage> messages;

  const BgmChatConversation({
    required this.id,
    required this.peer,
    required this.lastMessage,
    required this.updatedAt,
    this.unreadCount = 0,
    this.isOnline = false,
    this.isSyncedFromPm = false,
    this.messages = const [],
  });

  BgmChatConversation copyWith({
    String? lastMessage,
    int? updatedAt,
    int? unreadCount,
    List<BgmChatMessage>? messages,
  }) {
    return BgmChatConversation(
      id: id,
      peer: peer,
      lastMessage: lastMessage ?? this.lastMessage,
      updatedAt: updatedAt ?? this.updatedAt,
      unreadCount: unreadCount ?? this.unreadCount,
      isOnline: isOnline,
      isSyncedFromPm: isSyncedFromPm,
      messages: messages ?? this.messages,
    );
  }
}

class AppUpdateInfo {
  final String version;
  final int buildNumber;
  final String releaseDate;
  final String changelog;
  final String apkUrl;
  final String iosUrl;
  final int fileSize;
  final String sha256;
  final int iosFileSize;
  final String iosSha256;
  final bool forceUpdate;
  final bool isDemo;

  const AppUpdateInfo({
    required this.version,
    required this.buildNumber,
    required this.releaseDate,
    required this.changelog,
    required this.apkUrl,
    this.iosUrl = '',
    this.fileSize = 0,
    this.sha256 = '',
    this.iosFileSize = 0,
    this.iosSha256 = '',
    this.forceUpdate = false,
    this.isDemo = false,
  });

  factory AppUpdateInfo.fromJson(Map<String, dynamic> json) {
    return AppUpdateInfo(
      version: _toStr(json['version'], '1.0.0'),
      buildNumber: _toInt(json['buildNumber'] ?? json['build_number'], 1),
      releaseDate: _toStr(json['releaseDate'] ?? json['release_date']),
      changelog: _toStr(json['changelog'] ?? json['body']),
      apkUrl: _toStr(json['apkUrl'] ?? json['apk_url']),
      iosUrl: _toStr(json['iosUrl'] ?? json['ios_url']),
      fileSize: _toInt(json['fileSize'] ?? json['file_size']),
      sha256: _toStr(json['sha256']),
      iosFileSize: _toInt(json['iosFileSize'] ?? json['ios_file_size']),
      iosSha256: _toStr(json['iosSha256'] ?? json['ios_sha256']),
      forceUpdate: json['forceUpdate'] == true,
    );
  }
}

/// Shared Bangumi infobox key-value entry (`中文名`, `生日`, `身高`, `事务所`...).
class BgmInfoEntry {
  final String key;
  final String value;
  const BgmInfoEntry({required this.key, required this.value});
}

List<BgmInfoEntry> _parseInfoboxList(dynamic raw) {
  if (raw is! List) return const [];
  final out = <BgmInfoEntry>[];
  for (final item in raw) {
    if (item is! Map) continue;
    final key = _toStr(item['key']).trim();
    if (key.isEmpty) continue;
    final values = item['values'] ?? item['value'];
    String formatted = '';
    if (values is String) {
      formatted = values.trim();
    } else if (values is List) {
      final parts = <String>[];
      for (final v in values) {
        if (v is Map) {
          final k = _toStr(v['k']).trim();
          final val = _toStr(v['v']).trim();
          if (val.isNotEmpty) {
            parts.add(k.isNotEmpty ? '$k：$val' : val);
          }
        } else if (v != null && v.toString().trim().isNotEmpty) {
          parts.add(v.toString().trim());
        }
      }
      formatted = parts.join(' / ');
    }
    if (formatted.isNotEmpty) {
      out.add(BgmInfoEntry(key: key, value: formatted));
    }
  }
  return out;
}

/// Friend or community member collection record on a subject (`/p1/subjects/{id}/collects`).
class BgmSubjectCollect {
  final BgmUser user;
  final BgmInterest interest;

  const BgmSubjectCollect({
    required this.user,
    required this.interest,
  });

  factory BgmSubjectCollect.fromJson(Map<String, dynamic> json) {
    final userMap = json['user'] is Map
        ? Map<String, dynamic>.from(json['user'] as Map)
        : const <String, dynamic>{};
    final intMap = json['interest'] is Map
        ? Map<String, dynamic>.from(json['interest'] as Map)
        : json;
    return BgmSubjectCollect(
      user: BgmUser.fromJson(userMap),
      interest: BgmInterest.fromJson(intMap),
    );
  }
}

/// Bangumi 电波提醒 (`/p1/notify`).
enum BgmNoticeTargetKind {
  groupTopic,
  subjectTopic,
  character,
  person,
  user,
  timeline,
  none,
}

class BgmNotice {
  final int id;
  final int type;
  final BgmUser? sender;
  final String title;
  final int mainId;
  final int relatedId;
  final int createdAt;
  final bool unread;

  const BgmNotice({
    required this.id,
    required this.type,
    this.sender,
    this.title = '',
    this.mainId = 0,
    this.relatedId = 0,
    this.createdAt = 0,
    this.unread = false,
  });

  bool get isFriendRequest =>
      type == 14 && (sender?.username.trim().isNotEmpty ?? false);

  bool get showsTitle => title.trim().isNotEmpty && type != 14 && type != 15;

  String get actionLabel => switch (type) {
        1 => '在你的小组话题发表了新回复',
        2 => '在小组话题中回复了你',
        3 => '在你的条目讨论发表了新回复',
        4 => '在条目讨论中回复了你',
        5 => '在角色讨论发表了新回复',
        6 => '在角色讨论中回复了你',
        7 => '在你参与的讨论发表了新回复',
        8 => '在讨论中回复了你',
        9 => '在章节讨论发表了新回复',
        10 => '在章节讨论中回复了你',
        11 => '在目录中给你留了言',
        12 => '在目录中回复了你',
        13 => '在人物讨论中回复了你',
        14 => '请求与你成为 Bangumi 好友',
        15 => '通过了你的好友请求',
        22 => '回复了你的时光机吐槽',
        23 => '在小组话题中提到了你',
        24 => '在条目讨论中提到了你',
        25 => '在角色讨论中提到了你',
        26 => '在人物讨论中提到了你',
        27 => '在目录中提到了你',
        28 => '在吐槽中提到了你',
        29 => '在日志中提到了你',
        30 => '在章节讨论中提到了你',
        35 || 36 || 41 || 42 => '通过了你的 Wiki 修订',
        37 || 38 || 43 || 44 => '拒绝了你的 Wiki 修订',
        _ => '发来一条新的电波提醒',
      };

  BgmNoticeTargetKind get targetKind => switch (type) {
        1 || 2 || 23 => BgmNoticeTargetKind.groupTopic,
        3 || 4 || 7 || 8 || 24 => BgmNoticeTargetKind.subjectTopic,
        5 || 6 || 25 => BgmNoticeTargetKind.character,
        13 || 26 => BgmNoticeTargetKind.person,
        14 || 15 => BgmNoticeTargetKind.user,
        22 || 28 => BgmNoticeTargetKind.timeline,
        _ => BgmNoticeTargetKind.none,
      };

  BgmNotice copyWith({bool? unread}) => BgmNotice(
        id: id,
        type: type,
        sender: sender,
        title: title,
        mainId: mainId,
        relatedId: relatedId,
        createdAt: createdAt,
        unread: unread ?? this.unread,
      );

  factory BgmNotice.fromJson(Map<String, dynamic> json) {
    final senderMap = json['sender'] is Map
        ? Map<String, dynamic>.from(json['sender'] as Map)
        : null;
    return BgmNotice(
      id: _toInt(json['id']),
      type: _toInt(json['type']),
      sender: senderMap != null ? BgmUser.fromJson(senderMap) : null,
      title: _toStr(json['title']),
      mainId: _toInt(json['mainID'] ?? json['main_id']),
      relatedId: _toInt(json['relatedID'] ?? json['related_id']),
      createdAt: _toInt(json['createdAt'] ?? json['created_at']),
      unread: json['unread'] == true,
    );
  }
}

/// Full Character detail (`/p1/characters/{id}`).
class BgmCharacterDetail {
  final int id;
  final String name;
  final String nameCn;
  final int role;
  final String avatar;
  final String avatarLarge;
  final String summary;
  final String info;
  final List<BgmInfoEntry> infobox;
  final int commentCount;
  final int collectsCount;
  final int collectedAt;

  const BgmCharacterDetail({
    required this.id,
    required this.name,
    this.nameCn = '',
    this.role = 1,
    this.avatar = '',
    this.avatarLarge = '',
    this.summary = '',
    this.info = '',
    this.infobox = const [],
    this.commentCount = 0,
    this.collectsCount = 0,
    this.collectedAt = 0,
  });

  String get displayName => nameCn.isNotEmpty ? nameCn : name;
  String get subtitleName =>
      (nameCn.isNotEmpty && name.isNotEmpty && nameCn != name) ? name : '';
  bool get isCollected => collectedAt > 0;
  String get roleLabel => switch (role) {
        1 => '角色',
        2 => '机体',
        3 => '舰船',
        4 => '组织',
        _ => '虚拟角色',
      };

  BgmCharacterDetail copyWith({int? collectedAt, int? collectsCount}) =>
      BgmCharacterDetail(
        id: id,
        name: name,
        nameCn: nameCn,
        role: role,
        avatar: avatar,
        avatarLarge: avatarLarge,
        summary: summary,
        info: info,
        infobox: infobox,
        commentCount: commentCount,
        collectsCount: collectsCount ?? this.collectsCount,
        collectedAt: collectedAt ?? this.collectedAt,
      );

  factory BgmCharacterDetail.fromJson(Map<String, dynamic> json) {
    final imgs = json['images'] is Map ? json['images'] as Map : null;
    final large = _ensureHttps(
      _toStr(imgs?['large'] ?? imgs?['medium'] ?? imgs?['grid']),
    );
    final med = _ensureHttps(
      _toStr(imgs?['medium'] ?? imgs?['grid'] ?? imgs?['large']),
    );
    return BgmCharacterDetail(
      id: _toInt(json['id']),
      name: _toStr(json['name']),
      nameCn: _toStr(json['nameCN'] ?? json['name_cn']),
      role: _toInt(json['role'], 1),
      avatar: med,
      avatarLarge: large,
      summary: _toStr(json['summary']),
      info: _toStr(json['info']),
      infobox: _parseInfoboxList(json['infobox']),
      commentCount: _toInt(json['comment']),
      collectsCount: _toInt(json['collects']),
      collectedAt: _toInt(json['collectedAt'] ?? json['collected_at']),
    );
  }
}

class BgmCharacterSubjectCast {
  final BgmSubject subject;
  final List<BgmPerson> casts;
  final int type;

  const BgmCharacterSubjectCast({
    required this.subject,
    this.casts = const [],
    this.type = 0,
  });

  String get roleTypeLabel => switch (type) {
        1 => '主角',
        2 => '配角',
        3 => '客串',
        _ => '出演',
      };

  factory BgmCharacterSubjectCast.fromJson(Map<String, dynamic> json) {
    final subjMap = json['subject'] is Map
        ? Map<String, dynamic>.from(json['subject'] as Map)
        : const <String, dynamic>{};
    final rawCasts = json['casts'] as List? ?? const [];
    final casts = <BgmPerson>[];
    for (final c in rawCasts) {
      if (c is Map) {
        final personMap = c['person'] is Map
            ? Map<String, dynamic>.from(c['person'] as Map)
            : Map<String, dynamic>.from(c);
        casts.add(BgmPerson.fromJson(personMap));
      }
    }
    return BgmCharacterSubjectCast(
      subject: BgmSubject.fromJson(subjMap),
      casts: casts,
      type: _toInt(json['type']),
    );
  }
}

/// Full Person (声优 / 监督 / 公司) detail (`/p1/persons/{id}`).
class BgmPersonDetail {
  final int id;
  final String name;
  final String nameCn;
  final int type; // 1=个人 2=公司 3=组合
  final String avatar;
  final String avatarLarge;
  final List<String> career;
  final String summary;
  final String info;
  final List<BgmInfoEntry> infobox;
  final int commentCount;
  final int collectsCount;
  final int collectedAt;

  const BgmPersonDetail({
    required this.id,
    required this.name,
    this.nameCn = '',
    this.type = 1,
    this.avatar = '',
    this.avatarLarge = '',
    this.career = const [],
    this.summary = '',
    this.info = '',
    this.infobox = const [],
    this.commentCount = 0,
    this.collectsCount = 0,
    this.collectedAt = 0,
  });

  String get displayName => nameCn.isNotEmpty ? nameCn : name;
  String get subtitleName =>
      (nameCn.isNotEmpty && name.isNotEmpty && nameCn != name) ? name : '';
  bool get isCollected => collectedAt > 0;

  static String careerLabel(String raw) => switch (raw.toLowerCase()) {
        'seiyu' || 'actor' => '声优',
        'producer' => '制作人员',
        'mangaka' => '漫画家',
        'artist' => '音乐人',
        'illustrator' => '插画师',
        'writer' => '脚本 / 作家',
        'studio' => '制作公司',
        _ => raw,
      };

  BgmPersonDetail copyWith({int? collectedAt, int? collectsCount}) =>
      BgmPersonDetail(
        id: id,
        name: name,
        nameCn: nameCn,
        type: type,
        avatar: avatar,
        avatarLarge: avatarLarge,
        career: career,
        summary: summary,
        info: info,
        infobox: infobox,
        commentCount: commentCount,
        collectsCount: collectsCount ?? this.collectsCount,
        collectedAt: collectedAt ?? this.collectedAt,
      );

  factory BgmPersonDetail.fromJson(Map<String, dynamic> json) {
    final imgs = json['images'] is Map ? json['images'] as Map : null;
    final large = _ensureHttps(
      _toStr(imgs?['large'] ?? imgs?['medium'] ?? imgs?['grid']),
    );
    final med = _ensureHttps(
      _toStr(imgs?['medium'] ?? imgs?['grid'] ?? imgs?['large']),
    );
    final rawCareer = json['career'] as List? ?? const [];
    return BgmPersonDetail(
      id: _toInt(json['id']),
      name: _toStr(json['name']),
      nameCn: _toStr(json['nameCN'] ?? json['name_cn']),
      type: _toInt(json['type'], 1),
      avatar: med,
      avatarLarge: large,
      career: rawCareer
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList(),
      summary: _toStr(json['summary']),
      info: _toStr(json['info']),
      infobox: _parseInfoboxList(json['infobox']),
      commentCount: _toInt(json['comment']),
      collectsCount: _toInt(json['collects']),
      collectedAt: _toInt(json['collectedAt'] ?? json['collected_at']),
    );
  }
}

class BgmPersonWork {
  final BgmSubject subject;
  final List<String> positions;

  const BgmPersonWork({required this.subject, this.positions = const []});

  factory BgmPersonWork.fromJson(Map<String, dynamic> json) {
    final subjMap = json['subject'] is Map
        ? Map<String, dynamic>.from(json['subject'] as Map)
        : const <String, dynamic>{};
    final rawPos = json['positions'] as List? ?? const [];
    final pos = <String>[];
    for (final p in rawPos) {
      if (p is Map) {
        final t = p['type'];
        final label = t is Map
            ? _toStr(t['cn'] ?? t['jp'] ?? t['en'])
            : _toStr(p['name'] ?? p['summary']);
        if (label.isNotEmpty) pos.add(label);
      } else if (p != null && p.toString().isNotEmpty) {
        pos.add(p.toString());
      }
    }
    return BgmPersonWork(
      subject: BgmSubject.fromJson(subjMap),
      positions: pos.toSet().toList(),
    );
  }
}

class BgmPersonCharacter {
  final BgmCharacter character;
  final List<BgmSubject> subjects;

  const BgmPersonCharacter({
    required this.character,
    this.subjects = const [],
  });

  factory BgmPersonCharacter.fromJson(Map<String, dynamic> json) {
    final chMap = json['character'] is Map
        ? Map<String, dynamic>.from(json['character'] as Map)
        : const <String, dynamic>{};
    final rawRels = json['relations'] as List? ?? const [];
    final subjects = <BgmSubject>[];
    for (final r in rawRels) {
      if (r is Map && r['subject'] is Map) {
        subjects.add(
          BgmSubject.fromJson(Map<String, dynamic>.from(r['subject'] as Map)),
        );
      }
    }
    return BgmPersonCharacter(
      character: BgmCharacter.fromJson(chMap),
      subjects: subjects,
    );
  }
}

/// Historical score / rank snapshot point from netaba.re (`https://api.netaba.re/subject/{id}`).
class NetabaHistoryPoint {
  final DateTime recordedAt;
  final double score;
  final int rank;
  final int ratingTotal;

  const NetabaHistoryPoint({
    required this.recordedAt,
    this.score = 0.0,
    this.rank = 0,
    this.ratingTotal = 0,
  });

  factory NetabaHistoryPoint.fromJson(Map<String, dynamic> json) {
    DateTime dt = DateTime.fromMillisecondsSinceEpoch(0);
    final rawDate = json['recordedAt'];
    if (rawDate is String) {
      dt = DateTime.tryParse(rawDate) ?? dt;
    } else if (rawDate is num) {
      final ms = rawDate > 1e12 ? rawDate.toInt() : (rawDate * 1000).toInt();
      dt = DateTime.fromMillisecondsSinceEpoch(ms);
    }
    final rating = json['rating'] is Map ? json['rating'] as Map : const {};
    return NetabaHistoryPoint(
      recordedAt: dt,
      score: _toDouble(json['score'], _toDouble(rating['score'])),
      rank: _toInt(json['rank']),
      ratingTotal: _toInt(rating['total']),
    );
  }
}

class NetabaSubjectHistory {
  final List<NetabaHistoryPoint> points;
  const NetabaSubjectHistory({this.points = const []});

  bool get hasEnoughPoints => points.length >= 2;

  /// Score and rank change over roughly the last [days] days (or full span if shorter).
  ({double scoreDelta, int rankDelta, int spanDays})? recentDelta({
    int days = 30,
  }) {
    if (points.length < 2) return null;
    final latest = points.last;
    final cutoff = latest.recordedAt.subtract(Duration(days: days));
    NetabaHistoryPoint base = points.first;
    for (var i = points.length - 1; i >= 0; i--) {
      if (!points[i].recordedAt.isAfter(cutoff)) {
        base = points[i];
        break;
      }
    }
    if (identical(base, latest)) return null;
    final span = latest.recordedAt.difference(base.recordedAt).inDays.clamp(1, 9999);
    final rankDiff = (latest.rank > 0 && base.rank > 0)
        ? (base.rank - latest.rank) // positive = rank improved!
        : 0;
    return (
      scoreDelta: latest.score - base.score,
      rankDelta: rankDiff,
      spanDays: span,
    );
  }

  factory NetabaSubjectHistory.fromJson(Map<String, dynamic> json) {
    final rawList = json['history'] as List? ?? const [];
    final pts = <NetabaHistoryPoint>[];
    for (final e in rawList) {
      if (e is Map) {
        final pt = NetabaHistoryPoint.fromJson(Map<String, dynamic>.from(e));
        if (pt.score > 0 && pt.recordedAt.year >= 2008) {
          pts.add(pt);
        }
      }
    }
    pts.sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
    return NetabaSubjectHistory(points: pts);
  }
}

/// Unified parser for Bangumi web URLs & Koma native URIs shared from external apps.
enum KomaDeepLinkKind {
  subject,
  character,
  person,
  user,
  groupTopic,
  subjectTopic,
  group,
  schedule,
  rss,
  animeScene,
}

class KomaDeepLink {
  final KomaDeepLinkKind kind;
  final int id;
  final String slug;
  final bool promptAddFriend;

  const KomaDeepLink({
    required this.kind,
    this.id = 0,
    this.slug = '',
    this.promptAddFriend = false,
  });

  static KomaDeepLink? parse(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return null;

    // Extract first URL from arbitrary shared text (e.g. "推荐你看《芙莉莲》https://bgm.tv/subject/400602")
    final urlMatch = RegExp(
      r'''(?:mubangumi|koma|https?)://[^\s<>"'，。！？、（）【】]+''',
      caseSensitive: false,
    ).firstMatch(trimmed);
    final candidate =
        (urlMatch?.group(0) ?? trimmed).replaceAll(RegExp(r'[)\]},.;!?]+$'), '');
    final uri = Uri.tryParse(candidate);
    if (uri == null) return null;

    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();

    // Native mubangumi:// and koma:// links
    if (scheme == 'mubangumi' || scheme == 'koma') {
      final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      if (host == 'schedule') {
        return const KomaDeepLink(kind: KomaDeepLinkKind.schedule);
      }
      if (host == 'rss') {
        return const KomaDeepLink(kind: KomaDeepLinkKind.rss);
      }
      if (host == 'scene' || host == 'anime-scene') {
        return const KomaDeepLink(kind: KomaDeepLinkKind.animeScene);
      }
      if (host == 'user' && segs.isNotEmpty) {
        return KomaDeepLink(
          kind: KomaDeepLinkKind.user,
          slug: segs.first,
          promptAddFriend: uri.queryParameters['action'] == 'add_friend',
        );
      }
      if (host == 'subject' && segs.isNotEmpty) {
        final id = int.tryParse(segs.first) ?? 0;
        if (id > 0) return KomaDeepLink(kind: KomaDeepLinkKind.subject, id: id);
      }
      if (host == 'character' && segs.isNotEmpty) {
        final id = int.tryParse(segs.first) ?? 0;
        if (id > 0) {
          return KomaDeepLink(kind: KomaDeepLinkKind.character, id: id);
        }
      }
      if (host == 'person' && segs.isNotEmpty) {
        final id = int.tryParse(segs.first) ?? 0;
        if (id > 0) return KomaDeepLink(kind: KomaDeepLinkKind.person, id: id);
      }
      return null;
    }

    if (scheme != 'http' && scheme != 'https') return null;
    const validHosts = {
      'bgm.tv',
      'bangumi.tv',
      'chii.in',
      'www.bgm.tv',
      'www.bangumi.tv',
      'www.chii.in',
      'm.bgm.tv',
      'next.bgm.tv',
    };
    if (!validHosts.contains(host)) return null;

    final path = uri.path;
    final sub = RegExp(r'^/subject/(\d+)/?$').firstMatch(path);
    if (sub != null) {
      return KomaDeepLink(
        kind: KomaDeepLinkKind.subject,
        id: int.parse(sub.group(1)!),
      );
    }
    final ch =
        RegExp(r'^/(?:character|rakuen/topic/crt)/(\d+)/?$').firstMatch(path);
    if (ch != null) {
      return KomaDeepLink(
        kind: KomaDeepLinkKind.character,
        id: int.parse(ch.group(1)!),
      );
    }
    final pr =
        RegExp(r'^/(?:person|rakuen/topic/prsn)/(\d+)/?$').firstMatch(path);
    if (pr != null) {
      return KomaDeepLink(
        kind: KomaDeepLinkKind.person,
        id: int.parse(pr.group(1)!),
      );
    }
    final gTopic = RegExp(r'^/(?:group/topic|rakuen/topic/(?:group|grp))/(\d+)/?$')
        .firstMatch(path);
    if (gTopic != null) {
      return KomaDeepLink(
        kind: KomaDeepLinkKind.groupTopic,
        id: int.parse(gTopic.group(1)!),
      );
    }
    final sTopic =
        RegExp(r'^/(?:subject/topic|rakuen/topic/(?:subject|sbj))/(\d+)/?$')
            .firstMatch(path);
    if (sTopic != null) {
      return KomaDeepLink(
        kind: KomaDeepLinkKind.subjectTopic,
        id: int.parse(sTopic.group(1)!),
      );
    }
    final grp = RegExp(r'^/group/([a-zA-Z0-9_-]+)/?$').firstMatch(path);
    if (grp != null) {
      return KomaDeepLink(kind: KomaDeepLinkKind.group, slug: grp.group(1)!);
    }
    final usr = RegExp(r'^/user/([a-zA-Z0-9_]+)(?:/.*)?$').firstMatch(path);
    if (usr != null) {
      return KomaDeepLink(kind: KomaDeepLinkKind.user, slug: usr.group(1)!);
    }
    return null;
  }
}
