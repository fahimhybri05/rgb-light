import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/wave_curve.dart';
import '../models/wave_program.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';

/// The wave as the light follows it ([WaveCurve]): curve, points, color band,
/// pulse windows, sunrise and sunset, and a "now" marker. Points anchored to
/// the sun sit at today's time for [sun] and wear a ring.
///
/// Interactive mode: pinch to zoom (down to [minSpan] seconds across), drag the
/// background to pan, drag a point to move it in time and brightness, tap a
/// point to select it, double-tap the background to add a point there.
class WaveChart extends StatefulWidget {
  final WaveProgram wave;
  final int ownRgb; // the light's own color, for points without one
  final Color accent;
  final SunTimes sun;
  final int? selected;
  final double? nowSec;
  final double? playSec; // play-head of "Play the day"
  final bool interactive;
  final ValueChanged<int?>? onSelect;
  final void Function(int index, int t, int br)? onMove;
  final VoidCallback? onMoveEnd;
  final void Function(int t, int br)? onAdd;
  final void Function(double from, double to)? onRange;

  const WaveChart({
    super.key,
    required this.wave,
    required this.ownRgb,
    required this.accent,
    this.sun = SunTimes.fallback,
    this.selected,
    this.nowSec,
    this.playSec,
    this.interactive = true,
    this.onSelect,
    this.onMove,
    this.onMoveEnd,
    this.onAdd,
    this.onRange,
  });

  static const minSpan = 120.0; // 2 minutes across at most zoom
  static const day = 86400.0;

  @override
  State<WaveChart> createState() => WaveChartState();
}

class WaveChartState extends State<WaveChart> {
  double _from = 0, _to = WaveChart.day;
  bool _dragPoint = false;
  double _startSpan = WaveChart.day, _focusSec = 0;
  Size _size = Size.zero;

  static const _left = 34.0, _bottom = 24.0, _top = 14.0, _right = 12.0;

  double get from => _from;
  double get to => _to;
  double get span => _to - _from;

  Rect get _plot => Rect.fromLTRB(_left, _top, _size.width - _right, _size.height - _bottom);

  double _secAt(double dx) => _from + (dx - _plot.left) / _plot.width * span;
  double _xOf(double sec) => _plot.left + (sec - _from) / span * _plot.width;
  double _brAt(double dy) => ((_plot.bottom - dy) / _plot.height * 100).clamp(0, 100).toDouble();
  double _yOf(double br) => _plot.bottom - br / 100 * _plot.height;

  /// Show [from]..[to] seconds (kept inside the day, at least [WaveChart.minSpan]).
  void showRange(double from, double to) {
    final s = (to - from).clamp(WaveChart.minSpan, WaveChart.day).toDouble();
    final f = from.clamp(0, WaveChart.day - s).toDouble();
    if (f == _from && f + s == _to) return;
    setState(() {
      _from = f;
      _to = f + s;
    });
    widget.onRange?.call(_from, _to);
  }

  void zoom(double factor, {double? around}) {
    final c = around ?? (_from + _to) / 2;
    final s = (span / factor).clamp(WaveChart.minSpan, WaveChart.day).toDouble();
    final rel = (c - _from) / span;
    showRange(c - rel * s, c - rel * s + s);
  }

  void fitDay() => showRange(0, WaveChart.day);

  /// Bring second [sec] into view, keeping the zoom.
  void reveal(double sec) {
    if (sec >= _from && sec <= _to) return;
    showRange(sec - span / 2, sec + span / 2);
  }

