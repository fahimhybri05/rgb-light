import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../models/home_models.dart';
import '../core/wave_templates.dart';
import '../models/light_config.dart';

/// Where the store keeps its JSON. A file in the app's documents folder;
/// tests use [MemoryBackend].
abstract class StoreBackend {
  Future<String?> load();
  Future<void> save(String json);
}

class FileBackend implements StoreBackend {
  Future<File> _file() async => File('${(await getApplicationDocumentsDirectory()).path}/light_control.json');

  @override
  Future<String?> load() async {
    final f = await _file();
    return await f.exists() ? f.readAsString() : null;
  }

  @override
  Future<void> save(String json) async {
    final f = await _file();
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(json, flush: true);
    await tmp.rename(f.path); // atomic: never a half-written file
  }
}

class MemoryBackend implements StoreBackend {
  String? data;
  @override
  Future<String?> load() async => data;
  @override
  Future<void> save(String json) async => data = json;
}

/// The app's own data: the lights the user added, groups and scenes.
/// Settings of each light live on the light; a copy is kept here for export
/// and for showing lights that are out of range.
class AppStore extends ChangeNotifier {
  final StoreBackend backend;
  AppStore(this.backend);

  List<KnownLight> lights = [];
  List<LightGroup> groups = [];
  List<Scene> scenes = [];

  /// Light shown on the home-screen widget (MAC), or a group (id), or null.
  String? widgetTarget;

  /// Theme preference: 'dark', 'light', or 'system'.
  String themeMode = 'dark';
  String timeFormat = '24h'; // '24h' or '12h' (AM/PM), for every time the app shows

  /// Whether the first-run onboarding has been completed or skipped.
  bool onboardingDone = false;

  /// Wave shapes the user saved from the wave editor.
  List<WaveTemplate> waveTemplates = [];

  Timer? _saveTimer;
  Future<void> _writeChain = Future.value();

  Future<void> load() async {
    final s = await backend.load();
    if (s == null) return;
    try {
      fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (e) {
      debugPrint('Store: unreadable data, starting empty: $e');
    }
    notifyListeners();
  }

  Map<String, dynamic> toJson() => {
        'version': 1,
        'lights': lights.map((l) => l.toJson()).toList(),
        'groups': groups.map((g) => g.toJson()).toList(),
        'scenes': scenes.map((s) => s.toJson()).toList(),
        'widgetTarget': ?widgetTarget,
        if (themeMode != 'dark') 'themeMode': themeMode,
        if (timeFormat != '24h') 'timeFormat': timeFormat,
        if (onboardingDone) 'onboardingDone': true,
        if (waveTemplates.isNotEmpty) 'waveTemplates': waveTemplates.map((t) => t.toJson()).toList(),
      };

  void fromJson(Map<String, dynamic> j) {
    List<Map<String, dynamic>> list(String k) =>
        (j[k] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    lights = list('lights').map(KnownLight.fromJson).toList();
    groups = list('groups').map(LightGroup.fromJson).toList();
    scenes = list('scenes').map(Scene.fromJson).toList();
    widgetTarget = j['widgetTarget'] as String?;
    themeMode = (j['themeMode'] as String?) ?? 'dark';
    timeFormat = j['timeFormat'] == '12h' ? '12h' : '24h';
    onboardingDone = (j['onboardingDone'] as bool?) ?? false;
    waveTemplates = list('waveTemplates').map(WaveTemplate.fromJson).toList();
  }

  void _changed() {
    notifyListeners();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), () {
      flush().catchError((Object e) => debugPrint('Store save failed: $e'));
    });
  }

  Future<void> flush() {
    _saveTimer?.cancel();
    final payload = jsonEncode(toJson());
    _writeChain = _writeChain.then((_) => backend.save(payload));
    return _writeChain;
  }

  // ---------- Lights ----------
  KnownLight? lightById(String id) => lights.where((l) => l.id == id).firstOrNull;
  KnownLight? lightByMac(String mac) => lights.where((l) => l.mac == mac).firstOrNull;

  void upsertLight(KnownLight l) {
    final i = lights.indexWhere((x) => x.id == l.id || (l.mac.isNotEmpty && x.mac == l.mac));
    if (i >= 0) {
      lights[i] = l;
    } else {
      lights.add(l);
    }
    _changed();
  }

