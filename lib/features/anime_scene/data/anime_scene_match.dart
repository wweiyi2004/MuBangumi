import '../../../core/models/bangumi_models.dart';

Map<String, dynamic> _asMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const {};

List<dynamic> _asList(Object? value) => value is List ? value : const [];

String _asString(Object? value) => value?.toString().trim() ?? '';

int _asInt(Object? value) => switch (value) {
      int v => v,
      num v => v.toInt(),
      String s => int.tryParse(s) ?? 0,
      _ => 0,
    };

class AnimeSceneMatch {
  const AnimeSceneMatch({
    required this.anilistId,
    required this.nativeTitle,
    required this.aliases,
    required this.similarity,
    required this.seconds,
    this.releaseYear,
    this.releaseMonth,
    this.episodeStart,
    this.episodeEnd,
    this.preview,
    this.approximateTime = false,
    this.sourceFile = '',
  });

  final int anilistId;
  final String nativeTitle;
  final List<String> aliases;
  final int? releaseYear;
  final int? releaseMonth;
  final double similarity;
  final double? seconds;
  final bool approximateTime;
  final double? episodeStart;
  final double? episodeEnd;
  final Uri? preview;
  final String sourceFile;

  String get title => nativeTitle.isNotEmpty
      ? nativeTitle
      : (aliases.isNotEmpty ? aliases.first : 'AniList #$anilistId');

  double? get singleEpisode => episodeStart == episodeEnd ? episodeStart : null;

  String? get episodeLabel {
    final start = episodeStart;
    final end = episodeEnd;
    if (start == null || end == null) return null;
    String number(double v) =>
        v == v.truncateToDouble() ? v.toInt().toString() : v.toString();
    return start == end
        ? '第 ${number(start)} 集'
        : '第 ${number(start)}–${number(end)} 集';
  }

  String? get timeLabel {
    final secs = seconds;
    if (secs == null) return null;
    final dur = Duration(seconds: secs.floor());
    final h = dur.inHours;
    final m = dur.inMinutes.remainder(60);
    final s = dur.inSeconds.remainder(60).toString().padLeft(2, '0');
    final clock = h > 0 ? '$h 小时 $m 分 $s 秒' : '$m 分 $s 秒';
    if (episodeStart != episodeEnd) {
      return '合集片源 ${approximateTime ? '约 ' : ''}$clock';
    }
    return approximateTime ? '约 $clock' : clock;
  }

  String get similarityLabel => '${(similarity * 100).toStringAsFixed(1)}%';

  bool isSameScene(AnimeSceneMatch other) {
    if (anilistId != other.anilistId ||
        episodeStart != other.episodeStart ||
        episodeEnd != other.episodeEnd ||
        seconds == null ||
        other.seconds == null) {
      return false;
    }
    if (singleEpisode == null &&
        (sourceFile.isEmpty || sourceFile != other.sourceFile)) {
      return false;
    }
    return (seconds! - other.seconds!).abs() <= 5;
  }

  static AnimeSceneMatch? fromJson(Map<String, dynamic> json) {
    final anilist = json['anilist'];
    final media = _asMap(anilist);
    final id = _number(media['id'] ?? anilist);
    final similarity = _number(json['similarity']);
    if (id == null ||
        id < 1 ||
        id != id.truncateToDouble() ||
        similarity == null ||
        similarity < 0 ||
        similarity > 1) {
      return null;
    }

    final titles = _asMap(media['title']);
    final nativeTitle = _asString(titles['native']);
    final aliases = {
      for (final value in [
        titles['chinese'],
        titles['romaji'],
        titles['english'],
        ..._asList(media['synonyms']),
        ..._asList(media['synonyms_chinese']),
      ])
        if (value is String &&
            value.trim().isNotEmpty &&
            value.trim() != nativeTitle)
          value.trim(),
    };
    final date = _asMap(media['startDate']);
    final year = _asInt(date['year'] ?? media['seasonYear']);
    final month = _asInt(date['month']);
    var start = _episodeNumber(json['episode_start']);
    var end = _episodeNumber(json['episode_end']);
    if (!json.containsKey('episode_start') &&
        !json.containsKey('episode_end')) {
      final legacy = json['episode'];
      if (legacy is List && legacy.isNotEmpty) {
        final eps = legacy.map(_episodeNumber).whereType<double>().toList()
          ..sort();
        if (eps.length == legacy.length) {
          start = eps.first;
          end = eps.last;
        }
      } else {
        start = end = _episodeNumber(legacy);
      }
    }
    if (start == null || end == null || end < start) start = end = null;

    final at = _timestamp(json['at']);
    final image = Uri.tryParse(_asString(json['image']));
    return AnimeSceneMatch(
      anilistId: id.toInt(),
      nativeTitle: nativeTitle,
      aliases: List.unmodifiable(aliases),
      releaseYear: year > 0 ? year : null,
      releaseMonth: month >= 1 && month <= 12 ? month : null,
      similarity: similarity,
      seconds: at ?? _timestamp(json['from']),
      approximateTime: at == null,
      episodeStart: start,
      episodeEnd: end,
      preview: image != null &&
              image.scheme == 'https' &&
              image.host == 'api.trace.moe' &&
              image.userInfo.isEmpty &&
              image.port == 443 &&
              image.path.startsWith('/image/')
          ? image
          : null,
      sourceFile: _asString(json['filename']),
    );
  }

