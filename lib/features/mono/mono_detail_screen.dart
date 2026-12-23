import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/bangumi_api.dart';
import '../../core/auth/auth_provider.dart';
import '../../core/models/bangumi_models.dart';
import '../../core/navigation/koma_navigator.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/widgets/koma_ui.dart';

/// Refined native Bangumi Character detail page (`角色主页`).
class CharacterDetailScreen extends ConsumerStatefulWidget {
  final int characterId;
  final BgmCharacter? initial;

  const CharacterDetailScreen({
    super.key,
    required this.characterId,
    this.initial,
  });

  @override
  ConsumerState<CharacterDetailScreen> createState() =>
      _CharacterDetailScreenState();
}

class _CharacterDetailScreenState extends ConsumerState<CharacterDetailScreen> {
  BgmCharacterDetail? _detail;
  List<BgmCharacterSubjectCast> _casts = const [];
  List<BgmComment> _comments = const [];
  bool _loading = true;
  String? _error;
  bool _togglingCollect = false;
  bool _expandInfo = false;
  bool _expandSummary = false;

  @override
  void initState() {
    super.initState();
    if (widget.initial != null) {
      final i = widget.initial!;
      _detail = BgmCharacterDetail(
        id: i.id,
        name: i.name,
        nameCn: i.nameCn,
        avatar: i.avatar,
        avatarLarge: i.avatar,
      );
    }
    _load();
  }

  Future<void> _load() async {
    final api = ref.read(bangumiApiProvider);
    setState(() {
      _loading = true;
      _error = null;
    });
    BgmCharacterDetail? detail = _detail;
    List<BgmCharacterSubjectCast>? casts;
    List<BgmComment>? comments;
    Object? detailErr;

    await Future.wait<void>([
      api.getCharacterDetail(widget.characterId).then((v) {
        detail = v;
      }).catchError((Object e) {
        detailErr = e;
      }),
      api.getCharacterCasts(widget.characterId, limit: 24).then((v) {
        casts = v;
      }).catchError((_) {}),
      api.getCharacterComments(widget.characterId).then((v) {
        comments = v;
      }).catchError((_) {}),
    ]);
    if (!mounted) return;
    setState(() {
      if (detail != null) _detail = detail;
      if (casts != null) _casts = casts!;
      if (comments != null) _comments = comments!;
      _error = (detail == null && detailErr != null) ? '角色档案加载失败，请下拉或点击重试' : null;
      _loading = false;
    });
  }

