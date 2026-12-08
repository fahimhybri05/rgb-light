import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:light_control/ble/connection_manager.dart';
import 'package:light_control/ble/light_connection.dart';
import 'package:light_control/ble/presence.dart';
import 'package:light_control/ble/protocol.dart';
import 'package:light_control/data/store.dart';
import 'package:light_control/models/home_models.dart';
import 'package:light_control/models/light_config.dart';

import 'fake_link.dart';

void main() {
  waveTests();
  group('LightConnection', () {
    test('connects, reads state/config/info and sets the clock', () async {
      final link = FakeLink('aa');
      final c = LightConnection(link);
      await c.connect();
      expect(c.status, LinkStatus.online);
      expect(c.info!.fw, '2.1.0');
      expect(c.config!.name, 'Fake aa');
      expect(link.commands.first['op'], 'time');
      c.dispose();
    });

    test('pairing failure leaves it offline with a reason', () async {
      final c = LightConnection(FakeLink('aa', failPair: true));
      await expectLater(c.connect(), throwsException);
      expect(c.status, LinkStatus.offline);
      expect(c.problem, contains('Pairing failed'));
      c.dispose();
    });

    test('a slider stream keeps only the latest waiting value', () async {
      final link = FakeLink('aa', writeDelay: const Duration(milliseconds: 20));
      final c = LightConnection(link);
      await c.connect();
      link.commands.clear();
      final f = [
        for (var v = 0; v <= 50; v += 10) c.send(Protocol.setBrightness(v), key: 'bright'),
      ];
      await Future.wait(f);
      // the first goes out at once, the rest collapse into the last value
      expect(link.commands.map((m) => m['br']), [0, 50]);
      c.dispose();
    });

    test('notifies update the state', () async {
      final link = FakeLink('aa');
      final c = LightConnection(link);
      await c.connect();
      await c.send(Protocol.setPower(true));
      await Future<void>.delayed(Duration.zero);
      expect(c.state!.on, isTrue);
      c.dispose();
    });

    test('a dropped link goes offline', () async {
      final link = FakeLink('aa');
      final c = LightConnection(link);
      await c.connect();
      link.drop();
      await Future<void>.delayed(Duration.zero);
      expect(c.status, LinkStatus.offline);
      c.dispose();
    });
  });

  group('ConnectionManager', () {
    late AppStore store;
    late Map<String, FakeLink> links;
    late ConnectionManager m;

    setUp(() {
      store = AppStore(MemoryBackend());
      for (final id in ['a', 'b', 'c']) {
        store.upsertLight(KnownLight(id: id, mac: id, name: id.toUpperCase(), addedAt: 0));
      }
      links = {'a': FakeLink('a'), 'b': FakeLink('b'), 'c': FakeLink('c', reachable: false)};
      m = ConnectionManager(store, linkFactory: (id) => links[id]!);
    });

    tearDown(() => m.dispose());

    test('group command reaches the lights in range and reports the rest', () async {
      await m.connectAll();
      await Future<void>.delayed(Duration.zero);
      final reached = await m.sendTo(['a', 'b', 'c'], (_) => Protocol.setPower(true));
      expect(reached, {'a', 'b'});
      expect(links['a']!.commands.last, {'op': 'set', 'on': 1});
    });

    test('forgetting a light drops its connection', () async {
      await m.connectAll();
      await Future<void>.delayed(Duration.zero);
      expect(m.maybe('a'), isNotNull);
      store.removeLight('a');
      expect(m.maybe('a'), isNull);
    });
  });

  group('Auto-connect', () {
    late AppStore store;
    late Map<String, FakeLink> links;
    late FakeScanner scanner;
    late ConnectionManager m;

    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    setUp(() async {
      store = AppStore(MemoryBackend());
      for (final id in ['a', 'b']) {
        store.upsertLight(KnownLight(id: id, mac: id, name: id.toUpperCase(), addedAt: 0));
      }
      links = {'a': FakeLink('a'), 'b': FakeLink('b', reachable: false)};
      scanner = FakeScanner();
      m = ConnectionManager(store, linkFactory: (id) => links[id]!, scanner: scanner, seenRetryGap: Duration.zero);
      await settle();
    });

    tearDown(() => m.dispose());

    test('scans while a light is offline and connects it when seen', () async {
      await m.connectAll();
      await settle();
      expect(m.of('a').isOnline, isTrue);
      expect(m.of('b').isOnline, isFalse);
      expect(scanner.scanning, isTrue);

      links['b']!.reachable = true; // the light is switched on
      scanner.see('B'); // device IDs may differ in case
      await settle();
      expect(m.of('b').isOnline, isTrue);
      expect(scanner.scanning, isFalse, reason: 'everything is online');
    });

    test('a dropped light starts the scan again', () async {
      links['b']!.reachable = true;
      await m.connectAll();
      await settle();
      expect(scanner.scanning, isFalse);
      links['a']!.drop();
      await settle();
      expect(scanner.scanning, isTrue);
    });

    test('unknown devices are ignored', () async {
      await m.connectAll();
      await settle();
      scanner.see('zz');
      await settle();
      expect(m.maybe('zz'), isNull);
    });

    test('adding a light holds the scan, and app pause stops it', () async {
      await m.connectAll();
      await settle();
      await m.holdScan();
      expect(scanner.scanning, isFalse);
      m.releaseScan();
      await settle();
      expect(scanner.scanning, isTrue);
      m.pause();
      await settle();
      expect(scanner.scanning, isFalse);
    });

    test('Bluetooth turning on retries every light at once', () async {
      scanner.adapter(false);
      await settle();
      await m.connectAll();
      await settle();
      expect(scanner.scanning, isFalse);
      links['b']!.reachable = true;
      scanner.adapter(true);
      await settle();
      expect(m.of('b').isOnline, isTrue);
    });
  });
}

