import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/features/collection/domain/library_filtering.dart';
import 'package:mubangumi/models/bangumi_models.dart';

void main() {
  test('library preferences keep their persisted enum member names', () {
    expect(LibraryProgressFilter.values.map((value) => value.name), [
      'all',
      'notStarted',
      'inProgress',
      'completed',
    ]);
    expect(LibrarySort.values.map((value) => value.name), [
      'updated',
      'title',
      'rating',
      'progress',
    ]);
    expect(
      libraryActiveFilterCount(
        LibraryProgressFilter.all,
        LibrarySort.updated,
        0,
      ),
      0,
    );
    expect(
      libraryActiveFilterCount(
        LibraryProgressFilter.completed,
        LibrarySort.rating,
        8,
      ),
      3,
    );
    expect(libraryStatusLabel(CollectionType.doing, null), '进行中');
    expect(libraryStatusLabel(CollectionType.doing, SubjectType.book), '在读');
  });

  test('title search composes with type, status, score and progress', () {
    final source = [
      _item(1, name: 'Star story', watched: 4, total: 4),
      _item(2, nameCn: 'STAR 时间', watched: 5, total: 4),
      _item(3, type: SubjectType.book, name: 'Star'),
      _item(4, name: 'Star', watched: 3, total: 4),
      _item(5, name: 'Star', watched: 4, total: 4, status: CollectionType.done),
      _item(6, name: 'Star', watched: 4, total: 4, rating: 7),
      _item(7, name: 'Other', watched: 4, total: 4),
    ];
    expect(
      _ids(
        filterLibraryCollections(source, (
          subjectType: SubjectType.anime,
          collectionType: CollectionType.doing,
          keyword: normalizeLibraryKeyword('  sTaR '),
          minimumRating: 8,
          progress: LibraryProgressFilter.completed,
          sort: LibrarySort.title,
        )),
      ),
      [2, 1],
    );
    expect(countLibrarySubjects(source, SubjectType.anime), 6);
    expect(countLibrarySubjects(source, null), 7);
    expect(_ids(source), [1, 2, 3, 4, 5, 6, 7]);
  });

  test(
    'progress uses episode or volume totals and treats unknown totals as ongoing',
    () {
      final source = [
        _item(1),
        _item(2, type: SubjectType.real, watched: 2),
        _item(3, watched: 3, total: 4),
        _item(4, watched: 4, total: 4),
        _item(5, type: SubjectType.book, read: 1, volumes: 2),
        _item(6, type: SubjectType.book, read: 3, volumes: 2),
        _item(7, type: SubjectType.game, watched: 8, total: 8, read: 7),
        _item(8, type: SubjectType.book, read: 2),
      ];
      List<int> matching(LibraryProgressFilter progress) =>
          _ids(filterLibraryCollections(source, _query(progress: progress)));
      expect(matching(LibraryProgressFilter.notStarted), [1]);
      expect(matching(LibraryProgressFilter.inProgress), [2, 3, 5, 8]);
      expect(matching(LibraryProgressFilter.completed), [4, 6]);
      expect(matching(LibraryProgressFilter.all), _ids(source));
    },
  );

  test('sorting keeps the date, title, rating and progress comparisons', () {
    final source = [
      _item(
        1,
        name: 'z',
        date: DateTime.fromMicrosecondsSinceEpoch(-1),
        rating: 9,
        watched: 1,
        total: 2,
      ),
      _item(2, name: 'A', rating: 7, watched: 3),
      _item(
        3,
        type: SubjectType.book,
        name: 'm',
        date: DateTime.fromMicrosecondsSinceEpoch(1),
        rating: 8,
        read: 1,
        volumes: 1,
      ),
    ];
    List<int> sorted(LibrarySort sort) =>
        _ids(filterLibraryCollections(source, _query(sort: sort)));
    expect(sorted(LibrarySort.updated), [3, 2, 1]);
    expect(sorted(LibrarySort.title), [2, 3, 1]);
    expect(sorted(LibrarySort.rating), [1, 3, 2]);
    expect(sorted(LibrarySort.progress), [2, 3, 1]);
    expect(_ids(source), [1, 2, 3]);
  });
}

LibraryFilterQuery _query({
  LibraryProgressFilter progress = LibraryProgressFilter.all,
  LibrarySort sort = LibrarySort.title,
}) => (
  subjectType: null,
  collectionType: null,
  keyword: '',
  minimumRating: 0,
  progress: progress,
  sort: sort,
);

List<int> _ids(List<UserCollection> items) =>
    items.map((item) => item.subjectId).toList();

UserCollection _item(
  int id, {
  SubjectType type = SubjectType.anime,
  CollectionType status = CollectionType.doing,
  String? name,
  String nameCn = '',
  int rating = 8,
  int watched = 0,
  int total = 0,
  int read = 0,
  int volumes = 0,
  DateTime? date,
}) => UserCollection(
  subjectId: id,
  type: status,
  rate: rating,
  episodeStatus: watched,
  volumeStatus: read,
  updatedAt: date,
  subject: Subject.fromJson({
    'id': id,
    'name': name ?? '$id',
    'name_cn': nameCn,
    'type': type.value,
    'eps': total,
    'volumes': volumes,
  }),
);
