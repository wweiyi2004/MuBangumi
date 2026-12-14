import '../../../models/bangumi_models.dart';
import '../domain/anime_scene_match.dart';

typedef SearchAnimeSubjects = Future<List<Subject>> Function(String title);

const reliableSceneSimilarity = .90;

List<AnimeSceneMatch> sceneCandidates(
  Iterable<AnimeSceneMatch> matches, {
  bool includeWeak = false,
}) {
  final sorted =
      matches
          .where(
            (match) =>
                includeWeak || match.similarity >= reliableSceneSimilarity,
          )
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
    candidates.first.similarity >= .95 &&
    (candidates.length == 1 ||
        candidates.first.similarity - candidates[1].similarity >= .03 - 1e-9);

class SceneSubjectLookup {
  const SceneSubjectLookup(this.candidates, {this.exact});

  final List<Subject> candidates;
  final Subject? exact;

  static Future<SceneSubjectLookup> find(
    AnimeSceneMatch match,
    SearchAnimeSubjects search,
  ) async {
    final native = _titleKey(match.nativeTitle);
    final aliases = match.aliases
        .map(_titleKey)
        .where((s) => s.isNotEmpty)
        .toSet();
    final keywords = [
      if (native.isNotEmpty) match.nativeTitle,
      ...match.aliases.take(3),
    ];
    final found = <int, Subject>{};
    final tried = <String>{};
    for (final keyword in keywords) {
      if (!tried.add(_titleKey(keyword))) continue;
      for (final subject in await search(keyword)) {
        if (subject.type == SubjectType.anime && subject.id > 0) {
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
        // Alias queries can surface alternate entries but never authorize a jump.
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

  static bool _dateFits(AnimeSceneMatch match, Subject subject) {
    final date = DateTime.tryParse(subject.date);
    final year = date?.year ?? int.tryParse(subject.date.split('-').first);
    return (match.releaseYear == null ||
            year == null ||
            year == match.releaseYear) &&
        (match.releaseMonth == null ||
            date == null ||
            date.month == match.releaseMonth);
  }

  // Keep punctuation: for some series, '?' versus '??' is the season marker.
  static String _titleKey(String value) => String.fromCharCodes(
    value.runes.map(
      (code) => code >= 0xff01 && code <= 0xff5e ? code - 0xfee0 : code,
    ),
  ).replaceAll(RegExp(r'\s+'), '').toLowerCase();
}
