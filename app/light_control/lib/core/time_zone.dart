/// The phone's time zone as a POSIX TZ rule ("CET-1CEST,M3.5.0,M10.5.0/3"), for
/// the light: it keeps UTC and turns it into local time with this rule, daylight
/// saving included, without the phone.
///
/// Dart has no time zone database, only the offset in force at a moment, so
/// the rule is worked out by finding this year's offset changes. Each change
/// becomes "month, week of the month, weekday / local time", which is how
/// nearly every daylight saving rule is written; the "last week" form (week 5)
/// is used when the change falls in the month's last seven days.
///
/// [offsetAt] gives the UTC offset in force at a UTC moment; the phone's own
/// time zone by default. [year] defaults to the current one.
String posixTz({Duration Function(DateTime utc)? offsetAt, int? year}) {
  final off = offsetAt ?? (DateTime u) => u.toLocal().timeZoneOffset;
  final y = year ?? DateTime.now().toUtc().year;

  // offset changes this year: (UTC moment, offset before, offset after)
  final changes = <(DateTime, Duration, Duration)>[];
  var t = DateTime.utc(y, 1, 1);
  var prev = off(t);
  final end = DateTime.utc(y + 1, 1, 1);
  while (t.isBefore(end)) {
    final next = t.add(const Duration(hours: 6));
    final o = off(next);
    if (o != prev) {
      // narrow it down to the minute
      var lo = t, hi = next;
      while (hi.difference(lo).inMinutes > 1) {
        final mid = lo.add(Duration(minutes: hi.difference(lo).inMinutes ~/ 2));
        if (off(mid) == prev) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
      changes.add((hi, prev, o));
      prev = o;
    }
    t = next;
  }

  if (changes.length != 2) return _name(prev) + _offset(prev);
  // standard time is the smaller offset
  final toDst = changes.firstWhere((c) => c.$3 > c.$2, orElse: () => changes[0]);
  final toStd = changes.firstWhere((c) => !identical(c, toDst));
  final std = toDst.$2, dst = toDst.$3;
  var rule = '${_name(std)}${_offset(std)}${_name(dst)}';
  if (dst - std != const Duration(hours: 1)) rule += _offset(dst);
  return '$rule,${_when(toDst.$1, toDst.$2)},${_when(toStd.$1, toStd.$2)}';
}

// "<+0530>": a name for an offset, since Dart gives no zone abbreviations
String _name(Duration o) {
  final m = o.inMinutes.abs();
  final hh = (m ~/ 60).toString().padLeft(2, '0'), mm = (m % 60).toString().padLeft(2, '0');
  return '<${o.isNegative ? '-' : '+'}$hh${mm == '00' ? '' : mm}>';
}

// POSIX offsets count west of Greenwich: UTC+5:30 is "-5:30"
String _offset(Duration o) {
  final m = -o.inMinutes;
  final a = m.abs();
  return '${m < 0 ? '-' : ''}${a ~/ 60}${a % 60 == 0 ? '' : ':${(a % 60).toString().padLeft(2, '0')}'}';
}

// "M3.5.0/2": month, week (5 = last), weekday (0 Sunday), local time before the change
String _when(DateTime utc, Duration before) {
  final l = utc.add(before);
  final dim = DateTime.utc(l.year, l.month + 1, 0).day;
  final week = l.day + 7 > dim ? 5 : (l.day - 1) ~/ 7 + 1;
  final secs = l.hour * 3600 + l.minute * 60;
  var time = '';
  if (secs != 2 * 3600) {
    time = '/${l.hour}${l.minute == 0 ? '' : ':${l.minute.toString().padLeft(2, '0')}'}';
  }
  return 'M${l.month}.$week.${l.weekday % 7}$time';
}
