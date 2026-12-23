import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/models/bangumi_models.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/theme/settings_provider.dart';
import '../../core/widgets/koma_brand.dart';
import '../../core/widgets/koma_ui.dart';

enum _QrCardTheme {
  sakuraPaper(0, '樱粉纸感', Color(0xFFF09199)),
  deepNight(1, '深邃夜幕', Color(0xFF28263A)),
  skyGlass(2, '晴空玻璃', Color(0xFF4BA8D8)),
  matchaWashi(3, '抹茶和纸', Color(0xFF4FB89A)),
  twilightWisteria(4, '暮光紫藤', Color(0xFF9C84DE));

  final int slotIndex;
  final String label;
  final Color swatch;
  const _QrCardTheme(this.slotIndex, this.label, this.swatch);

  static _QrCardTheme fromIndex(int index) {
    for (final t in values) {
      if (t.slotIndex == index) return t;
    }
    return sakuraPaper;
  }
}

class _QrThemePalette {
  final List<Color> gradient;
  final Color auraPrimary;
  final Color auraSecondary;
  final Color border;
  final Color ink;
  final Color inkSecondary;
  final Color inkMuted;
  final Color accent;
  final Color accentSoft;
  final Color panelBg;
  final Color panelBorder;
  final Color qrEye;
  final Color qrDots;
  final Color shadow;
  final bool hasTextShadow;

  const _QrThemePalette({
    required this.gradient,
    required this.auraPrimary,
    required this.auraSecondary,
    required this.border,
    required this.ink,
    required this.inkSecondary,
    required this.inkMuted,
    required this.accent,
    required this.accentSoft,
    required this.panelBg,
    required this.panelBorder,
    required this.qrEye,
    required this.qrDots,
    required this.shadow,
    this.hasTextShadow = false,
  });

  List<Shadow>? get textShadows => hasTextShadow
      ? const [
          Shadow(
            color: Color(0x88000000),
            blurRadius: 8,
            offset: Offset(0, 1),
          ),
        ]
      : null;

  factory _QrThemePalette.customPhoto() {
    return _QrThemePalette(
      gradient: const [
        Color(0xFF211E2D),
        Color(0xFF171522),
        Color(0xFF11101B),
      ],
      auraPrimary: Colors.transparent,
      auraSecondary: Colors.transparent,
      border: Colors.white.withValues(alpha: 0.26),
      ink: Colors.white,
      inkSecondary: Colors.white.withValues(alpha: 0.90),
      inkMuted: Colors.white.withValues(alpha: 0.74),
      accent: const Color(0xFFFFB2BA),
      accentSoft: Colors.black.withValues(alpha: 0.36),
      panelBg: Colors.black.withValues(alpha: 0.34),
      panelBorder: Colors.white.withValues(alpha: 0.20),
      qrEye: const Color(0xFFD96B78),
      qrDots: const Color(0xFF1B1726),
      shadow: Colors.black.withValues(alpha: 0.56),
      hasTextShadow: true,
    );
  }

