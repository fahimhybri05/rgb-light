import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:light_control/ble/light_connection.dart';
import 'package:light_control/ble/protocol.dart';
import 'package:light_control/core/sun.dart';
import 'package:light_control/core/time_zone.dart';
import 'package:light_control/core/wave_curve.dart';
import 'package:light_control/core/wave_templates.dart';
import 'package:light_control/models/light_config.dart';

import 'fake_link.dart';

// Reference values in this file come from the firmware itself: clock_wave.cpp
// of firmware 2.2.0 compiled on a PC (a host test harness), so the app's mirror
// is checked against what the light really does.

List<int> _hex(String h) => [for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)];

/// UTC offset rules for the time zone tests (Dart has no zone database).
Duration Function(DateTime) _zone(Duration std, Duration dst, DateTime dstStartUtc, DateTime dstEndUtc) =>
    (u) => dstStartUtc.isBefore(dstEndUtc)
        ? (!u.isBefore(dstStartUtc) && u.isBefore(dstEndUtc) ? dst : std)
        : (!u.isBefore(dstEndUtc) && u.isBefore(dstStartUtc) ? std : dst);

void main() {
  group('wave format 2', () {
    test('decodes the firmware\'s own bytes: weekend days, sun-anchored points', () {
      final w = WaveProgram.decode(_hex('0201410200c8af005002000000b09a001404000000'))!;
      expect(w.days, WaveDays.weekend);
      expect(w.curveOn, isTrue);
      expect(w.points, const [
        WavePoint(1800, 80, null, WaveAnchor.sunrise),
        WavePoint(-3600, 20, null, WaveAnchor.sunset),
      ]);
      expect(w.pulses, isEmpty);
    });

    test('round-trips days, anchors, styles and shapes', () {
      const w = WaveProgram(
        curveOn: true,
        colorOn: true,
        days: 0x2A,
        points: [
          WavePoint(-2700, 0, 0xff8a3d, WaveAnchor.sunrise, WaveStyle.linear),
          WavePoint(12 * 3600, 100, null, WaveAnchor.clock, WaveStyle.hold),
          WavePoint(5400, 30, 0x1a2a8c, WaveAnchor.sunset),
        ],
        pulses: [
          WavePulse(shape: PulseShape.candle, start: 0, end: 0, periodMs: 700),
          WavePulse(on: false, shape: PulseShape.heartbeat),
        ],
      );
      final back = WaveProgram.decode(w.encode())!;
      expect(back.days, 0x2A);
      expect(back.points.toSet(), w.points.toSet());
      expect(back.pulses, w.pulses);
      expect(WaveProgram.fromJson(jsonDecode(jsonEncode(w.toJson())) as Map<String, dynamic>).points.toSet(), w.points.toSet());
    });

    test('format 1 places sun points for the given day and drops styles and shapes', () {
      const w = WaveProgram(
        curveOn: true,
        points: [WavePoint(-1800, 10, null, WaveAnchor.sunrise, WaveStyle.hold), WavePoint(20 * 3600, 50)],
        pulses: [WavePulse(shape: PulseShape.blink)],
      );
      final back = WaveProgram.decode(w.encode(format: 1, sun: const SunTimes(5 * 3600, 21 * 3600)))!;
      expect(back.points, const [WavePoint(4 * 3600 + 1800, 10), WavePoint(20 * 3600, 50)]);
      expect(back.pulses.single.shape, PulseShape.breathe);
      expect(w.needsProto3, isTrue);
    });

    test('rejects unknown anchors, styles and shapes', () {
      final good = const WaveProgram(points: [WavePoint(10, 10)], pulses: [WavePulse()]).encode();
      final badAnchor = [...good]..[5 + 4] = 3 << 1;
      final badShape = [...good]..[5 + 8] = 1 | 7 << 1;
      expect(WaveProgram.decode(badAnchor), isNull);
      expect(WaveProgram.decode(badShape), isNull);
    });

    test('resolve sorts by today\'s time and nudges equal times apart, like the firmware', () {
      const sun = SunTimes(6 * 3600, 18 * 3600);
      final r = WaveProgram.resolve(const [
        WavePoint(18 * 3600, 1),
        WavePoint(0, 2, null, WaveAnchor.sunset),
        WavePoint(-3600, 3, null, WaveAnchor.sunrise),
      ], sun);
      expect(r.map((p) => (p.t, p.br)), [(5 * 3600, 3), (18 * 3600, 1), (18 * 3600 + 1, 2)]);
    });
  });

  group('curve styles and pulse shapes match the firmware', () {
    test('straight, hold and smooth stretches', () {
      const pts = [
        WavePoint(3600, 10, null, WaveAnchor.clock, WaveStyle.linear),
        WavePoint(7200, 90, null, WaveAnchor.clock, WaveStyle.hold),
        WavePoint(10800, 40),
      ];
      final c = WaveCurve(pts);
      const ref = [(0, 10.0), (3600, 10.0), (5400, 50.0), (7200, 90.0), (9000, 90.0), (10800, 40.0), (40000, 18.7), (86399, 10.0)];
      for (final (s, v) in ref) {
        expect(c.at(s.toDouble()), closeTo(v, 0.11), reason: 'at $s');
      }
    });

    // all-day pulse, 10 s period, 0-100 %, sampled every second for 30 s
    const shapes = {
      PulseShape.breathe: [0.0, 0.9, 11.9, 42.8, 81.8, 100.0, 81.8, 42.8, 11.9, 0.9],
      PulseShape.triangle: [0.0, 19.9, 39.9, 60.0, 80.0, 100.0, 79.9, 60.0, 39.9, 20.0],
      PulseShape.blink: [100.0, 100.0, 100.0, 100.0, 100.0, 0.0, 0.0, 0.0, 0.0, 0.0],
      PulseShape.heartbeat: [0.0, 78.1, 0.0, 68.2, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
    };
    const candle = [
      0.0, 1.5, 5.5, 11.6, 18.9, 26.8, 34.8, 42.1, 48.1, 52.2, 53.7, 52.4, 48.9, 43.7, 37.4, //
      30.6, 23.7, 17.4, 12.2, 8.7, 7.4, 9.9, 16.5, 26.2, 38.1, 50.9, 63.8, 75.7, 85.4, 92.0,
    ];
    for (final e in shapes.entries) {
      test(e.key.label, () {
        final u = WavePulse(shape: e.key, start: 0, end: 0, low: 0, high: 100, periodMs: 10000);
        for (var k = 0; k < 30; k++) {
          expect(pulseFactor(u, k * 1000) * 100, closeTo(e.value[k % 10], 0.11), reason: 'at ${k}s');
        }
      });
    }
    test('Candle (same random flicker as the light)', () {
      const u = WavePulse(shape: PulseShape.candle, start: 0, end: 0, low: 0, high: 100, periodMs: 10000);
      for (var k = 0; k < 30; k++) {
        expect(pulseFactor(u, k * 1000) * 100, closeTo(candle[k], 0.11), reason: 'at ${k}s');
      }
    });

    test('a curve between sun points, at 14:00 on 21 June in Berlin', () {
      final c = WaveCurve(const [
        WavePoint(1800, 80, null, WaveAnchor.sunrise),
        WavePoint(-3600, 20, null, WaveAnchor.sunset),
      ], const SunTimes(16976, 77590));
      expect(c.at(14 * 3600.0), closeTo(43.5, 0.11));
    });

    test('light output follows CIE lightness', () {
      expect(lightOutput(0), 0);
      expect(lightOutput(100), closeTo(1, 1e-9));
      expect(lightOutput(50), closeTo(0.184, 0.001));
      expect(lightOutput(1) * 8191, closeTo(9.07, 0.01));
    });
  });

  group('sun times match the firmware (within a minute)', () {
    void check(SunTimes got, int rise, int set) {
      expect(got.rise, closeTo(rise, 60));
      expect(got.set, closeTo(set, 60));
    }

    test('Berlin, midsummer and midwinter', () {
      check(sunTimesFor(52.52, 13.405, 2026, 6, 21, offsetAt: (_) => const Duration(hours: 2)), 16976, 77590);
      check(sunTimesFor(52.52, 13.405, 2026, 12, 21, offsetAt: (_) => const Duration(hours: 1)), 29687, 57234);
    });

    test('Dhaka', () {
      check(sunTimesFor(23.81, 90.41, 2026, 6, 21, offsetAt: (_) => const Duration(hours: 6)), 18705, 67692);
    });

    test('polar day in Tromsø', () {
      expect(sunTimesFor(69.65, 18.96, 2026, 6, 21, offsetAt: (_) => const Duration(hours: 2)), const SunTimes(0, 86399));
    });
  });

  group('POSIX time zone rule', () {
    test('Central Europe', () {
      final z = _zone(const Duration(hours: 1), const Duration(hours: 2), DateTime.utc(2026, 3, 29, 1), DateTime.utc(2026, 10, 25, 1));
      expect(posixTz(offsetAt: z, year: 2026), '<+01>-1<+02>,M3.5.0,M10.5.0/3');
    });

    test('US Eastern', () {
      final z = _zone(const Duration(hours: -5), const Duration(hours: -4), DateTime.utc(2026, 3, 8, 7), DateTime.utc(2026, 11, 1, 6));
      expect(posixTz(offsetAt: z, year: 2026), '<-05>5<-04>,M3.2.0,M11.1.0');
    });

    test('Sydney: daylight saving across new year', () {
      final z = _zone(const Duration(hours: 10), const Duration(hours: 11), DateTime.utc(2026, 10, 3, 16), DateTime.utc(2026, 4, 4, 16));
      expect(posixTz(offsetAt: z, year: 2026), '<+10>-10<+11>,M10.1.0,M4.1.0/3');
    });

    test('no daylight saving, half-hour offsets', () {
      expect(posixTz(offsetAt: (_) => const Duration(hours: 6), year: 2026), '<+06>-6');
      expect(posixTz(offsetAt: (_) => const Duration(hours: 5, minutes: 30), year: 2026), '<+0530>-5:30');
      expect(posixTz(offsetAt: (_) => Duration.zero, year: 2026), '<+00>0');
    });

    test('time op carries the date and rule', () {
      final t = Protocol.time(DateTime.utc(2026, 6, 21, 12), tz: 'CET-1CEST,M3.5.0,M10.5.0/3');
      expect(t['utc'], 1782043200);
      expect(t['tz'], 'CET-1CEST,M3.5.0,M10.5.0/3');
      expect(Protocol.time(DateTime(2026, 1, 1, 1)).containsKey('utc'), isFalse);
    });
  });

  group('weekday waves (protocol 3)', () {
    const weekdays = WaveProgram(curveOn: true, days: WaveDays.weekdays, points: [WavePoint(3600, 20)]);
    const weekend = WaveProgram(curveOn: true, days: WaveDays.weekend, points: [WavePoint(0, 30, null, WaveAnchor.sunrise)]);

    test('connect reads all three slots, sun times and the date', () async {
      final link = FakeLink('aa', proto: 3);
      link.waveSlots[0] = weekdays.encode();
      link.waveSlots[1] = weekend.encode();
      final c = LightConnection(link);
      await c.connect();
      expect(c.supportsWeek, isTrue);
      expect(c.config!.waves[0], weekdays);
      expect(c.config!.waves[1], weekend);
      expect(c.config!.waves[2].used, isFalse);
      expect(c.sun, const SunTimes(16976, 77590));
      expect(c.info!.weekday, 0);
      c.dispose();
    });

    test('the clock goes out with the date and time zone rule', () async {
      final link = FakeLink('aa', proto: 3);
      final c = LightConnection(link);
      await c.connect();
      final t = link.commands.firstWhere((o) => o['op'] == 'time');
      expect(t['utc'], isA<int>());
      expect(t['tz'], isA<String>());
      c.dispose();
    });

    test('saving a slot writes its own characteristic in format 2', () async {
      final link = FakeLink('aa', proto: 3);
      final c = LightConnection(link);
      await c.connect();
      await c.writeWave(weekend, slot: 1);
      expect(link.waveWriteSlots.single, 1);
      expect(link.waveWrites.single, weekend.encode());
      expect(c.config!.waves[1], weekend);
      c.dispose();
    });

    test('a protocol 2 light refuses slots past the first', () async {
      final link = FakeLink('aa', proto: 2);
      final c = LightConnection(link);
      await c.connect();
      expect(() => c.writeWave(weekend, slot: 1), throwsStateError);
      await c.writeWaves(const WaveWeek([weekdays, weekend, WaveProgram.unused]));
      expect(link.waveWriteSlots, [0]);
      c.dispose();
    });

    test('location is sent, then config and info read again', () async {
      final link = FakeLink('aa', proto: 3);
      final c = LightConnection(link);
      await c.connect();
      await c.setLocation((52.52, 13.405));
      expect(link.commands.last, {'op': 'loc', 'lat': 52.52, 'lon': 13.405});
      expect(c.config!.loc, (52.52, 13.405));
      await c.setLocation(null);
      expect(link.commands.last, {'op': 'loc', 'clear': 1});
      expect(c.config!.loc, isNull);
      c.dispose();
    });

    test('slot for a weekday, and the days no slot covers', () {
      const week = WaveWeek([weekdays, weekend, WaveProgram.unused]);
      expect(week.slotFor(0), 1);
      expect(week.slotFor(3), 0);
      expect(week.freeDays, 0);
      expect(const WaveWeek([weekdays, WaveProgram.unused, WaveProgram.unused]).freeDays, WaveDays.weekend);
      expect(WaveDays.text(0x2A), 'Mon, Wed, Fri');
    });

    test('config JSON keeps the waves and location; older files load into slot 0', () {
      const c = LightConfig(name: 'Desk', waves: WaveWeek([weekdays, weekend, WaveProgram.unused]), loc: (1.5, -2.25));
      final back = LightConfig.fromJson(jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>);
      expect(back.waves, c.waves);
      expect(back.loc, (1.5, -2.25));
      final old = LightConfig.fromJson({
        'name': 'Old',
        'wave': {'ce': 1, 'pts': [[3600, 40]], 'pul': []},
      });
      expect(old.wave.points.single, const WavePoint(3600, 40));
      expect(old.waves[1].used, isFalse);
    });
  });

  test('built-in templates are valid and fit the light', () {
    final ids = <String>{};
    for (final t in kWaveTemplates) {
      expect(ids.add(t.id), isTrue, reason: 'duplicate id ${t.id}');
      expect(t.wave.points.length, lessThanOrEqualTo(WaveProgram.maxPoints));
      final back = WaveProgram.decode(t.wave.encode());
      expect(back, isNotNull, reason: t.name);
      expect(back!.points.toSet(), t.wave.points.toSet(), reason: t.name);
    }
    expect(kWaveTemplates.length, greaterThanOrEqualTo(13));
  });

  test('aquarium templates: every one has a group, planted days stay within 8 hours of light', () {
    for (final t in kWaveTemplates) {
      expect(kTemplateGroups, contains(t.group), reason: t.name);
    }
    for (final t in kWaveTemplates.where((t) => t.group == 'Planted tanks')) {
      // seconds of real light (over 30 %), sampled each minute
      var lit = 0;
      for (var s = 0; s < 86400; s += 60) {
        if (waveBrightAt(t.wave, s * 1000, 100) > 30) lit += 60;
      }
      expect(lit, lessThanOrEqualTo(9 * 3600), reason: t.name); // 8 h, plus what the ramps add
    }
  });
}
