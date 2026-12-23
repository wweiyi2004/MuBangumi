import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api/koma_image_cache.dart';
import '../theme/koma_theme.dart';
import 'bangumi_smiles.dart';

/// Smooth blur-up network image loader so covers & avatars never pop jarringly
/// or feel frozen while loading.
class BlurUpNetworkImage extends StatelessWidget {
  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius? borderRadius;
  final IconData fallbackIcon;
  final bool blurTransition;

  const BlurUpNetworkImage({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.fallbackIcon = Icons.auto_awesome_rounded,
    this.blurTransition = true,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    Widget content;

    if (url.isEmpty) {
      content = _fallbackBox(c);
    } else {
      final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.5);
      final hasExplicitW = width != null && width!.isFinite && width! > 0;
      final hasExplicitH = height != null && height!.isFinite && height! > 0;

      Widget buildImg(int? decodeW, int? decodeH) {
        return CachedNetworkImage(
          cacheManager: KomaImageCacheManager.instance,
          imageUrl: url,
          width: width,
          height: height,
          memCacheWidth: decodeW,
          memCacheHeight: decodeH,
          fit: fit,
          fadeInDuration: const Duration(milliseconds: 120),
          fadeOutDuration: const Duration(milliseconds: 80),
          fadeInCurve: Curves.easeOutCubic,
          httpHeaders: const {
            'User-Agent':
                'MuBangumi/3.0.0 (https://github.com/wweiyi2004/MuBangumi)',
            'Referer': 'https://bgm.tv/',
          },
          placeholder: (context, _) => _BlurShimmerPlaceholder(
            width: width,
            height: height,
          ),
          errorWidget: (context, _, _) => _fallbackBox(c),
        );
      }

      if (hasExplicitW || hasExplicitH) {
        final decodeW =
            hasExplicitW ? (width! * dpr).round().clamp(32, 960) : null;
        final decodeH =
            hasExplicitH ? (height! * dpr).round().clamp(32, 960) : null;
        content = buildImg(decodeW, decodeH);
      } else {
        content = LayoutBuilder(
          builder: (context, constraints) {
            final maxW = constraints.maxWidth.isFinite && constraints.maxWidth > 0
                ? constraints.maxWidth
                : MediaQuery.sizeOf(context).width;
            final decodeW = (maxW * dpr).round().clamp(96, 720);
            return buildImg(decodeW, null);
          },
        );
      }
    }

    if (borderRadius != null) {
      return ClipRRect(borderRadius: borderRadius!, child: content);
    }
    return content;
  }

  Widget _fallbackBox(KomaColors c) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [c.surfaceSubtle, c.accentSoft],
        ),
      ),
      alignment: Alignment.center,
      child: Icon(
        fallbackIcon,
        color: c.accent.withValues(alpha: 0.45),
        size: 22,
      ),
    );
  }
}

class _BlurShimmerPlaceholder extends StatefulWidget {
  final double? width;
  final double? height;
  const _BlurShimmerPlaceholder({this.width, this.height});

  @override
  State<_BlurShimmerPlaceholder> createState() =>
      _BlurShimmerPlaceholderState();
}

class _BlurShimmerPlaceholderState extends State<_BlurShimmerPlaceholder>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1350),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          final slide = -1.2 + _ctrl.value * 2.4;
          return Container(
            width: widget.width,
            height: widget.height,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment(slide - 0.6, -0.3),
                end: Alignment(slide + 0.6, 0.3),
                colors: [c.shimmerBase, c.shimmerHighlight, c.shimmerBase],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Delicate shimmer skeleton box for loading layouts.
class KomaShimmerBox extends StatelessWidget {
  final double width;
  final double height;
  final double radius;

  const KomaShimmerBox({
    super.key,
    required this.width,
    required this.height,
    this.radius = 10,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: _BlurShimmerPlaceholder(width: width, height: height),
    );
  }
}

/// Delicate tactile card with spring press physics & hairline Bangumi border.
class KomaCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final VoidCallback? onTap;
  final Color? color;
  final BorderSide? borderSide;

  const KomaCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.radius = 18,
    this.onTap,
    this.color,
    this.borderSide,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final box = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? c.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.fromBorderSide(
          borderSide ?? BorderSide(color: c.border, width: 0.8),
        ),
        boxShadow: c.isDark
            ? null
            : [
                BoxShadow(
                  color: const Color(0xFF3E2937).withValues(alpha: 0.035),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: child,
    );

    if (onTap == null) return box;
    return KomaPressScale(onTap: onTap!, child: box);
  }
}

