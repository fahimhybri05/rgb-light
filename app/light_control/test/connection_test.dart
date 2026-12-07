import 'package:flutter_test/flutter_test.dart';
import 'package:light_control/ble/connection_manager.dart';
import 'package:light_control/ble/light_connection.dart';
import 'package:light_control/ble/protocol.dart';
import 'package:light_control/data/store.dart';
import 'package:light_control/models/home_models.dart';

import 'fake_link.dart';

void main() {
  group('LightConnection', () {
    test('connects, reads state/config/info and sets the clock', () async {
      final link = FakeLink('aa');
      final c = LightConnection(link);
      await c.connect();
      expect(c.status, LinkStatus.online);
      expect(c.info!.fw, '2.0.0');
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
}