  int? _hitPoint(Offset p) {
    final pts = widget.wave.points;
    int? best;
    var bestD = 28.0;
    for (var i = 0; i < pts.length; i++) {
      final d = (Offset(_xOf(pts[i].timeOn(widget.sun).toDouble()), _yOf(pts[i].br.toDouble())) - p).distance;
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    return best;
  }

  /// Seconds a dragged point snaps to, by zoom: whole seconds when zoomed in far.
  int get _snap {
    final perPx = span / _plot.width;
    if (perPx < 2) return 1;
    if (perPx < 20) return 15;
    if (perPx < 90) return 60;
    return 300;
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    return LayoutBuilder(builder: (context, c) {
      _size = Size(c.maxWidth, c.maxHeight);
      final chart = CustomPaint(
        size: _size,
        painter: _WavePainter(
          wave: widget.wave,
          own: widget.ownRgb,
          accent: widget.accent,
          sun: widget.sun,
          palette: p,
          from: _from,
          to: _to,
          plot: _plot,
          selected: widget.selected,
          nowSec: widget.nowSec,
          playSec: widget.playSec,
        ),
      );
      if (!widget.interactive) return chart;
      return Semantics(
        label: 'Wave chart. Pinch to zoom, double-tap to add a point, drag a point to move it.',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => widget.onSelect?.call(_hitPoint(d.localPosition)),
          onDoubleTapDown: (d) {
            if (_hitPoint(d.localPosition) != null || !_plot.contains(d.localPosition)) return;
            final t = (_secAt(d.localPosition.dx) / _snap).round() * _snap;
            HapticFeedback.mediumImpact();
            widget.onAdd?.call(t.clamp(0, 86399), _brAt(d.localPosition.dy).round());
          },
          onScaleStart: (d) {
            _startSpan = span;
            _focusSec = _secAt(d.localFocalPoint.dx);
            final hit = d.pointerCount == 1 ? _hitPoint(d.localFocalPoint) : null;
            _dragPoint = hit != null;
            if (hit != null) {
              if (hit != widget.selected) widget.onSelect?.call(hit);
              HapticFeedback.selectionClick();
            }
          },
          onScaleUpdate: (d) {
            if (_dragPoint && d.pointerCount == 1 && widget.selected != null) {
              final sec = _secAt(d.localFocalPoint.dx).clamp(0, 86399).toDouble();
              final t = ((sec / _snap).round() * _snap).clamp(0, 86399);
              widget.onMove?.call(widget.selected!, t, _brAt(d.localFocalPoint.dy).round());
              return;
            }
            _dragPoint = false;
            // pan and pinch-zoom: the second under the fingers stays under them
            final s = (_startSpan / d.horizontalScale).clamp(WaveChart.minSpan, WaveChart.day).toDouble();
            final rel = (d.localFocalPoint.dx - _plot.left) / _plot.width;
            showRange(_focusSec - rel * s, _focusSec - rel * s + s);
          },
          onScaleEnd: (_) {
            if (_dragPoint) widget.onMoveEnd?.call();
            _dragPoint = false;
          },
          child: chart,
        ),
      );
    });
  }
}

class _WavePainter extends CustomPainter {
  final WaveProgram wave;
  final int own;
  final Color accent;
  final SunTimes sun;
  final LcPalette palette;
  final double from, to;
  final Rect plot;
  final int? selected;
  final double? nowSec, playSec;

  _WavePainter({
    required this.wave,
    required this.own,
    required this.accent,
    required this.sun,
    required this.palette,
    required this.from,
    required this.to,
    required this.plot,
    required this.selected,
    required this.nowSec,
    required this.playSec,
  });

  double x(double sec) => plot.left + (sec - from) / (to - from) * plot.width;
  double y(double br) => plot.bottom - br / 100 * plot.height;

  static const _steps = [1, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200, 10800, 21600];

