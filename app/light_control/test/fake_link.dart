import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:light_control/ble/link.dart';
import 'package:light_control/ble/protocol.dart';
import 'package:light_control/models/wave_program.dart';

/// A pretend light: answers reads, records commands, notifies state.
class FakeLink implements LightLink {
  @override
  final String deviceId;
  final String mac;
  bool reachable;
  bool failPair;
  Duration writeDelay;
  int proto;

  FakeLink(this.deviceId,
      {String? mac, this.reachable = true, this.failPair = false, this.writeDelay = Duration.zero, this.proto = 2})
      : mac = mac ?? deviceId;

  /// The light's waves, as the wave characteristics hold them: slot 0 only
  /// before protocol 3.
  final waveSlots = <Uint8List>[const WaveProgram().encode(), WaveProgram.unused.encode(), WaveProgram.unused.encode()];
  Uint8List get waveBytes => waveSlots[0];
  set waveBytes(Uint8List b) => waveSlots[0] = b;
  final waveWrites = <Uint8List>[];
  final waveWriteSlots = <int>[];
  int waveReads = 0;
  int readsBetweenWaveWrites = 0; // wave reads while the app still had wave writes queued
  int pendingWaveWrites = 0; // set by a test: wave writes it has started

  /// Pretend the phone cached an old service list without `wave` until [rediscover].
  bool staleCache = false;
  int rediscoveries = 0;

  @override
  Future<void> rediscover() async {
    rediscoveries++;
    staleCache = false;
  }

  final commands = <Map<String, dynamic>>[];
  List<Object?>? loc; // the light's location (protocol 3)
  final _state = StreamController<Uint8List>.broadcast();
  final _conn = StreamController<bool>.broadcast();
  Map<String, dynamic> state = {'seq': 1, 'r': 255, 'g': 255, 'b': 255, 'br': 100, 'on': 0, 'ch': 7, 'wa': 0, 'wb': 100, 'wh': 0, 'wq': 0, 'id': 0, 'p': []};

  /// The light notifies a new state (another phone changed something).
  void notifyState(Map<String, dynamic> changes) {
    state = {...state, ...changes, 'seq': state['seq'] + 1};
    _state.add(Uint8List.fromList(utf8.encode(jsonEncode(state))));
  }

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
    final slot = LcUuids.waves.indexOf(characteristic);
    if (slot >= 0) {
      if (proto < 2 || staleCache || (slot > 0 && proto < 3)) throw Exception('no such characteristic');
      waveReads++;
      if (pendingWaveWrites > 0) readsBetweenWaveWrites++;
      return waveSlots[slot];
    }
    final m = switch (characteristic) {
      LcUuids.state => state,
      LcUuids.config => {'name': 'Fake $deviceId', 'loc': ?loc},
      LcUuids.info => {
          'proto': proto,
          'fw': proto >= 3 ? '2.2.0' : proto >= 2 ? '2.1.0' : '2.0.0',
          'mac': mac,
          'clockSet': 1,
          'clock': 600,
          if (proto >= 3) ...{'tz': 'CET-1CEST,M3.5.0,M10.5.0/3', 'sun': [16976, 77590], 'date': '2026-06-21', 'wd': 0},
          'loc': ?loc,
        },
      _ => <String, dynamic>{},
    };
    return Uint8List.fromList(utf8.encode(jsonEncode(m)));
  }

  @override
  Future<void> write(String characteristic, Uint8List value, {bool withoutResponse = false}) async {
    if (!reachable) throw TimeoutException('timeout');
    await Future<void>.delayed(writeDelay);
    final slot = LcUuids.waves.indexOf(characteristic);
    if (slot >= 0) {
      waveWrites.add(value);
      waveWriteSlots.add(slot);
      waveSlots[slot] = value;
      if (pendingWaveWrites > 0) pendingWaveWrites--;
      notifyState({'wq': state['wq'] + 1});
      return;
    }
    final op = jsonDecode(utf8.decode(value)) as Map<String, dynamic>;
    commands.add(op);
    if (op['op'] == 'loc') loc = op['clear'] == 1 ? null : [op['lat'], op['lon']];
    if (op['op'] == 'set' && op.containsKey('on')) {
      state = {...state, 'on': op['on'], 'seq': state['seq'] + 1};
      _state.add(Uint8List.fromList(utf8.encode(jsonEncode(state))));
    }
  }

  @override
  Future<Stream<Uint8List>> subscribe(String characteristic) async => _state.stream;
}
