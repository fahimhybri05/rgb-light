import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../ble/light_connection.dart';
import '../../ble/protocol.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/lc_logo.dart';
import '../../widgets/light_orb.dart';
import 'color_tab.dart';
import 'device_tab.dart';
import 'feed_sheet.dart';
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

class _LightScreenState extends State<LightScreen> with SingleTickerProviderStateMixin {
  StreamSubscription<String>? _errSub;
  LightConnection? _conn;
  late int _tab = widget.initialTab.clamp(0, 4);
  // Set once the tabs have been shown. From then on a short connection drop
  // hides them instead of throwing them away, so unsaved edits (such as a
  // schedule) are still there when the light comes back.
  bool _tabsShown = false;
  late final AnimationController _tabAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
    value: 1.0,
  );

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
    _tabAnim.dispose();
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
        // Just forgotten: the screen is closing. Keep a back button and a
        // short note instead of a blank page during the animation.
        if (light == null) {
          return Scaffold(
            appBar: AppBar(),
            body: const EmptyState(
              icon: Icons.link_off_rounded,
              title: 'Light removed',
              body: 'This light is no longer in the app.',
            ),
          );
        }
        final s = conn.state;
        final online = conn.isOnline;
        final on = online && (s?.on ?? false);
        final shown = s?.shownColor ?? light.lastColor;
        final accent = Lc.accentFrom(shown, on: on, isDark: p.isDark);

        final size = MediaQuery.sizeOf(context);
        final phoneLandscape = size.width > size.height && size.height < 520;
        final compact = size.width < 360;

        Widget contentArea() {
          if (online && conn.needsAppUpdate) {
            return const EmptyState(
              icon: Icons.system_update_rounded,
              title: 'Update Light Control',
              body: 'This light runs newer firmware than this app understands. Update the app to control it.',
            );
          }
          if (online) _tabsShown = true;
          if (!_tabsShown) return _Offline(conn: conn);
          // Once shown, the tabs stay in the tree. Offline, they are hidden
          // under the offline card and keep their state.
          return Stack(
            fit: StackFit.expand,
            children: [
              Offstage(
                offstage: !online,
                child: TickerMode(
                  enabled: online,
                  child: FadeTransition(
                    opacity: CurvedAnimation(parent: _tabAnim, curve: Curves.easeOut),
                    child: IndexedStack(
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
                ),
              ),
              if (!online) _Offline(conn: conn),
            ],
          );
        }

        return Scaffold(
          extendBodyBehindAppBar: true,
          appBar: AppBar(
            title: Text(light.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: LcText.heading.copyWith(color: p.textPrimary)),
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
                child: phoneLandscape
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 248,
                            child: SingleChildScrollView(
                              child: _Hero(
                                lightId: widget.lightId,
                                conn: conn,
                                fallback: light.lastColor,
                                accent: accent,
                                compact: true,
                              ),
                            ),
                          ),
                          Expanded(child: contentArea()),
                        ],
                      )
                    : Column(
                        children: [
                          _Hero(
                            lightId: widget.lightId,
                            conn: conn,
                            fallback: light.lastColor,
                            accent: accent,
                            compact: compact,
                          ),
                          Expanded(child: contentArea()),
                        ],
                      ),
              ),
            ],
          ),
          bottomNavigationBar: online && !conn.needsAppUpdate
              ? SafeArea(
                  top: false,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(compact ? Lc.s2 : Lc.s3, Lc.s1, compact ? Lc.s2 : Lc.s3, Lc.s3),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(Lc.rPill),
                        boxShadow: [
                          BoxShadow(
                            color: p.isDark ? const Color(0x66000000) : const Color(0x14121026),
                            blurRadius: 20,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(Lc.rPill),
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                          child: Container(
                            height: compact ? 56 : 60,
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: p.surfaceSolid.withValues(alpha: p.isDark ? 0.84 : 0.90),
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
                                        if (_tab == i) return;
                                        HapticFeedback.selectionClick();
                                        setState(() => _tab = i);
                                        _tabAnim.forward(from: 0.35);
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
                                            Padding(
                                              padding: const EdgeInsets.symmetric(horizontal: 2),
                                              child: FittedBox(
                                                fit: BoxFit.scaleDown,
                                                child: Text(
                                                  _sections[i].$2,
                                                  maxLines: 1,
                                                  style: TextStyle(
                                                    fontFamily: Lc.body,
                                                    fontSize: 10.5,
                                                    fontWeight: _tab == i ? FontWeight.w700 : FontWeight.w400,
                                                    color: _tab == i ? p.textPrimary : p.textSecondary,
                                                  ),
                                                ),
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
                for (final (i, label) in [(0, 'Schedule'), (1, 'Light wave')])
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
        // Both stay built, so unsaved schedule edits survive a switch to
        // "Light wave" and back.
        Expanded(
          child: IndexedStack(
            index: _sub,
            sizing: StackFit.expand,
            children: [
              ScheduleTab(conn: widget.conn, accent: widget.accent),
              WaveTab(conn: widget.conn, accent: widget.accent),
            ],
          ),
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
  final bool compact;

  const _Hero({
    required this.lightId,
    required this.conn,
    required this.fallback,
    required this.accent,
    this.compact = false,
  });

  @override
  State<_Hero> createState() => _HeroState();
}

class _HeroState extends State<_Hero> {
  double? _dragHue;
  bool _ringActive = false;
  int _lastTick = -1;

  double get _ringBox => widget.compact ? 128.0 : 152.0;
  double get _orbBox => widget.compact ? 82.0 : 98.0;

  bool _isOnRing(Offset local) {
    final c = Offset(_ringBox / 2, _ringBox / 2);
    return (local - c).distance >= (_orbBox / 2 + 2);
  }

  void _updateHue(Offset local) {
    final center = Offset(_ringBox / 2, _ringBox / 2);
    final angle = math.atan2(local.dy - center.dy, local.dx - center.dx);
    final deg = ((angle * 180 / math.pi) + 360) % 360;
    final tick = (deg / 15).floor();
    if (tick != _lastTick) {
      _lastTick = tick;
      HapticFeedback.selectionClick();
    }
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
            : s.feeding
                ? 'Feeding light · ${s.feedMinutesLeft} min left'
            : !s.on
                ? 'Off · tap orb to turn on'
                : s.identifying
                    ? 'Blinking so you can find it'
                    : s.waveActive
                        ? 'Following daylight wave'
                        : s.waveHeld
                            ? 'Wave paused until midnight'
                            : 'On';

    return Padding(
      padding: EdgeInsets.fromLTRB(Lc.s4, Lc.s1, Lc.s4, widget.compact ? Lc.s1 : Lc.s2),
      child: Row(
        children: [
          SizedBox(
            width: _ringBox,
            height: _ringBox,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: online
                  ? (d) {
                      if (_isOnRing(d.localPosition)) {
                        _updateHue(d.localPosition);
                        setState(() => _dragHue = null);
                      } else {
                        HapticFeedback.lightImpact();
                        widget.conn.send(Protocol.setPower(!on)).catchError((_) {});
                      }
                    }
                  : null,
              onPanStart: online
                  ? (d) {
                      _ringActive = _isOnRing(d.localPosition);
                      if (_ringActive) _updateHue(d.localPosition);
                    }
                  : null,
              onPanUpdate: online
                  ? (d) {
                      if (_ringActive) _updateHue(d.localPosition);
                    }
                  : null,
              onPanEnd: (_) => setState(() {
                _dragHue = null;
                _ringActive = false;
              }),
              onPanCancel: () => setState(() {
                _dragHue = null;
                _ringActive = false;
              }),
              child: CustomPaint(
                painter: _HueRingPainter(hue: hue, active: online, borderColor: p.border),
                child: Center(
                  child: LightOrb(
                    heroTag: 'orb-${widget.lightId}',
                    color: color,
                    on: on,
                    brightness: s?.brightNow ?? 100,
                    glow: 0.9,
                    size: _orbBox,
                  ),
                ),
              ),
            ),
          ),
          SizedBox(width: widget.compact ? Lc.s3 : Lc.s4),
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
                          Text(
                            '$val',
                            style: LcText.hero.copyWith(
                              fontSize: widget.compact ? 38 : 48,
                              color: on ? p.textPrimary : p.textSecondary,
                            ),
                          ),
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
                    style: LcText.small.copyWith(color: on ? p.textPrimary : p.textSecondary, fontSize: widget.compact ? 12 : 13),
                  ),
                ),
                // The feed button only in aquarium mode, but Stop always
                // shows while a feed runs, so one started elsewhere can end.
                if (online && widget.conn.supportsFeed && (AppScope.of(context).store.aquarium || s?.feeding == true)) ...[
                  const SizedBox(height: Lc.s2),
                  s?.feeding == true
                      ? FilledButton.tonalIcon(
                          onPressed: () => widget.conn.send(Protocol.feedStop()).catchError((_) {}),
                          style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                          icon: const Icon(Icons.stop_rounded, size: 18),
                          label: const Text('Stop feeding'),
                        )
                      : OutlinedButton.icon(
                          onPressed: () async {
                            final v = await pickFeed(context);
                            if (v == null) return;
                            widget.conn.send(Protocol.feed(v.$1, v.$2)).catchError((_) {});
                          },
                          style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                          icon: const Icon(Icons.set_meal_rounded, size: 18),
                          label: const Text('Feed'),
                        ),
                ] else if (online) ...[
                  const SizedBox(height: Lc.s2),
                  Text('Drag ring for hue · tap orb for power', style: LcText.small.copyWith(fontSize: 11.5, color: p.textSecondary)),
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
    final r = size.width / 2 - 11;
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
        ..strokeWidth = 9.5
        ..shader = active ? sweep.createShader(rect) : null
        ..color = active ? Colors.white : borderColor,
    );
    if (active) {
      final rad = hue * math.pi / 180;
      final knob = Offset(center.dx + r * math.cos(rad), center.dy + r * math.sin(rad));
      final hueColor = HSVColor.fromAHSV(1, hue, 1, 1).toColor();
      canvas.drawCircle(
        knob,
        11,
        Paint()
          ..color = hueColor.withValues(alpha: 0.45)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
      canvas.drawCircle(knob, 8.5, Paint()..color = Colors.white);
      canvas.drawCircle(
        knob,
        8.5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = hueColor,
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
    final p = Lc.of(context);
    final busy = conn.status != LinkStatus.offline;
    if (busy) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(Lc.s5),
          child: GlassCard(
            padding: const EdgeInsets.all(Lc.s6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const LcLoader(size: 68),
                const SizedBox(height: Lc.s4),
                Text(statusText(conn.status), textAlign: TextAlign.center, style: LcText.title.copyWith(color: p.textPrimary, fontSize: 22)),
                const SizedBox(height: Lc.s2),
                Text(
                  'Keep the light close. Your phone may ask for its PIN.',
                  textAlign: TextAlign.center,
                  style: LcText.body.copyWith(color: p.textSecondary),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return EmptyState(
      icon: Icons.link_off_rounded,
      title: 'Out of reach',
      body: conn.problem ?? 'Check the light has power and is within a few meters.',
      action: 'Connect',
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