  /// Remember what the device reported. Saves only when something changed,
  /// because this runs on every state notify.
  void noteDevice(String id, {String? name, String? mac, LightConfig? config, int? rgb}) {
    final l = lightById(id);
    if (l == null) return;
    final n = l.copyWith(name: name, mac: mac, config: config, lastRgb: rgb);
    final sameConfig = config == null ||
        (l.config != null && jsonEncode(l.config!.toJson()) == jsonEncode(config.toJson()));
    if (n.name == l.name && n.mac == l.mac && n.lastRgb == l.lastRgb && sameConfig) return;
    lights[lights.indexOf(l)] = n;
    _changed();
  }

  void removeLight(String id) {
    final l = lightById(id);
    if (l == null) return;
    lights.remove(l);
    groups = [for (final g in groups) g.copyWith(members: g.members.where((m) => m != l.mac).toList())];
    scenes = [for (final s in scenes) s.copyWith(entries: s.entries.where((e) => e.mac != l.mac).toList())];
    _changed();
  }

  // ---------- Groups ----------
  void saveGroup(LightGroup g) {
    final i = groups.indexWhere((x) => x.id == g.id);
    if (i >= 0) {
      groups[i] = g;
    } else {
      groups.add(g);
    }
    _changed();
  }

  void removeGroup(String id) {
    groups.removeWhere((g) => g.id == id);
    if (widgetTarget == id) widgetTarget = null;
    _changed();
  }

  // ---------- Scenes ----------
  void saveScene(Scene s) {
    final i = scenes.indexWhere((x) => x.id == s.id);
    if (i >= 0) {
      scenes[i] = s;
    } else {
      scenes.add(s);
    }
    _changed();
  }

  void removeScene(String id) {
    scenes.removeWhere((s) => s.id == id);
    _changed();
  }

  void setWidgetTarget(String? t) {
    widgetTarget = t;
    _changed();
  }

  void setTimeFormat(String f) {
    if (timeFormat == f || (f != '12h' && f != '24h')) return;
    timeFormat = f;
    _changed();
  }

  void setThemeMode(String mode) {
    if (themeMode == mode) return;
    themeMode = mode;
    _changed();
  }

  /// Save a wave shape under [name]; the same name replaces the older one.
  void saveWaveTemplate(String name, WaveProgram wave) {
    final old = waveTemplates.where((t) => t.name == name).firstOrNull;
    final t = WaveTemplate(id: old?.id ?? newId(), name: name, wave: wave);
    waveTemplates = [for (final x in waveTemplates) if (x.name != name) x, t];
    _changed();
  }

  void removeWaveTemplate(String id) {
    waveTemplates = waveTemplates.where((t) => t.id != id).toList();
    _changed();
  }

  /// Rename one of the user's templates. A template already using [name] is replaced.
  void renameWaveTemplate(String id, String name) {
    final t = waveTemplates.where((t) => t.id == id).firstOrNull;
    if (t == null) return;
    waveTemplates = [
      for (final x in waveTemplates)
        if (x.id == id) WaveTemplate(id: id, name: name, wave: x.wave) else if (x.name != name) x,
    ];
    _changed();
  }

  /// A copy of any template (built-in or the user's) as a new one of the user's.
  WaveTemplate duplicateWaveTemplate(WaveTemplate t) {
    var name = '${t.name} copy';
    for (var n = 2; waveTemplates.any((x) => x.name == name); n++) {
      name = '${t.name} copy $n';
    }
    final c = WaveTemplate(id: newId(), name: name, wave: t.wave);
    waveTemplates = [...waveTemplates, c];
    _changed();
    return c;
  }

  void setOnboardingDone(bool done) {
    if (onboardingDone == done) return;
    onboardingDone = done;
    _changed();
  }

  /// Replace everything (import with "replace").
  void replaceAll({
    required List<KnownLight> lights,
    required List<LightGroup> groups,
    required List<Scene> scenes,
    List<WaveTemplate>? waveTemplates,
  }) {
    this.lights = lights;
    this.groups = groups;
    this.scenes = scenes;
    if (waveTemplates != null) this.waveTemplates = waveTemplates;
    _changed();
  }
}

String newId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);
