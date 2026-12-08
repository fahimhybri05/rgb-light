import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;

import '../core/wave_templates.dart';
import '../models/home_models.dart';
import '../models/light_config.dart';
import 'store.dart';

/// The export file: `light-control-export.json`.
///
/// ```json
/// {"format":"light-control","version":1,"exported":"2026-12-07T21:00:00.000Z",
///  "lights":[{"mac":"a0:b1:...","name":"Desk","config":{...}}],
///  "groups":[{"id":"...","name":"Bedroom","members":["a0:b1:..."]}],
///  "scenes":[{"id":"...","name":"Evening","entries":[{"mac":"...","on":1,"r":255,...}]}],
///  "waveTemplates":[{"id":"...","name":"My evening","wave":{...}}]}
/// ```
/// Lights are keyed by MAC: the platform device ID differs between phones.
class ExportFile {
  static const format = 'light-control';
  static const version = 1;
  static const fileName = 'light-control-export.json';

  final List<ExportedLight> lights;
  final List<LightGroup> groups;
  final List<Scene> scenes;
  final List<WaveTemplate> templates; // the user's wave templates
  final DateTime? exported;

  /// Names of lights in the file that were left out because their address is
  /// not a valid MAC (a hand-edited or damaged file). Empty for a good file.
  final List<String> skippedLights;

  const ExportFile({
    required this.lights,
    this.groups = const [],
    this.scenes = const [],
    this.templates = const [],
    this.exported,
    this.skippedLights = const [],
  });

  /// A line for the user about lights left out, or null when none were.
  String? get skippedNote {
    if (skippedLights.isEmpty) return null;
    final n = skippedLights.length;
    return '$n light${n == 1 ? '' : 's'} in this file had a damaged address and '
        '${n == 1 ? 'was' : 'were'} left out: ${skippedLights.join(', ')}.';
  }

  /// Everything in the store, or only [onlyMacs] (with the groups and scene
  /// entries that refer to them).
  factory ExportFile.fromStore(AppStore s, {Set<String>? onlyMacs}) {
    bool keep(String mac) => onlyMacs == null || onlyMacs.contains(mac);
    return ExportFile(
      lights: [
        for (final l in s.lights)
          if (keep(l.mac)) ExportedLight(mac: l.mac, name: l.name, config: l.config),
      ],
      groups: [
        for (final g in s.groups)
          if (onlyMacs == null || g.members.any(keep)) g.copyWith(members: g.members.where(keep).toList()),
      ],
      scenes: [
        for (final sc in s.scenes)
          if (onlyMacs == null || sc.entries.any((e) => keep(e.mac)))
            sc.copyWith(entries: sc.entries.where((e) => keep(e.mac)).toList()),
      ],
      templates: s.waveTemplates,
      exported: DateTime.now().toUtc(),
    );
  }

  String encode() => const JsonEncoder.withIndent('  ').convert({
        'format': format,
        'version': version,
        'exported': (exported ?? DateTime.now().toUtc()).toIso8601String(),
        'lights': lights.map((l) => l.toJson()).toList(),
        'groups': groups.map((g) => g.toJson()).toList(),
        'scenes': scenes.map((s) => s.toJson()).toList(),
        if (templates.isNotEmpty) 'waveTemplates': templates.map((t) => t.toJson()).toList(),
      });

  /// Parse and check a file. Throws [FormatException] with a message for the user.
  static ExportFile decode(String text) {
    final Object? j;
    try {
      j = jsonDecode(text);
    } catch (_) {
      throw const FormatException('This file is not a Light Control export.');
    }
    if (j is! Map<String, dynamic> || j['format'] != format) {
      throw const FormatException('This file is not a Light Control export.');
    }
    final v = j['version'];
    if (v is! int || v > version) {
      throw const FormatException('This export comes from a newer version of Light Control. Update the app first.');
    }
    final m = j;
    List<Map<String, dynamic>> list(String k) =>
        (m[k] as List? ?? []).whereType<Map>().map(Map<String, dynamic>.from).toList();
    try {
      final lights = <ExportedLight>[];
      final skipped = <String>[];
      for (final l in list('lights').map(ExportedLight.fromJson)) {
        if (l.mac.isEmpty) continue; // a light whose address was never read: nothing to import
        if (isMac(l.mac)) {
          lights.add(l);
        } else {
          // Any other string would become a device id that is retried forever
          debugPrint('Import: skipped light "${l.name}" with a bad address "${l.mac}"');
          skipped.add(l.name);
        }
      }
      return ExportFile(
        lights: lights,
        skippedLights: skipped,
        groups: list('groups').map(LightGroup.fromJson).toList(),
        scenes: list('scenes').map(Scene.fromJson).toList(),
        templates: list('waveTemplates').map(WaveTemplate.fromJson).where((t) => t.id.isNotEmpty).toList(),
        exported: DateTime.tryParse('${m['exported']}'),
      );
    } catch (_) {
      throw const FormatException('Part of this export is damaged. Nothing was imported.');
    }
  }
}

class ExportedLight {
  final String mac;
  final String name;
  final LightConfig? config;

  const ExportedLight({required this.mac, required this.name, this.config});

  Map<String, dynamic> toJson() => {'mac': mac, 'name': name, if (config != null) 'config': config!.toJson()};

  static ExportedLight fromJson(Map<String, dynamic> j) => ExportedLight(
        mac: (j['mac'] is String ? j['mac'] as String : '').trim().toLowerCase(),
        name: j['name'] as String? ?? 'Light',
        config: j['config'] is Map ? LightConfig.fromJson(Map<String, dynamic>.from(j['config'])) : null,
      );
}

enum ImportMode { merge, replace }

/// Apply an export to the store.
///
/// - Lights already known (same MAC) get the imported name and config.
/// - Lights not known yet are added with the MAC as their device ID
///   ([deviceIdForMac]). They connect directly on Android, where the device ID
///   is the MAC in upper case. On iOS they connect once the light is added
///   from a scan (the store matches by MAC).
/// - Groups, scenes and wave templates: merge keeps existing ones and adds or
///   replaces by id; replace drops everything first.
void applyImport(AppStore store, ExportFile f, ImportMode mode) {
  final now = DateTime.now().millisecondsSinceEpoch;
  final lights = mode == ImportMode.replace ? <KnownLight>[] : [...store.lights];
  final existing = {for (final l in store.lights) l.mac: l};
  for (final e in f.lights) {
    if (!isMac(e.mac)) continue; // decode already leaves these out
    final old = existing[e.mac];
    final merged = (old ??
            KnownLight(id: deviceIdForMac(e.mac), mac: e.mac, name: e.name, addedAt: now))
        .copyWith(name: e.name, config: e.config);
    final i = lights.indexWhere((l) => l.mac == e.mac);
    if (i >= 0) {
      lights[i] = merged;
    } else {
      lights.add(merged);
    }
  }
  List<T> mergeById<T>(List<T> cur, List<T> add, String Function(T) id) {
    final out = mode == ImportMode.replace ? <T>[] : [...cur];
    for (final x in add) {
      final i = out.indexWhere((o) => id(o) == id(x));
      if (i >= 0) {
        out[i] = x;
      } else {
        out.add(x);
      }
    }
    return out;
  }

  store.replaceAll(
    lights: lights,
    groups: mergeById(store.groups, f.groups, (g) => g.id),
    scenes: mergeById(store.scenes, f.scenes, (s) => s.id),
    waveTemplates: mergeById(store.waveTemplates, f.templates, (t) => t.id),
  );
}
