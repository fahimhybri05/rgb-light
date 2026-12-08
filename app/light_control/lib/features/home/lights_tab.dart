import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:universal_ble/universal_ble.dart';

import '../../app_scope.dart';
import '../../ble/light_connection.dart';
import '../../ble/protocol.dart';
import '../../data/store.dart';
import '../../models/home_models.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/lc_logo.dart';
import '../../widgets/lc_slider.dart';
import '../../widgets/light_orb.dart';
import '../groups/group_editor.dart';
import '../groups/group_panel.dart';
import '../light/light_screen.dart';
import '../scan/scan_screen.dart';

/// The room: every light as a luminous orb card, filtered by room/group.
class LightsTab extends StatefulWidget {
  const LightsTab({super.key});

  @override
  State<LightsTab> createState() => _LightsTabState();
}

class _LightsTabState extends State<LightsTab> {
  String? _group; // null = all lights

  void _openScan() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ScanScreen()));

  String _greeting() {
    final h = DateTime.now().hour;
    if (h < 12) return 'Good morning';
    if (h < 17) return 'Good afternoon';
    return 'Good evening';
  }

  Future<void> _toggleAll(bool on) async {
    final scope = AppScope.of(context);
    final macs = scope.store.lights.map((l) => l.mac).where((m) => m.isNotEmpty);
    await scope.lights.sendTo(macs, (_) => Protocol.setPower(on));
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final scope = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([scope.store, scope.lights]),
      builder: (context, _) {
        final store = scope.store;
        final group = store.groups.where((g) => g.id == _group).firstOrNull;
        final lights = group == null ? store.lights : scope.lights.membersOf(group);
        // Count only lights in reach: a lost link keeps its last state.
        final lit = store.lights.where((l) {
          final c = scope.lights.maybe(l.id);
          return c != null && c.isOnline && c.state?.on == true;
        }).length;
        final anyOnline = store.lights.any((l) => scope.lights.maybe(l.id)?.isOnline == true);
        final anyBusy = store.lights.any((l) {
          final st = scope.lights.maybe(l.id)?.status;
          return st == LinkStatus.connecting || st == LinkStatus.pairing;
        });

        final screenW = MediaQuery.sizeOf(context).width;
        final compact = screenW < 360;

        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(compact ? Lc.s3 : Lc.s4, Lc.s5, compact ? Lc.s3 : Lc.s4, Lc.s2),
              sliver: SliverToBoxAdapter(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    anyBusy
                        ? LcLoader(size: compact ? 34 : 40)
                        : LcLogo(size: compact ? 34 : 40, showTile: true),
                    SizedBox(width: compact ? Lc.s2 : Lc.s3),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _greeting(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: LcText.title.copyWith(color: p.textPrimary, fontSize: compact ? 21 : 24),
                          ),
                          const SizedBox(height: Lc.s1),
                          Text(
                            store.lights.isEmpty ? 'No lights added yet' : '$lit of ${store.lights.length} lights on',
                            style: LcText.small.copyWith(color: p.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    if (anyOnline) ...[
                      TactilePress(
                        onTap: () => _toggleAll(lit == 0),
                        child: Container(
                          height: 44,
                          padding: const EdgeInsets.symmetric(horizontal: Lc.s3),
                          decoration: BoxDecoration(
                            color: lit > 0 ? p.surfaceHigh : p.surface,
                            borderRadius: BorderRadius.circular(Lc.rPill),
                            border: Border.all(color: p.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.power_settings_new_rounded, size: 18, color: lit > 0 ? p.brand : p.textSecondary),
                              const SizedBox(width: Lc.s1),
                              Text(lit > 0 ? 'All off' : 'All on', style: LcText.small.copyWith(color: p.textPrimary)),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: Lc.s2),
                    ],
                    TactilePress(
                      onTap: _openScan,
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: p.brand,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.add_rounded, color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (store.lights.isNotEmpty) SliverToBoxAdapter(child: _groupChips(store, group?.id)),
            if (store.scenes.isNotEmpty && group == null)
              SliverToBoxAdapter(child: _QuickScenes(scenes: store.scenes)),
            const SliverToBoxAdapter(child: _BluetoothNotice()),
            SliverToBoxAdapter(
              child: AnimatedSize(
                duration: Lc.settle,
                curve: Lc.curve,
                child: group == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(Lc.s4, Lc.s2, Lc.s4, Lc.s2),
                        child: GroupPanel(key: ValueKey(group.id), group: group),
                      ),
              ),
            ),
            if (store.lights.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  showLogo: true,
                  title: 'Add your first light',
                  body: 'Power the light, keep it close to your phone, then search for it. '
                      'The PIN is 123456 until you change it.',
                  action: 'Search for lights',
                  onAction: _openScan,
                ),
              )
            else if (lights.isEmpty)
              SliverToBoxAdapter(
                child: EmptyState(
                  icon: Icons.workspaces_outline,
                  title: 'This group is empty',
                  body: 'Edit the group to choose its lights.',
                  action: group == null ? null : 'Edit group',
                  onAction: group == null ? null : () => showGroupEditor(context, group: group),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(compact ? Lc.s3 : Lc.s4, Lc.s3, compact ? Lc.s3 : Lc.s4, 112),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 220,
                    mainAxisSpacing: compact ? Lc.s2 : Lc.s3,
                    crossAxisSpacing: compact ? Lc.s2 : Lc.s3,
                    childAspectRatio: compact ? 0.75 : 0.78,
                  ),
                  itemCount: lights.length,
                  itemBuilder: (context, i) => LightTile(light: lights[i]),
                ),
              ),
          ],
        );
      },
    );
  }

  /// [selected] is the group that still exists; a deleted or replaced group
  /// falls back to "All lights".
  Widget _groupChips(AppStore store, String? selected) {
    final p = Lc.of(context);
    final groups = store.groups;
    Widget chip(String label, bool selected, VoidCallback onTap, {VoidCallback? onLong}) => Padding(
          padding: const EdgeInsets.only(right: Lc.s2),
          child: GestureDetector(
            onLongPress: onLong,
            child: ChoiceChip(
              label: Text(label),
              selected: selected,
              onSelected: (_) => onTap(),
              showCheckmark: false,
              labelStyle: LcText.body.copyWith(
                fontSize: 14,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                color: selected ? Colors.white : p.textPrimary,
              ),
              selectedColor: p.brand,
              backgroundColor: p.surface,
              side: BorderSide(color: selected ? p.brand : p.border),
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: Lc.s3, vertical: Lc.s2),
            ),
          ),
        );
    return SizedBox(
      height: 54,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: Lc.s4, vertical: Lc.s1),
        children: [
          chip('All lights', selected == null, () => setState(() => _group = null)),
          for (final g in groups)
            chip(g.name, selected == g.id, () => setState(() => _group = g.id),
                onLong: () => showGroupEditor(context, group: g)),
          ActionChip(
            label: const Text('New group'),
            avatar: Icon(Icons.add_rounded, size: 18, color: p.textSecondary),
            labelStyle: LcText.body.copyWith(fontSize: 14, color: p.textSecondary),
            backgroundColor: Colors.transparent,
            side: BorderSide(color: p.border),
            shape: const StadiumBorder(),
            onPressed: () async {
              final g = await showGroupEditor(context);
              if (g != null) setState(() => _group = g.id);
            },
          ),
        ],
      ),
    );
  }
}

