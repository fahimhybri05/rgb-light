import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ble/light_connection.dart';
import '../../ble/protocol.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/lc_slider.dart';

/// Curated white-temperature presets (mapped to RGB ratios).
const kWhiteSwatches = [
  (0xFF9329, 'Candle', '2000K'),
  (0xFFB86C, 'Warm', '2700K'),
  (0xFFE4CE, 'Soft', '4000K'),
  (0xFFFFFF, 'Daylight', '5500K'),
];

/// Curated atmospheric color swatches (also shared with Wave Studio point colors).
const kQuickColors = [
  (0xFF7A1A, 'Amber'),
  (0xFF4D6D, 'Coral'),
  (0xFF1E26, 'Crimson'),
  (0x1EE67A, 'Emerald'),
  (0x00D8FF, 'Lagoon'),
  (0x2962FF, 'Ocean'),
  (0x8B5CF6, 'Iris'),
  (0xEC38BC, 'Magenta'),
  (0x6A00FF, 'UV'),
];

/// Color as hue + saturation + brightness sliders and quick colors.
class ColorTab extends StatefulWidget {
  final LightConnection conn;
  final Color accent;
  const ColorTab({super.key, required this.conn, required this.accent});

  @override
  State<ColorTab> createState() => _ColorTabState();
}

class _ColorTabState extends State<ColorTab> {
  double? _hue, _sat, _bright;

  HSVColor get _deviceHsv => HSVColor.fromColor(widget.conn.state?.color ?? Colors.white);

