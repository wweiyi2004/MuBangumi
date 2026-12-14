import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/features/discover/domain/discover_filters.dart';
import 'package:mubangumi/features/discover/domain/discover_query.dart';
import 'package:mubangumi/models/bangumi_models.dart';

void main() {
  final now = DateTime(2026, 4, 1);
  const subject = DiscoverSearchTarget.subject;

  test(
    'seasonal dates count as one filter, annual sorting counts separately',
    () {
      final current = DiscoverFilters.current(now);
      expect(current.browseQuarter, 1);
      expect(
        current.activeCount(DiscoverQueryMode.browse, SubjectType.anime, now),
        0,
      );
      final old = DiscoverFilters(
        browseYear: 2024,
        browseQuarter: 3,
        browseSort: 'date',
      );
      expect(
        old.activeCount(DiscoverQueryMode.browse, SubjectType.real, now),
        1,
      );
      expect(
        old.activeCount(DiscoverQueryMode.browse, SubjectType.book, now),
        2,
      );
      expect(
        old.activeCount(
          DiscoverQueryMode.characterSearch,
          SubjectType.book,
          now,
        ),
        0,
      );
    },
  );

  test(
    'search filters are immutable and resetting them restores the chart',
    () {
      final tags = ['A', 'B'];
      final applied = DiscoverFilters(
        browseYear: 2021,
        browseQuarter: 2,
        browseSort: 'date',
        metaTags: tags,
        ratingExclusive: true,
        startYear: 2019,
        endYear: 2022,
        hideCollected: true,
      );
      tags.clear();
      final request = applied.queryFor(
        target: subject,
        subjectType: SubjectType.book,
        keyword: '  ',
      );
      expect(request.mode, DiscoverQueryMode.subjectSearch);
      expect(request.metaTags, ['A', 'B']);
      expect(applied.activeCount(request.mode, SubjectType.book, now), 5);
      final reset = applied.clearSearch();
      expect(reset.modeFor(subject, ''), DiscoverQueryMode.browse);
      expect(reset.modeFor(subject, 'abc'), DiscoverQueryMode.subjectSearch);
      expect(
        (reset.browseYear, reset.browseQuarter, reset.browseSort),
        (2021, 2, 'date'),
      );
      expect(reset.hideCollected, isFalse);
      expect(
        reset.activeCount(
          DiscoverQueryMode.subjectSearch,
          SubjectType.book,
          now,
        ),
        0,
      );
    },
  );

  test('tag entry and empty-keyword filter searches both open search mode', () {
    for (final filters in [
      DiscoverFilters.current(now, tag: ' test '),
      DiscoverFilters(browseYear: 2026, browseQuarter: 1, searchMode: true),
    ]) {
      expect(filters.modeFor(subject, ''), DiscoverQueryMode.subjectSearch);
      expect(
        filters.modeFor(DiscoverSearchTarget.person, ''),
        DiscoverQueryMode.personPrompt,
      );
    }
  });
}
