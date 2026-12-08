import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../ble/light_connection.dart';
import '../../ble/protocol.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/light_orb.dart';
import 'color_tab.dart';
import 'device_tab.dart';
import 'mix_tab.dart';
import 'presets_tab.dart';
import 'schedule_tab.dart';
import 'wave_tab.dart';

/// One light: ambient color bleed, interactive Hue Ring + Hero Orb, and a
/// frosted segmented deck at the bottom.
class LightScreen extends StatefulWidget {
  final String lightId;
  final int initialTab;
  const LightScreen({super.key, required this.lightId, this.initialTab = 0});

  @override
  State<LightScreen> createState() => _LightScreenState();
}

class _LightScreenState extends State<LightScreen> {
  StreamSubscription<String>? _errSub;
  LightConnection? _conn;
  late int _tab = widget.initialTab.clamp(0, 4);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final c = AppScope.of(context).lights.of(widget.lightId);
    if (c != _conn) {
      _errSub?.cancel();
      _conn = c;
      _errSub = c.errors.listen((m) {
        if (mounted) toast(context, m);
      });
    }
  }

  @override
  void dispose() {
    _errSub?.cancel();
    super.dispose();
  }

  static const _sections = [
    (Icons.palette_outlined, 'Color'),
    (Icons.tune_rounded, 'Mix'),
    (Icons.bookmarks_outlined, 'Presets'),
    (Icons.schedule_rounded, 'Routines'),
    (Icons.memory_rounded, 'Device'),
  ];

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final scope = AppScope.of(context);
    final conn = _conn!;
    return ListenableBuilder(
      listenable: Listenable.merge([conn, scope.store]),
      builder: (context, _) {
        final light = scope.store.lightById(widget.lightId);
        if (light == null) return const Scaffold();
        final s = conn.state;
        final online = conn.isOnline;
        final on = online && (s?.on ?? false);
        final shown = s?.shownColor ?? light.lastColor;
        final accent = Lc.accentFrom(shown, on: on, isDark: p.isDark);

        return Scaffold(
          extendBodyBehindAppBar: true,
          appBar: AppBar(
            title: Text(light.name, style: LcText.heading.copyWith(color: p.textPrimary)),
            actions: [
              if (online)
                Padding(
                  padding: const EdgeInsets.only(right: Lc.s3),
                  child: TactilePress(
                    onTap: () {
                      HapticFeedback.lightImpact();
                      conn.send(Protocol.setPower(!on)).catchError((_) {});
                    },
                    child: Container(
                      height: 40,
                      padding: const EdgeInsets.symmetric(horizontal: Lc.s3),
                      decoration: BoxDecoration(
                        color: on ? p.textPrimary : p.surfaceHigh,
                        borderRadius: BorderRadius.circular(Lc.rPill),
                        border: Border.all(color: p.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.power_settings_new_rounded, size: 18, color: on ? p.bg : p.textPrimary),
                          const SizedBox(width: Lc.s1),
                          Text(on ? 'On' : 'Off', style: LcText.small.copyWith(color: on ? p.bg : p.textPrimary, fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          body: Stack(
            children: [
              AmbientBleed(colors: on ? [shown] : [], intensity: on ? 1.15 : 0.4),
              SafeArea(
                bottom: false,
                child: Column(
                  children: [
                    _Hero(lightId: widget.lightId, conn: conn, fallback: light.lastColor, accent: accent),
                    Expanded(
                      child: !online
                          ? _Offline(conn: conn)
                          : conn.needsAppUpdate
                              ? const EmptyState(
                                  title: 'Update Light Control',
                                  body: 'This light runs newer firmware than this app understands. Update the app to control it.')
                              : IndexedStack(
                                  index: _tab,
                                  children: [
                                    ColorTab(conn: conn, accent: accent),
                                    MixTab(conn: conn),
                                    PresetsTab(conn: conn),
                                    _RoutinesDeck(conn: conn, accent: accent),
                                    DeviceTab(conn: conn, lightId: widget.lightId),
                                  ],
                                ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          bottomNavigationBar: online && !conn.needsAppUpdate
              ? SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(Lc.s3, Lc.s2, Lc.s3, Lc.s3),
                    child: Container(
                      height: 60,
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: p.surfaceSolid.withValues(alpha: p.isDark ? 0.9 : 0.94),
                        borderRadius: BorderRadius.circular(Lc.rPill),
                        border: Border.all(color: p.border),
                      ),
                      child: Row(
                        children: [
                          for (var i = 0; i < _sections.length; i++)
                            Expanded(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _tab = i);
                                },
                                child: AnimatedContainer(
                                  duration: Lc.quick,
                                  curve: Lc.curve,
                                  decoration: BoxDecoration(
                                    color: _tab == i ? accent.withValues(alpha: p.isDark ? 0.22 : 0.16) : Colors.transparent,
                                    borderRadius: BorderRadius.circular(Lc.rPill),
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(_sections[i].$1, size: 19, color: _tab == i ? accent : p.textSecondary),
                                      const SizedBox(height: 2),
                                      Text(
                                        _sections[i].$2,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontFamily: Lc.body,
                                          fontSize: 10.5,
                                          fontWeight: _tab == i ? FontWeight.w700 : FontWeight.w400,
                                          color: _tab == i ? p.textPrimary : p.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                )
              : null,
        );
      },
    );
  }
}

class _RoutinesDeck extends StatefulWidget {
  final LightConnection conn;
  final Color accent;
  const _RoutinesDeck({required this.conn, required this.accent});

  @override
  State<_RoutinesDeck> createState() => _RoutinesDeckState();
}

class _RoutinesDeckState extends State<_RoutinesDeck> {
  int _sub = 0;

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Lc.s4, Lc.s1, Lc.s4, Lc.s2),
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(Lc.rPill),
              border: Border.all(color: p.border),
            ),
            child: Row(
              children: [
                for (final (i, label) in [(0, 'Schedule'), (1, 'Daylight wave')])
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => _sub = i),
                      child: AnimatedContainer(
                        duration: Lc.quick,
                        padding: const EdgeInsets.symmetric(vertical: Lc.s2),
                        decoration: BoxDecoration(
                          color: _sub == i ? widget.accent.withValues(alpha: 0.22) : Colors.transparent,
                          borderRadius: BorderRadius.circular(Lc.rPill),
                        ),
                        child: Text(
                          label,
                          textAlign: TextAlign.center,
                          style: LcText.small.copyWith(
                            fontWeight: _sub == i ? FontWeight.w700 : FontWeight.w400,
                            color: _sub == i ? p.textPrimary : p.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Expanded(
          child: _sub == 0
              ? ScheduleTab(conn: widget.conn, accent: widget.accent)
              : WaveTab(conn: widget.conn, accent: widget.accent),
        ),
      ],
    );
  }
}

/// Interactive Hue Ring + Hero Orb + animated brightness readout.
class _Hero extends StatefulWidget {
  final String lightId;
  final LightConnection conn;
  final Color fallback;
  final Color accent;

  const _Hero({
    required this.lightId,
    required this.conn,
    required this.fallback,
    required this.accent,
  });

  @override
  State<_Hero> createState() => _HeroState();
}

class _HeroState extends State<_Hero> {
  double? _dragHue;

  void _updateHue(Offset local, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final angle = math.atan2(local.dy - center.dy, local.dx - center.dx);
    final deg = ((angle * 180 / math.pi) + 360) % 360;
    setState(() => _dragHue = deg);
    final s = widget.conn.state;
    final hsv = HSVColor.fromColor(s?.color ?? widget.fallback);
    final sat = hsv.saturation < 0.15 ? 1.0 : hsv.saturation;
    final c = HSVColor.fromAHSV(1, deg, sat, 1).toColor();
    final rgb = c.toARGB32() & 0xFFFFFF;
    if (s != null) {
      widget.conn.preview(s.copyWith(r: rgb >> 16, g: (rgb >> 8) & 0xFF, b: rgb & 0xFF, channels: 7, on: true));
    }
    widget.conn.send(Protocol.setColor(rgb), key: 'color').catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final s = widget.conn.state;
    final online = widget.conn.isOnline;
    final on = online && (s?.on ?? false);
    final color = s?.shownColor ?? widget.fallback;
    final hue = _dragHue ?? HSVColor.fromColor(s?.color ?? widget.fallback).hue;

    final status = !online
        ? statusText(widget.conn.status)
        : s == null
            ? ''
            : !s.on
                ? 'Off'
                : s.identifying
                    ? 'Blinking so you can find it'
                    : s.waveActive
                        ? 'Following daylight wave'
                        : s.waveHeld
                            ? 'Wave paused until midnight'
                            : 'On';

    return Padding(
      padding: const EdgeInsets.fromLTRB(Lc.s4, Lc.s1, Lc.s4, Lc.s2),
      child: Row(
        children: [
          SizedBox(
            width: 152,
            height: 152,
            child: GestureDetector(
              onPanDown: online ? (d) => _updateHue(d.localPosition, const Size(152, 152)) : null,
              onPanUpdate: online ? (d) => _updateHue(d.localPosition, const Size(152, 152)) : null,
              onPanEnd: (_) => setState(() => _dragHue = null),
              onPanCancel: () => setState(() => _dragHue = null),
              child: CustomPaint(
                painter: _HueRingPainter(hue: hue, active: online, borderColor: p.border),
                child: Center(
                  child: LightOrb(
                    heroTag: 'orb-${widget.lightId}',
                    color: color,
                    on: on,
                    brightness: s?.brightNow ?? 100,
                    glow: 0.9,
                    size: 102,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: Lc.s4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TweenAnimationBuilder<int>(
                  tween: IntTween(end: on ? (s?.brightNow ?? 0) : 0),
                  duration: Lc.settle,
                  curve: Lc.curve,
                  builder: (context, val, _) => Semantics(
                    label: 'Brightness $val percent',
                    child: ExcludeSemantics(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text('$val', style: LcText.hero.copyWith(color: on ? p.textPrimary : p.textSecondary)),
                          const SizedBox(width: 2),
                          Text('%', style: LcText.heading.copyWith(color: p.textSecondary)),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: Lc.s2),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: Lc.s3, vertical: Lc.s1),
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: BorderRadius.circular(Lc.rPill),
                    border: Border.all(color: p.border),
                  ),
                  child: Text(
                    status,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: LcText.small.copyWith(color: on ? p.textPrimary : p.textSecondary),
                  ),
                ),
                if (online) ...[
                  const SizedBox(height: Lc.s2),
                  Text('Drag ring to shift hue', style: LcText.small.copyWith(fontSize: 11.5, color: p.textSecondary)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HueRingPainter extends CustomPainter {
  final double hue;
  final bool active;
  final Color borderColor;

  const _HueRingPainter({required this.hue, required this.active, required this.borderColor});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 9;
    final rect = Rect.fromCircle(center: center, radius: r);
    const sweep = SweepGradient(
      colors: [
        Color(0xFFFF0000),
        Color(0xFFFFFF00),
        Color(0xFF00FF00),
        Color(0xFF00FFFF),
        Color(0xFF0000FF),
        Color(0xFFFF00FF),
        Color(0xFFFF0000),
      ],
    );
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..shader = active ? sweep.createShader(rect) : null
        ..color = active ? Colors.white : borderColor,
    );
    if (active) {
      final rad = hue * math.pi / 180;
      final knob = Offset(center.dx + r * math.cos(rad), center.dy + r * math.sin(rad));
      canvas.drawCircle(knob, 8, Paint()..color = Colors.white);
      canvas.drawCircle(
        knob,
        8,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = HSVColor.fromAHSV(1, hue, 1, 1).toColor(),
      );
    }
  }

  @override
  bool shouldRepaint(_HueRingPainter o) => o.hue != hue || o.active != active || o.borderColor != borderColor;
}

class _Offline extends StatelessWidget {
  final LightConnection conn;
  const _Offline({required this.conn});

  @override
  Widget build(BuildContext context) {
    final busy = conn.status != LinkStatus.offline;
    return EmptyState(
      title: busy ? statusText(conn.status) : 'Out of reach',
      body: busy
          ? 'Keep the light close. Your phone may ask for its PIN.'
          : (conn.problem ?? 'Check the light has power and is within a few meters.'),
      action: busy ? null : 'Connect',
      onAction: () async {
        try {
          await AppScope.of(context).lights.retryNow(conn.id);
        } catch (_) {
          if (context.mounted) toast(context, conn.problem ?? 'Could not connect.');
        }
      },
    );
  }
}
