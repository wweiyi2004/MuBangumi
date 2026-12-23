import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api/bangumi_api.dart';
import '../../core/models/bangumi_models.dart';
import '../../core/navigation/koma_navigator.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/widgets/koma_brand.dart';
import '../../core/widgets/koma_ui.dart';

enum _SearchScope {
  subjects('条目', '搜索番剧、书籍、游戏、标签...'),
  characters('角色', '搜索动漫/游戏角色名、日文原名...'),
  persons('人物', '搜索声优、监督、漫画家、动画公司...');

  final String label;
  final String hint;
  const _SearchScope(this.label, this.hint);
}

class _SearchSortOption {
  final String key;
  final String label;
  const _SearchSortOption(this.key, this.label);
}

class _ScoreThreshold {
  final double? minScore;
  final String label;
  const _ScoreThreshold(this.minScore, this.label);
}

/// Global Bangumi subject search screen with persisted history, trending
/// keywords, inline multi-facet filters, debounced instant search, and
/// paginated editorial results.
class SearchScreen extends ConsumerStatefulWidget {
  final String? initialQuery;

  const SearchScreen({super.key, this.initialQuery});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  static const String _historyPrefsKey = 'koma_search_history';
  static const int _maxHistoryCount = 16;
  static const int _pageSize = 20;

  static const List<BgmSubjectType?> _typeOptions = [
    null,
    BgmSubjectType.anime,
    BgmSubjectType.book,
    BgmSubjectType.music,
    BgmSubjectType.game,
    BgmSubjectType.real,
  ];

  static const List<_SearchSortOption> _sortOptions = [
    _SearchSortOption('match', '匹配度'),
    _SearchSortOption('heat', '热度'),
    _SearchSortOption('rank', '排名'),
    _SearchSortOption('score', '评分'),
  ];

  static const List<_ScoreThreshold> _scoreOptions = [
    _ScoreThreshold(null, '不限'),
    _ScoreThreshold(7.0, '7.0+'),
    _ScoreThreshold(8.0, '8.0+'),
    _ScoreThreshold(8.5, '8.5+'),
  ];

  static const List<String> _hotKeywords = [
    '芙莉莲',
    '孤独摇滚',
    '败犬女主',
    '命运石之门',
    '轻音少女',
    '新世纪福音战士',
    '物语系列',
    '凉宫春日',
    '京阿尼',
    '原创',
  ];

  late final TextEditingController _textCtrl;
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scrollCtrl = ScrollController();

  Timer? _debounce;
  bool _focused = false;
  String _activeQuery = '';

  // Filters
  _SearchScope _scope = _SearchScope.subjects;
  BgmSubjectType? _selectedType;
  String _selectedSort = 'match';
  double? _minScore;

  // History
  List<String> _history = const [];

  // Search results state
  List<BgmSubject> _results = const [];
  List<BgmCharacter> _charResults = const [];
  List<BgmPerson> _personResults = const [];
  int _total = 0;
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasMore = false;
  bool _hasSearched = false;
  String? _error;
  int _requestSeq = 0;
  String? _loadedKey;

