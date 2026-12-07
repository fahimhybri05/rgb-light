import 'package:material_ui/material_ui.dart';
import 'package:universal_ble/universal_ble.dart';

import '../../app_scope.dart';
import '../../ble/light_connection.dart';
import '../../ble/protocol.dart';
import '../../data/store.dart';
import '../../models/home_models.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/arch_window.dart';
import '../../widgets/common.dart';
import '../groups/group_panel.dart';
import '../groups/group_editor.dart';
import '../light/light_screen.dart';
import '../scan/scan_screen.dart';

/// The room: every light as a glowing window, filtered by group.
class LightsTab extends StatefulWidget {
  const LightsTab({super.key});

  @override
  State<LightsTab> createState() => _LightsTabState();
}

class _LightsTabState extends State<LightsTab> {
  String? _group; // null = all lights

  void _openScan() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ScanScreen()));

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([scope.store, scope.lights]),
      builder: (context, _) {
        final store = scope.store;
        final group = store.groups.where((g) => g.id == _group).firstOrNull;
        final lights = group == null ? store.lights : scope.lights.membersOf(group);
        final lit = store.lights.where((l) => scope.lights.maybe(l.id)?.state?.on == true).length;
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(Lc.s5, Lc.s5, Lc.s4, Lc.s2),
              sliver: SliverToBoxAdapter(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Lights', style: LcText.title),
                          const SizedBox(height: Lc.s1),
                          Text(
                            store.lights.isEmpty ? 'No lights yet' : '$lit of ${store.lights.length} on',
                            style: LcText.small,
                          ),
                        ],
                      ),
                    ),
                    IconButton.filledTonal(
                      tooltip: 'Add a light',
                      style: IconButton.styleFrom(backgroundColor: Lc.haze, foregroundColor: Lc.moon, minimumSize: const Size(52, 52)),
                      onPressed: _openScan,
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
              ),
            ),
            if (store.lights.isNotEmpty) SliverToBoxAdapter(child: _groupChips(store)),
            const SliverToBoxAdapter(child: _BluetoothNotice()),
            if (group != null)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(Lc.s4, Lc.s2, Lc.s4, 0),
                sliver: SliverToBoxAdapter(child: GroupPanel(group: group)),
              ),
            if (store.lights.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  title: 'Add your first light',
                  body: 'Power the light, keep it close to your phone, then search for it. '
                      'The PIN is 123456 until you change it.',
                  action: 'Search for lights',
                  onAction: _openScan,
                ),
              )
            else if (lights.isEmpty)
              const SliverToBoxAdapter(
                child: EmptyState(title: 'This group is empty', body: 'Edit the group to choose its lights.'),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(Lc.s4, Lc.s4, Lc.s4, Lc.s6),
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 220,
                    mainAxisSpacing: Lc.s5,
                    crossAxisSpacing: Lc.s4,
                    childAspectRatio: 0.62,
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

  Widget _groupChips(AppStore store) {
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
              labelStyle: LcText.body.copyWith(color: selected ? Lc.dusk : Lc.moon),
              selectedColor: Lc.moon,
              backgroundColor: Lc.twilight,
              side: BorderSide.none,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: Lc.s3, vertical: Lc.s2),
            ),
          ),
        );
    return SizedBox(
      height: 56,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: Lc.s4, vertical: Lc.s1),
        children: [
          chip('All lights', _group == null, () => setState(() => _group = null)),
          for (final g in groups)
            chip(g.name, _group == g.id, () => setState(() => _group = g.id),
                onLong: () => showGroupEditor(context, group: g)),
          ActionChip(
            label: const Text('New group'),
            avatar: const Icon(Icons.add, size: 18, color: Lc.ash),
            labelStyle: LcText.body.copyWith(color: Lc.ash),
            backgroundColor: Lc.dusk,
            side: const BorderSide(color: Lc.line),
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

/// Bluetooth off or not allowed: say so, with the fix.
class _BluetoothNotice extends StatelessWidget {
  const _BluetoothNotice();

  @override
  Widget build(BuildContext context) {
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
          child: Panel(
            child: Row(children: [
              const Icon(Icons.bluetooth_disabled, color: Lc.ember),
              const SizedBox(width: Lc.s3),
              Expanded(child: Text(msg, style: LcText.body)),
            ]),
          ),
        );
      },
    );
  }
}

/// One light: its window, name, state, and a power button below for the thumb.
class LightTile extends StatelessWidget {
  final KnownLight light;
  const LightTile({super.key, required this.light});

  @override
  Widget build(BuildContext context) {
    final conn = AppScope.of(context).lights.of(light.id);
    return ListenableBuilder(
      listenable: conn,
      builder: (context, _) {
        final s = conn.state;
        final online = conn.isOnline;
        final on = online && (s?.on ?? false);
        final color = s?.shownColor ?? light.lastColor;
        final sub = !online
            ? statusText(conn.status)
            : on
                ? '${s!.brightNow}%${s.waveActive ? ' wave' : ''}'
                : 'Off';
        return Semantics(
          button: true,
          label: '${light.name}, $sub',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LightScreen(lightId: light.id))),
                  child: ArchWindow(
                    color: color,
                    on: on,
                    brightness: s?.brightNow ?? 100,
                    glow: 0.6,
                    child: online ? null : const Center(child: Icon(Icons.link_off, color: Lc.ash)),
                  ),
                ),
              ),
              const SizedBox(height: Lc.s3),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(light.name, style: LcText.bodyStrong, maxLines: 1, overflow: TextOverflow.ellipsis),
                        Text(sub, style: LcText.small, maxLines: 1),
                      ],
                    ),
                  ),
                  _PowerButton(conn: conn, on: on),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PowerButton extends StatelessWidget {
  final LightConnection conn;
  final bool on;
  const _PowerButton({required this.conn, required this.on});

  @override
  Widget build(BuildContext context) {
    final online = conn.isOnline;
    return IconButton(
      tooltip: online ? (on ? 'Turn off' : 'Turn on') : 'Connect',
      style: IconButton.styleFrom(
        backgroundColor: on ? Lc.moon : Lc.haze,
        foregroundColor: on ? Lc.dusk : Lc.moon,
        minimumSize: const Size(Lc.touch, Lc.touch),
      ),
      icon: Icon(online ? Icons.power_settings_new : Icons.refresh),
      onPressed: () async {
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
