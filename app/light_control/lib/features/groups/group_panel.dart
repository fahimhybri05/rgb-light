import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../ble/protocol.dart';
import '../../core/home_templates.dart';
import '../light/feed_sheet.dart';
import '../../models/home_models.dart';
import '../../models/wave_program.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/lc_slider.dart';
import '../../widgets/wave_chart.dart';
import 'group_editor.dart';

/// Control a whole group: power, brightness, color, presets, and one light wave
/// for all. Each command goes to every member in parallel; members out of reach
/// are listed by name.
class GroupPanel extends StatefulWidget {
  final LightGroup group;
  const GroupPanel({super.key, required this.group});

  @override
  State<GroupPanel> createState() => _GroupPanelState();
}

class _GroupPanelState extends State<GroupPanel> {
  double? _bright;
  List<String> _missed = [];

  static const _swatches = [0xFF9329, 0xFFB86C, 0xFFFFFF, 0xFF7A1A, 0xFF4D6D, 0x1EE67A, 0x00D8FF, 0x8B5CF6];

  Future<void> _all(Map<String, dynamic> Function(String) op) async {
    final scope = AppScope.of(context);
    final members = widget.group.members;
    final reached = await scope.lights.sendTo(members, op);
    if (!mounted) return;
    setState(() => _missed = [
          for (final m in members)
            if (!reached.contains(m)) scope.store.lightByMac(m)?.name ?? m,
        ]);
  }

  /// Put the same waves on every member: from one of them, or from a template.
  Future<void> _waveForAll() async {
    final scope = AppScope.of(context);
    final members = widget.group.members;
    final sources = [
      for (final m in members)
        // Only lights whose waves were read: the others hold default waves.
        if (scope.lights.byMac(m) case final c? when c.isOnline && c.supportsWave && c.wavesKnown && c.config != null) c,
    ];
    final templates = [...templatesFor(scope.store.aquarium).$2, ...scope.store.waveTemplates];
    final pick = await showModalBottomSheet<(WaveWeek, (double, double)?, String)>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) {
        final p = Lc.of(context);
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          builder: (context, scroll) => ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(Lc.s4, 0, Lc.s4, Lc.s4), children: [
            Text('One wave for ${widget.group.name}', style: LcText.heading.copyWith(color: p.textPrimary)),
            const SizedBox(height: Lc.s1),
            Text('Every light in the group gets the same waves and runs them in step.', style: LcText.small.copyWith(color: p.textSecondary)),
            if (sources.isNotEmpty) ...[
              const SizedBox(height: Lc.s4),
              Text('Copy from a light', style: LcText.bodyStrong.copyWith(color: p.textPrimary)),
              for (final c in sources)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: SizedBox(width: 72, height: 36, child: WaveMini(wave: c.config!.wave, ownRgb: 0xFFFFFF, accent: p.brand, sun: c.sun)),
                  title: Text(c.config!.name),
                  subtitle: Text(c.config!.waves.slots.where((w) => w.used).map((w) => WaveDays.text(w.days)).join(' · ')),
                  onTap: () => Navigator.pop(context, (c.config!.waves, c.config!.loc ?? c.info?.loc, c.config!.name)),
                ),
            ],
            const SizedBox(height: Lc.s4),
            Text('Use a template', style: LcText.bodyStrong.copyWith(color: p.textPrimary)),
            for (final t in templates)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: SizedBox(width: 72, height: 36, child: WaveMini(wave: t.wave, ownRgb: 0xFFFFFF, accent: p.brand)),
                title: Text(t.name),
                subtitle: Text(t.builtIn ? t.detailText : 'Yours', maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.pop(context, (WaveWeek([t.wave.copyWith(days: WaveDays.all), WaveProgram.unused, WaveProgram.unused]), null, t.name)),
              ),
          ]),
        );
      },
    );
    if (pick == null || !mounted) return;
    final ok = await confirm(context,
        title: 'Use "${pick.$3}" on the whole group?',
        body: 'This replaces the light wave on every light in ${widget.group.name} that is in reach.',
        action: 'Use on all');
    if (!ok || !mounted) return;
    final reached = await scope.lights.wavesTo(members, pick.$1, loc: pick.$2);
    if (!mounted) return;
    setState(() => _missed = [
          for (final m in members)
            if (!reached.contains(m)) scope.store.lightByMac(m)?.name ?? m,
        ]);
    toast(context, reached.isEmpty ? 'No light in the group took the wave.' : 'Wave saved on ${reached.length} of ${members.length} lights');
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    return Panel(
      title: widget.group.name,
      trailing: IconButton(
        tooltip: 'Edit group',
        icon: Icon(Icons.edit_outlined, color: p.textSecondary),
        onPressed: () => showGroupEditor(context, group: widget.group),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(
              child: FilledButton(onPressed: () => _all((_) => Protocol.setPower(true)), child: const Text('All on')),
            ),
            const SizedBox(width: Lc.s3),
            Expanded(
              child: OutlinedButton(onPressed: () => _all((_) => Protocol.setPower(false)), child: const Text('All off')),
            ),
          ]),
          const SizedBox(height: Lc.s4),
          LcSlider(
            label: 'Brightness',
            value: _bright ?? 80,
            colors: [p.surfaceHigh, p.brand],
            onChanged: (v) => setState(() => _bright = v),
            onChangeEnd: (v) => _all((_) => Protocol.setBrightness(v.round())),
          ),
          const SizedBox(height: Lc.s4),
          Text('Color', style: LcText.small.copyWith(color: p.textSecondary)),
          const SizedBox(height: Lc.s2),
          Wrap(
            spacing: Lc.s2,
            runSpacing: Lc.s2,
            children: [
              for (final c in _swatches)
                Semantics(
                  button: true,
                  label: 'Color #${Protocol.hex(c)}',
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => _all((_) => Protocol.setColor(c)),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: Color(0xFF000000 | c),
                        shape: BoxShape.circle,
                        border: Border.all(color: p.border),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: Lc.s4),
          Text("Each light's own presets", style: LcText.small.copyWith(color: p.textSecondary)),
          const SizedBox(height: Lc.s2),
          Row(children: [
            for (var n = 1; n <= 4; n++) ...[
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, Lc.touch)),
                  onPressed: () => _all((_) => Protocol.usePreset(n)),
                  child: Text('$n'),
                ),
              ),
              if (n < 4) const SizedBox(width: Lc.s2),
            ],
          ]),
          const SizedBox(height: Lc.s4),
          Text('Light wave', style: LcText.small.copyWith(color: p.textSecondary)),
          const SizedBox(height: Lc.s2),
          Row(children: [
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: _waveForAll,
                icon: const Icon(Icons.waves_rounded, size: 18),
                label: const Text('Same wave on all'),
              ),
            ),
            const SizedBox(width: Lc.s3),
            OutlinedButton(onPressed: () => _all((_) => Protocol.waveResume()), child: const Text('Resume')),
          ]),
          if (AppScope.of(context).store.aquarium) ...[
          const SizedBox(height: Lc.s2),
          OutlinedButton.icon(
            onPressed: () async {
              final v = await pickFeed(context, title: 'Feeding light on all');
              if (v != null && mounted) _all((_) => Protocol.feed(v.$1, v.$2));
            },
            icon: const Icon(Icons.set_meal_rounded, size: 18),
            label: const Text('Feed all'),
          ),
          ],
          if (_missed.isNotEmpty) ...[
            const SizedBox(height: Lc.s3),
            Text('Not reached: ${_missed.join(', ')}', style: LcText.small.copyWith(color: p.danger)),
          ],
        ],
      ),
    );
  }
}
