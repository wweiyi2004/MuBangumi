import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/api/bangumi_api.dart';
import '../../core/auth/auth_provider.dart';
import '../../core/models/bangumi_models.dart';
import '../../core/navigation/koma_navigator.dart';
import '../../core/storage/app_database.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/theme/settings_provider.dart';
import '../../core/widgets/koma_brand.dart';
import '../../core/widgets/koma_ui.dart';
import '../rss/state/rss_controller.dart';
import '../sync/data/sync_repository.dart';
import '../sync/state/sync_controller.dart';
import '../sync/ui/progress_undo_bar.dart';
import 'episode_grid_widget.dart';

/// Sort options for the Progress ("点格子") workbench.
enum ProgressSortMode {
  recentUpdated('最近更新'),
  unwatchedFirst('新集未看'),
  rating('评分优先'),
  progress('完成进度'),
  title('标题排序');

  final String label;
  const ProgressSortMode(this.label);

  static ProgressSortMode fromStorage(String? raw) {
    for (final m in ProgressSortMode.values) {
      if (m.name == raw) return m;
    }
    return ProgressSortMode.recentUpdated;
  }
}

/// Pure sorting + pinning helper for Progress subject lists.
/// Pinned subjects ALWAYS float to the top in their pinned order; unpinned
/// subjects follow [sortMode] with original index tie-breaker for stability.
List<BgmSubject> sortProgressSubjects(
  List<BgmSubject> items, {
  required List<int> pinnedIds,
  required ProgressSortMode sortMode,
  Map<int, List<BgmEpisode>> episodesBySubject = const {},
}) {
  if (items.length <= 1) return List<BgmSubject>.from(items);
  final pinRank = <int, int>{};
  for (var i = 0; i < pinnedIds.length; i++) {
    pinRank[pinnedIds[i]] = i;
  }
  final originalIndex = <int, int>{};
  for (var i = 0; i < items.length; i++) {
    originalIndex[items[i].id] = i;
  }

  int airedUnwatchedCount(BgmSubject s) {
    final eps = episodesBySubject[s.id];
    if (eps == null || eps.isEmpty) return 0;
    return eps
        .where((e) => e.type == 0 && e.isAired && e.status == BgmEpisodeStatus.none)
        .length;
  }

  double progressRatio(BgmSubject s) {
    final eps = episodesBySubject[s.id];
    if (eps != null && eps.isNotEmpty) {
      final main = eps.where((e) => e.type == 0).toList();
      if (main.isNotEmpty) {
        final done = main.where((e) => e.status == BgmEpisodeStatus.done).length;
        final total = math.max(main.length, s.eps);
        return total > 0 ? done / total : 0.0;
      }
    }
    final watched = s.interest?.epStatus ?? 0;
    return s.eps > 0 ? (watched / s.eps).clamp(0.0, 1.0) : 0.0;
  }

  final sorted = List<BgmSubject>.from(items);
  sorted.sort((a, b) {
    final pa = pinRank[a.id];
    final pb = pinRank[b.id];
    if (pa != null || pb != null) {
      if (pa != null && pb != null) return pa.compareTo(pb);
      return pa != null ? -1 : 1;
    }
    final cmp = switch (sortMode) {
      ProgressSortMode.recentUpdated => 0,
      ProgressSortMode.unwatchedFirst => () {
          final ua = airedUnwatchedCount(a);
          final ub = airedUnwatchedCount(b);
          final hasDiff = (ub > 0 ? 1 : 0).compareTo(ua > 0 ? 1 : 0);
          if (hasDiff != 0) return hasDiff;
          return ub.compareTo(ua);
        }(),
      ProgressSortMode.rating => () {
          final ra = a.rating.score;
          final rb = b.rating.score;
          return rb.compareTo(ra);
        }(),
      ProgressSortMode.progress =>
        progressRatio(b).compareTo(progressRatio(a)),
      ProgressSortMode.title => a.displayName
          .toLowerCase()
          .compareTo(b.displayName.toLowerCase()),
    };
    if (cmp != 0) return cmp;
    return (originalIndex[a.id] ?? 0).compareTo(originalIndex[b.id] ?? 0);
  });
  return sorted;
}

class _StatusTabMeta {
  final int code;
  final BgmCollectionType type;
  final String label;
  final IconData icon;

  const _StatusTabMeta({
    required this.code,
    required this.type,
    required this.label,
    required this.icon,
  });
}

class _TypeFilterOption {
  final int? code;
  final String label;

  const _TypeFilterOption(this.code, this.label);
}

/// Flagship Bangumi "点格子" + Full Collection Workbench (格间) for Koma.
class ProgressScreen extends ConsumerStatefulWidget {
  const ProgressScreen({super.key});

  @override
  ConsumerState<ProgressScreen> createState() => _ProgressScreenState();
}

class _ProgressScreenState extends ConsumerState<ProgressScreen> {
  static const _kSavedStatusKey = 'koma_progress_status_v1';
  static const int _kWatchingPageSize = 30;
  static const int _kCollectionPageSize = 24;

  static const _weekdayLabels = [
    '',
    '周一',
    '周二',
    '周三',
    '周四',
    '周五',
    '周六',
    '周日',
  ];

  static const List<_StatusTabMeta> _statusTabs = [
    _StatusTabMeta(
      code: 3,
      type: BgmCollectionType.doing,
      label: '在看',
      icon: Icons.play_circle_outline_rounded,
    ),
    _StatusTabMeta(
      code: 2,
      type: BgmCollectionType.done,
      label: '看过',
      icon: Icons.check_circle_outline_rounded,
    ),
    _StatusTabMeta(
      code: 1,
      type: BgmCollectionType.wish,
      label: '想看',
      icon: Icons.bookmark_border_rounded,
    ),
    _StatusTabMeta(
      code: 4,
      type: BgmCollectionType.onHold,
      label: '搁置',
      icon: Icons.pause_circle_outline_rounded,
    ),
    _StatusTabMeta(
      code: 5,
      type: BgmCollectionType.dropped,
      label: '抛弃',
      icon: Icons.not_interested_rounded,
    ),
  ];

  static const Set<int> _validStatusCodes = {1, 2, 3, 4, 5};

  static const List<_TypeFilterOption> _watchingTypeOptions = [
    _TypeFilterOption(null, '全部'),
    _TypeFilterOption(2, '动画'),
    _TypeFilterOption(1, '书籍'),
    _TypeFilterOption(6, '三次元'),
  ];

  static const List<_TypeFilterOption> _allTypeOptions = [
    _TypeFilterOption(null, '全部'),
    _TypeFilterOption(2, '动画'),
    _TypeFilterOption(1, '书籍'),
    _TypeFilterOption(3, '音乐'),
    _TypeFilterOption(4, '游戏'),
    _TypeFilterOption(6, '三次元'),
  ];

  late final ScrollController _scrollController;

  /// Persisted collection status code: 3=在看, 2=看过, 1=想看, 4=搁置, 5=抛弃.
  int _selectedStatus = 3;

  /// Subject type filter: null=全部, 2=动画, 1=书籍, 3=音乐, 4=游戏, 6=三次元.
  int? _selectedTypeFilter;

  /// Persisted pinned subject IDs (ordered) and client sort mode per account.
  List<int> _pinnedSubjectIds = const [];
  ProgressSortMode _sortMode = ProgressSortMode.recentUpdated;
  String _loadedPrefAccountKey = '';

  bool _prefsReady = false;
  bool _loadingCalendar = false;
  bool _calendarLoaded = false;
  bool _isLoadingCurrent = true;
  bool _isLoadingMore = false;
  String? _loadError;
  String? _loadMoreError;
  bool _guestBannerDismissed = false;

  /// Primary per-status collection cache ("全部") + pagination flags.
  final Map<int, List<BgmSubject>> _statusCache = {};
  final Map<int, bool> _hasMoreByStatus = {};

  /// Secondary cache for subject-type-filtered collection views (key: '${status}_$type').
  final Map<String, List<BgmSubject>> _typedStatusCache = {};
  final Map<String, bool> _hasMoreByTypedStatus = {};

  List<BgmCalendarEntry> _todayCalendar = const [];
  final Map<int, List<BgmEpisode>> _episodesBySubject = {};
  final Set<int> _loadingEpisodeSubjectIds = {};
  final Set<int> _expandedSubjectIds = {};
  final Map<int, int> _bookStepSeq = {};

  /// Monotonic sequence guard so rapid status/filter switches never render stale data.
  int _loadSeq = 0;

