import 'dart:ui' show Color;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;

import 'light_config.dart';

final _macPattern = RegExp(r'^[0-9a-fA-F]{2}(:[0-9a-fA-F]{2}){5}$');

/// True for a Bluetooth address written as six hex pairs, "a0:b1:c2:d3:e4:f5".
bool isMac(String s) => _macPattern.hasMatch(s);

/// The device id for a light known only by its MAC (an imported light).
///
/// On Android the device id is the MAC, and the system accepts it only in
/// upper case (`BluetoothAdapter.getRemoteDevice`). On iOS the device id is a
/// UUID the phone makes up, so a MAC can never reach the light there; the
/// MAC stays as it is until the light is added again from a scan.
String deviceIdForMac(String mac) => defaultTargetPlatform == TargetPlatform.android ? mac.toUpperCase() : mac;

/// A light the user added. `id` is the platform BLE device ID (the MAC on
/// Android, a UUID on iOS); `mac` comes from the device's `info` and is the
/// stable ID used in exports, because it is the same on every phone.
class KnownLight {
  final String id;
  final String mac;
  final String name;
  final LightConfig? config; // last config read from the device, for export/offline view
  final int lastRgb; // last color shown, for the tile while offline
  final int addedAt; // ms since epoch, for ordering

  const KnownLight({
    required this.id,
    required this.mac,
    required this.name,
    this.config,
    this.lastRgb = 0xFFFFFF,
    required this.addedAt,
  });

  Color get lastColor => Color(0xFF000000 | lastRgb);

  KnownLight copyWith({String? id, String? mac, String? name, LightConfig? config, int? lastRgb}) => KnownLight(
        id: id ?? this.id,
        mac: mac ?? this.mac,
        name: name ?? this.name,
        config: config ?? this.config,
        lastRgb: lastRgb ?? this.lastRgb,
        addedAt: addedAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'mac': mac,
        'name': name,
        if (config != null) 'config': config!.toJson(),
        'lastRgb': lastRgb,
        'addedAt': addedAt,
      };

  static KnownLight fromJson(Map<String, dynamic> j) => KnownLight(
        id: j['id'] as String,
        mac: j['mac'] as String? ?? '',
        name: j['name'] as String? ?? 'Light',
        config: j['config'] is Map ? LightConfig.fromJson(Map<String, dynamic>.from(j['config'])) : null,
        lastRgb: (j['lastRgb'] as num?)?.toInt() ?? 0xFFFFFF,
        addedAt: (j['addedAt'] as num?)?.toInt() ?? 0,
      );
}

/// A named set of lights controlled together. Members are light MACs.
class LightGroup {
  final String id;
  final String name;
  final List<String> members;

  const LightGroup({required this.id, required this.name, this.members = const []});

  LightGroup copyWith({String? name, List<String>? members}) =>
      LightGroup(id: id, name: name ?? this.name, members: members ?? this.members);

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'members': members};

  static LightGroup fromJson(Map<String, dynamic> j) => LightGroup(
        id: j['id'] as String,
        name: j['name'] as String? ?? 'Group',
        members: (j['members'] as List? ?? []).whereType<String>().toList(), // an import may hold anything
      );
}

/// What one light looks like in a scene.
class SceneEntry {
  final String mac;
  final bool on;
  final int r, g, b, bright, channels;

  const SceneEntry({
    required this.mac,
    required this.on,
    required this.r,
    required this.g,
    required this.b,
    required this.bright,
    this.channels = 7,
  });

  Color get shownColor => Color.fromARGB(
        255,
        channels & 1 != 0 ? r : 0,
        channels & 2 != 0 ? g : 0,
        channels & 4 != 0 ? b : 0,
      );

  Map<String, dynamic> toJson() =>
      {'mac': mac, 'on': on ? 1 : 0, 'r': r, 'g': g, 'b': b, 'br': bright, 'ch': channels};

  static SceneEntry fromJson(Map<String, dynamic> j) => SceneEntry(
        mac: j['mac'] as String,
        on: j['on'] == 1,
        r: (j['r'] as num?)?.toInt() ?? 255,
        g: (j['g'] as num?)?.toInt() ?? 255,
        b: (j['b'] as num?)?.toInt() ?? 255,
        bright: (j['br'] as num?)?.toInt() ?? 100,
        channels: (j['ch'] as num?)?.toInt() ?? 7,
      );
}

/// A saved look for several lights at once.
class Scene {
  final String id;
  final String name;
  final List<SceneEntry> entries;

  const Scene({required this.id, required this.name, this.entries = const []});

  Scene copyWith({String? name, List<SceneEntry>? entries}) =>
      Scene(id: id, name: name ?? this.name, entries: entries ?? this.entries);

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'entries': entries.map((e) => e.toJson()).toList()};

  static Scene fromJson(Map<String, dynamic> j) => Scene(
        id: j['id'] as String,
        name: j['name'] as String? ?? 'Scene',
        entries: (j['entries'] as List? ?? [])
            .map((e) => SceneEntry.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}