/// Silky tactile spring scale press wrapper.
class KomaPressScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scaleDown;
  final bool haptic;

  const KomaPressScale({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scaleDown = 0.965,
    this.haptic = false,
  });

  @override
  State<KomaPressScale> createState() => _KomaPressScaleState();
}

class _KomaPressScaleState extends State<KomaPressScale> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap == null
          ? null
          : () {
              if (widget.haptic) HapticFeedback.lightImpact();
              widget.onTap!();
            },
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              HapticFeedback.mediumImpact();
              widget.onLongPress!();
            },
      child: AnimatedScale(
        scale: _pressed ? widget.scaleDown : 1.0,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// Finely drawn Bangumi tag pill with optional count or accent highlight.
class KomaTagPill extends StatelessWidget {
  final String label;
  final int? count;
  final Color? color;
  final bool filled;
  final bool compact;
  final VoidCallback? onTap;

  const KomaTagPill({
    super.key,
    required this.label,
    this.count,
    this.color,
    this.filled = false,
    this.compact = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final tone = color ?? c.accent;
    final bg = filled
        ? tone
        : color != null
            ? tone.withValues(alpha: c.isDark ? 0.18 : 0.11)
            : c.surfaceSubtle;
    final fg = filled
        ? Colors.white
        : color != null
            ? tone
            : c.inkSecondary;

    final pill = Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 9.5,
        vertical: compact ? 2.5 : 4.5,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: filled
            ? null
            : Border.all(
                color: color != null
                    ? tone.withValues(alpha: 0.25)
                    : c.border,
                width: 0.7,
              ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: compact ? 10.5 : 11.5,
              fontWeight: FontWeight.w600,
              color: fg,
              height: 1.15,
            ),
          ),
          if (count != null && count! > 0) ...[
            const SizedBox(width: 4),
            Text(
              formatCount(count!),
              style: TextStyle(
                fontSize: compact ? 9.5 : 10.5,
                fontWeight: FontWeight.w500,
                color: filled ? Colors.white70 : c.inkMuted,
                fontFeatures: const [FontFeature.tabularFigures()],
                height: 1.15,
              ),
            ),
          ],
        ],
      ),
    );

    if (onTap == null) return pill;
    return KomaPressScale(onTap: onTap!, child: pill);
  }
}

/// Editorial Bangumi score badge with rating count and rank.
class KomaScoreBadge extends StatelessWidget {
  final double score;
  final int total;
  final int rank;
  final bool compact;

