import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app_scope.dart';
import '../../ble/light_connection.dart';
import '../../ble/protocol.dart';
import '../../core/wave_curve.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../ota/ota_flag.dart';
import '../ota/ota_screen.dart';

/// Everything about the device: name, find it, PIN, firmware, copy settings,
/// reset, forget.
class DeviceTab extends StatelessWidget {
  final LightConnection conn;
  final String lightId;
  const DeviceTab({super.key, required this.conn, required this.lightId});

  String _uptime(int s) {
    if (s < 3600) return '${s ~/ 60} min';
    if (s < 86400) return '${s ~/ 3600} h ${(s % 3600) ~/ 60} min';
    return '${s ~/ 86400} days';
  }

  Future<void> _rename(BuildContext context) async {
    final scope = AppScope.of(context);
    final light = scope.store.lightById(lightId)!;
    final raw = await askText(context, title: 'Rename light', label: 'Name', initial: light.name, action: 'Rename', maxLength: 20);
    if (raw == null) return;
    final n = Protocol.fitName(raw);
    if (n.isEmpty || n == light.name) return;
    try {
      await conn.send(Protocol.name(n));
      await conn.reloadConfig();
      scope.store.upsertLight(light.copyWith(name: n, config: conn.config));
    } catch (_) {
      if (context.mounted) toast(context, 'The light did not answer. The name is unchanged.');
    }
  }

  Future<void> _pin(BuildContext context) async {
    final pin = await askText(context, title: 'Change PIN', label: 'New 6-digit PIN', action: 'Change PIN', maxLength: 6);
    if (pin == null) return;
    if (!RegExp(r'^\d{6}$').hasMatch(pin)) {
      if (context.mounted) toast(context, 'Use exactly 6 digits.');
      return;
    }
    if (!context.mounted) return;
    if (!await confirm(context,
        title: 'Change PIN to $pin?',
        body: 'Other phones paired with this light are unpaired. They must pair again with the new PIN. Keep it somewhere safe.',
        action: 'Change PIN')) {
      return;
    }
    try {
      await conn.send(Protocol.pin(pin));
      if (context.mounted) toast(context, 'PIN changed');
    } catch (_) {
      if (context.mounted) toast(context, 'The light did not answer. The PIN is unchanged.');
    }
  }

  Future<void> _copyTo(BuildContext context) async {
    final scope = AppScope.of(context);
    final cfg = conn.config;
    if (cfg == null) return;
    final others = scope.store.lights.where((l) => l.id != lightId && scope.lights.maybe(l.id)?.isOnline == true).toList();
    if (others.isEmpty) {
      toast(context, 'No other light is connected right now.');
      return;
    }
    final picked = <String>{};
    final go = await showModalBottomSheet<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Padding(
          padding: const EdgeInsets.fromLTRB(Lc.s5, 0, Lc.s5, Lc.s5),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Copy settings to', style: LcText.title),
            const SizedBox(height: Lc.s2),
            Text('Presets, schedule and light wave. Names stay as they are.', style: LcText.small),
            for (final l in others)
              CheckboxListTile(
                value: picked.contains(l.id),
                onChanged: (v) => set(() => v! ? picked.add(l.id) : picked.remove(l.id)),
                title: Text(l.name, style: LcText.body),
                contentPadding: EdgeInsets.zero,
                activeColor: Lc.of(c).brand,
                checkColor: Colors.white,
              ),
            const SizedBox(height: Lc.s3),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Copy settings')),
          ]),
        ),
      ),
    );
    if (go != true || picked.isEmpty) return;
    var ok = 0;
    for (final id in picked) {
      try {
        final c = scope.lights.of(id);
        await c.applyConfig(cfg);
        ok++;
      } catch (_) {}
    }
    if (context.mounted) toast(context, 'Copied to $ok of ${picked.length} lights');
  }

  Future<void> _factory(BuildContext context) async {
    if (!await confirm(context,
        title: 'Restore factory settings?',
        body: 'Color, presets, schedule, light wave and name go back to their defaults. The PIN stays.',
        action: 'Restore defaults',
        destructive: true)) {
      return;
    }
    try {
      await conn.send(Protocol.factory());
      await conn.reloadConfig();
    } catch (_) {
      if (context.mounted) toast(context, 'The light did not answer.');
    }
  }

  Future<void> _forget(BuildContext context) async {
    final scope = AppScope.of(context);
    final light = scope.store.lightById(lightId)!;
    if (!await confirm(context,
        title: 'Forget ${light.name}?',
        body: 'It leaves this app, its groups and scenes. The light keeps its own settings. '
            'To add it again, also remove it from your phone\'s Bluetooth list.',
        action: 'Forget light',
        destructive: true)) {
      return;
    }
    await conn.disconnect();
    scope.store.removeLight(lightId);
    if (context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final i = conn.info;
    final light = AppScope.of(context).store.lightById(lightId);
    Widget row(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            Expanded(child: Text(k, style: LcText.body.copyWith(color: p.textSecondary))),
            Flexible(child: Text(v, style: LcText.body.copyWith(color: p.textPrimary), textAlign: TextAlign.right)),
          ]),
        );
    return RefreshIndicator(
      onRefresh: () => conn.readInfo(),
      child: ListView(
        padding: const EdgeInsets.all(Lc.s4),
        children: [
          Panel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Name'),
                subtitle: Text(light?.name ?? ''),
                onTap: () => _rename(context),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.flare),
                title: const Text('Find this light'),
                subtitle: const Text('It blinks white for 3 seconds'),
                onTap: () {
                  HapticFeedback.lightImpact();
                  conn.send(Protocol.identify()).catchError((_) {});
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.copy_all_outlined),
                title: const Text('Copy settings to other lights'),
                onTap: () => _copyTo(context),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.pin_outlined),
                title: const Text('Change PIN'),
                onTap: () => _pin(context),
              ),
              if (kOtaEnabled)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.system_update_alt),
                  title: const Text('Update firmware'),
                  subtitle: Text(i == null ? '' : 'Version ${i.fw}'),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => OtaScreen(lightId: lightId))),
                ),
            ]),
          ),
          const SizedBox(height: Lc.s4),
          if (i != null)
            Panel(
              title: 'About this light',
              child: Column(children: [
                row('Firmware', '${i.fw} (protocol ${i.proto})'),
                row('Running for', _uptime(i.uptime)),
                row('Last restart', i.reset),
                row('Clock', i.clockSet ? hhmm(i.clock) : 'Not set'),
                row('Phones connected', '${i.conns}'),
                row('Address', i.mac),
                row('Free memory', '${(i.heap / 1024).round()} KB'),
              ]),
            ),
          const SizedBox(height: Lc.s4),
          OutlinedButton(onPressed: () => _factory(context), child: const Text('Restore factory settings')),
          const SizedBox(height: Lc.s3),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: p.danger),
            onPressed: () => _forget(context),
            child: const Text('Forget this light'),
          ),
        ],
      ),
    );
  }
}