void waveTests() {
  group('Wave (protocol 2)', () {
    const w = WaveProgram(curveOn: true, colorOn: true, points: [WavePoint(3600, 20, 0xff0000), WavePoint(7200, 80)]);

    test('connect reads the wave into the config', () async {
      final link = FakeLink('aa')..waveBytes = w.encode();
      final c = LightConnection(link);
      await c.connect();
      expect(c.supportsWave, isTrue);
      expect(c.config!.wave, w);
      expect(c.config!.name, 'Fake aa');
      c.dispose();
    });

    test('a stale service cache is cleared and the wave read again', () async {
      final link = FakeLink('aa')
        ..waveBytes = w.encode()
        ..staleCache = true;
      final c = LightConnection(link);
      await c.connect();
      expect(c.isOnline, isTrue);
      expect(link.rediscoveries, 1);
      expect(c.config!.wave, w);
      c.dispose();
    });

    test('saving writes the binary wave, and a newer revision is read again', () async {
      final link = FakeLink('aa');
      final c = LightConnection(link);
      await c.connect();
      await c.writeWave(w);
      expect(link.waveWrites.single, w.encode(format: 1), reason: 'a protocol 2 light gets format 1');
      expect(c.config!.wave, w);

      // another phone saves a different wave: the notify's wq changes
      const other = WaveProgram(points: [WavePoint(10, 10)]);
      final reads = link.waveReads;
      link.waveBytes = other.encode();
      link.notifyState({'wq': 99});
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(link.waveReads, greaterThan(reads));
      expect(c.config!.wave, other);
      c.dispose();
    });

    test('applying a config sends the settings, then the wave', () async {
      final link = FakeLink('aa');
      final c = LightConnection(link);
      await c.connect();
      link.commands.clear();
      await c.applyConfig(const LightConfig(name: 'Copy', waves: WaveWeek([w, WaveProgram.unused, WaveProgram.unused])));
      expect(link.commands.single['op'], 'config');
      expect(link.commands.single.containsKey('waves'), isFalse);
      expect(link.waveWrites.single, w.encode(format: 1));
      c.dispose();
    });

    test('firmware 2.0 (protocol 1) keeps its wave and is never sent the new one', () async {
      final link = FakeLink('aa', proto: 1);
      final c = LightConnection(link);
      await c.connect();
      expect(c.supportsWave, isFalse);
      await c.applyConfig(const LightConfig(name: 'Copy', waves: WaveWeek([w, WaveProgram.unused, WaveProgram.unused])));
      expect(link.waveWrites, isEmpty);
      expect(() => c.writeWave(w), throwsStateError);
      c.dispose();
    });
  });
}

class FakeScanner implements LightScanner {
  final _seen = StreamController<String>.broadcast();
  final _adapter = StreamController<bool>.broadcast();
  bool scanning = false;
  bool on = true;

  void see(String id) => _seen.add(id);
  void adapter(bool on) {
    this.on = on;
    if (!on) scanning = false; // the OS ends scans when Bluetooth goes off
    _adapter.add(on);
  }

  @override
  Stream<String> get seen => _seen.stream;
  @override
  Stream<bool> get adapterOn => _adapter.stream;
  @override
  Future<bool> isAdapterOn() async => on;
  @override
  Future<void> start() async => scanning = true;
  @override
  Future<void> stop() async => scanning = false;
}
