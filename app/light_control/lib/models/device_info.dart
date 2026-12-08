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

  static DeviceInfo fromJson(Map<String, dynamic> j) => DeviceInfo(
        proto: (j['proto'] as num?)?.toInt() ?? 0,
        fw: j['fw'] as String? ?? '?',
        build: j['build'] as String? ?? '',
        uptime: (j['uptime'] as num?)?.toInt() ?? 0,
        heap: (j['heap'] as num?)?.toInt() ?? 0,
        maxBlock: (j['maxBlock'] as num?)?.toInt() ?? 0,
        reset: j['reset'] as String? ?? '',
        clockSet: j['clockSet'] == 1,
        clock: (j['clock'] as num?)?.toInt() ?? -1,
        mac: (j['mac'] as String? ?? '').toLowerCase(),
        conns: (j['conns'] as num?)?.toInt() ?? 0,
        date: j['date'] as String?,
        weekday: (j['wd'] as num?)?.toInt() ?? -1,
        tz: j['tz'] as String? ?? '',
        sun: j['sun'] is List && (j['sun'] as List).length == 2
            ? SunTimes(((j['sun'] as List)[0] as num).toInt(), ((j['sun'] as List)[1] as num).toInt())
            : SunTimes.fallback,
        loc: j['loc'] is List && (j['loc'] as List).length == 2
            ? (((j['loc'] as List)[0] as num).toDouble(), ((j['loc'] as List)[1] as num).toDouble())
            : null,
        moon: (j['moon'] as num?)?.toInt(),
      );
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
