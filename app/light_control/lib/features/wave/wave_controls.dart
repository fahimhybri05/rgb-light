import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/time_format.dart';
import '../../core/wave_curve.dart';
import '../../models/wave_program.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/lc_slider.dart';
import '../light/color_tab.dart' show kQuickColors;

// ---------------------------------------------------------------------------
// Time: hours, minutes and seconds, each with its own step buttons, and a
// wheel picker on tap.
// ---------------------------------------------------------------------------

/// A time of day to the second: three units, each with − and +. Tap a number
/// for the wheel picker.
class TimeEditor extends StatelessWidget {
  final int seconds;
  final ValueChanged<int> onChanged;
  final String? label;
  const TimeEditor({super.key, required this.seconds, required this.onChanged, this.label});

  void _step(int by) => onChanged((seconds + by) % 86400);

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final h = seconds ~/ 3600, m = seconds ~/ 60 % 60, s = seconds % 60;
    final h24 = appUse24h;
    Widget unit(String name, int v, int step) => Expanded(
          child: _Unit(
            name: name,
            value: name == 'Hour' && !h24 ? '${hour12(v)}' : v.toString().padLeft(2, '0'),
            onMinus: () => _step(-step),
            onPlus: () => _step(step),
            onTapValue: () async {
              final t = await pickTime(context, seconds);
              if (t != null) onChanged(t);
            },
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (label != null) ...[
        Text(label!, style: LcText.small.copyWith(color: p.textSecondary)),
        const SizedBox(height: 6),
      ],
      Row(children: [
        unit('Hour', h, 3600),
        _colon(p),
        unit('Min', m, 60),
        _colon(p),
        unit('Sec', s, 1),
        if (!h24) ...[
          const SizedBox(width: Lc.s2),
          Semantics(
            button: true,
            label: '${amPm(h)}, tap for ${h < 12 ? 'PM' : 'AM'}',
            child: InkWell(
              borderRadius: BorderRadius.circular(Lc.rControl),
              onTap: () {
                HapticFeedback.selectionClick();
                onChanged((seconds + 12 * 3600) % 86400);
              },
              child: Container(
                width: 48,
                height: 112,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: p.surfaceHigh,
                  borderRadius: BorderRadius.circular(Lc.rControl),
                  border: Border.all(color: p.border),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'AM',
                      style: LcText.small.copyWith(
                        fontSize: 12,
                        fontWeight: h < 12 ? FontWeight.w700 : FontWeight.w400,
                        color: h < 12 ? p.brand : p.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(width: 20, height: 1, color: p.border),
                    const SizedBox(height: 6),
                    Text(
                      'PM',
                      style: LcText.small.copyWith(
                        fontSize: 12,
                        fontWeight: h >= 12 ? FontWeight.w700 : FontWeight.w400,
                        color: h >= 12 ? p.brand : p.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ]),
    ]);
  }

  Widget _colon(LcPalette p) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(':', style: LcText.title.copyWith(color: p.textSecondary)),
      );
}

class _Unit extends StatelessWidget {
  final String name;
  final String value;
  final VoidCallback onMinus, onPlus, onTapValue;
  const _Unit({required this.name, required this.value, required this.onMinus, required this.onPlus, required this.onTapValue});

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    return Container(
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(Lc.rControl),
        border: Border.all(color: p.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _RepeatButton(icon: Icons.keyboard_arrow_up_rounded, tooltip: '$name up', onTap: onPlus),
          Divider(height: 1, thickness: 1, color: p.border),
          Semantics(
            button: true,
            label: '$name $value. Tap to pick the time.',
            child: InkWell(
              onTap: onTapValue,
              child: SizedBox(
                width: double.infinity,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(children: [
                    Text(
                      value,
                      style: LcText.title.copyWith(
                        fontSize: 21,
                        color: p.textPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(name, style: LcText.small.copyWith(fontSize: 10.5, color: p.textSecondary, height: 1.1)),
                  ]),
                ),
              ),
            ),
          ),
          Divider(height: 1, thickness: 1, color: p.border),
          _RepeatButton(icon: Icons.keyboard_arrow_down_rounded, tooltip: '$name down', onTap: onMinus),
        ],
      ),
    );
  }
}

/// A small step button that repeats while held.
class _RepeatButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _RepeatButton({required this.icon, required this.tooltip, required this.onTap});

  @override
  State<_RepeatButton> createState() => _RepeatButtonState();
}

class _RepeatButtonState extends State<_RepeatButton> {
  bool _held = false;

  Future<void> _repeat() async {
    _held = true;
    await Future<void>.delayed(const Duration(milliseconds: 380));
    var gap = 120;
    while (_held && mounted) {
      widget.onTap();
      HapticFeedback.selectionClick();
      await Future<void>.delayed(Duration(milliseconds: gap));
      if (gap > 45) gap -= 10;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    return Tooltip(
      message: widget.tooltip,
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onTap();
        },
        onLongPressStart: (_) => _repeat(),
        onLongPressEnd: (_) => _held = false,
        onLongPressCancel: () => _held = false,
        child: SizedBox(
          width: double.infinity,
          height: 36,
          child: Center(child: Icon(widget.icon, size: 20, color: p.textSecondary)),
        ),
      ),
    );
  }
}

/// Wheel picker for a time to the second. Returns seconds after midnight.
Future<int?> pickTime(BuildContext context, int seconds) {
  return showDialog<int>(context: context, builder: (_) => _TimeWheelDialog(seconds: seconds));
}

class _TimeWheelDialog extends StatefulWidget {
  final int seconds;
  const _TimeWheelDialog({required this.seconds});

  @override
  State<_TimeWheelDialog> createState() => _TimeWheelDialogState();
}

class _TimeWheelDialogState extends State<_TimeWheelDialog> {
  final bool h24 = appUse24h;
  late int h = widget.seconds ~/ 3600, m = widget.seconds ~/ 60 % 60, s = widget.seconds % 60;
  late bool pm = widget.seconds >= 12 * 3600;
  // Made once (not on every rebuild) and disposed with the dialog.
  late final FixedExtentScrollController _hCtl, _mCtl, _sCtl, _pmCtl;

  @override
  void initState() {
    super.initState();
    if (!h24) h %= 12; // 12-hour clock: h holds 0-11 while picking
    _hCtl = FixedExtentScrollController(initialItem: h);
    _mCtl = FixedExtentScrollController(initialItem: m);
    _sCtl = FixedExtentScrollController(initialItem: s);
    _pmCtl = FixedExtentScrollController(initialItem: pm ? 1 : 0);
  }

  @override
  void dispose() {
    _hCtl.dispose();
    _mCtl.dispose();
    _sCtl.dispose();
    _pmCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    Widget wheel(int count, FixedExtentScrollController controller, ValueChanged<int> on, String name, {String Function(int)? label, bool loop = true}) => Expanded(
          child: Column(children: [
            Text(name, style: LcText.small.copyWith(color: p.textSecondary)),
            SizedBox(
              height: 180,
              child: ListWheelScrollView.useDelegate(
                controller: controller,
                itemExtent: 40,
                perspective: 0.004,
                diameterRatio: 1.4,
                physics: const FixedExtentScrollPhysics(),
                onSelectedItemChanged: (i) {
                  HapticFeedback.selectionClick();
                  on(i % count);
                },
                childDelegate: (loop ? ListWheelChildLoopingListDelegate.new : ListWheelChildListDelegate.new)(
                  children: [
                    for (var i = 0; i < count; i++)
                      Center(
                        child: Text(label?.call(i) ?? i.toString().padLeft(2, '0'),
                            style: LcText.title.copyWith(color: p.textPrimary)),
                      ),
                  ],
                ),
              ),
            ),
          ]),
        );
    final maxDialogWidth = math.max(220.0, MediaQuery.sizeOf(context).width - 80);
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      title: const Text('Time'),
      content: SizedBox(
        width: math.min(maxDialogWidth, h24 ? 280.0 : 320.0),
        child: Row(children: [
          if (h24)
            wheel(24, _hCtl, (v) => h = v, 'Hour')
          else
            wheel(12, _hCtl, (v) => h = v, 'Hour', label: (i) => '${hour12(i)}'),
          wheel(60, _mCtl, (v) => m = v, 'Min'),
          wheel(60, _sCtl, (v) => s = v, 'Sec'),
          if (!h24) wheel(2, _pmCtl, (v) => pm = v == 1, '', label: (i) => i == 0 ? 'AM' : 'PM', loop: false),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(context, ((h24 ? h : h % 12 + (pm ? 12 : 0)) * 3600 + m * 60 + s)),
          child: const Text('Set time'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Points
// ---------------------------------------------------------------------------

/// Every point in time order. Tap one to edit it.
class PointList extends StatelessWidget {
  final List<WavePoint> points;
  final int ownRgb;
  final SunTimes sun;
  final ValueChanged<int> onPick;
  final VoidCallback onAdd, onAddNow;

  const PointList({
    super.key,
    required this.points,
    required this.ownRgb,
    this.sun = SunTimes.fallback,
    required this.onPick,
    required this.onAdd,
    required this.onAddNow,
  });

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final full = points.length >= WaveProgram.maxPoints;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: full ? null : onAddNow,
            icon: const Icon(Icons.schedule_rounded, size: 18),
            label: const Text('Add at now'),
          ),
        ),
        const SizedBox(width: Lc.s2),
        Expanded(
          child: FilledButton.tonalIcon(
            onPressed: full ? null : onAdd,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Add point'),
          ),
        ),
      ]),
      if (points.isNotEmpty) ...[
        const SizedBox(height: Lc.s2),
        Text('${points.length} of ${WaveProgram.maxPoints} · tap one to edit it',
            style: LcText.small.copyWith(color: p.textSecondary, fontSize: 12)),
        const SizedBox(height: Lc.s2),
      ],
      if (points.isNotEmpty)
        GlassCard(
          padding: const EdgeInsets.symmetric(vertical: Lc.s1),
          child: Column(children: [
            for (var i = 0; i < points.length; i++)
              InkWell(
                onTap: () => onPick(i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Lc.s4, vertical: 8),
                  child: Row(children: [
                    Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        color: rgbColor(points[i].rgb ?? ownRgb),
                        shape: BoxShape.circle,
                        border: Border.all(color: p.border),
                      ),
                    ),
                    const SizedBox(width: Lc.s3),
                    Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(hhmmss(points[i].timeOn(sun)), style: LcText.number.copyWith(color: p.textPrimary)),
                      if (points[i].onSun)
                        Text(sunText(points[i]), style: LcText.small.copyWith(color: p.textSecondary, fontSize: 11)),
                    ]),
                    const SizedBox(width: Lc.s3),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: points[i].br / 100,
                          minHeight: 5,
                          backgroundColor: p.surfaceHigh,
                          color: rgbColor(points[i].rgb ?? ownRgb),
                        ),
                      ),
                    ),
                    const SizedBox(width: Lc.s3),
                    SizedBox(
                      width: 52,
                      child: Text('${points[i].br}%', maxLines: 1, softWrap: false, textAlign: TextAlign.right, style: LcText.number.copyWith(color: p.textSecondary)),
                    ),
                  ]),
                ),
              ),
          ]),
        ),
    ]);
  }
}

