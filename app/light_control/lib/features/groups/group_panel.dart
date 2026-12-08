import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../ble/protocol.dart';
import '../../models/home_models.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/lc_slider.dart';
import 'group_editor.dart';

/// Control a whole group: power, brightness, color, presets. Each command goes
/// to every member in parallel; members out of reach are listed by name.
class GroupPanel extends StatefulWidget {
  final LightGroup group;
  const GroupPanel({super.key, required this.group});

  @override
  State<GroupPanel> createState() => _GroupPanelState();
}

class _GroupPanelState extends State<GroupPanel> {
  double? _bright;
  List<String> _missed = [];

  static const _swatches = [0xFFD9A8, 0xFF963C, 0xFF0000, 0x00FF00, 0x0000FF, 0xFF00FF, 0x00FFFF, 0x6A00FF];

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
          if (_missed.isNotEmpty) ...[
            const SizedBox(height: Lc.s3),
            Text('Not reached: ${_missed.join(', ')}', style: LcText.small.copyWith(color: p.danger)),
          ],
        ],
      ),
    );
  }
}
