import 'package:material_ui/material_ui.dart';

import '../../ble/light_connection.dart';
import '../../ble/protocol.dart';
import '../../core/wave_curve.dart' show hhmm;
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
    final s = conn.state;
    final presets = s?.presets ?? const [];
    final cfgPresets = conn.config?.presets;
    final compact = MediaQuery.sizeOf(context).width < 360;

    return ListView(
      padding: const EdgeInsets.all(Lc.s4),
      children: [
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: Lc.s3,
          crossAxisSpacing: Lc.s3,
          childAspectRatio: compact ? 0.86 : 0.94,
          children: [
            for (var i = 0; i < presets.length; i++)
              () {
                final pr = presets[i];
                final cfg = (cfgPresets != null && i < cfgPresets.length) ? cfgPresets[i] : null;
                final active = s != null && s.on && s.shownRgb == pr.rgb && s.bright == pr.bright;
                final accent = Lc.accentFrom(pr.color, on: pr.rgb != 0, isDark: p.isDark);

                return Semantics(
                  button: true,
                  selected: active,
                  label: 'Use preset ${i + 1}, ${pr.bright} percent',
                  child: GlassCard(
                    padding: EdgeInsets.all(compact ? 10 : Lc.s3),
                    tint: active ? pr.color.withValues(alpha: p.isDark ? 0.14 : 0.18) : null,
                    border: active ? Border.all(color: accent.withValues(alpha: 0.65), width: 1.5) : null,
                    onTap: () => conn.send(Protocol.usePreset(i + 1)).catchError((_) {}),
                    onLongPress: () => _save(context, i + 1),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Text(
                              'Preset ${i + 1}',
                              style: LcText.small.copyWith(
                                color: active ? p.textPrimary : p.textSecondary,
                                fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                                fontSize: 12,
                              ),
                            ),
                            const Spacer(),
                            if (cfg != null && cfg.scheduled)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: p.surfaceHigh,
                                  borderRadius: BorderRadius.circular(Lc.rPill),
                                  border: Border.all(color: p.border),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.schedule_rounded, size: 11, color: p.textSecondary),
                                    const SizedBox(width: 3),
                                    Text(hhmm(cfg.at), style: LcText.small.copyWith(fontSize: 10.5, color: p.textSecondary)),
                                  ],
                                ),
                              ),
                          ],
                        ),
                        Expanded(
                          child: Center(
                            child: LightOrb(
                              color: pr.color,
                              on: pr.rgb != 0,
                              brightness: pr.bright,
                              glow: active ? 0.85 : 0.55,
                              size: compact ? 58 : 68,
                              child: Center(
                                child: Text(
                                  '${i + 1}',
                                  style: LcText.heading.copyWith(color: Lc.onColor(pr.color)),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Row(
                          children: [
                            Text('${pr.bright}%', style: LcText.number.copyWith(color: p.textPrimary, fontSize: 13)),
                            const Spacer(),
                            TextButton(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: Lc.s2),
                                minimumSize: const Size(0, 34),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: () => _save(context, i + 1),
                              child: Text('Save', style: LcText.small.copyWith(color: accent, fontWeight: FontWeight.w700)),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }(),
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
