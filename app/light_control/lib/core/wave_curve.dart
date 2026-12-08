import 'dart:math' as math;
import 'dart:ui' show Color, Path, Size;

import '../models/wave_program.dart';
import 'time_format.dart';

/// The wave, exactly as the firmware computes it (curveAt/waveColor/waveBright
/// in firmware/light_control/clock_wave.cpp). The points are first placed on
/// today ([WaveProgram.resolve], with today's [SunTimes]). From each point to
/// the next the curve is a monotone cubic (PCHIP: smooth, never overshoots), a
/// straight line, or a hold, as the point's [WaveStyle] says; it wraps around
/// midnight. Colors fade the same way (smoothstep for smooth).
class WaveCurve {
  final List<WavePoint> pts; // resolved: clock times, sorted, unique

  WaveCurve(List<WavePoint> points, [SunTimes sun = SunTimes.fallback]) : pts = WaveProgram.resolve(points, sun);

  static const _day = WaveProgram.day;

  int get _n => pts.length;
  int _idx(int k) => (k % _n + _n) % _n;
  double _t(int k) => pts[_idx(k)].t + (k < 0 ? -1 : k ~/ _n) * _day.toDouble();
  double _v(int k) => pts[_idx(k)].br.toDouble();

  double _tangent(int k) {
    final h0 = _t(k) - _t(k - 1), h1 = _t(k + 1) - _t(k);
    final d0 = (_v(k) - _v(k - 1)) / h0, d1 = (_v(k + 1) - _v(k)) / h1;
    if (d0 * d1 <= 0) return 0;
    final w1 = 2 * h1 + h0, w2 = h1 + 2 * h0;
    return (w1 + w2) / (w1 / d0 + w2 / d1);
  }

  /// Segment holding second [x]: (i, x moved into [T(i), T(i+1))).
  (int, double) _segment(double x) {
    var i = _n - 1;
    for (var k = 0; k < _n; k++) {
      if (pts[k].t <= x) {
        i = k;
      } else {
        break;
      }
    }
    if (x < pts[0].t) x += _day;
    return (i, x);
  }

  /// Brightness %, at second [x] of the day (fractions allowed). Null without points.
  double? at(double x) {
    if (pts.isEmpty) return null;
    if (_n == 1) return pts[0].br.toDouble();
    final (i, xx) = _segment(x);
    final t0 = _t(i), h = _t(i + 1) - t0, s = (xx - t0) / h;
    switch (pts[_idx(i)].style) {
      case WaveStyle.hold:
        return _v(i);
      case WaveStyle.linear:
        return _v(i) + (_v(i + 1) - _v(i)) * s;
      case WaveStyle.smooth:
        final s2 = s * s, s3 = s2 * s;
        final v = (2 * s3 - 3 * s2 + 1) * _v(i) +
            (s3 - 2 * s2 + s) * h * _tangent(i) +
            (-2 * s3 + 3 * s2) * _v(i + 1) +
            (s3 - s2) * h * _tangent(i + 1);
        return v.clamp(0, 100).toDouble();
    }
  }

  /// Color at second [x]; points without a color use [own].
  int? colorAt(double x, int own) {
    if (pts.isEmpty) return null;
    int c(int k) => pts[_idx(k)].rgb ?? own;
    if (_n == 1) return c(0);
    final (i, xx) = _segment(x);
    final style = pts[_idx(i)].style;
    if (style == WaveStyle.hold) return c(i);
    var s = (xx - _t(i)) / (_t(i + 1) - _t(i));
    if (style == WaveStyle.smooth) s = s * s * (3 - 2 * s);
    final a = c(i), b = c(i + 1);
    int ch(int sh) {
      final x0 = (a >> sh) & 0xFF, x1 = (b >> sh) & 0xFF;
      return (x0 + (x1 - x0) * s + 0.5).floor().clamp(0, 255);
    }

    return ch(16) << 16 | ch(8) << 8 | ch(0);
  }

  /// The curve as a path in [size], for seconds [from]..[to] across, 100 % at the top.
  Path path(Size size, {double from = 0, double to = 86400, double pad = 0}) {
    final p = Path();
    if (pts.isEmpty) return p;
    final h = size.height - 2 * pad;
    final steps = math.max(2, size.width.round());
    for (var i = 0; i <= steps; i++) {
      final x = i / steps * size.width;
      final sec = from + (to - from) * i / steps;
      final y = pad + h - at(sec % _day)! / 100 * h;
      i == 0 ? p.moveTo(x, y) : p.lineTo(x, y);
    }
    return p;
  }
}

/// 0-1 hash of an integer, for the candle flicker (firmware hash01, lowbias32).
double hash01(int x) {
  x &= 0xFFFFFFFF;
  x ^= x >> 16;
  x = (x * 0x7feb352d) & 0xFFFFFFFF;
  x ^= x >> 15;
  x = (x * 0x846ca68b) & 0xFFFFFFFF;
  x ^= x >> 16;
  return (x & 0xFFFFFF) / 16777215;
}

