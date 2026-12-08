import '../models/wave_program.dart';
import 'wave_curve.dart' show hhmm;

/// A named wave shape: a built-in one, or one the user saved (kept in the store).
class WaveTemplate {
  final String id;
  final String name;
  final String detail;
  final WaveProgram wave;
  final bool builtIn;
  final String group; // one of [kTemplateGroups], for built-in ones

  const WaveTemplate({required this.id, required this.name, this.detail = '', required this.wave, this.builtIn = false, this.group = ''});

  /// [detail] with its times, written `{minutes}`, in the app's clock format.
  String get detailText => detail.replaceAllMapped(RegExp(r'\{(\d+)\}'), (m) => hhmm(int.parse(m[1]!)));

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'wave': wave.toJson()};

  static WaveTemplate fromJson(Map<String, dynamic> j) => WaveTemplate(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? 'Wave',
        wave: j['wave'] is Map ? WaveProgram.fromJson(Map<String, dynamic>.from(j['wave'] as Map)) : const WaveProgram(),
      );
}

// Colors, for RGB aquarium lights
const _plant = 0xFFE2F0; // white with extra red and blue, what plants use most
const _red = 0xFF9CC8; // pink: brings out red plants
const _day = 0xFFF4E8; // neutral daylight
const _cool = 0xE6EEFF; // cool white
const _dawn = 0xFF9A55; // sunrise orange
const _dusk = 0xFF7040; // sunset
const _moon = 0x2038D0; // moonlight blue
const _actinic = 0x3048FF; // reef blue
const _tannin = 0xFFB45A; // blackwater amber
const _storm = 0x8AA0C8; // grey-blue under clouds

const _rise = WaveAnchor.sunrise;
const _set = WaveAnchor.sunset;

int _t(int h, [int m = 0]) => h * 3600 + m * 60;

/// Groups shown in the wave editor, in order.
const kTemplateGroups = ['Planted tanks', 'Fish tanks', 'Reef and special'];

