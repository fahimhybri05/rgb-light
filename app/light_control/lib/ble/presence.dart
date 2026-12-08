import 'dart:async';

import 'package:universal_ble/universal_ble.dart';

import 'protocol.dart';

/// Watches the air for Light Control advertisements and for the Bluetooth
/// adapter turning on or off. [ConnectionManager] uses it to connect a known
/// light the moment it is seen, instead of waiting for its next retry.
abstract class LightScanner {
  /// Device IDs of Light Control devices seen while scanning.
  Stream<String> get seen;

  /// True when Bluetooth is on and usable, false when it is off.
  Stream<bool> get adapterOn;

  Future<bool> isAdapterOn();
  Future<void> start();
  Future<void> stop();
}

class UniversalBleScanner implements LightScanner {
  @override
  Stream<String> get seen => UniversalBle.scanStream.map((d) => d.deviceId);

  @override
  Stream<bool> get adapterOn =>
      UniversalBle.availabilityStream.map((s) => s == AvailabilityState.poweredOn);

  @override
  Future<bool> isAdapterOn() async =>
      await UniversalBle.getBluetoothAvailabilityState() == AvailabilityState.poweredOn;

  @override
  Future<void> start() =>
      UniversalBle.startScan(scanFilter: ScanFilter(withServices: [LcUuids.service]));

  @override
  Future<void> stop() => UniversalBle.stopScan();
}
