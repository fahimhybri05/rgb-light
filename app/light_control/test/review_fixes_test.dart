// Regression tests for the fixes from the December 2026 code review.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:light_control/ble/light_connection.dart';
import 'package:light_control/ble/protocol.dart';
import 'package:light_control/core/sun.dart';
import 'package:light_control/data/store.dart';
import 'package:light_control/models/home_models.dart';
import 'package:light_control/models/wave_program.dart';

import 'fake_link.dart';

/// Fails the first save, then works.
class FlakyBackend extends MemoryBackend {
  int fails = 1;
  @override
  Future<void> save(String json) async {
    if (fails-- > 0) throw Exception('disk full');
    await super.save(json);
  }
}

void main() {
  group('store', () {
    test('a failed save does not stop the saves after it', () async {
      final b = FlakyBackend();
      final s = AppStore(b);
      s.saveGroup(const LightGroup(id: 'g1', name: 'One'));
      await expectLater(s.flush(), throwsException);
      s.saveGroup(const LightGroup(id: 'g2', name: 'Two'));
      await s.flush();
      expect(b.data, contains('g2'));
    });

    test('a bad record is skipped, the rest loads, the file is kept', () async {
      final b = MemoryBackend()
        ..data = jsonEncode({
          'version': 1,
          'lights': [
            {'id': 'aa', 'mac': 'aa', 'name': 'Desk', 'addedAt': 1},
          ],
          'groups': [
            {'id': 'g1', 'name': 'Bedroom', 'members': ['aa', 7]},
          ],
          'scenes': [
            {'id': 's1', 'name': 'Bad', 'entries': [{'on': true}]}, // entry without mac
            {'id': 's2', 'name': 'Good', 'entries': []},
          ],
          'onboardingDone': true,
        });
      final s = AppStore(b);
      await s.load();
      expect(s.lights.single.name, 'Desk');
      expect(s.groups.single.members, ['aa']); // the number is dropped
      expect(s.scenes.map((x) => x.id), ['s2']);
      expect(s.onboardingDone, isTrue);
      expect(b.unreadable, isNotNull); // a copy of the original
    });

    test('unreadable JSON keeps a copy before anything is overwritten', () async {
      final b = MemoryBackend()..data = '{not json';
      final s = AppStore(b);
      await s.load();
      expect(s.lights, isEmpty);
      expect(b.unreadable, '{not json');
    });

    test('replacing an imported twin keeps its groups and scenes', () {
      final s = AppStore(MemoryBackend());
      s.upsertLight(const KnownLight(id: 'aa:bb', mac: 'aa:bb', name: 'Lamp', addedAt: 1));
      s.saveGroup(const LightGroup(id: 'g', name: 'Bedroom', members: ['aa:bb']));
      s.upsertLight(const KnownLight(id: 'UUID-1', mac: 'aa:bb', name: 'Lamp', addedAt: 2));
      s.replaceLightId('aa:bb');
      expect(s.lights.map((l) => l.id), ['UUID-1']);
      expect(s.groups.single.members, ['aa:bb']);
    });
  });

  group('connection', () {
    test('a second connect waits for the first, info is there after it', () async {
      final link = FakeLink('aa', proto: 3, writeDelay: const Duration(milliseconds: 5));
      final c = LightConnection(link);
      final a = c.connect();
      final b = c.connect();
      await b;
      expect(c.info, isNotNull);
      await a;
      expect(c.isOnline, isTrue);
    });

    test('saving several slots never reads the waves between the writes', () async {
      final link = FakeLink('aa', proto: 3, writeDelay: const Duration(milliseconds: 5));
      final c = LightConnection(link);
      await c.connect();
      const w0 = WaveProgram(curveOn: true, days: WaveDays.weekdays, points: [WavePoint(3600, 40)]);
      const w1 = WaveProgram(curveOn: true, days: WaveDays.weekend, points: [WavePoint(7200, 60)]);
      link.pendingWaveWrites = 2;
      await c.writeWaves(const WaveWeek([w0, w1, WaveProgram.unused]));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(link.readsBetweenWaveWrites, 0);
      expect(c.config!.waves[0], w0);
      expect(c.config!.waves[1], w1);
    });
  });

  group('names', () {
    test('a name is cut to 20 bytes at a whole character', () {
      expect(Protocol.fitName('  Desk lamp  '), 'Desk lamp');
      expect(Protocol.fitName('a' * 25), 'a' * 20);
      final cut = Protocol.fitName('Lampe à côté du lit ééé');
      expect(utf8.encode(cut).length, lessThanOrEqualTo(20));
      expect(Protocol.fitName('💡💡💡💡💡💡'), '💡💡💡💡💡'); // 4 bytes each: 5 fit
    });
  });

  group('import', () {
    test('a pulse period of 0 is clamped, not a divide by zero', () {
      final w = WaveProgram.fromJson({
        'pts': [],
        'pul': [
          {'on': 1, 's': -5, 'e': 999999, 'lo': 300, 'hi': -1, 'ms': 0},
        ],
      });
      final u = w.pulses.single;
      expect(u.periodMs, WavePulse.minPeriodMs);
      expect(u.start, 0);
      expect(u.end, WaveProgram.day - 1);
      expect(u.low, 100);
      expect(u.high, 0);
    });
  });

  group('sun', () {
    test('polar day near the equinox is decided by the sun, not the month', () {
      // 89° N, 25 March: the sun has risen for the summer
      final s = sunTimesFor(89, 0, 2026, 3, 25, offsetAt: (_) => Duration.zero);
      expect((s.rise, s.set), (0, 86399));
      // 89° N, 15 March: still below the horizon
      final n = sunTimesFor(89, 0, 2026, 3, 15, offsetAt: (_) => Duration.zero);
      expect((n.rise, n.set), (43200, 43200));
    });
  });
}
