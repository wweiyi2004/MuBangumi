import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/layout/app_layout.dart';
import '../core/network/bangumi_support.dart';
import '../core/storage/browsing_store.dart';
import '../core/theme/anime_icon.dart';
import '../features/discover/application/discover_controller.dart';
import '../features/discover/domain/discover_filters.dart';
import '../features/discover/domain/discover_query.dart';
import '../features/discover/presentation/discover_filters_sheet.dart';
import '../features/discover/presentation/discover_result_widgets.dart';
import '../models/bangumi_models.dart';
import '../navigation/app_destination.dart';
import '../state/session_controller.dart';
import '../state/subject_view_controller.dart';
import '../widgets/app_ui.dart';
import '../widgets/content_loading.dart';
import '../widgets/episode_grid_sheet.dart';
import '../widgets/recent_searches.dart';
import '../widgets/scroll_to_top_frame.dart';
import '../widgets/subject_view_menu.dart';
import '../widgets/subject_widgets.dart';

export '../features/discover/domain/discover_query.dart';
export '../navigation/app_destination.dart' show openDiscoverTagSearch;

final discoverCollectionsProvider = Provider<List<UserCollection>>(
  (ref) => ref.watch(sessionProvider.select((state) => state.collections)),
);

class DiscoverPage extends ConsumerStatefulWidget {
  const DiscoverPage({
    super.key,
    this.initialTag = '',
    this.initialSubjectType,
    this.showTitle = true,
  });

  final bool showTitle;
  final String initialTag;
  final SubjectType? initialSubjectType;

