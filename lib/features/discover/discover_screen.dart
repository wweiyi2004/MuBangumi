import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/bangumi_api.dart';
import '../../core/models/bangumi_models.dart';
import '../../core/navigation/koma_navigator.dart';
import '../../core/storage/app_database.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/widgets/koma_brand.dart';
import '../../core/widgets/koma_ui.dart';
import '../schedule/state/schedule_controller.dart';

/// Discover hub featuring three curated editorial tabs:
/// 1. 精选榜单 (Spotlight Carousel + Trending & Multi-Ranking Lists)
/// 2. 分类筛选 (Bilibili-style Collapsible Multi-Facet Index Filter)
/// 3. 每日放送 (Weekly Airing Calendar)
class DiscoverScreen extends ConsumerStatefulWidget {
  const DiscoverScreen({super.key});

  @override
  ConsumerState<DiscoverScreen> createState() => _DiscoverScreenState();
}

enum _RankSortMode {
  trending('本季飙升', 'trends', Icons.local_fire_department_rounded),
  rank('全站总榜', 'rank', Icons.workspace_premium_rounded),
  collects('人气收藏', 'collects', Icons.favorite_rounded),
  date('近期新作', 'date', Icons.schedule_rounded);

  final String label;
  final String apiSort;
  final IconData icon;
  const _RankSortMode(this.label, this.apiSort, this.icon);
}

class _IndexSortOption {
  final String key;
  final String label;
  const _IndexSortOption(this.key, this.label);
}

class _SeasonOption {
  final int? month;
  final String label;
  const _SeasonOption(this.month, this.label);
}

class _DiscoverScreenState extends ConsumerState<DiscoverScreen> {
  static const List<BgmSubjectType> _subjectTypes = [
    BgmSubjectType.anime,
    BgmSubjectType.book,
    BgmSubjectType.music,
    BgmSubjectType.game,
    BgmSubjectType.real,
  ];

  static const List<_IndexSortOption> _indexSorts = [
    _IndexSortOption('rank', '综合排名'),
    _IndexSortOption('trends', '近期热度'),
    _IndexSortOption('collects', '收藏人气'),
    _IndexSortOption('date', '发售日期'),
  ];

  static const List<int?> _filterYears = [
    null,
    2026,
    2025,
    2024,
    2023,
    2022,
    2021,
    2020,
    2019,
    2018,
    2015,
  ];

  static const List<_SeasonOption> _filterSeasons = [
    _SeasonOption(null, '全年'),
    _SeasonOption(1, '1月冬'),
    _SeasonOption(4, '4月春'),
    _SeasonOption(7, '7月夏'),
    _SeasonOption(10, '10月秋'),
  ];

  static const List<String?> _filterGenres = [
    null,
    '原创',
    '漫改',
    '轻改',
    '游戏改',
    '科幻',
    '恋爱',
    '悬疑',
    '日常',
    '治愈',
    '奇幻',
    '战斗',
    '校园',
    '百合',
    '催泪',
    '搞笑',
    '推理',
    '赛博朋克',
  ];

  static const List<String?> _filterFormats = [
    null,
    '日本',
    '中国',
    '欧美',
    'TV',
    '剧场版',
    'OVA',
    'WEB',
  ];

  static const List<String> _weekdayShort = [
    '一',
    '二',
    '三',
    '四',
    '五',
    '六',
    '日',
  ];

  static const List<String> _weekdayFull = [
    '星期一',
    '星期二',
    '星期三',
    '星期四',
    '星期五',
    '星期六',
    '星期日',
  ];

  int _tabIndex = 0;

  // ==================== TAB 1: 精选榜单 STATE ====================
  final ScrollController _rankScrollCtrl = ScrollController();
  late final PageController _spotlightCtrl;
  int _spotlightPage = 0;
  BgmSubjectType _rankType = BgmSubjectType.anime;
  _RankSortMode _rankMode = _RankSortMode.trending;
  List<BgmSubject> _spotlightItems = const [];
  List<BgmSubject> _rankItems = const [];
  bool _spotlightLoading = true;
  bool _rankLoading = true;
  bool _rankLoadingMore = false;
  bool _rankHasMore = true;
  int _rankPage = 1;
  String? _rankError;
  int _rankRequestSeq = 0;
  int _spotlightRequestSeq = 0;
  String? _rankLoadedKey;
  int? _spotlightLoadedType;

  /// Per-(type, mode) memory cache + SQLite snapshot backing for 0ms instant tab
  /// switches between 本季飙升 / 全站总榜 / 人气收藏 / 近期新作.
  static const Duration _rankCacheFreshTtl = Duration(minutes: 5);
  final Map<String, ({List<BgmSubject> items, bool hasMore, int page, DateTime fetchedAt})>
      _rankCache = {};
  final Map<int, ({List<BgmSubject> items, DateTime fetchedAt})> _spotlightCache =
      {};
  final Set<String> _prefetchingRankKeys = {};

  // ==================== TAB 2: 分类筛选 STATE ====================
  final ScrollController _filterScrollCtrl = ScrollController();
  bool _filterInitialized = false;
  bool _filterCollapsed = false;
  bool _filterPinnedExpanded = false;
  double _filterExpandedScrollAnchor = 0;
  bool _filterGridMode = true;
  BgmSubjectType _filterType = BgmSubjectType.anime;
  String _filterSort = 'rank';
  int? _filterYear;
  int? _filterMonth;
  String? _filterGenre;
  String? _filterFormat;
  List<BgmSubject> _filterItems = const [];
  int _filterTotal = 0;
  bool _filterLoading = false;
  bool _filterLoadingMore = false;
  bool _filterHasMore = true;
  int _filterPage = 1;
  String? _filterError;
  int _filterRequestSeq = 0;
  String? _filterLoadedKey;

  // ==================== TAB 3: 每日放送 STATE ====================
  bool _calendarInitialized = false;
  bool _calendarLoading = false;
  String? _calendarError;
  Map<int, List<BgmCalendarEntry>> _calendarMap = const {};
  late int _selectedWeekday;

  @override
  void initState() {
    super.initState();
    _selectedWeekday = DateTime.now().weekday.clamp(1, 7);
    _spotlightCtrl = PageController(viewportFraction: 0.87);
    _rankScrollCtrl.addListener(_onRankScroll);
    _filterScrollCtrl.addListener(_onFilterScroll);

    _loadSpotlight();
    _loadRankings(reset: true);
  }

  @override
  void dispose() {
    _rankScrollCtrl.dispose();
    _spotlightCtrl.dispose();
    _filterScrollCtrl.dispose();
    super.dispose();
  }

  void _switchTab(int index) {
    if (_tabIndex == index) return;
    HapticFeedback.selectionClick();
    setState(() => _tabIndex = index);
    if (index == 1 && !_filterInitialized) {
      _filterInitialized = true;
      _loadFilteredSubjects(reset: true);
    } else if (index == 2 && !_calendarInitialized) {
      _calendarInitialized = true;
      _loadCalendar();
    }
  }

  // ==================== TAB 1 LOGIC ====================

  void _onRankScroll() {
    if (!_rankScrollCtrl.hasClients) return;
    final pos = _rankScrollCtrl.position;
    if (pos.pixels >= pos.maxScrollExtent - 340 &&
        !_rankLoading &&
        !_rankLoadingMore &&
        _rankHasMore) {
      _loadRankings(reset: false);
    }
  }

  String _rankCacheKey(BgmSubjectType type, _RankSortMode mode) =>
      '${type.code}_${mode.name}';

