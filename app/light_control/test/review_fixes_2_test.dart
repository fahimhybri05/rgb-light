// Regression tests for the Bluetooth and data fixes from the 8 December 2026
// code review (H2, M11-M14, L13-L18).
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:light_control/ble/connection_manager.dart';
import 'package:light_control/ble/light_connection.dart';
import 'package:light_control/ble/protocol.dart';
import 'package:light_control/data/store.dart';
import 'package:light_control/data/transfer.dart';
import 'package:light_control/models/device_info.dart';
import 'package:light_control/models/home_models.dart';
import 'package:light_control/models/light_config.dart';

import 'fake_link.dart';

/// Drops the link while the connect attempt reads the config, after the
/// state subscription is set up.
class DropDuringConnect extends FakeLink {
  DropDuringConnect(super.deviceId);
  bool dropNext = true;

  @override
  Future<Uint8List> read(String characteristic) async {
    if (dropNext && characteristic == LcUuids.config) {
      dropNext = false;
      drop();
      await Future<void>.delayed(Duration.zero); // let the drop reach the connection
    }
    return super.read(characteristic);
  }
}

/// Counts writes in flight, from [track] on.
class CountingLink extends FakeLink {
  CountingLink(super.deviceId, {super.writeDelay});
  bool track = false;
  int active = 0, most = 0, disconnects = 0;

  @override
  Future<void> write(String characteristic, Uint8List value, {bool withoutResponse = false}) async {
    final counted = track;
    if (counted) {
      active++;
      if (active > most) most = active;
    }
    try {
      await super.write(characteristic, value, withoutResponse: withoutResponse);
    } finally {
      if (counted) active--;
    }
  }

  @override
  Future<void> disconnect() {
    disconnects++;
    return super.disconnect();
  }
}

String exportWith(List<Map<String, dynamic>> lights) =>
    jsonEncode({'format': 'light-control', 'version': 1, 'lights': lights});