  static double? _timestamp(Object? value) {
    final secs = _number(value);
    return secs != null && secs >= 0 ? secs : null;
  }

  static double? _episodeNumber(Object? value) {
    final numVal = _number(value);
    return numVal != null && numVal > 0 ? numVal : null;
  }

  static double? _number(Object? value) {
    final number = switch (value) {
      num n => n.toDouble(),
      String s => double.tryParse(s),
      _ => null,
    };
    return number?.isFinite == true ? number : null;
  }
}

typedef SearchAnimeSubjects = Future<List<BgmSubject>> Function(String title);

const reliableSceneSimilarity = 0.90;

List<AnimeSceneMatch> sceneCandidates(
  Iterable<AnimeSceneMatch> matches, {
  bool includeWeak = false,
}) {
  final sorted = matches
      .where((m) => includeWeak || m.similarity >= reliableSceneSimilarity)
      .toList()
    ..sort((a, b) => b.similarity.compareTo(a.similarity));
  final candidates = <AnimeSceneMatch>[];
  for (final match in sorted) {
    if (!candidates.any(match.isSameScene)) candidates.add(match);
    if (includeWeak && candidates.length == 3) break;
  }
  return candidates;
}

bool isClearScene(List<AnimeSceneMatch> candidates) =>
    candidates.isNotEmpty &&
    candidates.first.similarity >= 0.95 &&
    (candidates.length == 1 ||
        candidates.first.similarity - candidates[1].similarity >= 0.03 - 1e-9);

class SceneSubjectLookup {
  const SceneSubjectLookup(this.candidates, {this.exact});

  final List<BgmSubject> candidates;
  final BgmSubject? exact;

  static Future<SceneSubjectLookup> find(
    AnimeSceneMatch match,
    SearchAnimeSubjects search,
  ) async {
    final native = _titleKey(match.nativeTitle);
    final aliases =
        match.aliases.map(_titleKey).where((s) => s.isNotEmpty).toSet();
    final keywords = [
      if (native.isNotEmpty) match.nativeTitle,
      ...match.aliases.take(3),
    ];
    final found = <int, BgmSubject>{};
    final tried = <String>{};
    for (final keyword in keywords) {
      if (!tried.add(_titleKey(keyword))) continue;
      for (final subject in await search(keyword)) {
        if (subject.type == 2 && subject.id > 0) {
          found[subject.id] = subject;
        }
      }
      final matchingNative = found.values
          .where(
            (subject) =>
                native.isNotEmpty &&
                _titleKey(subject.name) == native &&
                _dateFits(match, subject),
          )
          .toList();
      if (matchingNative.isNotEmpty) {
        return SceneSubjectLookup(
          matchingNative,
          exact: tried.length == 1 && matchingNative.length == 1
              ? matchingNative.single
              : null,
        );
      }
    }
    final matchingAliases = found.values
        .where(
          (subject) =>
              _dateFits(match, subject) &&
              (aliases.contains(_titleKey(subject.name)) ||
                  aliases.contains(_titleKey(subject.nameCn)) ||
                  (native.isNotEmpty && _titleKey(subject.nameCn) == native)),
        )
        .toList();
    final suggested = {...matchingAliases};
    for (final subject in found.values) {
      if (native.isNotEmpty && _titleKey(subject.name) == native) {
        suggested.add(subject);
      }
    }
    return SceneSubjectLookup(suggested.toList());
  }

  static bool _dateFits(AnimeSceneMatch match, BgmSubject subject) {
    final date = DateTime.tryParse(subject.airdate);
    final year = date?.year ?? int.tryParse(subject.airdate.split('-').first);
    return (match.releaseYear == null ||
            year == null ||
            year == match.releaseYear) &&
        (match.releaseMonth == null ||
            date == null ||
            date.month == match.releaseMonth);
  }

  static String _titleKey(String value) => String.fromCharCodes(
        value.runes.map(
          (code) => code >= 0xff01 && code <= 0xff5e ? code - 0xfee0 : code,
        ),
      ).replaceAll(RegExp(r'\s+'), '').toLowerCase();
}
