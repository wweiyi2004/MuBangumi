import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/api/bangumi_api.dart';
import '../../core/models/bangumi_models.dart';
import '../../core/navigation/koma_navigator.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/widgets/bangumi_smiles.dart';
import '../../core/widgets/koma_brand.dart';
import '../../core/widgets/koma_ui.dart';
import '../../core/widgets/turnstile_page.dart';

/// Koma's flagship Bangumi "点格子" (Episode Progress) interactive grid.
/// Every episode tile is crafted as a jewel-like tactile rounded square with
/// instant spring physics, haptic feedback, next-up sakura halo highlighting,
/// and long-press access to live episode details & community comments.
class EpisodeGridWidget extends StatelessWidget {
  final List<BgmEpisode> episodes;
  final int subjectId;
  final String subjectTitle;
  final bool compact;
  final bool singleRowPreview;
  final int? maxVisibleMain;
  final bool expanded;
  final bool isAuthenticated;
  final VoidCallback? onToggleExpand;
  final Future<void> Function(BgmEpisode ep) onToggleEpisode;
  final Future<void> Function(BgmEpisode ep, BgmEpisodeStatus status)?
      onSetStatus;
  final Future<void> Function(BgmEpisode ep)? onBatchWatchUpTo;
  final BangumiApiClient? api;
  final void Function(BgmEpisode ep)? onEpisodeLongPress;

  const EpisodeGridWidget({
    super.key,
    required this.episodes,
    required this.subjectId,
    this.subjectTitle = '',
    this.compact = false,
    this.singleRowPreview = false,
    this.maxVisibleMain,
    this.expanded = false,
    this.isAuthenticated = false,
    this.onToggleExpand,
    required this.onToggleEpisode,
    this.onSetStatus,
    this.onBatchWatchUpTo,
    this.api,
    this.onEpisodeLongPress,
  });

  @override
  Widget build(BuildContext context) {
    if (episodes.isEmpty) return const SizedBox.shrink();

    final c = KomaColors.of(context);
    final mainEps = episodes.where((e) => e.type == 0).toList();
    final extraEps = episodes.where((e) => e.type != 0).toList();

    // Identify the next unwatched aired main episode for the sakura halo cue.
    int nextMainIdx = -1;
    for (var i = 0; i < mainEps.length; i++) {
      if (mainEps[i].status == BgmEpisodeStatus.none && mainEps[i].isAired) {
        nextMainIdx = i;
        break;
      }
    }
    final nextEpisodeId = nextMainIdx >= 0 ? mainEps[nextMainIdx].id : null;

    void handleLongPress(BgmEpisode ep) {
      if (onEpisodeLongPress != null) {
        onEpisodeLongPress!(ep);
        return;
      }
      if (api == null) return;
      showEpisodeDetailSheet(
        context,
        episode: ep,
        api: api!,
        subjectTitle: subjectTitle,
        isAuthenticated: isAuthenticated,
        onSetStatus: onSetStatus != null
            ? (status) => onSetStatus!(ep, status)
            : (status) async {
                if (status == BgmEpisodeStatus.done &&
                    ep.status != BgmEpisodeStatus.done) {
                  await onToggleEpisode(ep);
                } else if (status == BgmEpisodeStatus.none &&
                    ep.status == BgmEpisodeStatus.done) {
                  await onToggleEpisode(ep);
                }
              },
        onBatchWatchUpTo:
            onBatchWatchUpTo != null ? () => onBatchWatchUpTo!(ep) : null,
      );
    }

    // Compact single-row preview mode for airy home-screen scanning.
    if (singleRowPreview && !expanded) {
      final previewEps = _buildSmartWindow(
        mainEps,
        nextMainIdx: nextMainIdx,
        limit: maxVisibleMain ?? 16,
      );
      final hiddenLeading = previewEps.startOffset;
      final hiddenTotal = mainEps.length - previewEps.items.length;

      return SizedBox(
        height: compact ? 36 : 42,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(vertical: 3),
          physics: const BouncingScrollPhysics(),
          children: [
            if (hiddenLeading > 0 && onToggleExpand != null)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: _GridActionChip(
                  label: '1–$hiddenLeading',
                  compact: compact,
                  onTap: onToggleExpand!,
                ),
              ),
            for (final ep in previewEps.items)
              Padding(
                padding: EdgeInsets.only(right: compact ? 5.5 : 6.5),
                child: _EpisodeTile(
                  key: ValueKey('ep_${subjectId}_${ep.id}'),
                  episode: ep,
                  isNext: ep.id == nextEpisodeId,
                  compact: compact,
                  onTap: () => onToggleEpisode(ep),
                  onLongPress: () => handleLongPress(ep),
                ),
              ),
            if ((hiddenTotal > 0 || extraEps.isNotEmpty) &&
                onToggleExpand != null)
              _GridActionChip(
                label: extraEps.isNotEmpty && hiddenTotal <= 0
                    ? '+SP'
                    : '全部 ${mainEps.length}',
                compact: compact,
                highlighted: true,
                onTap: onToggleExpand!,
              ),
          ],
        ),
      );
    }

    // Standard responsive wrap grid.
    final int? effectiveLimit =
        (!expanded && maxVisibleMain != null) ? maxVisibleMain : null;
    final window = effectiveLimit != null && mainEps.length > effectiveLimit
        ? _buildSmartWindow(
            mainEps,
            nextMainIdx: nextMainIdx,
            limit: effectiveLimit,
          )
        : (items: mainEps, startOffset: 0);

    final hasHiddenMain = window.items.length < mainEps.length;
    final showExtras = extraEps.isNotEmpty && !hasHiddenMain;
    final spacing = compact ? 5.5 : 7.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (mainEps.isNotEmpty)
          Wrap(
            spacing: spacing,
            runSpacing: spacing,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (window.startOffset > 0 && onToggleExpand != null)
                _GridActionChip(
                  label: '1–${window.startOffset}',
                  compact: compact,
                  onTap: onToggleExpand!,
                ),
              for (final ep in window.items)
                _EpisodeTile(
                  key: ValueKey('ep_${subjectId}_${ep.id}'),
                  episode: ep,
                  isNext: ep.id == nextEpisodeId,
                  compact: compact,
                  onTap: () => onToggleEpisode(ep),
                  onLongPress: () => handleLongPress(ep),
                ),
              if (hasHiddenMain && onToggleExpand != null)
                _GridActionChip(
                  label: '+${mainEps.length - window.items.length} 话',
                  compact: compact,
                  highlighted: true,
                  onTap: onToggleExpand!,
                ),
              if (expanded &&
                  maxVisibleMain != null &&
                  (mainEps.length > maxVisibleMain! ||
                      singleRowPreview ||
                      extraEps.isNotEmpty) &&
                  onToggleExpand != null &&
                  !showExtras)
                _GridActionChip(
                  label: '收起',
                  compact: compact,
                  onTap: onToggleExpand!,
                ),
            ],
          ),
        if (showExtras) ...[
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 8),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: c.surfaceSubtle,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: c.border, width: 0.7),
                  ),
                  child: Text(
                    'SP',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                      color: c.inkMuted,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    height: 0.7,
                    color: c.border,
                  ),
                ),
                if (expanded &&
                    onToggleExpand != null &&
                    (maxVisibleMain != null || singleRowPreview)) ...[
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onToggleExpand!();
                    },
                    child: Text(
                      '收起',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: c.inkMuted,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Wrap(
            spacing: spacing,
            runSpacing: spacing,
            children: [
              for (final ep in extraEps)
                _EpisodeTile(
                  key: ValueKey('ep_${subjectId}_${ep.id}'),
                  episode: ep,
                  isNext: false,
                  compact: compact,
                  onTap: () => onToggleEpisode(ep),
                  onLongPress: () => handleLongPress(ep),
                ),
            ],
          ),
        ],
      ],
    );
  }

  /// Keeps the active/next episode comfortably within thumb's reach even for
  /// long-running anime with hundreds of episodes.
  ({List<BgmEpisode> items, int startOffset}) _buildSmartWindow(
    List<BgmEpisode> mainEps, {
    required int nextMainIdx,
    required int limit,
  }) {
    if (mainEps.length <= limit) {
      return (items: mainEps, startOffset: 0);
    }
    int start = 0;
    if (nextMainIdx >= limit - 2) {
      start = math.max(0, nextMainIdx - 3);
      if (start + limit > mainEps.length) {
        start = math.max(0, mainEps.length - limit);
      }
    }
    return (
      items: mainEps.sublist(start, math.min(mainEps.length, start + limit)),
      startOffset: start,
    );
  }
}