  /// Incremented on auth transitions & full refreshes to guard background episode fetches.
  int _authEpoch = 0;
  int _calendarSeq = 0;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController()..addListener(_onScroll);
    unawaited(_restoreSavedStatusAndBoot());
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  Future<void> _restoreSavedStatusAndBoot() async {
    var restored = 3;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getInt(_kSavedStatusKey);
      if (saved != null && _validStatusCodes.contains(saved)) {
        restored = saved;
      }
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _selectedStatus = restored;
      _prefsReady = true;
    });

    await _loadPinAndSortPrefs();

    if (!ref.read(authProvider).isLoading) {
      await _loadActiveView();
    }
  }

  String _currentPrefAccountKey() {
    final acc = ref.read(authProvider).accountKey;
    return acc.isNotEmpty ? acc : 'guest';
  }

  Future<void> _loadPinAndSortPrefs() async {
    final accKey = _currentPrefAccountKey();
    if (_loadedPrefAccountKey == accKey) return;
    _loadedPrefAccountKey = accKey;
    try {
      final db = ref.read(appDatabaseProvider);
      final rawPins = await db.getKv('progress_pins_v1:$accKey');
      final rawSort = await db.getKv('progress_sort_v1:$accKey');
      final pins = <int>[];
      if (rawPins != null && rawPins.isNotEmpty) {
        final decoded = jsonDecode(rawPins);
        if (decoded is List) {
          for (final item in decoded) {
            final id = (item is num) ? item.toInt() : int.tryParse('$item');
            if (id != null && id > 0 && !pins.contains(id)) pins.add(id);
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _pinnedSubjectIds = pins;
        _sortMode = ProgressSortMode.fromStorage(rawSort);
      });
    } catch (_) {}
  }

  Future<void> _togglePinSubject(BgmSubject subject) async {
    HapticFeedback.lightImpact();
    final next = List<int>.from(_pinnedSubjectIds);
    final wasPinned = next.contains(subject.id);
    if (wasPinned) {
      next.remove(subject.id);
    } else {
      next.insert(0, subject.id);
    }
    setState(() => _pinnedSubjectIds = next);
    final accKey = _currentPrefAccountKey();
    unawaited(
      ref
          .read(appDatabaseProvider)
          .setKv('progress_pins_v1:$accKey', jsonEncode(next)),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            wasPinned
                ? '已取消置顶《${subject.displayName}》'
                : '已置顶《${subject.displayName}》',
          ),
          duration: const Duration(milliseconds: 1600),
        ),
      );
  }

  Future<void> _setSortMode(ProgressSortMode mode) async {
    if (mode == _sortMode) return;
    HapticFeedback.selectionClick();
    setState(() => _sortMode = mode);
    final accKey = _currentPrefAccountKey();
    unawaited(
      ref
          .read(appDatabaseProvider)
          .setKv('progress_sort_v1:$accKey', mode.name),
    );
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (_isLoadingCurrent || _isLoadingMore) return;
    final auth = ref.read(authProvider);
    if (!auth.isAuthenticated) return;
    if (!_hasMoreFor(_selectedStatus, _selectedTypeFilter, true)) return;
    final pos = _scrollController.position;
    if (pos.maxScrollExtent <= 0) return;
    if (pos.pixels >= pos.maxScrollExtent - 340) {
      unawaited(_loadMoreCurrent());
    }
  }

  String _typedKey(int status, int subjectType) => '${status}_$subjectType';

  bool _usesLocalTypeFilter(
    int status,
    int? typeFilter,
    bool isAuthenticated,
  ) {
    if (typeFilter == null) return false;
    if (status != 3) return false;
    if (!isAuthenticated) return true;
    return !(_hasMoreByStatus[3] ?? false);
  }

  bool _isCached(int status, int? typeFilter, bool isAuthenticated) {
    if (typeFilter == null ||
        _usesLocalTypeFilter(status, typeFilter, isAuthenticated)) {
      return _statusCache.containsKey(status);
    }
    return _typedStatusCache.containsKey(_typedKey(status, typeFilter));
  }

  List<BgmSubject> _itemsFor(
    int status,
    int? typeFilter,
    bool isAuthenticated,
  ) {
    if (typeFilter == null) {
      return _statusCache[status] ?? const [];
    }
    if (_usesLocalTypeFilter(status, typeFilter, isAuthenticated)) {
      final base = _statusCache[status] ?? const [];
      return base.where((s) => s.type == typeFilter).toList();
    }
    return _typedStatusCache[_typedKey(status, typeFilter)] ?? const [];
  }

  bool _hasMoreFor(int status, int? typeFilter, bool isAuthenticated) {
    if (!isAuthenticated) return false;
    if (typeFilter == null) {
      return _hasMoreByStatus[status] ?? false;
    }
    if (_usesLocalTypeFilter(status, typeFilter, isAuthenticated)) {
      return false;
    }
    return _hasMoreByTypedStatus[_typedKey(status, typeFilter)] ?? false;
  }

  _StatusTabMeta _metaFor(int status) {
    return _statusTabs.firstWhere(
      (t) => t.code == status,
      orElse: () => _statusTabs.first,
    );
  }

  int _statCountForStatus(BgmUserStats stats, int status) {
    return switch (status) {
      3 => stats.doingCount,
      2 => stats.collectCount,
      1 => stats.wishCount,
      4 => stats.onHoldCount,
      5 => stats.droppedCount,
      _ => 0,
    };
  }

  int _filterOptionCount({
    required int? typeCode,
    required AuthState auth,
  }) {
    final stats = auth.user?.stats;
    if (auth.isAuthenticated && stats != null) {
      if (typeCode == null) {
        final total = _statCountForStatus(stats, _selectedStatus);
        if (total > 0 || stats.hasCategoryBreakdown) return total;
      } else if (stats.hasCategoryBreakdown) {
        return stats.countFor(typeCode, _selectedStatus);
      }
    }

    if (_selectedStatus == 3) {
      final base = _statusCache[3] ?? const [];
      if (typeCode == null) return base.length;
      return base.where((s) => s.type == typeCode).length;
    }

    if (typeCode == null) {
      return (_statusCache[_selectedStatus] ?? const []).length;
    }
    final typed = _typedStatusCache[_typedKey(_selectedStatus, typeCode)];
    return typed?.length ?? 0;
  }

  void _clearCollectionCaches() {
    _statusCache.clear();
    _hasMoreByStatus.clear();
    _typedStatusCache.clear();
    _hasMoreByTypedStatus.clear();
    _episodesBySubject.clear();
    _loadingEpisodeSubjectIds.clear();
    _expandedSubjectIds.clear();
    _authEpoch++;
  }

  Future<void> _selectStatus(int nextStatus) async {
    if (!_validStatusCodes.contains(nextStatus)) return;
    if (nextStatus == _selectedStatus) {
      if (_scrollController.hasClients && _scrollController.offset > 20) {
        unawaited(
          _scrollController.animateTo(
            0,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
          ),
        );
      }
      return;
    }

    HapticFeedback.selectionClick();
    unawaited(
      SharedPreferences.getInstance().then((prefs) {
        return prefs.setInt(_kSavedStatusKey, nextStatus);
      }).catchError((_) => false),
    );

    final auth = ref.read(authProvider);
    var nextType = _selectedTypeFilter;
    if (nextStatus == 3 &&
        nextType != null &&
        nextType != 2 &&
        nextType != 1 &&
        nextType != 6) {
      nextType = null;
    }

    // Always advance sequence so any in-flight request from the previous tab is ignored.
    final seq = ++_loadSeq;
    final guestLocked = !auth.isAuthenticated && nextStatus != 3;
    final cached = !guestLocked &&
        _isCached(nextStatus, nextType, auth.isAuthenticated);

    if (_scrollController.hasClients && _scrollController.offset > 120) {
      _scrollController.jumpTo(0);
    }

    setState(() {
      _selectedStatus = nextStatus;
      _selectedTypeFilter = nextType;
      _loadError = null;
      _loadMoreError = null;
      _isLoadingMore = false;
      _isLoadingCurrent = !guestLocked && !cached;
    });

    if (nextStatus == 3 && !_calendarLoaded && !_loadingCalendar) {
      unawaited(_loadTodayCalendar());
    }

    if (guestLocked) return;

    if (cached) {
      if (nextStatus == 3) {
        unawaited(
          _ensureEpisodesForSubjects(
            _itemsFor(nextStatus, nextType, auth.isAuthenticated),
          ),
        );
      }
      return;
    }

    await _fetchCollectionPage(
      seq: seq,
      status: nextStatus,
      subjectType: nextType,
      offset: 0,
      silent: false,
    );
  }

  Future<void> _selectTypeFilter(int? nextType) async {
    if (nextType == _selectedTypeFilter) return;
    HapticFeedback.selectionClick();

    final auth = ref.read(authProvider);
    final seq = ++_loadSeq;
    final guestLocked = !auth.isAuthenticated && _selectedStatus != 3;
    final cached = !guestLocked &&
        _isCached(_selectedStatus, nextType, auth.isAuthenticated);

    setState(() {
      _selectedTypeFilter = nextType;
      _loadError = null;
      _loadMoreError = null;
      _isLoadingMore = false;
      _isLoadingCurrent = !guestLocked && !cached;
    });

    if (guestLocked) return;

    if (cached) {
      if (_selectedStatus == 3) {
        unawaited(
          _ensureEpisodesForSubjects(
            _itemsFor(3, nextType, auth.isAuthenticated),
          ),
        );
      }
      return;
    }

    await _fetchCollectionPage(
      seq: seq,
      status: _selectedStatus,
      subjectType: nextType,
      offset: 0,
      silent: false,
    );
  }

  Future<void> _loadActiveView({
    bool forceRefresh = false,
    bool silent = false,
    bool refreshProfile = false,
  }) async {
    final auth = ref.read(authProvider);
    final status = _selectedStatus;
    final typeFilter = _selectedTypeFilter;
    final seq = ++_loadSeq;

    final tasks = <Future<void>>[];

    if (status == 3 && (forceRefresh || !_calendarLoaded)) {
      tasks.add(_loadTodayCalendar());
    }

    if (refreshProfile && auth.isAuthenticated) {
      tasks.add(ref.read(authProvider.notifier).refreshProfile());
    }

    if (!auth.isAuthenticated && status != 3) {
      if (mounted) {
        setState(() {
          _isLoadingCurrent = false;
          _isLoadingMore = false;
          _loadError = null;
          _loadMoreError = null;
        });
      }
      if (tasks.isNotEmpty) await Future.wait(tasks);
      return;
    }

    final cached = _isCached(status, typeFilter, auth.isAuthenticated);
    if (!forceRefresh && cached) {
      if (mounted) {
        setState(() {
          _isLoadingCurrent = false;
          _loadError = null;
        });
      }
      if (status == 3) {
        tasks.add(
          _ensureEpisodesForSubjects(
            _itemsFor(status, typeFilter, auth.isAuthenticated),
          ),
        );
      }
      if (tasks.isNotEmpty) await Future.wait(tasks);
      return;
    }

    if (mounted) {
      setState(() {
        if (!silent || !cached) _isLoadingCurrent = true;
        _isLoadingMore = false;
        _loadError = null;
        _loadMoreError = null;
      });
    }

    tasks.add(
      _fetchCollectionPage(
        seq: seq,
        status: status,
        subjectType: typeFilter,
        offset: 0,
        silent: silent,
        refreshEpisodes: forceRefresh && status == 3,
      ),
    );
    await Future.wait(tasks);
  }

  Future<void> _loadTodayCalendar() async {
    final calSeq = ++_calendarSeq;
    if (mounted && _todayCalendar.isEmpty) {
      setState(() => _loadingCalendar = true);
    }
    try {
      final api = ref.read(bangumiApiProvider);
      final cal = await api.getCalendar();
      final today = DateTime.now().weekday;
      final list = List<BgmCalendarEntry>.from(cal[today] ?? const []);
      list.sort((a, b) => b.watchers.compareTo(a.watchers));
      if (!mounted || calSeq != _calendarSeq) return;
      setState(() {
        _todayCalendar = list;
        _loadingCalendar = false;
        _calendarLoaded = true;
      });
    } catch (_) {
      if (!mounted || calSeq != _calendarSeq) return;
      setState(() => _loadingCalendar = false);
    }
  }

  Future<void> _fetchCollectionPage({
    required int seq,
    required int status,
    required int? subjectType,
    required int offset,
    required bool silent,
    bool refreshEpisodes = false,
  }) async {
    final auth = ref.read(authProvider);
    final api = ref.read(bangumiApiProvider);
    final pageSize =
        status == 3 ? _kWatchingPageSize : _kCollectionPageSize;
    final useTypedStore = subjectType != null &&
        !_usesLocalTypeFilter(status, subjectType, auth.isAuthenticated);

    try {
      final List<BgmSubject> fetched;
      if (status == 3 && !auth.isAuthenticated) {
        fetched = await api.getTrendingSubjects(type: 2, limit: 6);
      } else {
        fetched = await api.getMyCollections(
          collectionType: status,
          subjectType: useTypedStore ? subjectType : null,
          limit: pageSize,
          offset: offset,
        );
      }

      if (!mounted || seq != _loadSeq) return;

      final List<BgmSubject> merged;
      final bool hasMore;

      if (offset == 0) {
        final seen = <int>{};
        merged = [
          for (final item in fetched)
            if (seen.add(item.id)) item,
        ];
        hasMore = auth.isAuthenticated && fetched.length >= pageSize;
      } else {
        final existing = useTypedStore
            ? (_typedStatusCache[_typedKey(status, subjectType)] ?? const [])
            : (_statusCache[status] ?? const []);
        final seen = {for (final item in existing) item.id};
        final fresh = [
          for (final item in fetched)
            if (seen.add(item.id)) item,
        ];
        merged = [...existing, ...fresh];
        hasMore = auth.isAuthenticated &&
            fetched.length >= pageSize &&
            fresh.isNotEmpty;
      }

      setState(() {
        if (useTypedStore) {
          final key = _typedKey(status, subjectType);
          _typedStatusCache[key] = merged;
          _hasMoreByTypedStatus[key] = hasMore;
        } else {
          _statusCache[status] = merged;
          _hasMoreByStatus[status] = hasMore;
        }
        _isLoadingCurrent = false;
        _isLoadingMore = false;
        _loadError = null;
        _loadMoreError = null;
      });

      if (status == 3) {
        await _ensureEpisodesForSubjects(
          offset == 0 ? merged : fetched,
          forceReload: refreshEpisodes,
        );
      }

      // Persist fresh page-0 snapshot into SQLite for instant offline fallback.
      if (offset == 0 && auth.isAuthenticated && auth.accountKey.isNotEmpty) {
        unawaited(
          ref.read(syncRepositoryProvider).saveCollectionSnapshot(
                accountKey: auth.accountKey,
                status: status,
                subjectType: useTypedStore ? subjectType : null,
                subjects: merged,
                completeness: hasMore ? 'partial' : 'complete',
              ),
        );
      }
    } catch (_) {
      if (!mounted || seq != _loadSeq) return;
      // Offline fallback: hydrate from SQLite snapshot when network fails.
      if (offset == 0 && auth.isAuthenticated && auth.accountKey.isNotEmpty) {
        try {
          final snap = await ref
              .read(syncRepositoryProvider)
              .loadCollectionSnapshot(
                accountKey: auth.accountKey,
                status: status,
                subjectType: useTypedStore ? subjectType : null,
              );
          if (mounted && seq == _loadSeq && snap != null && snap.items.isNotEmpty) {
            setState(() {
              if (useTypedStore) {
                final key = _typedKey(status, subjectType);
                _typedStatusCache[key] = snap.items;
                _hasMoreByTypedStatus[key] = false;
              } else {
                _statusCache[status] = snap.items;
                _hasMoreByStatus[status] = false;
              }
              _isLoadingCurrent = false;
              _isLoadingMore = false;
              _loadError = null;
            });
            if (status == 3) {
              final epoch = _authEpoch;
              for (final s in snap.items) {
                final cachedEps = await ref
                    .read(syncRepositoryProvider)
                    .loadEpisodesSnapshot(
                      accountKey: auth.accountKey,
                      subjectId: s.id,
                    );
                if (!mounted || seq != _loadSeq || epoch != _authEpoch) return;
                if (cachedEps != null && cachedEps.isNotEmpty) {
                  setState(() => _episodesBySubject[s.id] = cachedEps);
                }
              }
            }
            return;
          }
        } catch (_) {}
      }
      final label = _metaFor(status).label;
      setState(() {
        if (offset == 0) {
          _isLoadingCurrent = false;
          if (!silent || !_isCached(status, subjectType, auth.isAuthenticated)) {
            _loadError = status == 3
                ? '加载追番进度失败，下拉即可重试'
                : '加载「$label」收藏失败，下拉即可重试';
          }
        } else {
          _isLoadingMore = false;
          _loadMoreError = '加载更多失败，轻点重试';
        }
      });
    }
  }

  Future<void> _loadMoreCurrent() async {
    final auth = ref.read(authProvider);
    if (!auth.isAuthenticated || _isLoadingCurrent || _isLoadingMore) return;
    final status = _selectedStatus;
    final typeFilter = _selectedTypeFilter;
    if (!_hasMoreFor(status, typeFilter, true)) return;

    final currentItems = _itemsFor(status, typeFilter, true);
    final seq = _loadSeq;
    setState(() {
      _isLoadingMore = true;
      _loadMoreError = null;
    });

    await _fetchCollectionPage(
      seq: seq,
      status: status,
      subjectType: typeFilter,
      offset: currentItems.length,
      silent: true,
    );
  }

  Future<void> _ensureEpisodesForSubjects(
    List<BgmSubject> subjects, {
    bool forceReload = false,
  }) async {
    final epoch = _authEpoch;
    final api = ref.read(bangumiApiProvider);
    final targets = subjects.where((s) {
      if (s.type != 2 && s.type != 6) return false;
      if (_loadingEpisodeSubjectIds.contains(s.id)) return false;
      if (!forceReload && _episodesBySubject.containsKey(s.id)) return false;
      return true;
    }).toList();

    if (targets.isEmpty) return;

    if (mounted) {
      setState(() {
        for (final s in targets) {
          _loadingEpisodeSubjectIds.add(s.id);
        }
      });
    }

    await Future.wait(
      targets.map((s) async {
        try {
          final eps = await api.getSubjectEpisodes(s.id, limit: 100);
          if (!mounted || epoch != _authEpoch) return;
          setState(() {
            _episodesBySubject[s.id] = eps;
            _loadingEpisodeSubjectIds.remove(s.id);
          });
          final acc = ref.read(authProvider).accountKey;
          if (acc.isNotEmpty) {
            unawaited(
              ref.read(syncRepositoryProvider).saveEpisodesSnapshot(
                    accountKey: acc,
                    subjectId: s.id,
                    episodes: eps,
                  ),
            );
          }
        } catch (_) {
          if (!mounted || epoch != _authEpoch) return;
          final acc = ref.read(authProvider).accountKey;
          if (acc.isNotEmpty && !_episodesBySubject.containsKey(s.id)) {
            try {
              final cached = await ref
                  .read(syncRepositoryProvider)
                  .loadEpisodesSnapshot(accountKey: acc, subjectId: s.id);
              if (!mounted || epoch != _authEpoch) return;
              if (cached != null && cached.isNotEmpty) {
                setState(() {
                  _episodesBySubject[s.id] = cached;
                  _loadingEpisodeSubjectIds.remove(s.id);
                });
                return;
              }
            } catch (_) {}
          }
          setState(() {
            _loadingEpisodeSubjectIds.remove(s.id);
          });
        }
      }),
    );
  }

  Future<void> _openSubject(BgmSubject subject) async {
    await KomaNav.toSubject(context, subject);
    if (!mounted) return;
    if (ref.read(authProvider).isAuthenticated) {
      unawaited(ref.read(authProvider.notifier).refreshProfile());
      if (subject.type == 2 || subject.type == 6) {
        unawaited(_ensureEpisodesForSubjects([subject], forceReload: true));
      }
      unawaited(_loadActiveView(forceRefresh: true, silent: true));
    }
  }

  Future<void> _toggleEpisode(BgmSubject subject, BgmEpisode ep) async {
    final nextStatus = ep.status == BgmEpisodeStatus.done
        ? BgmEpisodeStatus.none
        : BgmEpisodeStatus.done;
    await _setEpisodeStatus(subject, ep, nextStatus);
  }

  Future<void> _setEpisodeStatus(
    BgmSubject subject,
    BgmEpisode ep,
    BgmEpisodeStatus target, {
    bool offerUndo = true,
  }) async {
    final currentList = _episodesBySubject[subject.id];
    if (currentList == null) return;
    final idx = currentList.indexWhere((e) => e.id == ep.id);
    if (idx < 0) return;

    final previous = currentList[idx];
    if (previous.status == target) return;

    final updated = List<BgmEpisode>.from(currentList);
    updated[idx] = previous.copyWith(status: target);
    setState(() {
      _episodesBySubject[subject.id] = updated;
    });

    final auth = ref.read(authProvider);
    if (auth.accountKey.isNotEmpty) {
      unawaited(
        ref.read(syncRepositoryProvider).saveEpisodesSnapshot(
              accountKey: auth.accountKey,
              subjectId: subject.id,
              episodes: updated,
            ),
      );
    }

    if (offerUndo) {
      final epNum = ep.sort == ep.sort.truncateToDouble()
          ? ep.sort.toInt().toString()
          : ep.sort.toString();
      final actionLabel = switch (target) {
        BgmEpisodeStatus.done => '已点亮 ${subject.displayName} 第 $epNum 话',
        BgmEpisodeStatus.wish => '已标记想看 第 $epNum 话',
        BgmEpisodeStatus.dropped => '已标记抛弃 第 $epNum 话',
        BgmEpisodeStatus.none => '已取消 第 $epNum 话进度',
      };
      ref.read(progressUndoProvider.notifier).show(
            label: actionLabel,
            onUndo: () => _setEpisodeStatus(
              subject,
              updated[idx],
              previous.status,
              offerUndo: false,
            ),
          );
    }

    if (!auth.isAuthenticated) return;

    try {
      await ref.read(bangumiApiProvider).updateEpisodeProgress(
            episodeId: ep.id,
            subjectId: subject.id,
            status: target,
          );
    } catch (_) {
      // Offline-first: keep optimistic state and enqueue in SQLite for auto-sync!
      await ref.read(pendingSyncProvider.notifier).queueEpisodeStatus(
            subjectId: subject.id,
            episodeId: ep.id,
            status: target,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('当前网络不可用，已离线暂存进度，联网后自动同步'),
            duration: Duration(seconds: 2),
          ),
        );
    }
  }

  Future<void> _batchWatchUpTo(BgmSubject subject, BgmEpisode targetEp) async {
    final currentList = _episodesBySubject[subject.id];
    if (currentList == null) return;

    final previousList = List<BgmEpisode>.from(currentList);
    final batchIds = <int>[];
    final updated = currentList.map((e) {
      if (e.type == 0 && e.sort <= targetEp.sort) {
        batchIds.add(e.id);
        return e.copyWith(status: BgmEpisodeStatus.done);
      }
      return e;
    }).toList();

    setState(() {
      _episodesBySubject[subject.id] = updated;
    });

    final auth = ref.read(authProvider);
    final startRev = auth.accountRevision;
    final startAccountKey = auth.accountKey;
    if (startAccountKey.isNotEmpty) {
      unawaited(
        ref.read(syncRepositoryProvider).saveEpisodesSnapshot(
              accountKey: startAccountKey,
              subjectId: subject.id,
              episodes: updated,
            ),
      );
    }

    ref.read(progressUndoProvider.notifier).show(
          label: '已批量看到 ${subject.displayName} 第 ${targetEp.sort.toInt()} 话',
          onUndo: () async {
            if (!mounted ||
                ref.read(authProvider).accountRevision != startRev) {
              return;
            }
            setState(() => _episodesBySubject[subject.id] = previousList);
            if (startAccountKey.isNotEmpty) {
              unawaited(
                ref.read(syncRepositoryProvider).saveEpisodesSnapshot(
                      accountKey: startAccountKey,
                      subjectId: subject.id,
                      episodes: previousList,
                    ),
              );
              await ref
                  .read(pendingSyncProvider.notifier)
                  .removePendingByDedupKey(
                    'ep_batch:${subject.id}',
                    accountKey: startAccountKey,
                  );
            }
            for (final prevEp in previousList) {
              if (!mounted ||
                  ref.read(authProvider).accountRevision != startRev) {
                return;
              }
              if (batchIds.contains(prevEp.id) &&
                  prevEp.status != BgmEpisodeStatus.done) {
                try {
                  await ref.read(bangumiApiProvider).updateEpisodeProgress(
                        episodeId: prevEp.id,
                        subjectId: subject.id,
                        status: prevEp.status,
                      );
                } catch (_) {
                  await ref.read(pendingSyncProvider.notifier).queueEpisodeStatus(
                        subjectId: subject.id,
                        episodeId: prevEp.id,
                        status: prevEp.status,
                      );
                }
              }
            }
          },
        );

    if (!auth.isAuthenticated) return;

    try {
      await ref.read(bangumiApiProvider).updateEpisodeProgress(
            episodeId: targetEp.id,
            subjectId: subject.id,
            status: BgmEpisodeStatus.done,
            batchWatchUpTo: true,
            batchEpisodeIds: batchIds,
          );
    } catch (_) {
      await ref.read(pendingSyncProvider.notifier).queueEpisodeBatch(
            subjectId: subject.id,
            targetEpisodeId: targetEp.id,
            episodeIds: batchIds,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('批量进度已离线暂存，联网后自动同步'),
            duration: Duration(seconds: 2),
          ),
        );
    }
  }

  Future<void> _quickWatchNext(BgmSubject subject) async {
    final eps = _episodesBySubject[subject.id] ?? const [];
    final mainEps = eps.where((e) => e.type == 0).toList();
    BgmEpisode? next;
    for (final e in mainEps) {
      if (e.status == BgmEpisodeStatus.none && e.isAired) {
        next = e;
        break;
      }
    }
    next ??= mainEps.cast<BgmEpisode?>().firstWhere(
          (e) => e!.status != BgmEpisodeStatus.done,
          orElse: () => null,
        );
    if (next == null) return;
    HapticFeedback.mediumImpact();
    await _setEpisodeStatus(subject, next, BgmEpisodeStatus.done);
  }

  void _replaceWatchingSubject(BgmSubject updated) {
    final mainList = _statusCache[3];
    if (mainList != null) {
      final idx = mainList.indexWhere((s) => s.id == updated.id);
      if (idx >= 0) {
        final copy = List<BgmSubject>.from(mainList);
        copy[idx] = updated;
        _statusCache[3] = copy;
      }
    }
    final typedKey = _typedKey(3, updated.type);
    final typedList = _typedStatusCache[typedKey];
    if (typedList != null) {
      final idx = typedList.indexWhere((s) => s.id == updated.id);
      if (idx >= 0) {
        final copy = List<BgmSubject>.from(typedList);
        copy[idx] = updated;
        _typedStatusCache[typedKey] = copy;
      }
    }
  }

  Future<void> _stepBookProgress(
    BgmSubject subject, {
    int epDelta = 0,
    int volDelta = 0,
  }) async {
    final auth = ref.read(authProvider);
    final activeList = _itemsFor(3, _selectedTypeFilter, auth.isAuthenticated);
    final idx = activeList.indexWhere((s) => s.id == subject.id);
    if (idx < 0) return;

    final current = activeList[idx];
    final interest = current.interest ?? const BgmInterest(type: 3);
    final maxEp = current.eps > 0 ? current.eps : 9999;
    final maxVol = current.volumes > 0 ? current.volumes : 9999;

    final nextEp = (interest.epStatus + epDelta).clamp(0, maxEp);
    final nextVol = (interest.volStatus + volDelta).clamp(0, maxVol);
    if (nextEp == interest.epStatus && nextVol == interest.volStatus) return;

    HapticFeedback.lightImpact();
    final stepSeq = (_bookStepSeq[subject.id] ?? 0) + 1;
    _bookStepSeq[subject.id] = stepSeq;
    final updatedSubject = current.copyWith(
      interest: interest.copyWith(epStatus: nextEp, volStatus: nextVol),
    );
    setState(() {
      _replaceWatchingSubject(updatedSubject);
    });

    if (!auth.isAuthenticated) return;

    try {
      await ref.read(bangumiApiProvider).updateBookProgress(
            subjectId: subject.id,
            epStatus: epDelta != 0 ? nextEp : null,
            volStatus: volDelta != 0 ? nextVol : null,
          );
    } catch (_) {
      if (!mounted || _bookStepSeq[subject.id] != stepSeq) return;
      setState(() {
        _replaceWatchingSubject(current);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('阅读进度同步失败，请稍后重试')),
      );
    }
  }

  Future<void> _openAnimeLottery() async {
    HapticFeedback.selectionClick();
    final auth = ref.read(authProvider);
    final api = ref.read(bangumiApiProvider);
    final result = await showModalBottomSheet<_LotterySheetResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AnimeLotterySheet(
        watchingSubjects: _statusCache[3] ?? const [],
        watchingPreloaded: _statusCache.containsKey(3),
        wishSubjects: _statusCache[1],
        preferWishPool: _selectedStatus == 1,
        api: api,
        isAuthenticated: auth.isAuthenticated,
      ),
    );
    if (!mounted || result == null) return;
    if (result.action == _LotteryActionType.openSubject &&
        result.subject != null) {
      await _openSubject(result.subject!);
    } else if (result.action == _LotteryActionType.openAuth) {
      await KomaNav.toAuth(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final auth = ref.watch(authProvider);
    final settings = ref.watch(settingsProvider);
    final api = ref.read(bangumiApiProvider);

    ref.listen<AuthState>(authProvider, (prev, next) {
      if (!_prefsReady) return;
      final wasAuth = prev?.isAuthenticated ?? false;
      final wasLoading = prev?.isLoading ?? false;
      final prevHandle = prev?.user?.handle ?? '';
      final nextHandle = next.user?.handle ?? '';
      final authFinished = wasLoading && !next.isLoading;
      final authChanged = wasAuth != next.isAuthenticated;
      final accountSwitched = prevHandle.isNotEmpty &&
          nextHandle.isNotEmpty &&
          prevHandle != nextHandle;
      final userResolved = prev?.user == null && next.user != null;

      if (!next.isLoading &&
          (authFinished || authChanged || accountSwitched || userResolved)) {
        _clearCollectionCaches();
        unawaited(_loadPinAndSortPrefs());
        unawaited(_loadActiveView(forceRefresh: true));
      }
    });

    final todayWeekday = DateTime.now().weekday;
    final isWatchingTab = _selectedStatus == 3;
    final statusMeta = _metaFor(_selectedStatus);
    final showBootLoading = !_prefsReady || auth.isLoading;
    final isGuestLocked =
        !showBootLoading && !auth.isAuthenticated && !isWatchingTab;
    final rawItems = (showBootLoading || isGuestLocked)
        ? const <BgmSubject>[]
        : _itemsFor(_selectedStatus, _selectedTypeFilter, auth.isAuthenticated);
    final currentItems = sortProgressSubjects(
      rawItems,
      pinnedIds: _pinnedSubjectIds,
      sortMode: _sortMode,
      episodesBySubject: _episodesBySubject,
    );
    final hasMore = (showBootLoading || isGuestLocked)
        ? false
        : _hasMoreFor(
            _selectedStatus,
            _selectedTypeFilter,
            auth.isAuthenticated,
          );
    final typeOptions =
        isWatchingTab ? _watchingTypeOptions : _allTypeOptions;

    final subtitleText = auth.isAuthenticated && auth.user != null
        ? isWatchingTab
            ? '${auth.user!.nickname} 的进度格 · ${_weekdayLabels[todayWeekday]}'
            : '${auth.user!.nickname} 的${statusMeta.label}收藏 · ${_weekdayLabels[todayWeekday]}'
        : isWatchingTab
            ? '${_weekdayLabels[todayWeekday]} · 本季追番进度格'
            : '${_weekdayLabels[todayWeekday]} · Bangumi 全状态收藏工作台';

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: KomaAmbientCanvas(
        child: RefreshIndicator(
          color: c.accent,
          backgroundColor: c.surface,
          edgeOffset: MediaQuery.paddingOf(context).top + 12,
          onRefresh: () => _loadActiveView(
            forceRefresh: true,
            silent: true,
            refreshProfile: true,
          ),
          child: CustomScrollView(
            controller: _scrollController,
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              // 1. Airy Editorial Header
              SliverToBoxAdapter(
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
                    child: Row(
                      children: [
                        const KomaLogo(size: 32),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text(
                                    '沐番',
                                    style: Theme.of(context)
                                        .textTheme
                                        .headlineMedium
                                        ?.copyWith(
                                          fontSize: 21,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -0.5,
                                          height: 1.1,
                                        ),
                                  ),
                                  const SizedBox(width: 7),
                                  Text(
                                    'MUBANGUMI',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 1.6,
                                      color: c.inkMuted,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                subtitleText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: c.inkMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SyncStatusPill(),
                        if (ref.watch(pendingSyncProvider).pendingCount > 0 ||
                            ref.watch(pendingSyncProvider).isOffline)
                          const SizedBox(width: 6),
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            KomaIconPill(
                              icon: Icons.calendar_month_rounded,
                              tooltip: '本地新番表与 RSS',
                              onTap: () => KomaNav.toSchedule(context),
                            ),
                            if (ref.watch(rssProvider).totalUnread > 0)
                              Positioned(
                                right: -2,
                                top: -2,
                                child: Container(
                                  width: 9,
                                  height: 9,
                                  decoration: BoxDecoration(
                                    color: c.accent,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: c.bg,
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(width: 8),
                        KomaIconPill(
                          icon: Icons.search_rounded,
                          tooltip: '搜索条目',
                          onTap: () => KomaNav.toSearch(context),
                        ),
                        const SizedBox(width: 8),
                        KomaIconPill(
                          icon: Icons.tune_rounded,
                          tooltip: '外观与设置',
                          onTap: () => KomaNav.toSettings(context),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // 2. Top Collection Status Bar (在看 / 看过 / 想看 / 搁置 / 抛弃)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 4),
                  child: _CollectionStatusBar(
                    tabs: _statusTabs,
                    selectedCode: _selectedStatus,
                    stats: auth.isAuthenticated ? auth.user?.stats : null,
                    countBuilder: (stats, code) =>
                        _statCountForStatus(stats, code),
                    onSelect: (code) => unawaited(_selectStatus(code)),
                  ),
                ),
              ),

              // 3. Dismissible Guest Preview Frosted Banner (only on 在看)
              if (isWatchingTab &&
                  !auth.isAuthenticated &&
                  !auth.isLoading &&
                  !_guestBannerDismissed)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 6, 20, 4),
                    child: _GuestPreviewBanner(
                      onLogin: () => KomaNav.toAuth(context),
                      onDismiss: () {
                        HapticFeedback.selectionClick();
                        setState(() => _guestBannerDismissed = true);
                      },
                    ),
                  ),
                ),

              // 4. Today's Airing Strip (今日放送 — exclusively on 在看)
              if (isWatchingTab &&
                  (_loadingCalendar || _todayCalendar.isNotEmpty)) ...[
                SliverToBoxAdapter(
                  child: KomaSectionHeader(
                    title: '今日放送',
                    subtitle: _todayCalendar.isNotEmpty
                        ? '${_weekdayLabels[todayWeekday]}更新 · ${_todayCalendar.length} 部新番'
                        : '${_weekdayLabels[todayWeekday]}放送表',
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                    trailing: _todayCalendar.isNotEmpty
                        ? KomaTagPill(
                            label: _weekdayLabels[todayWeekday],
                            color: c.accent,
                            compact: true,
                          )
                        : null,
                  ),
                ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 108,
                    child: _loadingCalendar
                        ? ListView.separated(
                            scrollDirection: Axis.horizontal,
                            padding:
                                const EdgeInsets.symmetric(horizontal: 20),
                            itemCount: 3,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 11),
                            itemBuilder: (_, _) => const KomaShimmerBox(
                              width: 214,
                              height: 104,
                              radius: 16,
                            ),
                          )
                        : ListView.separated(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            padding:
                                const EdgeInsets.symmetric(horizontal: 20),
                            itemCount: _todayCalendar.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 11),
                            itemBuilder: (context, index) {
                              final entry = _todayCalendar[index];
                              return _TodayAiringCard(
                                entry: entry,
                                onTap: () => unawaited(
                                  _openSubject(entry.subject),
                                ),
                              );
                            },
                          ),
                  ),
                ),
              ],

              // 5. Sleek Subject Type Filter Strip + Lottery + Grid Density Toggle
              if (!showBootLoading && !isGuestLocked)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      20,
                      isWatchingTab ? 18 : 12,
                      20,
                      12,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            child: Row(
                              children: [
                                for (var i = 0; i < typeOptions.length; i++) ...[
                                  if (i > 0) const SizedBox(width: 7),
                                  _FilterPill(
                                    label: typeOptions[i].label,
                                    count: _filterOptionCount(
                                      typeCode: typeOptions[i].code,
                                      auth: auth,
                                    ),
                                    selected:
                                        _selectedTypeFilter == typeOptions[i].code,
                                    onTap: () => unawaited(
                                      _selectTypeFilter(typeOptions[i].code),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        _SortModePill(
                          mode: _sortMode,
                          onSelect: (m) => unawaited(_setSortMode(m)),
                        ),
                        const SizedBox(width: 6),
                        _LotteryTriggerPill(onTap: _openAnimeLottery),
                        if (isWatchingTab) ...[
                          const SizedBox(width: 6),
                          _DensityTogglePill(
                            compact: settings.compactEpisodeGrid,
                            onToggle: () {
                              HapticFeedback.selectionClick();
                              ref
                                  .read(settingsProvider.notifier)
                                  .setCompactEpisodeGrid(
                                    !settings.compactEpisodeGrid,
                                  );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),

              // 6. Main Workbench Content (Tailored per Status)
              if (showBootLoading)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 64),
                    child: MochiLoadingWidget(
                      label: '团雀正在整理你的进度格...',
                    ),
                  ),
                )
              else if (isGuestLocked)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
                    child: _GuestCollectionPromptCard(
                      statusMeta: statusMeta,
                      onLogin: () => KomaNav.toAuth(context),
                      onBackToWatching: () => unawaited(_selectStatus(3)),
                    ),
                  ),
                )
              else if (_isLoadingCurrent && currentItems.isEmpty)
                SliverToBoxAdapter(
                  child: _StatusLoadingSkeleton(
                    statusLabel: statusMeta.label,
                    isWatchingStyle: isWatchingTab,
                  ),
                )
              else if (_loadError != null && currentItems.isEmpty)
                SliverToBoxAdapter(
                  child: _EmptyProgressState(
                    icon: Icons.cloud_off_rounded,
                    title: _loadError!,
                    subtitle: '轻点下方按钮重新连接 Bangumi',
                    actionLabel: '重新加载',
                    onAction: () => unawaited(
                      _loadActiveView(forceRefresh: true),
                    ),
                  ),
                )
              else if (currentItems.isEmpty)
                SliverToBoxAdapter(
                  child: _buildEmptyState(
                    auth: auth,
                    statusMeta: statusMeta,
                    isWatchingTab: isWatchingTab,
                  ),
                )
              else if (isWatchingTab)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  sliver: SliverList.separated(
                    itemCount: currentItems.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 13),
                    itemBuilder: (context, index) {
                      final subject = currentItems[index];
                      final eps = _episodesBySubject[subject.id];
                      final isLoadingEps =
                          _loadingEpisodeSubjectIds.contains(subject.id);
                      final isExpanded =
                          _expandedSubjectIds.contains(subject.id);
                      return KomaFadeSlideIn(
                        key: ValueKey(
                          'watch_card_${_selectedTypeFilter ?? 'all'}_${subject.id}',
                        ),
                        index: index,
                        child: _WatchingSubjectCard(
                          subject: subject,
                          episodes: eps,
                          loadingEpisodes: isLoadingEps,
                          compactMode: settings.compactEpisodeGrid,
                          expanded: isExpanded,
                          isPinned: _pinnedSubjectIds.contains(subject.id),
                          isAuthenticated: auth.isAuthenticated,
                          showTypeTag: _selectedTypeFilter == null,
                          api: api,
                          onOpenSubject: () => unawaited(_openSubject(subject)),
                          onTogglePin: () =>
                              unawaited(_togglePinSubject(subject)),
                          onQuickWatchNext: () => _quickWatchNext(subject),
                          onToggleExpand: () {
                            setState(() {
                              if (isExpanded) {
                                _expandedSubjectIds.remove(subject.id);
                              } else {
                                _expandedSubjectIds.add(subject.id);
                              }
                            });
                          },
                          onToggleEpisode: (ep) => _toggleEpisode(subject, ep),
                          onSetEpisodeStatus: (ep, st) =>
                              _setEpisodeStatus(subject, ep, st),
                          onBatchWatchUpTo: (ep) =>
                              _batchWatchUpTo(subject, ep),
                          onStepBook: ({int epDelta = 0, int volDelta = 0}) =>
                              _stepBookProgress(
                            subject,
                            epDelta: epDelta,
                            volDelta: volDelta,
                          ),
                        ),
                      );
                    },
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  sliver: SliverList.separated(
                    itemCount: currentItems.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, index) {
                      final subject = currentItems[index];
                      return KomaFadeSlideIn(
                        key: ValueKey(
                          'col_card_${_selectedStatus}_${_selectedTypeFilter ?? 'all'}_${subject.id}',
                        ),
                        index: index,
                        child: _CollectionSubjectCard(
                          subject: subject,
                          statusCode: _selectedStatus,
                          showTypeTag: _selectedTypeFilter == null,
                          onTap: () => unawaited(_openSubject(subject)),
                        ),
                      );
                    },
                  ),
                ),

              // 7. Pagination Footer (加载更多 / Infinite Scroll indicator)
              if (!showBootLoading &&
                  !isGuestLocked &&
                  !_isLoadingCurrent &&
                  currentItems.isNotEmpty)
                SliverToBoxAdapter(
                  child: _PaginationFooter(
                    hasMore: hasMore,
                    isLoadingMore: _isLoadingMore,
                    error: _loadMoreError,
                    loadedCount: currentItems.length,
                    statusLabel: statusMeta.label,
                    showLoadedSummary: !isWatchingTab && auth.isAuthenticated,
                    onLoadMore: () => unawaited(_loadMoreCurrent()),
                  ),
                ),

              // Generous bottom clearance for floating glass navigation bar
              const SliverToBoxAdapter(child: SizedBox(height: 116)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState({
    required AuthState auth,
    required _StatusTabMeta statusMeta,
    required bool isWatchingTab,
  }) {
    final typeLabel = _selectedTypeFilter == null
        ? ''
        : BgmSubjectType.fromCode(_selectedTypeFilter!).label;
    final title = _selectedTypeFilter == null
        ? '还没有「${statusMeta.label}」的作品'
        : '当前暂无「${statusMeta.label}」的$typeLabel条目';
    final subtitle = !auth.isAuthenticated &&
            isWatchingTab &&
            _selectedTypeFilter != null
        ? '访客预览默认展示本季新番动画，登录账号即可同步全部个人收藏'
        : switch (_selectedStatus) {
            3 => '去探索新番或搜索心仪作品，开启清爽点格子之旅',
            2 => '标记完结或读完的作品后会收录在这里，留存你的精彩足迹',
            1 => '遇到心动的新番、漫画或游戏，先加入想看清单慢慢补完',
            4 => '暂时缓一缓的作品会安安静静在这里等你回来',
            5 => '这里干干净净，看来挑选作品的眼光非常独到',
            _ => '去搜索发现你感兴趣的作品吧',
          };

    return _EmptyProgressState(
      icon: statusMeta.icon,
      title: title,
      subtitle: subtitle,
      actionLabel: _selectedTypeFilter != null
          ? '查看全部${statusMeta.label}'
          : '去搜索条目',
      onAction: () {
        if (_selectedTypeFilter != null) {
          unawaited(_selectTypeFilter(null));
        } else {
          KomaNav.toSearch(context);
        }
      },
    );
  }
}

class _CollectionStatusBar extends StatelessWidget {
  final List<_StatusTabMeta> tabs;
  final int selectedCode;
  final BgmUserStats? stats;
  final int Function(BgmUserStats stats, int code) countBuilder;
  final ValueChanged<int> onSelect;

  const _CollectionStatusBar({
    required this.tabs,
    required this.selectedCode,
    required this.stats,
    required this.countBuilder,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final showCounts = stats != null &&
        (stats!.totalSubjects > 0 || stats!.hasCategoryBreakdown);

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          for (var i = 0; i < tabs.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            _StatusTabPill(
              meta: tabs[i],
              selected: tabs[i].code == selectedCode,
              count: showCounts ? countBuilder(stats!, tabs[i].code) : null,
              onTap: () => onSelect(tabs[i].code),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusTabPill extends StatelessWidget {
  final _StatusTabMeta meta;
  final bool selected;
  final int? count;
  final VoidCallback onTap;

  const _StatusTabPill({
    required this.meta,
    required this.selected,
    required this.count,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final duration = Duration(
      milliseconds: c.motionLevel == KomaMotionLevel.reduced
          ? 0
          : (200 * c.motionLevel.scale).round(),
    );
    final unselectedFill =
        c.surfaceStyle == KomaSurfaceStyle.solid ? c.surface : c.glassFill;

    return KomaPressScale(
      onTap: onTap,
      scaleDown: 0.94,
      child: AnimatedContainer(
        duration: duration,
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 13.5, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? null : unselectedFill,
          gradient: selected
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [c.accent, c.accentDeep],
                )
              : null,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? Colors.transparent : c.border,
            width: 0.8,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: c.accent.withValues(alpha: c.isDark ? 0.30 : 0.24),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              meta.label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected ? Colors.white : c.inkSecondary,
                height: 1.1,
              ),
            ),
            if (count != null) ...[
              const SizedBox(width: 5),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: selected
                      ? Colors.white.withValues(alpha: 0.88)
                      : c.inkMuted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  height: 1.1,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StatusLoadingSkeleton extends StatelessWidget {
  final String statusLabel;
  final bool isWatchingStyle;

  const _StatusLoadingSkeleton({
    required this.statusLabel,
    required this.isWatchingStyle,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 14),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const MochiLoadingWidget(size: 42, compact: true),
                const SizedBox(width: 6),
                Text(
                  '团雀正在整理「$statusLabel」...',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: c.inkMuted,
                  ),
                ),
              ],
            ),
          ),
          for (var i = 0; i < 4; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            _CollectionCardSkeleton(isWatchingStyle: isWatchingStyle),
          ],
        ],
      ),
    );
  }
}

class _CollectionCardSkeleton extends StatelessWidget {
  final bool isWatchingStyle;

  const _CollectionCardSkeleton({required this.isWatchingStyle});

  @override
  Widget build(BuildContext context) {
    return KomaCard(
      radius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              KomaShimmerBox(
                width: isWatchingStyle ? 58 : 72,
                height: isWatchingStyle ? 80 : 100,
                radius: 12,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const KomaShimmerBox(width: 170, height: 15, radius: 6),
                    const SizedBox(height: 7),
                    const KomaShimmerBox(width: 118, height: 11, radius: 5),
                    const SizedBox(height: 10),
                    const Row(
                      children: [
                        KomaShimmerBox(width: 52, height: 18, radius: 999),
                        SizedBox(width: 8),
                        KomaShimmerBox(width: 64, height: 18, radius: 999),
                      ],
                    ),
                    if (!isWatchingStyle) ...[
                      const SizedBox(height: 12),
                      const KomaShimmerBox(
                        width: double.infinity,
                        height: 12,
                        radius: 6,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (isWatchingStyle) ...[
            const SizedBox(height: 12),
            const KomaShimmerBox(width: double.infinity, height: 5, radius: 999),
            const SizedBox(height: 11),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: List.generate(
                7,
                (_) => const KomaShimmerBox(width: 34, height: 32, radius: 9),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _GuestCollectionPromptCard extends StatelessWidget {
  final _StatusTabMeta statusMeta;
  final VoidCallback onLogin;
  final VoidCallback onBackToWatching;

  const _GuestCollectionPromptCard({
    required this.statusMeta,
    required this.onLogin,
    required this.onBackToWatching,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return KomaGlass(
      radius: 22,
      sigma: 18,
      padding: const EdgeInsets.fromLTRB(22, 28, 22, 22),
      child: Column(
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: c.accentSoft,
              shape: BoxShape.circle,
              border: Border.all(
                color: c.accent.withValues(alpha: 0.28),
                width: 0.9,
              ),
            ),
            alignment: Alignment.center,
            child: Icon(
              statusMeta.icon,
              size: 27,
              color: c.accentDeep,
            ),
          ),
          const SizedBox(height: 15),
          Text(
            '同步你的「${statusMeta.label}」收藏',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                ),
          ),
          const SizedBox(height: 8),
          Text(
            '登录后即可在沐番一站浏览全部「看过 / 想看 / 搁置 / 抛弃」收藏',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              height: 1.52,
              color: c.inkSecondary,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 7,
            runSpacing: 6,
            alignment: WrapAlignment.center,
            children: [
              KomaTagPill(label: '看过', color: c.mint, compact: true),
              KomaTagPill(label: '想看', color: c.accent, compact: true),
              KomaTagPill(label: '搁置', color: c.amber, compact: true),
              KomaTagPill(label: '抛弃', compact: true),
            ],
          ),
          const SizedBox(height: 20),
          KomaPressScale(
            onTap: onLogin,
            haptic: true,
            scaleDown: 0.96,
            child: Container(
              width: double.infinity,
              height: 46,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [c.accent, c.accentDeep],
                ),
                borderRadius: BorderRadius.circular(15),
                boxShadow: [
                  BoxShadow(
                    color: c.accent.withValues(alpha: c.isDark ? 0.30 : 0.25),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.login_rounded, size: 17, color: Colors.white),
                  SizedBox(width: 6),
                  Text(
                    '立即登录',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      letterSpacing: 0.2,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          GestureDetector(
            onTap: onBackToWatching,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Text(
                '先回到「在看」体验实时点格子',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: c.inkMuted,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CollectionSubjectCard extends StatelessWidget {
  final BgmSubject subject;
  final int statusCode;
  final bool showTypeTag;
  final VoidCallback onTap;

  const _CollectionSubjectCard({
    required this.subject,
    required this.statusCode,
    required this.showTypeTag,
    required this.onTap,
  });

  Color _statusTone(KomaColors c) {
    return switch (statusCode) {
      2 => c.mint,
      1 => c.accent,
      4 => c.amber,
      5 => c.inkMuted,
      _ => c.epBlue,
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final interest = subject.interest;
    final personalRate = interest?.rate ?? 0;
    final comment = interest?.comment.trim() ?? '';
    final tags = interest?.tags ?? const <String>[];
    final tone = _statusTone(c);

    final metaParts = <String>[
      if (showTypeTag) subject.subjectType.label,
      if (subject.platform.isNotEmpty &&
          subject.platform != subject.subjectType.label)
        subject.platform,
      if (subject.airdate.isNotEmpty) subject.airdate,
      if (subject.airdate.isEmpty &&
          subject.eps > 0 &&
          (subject.type == 2 || subject.type == 6))
        '全 ${subject.eps} ${subject.subjectType.epUnit}',
    ];
    final updatedLabel = (interest != null && interest.updatedAt > 0)
        ? formatRelativeTime(interest.updatedAt)
        : '';

    final showPausedProgress = (statusCode == 4 || statusCode == 5) &&
        interest != null &&
        interest.epStatus > 0;
    final hasPersonalFooter = comment.isNotEmpty || tags.isNotEmpty;

    return KomaCard(
      radius: 20,
      padding: const EdgeInsets.all(13),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Hero(
                tag: 'subject_cover_${subject.id}',
                child: BlurUpNetworkImage(
                  url: subject.images.card,
                  width: 72,
                  height: 100,
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 100),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            subject.displayName,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  height: 1.26,
                                  letterSpacing: -0.2,
                                ),
                          ),
                          if (subject.subtitleName.isNotEmpty) ...[
                            const SizedBox(height: 2.5),
                            Text(
                              subject.subtitleName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: c.inkMuted,
                              ),
                            ),
                          ],
                          if (metaParts.isNotEmpty ||
                              updatedLabel.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                if (metaParts.isNotEmpty)
                                  Expanded(
                                    child: Text(
                                      metaParts.join(' · '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: c.inkSecondary,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  )
                                else
                                  const Spacer(),
                                if (updatedLabel.isNotEmpty) ...[
                                  const SizedBox(width: 8),
                                  Text(
                                    updatedLabel,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: c.inkMuted,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ],
                      ),
                      if (subject.rating.score > 0 ||
                          personalRate > 0 ||
                          showPausedProgress ||
                          interest?.isPrivate == true)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Wrap(
                            spacing: 7,
                            runSpacing: 5,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (subject.rating.score > 0)
                                KomaScoreBadge(
                                  score: subject.rating.score,
                                  rank: subject.rating.rank,
                                ),
                              if (personalRate > 0)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: c.amberSoft,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: c.amber.withValues(alpha: 0.42),
                                      width: 0.75,
                                    ),
                                  ),
                                  child: Text(
                                    '我的 ★$personalRate',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: c.isDark
                                          ? c.amber
                                          : Color.lerp(c.amber, c.ink, 0.24),
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                      height: 1.15,
                                    ),
                                  ),
                                ),
                              if (showPausedProgress)
                                KomaTagPill(
                                  label: subject.eps > 0
                                      ? '停在 ${interest.epStatus}/${subject.eps} ${subject.subjectType.epUnit}'
                                      : '已看 ${interest.epStatus} ${subject.subjectType.epUnit}',
                                  color: tone,
                                  compact: true,
                                ),
                              if (interest?.isPrivate == true)
                                const KomaTagPill(
                                  label: '仅自己可见',
                                  compact: true,
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (hasPersonalFooter) ...[
            const SizedBox(height: 10),
            if (comment.isNotEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(10, 7.5, 11, 7.5),
                decoration: BoxDecoration(
                  color: c.surfaceSubtle,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: c.border.withValues(alpha: 0.8),
                    width: 0.65,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 2.5,
                      height: 14,
                      margin: const EdgeInsets.only(top: 2.5, right: 8),
                      decoration: BoxDecoration(
                        color: tone.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        comment,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.42,
                          color: c.inkSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (tags.isNotEmpty) ...[
              if (comment.isNotEmpty) const SizedBox(height: 8),
              Wrap(
                spacing: 5.5,
                runSpacing: 5,
                children: [
                  for (final tag in tags.take(6))
                    KomaTagPill(
                      label: '#$tag',
                      compact: true,
                    ),
                  if (tags.length > 6)
                    KomaTagPill(
                      label: '+${tags.length - 6}',
                      compact: true,
                    ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _PaginationFooter extends StatelessWidget {
  final bool hasMore;
  final bool isLoadingMore;
  final String? error;
  final int loadedCount;
  final String statusLabel;
  final bool showLoadedSummary;
  final VoidCallback onLoadMore;

  const _PaginationFooter({
    required this.hasMore,
    required this.isLoadingMore,
    required this.error,
    required this.loadedCount,
    required this.statusLabel,
    required this.showLoadedSummary,
    required this.onLoadMore,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);

    if (isLoadingMore) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: c.accent,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '正在加载更多「$statusLabel」...',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: c.inkMuted,
              ),
            ),
          ],
        ),
      );
    }

    if (error != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
        child: Center(
          child: KomaTagPill(
            label: error!,
            color: c.accent,
            onTap: onLoadMore,
          ),
        ),
      );
    }

    if (hasMore) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
        child: Center(
          child: KomaPressScale(
            onTap: onLoadMore,
            haptic: true,
            scaleDown: 0.94,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: c.border, width: 0.8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.expand_more_rounded,
                    size: 16,
                    color: c.accentDeep,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '加载更多',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: c.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (showLoadedSummary) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
        child: Center(
          child: Text(
            '已加载全部 $loadedCount 部$statusLabel收藏',
            style: TextStyle(
              fontSize: 11.5,
              color: c.inkMuted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      );
    }

    return const SizedBox.shrink();
  }
}

class _GuestPreviewBanner extends StatelessWidget {
  final VoidCallback onLogin;
  final VoidCallback onDismiss;

  const _GuestPreviewBanner({
    required this.onLogin,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return KomaGlass(
      radius: 18,
      sigma: 18,
      padding: const EdgeInsets.fromLTRB(13, 10, 10, 10),
      child: Row(
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: c.accentSoft,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.auto_awesome_rounded,
              size: 14,
              color: c.accentDeep,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '访客预览 · 点格子已开启本季新番实时体验，登录账号同步 Bangumi 云端',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.38,
                color: c.inkSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 8),
          KomaPressScale(
            onTap: onLogin,
            haptic: true,
            scaleDown: 0.93,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [c.sakura, c.accentDeep],
                ),
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Text(
                '登录',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          GestureDetector(
            onTap: onDismiss,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(
                Icons.close_rounded,
                size: 15,
                color: c.inkMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TodayAiringCard extends StatelessWidget {
  final BgmCalendarEntry entry;
  final VoidCallback onTap;

  const _TodayAiringCard({
    required this.entry,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final s = entry.subject;
    return SizedBox(
      width: 214,
      child: KomaCard(
        radius: 16,
        padding: const EdgeInsets.all(9),
        color: c.isDark
            ? c.surface.withValues(alpha: 0.88)
            : c.surface.withValues(alpha: 0.92),
        onTap: onTap,
        child: Row(
          children: [
            BlurUpNetworkImage(
              url: s.images.card,
              width: 60,
              height: 86,
              borderRadius: BorderRadius.circular(10),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    s.displayName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                      height: 1.28,
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (s.rating.score > 0)
                        KomaScoreBadge(
                          score: s.rating.score,
                          compact: true,
                        ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              color: c.epBlue,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              entry.watchers > 0
                                  ? '${formatCount(entry.watchers)} 人在看'
                                  : '今日更新',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: c.inkMuted,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  const _FilterPill({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return KomaPressScale(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      scaleDown: 0.94,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? c.ink : c.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? Colors.transparent : c.border,
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: selected ? c.surface : c.inkSecondary,
              ),
            ),
            if (count > 0) ...[
              const SizedBox(width: 4.5),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: selected
                      ? c.surface.withValues(alpha: 0.72)
                      : c.inkMuted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SortModePill extends StatelessWidget {
  final ProgressSortMode mode;
  final ValueChanged<ProgressSortMode> onSelect;

  const _SortModePill({
    required this.mode,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final isCustom = mode != ProgressSortMode.recentUpdated;
    return PopupMenuButton<ProgressSortMode>(
      tooltip: '调整排序方式',
      initialValue: mode,
      onSelected: onSelect,
      color: c.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: c.border, width: 0.7),
      ),
      itemBuilder: (_) => [
        for (final m in ProgressSortMode.values)
          PopupMenuItem<ProgressSortMode>(
            value: m,
            height: 40,
            child: Row(
              children: [
                Icon(
                  m == mode ? Icons.check_rounded : Icons.sort_rounded,
                  size: 16,
                  color: m == mode ? c.accentDeep : c.inkMuted,
                ),
                const SizedBox(width: 8),
                Text(
                  m.label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: m == mode ? FontWeight.w700 : FontWeight.w500,
                    color: m == mode ? c.accentDeep : c.ink,
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
        decoration: BoxDecoration(
          color: isCustom ? c.accentSoft : c.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: isCustom ? c.accent.withValues(alpha: 0.4) : c.border,
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.swap_vert_rounded,
              size: 14,
              color: isCustom ? c.accentDeep : c.inkSecondary,
            ),
            const SizedBox(width: 3),
            Text(
              mode.label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: isCustom ? c.accentDeep : c.inkSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LotteryTriggerPill extends StatelessWidget {
  final VoidCallback onTap;

  const _LotteryTriggerPill({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Tooltip(
      message: '今晚看什么',
      child: KomaPressScale(
        onTap: onTap,
        scaleDown: 0.92,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9.5, vertical: 7),
          decoration: BoxDecoration(
            color: c.accentSoft,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: c.accent.withValues(alpha: 0.34),
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.casino_outlined,
                size: 14.5,
                color: c.accentDeep,
              ),
              const SizedBox(width: 3.5),
              Text(
                '抽番',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: c.accentDeep,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DensityTogglePill extends StatelessWidget {
  final bool compact;
  final VoidCallback onToggle;

  const _DensityTogglePill({
    required this.compact,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return KomaPressScale(
      onTap: onToggle,
      scaleDown: 0.92,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: compact ? c.accentSoft : c.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: compact ? c.accent.withValues(alpha: 0.35) : c.border,
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              compact
                  ? Icons.view_stream_rounded
                  : Icons.grid_view_rounded,
              size: 14,
              color: compact ? c.accentDeep : c.inkSecondary,
            ),
            const SizedBox(width: 4),
            Text(
              compact ? '紧凑' : '舒展',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: compact ? c.accentDeep : c.inkSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WatchingSubjectCard extends StatelessWidget {
  static const _weekdays = ['', '周一', '周二', '周三', '周四', '周五', '周六', '周日'];

  final BgmSubject subject;
  final List<BgmEpisode>? episodes;
  final bool loadingEpisodes;
  final bool compactMode;
  final bool expanded;
  final bool isPinned;
  final bool isAuthenticated;
  final bool showTypeTag;
  final BangumiApiClient api;
  final VoidCallback onOpenSubject;
  final VoidCallback onTogglePin;
  final VoidCallback onQuickWatchNext;
  final VoidCallback onToggleExpand;
  final Future<void> Function(BgmEpisode ep) onToggleEpisode;
  final Future<void> Function(BgmEpisode ep, BgmEpisodeStatus status)
      onSetEpisodeStatus;
  final Future<void> Function(BgmEpisode ep) onBatchWatchUpTo;
  final Future<void> Function({int epDelta, int volDelta}) onStepBook;

  const _WatchingSubjectCard({
    required this.subject,
    required this.episodes,
    required this.loadingEpisodes,
    required this.compactMode,
    required this.expanded,
    required this.isPinned,
    required this.isAuthenticated,
    required this.showTypeTag,
    required this.api,
    required this.onOpenSubject,
    required this.onTogglePin,
    required this.onQuickWatchNext,
    required this.onToggleExpand,
    required this.onToggleEpisode,
    required this.onSetEpisodeStatus,
    required this.onBatchWatchUpTo,
    required this.onStepBook,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final isEpisodic = subject.type == 2 || subject.type == 6;
    final eps = episodes ?? const [];
    final mainEps = eps.where((e) => e.type == 0).toList();

    // Progress metrics
    final int watchedCount;
    final int totalCount;
    BgmEpisode? nextEp;

    if (isEpisodic && mainEps.isNotEmpty) {
      watchedCount =
          mainEps.where((e) => e.status == BgmEpisodeStatus.done).length;
      totalCount = math.max(mainEps.length, subject.eps);
      for (final e in mainEps) {
        if (e.status == BgmEpisodeStatus.none && e.isAired) {
          nextEp = e;
          break;
        }
      }
      nextEp ??= mainEps.cast<BgmEpisode?>().firstWhere(
            (e) => e!.status != BgmEpisodeStatus.done,
            orElse: () => null,
          );
    } else {
      watchedCount = subject.interest?.epStatus ?? 0;
      totalCount = subject.eps;
    }

    final double progress = totalCount > 0
        ? (watchedCount / totalCount).clamp(0.0, 1.0)
        : (watchedCount > 0 ? 1.0 : 0.0);
    final bool allDone = isEpisodic && mainEps.isNotEmpty && nextEp == null;

    final weekdayStr = (subject.weekday >= 1 && subject.weekday <= 7)
        ? '每${_weekdays[subject.weekday]}'
        : '';

    return KomaCard(
      radius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top row: Hero cover + titles + quick "+1 话" capsule
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                onTap: onOpenSubject,
                child: Hero(
                  tag: 'subject_cover_${subject.id}',
                  child: BlurUpNetworkImage(
                    url: subject.images.card,
                    width: 58,
                    height: 80,
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onOpenSubject,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        subject.displayName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              height: 1.26,
                              letterSpacing: -0.2,
                            ),
                      ),
                      if (subject.subtitleName.isNotEmpty) ...[
                        const SizedBox(height: 2.5),
                        Text(
                          subject.subtitleName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: c.inkMuted,
                          ),
                        ),
                      ],
                      const SizedBox(height: 7),
                      Wrap(
                        spacing: 7,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (isPinned)
                            KomaTagPill(
                              label: '置顶',
                              color: c.accent,
                              compact: true,
                            ),
                          if (showTypeTag)
                            KomaTagPill(
                              label: subject.subjectType.label,
                              compact: true,
                            ),
                          if (weekdayStr.isNotEmpty)
                            Text(
                              weekdayStr,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: c.accentDeep,
                              ),
                            ),
                          if (subject.rating.score > 0)
                            KomaScoreBadge(
                              score: subject.rating.score,
                              compact: true,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  KomaPressScale(
                    onTap: onTogglePin,
                    haptic: true,
                    scaleDown: 0.88,
                    child: Tooltip(
                      message: isPinned ? '取消置顶' : '置顶条目',
                      child: Container(
                        width: 28,
                        height: 28,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: isPinned ? c.accentSoft : c.surfaceSubtle,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(
                            color: isPinned
                                ? c.accent.withValues(alpha: 0.45)
                                : c.border,
                            width: 0.7,
                          ),
                        ),
                        child: Icon(
                          isPinned
                              ? Icons.push_pin_rounded
                              : Icons.push_pin_outlined,
                          size: 14,
                          color: isPinned ? c.accentDeep : c.inkMuted,
                        ),
                      ),
                    ),
                  ),
                  if (isEpisodic) ...[
                    const SizedBox(height: 6),
                    _QuickPlusOneButton(
                      unit: subject.subjectType.epUnit,
                      allDone: allDone,
                      enabled: nextEp != null,
                      onTap: onQuickWatchNext,
                    ),
                  ],
                ],
              ),
            ],
          ),

          const SizedBox(height: 12),

          // Progress metadata + silky hairline gradient bar
          Row(
            children: [
              Text(
                totalCount > 0
                    ? '$watchedCount / $totalCount ${subject.subjectType.epUnit}'
                    : '已看 $watchedCount ${subject.subjectType.epUnit}',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: c.inkSecondary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (nextEp != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '下一${subject.subjectType.epUnit} · ${nextEp.sortLabel} ${nextEp.nameCn.isNotEmpty ? nextEp.nameCn : nextEp.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: c.inkMuted,
                    ),
                  ),
                ),
              ] else
                const Spacer(),
              if (totalCount > 0) ...[
                const SizedBox(width: 6),
                Text(
                  '${(progress * 100).round()}%',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: allDone ? c.mint : c.epBlue,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          _ProgressHairlineBar(progress: progress, allDone: allDone),

          const SizedBox(height: 11),

          // Interactive Episode Grid OR Book/Manga Steppers
          if (isEpisodic)
            AnimatedSize(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: loadingEpisodes && eps.isEmpty
                  ? Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: List.generate(
                        8,
                        (_) => KomaShimmerBox(
                          width: compactMode ? 32 : 36,
                          height: compactMode ? 30 : 34,
                          radius: 9,
                        ),
                      ),
                    )
                  : eps.isNotEmpty
                      ? EpisodeGridWidget(
                          episodes: eps,
                          subjectId: subject.id,
                          subjectTitle: subject.displayName,
                          compact: compactMode,
                          singleRowPreview: compactMode,
                          maxVisibleMain: compactMode ? 16 : 24,
                          expanded: expanded,
                          isAuthenticated: isAuthenticated,
                          api: api,
                          onToggleExpand: onToggleExpand,
                          onToggleEpisode: onToggleEpisode,
                          onSetStatus: onSetEpisodeStatus,
                          onBatchWatchUpTo: onBatchWatchUpTo,
                        )
                      : Text(
                          '暂无章节格子信息，轻点封面查看条目详情',
                          style: TextStyle(fontSize: 12, color: c.inkMuted),
                        ),
            )
          else
            _BookProgressSteppers(
              epStatus: subject.interest?.epStatus ?? 0,
              epTotal: subject.eps,
              volStatus: subject.interest?.volStatus ?? 0,
              volTotal: subject.volumes,
              epUnit: subject.subjectType.epUnit,
              onStepEp: (delta) => onStepBook(epDelta: delta),
              onStepVol: (delta) => onStepBook(volDelta: delta),
            ),
        ],
      ),
    );
  }
}

class _QuickPlusOneButton extends StatelessWidget {
  final String unit;
  final bool allDone;
  final bool enabled;
  final VoidCallback onTap;

  const _QuickPlusOneButton({
    required this.unit,
    required this.allDone,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    if (allDone) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: c.mintSoft,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: c.mint.withValues(alpha: 0.35),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_rounded, size: 13.5, color: c.mint),
            const SizedBox(width: 3),
            Text(
              '已追平',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: c.mint,
              ),
            ),
          ],
        ),
      );
    }

    return KomaPressScale(
      onTap: enabled ? onTap : null,
      scaleDown: 0.90,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 180),
        opacity: enabled ? 1.0 : 0.45,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7.5),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [c.sakura, c.accentDeep],
            ),
            borderRadius: BorderRadius.circular(999),
            boxShadow: [
              BoxShadow(
                color: c.accent.withValues(alpha: c.isDark ? 0.34 : 0.30),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Text(
            '+1 $unit',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              letterSpacing: 0.2,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProgressHairlineBar extends StatelessWidget {
  final double progress;
  final bool allDone;

  const _ProgressHairlineBar({
    required this.progress,
    required this.allDone,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: Container(
        height: 4.5,
        width: double.infinity,
        color: c.surfaceSubtle,
        alignment: Alignment.centerLeft,
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: progress),
          duration: const Duration(milliseconds: 420),
          curve: Curves.easeOutCubic,
          builder: (context, value, _) {
            return FractionallySizedBox(
              widthFactor: value.clamp(0.0, 1.0),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  gradient: LinearGradient(
                    colors: allDone
                        ? [c.epBlue, c.mint]
                        : [c.epBlue, c.accent],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _BookProgressSteppers extends StatelessWidget {
  final int epStatus;
  final int epTotal;
  final int volStatus;
  final int volTotal;
  final String epUnit;
  final ValueChanged<int> onStepEp;
  final ValueChanged<int> onStepVol;

  const _BookProgressSteppers({
    required this.epStatus,
    required this.epTotal,
    required this.volStatus,
    required this.volTotal,
    required this.epUnit,
    required this.onStepEp,
    required this.onStepVol,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _StepperPill(
            label: epUnit,
            current: epStatus,
            total: epTotal,
            onDecrement: epStatus > 0 ? () => onStepEp(-1) : null,
            onIncrement:
                (epTotal == 0 || epStatus < epTotal) ? () => onStepEp(1) : null,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _StepperPill(
            label: '卷',
            current: volStatus,
            total: volTotal,
            onDecrement: volStatus > 0 ? () => onStepVol(-1) : null,
            onIncrement: (volTotal == 0 || volStatus < volTotal)
                ? () => onStepVol(1)
                : null,
          ),
        ),
      ],
    );
  }
}

class _StepperPill extends StatelessWidget {
  final String label;
  final int current;
  final int total;
  final VoidCallback? onDecrement;
  final VoidCallback? onIncrement;

  const _StepperPill({
    required this.label,
    required this.current,
    required this.total,
    this.onDecrement,
    this.onIncrement,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.border, width: 0.7),
      ),
      child: Row(
        children: [
          _StepperIconBtn(
            icon: Icons.remove_rounded,
            enabled: onDecrement != null,
            onTap: onDecrement,
          ),
          Expanded(
            child: Column(
              children: [
                Text(
                  total > 0 ? '$current / $total' : '$current',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 10,
                    color: c.inkMuted,
                  ),
                ),
              ],
            ),
          ),
          _StepperIconBtn(
            icon: Icons.add_rounded,
            highlighted: true,
            enabled: onIncrement != null,
            onTap: onIncrement,
          ),
        ],
      ),
    );
  }
}

class _StepperIconBtn extends StatelessWidget {
  final IconData icon;
  final bool highlighted;
  final bool enabled;
  final VoidCallback? onTap;

  const _StepperIconBtn({
    required this.icon,
    this.highlighted = false,
    required this.enabled,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return KomaPressScale(
      onTap: enabled ? onTap : null,
      scaleDown: 0.88,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 150),
        opacity: enabled ? 1.0 : 0.35,
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: highlighted ? c.accent : c.surface,
            borderRadius: BorderRadius.circular(8),
            border: highlighted
                ? null
                : Border.all(color: c.border, width: 0.7),
          ),
          alignment: Alignment.center,
          child: Icon(
            icon,
            size: 16,
            color: highlighted ? Colors.white : c.ink,
          ),
        ),
      ),
    );
  }
}

class _EmptyProgressState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onAction;

  const _EmptyProgressState({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 48, 32, 32),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: c.accentSoft,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 26, color: c.accentDeep),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              height: 1.48,
              color: c.inkMuted,
            ),
          ),
          const SizedBox(height: 18),
          KomaTagPill(
            label: actionLabel,
            color: c.accent,
            filled: true,
            onTap: onAction,
          ),
        ],
      ),
    );
  }
}

enum _LotteryPool {
  watching('在看列表'),
  trending('本季热门'),
  wish('想看列表');

  final String label;
  const _LotteryPool(this.label);
}

enum _LotteryActionType { openSubject, openAuth }

class _LotterySheetResult {
  final _LotteryActionType action;
  final BgmSubject? subject;

  const _LotterySheetResult.openSubject(this.subject)
      : action = _LotteryActionType.openSubject;

  const _LotterySheetResult.openAuth()
      : action = _LotteryActionType.openAuth,
        subject = null;
}

class _AnimeLotterySheet extends StatefulWidget {
  final List<BgmSubject> watchingSubjects;
  final bool watchingPreloaded;
  final List<BgmSubject>? wishSubjects;
  final bool preferWishPool;
  final BangumiApiClient api;
  final bool isAuthenticated;

  const _AnimeLotterySheet({
    required this.watchingSubjects,
    this.watchingPreloaded = true,
    this.wishSubjects,
    this.preferWishPool = false,
    required this.api,
    required this.isAuthenticated,
  });

  @override
  State<_AnimeLotterySheet> createState() => _AnimeLotterySheetState();
}

class _AnimeLotterySheetState extends State<_AnimeLotterySheet> {
  static const List<int> _rouletteDelaysMs = [
    42,
    46,
    52,
    58,
    66,
    76,
    88,
    102,
    118,
    136,
    152,
    164,
  ];

  final math.Random _rng = math.Random();
  late _LotteryPool _pool;
  late final Map<_LotteryPool, List<BgmSubject>> _poolCache;
  final Map<_LotteryPool, bool> _poolLoading = {};
  final Map<_LotteryPool, String?> _poolError = {};

  BgmSubject? _displayedSubject;
  BgmSubject? _lastPicked;
  bool _spinning = false;
  bool _landed = false;
  int _spinToken = 0;
  int _flipSerial = 0;
  Timer? _spinTimer;

  @override
  void initState() {
    super.initState();
    _poolCache = {
      if (widget.watchingPreloaded)
        _LotteryPool.watching: List<BgmSubject>.from(widget.watchingSubjects),
      if (widget.wishSubjects != null)
        _LotteryPool.wish: List<BgmSubject>.from(widget.wishSubjects!),
    };
    if (widget.preferWishPool && widget.isAuthenticated) {
      _pool = _LotteryPool.wish;
    } else if (widget.watchingSubjects.isNotEmpty) {
      _pool = _LotteryPool.watching;
    } else {
      _pool = _LotteryPool.trending;
    }
    if (!_poolCache.containsKey(_pool)) {
      unawaited(_ensurePoolLoaded(_pool));
    }
  }

  @override
  void dispose() {
    _spinTimer?.cancel();
    super.dispose();
  }

  Future<void> _ensurePoolLoaded(
    _LotteryPool pool, {
    bool force = false,
  }) async {
    if (pool == _LotteryPool.wish && !widget.isAuthenticated) return;
    if (!force &&
        (_poolCache.containsKey(pool) || _poolLoading[pool] == true)) {
      return;
    }

    setState(() {
      _poolLoading[pool] = true;
      _poolError[pool] = null;
    });

    try {
      final List<BgmSubject> list;
      if (pool == _LotteryPool.watching) {
        list = widget.isAuthenticated
            ? await widget.api.getMyCollections(collectionType: 3, limit: 30)
            : await widget.api.getTrendingSubjects(type: 2, limit: 6);
      } else if (pool == _LotteryPool.trending) {
        list = await widget.api.getTrendingSubjects(type: 2, limit: 24);
      } else {
        list = await widget.api.getMyCollections(collectionType: 1, limit: 30);
      }
      if (!mounted) return;
      setState(() {
        _poolCache[pool] = list;
        _poolLoading[pool] = false;
        _poolError[pool] = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _poolLoading[pool] = false;
        _poolError[pool] = '候选番单加载失败，请轻点重试';
      });
    }
  }

  void _selectPool(_LotteryPool next) {
    if (_pool == next) return;
    HapticFeedback.selectionClick();
    _spinTimer?.cancel();
    _spinToken++;
    setState(() {
      _pool = next;
      _spinning = false;
      _landed = false;
      _displayedSubject = null;
    });
    _ensurePoolLoaded(next);
  }

  void _startSpin() {
    final candidates = _poolCache[_pool] ?? const <BgmSubject>[];
    if (candidates.isEmpty || _spinning) return;

    _spinTimer?.cancel();
    final token = ++_spinToken;

    // Pick tonight's winner, avoiding immediate repeat when possible.
    final BgmSubject winner;
    if (candidates.length == 1) {
      winner = candidates.first;
    } else {
      final freshPool = candidates
          .where((s) => s.id != _lastPicked?.id)
          .toList(growable: false);
      final source = freshPool.isNotEmpty ? freshPool : candidates;
      winner = source[_rng.nextInt(source.length)];
    }

    final motion = KomaColors.of(context).motionLevel;
    if (motion == KomaMotionLevel.reduced || candidates.length == 1) {
      HapticFeedback.mediumImpact();
      setState(() {
        _displayedSubject = winner;
        _lastPicked = winner;
        _spinning = false;
        _landed = true;
        _flipSerial++;
      });
      return;
    }

    // Build a decelerating ~1.1s roulette sequence ending cleanly on winner.
    final stepCount = _rouletteDelaysMs.length;
    final sequence = <BgmSubject>[];
    BgmSubject? prev = _displayedSubject;
    for (var i = 0; i < stepCount - 1; i++) {
      BgmSubject pick;
      var attempts = 0;
      do {
        pick = candidates[_rng.nextInt(candidates.length)];
        attempts++;
      } while (attempts < 8 &&
          (pick.id == prev?.id ||
              (i == stepCount - 2 && pick.id == winner.id)));
      sequence.add(pick);
      prev = pick;
    }
    sequence.add(winner);

    final speedScale = motion == KomaMotionLevel.snappy ? 0.70 : 1.0;

    HapticFeedback.selectionClick();
    setState(() {
      _spinning = true;
      _landed = false;
      _displayedSubject = sequence.first;
      _flipSerial++;
    });

    void scheduleStep(int step) {
      if (step >= sequence.length) return;
      final delayMs = (_rouletteDelaysMs[step] * speedScale).round();
      _spinTimer = Timer(Duration(milliseconds: delayMs), () {
        if (!mounted || token != _spinToken) return;
        final isLast = step == sequence.length - 1;
        if (isLast) {
          HapticFeedback.mediumImpact();
          setState(() {
            _displayedSubject = winner;
            _lastPicked = winner;
            _spinning = false;
            _landed = true;
            _flipSerial++;
          });
        } else {
          HapticFeedback.selectionClick();
          setState(() {
            _displayedSubject = sequence[step];
            _flipSerial++;
          });
          scheduleStep(step + 1);
        }
      });
    }

    scheduleStep(1);
  }

  void _openSubject(BgmSubject subject) {
    HapticFeedback.lightImpact();
    Navigator.of(context).pop(_LotterySheetResult.openSubject(subject));
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final candidates = _poolCache[_pool] ?? const <BgmSubject>[];
    final isLoading = _poolLoading[_pool] == true;
    final error = _poolError[_pool];
    final needsLogin =
        _pool == _LotteryPool.wish && !widget.isAuthenticated;
    final canSpin = !needsLogin && !isLoading && candidates.isNotEmpty;
    final maxH = MediaQuery.sizeOf(context).height * 0.84;

    return Container(
      constraints: BoxConstraints(maxHeight: maxH),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(top: BorderSide(color: c.border, width: 0.8)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Drag handle
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.border,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // Header
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: c.accentSoft,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                        color: c.accent.withValues(alpha: 0.28),
                        width: 0.7,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.casino_outlined,
                      size: 18,
                      color: c.accentDeep,
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '今晚看什么',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                              ),
                        ),
                        Text(
                          '随机抽一部，终结选番困难',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: c.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!needsLogin && !isLoading && candidates.isNotEmpty)
                    KomaTagPill(
                      label: '${candidates.length} 部候选',
                      compact: true,
                    ),
                ],
              ),

              const SizedBox(height: 15),

              // Pool selector pills
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                child: Row(
                  children: [
                    for (var i = 0; i < _LotteryPool.values.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      _LotteryPoolPill(
                        label: _LotteryPool.values[i].label,
                        selected: _pool == _LotteryPool.values[i],
                        onTap: () => _selectPool(_LotteryPool.values[i]),
                      ),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 16),

              // Stage Card: loading / auth gate / error / empty / preview / roulette showcase
              _buildStage(
                context,
                c: c,
                candidates: candidates,
                isLoading: isLoading,
                error: error,
                needsLogin: needsLogin,
              ),

              const SizedBox(height: 18),

              // Action Controls
              if (_landed && !_spinning && _displayedSubject != null)
                Row(
                  children: [
                    Expanded(
                      flex: 4,
                      child: KomaPressScale(
                        onTap: _startSpin,
                        scaleDown: 0.95,
                        child: Container(
                          height: 46,
                          decoration: BoxDecoration(
                            color: c.surfaceSubtle,
                            borderRadius: BorderRadius.circular(15),
                            border: Border.all(color: c.border, width: 0.9),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.refresh_rounded,
                                size: 17,
                                color: c.ink,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                '再抽一次',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: c.ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 6,
                      child: KomaPressScale(
                        onTap: () => _openSubject(_displayedSubject!),
                        scaleDown: 0.95,
                        child: Container(
                          height: 46,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [c.sakura, c.accentDeep],
                            ),
                            borderRadius: BorderRadius.circular(15),
                            boxShadow: [
                              BoxShadow(
                                color: c.accent.withValues(
                                  alpha: c.isDark ? 0.30 : 0.26,
                                ),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                '直达条目',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                              SizedBox(width: 5),
                              Icon(
                                Icons.arrow_forward_rounded,
                                size: 17,
                                color: Colors.white,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              else
                KomaPressScale(
                  onTap: canSpin && !_spinning ? _startSpin : null,
                  scaleDown: 0.96,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 180),
                    opacity: canSpin ? 1.0 : 0.45,
                    child: Container(
                      width: double.infinity,
                      height: 48,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [c.sakura, c.accentDeep],
                        ),
                        borderRadius: BorderRadius.circular(15),
                        boxShadow: canSpin
                            ? [
                                BoxShadow(
                                  color: c.accent.withValues(
                                    alpha: c.isDark ? 0.30 : 0.24,
                                  ),
                                  blurRadius: 12,
                                  offset: const Offset(0, 4),
                                ),
                              ]
                            : null,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (_spinning) ...[
                            const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Text(
                              '正在抽取今晚片单...',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ] else ...[
                            const Icon(
                              Icons.casino_outlined,
                              size: 18,
                              color: Colors.white,
                            ),
                            const SizedBox(width: 7),
                            const Text(
                              '帮我抽一部',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStage(
    BuildContext context, {
    required KomaColors c,
    required List<BgmSubject> candidates,
    required bool isLoading,
    required String? error,
    required bool needsLogin,
  }) {
    if (needsLogin) {
      return _buildPlaceholderBox(
        c,
        icon: Icons.favorite_border_rounded,
        title: '登录后可抽取「想看列表」',
        subtitle: '同步你在 Bangumi 收藏的想看清单，今晚不再选择困难',
        actionLabel: '去登录',
        onAction: () =>
            Navigator.of(context).pop(const _LotterySheetResult.openAuth()),
      );
    }

    if (isLoading) {
      return Container(
        width: double.infinity,
        height: 174,
        decoration: BoxDecoration(
          color: c.surfaceSubtle,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: c.border, width: 0.8),
        ),
        alignment: Alignment.center,
        child: const MochiLoadingWidget(
          size: 54,
          compact: true,
          label: '正在整理候选番单...',
        ),
      );
    }

    if (error != null && candidates.isEmpty) {
      return _buildPlaceholderBox(
        c,
        icon: Icons.wifi_off_rounded,
        title: error,
        subtitle: '检查网络后点击下方按钮重新拉取',
        actionLabel: '重新加载',
        onAction: () => _ensurePoolLoaded(_pool, force: true),
      );
    }

    if (candidates.isEmpty) {
      return _buildPlaceholderBox(
        c,
        icon: Icons.auto_awesome_outlined,
        title: '「${_pool.label}」暂时空空如也',
        subtitle: _pool == _LotteryPool.trending
            ? '暂时没有拉取到本季热门动画，请稍后重试'
            : '可以切换到「本季热门」随机发掘一部口碑新番',
        actionLabel: _pool == _LotteryPool.trending ? '重试' : '试试本季热门',
        onAction: () {
          if (_pool == _LotteryPool.trending) {
            _ensurePoolLoaded(_pool, force: true);
          } else {
            _selectPool(_LotteryPool.trending);
          }
        },
      );
    }

    if (_displayedSubject == null) {
      final previewCovers = candidates.take(3).toList();
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
        decoration: BoxDecoration(
          color: c.surfaceSubtle,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: c.border, width: 0.8),
        ),
        child: Column(
          children: [
            SizedBox(
              height: 92,
              width: 170,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  for (var i = 0; i < previewCovers.length; i++)
                    Transform.translate(
                      offset: Offset((i - (previewCovers.length - 1) / 2) * 34, i == 1 ? -4 : 4),
                      child: Transform.rotate(
                        angle: (i - (previewCovers.length - 1) / 2) * 0.12,
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(
                                  alpha: c.isDark ? 0.34 : 0.14,
                                ),
                                blurRadius: 10,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: BlurUpNetworkImage(
                            url: previewCovers[i].images.card,
                            width: 58,
                            height: 82,
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '已备好 ${candidates.length} 部${_pool.label}候选',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              '点一下「帮我抽一部」，让命运替你点开今晚的第一集',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: c.inkMuted),
            ),
          ],
        ),
      );
    }

    final subject = _displayedSubject!;
    final isReduced = c.motionLevel == KomaMotionLevel.reduced;
    final switcherDuration = _spinning
        ? const Duration(milliseconds: 55)
        : Duration(milliseconds: isReduced ? 0 : 220);

    return GestureDetector(
      onTap: _landed && !_spinning ? () => _openSubject(subject) : null,
      child: AnimatedContainer(
        duration: Duration(milliseconds: isReduced ? 0 : 240),
        curve: Curves.easeOutCubic,
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _landed
              ? Color.lerp(c.surfaceSubtle, c.accent, c.isDark ? 0.08 : 0.05)
              : c.surfaceSubtle,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: _landed
                ? c.accent.withValues(alpha: c.isDark ? 0.45 : 0.42)
                : c.border,
            width: _landed ? 1.1 : 0.8,
          ),
          boxShadow: _landed
              ? [
                  BoxShadow(
                    color: c.accent.withValues(alpha: c.isDark ? 0.16 : 0.12),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ]
              : null,
        ),
        child: AnimatedSwitcher(
          duration: switcherDuration,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, anim) {
            if (isReduced) return child;
            return FadeTransition(
              opacity: anim,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: Offset(0, _spinning ? 0.08 : 0.04),
                  end: Offset.zero,
                ).animate(anim),
                child: child,
              ),
            );
          },
          child: Row(
            key: ValueKey('lottery_${subject.id}_$_flipSerial'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Prominent Hero Showcase Cover
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: c.isDark ? 0.34 : 0.15,
                      ),
                      blurRadius: 12,
                      offset: const Offset(0, 5),
                    ),
                  ],
                ),
                child: BlurUpNetworkImage(
                  url: subject.images.card,
                  width: 102,
                  height: 144,
                  borderRadius: BorderRadius.circular(14),
                  blurTransition: !_spinning,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 144),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          KomaTagPill(
                            label: _spinning ? '摇号切换中...' : '✨ 今晚就看这部',
                            color: _spinning ? c.inkSecondary : c.accentDeep,
                            compact: true,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            subject.displayName,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  height: 1.25,
                                ),
                          ),
                          if (subject.subtitleName.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              subject.subtitleName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: c.inkMuted,
                              ),
                            ),
                          ],
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            KomaScoreBadge(
                              score: subject.rating.score,
                              total: subject.rating.total,
                              rank: subject.rating.rank,
                              compact: true,
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                KomaTagPill(
                                  label: subject.subjectType.label,
                                  compact: true,
                                ),
                                if (subject.eps > 0)
                                  KomaTagPill(
                                    label:
                                        '全 ${subject.eps} ${subject.subjectType.epUnit}',
                                    compact: true,
                                  ),
                                if (subject.interest != null &&
                                    subject.interest!.epStatus > 0)
                                  KomaTagPill(
                                    label:
                                        '已看 ${subject.interest!.epStatus} ${subject.subjectType.epUnit}',
                                    color: c.epBlue,
                                    compact: true,
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPlaceholderBox(
    KomaColors c, {
    required IconData icon,
    required String title,
    required String subtitle,
    required String actionLabel,
    required VoidCallback onAction,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.border, width: 0.8),
      ),
      child: Column(
        children: [
          Icon(icon, size: 28, color: c.accentDeep),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: c.ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: c.inkMuted,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          KomaTagPill(
            label: actionLabel,
            color: c.accent,
            filled: true,
            onTap: onAction,
          ),
        ],
      ),
    );
  }
}

class _LotteryPoolPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _LotteryPoolPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return KomaPressScale(
      onTap: onTap,
      scaleDown: 0.94,
      child: AnimatedContainer(
        duration: Duration(
          milliseconds: (180 * c.motionLevel.scale).round(),
        ),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? c.ink : c.surfaceSubtle,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? Colors.transparent : c.border,
            width: 0.8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
            color: selected ? c.surface : c.inkSecondary,
          ),
        ),
      ),
    );
  }
}
