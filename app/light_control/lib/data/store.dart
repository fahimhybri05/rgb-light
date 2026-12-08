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

  /// Keeps a copy of data that could not be read, before it is overwritten.
  Future<void> keepUnreadable(String raw);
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

  @override
  Future<void> keepUnreadable(String raw) async {
    final f = await _file();
    await File('${f.path}.bak').writeAsString(raw, flush: true);
  }
}

class MemoryBackend implements StoreBackend {
  String? data;
  @override
  Future<String?> load() async => data;
  @override
  Future<void> save(String json) async => data = json;
  String? unreadable;
  @override
  Future<void> keepUnreadable(String raw) async => unreadable = raw;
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

  /// Feeding light: how long and how bright, as last picked.
  int feedMinutes = 15;
  int feedBright = 30;

  /// Aquarium mode: shows the feeding light, algae control, moonlight and
  /// aquarium wave templates. Off, the app is a plain RGB light control.
  bool aquarium = false;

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
      final skipped = fromJson(jsonDecode(s) as Map<String, dynamic>);
      if (skipped > 0) {
        debugPrint('Store: skipped $skipped unreadable records');
        await backend.keepUnreadable(s);
      }
      if (_migrated) {
        _migrated = false;
        _changed(); // save the fixed ids
      }
    } catch (e) {
      // Keep the original: the next save would overwrite it
      debugPrint('Store: unreadable data, starting empty: $e');
      try {
        await backend.keepUnreadable(s);
      } catch (_) {}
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
        'feed': [feedMinutes, feedBright],
        if (aquarium) 'aquarium': true,
        if (onboardingDone) 'onboardingDone': true,
        if (waveTemplates.isNotEmpty) 'waveTemplates': waveTemplates.map((t) => t.toJson()).toList(),
      };

  /// Reads everything first and assigns only when done, so a bad file never
  /// leaves the store half loaded. A record that cannot be read is skipped,
  /// not allowed to take the others with it. Returns how many were skipped.
  int fromJson(Map<String, dynamic> j) {
    var skipped = 0;
    List<T> list<T>(String k, T Function(Map<String, dynamic>) f) {
      final out = <T>[];
      final raw = j[k];
      if (raw is! List) return out;
      for (final e in raw) {
        try {
          out.add(f(Map<String, dynamic>.from(e as Map)));
        } catch (err) {
          skipped++;
          debugPrint('Store: skipped a $k record: $err');
        }
      }
      return out;
    }

    final lights = _fixImportedIds(list('lights', KnownLight.fromJson));
    final groups = list('groups', LightGroup.fromJson);
    final scenes = list('scenes', Scene.fromJson);
    final templates = list('waveTemplates', WaveTemplate.fromJson);
    final target = j['widgetTarget'];
    final theme = j['themeMode'];
    this.lights = lights;
    this.groups = groups;
    this.scenes = scenes;
    waveTemplates = templates;
    widgetTarget = target is String ? target : null;
    themeMode = const ['dark', 'light', 'system'].contains(theme) ? theme as String : 'dark';
    timeFormat = j['timeFormat'] == '12h' ? '12h' : '24h';
    final feed = j['feed'];
    if (feed is List && feed.length == 2 && feed[0] is num && feed[1] is num) {
      feedMinutes = (feed[0] as num).toInt().clamp(1, 60);
      feedBright = (feed[1] as num).toInt().clamp(0, 100);
    }
    onboardingDone = j['onboardingDone'] == true;
    aquarium = j['aquarium'] == true;
    return skipped;
  }

  bool _migrated = false;

  /// Earlier versions gave imported lights their MAC in lower case as the
  /// device id, which Android cannot connect to. On Android, ids that are MACs
  /// are put in upper case; ids that are not MACs (iOS UUIDs) are left alone.
  /// If the same light is also stored under the upper-case id (it was added
  /// from a scan), the lower-case copy is dropped.
  List<KnownLight> _fixImportedIds(List<KnownLight> lights) {
    if (defaultTargetPlatform != TargetPlatform.android) return lights;
    final out = <KnownLight>[];
    for (final l in lights) {
      if (!isMac(l.id) || l.id == l.id.toUpperCase()) {
        out.add(l);
        continue;
      }
      _migrated = true;
      final id = l.id.toUpperCase();
      if (lights.any((x) => x.id == id)) continue;
      out.add(l.copyWith(id: id));
    }
    return out;
  }

  void _changed() {
    notifyListeners();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), () {
      flush().catchError((Object e) => debugPrint('Store save failed: $e'));
    });
  }

  /// Save later without telling listeners: for data no screen shows live.
  /// A save already waiting is not put off.
  void _changedQuietly() {
    if (_saveTimer?.isActive ?? false) return;
    _saveTimer = Timer(const Duration(seconds: 5), () {
      flush().catchError((Object e) => debugPrint('Store save failed: $e'));
    });
  }

  Future<void> flush() {
    _saveTimer?.cancel();
    final payload = jsonEncode(toJson());
    // A failed write must not stop the ones after it
    _writeChain = _writeChain.catchError((_) {}).then((_) => backend.save(payload));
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
  /// because this runs on every state notify (up to 20 times a second while
  /// a colour is dragged).
  void noteDevice(String id, {String? name, String? mac, LightConfig? config, int? rgb}) {
    final l = lightById(id);
    if (l == null) return;
    final n = l.copyWith(name: name, mac: mac, config: config, lastRgb: rgb);
    // The connection keeps the same config object until it reads a new one,
    // so most calls end at the identical() check without encoding anything.
    final sameConfig = config == null ||
        identical(l.config, config) ||
        (l.config != null && jsonEncode(l.config!.toJson()) == jsonEncode(config.toJson()));
    if (n.name == l.name && n.mac == l.mac && sameConfig) {
      if (n.lastRgb == l.lastRgb) return;
      // Only the last colour changed. It is shown only while the light is
      // offline, so store it without waking every listener, and save later.
      lights[lights.indexOf(l)] = n;
      _changedQuietly();
      return;
    }
    lights[lights.indexOf(l)] = n;
    _changed();
  }

  /// The same light found under a new id (re-added from a scan, or an
  /// imported entry): drops the old entry and keeps its groups and scenes,
  /// which go by MAC.
  void replaceLightId(String oldId) {
    lights.removeWhere((l) => l.id == oldId);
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

  void setFeed(int minutes, int bright) {
    feedMinutes = minutes.clamp(1, 60);
    feedBright = bright.clamp(0, 100);
    _changed();
  }

  void setAquarium(bool on) {
    if (aquarium == on) return;
    aquarium = on;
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
    // the widget's light or group may be gone with the old data
    final t = widgetTarget;
    if (t != null && !groups.any((g) => g.id == t) && !lights.any((l) => l.mac == t)) widgetTarget = null;
    _changed();
  }
}

String newId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);
