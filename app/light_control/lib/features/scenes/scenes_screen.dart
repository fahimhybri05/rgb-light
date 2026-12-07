import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../ble/protocol.dart';
import '../../data/store.dart';
import '../../models/home_models.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/arch_window.dart';
import '../../widgets/common.dart';

/// Saved looks for several lights. A scene stores, for each light, power,
/// color, channels and brightness, and applies them all at once.
class ScenesScreen extends StatelessWidget {
  const ScenesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    return ListenableBuilder(
      listenable: scope.store,
      builder: (context, _) {
        final scenes = scope.store.scenes;
        return ListView(
          padding: const EdgeInsets.fromLTRB(Lc.s4, Lc.s5, Lc.s4, Lc.s6),
          children: [
            Padding(
              padding: const EdgeInsets.only(left: Lc.s2, bottom: Lc.s4),
              child: Row(children: [
                const Expanded(child: Text('Scenes', style: LcText.title)),
                FilledButton.icon(
                  onPressed: scope.store.lights.isEmpty ? null : () => _capture(context),
                  icon: const Icon(Icons.add, size: 20),
                  label: const Text('Save current look'),
                ),
              ]),
            ),
            if (scenes.isEmpty)
              const EmptyState(
                title: 'No scenes yet',
                body: 'Set your lights the way you like them, then save the look as a scene. '
                    'One tap brings it back.',
              ),
            for (final s in scenes) ...[_SceneCard(scene: s), const SizedBox(height: Lc.s3)],
          ],
        );
      },
    );
  }

  /// Snapshot the connected lights into a new scene.
  static Future<void> _capture(BuildContext context, {Scene? update}) async {
    final scope = AppScope.of(context);
    final online = scope.store.lights.where((l) => scope.lights.maybe(l.id)?.state != null && scope.lights.of(l.id).isOnline).toList();
    if (online.isEmpty) {
      toast(context, 'No light is connected. Connect the lights you want in the scene first.');
      return;
    }
    final picked = {
      for (final l in online)
        if (update == null || update.entries.any((e) => e.mac == l.mac)) l.mac,
    };
    final name = TextEditingController(text: update?.name ?? '');
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Padding(
          padding: EdgeInsets.fromLTRB(Lc.s5, 0, Lc.s5, MediaQuery.of(c).viewInsets.bottom + Lc.s5),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(update == null ? 'Save current look' : 'Update "${update.name}"', style: LcText.title),
            const SizedBox(height: Lc.s4),
            TextField(
              controller: name,
              autofocus: update == null,
              maxLength: 24,
              style: LcText.body,
              decoration: const InputDecoration(labelText: 'Scene name, like Evening'),
            ),
            Text('Lights in this scene', style: LcText.small),
            for (final l in online)
              CheckboxListTile(
                value: picked.contains(l.mac),
                onChanged: (v) => set(() => v! ? picked.add(l.mac) : picked.remove(l.mac)),
                title: Text(l.name, style: LcText.body),
                secondary: CircleAvatar(radius: 10, backgroundColor: scope.lights.of(l.id).state!.shownColor),
                contentPadding: EdgeInsets.zero,
                activeColor: Lc.moon,
                checkColor: Lc.dusk,
              ),
            const SizedBox(height: Lc.s3),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(update == null ? 'Save scene' : 'Update scene')),
          ]),
        ),
      ),
    );
    if (ok != true || picked.isEmpty) return;
    final entries = [
      for (final l in online)
        if (picked.contains(l.mac))
          () {
            final s = scope.lights.of(l.id).state!;
            return SceneEntry(mac: l.mac, on: s.on, r: s.r, g: s.g, b: s.b, bright: s.bright, channels: s.channels);
          }(),
    ];
    final n = name.text.trim().isEmpty ? 'Scene ${scope.store.scenes.length + 1}' : name.text.trim();
    scope.store.saveScene(Scene(id: update?.id ?? newId(), name: n, entries: entries));
  }
}

class _SceneCard extends StatelessWidget {
  final Scene scene;
  const _SceneCard({required this.scene});

  Future<void> _apply(BuildContext context) async {
    final scope = AppScope.of(context);
    final byMac = {for (final e in scene.entries) e.mac: e};
    final reached = await scope.lights.sendTo(byMac.keys, (mac) {
      final e = byMac[mac]!;
      return Protocol.setLook(r: e.r, g: e.g, b: e.b, channels: e.channels, bright: e.bright, on: e.on);
    });
    if (!context.mounted) return;
    final missed = scene.entries.length - reached.length;
    toast(context, missed == 0 ? '${scene.name} applied' : '${scene.name} applied. $missed light${missed == 1 ? ' was' : 's were'} out of reach.');
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    return Material(
      color: Lc.twilight,
      borderRadius: BorderRadius.circular(Lc.rPanel),
      child: InkWell(
        borderRadius: BorderRadius.circular(Lc.rPanel),
        onTap: () => _apply(context),
        child: Padding(
          padding: const EdgeInsets.all(Lc.s4),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(scene.name, style: LcText.heading),
                const SizedBox(height: Lc.s3),
                SizedBox(
                  height: 44,
                  child: Row(children: [
                    for (final e in scene.entries.take(7))
                      Padding(
                        padding: const EdgeInsets.only(right: Lc.s2),
                        child: Tooltip(
                          message: store.lightByMac(e.mac)?.name ?? 'Light',
                          child: SizedBox(width: 28, child: ArchWindow(color: e.shownColor, on: e.on, brightness: e.bright, glow: 0.25)),
                        ),
                      ),
                    if (scene.entries.length > 7) Text('+${scene.entries.length - 7}', style: LcText.small),
                  ]),
                ),
              ]),
            ),
            PopupMenuButton<String>(
              tooltip: 'Scene options',
              icon: const Icon(Icons.more_vert, color: Lc.ash),
              color: Lc.haze,
              onSelected: (v) async {
                if (v == 'update') ScenesScreen._capture(context, update: scene);
                if (v == 'delete' &&
                    await confirm(context, title: 'Delete "${scene.name}"?', body: 'The lights stay as they are.', action: 'Delete scene', destructive: true)) {
                  store.removeScene(scene.id);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'update', child: Text('Update from current look')),
                PopupMenuItem(value: 'delete', child: Text('Delete scene')),
              ],
            ),
          ]),
        ),
      ),
    );
  }
}
