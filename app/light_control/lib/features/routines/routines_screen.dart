import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../ble/protocol.dart';
import '../../core/wave_curve.dart' show hhmm;
import '../../models/home_models.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/light_orb.dart';
import '../light/light_screen.dart';

/// Cross-light overview of every light's daily schedule and daylight wave.
class RoutinesScreen extends StatelessWidget {
  const RoutinesScreen({super.key});

  String _fmt(int min) => hhmm(min.clamp(0, 1439));

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final scope = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([scope.store, scope.lights]),
      builder: (context, _) {
        final lights = scope.store.lights;
        return ListView(
          padding: const EdgeInsets.fromLTRB(Lc.s4, Lc.s5, Lc.s4, 108),
          children: [
            Padding(
              padding: const EdgeInsets.only(left: Lc.s1, bottom: Lc.s4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Routines', style: LcText.title.copyWith(color: p.textPrimary)),
                  const SizedBox(height: Lc.s1),
                  Text('Schedules and daylight waves across your lights', style: LcText.small.copyWith(color: p.textSecondary)),
                ],
              ),
            ),
            if (lights.isEmpty)
              const EmptyState(
                icon: Icons.schedule_rounded,
                title: 'No lights yet',
                body: 'Add a light first, then set up its daily schedule or daylight wave.',
              )
            else
              for (final l in lights) ...[
                _RoutineCard(light: l, fmt: _fmt),
                const SizedBox(height: Lc.s3),
              ],
          ],
        );
      },
    );
  }
}

class _RoutineCard extends StatelessWidget {
  final KnownLight light;
  final String Function(int) fmt;

  const _RoutineCard({required this.light, required this.fmt});

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final conn = AppScope.of(context).lights.of(light.id);
    final online = conn.isOnline;
    final s = conn.state;
    final cfg = conn.config ?? light.config;
    final sched = cfg?.schedule;
    final wave = cfg?.wave;
    final color = s?.shownColor ?? light.lastColor;
    final on = online && (s?.on ?? false);

    final schedText = sched == null
        ? 'No schedule loaded'
        : sched.enabled
            ? 'Daily ${fmt(sched.onAt)} → ${fmt(sched.offAt)}'
            : 'Daily schedule off';
    final used = cfg?.waves.slots.where((w) => w.used).length ?? 0;
    final waveText = wave == null
        ? 'No wave loaded'
        : used > 1
            ? '$used waves across the week'
            : !wave.isOn
            ? 'Light wave off'
            : [
                if (wave.curveOn) 'Wave of ${wave.points.length} points',
                if (wave.colorOn) 'colors',
                if (wave.anyPulseOn) '${wave.pulses.where((u) => u.on).length} pulse${wave.pulses.where((u) => u.on).length == 1 ? '' : 's'}',
              ].join(' · ');

    return GlassCard(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => LightScreen(lightId: light.id, initialTab: 3)),
      ),
      child: Row(
        children: [
          LightOrb(color: color, on: on, brightness: s?.brightNow ?? 85, glow: 0.5, size: 46),
          const SizedBox(width: Lc.s4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        light.name,
                        style: LcText.bodyStrong.copyWith(color: p.textPrimary),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (!online)
                      Text('Offline', style: LcText.small.copyWith(color: p.textSecondary)),
                  ],
                ),
                const SizedBox(height: Lc.s1),
                Text(schedText, style: LcText.small.copyWith(color: (sched?.enabled ?? false) ? p.textPrimary : p.textSecondary)),
                Text(waveText, style: LcText.small.copyWith(color: (wave?.isOn ?? false) ? p.brand : p.textSecondary)),
                if (online && (s?.waveHeld ?? false)) ...[
                  const SizedBox(height: Lc.s2),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ActionChip(
                      label: const Text('Paused · Resume'),
                      onPressed: () => conn.send(Protocol.waveResume()).catchError((_) {}),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: p.textSecondary),
        ],
      ),
    );
  }
}