  const KomaScoreBadge({
    super.key,
    required this.score,
    this.total = 0,
    this.rank = 0,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    if (score <= 0) {
      return Text(
        '暂无评分',
        style: TextStyle(fontSize: 11, color: c.inkMuted),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.star_rounded,
          size: compact ? 13 : 15,
          color: c.amber,
        ),
        const SizedBox(width: 2.5),
        Text(
          score.toStringAsFixed(1),
          style: TextStyle(
            fontSize: compact ? 12.5 : 14,
            fontWeight: FontWeight.w800,
            color: c.amber,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        if (total > 0) ...[
          const SizedBox(width: 4),
          Text(
            '${formatCount(total)}人',
            style: TextStyle(
              fontSize: compact ? 10.5 : 11,
              color: c.inkMuted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
        if (rank > 0 && !compact) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
            decoration: BoxDecoration(
              color: c.accentSoft,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              '#$rank',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: c.accentDeep,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Circular user avatar with blur-up loading and fallback monogram.
class KomaAvatar extends StatelessWidget {
  final String url;
  final String name;
  final double size;
  final bool showBorder;

  const KomaAvatar({
    super.key,
    required this.url,
    required this.name,
    this.size = 38,
    this.showBorder = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final initial = name.isNotEmpty ? name.characters.first.toUpperCase() : 'M';
    final hasUrl = url.isNotEmpty;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: hasUrl ? c.surfaceSubtle : c.accentSoft,
      ),
      foregroundDecoration: BoxDecoration(
        shape: BoxShape.circle,
        border: showBorder
            ? Border.all(
                color: c.accent.withValues(alpha: 0.35),
                width: 1.2,
              )
            : Border.all(
                color: c.border.withValues(alpha: 0.65),
                width: 0.5,
              ),
      ),
      child: ClipOval(
        child: hasUrl
            ? BlurUpNetworkImage(
                url: url,
                width: size,
                height: size,
                fit: BoxFit.cover,
                fallbackIcon: Icons.person_rounded,
              )
            : Center(
                child: Text(
                  initial,
                  style: TextStyle(
                    fontSize: size * 0.42,
                    fontWeight: FontWeight.w700,
                    color: c.accentDeep,
                  ),
                ),
              ),
      ),
    );
  }
}

/// Lightweight Bangumi BBCode renderer supporting spoilers [mask], quotes,
/// bold/italic/strike, and clean text flow.
class BBCodeText extends StatefulWidget {
  final String text;
  final TextStyle? style;
  final int? maxLines;

  const BBCodeText(
    this.text, {
    super.key,
    this.style,
    this.maxLines,
  });

  @override
  State<BBCodeText> createState() => _BBCodeTextState();
}

class _BBCodeTextState extends State<BBCodeText> {
  bool _revealSpoilers = false;

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final base = widget.style ?? Theme.of(context).textTheme.bodyMedium!;
    final cleaned = widget.text
        .replaceAll(RegExp(r'\[img\].*?\[/img\]', dotAll: true), ' [图片] ')
        .replaceAllMapped(
          RegExp(r'\[url=([^\]]+)\](.*?)\[/url\]', dotAll: true),
          (m) => m.group(2) ?? '',
        )
        .replaceAllMapped(
          RegExp(r'\[url\](.*?)\[/url\]', dotAll: true),
          (m) => m.group(1) ?? '',
        )
        .replaceAllMapped(
          RegExp(r'\[quote\](.*?)\[/quote\]', dotAll: true),
          (m) => '「${m.group(1) ?? ''}」\n',
        )
        .replaceAll(RegExp(r'\[/?(size|color|align|code)[^\]]*\]'), '')
        .trim();

    final hasMask = cleaned.contains('[mask]');
    final spans = <InlineSpan>[];

    void addWithSmiles(String segment, {TextStyle? style}) {
      if (segment.isEmpty) return;
      final smileSize = ((base.fontSize ?? 13.5) * 1.48).clamp(18.0, 24.0);
      for (final part in BangumiSmiles.split(segment)) {
        if (part.isImage) {
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1.5),
                child: CachedNetworkImage(
                  cacheManager: KomaImageCacheManager.instance,
                  imageUrl: part.imageUrl!,
                  width: smileSize,
                  height: smileSize,
                  memCacheWidth: 96,
                  memCacheHeight: 96,
                  fit: BoxFit.contain,
                  fadeInDuration: const Duration(milliseconds: 90),
                  errorWidget: (_, _, _) => Text(
                    part.text,
                    style: style ?? base,
                  ),
                ),
              ),
            ),
          );
        } else if (part.text.isNotEmpty) {
          spans.add(TextSpan(text: part.text, style: style));
        }
      }
    }

    final tokenRe = RegExp(
      r'\[(b|i|s|mask)\](.*?)\[/\1\]',
      dotAll: true,
    );
    var cursor = 0;
    for (final m in tokenRe.allMatches(cleaned)) {
      if (m.start > cursor) {
        addWithSmiles(cleaned.substring(cursor, m.start));
      }
      final tag = m.group(1);
      final inner = m.group(2) ?? '';
      if (tag == 'b') {
        addWithSmiles(inner, style: const TextStyle(fontWeight: FontWeight.w700));
      } else if (tag == 'i') {
        addWithSmiles(inner, style: const TextStyle(fontStyle: FontStyle.italic));
      } else if (tag == 's') {
        addWithSmiles(
          inner,
          style: const TextStyle(decoration: TextDecoration.lineThrough),
        );
      } else if (tag == 'mask') {
        spans.add(
          TextSpan(
            text: _revealSpoilers ? inner : ' ▓▓ 防剧透遮罩(点击显示) ▓▓ ',
            style: TextStyle(
              backgroundColor: _revealSpoilers
                  ? c.accentSoft
                  : c.ink.withValues(alpha: 0.85),
              color: _revealSpoilers ? c.ink : c.ink.withValues(alpha: 0.0),
              fontSize: base.fontSize,
            ),
          ),
        );
      }
      cursor = m.end;
    }
    if (cursor < cleaned.length) {
      addWithSmiles(cleaned.substring(cursor));
    }

    final rich = Text.rich(
      TextSpan(style: base, children: spans),
      maxLines: widget.maxLines,
      overflow: widget.maxLines != null
          ? TextOverflow.ellipsis
          : TextOverflow.visible,
    );

    if (!hasMask) return rich;
    return GestureDetector(
      onTap: () => setState(() => _revealSpoilers = !_revealSpoilers),
      child: rich,
    );
  }
}

/// Smooth native-feeling slide + subtle fade route.
Route<T> komaRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    transitionDuration: const Duration(milliseconds: 300),
    reverseTransitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (context, animation, secondaryAnimation) => page,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: Tween<double>(begin: 0.0, end: 1.0).animate(curved),
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.05, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}

String formatRelativeTime(int unixSec) {
  if (unixSec <= 0) return '刚刚';
  final now = DateTime.now();
  final dt = DateTime.fromMillisecondsSinceEpoch(unixSec * 1000);
  final diff = now.difference(dt);
  if (diff.inSeconds < 45) return '刚刚';
  if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前';
  if (diff.inHours < 24) return '${diff.inHours}小时前';
  if (diff.inDays < 7) return '${diff.inDays}天前';
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  if (dt.year == now.year) return '$m-$d';
  return '${dt.year}-$m-$d';
}

String formatCount(int n) {
  if (n >= 10000) {
    return '${(n / 10000).toStringAsFixed(1)}万';
  }
  if (n >= 1000) {
    return '${(n / 1000).toStringAsFixed(1)}k';
  }
  return '$n';
}

/// Ultra-subtle ambient pastel aura backdrop at the top of pages for an
/// Apple Design Award editorial light-and-air aesthetic.
class KomaAmbientCanvas extends StatelessWidget {
  final Widget child;
  final Color? tint;

  const KomaAmbientCanvas({
    super.key,
    required this.child,
    this.tint,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final aura = tint ?? c.accent;
    return Stack(
      children: [
        Positioned.fill(child: ColoredBox(color: c.bg)),
        Positioned(
          top: -120,
          left: -60,
          right: -60,
          height: 320,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0.0, -0.3),
                  radius: 0.95,
                  colors: [
                    aura.withValues(alpha: c.isDark ? 0.14 : 0.11),
                    c.epBlue.withValues(alpha: c.isDark ? 0.05 : 0.04),
                    c.bg.withValues(alpha: 0.0),
                  ],
                  stops: const [0.0, 0.55, 1.0],
                ),
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// Adaptive surface container honoring the user's chosen material preference:
/// Frosted glass (default, calm & crisp), Solid pure surface, Light mist, or Liquid glass.
class KomaGlass extends StatelessWidget {
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final double? sigma;
  final Color? tint;

  const KomaGlass({
    super.key,
    required this.child,
    this.radius = 22,
    this.padding,
    this.sigma,
    this.tint,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final style = c.surfaceStyle;
    final effectiveSigma = style == KomaSurfaceStyle.solid
        ? 0.0
        : (sigma != null
            ? (sigma! * (style.blurSigma / 22.0)).clamp(0.0, style.blurSigma)
            : style.blurSigma);

    final fillColor = tint ??
        (style == KomaSurfaceStyle.solid ? c.surface : c.glassFill);
    final borderColor = switch (style) {
      KomaSurfaceStyle.liquid => c.isDark
          ? Colors.white.withValues(alpha: 0.14)
          : Colors.white.withValues(alpha: 0.92),
      KomaSurfaceStyle.solid => c.border,
      KomaSurfaceStyle.frosted || KomaSurfaceStyle.mist => c.isDark
          ? Colors.white.withValues(alpha: 0.08)
          : c.border.withValues(alpha: 0.85),
    };
    final shadowAlpha = switch (style) {
      KomaSurfaceStyle.solid => c.isDark ? 0.24 : 0.055,
      KomaSurfaceStyle.liquid => c.isDark ? 0.36 : 0.085,
      KomaSurfaceStyle.frosted || KomaSurfaceStyle.mist =>
        c.isDark ? 0.28 : 0.055,
    };

    final decorated = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: borderColor,
          width: style.strongRim ? 1.0 : 0.75,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: shadowAlpha),
            blurRadius: style.strongRim ? 24 : 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: child,
    );

    if (effectiveSigma < 0.5) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: decorated,
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: effectiveSigma,
          sigmaY: effectiveSigma,
        ),
        child: decorated,
      ),
    );
  }
}

/// Editorial section title with optional subtle badge and trailing action.
class KomaSectionHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  const KomaSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(20, 18, 20, 10),
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.25,
                      ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: c.inkMuted,
                        ),
                  ),
                ],
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Smooth staggered fade+slide entrance for list cards so screens feel alive & airy.
class KomaFadeSlideIn extends StatefulWidget {
  final Widget child;
  final int index;
  final Duration duration;