/// One point: time to the second, brightness, and an optional color.
class PointEditor extends StatelessWidget {
  final WavePoint point;
  final int index, count;
  final int ownRgb;
  final bool colorsOn;
  final SunTimes sun;
  final bool advanced; // the light has sun anchors and styles (protocol 3)
  final Color accent;
  final ValueChanged<WavePoint> onChanged;
  final VoidCallback onTurnColorsOn, onDelete, onClose;
  final ValueChanged<int> onStep;

  const PointEditor({
    super.key,
    required this.point,
    required this.index,
    required this.count,
    required this.ownRgb,
    required this.colorsOn,
    this.sun = SunTimes.fallback,
    this.advanced = true,
    required this.accent,
    required this.onChanged,
    required this.onTurnColorsOn,
    required this.onDelete,
    required this.onStep,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final shown = point.rgb ?? ownRgb;
    return GlassCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          IconButton(tooltip: 'Previous point', onPressed: count > 1 ? () => onStep(-1) : null, icon: const Icon(Icons.chevron_left_rounded)),
          Expanded(
            child: Text('Point ${index + 1} of $count', textAlign: TextAlign.center, style: LcText.heading.copyWith(color: p.textPrimary)),
          ),
          IconButton(tooltip: 'Next point', onPressed: count > 1 ? () => onStep(1) : null, icon: const Icon(Icons.chevron_right_rounded)),
          IconButton(tooltip: 'Done', onPressed: onClose, icon: const Icon(Icons.close_rounded)),
        ]),
        const SizedBox(height: Lc.s2),
        if (advanced) ...[
          SegmentedButton<WaveAnchor>(
            showSelectedIcon: false,
            segments: [
              for (final a in WaveAnchor.values)
                ButtonSegment(value: a, label: Text(a == WaveAnchor.clock ? 'Clock' : a.label)),
            ],
            selected: {point.anchor},
            onSelectionChanged: (v) => onChanged(point.withAnchor(v.first, sun)),
          ),
          const SizedBox(height: Lc.s3),
        ],
        TimeEditor(
          seconds: point.timeOn(sun),
          label: point.onSun ? 'Today at' : 'At',
          onChanged: (t) => onChanged(point.movedTo(t, sun)),
        ),
        if (point.onSun)
          Padding(
            padding: const EdgeInsets.only(top: Lc.s2),
            child: Text(
              '${sunText(point)}. Moves with the ${point.anchor == WaveAnchor.sunrise ? 'sunrise' : 'sunset'} every day.',
              style: LcText.small.copyWith(color: p.textSecondary),
            ),
          ),
        const SizedBox(height: Lc.s4),
        LcSlider(
          label: 'Brightness',
          value: point.br.toDouble(),
          colors: [p.surfaceHigh, rgbColor(shown)],
          onChanged: (v) => onChanged(point.copyWith(br: v.round())),
        ),
        const SizedBox(height: Lc.s4),
        Text('Color', style: LcText.body.copyWith(color: p.textSecondary)),
        const SizedBox(height: Lc.s2),
        ColorChoice(
          rgb: point.rgb,
          ownRgb: ownRgb,
          onChanged: (c) {
            onChanged(c == null ? point.copyWith(clearColor: true) : point.copyWith(rgb: c));
            if (c != null && !colorsOn) onTurnColorsOn();
          },
        ),
        if (!colorsOn && point.rgb != null)
          Padding(
            padding: const EdgeInsets.only(top: Lc.s2),
            child: Text('Colors are off for this wave, so the light keeps its own color. Turn on "Colors" above the chart.',
                style: LcText.small.copyWith(color: p.textSecondary)),
          ),
        if (advanced) ...[
          const SizedBox(height: Lc.s4),
          Text('To the next point', style: LcText.body.copyWith(color: p.textSecondary)),
          const SizedBox(height: Lc.s2),
          SegmentedButton<WaveStyle>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: WaveStyle.smooth, label: Text('Smooth'), icon: Icon(Icons.show_chart_rounded)),
              ButtonSegment(value: WaveStyle.linear, label: Text('Straight'), icon: Icon(Icons.trending_up_rounded)),
              ButtonSegment(value: WaveStyle.hold, label: Text('Hold'), icon: Icon(Icons.stairs_outlined)),
            ],
            selected: {point.style},
            onSelectionChanged: (v) => onChanged(point.copyWith(style: v.first)),
          ),
        ],
        const SizedBox(height: Lc.s3),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: onDelete,
            style: TextButton.styleFrom(foregroundColor: p.danger),
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
            label: const Text('Delete point'),
          ),
        ),
      ]),
    );
  }
}

