import 'dart:ui' show Color;

/// Default daylight curve, same values as DAYLIGHT[] in the firmware.
const List<int> kDaylight = [
  5, 5, 5, 5, 5, 5, 15, 35, 60, 85, 100, 100, //
  100, 100, 100, 100, 90, 75, 60, 45, 30, 20, 10, 5,
];

/// A saved preset slot: `config.presets[i]` = [r, g, b, br, ch, en, at].
class Preset {
  final int r, g, b, bright, channels;
  final bool scheduled;
  final int at; // minutes after midnight

  const Preset({
    required this.r,
    required this.g,
    required this.b,
    this.bright = 100,
    this.channels = 7,
    this.scheduled = false,
    this.at = 0,
  });

  Color get shownColor => Color.fromARGB(
        255,
        channels & 1 != 0 ? r : 0,
        channels & 2 != 0 ? g : 0,
        channels & 4 != 0 ? b : 0,
      );

  Preset copyWith({bool? scheduled, int? at}) => Preset(
        r: r,
        g: g,
        b: b,
        bright: bright,
        channels: channels,
        scheduled: scheduled ?? this.scheduled,
        at: at ?? this.at,
      );

  List<int> toJson() => [r, g, b, bright, channels, scheduled ? 1 : 0, at];

  static Preset fromJson(List<dynamic> a) => Preset(
        r: _i(a, 0, 0),
        g: _i(a, 1, 0),
        b: _i(a, 2, 0),
        bright: _i(a, 3, 100),
        channels: _i(a, 4, 7),
        scheduled: _i(a, 5, 0) == 1,
        at: _i(a, 6, 0),
      );

  static int _i(List<dynamic> a, int i, int def) => i < a.length && a[i] is num ? (a[i] as num).toInt() : def;

  static const defaults = [
    Preset(r: 255, g: 150, b: 60, bright: 80, at: 19 * 60),
    Preset(r: 255, g: 0, b: 0, at: 20 * 60),
    Preset(r: 0, g: 0, b: 255, at: 21 * 60),
    Preset(r: 106, g: 0, b: 255, at: 22 * 60),
  ];
}

/// Daily on/off: `config.sched`.
class Schedule {
  final bool enabled;
  final int onAt, offAt; // minutes after midnight

  const Schedule({this.enabled = false, this.onAt = 18 * 60, this.offAt = 23 * 60});

  Schedule copyWith({bool? enabled, int? onAt, int? offAt}) => Schedule(
        enabled: enabled ?? this.enabled,
        onAt: onAt ?? this.onAt,
        offAt: offAt ?? this.offAt,
      );

  Map<String, dynamic> toJson() => {'en': enabled ? 1 : 0, 'ton': onAt, 'toff': offAt};

  static Schedule fromJson(Map<String, dynamic> j) => Schedule(
        enabled: j['en'] == 1,
        onAt: (j['ton'] as num?)?.toInt() ?? 18 * 60,
        offAt: (j['toff'] as num?)?.toInt() ?? 23 * 60,
      );
}

/// Light wave: `config.wave`.
class WaveConfig {
  final bool curveOn;
  final List<int> hours; // 24 values, 0-100
  final bool pulseOn;
  final int pulseFrom, pulseTo; // minutes; equal = all day
  final int pulseLow, pulseHigh; // %
  final double period; // seconds per breath, 0.5-60

  const WaveConfig({
    this.curveOn = false,
    this.hours = kDaylight,
    this.pulseOn = false,
    this.pulseFrom = 20 * 60,
    this.pulseTo = 23 * 60,
    this.pulseLow = 20,
    this.pulseHigh = 100,
    this.period = 4,
  });

  WaveConfig copyWith({
    bool? curveOn,
    List<int>? hours,
    bool? pulseOn,
    int? pulseFrom,
    int? pulseTo,
    int? pulseLow,
    int? pulseHigh,
    double? period,
  }) =>
      WaveConfig(
        curveOn: curveOn ?? this.curveOn,
        hours: hours ?? this.hours,
        pulseOn: pulseOn ?? this.pulseOn,
        pulseFrom: pulseFrom ?? this.pulseFrom,
        pulseTo: pulseTo ?? this.pulseTo,
        pulseLow: pulseLow ?? this.pulseLow,
        pulseHigh: pulseHigh ?? this.pulseHigh,
        period: period ?? this.period,
      );

  Map<String, dynamic> toJson() => {
        'ce': curveOn ? 1 : 0,
        'h': hours,
        'pe': pulseOn ? 1 : 0,
        'ps': pulseFrom,
        'pt': pulseTo,
        'pl': pulseLow,
        'ph': pulseHigh,
        'pp': period == period.roundToDouble() ? period.toInt() : period,
      };

  static WaveConfig fromJson(Map<String, dynamic> j) {
    final h = j['h'];
    return WaveConfig(
      curveOn: j['ce'] == 1,
      hours: h is List && h.length == 24 ? h.map((e) => (e as num).toInt().clamp(0, 100)).toList() : kDaylight,
      pulseOn: j['pe'] == 1,
      pulseFrom: (j['ps'] as num?)?.toInt() ?? 20 * 60,
      pulseTo: (j['pt'] as num?)?.toInt() ?? 23 * 60,
      pulseLow: (j['pl'] as num?)?.toInt() ?? 20,
      pulseHigh: (j['ph'] as num?)?.toInt() ?? 100,
      period: (j['pp'] as num?)?.toDouble() ?? 4,
    );
  }
}

/// The settings of a light without its live color: `config` (docs/protocol.md).
/// The unit of export, import and "copy to other lights".
class LightConfig {
  final String name;
  final Schedule schedule;
  final List<Preset> presets; // 4
  final WaveConfig wave;

  const LightConfig({
    required this.name,
    this.schedule = const Schedule(),
    this.presets = Preset.defaults,
    this.wave = const WaveConfig(),
  });

  LightConfig copyWith({String? name, Schedule? schedule, List<Preset>? presets, WaveConfig? wave}) => LightConfig(
        name: name ?? this.name,
        schedule: schedule ?? this.schedule,
        presets: presets ?? this.presets,
        wave: wave ?? this.wave,
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'sched': schedule.toJson(),
        'presets': presets.map((p) => p.toJson()).toList(),
        'wave': wave.toJson(),
      };

  static LightConfig fromJson(Map<String, dynamic> j) {
    final ps = j['presets'];
    return LightConfig(
      name: j['name'] as String? ?? '',
      schedule: j['sched'] is Map ? Schedule.fromJson(Map<String, dynamic>.from(j['sched'])) : const Schedule(),
      presets: ps is List && ps.length == 4 ? ps.map((p) => Preset.fromJson(p as List)).toList() : Preset.defaults,
      wave: j['wave'] is Map ? WaveConfig.fromJson(Map<String, dynamic>.from(j['wave'])) : const WaveConfig(),
    );
  }
}