  const KomaFadeSlideIn({
    super.key,
    required this.child,
    this.index = 0,
    this.duration = const Duration(milliseconds: 380),
  });

  @override
  State<KomaFadeSlideIn> createState() => _KomaFadeSlideInState();
}

class _KomaFadeSlideInState extends State<KomaFadeSlideIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _opacity;
  late final Animation<Offset> _offset;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: widget.duration);
    final curved = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    _opacity = Tween<double>(begin: 0.0, end: 1.0).animate(curved);
    _offset = Tween<Offset>(
      begin: const Offset(0, 0.045),
      end: Offset.zero,
    ).animate(curved);

    final delayMs = (widget.index * 36).clamp(0, 220);
    if (delayMs == 0) {
      _ctrl.forward();
    } else {
      Future.delayed(Duration(milliseconds: delayMs), () {
        if (mounted) _ctrl.forward();
      });
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: SlideTransition(position: _offset, child: widget.child),
    );
  }
}

/// Delicate frosted pill button for app bars & quick actions.
class KomaIconPill extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;
  final Color? iconColor;
  final bool highlighted;
  final int badgeCount;

  const KomaIconPill({
    super.key,
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.iconColor,
    this.highlighted = false,
    this.badgeCount = 0,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final btn = KomaPressScale(
      onTap: onTap,
      haptic: true,
      scaleDown: 0.92,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: highlighted ? c.accentSoft : c.surface,
              shape: BoxShape.circle,
              border: Border.all(
                color: highlighted
                    ? c.accent.withValues(alpha: 0.35)
                    : c.border,
                width: 0.8,
              ),
            ),
            alignment: Alignment.center,
            child: Icon(
              icon,
              size: 18,
              color: iconColor ?? (highlighted ? c.accentDeep : c.ink),
            ),
          ),
          if (badgeCount > 0)
            Positioned(
              top: -2,
              right: -2,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1),
                decoration: BoxDecoration(
                  color: c.accent,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: c.bg, width: 1.4),
                ),
                child: Text(
                  badgeCount > 99 ? '99+' : '$badgeCount',
                  style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    if (tooltip != null) return Tooltip(message: tooltip!, child: btn);
    return btn;
  }
}

