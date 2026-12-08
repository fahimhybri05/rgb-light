import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:light_control/ble/protocol.dart';
import 'package:light_control/core/wave_curve.dart';
import 'package:light_control/models/light_config.dart';
import 'package:light_control/models/light_state.dart';

List<int> b(String s) => utf8.encode(s);

void main() {
  group('state', () {
    // Fixture from docs/protocol.md, "State"
    const fixture = '{"seq":42,"r":255,"g":150,"b":60,"br":80,"on":1,"ch":7,"wa":0,"wb":80,"wh":0,"id":0,'
        '"p":[["ff963c",80],["ff0000",100],["0000ff",100],["6a00ff",100]]}';

    test('parses every field', () {
      final s = Protocol.parseStateOrError(b(fixture)) as LightState;
      expect(s.seq, 42);
      expect([s.r, s.g, s.b], [255, 150, 60]);
      expect(s.bright, 80);
      expect(s.on, isTrue);
      expect(s.channels, 7);
      expect(s.waveActive, isFalse);
      expect(s.brightNow, 80);
      expect(s.presets.length, 4);
      expect(s.presets[0].rgb, 0xff963c);
      expect(s.presets[3].bright, 100);
    });

    test('shown color drops switched-off channels', () {
      final s = Protocol.parseState({'r': 255, 'g': 150, 'b': 60, 'ch': 5});
      expect(s.shownRgb, 0xff003c);
    });

    test("wave revision and the wave's color in force", () {
      final s = Protocol.parseState({'r': 255, 'g': 255, 'b': 255, 'ch': 6, 'wq': 7, 'wc': '8040ff'});
      expect(s.waveRev, 7);
      expect(s.waveRgb, 0x8040ff);
      expect(s.shownRgb, 0x0040ff, reason: 'the wave color, red channel switched off');
      expect(Protocol.parseState({}).waveRev, -1);
    });

    test('error notify is told apart from state', () {
      final e = Protocol.parseStateOrError(b('{"err":"bad value","op":"preset"}'));
      expect(e, isA<DeviceError>());
      expect((e as DeviceError).op, 'preset');
    });

    test('garbage gives null', () {
      expect(Protocol.parseStateOrError(b('not json')), isNull);
    });
  });

  group('config', () {
    const fixture = '{"name":"Desk","sched":{"en":0,"ton":1080,"toff":1380},'
        '"presets":[[255,150,60,80,7,0,1140],[255,0,0,100,7,0,1200],[0,0,255,100,7,0,1260],[106,0,255,100,7,0,1320]],'
        '"wave":{"ce":0,"h":[5,5,5,5,5,5,15,35,60,85,100,100,100,100,100,100,90,75,60,45,30,20,10,5],'
        '"pe":0,"ps":1200,"pt":1380,"pl":20,"ph":100,"pp":4}}';

    test('reads a protocol 1 config, wave included, and round-trips', () {
      final c = Protocol.parseConfig(b(fixture))!;
      expect(c.name, 'Desk');
      expect(c.schedule.onAt, 1080);
      expect(c.presets[0].bright, 80);
      expect(c.presets[3].r, 106);
      // the 24-hour wave becomes 24 points on the hour, as the firmware migrates it
      expect(c.wave.points.length, 24);
      expect(c.wave.points[6], const WavePoint(6 * 3600, 15));
      expect(c.wave.pulses.single.start, 1200 * 60);
      expect(c.wave.pulses.single.end, 1380 * 60);
      expect(c.wave.pulses.single.periodMs, 4000);
      expect(c.wave.pulses.single.on, isFalse);
      final again = LightConfig.fromJson(jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>);
      expect(jsonEncode(again.toJson()), jsonEncode(c.toJson()));
    });

    test('a half-second legacy period stays exact', () {
      final w = WaveProgram.fromLegacy({'pe': 1, 'pp': 2.5});
      expect(w.pulses.single.periodMs, 2500);
    });
  });

  group('info', () {
    test('parses and lowercases the MAC', () {
      final i = Protocol.parseInfo(b('{"proto":1,"fw":"2.0.0","clockSet":1,"clock":1265,"mac":"A0:B1:C2:D3:E4:F5","conns":2}'))!;
      expect(i.proto, 1);
      expect(i.fw, '2.0.0');
      expect(i.clockSet, isTrue);
      expect(i.mac, 'a0:b1:c2:d3:e4:f5');
    });
  });

  group('commands', () {
    test('set color', () {
      expect(Protocol.setColor(0xff6000, bright: 60), {'op': 'set', 'c': 'ff6000', 'br': 60});
      expect(Protocol.setColor(0x00000f), {'op': 'set', 'c': '00000f'});
    });

    test('mixer leaves out switched-off channels', () {
      expect(Protocol.setMix([100, 40, 0], [true, true, false]),
          {'op': 'set', 'mx': 1, 'rp': 100, 'gp': 40, 'bp': 0, 'ro': 1, 'go': 1});
    });

    test('schedule sends arrays for preset times', () {
      final m = Protocol.schedule(const Schedule(enabled: true), [
        for (final p in Preset.defaults) p.copyWith(scheduled: p.r == 255 && p.g == 0),
      ]);
      expect(m['pe'], [0, 1, 0, 0]);
      expect(m['pt'], [1140, 1200, 1260, 1320]);
      expect(m['en'], 1);
    });

    test('config copy leaves out the name unless asked', () {
      const c = LightConfig(name: 'Desk');
      expect(Protocol.config(c).containsKey('name'), isFalse);
      expect(Protocol.config(c, withName: true)['name'], 'Desk');
      expect(Protocol.config(c)['op'], 'config');
    });

    test('time is seconds after midnight', () {
      expect(Protocol.time(DateTime(2026, 1, 1, 21, 5, 30))['s'], 21 * 3600 + 5 * 60 + 30);
    });

    test('every command fits one BLE write (512 bytes)', () {
      final big = LightConfig(name: 'x' * 20, waves: WaveWeek([_fullWave(), _fullWave(), _fullWave()]), loc: (-33.8688, 151.2093));
      final op = Protocol.config(big, withName: true);
      expect(op.containsKey('waves'), isFalse, reason: 'the waves have their own characteristics');
      expect(Protocol.encode(op).length, lessThanOrEqualTo(512));
      expect(_fullWave().encode().length, 441);
      expect(_fullWave().encode(format: 1).length, 440);
    });

    test('preview', () {
      expect(Protocol.preview(150, rgb: 0xff8800, ms: 9000), {'op': 'preview', 'br': 100, 'c': 'ff8800', 'ms': 5000});
      expect(Protocol.preview(20, ms: 0), {'op': 'preview', 'br': 20, 'ms': 0});
    });

    test('percent rounding matches the firmware', () {
      for (var v = 0; v <= 255; v++) {
        expect(Protocol.fromPct(Protocol.toPct(v)), closeTo(v, 2));
      }
      expect(Protocol.toPct(255), 100);
      expect(Protocol.fromPct(100), 255);
    });
  });

  group('advertising', () {
    test('manufacturer payload', () {
      final a = Protocol.parseAdvert([1, 1, 0xff, 0x60, 0x00, 75])!;
      expect(a.on, isTrue);
      expect(a.rgb, 0xff6000);
      expect(a.bright, 75);
      expect(Protocol.parseAdvert([1, 2]), isNull);
    });

    test('the "needs time" bit does not read as on', () {
      expect(Protocol.parseAdvert([4, 2, 0, 0, 0, 0])!.on, isFalse);
      expect(Protocol.parseAdvert([4, 3, 0, 0, 0, 0])!.on, isTrue);
    });
  });

  group('OTA packet', () {
    test('little-endian offset then data', () {
      expect(Protocol.otaPacket(0x01020304, [9, 8]), [4, 3, 2, 1, 9, 8]);
    });
  });

  group('wave program', () {
    test('binary round-trip with colors and pulses', () {
      final w = _fullWave();
      final back = WaveProgram.decode(w.encode())!;
      expect(back, w);
      expect(back.points[3].rgb, w.points[3].rgb);
    });

    test('binary layout, format 1: header, 8-byte points, 13-byte pulses, little-endian', () {
      const w = WaveProgram(
        curveOn: true,
        colorOn: true,
        points: [WavePoint(0x010203, 50, 0xAABBCC)],
        pulses: [WavePulse(on: true, start: 10, end: 20, low: 5, high: 95, periodMs: 0x01020304)],
      );
      expect(w.encode(format: 1), [
        1, 3, 1, 1, //
        3, 2, 1, 50, 1, 0xAA, 0xBB, 0xCC, //
        1, 10, 0, 0, 20, 0, 0, 5, 95, 4, 3, 2, 1,
      ]);
    });

    test('rejects a wrong length or version', () {
      final bytes = const WaveProgram().encode();
      expect(WaveProgram.decode(bytes.sublist(0, bytes.length - 1)), isNull);
      expect(WaveProgram.decode([3, ...bytes.skip(1)]), isNull);
    });

    test('points are sorted and a taken second moves to the next free one', () {
      final n = WaveProgram.normalize(const [WavePoint(100, 1), WavePoint(50, 2), WavePoint(100, 3)]);
      expect(n.map((p) => p.t), [50, 100, 101]);
    });

    test('JSON round-trip', () {
      final w = _fullWave();
      expect(WaveProgram.fromJson(jsonDecode(jsonEncode(w.toJson())) as Map<String, dynamic>), w);
    });
  });

  group('wave curve', () {
    // Reference values from the firmware itself: clock_wave.cpp compiled on a PC
    // (default daylight wave, brightness per mille / 10, every 30 minutes)
    const daylight = [
      5.0, 5.0, 5.0, 5.0, 5.0, 5.0, 5.0, 5.0, 5.0, 5.0, 5.0, 5.0, 10.3, 22.3, 35.0, 47.7, 62.0, 75.3, 85.0, 92.0, 97.7, 100.0, //
      100.0, 100.0, 100.0, 100.0, 100.0, 100.0, 100.0, 100.0, 100.0, 97.9, 92.4, 84.7, 75.9, 67.3, 60.0, 53.8, 47.8, 41.9, 36.1, //
      30.4, 25.0, 18.9, 12.3, 7.1, 5.0, 5.0,
    ];
    test('brightness matches the firmware', () {
      final c = WaveCurve(WaveProgram.daylightPoints);
      for (var i = 0; i < daylight.length; i++) {
        expect(c.at(i * 1800.0), closeTo(daylight[i], 0.051), reason: 'at ${hhmmss(i * 1800)}');
      }
    });

    test('two points wrapping midnight, with colors, match the firmware', () {
      const pts = [WavePoint(3600, 10, 0xff0000), WavePoint(7217, 90)];
      final c = WaveCurve(pts);
      const own = 0x0a141e; // the light's own color in the reference run
      const ref = [
        (0, 10.4, 0xfe0000),
        (3600, 10.0, 0xff0000),
        (5000, 36.7, 0xad070a),
        (7217, 90.0, 0x0a141e),
        (40000, 62.3, 0x5f0d14),
        (86399, 10.4, 0xfe0000),
      ];
      for (final (s, br, rgb) in ref) {
        expect(c.at(s.toDouble()), closeTo(br, 0.051), reason: 'brightness at $s');
        expect(c.colorAt(s.toDouble(), own), rgb, reason: 'color at $s');
      }
    });

    test('never overshoots between points', () {
      final c = WaveCurve(const [WavePoint(0, 0), WavePoint(60, 100), WavePoint(61, 0), WavePoint(43200, 100)]);
      for (var s = 0.0; s < 86400; s += 7.3) {
        final v = c.at(s)!;
        expect(v, inInclusiveRange(0, 100));
      }
      expect(c.at(30), inInclusiveRange(0, 100));
    });

    test('a pulse starts each window at its low point', () {
      const u = WavePulse(start: 3600, end: 7200, low: 20, high: 100, periodMs: 4000);
      expect(pulseFactor(u, 3600 * 1000), closeTo(0.2, 1e-9));
      expect(pulseFactor(u, 3600 * 1000 + 2000), closeTo(1.0, 1e-9));
    });

    test('time and period text', () {
      expect(hhmm(1439), '23:59');
      expect(hhmmss(3661), '01:01:01');
      expect(hhmmss(3600, short: true), '01:00');
      expect(periodText(500), '0.5 s');
      expect(periodText(150000), '2 min 30 s');
      expect(periodText(4500000), '1 h 15 min');
    });
  });
}

/// The biggest wave the light takes: 48 colored points and 4 pulses.
WaveProgram _fullWave() => WaveProgram(
      curveOn: true,
      colorOn: true,
      points: [for (var i = 0; i < 48; i++) WavePoint(i * 1800 + i, (i * 7) % 101, i.isOdd ? 0x102030 * (i % 7) : null)],
      pulses: [
        for (var i = 0; i < 4; i++)
          WavePulse(on: i.isEven, start: i * 3600, end: i * 3600 + 900, low: 10 * i, high: 100 - i, periodMs: 500 + i * 3600000),
      ],
    );