  @override
  void initState() {
    super.initState();
    final initQ = widget.initialQuery?.trim() ?? '';
    _textCtrl = TextEditingController(text: initQ);
    _activeQuery = initQ;
    _focusNode.addListener(_onFocusChange);
    _scrollCtrl.addListener(_onScroll);
    _loadHistory();

    if (initQ.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _saveHistory(initQ);
        _executeSearch(initQ, reset: true);
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    _textCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onFocusChange() {
    if (mounted && _focused != _focusNode.hasFocus) {
      setState(() => _focused = _focusNode.hasFocus);
    }
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    final pos = _scrollCtrl.position;
    if (pos.pixels >= pos.maxScrollExtent - 320 &&
        !_loading &&
        !_loadingMore &&
        _hasMore &&
        _activeQuery.isNotEmpty) {
      _executeSearch(_activeQuery, reset: false);
    }
  }

  // ==================== HISTORY PERSISTENCE ====================

  Future<void> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_historyPrefsKey) ?? const [];
      if (mounted) {
        setState(() => _history = List<String>.from(saved));
      }
    } catch (_) {}
  }

  Future<void> _saveHistory(String rawQuery) async {
    final q = rawQuery.trim();
    if (q.isEmpty) return;
    final updated = <String>[
      q,
      ..._history.where((e) => e != q),
    ].take(_maxHistoryCount).toList();
    if (mounted) {
      setState(() => _history = updated);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_historyPrefsKey, updated);
    } catch (_) {}
  }

  Future<void> _removeHistoryItem(String item) async {
    HapticFeedback.selectionClick();
    final updated = _history.where((e) => e != item).toList();
    setState(() => _history = updated);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_historyPrefsKey, updated);
    } catch (_) {}
  }

  Future<void> _clearHistory() async {
    HapticFeedback.lightImpact();
    setState(() => _history = const []);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_historyPrefsKey);
    } catch (_) {}
  }

  // ==================== SEARCH EXECUTION ====================

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      _requestSeq++;
      setState(() {
        _activeQuery = '';
        _results = const [];
        _charResults = const [];
        _personResults = const [];
        _total = 0;
        _loading = false;
        _loadingMore = false;
        _hasMore = false;
        _hasSearched = false;
        _error = null;
      });
      return;
    }

    setState(() => _activeQuery = trimmed);
    _debounce = Timer(const Duration(milliseconds: 420), () {
      if (!mounted) return;
      _executeSearch(trimmed, reset: true);
    });
  }

  void _submitSearch([String? explicitQuery]) {
    _debounce?.cancel();
    final q = (explicitQuery ?? _textCtrl.text).trim();
    if (explicitQuery != null) {
      _textCtrl.value = TextEditingValue(
        text: q,
        selection: TextSelection.collapsed(offset: q.length),
      );
    }
    if (q.isEmpty) {
      _focusNode.requestFocus();
      return;
    }
    HapticFeedback.selectionClick();
    _focusNode.unfocus();
    setState(() => _activeQuery = q);
    _saveHistory(q);
    _executeSearch(q, reset: true);
  }

  void _clearQuery() {
    HapticFeedback.selectionClick();
    _debounce?.cancel();
    _requestSeq++;
    _textCtrl.clear();
    setState(() {
      _activeQuery = '';
      _results = const [];
      _charResults = const [];
      _personResults = const [];
      _total = 0;
      _loading = false;
      _loadingMore = false;
      _hasMore = false;
      _hasSearched = false;
      _error = null;
    });
    _focusNode.requestFocus();
  }

  bool get _hasActiveFilters =>
      _selectedType != null || _selectedSort != 'match' || _minScore != null;

  void _resetFilters() {
    HapticFeedback.selectionClick();
    setState(() {
      _selectedType = null;
      _selectedSort = 'match';
      _minScore = null;
    });
    if (_activeQuery.isNotEmpty) {
      _executeSearch(_activeQuery, reset: true);
    }
  }

  void _onFilterChanged() {
    if (_activeQuery.isNotEmpty) {
      _debounce?.cancel();
      _executeSearch(_activeQuery, reset: true);
    }
  }

  void _onSelectScope(_SearchScope next) {
    if (next == _scope) return;
    HapticFeedback.selectionClick();
    setState(() {
      _scope = next;
      _error = null;
    });
    if (_activeQuery.isNotEmpty) {
      _debounce?.cancel();
      _executeSearch(_activeQuery, reset: true);
    }
  }

  Future<void> _executeSearch(String keyword, {required bool reset}) async {
    final q = keyword.trim();
    if (q.isEmpty) return;

    final seq = ++_requestSeq;
    final scope = _scope;
    final queryKey =
        '${scope.name}|$q|${_selectedType?.code}|$_selectedSort|$_minScore';
    if (reset) {
      setState(() {
        if (_loadedKey != queryKey) {
          if (scope == _SearchScope.subjects) {
            _results = const [];
          } else if (scope == _SearchScope.characters) {
            _charResults = const [];
          } else {
            _personResults = const [];
          }
          _total = 0;
          _hasMore = false;
          _loadedKey = null;
        }
        _loading = true;
        _loadingMore = false;
        _error = null;
        _hasSearched = true;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }

    final api = ref.read(bangumiApiProvider);
    final currentLen = switch (scope) {
      _SearchScope.subjects => _results.length,
      _SearchScope.characters => _charResults.length,
      _SearchScope.persons => _personResults.length,
    };
    final offset = reset ? 0 : currentLen;

    try {
      if (scope == _SearchScope.characters) {
        final items = await api.searchCharacters(
          q,
          limit: _pageSize,
          offset: offset,
        );
        if (!mounted || seq != _requestSeq) return;
        setState(() {
          if (reset) {
            _charResults = items;
          } else {
            final seen = _charResults.map((e) => e.id).toSet();
            _charResults = [
              ..._charResults,
              ...items.where((e) => seen.add(e.id)),
            ];
          }
          _loadedKey = queryKey;
          _total = _charResults.length;
          _hasMore = items.length >= _pageSize;
          _loading = false;
          _loadingMore = false;
          _error = null;
        });
        return;
      }

      if (scope == _SearchScope.persons) {
        final items = await api.searchPersons(
          q,
          limit: _pageSize,
          offset: offset,
        );
        if (!mounted || seq != _requestSeq) return;
        setState(() {
          if (reset) {
            _personResults = items;
          } else {
            final seen = _personResults.map((e) => e.id).toSet();
            _personResults = [
              ..._personResults,
              ...items.where((e) => seen.add(e.id)),
            ];
          }
          _loadedKey = queryKey;
          _total = _personResults.length;
          _hasMore = items.length >= _pageSize;
          _loading = false;
          _loadingMore = false;
          _error = null;
        });
        return;
      }

      final res = await api.searchSubjects(
        keyword: q,
        sort: _selectedSort,
        types: _selectedType != null ? [_selectedType!.code] : null,
        ratingRange: _minScore != null
            ? ['>=${_minScore!.toStringAsFixed(1)}']
            : null,
        limit: _pageSize,
        offset: offset,
      );

      if (!mounted || seq != _requestSeq) return;
      setState(() {
        if (reset) {
          _results = _dedupeSubjects(res.items);
        } else {
          _results = _mergeUniqueSubjects(_results, res.items);
        }
        _loadedKey = queryKey;
        _total = res.total > 0 ? res.total : _results.length;
        _hasMore =
            res.items.length >= _pageSize &&
            (res.total == 0 || _results.length < res.total);
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    } catch (_) {
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (reset) {
          _error = '搜索服务暂时波动，请稍后重试';
        }
      });
    }
  }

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

  static List<String> _displayTags(BgmSubject s) {
    if (s.metaTags.isNotEmpty) return s.metaTags.take(4).toList();
    return s.tags
        .map((e) => e.name)
        .where((e) => e.isNotEmpty)
        .take(4)
        .toList();
  }

  static String _buildInfoLine(BgmSubject s) {
    if (s.info.isNotEmpty) return s.info;
    final parts = <String>[];
    if (s.airdate.isNotEmpty) parts.add(s.airdate);
    if (s.platform.isNotEmpty) parts.add(s.platform);
    if (s.eps > 0) parts.add('${s.eps}${s.subjectType.epUnit}');
    return parts.join(' · ');
  }

  // ==================== BUILD ====================

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: KomaAmbientCanvas(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _buildSearchHeader(context),
              const SizedBox(height: 6),
              _buildScopeSwitcher(context),
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: _scope == _SearchScope.subjects
                    ? _buildInlineFilterStrip(context)
                    : const SizedBox(height: 6),
              ),
              Divider(height: 1, thickness: 0.7, color: c.border),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  child: _activeQuery.isEmpty && !_hasSearched
                      ? _buildDiscoverySuggestions(context)
                      : _buildResultsView(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchHeader(BuildContext context) {
    final c = KomaColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: Row(
        children: [
          KomaIconPill(
            icon: Icons.arrow_back_ios_new_rounded,
            tooltip: '返回',
            onTap: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              height: 42,
              padding: const EdgeInsets.only(left: 13, right: 6),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: _focused
                      ? c.accent.withValues(alpha: 0.65)
                      : c.border,
                  width: _focused ? 1.1 : 0.8,
                ),
                boxShadow: [
                  BoxShadow(
                    color: (_focused ? c.accent : Colors.black).withValues(
                      alpha: _focused
                          ? (c.isDark ? 0.14 : 0.08)
                          : (c.isDark ? 0.2 : 0.03),
                    ),
                    blurRadius: _focused ? 14 : 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Icon(
                    CupertinoIcons.search,
                    size: 17,
                    color: _focused ? c.accentDeep : c.inkMuted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _textCtrl,
                      focusNode: _focusNode,
                      textInputAction: TextInputAction.search,
                      style: TextStyle(
                        fontSize: 14,
                        color: c.ink,
                        height: 1.25,
                      ),
                      cursorColor: c.accent,
                      decoration: InputDecoration(
                        hintText: _scope.hint,
                        hintStyle: TextStyle(
                          fontSize: 13.5,
                          color: c.inkMuted,
                        ),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(vertical: 9),
                      ),
                      onChanged: _onQueryChanged,
                      onSubmitted: (_) => _submitSearch(),
                    ),
                  ),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 160),
                    transitionBuilder: (child, anim) =>
                        ScaleTransition(scale: anim, child: child),
                    child: _textCtrl.text.isNotEmpty
                        ? GestureDetector(
                            key: const ValueKey('clear_btn'),
                            behavior: HitTestBehavior.opaque,
                            onTap: _clearQuery,
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: Icon(
                                Icons.cancel_rounded,
                                size: 17,
                                color: c.inkMuted,
                              ),
                            ),
                          )
                        : const SizedBox(
                            key: ValueKey('clear_empty'),
                            width: 6,
                          ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          KomaPressScale(
            onTap: () => _submitSearch(),
            scaleDown: 0.93,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
              decoration: BoxDecoration(
                color: c.accentSoft,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: c.accent.withValues(alpha: 0.32),
                  width: 0.7,
                ),
              ),
              child: Text(
                '搜索',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: c.accentDeep,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildScopeSwitcher(BuildContext context) {
    final c = KomaColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
      child: Row(
        children: _SearchScope.values.map((s) {
          final active = s == _scope;
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: KomaPressScale(
              scaleDown: 0.94,
              onTap: () => _onSelectScope(s),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: active ? c.accent : c.surfaceSubtle,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: active ? Colors.transparent : c.border,
                    width: 0.75,
                  ),
                ),
                child: Text(
                  s.label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                    color: active ? Colors.white : c.inkSecondary,
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildInlineFilterStrip(BuildContext context) {
    final c = KomaColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      child: Column(
        children: [
          // Row 1: Subject Type pills
          SizedBox(
            height: 30,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: _typeOptions.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, index) {
                final type = _typeOptions[index];
                final active = _selectedType == type;
                return _buildMicroPill(
                  context,
                  label: type == null ? '全部' : type.label,
                  active: active,
                  onTap: () {
                    if (active) return;
                    HapticFeedback.selectionClick();
                    setState(() => _selectedType = type);
                    _onFilterChanged();
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 7),
          // Row 2: Sort pills + hairline separator + Score threshold pills
          SizedBox(
            height: 28,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: Row(
                children: [
                  for (final s in _sortOptions) ...[
                    _buildMicroPill(
                      context,
                      label: s.label,
                      active: _selectedSort == s.key,
                      secondary: true,
                      onTap: () {
                        if (_selectedSort == s.key) return;
                        HapticFeedback.selectionClick();
                        setState(() => _selectedSort = s.key);
                        _onFilterChanged();
                      },
                    ),
                    const SizedBox(width: 6),
                  ],
                  Container(
                    width: 0.8,
                    height: 14,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    color: c.border,
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.star_rounded, size: 13, color: c.amber),
                  const SizedBox(width: 5),
                  for (final opt in _scoreOptions) ...[
                    _buildMicroPill(
                      context,
                      label: opt.label,
                      active: _minScore == opt.minScore,
                      amberTone: opt.minScore != null,
                      tabular: opt.minScore != null,
                      onTap: () {
                        if (_minScore == opt.minScore) return;
                        HapticFeedback.selectionClick();
                        setState(() => _minScore = opt.minScore);
                        _onFilterChanged();
                      },
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMicroPill(
    BuildContext context, {
    required String label,
    required bool active,
    required VoidCallback onTap,
    bool secondary = false,
    bool amberTone = false,
    bool tabular = false,
  }) {
    final c = KomaColors.of(context);
    final activeBg = amberTone
        ? c.amberSoft
        : secondary
            ? c.ink
            : c.accentSoft;
    final activeFg = amberTone
        ? c.amber
        : secondary
            ? c.bg
            : c.accentDeep;
    final activeBorder = amberTone
        ? c.amber.withValues(alpha: 0.40)
        : secondary
            ? c.ink
            : c.accent.withValues(alpha: 0.40);

    return KomaPressScale(
      onTap: onTap,
      scaleDown: 0.94,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
        decoration: BoxDecoration(
          color: active ? activeBg : c.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active ? activeBorder : c.border,
            width: 0.7,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? activeFg : c.inkSecondary,
            fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
            height: 1.15,
          ),
        ),
      ),
    );
  }

  // ==================== PRE-SEARCH: HISTORY & TRENDING ====================

  Widget _buildDiscoverySuggestions(BuildContext context) {
    final c = KomaColors.of(context);
    return ListView(
      key: const ValueKey('search_suggestions'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 40),
      children: [
        if (_history.isNotEmpty) ...[
          Row(
            children: [
              Text(
                '搜索历史',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const Spacer(),
              KomaPressScale(
                onTap: _clearHistory,
                scaleDown: 0.94,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.delete_outline_rounded,
                        size: 14.5,
                        color: c.inkMuted,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        '清空',
                        style: TextStyle(
                          fontSize: 12,
                          color: c.inkMuted,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in _history) _buildHistoryPill(context, item),
            ],
          ),
          const SizedBox(height: 24),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '热门搜索',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(width: 8),
            Text(
              'Bangumi 近期热词',
              style: TextStyle(fontSize: 11.5, color: c.inkMuted),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8.5,
          runSpacing: 9,
          children: [
            for (var i = 0; i < _hotKeywords.length; i++)
              _buildHotKeywordPill(context, _hotKeywords[i], i),
          ],
        ),
        const SizedBox(height: 28),
        // Subtle editorial search tip card
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: c.surfaceSubtle.withValues(alpha: c.isDark ? 0.72 : 0.85),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: c.border, width: 0.7),
          ),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.auto_awesome_rounded,
                  size: 15,
                  color: c.accentDeep,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  '支持中文译名、日文原名或作品简称，搭配上方分类与评分筛选更快定位神作',
                  style: TextStyle(
                    fontSize: 12,
                    color: c.inkSecondary,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHistoryPill(BuildContext context, String keyword) {
    final c = KomaColors.of(context);
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.border, width: 0.7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          KomaPressScale(
            onTap: () => _submitSearch(keyword),
            scaleDown: 0.95,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.history_rounded, size: 13, color: c.inkMuted),
                  const SizedBox(width: 5),
                  Text(
                    keyword,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: c.ink,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _removeHistoryItem(keyword),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(3, 6, 9, 6),
              child: Icon(Icons.close_rounded, size: 13.5, color: c.inkMuted),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHotKeywordPill(BuildContext context, String keyword, int index) {
    final c = KomaColors.of(context);
    final isTop3 = index < 3;
    return KomaPressScale(
      onTap: () => _submitSearch(keyword),
      haptic: true,
      scaleDown: 0.94,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12.5, vertical: 7),
        decoration: BoxDecoration(
          color: isTop3 ? c.accentSoft : c.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: isTop3 ? c.accent.withValues(alpha: 0.32) : c.border,
            width: 0.7,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isTop3) ...[
              Text(
                '${index + 1}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: c.accentDeep,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 5),
            ],
            Text(
              keyword,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: isTop3 ? FontWeight.w700 : FontWeight.w500,
                color: isTop3 ? c.accentDeep : c.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==================== RESULTS VIEW ====================

  Widget _buildResultsView(BuildContext context) {
    final c = KomaColors.of(context);
    final isEmpty = switch (_scope) {
      _SearchScope.subjects => _results.isEmpty,
      _SearchScope.characters => _charResults.isEmpty,
      _SearchScope.persons => _personResults.isEmpty,
    };

    if (_loading && isEmpty) {
      return const Center(
        key: ValueKey('search_loading'),
        child: MochiLoadingWidget(label: '团雀正在翻找番组目录...'),
      );
    }

    if (_error != null && isEmpty) {
      return Center(
        key: const ValueKey('search_error'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.wifi_off_rounded,
                  size: 24,
                  color: c.accentDeep,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: c.inkSecondary,
                ),
              ),
              const SizedBox(height: 16),
              KomaTagPill(
                label: '重新搜索',
                color: c.accent,
                filled: true,
                onTap: () => _executeSearch(_activeQuery, reset: true),
              ),
            ],
          ),
        ),
      );
    }

    if (isEmpty) {
      return Center(
        key: const ValueKey('search_empty'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const KomaLogo(size: 52, showShadow: false),
              const SizedBox(height: 16),
              Text(
                '没有找到与「$_activeQuery」相关的${_scope.label}',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _scope == _SearchScope.subjects && _hasActiveFilters
                    ? '当前启用了分类或评分筛选，试着放宽条件再看看'
                    : '可以试试日文原名、其他译名或更短的关键词',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  color: c.inkMuted,
                  height: 1.45,
                ),
              ),
              if (_scope == _SearchScope.subjects && _hasActiveFilters) ...[
                const SizedBox(height: 18),
                KomaTagPill(
                  label: '清除筛选条件',
                  color: c.accent,
                  filled: true,
                  onTap: _resetFilters,
                ),
              ],
            ],
          ),
        ),
      );
    }

    if (_scope == _SearchScope.characters) {
      return RefreshIndicator(
        key: const ValueKey('search_char_results'),
        color: c.accent,
        backgroundColor: c.surface,
        onRefresh: () => _executeSearch(_activeQuery, reset: true),
        child: ListView.separated(
          controller: _scrollCtrl,
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          itemCount: _charResults.length + (_loadingMore ? 1 : 0),
          separatorBuilder: (_, _) => const SizedBox(height: 9),
          itemBuilder: (context, idx) {
            if (idx >= _charResults.length) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              );
            }
            final ch = _charResults[idx];
            return KomaCard(
              onTap: () => KomaNav.toCharacter(context, ch.id, initial: ch),
              padding: const EdgeInsets.all(11),
              radius: 16,
              child: Row(
                children: [
                  KomaAvatar(
                    url: ch.avatar,
                    name: ch.displayName,
                    size: 48,
                    showBorder: true,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ch.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                          ),
                        ),
                        if (ch.name.isNotEmpty && ch.name != ch.displayName) ...[
                          const SizedBox(height: 2),
                          Text(
                            ch.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, color: c.inkMuted),
                          ),
                        ],
                      ],
                    ),
                  ),
                  KomaTagPill(label: '角色', color: c.accentDeep, compact: true),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right_rounded, size: 18, color: c.inkMuted),
                ],
              ),
            );
          },
        ),
      );
    }

    if (_scope == _SearchScope.persons) {
      return RefreshIndicator(
        key: const ValueKey('search_person_results'),
        color: c.accent,
        backgroundColor: c.surface,
        onRefresh: () => _executeSearch(_activeQuery, reset: true),
        child: ListView.separated(
          controller: _scrollCtrl,
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          itemCount: _personResults.length + (_loadingMore ? 1 : 0),
          separatorBuilder: (_, _) => const SizedBox(height: 9),
          itemBuilder: (context, idx) {
            if (idx >= _personResults.length) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              );
            }
            final p = _personResults[idx];
            return KomaCard(
              onTap: () => KomaNav.toPerson(context, p.id, initial: p),
              padding: const EdgeInsets.all(11),
              radius: 16,
              child: Row(
                children: [
                  KomaAvatar(
                    url: p.avatar,
                    name: p.displayName,
                    size: 48,
                    showBorder: true,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                          ),
                        ),
                        if (p.name.isNotEmpty && p.name != p.displayName) ...[
                          const SizedBox(height: 2),
                          Text(
                            p.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, color: c.inkMuted),
                          ),
                        ],
                      ],
                    ),
                  ),
                  KomaTagPill(label: '人物', color: c.epBlue, compact: true),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right_rounded, size: 18, color: c.inkMuted),
                ],
              ),
            );
          },
        ),
      );
    }

    return RefreshIndicator(
      key: const ValueKey('search_results'),
      color: c.accent,
      backgroundColor: c.surface,
      onRefresh: () => _executeSearch(_activeQuery, reset: true),
      child: CustomScrollView(
        controller: _scrollCtrl,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
              child: Row(
                children: [
                  Text(
                    '找到 $_total 个相关条目',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: c.inkSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (_loading) ...[
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: c.accent,
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (_hasActiveFilters)
                    KomaPressScale(
                      onTap: _resetFilters,
                      scaleDown: 0.94,
                      child: Text(
                        '重置筛选',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: c.accentDeep,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final subject = _results[index];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 11),
                    child: KomaFadeSlideIn(
                      index: index % 8,
                      child: _buildResultCard(context, subject),
                    ),
                  );
                },
                childCount: _results.length,
              ),
            ),
          ),
          SliverToBoxAdapter(child: _buildPaginationFooter(context)),
          const SliverToBoxAdapter(child: SizedBox(height: 44)),
        ],
      ),
    );
  }

  Widget _buildResultCard(BuildContext context, BgmSubject subject) {
    final c = KomaColors.of(context);
    final tags = _displayTags(subject);
    final infoLine = _buildInfoLine(subject);

    return KomaCard(
      padding: const EdgeInsets.all(12),
      radius: 18,
      onTap: () {
        if (_activeQuery.isNotEmpty) {
          _saveHistory(_activeQuery);
        }
        KomaNav.toSubject(context, subject);
      },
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
                    if (_selectedType == null) ...[
                      const SizedBox(width: 6),
                      Container(
                        margin: const EdgeInsets.only(top: 2),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6.5,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: c.surfaceSubtle,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: c.border, width: 0.6),
                        ),
                        child: Text(
                          subject.subjectType.label,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: c.inkSecondary,
                          ),
                        ),
                      ),
                    ],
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
                if (infoLine.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    infoLine,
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
                  const SizedBox(height: 7.5),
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

  Widget _buildPaginationFooter(BuildContext context) {
    final c = KomaColors.of(context);
    if (_loadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 18),
        child: MochiLoadingWidget(size: 50, compact: true),
      );
    }
    if (_hasMore) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
        child: Center(
          child: KomaPressScale(
            onTap: () => _executeSearch(_activeQuery, reset: false),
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
          '已展示全部 ${_results.length} 个结果',
          style: TextStyle(
            fontSize: 11.5,
            color: c.inkMuted,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}
