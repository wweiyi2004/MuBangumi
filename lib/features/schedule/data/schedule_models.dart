import '../../../core/models/bangumi_models.dart';

/// Local-only weekly arrangement for a broadcast season.
class SeasonKey {
  const SeasonKey({required this.year, required this.quarter});

  /// quarter: 0 winter(1), 1 spring(4), 2 summer(7), 3 autumn(10)
  final int year;
  final int quarter;

  String get id => '$year-Q$quarter';

  String get label {
    final season = switch (quarter) {
      0 => '冬季',
      1 => '春季',
      2 => '夏季',
      _ => '秋季',
    };
    return '$year $season新番';
  }

  int get startMonth => quarter * 3 + 1;

  SeasonKey get previous => quarter == 0
      ? SeasonKey(year: year - 1, quarter: 3)
      : SeasonKey(year: year, quarter: quarter - 1);

  SeasonKey get next => quarter == 3
      ? SeasonKey(year: year + 1, quarter: 0)
      : SeasonKey(year: year, quarter: quarter + 1);

  factory SeasonKey.current([DateTime? now]) {
    final date = now ?? DateTime.now();
    return SeasonKey(year: date.year, quarter: (date.month - 1) ~/ 3);
  }

  factory SeasonKey.fromId(String raw) {
    final match = RegExp(r'^(\d+)-Q([0-3])$').firstMatch(raw.trim());
    if (match == null) return SeasonKey.current();
    return SeasonKey(
      year: int.parse(match.group(1)!),
      quarter: int.parse(match.group(2)!),
    );
  }

  Map<String, dynamic> toJson() => {'year': year, 'quarter': quarter};

  factory SeasonKey.fromJson(Map<String, dynamic> json) => SeasonKey(
        year: (json['year'] as num?)?.toInt() ?? DateTime.now().year,
        quarter: (json['quarter'] as num?)?.toInt() ?? 0,
      );

  @override
  bool operator ==(Object other) =>
      other is SeasonKey && other.year == year && other.quarter == quarter;

  @override
  int get hashCode => Object.hash(year, quarter);
}

/// weekday: 1=Mon ... 7=Sun (DateTime.weekday). null = 待安排 pool.
class ScheduleItem {
  const ScheduleItem({
    required this.subjectId,
    required this.name,
    this.nameCn = '',
    this.imageUrl = '',
    this.type = 2,
    this.weekday,
    this.sortOrder = 0,
    this.note = '',
    this.episodeCount = 0,
    this.reminderEnabled = false,
    this.reminderHour = 21,
    this.reminderMinute = 0,
  });

  final int subjectId;
  final int type;
  final String name;
  final String nameCn;
  final String imageUrl;
  final int? weekday;
  final int sortOrder;
  final String note;
  final int episodeCount;
  final bool reminderEnabled;
  final int reminderHour;
  final int reminderMinute;

  String get displayName => nameCn.trim().isNotEmpty ? nameCn : name;
  bool get isScheduled => weekday != null && weekday! >= 1 && weekday! <= 7;

  String get reminderTimeLabel =>
      '${reminderHour.toString().padLeft(2, '0')}:${reminderMinute.toString().padLeft(2, '0')}';

  ScheduleItem copyWith({
    int? subjectId,
    int? type,
    String? name,
    String? nameCn,
    String? imageUrl,
    int? weekday,
    bool clearWeekday = false,
    int? sortOrder,
    String? note,
    int? episodeCount,
    bool? reminderEnabled,
    int? reminderHour,
    int? reminderMinute,
  }) =>
      ScheduleItem(
        subjectId: subjectId ?? this.subjectId,
        type: type ?? this.type,
        name: name ?? this.name,
        nameCn: nameCn ?? this.nameCn,
        imageUrl: imageUrl ?? this.imageUrl,
        weekday: clearWeekday ? null : (weekday ?? this.weekday),
        sortOrder: sortOrder ?? this.sortOrder,
        note: note ?? this.note,
        episodeCount: episodeCount ?? this.episodeCount,
        reminderEnabled: reminderEnabled ?? this.reminderEnabled,
        reminderHour: reminderHour ?? this.reminderHour,
        reminderMinute: reminderMinute ?? this.reminderMinute,
      );

