import '../../../core/json_parse.dart';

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
      : aliases.firstOrNull ?? 'AniList #$anilistId';

  double? get singleEpisode => episodeStart == episodeEnd ? episodeStart : null;

  String? get episodeLabel {
    final start = episodeStart;
    final end = episodeEnd;
    if (start == null || end == null) return null;
    String number(double value) => value == value.truncateToDouble()
        ? value.toInt().toString()
        : value.toString();
    return start == end
        ? '第 ${number(start)} 集'
        : '第 ${number(start)}–${number(end)} 集';
  }

  String? get timeLabel {
    final seconds = this.seconds;
    if (seconds == null) return null;
    final time = Duration(seconds: seconds.floor());
    final hours = time.inHours;
    final minutes = time.inMinutes.remainder(60);
    final remainder = time.inSeconds.remainder(60).toString().padLeft(2, '0');
    final clock = hours > 0
        ? '$hours 小时 $minutes 分 $remainder 秒'
        : '$minutes 分 $remainder 秒';
    if (episodeStart != episodeEnd) {
      return '合集片源 ${approximateTime ? '约 ' : ''}$clock';
    }
    return approximateTime ? '约 $clock' : clock;
  }

  String get similarityLabel => '${(similarity * 100).toStringAsFixed(1)}%';

  // Nearby frames of the same scene often appear several times in a response.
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
    final media = jsonMap(anilist);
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

    final titles = jsonMap(media['title']);
    final nativeTitle = jsonString(titles['native']);
    final aliases = {
      for (final value in [
        titles['chinese'],
        titles['romaji'],
        titles['english'],
        ...jsonList(media['synonyms']),
        ...jsonList(media['synonyms_chinese']),
      ])
        if (value is String &&
            value.trim().isNotEmpty &&
            value.trim() != nativeTitle)
          value.trim(),
    };
    final date = jsonMap(media['startDate']);
    final year = jsonInt(date['year'] ?? media['seasonYear']);
    final month = jsonInt(date['month']);
    var start = _episodeNumber(json['episode_start']);
    var end = _episodeNumber(json['episode_end']);
    // Older responses only had the filename-derived episode field.
    if (!json.containsKey('episode_start') &&
        !json.containsKey('episode_end')) {
      final legacy = json['episode'];
      if (legacy is List && legacy.isNotEmpty) {
        final episodes = legacy.map(_episodeNumber).whereType<double>().toList()
          ..sort();
        if (episodes.length == legacy.length) {
          start = episodes.first;
          end = episodes.last;
        }
      } else {
        start = end = _episodeNumber(legacy);
      }
    }
    if (start == null || end == null || end < start) start = end = null;

    final at = _timestamp(json['at']);
    final image = Uri.tryParse(jsonString(json['image']));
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
      preview:
          image != null &&
              image.scheme == 'https' &&
              image.host == 'api.trace.moe' &&
              image.userInfo.isEmpty &&
              image.port == 443 &&
              image.path.startsWith('/image/')
          ? image
          : null,
      sourceFile: jsonString(json['filename']),
    );
  }

  static double? _timestamp(Object? value) {
    final seconds = _number(value);
    return seconds != null && seconds >= 0 ? seconds : null;
  }

  static double? _episodeNumber(Object? value) {
    final number = _number(value);
    return number != null && number > 0 ? number : null;
  }

  static double? _number(Object? value) {
    final number = switch (value) {
      num number => number.toDouble(),
      String text => double.tryParse(text),
      _ => null,
    };
    return number?.isFinite == true ? number : null;
  }
}
