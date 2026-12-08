import 'package:material_ui/material_ui.dart';

import '../../ble/light_connection.dart';
import '../../ble/protocol.dart';
import '../../core/wave_curve.dart';
import '../../models/light_config.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/lc_logo.dart';

/// Daily on/off and preset times. Edited here, sent with "Save schedule"
/// (one write, like the web form). The light keeps the schedule itself.
class ScheduleTab extends StatefulWidget {
  final LightConnection conn;
  final Color accent;
  const ScheduleTab({super.key, required this.conn, required this.accent});

  @override
  State<ScheduleTab> createState() => _ScheduleTabState();
}

class _ScheduleTabState extends State<ScheduleTab> {
  Schedule? _sched;
  List<Preset>? _presets;
  bool _saving = false;

  Schedule get sched => _sched ?? widget.conn.config?.schedule ?? const Schedule();
  List<Preset> get presets => _presets ?? widget.conn.config?.presets ?? Preset.defaults;
  bool get _dirty => _sched != null || _presets != null;

  Future<int?> _pick(int minutes) async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60));
    return t == null ? null : t.hour * 60 + t.minute;
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.conn.send(Protocol.schedule(sched, presets));
      await widget.conn.reloadConfig();
      if (!mounted) return;
      setState(() {
        _sched = null;
        _presets = null;
      });
      toast(context, 'Schedule saved');
    } catch (_) {
      if (mounted) toast(context, 'The light did not answer. Your changes are not saved yet.');
    }
    if (mounted) setState(() => _saving = false);
  }

  Widget _timeButton(String label, int minutes, ValueChanged<int> set) => OutlinedButton(
        style: OutlinedButton.styleFrom(minimumSize: const Size(96, Lc.touch)),
        onPressed: () async {
          final m = await _pick(minutes);
          if (m != null && mounted) set(m);
        },
        child: Text(hhmm(minutes), semanticsLabel: '$label ${hhmm(minutes)}', style: LcText.number),
      );

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final clock = widget.conn.info?.clockSet ?? true;
    return ListView(
      padding: const EdgeInsets.all(Lc.s4),
      children: [
        if (!clock)
          Padding(
            padding: const EdgeInsets.only(bottom: Lc.s4),
            child: Text('The light\'s clock is not set yet. It is set each time the app connects.', style: LcText.small.copyWith(color: p.textSecondary)),
          ),
        Panel(
          title: 'Every day',
          child: Column(children: [
            SwitchRow(
              label: 'Turn on and off by itself',
              value: sched.enabled,
              activeColor: widget.accent,
              onChanged: (v) => setState(() => _sched = sched.copyWith(enabled: v)),
            ),
            const SizedBox(height: Lc.s3),
            Row(children: [
              Expanded(child: Text('On at', style: LcText.body.copyWith(color: p.textSecondary))),
              _timeButton('On at', sched.onAt, (m) => setState(() => _sched = sched.copyWith(onAt: m))),
            ]),
            const SizedBox(height: Lc.s2),
            Row(children: [
              Expanded(child: Text('Off at', style: LcText.body.copyWith(color: p.textSecondary))),
              _timeButton('Off at', sched.offAt, (m) => setState(() => _sched = sched.copyWith(offAt: m))),
            ]),
          ]),
        ),
        const SizedBox(height: Lc.s4),
        Panel(
          title: 'Presets at a time',
          child: Column(children: [
            for (var i = 0; i < presets.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Lc.s1),
                child: Row(children: [
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(color: presets[i].shownColor, shape: BoxShape.circle, border: Border.all(color: p.border)),
                  ),
                  const SizedBox(width: Lc.s3),
                  Expanded(child: Text('Preset ${i + 1}', style: LcText.body)),
                  _timeButton('Preset ${i + 1} at', presets[i].at, (m) {
                    setState(() => _presets = [...presets]..[i] = presets[i].copyWith(at: m));
                  }),
                  Switch(
                    value: presets[i].scheduled,
                    activeTrackColor: widget.accent,
                    onChanged: (v) => setState(() => _presets = [...presets]..[i] = presets[i].copyWith(scheduled: v)),
                  ),
                ]),
              ),
          ]),
        ),
        const SizedBox(height: Lc.s3),
        Text('If an off time and a preset fall on the same minute, the light turns off.', style: LcText.small.copyWith(color: p.textSecondary)),
        const SizedBox(height: Lc.s5),
        FilledButton(
          onPressed: _dirty && !_saving ? _save : null,
          child: _saving
              ? const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LcLoader(size: 18),
                    SizedBox(width: Lc.s2),
                    Text('Saving…'),
                  ],
                )
              : const Text('Save schedule'),
        ),
      ],
    );
  }
}
