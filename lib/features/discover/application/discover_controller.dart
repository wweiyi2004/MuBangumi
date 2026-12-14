import 'dart:async';

import '../../../core/json_parse.dart';
import '../../../core/network/bangumi_api.dart';
import '../../../core/network/bangumi_support.dart';
import '../../../core/storage/snapshot_cache.dart';
import '../../../models/bangumi_models.dart';
import '../domain/discover_query.dart';

/// Owns pagination, stale-result guards and cache hydration without widgets or
/// Riverpod. The page owns input/debounce/navigation and observes these results.
class DiscoverController {
  DiscoverController({
    required this._api,
    required this._cache,
    required this._query,
    required this.onChanged,
  });

  static const _pageSize = 24;

  final BangumiApi _api;
  final SnapshotCache _cache;
  final void Function() onChanged;
  DiscoverQuery _query;
  bool _disposed = false;
  List<Subject> _subjects = const [];
  List<CharacterDetail> _characters = const [];
  List<PersonDetail> _persons = const [];
  bool _loading = false;
  bool _refreshing = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;
  String? _pageError;
  int _requestId = 0;
  int _offset = 0;
  int _lastSuccessfulBrowseRequest = -1;

  bool get mounted => !_disposed;
  List<Subject> get subjects => _subjects;
  List<CharacterDetail> get characters => _characters;
  List<PersonDetail> get persons => _persons;
  bool get loading => _loading;
  bool get refreshing => _refreshing;
  bool get loadingMore => _loadingMore;
  bool get hasMore => _hasMore;
  String? get error => _error;
  String? get pageError => _pageError;

  void _update(void Function() change) {
    change();
    if (mounted) onChanged();
  }

  void dispose() {
    _disposed = true;
    _requestId++;
  }

  void clearError() => _error = null;

  void clearSubjects() {
    _subjects = const [];
    _loading = false;
  }

  String get _browseCacheKey => SnapshotCache.discoverBrowseKey(
    type: _query.subjectType,
    year: _query.browseYear,
    quarter: _query.browseQuarter,
    sort: _query.browseSort,
    supportsSeason: _query.supportsSeason,
  );

  Future<void> start(DiscoverQuery query) {
    if (!mounted) return Future.value();
    _query = query;
    final result = _runCurrentQuery();
    if (_query.mode == DiscoverQueryMode.browse) {
      unawaited(_hydrateBrowseCacheIfNeeded(_requestId));
    }
    return result;
  }

  /// Invalidate immediately while a page waits for its input debounce.
  void prepareSearch(DiscoverQuery query) {
    if (!mounted) return;
    _query = query;
    _requestId++;
    _error = null;
    _offset = 0;
    _hasMore = false;
    _loadingMore = false;
    final empty = switch (query.target) {
      DiscoverSearchTarget.subject => _subjects.isEmpty,
      DiscoverSearchTarget.character => _characters.isEmpty,
      DiscoverSearchTarget.person => _persons.isEmpty,
    };
    final prompt =
        query.mode == DiscoverQueryMode.characterPrompt ||
        query.mode == DiscoverQueryMode.personPrompt;
    _loading = !prompt && empty;
    _refreshing = !prompt && !empty;
    onChanged();
  }

  Future<void> _hydrateBrowseCacheIfNeeded(int requestId) async {
    if (_query.mode != DiscoverQueryMode.browse) return;
    final key = _browseCacheKey;
    try {
      final cached = await _cache.readDiscoverBrowse(key);
      if (!mounted ||
          cached == null ||
          cached.isEmpty ||
          _browseCacheKey != key ||
          _query.mode != DiscoverQueryMode.browse ||
          requestId != _requestId ||
          _lastSuccessfulBrowseRequest == requestId) {
        return;
      }
      final refreshing = _loading || _refreshing;
      _update(() {
        _subjects = cached;
        _offset = cached.length;
        _hasMore = cached.length >= _pageSize;
        _loading = false;
        _refreshing = refreshing;
        _error = null;
      });
    } catch (_) {
      // Disk cache is best-effort.
    }
  }

  Future<void> _runCurrentQuery() {
    _offset = 0;
    _loadingMore = false;
    _hasMore = true;
    _pageError = null;
    if (_query.mode == DiscoverQueryMode.characterPrompt ||
        _query.mode == DiscoverQueryMode.personPrompt) {
      _requestId++;
      _update(() {
        _loading = false;
        _refreshing = false;
        _loadingMore = false;
        _hasMore = false;
        _offset = 0;
        _error = null;
        _subjects = const [];
        _characters = const [];
        _persons = const [];
      });
      return Future.value();
    }
    if (_query.mode == DiscoverQueryMode.browse) {
      _update(() {
        _characters = const [];
        _persons = const [];
      });
    }
    return _dispatchQuery(append: false);
  }