/// Jewel-like tactile episode square with elastic overshoot pop,
/// diagonal shimmer sheen sweep, and 380ms Bangumi Sakura + Sky Blue sparkle burst.
class _EpisodeTile extends StatefulWidget {
  final BgmEpisode episode;
  final bool isNext;
  final bool compact;
  final Future<void> Function() onTap;
  final VoidCallback onLongPress;

  const _EpisodeTile({
    super.key,
    required this.episode,
    required this.isNext,
    required this.compact,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  State<_EpisodeTile> createState() => _EpisodeTileState();
}

class _EpisodeTileState extends State<_EpisodeTile>
    with SingleTickerProviderStateMixin {
  late final AnimationController _burstCtrl;
  late final Animation<double> _donePopScale;
  late final Animation<double> _softPopScale;
  bool _pressed = false;
  bool _celebrating = false;
  int _lastTapMs = 0;

  @override
  void initState() {
    super.initState();
    _burstCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    );
    _donePopScale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 0.90, end: 1.13)
            .chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 42,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.13, end: 1.0)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 58,
      ),
    ]).animate(_burstCtrl);
    _softPopScale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 0.94, end: 1.04)
            .chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 40,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.04, end: 1.0)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 60,
      ),
    ]).animate(_burstCtrl);
    _burstCtrl.addStatusListener(_handleBurstStatus);
  }

  void _handleBurstStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _celebrating && mounted) {
      setState(() => _celebrating = false);
    }
  }

  @override
  void didUpdateWidget(covariant _EpisodeTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.episode.status != widget.episode.status &&
        widget.episode.status == BgmEpisodeStatus.done) {
      final motion = KomaColors.of(context).motionLevel;
      if (motion == KomaMotionLevel.reduced) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _lastTapMs > 300) {
        _celebrating = true;
        _burstCtrl.duration = Duration(
          milliseconds: (380 * motion.scale).round().clamp(120, 420),
        );
        _burstCtrl.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _burstCtrl.removeStatusListener(_handleBurstStatus);
    _burstCtrl.dispose();
    super.dispose();
  }

  Future<void> _triggerTap() async {
    HapticFeedback.lightImpact();
    _lastTapMs = DateTime.now().millisecondsSinceEpoch;
    final motion = KomaColors.of(context).motionLevel;
    if (motion != KomaMotionLevel.reduced) {
      final willMarkDone = widget.episode.status != BgmEpisodeStatus.done;
      _celebrating = willMarkDone;
      _burstCtrl.duration = Duration(
        milliseconds: (380 * motion.scale).round().clamp(120, 420),
      );
      _burstCtrl.forward(from: 0);
    }
    await widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final motion = c.motionLevel;
    final isReducedMotion = motion == KomaMotionLevel.reduced;
    final ep = widget.episode;
    final status = ep.status;
    final isDone = status == BgmEpisodeStatus.done;
    final isWish = status == BgmEpisodeStatus.wish;
    final isDropped = status == BgmEpisodeStatus.dropped;
    final isUnaired = !ep.isAired && status == BgmEpisodeStatus.none;
    final isNext = widget.isNext && status == BgmEpisodeStatus.none;

    final double tileH = widget.compact ? 30 : 35;
    final double minW = widget.compact ? 32 : 37;
    final label = ep.sortLabel;
    final isLongLabel = label.length >= 3;

    Color bgColor;
    Color textColor;
    Color? borderColor;
    double borderWidth = 0.8;
    Gradient? gradient;
    List<BoxShadow>? shadows;

    if (isDone) {
      bgColor = c.epBlue;
      gradient = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color.lerp(c.epBlue, Colors.white, c.isDark ? 0.08 : 0.14)!,
          c.epBlue,
        ],
      );
      textColor = Colors.white;
      borderColor = c.epBlue.withValues(alpha: 0.85);
      shadows = [
        BoxShadow(
          color: c.epBlue.withValues(alpha: c.isDark ? 0.30 : 0.28),
          blurRadius: 8,
          offset: const Offset(0, 2.5),
        ),
      ];
    } else if (isNext) {
      bgColor = c.accentSoft;
      textColor = c.accentDeep;
      borderColor = c.accent.withValues(alpha: 0.92);
      borderWidth = 1.35;
      shadows = [
        BoxShadow(
          color: c.accent.withValues(alpha: c.isDark ? 0.28 : 0.22),
          blurRadius: 9,
          spreadRadius: 0.5,
          offset: const Offset(0, 2),
        ),
      ];
    } else if (isWish) {
      bgColor = c.sakura.withValues(alpha: c.isDark ? 0.20 : 0.14);
      textColor = c.accentDeep;
      borderColor = c.sakura.withValues(alpha: 0.45);
    } else if (isDropped) {
      bgColor = c.surfaceSubtle.withValues(alpha: 0.55);
      textColor = c.inkMuted.withValues(alpha: 0.72);
      borderColor = c.border.withValues(alpha: 0.7);
    } else if (isUnaired) {
      bgColor = c.surfaceSubtle.withValues(alpha: c.isDark ? 0.32 : 0.42);
      textColor = c.inkMuted.withValues(alpha: 0.65);
      borderColor = null;
    } else {
      bgColor = c.surfaceSubtle;
      textColor = c.ink;
      borderColor = c.border;
    }

    Widget tile = AnimatedContainer(
      duration: Duration(
        milliseconds: isReducedMotion ? 0 : (240 * motion.scale).round(),
      ),
      curve: Curves.easeOutCubic,
      constraints: BoxConstraints(minWidth: minW, minHeight: tileH),
      height: tileH,
      padding: EdgeInsets.symmetric(
        horizontal: isLongLabel ? (widget.compact ? 6.5 : 8) : 4,
      ),
      decoration: BoxDecoration(
        color: gradient == null ? bgColor : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(9),
        border: borderColor != null
            ? Border.all(color: borderColor, width: borderWidth)
            : null,
        boxShadow: shadows,
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Subtle jewel top inner sheen on checked tiles
          if (isDone)
            Positioned(
              top: 1,
              left: 3,
              right: 3,
              height: tileH * 0.36,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(7),
                    ),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.white.withValues(alpha: 0.26),
                        Colors.white.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          // Crisp tabular episode label with smooth state color morph
          AnimatedDefaultTextStyle(
            duration: Duration(
              milliseconds: isReducedMotion ? 0 : (200 * motion.scale).round(),
            ),
            curve: Curves.easeOutCubic,
            style: TextStyle(
              fontSize: widget.compact
                  ? (isLongLabel ? 10.5 : 11.5)
                  : (isLongLabel ? 11.5 : 12.5),
              fontWeight: (isDone || isNext) ? FontWeight.w700 : FontWeight.w600,
              color: textColor,
              decoration:
                  isDropped ? TextDecoration.lineThrough : TextDecoration.none,
              decorationColor: c.inkMuted,
              fontFeatures: const [FontFeature.tabularFigures()],
              height: 1.0,
            ),
            child: Text(label, maxLines: 1),
          ),
          // Next-up subtle glowing sakura corner indicator
          if (isNext)
            Positioned(
              top: 3.5,
              right: 3.5,
              child: Container(
                width: 4.5,
                height: 4.5,
                decoration: BoxDecoration(
                  color: c.accent,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          // Wish subtle heart/dot accent
          if (isWish)
            Positioned(
              top: 3,
              right: 3,
              child: Icon(
                Icons.favorite_rounded,
                size: 7.5,
                color: c.sakura,
              ),
            ),
        ],
      ),
    );

    if (isUnaired) {
      tile = CustomPaint(
        foregroundPainter: _DashedRRectPainter(
          color: c.inkMuted.withValues(alpha: 0.38),
          radius: 9,
          strokeWidth: 0.9,
        ),
        child: tile,
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: _triggerTap,
      onLongPress: () {
        setState(() => _pressed = false);
        HapticFeedback.mediumImpact();
        widget.onLongPress();
      },
      child: AnimatedBuilder(
        animation: _burstCtrl,
        builder: (context, child) {
          final isAnimating = !isReducedMotion &&
              _burstCtrl.isAnimating &&
              _burstCtrl.value < 0.999;
          final popScale = isAnimating
              ? (_celebrating ? _donePopScale.value : _softPopScale.value)
              : 1.0;

          return Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              // 380ms radial Bangumi Sakura + Episode Sky Blue sparkle burst (skipped in reduced motion)
              if (!isReducedMotion && _celebrating && isAnimating)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _EpisodeSparkleBurstPainter(
                        progress: _burstCtrl.value,
                        sakura: c.sakura,
                        epBlue: c.epBlue,
                        isDark: c.isDark,
                      ),
                    ),
                  ),
                ),
              // Press compression + elastic overshoot scale + inner shimmer sweep
              AnimatedScale(
                scale: (_pressed && !isReducedMotion) ? 0.87 : 1.0,
                duration: Duration(
                  milliseconds:
                      isReducedMotion ? 0 : (115 * motion.scale).round(),
                ),
                curve: _pressed ? Curves.easeOutCubic : Curves.easeOutBack,
                child: Transform.scale(
                  scale: popScale,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      child!,
                      if (!isReducedMotion &&
                          _celebrating &&
                          isAnimating &&
                          isDone)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(9),
                              child: _TileShimmerSweep(
                                progress: _burstCtrl.value,
                                isDark: c.isDark,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
        child: tile,
      ),
    );
  }
}

/// Diagonal specular light sweep gliding across a newly-checked episode tile.
class _TileShimmerSweep extends StatelessWidget {
  final double progress;
  final bool isDark;

  const _TileShimmerSweep({
    required this.progress,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final sweepT = ((progress - 0.04) / 0.84).clamp(0.0, 1.0);
    if (sweepT <= 0.0 || sweepT >= 1.0) return const SizedBox.shrink();

    final eased = Curves.easeOutCubic.transform(sweepT);
    final slide = -1.65 + eased * 3.30;
    final peakAlpha =
        math.sin(eased * math.pi).clamp(0.0, 1.0) * (isDark ? 0.46 : 0.62);

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment(slide - 0.72, -1.0),
          end: Alignment(slide + 0.72, 1.0),
          colors: [
            Colors.white.withValues(alpha: 0.0),
            Colors.white.withValues(alpha: peakAlpha * 0.35),
            Colors.white.withValues(alpha: peakAlpha),
            Colors.white.withValues(alpha: peakAlpha * 0.35),
            Colors.white.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.34, 0.50, 0.66, 1.0],
        ),
      ),
    );
  }
}

