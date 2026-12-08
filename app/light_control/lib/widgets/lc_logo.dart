import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import '../theme/tokens.dart';

/// Brand mark for Light Control ("Afterglow"): a luminous RGB prism sphere
/// with a daylight wave filament inside a broken spectrum orbit ring.
class LcLogo extends StatelessWidget {
  final double size;
  final bool showTile;
  final Color? accent;

  const LcLogo({
    super.key,
    this.size = 48,
    this.showTile = false,
    this.accent,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Lc.of(context).isDark;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: LcLogoPainter(
          showTile: showTile,
          accent: accent,
          isDark: isDark,
        ),
      ),
    );
  }
}

/// Animated brand loader built from [LcLogo]: rotating spectrum orbit + photon
/// node, breathing prism core, and a flowing daylight wave filament.
///
/// Pass [progress] (`0.0..1.0`) for determinate progress (such as firmware OTA).
class LcLoader extends StatefulWidget {
  final double size;
  final double? progress;
  final Color? accent;
  final String? label;

  const LcLoader({
    super.key,
    this.size = 32,
    this.progress,
    this.accent,
    this.label,
  });

  @override
  State<LcLoader> createState() => _LcLoaderState();
}

class _LcLoaderState extends State<LcLoader> with SingleTickerProviderStateMixin {
  late final AnimationController _ctl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  )..repeat();

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    Widget mark = SizedBox.square(
      dimension: widget.size,
      child: AnimatedBuilder(
        animation: _ctl,
        builder: (context, _) {
          final t = reduceMotion ? 0.12 : _ctl.value;
          final orbit = t * 2 * math.pi;
          final wavePhase = t * 4 * math.pi;
          final breath = 0.5 + 0.5 * math.sin(t * 2 * math.pi);
          return CustomPaint(
            painter: LcLogoPainter(
              orbitAngle: orbit,
              wavePhase: wavePhase,
              breath: breath,
              progress: widget.progress?.clamp(0.0, 1.0),
              accent: widget.accent,
              isDark: p.isDark,
            ),
          );
        },
      ),
    );

    if (widget.label == null) {
      return Semantics(
        label: widget.progress != null
            ? 'Loading ${(widget.progress! * 100).round()} percent'
            : 'Loading',
        child: mark,
      );
    }

    return Semantics(
      label: widget.label,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          mark,
          const SizedBox(height: Lc.s3),
          Text(
            widget.label!,
            textAlign: TextAlign.center,
            style: LcText.small.copyWith(color: p.textSecondary),
          ),
        ],
      ),
    );
  }
}

/// Vector painter shared by [LcLogo], [LcLoader], and platform icon generation.
class LcLogoPainter extends CustomPainter {
  final bool showTile;
  final bool fullBleedTile;
  final double tilePaddingRatio;
  final double orbitAngle;
  final double wavePhase;
  final double breath; // 0..1
  final double? progress; // null = full brand mark / indeterminate
  final Color? accent;
  final bool isDark;

  const LcLogoPainter({
    this.showTile = false,
    this.fullBleedTile = false,
    this.tilePaddingRatio = 0.14,
    this.orbitAngle = -0.35,
    this.wavePhase = 0.0,
    this.breath = 0.65,
    this.progress,
    this.accent,
    this.isDark = true,
  });

  static const _amber = Color(0xFFFF7A45);
  static const _rose = Color(0xFFFF4D8D);
  static const _iris = Color(0xFF8B7CFF);
  static const _cyan = Color(0xFF38E4FF);
  static const _inkTop = Color(0xFF151329);
  static const _inkBottom = Color(0xFF090912);