void main() {
  group('H2: imported light ids', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('MAC check', () {
      expect(isMac('a0:b1:c2:d3:e4:f5'), isTrue);
      expect(isMac('A0:B1:C2:D3:E4:F5'), isTrue);
      expect(isMac('foo'), isFalse);
      expect(isMac('a0:b1:c2:d3:e4'), isFalse);
      expect(isMac('a0-b1-c2-d3-e4-f5'), isFalse);
      expect(isMac('g0:b1:c2:d3:e4:f5'), isFalse);
    });

    test('Android: an imported light gets the upper-case MAC as its id', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final s = AppStore(MemoryBackend());
      applyImport(s, ExportFile.decode(exportWith([{'mac': 'A0:b1:c2:d3:e4:f5', 'name': 'Desk'}])), ImportMode.merge);
      final l = s.lights.single;
      expect(l.mac, 'a0:b1:c2:d3:e4:f5'); // groups and scenes go by the lower-case MAC
      expect(l.id, 'A0:B1:C2:D3:E4:F5');
    });

    test('iOS: the id stays the MAC, which is never tried there', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final s = AppStore(MemoryBackend());
      applyImport(s, ExportFile.decode(exportWith([{'mac': 'a0:b1:c2:d3:e4:f5', 'name': 'Desk'}])), ImportMode.merge);
      expect(s.lights.single.id, 'a0:b1:c2:d3:e4:f5');
    });

    test('lights with a bad address are left out and named', () {
      final f = ExportFile.decode(exportWith([
        {'mac': 'a0:b1:c2:d3:e4:f5', 'name': 'Good'},
        {'mac': 'foo', 'name': 'Bad'},
        {'mac': '', 'name': 'Never read'},
        {'mac': 7, 'name': 'Number'},
      ]));
      expect(f.lights.map((l) => l.name), ['Good']);
      expect(f.skippedLights, ['Bad']);
      expect(f.skippedNote, contains('Bad'));
      expect(ExportFile.decode(exportWith([{'mac': 'a0:b1:c2:d3:e4:f5', 'name': 'Good'}])).skippedNote, isNull);
    });

    test('Android: lower-case ids from an older import are fixed on load', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final b = MemoryBackend()
        ..data = jsonEncode({
          'lights': [
            {'id': 'a0:b1:c2:d3:e4:f5', 'mac': 'a0:b1:c2:d3:e4:f5', 'name': 'Imported'},
            // the same light, imported and also added from a scan
            {'id': 'b0:b1:c2:d3:e4:f5', 'mac': 'b0:b1:c2:d3:e4:f5', 'name': 'Old copy'},
            {'id': 'B0:B1:C2:D3:E4:F5', 'mac': 'b0:b1:c2:d3:e4:f5', 'name': 'Scanned'},
            {'id': 'not-a-mac', 'mac': '', 'name': 'Other'},
          ],
        });
      final s = AppStore(b);
      await s.load();
      expect(s.lights.map((l) => l.id), ['A0:B1:C2:D3:E4:F5', 'B0:B1:C2:D3:E4:F5', 'not-a-mac']);
      expect(s.lights[1].name, 'Scanned');
      await s.flush();
      expect(b.data, contains('A0:B1:C2:D3:E4:F5'));
    });

    test('iOS: stored ids are left alone', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final b = MemoryBackend()
        ..data = jsonEncode({
          'lights': [
            {'id': 'a0:b1:c2:d3:e4:f5', 'mac': 'a0:b1:c2:d3:e4:f5', 'name': 'Imported'},
          ],
        });
      final s = AppStore(b);
      await s.load();
      expect(s.lights.single.id, 'a0:b1:c2:d3:e4:f5');
    });
  });

  group('M14: config name', () {
    const cfg = LightConfig(name: 'A very long light name here');

    test('the name is cut to fit', () {
      final op = Protocol.config(cfg, withName: true);
      expect(op['name'], Protocol.fitName(cfg.name));
      expect(utf8.encode(op['name'] as String).length, lessThanOrEqualTo(20));
    });

    test('an empty or blank name is left out', () {
      expect(Protocol.config(const LightConfig(name: ''), withName: true).containsKey('name'), isFalse);
      expect(Protocol.config(const LightConfig(name: '   '), withName: true).containsKey('name'), isFalse);
      expect(Protocol.config(const LightConfig(name: '   '), withName: true)['presets'], isNotNull);
    });

    test('without withName there is no name', () {
      expect(Protocol.config(cfg).containsKey('name'), isFalse);
    });
  });

  group('M11: drop during connect', () {
    test('the attempt stops and the light stays offline', () async {
      final link = DropDuringConnect('aa');
      final c = LightConnection(link);
      await expectLater(c.connect(), throwsA(anything));
      expect(c.status, LinkStatus.offline);
      expect(c.problem, 'Connection lost.');
      // a later attempt works as usual
      await c.connect();
      expect(c.isOnline, isTrue);
      link.drop();
      await Future<void>.delayed(Duration.zero);
      expect(c.status, LinkStatus.offline); // the new attempt listens for drops
      c.dispose();
    });
  });

  group('M12: write queue after a fast reconnect', () {
    test('a write from the old link does not start a second write', () async {
      final link = CountingLink('aa', writeDelay: const Duration(milliseconds: 40));
      final c = LightConnection(link);
      await c.connect();
      final old = c.send(Protocol.setPower(true)).catchError((Object _) {});
      await Future<void>.delayed(const Duration(milliseconds: 2));
      link.drop();
      await Future<void>.delayed(Duration.zero);
      link.track = true;
      final again = c.connect();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final later = [
        for (var i = 0; i < 3; i++) c.send(Protocol.setBrightness(i * 10)),
      ];
      await old;
      await again;
      await Future.wait(later);
      expect(link.most, 1);
      c.dispose();
    });
  });

  group('L13: queue order', () {
    test('a replaced slider value goes behind a command queued after it', () async {
      final link = FakeLink('aa', writeDelay: const Duration(milliseconds: 10));
      final c = LightConnection(link);
      await c.connect();
      link.commands.clear();
      final f = [
        c.send(Protocol.setPower(true)), // in flight
        c.send(Protocol.setBrightness(10), key: 'bright'),
        c.send(Protocol.usePreset(2)),
        c.send(Protocol.setBrightness(50), key: 'bright'),
      ];
      await Future.wait(f);
      expect(link.commands.map((m) => m['op']), ['set', 'preset', 'set']);
      expect(link.commands.last['br'], 50);
      c.dispose();
    });
  });

  group('M13: a wave that cannot be read', () {
    Uint8List bad() => Uint8List.fromList([9, 9, 9, 9]);

    test('readWave throws, and the waves stay unknown', () async {
      final link = FakeLink('aa')..waveBytes = bad();
      final c = LightConnection(link);
      await c.connect();
      expect(c.isOnline, isTrue); // the light still works
      expect(c.wavesKnown, isFalse);
      await expectLater(c.readWave(), throwsFormatException);
      link.waveBytes = const WaveProgram(curveOn: true, points: [WavePoint(3600, 40)]).encode();
      await c.readWave();
      expect(c.wavesKnown, isTrue);
      c.dispose();
    });

    test('the manager keeps the stored waves, or no config at all', () async {
      final store = AppStore(MemoryBackend());
      const mine = WaveWeek([WaveProgram(curveOn: true, points: [WavePoint(7200, 60)]), WaveProgram.unused, WaveProgram.unused]);
      store.upsertLight(const KnownLight(id: 'a', mac: 'a', name: 'A', addedAt: 0, config: LightConfig(name: 'A', waves: mine)));
      store.upsertLight(const KnownLight(id: 'b', mac: 'b', name: 'B', addedAt: 0));
      final links = {'a': FakeLink('a')..waveBytes = bad(), 'b': FakeLink('b')..waveBytes = bad()};
      final m = ConnectionManager(store, linkFactory: (id) => links[id]!);
      await m.connectAll();
      await Future<void>.delayed(Duration.zero);
      expect(m.of('a').isOnline, isTrue);
      expect(store.lightById('a')!.config!.waves, mine);
      expect(store.lightById('a')!.config!.name, 'Fake a'); // the rest still follows the light
      expect(store.lightById('b')!.config, isNull);
      m.dispose();
    });
  });

  group('L14: unexpected types', () {
    test('state and info read odd values as missing', () {
      final s = Protocol.parseState({'br': '50', 'r': 1.5, 'p': [['ff0000', 'x'], ['00ff00', 20]], 'wq': null});
      expect(s.bright, 100);
      expect(s.r, 1);
      expect(s.presets.length, 1);
      final i = DeviceInfo.fromJson({'proto': '3', 'fw': 2, 'mac': 5, 'sun': ['a', 1], 'loc': [1, 2], 'moon': 'full'});
      expect(i.proto, 0);
      expect(i.fw, '?');
      expect(i.mac, '');
      expect(i.loc, (1.0, 2.0));
      expect(i.moon, isNull);
    });
  });

  group('L15: last colour', () {
    test('a colour change is kept and saved without waking listeners', () async {
      final b = MemoryBackend();
      final s = AppStore(b);
      s.upsertLight(const KnownLight(id: 'a', mac: 'a', name: 'A', addedAt: 0));
      await s.flush();
      var calls = 0;
      s.addListener(() => calls++);
      s.noteDevice('a', rgb: 0x123456);
      expect(calls, 0);
      expect(s.lightById('a')!.lastRgb, 0x123456);
      await s.flush();
      expect(b.data, contains('${0x123456}'));
      s.noteDevice('a', name: 'B');
      expect(calls, 1);
    });
  });

  group('L16 and L18: manager', () {
    test('retryNow throws when it fails and schedules a retry', () async {
      final store = AppStore(MemoryBackend())..upsertLight(const KnownLight(id: 'a', mac: 'a', name: 'A', addedAt: 0));
      final link = FakeLink('a', reachable: false);
      final m = ConnectionManager(store, linkFactory: (_) => link);
      await expectLater(m.retryNow('a'), throwsA(anything));
      link.reachable = true;
      // first retry comes after 2 s
      await Future<void>.delayed(const Duration(milliseconds: 2100));
      expect(m.of('a').isOnline, isTrue);
      m.dispose();
    });

    test('retryNow keeps a link free', () async {
      final store = AppStore(MemoryBackend());
      final ids = [for (var i = 0; i <= ConnectionManager.maxLinks; i++) 'l$i'];
      for (final id in ids) {
        store.upsertLight(KnownLight(id: id, mac: id, name: id, addedAt: 0));
      }
      final m = ConnectionManager(store, linkFactory: FakeLink.new);
      await m.connectAll();
      expect(m.onlineCount, ConnectionManager.maxLinks);
      final left = ids.firstWhere((id) => !m.of(id).isOnline);
      await expectLater(m.retryNow(left), throwsA(anything));
      expect(m.of(left).problem, contains('Too many lights'));
      m.dispose();
    });

    test('disposing closes the OS links', () async {
      final store = AppStore(MemoryBackend())..upsertLight(const KnownLight(id: 'a', mac: 'a', name: 'A', addedAt: 0));
      final link = CountingLink('a');
      final m = ConnectionManager(store, linkFactory: (_) => link);
      await m.connectAll();
      expect(m.of('a').isOnline, isTrue);
      m.dispose();
      expect(link.disconnects, 1);
    });
  });
}
