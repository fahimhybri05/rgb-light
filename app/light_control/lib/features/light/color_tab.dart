import 'package:material_ui/material_ui.dart';

import '../../ble/light_connection.dart';
import '../../ble/protocol.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/lc_slider.dart';

/// Quick colors, same set as the web page of esp_32.ino.
const kQuickColors = [
  (0xFF0000, 'Red'),
  (0x00FF00, 'Green'),
  (0x0000FF, 'Blue'),
  (0xFFFFFF, 'White'),
  (0xFFFF00, 'Yellow'),
  (0x00FFFF, 'Cyan'),
  (0xFF00FF, 'Magenta'),
  (0xFF6000, 'Orange'),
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
                setState(() => _hue = v);
                _sendColor();
              },
              onChangeEnd: (_) => setState(() => _hue = null),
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
          title: 'Quick colors',
          child: Wrap(
            spacing: Lc.s3,
            runSpacing: Lc.s3,
            children: [
              for (final (rgb, name) in kQuickColors)
                Semantics(
                  button: true,
                  label: name,
                  selected: s?.shownRgb == rgb,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => widget.conn.send(Protocol.setColor(rgb)).catchError((_) {}),
                    child: Container(
                      width: 46,
                      height: 46,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Color(0xFF000000 | rgb),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: s?.shownRgb == rgb ? p.textPrimary : p.border,
                          width: s?.shownRgb == rgb ? 3 : 1,
                        ),
                      ),
                      child: name == 'UV' ? Text('UV', style: LcText.small.copyWith(color: Colors.white, fontWeight: FontWeight.w700)) : null,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
