import 'dart:ui' show Offset, Path, Size;

/// The daylight curve, exactly as the firmware computes it (curveCtrl/curveAt in
/// firmware/light_control/clock_wave.cpp): per hour a cubic Bezier through the two
/// hour values, control values from the neighbours (Catmull-Rom), clamped to 0-100.
class WaveCurve {
  final List<int> hours; // 24

  const WaveCurve(this.hours);

  (double, double) _ctrl(int i) {
    final p0 = hours[(i + 23) % 24].toDouble(), p1 = hours[i].toDouble();
    final p2 = hours[(i + 1) % 24].toDouble(), p3 = hours[(i + 2) % 24].toDouble();
    return ((p1 + (p2 - p0) / 6).clamp(0, 100).toDouble(), (p2 - (p3 - p1) / 6).clamp(0, 100).toDouble());
  }

  /// Brightness %, at ms after midnight.
  double at(int ms) {
    final i = (ms ~/ 3600000) % 24;
    final t = (ms % 3600000) / 3600000.0, u = 1 - t;
    final (c1, c2) = _ctrl(i);
    return u * u * u * hours[i] + 3 * u * u * t * c1 + 3 * u * t * t * c2 + t * t * t * hours[(i + 1) % 24];
  }

  /// The curve as a path in [size]: x = 24 h across, y = 100 % at the top.
  Path path(Size size, {double pad = 4}) {
    final h = size.height - 2 * pad;
    double y(double v) => pad + h - v / 100 * h;
    final dx = size.width / 24;
    final p = Path()..moveTo(0, y(hours[0].toDouble()));
    for (var i = 0; i < 24; i++) {
      final (c1, c2) = _ctrl(i);
      p.cubicTo(i * dx + dx / 3, y(c1), i * dx + 2 * dx / 3, y(c2), (i + 1) * dx, y(hours[(i + 1) % 24].toDouble()));
    }
    return p;
  }

  /// The hour and value a touch at [pos] in [size] means.
  static (int, int) hit(Offset pos, Size size, {double pad = 4}) {
    final hour = ((pos.dx / size.width) * 24).round() % 24;
    final v = ((size.height - pad - pos.dy) / (size.height - 2 * pad) * 100).round().clamp(0, 100);
    return (hour < 0 ? 0 : hour, v);
  }
}

/// "HH:MM" for minutes after midnight.
String hhmm(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';
