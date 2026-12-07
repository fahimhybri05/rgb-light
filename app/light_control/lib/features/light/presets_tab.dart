import 'package:material_ui/material_ui.dart';

import '../../ble/light_connection.dart';
import '../../ble/protocol.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/arch_window.dart';
import '../../widgets/common.dart';

/// The light's 4 preset slots, stored on the light itself.
class PresetsTab extends StatelessWidget {
  final LightConnection conn;
  const PresetsTab({super.key, required this.conn});

  Future<void> _save(BuildContext context, int n) async {
    if (!await confirm(context,
        title: 'Save to preset $n?',
        body: 'Preset $n will hold the light\'s current color, brightness and channels. Its scheduled time stays.',
        action: 'Save to preset $n')) {
      return;
    }
    try {
      await conn.send(Protocol.savePreset(n));
      await conn.reloadConfig();
      if (context.mounted) toast(context, 'Saved to preset $n');
    } catch (_) {
      if (context.mounted) toast(context, 'The light did not answer. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = conn.state?.presets ?? const [];
    return ListView(
      padding: const EdgeInsets.all(Lc.s4),
      children: [
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: Lc.s4,
          crossAxisSpacing: Lc.s4,
          childAspectRatio: 0.78,
          children: [
            for (var i = 0; i < p.length; i++)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Semantics(
                      button: true,
                      label: 'Use preset ${i + 1}, ${p[i].bright} percent',
                      child: GestureDetector(
                        onTap: () => conn.send(Protocol.usePreset(i + 1)).catchError((_) {}),
                        onLongPress: () => _save(context, i + 1),
                        child: ArchWindow(
                          color: p[i].color,
                          on: p[i].rgb != 0,
                          brightness: p[i].bright,
                          glow: 0.35,
                          child: Align(
                            alignment: const Alignment(0, 0.75),
                            child: Text('${i + 1}', style: LcText.title.copyWith(color: Lc.onColor(p[i].color))),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: Lc.s2),
                  Row(children: [
                    Expanded(child: Text('${p[i].bright}%', style: LcText.small)),
                    TextButton(onPressed: () => _save(context, i + 1), child: const Text('Save here')),
                  ]),
                ],
              ),
          ],
        ),
        const SizedBox(height: Lc.s3),
        Text('Tap a preset to use it. Using a preset pauses the light wave until midnight.', style: LcText.small),
      ],
    );
  }
}