/// The light's own color, quick colors, or any hue and saturation.
class ColorChoice extends StatelessWidget {
  final int? rgb; // null = the light's own color
  final int ownRgb;
  final ValueChanged<int?> onChanged;
  const ColorChoice({super.key, required this.rgb, required this.ownRgb, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final hsv = HSVColor.fromColor(rgbColor(rgb ?? ownRgb));
    Widget dot(int? c, String name) {
      final sel = c == rgb;
      return Semantics(
        selected: sel,
        button: true,
        label: name,
        child: GestureDetector(
          onTap: () {
            HapticFeedback.selectionClick();
            onChanged(c);
          },
          child: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: rgbColor(c ?? ownRgb),
              border: Border.all(color: sel ? p.textPrimary : p.border, width: sel ? 2.5 : 1),
            ),
            child: c == null ? Icon(Icons.lightbulb_outline_rounded, size: 16, color: p.bg) : null,
          ),
        ),
      );
    }

    int fromHsv(double h, double s) {
      final c = HSVColor.fromAHSV(1, h, s, 1).toColor();
      return (c.r * 255).round() << 16 | (c.g * 255).round() << 8 | (c.b * 255).round();
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: Lc.s2, runSpacing: Lc.s2, children: [
        dot(null, "The light's own color"),
        for (final (c, name) in kQuickColors) dot(c, name),
        dot(0xFFB066, 'Warm white'),
        dot(0xDDE8FF, 'Cool white'),
      ]),
      const SizedBox(height: Lc.s3),
      LcSlider(
        label: 'Hue',
        value: hsv.hue,
        max: 360,
        format: (v) => '${v.round()}°',
        colors: [for (var h = 0; h <= 360; h += 60) HSVColor.fromAHSV(1, h.toDouble(), 1, 1).toColor()],
        onChanged: (v) => onChanged(fromHsv(v, rgb == null ? 1 : hsv.saturation)),
      ),
      const SizedBox(height: Lc.s3),
      LcSlider(
        label: 'Saturation',
        value: hsv.saturation * 100,
        colors: [Colors.white, HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor()],
        onChanged: (v) => onChanged(fromHsv(hsv.hue, v / 100)),
      ),
    ]);
  }
}