class _QuickScenes extends StatelessWidget {
  final List<Scene> scenes;
  const _QuickScenes({required this.scenes});

  Future<void> _apply(BuildContext context, Scene scene) async {
    final scope = AppScope.of(context);
    final byMac = {for (final e in scene.entries) e.mac: e};
    final reached = await scope.lights.sendTo(byMac.keys, (mac) {
      final e = byMac[mac]!;
      return Protocol.setLook(r: e.r, g: e.g, b: e.b, channels: e.channels, bright: e.bright, on: e.on);
    });
    if (!context.mounted) return;
    final missed = scene.entries.length - reached.length;
    toast(context, missed == 0 ? '${scene.name} applied' : '${scene.name} applied · $missed out of reach');
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    return SizedBox(
      height: 56,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(Lc.s4, Lc.s1, Lc.s4, Lc.s2),
        itemCount: scenes.length,
        separatorBuilder: (_, _) => const SizedBox(width: Lc.s2),
        itemBuilder: (context, i) {
          final s = scenes[i];
          final first = s.entries.firstOrNull;
          return GlassCard(
            radius: Lc.rPill,
            padding: const EdgeInsets.symmetric(horizontal: Lc.s3, vertical: Lc.s2),
            onTap: () => _apply(context, s),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (first != null) ...[
                  LightOrb(color: first.shownColor, on: first.on, brightness: first.bright, glow: 0.4, size: 18),
                  const SizedBox(width: Lc.s2),
                ],
                Text(s.name, style: LcText.small.copyWith(color: p.textPrimary, fontWeight: FontWeight.w700)),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Bluetooth off or not allowed: say so, with the fix.
class _BluetoothNotice extends StatelessWidget {
  const _BluetoothNotice();

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    return StreamBuilder<AvailabilityState>(
      stream: UniversalBle.availabilityStream,
      builder: (context, snap) {
        final s = snap.data;
        if (s == null || s == AvailabilityState.poweredOn) return const SizedBox.shrink();
        final msg = switch (s) {
          AvailabilityState.poweredOff => 'Bluetooth is off. Turn it on to reach your lights.',
          AvailabilityState.unauthorized => 'Light Control needs Bluetooth permission. Allow it in system settings.',
          AvailabilityState.unsupported => 'This phone has no Bluetooth Low Energy.',
          _ => 'Bluetooth is not ready.',
        };
        return Padding(
          padding: const EdgeInsets.fromLTRB(Lc.s4, Lc.s2, Lc.s4, 0),
          child: GlassCard(
            tint: p.danger.withValues(alpha: 0.12),
            child: Row(children: [
              Icon(Icons.bluetooth_disabled_rounded, color: p.danger),
              const SizedBox(width: Lc.s3),
              Expanded(child: Text(msg, style: LcText.body.copyWith(color: p.textPrimary))),
            ]),
          ),
        );
      },
    );
  }
}

/// One light: frosted glass card with luminous Hero Orb, name, state, and power button.
class LightTile extends StatelessWidget {
  final KnownLight light;
  const LightTile({super.key, required this.light});

  void _quickMenu(BuildContext context, LightConnection conn, bool on) {
    showModalBottomSheet(
      context: context,
      builder: (c) {
        double? dragBr;
        return StatefulBuilder(
          builder: (c, setSheet) => ListenableBuilder(
            listenable: conn,
            builder: (c, _) {
              final p = Lc.of(c);
              final s = conn.state;
              final isOnline = conn.isOnline;
              final isOn = isOnline && (s?.on ?? false);
              final color = s?.shownColor ?? light.lastColor;
              final br = dragBr ?? (s?.bright ?? 100).toDouble();
              return SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(Lc.s5, 0, Lc.s5, Lc.s4),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          LightOrb(color: color, on: isOn, brightness: br.round(), glow: 0.55, size: 36),
                          const SizedBox(width: Lc.s3),
                          Expanded(
                            child: Text(
                              light.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: LcText.title.copyWith(color: p.textPrimary, fontSize: 20),
                            ),
                          ),
                        ],
                      ),
                      if (isOnline) ...[
                        const SizedBox(height: Lc.s4),
                        LcSlider(
                          label: 'Brightness',
                          value: br,
                          colors: [p.surfaceHigh, Lc.accentFrom(color, on: true, isDark: p.isDark)],
                          onChanged: (v) {
                            setSheet(() => dragBr = v);
                            if (s != null) conn.preview(s.copyWith(bright: v.round(), brightNow: v.round(), on: true));
                            conn.send(Protocol.setBrightness(v.round()), key: 'bright').catchError((_) {});
                          },
                          onChangeEnd: (_) => setSheet(() => dragBr = null),
                        ),
                        const SizedBox(height: Lc.s2),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.power_settings_new_rounded),
                          title: Text(isOn ? 'Turn off' : 'Turn on'),
                          onTap: () {
                            Navigator.pop(c);
                            conn.send(Protocol.setPower(!isOn)).catchError((_) {});
                          },
                        ),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.flare_rounded),
                          title: const Text('Blink to identify'),
                          onTap: () {
                            Navigator.pop(c);
                            conn.send(Protocol.identify()).catchError((_) {});
                          },
                        ),
                      ],
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.tune_rounded),
                        title: const Text('Open light controls'),
                        onTap: () {
                          Navigator.pop(c);
                          Navigator.of(context).push(MaterialPageRoute(builder: (_) => LightScreen(lightId: light.id)));
                        },
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final conn = AppScope.of(context).lights.of(light.id);
    return LayoutBuilder(
      builder: (context, box) {
        final compactTile = box.maxWidth < 156;
        return ListenableBuilder(
          listenable: conn,
          builder: (context, _) {
            final s = conn.state;
            final online = conn.isOnline;
            final on = online && (s?.on ?? false);
            final color = s?.shownColor ?? light.lastColor;
            final brightNow = s?.brightNow ?? 100;
            final sub = !online
                ? statusText(conn.status)
                : on
                    ? '$brightNow%${s!.waveActive ? ' · Wave' : ''}'
                    : 'Off';

            return Semantics(
              button: true,
              label: '${light.name}, $sub',
              child: GlassCard(
                padding: EdgeInsets.all(compactTile ? 10 : Lc.s3),
                tint: on ? color.withValues(alpha: p.isDark ? 0.11 : 0.15) : p.surface,
                border: Border.all(
                  color: on ? color.withValues(alpha: 0.34) : p.border,
                  width: 1,
                ),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LightScreen(lightId: light.id))),
                onLongPress: () => _quickMenu(context, conn, on),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Center(
                        child: LightOrb(
                          heroTag: 'orb-${light.id}',
                          color: color,
                          on: on,
                          brightness: brightNow,
                          glow: 0.72,
                          size: compactTile ? 68 : 84,
                          child: online
                              ? null
                              : Center(
                                  child: (conn.status == LinkStatus.connecting || conn.status == LinkStatus.pairing)
                                      ? LcLoader(size: compactTile ? 28 : 34)
                                      : Icon(Icons.link_off_rounded, color: p.textSecondary, size: 20),
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(height: Lc.s2),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                light.name,
                                style: LcText.bodyStrong.copyWith(color: p.textPrimary, fontSize: compactTile ? 13.5 : 15),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                sub,
                                style: LcText.small.copyWith(
                                  fontSize: compactTile ? 11.5 : 13,
                                  color: on ? p.textPrimary.withValues(alpha: 0.78) : p.textSecondary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: Lc.s1),
                        _PowerButton(conn: conn, on: on, accent: color, compact: compactTile),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: on ? (brightNow.clamp(0, 100) / 100.0) : 0.0,
                        minHeight: 3,
                        backgroundColor: p.border,
                        color: Lc.accentFrom(color, on: on, isDark: p.isDark),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _PowerButton extends StatelessWidget {
  final LightConnection conn;
  final bool on;
  final Color accent;
  final bool compact;
  const _PowerButton({required this.conn, required this.on, required this.accent, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final online = conn.isOnline;
    final busy = conn.status == LinkStatus.connecting || conn.status == LinkStatus.pairing;
    final sz = compact ? 38.0 : 44.0;
    return IconButton(
      tooltip: online ? (on ? 'Turn off' : 'Turn on') : (busy ? statusText(conn.status) : 'Connect'),
      style: IconButton.styleFrom(
        backgroundColor: on ? p.textPrimary : p.surfaceHigh,
        foregroundColor: on ? p.bg : p.textPrimary,
        minimumSize: Size(sz, sz),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: busy
          ? LcLoader(size: compact ? 20 : 22)
          : Icon(online ? Icons.power_settings_new_rounded : Icons.refresh_rounded, size: compact ? 18 : 20),
      onPressed: () async {
        HapticFeedback.lightImpact();
        try {
          if (!online) {
            await AppScope.of(context).lights.retryNow(conn.id);
          } else {
            await conn.send(Protocol.setPower(!on));
          }
        } catch (_) {
          if (context.mounted) toast(context, conn.problem ?? 'The light did not answer.');
        }
      },
    );
  }
}
