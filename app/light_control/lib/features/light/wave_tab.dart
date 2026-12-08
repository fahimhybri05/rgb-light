import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../ble/light_connection.dart';
import '../../ble/protocol.dart';
import '../../core/wave_curve.dart';
import '../../models/wave_program.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/wave_chart.dart';
import '../wave/wave_screen.dart';

/// The light wave at a glance: the day's curve, what it does now, and the way
/// into the full-screen editor.
class WaveTab extends StatefulWidget {
  final LightConnection conn;
  final Color accent;
  const WaveTab({super.key, required this.conn, required this.accent});

  @override
  State<WaveTab> createState() => _WaveTabState();
}

class _WaveTabState extends State<WaveTab> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _open() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => WaveScreen(lightId: widget.conn.id)));

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final c = widget.conn;
    final s = c.state;
    final week = c.config?.waves ?? const WaveWeek();
    final now = DateTime.now();
    // today's wave: the slot the light reports, else the one for today's weekday
    final ws = s?.waveSlot ?? -2;
    final slot = ws >= 0 ? ws : (ws == -1 ? -1 : week.slotFor(now.weekday % 7));
    final w = slot >= 0 ? week[slot] : WaveProgram.unused;
    final several = week.slots.where((x) => x.used).length > 1;
    final nowSec = (now.hour * 3600 + now.minute * 60 + now.second).toDouble();
    final own = s == null ? 0xFFFFFF : s.r << 16 | s.g << 8 | s.b;
    final pulses = w.pulses.where((u) => u.on).length;

    final summary = (several ? 'Today (${WaveDays.text(w.days)}): ' : '') +
        (!w.isOn
            ? (several ? 'no wave. The light keeps the brightness you set.' : 'The wave is off. The light keeps the brightness you set.')
            : [
                if (w.curveOn) 'Brightness follows ${w.points.length} points',
                if (w.colorOn) 'colors fade between them',
                if (w.usesSun) 'some follow the sun',
                if (pulses > 0) '$pulses ${pulses == 1 ? 'pulse' : 'pulses'}',
              ].join(', '));

    return ListView(
      padding: const EdgeInsets.all(Lc.s4),
      children: [
        if (s?.waveHeld ?? false)
          Padding(
            padding: const EdgeInsets.only(bottom: Lc.s3),
            child: GlassCard(
              child: Row(children: [
                Expanded(child: Text('Paused until midnight because brightness was set by hand.', style: LcText.body.copyWith(color: p.textPrimary))),
                TextButton(onPressed: () => c.send(Protocol.waveResume()).catchError((_) {}), child: const Text('Resume')),
              ]),
            ),
          ),
        GlassCard(
          onTap: _open,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text('Light wave', style: LcText.heading.copyWith(color: p.textPrimary))),
              if (s?.waveActive ?? false)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: Lc.s2, vertical: 2),
                  decoration: BoxDecoration(color: widget.accent.withValues(alpha: 0.22), borderRadius: BorderRadius.circular(Lc.rPill)),
                  child: Text('Running', style: LcText.small.copyWith(color: p.textPrimary, fontSize: 12)),
                ),
            ]),
            const SizedBox(height: Lc.s1),
            Text(summary, style: LcText.small.copyWith(color: p.textSecondary)),
            const SizedBox(height: Lc.s3),
            SizedBox(height: 120, child: WaveMini(wave: w, ownRgb: own, accent: widget.accent, nowSec: nowSec, sun: c.sun)),
            const SizedBox(height: Lc.s1),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              for (final t in [for (final h in [0, 6, 12, 18, 24]) hhmm(h * 60, compact: true)])
                Text(t, style: LcText.small.copyWith(fontSize: 10.5, color: p.textSecondary)),
            ]),
            const SizedBox(height: Lc.s3),
            Text(
              'Now ${hhmm(now.hour * 60 + now.minute)}: ${s?.brightNow ?? waveBrightAt(w, (nowSec * 1000).round(), 100, c.sun).round()}%',
              style: LcText.number.copyWith(color: p.textPrimary),
            ),
          ]),
        ),
        const SizedBox(height: Lc.s4),
        FilledButton.icon(
          onPressed: _open,
          icon: const Icon(Icons.open_in_full_rounded, size: 18),
          label: const Text('Open wave editor'),
        ),
        const SizedBox(height: Lc.s3),
        if (c.info != null && !c.supportsWave)
          Text(
            'This light runs firmware ${c.info!.fw}, which only knows the 24-hour wave. '
            'Update it from the Device tab to use points, colors and pulses.',
            style: LcText.small.copyWith(color: p.textSecondary),
          )
        else
          Text(
            c.supportsWeek || c.info == null
                ? 'A wave for each part of the week, points to the second or around sunrise and sunset, '
                    'color fades, up to 4 pulses, or start from a template.'
                : 'Set points to the second, fade between colors, add up to 4 breathing pulses, or start from a template.',
            style: LcText.small.copyWith(color: p.textSecondary),
          ),
      ],
    );
  }
}