// ---------------------------------------------------------------------------
// Pulses
// ---------------------------------------------------------------------------

/// One pulse: on/off, shape, window to the second, range, cycle length.
class PulseCard extends StatelessWidget {
  final int number;
  final WavePulse pulse;
  final Color accent;
  final bool advanced; // the light has pulse shapes (protocol 3)
  final ValueChanged<WavePulse> onChanged;
  final VoidCallback onDelete;

  const PulseCard({
    super.key,
    required this.number,
    required this.pulse,
    required this.accent,
    this.advanced = true,
    required this.onChanged,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final u = pulse;
    return GlassCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Pulse $number', style: LcText.heading.copyWith(color: p.textPrimary)),
              Text(
                '${u.shape.label} · ${u.allDay ? 'all day' : '${hhmmss(u.start, short: true)} to ${hhmmss(u.end, short: true)}'} · every ${periodText(u.periodMs)}',
                style: LcText.small.copyWith(color: p.textSecondary),
              ),
            ]),
          ),
          Switch(value: u.on, activeTrackColor: accent, onChanged: (v) => onChanged(u.copyWith(on: v))),
          IconButton(tooltip: 'Delete pulse $number', onPressed: onDelete, icon: Icon(Icons.delete_outline_rounded, color: p.textSecondary)),
        ]),
        AnimatedCrossFade(
          duration: Lc.settle,
          crossFadeState: u.on ? CrossFadeState.showSecond : CrossFadeState.showFirst,
          firstChild: const SizedBox(width: double.infinity),
          secondChild: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (advanced) ...[
              const SizedBox(height: Lc.s3),
              Wrap(spacing: Lc.s2, runSpacing: Lc.s2, children: [
                for (final sh in PulseShape.values)
                  ChoiceChip(
                    label: Text(sh.label),
                    selected: u.shape == sh,
                    onSelected: (_) => onChanged(u.copyWith(shape: sh)),
                  ),
              ]),
              const SizedBox(height: Lc.s2),
              Text(_shapeHelp(u.shape), style: LcText.small.copyWith(color: p.textSecondary)),
            ],
            const SizedBox(height: Lc.s3),
            Row(children: [
              Expanded(child: Text('All day', style: LcText.body.copyWith(color: p.textSecondary))),
              Switch(
                value: u.allDay,
                activeTrackColor: accent,
                onChanged: (v) => onChanged(v ? u.copyWith(end: u.start) : u.copyWith(end: (u.start + 3 * 3600) % 86400)),
              ),
            ]),
            if (!u.allDay) ...[
              const SizedBox(height: Lc.s2),
              TimeEditor(label: 'From', seconds: u.start, onChanged: (t) => onChanged(u.copyWith(start: t))),
              const SizedBox(height: Lc.s3),
              TimeEditor(label: 'Until', seconds: u.end, onChanged: (t) => onChanged(u.copyWith(end: t))),
              if (u.end < u.start)
                Padding(
                  padding: const EdgeInsets.only(top: Lc.s2),
                  child: Text('Runs past midnight.', style: LcText.small.copyWith(color: p.textSecondary)),
                ),
            ],
            const SizedBox(height: Lc.s4),
            LcSlider(
              label: 'Lowest',
              value: u.low.toDouble(),
              colors: [p.surfaceHigh, accent],
              onChanged: (v) => onChanged(u.copyWith(low: v.round())),
            ),
            const SizedBox(height: Lc.s3),
            LcSlider(
              label: 'Highest',
              value: u.high.toDouble(),
              colors: [p.surfaceHigh, accent],
              onChanged: (v) => onChanged(u.copyWith(high: v.round())),
            ),
            const SizedBox(height: Lc.s4),
            PeriodEditor(ms: u.periodMs, accent: accent, onChanged: (ms) => onChanged(u.copyWith(periodMs: ms))),
          ]),
        ),
      ]),
    );
  }
}

