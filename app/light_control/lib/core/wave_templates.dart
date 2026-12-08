import '../models/wave_program.dart';
import 'wave_curve.dart' show hhmm;

/// A named wave shape: a built-in one, or one the user saved (kept in the store).
class WaveTemplate {
  final String id;
  final String name;
  final String detail;
  final WaveProgram wave;
  final bool builtIn;

  const WaveTemplate({required this.id, required this.name, this.detail = '', required this.wave, this.builtIn = false});

  /// [detail] with its times, written `{minutes}`, in the app's clock format.
  String get detailText => detail.replaceAllMapped(RegExp(r'\{(\d+)\}'), (m) => hhmm(int.parse(m[1]!)));

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'wave': wave.toJson()};

  static WaveTemplate fromJson(Map<String, dynamic> j) => WaveTemplate(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? 'Wave',
        wave: j['wave'] is Map ? WaveProgram.fromJson(Map<String, dynamic>.from(j['wave'] as Map)) : const WaveProgram(),
      );
}

const _warm = 0xFF8A3D;
const _amber = 0xFFB066;
const _white = 0xFFF2E0;
const _cool = 0xDDE8FF;
const _dusk = 0x6A3DFF;
const _night = 0x1A2A8C;
const _teal = 0x00C2A8;
const _green = 0x2BE07A;
const _violet = 0x8E4DFF;
const _sea = 0x0077FF;

// sun-anchored points: offsets from sunrise or sunset
const _rise = WaveAnchor.sunrise;
const _set = WaveAnchor.sunset;
const _smooth = WaveStyle.smooth;
const _line = WaveStyle.linear;
const _hold = WaveStyle.hold;

