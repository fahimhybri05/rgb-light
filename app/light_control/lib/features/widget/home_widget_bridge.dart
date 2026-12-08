import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:home_widget/home_widget.dart';
import 'package:universal_ble/universal_ble.dart';

import '../../app_scope.dart';
import '../../ble/connection_manager.dart';
import '../../ble/protocol.dart';
import '../../data/store.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';

/// Android widget provider class (android/app/src/main/kotlin/.../LightWidgetProvider.kt).
const _androidWidget = 'com.lightcontrol.light_control.LightWidgetProvider';

/// The widget acts on one light or one group, chosen in More > Home-screen widget.
/// Its buttons send `lightcontrol://power?on=1`, `lightcontrol://power?on=0` and
/// `lightcontrol://preset?n=1..4` to [widgetCallback].
class WidgetBridge {
  final AppStore store;
  final ConnectionManager lights;
  WidgetBridge(this.store, this.lights);

  Timer? _debounce;
  String _last = '';

  void start() {
    if (kIsWeb) return;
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

  /// Write what the widget shows: title, status line, color.
  Future<void> _push() async {
    final t = targetMacs(store);
    final title = targetName(store) ?? 'Choose a light';
    var on = 0, rgb = 0xFFD9A8;
    for (final mac in t) {
      final s = lights.byMac(mac)?.state;
      if (s == null) continue;
      if (s.on) {
        on++;
        rgb = s.shownRgb;
      }
    }
    final status = t.isEmpty
        ? 'Open Light Control to set up'
        : t.length == 1
            ? (on == 1 ? 'On' : 'Off')
            : '$on of ${t.length} on';
    final key = '$title|$status|$rgb';
    if (key == _last) return;
    _last = key;
    try {
      await HomeWidget.saveWidgetData<String>('lc_title', title);
      await HomeWidget.saveWidgetData<String>('lc_status', status);
      await HomeWidget.saveWidgetData<int>('lc_color', 0xFF000000 | rgb);
      await HomeWidget.updateWidget(qualifiedAndroidName: _androidWidget);
    } catch (_) {
      // no widget support on this platform yet (iOS: planned)
    }
  }
}

List<String> targetMacs(AppStore store) {
  final t = store.widgetTarget;
  if (t == null) return const [];
  final g = store.groups.where((g) => g.id == t).firstOrNull;
  if (g != null) return g.members;
  return store.lightByMac(t) != null ? [t] : const [];
}

String? targetName(AppStore store) {
  final t = store.widgetTarget;
  if (t == null) return null;
  return store.groups.where((g) => g.id == t).firstOrNull?.name ?? store.lightByMac(t)?.name;
}

/// Choose what the widget controls.
Future<void> pickWidgetTarget(BuildContext context) async {
  final store = AppScope.of(context).store;
  final picked = await showModalBottomSheet<String>(
    context: context,
    builder: (c) {
      final p = Lc.of(c);
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(Lc.s5, 0, Lc.s5, Lc.s5),
        children: [
          Text('Widget controls', style: LcText.title.copyWith(color: p.textPrimary)),
          const SizedBox(height: Lc.s2),
          Text('Add the Light Control widget from your home screen\'s widget list.', style: LcText.small.copyWith(color: p.textSecondary)),
        const SizedBox(height: Lc.s3),
        for (final g in store.groups)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.workspaces_outline),
            title: Text(g.name),
            subtitle: Text('Group of ${g.members.length}'),
            onTap: () => Navigator.pop(c, g.id),
          ),
        for (final l in store.lights.where((l) => l.mac.isNotEmpty))
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(radius: 10, backgroundColor: l.lastColor),
            title: Text(l.name),
            onTap: () => Navigator.pop(c, l.mac),
          ),
      ],
    );
    },
  );
  if (picked != null) store.setWidgetTarget(picked);
}

/// Runs in a background isolate when a widget button is tapped: connect to each
/// target light, write one command, disconnect. The phone must already be
/// paired with the lights (bonded), which the app did when they were added.
@pragma('vm:entry-point')
Future<void> widgetCallback(Uri? uri) async {
  if (uri == null) return;
  DartPluginRegistrant.ensureInitialized();
  final store = AppStore(FileBackend());
  await store.load();
  final Map<String, dynamic> op;
  switch (uri.host) {
    case 'power':
      op = Protocol.setPower(uri.queryParameters['on'] == '1');
    case 'preset':
      op = Protocol.usePreset(int.tryParse(uri.queryParameters['n'] ?? '') ?? 1);
    default:
      return;
  }
  final ids = targetMacs(store).map((m) => store.lightByMac(m)?.id).whereType<String>().toList();
  var succeeded = 0;
  await Future.wait(ids.map((id) async {
    try {
      await UniversalBle.connect(id, timeout: const Duration(seconds: 8));
      await UniversalBle.discoverServices(id);
      await UniversalBle.write(id, LcUuids.service, LcUuids.command, Protocol.encode(op));
      succeeded++;
    } catch (_) {
      // out of reach: the widget shows the old state until the app runs again
    } finally {
      try {
        await UniversalBle.disconnect(id);
      } catch (_) {}
    }
  }));
  final status = succeeded == 0
      ? 'Light out of reach'
      : uri.host == 'power'
          ? (op['on'] == 1 ? 'Turned on' : 'Turned off')
          : 'Preset ${op['n']}';
  await HomeWidget.saveWidgetData<String>('lc_status', status);
  await HomeWidget.updateWidget(qualifiedAndroidName: _androidWidget);
}