String _shapeHelp(PulseShape s) => switch (s) {
      PulseShape.breathe => 'Rises and falls softly, like breathing.',
      PulseShape.triangle => 'Rises and falls at an even pace.',
      PulseShape.candle => 'Wanders to a new random level every cycle, like a flame.',
      PulseShape.blink => 'Highest for half of each cycle, lowest for the other half.',
      PulseShape.heartbeat => 'Two quick beats, then rest.',
    };

/// "Sunrise + 30 min", "Sunset − 1 h 15 min", "At sunrise".
String sunText(WavePoint p) {
  final name = p.anchor == WaveAnchor.sunrise ? 'sunrise' : 'sunset';
  if (p.t == 0) return 'At $name';
  final a = p.t.abs(), h = a ~/ 3600, m = a ~/ 60 % 60, s = a % 60;
  final parts = [if (h > 0) '$h h', if (m > 0) '$m min', if (s > 0) '$s s'].join(' ');
  return '${name[0].toUpperCase()}${name.substring(1)} ${p.t > 0 ? '+' : '−'} $parts';
}

enum PeriodUnit { seconds, minutes, hours }

/// One cycle's length, in seconds (0.5-59.5), minutes (1-59) or hours (1-12).
class PeriodEditor extends StatefulWidget {
  final int ms;
  final Color accent;
  final ValueChanged<int> onChanged;
  const PeriodEditor({super.key, required this.ms, required this.accent, required this.onChanged});

