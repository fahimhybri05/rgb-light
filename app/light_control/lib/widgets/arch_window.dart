import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/tokens.dart';

/// The app's signature shape: an arch-topped window glowing with a light's
/// color. Used for light tiles, the detail preview and scene swatches. The glow
/// (the only shadow in the app) scales with brightness; an off light is dim glass.
class ArchWindow extends StatelessWidget {
  final Color color;
  final bool on;
  final int brightness; // 0-100
  final Widget? child;
  final double glow; // 0 = none, 1 = full; tiles use less than the hero

  const ArchWindow({
    super.key,
    required this.color,
    required this.on,
    this.brightness = 100,
    this.child,
    this.glow = 1,
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: on ? color : Lc.offGlass),
      duration: Lc.settle,
      curve: Lc.curve,
      builder: (context, c, _) => TweenAnimationBuilder<double>(
        tween: Tween(end: on ? brightness.clamp(0, 100) / 100 : 0),
        duration: Lc.settle,
        curve: Lc.curve,
        builder: (context, b, _) => CustomPaint(
          painter: _ArchPainter(color: c ?? Lc.offGlass, level: b, glow: glow, on: on),
          child: child == null ? null : ClipPath(clipper: _ArchClipper(), child: child),
        ),
      ),
    );
  }
}

Path archPath(Size s, {double bottomRadius = Lc.rPanel}) {
  final r = s.width / 2;
  final top = math.min(r, s.height / 2);
  return Path()
    ..moveTo(0, top)
    ..arcToPoint(Offset(s.width, top), radius: Radius.elliptical(r, top))
    ..lineTo(s.width, s.height - bottomRadius)
    ..quadraticBezierTo(s.width, s.height, s.width - bottomRadius, s.height)
    ..lineTo(bottomRadius, s.height)
    ..quadraticBezierTo(0, s.height, 0, s.height - bottomRadius)
    ..close();
}

class _ArchClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) => archPath(size);
  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

class _ArchPainter extends CustomPainter {
  final Color color;
  final double level; // 0..1
  final double glow;
  final bool on;

  _ArchPainter({required this.color, required this.level, required this.glow, required this.on});

  @override
  void paint(Canvas canvas, Size size) {
    final path = archPath(size);
    final lit = on && level > 0;
    if (lit && glow > 0) {
      // Light spilling into the room
      canvas.drawPath(
        path,
        Paint()
          ..color = color.withValues(alpha: 0.55 * level * glow)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 28 * glow),
      );
    }
    // The glass: brightest low in the window, where a lamp would sit
    final hsl = HSLColor.fromColor(color);
    final deep = hsl.withLightness((hsl.lightness * 0.35).clamp(0, 1)).toColor();
    final core = lit ? Color.lerp(deep, color, 0.25 + 0.75 * level)! : Lc.offGlass;
    canvas.drawPath(
      path,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, 0.35),
          radius: 0.95,
          colors: lit ? [Color.lerp(core, Colors.white, 0.25 * level)!, core, deep] : [Lc.offGlass, Lc.twilight],
          stops: lit ? const [0, 0.45, 1] : const [0, 1],
        ).createShader(Offset.zero & size),
    );
    // Rim: a thin edge so an off window still reads as a window
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = lit ? Colors.white.withValues(alpha: 0.18) : Lc.line,
    );
  }

  @override
  bool shouldRepaint(_ArchPainter o) => o.color != color || o.level != level || o.glow != glow || o.on != on;
}
