import 'package:material_ui/material_ui.dart';

import '../../ble/light_connection.dart';
import '../../ble/protocol.dart';
import '../../core/wave_curve.dart';
import '../../models/light_config.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/lc_slider.dart';
import '../../widgets/wave_chart.dart';

/// The light wave: a daylight curve through the day, and a breathing pulse in
/// a time window. Edited here, sent with "Save wave".
class WaveTab extends StatefulWidget {
  final LightConnection conn;
  final Color accent;
  const WaveTab({super.key, required this.conn, required this.accent});

  @override
  State<WaveTab> createState() => _WaveTabState();
}

class _WaveTabState extends State<WaveTab> {
  WaveConfig? _edit;
  bool _saving = false;
  int _gen = 0; // bumps when the hours change outside the fields (chart, reset), to refill them

  WaveConfig get w => _edit ?? widget.conn.config?.wave ?? const WaveConfig();

  void _set(WaveConfig n) => setState(() => _edit = n);

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.conn.send(Protocol.wave(w));
      await widget.conn.reloadConfig();
      setState(() {
        _edit = null;
        _gen++;
      });
      if (mounted) toast(context, 'Wave saved');
    } catch (_) {
      if (mounted) toast(context, 'The light did not answer. Your changes are not saved yet.');
    }
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _time(int minutes, ValueChanged<int> set) async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60));
    if (t != null) set(t.hour * 60 + t.minute);
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final s = widget.conn.state;
    return ListView(
      padding: const EdgeInsets.all(Lc.s4),
      children: [
        if (s?.waveHeld ?? false)
          Padding(
            padding: const EdgeInsets.only(bottom: Lc.s4),
            child: Panel(
              child: Row(children: [
                Expanded(child: Text('Paused until midnight because brightness was set by hand.', style: LcText.body)),
                TextButton(
                  onPressed: () => widget.conn.send(Protocol.waveResume()).catchError((_) {}),
                  child: const Text('Resume'),
                ),
              ]),
            ),
          ),
        Panel(
          title: 'Daylight curve',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchRow(
                label: 'Follow the curve',
                detail: 'Brightness changes smoothly through the day',
                value: w.curveOn,
                activeColor: widget.accent,
                onChanged: (v) => _set(w.copyWith(curveOn: v)),
              ),
              const SizedBox(height: Lc.s3),
              WaveChart(
                hours: w.hours,
                accent: widget.accent,
                onSet: (h, v) {
                  _gen++;
                  _set(w.copyWith(hours: [...w.hours]..[h] = v));
                },
              ),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text('Exact values per hour', style: LcText.body),
                iconColor: p.textSecondary,
                collapsedIconColor: p.textSecondary,
                children: [
                  GridView.count(
                    crossAxisCount: 6,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: Lc.s2,
                    crossAxisSpacing: Lc.s2,
                    childAspectRatio: 0.85,
                    children: [
                      for (var h = 0; h < 24; h++)
                        _HourField(
                          key: ValueKey('h$h-$_gen'),
                          hour: h,
                          value: w.hours[h],
                          onChanged: (v) => _set(w.copyWith(hours: [...w.hours]..[h] = v)),
                        ),
                    ],
                  ),
                  const SizedBox(height: Lc.s2),
                ],
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () {
                    _gen++;
                    _set(w.copyWith(hours: kDaylight));
                  },
                  child: const Text('Reset to daylight shape'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: Lc.s4),
        Panel(
          title: 'Breathing pulse',
          child: Column(children: [
            SwitchRow(
              label: 'Breathe',
              detail: 'Brightness rises and falls, only between these times',
              value: w.pulseOn,
              activeColor: widget.accent,
              onChanged: (v) => _set(w.copyWith(pulseOn: v)),
            ),
            const SizedBox(height: Lc.s3),
            Row(children: [
              Expanded(child: Text('From', style: LcText.body.copyWith(color: p.textSecondary))),
              OutlinedButton(
                onPressed: () => _time(w.pulseFrom, (m) => _set(w.copyWith(pulseFrom: m))),
                child: Text(hhmm(w.pulseFrom), style: LcText.number),
              ),
              const SizedBox(width: Lc.s3),
              Text('to', style: LcText.body.copyWith(color: p.textSecondary)),
              const SizedBox(width: Lc.s3),
              OutlinedButton(
                onPressed: () => _time(w.pulseTo, (m) => _set(w.copyWith(pulseTo: m))),
                child: Text(hhmm(w.pulseTo), style: LcText.number),
              ),
            ]),
            if (w.pulseFrom == w.pulseTo)
              Padding(
                padding: const EdgeInsets.only(top: Lc.s2),
                child: Text('Same start and end: the pulse runs all day.', style: LcText.small.copyWith(color: p.textSecondary)),
              ),
            const SizedBox(height: Lc.s4),
            LcSlider(
              label: 'Lowest',
              value: w.pulseLow.toDouble(),
              colors: [p.surfaceHigh, widget.accent],
              onChanged: (v) => _set(w.copyWith(pulseLow: v.round())),
            ),
            const SizedBox(height: Lc.s3),
            LcSlider(
              label: 'Highest',
              value: w.pulseHigh.toDouble(),
              colors: [p.surfaceHigh, widget.accent],
              onChanged: (v) => _set(w.copyWith(pulseHigh: v.round())),
            ),
            const SizedBox(height: Lc.s3),
            LcSlider(
              label: 'One breath',
              value: w.period,
              min: 0.5,
              max: 60,
              format: (v) => '${((v * 2).round() / 2).toStringAsFixed(v % 1 == 0 ? 0 : 1)} s',
              colors: [p.surfaceHigh, widget.accent],
              onChanged: (v) => _set(w.copyWith(period: (v * 2).round() / 2)),
            ),
          ]),
        ),
        const SizedBox(height: Lc.s3),
        Text('The wave needs the light\'s clock, which the app sets when it connects.', style: LcText.small.copyWith(color: p.textSecondary)),
        const SizedBox(height: Lc.s5),
        FilledButton(onPressed: _edit != null && !_saving ? _save : null, child: Text(_saving ? 'Saving' : 'Save wave')),
      ],
    );
  }
}

class _HourField extends StatelessWidget {
  final int hour;
  final int value;
  final ValueChanged<int> onChanged;
  const _HourField({super.key, required this.hour, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Text(hour.toString().padLeft(2, '0'), style: LcText.small),
      const SizedBox(height: 2),
      Expanded(
        child: TextFormField(
          initialValue: '$value',
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          style: LcText.number,
          decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(vertical: 8), isDense: true),
          onChanged: (s) {
            final v = int.tryParse(s);
            if (v != null) onChanged(v.clamp(0, 100));
          },
        ),
      ),
    ]);
  }
}