/// Level of one pulse cycle, 0-1, [since] ms into the pulse window
/// (firmware pulseLevel).
double pulseLevel(PulseShape shape, int since, int period) {
  final p = (since % period) / period;
  switch (shape) {
    case PulseShape.triangle:
      return 1 - (2 * p - 1).abs();
    case PulseShape.blink:
      return p < 0.5 ? 1 : 0;
    case PulseShape.heartbeat:
      if (p < 0.14) return math.sin(math.pi * p / 0.14);
      if (p >= 0.22 && p < 0.36) return 0.7 * math.sin(math.pi * (p - 0.22) / 0.14);
      return 0;
    case PulseShape.candle:
      final k = since ~/ period;
      final a = hash01(k), b = hash01(k + 1), f = p * p * (3 - 2 * p);
      return a + (b - a) * f;
    case PulseShape.breathe:
      final w = (1 - math.cos(2 * math.pi * p)) * 0.5;
      return w * w;
  }
}

/// Brightness factor of [pulse] at [ms] after midnight, 0-1 (firmware waveBright).
double pulseFactor(WavePulse pulse, int ms) {
  final since = (ms - pulse.start * 1000) % 86400000;
  final w = pulseLevel(pulse.shape, since, pulse.periodMs);
  return (pulse.low + (pulse.high - pulse.low) * w) / 100;
}

/// Brightness % the wave gives at [ms] after midnight, given the brightness
/// set by hand. Same as waveBright() in the firmware.
double waveBrightAt(WaveProgram w, int ms, int manualBright, [SunTimes sun = SunTimes.fallback, double? moon]) {
  var b = manualBright.toDouble();
  if (w.curveOn && w.points.isNotEmpty) {
    b = WaveCurve(w.points, sun).at(ms / 1000)!;
    if (w.moonOn && b < 20) {
      // levels up to 10 % follow the moon, blending back to the curve by 20 %
      final f = moon ?? moonLight(DateTime.now());
      b *= b <= 10 ? f : f + (1 - f) * (b - 10) / 10;
    }
  }
  for (final u in w.pulses) {
    if (u.on && u.holds(ms ~/ 1000)) {
      b *= pulseFactor(u, ms);
      break;
    }
  }
  return b;
}

/// The moon's lit fraction at [at]: 0 at new moon, 1 at full. Same as
/// moonLight() in the firmware (mean month from the new moon of 2000-01-06).
double moonLight(DateTime at) {
  final days = (at.toUtc().millisecondsSinceEpoch / 1000 - 947182440) / 86400;
  var age = days % 29.530588853;
  if (age < 0) age += 29.530588853;
  return (1 - math.cos(2 * math.pi * age / 29.530588853)) / 2;
}

/// Light output, 0-1, for a brightness % along the CIE 1976 lightness curve:
/// what the firmware drives the LEDs with (lightOutput in light.cpp). Equal
/// brightness steps look equal; 50 % is 18 % of the power.
double lightOutput(double percent) {
  final l = percent.clamp(0, 100).toDouble();
  return l <= 8 ? l / 903.3 : math.pow((l + 16) / 116, 3).toDouble();
}

Color rgbColor(int rgb) => Color(0xFF000000 | rgb);

/// Seconds a day the curve is brighter than [over] % (the photoperiod, with
/// moonlight left out), sampled each minute. Null when the wave doesn't set
/// brightness.
int? lightSeconds(WaveProgram w, [SunTimes sun = SunTimes.fallback, double over = 5]) {
  if (!w.curveOn || w.points.isEmpty) return null;
  final c = WaveCurve(w.points, sun);
  var lit = 0;
  for (var s = 0; s < 86400; s += 60) {
    if ((c.at(s.toDouble()) ?? 0) > over) lit += 60;
  }
  return lit;
}

/// Light a day as "7 h 30 min".
String lightText(int seconds) {
  final h = seconds ~/ 3600, m = seconds ~/ 60 % 60;
  return m == 0 ? '$h h' : (h == 0 ? '$m min' : '$h h $m min');
}

/// Over this, planted tanks tend to grow algae.
const kAlgaeLightSeconds = 8 * 3600;

/// Minutes after midnight in the app's clock format: "18:30", or "6:30 PM".
/// [compact] gives "6 PM" for a whole hour on the 12-hour clock (chart labels).
String hhmm(int minutes, {bool compact = false}) => hhmmss(minutes % 1440 * 60, short: true, compact: compact);

/// Seconds after midnight in the app's clock format: "18:30:15", or
/// "6:30:15 PM". Seconds are left out when zero if [short]; [compact] gives
/// "6 PM" for a whole hour on the 12-hour clock.
String hhmmss(int seconds, {bool short = false, bool compact = false}) {
  final h = seconds ~/ 3600 % 24, m = seconds ~/ 60 % 60, s = seconds % 60;
  final mm = m.toString().padLeft(2, '0'), ss = s.toString().padLeft(2, '0');
  if (appUse24h) {
    final base = '${h.toString().padLeft(2, '0')}:$mm';
    return short && s == 0 ? base : '$base:$ss';
  }
  if (compact && m == 0 && s == 0) return '${hour12(h)} ${amPm(h)}';
  final base = '${hour12(h)}:$mm';
  return '${short && s == 0 ? base : '$base:$ss'} ${amPm(h)}';
}

/// A period in words: "0.5 s", "45 s", "2 min 30 s", "1 h 15 min".
String periodText(int ms) {
  if (ms < 60000) {
    final s = ms / 1000;
    return '${s == s.roundToDouble() ? s.toInt() : s.toStringAsFixed(1)} s';
  }
  final total = ms ~/ 1000, h = total ~/ 3600, m = total ~/ 60 % 60, s = total % 60;
  return [if (h > 0) '$h h', if (m > 0) '$m min', if (s > 0 && h == 0) '$s s'].join(' ');
}