  @override
  void paint(Canvas canvas, Size size) {
    final p = palette;
    final grid = Paint()
      ..color = p.border
      ..strokeWidth = 1;
    final label = LcText.small.copyWith(fontSize: 10.5, color: p.textSecondary, height: 1);

    void text(String s, Offset at, {bool center = false, bool right = false}) {
      final tp = TextPainter(text: TextSpan(text: s, style: label), textDirection: TextDirection.ltr)..layout();
      var o = at;
      if (center) o = o.translate(-tp.width / 2, 0);
      if (right) o = o.translate(-tp.width, -tp.height / 2);
      tp.paint(canvas, o);
    }

    // brightness grid
    for (final v in [0, 25, 50, 75, 100]) {
      canvas.drawLine(Offset(plot.left, y(v.toDouble())), Offset(plot.right, y(v.toDouble())), grid);
      text('$v', Offset(plot.left - 6, y(v.toDouble())), right: true);
    }

    // time ticks: the first step that gives at most 6 labels
    final span = to - from;
    final step = _steps.firstWhere((s) => span / s <= 6, orElse: () => 21600);
    final tick = Paint()
      ..color = p.border.withValues(alpha: 0.5)
      ..strokeWidth = 1;
    for (var t = (from / step).ceil() * step; t <= to; t += step) {
      final xx = x(t.toDouble());
      canvas.drawLine(Offset(xx, plot.top), Offset(xx, plot.bottom), tick);
      text(hhmmss(t % 86400, short: step >= 60, compact: true), Offset(xx, plot.bottom + 7), center: true);
    }

    canvas.save();
    canvas.clipRect(plot.inflate(1));

    // pulse windows: shaded bands
    final band = Paint()..color = accent.withValues(alpha: 0.13);
    for (final u in wave.pulses.where((u) => u.on)) {
      void draw(double a, double b) => canvas.drawRect(Rect.fromLTRB(x(a), plot.top, x(b), plot.bottom), band);
      if (u.allDay) {
        draw(0, 86400);
      } else if (u.start < u.end) {
        draw(u.start.toDouble(), u.end.toDouble());
      } else {
        draw(u.start.toDouble(), 86400);
        draw(0, u.end.toDouble());
      }
    }

    // sunrise and sunset, when points follow the sun
    if (wave.usesSun) {
      final sunPaint = Paint()
        ..color = const Color(0xFFFFC46B).withValues(alpha: 0.55)
        ..strokeWidth = 1.2;
      for (final t in [sun.rise, sun.set]) {
        final xx = x(t.toDouble());
        for (var yy = plot.top; yy < plot.bottom; yy += 7) {
          canvas.drawLine(Offset(xx, yy), Offset(xx, math.min(yy + 3.5, plot.bottom)), sunPaint);
        }
      }
    }

    if (wave.points.isNotEmpty) {
      final curve = WaveCurve(wave.points, sun);
      final line = curve.path(plot.size, from: from, to: to).shift(plot.topLeft);
      final active = wave.curveOn || wave.colorOn;

      // fill: the curve's own colors when colors are on, else the accent
      final area = Path.from(line)
        ..lineTo(plot.right, plot.bottom)
        ..lineTo(plot.left, plot.bottom)
        ..close();
      final Gradient g;
      if (wave.colorOn) {
        const n = 48;
        g = LinearGradient(colors: [
          for (var i = 0; i <= n; i++)
            rgbColor(curve.colorAt((from + span * i / n) % 86400, own)!).withValues(alpha: active ? 0.55 : 0.2),
        ]);
      } else {
        g = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [accent.withValues(alpha: active ? 0.45 : 0.15), accent.withValues(alpha: 0.02)],
        );
      }
      canvas.drawPath(area, Paint()..shader = g.createShader(plot));
      canvas.drawPath(
        line,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeJoin = StrokeJoin.round
          ..color = active ? p.textPrimary.withValues(alpha: 0.9) : p.textSecondary.withValues(alpha: 0.5),
      );

      // markers: now (live) and the play-head
      for (final (sec, color) in [(nowSec, p.textPrimary), (playSec, accent)]) {
        if (sec == null || sec < from || sec > to) continue;
        final xx = x(sec);
        canvas.drawLine(
            Offset(xx, plot.top),
            Offset(xx, plot.bottom),
            Paint()
              ..color = color.withValues(alpha: 0.7)
              ..strokeWidth = 1.5);
        canvas.drawCircle(Offset(xx, y(curve.at(sec % 86400)!)), 5, Paint()..color = color);
      }

      // points
      for (var i = 0; i < wave.points.length; i++) {
        final pt = wave.points[i];
        final c = Offset(x(pt.timeOn(sun).toDouble()), y(pt.br.toDouble()));
        if (c.dx < plot.left - 12 || c.dx > plot.right + 12) continue;
        final sel = i == selected;
        if (sel) canvas.drawCircle(c, 17, Paint()..color = accent.withValues(alpha: 0.25));
        canvas.drawCircle(c, sel ? 10.5 : 7.5, Paint()..color = p.bg);
        canvas.drawCircle(c, sel ? 8 : 5.5, Paint()..color = rgbColor(pt.rgb ?? own));
        canvas.drawCircle(
            c,
            sel ? 8 : 5.5,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = sel ? 2.5 : 1.5
              ..color = sel ? p.textPrimary : p.textPrimary.withValues(alpha: 0.6));
        if (pt.onSun) {
          canvas.drawCircle(
              c,
              sel ? 12.5 : 9.5,
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.4
                ..color = const Color(0xFFFFC46B));
        }
      }
    }
    canvas.restore();

