import 'dart:ui' show Color;

import 'wave_program.dart';

export 'wave_program.dart';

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

/// The settings of a light without its live color: `config` (docs/protocol.md)
/// plus its waves, which protocol 2 and 3 keep in their own characteristics.
/// The unit of export, import and "copy to other lights".
class LightConfig {
  final String name;
  final Schedule schedule;
  final List<Preset> presets; // 4
  final WaveWeek waves;
  final (double, double)? loc; // latitude, longitude for sunrise/sunset points

  /// Algae control in force on the light: percent lower, until (UTC seconds).
  /// Read from the light only; not exported or copied to other lights.
  final (int, int)? dim;

  const LightConfig({
    required this.name,
    this.schedule = const Schedule(),
    this.presets = Preset.defaults,
    this.waves = const WaveWeek(),
    this.loc,
    this.dim,
  });

  /// Algae control's end, when it is on.
  DateTime? get dimUntil => dim == null ? null : DateTime.fromMillisecondsSinceEpoch(dim!.$2 * 1000);

  /// The first wave slot: the only one before protocol 3.
  WaveProgram get wave => waves[0];

  LightConfig copyWith({
    String? name,
    Schedule? schedule,
    List<Preset>? presets,
    WaveWeek? waves,
    (double, double)? loc,
    bool clearLoc = false,
  }) =>
      LightConfig(
        name: name ?? this.name,
        schedule: schedule ?? this.schedule,
        presets: presets ?? this.presets,
        waves: waves ?? this.waves,
        loc: clearLoc ? null : (loc ?? this.loc),
        dim: dim,
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'sched': schedule.toJson(),
        'presets': presets.map((p) => p.toJson()).toList(),
        'waves': waves.toJson(),
        if (loc != null) 'loc': [loc!.$1, loc!.$2],
      };

  /// Also reads files from app 2.1 and older, with one "wave".
  static LightConfig fromJson(Map<String, dynamic> j) {
    final ps = j['presets'];
    final l = j['loc'];
    final dm = j['dim'];
    return LightConfig(
      name: j['name'] as String? ?? '',
      schedule: j['sched'] is Map ? Schedule.fromJson(Map<String, dynamic>.from(j['sched'])) : const Schedule(),
      presets: ps is List && ps.length == 4 ? ps.map((p) => Preset.fromJson(p as List)).toList() : Preset.defaults,
      waves: j['waves'] is List
          ? WaveWeek.fromJson(j['waves'])
          : j['wave'] is Map
              ? const WaveWeek().withSlot(0, WaveProgram.fromJson(Map<String, dynamic>.from(j['wave'])))
              : const WaveWeek(),
      loc: l is List && l.length == 2 && l[0] is num && l[1] is num
          ? ((l[0] as num).toDouble(), (l[1] as num).toDouble())
          : null,
      dim: dm is List && dm.length == 2 && dm[0] is num && dm[1] is num && (dm[0] as num) > 0
          ? ((dm[0] as num).toInt(), (dm[1] as num).toInt())
          : null,
    );
  }
}
