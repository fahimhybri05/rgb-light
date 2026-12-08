import 'dart:math' as math;

import '../models/wave_program.dart' show SunTimes;

/// Sunrise and sunset for [lat], [lon] on the date [y]-[m]-[d], in local
/// seconds after midnight. The "Almanac for Computers" method (zenith 90.833°),
/// the same as sunTimes() in firmware/light_control/clock_wave.cpp; the two
/// agree within about a minute. Polar day gives 00:00–23:59:59, polar night
/// noon–noon. [offsetAt] gives the UTC offset in force at a UTC moment; the
/// phone's own time zone by default.
SunTimes sunTimesFor(double lat, double lon, int y, int m, int d, {Duration Function(DateTime utc)? offsetAt}) {
  final day0 = DateTime.utc(y, m, d);
  final n = day0.difference(DateTime.utc(y, 1, 1)).inDays + 1;
  final rr = _utcHours(n, true, lat, lon), ss = _utcHours(n, false, lat, lon);
  final r = rr.h, s = ss.h;
  if (r == null || s == null) {
    // decided by the sun itself, not the month: near the poles a polar day
    // can start before the equinox
    final up = (rr.polar != 0 ? rr.polar : ss.polar) > 0;
    return up ? const SunTimes(0, 86399) : const SunTimes(43200, 43200);
  }
  final off = offsetAt ?? (DateTime u) => u.toLocal().timeZoneOffset;
  int toLocal(double utcH) {
    final at = day0.add(Duration(seconds: (utcH * 3600).round()));
    final l = at.add(off(at));
    return l.hour * 3600 + l.minute * 60 + l.second;
  }

  return SunTimes(toLocal(r), toLocal(s));
}

/// Today's sun times on the phone, for a location.
SunTimes sunToday(double lat, double lon) {
  final now = DateTime.now();
  return sunTimesFor(lat, lon, now.year, now.month, now.day);
}

/// [polar]: 1 the sun stays up all day, -1 it stays down; [h] is then null.
({double? h, int polar}) _utcHours(int n, bool rising, double lat, double lon) {
  const d2r = math.pi / 180;
  double mod(double a, double m) => a - m * (a / m).floorToDouble();
  final lngHour = lon / 15;
  final t = n + ((rising ? 6 : 18) - lngHour) / 24;
  final m = 0.9856 * t - 3.289;
  final l = mod(m + 1.916 * math.sin(m * d2r) + 0.020 * math.sin(2 * m * d2r) + 282.634, 360);
  var ra = mod(math.atan(0.91764 * math.tan(l * d2r)) / d2r, 360);
  ra += (l / 90).floorToDouble() * 90 - (ra / 90).floorToDouble() * 90;
  ra /= 15;
  final sinDec = 0.39782 * math.sin(l * d2r);
  final cosDec = math.cos(math.asin(sinDec));
  final cosH = (math.cos(90.833 * d2r) - sinDec * math.sin(lat * d2r)) / (cosDec * math.cos(lat * d2r));
  if (cosH > 1 || cosH < -1) return (h: null, polar: cosH < -1 ? 1 : -1);
  final h = (rising ? 360 - math.acos(cosH) / d2r : math.acos(cosH) / d2r) / 15;
  final tt = h + ra - 0.06571 * t - 6.622;
  return (h: mod(tt - lngHour, 24), polar: 0);
}
