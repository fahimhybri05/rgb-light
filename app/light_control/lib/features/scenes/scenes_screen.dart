import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../ble/protocol.dart';
import '../../data/store.dart';
import '../../models/home_models.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/lc_logo.dart';
import '../../widgets/light_orb.dart';

/// Saved looks for several lights. A scene stores, for each light, power,
/// color, channels and brightness, and applies them all at once.
class ScenesScreen extends StatelessWidget {
  const ScenesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final scope = AppScope.of(context);
    return ListenableBuilder(
      listenable: scope.store,
      builder: (context, _) {
        final scenes = scope.store.scenes;
        return ListView(
          padding: const EdgeInsets.fromLTRB(Lc.s4, Lc.s5, Lc.s4, 108),
          children: [
            Padding(
              padding: const EdgeInsets.only(left: Lc.s1, bottom: Lc.s4),
              child: Row(children: [
                Expanded(child: Text('Scenes', style: LcText.title.copyWith(color: p.textPrimary))),
                FilledButton.icon(
                  onPressed: scope.store.lights.isEmpty ? null : () => _capture(context),
                  icon: const Icon(Icons.add_rounded, size: 20),
                  label: const Text('New scene'),
                ),
              ]),
            ),
            if (scenes.isEmpty)
              const EmptyState(
                icon: Icons.auto_awesome_rounded,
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
    // Lights in the scene that are out of reach keep their saved look.
    final onlineMacs = {for (final l in online) l.mac};
    final kept = [
      if (update != null)
        for (final e in update.entries)
          if (!onlineMacs.contains(e.mac)) e,
    ];
    final keptNames = [
      for (final e in kept) scope.store.lights.where((l) => l.mac == e.mac).firstOrNull?.name ?? e.mac,
    ];
    // The typed name, or null when the sheet was closed without saving.
    final typed = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => WithTextController(
        initial: update?.name ?? '',
        builder: (_, name) => StatefulBuilder(
          builder: (c, set) {
            final p = Lc.of(c);
            return SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.85),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(Lc.s5, 0, Lc.s5, MediaQuery.of(c).viewInsets.bottom + Lc.s4),
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text(update == null ? 'Save current look' : 'Update "${update.name}"', style: LcText.title.copyWith(color: p.textPrimary)),
                    const SizedBox(height: Lc.s4),
                    TextField(
                      controller: name,
                      autofocus: update == null,
                      maxLength: 24,
                      style: LcText.body.copyWith(color: p.textPrimary),
                      decoration: const InputDecoration(labelText: 'Scene name, like Evening'),
                    ),
                    Text('Lights in this scene', style: LcText.small.copyWith(color: p.textSecondary)),
                    const SizedBox(height: Lc.s1),
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final l in online)
                              () {
                                final st = scope.lights.of(l.id).state!;
                                return CheckboxListTile(
                                  value: picked.contains(l.mac),
                                  onChanged: (v) => set(() => v! ? picked.add(l.mac) : picked.remove(l.mac)),
                                  title: Text(l.name, style: LcText.body.copyWith(color: p.textPrimary)),
                                  subtitle: Text(st.on ? '${st.brightNow}%' : 'Off', style: LcText.small.copyWith(color: p.textSecondary)),
                                  secondary: LightOrb(color: st.shownColor, on: st.on, brightness: st.brightNow, glow: 0.45, size: 28),
                                  contentPadding: EdgeInsets.zero,
                                  activeColor: p.brand,
                                  checkColor: Colors.white,
                                );
                              }(),
                          ],
                        ),
                      ),
                    ),
                    if (keptNames.isNotEmpty) ...[
                      const SizedBox(height: Lc.s2),
                      Text(
                        'Not connected, kept as saved: ${keptNames.join(', ')}',
                        style: LcText.small.copyWith(color: p.textSecondary),
                      ),
                    ],
                    const SizedBox(height: Lc.s3),
                    FilledButton(onPressed: () => Navigator.pop(c, name.text.trim()), child: Text(update == null ? 'Save scene' : 'Update scene')),
                  ]),
                ),
              ),
            );
          },
        ),
      ),
    );
    if (typed == null || (picked.isEmpty && kept.isEmpty)) return;
    final entries = [
      ...kept,
      for (final l in online)
        if (picked.contains(l.mac))
          () {
            final s = scope.lights.of(l.id).state!;
            return SceneEntry(mac: l.mac, on: s.on, r: s.r, g: s.g, b: s.b, bright: s.bright, channels: s.channels);
          }(),
    ];
    final n = typed.isEmpty ? 'Scene ${scope.store.scenes.length + 1}' : typed;
    scope.store.saveScene(Scene(id: update?.id ?? newId(), name: n, entries: entries));
  }
}

