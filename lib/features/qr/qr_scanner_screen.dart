import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../core/navigation/koma_navigator.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/widgets/koma_brand.dart';
import '../../core/widgets/koma_ui.dart';

class _ParsedScanTarget {
  final String kind; // 'user' | 'subject'
  final String value;
  final bool promptAddFriend;
  const _ParsedScanTarget(
    this.kind,
    this.value, {
    this.promptAddFriend = false,
  });
}

/// Native Koma QR Scanner with animated Bangumi Sakura laser line,
/// album image QR recognition, and manual link/username sheet.
class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key});

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen>
    with SingleTickerProviderStateMixin {
  MobileScannerController? _controller;
  late final AnimationController _laserCtrl;
  bool _torchOn = false;
  bool _handled = false;
  bool _analyzingAlbum = false;
  String? _unrecognizedRaw;

  bool get _cameraSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS);

  @override
  void initState() {
    super.initState();
    _laserCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);

    if (_cameraSupported) {
      _controller = MobileScannerController(
        detectionSpeed: DetectionSpeed.noDuplicates,
        formats: const [BarcodeFormat.qrCode],
      );
    }
  }

  @override
  void dispose() {
    _laserCtrl.dispose();
    _controller?.dispose();
    super.dispose();
  }

  static String _safeDecodeComponent(String raw) {
    try {
      return Uri.decodeComponent(raw);
    } catch (_) {
      return raw;
    }
  }

  _ParsedScanTarget? _parseRaw(
    String input, {
    bool allowBareUsername = false,
    bool fromQrScan = true,
  }) {
    final raw = input.trim();
    if (raw.isEmpty) return null;

    final uri = Uri.tryParse(raw);
    final action = uri?.queryParameters['action']?.toLowerCase();
    final explicitAddFriend = action == 'add_friend';
    final explicitViewOnly = action == 'view';

    // 1. koma://user/<username>?action=add_friend (or koma://user/<username>)
    final komaUser = RegExp(
      r'^(?:mubangumi|koma)://user/([^/?#\s]+)',
      caseSensitive: false,
    ).firstMatch(raw);
    if (komaUser != null) {
      return _ParsedScanTarget(
        'user',
        _safeDecodeComponent(komaUser.group(1)!),
        promptAddFriend: explicitAddFriend || !explicitViewOnly,
      );
    }

    // 2. koma://subject/<id>
    final komaSub = RegExp(
      r'^(?:mubangumi|koma)://subject/(\d+)',
      caseSensitive: false,
    ).firstMatch(raw);
    if (komaSub != null) {
      return _ParsedScanTarget('subject', komaSub.group(1)!);
    }

    // 3. https://bgm.tv/user/<username> (and bangumi.tv / chii.in / next.bgm.tv)
    final webUser = RegExp(
      r'https?://(?:next\.)?(?:bgm\.tv|bangumi\.tv|chii\.in)/user/([^/?#\s]+)',
      caseSensitive: false,
    ).firstMatch(raw);
    if (webUser != null) {
      return _ParsedScanTarget(
        'user',
        _safeDecodeComponent(webUser.group(1)!),
        promptAddFriend:
            explicitAddFriend || (fromQrScan && !explicitViewOnly),
      );
    }

    // 4. https://bgm.tv/subject/<id>
    final webSub = RegExp(
      r'https?://(?:next\.)?(?:bgm\.tv|bangumi\.tv|chii\.in)/subject/(\d+)',
      caseSensitive: false,
    ).firstMatch(raw);
    if (webSub != null) {
      return _ParsedScanTarget('subject', webSub.group(1)!);
    }

    // 5. Shorthand like subject/12345 or user/sai
    final shortSub = RegExp(
      r'^subject/(\d+)$',
      caseSensitive: false,
    ).firstMatch(raw);
    if (shortSub != null) {
      return _ParsedScanTarget('subject', shortSub.group(1)!);
    }

    final shortUser = RegExp(
      r'^user/([^/?#\s]+)$',
      caseSensitive: false,
    ).firstMatch(raw);
    if (shortUser != null) {
      return _ParsedScanTarget(
        'user',
        shortUser.group(1)!,
        promptAddFriend: explicitAddFriend || fromQrScan,
      );
    }

    if (allowBareUsername) {
      final clean = raw.startsWith('@') ? raw.substring(1).trim() : raw;
      if (clean.isNotEmpty && !clean.contains(' ') && !clean.contains('/')) {
        return _ParsedScanTarget('user', clean);
      }
    }
    return null;
  }

  Future<void> _handleDetectedValue(
    String raw, {
    bool allowBareUsername = false,
    bool fromQrScan = true,
  }) async {
    if (_handled) return;
    final target = _parseRaw(
      raw,
      allowBareUsername: allowBareUsername,
      fromQrScan: fromQrScan,
    );
    if (target == null) {
      HapticFeedback.selectionClick();
      if (mounted) {
        setState(() => _unrecognizedRaw = raw);
      }
      return;
    }

    _handled = true;
    HapticFeedback.mediumImpact();
    final nav = Navigator.of(context);
    final rootContext = nav.context;
    nav.pop();

    // Schedule target navigation right after scanner dismisses cleanly.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (target.kind == 'user') {
        KomaNav.toUser(
          rootContext,
          target.value,
          promptAddFriend: target.promptAddFriend,
        );
      } else {
        final id = int.tryParse(target.value);
        if (id != null) {
          KomaNav.toSubjectById(rootContext, id);
        }
      }
    });
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw != null && raw.trim().isNotEmpty) {
        _handleDetectedValue(raw);
        break;
      }
    }
  }

  Future<void> _toggleTorch() async {
    final ctrl = _controller;
    if (ctrl == null) return;
    HapticFeedback.lightImpact();
    try {
      await ctrl.toggleTorch();
      if (mounted) setState(() => _torchOn = !_torchOn);
    } catch (_) {}
  }

  Future<void> _pickAndAnalyzeImage() async {
    if (_analyzingAlbum) return;
    HapticFeedback.lightImpact();
    setState(() => _analyzingAlbum = true);
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(source: ImageSource.gallery);
      if (picked == null) return;

      final ctrl = _controller ?? MobileScannerController();
      final shouldDisposeTemp = _controller == null;
      try {
        final capture = await ctrl.analyzeImage(picked.path);
        final raw = capture?.barcodes
            .map((b) => b.rawValue)
            .whereType<String>()
            .firstWhere((s) => s.trim().isNotEmpty, orElse: () => '');
        if (raw == null || raw.isEmpty) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('未在所选图片中识别到二维码')),
            );
          }
          return;
        }
        await _handleDetectedValue(raw);
      } finally {
        if (shouldDisposeTemp) {
          await ctrl.dispose();
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('当前平台不支持离线图片识别，请使用「手动输入」直达主页或条目'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _analyzingAlbum = false);
    }
  }

  Future<void> _openManualInputSheet() async {
    HapticFeedback.lightImpact();
    final c = KomaColors.of(context);

    final submitted = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => const _ManualQrInputSheet(),
    );

    if (submitted != null && submitted.trim().isNotEmpty && mounted) {
      await _handleDetectedValue(
        submitted,
        allowBareUsername: true,
        fromQrScan: false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);

    if (!_cameraSupported) {
      return _buildFallbackStudio(context, c);
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Live native camera preview
          MobileScanner(
            controller: _controller!,
            onDetect: _onDetect,
            errorBuilder: (context, error) {
              return _buildCameraErrorView(c, error.errorDetails?.message);
            },
          ),

          // Sculptural scrim cutout + animated Bangumi Sakura scan laser
          LayoutBuilder(
            builder: (context, constraints) {
              final boxSize =
                  (constraints.maxWidth * 0.68).clamp(220.0, 276.0);
              final center = Offset(
                constraints.maxWidth / 2,
                constraints.maxHeight * 0.44,
              );
              final scanRect = Rect.fromCenter(
                center: center,
                width: boxSize,
                height: boxSize,
              );

              return AnimatedBuilder(
                animation: _laserCtrl,
                builder: (context, _) {
                  return CustomPaint(
                    painter: _ScannerOverlayPainter(
                      scanRect: scanRect,
                      laserProgress: _laserCtrl.value,
                      accent: c.accent,
                    ),
                  );
                },
              );
            },
          ),

          // Top floating glass bar
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Align(
                alignment: Alignment.topCenter,
                child: Row(
                  children: [
                    _scannerGlassCircle(
                      icon: Icons.arrow_back_ios_new_rounded,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    const Spacer(),
                    KomaGlass(
                      radius: 999,
                      tint: Colors.black.withValues(alpha: 0.42),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          KomaLogo(size: 18, showShadow: false),
                          SizedBox(width: 7),
                          Text(
                            '扫一扫 · MuBangumi',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    _scannerGlassCircle(
                      icon: _torchOn
                          ? Icons.flashlight_on_rounded
                          : Icons.flashlight_off_rounded,
                      highlighted: _torchOn,
                      accent: c.accent,
                      onTap: _toggleTorch,
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Hint + Unrecognized content banner + Bottom action dock
          SafeArea(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 26),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_unrecognizedRaw != null) ...[
                      KomaGlass(
                        radius: 18,
                        tint: Colors.black.withValues(alpha: 0.65),
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '识别到非 Bangumi / MuBangumi 二维码内容',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _unrecognizedRaw!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: Colors.white.withValues(alpha: 0.78),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                KomaTagPill(
                                  label: '复制内容',
                                  color: c.accent,
                                  filled: true,
                                  onTap: () {
                                    Clipboard.setData(
                                      ClipboardData(text: _unrecognizedRaw!),
                                    );
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('已复制二维码内容')),
                                    );
                                  },
                                ),
                                const SizedBox(width: 8),
                                KomaTagPill(
                                  label: '继续扫描',
                                  color: Colors.white,
                                  onTap: () =>
                                      setState(() => _unrecognizedRaw = null),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ] else ...[
                      Text(
                        '将班友名片或条目二维码放入取景框内 · 扫码一键加好友',
                        style: TextStyle(
                          fontSize: 12.2,
                          fontWeight: FontWeight.w500,
                          color: Colors.white.withValues(alpha: 0.88),
                        ),
                      ),
                      const SizedBox(height: 18),
                    ],
                    KomaGlass(
                      radius: 999,
                      tint: Colors.black.withValues(alpha: 0.52),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _dockAction(
                            icon: Icons.photo_library_outlined,
                            label: _analyzingAlbum ? '识别中...' : '相册识别',
                            onTap: _pickAndAnalyzeImage,
                          ),
                          Container(
                            width: 0.8,
                            height: 20,
                            margin: const EdgeInsets.symmetric(horizontal: 10),
                            color: Colors.white.withValues(alpha: 0.22),
                          ),
                          _dockAction(
                            icon: Icons.keyboard_rounded,
                            label: '手动输入',
                            onTap: _openManualInputSheet,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFallbackStudio(BuildContext context, KomaColors c) {
    return Scaffold(
      backgroundColor: c.bg,
      body: KomaAmbientCanvas(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Row(
                  children: [
                    KomaIconPill(
                      icon: Icons.arrow_back_ios_new_rounded,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      '扫一扫与直达',
                      style: Theme.of(context)
                          .textTheme
                          .titleLarge
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
                const Spacer(),
                KomaCard(
                  padding: const EdgeInsets.all(24),
                  radius: 24,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const KomaLogo(size: 52),
                      const SizedBox(height: 14),
                      Text(
                        '当前设备未启用原生摄像头取景',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '你可以直接从相册选取二维码名片，或输入 Bangumi 链接与班友用户名快速跳转。',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          Expanded(
                            child: KomaPressScale(
                              haptic: true,
                              onTap: _pickAndAnalyzeImage,
                              child: Container(
                                height: 44,
                                decoration: BoxDecoration(
                                  color: c.surfaceSubtle,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: c.border),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  '相册选图',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: c.ink,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: KomaPressScale(
                              haptic: true,
                              onTap: _openManualInputSheet,
                              child: Container(
                                height: 44,
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [c.accent, c.accentDeep],
                                  ),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                alignment: Alignment.center,
                                child: const Text(
                                  '手动输入',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const Spacer(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCameraErrorView(KomaColors c, String? msg) {
    return Container(
      color: const Color(0xFF101015),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.videocam_off_rounded,
            size: 42,
            color: c.accent.withValues(alpha: 0.8),
          ),
          const SizedBox(height: 12),
          const Text(
            '无法启动摄像头',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            msg ?? '请授予相机权限，或使用下方「相册识别 / 手动输入」',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
        ],
      ),
    );
  }

  Widget _scannerGlassCircle({
    required IconData icon,
    required VoidCallback onTap,
    bool highlighted = false,
    Color? accent,
  }) {
    return KomaPressScale(
      haptic: true,
      scaleDown: 0.92,
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: highlighted
              ? (accent ?? Colors.pinkAccent).withValues(alpha: 0.85)
              : Colors.black.withValues(alpha: 0.44),
          shape: BoxShape.circle,
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.25),
            width: 0.8,
          ),
        ),
        child: Icon(icon, size: 19, color: Colors.white),
      ),
    );
  }

  Widget _dockAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return KomaPressScale(
      haptic: true,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: Colors.white),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScannerOverlayPainter extends CustomPainter {
  final Rect scanRect;
  final double laserProgress;
  final Color accent;

  const _ScannerOverlayPainter({
    required this.scanRect,
    required this.laserProgress,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final fullPath = Path()..addRect(Offset.zero & size);
    final holePath = Path()
      ..addRRect(RRect.fromRectAndRadius(scanRect, const Radius.circular(24)));
    final scrimPath = Path.combine(PathOperation.difference, fullPath, holePath);

    canvas.drawPath(
      scrimPath,
      Paint()..color = Colors.black.withValues(alpha: 0.56),
    );

    // Subtle thin frame outline
    canvas.drawRRect(
      RRect.fromRectAndRadius(scanRect, const Radius.circular(24)),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.24)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    // Delicate Sakura corner arcs
    final cornerPaint = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round;

    const r = 24.0;
    const arm = 22.0;

    // Top-left
    canvas.drawPath(
      Path()
        ..moveTo(scanRect.left, scanRect.top + r + arm)
        ..lineTo(scanRect.left, scanRect.top + r)
        ..arcToPoint(
          Offset(scanRect.left + r, scanRect.top),
          radius: const Radius.circular(r),
        )
        ..lineTo(scanRect.left + r + arm, scanRect.top),
      cornerPaint,
    );
    // Top-right
    canvas.drawPath(
      Path()
        ..moveTo(scanRect.right - r - arm, scanRect.top)
        ..lineTo(scanRect.right - r, scanRect.top)
        ..arcToPoint(
          Offset(scanRect.right, scanRect.top + r),
          radius: const Radius.circular(r),
        )
        ..lineTo(scanRect.right, scanRect.top + r + arm),
      cornerPaint,
    );
    // Bottom-right
    canvas.drawPath(
      Path()
        ..moveTo(scanRect.right, scanRect.bottom - r - arm)
        ..lineTo(scanRect.right, scanRect.bottom - r)
        ..arcToPoint(
          Offset(scanRect.right - r, scanRect.bottom),
          radius: const Radius.circular(r),
        )
        ..lineTo(scanRect.right - r - arm, scanRect.bottom),
      cornerPaint,
    );
    // Bottom-left
    canvas.drawPath(
      Path()
        ..moveTo(scanRect.left + r + arm, scanRect.bottom)
        ..lineTo(scanRect.left + r, scanRect.bottom)
        ..arcToPoint(
          Offset(scanRect.left, scanRect.bottom - r),
          radius: const Radius.circular(r),
        )
        ..lineTo(scanRect.left, scanRect.bottom - r - arm),
      cornerPaint,
    );

    // Animated Sakura Laser Beam inside viewfinder
    final laserY =
        scanRect.top + 18 + (scanRect.height - 36) * laserProgress;
    final laserRect = Rect.fromLTWH(
      scanRect.left + 14,
      laserY - 1.4,
      scanRect.width - 28,
      2.8,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(laserRect, const Radius.circular(999)),
      Paint()
        ..shader = LinearGradient(
          colors: [
            accent.withValues(alpha: 0.0),
            accent,
            Colors.white,
            accent,
            accent.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.2, 0.5, 0.8, 1.0],
        ).createShader(laserRect),
    );

    // Soft glow trailing the laser
    final glowRect = Rect.fromLTWH(
      scanRect.left + 16,
      laserY - 14,
      scanRect.width - 32,
      28,
    );
    canvas.drawRect(
      glowRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            accent.withValues(alpha: 0.0),
            accent.withValues(alpha: 0.18),
            accent.withValues(alpha: 0.0),
          ],
        ).createShader(glowRect),
    );
  }

  @override
  bool shouldRepaint(covariant _ScannerOverlayPainter oldDelegate) =>
      oldDelegate.laserProgress != laserProgress ||
      oldDelegate.accent != accent;
}

class _ManualQrInputSheet extends StatefulWidget {
  const _ManualQrInputSheet();

  @override
  State<_ManualQrInputSheet> createState() => _ManualQrInputSheetState();
}

class _ManualQrInputSheetState extends State<_ManualQrInputSheet> {
  final TextEditingController _textCtrl = TextEditingController();

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 14, 20, 20 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: c.border,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '手动输入链接或用户名',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            '支持 mubangumi:// 链接、bgm.tv 用户/条目网址，或直接输入班友用户名',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _textCtrl,
            autofocus: true,
            textInputAction: TextInputAction.go,
            onSubmitted: (v) => Navigator.of(context).pop(v),
            decoration: InputDecoration(
              hintText:
                  '例如 sai / bgm.tv/subject/400602 / mubangumi://user/sai',
              suffixIcon: IconButton(
                icon: Icon(
                  Icons.content_paste_rounded,
                  size: 18,
                  color: c.inkSecondary,
                ),
                tooltip: '粘贴剪贴板',
                onPressed: () async {
                  final data = await Clipboard.getData('text/plain');
                  if (!mounted) return;
                  if (data?.text != null) {
                    _textCtrl.text = data!.text!.trim();
                  }
                },
              ),
            ),
          ),
          const SizedBox(height: 14),
          KomaPressScale(
            haptic: true,
            onTap: () => Navigator.of(context).pop(_textCtrl.text),
            child: Container(
              height: 44,
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [c.accent, c.accentDeep]),
                borderRadius: BorderRadius.circular(999),
              ),
              alignment: Alignment.center,
              child: const Text(
                '立即前往',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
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