  @override
  ConsumerState<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends ConsumerState<DiscoverPage> {
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();
  Timer? _debounce;
  late final DiscoverController _results;
  List<Subject> get _subjects => _results.subjects;
  List<CharacterDetail> get _characters => _results.characters;
  List<PersonDetail> get _persons => _results.persons;
  bool get _loading => _results.loading;
  bool get _refreshing => _results.refreshing;
  bool get _loadingMore => _results.loadingMore;
  bool get _hasMore => _results.hasMore;
  String? get _error => _results.error;
  String? get _pageError => _results.pageError;

  late SubjectType _subjectType;
  late DiscoverFilters _filters;
  DiscoverSearchTarget _searchTarget = DiscoverSearchTarget.subject;

  DiscoverQueryMode get _queryMode =>
      _filters.modeFor(_searchTarget, _searchController.text);

  bool get _searching => switch (_queryMode) {
    DiscoverQueryMode.subjectSearch ||
    DiscoverQueryMode.characterSearch ||
    DiscoverQueryMode.personSearch => true,
    _ => false,
  };
  bool get _searchingSubjects => _queryMode == DiscoverQueryMode.subjectSearch;
  bool get _searchingCharacters =>
      _queryMode == DiscoverQueryMode.characterSearch;
  bool get _searchingPersons => _queryMode == DiscoverQueryMode.personSearch;

  /// TV-like seasonal browse (year + quarter).
  bool get _supportsSeason => supportsSeasonalBrowse(_subjectType);

  int get _earliestDiscoverYear => _subjectType == SubjectType.anime
      ? discoverEarliestAnimeYear
      : discoverEarliestOtherYear;

  String get _searchHint => switch (_searchTarget) {
    DiscoverSearchTarget.character => '搜索角色，例如：鲁路修',
    DiscoverSearchTarget.person => '搜索人物，例如：福山润',
    DiscoverSearchTarget.subject => switch (_subjectType) {
      SubjectType.anime => '搜索动画，例如：迷宫饭',
      SubjectType.book => '搜索书籍，例如：葬送的芙莉莲',
      SubjectType.music => '搜索音乐，例如：YOASOBI',
      SubjectType.game => '搜索游戏，例如：艾尔登法环',
      SubjectType.real => '搜索三次元，例如：孤独的美食家',
    },
  };

  int get _activeFilterCount =>
      _filters.activeCount(_queryMode, _subjectType, DateTime.now());

  @override
  void initState() {
    super.initState();
    _subjectType = widget.initialSubjectType ?? SubjectType.anime;
    _filters = DiscoverFilters.current(DateTime.now(), tag: widget.initialTag);
    _results = DiscoverController(
      api: ref.read(bangumiApiProvider),
      cache: ref.read(snapshotCacheProvider),
      query: _query,
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
    _scrollController.addListener(_onScroll);
    Future.microtask(() {
      unawaited(_startCurrentQuery());
    });
  }

  DiscoverQuery get _query => _filters.queryFor(
    target: _searchTarget,
    keyword: _searchController.text,
    subjectType: _subjectType,
  );

  @override
  void dispose() {
    _debounce?.cancel();
    _results.dispose();
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_hasMore || _loading || _refreshing || _loadingMore) return;
    if (_scrollController.position.extentAfter < 480) {
      unawaited(_loadMore());
    }
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _results.prepareSearch(_query);
    _debounce = Timer(const Duration(milliseconds: 450), _startCurrentQuery);
  }

  Future<void> _startCurrentQuery() {
    _debounce?.cancel();
    return _results.start(_query);
  }

  void _selectSubjectType(SubjectType type) {
    if (_subjectType == type) return;
    setState(() {
      _subjectType = type;
      _filters = DiscoverFilters.current(DateTime.now());
      _results.clearError();
      _results.clearSubjects();
    });
    unawaited(_startCurrentQuery());
  }

  void _resetSearchFilters() => _filters = _filters.clearSearch();

  void _clearActiveFilters() {
    setState(() {
      _filters = _searching
          ? _filters.clearSearch()
          : DiscoverFilters.current(DateTime.now());
    });
    _runCurrentQuery();
  }

  void _clearSearch() {
    _debounce?.cancel();
    _searchController.clear();
    setState(_resetSearchFilters);
    unawaited(_startCurrentQuery());
  }

  Future<void> _rememberCurrentSearch() async {
    final account = ref.read(sessionProvider).user?.username;
    final keyword = _searchController.text.trim();
    if (account == null || account.isEmpty || keyword.isEmpty) return;
    final search = RecentSearch(
      keyword: keyword,
      target: _searchTarget.name,
      subjectType: _subjectType,
    );
    try {
      await ref
          .read(browsingRepositoryProvider)
          .rememberSearch(account, search);
      if (mounted) ref.invalidate(recentSearchesProvider(account));
    } catch (_) {
      // History is optional; an unavailable local store cannot block search.
    }
  }

  void _selectRecentSearch(RecentSearch search) {
    _debounce?.cancel();
    setState(() {
      _searchTarget = DiscoverSearchTarget.values.firstWhere(
        (target) => target.name == search.target,
      );
      _subjectType = search.subjectType;
      _searchController.text = search.keyword;
      _searchController.selection = TextSelection.collapsed(
        offset: search.keyword.length,
      );
      _resetSearchFilters();
    });
    unawaited(_rememberCurrentSearch());
    _runCurrentQuery();
  }

  void _openSearchResult(Widget page) {
    unawaited(_rememberCurrentSearch());
    pushPage<void>(context, page);
  }

  void _runCurrentQuery() => unawaited(_startCurrentQuery());
  Future<void> _loadMore() => _results.loadMore();

  @override
  Widget build(BuildContext context) {
    final collections = ref.watch(discoverCollectionsProvider);
    final collectionMap = {
      for (final item in collections) item.subjectId: item,
    };
    final phone = AppLayout.isPhone(context);
    final pagePad = AppLayout.pagePadding(context);
    return ScrollToTopFrame(
      controller: _scrollController,
      child: CustomScrollView(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              pagePad,
              widget.showTitle ? AppLayout.pageTopPadding(context) : 6,
              pagePad,
              0,
            ),
            sliver: SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1220),
                  child: _buildDiscoverHeader(context, phone),
                ),
              ),
            ),
          ),
          ..._buildResultSlivers(context, collectionMap, pagePad),
          SliverToBoxAdapter(child: SizedBox(height: phone ? 88 : 96)),
        ],
      ),
    );
  }

  Widget _buildDiscoverHeader(BuildContext context, bool phone) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (widget.showTitle)
        Text('发现', style: AppLayout.pageTitleStyle(context)),
      if (widget.showTitle)
        SizedBox(height: phone ? 8 : AppLayout.sectionGap(context)),
      Row(
        children: [
          Expanded(
            child: TextField(
              controller: _searchController,
              maxLength: 4096,
              buildCounter:
                  (
                    _, {
                    required currentLength,
                    required isFocused,
                    maxLength,
                  }) => null,
              onChanged: _onSearchChanged,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) {
                _debounce?.cancel();
                unawaited(_rememberCurrentSearch());
                _runCurrentQuery();
              },
              decoration: InputDecoration(
                hintText: _searchHint,
                isDense: phone,
                prefixIcon: phone
                    ? PopupMenuButton<DiscoverSearchTarget>(
                        tooltip: '搜索范围',
                        initialValue: _searchTarget,
                        icon: const AnimeIcon(Icons.search_rounded),
                        onSelected: (target) {
                          if (_searchTarget == target) return;
                          setState(() {
                            _searchTarget = target;
                            _results.clearError();
                          });
                          _runCurrentQuery();
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: DiscoverSearchTarget.subject,
                            child: Text('条目'),
                          ),
                          const PopupMenuItem(
                            value: DiscoverSearchTarget.character,
                            child: Text('角色'),
                          ),
                          const PopupMenuItem(
                            value: DiscoverSearchTarget.person,
                            child: Text('人物'),
                          ),
                        ],
                      )
                    : const AnimeIcon(Icons.search_rounded),
                suffixIcon: _searching
                    ? IconButton(
                        tooltip: '清空搜索',
                        onPressed: _clearSearch,
                        icon: const AnimeIcon(Icons.close_rounded),
                      )
                    : null,
              ),
            ),
          ),
          SubjectViewMenu(
            value: ref.watch(subjectViewProvider('discover')),
            onChanged: (view) =>
                ref.read(subjectViewProvider('discover').notifier).select(view),
          ),
          const SizedBox(width: 10),
          Badge.count(
            count: _activeFilterCount,
            isLabelVisible: _activeFilterCount > 0,
            child: phone
                ? IconButton(
                    tooltip: '筛选',
                    onPressed: _searchTarget == DiscoverSearchTarget.subject
                        ? _showFilters
                        : null,
                    icon: const AnimeIcon(Icons.tune_rounded),
                  )
                : OutlinedButton.icon(
                    onPressed: _searchTarget == DiscoverSearchTarget.subject
                        ? _showFilters
                        : null,
                    icon: const AnimeIcon(Icons.tune_rounded),
                    label: const Text('筛选'),
                  ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      if (_searchController.text.trim().isEmpty && _filters.tag.isEmpty)
        Consumer(
          builder: (context, ref, _) {
            final account = ref.watch(
              sessionProvider.select((state) => state.user?.username),
            );
            return account == null || account.isEmpty
                ? const SizedBox.shrink()
                : RecentSearches(
                    key: ValueKey(account),
                    account: account,
                    onSelected: (search) {
                      if (ref.read(sessionProvider).user?.username == account) {
                        _selectRecentSearch(search);
                      }
                    },
                  );
          },
        ),
      if (!phone)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final target in DiscoverSearchTarget.values) ...[
                ChoiceChip(
                  label: Text(switch (target) {
                    DiscoverSearchTarget.subject => '条目',
                    DiscoverSearchTarget.character => '角色',
                    DiscoverSearchTarget.person => '人物',
                  }),
                  selected: _searchTarget == target,
                  onSelected: (_) {
                    if (_searchTarget == target) return;
                    setState(() {
                      _searchTarget = target;
                      _results.clearError();
                    });
                    _runCurrentQuery();
                  },
                ),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ),
      if (_searchTarget == DiscoverSearchTarget.subject) ...[
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final type in SubjectType.values) ...[
                ChoiceChip(
                  avatar: AnimeIcon(subjectTypeIcon(type), size: 16),
                  label: Text(type.label),
                  selected: _subjectType == type,
                  onSelected: (_) => _selectSubjectType(type),
                ),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ),
      ],
      if (!phone && _queryMode == DiscoverQueryMode.browse) ...[
        const SizedBox(height: 12),
        Material(
          color: Colors.transparent,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const AnimeIcon(
              Icons.ssid_chart_rounded,
              color: Color(0xFFF3A646),
            ),
            title: const Text(
              '评分趋势',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              phone ? '涨跌榜 · 口碑提升 · netaba.re' : '涨跌榜 · 口碑提升 · 历史曲线（netaba.re）',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const AnimeIcon(Icons.chevron_right_rounded),
            onTap: () => pushPage<void>(context, const ScoreTrendsRoute()),
          ),
        ),
      ],
      SizedBox(height: phone ? 8 : 18),
      Row(
        children: [
          Expanded(
            child: Text(switch (_queryMode) {
              DiscoverQueryMode.characterPrompt ||
              DiscoverQueryMode.characterSearch => '角色搜索',
              DiscoverQueryMode.personPrompt ||
              DiscoverQueryMode.personSearch => '人物搜索',
              DiscoverQueryMode.subjectSearch => '${_subjectType.label}搜索结果',
              DiscoverQueryMode.browse =>
                _supportsSeason
                    ? '${_subjectType.label}季度榜'
                    : '${_subjectType.label}年度榜',
            }, style: Theme.of(context).textTheme.titleLarge),
          ),
          if (phone && _queryMode == DiscoverQueryMode.browse)
            IconButton(
              tooltip: '评分趋势',
              icon: const AnimeIcon(
                Icons.ssid_chart_rounded,
                color: Color(0xFFF3A646),
              ),
              onPressed: () =>
                  pushPage<void>(context, const ScoreTrendsRoute()),
            ),
        ],
      ),
      const SizedBox(height: 4),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (!_searching && _supportsSeason)
            phone
                ? Text(
                    '${_filters.browseYear} · ${_quarterLabel(_filters.browseQuarter)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  )
                : Chip(
                    label: Text(
                      '${_filters.browseYear} · ${_quarterLabel(_filters.browseQuarter)}',
                    ),
                  ),
          if (!_searching && !_supportsSeason) ...[
            Chip(label: Text('${_filters.browseYear} 年')),
            Chip(label: Text(_browseSortLabel(_filters.browseSort))),
          ],
          if (_searchingSubjects && _filters.searchSort != 'match')
            Chip(label: Text(_searchSortLabel(_filters.searchSort))),
          if (_searchingSubjects &&
              (_filters.minimumRating > 0 || _filters.ratingExclusive))
            Chip(
              label: Text(
                '评分 ${_filters.ratingExclusive ? '>' : '≥'} ${_filters.minimumRating.toStringAsFixed(1)}',
              ),
            ),
          if (_searchingSubjects &&
              (_filters.startYear > 0 || _filters.endYear > 0))
            Chip(
              label: Text(
                _filters.startYear > 0 && _filters.endYear > 0
                    ? '${_filters.startYear}–${_filters.endYear} 年（含）'
                    : _filters.startYear > 0
                    ? '${_filters.startYear} 年及以后'
                    : '${_filters.endYear} 年及以前',
              ),
            ),
          if (_searchingSubjects && _filters.hideCollected)
            const Chip(label: Text('隐藏已收藏')),
          if (_searchingSubjects && _filters.metaTags.isNotEmpty)
            Chip(label: Text(_filters.metaTags.join(' · '))),
          if (_searchingSubjects && _filters.tag.trim().isNotEmpty)
            Chip(label: Text('标签：${_filters.tag.trim()}')),
          if (_activeFilterCount > 0)
            TextButton(
              onPressed: _clearActiveFilters,
              child: const Text('清除筛选'),
            ),
        ],
      ),
      SizedBox(height: phone ? 10 : 16),
    ],
  );

  List<Widget> _buildResultSlivers(
    BuildContext context,
    Map<int, UserCollection> collectionMap,
    double pagePad,
  ) {
    final visibleSubjects = _searchingSubjects
        ? _filters.filterResults(
            _subjects,
            isCollected: collectionMap.containsKey,
          )
        : _subjects;
    Widget box(Widget child) => SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: pagePad),
      sliver: SliverToBoxAdapter(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1220),
            child: child,
          ),
        ),
      ),
    );

    Widget buildLoadingStatus({
      required bool active,
      required String message,
    }) => LoadingStatus(
      active: active,
      operation: (
        _queryMode,
        _searchController.text.trim(),
        _subjectType,
        _filters.browseYear,
        _filters.browseQuarter,
        _filters.browseSort,
        _filters.searchSort,
      ),
      message: message,
      onRetry: _runCurrentQuery,
      onOpenWebsite: () => launchUrl(
        Uri.parse(
          'https://bgm.tv/subject_search/${Uri.encodeComponent(_searchController.text.trim())}',
        ),
        mode: LaunchMode.externalApplication,
      ),
    );

    if (_loading &&
        _subjects.isEmpty &&
        _characters.isEmpty &&
        _persons.isEmpty) {
      return [
        box(
          Column(
            children: [
              buildLoadingStatus(active: true, message: '正在加载发现内容'),
              const ContentSkeleton(),
            ],
          ),
        ),
      ];
    }
    if (_error != null &&
        _subjects.isEmpty &&
        _characters.isEmpty &&
        _persons.isEmpty) {
      return [
        box(
          EmptyState(
            icon: Icons.cloud_off_outlined,
            title: _searchingSubjects ? '筛选结果暂时无法加载' : '没有连接上 Bangumi',
            message: _error!,
            action: FilledButton.tonalIcon(
              onPressed: _runCurrentQuery,
              icon: const AnimeIcon(Icons.refresh_rounded),
              label: const Text('重试'),
            ),
          ),
        ),
      ];
    }
    final refreshingBar = [
      box(
        buildLoadingStatus(
          active: _refreshing || _loading,
          message: _searchController.text.trim().isEmpty
              ? '显示已有结果，正在更新'
              : '正在搜索，已有结果仍可查看',
        ),
      ),
    ];
    if (_queryMode == DiscoverQueryMode.characterPrompt ||
        _queryMode == DiscoverQueryMode.personPrompt) {
      return [
        box(
          DiscoverSearchPrompt(
            target: _queryMode == DiscoverQueryMode.characterPrompt
                ? DiscoverSearchTarget.character
                : DiscoverSearchTarget.person,
          ),
        ),
      ];
    }
    if ((_searchingCharacters && _characters.isEmpty) ||
        (_searchingPersons && _persons.isEmpty)) {
      return [
        box(
          EmptyDiscoverState(
            searching: true,
            resultLabel: _searchingCharacters ? '角色' : '人物',
            activeFilterCount: 0,
            keyword: _searchController.text.trim(),
            onClearFilters: () {},
            onClearSearch: _clearSearch,
            onOpenFilters: () {},
          ),
        ),
      ];
    }
    if (!_searchingCharacters &&
        !_searchingPersons &&
        visibleSubjects.isEmpty) {
      return [
        ...refreshingBar,
        if (_hasMore && _subjects.isNotEmpty)
          box(
            EmptyState(
              icon: Icons.filter_alt_outlined,
              title: '当前已加载条目均被筛除',
              message: '后续页面可能还有符合条件的作品，可以继续加载或调整筛选。',
              action: OutlinedButton.icon(
                onPressed: _showFilters,
                icon: const AnimeIcon(Icons.tune_rounded),
                label: const Text('调整筛选'),
              ),
            ),
          )
        else
          box(
            EmptyDiscoverState(
              searching: _searching,
              resultLabel: _subjectType.label,
              activeFilterCount: _activeFilterCount,
              keyword: _searchController.text.trim(),
              onClearFilters: _clearActiveFilters,
              onClearSearch: _clearSearch,
              onOpenFilters: _showFilters,
            ),
          ),
        if (_hasMore) box(_buildLoadMore()),
      ];
    }

    if (_searchingCharacters || _searchingPersons) {
      final itemCount = _searchingCharacters
          ? _characters.length
          : _persons.length;
      return [
        ...refreshingBar,
        _centeredLazySliver(
          pagePad: pagePad,
          itemCount: itemCount,
          childBuilder: (context, index) {
            if (_searchingCharacters) {
              final character = _characters[index];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: DiscoverMonoThumb(url: character.imageUrl),
                title: Text(character.displayName),
                subtitle: character.name != character.displayName
                    ? Text(character.name)
                    : null,
                trailing: const AnimeIcon(Icons.chevron_right_rounded),
                onTap: () => _openSearchResult(
                  CharacterRoute(
                    characterId: character.id,
                    seedName: character.displayName,
                    seedImageUrl: character.imageUrl,
                  ),
                ),
              );
            }
            final person = _persons[index];
            final kind = switch (person.type) {
              2 => '公司',
              3 => '团体',
              _ => '',
            };
            final personMeta = [if (kind.isNotEmpty) kind, ...person.career];
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: DiscoverMonoThumb(
                url: person.imageUrl,
                round: person.type != 2,
              ),
              title: Text(person.displayName),
              subtitle: personMeta.isEmpty
                  ? (person.name != person.displayName
                        ? Text(person.name)
                        : null)
                  : Text(personMeta.join(' / ')),
              trailing: const AnimeIcon(Icons.chevron_right_rounded),
              onTap: () => _openSearchResult(
                PersonRoute(
                  personId: person.id,
                  seedName: person.displayName,
                  seedImageUrl: person.imageUrl,
                ),
              ),
            );
          },
        ),
        if (_hasMore) box(_buildLoadMore()),
      ];
    }

    return [
      ...refreshingBar,
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: pagePad),
        sliver: SliverLayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.crossAxisExtent;
            final contentWidth = width > 1220 ? 1220.0 : width;
            final side = (width - contentWidth) / 2;
            const spacing = 12.0;
            final view = ref.watch(subjectViewProvider('discover'));
            final list = view == SubjectView.list;
            final columns = switch (view) {
              SubjectView.list => 1,
              SubjectView.twoColumns => 2,
              SubjectView.threeColumns => 3,
              SubjectView.adaptive => subjectPosterColumnCount(contentWidth),
            };
            return SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: side),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisExtent: list
                      ? subjectTileHeight(context)
                      : subjectPosterItemHeight(
                          contentWidth,
                          columns,
                          spacing: spacing,
                          textScaler: MediaQuery.textScalerOf(context),
                        ),
                  mainAxisSpacing: spacing,
                  crossAxisSpacing: spacing,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final subject = visibleSubjects[index];
                  final collection = collectionMap[subject.id];
                  void onTap() =>
                      _openSearchResult(SubjectRoute(subject: subject));
                  final onEpisodeGrid =
                      collection != null && subject.type.hasEpisodes
                      ? () => showEpisodeGridSheet(context, ref, collection)
                      : null;
                  return list
                      ? SubjectTile(
                          subject: subject,
                          collection: collection,
                          onTap: onTap,
                          onEpisodeGrid: onEpisodeGrid,
                        )
                      : SubjectPosterCard(
                          subject: subject,
                          collection: collection,
                          onTap: onTap,
                          onEpisodeGrid: onEpisodeGrid,
                        );
                }, childCount: visibleSubjects.length),
              ),
            );
          },
        ),
      ),
      if (_hasMore) box(_buildLoadMore()),
    ];
  }

  Widget _centeredLazySliver({
    required double pagePad,
    required IndexedWidgetBuilder childBuilder,
    required int itemCount,
  }) => SliverPadding(
    padding: EdgeInsets.symmetric(horizontal: pagePad),
    sliver: SliverLayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.crossAxisExtent;
        final contentWidth = width > 1220 ? 1220.0 : width;
        return SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: (width - contentWidth) / 2),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              childBuilder,
              childCount: itemCount,
              addAutomaticKeepAlives: false,
              addRepaintBoundaries: true,
            ),
          ),
        );
      },
    ),
  );

  Widget _buildLoadMore() => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Column(
      children: [
        if (_pageError != null)
          Text(
            _pageError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        Center(
          child: _loadingMore
              ? const SizedBox.square(
                  dimension: 28,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : TextButton.icon(
                  onPressed: _refreshing || _loading ? null : _loadMore,
                  icon: const AnimeIcon(Icons.expand_more_rounded),
                  label: Text(_pageError == null ? '加载更多' : '重试加载'),
                ),
        ),
      ],
    ),
  );

  Future<void> _showFilters() async {
    final type = _subjectType;
    final result = await showModalBottomSheet<DiscoverFilters>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 680),
      builder: (_) => DiscoverFiltersSheet(
        subjectType: type,
        earliestYear: _earliestDiscoverYear,
        hasKeyword: _searchController.text.trim().isNotEmpty,
        initial: _filters,
      ),
    );
    if (!mounted || result == null || type != _subjectType) return;
    setState(() {
      _filters = result;
      _results.clearSubjects();
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    unawaited(_startCurrentQuery());
  }

  String _quarterLabel(int quarter) => switch (quarter) {
    0 => '冬季（1月）',
    1 => '春季（4月）',
    2 => '夏季（7月）',
    _ => '秋季（10月）',
  };

  String _searchSortLabel(String sort) => switch (sort) {
    'heat' => '热度',
    'rank' => '排名',
    'score' => '评分',
    _ => '匹配度',
  };

  String _browseSortLabel(String sort) => switch (sort) {
    'date' => '最新',
    _ => '排名',
  };
}
