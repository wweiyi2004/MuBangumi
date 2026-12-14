import '../../../models/bangumi_models.dart';
import '../../../models/subject_search_filter.dart';
import 'discover_query.dart';

/// Applied filters. The sheet keeps its draft locally until the user confirms.
class DiscoverFilters {
  DiscoverFilters({
    required this.browseYear,
    required this.browseQuarter,
    this.browseSort = 'rank',
    this.searchMode = false,
    this.searchSort = 'match',
    this.minimumRating = 0,
    this.ratingExclusive = false,
    this.startYear = 0,
    this.endYear = 0,
    this.hideCollected = false,
    List<String> metaTags = const [],
    this.tag = '',
  }) : metaTags = List.unmodifiable(metaTags);

  final int browseYear, browseQuarter, startYear, endYear;
  final String browseSort, searchSort, tag;
  final bool searchMode, ratingExclusive, hideCollected;
  final double minimumRating;
  final List<String> metaTags;

  factory DiscoverFilters.current(DateTime now, {String tag = ''}) =>
      DiscoverFilters(
        browseYear: now.year,
        browseQuarter: (now.month - 1) ~/ 3,
        tag: tag.trim(),
      );

  // Leaving search restores the previous chart, including its year and sort.
  DiscoverFilters clearSearch() => DiscoverFilters(
    browseYear: browseYear,
    browseQuarter: browseQuarter,
    browseSort: browseSort,
  );

  DiscoverQueryMode modeFor(DiscoverSearchTarget target, String keyword) =>
      resolveDiscoverQueryMode(
        target: target,
        keyword: keyword,
        tag: tag,
        metaTags: metaTags,
        filterSearch: searchMode,
      );

  DiscoverQuery queryFor({
    required DiscoverSearchTarget target,
    required SubjectType subjectType,
    required String keyword,
  }) => DiscoverQuery(
    target: target,
    keyword: keyword.trim(),
    tag: tag,
    metaTags: metaTags,
    filterSearch: searchMode,
    subjectType: subjectType,
    browseYear: browseYear,
    browseQuarter: browseQuarter,
    browseSort: browseSort,
    searchSort: searchSort,
    minimumRating: minimumRating,
    ratingExclusive: ratingExclusive,
    startYear: startYear,
    endYear: endYear,
  );

  int activeCount(DiscoverQueryMode mode, SubjectType type, DateTime now) {
    if (mode == DiscoverQueryMode.browse) {
      if (supportsSeasonalBrowse(type)) {
        return browseYear != now.year || browseQuarter != (now.month - 1) ~/ 3
            ? 1
            : 0;
      }
      return (browseYear != now.year ? 1 : 0) + (browseSort != 'rank' ? 1 : 0);
    }
    if (mode != DiscoverQueryMode.subjectSearch) return 0;
    var count = metaTags.length;
    if (searchSort != 'match') count++;
    if (minimumRating > 0 || ratingExclusive) count++;
    if (startYear > 0 || endYear > 0) count++;
    if (hideCollected) count++;
    if (tag.trim().isNotEmpty) count++;
    return count;
  }

  // Collection membership is local to the account, never a server filter.
  List<Subject> filterResults(
    List<Subject> subjects, {
    required bool Function(int) isCollected,
  }) {
    final numeric = SubjectSearchFilter(
      minimumRating: minimumRating,
      ratingExclusive: ratingExclusive,
      startYear: startYear,
      endYear: endYear,
    );
    return [
      for (final subject in subjects)
        if (numeric.permits(subject) &&
            (!hideCollected || !isCollected(subject.id)))
          subject,
    ];
  }
}
