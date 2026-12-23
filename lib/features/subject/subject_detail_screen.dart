import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/bangumi_api.dart';
import '../../core/auth/auth_provider.dart';
import '../../core/models/bangumi_models.dart';
import '../../core/navigation/koma_navigator.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/widgets/koma_brand.dart';
import '../../core/widgets/koma_ui.dart';
import '../people/data/people_prefs_repository.dart';
import '../progress/episode_grid_widget.dart';
import '../schedule/state/schedule_controller.dart';

/// Museum-grade editorial Subject Detail Screen for Koma (格间).
class SubjectDetailScreen extends ConsumerStatefulWidget {
  final int subjectId;
  final BgmSubject? initialSubject;

  const SubjectDetailScreen({
    super.key,
    required this.subjectId,
    this.initialSubject,
  });

  @override
  ConsumerState<SubjectDetailScreen> createState() =>
      _SubjectDetailScreenState();
}

class _SubjectDetailScreenState extends ConsumerState<SubjectDetailScreen> {
  final ScrollController _scrollController = ScrollController();
  double _scrollOffset = 0;

  BgmSubject? _subject;
  bool _loadingDetail = true;
  String? _detailError;

  List<BgmEpisode> _episodes = const [];
  bool _loadingEpisodes = true;
  bool _episodesExpanded = false;

  List<BgmCharacter> _characters = const [];
  List<BgmPerson> _staff = const [];
  List<BgmRelation> _relations = const [];
  List<BgmComment> _comments = const [];
  List<BgmRakuenTopic> _topics = const [];
  List<BgmSubjectCollect> _friendCollects = const [];
  NetabaSubjectHistory? _scoreHistory;
  bool _loadingHistory = false;
  bool _trendExpanded = false;
  final Map<int, int> _episodeWriteSeq = {};
  int _bookWriteSeq = 0;

  bool _loadingSecondary = true;
  bool _synopsisExpanded = false;
  bool _infoboxExpanded = false;
  bool _tagsExpanded = false;
  int? _selectedRatingBar; // 1..10 highlighted bar in histogram

