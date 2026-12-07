import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../ble/light_connection.dart';
import '../../ble/protocol.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/arch_window.dart';
import '../../widgets/common.dart';
import 'color_tab.dart';
import 'device_tab.dart';
import 'mix_tab.dart';
import 'presets_tab.dart';
import 'schedule_tab.dart';
import 'wave_tab.dart';

/// One light. The window on top shows it live; the sections sit at the bottom
/// of the screen, under the thumb.
class LightScreen extends StatefulWidget {
  final String lightId;
  const LightScreen({super.key, required this.lightId});

  @override
  State<LightScreen> createState() => _LightScreenState();
}

class _LightScreenState extends State<LightScreen> {
  StreamSubscription<String>? _errSub;
  LightConnection? _conn;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final c = AppScope.of(context).lights.of(widget.lightId);
    if (c != _conn) {
      _errSub?.cancel();
      _conn = c;
      _errSub = c.errors.listen((m) {
        if (mounted) toast(context, m);
      });
    }
  }

  @override
  void dispose() {
    _errSub?.cancel();
    super.dispose();
  }

  static const _sections = [
    (Icons.palette_outlined, 'Color'),
    (Icons.tune, 'Mix'),
    (Icons.bookmarks_outlined, 'Presets'),
    (Icons.schedule, 'Schedule'),
    (Icons.waves, 'Wave'),
    (Icons.memory, 'Device'),
  ];

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final conn = _conn!;
    return ListenableBuilder(
      listenable: Listenable.merge([conn, scope.store]),
      builder: (context, _) {
        final light = scope.store.lightById(widget.lightId);
        if (light == null) return const Scaffold(); // forgotten while open
        final s = conn.state;
        final online = conn.isOnline;
        final on = online && (s?.on ?? false);
        final accent = Lc.accentFrom(s?.shownColor ?? light.lastColor, on: on);
        return DefaultTabController(
          length: _sections.length,
          child: Scaffold(
            appBar: AppBar(title: Text(light.name)),
            body: Column(
              children: [
                _Hero(conn: conn, fallback: light.lastColor),
                Expanded(
                  child: !online
                      ? _Offline(conn: conn)
                      : conn.needsAppUpdate
                          ? const EmptyState(
                              title: 'Update Light Control',
                              body: 'This light runs newer firmware than this app understands. Update the app to control it.')
                          : TabBarView(
                              children: [
                                ColorTab(conn: conn, accent: accent),
                                MixTab(conn: conn),
                                PresetsTab(conn: conn),
                                ScheduleTab(conn: conn, accent: accent),
                                WaveTab(conn: conn, accent: accent),
                                DeviceTab(conn: conn, lightId: widget.lightId),
                              ],
                            ),
                ),
              ],
            ),
            bottomNavigationBar: online
                ? SafeArea(
                    child: Material(
                      color: Lc.twilight,
                      child: TabBar(
                        isScrollable: true,
                        tabAlignment: TabAlignment.start,
                        indicatorColor: accent,
                        indicatorSize: TabBarIndicatorSize.label,
                        labelColor: Lc.moon,
                        unselectedLabelColor: Lc.ash,
                        labelStyle: LcText.bodyStrong,
                        unselectedLabelStyle: LcText.body,
                        dividerColor: Colors.transparent,
                        tabs: [for (final (icon, label) in _sections) Tab(icon: Icon(icon, size: 20), text: label, height: 60)],
                      ),
                    ),
                  )
                : null,
          ),
        );
      },
    );
  }
}

/// The light, big: its window, how bright it is, and its power button.
class _Hero extends StatelessWidget {
  final LightConnection conn;
  final Color fallback;
  const _Hero({required this.conn, required this.fallback});

  @override
  Widget build(BuildContext context) {
    final s = conn.state;
    final online = conn.isOnline;
    final on = online && (s?.on ?? false);
    final status = !online
        ? statusText(conn.status)
        : s == null
            ? ''
            : !s.on
                ? 'Off'
                : s.identifying
                    ? 'Blinking so you can find it'
                    : s.waveActive
                        ? 'Following the light wave'
                        : s.waveHeld
                            ? 'Wave paused until midnight'
                            : 'On';
    return Padding(
      padding: const EdgeInsets.fromLTRB(Lc.s5, Lc.s2, Lc.s5, Lc.s4),
      child: SizedBox(
        height: 168,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            SizedBox(
              width: 112,
              child: ArchWindow(color: s?.shownColor ?? fallback, on: on, brightness: s?.brightNow ?? 100),
            ),
            const SizedBox(width: Lc.s5),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Semantics(
                    label: 'Brightness ${on ? s!.brightNow : 0} percent',
                    child: ExcludeSemantics(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(on ? '${s!.brightNow}' : '0', style: LcText.hero.copyWith(color: on ? Lc.moon : Lc.ash)),
                          Text('%', style: LcText.heading.copyWith(color: Lc.ash)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: Lc.s1),
                  Text(status, style: LcText.small),
                  const SizedBox(height: Lc.s3),
                  if (online)
                    SizedBox(
                      width: 132,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: on ? Lc.moon : Lc.haze,
                          foregroundColor: on ? Lc.dusk : Lc.moon,
                        ),
                        onPressed: () => conn.send(Protocol.setPower(!on)).catchError((_) {}),
                        icon: const Icon(Icons.power_settings_new, size: 20),
                        label: Text(on ? 'Turn off' : 'Turn on'),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Offline extends StatelessWidget {
  final LightConnection conn;
  const _Offline({required this.conn});

  @override
  Widget build(BuildContext context) {
    final busy = conn.status != LinkStatus.offline;
    return EmptyState(
      title: busy ? statusText(conn.status) : 'Out of reach',
      body: busy
          ? 'Keep the light close. Your phone may ask for its PIN.'
          : (conn.problem ?? 'Check the light has power and is within a few meters.'),
      action: busy ? null : 'Connect',
      onAction: () async {
        try {
          await AppScope.of(context).lights.retryNow(conn.id);
        } catch (_) {
          if (context.mounted) toast(context, conn.problem ?? 'Could not connect.');
        }
      },
    );
  }
}
