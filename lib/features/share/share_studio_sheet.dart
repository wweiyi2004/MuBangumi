import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/models/bangumi_models.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/widgets/koma_brand.dart';
import '../../core/widgets/koma_ui.dart';

enum _ShareMode {
  card('精美卡片', Icons.style_rounded),
  qrOnly('纯二维码', Icons.qr_code_2_rounded),
  cardWithQr('卡片+二维码', Icons.view_quilt_rounded),
  linkOnly('纯链接', Icons.link_rounded);

  final String label;
  final IconData icon;
  const _ShareMode(this.label, this.icon);
}

enum _CardStyle {
  sakuraPaper('樱粉纸感', Color(0xFFFFF8F9), Color(0xFF1F1B24), Color(0xFFF09199)),
  obsidian('深邃夜幕', Color(0xFF14151D), Color(0xFFF5F3FA), Color(0xFFF5A4AB)),
  softGlow('封面柔光', Color(0xFFF3F6FB), Color(0xFF1D2230), Color(0xFF4BA8D8));

  final String label;
  final Color bg;
  final Color fg;
  final Color accent;
  const _CardStyle(this.label, this.bg, this.fg, this.accent);
}

/// X-Style Editorial Subject Share Studio bottom sheet.
Future<void> showShareStudioSheet(
  BuildContext context,
  BgmSubject subject, {
  int? userScore,
  String? userComment,
}) {
  HapticFeedback.lightImpact();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _ShareStudioSheet(
      subject: subject,
      userScore: userScore,
      userComment: userComment,
    ),
  );
}

class _ShareStudioSheet extends StatefulWidget {
  final BgmSubject subject;
  final int? userScore;
  final String? userComment;

  const _ShareStudioSheet({
    required this.subject,
    this.userScore,
    this.userComment,
  });

  @override
  State<_ShareStudioSheet> createState() => _ShareStudioSheetState();
}

class _ShareStudioSheetState extends State<_ShareStudioSheet> {
  final GlobalKey _captureKey = GlobalKey();
  _ShareMode _mode = _ShareMode.cardWithQr;
  _CardStyle _style = _CardStyle.sakuraPaper;
  bool _exporting = false;

  String get _subjectUrl => 'https://bgm.tv/subject/${widget.subject.id}';

  String _buildShareText() {
    final s = widget.subject;
    final buf = StringBuffer();
    buf.write('「${s.displayName}」');
    if (s.subtitleName.isNotEmpty) buf.write(' (${s.subtitleName})');
    if (s.rating.score > 0) {
      buf.write('\nBangumi 评分 ${s.rating.score.toStringAsFixed(1)}');
      if (s.rating.rank > 0) buf.write(' · 全站 #${s.rating.rank}');
    }
    if (widget.userScore != null && widget.userScore! > 0) {
      buf.write(' · 我的评分 ★${widget.userScore}');
    }
    if (widget.userComment != null && widget.userComment!.trim().isNotEmpty) {
      buf.write('\n「${widget.userComment!.trim()}」');
    }
    buf.write('\n$_subjectUrl');
    return buf.toString();
  }

