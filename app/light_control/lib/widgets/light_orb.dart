import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/tokens.dart';

/// Signature element of "Afterglow": a luminous glass sphere representing a
/// light. Glow scales with [brightness]; an off light renders as smoky glass.
class LightOrb extends StatelessWidget {
  final Color color;
  final bool on;
  final int brightness; // 0-100
  final double glow; // 0 = none, 1 = full
  final double? size;
  final String? heroTag;
  final Widget? child;

  const LightOrb({
    super.key,
    required this.color,
    required this.on,
    this.brightness = 100,
    this.glow = 1.0,
    this.size,
    this.heroTag,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final targetColor = on ? color : p.offOrb;
    final targetLevel = on ? brightness.clamp(0, 100) / 100.0 : 0.0;

    Widget orb = TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: targetColor),
      duration: Lc.settle,
      curve: Lc.curve,
      builder: (context, c, _) => TweenAnimationBuilder<double>(
        tween: Tween(end: targetLevel),
        duration: Lc.settle,
        curve: Lc.curve,
        builder: (context, b, _) {
          return CustomPaint(
            painter: _OrbPainter(
              color: c ?? p.offOrb,
              level: b,
              glow: glow,
              on: on,
              offColor: p.offOrb,
              borderColor: p.border,
              isDark: p.isDark,
            ),
            child: child == null ? null : ClipOval(child: child),
          );
        },
      ),
    );

    if (size != null) {
      orb = SizedBox.square(dimension: size, child: orb);
    } else {
      orb = AspectRatio(aspectRatio: 1, child: orb);
    }

    if (heroTag != null) {
      orb = Hero(
        tag: heroTag!,
        flightShuttleBuilder: (_, anim, _, _, toCtx) => ScaleTransition(
          scale: Tween(begin: 1.0, end: 1.0).animate(anim),
          child: toCtx.widget,
        ),
        child: orb,
      );
    }
    return orb;
  }
}

class _OrbPainter extends CustomPainter {
  final Color color;
  final double level; // 0..1
  final double glow;
  final bool on;
  final Color offColor;
  final Color borderColor;
  final bool isDark;

  const _OrbPainter({
    required this.color,
    required this.level,
    required this.glow,
    required this.on,
    required this.offColor,
    required this.borderColor,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final side = math.min(size.width, size.height);
    final center = Offset(size.width / 2, size.height / 2);
    final radius = side / 2;
    if (radius <= 0) return;

    final lit = on && level > 0;
    if (lit && glow > 0) {
      final blur = math.max(8.0, radius * 0.65 * glow);
      canvas.drawCircle(
        center,
        radius * (0.95 + 0.12 * level * glow),
        Paint()
          ..color = color.withValues(alpha: (isDark ? 0.58 : 0.42) * level * glow)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur),
      );
    }

    final hsl = HSLColor.fromColor(color);
    final deep = hsl.withLightness((hsl.lightness * (isDark ? 0.35 : 0.55)).clamp(0, 1)).toColor();
    final core = lit ? Color.lerp(deep, color, 0.25 + 0.75 * level)! : offColor;
    final highlight = lit ? Color.lerp(core, Colors.white, 0.38 * level)! : Color.lerp(offColor, Colors.white, 0.14)!;

    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.28, -0.32),
          radius: 1.05,
          colors: lit ? [highlight, core, deep] : [highlight, offColor],
          stops: lit ? const [0.0, 0.48, 1.0] : const [0.0, 1.0],
        ).createShader(rect),
    );

    // Specular rim
    canvas.drawCircle(
      center,
      radius - 0.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = lit ? Colors.white.withValues(alpha: 0.28) : borderColor,
    );
  }

  @override
  bool shouldRepaint(_OrbPainter o) =>
      o.color != color ||
      o.level != level ||
      o.glow != glow ||
      o.on != on ||
      o.offColor != offColor ||
      o.borderColor != borderColor ||
      o.isDark != isDark;
}