  Future<void> _toggleCollect() async {
    final auth = ref.read(authProvider);
    if (!auth.isAuthenticated) {
      KomaNav.toAuth(context);
      return;
    }
    final detail = _detail;
    if (detail == null || _togglingCollect) return;
    HapticFeedback.mediumImpact();
    final nextCollect = !detail.isCollected;
    setState(() => _togglingCollect = true);
    try {
      await ref.read(bangumiApiProvider).toggleCollectCharacter(
            widget.characterId,
            collect: nextCollect,
          );
      if (!mounted) return;
      setState(() {
        _detail = detail.copyWith(
          collectedAt: nextCollect
              ? DateTime.now().millisecondsSinceEpoch ~/ 1000
              : 0,
          collectsCount: (detail.collectsCount + (nextCollect ? 1 : -1))
              .clamp(0, 9999999),
        );
        _togglingCollect = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(nextCollect ? '已收藏角色' : '已取消收藏'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _togglingCollect = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('操作失败：$e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final d = _detail;
    final title = d?.displayName.isNotEmpty == true
        ? d!.displayName
        : '角色 #${widget.characterId}';
    final subtitle = d?.subtitleName ?? '';
    final portraitUrl =
        (d?.avatarLarge.isNotEmpty == true ? d!.avatarLarge : d?.avatar) ?? '';

    // Gather unique CVs across all cast entries
    final cvById = <int, BgmPerson>{};
    for (final cast in _casts) {
      for (final p in cast.casts) {
        if (p.id > 0) cvById.putIfAbsent(p.id, () => p);
      }
    }
    final uniqueCvs = cvById.values.toList();

    return Scaffold(
      backgroundColor: c.bg,
      body: KomaAmbientCanvas(
        child: RefreshIndicator(
          color: c.accent,
          onRefresh: _load,
          child: CustomScrollView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              SliverAppBar(
                pinned: true,
                elevation: 0,
                scrolledUnderElevation: 0,
                backgroundColor: c.bg.withValues(alpha: 0.92),
                leading: Center(
                  child: KomaIconPill(
                    icon: Icons.arrow_back_ios_new_rounded,
                    tooltip: '返回',
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                ),
                title: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                actions: [
                  if (d != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 14),
                      child: Center(
                        child: _CollectMonoButton(
                          collected: d.isCollected,
                          busy: _togglingCollect,
                          count: d.collectsCount,
                          onTap: _toggleCollect,
                        ),
                      ),
                    ),
                ],
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 36),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    // Hero Portrait + Identity Card
                    KomaCard(
                      padding: const EdgeInsets.all(14),
                      radius: 20,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 96,
                            height: 128,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: c.border, width: 0.7),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: portraitUrl.isNotEmpty
                                ? BlurUpNetworkImage(
                                    url: portraitUrl,
                                    width: 96,
                                    height: 128,
                                    fit: BoxFit.cover,
                                  )
                                : ColoredBox(
                                    color: c.surfaceSubtle,
                                    child: Icon(
                                      Icons.face_retouching_natural_rounded,
                                      size: 36,
                                      color: c.inkMuted,
                                    ),
                                  ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 5,
                                  children: [
                                    KomaTagPill(
                                      label: d?.roleLabel ?? '角色',
                                      color: c.accentDeep,
                                      compact: true,
                                    ),
                                    if ((d?.collectsCount ?? 0) > 0)
                                      KomaTagPill(
                                        label:
                                            '${formatCount(d!.collectsCount)} 收藏',
                                        color: c.epBlue,
                                        compact: true,
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  title,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w800,
                                        height: 1.2,
                                      ),
                                ),
                                if (subtitle.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    subtitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: c.inkMuted,
                                      height: 1.3,
                                    ),
                                  ),
                                ],
                                if ((d?.info ?? '').trim().isNotEmpty) ...[
                                  const SizedBox(height: 7),
                                  Text(
                                    d!.info.trim(),
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: c.inkSecondary,
                                      height: 1.4,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    if (_loading && (d?.summary.isEmpty ?? true)) ...[
                      const SizedBox(height: 14),
                      const KomaShimmerBox(
                        width: double.infinity,
                        height: 88,
                        radius: 16,
                      ),
                    ] else if (_error != null) ...[
                      const SizedBox(height: 14),
                      KomaCard(
                        padding: const EdgeInsets.all(14),
                        radius: 16,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                _error!,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: c.inkSecondary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            KomaTagPill(
                              label: '重试',
                              color: c.accent,
                              filled: true,
                              compact: true,
                              onTap: _load,
                            ),
                          ],
                        ),
                      ),
                    ],

                    // Voice Actors (CV) strip
                    if (uniqueCvs.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _MonoSectionTitle(
                        title: '配音演员 (CV)',
                        trailing: '${uniqueCvs.length} 位',
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 58,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          itemCount: uniqueCvs.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 8),
                          itemBuilder: (context, idx) {
                            final cv = uniqueCvs[idx];
                            return KomaPressScale(
                              haptic: true,
                              onTap: () => KomaNav.toPerson(
                                context,
                                cv.id,
                                initial: cv,
                              ),
                              child: KomaCard(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                radius: 14,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    KomaAvatar(
                                      url: cv.avatar,
                                      name: cv.displayName,
                                      size: 36,
                                      showBorder: true,
                                    ),
                                    const SizedBox(width: 9),
                                    Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          cv.displayName,
                                          style: TextStyle(
                                            fontSize: 12.6,
                                            fontWeight: FontWeight.w700,
                                            color: c.ink,
                                          ),
                                        ),
                                        Text(
                                          'CV · 点击查看档案',
                                          style: TextStyle(
                                            fontSize: 10.2,
                                            color: c.inkMuted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],

                    // Summary
                    if ((d?.summary ?? '').trim().isNotEmpty) ...[
                      const SizedBox(height: 16),
                      const _MonoSectionTitle(title: '角色简介'),
                      const SizedBox(height: 8),
                      KomaCard(
                        padding: const EdgeInsets.all(14),
                        radius: 16,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              d!.summary.trim(),
                              maxLines: _expandSummary ? null : 6,
                              overflow: _expandSummary
                                  ? TextOverflow.visible
                                  : TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.2,
                                color: c.inkSecondary,
                                height: 1.62,
                              ),
                            ),
                            if (d.summary.trim().length > 150) ...[
                              const SizedBox(height: 6),
                              GestureDetector(
                                onTap: () => setState(
                                  () => _expandSummary = !_expandSummary,
                                ),
                                child: Text(
                                  _expandSummary ? '收起简介' : '展开全文',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: c.accentDeep,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],

                    // Infobox specs
                    if ((d?.infobox ?? const []).isNotEmpty) ...[
                      const SizedBox(height: 16),
                      const _MonoSectionTitle(title: '详细档案'),
                      const SizedBox(height: 8),
                      _MonoInfoboxCard(
                        entries: d!.infobox,
                        expanded: _expandInfo,
                        onToggle: () =>
                            setState(() => _expandInfo = !_expandInfo),
                      ),
                    ],

                    // Appears in Subjects
                    if (_casts.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _MonoSectionTitle(
                        title: '出演作品',
                        trailing: '${_casts.length} 部',
                      ),
                      const SizedBox(height: 8),
                      ..._casts.map(
                            (cast) => Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _MonoSubjectRow(
                                subject: cast.subject,
                                badgeLabel: cast.roleTypeLabel,
                                subtitle: cast.casts.isNotEmpty
                                    ? 'CV: ${cast.casts.map((e) => e.displayName).take(2).join(' / ')}'
                                    : cast.subject.subtitleName,
                              ),
                            ),
                          ),
                    ],

                    // Character Comments
                    if (_comments.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _MonoSectionTitle(
                        title: '角色吐槽',
                        trailing: '${_comments.length} 条',
                      ),
                      const SizedBox(height: 8),
                      ..._comments.map(
                            (cm) => Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _MonoCommentCard(comment: cm),
                            ),
                          ),
                    ],
                  ]),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Refined native Bangumi Person (声优 / 监督 / 制作公司) detail page (`人物主页`).
class PersonDetailScreen extends ConsumerStatefulWidget {
  final int personId;
  final BgmPerson? initial;

  const PersonDetailScreen({
    super.key,
    required this.personId,
    this.initial,
  });

  @override
  ConsumerState<PersonDetailScreen> createState() => _PersonDetailScreenState();
}

class _PersonDetailScreenState extends ConsumerState<PersonDetailScreen> {
  BgmPersonDetail? _detail;
  List<BgmPersonWork> _works = const [];
  List<BgmPersonCharacter> _voicedChars = const [];
  List<BgmComment> _comments = const [];
  bool _loading = true;
  String? _error;
  bool _togglingCollect = false;
  bool _expandInfo = false;
  bool _expandSummary = false;

  @override
  void initState() {
    super.initState();
    if (widget.initial != null) {
      final i = widget.initial!;
      _detail = BgmPersonDetail(
        id: i.id,
        name: i.name,
        nameCn: i.nameCn,
        avatar: i.avatar,
        avatarLarge: i.avatar,
      );
    }
    _load();
  }

  Future<void> _load() async {
    final api = ref.read(bangumiApiProvider);
    setState(() {
      _loading = true;
      _error = null;
    });
    BgmPersonDetail? detail = _detail;
    List<BgmPersonWork>? works;
    List<BgmPersonCharacter>? voicedChars;
    List<BgmComment>? comments;
    Object? detailErr;

    await Future.wait<void>([
      api.getPersonDetail(widget.personId).then((v) {
        detail = v;
      }).catchError((Object e) {
        detailErr = e;
      }),
      api.getPersonWorks(widget.personId, limit: 24).then((v) {
        works = v;
      }).catchError((_) {}),
      api.getPersonCharacters(widget.personId, limit: 24).then((v) {
        voicedChars = v;
      }).catchError((_) {}),
      api.getPersonComments(widget.personId).then((v) {
        comments = v;
      }).catchError((_) {}),
    ]);
    if (!mounted) return;
    setState(() {
      if (detail != null) _detail = detail;
      if (works != null) _works = works!;
      if (voicedChars != null) _voicedChars = voicedChars!;
      if (comments != null) _comments = comments!;
      _error = (detail == null && detailErr != null) ? '人物档案加载失败，请下拉或点击重试' : null;
      _loading = false;
    });
  }

  Future<void> _toggleCollect() async {
    final auth = ref.read(authProvider);
    if (!auth.isAuthenticated) {
      KomaNav.toAuth(context);
      return;
    }
    final detail = _detail;
    if (detail == null || _togglingCollect) return;
    HapticFeedback.mediumImpact();
    final nextCollect = !detail.isCollected;
    setState(() => _togglingCollect = true);
    try {
      await ref.read(bangumiApiProvider).toggleCollectPerson(
            widget.personId,
            collect: nextCollect,
          );
      if (!mounted) return;
      setState(() {
        _detail = detail.copyWith(
          collectedAt: nextCollect
              ? DateTime.now().millisecondsSinceEpoch ~/ 1000
              : 0,
          collectsCount: (detail.collectsCount + (nextCollect ? 1 : -1))
              .clamp(0, 9999999),
        );
        _togglingCollect = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(nextCollect ? '已收藏人物' : '已取消收藏'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _togglingCollect = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('操作失败：$e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final d = _detail;
    final title = d?.displayName.isNotEmpty == true
        ? d!.displayName
        : '人物 #${widget.personId}';
    final subtitle = d?.subtitleName ?? '';
    final portraitUrl =
        (d?.avatarLarge.isNotEmpty == true ? d!.avatarLarge : d?.avatar) ?? '';

    return Scaffold(
      backgroundColor: c.bg,
      body: KomaAmbientCanvas(
        child: RefreshIndicator(
          color: c.accent,
          onRefresh: _load,
          child: CustomScrollView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              SliverAppBar(
                pinned: true,
                elevation: 0,
                scrolledUnderElevation: 0,
                backgroundColor: c.bg.withValues(alpha: 0.92),
                leading: Center(
                  child: KomaIconPill(
                    icon: Icons.arrow_back_ios_new_rounded,
                    tooltip: '返回',
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                ),
                title: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                actions: [
                  if (d != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 14),
                      child: Center(
                        child: _CollectMonoButton(
                          collected: d.isCollected,
                          busy: _togglingCollect,
                          count: d.collectsCount,
                          onTap: _toggleCollect,
                        ),
                      ),
                    ),
                ],
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 36),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    KomaCard(
                      padding: const EdgeInsets.all(14),
                      radius: 20,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 92,
                            height: 118,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: c.border, width: 0.7),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: portraitUrl.isNotEmpty
                                ? BlurUpNetworkImage(
                                    url: portraitUrl,
                                    width: 92,
                                    height: 118,
                                    fit: BoxFit.cover,
                                  )
                                : ColoredBox(
                                    color: c.surfaceSubtle,
                                    child: Icon(
                                      Icons.person_rounded,
                                      size: 36,
                                      color: c.inkMuted,
                                    ),
                                  ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 5,
                                  runSpacing: 5,
                                  children: [
                                    if ((d?.career ?? const []).isEmpty)
                                      KomaTagPill(
                                        label: d?.type == 2 ? '公司 / 社团' : '现实人物',
                                        color: c.epBlue,
                                        compact: true,
                                      )
                                    else
                                      ...d!.career.take(3).map(
                                            (cr) => KomaTagPill(
                                              label: BgmPersonDetail.careerLabel(
                                                cr,
                                              ),
                                              color: c.epBlue,
                                              compact: true,
                                            ),
                                          ),
                                    if ((d?.collectsCount ?? 0) > 0)
                                      KomaTagPill(
                                        label:
                                            '${formatCount(d!.collectsCount)} 收藏',
                                        color: c.accentDeep,
                                        compact: true,
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  title,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w800,
                                        height: 1.2,
                                      ),
                                ),
                                if (subtitle.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    subtitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: c.inkMuted,
                                    ),
                                  ),
                                ],
                                if ((d?.info ?? '').trim().isNotEmpty) ...[
                                  const SizedBox(height: 7),
                                  Text(
                                    d!.info.trim(),
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: c.inkSecondary,
                                      height: 1.4,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    if (_loading && (d?.summary.isEmpty ?? true)) ...[
                      const SizedBox(height: 14),
                      const KomaShimmerBox(
                        width: double.infinity,
                        height: 88,
                        radius: 16,
                      ),
                    ] else if (_error != null) ...[
                      const SizedBox(height: 14),
                      KomaCard(
                        padding: const EdgeInsets.all(14),
                        radius: 16,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                _error!,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: c.inkSecondary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            KomaTagPill(
                              label: '重试',
                              color: c.accent,
                              filled: true,
                              compact: true,
                              onTap: _load,
                            ),
                          ],
                        ),
                      ),
                    ],

                    // Voiced Characters Horizontal Strip (for Seiyu / Actors)
                    if (_voicedChars.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _MonoSectionTitle(
                        title: '配音角色',
                        trailing: '${_voicedChars.length} 位',
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 122,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          itemCount: _voicedChars.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 9),
                          itemBuilder: (context, idx) {
                            final vc = _voicedChars[idx];
                            final ch = vc.character;
                            final firstWork = vc.subjects.isNotEmpty
                                ? vc.subjects.first.displayName
                                : '';
                            return KomaPressScale(
                              haptic: true,
                              onTap: () => KomaNav.toCharacter(
                                context,
                                ch.id,
                                initial: ch,
                              ),
                              child: SizedBox(
                                width: 84,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      width: 84,
                                      height: 84,
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: c.border,
                                          width: 0.7,
                                        ),
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: ch.avatar.isNotEmpty
                                          ? BlurUpNetworkImage(
                                              url: ch.avatar,
                                              width: 84,
                                              height: 84,
                                              fit: BoxFit.cover,
                                            )
                                          : ColoredBox(
                                              color: c.surfaceSubtle,
                                              child: Icon(
                                                Icons.person_outline_rounded,
                                                color: c.inkMuted,
                                              ),
                                            ),
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      ch.displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.4,
                                        fontWeight: FontWeight.w700,
                                        color: c.ink,
                                      ),
                                    ),
                                    if (firstWork.isNotEmpty)
                                      Text(
                                        firstWork,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 9.8,
                                          color: c.inkMuted,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],

                    // Summary
                    if ((d?.summary ?? '').trim().isNotEmpty) ...[
                      const SizedBox(height: 16),
                      const _MonoSectionTitle(title: '人物简介'),
                      const SizedBox(height: 8),
                      KomaCard(
                        padding: const EdgeInsets.all(14),
                        radius: 16,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              d!.summary.trim(),
                              maxLines: _expandSummary ? null : 6,
                              overflow: _expandSummary
                                  ? TextOverflow.visible
                                  : TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.2,
                                color: c.inkSecondary,
                                height: 1.62,
                              ),
                            ),
                            if (d.summary.trim().length > 150) ...[
                              const SizedBox(height: 6),
                              GestureDetector(
                                onTap: () => setState(
                                  () => _expandSummary = !_expandSummary,
                                ),
                                child: Text(
                                  _expandSummary ? '收起简介' : '展开全文',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: c.accentDeep,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],

                    // Infobox
                    if ((d?.infobox ?? const []).isNotEmpty) ...[
                      const SizedBox(height: 16),
                      const _MonoSectionTitle(title: '详细档案'),
                      const SizedBox(height: 8),
                      _MonoInfoboxCard(
                        entries: d!.infobox,
                        expanded: _expandInfo,
                        onToggle: () =>
                            setState(() => _expandInfo = !_expandInfo),
                      ),
                    ],

                    // Representative Works
                    if (_works.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _MonoSectionTitle(
                        title: '参与作品',
                        trailing: '${_works.length} 部',
                      ),
                      const SizedBox(height: 8),
                      ..._works.map(
                            (w) => Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _MonoSubjectRow(
                                subject: w.subject,
                                badgeLabel: w.positions.isNotEmpty
                                    ? w.positions.first
                                    : w.subject.subjectType.label,
                                subtitle: w.positions.length > 1
                                    ? w.positions.take(3).join(' · ')
                                    : w.subject.airdate,
                              ),
                            ),
                          ),
                    ],

                    // Comments
                    if (_comments.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _MonoSectionTitle(
                        title: '大家在聊',
                        trailing: '${_comments.length} 条',
                      ),
                      const SizedBox(height: 8),
                      ..._comments.map(
                            (cm) => Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _MonoCommentCard(comment: cm),
                            ),
                          ),
                    ],
                  ]),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CollectMonoButton extends StatelessWidget {
  final bool collected;
  final bool busy;
  final int count;
  final VoidCallback onTap;

  const _CollectMonoButton({
    required this.collected,
    required this.busy,
    required this.count,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return KomaPressScale(
      haptic: true,
      scaleDown: 0.94,
      onTap: busy ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
          color: collected ? c.accent : c.surfaceSubtle,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: collected ? c.accent : c.border,
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              collected
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              size: 14,
              color: collected ? Colors.white : c.accentDeep,
            ),
            const SizedBox(width: 4),
            Text(
              busy ? '...' : (collected ? '已收藏' : '收藏'),
              style: TextStyle(
                fontSize: 11.6,
                fontWeight: FontWeight.w700,
                color: collected ? Colors.white : c.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MonoSectionTitle extends StatelessWidget {
  final String title;
  final String? trailing;

  const _MonoSectionTitle({required this.title, this.trailing});

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Row(
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: c.ink,
          ),
        ),
        if (trailing != null) ...[
          const Spacer(),
          Text(
            trailing!,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: c.inkMuted,
            ),
          ),
        ],
      ],
    );
  }
}

class _MonoInfoboxCard extends StatelessWidget {
  final List<BgmInfoEntry> entries;
  final bool expanded;
  final VoidCallback onToggle;

  const _MonoInfoboxCard({
    required this.entries,
    required this.expanded,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final visible = expanded ? entries : entries.take(6).toList();
    return KomaCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      radius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < visible.length; i++) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Divider(height: 0.6, thickness: 0.6, color: c.border),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 78,
                  child: Text(
                    visible[i].key,
                    style: TextStyle(
                      fontSize: 11.8,
                      fontWeight: FontWeight.w600,
                      color: c.inkMuted,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SelectableText(
                    visible[i].value,
                    style: TextStyle(
                      fontSize: 12.2,
                      color: c.ink,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (entries.length > 6) ...[
            const SizedBox(height: 8),
            GestureDetector(
              onTap: onToggle,
              child: Text(
                expanded ? '收起档案' : '展开全部 ${entries.length} 项资料',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11.8,
                  fontWeight: FontWeight.w700,
                  color: c.accentDeep,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MonoSubjectRow extends StatelessWidget {
  final BgmSubject subject;
  final String badgeLabel;
  final String subtitle;

  const _MonoSubjectRow({
    required this.subject,
    required this.badgeLabel,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return KomaCard(
      onTap: () => KomaNav.toSubject(context, subject),
      padding: const EdgeInsets.all(10),
      radius: 15,
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: BlurUpNetworkImage(
              url: subject.images.thumb,
              width: 44,
              height: 60,
              fit: BoxFit.cover,
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  subject.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.2, color: c.inkMuted),
                  ),
                ],
                const SizedBox(height: 5),
                Row(
                  children: [
                    KomaTagPill(
                      label: badgeLabel,
                      color: c.epBlue,
                      compact: true,
                    ),
                    if (subject.rating.score > 0) ...[
                      const SizedBox(width: 6),
                      KomaScoreBadge(
                        score: subject.rating.score,
                        rank: subject.rating.rank,
                        compact: true,
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, size: 18, color: c.inkMuted),
        ],
      ),
    );
  }
}

class _MonoCommentCard extends StatelessWidget {
  final BgmComment comment;
  const _MonoCommentCard({required this.comment});

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final user = comment.user;
    return KomaCard(
      padding: const EdgeInsets.all(12),
      radius: 14,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: user != null
                ? () => KomaNav.toUser(context, user.handle, initialUser: user)
                : null,
            child: KomaAvatar(
              url: user?.avatar ?? '',
              name: user?.nickname ?? '班友',
              size: 32,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        user?.nickname ?? '班友',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.2,
                          fontWeight: FontWeight.w700,
                          color: c.ink,
                        ),
                      ),
                    ),
                    Text(
                      formatRelativeTime(comment.createdAt),
                      style: TextStyle(fontSize: 10.5, color: c.inkMuted),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                BBCodeText(
                  comment.content,
                  style: TextStyle(
                    fontSize: 12.6,
                    color: c.inkSecondary,
                    height: 1.45,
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