  Future<void> _sharePrimary() async {
    if (_exporting) return;
    HapticFeedback.lightImpact();

    final shareOrigin = komaShareOrigin(context);
    if (_mode == _ShareMode.linkOnly) {
      await SharePlus.instance.share(
        ShareParams(
          text: _buildShareText(),
          subject: widget.subject.displayName,
          sharePositionOrigin: shareOrigin,
        ),
      );
      return;
    }

    setState(() => _exporting = true);
    try {
      final boundary = _captureKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) return;
      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return;

      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/mubangumi_share_${widget.subject.id}_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(byteData.buffer.asUint8List(), flush: true);

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          text: _buildShareText(),
          subject: '${widget.subject.displayName} · 沐番分享卡片',
          sharePositionOrigin: shareOrigin,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('卡片导出失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _copyLink() async {
    HapticFeedback.lightImpact();
    await Clipboard.setData(ClipboardData(text: _subjectUrl));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已复制条目链接：$_subjectUrl')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.90,
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: Container(
            decoration: BoxDecoration(
              color: c.surface.withValues(alpha: c.isDark ? 0.96 : 0.97),
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(28)),
              border: Border(top: BorderSide(color: c.border, width: 0.8)),
            ),
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
                child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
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
                  const SizedBox(height: 12),

                  // Header
                  Row(
                    children: [
                      const KomaLogo(size: 24, showShadow: false),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '分享工作室',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                      ),
                      KomaIconPill(
                        icon: Icons.close_rounded,
                        onTap: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // 4 Mode Pills
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: _ShareMode.values.map((m) {
                        final selected = m == _mode;
                        return Padding(
                          padding: const EdgeInsets.only(right: 7),
                          child: KomaPressScale(
                            scaleDown: 0.94,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _mode = m);
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 6.5,
                              ),
                              decoration: BoxDecoration(
                                color: selected ? c.accent : c.surfaceSubtle,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: selected ? c.accent : c.border,
                                  width: 0.7,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    m.icon,
                                    size: 13.5,
                                    color: selected
                                        ? Colors.white
                                        : c.inkSecondary,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    m.label,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: selected
                                          ? Colors.white
                                          : c.inkSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),

                  // 3 Card Aesthetics Selector (hidden in pure link mode)
                  if (_mode != _ShareMode.linkOnly) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Text(
                          '画布质感',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: c.inkMuted,
                          ),
                        ),
                        const SizedBox(width: 10),
                        ..._CardStyle.values.map((st) {
                          final active = st == _style;
                          return Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: KomaPressScale(
                              scaleDown: 0.94,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => _style = st);
                              },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 4.5,
                                ),
                                decoration: BoxDecoration(
                                  color: active
                                      ? c.accentSoft
                                      : c.surfaceSubtle,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: active ? c.accent : c.border,
                                    width: active ? 1.1 : 0.7,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 11,
                                      height: 11,
                                      decoration: BoxDecoration(
                                        color: st.bg,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: st.accent,
                                          width: 1.5,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      st.label,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: active
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: active
                                            ? c.accentDeep
                                            : c.inkSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }),
                      ],
                    ),
                  ],

                  const SizedBox(height: 14),

                  // Live Capturable Preview Canvas
                  Center(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 240),
                      switchInCurve: Curves.easeOutCubic,
                      child: RepaintBoundary(
                        key: _captureKey,
                        child: KeyedSubtree(
                          key: ValueKey('${_mode.name}_${_style.name}'),
                          child: _buildPreviewCard(c),
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Bottom Actions
                  Row(
                    children: [
                      Expanded(
                        child: KomaPressScale(
                          haptic: true,
                          onTap: _sharePrimary,
                          child: Container(
                            height: 46,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [c.accent, c.accentDeep],
                              ),
                              borderRadius: BorderRadius.circular(999),
                              boxShadow: [
                                BoxShadow(
                                  color: c.accent.withValues(alpha: 0.30),
                                  blurRadius: 14,
                                  offset: const Offset(0, 5),
                                ),
                              ],
                            ),
                            alignment: Alignment.center,
                            child: _exporting
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        _mode == _ShareMode.linkOnly
                                            ? Icons.send_rounded
                                            : Icons.ios_share_rounded,
                                        size: 16,
                                        color: Colors.white,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        _mode == _ShareMode.linkOnly
                                            ? '直接分享文本与链接'
                                            : '导出高清图片并分享',
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      KomaPressScale(
                        haptic: true,
                        onTap: _copyLink,
                        child: Container(
                          height: 46,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          decoration: BoxDecoration(
                            color: c.surfaceSubtle,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: c.border, width: 0.8),
                          ),
                          alignment: Alignment.center,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.link_rounded, size: 16, color: c.ink),
                              const SizedBox(width: 5),
                              Text(
                                '复制链接',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: c.ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }

  Widget _buildPreviewCard(KomaColors c) {
    return switch (_mode) {
      _ShareMode.card => _buildPosterCard(includeQr: false),
      _ShareMode.cardWithQr => _buildPosterCard(includeQr: true),
      _ShareMode.qrOnly => _buildQrOnlyCard(),
      _ShareMode.linkOnly => _buildLinkPreviewCard(c),
    };
  }

  BoxDecoration _cardShellDecoration() {
    final isDarkCard = _style == _CardStyle.obsidian;
    final gradientColors = switch (_style) {
      _CardStyle.sakuraPaper => const [Color(0xFFFFFFFF), Color(0xFFFFF4F6)],
      _CardStyle.obsidian => const [Color(0xFF1D1E29), Color(0xFF12121A)],
      _CardStyle.softGlow => const [Color(0xFFF6F9FF), Color(0xFFFCEFF5)],
    };
    return BoxDecoration(
      borderRadius: BorderRadius.circular(24),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: gradientColors,
      ),
      border: Border.all(
        color: _style.accent.withValues(alpha: isDarkCard ? 0.28 : 0.24),
        width: 1.0,
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: isDarkCard ? 0.34 : 0.08),
          blurRadius: 24,
          offset: const Offset(0, 10),
        ),
      ],
    );
  }

  Widget _buildPosterCard({required bool includeQr}) {
    final s = widget.subject;
    final isDarkCard = _style == _CardStyle.obsidian;
    final fg = _style.fg;
    final muted = fg.withValues(alpha: 0.58);
    final subtleBg =
        isDarkCard ? Colors.white.withValues(alpha: 0.07) : Colors.black.withValues(alpha: 0.04);
    final hairline = fg.withValues(alpha: 0.10);

    final tags = <String>{
      ...s.metaTags.take(4),
      if (s.metaTags.length < 3) ...s.tags.map((t) => t.name).take(3),
    }.take(4).toList();

    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 360),
      decoration: _cardShellDecoration(),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Cover + Editorial Metadata Row
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 96,
                  height: 136,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: hairline, width: 0.8),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.16),
                        blurRadius: 14,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: BlurUpNetworkImage(
                    url: s.images.card,
                    width: 96,
                    height: 136,
                    fit: BoxFit.cover,
                    blurTransition: false,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Type + Airdate micro-pills
                      Wrap(
                        spacing: 5,
                        runSpacing: 4,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: _style.accent.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              s.subjectType.label,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: _style.accent,
                              ),
                            ),
                          ),
                          if (s.airdate.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: subtleBg,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                s.airdate,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: muted,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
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
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          color: fg,
                          height: 1.24,
                          letterSpacing: -0.3,
                        ),
                      ),
                      if (s.subtitleName.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          s.subtitleName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: muted),
                        ),
                      ],
                      const SizedBox(height: 10),
                      // Big tabular Bangumi score + count + rank
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            s.rating.score > 0
                                ? s.rating.score.toStringAsFixed(1)
                                : '—',
                            style: const TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFFEFA124),
                              height: 1.0,
                              letterSpacing: -0.8,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(width: 6),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (s.rating.rank > 0)
                                Text(
                                  'Rank #${s.rating.rank}',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: _style.accent,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              if (s.rating.total > 0)
                                Text(
                                  '${formatCount(s.rating.total)} 人评分',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: muted,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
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

            if (tags.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: tags
                    .map(
                      (t) => Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: subtleBg,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: hairline, width: 0.6),
                        ),
                        child: Text(
                          t,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: fg.withValues(alpha: 0.8),
                          ),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ],

            // Optional personal rating & short review quote
            if ((widget.userScore != null && widget.userScore! > 0) ||
                (widget.userComment != null &&
                    widget.userComment!.trim().isNotEmpty)) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: subtleBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: hairline, width: 0.6),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.userScore != null && widget.userScore! > 0)
                      Row(
                        children: [
                          Text(
                            '我的评价',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: muted,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.star_rounded,
                            size: 13,
                            color: _style.accent,
                          ),
                          const SizedBox(width: 2),
                          Text(
                            '${widget.userScore} / 10',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: _style.accent,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    if (widget.userComment != null &&
                        widget.userComment!.trim().isNotEmpty) ...[
                      if (widget.userScore != null && widget.userScore! > 0)
                        const SizedBox(height: 4),
                      Text(
                        '「${widget.userComment!.trim()}」',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: fg.withValues(alpha: 0.88),
                          height: 1.4,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],

            Padding(
              padding: const EdgeInsets.symmetric(vertical: 13),
              child: Divider(height: 0.7, color: hairline),
            ),

            // Footer: either classic editorial bar OR ticket QR paired block
            if (includeQr)
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const KomaLogo(size: 19, showShadow: false),
                            const SizedBox(width: 6),
                            Text(
                              '沐番 · MuBangumi',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: fg,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          '扫码查看条目详情与全站吐槽',
                          style: TextStyle(
                            fontSize: 11,
                            color: muted,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'bgm.tv/subject/${s.id}',
                          style: TextStyle(
                            fontSize: 10,
                            color: _style.accent,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: hairline, width: 0.7),
                    ),
                    child: QrImageView(
                      data: _subjectUrl,
                      version: QrVersions.auto,
                      size: 68,
                      padding: EdgeInsets.zero,
                      backgroundColor: Colors.white,
                      eyeStyle: QrEyeStyle(
                        eyeShape: QrEyeShape.circle,
                        color: _style.accent,
                      ),
                      dataModuleStyle: const QrDataModuleStyle(
                        dataModuleShape: QrDataModuleShape.circle,
                        color: Color(0xFF1F1B26),
                      ),
                    ),
                  ),
                ],
              )
            else
              Row(
                children: [
                  const KomaLogo(size: 18, showShadow: false),
                  const SizedBox(width: 6),
                  Text(
                    '沐番 · MuBangumi',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: fg,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    'bgm.tv/subject/${s.id}',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildQrOnlyCard() {
    final s = widget.subject;
    final fg = _style.fg;
    final muted = fg.withValues(alpha: 0.6);

    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 320),
      decoration: _cardShellDecoration(),
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const KomaLogo(size: 20, showShadow: false),
              const SizedBox(width: 7),
              Text(
                'MuBangumi · 条目二维码',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: fg,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                QrImageView(
                  data: _subjectUrl,
                  version: QrVersions.auto,
                  size: 182,
                  padding: EdgeInsets.zero,
                  errorCorrectionLevel: QrErrorCorrectLevel.H,
                  backgroundColor: Colors.white,
                  eyeStyle: QrEyeStyle(
                    eyeShape: QrEyeShape.circle,
                    color: _style.accent,
                  ),
                  dataModuleStyle: const QrDataModuleStyle(
                    dataModuleShape: QrDataModuleShape.circle,
                    color: Color(0xFF1F1B26),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: const KomaLogo(size: 28, showShadow: false),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            s.displayName,
            maxLines: 2,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: fg,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            s.rating.score > 0
                ? 'Bangumi ★ ${s.rating.score.toStringAsFixed(1)} · 扫一扫直达条目'
                : '扫一扫直达 Bangumi 条目',
            style: TextStyle(
              fontSize: 11.5,
              color: muted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLinkPreviewCard(KomaColors c) {
    return KomaCard(
      padding: const EdgeInsets.all(16),
      radius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.format_quote_rounded, size: 18, color: c.accentDeep),
              const SizedBox(width: 6),
              Text(
                '将分享的文本预览',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: c.inkSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SelectableText(
            _buildShareText(),
            style: TextStyle(
              fontSize: 13.5,
              color: c.ink,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}