    // color band under the plot: the light's color across the view
    if (wave.colorOn && wave.points.isNotEmpty) {
      final curve = WaveCurve(wave.points, sun);
      const n = 64;
      final r = Rect.fromLTWH(plot.left, plot.bottom + 1, plot.width, 3);
      canvas.drawRect(
        r,
        Paint()
          ..shader = LinearGradient(colors: [
            for (var i = 0; i <= n; i++) rgbColor(curve.colorAt((from + span * i / n) % 86400, own)!),
          ]).createShader(r),
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter o) =>
      o.wave != wave ||
      o.own != own ||
      o.accent != accent ||
      o.sun != sun ||
      o.palette != palette ||
      o.from != from ||
      o.to != to ||
      o.plot != plot ||
      o.selected != selected ||
      o.nowSec != nowSec ||
      o.playSec != playSec;
}

/// Small read-only wave for summaries and template cards.
class WaveMini extends StatelessWidget {
  final WaveProgram wave;
  final int ownRgb;
  final Color accent;
  final double? nowSec;
  final SunTimes sun;

  const WaveMini({
    super.key,
    required this.wave,
    required this.ownRgb,
    required this.accent,
    this.nowSec,
    this.sun = SunTimes.fallback,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(painter: _MiniPainter(wave, ownRgb, accent, Lc.of(context), nowSec, sun), size: Size.infinite);
  }
}

class _MiniPainter extends CustomPainter {
  final WaveProgram wave;
  final int own;
  final Color accent;
  final LcPalette p;
  final double? now;
  final SunTimes sun;
  _MiniPainter(this.wave, this.own, this.accent, this.p, this.now, this.sun);

  @override
  void paint(Canvas canvas, Size size) {
    if (wave.points.isEmpty) return;
    final curve = WaveCurve(wave.points, sun);
    final line = curve.path(size, pad: 2);
    final area = Path.from(line)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    final rect = Offset.zero & size;
    final Gradient g = wave.colorOn
        ? LinearGradient(colors: [
            for (var i = 0; i <= 24; i++) rgbColor(curve.colorAt(i * 3600.0 % 86400, own)!).withValues(alpha: 0.6),
          ])
        : LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [accent.withValues(alpha: 0.5), accent.withValues(alpha: 0.03)],
          );
    canvas.drawPath(area, Paint()..shader = g.createShader(rect));
    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = p.textPrimary.withValues(alpha: 0.85),
    );
    if (now != null) {
      final x = now! / 86400 * size.width;
      canvas.drawCircle(Offset(x, 2 + (size.height - 4) * (1 - curve.at(now!)! / 100)), 3.5, Paint()..color = p.textPrimary);
    }
  }

  @override
  bool shouldRepaint(_MiniPainter o) =>
      o.wave != wave || o.own != own || o.accent != accent || o.now != now || o.p != p || o.sun != sun;
}

/// The middle of the longest stretch without points: where "Add point" puts one.
int largestGapMid(List<WavePoint> points, [SunTimes sun = SunTimes.fallback]) {
  final pts = WaveProgram.resolve(points, sun);
  if (pts.isEmpty) return 12 * 3600;
  if (pts.length == 1) return (pts[0].t + 43200) % 86400;
  var best = 0, at = 0;
  for (var i = 0; i < pts.length; i++) {
    final a = pts[i].t, b = i + 1 < pts.length ? pts[i + 1].t : pts[0].t + 86400;
    if (b - a > best) {
      best = b - a;
      at = (a + (b - a) ~/ 2) % 86400;
    }
  }
  return at;
}
