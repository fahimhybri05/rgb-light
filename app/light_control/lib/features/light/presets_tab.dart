import 'package:material_ui/material_ui.dart';

import '../../ble/light_connection.dart';
import '../../ble/protocol.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/light_orb.dart';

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
    final p = Lc.of(context);
    final presets = conn.state?.presets ?? const [];
    return ListView(
      padding: const EdgeInsets.all(Lc.s4),
      children: [
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: Lc.s3,
          crossAxisSpacing: Lc.s3,
          childAspectRatio: 0.92,
          children: [
            for (var i = 0; i < presets.length; i++)
              Semantics(
                button: true,
                label: 'Use preset ${i + 1}, ${presets[i].bright} percent',
                child: GlassCard(
                  padding: const EdgeInsets.all(Lc.s3),
                  onTap: () => conn.send(Protocol.usePreset(i + 1)).catchError((_) {}),
                  onLongPress: () => _save(context, i + 1),
                  child: Column(
                    children: [
                      Expanded(
                        child: Center(
                          child: LightOrb(
                            color: presets[i].color,
                            on: presets[i].rgb != 0,
                            brightness: presets[i].bright,
                            glow: 0.6,
                            size: 72,
                            child: Center(
                              child: Text(
                                '${i + 1}',
                                style: LcText.heading.copyWith(color: Lc.onColor(presets[i].color)),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: Lc.s2),
                      Row(
                        children: [
                          Text('${presets[i].bright}%', style: LcText.small.copyWith(color: p.textSecondary)),
                          const Spacer(),
                          TextButton(
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: Lc.s2),
                              minimumSize: const Size(0, 36),
                            ),
                            onPressed: () => _save(context, i + 1),
                            child: const Text('Save'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: Lc.s3),
        Text(
          'Tap a preset to use it, or long-press to overwrite. Using a preset pauses the light wave until midnight.',
          style: LcText.small.copyWith(color: p.textSecondary),
        ),
      ],
    );
  }
}