  @override
  void initState() {
    super.initState();
    _subject = widget.initialSubject;
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadAll();
    });
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!mounted) return;
    final next = _scrollController.offset.clamp(0.0, 220.0);
    if ((next - _scrollOffset).abs() > 1.5) {
      setState(() => _scrollOffset = next);
    }
  }

  Future<void> _loadAll({bool silent = false}) async {
    final api = ref.read(bangumiApiProvider);
    if (!silent && mounted) {
      setState(() {
        if (_subject == null) _loadingDetail = true;
        _detailError = null;
      });
    }

    final detailFuture = api.getSubjectDetail(widget.subjectId).then((detail) {
      if (!mounted) return;
      setState(() {
        _subject = detail;
        _loadingDetail = false;
        _detailError = null;
      });
    }).catchError((_) {
      if (!mounted) return;
      setState(() {
        _loadingDetail = false;
        if (_subject == null) _detailError = '条目详情加载失败，请下拉重试';
      });
    });

    final epsFuture =
        api.getSubjectEpisodes(widget.subjectId, limit: 120).then((eps) {
      if (!mounted) return;
      setState(() {
        _episodes = eps;
        _loadingEpisodes = false;
      });
    }).catchError((_) {
      if (!mounted) return;
      setState(() => _loadingEpisodes = false);
    });

    final secondaryFuture = Future.wait([
      api
          .getSubjectCharacters(widget.subjectId)
          .then((v) {
            if (mounted) setState(() => _characters = v);
          })
          .catchError((_) {}),
      api
          .getSubjectStaff(widget.subjectId)
          .then((v) {
            if (mounted) setState(() => _staff = v);
          })
          .catchError((_) {}),
      api
          .getSubjectRelations(widget.subjectId)
          .then((v) {
            if (mounted) setState(() => _relations = v);
          })
          .catchError((_) {}),
      api
          .getSubjectComments(widget.subjectId, limit: 20)
          .then((v) {
            if (mounted) setState(() => _comments = v);
          })
          .catchError((_) {}),
      api
          .getSubjectTopics(widget.subjectId)
          .then((v) {
            if (mounted) setState(() => _topics = v);
          })
          .catchError((_) {}),
      api
          .getSubjectFriendCollects(widget.subjectId, limit: 20)
          .then((v) {
            if (mounted) setState(() => _friendCollects = v);
          })
          .catchError((_) {}),
    ]).whenComplete(() {
      if (mounted) setState(() => _loadingSecondary = false);
    });

    await Future.wait([detailFuture, epsFuture, secondaryFuture]);
  }

  Future<void> _toggleTrendChart() async {
    HapticFeedback.selectionClick();
    final next = !_trendExpanded;
    setState(() => _trendExpanded = next);
    if (next && _scoreHistory == null && !_loadingHistory) {
      setState(() => _loadingHistory = true);
      final hist =
          await ref.read(bangumiApiProvider).getNetabaHistory(widget.subjectId);
      if (mounted) {
        setState(() {
          if (hist != null) _scoreHistory = hist;
          _loadingHistory = false;
        });
      }
    }
  }

  Future<void> _openInBrowser() async {
    HapticFeedback.selectionClick();
    final uri = Uri.parse('https://bgm.tv/subject/${widget.subjectId}');
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法打开外部浏览器')),
      );
    }
  }

  Future<void> _toggleSubjectSchedule(BgmSubject s) async {
    HapticFeedback.lightImpact();
    final sched = ref.read(scheduleProvider);
    final already = sched.items.any((i) => i.subjectId == s.id);
    if (already) {
      await KomaNav.toSchedule(context);
      return;
    }
    final weekday = (s.weekday >= 1 && s.weekday <= 7) ? s.weekday : null;
    await ref.read(scheduleProvider.notifier).addSubject(s, weekday: weekday);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('已将《${s.displayName}》加入本地新番表'),
          action: SnackBarAction(
            label: '查看周表',
            onPressed: () => KomaNav.toSchedule(context),
          ),
        ),
      );
  }

  void _openShareStudio() {
    final s = _subject;
    if (s == null) return;
    HapticFeedback.lightImpact();
    KomaNav.toShareStudio(
      context,
      s,
      userScore: (s.interest?.rate ?? 0) > 0 ? s.interest!.rate : null,
      userComment:
          (s.interest?.comment ?? '').isNotEmpty ? s.interest!.comment : null,
    );
  }

  Future<void> _toggleEpisode(BgmEpisode ep) async {
    final target = ep.status == BgmEpisodeStatus.done
        ? BgmEpisodeStatus.none
        : BgmEpisodeStatus.done;
    await _setEpisodeStatus(ep, target);
  }

  Future<void> _setEpisodeStatus(
    BgmEpisode ep,
    BgmEpisodeStatus target,
  ) async {
    final idx = _episodes.indexWhere((e) => e.id == ep.id);
    if (idx < 0) return;
    final previous = _episodes[idx];
    if (previous.status == target) return;

    final epSeq = (_episodeWriteSeq[ep.id] ?? 0) + 1;
    _episodeWriteSeq[ep.id] = epSeq;

    final updated = List<BgmEpisode>.from(_episodes);
    updated[idx] = previous.copyWith(status: target);
    setState(() => _episodes = updated);

    final auth = ref.read(authProvider);
    if (!auth.isAuthenticated) return;

    try {
      await ref.read(bangumiApiProvider).updateEpisodeProgress(
            episodeId: ep.id,
            subjectId: widget.subjectId,
            status: target,
          );
    } catch (_) {
      if (!mounted || _episodeWriteSeq[ep.id] != epSeq) return;
      final rollback = List<BgmEpisode>.from(_episodes);
      final rIdx = rollback.indexWhere((e) => e.id == ep.id);
      if (rIdx >= 0) {
        rollback[rIdx] = previous;
        setState(() => _episodes = rollback);
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('章节进度同步失败，请稍后重试')),
      );
    }
  }

  Future<void> _batchWatchUpTo(BgmEpisode targetEp) async {
    final previous = List<BgmEpisode>.from(_episodes);
    final batchIds = <int>[];
    final updated = _episodes.map((e) {
      if (e.type == 0 && e.sort <= targetEp.sort) {
        batchIds.add(e.id);
        return e.copyWith(status: BgmEpisodeStatus.done);
      }
      return e;
    }).toList();
    setState(() => _episodes = updated);

    final auth = ref.read(authProvider);
    if (!auth.isAuthenticated) return;

    try {
      await ref.read(bangumiApiProvider).updateEpisodeProgress(
            episodeId: targetEp.id,
            subjectId: widget.subjectId,
            status: BgmEpisodeStatus.done,
            batchWatchUpTo: true,
            batchEpisodeIds: batchIds,
          );
    } catch (_) {
      if (!mounted) return;
      setState(() => _episodes = previous);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('批量标记进度失败，请稍后重试')),
      );
    }
  }

  Future<void> _quickWatchNext() async {
    final mainEps = _episodes.where((e) => e.type == 0).toList();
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
    await _setEpisodeStatus(next, BgmEpisodeStatus.done);
  }

  Future<void> _stepBookProgress({int epDelta = 0, int volDelta = 0}) async {
    final s = _subject;
    if (s == null) return;
    final interest = s.interest ?? const BgmInterest(type: 3);
    final maxEp = s.eps > 0 ? s.eps : 9999;
    final maxVol = s.volumes > 0 ? s.volumes : 9999;
    final nextEp = (interest.epStatus + epDelta).clamp(0, maxEp);
    final nextVol = (interest.volStatus + volDelta).clamp(0, maxVol);
    if (nextEp == interest.epStatus && nextVol == interest.volStatus) return;

    HapticFeedback.lightImpact();
    final seq = ++_bookWriteSeq;
    final previous = s;
    setState(() {
      _subject = s.copyWith(
        interest: interest.copyWith(epStatus: nextEp, volStatus: nextVol),
      );
    });

    if (!ref.read(authProvider).isAuthenticated) return;
    try {
      await ref.read(bangumiApiProvider).updateBookProgress(
            subjectId: s.id,
            epStatus: epDelta != 0 ? nextEp : null,
            volStatus: volDelta != 0 ? nextVol : null,
          );
    } catch (_) {
      if (!mounted || seq != _bookWriteSeq) return;
      setState(() => _subject = previous);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('阅读进度同步失败，请稍后重试')),
      );
    }
  }

  Future<void> _openCollectionEditor() async {
    final s = _subject;
    if (s == null) return;
    HapticFeedback.lightImpact();
    final auth = ref.read(authProvider);

    final result = await showModalBottomSheet<_CollectionEditResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _CollectionEditorSheet(
        subject: s,
        isAuthenticated: auth.isAuthenticated,
        onSignIn: () {
          Navigator.of(ctx).pop();
          KomaNav.toAuth(context);
        },
      ),
    );
    if (result == null || !mounted) return;

    final previous = _subject!;
    final previousEps = List<BgmEpisode>.from(_episodes);
    final nextInterest = (previous.interest ?? const BgmInterest()).copyWith(
      type: result.collectionType,
      rate: result.rate,
      comment: result.comment,
      tags: result.tags,
      isPrivate: result.isPrivate,
      updatedAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
    );

    setState(() {
      _subject = previous.copyWith(interest: nextInterest);
      if (result.autoFinishProgress && result.collectionType == 2) {
        _episodes = _episodes
            .map((e) => e.type == 0
                ? e.copyWith(status: BgmEpisodeStatus.done)
                : e)
            .toList();
      }
    });

    if (!auth.isAuthenticated) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('访客模式已本地更新，登录账号即可同步至 Bangumi'),
          action: SnackBarAction(
            label: '去登录',
            textColor: KomaColors.of(context).sakura,
            onPressed: () => KomaNav.toAuth(context),
          ),
        ),
      );
      return;
    }

    try {
      await ref.read(bangumiApiProvider).collectSubject(
            subjectId: s.id,
            collectionType: result.collectionType,
            rate: result.rate,
            comment: result.comment,
            tags: result.tags,
            isPrivate: result.isPrivate,
            autoFinishProgress: result.autoFinishProgress,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已保存收藏 · ${BgmCollectionType.fromCode(result.collectionType).labelFor(s.type)}'
            '${result.rate > 0 ? " (${result.rate}分)" : ""}',
          ),
          duration: const Duration(milliseconds: 1600),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _subject = previous;
        _episodes = previousEps;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('收藏保存失败，请检查网络后重试')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final auth = ref.watch(authProvider);
    final api = ref.read(bangumiApiProvider);
    final peoplePrefs = ref.watch(peoplePrefsProvider);
    final visibleComments = _comments.where((cm) {
      final h = cm.user?.handle.trim().toLowerCase() ?? '';
      return h.isEmpty || !(peoplePrefs[h]?.blocked ?? false);
    }).toList();
    final visibleTopics = _topics.where((t) {
      final h = t.creator?.handle.trim().toLowerCase() ?? '';
      return h.isEmpty || !(peoplePrefs[h]?.blocked ?? false);
    }).toList();
    final subject = _subject;
    final topBarAlpha = ((_scrollOffset - 70) / 110).clamp(0.0, 1.0);

    if (subject == null && _loadingDetail) {
      return Scaffold(
        backgroundColor: c.bg,
        body: const KomaAmbientCanvas(
          child: Center(
            child: MochiLoadingWidget(label: '团雀正在展开条目画卷...'),
          ),
        ),
      );
    }

    if (subject == null && _detailError != null) {
      return Scaffold(
        backgroundColor: c.bg,
        appBar: AppBar(),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_detailError!, style: TextStyle(color: c.inkSecondary)),
              const SizedBox(height: 14),
              KomaTagPill(
                label: '重新加载',
                color: c.accent,
                filled: true,
                onTap: _loadAll,
              ),
            ],
          ),
        ),
      );
    }

    final s = subject!;
    final mainEps = _episodes.where((e) => e.type == 0).toList();
    final watchedEps =
        mainEps.where((e) => e.status == BgmEpisodeStatus.done).length;
    final totalEps = math.max(mainEps.length, s.eps);
    final showEpisodeSection = s.type != 1 &&
        (_episodes.isNotEmpty || _loadingEpisodes || s.eps > 0);
    final showBookSection = s.type == 1;

    // Combine metaTags + community tags cleanly without duplicates
    final metaSet = s.metaTags.toSet();
    final communityTags =
        s.tags.where((t) => t.name.isNotEmpty && !metaSet.contains(t.name)).toList();

    return Scaffold(
      backgroundColor: c.bg,
      body: Stack(
        children: [
          RefreshIndicator(
            color: c.accent,
            backgroundColor: c.surface,
            edgeOffset: MediaQuery.paddingOf(context).top + 56,
            onRefresh: () => _loadAll(silent: true),
            child: CustomScrollView(
              controller: _scrollController,
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              slivers: [
                // 1. Ambient Blurred Hero Header
                SliverToBoxAdapter(
                  child: _SubjectHeroHeader(
                    subjectId: widget.subjectId,
                    subject: s,
                  ),
                ),

                // 2. Primary Collection & Rating Action Bar + Schedule + Share Studio
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                    child: _PrimaryActionBar(
                      subject: s,
                      inSchedule: ref.watch(scheduleProvider).items.any(
                            (i) => i.subjectId == s.id,
                          ),
                      onEditCollection: _openCollectionEditor,
                      onToggleSchedule: () => _toggleSubjectSchedule(s),
                      onShareStudio: _openShareStudio,
                    ),
                  ),
                ),

                // 3. Editorial Rating & 10-Bar Distribution Bento Card
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                    child: _RatingBentoCard(
                      subject: s,
                      selectedScore: _selectedRatingBar,
                      onSelectBar: (score) {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _selectedRatingBar =
                              _selectedRatingBar == score ? null : score;
                        });
                      },
                    ),
                  ),
                ),

                // 3.2 Historical Score & Rank Trend Curve (netaba.re · collapsible)
                if (s.rating.score > 0)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                      child: _ScoreHistoryTrendPanel(
                        expanded: _trendExpanded,
                        loading: _loadingHistory,
                        history: _scoreHistory,
                        onToggle: _toggleTrendChart,
                      ),
                    ),
                  ),

                // 3.5 Friends Also Watching / Rated ("好友也在看")
                if (_friendCollects.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        KomaSectionHeader(
                          title: '好友也在看',
                          subtitle: '${_friendCollects.length} 位班友收藏了此条目',
                        ),
                        SizedBox(
                          height: 82,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            itemCount: _friendCollects.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 9),
                            itemBuilder: (context, idx) =>
                                _FriendCollectMiniCard(
                              collect: _friendCollects[idx],
                              subjectType: s.type,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                // 4. Finely Drawn Tags Section
                if (s.metaTags.isNotEmpty || communityTags.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        KomaSectionHeader(
                          title: '标签',
                          subtitle: '轻点任意标签检索同类条目',
                          trailing: communityTags.length > 14
                              ? GestureDetector(
                                  onTap: () => setState(
                                    () => _tagsExpanded = !_tagsExpanded,
                                  ),
                                  child: Text(
                                    _tagsExpanded ? '收起' : '展开全部',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: c.accentDeep,
                                    ),
                                  ),
                                )
                              : null,
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Wrap(
                            spacing: 7,
                            runSpacing: 7,
                            children: [
                              for (final mt in s.metaTags)
                                KomaTagPill(
                                  label: mt,
                                  color: c.accent,
                                  onTap: () => KomaNav.toSearch(
                                    context,
                                    initialQuery: mt,
                                  ),
                                ),
                              for (final t in (_tagsExpanded
                                  ? communityTags
                                  : communityTags.take(14)))
                                KomaTagPill(
                                  label: t.name,
                                  count: t.count,
                                  onTap: () => KomaNav.toSearch(
                                    context,
                                    initialQuery: t.name,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                // 5. Full Interactive 点格子 Episode Section
                if (showEpisodeSection)
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        KomaSectionHeader(
                          title: '章节进度',
                          subtitle: '轻点格子标记看过 · 长按查看单集详情与吐槽',
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (totalEps > 0)
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: Text(
                                    '$watchedEps / $totalEps ${s.subjectType.epUnit}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: c.inkSecondary,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                              if (mainEps.any(
                                (e) => e.status != BgmEpisodeStatus.done,
                              ))
                                KomaPressScale(
                                  onTap: _quickWatchNext,
                                  scaleDown: 0.92,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [c.sakura, c.accentDeep],
                                      ),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      '+1 ${s.subjectType.epUnit}',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
                                        fontFeatures: [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: KomaCard(
                            radius: 18,
                            padding: const EdgeInsets.all(14),
                            child: AnimatedSize(
                              duration: const Duration(milliseconds: 240),
                              curve: Curves.easeOutCubic,
                              alignment: Alignment.topCenter,
                              child: _loadingEpisodes && _episodes.isEmpty
                                  ? Wrap(
                                      spacing: 7,
                                      runSpacing: 7,
                                      children: List.generate(
                                        12,
                                        (_) => const KomaShimmerBox(
                                          width: 37,
                                          height: 35,
                                          radius: 9,
                                        ),
                                      ),
                                    )
                                  : _episodes.isEmpty
                                      ? Text(
                                          '该条目暂未收录章节信息',
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: c.inkMuted,
                                          ),
                                        )
                                      : EpisodeGridWidget(
                                          episodes: _episodes,
                                          subjectId: s.id,
                                          subjectTitle: s.displayName,
                                          maxVisibleMain: 24,
                                          expanded: _episodesExpanded,
                                          isAuthenticated: auth.isAuthenticated,
                                          api: api,
                                          onToggleExpand: () => setState(
                                            () => _episodesExpanded =
                                                !_episodesExpanded,
                                          ),
                                          onToggleEpisode: _toggleEpisode,
                                          onSetStatus: _setEpisodeStatus,
                                          onBatchWatchUpTo: _batchWatchUpTo,
                                        ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                // Book progress steppers when subject is a book/manga
                if (showBookSection)
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const KomaSectionHeader(
                          title: '阅读进度',
                          subtitle: '实时记录话数与单行本卷数',
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: KomaCard(
                            radius: 18,
                            padding: const EdgeInsets.all(14),
                            child: _DetailBookSteppers(
                              epStatus: s.interest?.epStatus ?? 0,
                              epTotal: s.eps,
                              volStatus: s.interest?.volStatus ?? 0,
                              volTotal: s.volumes,
                              onStepEp: (d) => _stepBookProgress(epDelta: d),
                              onStepVol: (d) => _stepBookProgress(volDelta: d),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                // 6. Expandable Synopsis
                if (s.summary.trim().isNotEmpty)
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const KomaSectionHeader(title: '简介'),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: KomaCard(
                            radius: 18,
                            padding: const EdgeInsets.all(15),
                            onTap: () => setState(
                              () => _synopsisExpanded = !_synopsisExpanded,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                AnimatedCrossFade(
                                  duration: const Duration(milliseconds: 240),
                                  crossFadeState: _synopsisExpanded
                                      ? CrossFadeState.showSecond
                                      : CrossFadeState.showFirst,
                                  firstChild: Text(
                                    s.summary.trim(),
                                    maxLines: 4,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          color: c.inkSecondary,
                                          height: 1.62,
                                        ),
                                  ),
                                  secondChild: Text(
                                    s.summary.trim(),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          color: c.inkSecondary,
                                          height: 1.62,
                                        ),
                                  ),
                                ),
                                if (s.summary.trim().length > 100) ...[
                                  const SizedBox(height: 8),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      Text(
                                        _synopsisExpanded ? '收起简介' : '展开全部',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: c.accentDeep,
                                        ),
                                      ),
                                      const SizedBox(width: 2),
                                      Icon(
                                        _synopsisExpanded
                                            ? Icons.keyboard_arrow_up_rounded
                                            : Icons.keyboard_arrow_down_rounded,
                                        size: 16,
                                        color: c.accentDeep,
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                // 7. Collapsible Infobox
                if (s.infobox.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        KomaSectionHeader(
                          title: '制作与档案',
                          trailing: s.infobox.length > 4
                              ? GestureDetector(
                                  onTap: () => setState(
                                    () => _infoboxExpanded = !_infoboxExpanded,
                                  ),
                                  child: Text(
                                    _infoboxExpanded
                                        ? '收起'
                                        : '全部 ${s.infobox.length} 项',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: c.accentDeep,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                )
                              : null,
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: KomaCard(
                            radius: 18,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 15,
                              vertical: 8,
                            ),
                            child: AnimatedCrossFade(
                              duration: const Duration(milliseconds: 240),
                              crossFadeState: _infoboxExpanded
                                  ? CrossFadeState.showSecond
                                  : CrossFadeState.showFirst,
                              firstChild: _InfoboxRows(
                                entries: s.infobox.take(4).toList(),
                              ),
                              secondChild: _InfoboxRows(entries: s.infobox),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                // 8. Characters & CV Rail
                if (_characters.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        KomaSectionHeader(
                          title: '角色与声优',
                          subtitle: '${_characters.length} 位主要角色',
                        ),
                        SizedBox(
                          height: 166,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            padding:
                                const EdgeInsets.symmetric(horizontal: 20),
                            itemCount: _characters.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 11),
                            itemBuilder: (context, index) =>
                                _CharacterRailCard(
                              character: _characters[index],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                // 9. Staff Rail
                if (_staff.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const KomaSectionHeader(title: '制作人员'),
                        SizedBox(
                          height: 66,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            padding:
                                const EdgeInsets.symmetric(horizontal: 20),
                            itemCount: _staff.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 10),
                            itemBuilder: (context, index) =>
                                _StaffRailCard(person: _staff[index]),
                          ),
                        ),
                      ],
                    ),
                  ),

                // 10. Related Subjects Rail
                if (_relations.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        KomaSectionHeader(
                          title: '关联条目',
                          subtitle: '${_relations.length} 部衍生与原作',
                        ),
                        SizedBox(
                          height: 196,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            padding:
                                const EdgeInsets.symmetric(horizontal: 20),
                            itemCount: _relations.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 11),
                            itemBuilder: (context, index) {
                              final rel = _relations[index];
                              return _RelationRailCard(
                                relation: rel,
                                onTap: () =>
                                    KomaNav.toSubject(context, rel.subject),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),

                // 11. Community Short Reviews (吐槽箱)
                if (visibleComments.isNotEmpty || _loadingSecondary)
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        KomaSectionHeader(
                          title: '吐槽箱',
                          subtitle: '班友真实短评',
                          trailing: visibleComments.isNotEmpty
                              ? KomaTagPill(
                                  label: '${visibleComments.length} 条精选',
                                  compact: true,
                                )
                              : null,
                        ),
                        if (_loadingSecondary && visibleComments.isEmpty)
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 20),
                            child: KomaShimmerBox(
                              width: double.infinity,
                              height: 110,
                              radius: 18,
                            ),
                          )
                        else
                          Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 20),
                            child: KomaCard(
                              radius: 18,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 15,
                                vertical: 6,
                              ),
                              child: Column(
                                children: [
                                  for (var i = 0;
                                      i < visibleComments.length;
                                      i++) ...[
                                    if (i > 0)
                                      Container(height: 0.7, color: c.border),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 12,
                                      ),
                                      child: _SubjectCommentItem(
                                        comment: visibleComments[i],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),

                // 12. Discussions (讨论版)
                if (visibleTopics.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        KomaSectionHeader(
                          title: '讨论版',
                          subtitle: '条目主题帖',
                          trailing: KomaTagPill(
                            label: '${visibleTopics.length}',
                            compact: true,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Column(
                            children: [
                              for (var i = 0; i < visibleTopics.length; i++) ...[
                                if (i > 0) const SizedBox(height: 9),
                                _SubjectTopicCard(
                                  topic: visibleTopics[i],
                                  onTap: () => KomaNav.toTopic(
                                    context,
                                    visibleTopics[i].id,
                                    'subject',
                                    title: visibleTopics[i].title,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                const SliverToBoxAdapter(child: SizedBox(height: 54)),
              ],
            ),
          ),

          // Scroll-reactive Translucent Floating Navigation Bar
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _FloatingDetailTopBar(
              title: s.displayName,
              alpha: topBarAlpha,
              onBack: () => Navigator.of(context).maybePop(),
              onShare: _openShareStudio,
              onOpenBrowser: _openInBrowser,
            ),
          ),
        ],
      ),
    );
  }
}

class _FloatingDetailTopBar extends StatelessWidget {
  final String title;
  final double alpha;
  final VoidCallback onBack;
  final VoidCallback onShare;
  final VoidCallback onOpenBrowser;

  const _FloatingDetailTopBar({
    required this.title,
    required this.alpha,
    required this.onBack,
    required this.onShare,
    required this.onOpenBrowser,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final topPad = MediaQuery.paddingOf(context).top;

    final barContent = Container(
      padding: EdgeInsets.fromLTRB(16, topPad + 8, 16, 10),
      decoration: BoxDecoration(
        color: c.bg.withValues(alpha: alpha * 0.90),
        border: Border(
          bottom: BorderSide(
            color: c.border.withValues(alpha: alpha * 0.9),
            width: 0.7,
          ),
        ),
      ),
      child: Row(
        children: [
          _TopGlassCircleButton(
            icon: Icons.arrow_back_ios_new_rounded,
            tooltip: '返回',
            onTap: onBack,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Opacity(
              opacity: alpha,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          _TopGlassCircleButton(
            icon: Icons.ios_share_rounded,
            tooltip: '分享卡片工作室',
            onTap: onShare,
          ),
          const SizedBox(width: 8),
          _TopGlassCircleButton(
            icon: Icons.open_in_new_rounded,
            tooltip: '在浏览器打开 Bangumi',
            onTap: onOpenBrowser,
          ),
        ],
      ),
    );

    if (alpha <= 0.04) {
      return barContent;
    }

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: alpha * 12,
          sigmaY: alpha * 12,
        ),
        child: barContent,
      ),
    );
  }
}

class _TopGlassCircleButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _TopGlassCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Tooltip(
      message: tooltip,
      child: KomaPressScale(
        onTap: onTap,
        haptic: true,
        scaleDown: 0.90,
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: c.isDark
                ? Colors.black.withValues(alpha: 0.52)
                : Colors.white.withValues(alpha: 0.86),
            border: Border.all(
              color: c.isDark
                  ? Colors.white.withValues(alpha: 0.16)
                  : Colors.white.withValues(alpha: 0.95),
              width: 0.8,
            ),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 17, color: c.ink),
        ),
      ),
    );
  }
}

class _SubjectHeroHeader extends StatelessWidget {
  final int subjectId;
  final BgmSubject subject;

  const _SubjectHeroHeader({
    required this.subjectId,
    required this.subject,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final coverUrl = subject.images.best;

    final metaParts = <String>[
      if (subject.platform.isNotEmpty) subject.platform,
      if (subject.airdate.isNotEmpty) subject.airdate,
      if (subject.eps > 0) '共 ${subject.eps} ${subject.subjectType.epUnit}',
      if (subject.type == 1 && subject.volumes > 0) '共 ${subject.volumes} 卷',
    ];

    return Stack(
      children: [
        // Ambient blurred cover backdrop fading seamlessly into c.bg
        Positioned.fill(
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (coverUrl.isNotEmpty)
                  RepaintBoundary(
                    child: ImageFiltered(
                      imageFilter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                      child: Transform.scale(
                        scale: 1.18,
                        child: BlurUpNetworkImage(
                          url: coverUrl,
                          fit: BoxFit.cover,
                          blurTransition: false,
                        ),
                      ),
                    ),
                  )
                else
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [c.accentSoft, c.epBlueSoft, c.bg],
                      ),
                    ),
                  ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        c.bg.withValues(alpha: c.isDark ? 0.42 : 0.36),
                        c.bg.withValues(alpha: c.isDark ? 0.78 : 0.76),
                        c.bg,
                      ],
                      stops: const [0.0, 0.62, 1.0],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Hero cover + editorial typography
        Padding(
          padding: EdgeInsets.fromLTRB(20, topPad + 60, 20, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Hero(
                tag: 'subject_cover_$subjectId',
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: c.isDark ? 0.42 : 0.16,
                        ),
                        blurRadius: 22,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: BlurUpNetworkImage(
                    url: coverUrl,
                    width: 112,
                    height: 158,
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 5,
                      children: [
                        KomaTagPill(
                          label: subject.subjectType.label,
                          compact: true,
                        ),
                        if (subject.rating.rank > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7.5,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: c.accentSoft,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: c.accent.withValues(alpha: 0.32),
                                width: 0.7,
                              ),
                            ),
                            child: Text(
                              'Rank #${subject.rating.rank}',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: c.accentDeep,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      subject.displayName,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            height: 1.24,
                            letterSpacing: -0.4,
                          ),
                    ),
                    if (subject.subtitleName.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        subject.subtitleName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: c.inkSecondary,
                          height: 1.35,
                        ),
                      ),
                    ],
                    if (metaParts.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        metaParts.join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: c.inkMuted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PrimaryActionBar extends StatelessWidget {
  final BgmSubject subject;
  final bool inSchedule;
  final VoidCallback onEditCollection;
  final VoidCallback onToggleSchedule;
  final VoidCallback onShareStudio;

  const _PrimaryActionBar({
    required this.subject,
    required this.inSchedule,
    required this.onEditCollection,
    required this.onToggleSchedule,
    required this.onShareStudio,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final interest = subject.interest;
    final hasCollection = interest != null && interest.type > 0;
    final colType = hasCollection
        ? BgmCollectionType.fromCode(interest.type)
        : null;

    final Color tone = switch (colType) {
      BgmCollectionType.done => c.epBlue,
      BgmCollectionType.doing => c.accent,
      BgmCollectionType.wish => c.sakura,
      BgmCollectionType.onHold => c.amber,
      BgmCollectionType.dropped => c.inkSecondary,
      null => c.accent,
    };

    return Row(
      children: [
        Expanded(
          child: KomaPressScale(
            onTap: onEditCollection,
            scaleDown: 0.97,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: BoxDecoration(
                gradient: !hasCollection
                    ? LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [c.sakura, c.accentDeep],
                      )
                    : null,
                color: hasCollection
                    ? tone.withValues(alpha: c.isDark ? 0.20 : 0.12)
                    : null,
                borderRadius: BorderRadius.circular(24),
                border: hasCollection
                    ? Border.all(
                        color: tone.withValues(alpha: 0.36),
                        width: 1.0,
                      )
                    : null,
                boxShadow: !hasCollection
                    ? [
                        BoxShadow(
                          color: c.accent.withValues(
                            alpha: c.isDark ? 0.32 : 0.28,
                          ),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ]
                    : null,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    hasCollection
                        ? Icons.bookmark_added_rounded
                        : Icons.bookmark_add_rounded,
                    size: 18,
                    color: hasCollection ? tone : Colors.white,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    hasCollection
                        ? colType!.labelFor(subject.type)
                        : '收藏 / 点格子',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: hasCollection ? tone : Colors.white,
                    ),
                  ),
                  if (hasCollection && interest.rate > 0) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 7),
                      child: Container(
                        width: 3.5,
                        height: 3.5,
                        decoration: BoxDecoration(
                          color: tone.withValues(alpha: 0.55),
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    Icon(Icons.star_rounded, size: 15, color: c.amber),
                    const SizedBox(width: 2.5),
                    Text(
                      '${interest.rate} 分',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: c.amber,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                  if (hasCollection) ...[
                    const Spacer(),
                    Icon(
                      Icons.edit_rounded,
                      size: 15,
                      color: tone.withValues(alpha: 0.72),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Tooltip(
          message: inSchedule ? '已在新番表中，点击查看' : '加入本地新番表',
          child: KomaPressScale(
            onTap: onToggleSchedule,
            scaleDown: 0.92,
            child: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: inSchedule ? c.accentSoft : c.surface,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: inSchedule
                      ? c.accent.withValues(alpha: 0.45)
                      : c.border,
                  width: 0.9,
                ),
              ),
              alignment: Alignment.center,
              child: Icon(
                inSchedule
                    ? Icons.event_available_rounded
                    : Icons.calendar_today_rounded,
                size: 18,
                color: inSchedule ? c.accentDeep : c.inkSecondary,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Tooltip(
          message: 'X 风格分享卡片',
          child: KomaPressScale(
            onTap: onShareStudio,
            scaleDown: 0.92,
            child: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: c.border, width: 0.9),
              ),
              alignment: Alignment.center,
              child: Icon(
                Icons.auto_awesome_rounded,
                size: 19,
                color: c.accentDeep,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _RatingBentoCard extends StatelessWidget {
  final BgmSubject subject;
  final int? selectedScore;
  final ValueChanged<int> onSelectBar;

  const _RatingBentoCard({
    required this.subject,
    required this.selectedScore,
    required this.onSelectBar,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final rating = subject.rating;
    final sd = rating.standardDeviation;

    final Color controversyTone;
    if (rating.total < 30) {
      controversyTone = c.inkMuted;
    } else if (sd < 1.15) {
      controversyTone = c.mint;
    } else if (sd < 1.45) {
      controversyTone = c.epBlue;
    } else if (sd < 1.75) {
      controversyTone = c.amber;
    } else {
      controversyTone = c.danger;
    }

    final maxCount = rating.counts.fold<int>(0, math.max);
    final selectedIdx = selectedScore != null ? selectedScore! - 1 : null;
    final selectedCount =
        (selectedIdx != null && selectedIdx >= 0 && selectedIdx < 10)
            ? rating.counts[selectedIdx]
            : 0;
    final selectedPct = (rating.total > 0 && selectedScore != null)
        ? (selectedCount / rating.total * 100)
        : 0.0;

    final colEntries = [
      (label: BgmCollectionType.doing.labelFor(subject.type), count: subject.collectionCounts[3] ?? 0),
      (label: BgmCollectionType.done.labelFor(subject.type), count: subject.collectionCounts[2] ?? 0),
      (label: BgmCollectionType.wish.labelFor(subject.type), count: subject.collectionCounts[1] ?? 0),
      (label: '搁置', count: subject.collectionCounts[4] ?? 0),
      (label: '抛弃', count: subject.collectionCounts[5] ?? 0),
    ];
    final hasCollections = colEntries.any((e) => e.count > 0);

    return KomaCard(
      radius: 20,
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Left column: Oversized tabular score, 5-star row, raters, controversy pill
                SizedBox(
                  width: 112,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            rating.score > 0
                                ? rating.score.toStringAsFixed(1)
                                : '—',
                            style: TextStyle(
                              fontSize: 38,
                              fontWeight: FontWeight.w800,
                              color: c.ink,
                              height: 1.0,
                              letterSpacing: -1.2,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          if (rating.score > 0) ...[
                            const SizedBox(width: 3),
                            Text(
                              '/10',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: c.inkMuted,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 6),
                      _FiveStarVisualRow(scoreOutOfTen: rating.score),
                      const SizedBox(height: 6),
                      Text(
                        rating.total > 0
                            ? '${_formatWithCommas(rating.total)} 人评分'
                            : '暂无足够评分',
                        style: TextStyle(
                          fontSize: 11,
                          color: c.inkSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (rating.total > 0) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: controversyTone.withValues(
                              alpha: c.isDark ? 0.18 : 0.11,
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            sd > 0
                                ? '${rating.controversyLabel} · σ=${sd.toStringAsFixed(2)}'
                                : rating.controversyLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: controversyTone,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Container(width: 0.7, color: c.border),
                ),

                // Right column: Interactive 10-Bar Rating Distribution Histogram (10 down to 1)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        height: 22,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          child: selectedScore != null
                              ? Align(
                                  key: ValueKey('sel_$selectedScore'),
                                  alignment: Alignment.centerLeft,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: c.accentSoft,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      '$selectedScore分 · ${_formatWithCommas(selectedCount)}人 (${selectedPct.toStringAsFixed(1)}%)',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: c.accentDeep,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                )
                              : Align(
                                  key: const ValueKey('hint'),
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    '评分分布 · 轻点柱条查看明细',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: c.inkMuted,
                                    ),
                                  ),
                                ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 84,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (var score = 10; score >= 1; score--)
                              Expanded(
                                child: _HistogramBar(
                                  score: score,
                                  ratio: maxCount > 0
                                      ? rating.counts[score - 1] / maxCount
                                      : 0.0,
                                  selected: selectedScore == score,
                                  dimmed: selectedScore != null &&
                                      selectedScore != score,
                                  onTap: () => onSelectBar(score),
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

          if (hasCollections) ...[
            const SizedBox(height: 14),
            Container(height: 0.7, color: c.border),
            const SizedBox(height: 11),
            Row(
              children: [
                for (final item in colEntries)
                  Expanded(
                    child: Column(
                      children: [
                        Text(
                          formatCount(item.count),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          item.label,
                          style: TextStyle(
                            fontSize: 10,
                            color: c.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _FiveStarVisualRow extends StatelessWidget {
  final double scoreOutOfTen;
  const _FiveStarVisualRow({required this.scoreOutOfTen});

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final stars = scoreOutOfTen / 2.0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(5, (i) {
        final idx = i + 1;
        IconData icon;
        Color color;
        if (stars >= idx - 0.15) {
          icon = Icons.star_rounded;
          color = c.amber;
        } else if (stars >= idx - 0.65) {
          icon = Icons.star_half_rounded;
          color = c.amber;
        } else {
          icon = Icons.star_rounded;
          color = c.border;
        }
        return Icon(icon, size: 15, color: color);
      }),
    );
  }
}

class _HistogramBar extends StatelessWidget {
  final int score;
  final double ratio;
  final bool selected;
  final bool dimmed;
  final VoidCallback onTap;

  const _HistogramBar({
    required this.score,
    required this.ratio,
    required this.selected,
    required this.dimmed,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final double barH = (ratio * 62).clamp(ratio > 0 ? 4.5 : 2.5, 62.0);
    final t = (score - 1) / 9.0;
    final barTopColor = Color.lerp(c.epBlue, c.accent, t)!;
    final barBottomColor =
        Color.lerp(c.epBlue.withValues(alpha: 0.72), c.sakura, t)!;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          AnimatedOpacity(
            duration: const Duration(milliseconds: 180),
            opacity: dimmed ? 0.36 : 1.0,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 360),
              curve: Curves.easeOutCubic,
              width: selected ? 11.5 : 8.5,
              height: barH,
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(5),
                  bottom: Radius.circular(2.5),
                ),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: selected
                      ? [c.accentDeep, c.sakura]
                      : [barTopColor, barBottomColor],
                ),
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: c.accent.withValues(alpha: 0.36),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ]
                    : null,
              ),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            '$score',
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
              color: selected ? c.accentDeep : c.inkMuted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailBookSteppers extends StatelessWidget {
  final int epStatus;
  final int epTotal;
  final int volStatus;
  final int volTotal;
  final ValueChanged<int> onStepEp;
  final ValueChanged<int> onStepVol;

  const _DetailBookSteppers({
    required this.epStatus,
    required this.epTotal,
    required this.volStatus,
    required this.volTotal,
    required this.onStepEp,
    required this.onStepVol,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _BookMiniStepper(
            label: '话',
            current: epStatus,
            total: epTotal,
            onMinus: epStatus > 0 ? () => onStepEp(-1) : null,
            onPlus:
                (epTotal == 0 || epStatus < epTotal) ? () => onStepEp(1) : null,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _BookMiniStepper(
            label: '卷',
            current: volStatus,
            total: volTotal,
            onMinus: volStatus > 0 ? () => onStepVol(-1) : null,
            onPlus: (volTotal == 0 || volStatus < volTotal)
                ? () => onStepVol(1)
                : null,
          ),
        ),
      ],
    );
  }
}

class _BookMiniStepper extends StatelessWidget {
  final String label;
  final int current;
  final int total;
  final VoidCallback? onMinus;
  final VoidCallback? onPlus;

  const _BookMiniStepper({
    required this.label,
    required this.current,
    required this.total,
    this.onMinus,
    this.onPlus,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: c.border, width: 0.7),
      ),
      child: Row(
        children: [
          KomaPressScale(
            onTap: onMinus,
            scaleDown: 0.88,
            child: Opacity(
              opacity: onMinus != null ? 1.0 : 0.35,
              child: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: c.border, width: 0.7),
                ),
                alignment: Alignment.center,
                child: Icon(Icons.remove_rounded, size: 16, color: c.ink),
              ),
            ),
          ),
          Expanded(
            child: Column(
              children: [
                Text(
                  total > 0 ? '$current / $total' : '$current',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  label,
                  style: TextStyle(fontSize: 10.5, color: c.inkMuted),
                ),
              ],
            ),
          ),
          KomaPressScale(
            onTap: onPlus,
            scaleDown: 0.88,
            child: Opacity(
              opacity: onPlus != null ? 1.0 : 0.35,
              child: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: c.accent,
                  borderRadius: BorderRadius.circular(9),
                ),
                alignment: Alignment.center,
                child: const Icon(
                  Icons.add_rounded,
                  size: 16,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoboxRows extends StatelessWidget {
  final List<MapEntry<String, String>> entries;
  const _InfoboxRows({required this.entries});

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Column(
      children: [
        for (var i = 0; i < entries.length; i++) ...[
          if (i > 0) Container(height: 0.7, color: c.border),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 82,
                  child: Text(
                    entries[i].key,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: c.inkMuted,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    entries[i].value,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.42,
                      color: c.ink,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _CharacterRailCard extends StatelessWidget {
  final BgmCharacter character;
  const _CharacterRailCard({required this.character});

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return KomaPressScale(
      haptic: true,
      scaleDown: 0.95,
      onTap: character.id > 0
          ? () => KomaNav.toCharacter(context, character.id, initial: character)
          : null,
      child: SizedBox(
        width: 92,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                BlurUpNetworkImage(
                  url: character.avatar,
                  width: 92,
                  height: 108,
                  borderRadius: BorderRadius.circular(14),
                  fallbackIcon: Icons.face_rounded,
                ),
                if (character.relation.isNotEmpty)
                  Positioned(
                    left: 6,
                    bottom: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.56),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        character.relation,
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              character.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            if (character.actorName.isNotEmpty) ...[
              const SizedBox(height: 1.5),
              Text(
                'CV ${character.actorName}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  color: c.inkMuted,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StaffRailCard extends StatelessWidget {
  final BgmPerson person;
  const _StaffRailCard({required this.person});

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return SizedBox(
      width: 162,
      child: KomaCard(
        onTap: person.id > 0
            ? () => KomaNav.toPerson(context, person.id, initial: person)
            : null,
        radius: 15,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        child: Row(
          children: [
            KomaAvatar(
              url: person.avatar,
              name: person.displayName,
              size: 40,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    person.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  if (person.role.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      person.role,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: c.inkMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RelationRailCard extends StatelessWidget {
  final BgmRelation relation;
  final VoidCallback onTap;

  const _RelationRailCard({
    required this.relation,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final s = relation.subject;
    return KomaPressScale(
      onTap: onTap,
      scaleDown: 0.95,
      child: SizedBox(
        width: 102,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                BlurUpNetworkImage(
                  url: s.images.card,
                  width: 102,
                  height: 140,
                  borderRadius: BorderRadius.circular(13),
                ),
                if (relation.relation.isNotEmpty)
                  Positioned(
                    top: 6,
                    left: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6.5,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: c.isDark
                            ? Colors.black.withValues(alpha: 0.68)
                            : Colors.white.withValues(alpha: 0.88),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Text(
                        relation.relation,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: c.isDark ? Colors.white : c.ink,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 7),
            Text(
              s.displayName,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                height: 1.28,
                color: c.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SubjectCommentItem extends StatelessWidget {
  final BgmComment comment;
  const _SubjectCommentItem({required this.comment});

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final user = comment.user;
    final name = user?.nickname ?? '匿名班友';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          onTap: user != null
              ? () => KomaNav.toUser(context, user.handle, initialUser: user)
              : null,
          child: KomaAvatar(
            url: user?.avatar ?? '',
            name: name,
            size: 34,
          ),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: GestureDetector(
                      onTap: user != null
                          ? () => KomaNav.toUser(
                                context,
                                user.handle,
                                initialUser: user,
                              )
                          : null,
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: c.ink,
                        ),
                      ),
                    ),
                  ),
                  if (comment.rate > 0) ...[
                    const SizedBox(width: 7),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: c.amberSoft,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.star_rounded, size: 11, color: c.amber),
                          const SizedBox(width: 2),
                          Text(
                            '${comment.rate}',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: c.amber,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const Spacer(),
                  Text(
                    formatRelativeTime(comment.createdAt),
                    style: TextStyle(
                      fontSize: 11,
                      color: c.inkMuted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              BBCodeText(
                comment.content,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontSize: 13.5,
                      height: 1.52,
                      color: c.ink,
                    ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SubjectTopicCard extends StatelessWidget {
  final BgmRakuenTopic topic;
  final VoidCallback onTap;

  const _SubjectTopicCard({
    required this.topic,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final creator = topic.creator;
    return KomaCard(
      radius: 16,
      padding: const EdgeInsets.all(13),
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          KomaAvatar(
            url: creator?.avatar ?? topic.avatar,
            name: creator?.nickname ?? topic.title,
            size: 36,
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  topic.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    height: 1.32,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    if (creator != null) ...[
                      Flexible(
                        child: Text(
                          creator.nickname,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: c.inkMuted),
                        ),
                      ),
                      const SizedBox(width: 7),
                    ],
                    Text(
                      formatRelativeTime(topic.updatedAt),
                      style: TextStyle(
                        fontSize: 11,
                        color: c.inkMuted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: c.surfaceSubtle,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: c.border, width: 0.7),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.chat_bubble_outline_rounded,
                  size: 12,
                  color: c.inkSecondary,
                ),
                const SizedBox(width: 4),
                Text(
                  '${topic.replyCount}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: c.inkSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CollectionEditResult {
  final int collectionType;
  final int rate;
  final String comment;
  final List<String> tags;
  final bool isPrivate;
  final bool autoFinishProgress;

  const _CollectionEditResult({
    required this.collectionType,
    required this.rate,
    required this.comment,
    required this.tags,
    required this.isPrivate,
    required this.autoFinishProgress,
  });
}

class _CollectionEditorSheet extends StatefulWidget {
  final BgmSubject subject;
  final bool isAuthenticated;
  final VoidCallback onSignIn;

  const _CollectionEditorSheet({
    required this.subject,
    required this.isAuthenticated,
    required this.onSignIn,
  });

  @override
  State<_CollectionEditorSheet> createState() => _CollectionEditorSheetState();
}

class _CollectionEditorSheetState extends State<_CollectionEditorSheet> {
  static const _ratingAdjectives = <int, String>{
    10: '超神作',
    9: '神作',
    8: '力荐',
    7: '推荐',
    6: '还行',
    5: '不过不失',
    4: '较差',
    3: '差',
    2: '很差',
    1: '不忍直视',
  };

  late int _collectionType;
  late int _rate;
  late List<String> _tags;
  late bool _isPrivate;
  bool _autoFinishProgress = true;

  late final TextEditingController _commentCtrl;
  final TextEditingController _tagInputCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    final interest = widget.subject.interest;
    _collectionType =
        (interest != null && interest.type > 0) ? interest.type : 3;
    _rate = interest?.rate ?? 0;
    _tags = List<String>.from(interest?.tags ?? const []);
    _isPrivate = interest?.isPrivate ?? false;
    _commentCtrl = TextEditingController(text: interest?.comment ?? '');
  }

  @override
  void dispose() {
    _commentCtrl.dispose();
    _tagInputCtrl.dispose();
    super.dispose();
  }

  void _addTagsFromInput() {
    final raw = _tagInputCtrl.text.trim();
    if (raw.isEmpty) return;
    final parts = raw.split(RegExp(r'[\s,，]+')).where((e) => e.isNotEmpty);
    setState(() {
      for (final p in parts) {
        if (!_tags.contains(p) && _tags.length < 10) {
          _tags.add(p);
        }
      }
      _tagInputCtrl.clear();
    });
  }

  void _toggleSuggestedTag(String tag) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_tags.contains(tag)) {
        _tags.remove(tag);
      } else if (_tags.length < 10) {
        _tags.add(tag);
      }
    });
  }

  void _updateRateFromScrub(double localDx, double totalWidth) {
    if (totalWidth <= 0) return;
    final stepped = ((localDx / totalWidth) * 10).ceil().clamp(1, 10);
    if (stepped != _rate) {
      HapticFeedback.selectionClick();
      setState(() => _rate = stepped);
    }
  }

  void _submit() {
    _addTagsFromInput();
    HapticFeedback.mediumImpact();
    Navigator.of(context).pop(
      _CollectionEditResult(
        collectionType: _collectionType,
        rate: _rate,
        comment: _commentCtrl.text.trim(),
        tags: _tags,
        isPrivate: _isPrivate,
        autoFinishProgress: _autoFinishProgress && _collectionType == 2,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final suggestedTags = widget.subject.tags
        .map((t) => t.name)
        .where((name) => name.isNotEmpty)
        .take(8)
        .toList();

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.88,
        ),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          border: Border(top: BorderSide(color: c.border, width: 0.8)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 6),
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: c.border,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Header
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '收藏与评分',
                                style: Theme.of(context)
                                    .textTheme
                                    .titleLarge
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                widget.subject.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: c.inkMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!widget.isAuthenticated)
                          KomaTagPill(
                            label: '登录同步',
                            color: c.accent,
                            onTap: widget.onSignIn,
                          ),
                      ],
                    ),

                    const SizedBox(height: 16),

                    // 1. 5 Collection Status Pills
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final ct in [
                          BgmCollectionType.wish,
                          BgmCollectionType.done,
                          BgmCollectionType.doing,
                          BgmCollectionType.onHold,
                          BgmCollectionType.dropped,
                        ])
                          _CollectionStatusChoice(
                            label: ct.labelFor(widget.subject.type),
                            selected: _collectionType == ct.code,
                            tone: switch (ct) {
                              BgmCollectionType.done => c.epBlue,
                              BgmCollectionType.doing => c.accent,
                              BgmCollectionType.wish => c.sakura,
                              BgmCollectionType.onHold => c.amber,
                              BgmCollectionType.dropped => c.inkSecondary,
                            },
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _collectionType = ct.code);
                            },
                          ),
                      ],
                    ),

                    const SizedBox(height: 18),

                    // 2. Tactile 1–10 Star Rating Selector with Bangumi adjectives
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: c.surfaceSubtle,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: c.border, width: 0.7),
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Text(
                                _rate > 0 ? '$_rate 分' : '轻点或滑动评分',
                                style: TextStyle(
                                  fontSize: _rate > 0 ? 18 : 13.5,
                                  fontWeight: FontWeight.w800,
                                  color: _rate > 0 ? c.amber : c.inkSecondary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              if (_rate > 0) ...[
                                const SizedBox(width: 8),
                                KomaTagPill(
                                  label: _ratingAdjectives[_rate] ?? '',
                                  color: c.amber,
                                  compact: true,
                                ),
                              ],
                              const Spacer(),
                              if (_rate > 0)
                                GestureDetector(
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    setState(() => _rate = 0);
                                  },
                                  child: Text(
                                    '清除',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: c.inkMuted,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          LayoutBuilder(
                            builder: (context, constraints) {
                              return GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onHorizontalDragUpdate: (d) =>
                                    _updateRateFromScrub(
                                  d.localPosition.dx,
                                  constraints.maxWidth,
                                ),
                                child: Row(
                                  children: List.generate(10, (idx) {
                                    final starVal = idx + 1;
                                    final active = starVal <= _rate;
                                    return Expanded(
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: () {
                                          HapticFeedback.selectionClick();
                                          setState(() {
                                            _rate =
                                                _rate == starVal ? 0 : starVal;
                                          });
                                        },
                                        child: SizedBox(
                                          height: 38,
                                          child: Column(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              AnimatedScale(
                                                scale: active ? 1.12 : 0.96,
                                                duration: const Duration(
                                                  milliseconds: 140,
                                                ),
                                                child: Icon(
                                                  active
                                                      ? Icons.star_rounded
                                                      : Icons
                                                          .star_outline_rounded,
                                                  size: 21,
                                                  color: active
                                                      ? c.amber
                                                      : c.inkMuted.withValues(
                                                          alpha: 0.45,
                                                        ),
                                                ),
                                              ),
                                              Text(
                                                '$starVal',
                                                style: TextStyle(
                                                  fontSize: 9.5,
                                                  fontWeight: active
                                                      ? FontWeight.w700
                                                      : FontWeight.w500,
                                                  color: active
                                                      ? c.amber
                                                      : c.inkMuted,
                                                  fontFeatures: const [
                                                    FontFeature
                                                        .tabularFigures(),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  }),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 16),

                    // 3. Custom Tag Chips
                    Text(
                      '个人标签',
                      style: Theme.of(context)
                          .textTheme
                          .labelLarge
                          ?.copyWith(color: c.inkSecondary),
                    ),
                    const SizedBox(height: 8),
                    if (_tags.isNotEmpty) ...[
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final tag in _tags)
                            InputChip(
                              label: Text(
                                tag,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: c.accentDeep,
                                ),
                              ),
                              deleteIconColor: c.accentDeep,
                              backgroundColor: c.accentSoft,
                              side: BorderSide(
                                color: c.accent.withValues(alpha: 0.28),
                                width: 0.7,
                              ),
                              visualDensity: VisualDensity.compact,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(999),
                              ),
                              onDeleted: () {
                                HapticFeedback.selectionClick();
                                setState(() => _tags.remove(tag));
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _tagInputCtrl,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _addTagsFromInput(),
                            style: TextStyle(fontSize: 13, color: c.ink),
                            decoration: const InputDecoration(
                              hintText: '输入标签（空格分隔）',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        KomaTagPill(
                          label: '添加',
                          color: c.accent,
                          onTap: _addTagsFromInput,
                        ),
                      ],
                    ),
                    if (suggestedTags.isNotEmpty) ...[
                      const SizedBox(height: 9),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final st in suggestedTags)
                            KomaTagPill(
                              label: _tags.contains(st) ? '✓ $st' : '+ $st',
                              compact: true,
                              color: _tags.contains(st) ? c.accent : null,
                              onTap: () => _toggleSuggestedTag(st),
                            ),
                        ],
                      ),
                    ],

                    const SizedBox(height: 16),

                    // 4. Short Review Input
                    Text(
                      '短评吐槽',
                      style: Theme.of(context)
                          .textTheme
                          .labelLarge
                          ?.copyWith(color: c.inkSecondary),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _commentCtrl,
                      maxLines: 3,
                      maxLength: 380,
                      style: TextStyle(fontSize: 13.5, height: 1.48, color: c.ink),
                      decoration: const InputDecoration(
                        hintText: '写下你的观感、槽点或一句安利...',
                      ),
                    ),

                    const SizedBox(height: 6),

                    // 5. Switches
                    _SwitchRow(
                      title: '仅自己可见',
                      subtitle: '私密收藏不会出现在时间线与公开主页',
                      value: _isPrivate,
                      onChanged: (v) => setState(() => _isPrivate = v),
                    ),
                    if (_collectionType == 2 && widget.subject.type != 1) ...[
                      const SizedBox(height: 6),
                      _SwitchRow(
                        title: '同步点亮全部章节',
                        subtitle: '标记为看过时自动将本篇章节全部标为看过',
                        value: _autoFinishProgress,
                        onChanged: (v) =>
                            setState(() => _autoFinishProgress = v),
                      ),
                    ],

                    const SizedBox(height: 18),

                    // 6. Save CTA
                    KomaPressScale(
                      onTap: _submit,
                      scaleDown: 0.97,
                      child: Container(
                        width: double.infinity,
                        height: 48,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [c.sakura, c.accentDeep],
                          ),
                          borderRadius: BorderRadius.circular(24),
                          boxShadow: [
                            BoxShadow(
                              color: c.accent.withValues(alpha: 0.30),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        alignment: Alignment.center,
                        child: const Text(
                          '保存收藏',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CollectionStatusChoice extends StatelessWidget {
  final String label;
  final bool selected;
  final Color tone;
  final VoidCallback onTap;

  const _CollectionStatusChoice({
    required this.label,
    required this.selected,
    required this.tone,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return KomaPressScale(
      onTap: onTap,
      scaleDown: 0.93,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8.5),
        decoration: BoxDecoration(
          color: selected ? tone : c.surfaceSubtle,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? Colors.transparent : c.border,
            width: 0.8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : c.inkSecondary,
          ),
        ),
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _SwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: c.ink,
                ),
              ),
              Text(
                subtitle,
                style: TextStyle(fontSize: 11, color: c.inkMuted),
              ),
            ],
          ),
        ),
        Switch.adaptive(
          value: value,
          activeTrackColor: c.accent,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

String _formatWithCommas(int n) {
  final s = n.toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    final rem = s.length - i;
    if (i > 0 && rem % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return buf.toString();
}

/// Compact friend collection card inside「好友也在看」rail.
class _FriendCollectMiniCard extends StatelessWidget {
  final BgmSubjectCollect collect;
  final int subjectType;

  const _FriendCollectMiniCard({
    required this.collect,
    required this.subjectType,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final user = collect.user;
    final interest = collect.interest;
    final statusLabel =
        BgmCollectionType.fromCode(interest.type).labelFor(subjectType);
    final comment = interest.comment.trim();

    return KomaPressScale(
      haptic: true,
      scaleDown: 0.96,
      onTap: () => KomaNav.toUser(context, user.handle, initialUser: user),
      child: Container(
        width: 196,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: c.border, width: 0.75),
        ),
        child: Row(
          children: [
            KomaAvatar(
              url: user.avatar,
              name: user.nickname,
              size: 38,
              showBorder: true,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          user.nickname,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.2,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                          ),
                        ),
                      ),
                      if (interest.rate > 0) ...[
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4.5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: c.amberSoft,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            '★${interest.rate}',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: c.amber,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: c.epBlueSoft,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          statusLabel,
                          style: TextStyle(
                            fontSize: 9.2,
                            fontWeight: FontWeight.w700,
                            color: c.epBlue,
                          ),
                        ),
                      ),
                      if (interest.updatedAt > 0) ...[
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            formatRelativeTime(interest.updatedAt),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 9.5,
                              color: c.inkMuted,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (comment.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      comment,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.2,
                        color: c.inkSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Collapsible, zero-dependency interactive historical score & rank curve powered
/// by public `netaba.re` snapshots.
class _ScoreHistoryTrendPanel extends StatefulWidget {
  final bool expanded;
  final bool loading;
  final NetabaSubjectHistory? history;
  final VoidCallback onToggle;

  const _ScoreHistoryTrendPanel({
    required this.expanded,
    required this.loading,
    required this.history,
    required this.onToggle,
  });

  @override
  State<_ScoreHistoryTrendPanel> createState() =>
      _ScoreHistoryTrendPanelState();
}

class _ScoreHistoryTrendPanelState extends State<_ScoreHistoryTrendPanel> {
  bool _rankMode = false;
  int? _scrubIdx;

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final hist = widget.history;
    final pts = hist?.points ?? const <NetabaHistoryPoint>[];
    final rankPts = pts.where((p) => p.rank > 0).toList();
    final activePts = _rankMode ? rankPts : pts;
    final delta = hist?.recentDelta(days: 30);

    return KomaCard(
      radius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onToggle,
            child: Row(
              children: [
                Icon(
                  Icons.show_chart_rounded,
                  size: 16,
                  color: c.accentDeep,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '历史评分与排名趋势',
                    style: TextStyle(
                      fontSize: 12.2,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                ),
                Text(
                  'netaba.re',
                  style: TextStyle(fontSize: 10, color: c.inkMuted),
                ),
                const SizedBox(width: 4),
                Icon(
                  widget.expanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: c.inkMuted,
                ),
              ],
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: !widget.expanded
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: widget.loading
                        ? const KomaShimmerBox(
                            width: double.infinity,
                            height: 118,
                            radius: 12,
                          )
                        : activePts.length < 2
                            ? Padding(
                                padding: const EdgeInsets.symmetric(vertical: 14),
                                child: Text(
                                  '该条目暂无足够的历史评分快照记录',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: c.inkMuted,
                                  ),
                                ),
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      _MiniMetricToggle(
                                        label: '评分',
                                        active: !_rankMode,
                                        onTap: () => setState(() {
                                          _rankMode = false;
                                          _scrubIdx = null;
                                        }),
                                      ),
                                      const SizedBox(width: 6),
                                      if (rankPts.length >= 2)
                                        _MiniMetricToggle(
                                          label: '排名',
                                          active: _rankMode,
                                          onTap: () => setState(() {
                                            _rankMode = true;
                                            _scrubIdx = null;
                                          }),
                                        ),
                                      const Spacer(),
                                      if (_scrubIdx != null &&
                                          _scrubIdx! < activePts.length)
                                        _buildScrubReadout(
                                          c,
                                          activePts[_scrubIdx!],
                                        )
                                      else if (delta != null)
                                        _buildDeltaPill(c, delta),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  LayoutBuilder(
                                    builder: (context, constraints) {
                                      void updateScrub(Offset localPos) {
                                        final w = constraints.maxWidth;
                                        if (w <= 0) return;
                                        final ratio = (localPos.dx / w)
                                            .clamp(0.0, 1.0);
                                        final idx = (ratio *
                                                (activePts.length - 1))
                                            .round()
                                            .clamp(0, activePts.length - 1);
                                        if (_scrubIdx != idx) {
                                          setState(() => _scrubIdx = idx);
                                        }
                                      }

                                      return GestureDetector(
                                        onHorizontalDragStart: (d) =>
                                            updateScrub(d.localPosition),
                                        onHorizontalDragUpdate: (d) =>
                                            updateScrub(d.localPosition),
                                        onTapDown: (d) =>
                                            updateScrub(d.localPosition),
                                        onHorizontalDragEnd: (_) =>
                                            setState(() => _scrubIdx = null),
                                        child: SizedBox(
                                          height: 112,
                                          child: CustomPaint(
                                            painter: _ScoreTrendPainter(
                                              points: activePts,
                                              rankMode: _rankMode,
                                              accent: _rankMode
                                                  ? c.epBlue
                                                  : c.accent,
                                              gridColor: c.border,
                                              labelColor: c.inkMuted,
                                              scrubIndex: _scrubIdx,
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        _shortDate(activePts.first.recordedAt),
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          color: c.inkMuted,
                                        ),
                                      ),
                                      Text(
                                        '按住曲线左右滑动查看任意日期',
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          color: c.inkMuted,
                                        ),
                                      ),
                                      Text(
                                        _shortDate(activePts.last.recordedAt),
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          color: c.inkMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                  ),
          ),
        ],
      ),
    );
  }

  String _shortDate(DateTime dt) =>
      '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  Widget _buildScrubReadout(KomaColors c, NetabaHistoryPoint pt) {
    final text = _rankMode
        ? '${_shortDate(pt.recordedAt)} · #${pt.rank}'
        : '${_shortDate(pt.recordedAt)} · ${pt.score.toStringAsFixed(2)}分';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: c.accentSoft,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: c.accentDeep,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  Widget _buildDeltaPill(
    KomaColors c,
    ({double scoreDelta, int rankDelta, int spanDays}) delta,
  ) {
    final up = _rankMode ? delta.rankDelta >= 0 : delta.scoreDelta >= 0;
    final tone = up ? c.mint : c.danger;
    final sign = up ? '+' : '';
    final label = _rankMode
        ? '近${delta.spanDays}天 ${delta.rankDelta >= 0 ? '↑${delta.rankDelta}' : '↓${delta.rankDelta.abs()}'}'
        : '近${delta.spanDays}天 $sign${delta.scoreDelta.toStringAsFixed(2)}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: c.isDark ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: tone,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _MiniMetricToggle extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _MiniMetricToggle({
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
        decoration: BoxDecoration(
          color: active ? c.accent : c.surfaceSubtle,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10.2,
            fontWeight: FontWeight.w700,
            color: active ? Colors.white : c.inkSecondary,
          ),
        ),
      ),
    );
  }
}

class _ScoreTrendPainter extends CustomPainter {
  final List<NetabaHistoryPoint> points;
  final bool rankMode;
  final Color accent;
  final Color gridColor;
  final Color labelColor;
  final int? scrubIndex;

  const _ScoreTrendPainter({
    required this.points,
    required this.rankMode,
    required this.accent,
    required this.gridColor,
    required this.labelColor,
    this.scrubIndex,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final vals = points
        .map((p) => rankMode ? p.rank.toDouble() : p.score)
        .toList();
    var minV = vals.reduce(math.min);
    var maxV = vals.reduce(math.max);
    if ((maxV - minV).abs() < 0.05) {
      minV -= 0.2;
      maxV += 0.2;
    } else {
      final pad = (maxV - minV) * 0.12;
      minV -= pad;
      maxV += pad;
    }

    const topPad = 8.0;
    const botPad = 8.0;
    final h = size.height - topPad - botPad;

    Offset pointAt(int i) {
      final x = (i / (points.length - 1)) * size.width;
      final norm = (vals[i] - minV) / (maxV - minV);
      // For rank mode, smaller rank number (#1) sits HIGHER on the chart!
      final yNorm = rankMode ? norm : (1.0 - norm);
      return Offset(x, topPad + yNorm * h);
    }

    // Subtle horizontal grid lines
    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.65)
      ..strokeWidth = 0.7;
    for (final frac in [0.0, 0.5, 1.0]) {
      final y = topPad + frac * h;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final offsets = [for (var i = 0; i < points.length; i++) pointAt(i)];
    final linePath = Path()..moveTo(offsets.first.dx, offsets.first.dy);
    for (var i = 0; i < offsets.length - 1; i++) {
      final p0 = offsets[i];
      final p1 = offsets[i + 1];
      final midX = (p0.dx + p1.dx) / 2;
      linePath.cubicTo(midX, p0.dy, midX, p1.dy, p1.dx, p1.dy);
    }

    final fillPath = Path.from(linePath)
      ..lineTo(offsets.last.dx, size.height)
      ..lineTo(offsets.first.dx, size.height)
      ..close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          accent.withValues(alpha: 0.24),
          accent.withValues(alpha: 0.01),
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(fillPath, fillPaint);

    final strokePaint = Paint()
      ..color = accent
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(linePath, strokePaint);

    // Highlight active scrub point or latest point
    final focusIdx =
        (scrubIndex != null && scrubIndex! < offsets.length)
            ? scrubIndex!
            : offsets.length - 1;
    final pt = offsets[focusIdx];
    if (scrubIndex != null) {
      canvas.drawLine(
        Offset(pt.dx, topPad),
        Offset(pt.dx, size.height - botPad),
        Paint()
          ..color = accent.withValues(alpha: 0.4)
          ..strokeWidth = 1.0,
      );
    }
    canvas.drawCircle(pt, 5.2, Paint()..color = accent.withValues(alpha: 0.22));
    canvas.drawCircle(pt, 3.0, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(covariant _ScoreTrendPainter oldDelegate) {
    return oldDelegate.points != points ||
        oldDelegate.rankMode != rankMode ||
        oldDelegate.scrubIndex != scrubIndex ||
        oldDelegate.accent != accent;
  }
}
