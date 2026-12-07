import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:light_control/ble/link.dart';
import 'package:light_control/ble/protocol.dart';

/// A pretend light: answers reads, records commands, notifies state.
class FakeLink implements LightLink {
  @override
  final String deviceId;
  final String mac;
  bool reachable;
  bool failPair;
  Duration writeDelay;

  FakeLink(this.deviceId, {String? mac, this.reachable = true, this.failPair = false, this.writeDelay = Duration.zero})
      : mac = mac ?? deviceId;

  final commands = <Map<String, dynamic>>[];
  final _state = StreamController<Uint8List>.broadcast();
  final _conn = StreamController<bool>.broadcast();
  Map<String, dynamic> state = {'seq': 1, 'r': 255, 'g': 255, 'b': 255, 'br': 100, 'on': 0, 'ch': 7, 'wa': 0, 'wb': 100, 'wh': 0, 'id': 0, 'p': []};

  @override
  Stream<bool> get connected => _conn.stream;

  @override
  Future<void> connect() async {
    if (!reachable) throw TimeoutException('timeout');
  }

  @override
  Future<void> disconnect() async => _conn.add(false);

  /// The light drops the link (out of range).
  void drop() => _conn.add(false);

  @override
  Future<int> requestMtu(int mtu) async => 517;

  @override
  Future<void> pair() async {
    if (failPair) throw Exception('pairing failed');
  }

  @override
  Future<Uint8List> read(String characteristic) async {
    final m = switch (characteristic) {
      LcUuids.state => state,
      LcUuids.config => {'name': 'Fake $deviceId'},
      LcUuids.info => {'proto': 1, 'fw': '2.0.0', 'mac': mac, 'clockSet': 1, 'clock': 600},
      _ => <String, dynamic>{},
    };
    return Uint8List.fromList(utf8.encode(jsonEncode(m)));
  }

  @override
  Future<void> write(String characteristic, Uint8List value, {bool withoutResponse = false}) async {
    if (!reachable) throw TimeoutException('timeout');
    await Future<void>.delayed(writeDelay);
    final op = jsonDecode(utf8.decode(value)) as Map<String, dynamic>;
    commands.add(op);
    if (op['op'] == 'set' && op.containsKey('on')) {
      state = {...state, 'on': op['on'], 'seq': state['seq'] + 1};
      _state.add(Uint8List.fromList(utf8.encode(jsonEncode(state))));
    }
  }

  @override
  Future<Stream<Uint8List>> subscribe(String characteristic) async => _state.stream;
}
