import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:universal_ble/universal_ble.dart';

import '../../ble/connection_manager.dart';
import '../../ble/protocol.dart';
import '../../data/store.dart';
import '../../models/light_state.dart';

/// Android widget providers (android/app/src/main/kotlin/.../LightWidgetProvider.kt):
/// the 4x2 one with buttons and the 1x1 power button. Android draws them from
/// the values written here; each widget keeps its own light or group, picked
/// when it is added (WidgetConfigActivity).
const _androidWidgets = [
  'com.lightcontrol.light_control.LightWidgetProvider',
  'com.lightcontrol.light_control.PowerWidgetProvider',
];

Future<void> _redraw() async {
  for (final w in _androidWidgets) {
    await HomeWidget.updateWidget(qualifiedAndroidName: w);
  }
}

/// While the app runs: keep the widgets' list of lights and groups, each
/// light's state and the aquarium mode up to date. The values and their
/// format are listed in LightWidgetProvider.kt (WidgetData).
class WidgetBridge {
  final AppStore store;
  final ConnectionManager lights;
  WidgetBridge(this.store, this.lights);

  Timer? _debounce;
  String _last = '';

  void start() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    store.addListener(_changed);
    lights.addListener(_changed);
    _changed();
  }

  void stop() {
    store.removeListener(_changed);
    lights.removeListener(_changed);
    _debounce?.cancel();
  }

  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), _push);
  }

  Future<void> _push() async {
    final data = <String, String>{
      'lc_targets': jsonEncode(widgetTargets(store)),
      'lc_default': store.widgetTarget ?? '',
      'lc_aquarium': store.aquarium ? '1' : '0',
    };
    for (final l in store.lights.where((l) => l.mac.isNotEmpty)) {
      final c = lights.byMac(l.mac);
      final s = c?.state;
      // a light the app cannot reach keeps what the widget knew of it
      if (s == null || c == null || !c.isOnline) continue;
      data['lc_light_${l.mac.toLowerCase()}'] = jsonEncode(widgetLight(s));
    }
    final key = jsonEncode(data);
    if (key == _last) return;
    try {
      for (final e in data.entries) {
        await HomeWidget.saveWidgetData<String>(e.key, e.value);
      }
      await _redraw();
      // only now: a push that failed is tried again on the next change
      _last = key;
    } catch (_) {
      // no widget support on this platform (iOS: planned)
    }
  }
}

/// Every light and group a widget can control: {"id","name","macs","group"}.
List<Map<String, dynamic>> widgetTargets(AppStore store) => [
      for (final l in store.lights.where((l) => l.mac.isNotEmpty))
        {'id': l.mac, 'name': l.name, 'macs': [l.mac], 'group': false},
      for (final g in store.groups)
        {'id': g.id, 'name': g.name, 'macs': [for (final m in g.members) if (store.lightByMac(m) != null) m], 'group': true},
    ];

/// What a widget shows of one light.
Map<String, dynamic> widgetLight(LightState s, {bool reach = true}) => {
      'on': s.on ? 1 : 0,
      'rgb': s.shownRgb,
      'br': s.brightNow,
      'reach': reach ? 1 : 0,
      't': DateTime.now().millisecondsSinceEpoch,
    };

/// The lights of a widget's target: a light's MAC or a group's id. An id that
/// is no longer known (the light or group was deleted) gives no lights, never
/// the default target. No id at all gives the old shared target; the widget
/// buttons do not rely on that, as they always send an id (see widgetCallback).
List<String> targetMacs(AppStore store, [String? target]) {
  final t = (target == null || target.isEmpty) ? store.widgetTarget : target;
  if (t == null) return const [];
  final g = store.groups.where((g) => g.id == t).firstOrNull;
  if (g != null) return g.members;
  return store.lightByMac(t) != null ? [t] : const [];
}

