import '../../../models/bangumi_models.dart';

// The enum member names are stored in library preferences.
enum LibraryProgressFilter { all, notStarted, inProgress, completed }

enum LibrarySort { updated, title, rating, progress }

typedef LibraryFilterQuery = ({
  SubjectType? subjectType,
  CollectionType? collectionType,
  String keyword,
  int minimumRating,
  LibraryProgressFilter progress,
  LibrarySort sort,
});

String normalizeLibraryKeyword(String query) => query.trim().toLowerCase();

int countLibrarySubjects(List<UserCollection> collections, SubjectType? type) =>
    collections
        .where((item) => type == null || item.subject.type == type)
        .length;

List<UserCollection> filterLibraryCollections(
  List<UserCollection> collections,
  LibraryFilterQuery query,
) {
  final items = collections.where((item) {
    final matchSubject =
        query.subjectType == null || item.subject.type == query.subjectType;
    final matchType =
        query.collectionType == null || item.type == query.collectionType;
    final matchQuery =
        query.keyword.isEmpty ||
        item.subject.name.toLowerCase().contains(query.keyword) ||
        item.subject.nameCn.toLowerCase().contains(query.keyword);
    final matchRating = item.rate >= query.minimumRating;
    return matchSubject &&
        matchType &&
        matchQuery &&
        matchRating &&
        _matchesProgress(item, query.progress);
  }).toList();
  _sortItems(items, query.sort);
  return items;
}

bool _matchesProgress(UserCollection item, LibraryProgressFilter progress) {
  if (progress == LibraryProgressFilter.all) return true;
  final type = item.subject.type;
  if (type.hasEpisodes) {
    final watched = item.episodeStatus;
    final total = item.subject.episodeCount;
    return switch (progress) {
      LibraryProgressFilter.all => true,
      LibraryProgressFilter.notStarted => watched == 0,
      LibraryProgressFilter.inProgress =>
        watched > 0 && (total == 0 || watched < total),
      LibraryProgressFilter.completed => total > 0 && watched >= total,
    };
  }
  if (type.hasVolumes) {
    final read = item.volumeStatus;
    final total = item.subject.volumeCount;
    return switch (progress) {
      LibraryProgressFilter.all => true,
      LibraryProgressFilter.notStarted => read == 0,
      LibraryProgressFilter.inProgress =>
        read > 0 && (total == 0 || read < total),
      LibraryProgressFilter.completed => total > 0 && read >= total,
    };
  }
  return progress == LibraryProgressFilter.all;
}

void _sortItems(List<UserCollection> items, LibrarySort sort) {
  switch (sort) {
    case LibrarySort.updated:
      items.sort((a, b) {
        final aTime = a.updatedAt?.microsecondsSinceEpoch ?? 0;
        final bTime = b.updatedAt?.microsecondsSinceEpoch ?? 0;
        return bTime.compareTo(aTime);
      });
    case LibrarySort.title:
      items.sort(
        (a, b) => a.subject.displayName.compareTo(b.subject.displayName),
      );
    case LibrarySort.rating:
      items.sort((a, b) => b.rate.compareTo(a.rate));
    case LibrarySort.progress:
      items.sort((a, b) => _progressValue(b).compareTo(_progressValue(a)));
  }
}

double _progressValue(UserCollection item) {
  if (item.subject.type.hasEpisodes) {
    final total = item.subject.episodeCount;
    return total > 0
        ? item.episodeStatus / total
        : item.episodeStatus.toDouble();
  }
  if (item.subject.type.hasVolumes) {
    final total = item.subject.volumeCount;
    return total > 0 ? item.volumeStatus / total : item.volumeStatus.toDouble();
  }
  return 0;
}

int libraryActiveFilterCount(
  LibraryProgressFilter progress,
  LibrarySort sort,
  int minimumRating,
) =>
    (progress == LibraryProgressFilter.all ? 0 : 1) +
    (sort == LibrarySort.updated ? 0 : 1) +
    (minimumRating == 0 ? 0 : 1);

String libraryStatusLabel(CollectionType type, SubjectType? subjectType) =>
    subjectType != null
    ? type.labelFor(subjectType)
    : switch (type) {
        CollectionType.wish => '计划中',
        CollectionType.doing => '进行中',
        CollectionType.done => '已完成',
        CollectionType.onHold => '搁置',
        CollectionType.dropped => '抛弃',
      };

String libraryProgressLabel(LibraryProgressFilter value) => switch (value) {
  LibraryProgressFilter.all => '不限',
  LibraryProgressFilter.notStarted => '尚未开始',
  LibraryProgressFilter.inProgress => '进行中',
  LibraryProgressFilter.completed => '已完成',
};

String librarySortLabel(LibrarySort value) => switch (value) {
  LibrarySort.updated => '最近更新',
  LibrarySort.title => '按标题',
  LibrarySort.rating => '按我的评分',
  LibrarySort.progress => '按完成度',
};
