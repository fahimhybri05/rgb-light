import 'package:material_ui/material_ui.dart';

import '../core/wave_curve.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';

/// The daylight curve: 24 hourly points, drag to reshape. Draws exactly the
/// curve the firmware follows ([WaveCurve]).
class WaveChart extends StatefulWidget {
  final List<int> hours;
  final Color accent;
  final void Function(int hour, int value) onSet;
  final VoidCallback? onEnd;

  const WaveChart({super.key, required this.hours, required this.accent, required this.onSet, this.onEnd});

  @override
  State<WaveChart> createState() => _WaveChartState();
}

class _WaveChartState extends State<WaveChart> {
  (int, int)? _touch;

  void _hit(Offset p, Size s) {
    final h = WaveCurve.hit(p, s);
    setState(() => _touch = h);
    widget.onSet(h.$1, h.$2);
  }

  @override
  Widget build(BuildContext context) {
    final pal = Lc.of(context);
    final now = DateTime.now();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 22,
          child: Text(
            _touch == null ? 'Drag the curve to set each hour' : '${hhmm(_touch!.$1 * 60)} at ${_touch!.$2}%',
            style: LcText.small.copyWith(color: _touch == null ? pal.textSecondary : pal.textPrimary),
          ),
        ),
        LayoutBuilder(builder: (context, c) {
          final size = Size(c.maxWidth, 150);
          return Semantics(
            label: 'Daylight curve chart. Use the hour fields below to set exact values.',
            child: GestureDetector(
              onPanDown: (d) => _hit(d.localPosition, size),
              onPanUpdate: (d) => _hit(d.localPosition, size),
              onPanEnd: (_) {
                setState(() => _touch = null);
                widget.onEnd?.call();
              },
              onTapUp: (_) {
                setState(() => _touch = null);
                widget.onEnd?.call();
              },
              child: CustomPaint(
                size: size,
                painter: _WavePainter(widget.hours, widget.accent, (now.hour * 60 + now.minute) / 1440, pal),
              ),
            ),
          );
        }),
        const SizedBox(height: Lc.s1),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [for (final h in ['00', '06', '12', '18', '24']) Text(h, style: LcText.small.copyWith(color: pal.textSecondary))],
        ),
      ],
    );
  }
}

class _WavePainter extends CustomPainter {
  final List<int> hours;
  final Color accent;
  final double now; // 0..1 of the day
  final LcPalette pal;

  _WavePainter(this.hours, this.accent, this.now, this.pal);

  @override
  void paint(Canvas canvas, Size size) {
    final bg = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(Lc.rControl));
    canvas.drawRRect(bg, Paint()..color = pal.surface);
    canvas.save();
    canvas.clipRRect(bg);
    final grid = Paint()
      ..color = pal.border
      ..strokeWidth = 1;
    for (var i = 1; i < 4; i++) {
      final x = size.width * i / 4;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    canvas.drawLine(Offset(0, size.height / 2), Offset(size.width, size.height / 2), grid);

    final curve = WaveCurve(hours).path(size);
    final area = Path.from(curve)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [accent.withValues(alpha: 0.45), accent.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      curve,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round
        ..color = accent,
    );
    // Now
    final x = size.width * now;
    final dash = Paint()
      ..color = Lc.moon.withValues(alpha: 0.7)
      ..strokeWidth = 1.5;
    for (double y = 0; y < size.height; y += 7) {
      canvas.drawLine(Offset(x, y), Offset(x, y + 3.5), dash);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WavePainter o) => o.hours != hours || o.accent != accent || o.now != now;
}