  factory ScheduleItem.fromBgmSubject(
    BgmSubject subject, {
    int? weekday,
    int sortOrder = 0,
  }) =>
      ScheduleItem(
        subjectId: subject.id,
        type: subject.type,
        name: subject.name,
        nameCn: subject.nameCn,
        imageUrl: subject.images.card,
        weekday: weekday ?? (subject.weekday >= 1 && subject.weekday <= 7 ? subject.weekday : null),
        sortOrder: sortOrder,
        episodeCount: subject.eps,
      );

  Map<String, dynamic> toJson() => {
        'subjectId': subjectId,
        'type': type,
        'name': name,
        'nameCn': nameCn,
        'imageUrl': imageUrl,
        'weekday': weekday,
        'sortOrder': sortOrder,
        'note': note,
        'episodeCount': episodeCount,
        'reminderEnabled': reminderEnabled,
        'reminderHour': reminderHour,
        'reminderMinute': reminderMinute,
      };

  factory ScheduleItem.fromJson(Map<String, dynamic> json) => ScheduleItem(
        subjectId: (json['subjectId'] as num?)?.toInt() ?? 0,
        type: (json['type'] as num?)?.toInt() ?? 2,
        name: json['name']?.toString() ?? '',
        nameCn: json['nameCn']?.toString() ?? '',
        imageUrl: json['imageUrl']?.toString() ?? '',
        weekday: (json['weekday'] as num?)?.toInt(),
        sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
        note: json['note']?.toString() ?? '',
        episodeCount: (json['episodeCount'] as num?)?.toInt() ?? 0,
        reminderEnabled: json['reminderEnabled'] == true,
        reminderHour: ((json['reminderHour'] as num?)?.toInt() ?? 21).clamp(0, 23),
        reminderMinute: ((json['reminderMinute'] as num?)?.toInt() ?? 0).clamp(0, 59),
      );

  factory ScheduleItem.fromRow(Map<String, Object?> row) => ScheduleItem(
        subjectId: (row['subject_id'] as num?)?.toInt() ?? 0,
        type: (row['type'] as num?)?.toInt() ?? 2,
        name: row['name']?.toString() ?? '',
        nameCn: row['name_cn']?.toString() ?? '',
        imageUrl: row['image_url']?.toString() ?? '',
        weekday: (row['weekday'] as num?)?.toInt(),
        sortOrder: (row['sort_order'] as num?)?.toInt() ?? 0,
        note: row['note']?.toString() ?? '',
        episodeCount: (row['episode_count'] as num?)?.toInt() ?? 0,
        reminderEnabled: (row['reminder_enabled'] as num?)?.toInt() == 1,
        reminderHour: ((row['reminder_hour'] as num?)?.toInt() ?? 21).clamp(0, 23),
        reminderMinute: ((row['reminder_minute'] as num?)?.toInt() ?? 0).clamp(0, 59),
      );

  Map<String, Object?> toRow(String seasonKey) => {
        'season_key': seasonKey,
        'subject_id': subjectId,
        'type': type,
        'name': name,
        'name_cn': nameCn,
        'image_url': imageUrl,
        'weekday': weekday,
        'sort_order': sortOrder,
        'note': note,
        'episode_count': episodeCount,
        'reminder_enabled': reminderEnabled ? 1 : 0,
        'reminder_hour': reminderHour,
        'reminder_minute': reminderMinute,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      };
}

class SeasonSchedule {
  const SeasonSchedule({required this.season, this.items = const []});

  final SeasonKey season;
  final List<ScheduleItem> items;

  List<ScheduleItem> get unscheduled =>
      items.where((i) => !i.isScheduled).toList()
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

  List<ScheduleItem> itemsOn(int weekday) =>
      items.where((i) => i.weekday == weekday).toList()
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

  bool containsSubject(int subjectId) =>
      items.any((i) => i.subjectId == subjectId);

  Map<String, dynamic> toJson() => {
        'season': season.toJson(),
        'items': [for (final item in items) item.toJson()],
      };
}

String weekdayLabel(int? weekday) => switch (weekday) {
      DateTime.monday => '周一',
      DateTime.tuesday => '周二',
      DateTime.wednesday => '周三',
      DateTime.thursday => '周四',
      DateTime.friday => '周五',
      DateTime.saturday => '周六',
      DateTime.sunday => '周日',
      _ => '待安排',
    };

String weekdayShortLabel(int? weekday) => switch (weekday) {
      DateTime.monday => '一',
      DateTime.tuesday => '二',
      DateTime.wednesday => '三',
      DateTime.thursday => '四',
      DateTime.friday => '五',
      DateTime.saturday => '六',
      DateTime.sunday => '日',
      _ => '待',
    };
