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