/// Smooth animated rolling tabular integer counter for Apple Design Award KPI motion.
class KomaRollingInt extends StatelessWidget {
  final int value;
  final TextStyle? style;
  final String suffix;
  final Duration duration;

  const KomaRollingInt({
    super.key,
    required this.value,
    this.style,
    this.suffix = '',
    this.duration = const Duration(milliseconds: 520),
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: value.toDouble()),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (context, animated, _) {
        return Text(
          '${animated.round()}$suffix',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: (style ?? const TextStyle()).copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        );
      },
    );
  }
}

/// Smooth animated rolling decimal number (e.g. Bangumi mean score / σ).
class KomaRollingDouble extends StatelessWidget {
  final double value;
  final int fractionDigits;
  final String emptyText;
  final TextStyle? style;
  final Duration duration;

  const KomaRollingDouble({
    super.key,
    required this.value,
    this.fractionDigits = 2,
    this.emptyText = '—',
    this.style,
    this.duration = const Duration(milliseconds: 560),
  });

  @override
  Widget build(BuildContext context) {
    if (value <= 0) {
      return Text(
        emptyText,
        maxLines: 1,
        style: (style ?? const TextStyle()).copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: value),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (context, animated, _) {
        return Text(
          animated.toStringAsFixed(fractionDigits),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: (style ?? const TextStyle()).copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        );
      },
    );
  }
}

/// Computes a safe non-zero popover anchor rect for iPad `UIActivityViewController`
/// share sheets so `share_plus` never throws or fails to present on tablets.
Rect? komaShareOrigin(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  if (box != null && box.hasSize && !box.size.isEmpty) {
    final origin = box.localToGlobal(Offset.zero);
    return origin & box.size;
  }
  final size = MediaQuery.maybeSizeOf(context);
  if (size != null && size.width > 0 && size.height > 0) {
    return Rect.fromCenter(
      center: Offset(size.width / 2, size.height / 2),
      width: 1,
      height: 1,
    );
  }
  return null;
}