/// Feather-light 8-particle Bangumi Sakura + Episode Sky Blue radial sparkle burst
/// painted slightly beyond the tile rim with zero idle frame overhead.
class _EpisodeSparkleBurstPainter extends CustomPainter {
  final double progress;
  final Color sakura;
  final Color epBlue;
  final bool isDark;

  static const _angles = <double>[
    -math.pi * 0.88,
    -math.pi * 0.60,
    -math.pi * 0.36,
    -math.pi * 0.10,
    math.pi * 0.14,
    math.pi * 0.42,
    math.pi * 0.68,
    math.pi * 0.90,
  ];
  static const _reachFactors = <double>[
    1.00,
    1.18,
    0.92,
    1.14,
    0.96,
    1.16,
    0.90,
    1.10,
  ];
  static const _sizeFactors = <double>[
    1.05,
    0.92,
    0.88,
    1.08,
    0.96,
    0.86,
    1.02,
    0.94,
  ];

  const _EpisodeSparkleBurstPainter({
    required this.progress,
    required this.sakura,
    required this.epBlue,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0.0 || progress >= 1.0) return;

    final center = Offset(size.width * 0.5, size.height * 0.5);
    final halfW = size.width * 0.5;
    final halfH = size.height * 0.5;

    // 1. Subtle expanding jewel halo ring (fades cleanly by 80% progress)
    if (progress < 0.82) {
      final ringT = Curves.easeOutCubic.transform(
        (progress / 0.82).clamp(0.0, 1.0),
      );
      final ringAlpha = (1.0 - ringT) * (isDark ? 0.48 : 0.44);
      final inflate = 0.5 + ringT * 6.8;
      final ringColor =
          Color.lerp(epBlue, sakura, ringT * 0.45)!.withValues(alpha: ringAlpha);
      final ringPaint = Paint()
        ..color = ringColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.45 - ringT * 1.05;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).inflate(inflate),
          Radius.circular(9 + inflate * 0.55),
        ),
        ringPaint,
      );
    }

    // 2. Shared opacity & scale envelopes for the 8 radial micro-sparkles
    final double alpha;
    if (progress < 0.14) {
      alpha = (progress / 0.14).clamp(0.0, 1.0);
    } else if (progress < 0.36) {
      alpha = 1.0;
    } else {
      final fadeT = ((progress - 0.36) / 0.64).clamp(0.0, 1.0);
      alpha = (1.0 - Curves.easeInCubic.transform(fadeT)).clamp(0.0, 1.0);
    }
    if (alpha <= 0.01) return;

    final double sizeEnvelope;
    if (progress < 0.20) {
      sizeEnvelope =
          0.45 + 0.55 * Curves.easeOutCubic.transform(progress / 0.20);
    } else {
      final shrinkT = ((progress - 0.20) / 0.80).clamp(0.0, 1.0);
      sizeEnvelope = 1.0 - 0.74 * Curves.easeInQuad.transform(shrinkT);
    }

    final travel = Curves.easeOutCubic.transform(progress);
    final fillPaint = Paint()..style = PaintingStyle.fill;
    final sakuraTone = isDark
        ? Color.lerp(sakura, Colors.white, 0.14)!
        : sakura;
    final blueTone = isDark
        ? Color.lerp(epBlue, Colors.white, 0.16)!
        : epBlue;

    for (var i = 0; i < _angles.length; i++) {
      final angle = _angles[i];
      final cosA = math.cos(angle);
      final sinA = math.sin(angle);
      final dist = travel * 14.5 * _reachFactors[i];
      final pos = Offset(
        center.dx + halfW * 0.78 * cosA + cosA * dist,
        center.dy + halfH * 0.78 * sinA + sinA * dist,
      );
      final s = sizeEnvelope * _sizeFactors[i];

      if (i.isEven) {
        // Delicate Bangumi Sakura micro-petal rotating gently outward
        final spin = progress * 0.85 * (i % 4 == 0 ? 1.0 : -1.0);
        canvas.save();
        canvas.translate(pos.dx, pos.dy);
        canvas.rotate(angle + spin);
        fillPaint.color = sakuraTone.withValues(alpha: alpha * 0.94);
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset.zero,
            width: 5.4 * s,
            height: 3.1 * s,
          ),
          fillPaint,
        );
        // Tiny inner petal highlight
        fillPaint.color = Colors.white.withValues(alpha: alpha * 0.42);
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(-0.4 * s, -0.3 * s),
            width: 2.2 * s,
            height: 1.2 * s,
          ),
          fillPaint,
        );
        canvas.restore();
      } else if (i % 4 == 1) {
        // Crisp 4-point Episode Sky Blue diamond sparkle
        final r = 3.5 * s;
        final inner = r * 0.34;
        final star = Path()
          ..moveTo(0, -r)
          ..lineTo(inner, -inner)
          ..lineTo(r, 0)
          ..lineTo(inner, inner)
          ..lineTo(0, r)
          ..lineTo(-inner, inner)
          ..lineTo(-r, 0)
          ..lineTo(-inner, -inner)
          ..close();
        canvas.save();
        canvas.translate(pos.dx, pos.dy);
        canvas.rotate(progress * 0.55);
        fillPaint.color = blueTone.withValues(alpha: alpha * 0.96);
        canvas.drawPath(star, fillPaint);
        fillPaint.color = Colors.white.withValues(alpha: alpha * 0.72);
        canvas.drawCircle(Offset.zero, 0.95 * s, fillPaint);
        canvas.restore();
      } else {
        // Luminous Episode Sky Blue micro-dew dot with soft outer aura
        fillPaint.color = blueTone.withValues(alpha: alpha * 0.28);
        canvas.drawCircle(pos, 3.6 * s, fillPaint);
        fillPaint.color = blueTone.withValues(alpha: alpha * 0.95);
        canvas.drawCircle(pos, 2.05 * s, fillPaint);
        fillPaint.color = Colors.white.withValues(alpha: alpha * 0.65);
        canvas.drawCircle(
          Offset(pos.dx - 0.4 * s, pos.dy - 0.4 * s),
          0.7 * s,
          fillPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _EpisodeSparkleBurstPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.sakura != sakura ||
      oldDelegate.epBlue != epBlue ||
      oldDelegate.isDark != isDark;
}

class _GridActionChip extends StatelessWidget {
  final String label;
  final bool compact;
  final bool highlighted;
  final VoidCallback onTap;

  const _GridActionChip({
    required this.label,
    required this.compact,
    this.highlighted = false,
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
      scaleDown: 0.93,
      child: Container(
        height: compact ? 30 : 35,
        padding: EdgeInsets.symmetric(horizontal: compact ? 8.5 : 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: highlighted ? c.accentSoft : c.surfaceSubtle,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: highlighted
                ? c.accent.withValues(alpha: 0.35)
                : c.border,
            width: 0.8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: compact ? 10.5 : 11.5,
            fontWeight: FontWeight.w600,
            color: highlighted ? c.accentDeep : c.inkSecondary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

/// Delicate dashed outline painter for unaired episodes.
class _DashedRRectPainter extends CustomPainter {
  final Color color;
  final double radius;
  final double strokeWidth;

  const _DashedRRectPainter({
    required this.color,
    required this.radius,
    this.strokeWidth = 0.9,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(strokeWidth / 2),
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    const dashLen = 3.5;
    const gapLen = 3.2;

    for (final metric in path.computeMetrics()) {
      double dist = 0;
      while (dist < metric.length) {
        final next = math.min(dist + dashLen, metric.length);
        canvas.drawPath(metric.extractPath(dist, next), paint);
        dist += dashLen + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.radius != radius ||
      oldDelegate.strokeWidth != strokeWidth;
}

/// Opens the sleek Episode Detail & Live Single-Episode Discussion Sheet.
Future<void> showEpisodeDetailSheet(
  BuildContext context, {
  required BgmEpisode episode,
  required BangumiApiClient api,
  String? subjectTitle,
  bool isAuthenticated = false,
  Future<void> Function(BgmEpisodeStatus status)? onSetStatus,
  Future<void> Function()? onBatchWatchUpTo,
}) async {
  final shouldOpenAuth = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _EpisodeDetailSheet(
      episode: episode,
      api: api,
      subjectTitle: subjectTitle,
      isAuthenticated: isAuthenticated,
      onSetStatus: onSetStatus,
      onBatchWatchUpTo: onBatchWatchUpTo,
    ),
  );
  if (shouldOpenAuth == true && context.mounted) {
    await KomaNav.toAuth(context);
  }
}

class _EpisodeDetailSheet extends StatefulWidget {
  final BgmEpisode episode;
  final BangumiApiClient api;
  final String? subjectTitle;
  final bool isAuthenticated;
  final Future<void> Function(BgmEpisodeStatus status)? onSetStatus;
  final Future<void> Function()? onBatchWatchUpTo;

  const _EpisodeDetailSheet({
    required this.episode,
    required this.api,
    this.subjectTitle,
    required this.isAuthenticated,
    this.onSetStatus,
    this.onBatchWatchUpTo,
  });

  @override
  State<_EpisodeDetailSheet> createState() => _EpisodeDetailSheetState();
}

class _EpisodeDetailSheetState extends State<_EpisodeDetailSheet> {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _commentController = TextEditingController();
  final FocusNode _commentFocus = FocusNode();

  late BgmEpisodeStatus _status;
  bool _descExpanded = false;
  bool _updatingStatus = false;

  bool _loadingComments = true;
  String? _commentsError;
  List<BgmComment> _comments = const [];

  bool _showSmilePicker = false;
  bool _submitting = false;
  BgmComment? _replyTarget;
  String? _feedbackMessage;
  bool _feedbackIsError = false;
  bool _feedbackNeedsTurnstile = false;
  Timer? _feedbackTimer;

  bool get _isSignedIn =>
      widget.isAuthenticated || widget.api.auth.isAuthenticated;

  @override
  void initState() {
    super.initState();
    _status = widget.episode.status;
    _loadComments();
  }

  @override
  void dispose() {
    _feedbackTimer?.cancel();
    _scrollController.dispose();
    _commentController.dispose();
    _commentFocus.dispose();
    super.dispose();
  }

  Future<void> _loadComments({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loadingComments = true;
        _commentsError = null;
      });
    }
    try {
      final list = await widget.api.getEpisodeComments(widget.episode.id);
      if (!mounted) return;
      setState(() {
        _comments = list;
        _loadingComments = false;
        _commentsError = null;
      });
    } catch (_) {
      if (!mounted) return;
      if (!silent) {
        setState(() {
          _commentsError = '单集吐槽加载失败，轻点重试';
          _loadingComments = false;
        });
      }
    }
  }

  void _showFeedback(
    String message, {
    bool isError = false,
    bool needsTurnstile = false,
  }) {
    _feedbackTimer?.cancel();
    setState(() {
      _feedbackMessage = message;
      _feedbackIsError = isError;
      _feedbackNeedsTurnstile = needsTurnstile;
    });
    if (!isError) {
      _feedbackTimer = Timer(const Duration(milliseconds: 2800), () {
        if (mounted) {
          setState(() => _feedbackMessage = null);
        }
      });
    }
  }

  void _insertSmile(String token) {
    final text = _commentController.text;
    final sel = _commentController.selection;
    if (sel.isValid && sel.start >= 0 && sel.end <= text.length) {
      final next = text.replaceRange(sel.start, sel.end, token);
      _commentController.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: sel.start + token.length),
      );
    } else {
      final next = '$text$token';
      _commentController.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    }
  }

  void _selectReplyTarget(BgmComment comment) {
    HapticFeedback.selectionClick();
    setState(() {
      _replyTarget = comment;
      _feedbackMessage = null;
    });
    _commentFocus.requestFocus();
  }

  Future<void> _submitComment() async {
    final text = _commentController.text.trim();
    if (text.isEmpty || _submitting) return;
    if (!_isSignedIn) {
      Navigator.of(context).pop(true);
      return;
    }

    HapticFeedback.lightImpact();
    _commentFocus.unfocus();
    if (_showSmilePicker) {
      setState(() => _showSmilePicker = false);
    }

    final token = await showKomaTurnstileVerification(
      context,
      actionLabel: '发表单集吐槽',
    );
    if (!mounted || token == null || token.trim().isEmpty) return;

    setState(() {
      _submitting = true;
      _feedbackMessage = null;
      _feedbackNeedsTurnstile = false;
    });

    final replyToId = _replyTarget?.id;
    final res = await widget.api.replyToTopic(
      topicId: widget.episode.id,
      kind: 'episode',
      content: text,
      turnstileToken: token,
      replyTo: replyToId,
    );
    if (!mounted) return;

    if (res.ok) {
      HapticFeedback.mediumImpact();
      _commentController.clear();
      setState(() {
        _submitting = false;
        _replyTarget = null;
      });
      _showFeedback('单集吐槽已发表');
      await _loadComments(silent: true);
      if (!mounted) return;
      if (replyToId == null && _scrollController.hasClients) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scrollController.hasClients) {
            final ms =
                (300 * KomaColors.of(context).motionLevel.scale).round();
            _scrollController.animateTo(
              _scrollController.position.maxScrollExtent,
              duration: Duration(milliseconds: ms),
              curve: Curves.easeOutCubic,
            );
          }
        });
      }
    } else {
      setState(() => _submitting = false);
      _showFeedback(
        res.error ?? '发表单集吐槽失败，请稍后重试',
        isError: true,
        needsTurnstile: res.needsTurnstile,
      );
    }
  }

  Future<void> _applyStatus(BgmEpisodeStatus target) async {
    if (_updatingStatus) return;
    HapticFeedback.lightImpact();
    final previous = _status;
    setState(() {
      _status = target;
      _updatingStatus = true;
    });
    try {
      await widget.onSetStatus?.call(target);
    } catch (_) {
      if (mounted) setState(() => _status = previous);
    } finally {
      if (mounted) setState(() => _updatingStatus = false);
    }
  }

  Future<void> _applyBatch() async {
    if (_updatingStatus || widget.onBatchWatchUpTo == null) return;
    HapticFeedback.mediumImpact();
    final previous = _status;
    setState(() {
      _status = BgmEpisodeStatus.done;
      _updatingStatus = true;
    });
    try {
      await widget.onBatchWatchUpTo!();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('已批量标记看到第 ${widget.episode.sortLabel} 话'),
            duration: const Duration(milliseconds: 1500),
          ),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _status = previous);
    } finally {
      if (mounted) setState(() => _updatingStatus = false);
    }
  }

  String _formatBadgeLabel(BgmEpisode ep) {
    if (ep.type != 0) return ep.sortLabel;
    final raw = ep.sortLabel;
    if (raw.length == 1) return 'EP 0$raw';
    return 'EP $raw';
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final ep = widget.episode;
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final screenH = MediaQuery.sizeOf(context).height;
    final maxH = math.max(
      280.0,
      math.min(screenH * 0.86, screenH - viewInsetsBottom - 36),
    );

    final badgeColor = switch (_status) {
      BgmEpisodeStatus.done => c.epBlue,
      BgmEpisodeStatus.wish => c.sakura,
      BgmEpisodeStatus.dropped => c.inkMuted,
      BgmEpisodeStatus.none => ep.isAired ? c.accent : c.inkMuted,
    };

    return AnimatedPadding(
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.only(bottom: viewInsetsBottom),
      child: Container(
        constraints: BoxConstraints(maxHeight: maxH),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          border: Border(
            top: BorderSide(color: c.border, width: 0.8),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Drag handle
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
            Expanded(
              child: CustomScrollView(
                controller: _scrollController,
                physics: const BouncingScrollPhysics(),
                slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Episode badge + status pill + subject title
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9.5,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: badgeColor,
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Text(
                                _formatBadgeLabel(ep),
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                  letterSpacing: 0.4,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            KomaTagPill(
                              label: _status == BgmEpisodeStatus.none
                                  ? (ep.isAired ? '未看' : '未放送')
                                  : _status.label,
                              color: badgeColor,
                              compact: true,
                            ),
                            if (widget.subjectTitle != null &&
                                widget.subjectTitle!.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  widget.subjectTitle!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.end,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: c.inkMuted,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 12),
                        // CN title & JP subtitle
                        Text(
                          ep.displayName,
                          style:
                              Theme.of(context).textTheme.titleLarge?.copyWith(
                                    fontSize: 18.5,
                                    fontWeight: FontWeight.w800,
                                    height: 1.3,
                                  ),
                        ),
                        if (ep.name.isNotEmpty &&
                            ep.name != ep.displayName) ...[
                          const SizedBox(height: 3),
                          Text(
                            ep.name,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: c.inkSecondary,
                              height: 1.35,
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        // Metadata micro-row
                        Wrap(
                          spacing: 14,
                          runSpacing: 6,
                          children: [
                            if (ep.airdate.isNotEmpty)
                              _MetaItem(
                                icon: Icons.calendar_today_rounded,
                                label: ep.airdate,
                              ),
                            if (ep.duration.isNotEmpty)
                              _MetaItem(
                                icon: Icons.schedule_rounded,
                                label: ep.duration,
                              ),
                            _MetaItem(
                              icon: Icons.chat_bubble_outline_rounded,
                              label:
                                  '${math.max(ep.commentCount, _comments.length)} 条吐槽',
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        // Quick status action pill row
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          child: Row(
                            children: [
                              _StatusActionPill(
                                icon: Icons.check_rounded,
                                label: '看过',
                                tone: c.epBlue,
                                selected: _status == BgmEpisodeStatus.done,
                                onTap: () =>
                                    _applyStatus(BgmEpisodeStatus.done),
                              ),
                              if (ep.type == 0 &&
                                  widget.onBatchWatchUpTo != null) ...[
                                const SizedBox(width: 8),
                                _StatusActionPill(
                                  icon: Icons.done_all_rounded,
                                  label: '看到这里(批量)',
                                  tone: c.accent,
                                  selected: false,
                                  onTap: _applyBatch,
                                ),
                              ],
                              const SizedBox(width: 8),
                              _StatusActionPill(
                                icon: Icons.favorite_border_rounded,
                                label: '想看',
                                tone: c.sakura,
                                selected: _status == BgmEpisodeStatus.wish,
                                onTap: () =>
                                    _applyStatus(BgmEpisodeStatus.wish),
                              ),
                              const SizedBox(width: 8),
                              _StatusActionPill(
                                icon: Icons.block_rounded,
                                label: '抛弃',
                                tone: c.danger,
                                selected: _status == BgmEpisodeStatus.dropped,
                                onTap: () =>
                                    _applyStatus(BgmEpisodeStatus.dropped),
                              ),
                              const SizedBox(width: 8),
                              _StatusActionPill(
                                icon: Icons.undo_rounded,
                                label: '撤销',
                                tone: c.inkSecondary,
                                selected: _status == BgmEpisodeStatus.none,
                                neutral: true,
                                onTap: () =>
                                    _applyStatus(BgmEpisodeStatus.none),
                              ),
                            ],
                          ),
                        ),
                        // Expandable episode synopsis
                        if (ep.desc.trim().isNotEmpty) ...[
                          const SizedBox(height: 16),
                          GestureDetector(
                            onTap: () =>
                                setState(() => _descExpanded = !_descExpanded),
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(13),
                              decoration: BoxDecoration(
                                color: c.surfaceSubtle,
                                borderRadius: BorderRadius.circular(14),
                                border:
                                    Border.all(color: c.border, width: 0.7),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  AnimatedCrossFade(
                                    duration: const Duration(milliseconds: 220),
                                    crossFadeState: _descExpanded
                                        ? CrossFadeState.showSecond
                                        : CrossFadeState.showFirst,
                                    firstChild: Text(
                                      ep.desc.trim(),
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        height: 1.55,
                                        color: c.inkSecondary,
                                      ),
                                    ),
                                    secondChild: Text(
                                      ep.desc.trim(),
                                      style: TextStyle(
                                        fontSize: 13,
                                        height: 1.55,
                                        color: c.inkSecondary,
                                      ),
                                    ),
                                  ),
                                  if (ep.desc.trim().length > 88) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      _descExpanded ? '收起简介' : '展开全部简介',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: c.accentDeep,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 18),
                        Container(height: 0.7, color: c.border),
                        const SizedBox(height: 14),
                        // Comments section header
                        Row(
                          children: [
                            Text(
                              '单集吐槽',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(width: 8),
                            if (!_loadingComments)
                              KomaTagPill(
                                label: '${_comments.length}',
                                compact: true,
                              ),
                            const Spacer(),
                            if (!_loadingComments)
                              GestureDetector(
                                onTap: _loadComments,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 2,
                                  ),
                                  child: Icon(
                                    Icons.refresh_rounded,
                                    size: 16,
                                    color: c.inkMuted,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                      ],
                    ),
                  ),
                ),
                // Comments body
                if (_loadingComments)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 28),
                      child: MochiLoadingWidget(
                        size: 64,
                        label: '加载单集吐槽中...',
                      ),
                    ),
                  )
                else if (_commentsError != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 24,
                      ),
                      child: Center(
                        child: KomaTagPill(
                          label: _commentsError!,
                          color: c.accent,
                          onTap: _loadComments,
                        ),
                      ),
                    ),
                  )
                else if (_comments.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 30,
                      ),
                      child: Center(
                        child: Text(
                          '这一话还没有班友吐槽，来做第一个发声的人吧',
                          style: TextStyle(fontSize: 13, color: c.inkMuted),
                        ),
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                    sliver: SliverList.separated(
                      itemCount: _comments.length,
                      separatorBuilder: (_, _) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Container(height: 0.7, color: c.border),
                      ),
                      itemBuilder: (context, index) {
                        final item = _comments[index];
                        return _EpisodeCommentRow(
                          comment: item,
                          onReply: _isSignedIn
                              ? () => _selectReplyTarget(item)
                              : null,
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
          // Slim live single-episode comment composer (or sign-in prompt)
          _buildComposerBar(context, c),
        ],
      ),
      ),
    );
  }

  Widget _buildComposerBar(BuildContext context, KomaColors c) {
    final safeBottom = MediaQuery.viewInsetsOf(context).bottom > 0
        ? 0.0
        : MediaQuery.paddingOf(context).bottom;

    if (!_isSignedIn) {
      return Container(
        decoration: BoxDecoration(
          color: c.surface,
          border: Border(top: BorderSide(color: c.border, width: 0.7)),
        ),
        padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + safeBottom),
        child: KomaPressScale(
          onTap: () {
            HapticFeedback.selectionClick();
            Navigator.of(context).pop(true);
          },
          scaleDown: 0.98,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: c.surfaceSubtle,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: c.border, width: 0.75),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.chat_bubble_outline_rounded,
                  size: 16,
                  color: c.accentDeep,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    '登录后参与单集吐槽',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: c.inkSecondary,
                    ),
                  ),
                ),
                KomaTagPill(
                  label: '去登录',
                  color: c.accentDeep,
                  compact: true,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.border, width: 0.7)),
      ),
      padding: EdgeInsets.fromLTRB(12, 8, 12, 8 + safeBottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_feedbackMessage != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 6.5,
                ),
                decoration: BoxDecoration(
                  color: _feedbackIsError
                      ? c.danger.withValues(alpha: c.isDark ? 0.16 : 0.09)
                      : c.mintSoft,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: _feedbackIsError
                        ? c.danger.withValues(alpha: 0.30)
                        : c.mint.withValues(alpha: 0.32),
                    width: 0.7,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      _feedbackIsError
                          ? Icons.error_outline_rounded
                          : Icons.check_circle_outline_rounded,
                      size: 14.5,
                      color: _feedbackIsError ? c.danger : c.mint,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _feedbackMessage!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: _feedbackIsError ? c.danger : c.mint,
                        ),
                      ),
                    ),
                    if (_feedbackNeedsTurnstile) ...[
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: _submitComment,
                        child: Text(
                          '重新验证',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: c.accentDeep,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 4),
                    GestureDetector(
                      onTap: () => setState(() => _feedbackMessage = null),
                      child: Icon(
                        Icons.close_rounded,
                        size: 14,
                        color: c.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (_replyTarget != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Icon(Icons.reply_rounded, size: 13.5, color: c.accentDeep),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      '回复 ${_replyTarget!.user?.nickname ?? '班友'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: c.accentDeep,
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => setState(() => _replyTarget = null),
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Icon(
                        Icons.close_rounded,
                        size: 14,
                        color: c.inkMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          AnimatedSize(
            duration: Duration(
              milliseconds: (180 * c.motionLevel.scale).round(),
            ),
            curve: Curves.easeOutCubic,
            child: _showSmilePicker
                ? Padding(
                    padding: const EdgeInsets.only(bottom: 7),
                    child: BangumiSmilePickerBar(
                      onPick: _insertSmile,
                      height: 38,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Tooltip(
                message: 'Bangumi 表情',
                child: KomaPressScale(
                  onTap: _submitting
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          setState(
                            () => _showSmilePicker = !_showSmilePicker,
                          );
                        },
                  scaleDown: 0.90,
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: _showSmilePicker ? c.accentSoft : c.surfaceSubtle,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _showSmilePicker
                            ? c.accent.withValues(alpha: 0.35)
                            : c.border,
                        width: 0.75,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      _showSmilePicker
                          ? Icons.sentiment_satisfied_rounded
                          : Icons.sentiment_satisfied_alt_outlined,
                      size: 18.5,
                      color: _showSmilePicker ? c.accentDeep : c.inkSecondary,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _commentController,
                  focusNode: _commentFocus,
                  enabled: !_submitting,
                  minLines: 1,
                  maxLines: 3,
                  textInputAction: TextInputAction.newline,
                  style: TextStyle(fontSize: 13.5, color: c.ink, height: 1.35),
                  decoration: InputDecoration(
                    hintText: _replyTarget != null
                        ? '回复 ${_replyTarget!.user?.nickname ?? '班友'}...'
                        : '发表单集吐槽，分享看完这一话的心情...',
                    hintStyle: TextStyle(fontSize: 13, color: c.inkMuted),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 13,
                      vertical: 9.5,
                    ),
                    filled: true,
                    fillColor: c.surfaceSubtle,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(18),
                      borderSide: BorderSide(color: c.border, width: 0.7),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(18),
                      borderSide: BorderSide(color: c.border, width: 0.7),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(18),
                      borderSide: BorderSide(color: c.accent, width: 1.1),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _commentController,
                builder: (context, value, _) {
                  final canSend =
                      value.text.trim().isNotEmpty && !_submitting;
                  return KomaPressScale(
                    onTap: canSend ? _submitComment : null,
                    scaleDown: 0.90,
                    child: AnimatedContainer(
                      duration: Duration(
                        milliseconds: (160 * c.motionLevel.scale).round(),
                      ),
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        gradient: (canSend || _submitting)
                            ? LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [c.sakura, c.accentDeep],
                              )
                            : null,
                        color: (canSend || _submitting)
                            ? null
                            : c.surfaceSubtle,
                        shape: BoxShape.circle,
                        border: (canSend || _submitting)
                            ? null
                            : Border.all(color: c.border, width: 0.75),
                      ),
                      alignment: Alignment.center,
                      child: _submitting
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Icon(
                              Icons.send_rounded,
                              size: 16.5,
                              color: canSend ? Colors.white : c.inkMuted,
                            ),
                    ),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MetaItem extends StatelessWidget {
  final IconData icon;
  final String label;

  const _MetaItem({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: c.inkMuted),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: c.inkMuted,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _StatusActionPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color tone;
  final bool selected;
  final bool neutral;
  final VoidCallback onTap;

  const _StatusActionPill({
    required this.icon,
    required this.label,
    required this.tone,
    required this.selected,
    this.neutral = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final bg = selected
        ? (neutral ? c.ink : tone)
        : (neutral ? c.surfaceSubtle : tone.withValues(alpha: c.isDark ? 0.16 : 0.10));
    final fg = selected
        ? (neutral ? c.surface : Colors.white)
        : (neutral ? c.inkSecondary : tone);

    return KomaPressScale(
      onTap: onTap,
      scaleDown: 0.94,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 12.5, vertical: 8),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? Colors.transparent
                : (neutral ? c.border : tone.withValues(alpha: 0.25)),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: fg),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EpisodeCommentRow extends StatelessWidget {
  final BgmComment comment;
  final VoidCallback? onReply;

  const _EpisodeCommentRow({required this.comment, this.onReply});

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final user = comment.user;
    final displayName = user?.nickname ?? '匿名班友';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          onTap: user != null
              ? () => KomaNav.toUser(context, user.handle, initialUser: user)
              : null,
          child: KomaAvatar(
            url: user?.avatar ?? '',
            name: displayName,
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
                        displayName,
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
                  const SizedBox(width: 8),
                  Text(
                    formatRelativeTime(comment.createdAt),
                    style: TextStyle(
                      fontSize: 11,
                      color: c.inkMuted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (onReply != null) ...[
                    const Spacer(),
                    GestureDetector(
                      onTap: onReply,
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        child: Text(
                          '回复',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: c.inkMuted,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 5),
              BBCodeText(
                comment.content,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontSize: 13.5,
                      height: 1.5,
                      color: c.ink,
                    ),
              ),
              if (comment.reactions.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 5,
                  children: [
                    for (final r in comment.reactions)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7.5,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: c.surfaceSubtle,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: c.border, width: 0.7),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(r.emoji, style: const TextStyle(fontSize: 11)),
                            const SizedBox(width: 3.5),
                            Text(
                              '${r.count}',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: c.inkSecondary,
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
              ],
              if (comment.replies.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.only(left: 10),
                  decoration: BoxDecoration(
                    border: Border(
                      left: BorderSide(
                        color: c.accent.withValues(alpha: 0.32),
                        width: 1.6,
                      ),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var i = 0; i < comment.replies.length; i++) ...[
                        if (i > 0) const SizedBox(height: 8),
                        _SubReplyItem(reply: comment.replies[i]),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _SubReplyItem extends StatelessWidget {
  final BgmComment reply;
  const _SubReplyItem({required this.reply});

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final user = reply.user;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: GestureDetector(
                onTap: user != null
                    ? () =>
                        KomaNav.toUser(context, user.handle, initialUser: user)
                    : null,
                child: Text(
                  user?.nickname ?? '匿名班友',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: c.inkSecondary,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              formatRelativeTime(reply.createdAt),
              style: TextStyle(
                fontSize: 10.5,
                color: c.inkMuted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 2.5),
        BBCodeText(
          reply.content,
          style: TextStyle(
            fontSize: 12.5,
            height: 1.45,
            color: c.ink.withValues(alpha: 0.9),
          ),
        ),
      ],
    );
  }
}