  Map<String, dynamic> _encodeSubjectSnapshot(BgmSubject s) => {
        'id': s.id,
        'type': s.type,
        'name': s.name,
        'name_cn': s.nameCn,
        'summary': s.summary,
        'date': s.airdate,
        'eps': s.eps,
        'total_episodes': s.eps,
        'images': {
          'small': s.images.small,
          'grid': s.images.grid,
          'large': s.images.large,
          'medium': s.images.medium,
          'common': s.images.common,
        },
        'rating': {
          'score': s.rating.score,
          'total': s.rating.total,
          'rank': s.rating.rank,
        },
        'meta_tags': s.metaTags,
        'tags': [
          for (final t in s.tags.take(6)) {'name': t.name, 'count': t.count},
        ],
      };

  Future<List<BgmSubject>?> _readRankSnapshot(String key) async {
    try {
      final snap = await ref
          .read(appDatabaseProvider)
          .getSnapshot('discover_rank:$key');
      if (snap == null) return null;
      final decoded = jsonDecode(snap.payload);
      if (decoded is! List) return null;
      final items = decoded
          .whereType<Map>()
          .map((e) => BgmSubject.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      return items.isEmpty ? null : items;
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeRankSnapshot(String key, List<BgmSubject> items) async {
    if (items.isEmpty) return;
    try {
      final payload = jsonEncode([
        for (final s in items.take(40)) _encodeSubjectSnapshot(s),
      ]);
      await ref.read(appDatabaseProvider).putSnapshot(
            cacheKey: 'discover_rank:$key',
            accountKey: 'public',
            category: 'discover_rank',
            payload: payload,
            completeness: 'partial',
          );
    } catch (_) {}
  }

  Future<void> _loadSpotlight({bool forceRefresh = false}) async {
    final seq = ++_spotlightRequestSeq;
    final targetType = _rankType;
    final cached = _spotlightCache[targetType.code];
    if (!forceRefresh && cached != null && cached.items.isNotEmpty) {
      setState(() {
        _spotlightItems = cached.items;
        _spotlightLoadedType = targetType.code;
        _spotlightPage = 0;
        _spotlightLoading = false;
      });
      if (_spotlightCtrl.hasClients) _spotlightCtrl.jumpToPage(0);
      if (DateTime.now().difference(cached.fetchedAt) < _rankCacheFreshTtl) {
        return;
      }
    } else {
      final snapKey = 'spotlight:${targetType.code}';
      setState(() {
        if (_spotlightLoadedType != targetType.code) {
          _spotlightItems = const [];
          _spotlightLoadedType = null;
        }
        _spotlightLoading = true;
      });
      _readRankSnapshot(snapKey).then((snap) {
        if (!mounted || seq != _spotlightRequestSeq || snap == null) return;
        if (_spotlightItems.isEmpty) {
          setState(() {
            _spotlightItems = snap;
            _spotlightLoadedType = targetType.code;
            _spotlightPage = 0;
            _spotlightLoading = false;
          });
        }
      });
    }
    final api = ref.read(bangumiApiProvider);
    try {
      var list = await api.getTrendingSubjects(type: targetType.code, limit: 8);
      if (list.length < 3) {
        final fallback = await api.browseSubjects(
          type: targetType.code,
          sort: 'rank',
          page: 1,
        );
        list = _mergeUniqueSubjects(list, fallback.items);
      }
      if (!mounted || seq != _spotlightRequestSeq) return;
      final top5 = list.take(5).toList();
      _spotlightCache[targetType.code] = (
        items: top5,
        fetchedAt: DateTime.now(),
      );
      unawaited(_writeRankSnapshot('spotlight:${targetType.code}', top5));
      setState(() {
        _spotlightItems = top5;
        _spotlightLoadedType = targetType.code;
        _spotlightPage = 0;
        _spotlightLoading = false;
      });
      if (_spotlightCtrl.hasClients) {
        _spotlightCtrl.jumpToPage(0);
      }
    } catch (_) {
      if (!mounted || seq != _spotlightRequestSeq) return;
      if (_spotlightItems.isEmpty) {
        setState(() {
          _spotlightItems = const [];
          _spotlightLoading = false;
        });
      } else {
        setState(() => _spotlightLoading = false);
      }
    }
  }

  Future<void> _loadRankings({
    required bool reset,
    bool forceRefresh = false,
  }) async {
    final seq = ++_rankRequestSeq;
    final targetType = _rankType;
    final targetMode = _rankMode;
    final cacheKey = _rankCacheKey(targetType, targetMode);

    if (reset) {
      final mem = _rankCache[cacheKey];
      if (!forceRefresh && mem != null && mem.items.isNotEmpty) {
        final isFresh =
            DateTime.now().difference(mem.fetchedAt) < _rankCacheFreshTtl;
        setState(() {
          _rankItems = mem.items;
          _rankLoadedKey = cacheKey;
          _rankPage = mem.page;
          _rankHasMore = mem.hasMore;
          _rankLoading = false;
          _rankLoadingMore = false;
          _rankError = null;
        });
        if (isFresh) {
          _scheduleSiblingRankPrefetch(targetType);
          return;
        }
      } else {
        // Check SQLite snapshot before showing spinner so cold starts feel instant.
        List<BgmSubject>? diskItems;
        if (!forceRefresh) {
          diskItems = await _readRankSnapshot(cacheKey);
        }
        if (!mounted || seq != _rankRequestSeq) return;
        if (diskItems != null && diskItems.isNotEmpty) {
          setState(() {
            _rankItems = diskItems!;
            _rankLoadedKey = cacheKey;
            _rankPage = 1;
            _rankHasMore = true;
            _rankLoading = false;
            _rankLoadingMore = false;
            _rankError = null;
          });
        } else {
          setState(() {
            if (_rankLoadedKey != cacheKey) {
              _rankItems = const [];
              _rankLoadedKey = null;
            }
            _rankLoading = true;
            _rankLoadingMore = false;
            _rankError = null;
            _rankPage = 1;
            _rankHasMore = true;
          });
        }
      }
    } else {
      if (_rankLoadingMore || !_rankHasMore) return;
      setState(() => _rankLoadingMore = true);
    }

    final api = ref.read(bangumiApiProvider);
    final targetPage = reset ? 1 : _rankPage + 1;

    try {
      final fetched = await _fetchRankPage(
        api: api,
        type: targetType,
        mode: targetMode,
        page: targetPage,
        offset: reset ? 0 : _rankItems.length,
      );

      if (!mounted || seq != _rankRequestSeq) return;
      final nextItems = reset
          ? _dedupeSubjects(fetched)
          : _mergeUniqueSubjects(_rankItems, fetched);
      final nextHasMore = fetched.length >= 12;

      _rankCache[cacheKey] = (
        items: nextItems,
        hasMore: nextHasMore,
        page: targetPage,
        fetchedAt: DateTime.now(),
      );
      if (reset) {
        unawaited(_writeRankSnapshot(cacheKey, nextItems));
      }

      setState(() {
        _rankItems = nextItems;
        _rankLoadedKey = cacheKey;
        _rankPage = targetPage;
        _rankHasMore = nextHasMore;
        _rankLoading = false;
        _rankLoadingMore = false;
        _rankError = null;
      });

      if (reset) {
        _scheduleSiblingRankPrefetch(targetType);
      }
    } catch (e) {
      if (!mounted || seq != _rankRequestSeq) return;
      setState(() {
        _rankLoading = false;
        _rankLoadingMore = false;
        if (reset) {
          _rankError = '榜单加载失败，请稍后重试';
        }
      });
    }
  }

  Future<List<BgmSubject>> _fetchRankPage({
    required BangumiApiClient api,
    required BgmSubjectType type,
    required _RankSortMode mode,
    required int page,
    required int offset,
  }) async {
    if (mode == _RankSortMode.trending) {
      return api.getTrendingSubjects(
        type: type.code,
        limit: 20,
        offset: offset,
      );
    }
    final res = await api.browseSubjects(
      type: type.code,
      sort: mode.apiSort,
      page: page,
    );
    return res.items;
  }

  /// Silently prefetches sibling ranking tabs (`全站总榜`, `人气收藏`, `近期新作`)
  /// page 1 in the background so switching tabs is instantaneous.
  void _scheduleSiblingRankPrefetch(BgmSubjectType type) {
    final siblings = [
      _RankSortMode.rank,
      _RankSortMode.collects,
      _RankSortMode.trending,
    ].where((m) => m != _rankMode);
    for (final mode in siblings) {
      final key = _rankCacheKey(type, mode);
      final existing = _rankCache[key];
      if (existing != null &&
          DateTime.now().difference(existing.fetchedAt) < _rankCacheFreshTtl) {
        continue;
      }
      if (!_prefetchingRankKeys.add(key)) continue;
      unawaited(() async {
        try {
          final api = ref.read(bangumiApiProvider);
          final items = await _fetchRankPage(
            api: api,
            type: type,
            mode: mode,
            page: 1,
            offset: 0,
          );
          if (!mounted || items.isEmpty) return;
          final deduped = _dedupeSubjects(items);
          _rankCache[key] = (
            items: deduped,
            hasMore: deduped.length >= 12,
            page: 1,
            fetchedAt: DateTime.now(),
          );
          unawaited(_writeRankSnapshot(key, deduped));
        } catch (_) {
        } finally {
          _prefetchingRankKeys.remove(key);
        }
      }());
    }
  }

  Future<void> _refreshRankTab() async {
    await Future.wait([
      _loadSpotlight(forceRefresh: true),
      _loadRankings(reset: true, forceRefresh: true),
    ]);
  }

  // ==================== TAB 2 LOGIC ====================

  void _onFilterScroll() {
    if (!_filterScrollCtrl.hasClients) return;
    final pos = _filterScrollCtrl.position;

    if (_filterPinnedExpanded) {
      if (pos.pixels - _filterExpandedScrollAnchor > 110) {
        setState(() {
          _filterPinnedExpanded = false;
          _filterCollapsed = true;
        });
      }
    } else {
      if (!_filterCollapsed && pos.pixels > 68) {
        setState(() => _filterCollapsed = true);
      } else if (_filterCollapsed && pos.pixels <= 6) {
        setState(() => _filterCollapsed = false);
      }
    }

    if (pos.pixels >= pos.maxScrollExtent - 340 &&
        !_filterLoading &&
        !_filterLoadingMore &&
        _filterHasMore) {
      _loadFilteredSubjects(reset: false);
    }
  }

  void _toggleFilterPanel(bool expand) {
    HapticFeedback.selectionClick();
    setState(() {
      _filterCollapsed = !expand;
      _filterPinnedExpanded = expand;
      _filterExpandedScrollAnchor = _filterScrollCtrl.hasClients
          ? _filterScrollCtrl.offset
          : 0;
    });
  }

  bool get _hasActiveCustomFilters =>
      _filterYear != null ||
      _filterMonth != null ||
      _filterGenre != null ||
      _filterFormat != null ||
      _filterSort != 'rank' ||
      _filterType != BgmSubjectType.anime;

  List<String> get _activeFilterTags => [
        ?_filterGenre,
        ?_filterFormat,
      ];

  String get _filterSummaryText {
    final parts = <String>[
      _filterType.label,
      _indexSorts
          .firstWhere(
            (s) => s.key == _filterSort,
            orElse: () => _indexSorts.first,
          )
          .label,
    ];
    if (_filterYear != null) {
      parts.add('$_filterYear年');
    }
    if (_filterMonth != null) {
      final seasonLabel = _filterSeasons
          .firstWhere(
            (s) => s.month == _filterMonth,
            orElse: () => _filterSeasons.first,
          )
          .label;
      parts.add(seasonLabel);
    }
    if (_filterGenre != null) parts.add(_filterGenre!);
    if (_filterFormat != null) parts.add(_filterFormat!);
    return parts.join(' · ');
  }

  void _resetFilters() {
    HapticFeedback.lightImpact();
    setState(() {
      _filterType = BgmSubjectType.anime;
      _filterSort = 'rank';
      _filterYear = null;
      _filterMonth = null;
      _filterGenre = null;
      _filterFormat = null;
    });
    _loadFilteredSubjects(reset: true);
  }

  Future<void> _loadFilteredSubjects({required bool reset}) async {
    final seq = ++_filterRequestSeq;
    final tags = _activeFilterTags;
    final filterKey =
        '${_filterType.code}|$_filterSort|$_filterYear|$_filterMonth|${tags.join(',')}';
    if (reset) {
      setState(() {
        if (_filterLoadedKey != filterKey) {
          _filterItems = const [];
          _filterTotal = 0;
          _filterLoadedKey = null;
        }
        _filterLoading = true;
        _filterLoadingMore = false;
        _filterError = null;
        _filterPage = 1;
        _filterHasMore = true;
      });
    } else {
      if (_filterLoadingMore || !_filterHasMore) return;
      setState(() => _filterLoadingMore = true);
    }

    final api = ref.read(bangumiApiProvider);
    final targetPage = reset ? 1 : _filterPage + 1;

    try {
      ({List<BgmSubject> items, int total}) res;
      try {
        res = await api.browseSubjects(
          type: _filterType.code,
          sort: _filterSort,
          page: targetPage,
          year: _filterYear,
          month: _filterMonth,
          tags: tags,
          tagsCat: 'meta',
        );
      } catch (_) {
        res = await _fallbackSearchForFilter(
          api: api,
          tags: tags,
          page: targetPage,
        );
      }

      if (!mounted || seq != _filterRequestSeq) return;
      setState(() {
        if (reset) {
          _filterItems = _dedupeSubjects(res.items);
          _filterPage = 1;
        } else {
          _filterItems = _mergeUniqueSubjects(_filterItems, res.items);
          _filterPage = targetPage;
        }
        _filterLoadedKey = filterKey;
        _filterTotal = res.total > 0 ? res.total : _filterItems.length;
        _filterHasMore =
            res.items.length >= 12 &&
            (res.total == 0 || _filterItems.length < res.total);
        _filterLoading = false;
        _filterLoadingMore = false;
        _filterError = null;
      });
    } catch (_) {
      if (!mounted || seq != _filterRequestSeq) return;
      setState(() {
        _filterLoading = false;
        _filterLoadingMore = false;
        if (reset) {
          _filterError = '筛选结果加载失败，请重试';
        }
      });
    }
  }

  Future<({List<BgmSubject> items, int total})> _fallbackSearchForFilter({
    required BangumiApiClient api,
    required List<String> tags,
    required int page,
  }) {
    final searchSort = switch (_filterSort) {
      'trends' || 'collects' => 'heat',
      _ => 'rank',
    };
    List<String>? dateRange;
    if (_filterYear != null) {
      if (_filterMonth != null) {
        final startMonth = _filterMonth!.toString().padLeft(2, '0');
        final endMonthVal = _filterMonth! + 3;
        final endYear = endMonthVal > 12 ? _filterYear! + 1 : _filterYear!;
        final endMonth = ((endMonthVal - 1) % 12 + 1)
            .toString()
            .padLeft(2, '0');
        dateRange = [
          '>=$_filterYear-$startMonth-01',
          '<$endYear-$endMonth-01',
        ];
      } else {
        dateRange = ['>=$_filterYear-01-01', '<${_filterYear! + 1}-01-01'];
      }
    }
    return api.searchSubjects(
      keyword: '',
      sort: searchSort,
      types: [_filterType.code],
      metaTags: tags.isNotEmpty ? tags : null,
      dateRange: dateRange,
      limit: 24,
      offset: (page - 1) * 24,
    );
  }

  // ==================== TAB 3 LOGIC ====================

  Future<void> _loadCalendar() async {
    setState(() {
      _calendarLoading = true;
      _calendarError = null;
    });
    final api = ref.read(bangumiApiProvider);
    try {
      final map = await api.getCalendar();
      if (!mounted) return;
      setState(() {
        _calendarMap = map;
        _calendarLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _calendarLoading = false;
        _calendarError = '放送表暂时无法获取，请下拉重试';
      });
    }
  }

  // ==================== HELPERS ====================

  static List<BgmSubject> _dedupeSubjects(List<BgmSubject> source) {
    final seen = <int>{};
    final out = <BgmSubject>[];
    for (final s in source) {
      if (seen.add(s.id)) out.add(s);
    }
    return out;
  }

  static List<BgmSubject> _mergeUniqueSubjects(
    List<BgmSubject> existing,
    List<BgmSubject> incoming,
  ) {
    final seen = existing.map((e) => e.id).toSet();
    final out = List<BgmSubject>.from(existing);
    for (final s in incoming) {
      if (seen.add(s.id)) out.add(s);
    }
    return out;
  }

  static List<String> _displayTags(BgmSubject s, {int max = 3}) {
    if (s.metaTags.isNotEmpty) return s.metaTags.take(max).toList();
    return s.tags
        .map((t) => t.name)
        .where((n) => n.isNotEmpty)
        .take(max)
        .toList();
  }

  static String _buildSubtitleMeta(BgmSubject s) {
    if (s.info.isNotEmpty) return s.info;
    final parts = <String>[];
    if (s.airdate.isNotEmpty) parts.add(s.airdate);
    if (s.platform.isNotEmpty) parts.add(s.platform);
    if (s.eps > 0) parts.add('${s.eps}${s.subjectType.epUnit}');
    return parts.join(' · ');
  }

  static String _formatCommaNumber(int value) {
    final str = value.toString();
    final buf = StringBuffer();
    for (var i = 0; i < str.length; i++) {
      final reverseIndex = str.length - i;
      buf.write(str[i]);
      if (reverseIndex > 1 && reverseIndex % 3 == 1) {
        buf.write(',');
      }
    }
    return buf.toString();
  }

  // ==================== BUILD ====================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: KomaAmbientCanvas(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _buildTopBar(context),
              const SizedBox(height: 6),
              _buildSegmentedTabBar(context),
              const SizedBox(height: 6),
              Expanded(
                child: IndexedStack(
                  index: _tabIndex,
                  children: [
                    HeroMode(
                      enabled: _tabIndex == 0,
                      child: _buildRankingsTab(context),
                    ),
                    HeroMode(
                      enabled: _tabIndex == 1,
                      child: _buildFilterTab(context),
                    ),
                    HeroMode(
                      enabled: _tabIndex == 2,
                      child: _buildCalendarTab(context),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context) {
    final c = KomaColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 2),
      child: Row(
        children: [
          Expanded(
            child: KomaPressScale(
              onTap: () {
                HapticFeedback.selectionClick();
                KomaNav.toSearch(context);
              },
              scaleDown: 0.985,
              child: KomaGlass(
                radius: 999,
                sigma: 16,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9.5,
                ),
                tint: c.surface.withValues(alpha: c.isDark ? 0.76 : 0.88),
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.search,
                      size: 16.5,
                      color: c.accentDeep.withValues(alpha: 0.85),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        '搜索番剧、书籍、游戏、标签...',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          color: c.inkMuted,
                          height: 1.2,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: c.surfaceSubtle,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: c.border, width: 0.6),
                      ),
                      child: Text(
                        '发现',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: c.inkMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          KomaIconPill(
            icon: Icons.image_search_rounded,
            tooltip: '截图识番',
            onTap: () => KomaNav.toAnimeScene(context),
          ),
          const SizedBox(width: 8),
          KomaIconPill(
            icon: Icons.qr_code_scanner_rounded,
            tooltip: '扫一扫',
            onTap: () => KomaNav.toQrScanner(context),
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentedTabBar(BuildContext context) {
    final c = KomaColors.of(context);
    const tabs = [
      (label: '精选榜单', icon: Icons.auto_awesome_rounded),
      (label: '分类筛选', icon: Icons.tune_rounded),
      (label: '每日放送', icon: Icons.calendar_today_rounded),
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Container(
        height: 40,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: c.surfaceSubtle.withValues(alpha: c.isDark ? 0.9 : 0.95),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: c.border, width: 0.7),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final segWidth = constraints.maxWidth / tabs.length;
            return Stack(
              children: [
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  left: _tabIndex * segWidth,
                  top: 0,
                  bottom: 0,
                  width: segWidth,
                  child: Container(
                    decoration: BoxDecoration(
                      color: c.surfaceElevated,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: c.isDark
                            ? Colors.white.withValues(alpha: 0.08)
                            : c.border.withValues(alpha: 0.75),
                        width: 0.7,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: c.isDark ? 0.25 : 0.055,
                          ),
                          blurRadius: 10,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (var i = 0; i < tabs.length; i++)
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _switchTab(i),
                          child: Center(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  tabs[i].icon,
                                  size: 13.5,
                                  color: _tabIndex == i
                                      ? c.accentDeep
                                      : c.inkMuted,
                                ),
                                const SizedBox(width: 5),
                                AnimatedDefaultTextStyle(
                                  duration: const Duration(milliseconds: 200),
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: _tabIndex == i
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: _tabIndex == i
                                        ? c.ink
                                        : c.inkSecondary,
                                  ),
                                  child: Text(tabs[i].label),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  // ==================== TAB 1: 精选榜单 ====================

  Widget _buildRankingsTab(BuildContext context) {
    final c = KomaColors.of(context);
    final rankIds = _rankItems.map((e) => e.id).toSet();

    return RefreshIndicator(
      color: c.accent,
      backgroundColor: c.surface,
      onRefresh: _refreshRankTab,
      child: CustomScrollView(
        controller: _rankScrollCtrl,
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 4),
              child: _buildSubjectTypeStrip(
                selected: _rankType,
                onChanged: (type) {
                  if (type == _rankType) return;
                  HapticFeedback.selectionClick();
                  setState(() => _rankType = type);
                  _loadSpotlight();
                  _loadRankings(reset: true);
                },
              ),
            ),
          ),
          // Spotlight Top-5 Editorial Carousel
          SliverToBoxAdapter(
            child: KomaSectionHeader(
              title: '本周${_rankType.label}焦点',
              subtitle: 'Bangumi 热度前五精选',
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
              trailing: _spotlightItems.isNotEmpty
                  ? _buildCarouselDots(context, _spotlightItems.length)
                  : null,
            ),
          ),
          SliverToBoxAdapter(
            child: _buildSpotlightCarousel(context, rankIds),
          ),
          // Ranking Switcher Pills
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 20, 18, 10),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                child: Row(
                  children: [
                    for (final mode in _RankSortMode.values) ...[
                      _buildRankModePill(context, mode),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
            ),
          ),
          // Ranking List Body
          if (_rankLoading && _rankItems.isEmpty)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 54),
                child: MochiLoadingWidget(label: '团雀正在衔来精选榜单...'),
              ),
            )
          else if (_rankError != null && _rankItems.isEmpty)
            SliverToBoxAdapter(
              child: _buildErrorBox(
                context,
                message: _rankError!,
                onRetry: () => _loadRankings(reset: true),
              ),
            )
          else if (_rankItems.isEmpty)
            SliverToBoxAdapter(
              child: _buildEmptyBox(
                context,
                title: '暂时没有榜单条目',
                subtitle: '换一个分类或下拉刷新看看',
              ),
            )
          else ...[
            if (_rankError != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                  child: KomaCard(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Row(
                      children: [
                        Icon(Icons.cloud_off_rounded, size: 15, color: c.danger),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _rankError!,
                            style: TextStyle(fontSize: 12, color: c.danger),
                          ),
                        ),
                        KomaTagPill(
                          label: '重试',
                          color: c.accent,
                          compact: true,
                          onTap: () => _loadRankings(reset: true, forceRefresh: true),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final subject = _rankItems[index];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 11),
                      child: KomaFadeSlideIn(
                        index: index % 8,
                        child: _buildRankingCard(context, subject, index + 1),
                      ),
                    );
                  },
                  childCount: _rankItems.length,
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: _buildPaginationFooter(
                context,
                loadingMore: _rankLoadingMore,
                hasMore: _rankHasMore,
                itemCount: _rankItems.length,
                onLoadMore: () => _loadRankings(reset: false),
              ),
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 110)),
        ],
      ),
    );
  }

  Widget _buildSubjectTypeStrip({
    required BgmSubjectType selected,
    required ValueChanged<BgmSubjectType> onChanged,
  }) {
    final c = KomaColors.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(
        children: [
          for (final t in _subjectTypes) ...[
            KomaPressScale(
              onTap: () => onChanged(t),
              scaleDown: 0.94,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6.5,
                ),
                decoration: BoxDecoration(
                  color: selected == t ? c.accentSoft : c.surface,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: selected == t
                        ? c.accent.withValues(alpha: 0.45)
                        : c.border,
                    width: 0.8,
                  ),
                ),
                child: Text(
                  t.label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected == t
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: selected == t ? c.accentDeep : c.inkSecondary,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }

  Widget _buildCarouselDots(BuildContext context, int count) {
    final c = KomaColors.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(count, (i) {
        final active = i == _spotlightPage;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          margin: const EdgeInsets.only(left: 4),
          width: active ? 16 : 5,
          height: 5,
          decoration: BoxDecoration(
            color: active ? c.accent : c.border,
            borderRadius: BorderRadius.circular(999),
          ),
        );
      }),
    );
  }

  Widget _buildSpotlightCarousel(BuildContext context, Set<int> rankIds) {
    if (_spotlightLoading && _spotlightItems.isEmpty) {
      return SizedBox(
        height: 198,
        child: ListView.separated(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: 2,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (_, _) => const KomaShimmerBox(
            width: 312,
            height: 198,
            radius: 22,
          ),
        ),
      );
    }

    if (_spotlightItems.isEmpty) {
      return const SizedBox.shrink();
    }

    return SizedBox(
      height: 204,
      child: PageView.builder(
        controller: _spotlightCtrl,
        physics: const BouncingScrollPhysics(),
        padEnds: false,
        itemCount: _spotlightItems.length,
        onPageChanged: (idx) => setState(() => _spotlightPage = idx),
        itemBuilder: (context, index) {
          final subject = _spotlightItems[index];
          final canUseHero = !rankIds.contains(subject.id);
          return Padding(
            padding: EdgeInsets.only(
              left: index == 0 ? 18 : 6,
              right: index == _spotlightItems.length - 1 ? 18 : 6,
              bottom: 4,
            ),
            child: _buildSpotlightCard(
              context,
              subject: subject,
              rankNumber: index + 1,
              enableHero: canUseHero,
            ),
          );
        },
      ),
    );
  }

  Widget _buildSpotlightCard(
    BuildContext context, {
    required BgmSubject subject,
    required int rankNumber,
    required bool enableHero,
  }) {
    final c = KomaColors.of(context);
    final badgeTone = _medalColor(rankNumber, c);
    final tags = _displayTags(subject, max: 3);

    Widget poster = Container(
      width: 94,
      height: 134,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.32),
          width: 0.8,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.34),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: BlurUpNetworkImage(
        url: subject.images.card,
        width: 94,
        height: 134,
        borderRadius: BorderRadius.circular(13.5),
      ),
    );

    if (enableHero) {
      poster = Hero(tag: 'subject_cover_${subject.id}', child: poster);
    }

    return KomaPressScale(
      onTap: () => KomaNav.toSubject(context, subject),
      haptic: true,
      scaleDown: 0.975,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: c.isDark
                ? Colors.white.withValues(alpha: 0.10)
                : c.border.withValues(alpha: 0.7),
            width: 0.8,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: c.isDark ? 0.36 : 0.09),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(21.5),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Atmospheric blurred cover backdrop (cached in its own layer)
              RepaintBoundary(
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(
                    sigmaX: 12,
                    sigmaY: 12,
                    tileMode: TileMode.mirror,
                  ),
                  child: BlurUpNetworkImage(
                    url: subject.images.best,
                    fit: BoxFit.cover,
                    blurTransition: false,
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      const Color(0xFF191522).withValues(alpha: 0.56),
                      const Color(0xFF120F18).withValues(alpha: 0.84),
                    ],
                  ),
                ),
              ),
              // Subtle top-right sakura specular sheen
              Positioned(
                top: -40,
                right: -30,
                child: Container(
                  width: 150,
                  height: 150,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        badgeTone.withValues(alpha: 0.28),
                        badgeTone.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(15),
                child: Column(
                  children: [
                    Row(
                      children: [
                        // Metallic TOP N badge
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8.5,
                            vertical: 3.5,
                          ),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: rankNumber <= 3
                                  ? [
                                      badgeTone,
                                      badgeTone.withValues(alpha: 0.78),
                                    ]
                                  : [
                                      Colors.white.withValues(alpha: 0.24),
                                      Colors.white.withValues(alpha: 0.14),
                                    ],
                            ),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.30),
                              width: 0.7,
                            ),
                          ),
                          child: Text(
                            'TOP $rankNumber',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                              letterSpacing: 0.5,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                        const Spacer(),
                        if (subject.rating.score > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8.5,
                              vertical: 3.5,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.34),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.16),
                                width: 0.7,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.star_rounded,
                                  size: 13,
                                  color: c.amber,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  subject.rating.score.toStringAsFixed(1),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: c.amber,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                if (subject.rating.total > 0) ...[
                                  const SizedBox(width: 4),
                                  Text(
                                    '${formatCount(subject.rating.total)}人',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: Colors.white.withValues(
                                        alpha: 0.72,
                                      ),
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 11),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          poster,
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  subject.displayName,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                    height: 1.28,
                                    letterSpacing: -0.2,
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
                                      color: Colors.white.withValues(
                                        alpha: 0.68,
                                      ),
                                    ),
                                  ),
                                ],
                                if (_buildSubtitleMeta(subject).isNotEmpty) ...[
                                  const SizedBox(height: 5),
                                  Text(
                                    _buildSubtitleMeta(subject),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.white.withValues(
                                        alpha: 0.56,
                                      ),
                                    ),
                                  ),
                                ],
                                if (tags.isNotEmpty) ...[
                                  const SizedBox(height: 9),
                                  Wrap(
                                    spacing: 5,
                                    runSpacing: 5,
                                    children: [
                                      for (final tag in tags)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7.5,
                                            vertical: 2.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.white.withValues(
                                              alpha: 0.14,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              999,
                                            ),
                                            border: Border.all(
                                              color: Colors.white.withValues(
                                                alpha: 0.18,
                                              ),
                                              width: 0.6,
                                            ),
                                          ),
                                          child: Text(
                                            tag,
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w600,
                                              color: Colors.white.withValues(
                                                alpha: 0.92,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRankModePill(BuildContext context, _RankSortMode mode) {
    final c = KomaColors.of(context);
    final active = _rankMode == mode;
    return KomaPressScale(
      onTap: () {
        if (active) return;
        HapticFeedback.selectionClick();
        setState(() => _rankMode = mode);
        _loadRankings(reset: true);
      },
      scaleDown: 0.94,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 12.5, vertical: 7),
        decoration: BoxDecoration(
          color: active ? c.ink : c.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active ? c.ink : c.border,
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              mode.icon,
              size: 13.5,
              color: active ? c.bg : c.inkSecondary,
            ),
            const SizedBox(width: 5),
            Text(
              mode.label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? c.bg : c.inkSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Color _medalColor(int position, KomaColors c) {
    return switch (position) {
      1 => const Color(0xFFDF9E26),
      2 => const Color(0xFF8B97AB),
      3 => const Color(0xFFC77D4E),
      _ => c.inkMuted,
    };
  }

  Widget _buildRankingCard(
    BuildContext context,
    BgmSubject subject,
    int position,
  ) {
    final c = KomaColors.of(context);
    final isPodium = position <= 3;
    final medalTone = _medalColor(position, c);
    final tags = _displayTags(subject, max: 3);
    final metaLine = _buildSubtitleMeta(subject);

    return KomaCard(
      padding: const EdgeInsets.all(12),
      radius: 18,
      onTap: () => KomaNav.toSubject(context, subject),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Stylized tabular rank numeral
          SizedBox(
            width: 32,
            child: Column(
              children: [
                const SizedBox(height: 2),
                Text(
                  position.toString().padLeft(2, '0'),
                  style: TextStyle(
                    fontSize: isPodium ? 18 : 15,
                    fontWeight: isPodium ? FontWeight.w800 : FontWeight.w700,
                    color: isPodium ? medalTone : c.inkMuted,
                    letterSpacing: -0.5,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (isPodium) ...[
                  const SizedBox(height: 4),
                  Container(
                    width: 14,
                    height: 2.5,
                    decoration: BoxDecoration(
                      color: medalTone.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 6),
          // Hero blur-up poster
          Hero(
            tag: 'subject_cover_${subject.id}',
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: c.border, width: 0.6),
              ),
              child: BlurUpNetworkImage(
                url: subject.images.card,
                width: 66,
                height: 94,
                borderRadius: BorderRadius.circular(11.5),
              ),
            ),
          ),
          const SizedBox(width: 12),
          // Editorial metadata column
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  subject.displayName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        height: 1.3,
                      ),
                ),
                if (subject.subtitleName.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subject.subtitleName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: c.inkMuted,
                      height: 1.3,
                    ),
                  ),
                ],
                if (metaLine.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    metaLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: c.inkSecondary,
                      height: 1.3,
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                KomaScoreBadge(
                  score: subject.rating.score,
                  total: subject.rating.total,
                  rank: subject.rating.rank,
                ),
                if (tags.isNotEmpty) ...[
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 5,
                    runSpacing: 5,
                    children: [
                      for (final tag in tags)
                        KomaTagPill(label: tag, compact: true),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==================== TAB 2: 分类筛选 (BILIBILI-STYLE INDEX) ====================

  Widget _buildFilterTab(BuildContext context) {
    final c = KomaColors.of(context);
    return Column(
      children: [
        // Smooth Collapsible Sticky Filter Matrix
        AnimatedSize(
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: AnimatedCrossFade(
            duration: const Duration(milliseconds: 240),
            firstCurve: Curves.easeOutCubic,
            secondCurve: Curves.easeOutCubic,
            sizeCurve: Curves.easeOutCubic,
            crossFadeState: _filterCollapsed
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            firstChild: _buildExpandedFilterMatrix(context),
            secondChild: _buildCollapsedFilterBar(context),
          ),
        ),
        // Results Area
        Expanded(
          child: RefreshIndicator(
            color: c.accent,
            backgroundColor: c.surface,
            onRefresh: () => _loadFilteredSubjects(reset: true),
            child: CustomScrollView(
              controller: _filterScrollCtrl,
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              slivers: [
                if (_filterLoading && _filterItems.isEmpty)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 64),
                      child: MochiLoadingWidget(label: '团雀正在按条件筛选条目...'),
                    ),
                  )
                else if (_filterError != null && _filterItems.isEmpty)
                  SliverToBoxAdapter(
                    child: _buildErrorBox(
                      context,
                      message: _filterError!,
                      onRetry: () => _loadFilteredSubjects(reset: true),
                    ),
                  )
                else if (_filterItems.isEmpty)
                  SliverToBoxAdapter(
                    child: _buildEmptyBox(
                      context,
                      title: '没有符合当前筛选条件的作品',
                      subtitle: '试着放宽年份、季度或题材限制',
                      actionLabel: _hasActiveCustomFilters ? '重置筛选条件' : null,
                      onAction: _hasActiveCustomFilters ? _resetFilters : null,
                    ),
                  )
                else ...[
                  if (_filterError != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
                        child: KomaCard(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          child: Row(
                            children: [
                              Icon(Icons.cloud_off_rounded, size: 15, color: c.danger),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _filterError!,
                                  style: TextStyle(fontSize: 12, color: c.danger),
                                ),
                              ),
                              KomaTagPill(
                                label: '重试',
                                color: c.accent,
                                compact: true,
                                onTap: () => _loadFilteredSubjects(reset: true),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (_filterGridMode)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
                      sliver: SliverGrid(
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          crossAxisSpacing: 11,
                          mainAxisSpacing: 14,
                          childAspectRatio: 0.56,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final subject = _filterItems[index];
                            return KomaFadeSlideIn(
                              index: index % 9,
                              child: _buildPosterGridItem(context, subject),
                            );
                          },
                          childCount: _filterItems.length,
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(18, 10, 18, 4),
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final subject = _filterItems[index];
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 11),
                              child: KomaFadeSlideIn(
                                index: index % 8,
                                child: _buildFilterDetailCard(context, subject),
                              ),
                            );
                          },
                          childCount: _filterItems.length,
                        ),
                      ),
                    ),
                  SliverToBoxAdapter(
                    child: _buildPaginationFooter(
                      context,
                      loadingMore: _filterLoadingMore,
                      hasMore: _filterHasMore,
                      itemCount: _filterItems.length,
                      onLoadMore: () => _loadFilteredSubjects(reset: false),
                    ),
                  ),
                ],
                const SliverToBoxAdapter(child: SizedBox(height: 110)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildExpandedFilterMatrix(BuildContext context) {
    final c = KomaColors.of(context);
    final seasonActive = _filterYear != null;

    return Container(
      margin: const EdgeInsets.fromLTRB(14, 6, 14, 4),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      decoration: BoxDecoration(
        color: c.surface.withValues(alpha: c.isDark ? 0.92 : 0.96),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.border, width: 0.7),
        boxShadow: c.isDark
            ? null
            : [
                BoxShadow(
                  color: const Color(0xFF3E2937).withValues(alpha: 0.03),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildFacetRow(
            context,
            label: '分类',
            children: [
              for (final t in _subjectTypes)
                _buildFacetChip(
                  context,
                  label: t.label,
                  selected: _filterType == t,
                  onTap: () {
                    if (_filterType == t) return;
                    HapticFeedback.selectionClick();
                    setState(() => _filterType = t);
                    _loadFilteredSubjects(reset: true);
                  },
                ),
            ],
          ),
          _buildFacetRow(
            context,
            label: '排序',
            children: [
              for (final opt in _indexSorts)
                _buildFacetChip(
                  context,
                  label: opt.label,
                  selected: _filterSort == opt.key,
                  onTap: () {
                    if (_filterSort == opt.key) return;
                    HapticFeedback.selectionClick();
                    setState(() => _filterSort = opt.key);
                    _loadFilteredSubjects(reset: true);
                  },
                ),
            ],
          ),
          _buildFacetRow(
            context,
            label: '年份',
            children: [
              for (final yr in _filterYears)
                _buildFacetChip(
                  context,
                  label: yr == null ? '全部' : '$yr',
                  selected: _filterYear == yr,
                  tabular: yr != null,
                  onTap: () {
                    if (_filterYear == yr) return;
                    HapticFeedback.selectionClick();
                    setState(() {
                      _filterYear = yr;
                      if (yr == null) _filterMonth = null;
                    });
                    _loadFilteredSubjects(reset: true);
                  },
                ),
            ],
          ),
          _buildFacetRow(
            context,
            label: '季度',
            children: [
              for (final season in _filterSeasons)
                _buildFacetChip(
                  context,
                  label: season.label,
                  selected: _filterMonth == season.month &&
                      (season.month != null || seasonActive),
                  subdued: !seasonActive && season.month != null,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() {
                      if (season.month == null) {
                        _filterMonth = null;
                      } else {
                        _filterYear ??= DateTime.now().year;
                        _filterMonth = season.month;
                      }
                    });
                    _loadFilteredSubjects(reset: true);
                  },
                ),
            ],
          ),
          _buildFacetRow(
            context,
            label: '题材',
            children: [
              for (final genre in _filterGenres)
                _buildFacetChip(
                  context,
                  label: genre ?? '全部',
                  selected: _filterGenre == genre,
                  onTap: () {
                    if (_filterGenre == genre) return;
                    HapticFeedback.selectionClick();
                    setState(() => _filterGenre = genre);
                    _loadFilteredSubjects(reset: true);
                  },
                ),
            ],
          ),
          _buildFacetRow(
            context,
            label: '地区/形式',
            labelWidth: 56,
            children: [
              for (final fmt in _filterFormats)
                _buildFacetChip(
                  context,
                  label: fmt ?? '全部',
                  selected: _filterFormat == fmt,
                  onTap: () {
                    if (_filterFormat == fmt) return;
                    HapticFeedback.selectionClick();
                    setState(() => _filterFormat = fmt);
                    _loadFilteredSubjects(reset: true);
                  },
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Divider(height: 1, thickness: 0.7, color: c.border),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              if (_filterLoading)
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: c.accent,
                  ),
                )
              else
                Icon(Icons.layers_rounded, size: 13.5, color: c.inkMuted),
              const SizedBox(width: 6),
              Text(
                _filterTotal > 0
                    ? '共 ${_formatCommaNumber(_filterTotal)} 部作品'
                    : '探索番组片库',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: c.inkSecondary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const Spacer(),
              if (_hasActiveCustomFilters) ...[
                KomaPressScale(
                  onTap: _resetFilters,
                  scaleDown: 0.94,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 3,
                    ),
                    child: Text(
                      '重置',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: c.accentDeep,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
              ],
              _buildLayoutTogglePill(context),
              const SizedBox(width: 6),
              KomaPressScale(
                onTap: () => _toggleFilterPanel(false),
                scaleDown: 0.94,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8.5,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: c.surfaceSubtle,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: c.border, width: 0.7),
                  ),
                  child: Text(
                    '收起 ▴',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: c.inkSecondary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCollapsedFilterBar(BuildContext context) {
    final c = KomaColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: KomaGlass(
        radius: 16,
        sigma: 18,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        tint: c.surface.withValues(alpha: c.isDark ? 0.84 : 0.90),
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _toggleFilterPanel(true),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _filterSummaryText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: c.ink,
                      ),
                    ),
                    if (_filterTotal > 0) ...[
                      const SizedBox(height: 1),
                      Text(
                        '共 ${_formatCommaNumber(_filterTotal)} 部作品',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: c.inkMuted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            _buildLayoutTogglePill(context),
            const SizedBox(width: 6),
            KomaPressScale(
              onTap: () => _toggleFilterPanel(true),
              scaleDown: 0.94,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 9.5,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: c.accent.withValues(alpha: 0.35),
                    width: 0.7,
                  ),
                ),
                child: Text(
                  '展开筛选 ▾',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: c.accentDeep,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLayoutTogglePill(BuildContext context) {
    final c = KomaColors.of(context);
    return KomaPressScale(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _filterGridMode = !_filterGridMode);
      },
      scaleDown: 0.92,
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: c.surfaceSubtle,
          shape: BoxShape.circle,
          border: Border.all(color: c.border, width: 0.7),
        ),
        alignment: Alignment.center,
        child: Icon(
          _filterGridMode
              ? Icons.view_agenda_outlined
              : Icons.grid_view_rounded,
          size: 15,
          color: c.inkSecondary,
        ),
      ),
    );
  }

  Widget _buildFacetRow(
    BuildContext context, {
    required String label,
    required List<Widget> children,
    double labelWidth = 42,
  }) {
    final c = KomaColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: labelWidth,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: c.inkMuted,
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: Row(children: children),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFacetChip(
    BuildContext context, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
    bool subdued = false,
    bool tabular = false,
  }) {
    final c = KomaColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: KomaPressScale(
        onTap: onTap,
        scaleDown: 0.94,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
          decoration: BoxDecoration(
            color: selected
                ? c.accentSoft
                : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected
                  ? c.accent.withValues(alpha: 0.42)
                  : Colors.transparent,
              width: 0.7,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected
                  ? c.accentDeep
                  : subdued
                      ? c.inkMuted.withValues(alpha: 0.75)
                      : c.inkSecondary,
              fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
              height: 1.15,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPosterGridItem(BuildContext context, BgmSubject subject) {
    final c = KomaColors.of(context);
    final metaShort = subject.airdate.length >= 4
        ? subject.airdate.substring(0, 4)
        : (subject.metaTags.isNotEmpty ? subject.metaTags.first : '');

    return KomaPressScale(
      onTap: () => KomaNav.toSubject(context, subject),
      scaleDown: 0.96,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Hero(
                  tag: 'subject_cover_${subject.id}',
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(color: c.border, width: 0.7),
                      boxShadow: c.isDark
                          ? null
                          : [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.06),
                                blurRadius: 10,
                                offset: const Offset(0, 4),
                              ),
                            ],
                    ),
                    child: BlurUpNetworkImage(
                      url: subject.images.card,
                      borderRadius: BorderRadius.circular(12.5),
                    ),
                  ),
                ),
                // Top-right crisp dark score badge (no per-card BackdropFilter)
                if (subject.rating.score > 0)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5.5,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF14111B).withValues(
                          alpha: 0.78,
                        ),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.16),
                          width: 0.6,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                                Icons.star_rounded,
                                size: 10.5,
                                color: c.amber,
                              ),
                              const SizedBox(width: 2),
                              Text(
                                subject.rating.score.toStringAsFixed(1),
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                // Bottom-left rank pill
                if (subject.rating.rank > 0)
                  Positioned(
                    left: 6,
                    bottom: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5.5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF14111B).withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '#${subject.rating.rank}',
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6.5),
          Text(
            subject.displayName,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.2,
              fontWeight: FontWeight.w600,
              color: c.ink,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            metaShort.isNotEmpty
                ? metaShort
                : (subject.rating.total > 0
                    ? '${formatCount(subject.rating.total)}人评'
                    : subject.subjectType.label),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              color: c.inkMuted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterDetailCard(BuildContext context, BgmSubject subject) {
    final c = KomaColors.of(context);
    final tags = _displayTags(subject, max: 4);
    final metaLine = _buildSubtitleMeta(subject);

    return KomaCard(
      padding: const EdgeInsets.all(12),
      radius: 18,
      onTap: () => KomaNav.toSubject(context, subject),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Hero(
            tag: 'subject_cover_${subject.id}',
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: c.border, width: 0.6),
              ),
              child: BlurUpNetworkImage(
                url: subject.images.card,
                width: 68,
                height: 96,
                borderRadius: BorderRadius.circular(11.5),
              ),
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  subject.displayName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        height: 1.3,
                      ),
                ),
                if (subject.subtitleName.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subject.subtitleName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: c.inkMuted),
                  ),
                ],
                if (metaLine.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    metaLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: c.inkSecondary),
                  ),
                ],
                const SizedBox(height: 6),
                KomaScoreBadge(
                  score: subject.rating.score,
                  total: subject.rating.total,
                  rank: subject.rating.rank,
                ),
                if (tags.isNotEmpty) ...[
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 5,
                    runSpacing: 5,
                    children: [
                      for (final tag in tags)
                        KomaTagPill(label: tag, compact: true),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==================== TAB 3: 每日放送 ====================

  Widget _buildCalendarTab(BuildContext context) {
    final c = KomaColors.of(context);
    final todayWeekday = DateTime.now().weekday.clamp(1, 7);
    final entries = _calendarMap[_selectedWeekday] ?? const <BgmCalendarEntry>[];
    final isToday = _selectedWeekday == todayWeekday;

    return Column(
      children: [
        // 7-day weekday strip
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: c.border, width: 0.7),
            ),
            child: Row(
              children: List.generate(7, (i) {
                final day = i + 1;
                final selected = day == _selectedWeekday;
                final today = day == todayWeekday;
                return Expanded(
                  child: KomaPressScale(
                    onTap: () {
                      if (selected) return;
                      HapticFeedback.selectionClick();
                      setState(() => _selectedWeekday = day);
                    },
                    scaleDown: 0.92,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: selected ? c.accent : Colors.transparent,
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            today ? '今' : '周',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w600,
                              color: selected
                                  ? Colors.white.withValues(alpha: 0.85)
                                  : today
                                      ? c.accentDeep
                                      : c.inkMuted,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _weekdayShort[i],
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                              color: selected ? Colors.white : c.ink,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Container(
                            width: 4.5,
                            height: 4.5,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: today
                                  ? (selected ? Colors.white : c.sakura)
                                  : Colors.transparent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
        ),
        // Day summary header
        KomaSectionHeader(
          title: '${_weekdayFull[_selectedWeekday - 1]}${isToday ? ' · 今日放送' : ''}',
          subtitle: isToday ? '当季正在热播的新番更新日历' : '点击条目查看详情与追番进度',
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
          trailing: !_calendarLoading && entries.isNotEmpty
              ? Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 3.5,
                  ),
                  decoration: BoxDecoration(
                    color: c.accentSoft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '共 ${entries.length} 部',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: c.accentDeep,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                )
              : null,
        ),
        // Airing cards
        Expanded(
          child: RefreshIndicator(
            color: c.accent,
            backgroundColor: c.surface,
            onRefresh: _loadCalendar,
            child: _calendarLoading && _calendarMap.isEmpty
                ? const SingleChildScrollView(
                    physics: AlwaysScrollableScrollPhysics(),
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 72),
                      child: MochiLoadingWidget(label: '团雀正在整理每日放送表...'),
                    ),
                  )
                : _calendarError != null && _calendarMap.isEmpty
                    ? SingleChildScrollView(
                        physics: AlwaysScrollableScrollPhysics(),
                        child: _buildErrorBox(
                          context,
                          message: _calendarError!,
                          onRetry: _loadCalendar,
                        ),
                      )
                    : entries.isEmpty
                        ? SingleChildScrollView(
                            physics: AlwaysScrollableScrollPhysics(),
                            child: _buildEmptyBox(
                              context,
                              title: '${_weekdayFull[_selectedWeekday - 1]}暂无新番记录',
                              subtitle: '切换其他星期或下拉刷新试试',
                            ),
                          )
                        : ListView.separated(
                            key: ValueKey('cal_day_$_selectedWeekday'),
                            physics: const BouncingScrollPhysics(
                              parent: AlwaysScrollableScrollPhysics(),
                            ),
                            padding: const EdgeInsets.fromLTRB(18, 4, 18, 110),
                            itemCount: entries.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 11),
                            itemBuilder: (context, index) {
                              final entry = entries[index];
                              return KomaFadeSlideIn(
                                index: index % 8,
                                child: _buildCalendarCard(context, entry),
                              );
                            },
                          ),
          ),
        ),
      ],
    );
  }

  Widget _buildCalendarCard(BuildContext context, BgmCalendarEntry entry) {
    final c = KomaColors.of(context);
    final subject = entry.subject;
    final tags = _displayTags(subject, max: 3);
    final watchers = entry.watchers > 0
        ? entry.watchers
        : (subject.collectionCounts[3] ?? 0);
    final inSchedule = ref.watch(scheduleProvider).items.any(
          (i) => i.subjectId == subject.id,
        );

    return KomaCard(
      padding: const EdgeInsets.all(12),
      radius: 18,
      onTap: () => KomaNav.toSubject(context, subject),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Hero(
            tag: 'subject_cover_${subject.id}',
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: c.border, width: 0.6),
              ),
              child: BlurUpNetworkImage(
                url: subject.images.card,
                width: 70,
                height: 98,
                borderRadius: BorderRadius.circular(12.5),
              ),
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        subject.displayName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              height: 1.3,
                            ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    KomaPressScale(
                      haptic: true,
                      scaleDown: 0.9,
                      onTap: () async {
                        if (inSchedule) {
                          await KomaNav.toSchedule(context);
                          return;
                        }
                        final day = subject.weekday >= 1 && subject.weekday <= 7
                            ? subject.weekday
                            : _selectedWeekday;
                        await ref
                            .read(scheduleProvider.notifier)
                            .addSubject(subject, weekday: day);
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context)
                          ..hideCurrentSnackBar()
                          ..showSnackBar(
                            SnackBar(
                              content: Text('已将《${subject.displayName}》加入新番表'),
                              action: SnackBarAction(
                                label: '查看周表',
                                onPressed: () => KomaNav.toSchedule(context),
                              ),
                            ),
                          );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: inSchedule ? c.mintSoft : c.accentSoft,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: inSchedule
                                ? c.mint.withValues(alpha: 0.4)
                                : c.accent.withValues(alpha: 0.35),
                            width: 0.7,
                          ),
                        ),
                        child: Text(
                          inSchedule ? '已入表' : '+ 入表',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: inSchedule ? c.mint : c.accentDeep,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (subject.subtitleName.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subject.subtitleName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: c.inkMuted),
                  ),
                ],
                const SizedBox(height: 7),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    KomaScoreBadge(
                      score: subject.rating.score,
                      total: subject.rating.total,
                      rank: subject.rating.rank,
                    ),
                    if (watchers > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: c.epBlueSoft,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: c.epBlue.withValues(alpha: 0.28),
                            width: 0.6,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 5.5,
                              height: 5.5,
                              decoration: BoxDecoration(
                                color: c.epBlue,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              '${_formatCommaNumber(watchers)} 人在追',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: c.epBlue,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                if (tags.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 5,
                    runSpacing: 5,
                    children: [
                      for (final tag in tags)
                        KomaTagPill(label: tag, compact: true),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==================== SHARED STATES ====================

  Widget _buildPaginationFooter(
    BuildContext context, {
    required bool loadingMore,
    required bool hasMore,
    required int itemCount,
    required VoidCallback onLoadMore,
  }) {
    final c = KomaColors.of(context);
    if (loadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 18),
        child: MochiLoadingWidget(size: 52, compact: true),
      );
    }
    if (hasMore) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
        child: Center(
          child: KomaPressScale(
            onTap: onLoadMore,
            haptic: true,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: c.border, width: 0.8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.expand_more_rounded, size: 16, color: c.accentDeep),
                  const SizedBox(width: 4),
                  Text(
                    '加载更多',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Center(
        child: Text(
          '已经到底啦 · 已展示 $itemCount 部作品',
          style: TextStyle(
            fontSize: 11.5,
            color: c.inkMuted,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }

  Widget _buildErrorBox(
    BuildContext context, {
    required String message,
    required VoidCallback onRetry,
  }) {
    final c = KomaColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 56),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: c.accentSoft,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(Icons.cloud_off_rounded, size: 24, color: c.accentDeep),
          ),
          const SizedBox(height: 14),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: c.inkSecondary,
            ),
          ),
          const SizedBox(height: 14),
          KomaTagPill(
            label: '点击重试',
            color: c.accent,
            filled: true,
            onTap: onRetry,
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyBox(
    BuildContext context, {
    required String title,
    required String subtitle,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final c = KomaColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 60),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: c.surfaceSubtle,
              shape: BoxShape.circle,
              border: Border.all(color: c.border, width: 0.7),
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.auto_stories_outlined,
              size: 24,
              color: c.inkMuted,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              color: c.ink,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: c.inkMuted),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 16),
            KomaTagPill(
              label: actionLabel,
              color: c.accent,
              filled: true,
              onTap: onAction,
            ),
          ],
        ],
      ),
    );
  }
}