/// Built-in shapes for aquariums. Every day has a slow dawn and dusk (fish
/// startle at a light that switches on at once), and planted-tank days are
/// kept to 6-8 hours, the usual advice against algae. Applying one replaces
/// the points and pulses being edited.
final kWaveTemplates = [
  // ---------- planted ----------
  WaveTemplate(
    id: 'aq-low-tech',
    group: 'Planted tanks',
    name: 'Low-tech planted',
    detail: 'No CO₂: 6 hours at 60 %, {690} to {1020}',
    builtIn: true,
    wave: WaveProgram(curveOn: true, colorOn: true, points: [
      WavePoint(_t(10, 30), 0, _dawn),
      WavePoint(_t(11, 30), 60, _plant),
      WavePoint(_t(17), 60, _plant),
      WavePoint(_t(18), 0, _dusk),
    ]),
  ),
  WaveTemplate(
    id: 'aq-co2',
    group: 'Planted tanks',
    name: 'High-tech CO₂',
    detail: 'Full power for 8 hours, {630} to {1080}. Start CO₂ an hour before.',
    builtIn: true,
    wave: WaveProgram(curveOn: true, colorOn: true, points: [
      WavePoint(_t(9, 30), 0, _dawn),
      WavePoint(_t(10, 30), 100, _plant),
      WavePoint(_t(18), 100, _plant),
      WavePoint(_t(19), 0, _dusk),
    ]),
  ),
  WaveTemplate(
    id: 'aq-siesta',
    group: 'Planted tanks',
    name: 'Siesta',
    detail: 'Two 4-hour periods with a 3-hour break, to hold back algae',
    builtIn: true,
    wave: WaveProgram(curveOn: true, colorOn: true, points: [
      WavePoint(_t(9, 30), 0, _dawn),
      WavePoint(_t(10), 80, _plant),
      WavePoint(_t(13, 30), 80, _plant),
      WavePoint(_t(14), 0, _dusk),
      WavePoint(_t(17), 0, _dawn),
      WavePoint(_t(17, 30), 80, _plant),
      WavePoint(_t(21), 80, _plant),
      WavePoint(_t(21, 30), 0, _dusk),
    ]),
  ),
  WaveTemplate(
    id: 'aq-red-plants',
    group: 'Planted tanks',
    name: 'Red plants',
    detail: 'Pink-white at 90 % for 8 hours, brings out red leaves',
    builtIn: true,
    wave: WaveProgram(curveOn: true, colorOn: true, points: [
      WavePoint(_t(9, 30), 0, _dawn),
      WavePoint(_t(10, 30), 90, _red),
      WavePoint(_t(18), 90, _red),
      WavePoint(_t(19), 0, _dusk),
    ]),
  ),
  WaveTemplate(
    id: 'aq-new-tank',
    group: 'Planted tanks',
    name: 'New tank',
    detail: 'Short 5-hour day at half power while the tank cycles',
    builtIn: true,
    wave: WaveProgram(curveOn: true, colorOn: true, points: [
      WavePoint(_t(12, 30), 0, _dawn),
      WavePoint(_t(13), 50, _plant),
      WavePoint(_t(18), 50, _plant),
      WavePoint(_t(18, 30), 0, _dusk),
    ]),
  ),
  // ---------- fish ----------
  WaveTemplate(
    id: 'aq-community',
    group: 'Fish tanks',
    name: 'Community tank',
    detail: 'Dawn from {420}, daylight, dusk into blue moonlight at {1260}',
    builtIn: true,
    wave: WaveProgram(curveOn: true, colorOn: true, points: [
      WavePoint(0, 3, _moon),
      WavePoint(_t(7), 3, _moon),
      WavePoint(_t(8), 30, _dawn),
      WavePoint(_t(9), 85, _day),
      WavePoint(_t(19), 85, _day),
      WavePoint(_t(20), 30, _dusk),
      WavePoint(_t(21), 3, _moon),
    ]),
  ),
  WaveTemplate(
    id: 'aq-shrimp',
    group: 'Fish tanks',
    name: 'Shrimp and nano',
    detail: 'Gentle 7-hour day at 45 %, kind to shrimp and small tanks',
    builtIn: true,
    wave: WaveProgram(curveOn: true, colorOn: true, points: [
      WavePoint(_t(9), 0, _dawn),
      WavePoint(_t(10), 45, _day),
      WavePoint(_t(17), 45, _day),
      WavePoint(_t(18), 0, _dusk),
    ]),
  ),
  WaveTemplate(
    id: 'aq-blackwater',
    group: 'Fish tanks',
    name: 'Blackwater',
    detail: 'Soft amber at 45 %, like a shaded Amazon stream',
    builtIn: true,
    wave: WaveProgram(curveOn: true, colorOn: true, points: [
      WavePoint(_t(8), 0, _dusk),
      WavePoint(_t(9, 30), 45, _tannin),
      WavePoint(_t(18, 30), 45, _tannin),
      WavePoint(_t(20), 0, _dusk),
    ]),
  ),
  WaveTemplate(
    id: 'aq-cichlid',
    group: 'Fish tanks',
    name: 'African cichlids',
    detail: 'Bright cool white for rocky lake tanks, {540} to {1140}',
    builtIn: true,
    wave: WaveProgram(curveOn: true, colorOn: true, points: [
      WavePoint(_t(8), 0, _dawn),
      WavePoint(_t(9), 100, _cool),
      WavePoint(_t(19), 100, _cool),
      WavePoint(_t(20), 0, _dusk),
    ]),
  ),
  WaveTemplate(
    id: 'aq-night',
    group: 'Fish tanks',
    name: 'Night viewing',
    detail: 'Blue evening light {1200} to {1410} to watch catfish and loaches',
    builtIn: true,
    wave: WaveProgram(curveOn: true, colorOn: true, points: [
      WavePoint(_t(8), 0, _dawn),
      WavePoint(_t(9), 80, _day),
      WavePoint(_t(19), 80, _day),
      WavePoint(_t(20), 15, _moon),
      WavePoint(_t(23, 30), 10, _moon),
      WavePoint(_t(23, 50), 0, _moon),
    ]),
  ),
  // ---------- reef and special ----------
  WaveTemplate(
    id: 'aq-reef',
    group: 'Reef and special',
    name: 'Reef blue',
    detail: 'Blue mornings and evenings, white midday, moonlight at night',
    builtIn: true,
    wave: WaveProgram(curveOn: true, colorOn: true, points: [
      WavePoint(0, 2, _moon),
      WavePoint(_t(8), 2, _moon),
      WavePoint(_t(9), 40, _actinic),
      WavePoint(_t(11), 100, _cool),
      WavePoint(_t(17), 100, _cool),
      WavePoint(_t(19), 40, _actinic),
      WavePoint(_t(20, 30), 2, _moon),
    ]),
  ),
  WaveTemplate(
    id: 'aq-sun',
    group: 'Reef and special',
    name: 'Follow the sun',
    detail: 'Rises and sets with the real sun: long days in summer, short in winter',
    builtIn: true,
    wave: WaveProgram(curveOn: true, colorOn: true, points: [
      WavePoint(-30 * 60, 0, _dawn, _rise),
      WavePoint(60 * 60, 80, _day, _rise),
      WavePoint(-60 * 60, 80, _day, _set),
      WavePoint(30 * 60, 3, _moon, _set),
      WavePoint(_t(23, 30), 0, _moon),
    ]),
  ),
  WaveTemplate(
    id: 'aq-storm',
    group: 'Reef and special',
    name: 'Afternoon storm',
    detail: 'Daylight with a 45-minute storm and lightning from {900}',
    builtIn: true,
    wave: WaveProgram(
      curveOn: true,
      colorOn: true,
      points: [
        WavePoint(_t(8), 0, _dawn),
        WavePoint(_t(9), 85, _day),
        WavePoint(_t(14, 45), 85, _day),
        WavePoint(_t(15), 30, _storm),
        WavePoint(_t(15, 45), 30, _storm),
        WavePoint(_t(16), 85, _day),
        WavePoint(_t(19), 85, _day),
        WavePoint(_t(20), 0, _dusk),
      ],
      pulses: [WavePulse(shape: PulseShape.heartbeat, start: _t(15), end: _t(15, 45), low: 30, high: 100, periodMs: 7000)],
    ),
  ),
];