  void _sendColor() {
    final c = HSVColor.fromAHSV(1, _hue ?? _deviceHsv.hue, _sat ?? _deviceHsv.saturation, 1).toColor();
    final rgb = c.toARGB32() & 0xFFFFFF;
    final s = widget.conn.state;
    if (s != null) widget.conn.preview(s.copyWith(r: rgb >> 16, g: rgb >> 8 & 0xFF, b: rgb & 0xFF, channels: 7, on: true));
    widget.conn.send(Protocol.setColor(rgb), key: 'color').catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final s = widget.conn.state;
    final hsv = _deviceHsv;
    final hue = _hue ?? hsv.hue;
    final sat = _sat ?? hsv.saturation;
    final pure = HSVColor.fromAHSV(1, hue, 1, 1).toColor();
    final picked = HSVColor.fromAHSV(1, hue, sat, 1).toColor();
    return ListView(
      padding: const EdgeInsets.all(Lc.s4),
      children: [
        Panel(
          child: Column(children: [
            LcSlider(
              label: 'Brightness',
              value: _bright ?? (s?.bright ?? 100).toDouble(),
              colors: [p.surfaceHigh, picked],
              onChanged: (v) {
                setState(() => _bright = v);
                if (s != null) widget.conn.preview(s.copyWith(bright: v.round(), brightNow: v.round(), on: true));
                widget.conn.send(Protocol.setBrightness(v.round()), key: 'bright').catchError((_) {});
              },
              onChangeEnd: (_) => setState(() => _bright = null),
            ),
            if (s?.waveActive ?? false) ...[
              const SizedBox(height: Lc.s2),
              Text('Moving brightness pauses the light wave until midnight.', style: LcText.small.copyWith(color: p.textSecondary)),
            ],
            const SizedBox(height: Lc.s4),
            LcSlider(
              label: 'Hue',
              value: hue,
              max: 359,
              format: (v) => '${v.round()}°',
              colors: const [Color(0xFFFF0000), Color(0xFFFFFF00), Color(0xFF00FF00), Color(0xFF00FFFF), Color(0xFF0000FF), Color(0xFFFF00FF), Color(0xFFFF0000)],
              onChanged: (v) {
                setState(() {
                  _hue = v;
                  // a white light has no hue to turn: give it full color, or the slider does nothing
                  if ((_sat ?? _deviceHsv.saturation) < 0.05) _sat = 1;
                });
                _sendColor();
              },
              onChangeEnd: (_) => setState(() {
                _hue = null;
                _sat = null;
              }),
            ),
            const SizedBox(height: Lc.s4),
            LcSlider(
              label: 'Saturation',
              value: sat * 100,
              colors: [Colors.white, pure],
              onChanged: (v) {
                setState(() => _sat = v / 100);
                _sendColor();
              },
              onChangeEnd: (_) => setState(() => _sat = null),
            ),
          ]),
        ),
        const SizedBox(height: Lc.s4),
        Panel(
          title: 'Whites',
          child: Row(
            children: [
              for (var i = 0; i < kWhiteSwatches.length; i++) ...[
                if (i > 0) const SizedBox(width: Lc.s2),
                Expanded(
                  child: _WhiteChip(
                    rgb: kWhiteSwatches[i].$1,
                    name: kWhiteSwatches[i].$2,
                    kelvin: kWhiteSwatches[i].$3,
                    selected: s?.shownRgb == kWhiteSwatches[i].$1,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      if (s != null) {
                        final rgb = kWhiteSwatches[i].$1;
                        widget.conn.preview(s.copyWith(r: rgb >> 16, g: (rgb >> 8) & 0xFF, b: rgb & 0xFF, channels: 7, on: true));
                      }
                      widget.conn.send(Protocol.setColor(kWhiteSwatches[i].$1)).catchError((_) {});
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: Lc.s4),
        Panel(
          title: 'Atmosphere',
          child: Wrap(
            spacing: Lc.s3,
            runSpacing: Lc.s3,
            children: [
              for (final (rgb, name) in kQuickColors)
                _ColorDot(
                  rgb: rgb,
                  name: name,
                  selected: s?.shownRgb == rgb,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    if (s != null) {
                      widget.conn.preview(s.copyWith(r: rgb >> 16, g: (rgb >> 8) & 0xFF, b: rgb & 0xFF, channels: 7, on: true));
                    }
                    widget.conn.send(Protocol.setColor(rgb)).catchError((_) {});
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _WhiteChip extends StatelessWidget {
  final int rgb;
  final String name;
  final String kelvin;
  final bool selected;
  final VoidCallback onTap;

  const _WhiteChip({
    required this.rgb,
    required this.name,
    required this.kelvin,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final c = Color(0xFF000000 | rgb);
    return Semantics(
      button: true,
      selected: selected,
      label: '$name white, $kelvin',
      child: InkWell(
        borderRadius: BorderRadius.circular(Lc.rControl),
        onTap: onTap,
        child: AnimatedContainer(
          duration: Lc.quick,
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          decoration: BoxDecoration(
            color: selected ? c.withValues(alpha: p.isDark ? 0.22 : 0.34) : p.surfaceHigh,
            borderRadius: BorderRadius.circular(Lc.rControl),
            border: Border.all(color: selected ? p.textPrimary : p.border, width: selected ? 1.5 : 1),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: c,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.black.withValues(alpha: 0.14)),
                ),
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(name, style: LcText.small.copyWith(color: p.textPrimary, fontWeight: FontWeight.w700, fontSize: 12)),
              ),
              Text(kelvin, style: LcText.small.copyWith(color: p.textSecondary, fontSize: 10.5)),
            ],
          ),
        ),
      ),
    );
  }
}

class _ColorDot extends StatelessWidget {
  final int rgb;
  final String name;
  final bool selected;
  final VoidCallback onTap;

  const _ColorDot({
    required this.rgb,
    required this.name,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final c = Color(0xFF000000 | rgb);
    return Semantics(
      button: true,
      label: name,
      selected: selected,
      child: InkWell(
        borderRadius: BorderRadius.circular(Lc.rControl),
        onTap: onTap,
        child: SizedBox(
          width: 58,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: Lc.quick,
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: c,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? p.textPrimary : p.border,
                    width: selected ? 3 : 1,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: c.withValues(alpha: selected ? 0.55 : 0.25),
                      blurRadius: selected ? 12 : 6,
                    ),
                  ],
                ),
                child: name == 'UV' ? Text('UV', style: LcText.small.copyWith(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 11)) : null,
              ),
              const SizedBox(height: 4),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: LcText.small.copyWith(
                  fontSize: 11,
                  color: selected ? p.textPrimary : p.textSecondary,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
