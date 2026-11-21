import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/layout/app_layout.dart';
import '../core/storage/browsing_store.dart';
import '../features/collection/domain/library_filtering.dart';
import '../features/collection/presentation/library_collection_sliver.dart';
import '../features/collection/presentation/library_controls.dart';
import '../features/collection/presentation/library_filter_controls.dart';
import '../models/bangumi_models.dart';
import '../models/episode_edit.dart';
import '../models/library_batch.dart';
import '../navigation/app_destination.dart';
import '../state/local_data_state.dart';
import '../state/session_controller.dart';
import '../state/subject_view_controller.dart';
import '../widgets/episode_grid_sheet.dart';
import '../widgets/episode_undo_message.dart';
import '../widgets/scroll_to_top_frame.dart';
import '../widgets/subject_widgets.dart';
import 'collection_stats_page.dart';
import 'library_batch_page.dart';

/// Statistics count every subject type, so their destinations start untyped.
Future<void> openCollectionLibrary(
  BuildContext context, {
  required CollectionType? collectionType,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute<void>(
    builder: (_) => Scaffold(
      appBar: AppBar(title: const Text('我的收藏')),
      body: LibraryPage(
        initialSubjectType: null,
        initialCollectionType: collectionType,
        showTitle: false,
        rememberFilters: false,
      ),
    ),
  ),
);

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({
    super.key,
    this.initialSubjectType = SubjectType.anime,
    this.initialCollectionType = CollectionType.doing,
    this.showTitle = true,
    this.rememberFilters = true,
  });

  final SubjectType? initialSubjectType;
  final CollectionType? initialCollectionType;
  final bool showTitle;
  final bool rememberFilters;

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  late SubjectType? _subjectType;
  late CollectionType? _type;
  LibraryProgressFilter _progress = LibraryProgressFilter.all;
  LibrarySort _sort = LibrarySort.updated;
  int _minimumRating = 0;
  String _query = '';
  Timer? _searchDebounce;
  final _queryController = TextEditingController();
  final _scrollController = ScrollController();
  String? _account;
  int _preferenceRevision = 0;
  bool _saveErrorShown = false;
  bool _selectionMode = false;
  final _selected = <int>{};
  List<UserCollection>? _filteredSource;
  LibraryFilterQuery? _filteredKey;
  List<UserCollection> _filteredItems = const [];
  int _typedCount = 0;

  @override
  void initState() {
    super.initState();
    _subjectType = widget.initialSubjectType;
    _type = widget.initialCollectionType;
    ref.listenManual(localBrowsingEpochProvider, (_, _) {
      if (mounted) _bindAccount(ref.read(sessionProvider).user?.username);
    });
    ref.listenManual(sessionProvider.select((state) => state.user?.id), (
      previous,
      next,
    ) {
      if (mounted && previous != next) {
        setState(() {
          _selected.clear();
          _selectionMode = false;
        });
      }
    });
    ref.listenManual(sessionProvider.select((state) => state.collections), (
      _,
      next,
    ) {
      final available = {for (final item in next) item.subjectId};
      if (mounted && _selected.any((id) => !available.contains(id))) {
        setState(() => _selected.removeWhere((id) => !available.contains(id)));
      }
    });
    ref.listenManual(
      sessionProvider.select((state) => state.user?.username),
      (previous, next) => _bindAccount(next),
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _queryController.dispose();
    _scrollController.dispose();
    _preferenceRevision++;
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _preferenceRevision++;
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 180), () {
      if (mounted) setState(() => _query = value);
    });
  }

  void _bindAccount(String? account) {
    _account = account;
    final revision = ++_preferenceRevision;
    _searchDebounce?.cancel();
    _queryController.clear();
    setState(() {
      _query = '';
      _selected.clear();
      _selectionMode = false;
      _subjectType = widget.initialSubjectType;
      _type = widget.initialCollectionType;
      _progress = LibraryProgressFilter.all;
      _sort = LibrarySort.updated;
      _minimumRating = 0;
      _saveErrorShown = false;
    });
    if (widget.rememberFilters && account != null && account.isNotEmpty) {
      unawaited(_restorePreferences(account, revision));
    }
  }

  Future<void> _restorePreferences(String account, int revision) async {
    try {
      final data = await ref
          .read(browsingRepositoryProvider)
          .readLibrary(account);
      if (!mounted ||
          revision != _preferenceRevision ||
          account != _account ||
          data == null) {
        return;
      }
      setState(() {
        if (data.containsKey('subject_type')) {
          _subjectType = data['subject_type'] == null
              ? null
              : SubjectType.values
                        .where((type) => type.value == data['subject_type'])
                        .firstOrNull ??
                    widget.initialSubjectType;
        }
        if (data.containsKey('collection_type')) {
          _type = data['collection_type'] == null
              ? null
              : CollectionType.values
                        .where((type) => type.value == data['collection_type'])
                        .firstOrNull ??
                    widget.initialCollectionType;
        }
        _sort =
            LibrarySort.values
                .where((sort) => sort.name == data['sort'])
                .firstOrNull ??
            LibrarySort.updated;
        _progress =
            LibraryProgressFilter.values
                .where((progress) => progress.name == data['progress'])
                .firstOrNull ??
            LibraryProgressFilter.all;
        if (_subjectType != null &&
            !_subjectType!.hasEpisodes &&
            !_subjectType!.hasVolumes) {
          _progress = LibraryProgressFilter.all;
        }
        _minimumRating =
            data['minimum_rating'] is int &&
                const [0, 6, 7, 8, 9].contains(data['minimum_rating'])
            ? data['minimum_rating'] as int
            : 0;
      });
    } catch (_) {
      // Optional preferences never block browsing the loaded collection.
    }
  }

  void _changeFilters(VoidCallback change) {
    _preferenceRevision++;
    setState(change);
    final account = _account;
    if (!widget.rememberFilters || account == null || account.isEmpty) return;
    unawaited(
      _savePreferences(account, {
        'subject_type': _subjectType?.value,
        'collection_type': _type?.value,
        'progress': _progress.name,
        'sort': _sort.name,
        'minimum_rating': _minimumRating,
      }),
    );
  }

  Future<void> _savePreferences(
    String account,
    Map<String, dynamic> settings,
  ) async {
    try {
      await ref.read(browsingRepositoryProvider).saveLibrary(account, settings);
      if (mounted && account == _account) _saveErrorShown = false;
    } catch (_) {
      if (!mounted || account != _account || _saveErrorShown) return;
      _saveErrorShown = true;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('筛选已应用，但暂时无法记住设置')));
    }
  }

  List<UserCollection> _filterItems(List<UserCollection> collections) {
    final key = (
      subjectType: _subjectType,
      collectionType: _type,
      keyword: normalizeLibraryKeyword(_query),
      minimumRating: _minimumRating,
      progress: _progress,
      sort: _sort,
    );
    if (identical(_filteredSource, collections) && key == _filteredKey) {
      return _filteredItems;
    }
    _filteredSource = collections;
    _filteredKey = key;
    _typedCount = countLibrarySubjects(collections, _subjectType);
    return _filteredItems = filterLibraryCollections(collections, key);
  }

  void _toggleSelection(int subjectId) => setState(() {
    if (!_selected.add(subjectId)) _selected.remove(subjectId);
  });

  Future<void> _openBatch(LibraryBatchKind kind) async {
    final session = ref.read(sessionProvider.notifier);
    final actor = session.batchAccount;
    if (actor == null || _selected.isEmpty) return;
    final selected = {
      for (final item in ref.read(sessionProvider).collections)
        if (_selected.contains(item.subjectId)) item.subjectId: item,
    }.values.toList();
    FocusManager.instance.primaryFocus?.unfocus();
    final completed = await openLibraryBatchPage(
      context,
      selected: selected,
      kind: kind,
    );
    if (!mounted || !session.isCurrentBatchAccount(actor)) return;
    setState(() {
      _selected.removeAll(completed ?? {});
      if (_selected.isEmpty) _selectionMode = false;
    });
  }

  void _toggleSelectionMode() => setState(() {
    _selectionMode = !_selectionMode;
    if (!_selectionMode) _selected.clear();
  });

  void _exitSelectionMode() => setState(() {
    _selected.clear();
    _selectionMode = false;
  });

  void _selectVisible(Set<int> visibleIds, bool allVisible) => setState(() {
    if (allVisible) {
      _selected.removeAll(visibleIds);
    } else {
      _selected.addAll(visibleIds);
    }
  });

  void _selectSubjectType(SubjectType? type) => _changeFilters(() {
    _subjectType = type;
    if (type == null || (!type.hasEpisodes && !type.hasVolumes)) {
      _progress = LibraryProgressFilter.all;
    }
  });

  void _selectCollectionType(CollectionType? type) =>
      _changeFilters(() => _type = type);

  void _openIndexes(BuildContext context) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const IndexListRoute()));
  }

  void _openStatistics(BuildContext context) {
    final user = ref.read(sessionProvider).user;
    if (user == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Consumer(
          builder: (context, ref, _) {
            final snapshot = ref.watch(
              sessionProvider.select(
                (state) => (
                  user: state.user,
                  collections: state.collections,
                  loading: state.isLoadingCollections,
                  cached: state.isUsingCachedCollections,
                  coverage: state.collectionCoverage,
                ),
              ),
            );
            if (snapshot.user?.username != user.username) {
              return Scaffold(
                appBar: AppBar(title: const Text('统计与回顾')),
                body: const Center(child: Text('账号已变更，请返回收藏重新进入')),
              );
            }
            return CollectionStatsPage(
              displayName: snapshot.user?.displayName,
              username: user.username,
              collections: snapshot.collections,
              isLoading: snapshot.loading,
              isCached: snapshot.cached,
              coverage: snapshot.coverage,
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final collections = ref.watch(
      sessionProvider.select((state) => state.collections),
    );
    final isLoadingCollections = ref.watch(
      sessionProvider.select((state) => state.isLoadingCollections),
    );
    final updating = ref.watch(
      sessionProvider.select((state) => state.updatingSubjects),
    );
    final items = _filterItems(collections);
    final typedCount = _typedCount;
    final canBatch = ref.watch(
      sessionProvider.select(
        (state) =>
            state.user != null &&
            state.phase == SessionPhase.signedIn &&
            !state.isAuthenticating,
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final phone = constraints.maxWidth < AppLayout.phone;
        final view = ref.watch(subjectViewProvider('library'));
        final poster =
            !_selectionMode &&
            (view == SubjectView.twoColumns ||
                view == SubjectView.threeColumns);
        final columns = _selectionMode || view == SubjectView.list
            ? 1
            : poster
            ? (view == SubjectView.twoColumns ? 2 : 3)
            : constraints.maxWidth >= 1050
            ? 3
            : constraints.maxWidth >= 640
            ? 2
            : 1;
        final pagePad = AppLayout.pagePadding(context);
        return Column(
          children: [
            Expanded(
              child: ScrollToTopFrame(
                controller: _scrollController,
                child: RefreshIndicator(
                  onRefresh: () => ref.read(sessionProvider.notifier).refresh(),
                  child: CustomScrollView(
                    controller: _scrollController,
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      LibraryHeader(
                        phone: phone,
                        pagePad: pagePad,
                        showTitle: widget.showTitle,
                        view: view,
                        selectionMode: _selectionMode,
                        visibleCount: items.length,
                        typedCount: typedCount,
                        totalCount: collections.length,
                        isLoadingCollections: isLoadingCollections,
                        filters: buildLibraryFilterControls(
                          context,
                          phone: phone,
                          queryController: _queryController,
                          subjectType: _subjectType,
                          collectionType: _type,
                          progress: _progress,
                          sort: _sort,
                          minimumRating: _minimumRating,
                          onQueryChanged: _onQueryChanged,
                          onSubjectTypeChanged: _selectSubjectType,
                          onCollectionTypeChanged: _selectCollectionType,
                          onShowFilters: _showFilters,
                          onResetFilters: _resetFilters,
                        ),
                        onViewChanged: (value) => ref
                            .read(subjectViewProvider('library').notifier)
                            .select(value),
                        onOpenIndexes: () => _openIndexes(context),
                        onOpenStatistics: () => _openStatistics(context),
                        onToggleSelection: !canBatch
                            ? null
                            : _toggleSelectionMode,
                      ),
                      LibraryCollectionSliver(
                        items: items,
                        pagePad: pagePad,
                        columns: columns,
                        poster: poster,
                        selectionMode: _selectionMode,
                        selected: _selected,
                        showTypeBadge: _subjectType == null,
                        updating: updating,
                        onToggleSelection: _toggleSelection,
                        onOpenSubject: (context, subject) =>
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => SubjectRoute(subject: subject),
                              ),
                            ),
                        onEpisodeGrid: (context, collection) =>
                            showEpisodeGridSheet(context, ref, collection),
                        onMarkNext: _markNext,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_selectionMode)
              LibraryBatchToolbar(
                visible: items,
                selected: _selected,
                canBatch: canBatch,
                onExit: _exitSelectionMode,
                onClear: () => setState(_selected.clear),
                onToggleVisible: _selectVisible,
                onOpenBatch: _openBatch,
              ),
          ],
        );
      },
    );
  }

  Future<void> _markNext(UserCollection collection) async {
    EpisodeUndo? undo;
    final controller = ref.read(sessionProvider.notifier);
    final error = await controller.markNextEpisode(
      collection,
      onUndoReady: (value) => undo = value,
    );
    if (!mounted) return;
    if (error != null) {
      showAppMessage(context, error);
    } else if (undo != null) {
      showEpisodeUndoMessage(context, controller, undo!);
    }
  }

  Future<void> _showFilters() async {
    _preferenceRevision++;
    final account = _account;
    await showLibraryFilters(
      context,
      initialProgress: _progress,
      initialSort: _sort,
      initialMinimumRating: _minimumRating,
      onApply: (progress, sort, minimumRating) {
        if (!mounted || account != _account) return;
        _changeFilters(() {
          _progress = progress;
          _sort = sort;
          _minimumRating = minimumRating;
        });
      },
    );
  }

  void _resetFilters() => _changeFilters(() {
    _progress = LibraryProgressFilter.all;
    _sort = LibrarySort.updated;
    _minimumRating = 0;
  });
}
