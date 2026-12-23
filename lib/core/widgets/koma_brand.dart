import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/koma_theme.dart';

/// MuBangumi brand emblem rendered from the official MuBangumi icon asset
/// with a smooth squircle mask and graceful vector fallback for headless tests.
class KomaLogo extends StatelessWidget {
  final double size;
  final bool showShadow;

  const KomaLogo({
    super.key,
    this.size = 36,
    this.showShadow = true,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
        boxShadow: showShadow
            ? [
                BoxShadow(
                  color: c.sakura.withValues(alpha: 0.28),
                  blurRadius: size * 0.32,
                  offset: Offset(0, size * 0.12),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.28),
        child: Image.asset(
          'assets/branding/mubangumi_icon.png',
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  c.sakura.withValues(alpha: 0.96),
                  c.accentDeep,
                ],
              ),
            ),
            child: CustomPaint(
              painter: _KomaLogoPainter(epBlue: c.epBlue),
            ),
          ),
        ),
      ),
    );
  }
}

class _KomaLogoPainter extends CustomPainter {
  final Color epBlue;
  const _KomaLogoPainter({required this.epBlue});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final tileSize = w * 0.245;
    final gap = w * 0.065;
    final gridTotal = tileSize * 2 + gap;
    final startX = (w - gridTotal) / 2;
    final startY = h * 0.41;
    final r = Radius.circular(tileSize * 0.28);

    final glassPaint = Paint()..color = Colors.white.withValues(alpha: 0.80);
    final checkedPaint = Paint()..color = epBlue;

    final rects = [
      Rect.fromLTWH(startX, startY, tileSize, tileSize),
      Rect.fromLTWH(startX + tileSize + gap, startY, tileSize, tileSize),
      Rect.fromLTWH(startX, startY + tileSize + gap, tileSize, tileSize),
      Rect.fromLTWH(
        startX + tileSize + gap,
        startY + tileSize + gap,
        tileSize,
        tileSize,
      ),
    ];

    for (var i = 0; i < 3; i++) {
      canvas.drawRRect(RRect.fromRectAndRadius(rects[i], r), glassPaint);
    }
    canvas.drawRRect(RRect.fromRectAndRadius(rects[3], r), checkedPaint);

    final check = Path()
      ..moveTo(rects[3].left + tileSize * 0.26, rects[3].top + tileSize * 0.52)
      ..lineTo(rects[3].left + tileSize * 0.45, rects[3].top + tileSize * 0.70)
      ..lineTo(rects[3].left + tileSize * 0.76, rects[3].top + tileSize * 0.34);
    canvas.drawPath(
      check,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.055
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // Refined perched Shimaenaga silhouette atop the grid
    final birdCenter = Offset(w * 0.50, startY - h * 0.08);
    final birdRx = w * 0.175;
    final birdRy = h * 0.150;

    final tailPath = Path()
      ..moveTo(birdCenter.dx + birdRx * 0.65, birdCenter.dy + birdRy * 0.10)
      ..quadraticBezierTo(
        birdCenter.dx + birdRx * 1.25,
        birdCenter.dy + birdRy * 0.32,
        birdCenter.dx + birdRx * 1.48,
        birdCenter.dy + birdRy * 0.58,
      )
      ..quadraticBezierTo(
        birdCenter.dx + birdRx * 1.05,
        birdCenter.dy + birdRy * 0.62,
        birdCenter.dx + birdRx * 0.72,
        birdCenter.dy + birdRy * 0.48,
      )
      ..close();
    canvas.drawPath(tailPath, Paint()..color = const Color(0xFF8B7D84));

    canvas.drawOval(
      Rect.fromCenter(
        center: birdCenter,
        width: birdRx * 2,
        height: birdRy * 2,
      ),
      Paint()..color = Colors.white,
    );

    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(
          birdCenter.dx + birdRx * 0.50,
          birdCenter.dy + birdRy * 0.12,
        ),
        width: birdRx * 0.74,
        height: birdRy * 0.64,
      ),
      Paint()..color = const Color(0xFFB5A7AD).withValues(alpha: 0.75),
    );

    final eyePaint = Paint()..color = const Color(0xFF28222B);
    canvas.drawCircle(
      Offset(birdCenter.dx - birdRx * 0.27, birdCenter.dy - birdRy * 0.10),
      w * 0.024,
      eyePaint,
    );
    canvas.drawCircle(
      Offset(birdCenter.dx + birdRx * 0.18, birdCenter.dy - birdRy * 0.10),
      w * 0.024,
      eyePaint,
    );
    final beak = Path()
      ..moveTo(birdCenter.dx - birdRx * 0.05, birdCenter.dy - birdRy * 0.03)
      ..lineTo(birdCenter.dx + birdRx * 0.06, birdCenter.dy + birdRy * 0.08)
      ..lineTo(birdCenter.dx - birdRx * 0.14, birdCenter.dy + birdRy * 0.08)
      ..close();
    canvas.drawPath(beak, eyePaint);
  }

  @override
  bool shouldRepaint(covariant _KomaLogoPainter oldDelegate) =>
      oldDelegate.epBlue != epBlue;
}