/// Runs in a background isolate when a widget button is tapped. Its URI is
/// `lightcontrol://<action>?...&t=<target>`; actions: power?on=0|1, toggle,
/// bright?d=±10, preset?n=1..4, wave (resume), feed. Connects to each light
/// of the target, reads its state, writes one command, reads the state back
/// for the widget, and disconnects. The phone must already be paired with the
/// lights (bonded), which the app did when they were added.
///
/// `t` is always the id of the widget's own light or group: Android resolves
/// the old shared target itself (WidgetData.targetFor in LightWidgetProvider.kt),
/// and a widget with no target, or whose target was deleted, has buttons that
/// open the picker instead of calling this. So an empty `t` (only possible from
/// a button drawn by an older version) does nothing, and an unknown `t` does
/// nothing either: neither falls back to the default light.
@pragma('vm:entry-point')
Future<void> widgetCallback(Uri? uri) async {
  if (uri == null) return;
  final t = uri.queryParameters['t'] ?? '';
  if (t.isEmpty) return;
  DartPluginRegistrant.ensureInitialized();
  final store = AppStore(FileBackend());
  await store.load();
  final q = uri.queryParameters;
  final macs = targetMacs(store, t).where((m) => store.lightByMac(m) != null).toList();
  if (macs.isEmpty) return;

  Future<LightState?> readState(String id) async {
    final v = Protocol.parseStateOrError(await UniversalBle.read(id, LcUuids.service, LcUuids.state));
    return v is LightState ? v : null;
  }

  // 1: connect to all and read their state (toggle needs all of them)
  final before = <String, LightState?>{};
  final reached = <String>[];
  await Future.wait(macs.map((mac) async {
    final id = store.lightByMac(mac)!.id;
    try {
      await UniversalBle.connect(id, timeout: const Duration(seconds: 8));
      await UniversalBle.discoverServices(id);
      before[mac] = await readState(id);
      reached.add(mac);
    } catch (_) {
      try {
        await UniversalBle.disconnect(id);
      } catch (_) {}
    }
  }));

  // a group toggles together: all off when any is on, else all on
  final anyOn = before.values.any((s) => s?.on == true);
  Map<String, dynamic>? opFor(LightState? s) {
    switch (uri.host) {
      case 'power':
        return Protocol.setPower(q['on'] == '1');
      case 'toggle':
        return Protocol.setPower(!anyOn);
      case 'bright':
        final d = int.tryParse(q['d'] ?? '') ?? 0;
        final now = (s?.on ?? false) ? s!.brightNow : 0;
        if (d < 0 && now == 0) return null; // already off: dimmer does nothing
        return Protocol.setBrightness((now + d).clamp(1, 100));
      case 'preset':
        return Protocol.usePreset((int.tryParse(q['n'] ?? '') ?? 1).clamp(1, 4));
      case 'wave':
        return Protocol.waveResume();
      case 'feed':
        return Protocol.feed(store.feedMinutes, store.feedBright);
    }
    return null;
  }

  // 2: write, read back, disconnect
  await Future.wait(macs.map((mac) async {
    final id = store.lightByMac(mac)!.id;
    final key = 'lc_light_${mac.toLowerCase()}';
    if (!reached.contains(mac)) {
      await _markOutOfReach(key);
      return;
    }
    try {
      final op = opFor(before[mac]);
      LightState? after = before[mac];
      if (op != null) {
        await UniversalBle.write(id, LcUuids.service, LcUuids.command, Protocol.encode(op));
        await Future.delayed(const Duration(milliseconds: 250)); // the light updates its state value
        after = await readState(id) ?? after;
      }
      if (after != null) await HomeWidget.saveWidgetData<String>(key, jsonEncode(widgetLight(after)));
    } catch (_) {
      await _markOutOfReach(key);
    } finally {
      try {
        await UniversalBle.disconnect(id);
      } catch (_) {}
    }
  }));
  await _redraw();
}

Future<void> _markOutOfReach(String key) async {
  Map<String, dynamic> old = {};
  try {
    final s = await HomeWidget.getWidgetData<String>(key);
    if (s != null) old = Map<String, dynamic>.from(jsonDecode(s) as Map);
  } catch (_) {}
  await HomeWidget.saveWidgetData<String>(key, jsonEncode({...old, 'reach': 0, 't': DateTime.now().millisecondsSinceEpoch}));
}