  @override
  State<PeriodEditor> createState() => _PeriodEditorState();
}

class _PeriodEditorState extends State<PeriodEditor> {
  late PeriodUnit _unit = widget.ms >= 3600000
      ? PeriodUnit.hours
      : widget.ms >= 60000
          ? PeriodUnit.minutes
          : PeriodUnit.seconds;

  (double min, double max, double step, int unitMs) get _range => switch (_unit) {
        PeriodUnit.seconds => (0.5, 59.5, 0.5, 1000),
        PeriodUnit.minutes => (1, 59, 1, 60000),
        PeriodUnit.hours => (1, 12, 0.25, 3600000),
      };

  void _setValue(double v) {
    final (min, max, step, unitMs) = _range;
    final snapped = ((v / step).round() * step).clamp(min, max);
    widget.onChanged((snapped * unitMs).round().clamp(WavePulse.minPeriodMs, WavePulse.maxPeriodMs));
  }

  void _setUnit(PeriodUnit u) {
    setState(() => _unit = u);
    final (min, max, _, unitMs) = _range;
    _setValue((widget.ms / unitMs).clamp(min, max).toDouble());
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final (min, max, step, unitMs) = _range;
    final v = (widget.ms / unitMs).clamp(min, max).toDouble();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text('One cycle', style: LcText.body.copyWith(color: p.textSecondary))),
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(Lc.rPill),
            border: Border.all(color: p.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (u, name) in [(PeriodUnit.seconds, 'Sec'), (PeriodUnit.minutes, 'Min'), (PeriodUnit.hours, 'Hour')])
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    _setUnit(u);
                  },
                  child: AnimatedContainer(
                    duration: Lc.quick,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: _unit == u ? widget.accent.withValues(alpha: 0.28) : Colors.transparent,
                      borderRadius: BorderRadius.circular(Lc.rPill),
                    ),
                    child: Text(
                      name,
                      style: LcText.small.copyWith(
                        fontSize: 12.5,
                        fontWeight: _unit == u ? FontWeight.w700 : FontWeight.w400,
                        color: _unit == u ? p.textPrimary : p.textSecondary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ]),
      const SizedBox(height: Lc.s2),
      Row(children: [
        IconButton(
          tooltip: 'Shorter',
          onPressed: v > min ? () => _setValue(v - step) : null,
          icon: const Icon(Icons.remove_circle_outline_rounded),
        ),
        Expanded(
          child: LcSlider(
            label: '',
            value: v,
            min: min,
            max: max,
            format: (_) => periodText(widget.ms),
            colors: [p.surfaceHigh, widget.accent],
            onChanged: _setValue,
          ),
        ),
        IconButton(
          tooltip: 'Longer',
          onPressed: v < max ? () => _setValue(v + step) : null,
          icon: const Icon(Icons.add_circle_outline_rounded),
        ),
      ]),
    ]);
  }
}
