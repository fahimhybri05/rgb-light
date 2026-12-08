import 'wave_program.dart' show SunTimes;

/// The `info` characteristic (docs/protocol.md, "Info").
class DeviceInfo {
  final int proto;
  final String fw;
  final String build;
  final int uptime; // s
  final int heap, maxBlock;
  final String reset;
  final bool clockSet;
  final int clock; // minutes, -1 if not set
  final String mac;
  final int conns;
  // protocol 3
  final String? date; // "YYYY-MM-DD" when the light knows the date
  final int weekday; // 0 Sunday, -1 unknown
  final String tz; // POSIX time zone rule
  final SunTimes sun; // today's, as the light works them out
  final (double, double)? loc; // latitude, longitude
  final int? moon; // moon lit tonight, % (protocol 4)

  const DeviceInfo({
    required this.proto,
    required this.fw,
    this.build = '',
    this.uptime = 0,
    this.heap = 0,
    this.maxBlock = 0,
    this.reset = '',
    this.clockSet = false,
    this.clock = -1,
    this.mac = '',
    this.conns = 0,
    this.date,
    this.weekday = -1,
    this.tz = '',
    this.sun = SunTimes.fallback,
    this.loc,
    this.moon,
  });

  /// Fields of an unexpected type are read as missing instead of throwing.
  static DeviceInfo fromJson(Map<String, dynamic> j) {
    int? i(String k) => j[k] is num ? (j[k] as num).toInt() : null;
    String? s(String k) => j[k] is String ? j[k] as String : null;
    // a list of exactly two numbers, or null
    List<num>? pair(String k) {
      final v = j[k];
      return v is List && v.length == 2 && v[0] is num && v[1] is num ? [v[0] as num, v[1] as num] : null;
    }

    final sun = pair('sun'), loc = pair('loc');
    return DeviceInfo(
      proto: i('proto') ?? 0,
      fw: s('fw') ?? '?',
      build: s('build') ?? '',
      uptime: i('uptime') ?? 0,
      heap: i('heap') ?? 0,
      maxBlock: i('maxBlock') ?? 0,
      reset: s('reset') ?? '',
      clockSet: j['clockSet'] == 1,
      clock: i('clock') ?? -1,
      mac: (s('mac') ?? '').toLowerCase(),
      conns: i('conns') ?? 0,
      date: s('date'),
      weekday: i('wd') ?? -1,
      tz: s('tz') ?? '',
      sun: sun == null ? SunTimes.fallback : SunTimes(sun[0].toInt(), sun[1].toInt()),
      loc: loc == null ? null : (loc[0].toDouble(), loc[1].toDouble()),
      moon: i('moon'),
    );
  }
}

/// Compare dotted versions: negative if a < b.
int compareVersions(String a, String b) {
  final pa = a.split('.').map((s) => int.tryParse(s) ?? 0).toList();
  final pb = b.split('.').map((s) => int.tryParse(s) ?? 0).toList();
  for (var i = 0; i < 3; i++) {
    final x = i < pa.length ? pa[i] : 0, y = i < pb.length ? pb[i] : 0;
    if (x != y) return x - y;
  }
  return 0;
}
