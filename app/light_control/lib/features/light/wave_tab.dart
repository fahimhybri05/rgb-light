import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../ble/light_connection.dart';
import '../../ble/protocol.dart';
import '../../core/wave_curve.dart';
import '../../models/wave_program.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/wave_chart.dart';
import '../ota/ota_flag.dart';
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
                if (lightSeconds(w, widget.conn.sun) case final lit?) '${lightText(lit)} of light a day',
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
        // Algae control is for aquariums; a running one still shows, to stop it.
        if (c.supportsFeed && (AppScope.of(context).store.aquarium || c.config?.dimUntil != null)) ...[
          const SizedBox(height: Lc.s4),
          _AlgaeCard(conn: c),
        ],
        const SizedBox(height: Lc.s3),
        if (c.info != null && !c.supportsWave)
          Text(
            kOtaEnabled
                ? 'This light runs firmware ${c.info!.fw}, which only knows the 24-hour wave. '
                    'Update it from the Device tab to use points, colors and pulses.'
                : 'This light runs firmware ${c.info!.fw}, which only knows the 24-hour wave. '
                    'It is too old for points, colors and pulses.',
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

/// Algae control: all light lower by a percentage for some days, then back to
/// normal by itself (protocol 4).
class _AlgaeCard extends StatelessWidget {
  final LightConnection conn;
  const _AlgaeCard({required this.conn});

  Future<void> _start(BuildContext context) async {
    var pct = 20, days = 7;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final p = Lc.of(c);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Lc.s5, 0, Lc.s5, Lc.s4),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Algae control', style: LcText.heading.copyWith(color: p.textPrimary)),
              const SizedBox(height: Lc.s1),
              Text('Less light starves algae. All light, wave and manual, goes down by this much, then back to normal by itself.',
                  style: LcText.small.copyWith(color: p.textSecondary)),
              const SizedBox(height: Lc.s4),
              Text('Lower by', style: LcText.small.copyWith(color: p.textSecondary)),
              const SizedBox(height: Lc.s2),
              Wrap(spacing: Lc.s2, children: [
                for (final v in const [10, 20, 30, 50])
                  ChoiceChip(label: Text('$v %'), selected: pct == v, onSelected: (_) => set(() => pct = v)),
              ]),
              const SizedBox(height: Lc.s4),
              Text('For', style: LcText.small.copyWith(color: p.textSecondary)),
              const SizedBox(height: Lc.s2),
              Wrap(spacing: Lc.s2, children: [
                for (final v in const [3, 7, 10, 14, 21])
                  ChoiceChip(label: Text('$v days'), selected: days == v, onSelected: (_) => set(() => days = v)),
              ]),
              const SizedBox(height: Lc.s4),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: Text('Lower light $pct % for $days days')),
            ]),
          ),
        );
      }),
    );
    if (ok != true) return;
    try {
      await conn.send(Protocol.dim(pct, days));
      await conn.reloadConfig();
    } catch (_) {
      if (context.mounted) toast(context, 'The light did not take it. Check the connection and try again.');
    }
  }

  Future<void> _stop(BuildContext context) async {
    try {
      await conn.send(Protocol.dimStop());
      await conn.reloadConfig();
    } catch (_) {
      if (context.mounted) toast(context, 'The light did not answer. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final until = conn.config?.dimUntil;
    final on = until != null && until.isAfter(DateTime.now());
    final pct = conn.config?.dim?.$1 ?? 0;
    final days = on ? (until.difference(DateTime.now()).inHours / 24).ceil() : 0;
    return GlassCard(
      child: Row(children: [
        const Icon(Icons.eco_outlined),
        const SizedBox(width: Lc.s3),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Algae control', style: LcText.bodyStrong.copyWith(color: p.textPrimary)),
            Text(
              on ? 'All light $pct % lower, $days ${days == 1 ? 'day' : 'days'} left' : 'Lower all light for a few days to hold back algae',
              style: LcText.small.copyWith(color: p.textSecondary),
            ),
          ]),
        ),
        on
            ? TextButton(onPressed: () => _stop(context), child: const Text('Stop'))
            : TextButton(onPressed: conn.isOnline ? () => _start(context) : null, child: const Text('Start')),
      ]),
    );
  }
}