  Future<void> loadMore() async {
    if (!mounted || !_hasMore || _loadingMore || _loading || _refreshing) {
      return;
    }
    await _dispatchQuery(append: true);
  }

  Future<void> _dispatchQuery({required bool append}) {
    final keyword = _query.keyword.trim();
    return switch (_query.mode) {
      DiscoverQueryMode.subjectSearch => _fetchPage<Subject>(
        append: append,
        isEmpty: () => _subjects.isEmpty,
        beforeFirstPage: () {
          _characters = const [];
          _persons = const [];
        },
        fetch: (offset) {
          final tags = _query.tag
              .split(RegExp(r'[,，\s]+'))
              .map((item) => item.trim())
              .where((item) => item.isNotEmpty)
              .toList();
          return _api.searchSubjects(
            keyword,
            sort: _query.searchSort,
            minimumRating: _query.minimumRating,
            ratingExclusive: _query.ratingExclusive,
            startYear: _query.startYear,
            endYear: _query.endYear,
            tags: tags,
            metaTags: _query.metaTags,
            subjectType: _query.subjectType,
            limit: _pageSize,
            offset: offset,
          );
        },
        apply: (items) {
          _subjects = append ? [..._subjects, ...items] : items;
          _pageError = null;
        },
        reportPageError: true,
      ),
      DiscoverQueryMode.characterSearch => _fetchPage<CharacterDetail>(
        append: append,
        isEmpty: () => _characters.isEmpty,
        fetch: (offset) =>
            _api.searchCharacters(keyword, limit: _pageSize, offset: offset),
        apply: (items) => _characters = append
            ? _mergeById(_characters, items, (item) => item.id)
            : items,
      ),
      DiscoverQueryMode.personSearch => _fetchPage<PersonDetail>(
        append: append,
        isEmpty: () => _persons.isEmpty,
        fetch: (offset) =>
            _api.searchPersons(keyword, limit: _pageSize, offset: offset),
        apply: (items) => _persons = append
            ? _mergeById(_persons, items, (item) => item.id)
            : items,
      ),
      DiscoverQueryMode.browse => _fetchPage<Subject>(
        append: append,
        isEmpty: () => _subjects.isEmpty,
        fetch: (offset) => _query.supportsSeason
            ? _api.browseSubjects(
                type: _query.subjectType,
                year: _query.browseYear,
                month: _query.browseQuarter * 3 + 1,
                sort: 'rank',
                limit: _pageSize,
                offset: offset,
              )
            : _api.browseSubjects(
                type: _query.subjectType,
                year: _query.browseYear,
                sort: _query.browseSort,
                limit: _pageSize,
                offset: offset,
              ),
        apply: (items) =>
            _subjects = append ? [..._subjects, ...items] : items,
        onSuccess: (requestId, items) {
          _lastSuccessfulBrowseRequest = requestId;
          if (!append) {
            unawaited(
              _cache
                  .writeDiscoverBrowse(_browseCacheKey, items)
                  .catchError((Object _) {}),
            );
          }
        },
      ),
      DiscoverQueryMode.characterPrompt ||
      DiscoverQueryMode.personPrompt => Future.value(),
    };
  }

  Future<void> _fetchPage<T>({
    required bool append,
    required bool Function() isEmpty,
    required Future<List<T>> Function(int offset) fetch,
    required void Function(List<T> items) apply,
    void Function()? beforeFirstPage,
    void Function(int requestId, List<T> items)? onSuccess,
    bool reportPageError = false,
  }) async {
    final requestId = append ? _requestId : ++_requestId;
    final offset = append ? _offset : 0;
    _update(() {
      if (append) {
        _loadingMore = true;
      } else {
        final empty = isEmpty();
        _loading = empty;
        _refreshing = !empty;
        _error = null;
        if (empty) {
          _offset = 0;
          _hasMore = true;
        }
        beforeFirstPage?.call();
      }
    });
    try {
      final items = await fetch(offset);
      if (!mounted || requestId != _requestId) return;
      _update(() {
        apply(items);
        _offset = offset + items.length;
        _hasMore = items.length >= _pageSize;
        _loading = false;
        _refreshing = false;
        _loadingMore = false;
        _error = null;
      });
      onSuccess?.call(requestId, items);
    } catch (error) {
      if (!mounted || requestId != _requestId) return;
      _update(() {
        _loading = false;
        _refreshing = false;
        _loadingMore = false;
        if (!append && isEmpty()) _error = cleanErrorMessage(error);
        if (reportPageError && append) _pageError = '后续结果加载失败，请重试';
      });
    }
  }

  static List<T> _mergeById<T>(
    List<T> existing,
    List<T> incoming,
    int Function(T) idOf,
  ) => {
    for (final item in existing) idOf(item): item,
    for (final item in incoming) idOf(item): item,
  }.values.toList();
}