class _SceneCard extends StatefulWidget {
  final Scene scene;
  const _SceneCard({required this.scene});

  @override
  State<_SceneCard> createState() => _SceneCardState();
}

class _SceneCardState extends State<_SceneCard> {
  bool _applying = false;

  Future<void> _apply(BuildContext context) async {
    if (_applying) return;
    setState(() => _applying = true);
    final scope = AppScope.of(context);
    final byMac = {for (final e in widget.scene.entries) e.mac: e};
    final reached = await scope.lights.sendTo(byMac.keys, (mac) {
      final e = byMac[mac]!;
      return Protocol.setLook(r: e.r, g: e.g, b: e.b, channels: e.channels, bright: e.bright, on: e.on);
    });
    if (!context.mounted) return;
    setState(() => _applying = false);
    final missed = widget.scene.entries.length - reached.length;
    toast(
      context,
      missed == 0 ? '${widget.scene.name} applied' : '${widget.scene.name} applied · $missed light${missed == 1 ? ' was' : 's were'} out of reach',
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final store = AppScope.of(context).store;
    final litColors = [
      for (final e in widget.scene.entries)
        if (e.on) e.shownColor,
    ];
    final meshColor = litColors.isNotEmpty ? litColors.first : p.brand;

    return GlassCard(
      padding: EdgeInsets.zero,
      tint: meshColor.withValues(alpha: p.isDark ? 0.12 : 0.14),
      border: Border.all(color: litColors.isNotEmpty ? meshColor.withValues(alpha: 0.28) : p.border),
      onTap: () => _apply(context),
      child: AnimatedContainer(
        duration: Lc.settle,
        padding: const EdgeInsets.all(Lc.s4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Lc.rPanel),
          gradient: litColors.length >= 2
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    litColors[0].withValues(alpha: p.isDark ? 0.18 : 0.14),
                    litColors[1].withValues(alpha: p.isDark ? 0.14 : 0.10),
                  ],
                )
              : null,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(widget.scene.name, style: LcText.heading.copyWith(color: p.textPrimary)),
                      ),
                      if (_applying) ...[
                        const LcLoader(size: 18),
                        const SizedBox(width: 6),
                        Text('Applying…', style: LcText.small.copyWith(color: p.brand)),
                      ],
                    ],
                  ),
                  const SizedBox(height: Lc.s1),
                  Text(
                    '${widget.scene.entries.length} light${widget.scene.entries.length == 1 ? '' : 's'}',
                    style: LcText.small.copyWith(color: p.textSecondary),
                  ),
                  const SizedBox(height: Lc.s3),
                  SizedBox(
                    height: 36,
                    child: Row(
                      children: [
                        for (final e in widget.scene.entries.take(7))
                          Padding(
                            padding: const EdgeInsets.only(right: Lc.s2),
                            child: Tooltip(
                              message: store.lightByMac(e.mac)?.name ?? 'Light',
                              child: LightOrb(color: e.shownColor, on: e.on, brightness: e.bright, glow: 0.45, size: 30),
                            ),
                          ),
                        if (widget.scene.entries.length > 7)
                          Text('+${widget.scene.entries.length - 7}', style: LcText.small.copyWith(color: p.textSecondary)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'Scene options',
              icon: Icon(Icons.more_vert_rounded, color: p.textSecondary),
              color: p.surfaceSolid,
              onSelected: (v) async {
                if (v == 'update') ScenesScreen._capture(context, update: widget.scene);
                if (v == 'delete' &&
                    await confirm(context, title: 'Delete "${widget.scene.name}"?', body: 'The lights stay as they are.', action: 'Delete scene', destructive: true)) {
                  store.removeScene(widget.scene.id);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'update', child: Text('Update from current look')),
                PopupMenuItem(value: 'delete', child: Text('Delete scene')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
