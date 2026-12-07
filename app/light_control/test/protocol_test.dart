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

    test('round-trips through JSON unchanged', () {
      final c = Protocol.parseConfig(b(fixture))!;
      expect(c.name, 'Desk');
      expect(c.schedule.onAt, 1080);
      expect(c.presets[0].bright, 80);
      expect(c.presets[3].r, 106);
      expect(c.wave.hours, kDaylight);
      expect(c.wave.period, 4);
      expect(jsonEncode(c.toJson()), fixture);
    });

    test('half-second period stays a fraction', () {
      expect(const WaveConfig(period: 2.5).toJson()['pp'], 2.5);
      expect(const WaveConfig(period: 8).toJson()['pp'], 8);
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
      final big = LightConfig(name: 'x' * 20, wave: const WaveConfig(hours: [100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100], period: 59.5));
      expect(Protocol.encode(Protocol.config(big, withName: true)).length, lessThanOrEqualTo(512));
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
  });

  group('OTA packet', () {
    test('little-endian offset then data', () {
      expect(Protocol.otaPacket(0x01020304, [9, 8]), [4, 3, 2, 1, 9, 8]);
    });
  });

  group('wave curve', () {
    // Reference values from the firmware's curveAt() with the default curve
    const ref = [
      [0, 5.0000],
      [1800000, 5.0000],
      [22500000, 19.1797],
      [35100000, 97.5391],
      [55800000, 95.9375],
      [82200000, 5.4861],
    ];
    test('matches the firmware', () {
      const c = WaveCurve(kDaylight);
      for (final r in ref) {
        expect(c.at(r[0].toInt()), closeTo(r[1], 0.01), reason: 'at ${r[0]} ms');
      }
    });

    test('passes through each hour value', () {
      const c = WaveCurve(kDaylight);
      for (var h = 0; h < 24; h++) {
        expect(c.at(h * 3600000), closeTo(kDaylight[h].toDouble(), 1e-9));
      }
    });

    test('hh:mm', () {
      expect(hhmm(0), '00:00');
      expect(hhmm(1439), '23:59');
    });
  });
}
