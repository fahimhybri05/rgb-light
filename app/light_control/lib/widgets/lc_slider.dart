import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import '../theme/tokens.dart';

/// The tactile slider: a thick track filled with a gradient, a capsule thumb
/// inside it, a tick of haptic feedback every 10 %. Built on [Slider], so it
/// keeps keyboard, screen-reader and focus support.
class LcSlider extends StatefulWidget {
  final String label;
  final double value; // min..max
  final double min, max;
  final List<Color> colors; // track gradient, left to right
  final String Function(double)? format;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;
  final bool enabled;

  const LcSlider({
    super.key,
    required this.label,
    required this.value,
    this.min = 0,
    this.max = 100,
    required this.colors,
    this.format,
    required this.onChanged,
    this.onChangeEnd,
    this.enabled = true,
  });

  @override
  State<LcSlider> createState() => _LcSliderState();
}

class _LcSliderState extends State<LcSlider> {
  int _lastTick = -1;

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final v = widget.value.clamp(widget.min, widget.max);
    final text = widget.format?.call(v) ?? '${v.round()}%';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(widget.label, style: LcText.body.copyWith(color: p.textSecondary))),
            Text(text, style: LcText.number.copyWith(color: p.textPrimary)),
          ],
        ),
        const SizedBox(height: Lc.s2),
        SliderTheme(
          data: SliderThemeData(
            trackHeight: 46,
            trackShape: _GradientTrack(
              widget.enabled ? widget.colors : [p.surfaceHigh, p.surfaceHigh],
              trackBg: p.surfaceHigh,
              borderColor: p.border,
            ),
            thumbShape: _CapsuleThumb(shadowColor: p.bg),
            overlayShape: SliderComponentShape.noOverlay,
            showValueIndicator: ShowValueIndicator.never,
          ),
          child: Slider(
            value: v,
            min: widget.min,
            max: widget.max,
            semanticFormatterCallback: (x) => widget.format?.call(x) ?? '${x.round()} percent',
            onChanged: widget.enabled
                ? (x) {
                    final tick = ((x - widget.min) / (widget.max - widget.min) * 10).floor();
                    if (tick != _lastTick) {
                      _lastTick = tick;
                      HapticFeedback.selectionClick();
                    }
                    widget.onChanged(x);
                  }
                : null,
            onChangeEnd: widget.onChangeEnd,
          ),
        ),
      ],
    );
  }
}

class _GradientTrack extends SliderTrackShape with BaseSliderTrackShape {
  final List<Color> colors;
  final Color trackBg;
  final Color borderColor;
  const _GradientTrack(this.colors, {required this.trackBg, required this.borderColor});

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 0,
  }) {
    final rect = getPreferredRect(parentBox: parentBox, offset: offset, sliderTheme: sliderTheme);
    final rr = RRect.fromRectAndRadius(rect, const Radius.circular(Lc.rControl));
    final canvas = context.canvas;
    canvas.drawRRect(rr, Paint()..color = trackBg);
    canvas.save();
    canvas.clipRRect(rr);
    final active = Rect.fromLTRB(rect.left, rect.top, thumbCenter.dx + 12, rect.bottom);
    canvas.drawRect(
      active,
      Paint()
        ..shader = LinearGradient(colors: colors.length > 1 ? colors : [colors.first, colors.first])
            .createShader(rect),
    );
    canvas.restore();
    canvas.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = borderColor,
    );
  }
}

class _CapsuleThumb extends SliderComponentShape {
  final Color shadowColor;
  const _CapsuleThumb({required this.shadowColor});

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size(24, 46);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final grow = 1 + 0.15 * activationAnimation.value;
    final r = RRect.fromRectAndRadius(
      Rect.fromCenter(center: center, width: 8 * grow, height: 30 * grow),
      const Radius.circular(4),
    );
    context.canvas.drawRRect(r, Paint()..color = shadowColor.withValues(alpha: 0.35));
    context.canvas.drawRRect(r.deflate(1.5), Paint()..color = Colors.white);
  }
}