/// Refined Studio-grade animated snow-fairy mascot:
/// "Mochi" (精致雪团雀 · Shimaenaga) flying with naturally SYNCHRONIZED feathered
/// wings, plush 3D-shaded snowy puff body, watercolor sakura cheeks, sparkling
/// eyes with periodic gentle blinks, and delicate notched sakura petals & star
/// sparkles drifting gracefully in its slipstream.
class MochiLoadingWidget extends StatefulWidget {
  final String? label;
  final double size;
  final bool compact;

  const MochiLoadingWidget({
    super.key,
    this.label,
    this.size = 92,
    this.compact = false,
  });

  @override
  State<MochiLoadingWidget> createState() => _MochiLoadingWidgetState();
}

class _MochiLoadingWidgetState extends State<MochiLoadingWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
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
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: widget.size * 1.9,
            height: widget.size,
            child: RepaintBoundary(
              child: AnimatedBuilder(
                animation: _ctrl,
                builder: (context, _) {
                  return CustomPaint(
                    painter: _MochiFlightPainter(
                      t: _ctrl.value,
                      sakura: c.sakura,
                      accentDeep: c.accentDeep,
                      epBlue: c.epBlue,
                      isDark: c.isDark,
                    ),
                  );
                },
              ),
            ),
          ),
          if (widget.label != null && !widget.compact) ...[
            const SizedBox(height: 6),
            Text(
              widget.label!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: c.inkSecondary,
                    letterSpacing: 0.2,
                  ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MochiFlightPainter extends CustomPainter {
  final double t;
  final Color sakura;
  final Color accentDeep;
  final Color epBlue;
  final bool isDark;

  const _MochiFlightPainter({
    required this.t,
    required this.sakura,
    required this.accentDeep,
    required this.epBlue,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.height / 92.0;
    final cx = size.width * 0.56;
    final cy = size.height * 0.49;

    // 4 smooth wingbeats per 2.4s loop (600ms/beat — natural light bird cadence)
    final cycle = t * math.pi * 2;
    final wingPhase = cycle * 4;
    // Asymmetrical smooth aerodynamic flap: crisp downstroke, airy gliding upstroke
    final rawSin = math.sin(wingPhase);
    final wingBeat = rawSin + 0.18 * math.sin(wingPhase * 2 - 0.5);

    // Lift responds gently slightly behind downstroke (natural flight physics!)
    final liftY = -math.sin(wingPhase - 0.55) * 4.2 * s -
        math.sin(cycle) * 2.2 * s;
    final glideX = math.cos(cycle) * 4.0 * s;
    final pitch = math.cos(wingPhase - 0.55) * 0.045;

    final birdCenter = Offset(cx + glideX, cy + liftY);

    // 1. Delicate slipstream: notched sakura petals + 4-point star sparkles
    _drawSlipstream(canvas, birdCenter, s);

    // 2. Soft diffused ground shadow breathing inversely with lift
    final shadowFactor = (1.0 - liftY / (32 * s)).clamp(0.72, 1.18);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(birdCenter.dx - 2 * s, size.height * 0.87),
        width: 28 * s * shadowFactor,
        height: 4.6 * s * shadowFactor,
      ),
      Paint()
        ..color = (isDark ? Colors.black : accentDeep)
            .withValues(alpha: isDark ? 0.34 : 0.13)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 3.2 * s),
    );

    // 3. Draw plush synchronized Shimaenaga
    canvas.save();
    canvas.translate(birdCenter.dx, birdCenter.dy);
    canvas.rotate(pitch);

    // --- FAR (BACK) WING — flaps IN UNISON with front wing! ---
    // Slight perspective offset (shifted slightly right/up, subtly lighter tone)
    _drawFeatheredWing(
      canvas: canvas,
      pivot: Offset(4.5 * s, -3.0 * s),
      flapAngle: wingBeat * 0.62 - 0.16,
      scale: s * 0.86,
      isBackWing: true,
    );

    // --- GRACEFUL LONG SHIMAENAGA TAIL ---
    _drawTail(canvas, s, wingBeat);

    // --- SOFT AMBIENT GLOW HALO (makes snowy body feel plush & luminous) ---
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(0, 1 * s),
        width: 40 * s,
        height: 33 * s,
      ),
      Paint()
        ..color = (isDark ? Colors.white : sakura)
            .withValues(alpha: isDark ? 0.08 : 0.16)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 5.5 * s),
    );

    // --- PLUSH SNOW-PUFF BODY (pear-soft Shimaenaga silhouette) ---
    final bodyPath = Path()
      ..moveTo(-16.5 * s, 1.5 * s)
      ..cubicTo(-18.5 * s, -9.5 * s, -8.0 * s, -16.8 * s, 4.5 * s, -16.0 * s)
      ..cubicTo(15.5 * s, -15.2 * s, 20.5 * s, -7.2 * s, 19.6 * s, 1.2 * s)
      ..cubicTo(18.6 * s, 10.6 * s, 9.6 * s, 15.6 * s, -2.5 * s, 14.5 * s)
      ..cubicTo(-12.5 * s, 13.6 * s, -15.2 * s, 7.8 * s, -16.5 * s, 1.5 * s)
      ..close();

    final bodyBounds = Rect.fromCenter(
      center: Offset(1 * s, 0),
      width: 39 * s,
      height: 33 * s,
    );

    // 3D creamy snow radial lighting
    canvas.drawPath(
      bodyPath,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0.15, -0.45),
          radius: 0.92,
          colors: isDark
              ? [
                  const Color(0xFFFFFFFF),
                  const Color(0xFFF6F2F6),
                  const Color(0xFFE2D8E0),
                ]
              : [
                  const Color(0xFFFFFFFF),
                  const Color(0xFFFFFBF9),
                  const Color(0xFFF9E9EE),
                ],
          stops: const [0.0, 0.62, 1.0],
        ).createShader(bodyBounds),
    );

    // Soft sakura belly bounce light along lower curve
    canvas.save();
    canvas.clipPath(bodyPath);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(2 * s, 14 * s),
        width: 30 * s,
        height: 11 * s,
      ),
      Paint()
        ..color = sakura.withValues(alpha: isDark ? 0.16 : 0.22)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4 * s),
    );
    // Subtle fluffy crown feather tuft highlight
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(6 * s, -11.5 * s),
        width: 14 * s,
        height: 6.5 * s,
      ),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.85)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 2 * s),
    );
    canvas.restore();

    // Crisp whisper-thin editorial contour
    canvas.drawPath(
      bodyPath,
      Paint()
        ..color = isDark
            ? Colors.white.withValues(alpha: 0.30)
            : const Color(0xFFD5B4BE).withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9 * s,
    );

    // Delicate miniature crown feather wisps
    final crest = Path()
      ..moveTo(3.2 * s, -15.4 * s)
      ..quadraticBezierTo(5.6 * s, -19.2 * s, 8.2 * s, -15.2 * s)
      ..quadraticBezierTo(9.8 * s, -17.6 * s, 11.2 * s, -14.6 * s);
    canvas.drawPath(
      crest,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.fill,
    );

    // --- TUCKED TINY FEET + LUMINOUS MICRO BANGUMI TILE CHARM ---
    final footPaint = Paint()
      ..color = const Color(0xFF9C848C)
      ..strokeWidth = 1.3 * s
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(1.5 * s, 13.5 * s), Offset(0.5 * s, 16.0 * s), footPaint);
    canvas.drawLine(Offset(5.5 * s, 13.6 * s), Offset(4.8 * s, 16.0 * s), footPaint);

    // --- ADORABLE EXPRESSIVE FACE ---
    // Diffused watercolor sakura cheeks
    final cheekPaint = Paint()
      ..color = sakura.withValues(alpha: 0.52)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 1.8 * s);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(7.2 * s, 0.8 * s),
        width: 5.8 * s,
        height: 3.4 * s,
      ),
      cheekPaint,
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(16.8 * s, 0.5 * s),
        width: 3.8 * s,
        height: 2.8 * s,
      ),
      cheekPaint,
    );

    // Glossy eyes with periodic happy blink
    final isBlinking = t > 0.82 && t < 0.88;
    final eyeInk = Paint()
      ..color = const Color(0xFF28202B)
      ..strokeWidth = 1.55 * s
      ..strokeCap = StrokeCap.round
      ..style = isBlinking ? PaintingStyle.stroke : PaintingStyle.fill;

    if (isBlinking) {
      canvas.drawArc(
        Rect.fromCenter(
          center: Offset(9.4 * s, -3.2 * s),
          width: 4.4 * s,
          height: 3.0 * s,
        ),
        math.pi + 0.15,
        math.pi - 0.3,
        false,
        eyeInk,
      );
      canvas.drawArc(
        Rect.fromCenter(
          center: Offset(16.0 * s, -3.2 * s),
          width: 3.4 * s,
          height: 2.6 * s,
        ),
        math.pi + 0.15,
        math.pi - 0.3,
        false,
        eyeInk,
      );
    } else {
      canvas.drawCircle(Offset(9.4 * s, -3.4 * s), 2.25 * s, eyeInk);
      canvas.drawCircle(Offset(15.9 * s, -3.4 * s), 1.85 * s, eyeInk);
      // Glossy catchlights
      final shine = Paint()..color = Colors.white;
      canvas.drawCircle(Offset(10.1 * s, -4.2 * s), 0.85 * s, shine);
      canvas.drawCircle(Offset(8.7 * s, -2.7 * s), 0.40 * s, shine);
      canvas.drawCircle(Offset(16.4 * s, -4.1 * s), 0.70 * s, shine);
    }

    // Sweet tiny rounded triangular beak
    final beak = Path()
      ..moveTo(12.2 * s, -2.2 * s)
      ..quadraticBezierTo(13.8 * s, -1.6 * s, 14.3 * s, -0.6 * s)
      ..quadraticBezierTo(13.0 * s, 0.7 * s, 11.7 * s, -0.5 * s)
      ..close();
    canvas.drawPath(beak, Paint()..color = const Color(0xFF3A313C));

    // --- NEAR (FRONT) WING — synchronized exact same wingBeat direction! ---
    _drawFeatheredWing(
      canvas: canvas,
      pivot: Offset(-1.5 * s, -0.5 * s),
      flapAngle: wingBeat * 0.68 - 0.08,
      scale: s,
      isBackWing: false,
    );

    canvas.restore();
  }

  /// Draws a sculpted feathered wing that flaps cleanly upward on negative angle
  /// and gracefully sweeps downward on positive angle — BOTH wings share the
  /// exact same sign so they beat in natural, synchronized unison!
  void _drawFeatheredWing({
    required Canvas canvas,
    required Offset pivot,
    required double flapAngle,
    required double scale,
    required bool isBackWing,
  }) {
    canvas.save();
    canvas.translate(pivot.dx, pivot.dy);
    // Negative rotation lifts wingtip upward & slightly back; positive sweeps down
    canvas.rotate(flapAngle);

    final wing = Path()
      ..moveTo(2.0 * scale, -2.0 * scale)
      ..cubicTo(
        -5.0 * scale,
        -9.5 * scale,
        -16.5 * scale,
        -10.5 * scale,
        -22.5 * scale,
        -4.5 * scale,
      )
      // Scalloped primary feather tips
      ..quadraticBezierTo(-20.0 * scale, -0.8 * scale, -17.0 * scale, -0.4 * scale)
      ..quadraticBezierTo(-15.5 * scale, 2.2 * scale, -12.0 * scale, 2.0 * scale)
      ..quadraticBezierTo(-9.5 * scale, 4.4 * scale, -5.5 * scale, 3.8 * scale)
      ..cubicTo(-1.0 * scale, 4.2 * scale, 3.0 * scale, 1.5 * scale, 2.0 * scale, -2.0 * scale)
      ..close();

    final rect = Rect.fromLTWH(-23 * scale, -11 * scale, 26 * scale, 16 * scale);
    final colors = isBackWing
        ? [
            const Color(0xFFC5B9C0).withValues(alpha: 0.92),
            sakura.withValues(alpha: 0.55),
          ]
        : [
            const Color(0xFF9E9099),
            const Color(0xFFC2B2BA),
            sakura.withValues(alpha: 0.72),
          ];

    canvas.drawPath(
      wing,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: colors,
        ).createShader(rect),
    );

    // Delicate white wing-bar covert feather accent (signature Shimaenaga marking!)
    if (!isBackWing) {
      final covert = Path()
        ..moveTo(-2.0 * scale, -1.5 * scale)
        ..quadraticBezierTo(-8.5 * scale, -4.5 * scale, -14.0 * scale, -2.5 * scale)
        ..quadraticBezierTo(-8.0 * scale, 0.2 * scale, -2.0 * scale, -1.5 * scale)
        ..close();
      canvas.drawPath(
        covert,
        Paint()..color = Colors.white.withValues(alpha: 0.72),
      );
    }

    canvas.restore();
  }

  void _drawTail(Canvas canvas, double s, double wingBeat) {
    canvas.save();
    canvas.translate(-15.2 * s, 3.2 * s);
    canvas.rotate(0.14 - wingBeat * 0.09);

    final tail = Path()
      ..moveTo(1.5 * s, -2.6 * s)
      ..cubicTo(-9.0 * s, -4.0 * s, -19.0 * s, -2.2 * s, -24.5 * s, 1.6 * s)
      ..quadraticBezierTo(-22.5 * s, 4.5 * s, -17.0 * s, 4.2 * s)
      ..cubicTo(-10.0 * s, 4.0 * s, -3.0 * s, 3.4 * s, 1.0 * s, 2.8 * s)
      ..close();

    canvas.drawPath(
      tail,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.centerRight,
          end: Alignment.centerLeft,
          colors: [Color(0xFF8C7E87), Color(0xFF6A5E68)],
        ).createShader(Rect.fromLTWH(-25 * s, -4 * s, 27 * s, 9 * s)),
    );

    // Signature snowy white outer tail feather highlight
    canvas.drawLine(
      Offset(-2.0 * s, -1.5 * s),
      Offset(-20.5 * s, 0.6 * s),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.85)
        ..strokeWidth = 1.45 * s
        ..strokeCap = StrokeCap.round,
    );

    canvas.restore();
  }

  void _drawSlipstream(Canvas canvas, Offset birdCenter, double s) {
    // 4 notched cherry-blossom petals + 3 twinkling 4-point sparkles
    for (var i = 0; i < 7; i++) {
      final phase = (t + i / 7.0) % 1.0;
      final px = birdCenter.dx - (22 + phase * 68) * s;
      final py = birdCenter.dy +
          math.sin((phase * 3.0 + i * 0.9) * math.pi) * 8.5 * s +
          ((i % 3) - 1) * 4.5 * s;
      final alpha = math.sin(phase * math.pi).clamp(0.0, 1.0) * 0.85;

      if (i % 2 == 0) {
        // Notched sakura petal
        final ps = (4.6 - phase * 1.4) * s;
        canvas.save();
        canvas.translate(px, py);
        canvas.rotate(phase * 2.4 + i);
        final petal = Path()
          ..moveTo(0, -ps)
          ..cubicTo(ps * 0.95, -ps * 0.8, ps * 0.9, ps * 0.5, 0, ps)
          ..cubicTo(-ps * 0.9, ps * 0.5, -ps * 0.95, -ps * 0.8, 0, -ps)
          ..close();
        canvas.drawPath(
          petal,
          Paint()..color = sakura.withValues(alpha: alpha),
        );
        canvas.restore();
      } else {
        // 4-point twinkling star sparkle (alternating Bangumi Episode Blue & Sakura)
        final r = (4.2 - phase * 1.3) * s;
        final color = (i % 4 == 1 ? epBlue : sakura).withValues(alpha: alpha);
        canvas.save();
        canvas.translate(px, py);
        canvas.rotate(phase * 1.6);
        final star = Path()
          ..moveTo(0, -r)
          ..quadraticBezierTo(0, 0, r, 0)
          ..quadraticBezierTo(0, 0, 0, r)
          ..quadraticBezierTo(0, 0, -r, 0)
          ..quadraticBezierTo(0, 0, 0, -r)
          ..close();
        canvas.drawPath(star, Paint()..color = color);
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MochiFlightPainter oldDelegate) =>
      oldDelegate.t != t ||
      oldDelegate.sakura != sakura ||
      oldDelegate.isDark != isDark;
}
