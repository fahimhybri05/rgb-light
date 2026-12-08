import 'dart:async';
import 'dart:typed_data';

import 'package:universal_ble/universal_ble.dart';

import 'protocol.dart';

/// The BLE operations one light needs. [UniversalBleLink] is the real one;
/// tests use a fake, so the connection logic runs without a radio.
abstract class LightLink {
  String get deviceId;
  Stream<bool> get connected;
  Future<void> connect();
  Future<void> disconnect();
  Future<int> requestMtu(int mtu);

  /// Make sure the link is bonded (OS pairing dialog asks for the passkey).
  Future<void> pair();
  Future<Uint8List> read(String characteristic);
  Future<void> write(String characteristic, Uint8List value, {bool withoutResponse = false});
  Future<Stream<Uint8List>> subscribe(String characteristic);

  /// Find the services again, dropping what the OS cached. Android keeps a
  /// bonded light's old service list, so after a firmware update that adds a
  /// characteristic (2.1's `wave`), reads of it fail until the cache is cleared.
  Future<void> rediscover();
}

class UniversalBleLink implements LightLink {
  @override
  final String deviceId;

  UniversalBleLink(this.deviceId);

  @override
  Stream<bool> get connected => UniversalBle.connectionStream(deviceId);

  @override
  Future<void> connect() async {
    await UniversalBle.connect(deviceId, timeout: const Duration(seconds: 15));
    await UniversalBle.discoverServices(deviceId);
  }

  @override
  Future<void> disconnect() => UniversalBle.disconnect(deviceId);

  @override
  Future<void> rediscover() async {
    await UniversalBle.discoverServices(
      deviceId,
      platformConfig: DiscoverServicesPlatformConfig(android: AndroidDiscoverServicesOptions(clearGattCache: true)),
    );
  }

  @override
  Future<int> requestMtu(int mtu) async {
    try {
      return await UniversalBle.requestMtu(deviceId, mtu);
    } catch (_) {
      return 23; // iOS negotiates on its own; keep going
    }
  }

  @override
  Future<void> pair() async {
    // Android shows the system passkey dialog. On iOS, pairing starts when an
    // encrypted characteristic is first read, so pass one as the pairing command.
    if (await UniversalBle.isPaired(deviceId,
            pairingCommand: BleCommand(service: LcUuids.service, characteristic: LcUuids.info)) ==
        true) {
      return;
    }
    await UniversalBle.pair(deviceId,
        pairingCommand: BleCommand(service: LcUuids.service, characteristic: LcUuids.info),
        timeout: const Duration(seconds: 90));
  }

  @override
  Future<Uint8List> read(String characteristic) =>
      UniversalBle.read(deviceId, LcUuids.service, characteristic);

  @override
  Future<void> write(String characteristic, Uint8List value, {bool withoutResponse = false}) =>
      UniversalBle.write(deviceId, LcUuids.service, characteristic, value, withoutResponse: withoutResponse);

  @override
  Future<Stream<Uint8List>> subscribe(String characteristic) async {
    await UniversalBle.subscribeNotifications(deviceId, LcUuids.service, characteristic);
    return UniversalBle.characteristicValueStream(deviceId, characteristic);
  }
}
