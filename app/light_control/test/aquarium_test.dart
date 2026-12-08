// Feeding light, moon phase, algae control and photoperiod (protocol 4, firmware 2.2.1).
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:light_control/ble/light_connection.dart';
import 'package:light_control/ble/protocol.dart';
import 'package:light_control/core/wave_curve.dart';
import 'package:light_control/models/light_config.dart';
import 'package:light_control/models/light_state.dart';

import 'fake_link.dart';

Uint8List _j(Map<String, dynamic> m) => Uint8List.fromList(utf8.encode(jsonEncode(m)));

void main() {
  test('feed and dim ops, clamped', () {
    expect(Protocol.feed(15, 30), {'op': 'feed', 'min': 15, 'br': 30});
    expect(Protocol.feed(90, 130), {'op': 'feed', 'min': 60, 'br': 100});
    expect(Protocol.feedStop(), {'op': 'feed', 'min': 0});
    expect(Protocol.dim(20, 7), {'op': 'dim', 'pct': 20, 'days': 7});
    expect(Protocol.dim(99, 0), {'op': 'dim', 'pct': 90, 'days': 1});
    expect(Protocol.dimStop(), {'op': 'dim', 'pct': 0});
  });

  test('state fd gives the feeding end and minutes left', () {
    final s = Protocol.parseStateOrError(_j({'seq': 1, 'r': 1, 'g': 2, 'b': 3, 'br': 50, 'on': 1, 'fd': 600})) as LightState;
    expect(s.feeding, isTrue);
    expect(s.feedMinutesLeft, 10);
    final off = Protocol.parseStateOrError(_j({'seq': 1, 'r': 1, 'g': 2, 'b': 3, 'br': 50, 'on': 1, 'fd': 0})) as LightState;
    expect(off.feeding, isFalse);
  });

  test('moon flag: bit 2 in format 2, never in format 1, round-trips', () {
    const w = WaveProgram(curveOn: true, moonOn: true, points: [WavePoint(0, 5), WavePoint(43200, 100)]);
    final b = w.encode();
    expect(b[1], 1 | 4);
    expect(WaveProgram.decode(b)!.moonOn, isTrue);
    expect(w.encode(format: 1)[1], 1);
    expect(WaveProgram.fromJson(jsonDecode(jsonEncode(w.toJson())) as Map<String, dynamic>).moonOn, isTrue);
    // an unknown flag bit is refused, as by the firmware
    expect(WaveProgram.decode(Uint8List.fromList([...b]..[1] = 9)), isNull);
  });

  test('moon phase matches the firmware: new and full moon of December 2026', () {
    expect(moonLight(DateTime.utc(2026, 12, 9, 0, 52)), closeTo(0.002, 0.01));
    expect(moonLight(DateTime.utc(2026, 12, 24, 1, 28)), closeTo(1.0, 0.01));
  });

  test('moonlight: night levels scale with the moon, day levels do not', () {
    const w = WaveProgram(curveOn: true, moonOn: true, points: [WavePoint(0, 5), WavePoint(43200, 100)]);
    expect(waveBrightAt(w, 0, 100, SunTimes.fallback, 0), 0); // new moon: dark
    expect(waveBrightAt(w, 0, 100, SunTimes.fallback, 1), closeTo(5, 0.01)); // full moon
    expect(waveBrightAt(w, 43200 * 1000, 100, SunTimes.fallback, 0), closeTo(100, 0.01));
    expect(waveBrightAt(w.copyWith(moonOn: false), 0, 100, SunTimes.fallback, 0), closeTo(5, 0.01));
  });

  test('a protocol 3 light gets the wave without the moon flag', () async {
    final link = FakeLink('aa', proto: 3);
    final c = LightConnection(link);
    await c.connect();
    expect(c.supportsFeed, isFalse);
    await c.writeWave(const WaveProgram(curveOn: true, moonOn: true));
    expect(link.waveWrites.last[1] & 4, 0);
  });

  test('algae control is read from config, not exported', () {
    final c = LightConfig.fromJson({'name': 'Tank', 'dim': [20, 1797000000]});
    expect(c.dim, (20, 1797000000));
    expect(c.dimUntil, DateTime.fromMillisecondsSinceEpoch(1797000000 * 1000));
    expect(c.toJson().containsKey('dim'), isFalse);
    expect(LightConfig.fromJson({'name': 'Tank'}).dim, isNull);
  });

  test('photoperiod: hours above 5 %, moonlight left out', () {
    const w = WaveProgram(curveOn: true, points: [
      WavePoint(0, 3),
      WavePoint(9 * 3600, 3, null, WaveAnchor.clock, WaveStyle.hold),
      WavePoint(10 * 3600, 80, null, WaveAnchor.clock, WaveStyle.hold),
      WavePoint(17 * 3600, 3, null, WaveAnchor.clock, WaveStyle.hold),
    ]);
    expect(lightSeconds(w), 7 * 3600);
    expect(lightText(7 * 3600 + 1800), '7 h 30 min');
    expect(lightSeconds(w.copyWith(curveOn: false)), isNull);
  });
}