  @override
  void paint(Canvas canvas, Size size) {
    final side = math.min(size.width, size.height);
    if (side <= 0) return;
    final center = Offset(size.width / 2, size.height / 2);

    if (showTile || fullBleedTile) {
      _paintTile(canvas, size, side, center);
    }

    final inset = (showTile || fullBleedTile) ? side * tilePaddingRatio : 0.0;
    final drawSide = side - inset * 2;
    final r = drawSide / 2;
    final compact = drawSide <= 28;

    final primary = accent ?? _iris;
    final secondary = accent != null
        ? HSLColor.fromColor(accent!)
            .withHue((HSLColor.fromColor(accent!).hue + 48) % 360)
            .withLightness(0.62)
            .toColor()
        : _cyan;
    final warm = accent != null
        ? HSLColor.fromColor(accent!)
            .withHue((HSLColor.fromColor(accent!).hue + 315) % 360)
            .withLightness(0.60)
            .toColor()
        : _amber;

    final glowScale = 0.78 + 0.22 * breath;

    // 1. Ambient chromatic bloom behind the mark
    if (!compact) {
      final bloomBlur = math.max(4.0, r * 0.36);
      final onDark = isDark || showTile || fullBleedTile;
      final bloomAlpha = (onDark ? 0.34 : 0.22) * glowScale;
      canvas.drawCircle(
        center + Offset(-r * 0.14, r * 0.14),
        r * 0.62,
        Paint()
          ..color = warm.withValues(alpha: bloomAlpha * 0.85)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, bloomBlur),
      );
      canvas.drawCircle(
        center + Offset(r * 0.14, -r * 0.12),
        r * 0.66,
        Paint()
          ..color = secondary.withValues(alpha: bloomAlpha)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, bloomBlur),
      );
    }

    // 2. Outer prismatic spectrum orbit ring
    final orbitR = r * (compact ? 0.84 : 0.85);
    final orbitStroke = math.max(1.8, r * (compact ? 0.16 : 0.115));
    final orbitRect = Rect.fromCircle(center: center, radius: orbitR);

    final sweepColors = accent != null
        ? [warm, primary, secondary, secondary, primary, warm]
        : const [_amber, _rose, _iris, _cyan, _cyan, _iris, _amber];
    final sweepStops = accent != null
        ? const [0.0, 0.30, 0.63, 0.72, 0.90, 1.0]
        : const [0.0, 0.22, 0.44, 0.63, 0.72, 0.90, 1.0];

    final orbitShader = SweepGradient(
      colors: sweepColors,
      stops: sweepStops,
      transform: GradientRotation(orbitAngle),
    ).createShader(orbitRect);

    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = orbitStroke
      ..strokeCap = StrokeCap.round
      ..shader = orbitShader;

    if (progress != null) {
      // Determinate progress ring (e.g. OTA)
      final onDark = isDark || showTile || fullBleedTile;
      canvas.drawCircle(
        center,
        orbitR,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = orbitStroke
          ..color = (onDark ? Colors.white : const Color(0xFF121026)).withValues(alpha: 0.12),
      );
      final sweep = (2 * math.pi * progress!).clamp(0.05, 2 * math.pi);
      canvas.drawArc(orbitRect, -math.pi / 2, sweep, false, ringPaint);
      _paintPhotonNode(canvas, center, orbitR, -math.pi / 2 + sweep, orbitStroke, secondary, compact);
    } else {
      // Signature dual broken orbital arcs
      const mainSweep = 3.95; // ~226 deg
      const subSweep = 1.12; // ~64 deg
      final startA = orbitAngle;
      canvas.drawArc(orbitRect, startA, mainSweep, false, ringPaint);
      canvas.drawArc(orbitRect, startA + mainSweep + 0.58, subSweep, false, ringPaint);

      // Glowing photon node at the leading tip of the primary arc
      _paintPhotonNode(canvas, center, orbitR, startA + mainSweep, orbitStroke, secondary, compact);
    }

    // 3. Inner luminous glass prism sphere
    final sphereR = r * (compact ? 0.50 : 0.56) * (0.97 + 0.03 * breath);
    final sphereRect = Rect.fromCircle(center: center, radius: sphereR);
    final deepCore = HSLColor.fromColor(primary).withLightness(0.16).toColor();
    final midCore = Color.lerp(primary, _iris, 0.35)!;
    final brightPearl = Color.lerp(Colors.white, secondary, 0.18)!;

    canvas.drawCircle(
      center,
      sphereR,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.34, -0.38),
          radius: 1.12,
          colors: [brightPearl, midCore, deepCore],
          stops: const [0.0, 0.52, 1.0],
        ).createShader(sphereRect),
    );

    // Warm additive prism lobe from bottom-right
    canvas.save();
    canvas.clipPath(Path()..addOval(sphereRect));
    canvas.drawCircle(
      center + Offset(sphereR * 0.48, sphereR * 0.52),
      sphereR * 0.85,
      Paint()
        ..shader = RadialGradient(
          colors: [
            warm.withValues(alpha: 0.68 * glowScale),
            _rose.withValues(alpha: 0.28 * glowScale),
            warm.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.5, 1.0],
        ).createShader(
          Rect.fromCircle(center: center + Offset(sphereR * 0.48, sphereR * 0.52), radius: sphereR * 0.85),
        ),
    );

    // Cool cyan caustic reflection at top-right
    canvas.drawCircle(
      center + Offset(sphereR * 0.38, -sphereR * 0.42),
      sphereR * 0.72,
      Paint()
        ..shader = RadialGradient(
          colors: [
            secondary.withValues(alpha: 0.50 * glowScale),
            secondary.withValues(alpha: 0.0),
          ],
        ).createShader(
          Rect.fromCircle(center: center + Offset(sphereR * 0.38, -sphereR * 0.42), radius: sphereR * 0.72),
        ),
    );

    // 4. Signature Daylight Wave filament inside the sphere
    final wavePath = Path();
    final spanX = sphereR * 1.32;
    final ampY = sphereR * 0.26;
    const samples = 28;
    for (var i = 0; i <= samples; i++) {
      final u = i / samples; // 0..1
      final x = center.dx - spanX / 2 + spanX * u;
      // Smooth envelope so ends taper gently inside the sphere
      final env = math.sin(u * math.pi);
      final y = center.dy - ampY * env * math.sin((u * 2 * math.pi) - wavePhase);
      if (i == 0) {
        wavePath.moveTo(x, y);
      } else {
        wavePath.lineTo(x, y);
      }
    }

    final filamentStroke = math.max(1.5, sphereR * (compact ? 0.20 : 0.135));
    if (!compact) {
      canvas.drawPath(
        wavePath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = filamentStroke * 2.4
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = secondary.withValues(alpha: 0.55)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, math.max(2.0, filamentStroke * 1.1)),
      );
    }
    canvas.drawPath(
      wavePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = filamentStroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = Colors.white.withValues(alpha: 0.96),
    );
    canvas.restore();

    // Specular glass rim around the sphere
    canvas.drawCircle(
      center,
      sphereR - 0.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(0.9, r * 0.025)
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.62),
            Colors.white.withValues(alpha: 0.12),
            secondary.withValues(alpha: 0.32),
          ],
        ).createShader(sphereRect),
    );
  }

  void _paintPhotonNode(
    Canvas canvas,
    Offset center,
    double orbitR,
    double angle,
    double orbitStroke,
    Color haloColor,
    bool compact,
  ) {
    final pos = Offset(
      center.dx + orbitR * math.cos(angle),
      center.dy + orbitR * math.sin(angle),
    );
    final nodeR = orbitStroke * (compact ? 0.68 : 0.78);
    if (!compact) {
      canvas.drawCircle(
        pos,
        nodeR * 2.1,
        Paint()
          ..color = haloColor.withValues(alpha: 0.55)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, math.max(2.0, nodeR * 1.1)),
      );
    }
    canvas.drawCircle(pos, nodeR, Paint()..color = Colors.white);
  }

  void _paintTile(Canvas canvas, Size size, double side, Offset center) {
    final rect = Rect.fromCenter(center: center, width: side, height: side);
    final radius = fullBleedTile ? 0.0 : side * 0.24;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));

    canvas.save();
    if (!fullBleedTile) canvas.clipRRect(rrect);

    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_inkTop, _inkBottom],
        ).createShader(rect),
    );

    // Subtle internal aurora glow on tile canvas
    canvas.drawCircle(
      Offset(rect.left + side * 0.25, rect.top + side * 0.20),
      side * 0.55,
      Paint()
        ..shader = RadialGradient(
          colors: [
            _iris.withValues(alpha: 0.22),
            _iris.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: Offset(rect.left + side * 0.25, rect.top + side * 0.20), radius: side * 0.55)),
    );
    canvas.restore();

    if (!fullBleedTile) {
      canvas.drawRRect(
        rrect.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.0, side * 0.018)
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.white.withValues(alpha: 0.24),
              Colors.white.withValues(alpha: 0.06),
            ],
          ).createShader(rect),
      );
    }
  }

  @override
  bool shouldRepaint(LcLogoPainter o) =>
      o.showTile != showTile ||
      o.fullBleedTile != fullBleedTile ||
      o.tilePaddingRatio != tilePaddingRatio ||
      o.orbitAngle != orbitAngle ||
      o.wavePhase != wavePhase ||
      o.breath != breath ||
      o.progress != progress ||
      o.accent != accent ||
      o.isDark != isDark;
}