  factory _QrThemePalette.from(_QrCardTheme theme) {
    return switch (theme) {
      _QrCardTheme.sakuraPaper => _QrThemePalette(
          gradient: const [
            Color(0xFFFFFFFF),
            Color(0xFFFFF6F8),
            Color(0xFFFDECEF),
          ],
          auraPrimary: const Color(0xFFF09199).withValues(alpha: 0.22),
          auraSecondary: const Color(0xFF4BA8D8).withValues(alpha: 0.08),
          border: const Color(0xFFF09199).withValues(alpha: 0.30),
          ink: const Color(0xFF1D1821),
          inkSecondary: const Color(0xFF534857),
          inkMuted: const Color(0xFF8C7E91),
          accent: const Color(0xFFD96B78),
          accentSoft: const Color(0xFFF09199).withValues(alpha: 0.14),
          panelBg: Colors.white.withValues(alpha: 0.78),
          panelBorder: const Color(0xFFF09199).withValues(alpha: 0.18),
          qrEye: const Color(0xFFD96B78),
          qrDots: const Color(0xFF1F1A26),
          shadow: const Color(0xFFD96B78).withValues(alpha: 0.22),
        ),
      _QrCardTheme.deepNight => _QrThemePalette(
          gradient: const [
            Color(0xFF211F2F),
            Color(0xFF151420),
            Color(0xFF0F0F18),
          ],
          auraPrimary: const Color(0xFFF5A4AB).withValues(alpha: 0.24),
          auraSecondary: const Color(0xFF9C84DE).withValues(alpha: 0.16),
          border: Colors.white.withValues(alpha: 0.15),
          ink: const Color(0xFFF6F4FA),
          inkSecondary: const Color(0xFFC5BECF),
          inkMuted: const Color(0xFF8C859A),
          accent: const Color(0xFFF5A4AB),
          accentSoft: const Color(0xFFF5A4AB).withValues(alpha: 0.16),
          panelBg: Colors.white.withValues(alpha: 0.065),
          panelBorder: Colors.white.withValues(alpha: 0.11),
          qrEye: const Color(0xFFD96B78),
          qrDots: const Color(0xFF171522),
          shadow: Colors.black.withValues(alpha: 0.56),
        ),
      _QrCardTheme.skyGlass => _QrThemePalette(
          gradient: const [
            Color(0xFFFAFDFF),
            Color(0xFFEEF7FE),
            Color(0xFFE3F2FD),
          ],
          auraPrimary: const Color(0xFF4BA8D8).withValues(alpha: 0.24),
          auraSecondary: const Color(0xFF4FB89A).withValues(alpha: 0.11),
          border: const Color(0xFF4BA8D8).withValues(alpha: 0.30),
          ink: const Color(0xFF132433),
          inkSecondary: const Color(0xFF435B70),
          inkMuted: const Color(0xFF7B93A8),
          accent: const Color(0xFF2B82B5),
          accentSoft: const Color(0xFF4BA8D8).withValues(alpha: 0.14),
          panelBg: Colors.white.withValues(alpha: 0.76),
          panelBorder: const Color(0xFF4BA8D8).withValues(alpha: 0.20),
          qrEye: const Color(0xFF2B82B5),
          qrDots: const Color(0xFF142535),
          shadow: const Color(0xFF4BA8D8).withValues(alpha: 0.22),
        ),
      _QrCardTheme.matchaWashi => _QrThemePalette(
          gradient: const [
            Color(0xFFFAFEFC),
            Color(0xFFEEF9F4),
            Color(0xFFE1F3EB),
          ],
          auraPrimary: const Color(0xFF4FB89A).withValues(alpha: 0.24),
          auraSecondary: const Color(0xFFEFA124).withValues(alpha: 0.09),
          border: const Color(0xFF4FB89A).withValues(alpha: 0.30),
          ink: const Color(0xFF132620),
          inkSecondary: const Color(0xFF3E5F54),
          inkMuted: const Color(0xFF75968B),
          accent: const Color(0xFF2D8D72),
          accentSoft: const Color(0xFF4FB89A).withValues(alpha: 0.14),
          panelBg: Colors.white.withValues(alpha: 0.78),
          panelBorder: const Color(0xFF4FB89A).withValues(alpha: 0.20),
          qrEye: const Color(0xFF2D8D72),
          qrDots: const Color(0xFF152923),
          shadow: const Color(0xFF349378).withValues(alpha: 0.22),
        ),
      _QrCardTheme.twilightWisteria => _QrThemePalette(
          gradient: const [
            Color(0xFF2B2246),
            Color(0xFF1D1833),
            Color(0xFF151226),
          ],
          auraPrimary: const Color(0xFFB39FF0).withValues(alpha: 0.28),
          auraSecondary: const Color(0xFFF09199).withValues(alpha: 0.18),
          border: const Color(0xFFC7B6FA).withValues(alpha: 0.22),
          ink: const Color(0xFFF7F5FD),
          inkSecondary: const Color(0xFFCFC7E3),
          inkMuted: const Color(0xFF9A90B6),
          accent: const Color(0xFFC4B2FA),
          accentSoft: const Color(0xFFB39FF0).withValues(alpha: 0.18),
          panelBg: Colors.white.withValues(alpha: 0.08),
          panelBorder: const Color(0xFFC7B6FA).withValues(alpha: 0.16),
          qrEye: const Color(0xFF7B62C4),
          qrDots: const Color(0xFF1A152B),
          shadow: const Color(0xFF140D28).withValues(alpha: 0.56),
        ),
    };
  }
}

