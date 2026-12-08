import 'dart:ui' show Color;

/// One preset tile as the device reports it in `state.p`: the color it shows
/// (switched-off channels dark) and its brightness.
class PresetSwatch {
  final int rgb; // 0xRRGGBB
  final int bright; // 0-100

  const PresetSwatch(this.rgb, this.bright);

  Color get color => Color(0xFF000000 | rgb);

  @override
  bool operator ==(Object other) =>
      other is PresetSwatch && other.rgb == rgb && other.bright == bright;

  @override
  int get hashCode => Object.hash(rgb, bright);
}

/// Live state of a light: the `state` characteristic (docs/protocol.md, "State").
class LightState {
  final int seq;
  final int r, g, b; // stored color, 0-255
  final int bright; // brightness set by hand, 0-100
  final bool on;
  final int channels; // bit 0 red, bit 1 green, bit 2 blue
  final bool waveActive;
  final int brightNow; // brightness in force, wave included
  final bool waveHeld;
  final int waveRev; // bumps when the wave changes (protocol 2); -1 unknown
  final int waveSlot; // wave slot in force today (protocol 3); -1 none, -2 unknown
  final int? waveRgb; // the wave's color in force now, if it sets one
  final bool identifying;
  final List<PresetSwatch> presets;

  /// When feeding light ends (protocol 4, `fd`); null when not feeding.
  final DateTime? feedEnds;

  const LightState({
    this.seq = 0,
    this.r = 255,
    this.g = 255,
    this.b = 255,
    this.bright = 100,
    this.on = false,
    this.channels = 7,
    this.waveActive = false,
    this.brightNow = 100,
    this.waveHeld = false,
    this.waveRev = -1,
    this.waveSlot = -2,
    this.waveRgb,
    this.identifying = false,
    this.presets = const [],
    this.feedEnds,
  });

  /// Feeding light is on now.
  bool get feeding => feedEnds != null && feedEnds!.isAfter(DateTime.now());

  /// Whole minutes of feeding left, rounded up.
  int get feedMinutesLeft => feeding ? (feedEnds!.difference(DateTime.now()).inSeconds + 59) ~/ 60 : 0;

  bool channelOn(int i) => (channels >> i) & 1 == 1;

  /// The stored color, all channels.
  Color get color => Color.fromARGB(255, r, g, b);

  /// The color the LED shows: the wave's color when it sets one, switched-off channels dark.
  Color get shownColor => Color(0xFF000000 | shownRgb);

  int get shownRgb {
    final c = waveRgb ?? (r << 16 | g << 8 | b);
    return (channelOn(0) ? (c >> 16) & 0xFF : 0) << 16 |
        (channelOn(1) ? (c >> 8) & 0xFF : 0) << 8 |
        (channelOn(2) ? c & 0xFF : 0);
  }

  LightState copyWith({
    int? r,
    int? g,
    int? b,
    int? bright,
    bool? on,
    int? channels,
    int? brightNow,
    bool? waveHeld,
  }) =>
      LightState(
        seq: seq,
        r: r ?? this.r,
        g: g ?? this.g,
        b: b ?? this.b,
        bright: bright ?? this.bright,
        on: on ?? this.on,
        channels: channels ?? this.channels,
        waveActive: waveActive,
        brightNow: brightNow ?? this.brightNow,
        waveHeld: waveHeld ?? this.waveHeld,
        waveRev: waveRev,
        waveSlot: waveSlot,
        waveRgb: waveRgb,
        identifying: identifying,
        presets: presets,
        feedEnds: feedEnds,
      );
}