/// Built-in shapes. Applying one replaces the points and pulses being edited.
const kWaveTemplates = [
  WaveTemplate(
    id: 'daylight',
    name: 'Daylight',
    detail: 'Dim at night, full from mid-morning to afternoon',
    builtIn: true,
    wave: WaveProgram(curveOn: true, points: WaveProgram.daylightPoints, pulses: [WavePulse(on: false)]),
  ),
  WaveTemplate(
    id: 'sun',
    name: 'Sunrise to sunset',
    detail: 'Deep blue night, orange dawn, white noon, violet dusk',
    builtIn: true,
    wave: WaveProgram(
      curveOn: true,
      colorOn: true,
      points: [
        WavePoint(0, 2, _night),
        WavePoint(5 * 3600 + 45 * 60, 2, _night),
        WavePoint(6 * 3600 + 30 * 60, 35, _warm),
        WavePoint(8 * 3600, 80, _amber),
        WavePoint(12 * 3600, 100, _white),
        WavePoint(17 * 3600, 90, _white),
        WavePoint(19 * 3600, 55, _warm),
        WavePoint(20 * 3600 + 30 * 60, 25, _dusk),
        WavePoint(22 * 3600, 4, _night),
      ],
      pulses: [WavePulse(on: false)],
    ),
  ),
  WaveTemplate(
    id: 'wake',
    name: 'Sleep and wake',
    detail: 'Off overnight, warm light fades up from {390}',
    builtIn: true,
    wave: WaveProgram(
      curveOn: true,
      colorOn: true,
      points: [
        WavePoint(0, 0, _warm),
        WavePoint(6 * 3600 + 30 * 60, 0, _warm),
        WavePoint(7 * 3600, 60, _amber),
        WavePoint(7 * 3600 + 30 * 60, 100, _white),
        WavePoint(21 * 3600 + 30 * 60, 70, _amber),
        WavePoint(22 * 3600 + 30 * 60, 10, _warm),
        WavePoint(23 * 3600, 0, _warm),
      ],
      pulses: [WavePulse(on: false)],
    ),
  ),
  WaveTemplate(
    id: 'focus',
    name: 'Focus hours',
    detail: 'Bright cool white {540} to {1020}, soft otherwise',
    builtIn: true,
    wave: WaveProgram(
      curveOn: true,
      colorOn: true,
      points: [
        WavePoint(8 * 3600 + 30 * 60, 20, _amber),
        WavePoint(9 * 3600, 100, _cool),
        WavePoint(17 * 3600, 100, _cool),
        WavePoint(18 * 3600, 40, _amber),
        WavePoint(23 * 3600, 10, _warm),
      ],
      pulses: [WavePulse(on: false)],
    ),
  ),
  WaveTemplate(
    id: 'candle',
    name: 'Candle evening',
    detail: 'Warm and low after sunset, with a gentle flicker',
    builtIn: true,
    wave: WaveProgram(
      curveOn: true,
      colorOn: true,
      points: [
        WavePoint(17 * 3600, 90, _white),
        WavePoint(18 * 3600 + 30 * 60, 45, _amber),
        WavePoint(20 * 3600, 30, _warm),
        WavePoint(23 * 3600 + 30 * 60, 8, _warm),
      ],
      pulses: [WavePulse(start: 18 * 3600, end: 23 * 3600 + 1800, low: 78, high: 100, periodMs: 1500)],
    ),
  ),
  WaveTemplate(
    id: 'breathe',
    name: 'Slow breathing',
    detail: 'Calm 6-second breaths in the evening, brightness unchanged by day',
    builtIn: true,
    wave: WaveProgram(
      points: WaveProgram.daylightPoints,
      pulses: [WavePulse(start: 20 * 3600, end: 23 * 3600, low: 15, high: 100, periodMs: 6000)],
    ),
  ),
  WaveTemplate(
    id: 'follow-sun',
    name: 'Follow the sun',
    detail: 'Brightens from just before sunrise, warms and dims after sunset',
    builtIn: true,
    wave: WaveProgram(
      curveOn: true,
      colorOn: true,
      points: [
        WavePoint(-30 * 60, 4, _warm, _rise),
        WavePoint(60 * 60, 70, _amber, _rise),
        WavePoint(3 * 3600, 100, _white, _rise),
        WavePoint(-2 * 3600, 100, _white, _set),
        WavePoint(0, 55, _amber, _set),
        WavePoint(2 * 3600, 18, _warm, _set),
        WavePoint(23 * 3600 + 30 * 60, 3, _night),
      ],
      pulses: [WavePulse(on: false)],
    ),
  ),
  WaveTemplate(
    id: 'sun-alarm',
    name: 'Wake with the sun',
    detail: 'A 45-minute straight rise ending at sunrise, then daylight',
    builtIn: true,
    wave: WaveProgram(
      curveOn: true,
      colorOn: true,
      points: [
        WavePoint(-45 * 60, 0, _warm, _rise, _line),
        WavePoint(-15 * 60, 45, _amber, _rise, _line),
        WavePoint(0, 85, _white, _rise),
        WavePoint(2 * 3600, 100, _cool, _rise),
        WavePoint(-60 * 60, 90, _white, _set),
        WavePoint(90 * 60, 25, _warm, _set),
        WavePoint(22 * 3600 + 30 * 60, 0, _warm),
      ],
      pulses: [WavePulse(on: false)],
    ),
  ),
  WaveTemplate(
    id: 'steps',
    name: 'Three steps',
    detail: 'Fixed levels that switch at set times: day, evening, night',
    builtIn: true,
    wave: WaveProgram(
      curveOn: true,
      colorOn: true,
      points: [
        WavePoint(7 * 3600, 100, _white, WaveAnchor.clock, _hold),
        WavePoint(20 * 3600, 45, _amber, WaveAnchor.clock, _hold),
        WavePoint(22 * 3600 + 30 * 60, 6, _warm, WaveAnchor.clock, _hold),
      ],
      pulses: [WavePulse(on: false)],
    ),
  ),
  WaveTemplate(
    id: 'fireplace',
    name: 'Fireplace',
    detail: 'Flickering warm light from {1080} to midnight',
    builtIn: true,
    wave: WaveProgram(
      curveOn: true,
      colorOn: true,
      points: [
        WavePoint(8 * 3600, 100, _white),
        WavePoint(17 * 3600, 90, _white),
        WavePoint(18 * 3600, 60, _warm),
        WavePoint(23 * 3600 + 45 * 60, 30, _warm),
      ],
      pulses: [WavePulse(shape: PulseShape.candle, start: 18 * 3600, end: 0, low: 55, high: 100, periodMs: 700)],
    ),
  ),
  WaveTemplate(
    id: 'aurora',
    name: 'Aurora',
    detail: 'Green, teal and violet drifting through the evening',
    builtIn: true,
    wave: WaveProgram(
      curveOn: true,
      colorOn: true,
      points: [
        WavePoint(7 * 3600, 100, _white),
        WavePoint(18 * 3600, 90, _white, WaveAnchor.clock, _smooth),
        WavePoint(19 * 3600, 70, _green),
        WavePoint(20 * 3600, 60, _teal),
        WavePoint(21 * 3600, 55, _violet),
        WavePoint(22 * 3600, 45, _green),
        WavePoint(23 * 3600, 20, _violet),
        WavePoint(23 * 3600 + 50 * 60, 2, _night),
      ],
      pulses: [WavePulse(shape: PulseShape.triangle, start: 19 * 3600, end: 23 * 3600, low: 70, high: 100, periodMs: 20 * 60 * 1000)],
    ),
  ),
  WaveTemplate(
    id: 'ocean',
    name: 'Ocean',
    detail: 'Deep blue swell, slow 10-second waves all evening',
    builtIn: true,
    wave: WaveProgram(
      curveOn: true,
      colorOn: true,
      points: [
        WavePoint(7 * 3600, 100, _cool),
        WavePoint(18 * 3600, 80, _cool),
        WavePoint(19 * 3600, 60, _sea),
        WavePoint(22 * 3600, 35, _teal),
        WavePoint(23 * 3600 + 30 * 60, 5, _night),
      ],
      pulses: [WavePulse(start: 19 * 3600, end: 23 * 3600 + 30 * 60, low: 55, high: 100, periodMs: 10000)],
    ),
  ),
  WaveTemplate(
    id: 'wind-down',
    name: 'Wind-down beat',
    detail: 'A slow heartbeat at bedtime, 50 beats a minute, then dark',
    builtIn: true,
    wave: WaveProgram(
      curveOn: true,
      colorOn: true,
      points: [
        WavePoint(7 * 3600, 100, _white),
        WavePoint(20 * 3600, 70, _amber),
        WavePoint(22 * 3600, 25, _warm),
        WavePoint(23 * 3600, 0, _warm),
      ],
      pulses: [WavePulse(shape: PulseShape.heartbeat, start: 22 * 3600, end: 23 * 3600, low: 35, high: 100, periodMs: 1200)],
    ),
  ),
];