/// Displays Koma's Shareable Personal Profile Info Card Studio
/// with 5 built-in canvases + custom gallery background (dim/blur sliders),
/// custom motto, visibility toggles, Add-Friend QR code, and 3x HD PNG export.
Future<void> showUserQrDialog(BuildContext context, BgmUser user) {
  HapticFeedback.lightImpact();
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '个人二维码名片',
    barrierColor: Colors.black.withValues(alpha: 0.54),
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (context, _, _) => _UserQrDialog(user: user),
    transitionBuilder: (context, anim, _, child) {
      final curved = CurvedAnimation(
        parent: anim,
        curve: Curves.easeOutBack,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _UserQrDialog extends ConsumerStatefulWidget {
  final BgmUser user;
  const _UserQrDialog({required this.user});

  @override
  ConsumerState<_UserQrDialog> createState() => _UserQrDialogState();
}

class _UserQrDialogState extends ConsumerState<_UserQrDialog> {
  static const _customPhotoSlot = 5;

  final GlobalKey _cardKey = GlobalKey();
  late final TextEditingController _mottoCtrl;
  Timer? _mottoDebounce;

  bool _exporting = false;
  bool _pickingPhoto = false;
  bool _showCustomizer = false;
  double? _liveDim;
  double? _liveBlur;

  @override
  void initState() {
    super.initState();
    final initialMotto = ref.read(settingsProvider).profileCard.customMotto;
    _mottoCtrl = TextEditingController(text: initialMotto);
  }

  @override
  void dispose() {
    _mottoDebounce?.cancel();
    _mottoCtrl.dispose();
    super.dispose();
  }

  static String _cleanBioSnippet(String raw) {
    return raw
        .replaceAll(RegExp(r'\[img\].*?\[/img\]', dotAll: true), '')
        .replaceAllMapped(
          RegExp(r'\[url=[^\]]+\](.*?)\[/url\]', dotAll: true),
          (m) => m.group(1) ?? '',
        )
        .replaceAll(RegExp(r'\[/?[^\]]+\]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  void _onMottoChanged(String value) {
    setState(() {});
    _mottoDebounce?.cancel();
    _mottoDebounce = Timer(const Duration(milliseconds: 260), () {
      if (!mounted) return;
      ref
          .read(settingsProvider.notifier)
          .updateProfileCard(customMotto: value.trim());
    });
  }

  Future<void> _flushMottoIfPending() async {
    if (_mottoDebounce?.isActive ?? false) {
      _mottoDebounce?.cancel();
      await ref
          .read(settingsProvider.notifier)
          .updateProfileCard(customMotto: _mottoCtrl.text.trim());
    }
  }

  Future<void> _pickCustomBackground() async {
    if (_pickingPhoto) return;
    HapticFeedback.lightImpact();
    setState(() => _pickingPhoto = true);
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2048,
        imageQuality: 92,
      );
      if (picked == null) return;
      final ok = await ref
          .read(settingsProvider.notifier)
          .setCustomCardBackground(picked.path);
      if (!mounted) return;
      if (ok) {
        setState(() => _showCustomizer = true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已应用自定义相册背景，可按需微调暗度与柔焦')),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('图片读取失败，请重新选择')),
        );
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法打开相册，请检查相册权限后重试')),
      );
    } finally {
      if (mounted) setState(() => _pickingPhoto = false);
    }
  }

  Future<void> _removeCustomBackground() async {
    HapticFeedback.lightImpact();
    setState(() {
      _liveDim = null;
      _liveBlur = null;
    });
    await ref.read(settingsProvider.notifier).clearCustomCardBackground();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已移除自定义名片背景')),
    );
  }

  Future<void> _shareQrImage() async {
    if (_exporting) return;
    HapticFeedback.lightImpact();
    FocusManager.instance.primaryFocus?.unfocus();
    await _flushMottoIfPending();
    setState(() => _exporting = true);
    try {
      final boundary =
          _cardKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return;
      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return;

      final bytes = byteData.buffer.asUint8List();
      final dir = await getTemporaryDirectory();
      final safeHandle = widget.user.handle
          .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final file = File(
        '${dir.path}/mubangumi_card_${safeHandle}_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(bytes, flush: true);

      final shareOrigin = mounted ? komaShareOrigin(context) : null;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          text:
              '用 MuBangumi 扫一扫查看 ${widget.user.nickname} (@${widget.user.handle}) 的 Bangumi 主页并加为好友：${widget.user.profileUrl}',
          subject: '${widget.user.nickname} · 沐番个人名片',
          sharePositionOrigin: shareOrigin,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('名片导出失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _copyLink() async {
    HapticFeedback.lightImpact();
    await Clipboard.setData(ClipboardData(text: widget.user.profileUrl));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已复制主页链接：${widget.user.profileUrl}')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final settings = ref.watch(settingsProvider);
    final cardCfg = settings.profileCard;
    final notifier = ref.read(settingsProvider.notifier);
    final user = widget.user;

    final isCustomPhotoActive = cardCfg.themeIndex == _customPhotoSlot &&
        cardCfg.hasCustomBg &&
        !kIsWeb;
    final builtInTheme = _QrCardTheme.fromIndex(cardCfg.themeIndex);
    final p = isCustomPhotoActive
        ? _QrThemePalette.customPhoto()
        : _QrThemePalette.from(builtInTheme);

    final effectiveDim = (_liveDim ?? cardCfg.bgDim).clamp(0.0, 0.72);
    final effectiveBlur = (_liveBlur ?? cardCfg.bgBlur).clamp(0.0, 18.0);
    final customMottoText = _mottoCtrl.text.trim();

    final signText = user.sign.trim();
    final bioSnippet = _cleanBioSnippet(user.bio);
    final joinYear = user.joinedYear;

    // Smart quote / bio composition respecting customMotto & showBio
    final String? primaryQuote;
    final String? secondaryQuote;
    if (customMottoText.isNotEmpty) {
      primaryQuote = customMottoText;
      if (cardCfg.showBio) {
        final baseBio = signText.isNotEmpty ? signText : bioSnippet;
        secondaryQuote =
            baseBio.isNotEmpty && baseBio != customMottoText ? baseBio : null;
      } else {
        secondaryQuote = null;
      }
    } else if (cardCfg.showBio) {
      primaryQuote = signText.isNotEmpty
          ? signText
          : (bioSnippet.isNotEmpty
              ? bioSnippet
              : '沐光追番，折影成诗 · Bangumi.tv');
      secondaryQuote =
          signText.isNotEmpty && bioSnippet.isNotEmpty && bioSnippet != signText
              ? bioSnippet
              : null;
    } else {
      primaryQuote = null;
      secondaryQuote = null;
    }

    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final qrSize = screenWidth < 375 ? 160.0 : 172.0;

    final dialogBody = PopScope(
      onPopInvokedWithResult: (_, _) {
        _flushMottoIfPending();
      },
      child: SafeArea(
        child: Center(
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            16,
            14,
            16,
            16 + viewInsetsBottom,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 356),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 1. Horizontally scrollable 6-style background selector
                  _buildThemeSwitcher(
                    cardCfg: cardCfg,
                    notifier: notifier,
                  ),

                  // Crisp swap/remove bar whenever Custom Photo slot is active
                  if (isCustomPhotoActive) ...[
                    const SizedBox(height: 8),
                    _buildCustomPhotoQuickBar(),
                  ],

                  const SizedBox(height: 11),

                  // 2. Capturable Museum-Grade Profile Info Card + Add-Friend QR
                  RepaintBoundary(
                    key: _cardKey,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 280),
                      curve: Curves.easeOutCubic,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(28),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: p.gradient,
                        ),
                        border: Border.all(color: p.border, width: 1.0),
                        boxShadow: [
                          BoxShadow(
                            color: p.shadow,
                            blurRadius: 32,
                            offset: const Offset(0, 14),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        children: [
                          // Custom Gallery Photo Background + Live Blur + Readability Scrim
                          if (isCustomPhotoActive) ...[
                            Positioned.fill(
                              child: ClipRect(
                                child: effectiveBlur > 0.05
                                    ? ImageFiltered(
                                        imageFilter: ui.ImageFilter.blur(
                                          sigmaX: effectiveBlur,
                                          sigmaY: effectiveBlur,
                                          tileMode: TileMode.mirror,
                                        ),
                                        child: Image.file(
                                          File(cardCfg.customBgPath!),
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, _, _) =>
                                              const SizedBox.shrink(),
                                        ),
                                      )
                                    : Image.file(
                                        File(cardCfg.customBgPath!),
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, _, _) =>
                                            const SizedBox.shrink(),
                                      ),
                              ),
                            ),
                            Positioned.fill(
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.black.withValues(
                                          alpha: (effectiveDim * 1.05 + 0.06)
                                              .clamp(0.0, 0.84),
                                        ),
                                        Colors.black.withValues(
                                          alpha: effectiveDim.clamp(0.0, 0.72),
                                        ),
                                        Colors.black.withValues(
                                          alpha: (effectiveDim * 1.12 + 0.09)
                                              .clamp(0.0, 0.88),
                                        ),
                                      ],
                                      stops: const [0.0, 0.48, 1.0],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ] else ...[
                            // Top-right radial ambient aura for built-in canvases
                            Positioned(
                              top: -54,
                              right: -46,
                              width: 176,
                              height: 176,
                              child: IgnorePointer(
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 280),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: RadialGradient(
                                      colors: [
                                        p.auraPrimary,
                                        p.auraPrimary.withValues(alpha: 0.0),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            // Bottom-left gentle counter aura
                            Positioned(
                              bottom: -64,
                              left: -48,
                              width: 164,
                              height: 164,
                              child: IgnorePointer(
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 280),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: RadialGradient(
                                      colors: [
                                        p.auraSecondary,
                                        p.auraSecondary.withValues(alpha: 0.0),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],

                          Padding(
                            padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                // Brand Top Strip
                                Row(
                                  children: [
                                    const KomaLogo(
                                      size: 22,
                                      showShadow: false,
                                    ),
                                    const SizedBox(width: 7),
                                    Text(
                                      '沐番 · MuBangumi',
                                      style: TextStyle(
                                        fontSize: 12.8,
                                        fontWeight: FontWeight.w800,
                                        color: p.ink,
                                        letterSpacing: -0.2,
                                        shadows: p.textShadows,
                                      ),
                                    ),
                                    const Spacer(),
                                    AnimatedContainer(
                                      duration:
                                          const Duration(milliseconds: 260),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: p.accentSoft,
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        border: Border.all(
                                          color: p.accent
                                              .withValues(alpha: 0.32),
                                          width: 0.6,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.person_add_alt_1_rounded,
                                            size: 11,
                                            color: p.accent,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            '扫码加好友 · 访主页',
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w700,
                                              color: p.accent,
                                              letterSpacing: 0.1,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),

                                const SizedBox(height: 14),

                                // Identity Block
                                Row(
                                  children: [
                                    KomaAvatar(
                                      url: user.avatar,
                                      name: user.nickname,
                                      size: 52,
                                      showBorder: true,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            user.nickname,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 17,
                                              fontWeight: FontWeight.w800,
                                              color: p.ink,
                                              letterSpacing: -0.35,
                                              height: 1.15,
                                              shadows: p.textShadows,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 4,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              Text(
                                                '@${user.handle}',
                                                style: TextStyle(
                                                  fontSize: 11.6,
                                                  fontWeight: FontWeight.w700,
                                                  color: p.accent,
                                                  shadows: p.textShadows,
                                                ),
                                              ),
                                              if (joinYear != null)
                                                Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 6.5,
                                                    vertical: 1.5,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: p.panelBg,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                      999,
                                                    ),
                                                    border: Border.all(
                                                      color: p.panelBorder,
                                                      width: 0.6,
                                                    ),
                                                  ),
                                                  child: Text(
                                                    '$joinYear年加入',
                                                    style: TextStyle(
                                                      fontSize: 9.5,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: p.inkMuted,
                                                      fontFeatures: const [
                                                        FontFeature
                                                            .tabularFigures(),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),

                                // Signature / Custom Motto Quote Box
                                if (primaryQuote != null) ...[
                                  const SizedBox(height: 11),
                                  AnimatedContainer(
                                    duration: const Duration(milliseconds: 260),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 11,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: p.panelBg,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: p.panelBorder,
                                        width: 0.7,
                                      ),
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Container(
                                          width: 2.5,
                                          height:
                                              secondaryQuote != null ? 30 : 16,
                                          margin: const EdgeInsets.only(top: 1),
                                          decoration: BoxDecoration(
                                            color: p.accent
                                                .withValues(alpha: 0.85),
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                primaryQuote,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 11.6,
                                                  fontWeight: FontWeight.w600,
                                                  color: p.ink,
                                                  height: 1.35,
                                                ),
                                              ),
                                              if (secondaryQuote != null) ...[
                                                const SizedBox(height: 3),
                                                Text(
                                                  secondaryQuote,
                                                  maxLines: 2,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 10.2,
                                                    color: p.inkMuted,
                                                    height: 1.3,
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

                                // Live Bangumi Stats Bento Strip
                                if (cardCfg.showStats) ...[
                                  const SizedBox(height: 9),
                                  AnimatedContainer(
                                    duration: const Duration(milliseconds: 260),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 8.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: p.panelBg,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: p.panelBorder,
                                        width: 0.7,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: _CardBentoStat(
                                            label: '看过番剧',
                                            value:
                                                '${user.stats.animeCollectCount}',
                                            valueColor: p.accent,
                                            labelColor: p.inkMuted,
                                          ),
                                        ),
                                        _CardStatDivider(color: p.panelBorder),
                                        Expanded(
                                          child: _CardBentoStat(
                                            label: '全站看过',
                                            value: '${user.stats.collectCount}',
                                            valueColor: p.ink,
                                            labelColor: p.inkMuted,
                                          ),
                                        ),
                                        _CardStatDivider(color: p.panelBorder),
                                        Expanded(
                                          child: _CardBentoStat(
                                            label: '在看',
                                            value: '${user.stats.doingCount}',
                                            valueColor: p.ink,
                                            labelColor: p.inkMuted,
                                          ),
                                        ),
                                        _CardStatDivider(color: p.panelBorder),
                                        Expanded(
                                          child: _CardBentoStat(
                                            label: '好友',
                                            value: '${user.stats.friendsCount}',
                                            valueColor: p.ink,
                                            labelColor: p.inkMuted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],

                                const SizedBox(height: 14),

                                // Crisp White-Matted Rounded-Module QR Code
                                Center(
                                  child: Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(
                                        color: isCustomPhotoActive
                                            ? Colors.white
                                                .withValues(alpha: 0.75)
                                            : p.panelBorder,
                                        width: 0.9,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: (isCustomPhotoActive
                                                  ? Colors.black
                                                  : p.accent)
                                              .withValues(alpha: 0.22),
                                          blurRadius: 18,
                                          offset: const Offset(0, 6),
                                        ),
                                      ],
                                    ),
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        QrImageView(
                                          data: user.komaQrUri,
                                          version: QrVersions.auto,
                                          size: qrSize,
                                          padding: EdgeInsets.zero,
                                          errorCorrectionLevel:
                                              QrErrorCorrectLevel.H,
                                          backgroundColor: Colors.white,
                                          eyeStyle: QrEyeStyle(
                                            eyeShape: QrEyeShape.circle,
                                            color: p.qrEye,
                                          ),
                                          dataModuleStyle: QrDataModuleStyle(
                                            dataModuleShape:
                                                QrDataModuleShape.circle,
                                            color: p.qrDots,
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.all(4.5),
                                          decoration: BoxDecoration(
                                            color: Colors.white,
                                            borderRadius:
                                                BorderRadius.circular(12),
                                            boxShadow: [
                                              BoxShadow(
                                                color: Colors.black
                                                    .withValues(alpha: 0.09),
                                                blurRadius: 8,
                                              ),
                                            ],
                                          ),
                                          child: const KomaLogo(
                                            size: 28,
                                            showShadow: false,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),

                                const SizedBox(height: 12),

                                // Footer CTA Caption
                                Text(
                                  '用 MuBangumi 扫一扫 · 查看主页并添加好友',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 11.6,
                                    fontWeight: FontWeight.w700,
                                    color: p.inkSecondary,
                                    shadows: p.textShadows,
                                  ),
                                ),
                                const SizedBox(height: 2.5),
                                Text(
                                  'bgm.tv/user/${user.handle}',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 10.2,
                                    color: p.inkMuted,
                                    shadows: p.textShadows,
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
                    ),
                  ),

                  const SizedBox(height: 11),

                  // 3. Sleek Collapsible "自定义背景与内容" Control Panel
                  _buildCollapsibleCustomizer(
                    c,
                    cardCfg: cardCfg,
                    notifier: notifier,
                    isCustomPhotoActive: isCustomPhotoActive,
                    effectiveDim: effectiveDim,
                    effectiveBlur: effectiveBlur,
                  ),

                  const SizedBox(height: 12),

                  // 4. Action Pills Row (Share 3x HD PNG + Copy Link)
                  Row(
                    children: [
                      Expanded(
                        child: KomaPressScale(
                          haptic: true,
                          onTap: _shareQrImage,
                          child: Container(
                            height: 44,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [c.accent, c.accentDeep],
                              ),
                              borderRadius: BorderRadius.circular(999),
                              boxShadow: [
                                BoxShadow(
                                  color: c.accent.withValues(alpha: 0.36),
                                  blurRadius: 16,
                                  offset: const Offset(0, 6),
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
                                : const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.ios_share_rounded,
                                        size: 16,
                                        color: Colors.white,
                                      ),
                                      SizedBox(width: 6),
                                      Text(
                                        '分享个人名片卡片',
                                        style: TextStyle(
                                          fontSize: 13,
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
                          height: 44,
                          padding: const EdgeInsets.symmetric(horizontal: 15),
                          decoration: BoxDecoration(
                            color: c.surface,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: c.border, width: 0.9),
                          ),
                          alignment: Alignment.center,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.link_rounded,
                                size: 16,
                                color: c.ink,
                              ),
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

                  const SizedBox(height: 11),

                  // 5. Dismiss Circle Pill
                  KomaPressScale(
                    haptic: true,
                    scaleDown: 0.9,
                    onTap: () => Navigator.of(context).pop(),
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.16),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.28),
                          width: 0.8,
                        ),
                      ),
                      child: const Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

    if (c.surfaceStyle == KomaSurfaceStyle.solid) {
      return dialogBody;
    }
    return BackdropFilter(
      filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
      child: dialogBody,
    );
  }

  Widget _buildThemeSwitcher({
    required ProfileCardCustomization cardCfg,
    required SettingsNotifier notifier,
  }) {
    final activeSlot = cardCfg.themeIndex == _customPhotoSlot &&
            cardCfg.hasCustomBg &&
            !kIsWeb
        ? _customPhotoSlot
        : _QrCardTheme.fromIndex(cardCfg.themeIndex).slotIndex;

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.36),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.20),
          width: 0.8,
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ..._QrCardTheme.values.map((t) {
              final selected = activeSlot == t.slotIndex;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (selected) return;
                  HapticFeedback.selectionClick();
                  notifier.updateProfileCard(themeIndex: t.slotIndex);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5.5,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? Colors.white.withValues(alpha: 0.95)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: t.swatch,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selected
                                ? Colors.black.withValues(alpha: 0.16)
                                : Colors.white.withValues(alpha: 0.68),
                            width: 0.8,
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        t.label,
                        style: TextStyle(
                          fontSize: 11.2,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected
                              ? const Color(0xFF1D1821)
                              : Colors.white.withValues(alpha: 0.88),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),

            // 6th slot: Custom Photo Gallery Background
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (cardCfg.hasCustomBg && !kIsWeb) {
                  if (activeSlot != _customPhotoSlot) {
                    HapticFeedback.selectionClick();
                    notifier.updateProfileCard(themeIndex: _customPhotoSlot);
                  } else {
                    _pickCustomBackground();
                  }
                } else {
                  _pickCustomBackground();
                }
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10.5,
                  vertical: 5.5,
                ),
                decoration: BoxDecoration(
                  color: activeSlot == _customPhotoSlot
                      ? Colors.white.withValues(alpha: 0.95)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_pickingPhoto)
                      SizedBox(
                        width: 11,
                        height: 11,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.6,
                          color: activeSlot == _customPhotoSlot
                              ? const Color(0xFF1D1821)
                              : Colors.white,
                        ),
                      )
                    else
                      Icon(
                        Icons.photo_library_outlined,
                        size: 12.5,
                        color: activeSlot == _customPhotoSlot
                            ? const Color(0xFFD96B78)
                            : Colors.white.withValues(alpha: 0.9),
                      ),
                    const SizedBox(width: 4.5),
                    Text(
                      '相册背景',
                      style: TextStyle(
                        fontSize: 11.2,
                        fontWeight: activeSlot == _customPhotoSlot
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: activeSlot == _customPhotoSlot
                            ? const Color(0xFF1D1821)
                            : Colors.white.withValues(alpha: 0.90),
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

  Widget _buildCustomPhotoQuickBar() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        KomaPressScale(
          haptic: true,
          scaleDown: 0.95,
          onTap: _pickCustomBackground,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.28),
                width: 0.75,
              ),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.photo_library_outlined,
                  size: 12.5,
                  color: Colors.white,
                ),
                SizedBox(width: 4.5),
                Text(
                  '更换图片',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        KomaPressScale(
          haptic: true,
          scaleDown: 0.95,
          onTap: _removeCustomBackground,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.34),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.20),
                width: 0.75,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.delete_outline_rounded,
                  size: 12.5,
                  color: Colors.white.withValues(alpha: 0.85),
                ),
                const SizedBox(width: 3.5),
                Text(
                  '移除',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.88),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCollapsibleCustomizer(
    KomaColors c, {
    required ProfileCardCustomization cardCfg,
    required SettingsNotifier notifier,
    required bool isCustomPhotoActive,
    required double effectiveDim,
    required double effectiveBlur,
  }) {
    final summaryText = isCustomPhotoActive
        ? '暗度 ${(effectiveDim * 100).round()}% · 柔焦 ${effectiveBlur.round()}'
        : (_mottoCtrl.text.trim().isNotEmpty ? '已设寄语' : '寄语 / 显示项');

    return Container(
      decoration: BoxDecoration(
        color: c.isDark
            ? const Color(0xFF1A1924).withValues(alpha: 0.92)
            : Colors.black.withValues(alpha: 0.44),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.18),
          width: 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _showCustomizer = !_showCustomizer);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    Icons.tune_rounded,
                    size: 15,
                    color: c.accent,
                  ),
                  const SizedBox(width: 7),
                  const Text(
                    '自定义背景与内容',
                    style: TextStyle(
                      fontSize: 12.2,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      summaryText,
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.8,
                        color: Colors.white.withValues(alpha: 0.72),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  AnimatedRotation(
                    turns: _showCustomizer ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 220),
            sizeCurve: Curves.easeOutCubic,
            crossFadeState: _showCustomizer
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            firstChild: const SizedBox.shrink(),
            secondChild: Container(
              padding: const EdgeInsets.fromLTRB(14, 2, 14, 13),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: Colors.white.withValues(alpha: 0.12),
                    width: 0.7,
                  ),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (isCustomPhotoActive) ...[
                    const SizedBox(height: 8),
                    // Background Dim Slider (0% - 72%)
                    _DarkPanelSlider(
                      label: '背景遮罩暗度',
                      valueText: '${(effectiveDim * 100).round()}%',
                      value: effectiveDim,
                      min: 0.0,
                      max: 0.72,
                      accent: c.accent,
                      onChanged: (v) => setState(() => _liveDim = v),
                      onChangeEnd: (v) async {
                        await notifier.updateProfileCard(bgDim: v);
                        if (mounted) setState(() => _liveDim = null);
                      },
                    ),
                    const SizedBox(height: 4),
                    // Background Blur Slider (0 - 18)
                    _DarkPanelSlider(
                      label: '背景柔焦模糊',
                      valueText: effectiveBlur < 0.2
                          ? '清晰'
                          : effectiveBlur.toStringAsFixed(1),
                      value: effectiveBlur,
                      min: 0.0,
                      max: 18.0,
                      accent: c.accent,
                      onChanged: (v) => setState(() => _liveBlur = v),
                      onChangeEnd: (v) async {
                        await notifier.updateProfileCard(bgBlur: v);
                        if (mounted) setState(() => _liveBlur = null);
                      },
                    ),
                  ] else ...[
                    const SizedBox(height: 10),
                    KomaPressScale(
                      haptic: true,
                      scaleDown: 0.97,
                      onTap: () {
                        if (cardCfg.hasCustomBg && !kIsWeb) {
                          notifier.updateProfileCard(
                            themeIndex: _customPhotoSlot,
                          );
                        } else {
                          _pickCustomBackground();
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.16),
                            width: 0.7,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.add_photo_alternate_outlined,
                              size: 16,
                              color: c.accent,
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                cardCfg.hasCustomBg
                                    ? '切换到已选相册背景并调整暗度 / 柔焦'
                                    : '从相册选择自定义壁纸作为名片背景',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.4,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white.withValues(alpha: 0.90),
                                ),
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 16,
                              color: Colors.white.withValues(alpha: 0.65),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 10),

                  // Custom Motto Text Input
                  Text(
                    '自定义名片寄语',
                    style: TextStyle(
                      fontSize: 11.2,
                      fontWeight: FontWeight.w600,
                      color: Colors.white.withValues(alpha: 0.84),
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _mottoCtrl,
                    maxLines: 1,
                    maxLength: 50,
                    textInputAction: TextInputAction.done,
                    onChanged: _onMottoChanged,
                    onSubmitted: (v) =>
                        notifier.updateProfileCard(customMotto: v.trim()),
                    style: const TextStyle(
                      fontSize: 12.2,
                      color: Colors.white,
                    ),
                    cursorColor: c.accent,
                    decoration: InputDecoration(
                      isDense: true,
                      counterText: '',
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.11),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 9,
                      ),
                      hintText: '留空则默认显示 Bangumi 签名',
                      hintStyle: TextStyle(
                        fontSize: 11.6,
                        color: Colors.white.withValues(alpha: 0.48),
                      ),
                      suffixIcon: _mottoCtrl.text.isNotEmpty
                          ? IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: Icon(
                                Icons.close_rounded,
                                size: 15,
                                color: Colors.white.withValues(alpha: 0.72),
                              ),
                              onPressed: () {
                                _mottoCtrl.clear();
                                _onMottoChanged('');
                              },
                            )
                          : null,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(11),
                        borderSide: BorderSide(
                          color: Colors.white.withValues(alpha: 0.15),
                          width: 0.7,
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(11),
                        borderSide: BorderSide(
                          color: Colors.white.withValues(alpha: 0.15),
                          width: 0.7,
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(11),
                        borderSide: BorderSide(
                          color: c.accent,
                          width: 1.0,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 10),

                  // Compact Toggles: Show Stats & Show Bio
                  Row(
                    children: [
                      Expanded(
                        child: _DarkToggleChip(
                          label: '显示统计数据',
                          icon: Icons.bar_chart_rounded,
                          selected: cardCfg.showStats,
                          accent: c.accent,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            notifier.updateProfileCard(
                              showStats: !cardCfg.showStats,
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _DarkToggleChip(
                          label: '显示签名/简介',
                          icon: Icons.format_quote_rounded,
                          selected: cardCfg.showBio,
                          accent: c.accent,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            notifier.updateProfileCard(
                              showBio: !cardCfg.showBio,
                            );
                          },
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
}

class _DarkPanelSlider extends StatelessWidget {
  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final Color accent;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  const _DarkPanelSlider({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.accent,
    required this.onChanged,
    required this.onChangeEnd,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 11.2,
                fontWeight: FontWeight.w600,
                color: Colors.white.withValues(alpha: 0.86),
              ),
            ),
            const Spacer(),
            Text(
              valueText,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: accent,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3.2,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            activeTrackColor: accent,
            inactiveTrackColor: Colors.white.withValues(alpha: 0.18),
            thumbColor: Colors.white,
          ),
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        ),
      ],
    );
  }
}

class _DarkToggleChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  const _DarkToggleChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return KomaPressScale(
      scaleDown: 0.96,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? accent.withValues(alpha: 0.24)
              : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: selected
                ? accent.withValues(alpha: 0.72)
                : Colors.white.withValues(alpha: 0.16),
            width: 0.85,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              selected ? Icons.check_circle_rounded : icon,
              size: 13.5,
              color: selected ? accent : Colors.white.withValues(alpha: 0.65),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.2,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.72),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CardBentoStat extends StatelessWidget {
  final String label;
  final String value;
  final Color valueColor;
  final Color labelColor;

  const _CardBentoStat({
    required this.label,
    required this.value,
    required this.valueColor,
    required this.labelColor,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14.2,
            fontWeight: FontWeight.w800,
            color: valueColor,
            letterSpacing: -0.3,
            height: 1.15,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w600,
            color: labelColor,
          ),
        ),
      ],
    );
  }
}

class _CardStatDivider extends StatelessWidget {
  final Color color;
  const _CardStatDivider({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 0.7,
      height: 22,
      color: color,
    );
  }
}
