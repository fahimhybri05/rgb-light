import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../ble/light_connection.dart';
import '../../ble/protocol.dart';
import '../../core/wave_curve.dart';
import '../../core/home_templates.dart';
import '../../core/wave_templates.dart';
import '../../models/wave_program.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/lc_logo.dart';
import '../../widgets/light_orb.dart';
import '../../widgets/wave_chart.dart';
import '../ota/ota_flag.dart';
import '../ota/ota_screen.dart';
import 'location_sheet.dart';
import 'wave_controls.dart';

/// Full-screen wave editor: up to 3 waves for different weekdays; points at any
/// second of the day or at an offset from sunrise or sunset (brightness, an
/// optional color, and how the curve goes on to the next point); up to 4 pulses
/// with a shape; templates; undo and redo; live preview on the light; and "Play
/// the day" (the whole day on the light in 12 seconds).
class WaveScreen extends StatefulWidget {
  final String lightId;
  const WaveScreen({super.key, required this.lightId});

  @override
  State<WaveScreen> createState() => _WaveScreenState();
}

class _WaveScreenState extends State<WaveScreen> {
  final _chart = GlobalKey<WaveChartState>();
  late LightConnection _conn;
  late WaveWeek _saved;
  late WaveWeek _week;
  int _slot = 0;
  int? _sel;
  final List<WaveWeek> _undo = [], _redo = [];
  DateTime _lastEdit = DateTime(0);
  bool _saving = false;
  bool _live = true; // preview edits on the light
  Timer? _clock;
  Timer? _play;
  double? _playSec;
  double _nowSec = _secondsNow();
  bool _ready = false;
  int _tab = 0; // 0 points, 1 pulses, 2 templates
  bool _full = false; // the full-screen chart

  static double _secondsNow() {
    final n = DateTime.now();
    return n.hour * 3600 + n.minute * 60 + n.second + n.millisecond / 1000;
  }

  WaveProgram get _w => _week[_slot];
  SunTimes get _sun => _conn.sun;
  bool get _adv => _conn.supportsWeek; // weekdays, sun points, styles, shapes

  bool get _dirty => _week != _saved;
  // Never save while the light's own waves are unknown: the editor would
  // hold default waves and write them over the real ones.
  bool get _canSave => _conn.isOnline && _conn.supportsWave && _conn.wavesKnown && _dirty && !_saving;
  bool _reading = false; // reading the waves from the light
  int get _own {
    final s = _conn.state;
    return s == null ? 0xFFFFFF : s.r << 16 | s.g << 8 | s.b;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    _conn = AppScope.of(context).lights.of(widget.lightId);
    _saved = _norm(_conn.config?.waves ?? const WaveWeek());
    _week = _saved;
    _slot = _todaySlot();
    _conn.addListener(_onConn);
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => setState(() => _nowSec = _secondsNow()));
    if (_conn.isOnline && _conn.supportsWave) {
      _reading = true; // no setState here: the first build follows
      _readWave();
    }
  }

  /// Read the waves again. A failed read (including a [FormatException] for a
  /// slot that cannot be decoded) leaves [LightConnection.wavesKnown] false,
  /// and the notice says so.
  Future<void> _readWave() async {
    try {
      await _conn.readWave();
    } catch (_) {}
    if (mounted) setState(() => _reading = false);
  }

  /// The slot the light runs today, or the first one.
  int _todaySlot() {
    final s = _conn.state?.waveSlot ?? -2;
    if (s >= 0 && s < WaveProgram.slots && _adv) return s;
    final wd = DateTime.now().weekday % 7;
    final i = _saved.slotFor(wd);
    return i < 0 || !_adv ? 0 : i;
  }

  /// Every slot's points in the order the editor keeps them (sorted on a day
  /// with the light's sun), so a wave read back compares equal to the one saved.
  WaveWeek _norm(WaveWeek w) {
    var out = w;
    for (var i = 0; i < WaveProgram.slots; i++) {
      final n = WaveProgram.normalize(w[i].points, _sun);
      if (!listEquals(n, w[i].points)) out = out.withSlot(i, w[i].copyWith(points: n));
    }
    return out;
  }

  /// Keeps the selected point selected when the open slot's points change
  /// (same point found again by value), or clears the selection.
  int? _remapSel(WaveProgram from, WaveProgram to) {
    final i = _sel;
    if (i == null || i >= from.points.length) return null;
    final j = to.points.indexOf(from.points[i]);
    return j < 0 ? null : j;
  }

  /// The light's waves changed (another phone, a read): follow them. Slots the
  /// user is editing keep the edits; the others take the light's version, so a
  /// later save never puts back an old copy of them.
  void _onConn() {
    if (!mounted) return;
    final raw = _conn.config?.waves;
    if (raw == null) {
      setState(() {});
      return;
    }
    final dev = _norm(raw);
    setState(() {
      if (dev == _saved) return;
      var week = _week;
      for (var i = 0; i < WaveProgram.slots; i++) {
        if (_week[i] == _saved[i]) week = week.withSlot(i, dev[i]);
      }
      _sel = _remapSel(_w, week[_slot]);
      _saved = dev;
      _week = week;
    });
  }

  @override
  void dispose() {
    if (_full) _restoreScreen();
    _conn.removeListener(_onConn);
    _clock?.cancel();
    _stopPlay(silent: true);
    super.dispose();
  }

  // ---------- editing ----------
  /// Change the wave of the open slot. Edits less than a second apart (a drag,
  /// a slider) make one undo step.
  void _set(WaveProgram w, {int? select, bool keepSel = false}) => _setWeek(_week.withSlot(_slot, w), select: select, keepSel: keepSel);

  void _setWeek(WaveWeek week, {int? select, bool keepSel = false}) {
    if (week == _week) {
      if (!keepSel) setState(() => _sel = select);
      return;
    }
    final now = DateTime.now();
    if (now.difference(_lastEdit) > const Duration(milliseconds: 900)) {
      _undo.add(_week);
      if (_undo.length > 60) _undo.removeAt(0);
    }
    _lastEdit = now;
    _redo.clear();
    setState(() {
      _week = week;
      if (!keepSel) _sel = select;
    });
  }

  void _undoStep() {
    if (_undo.isEmpty) return;
    setState(() {
      _redo.add(_week);
      _week = _undo.removeLast();
      _sel = null;
      _lastEdit = DateTime(0);
    });
  }

  void _redoStep() {
    if (_redo.isEmpty) return;
    setState(() {
      _undo.add(_week);
      _week = _redo.removeLast();
      _sel = null;
      _lastEdit = DateTime(0);
    });
  }

  /// Where [p] landed in [list] after sorting (its time may have moved a few
  /// seconds off a taken one).
  int _landed(List<WavePoint> list, WavePoint p) {
    var best = -1, bestD = 1 << 30;
    for (var i = 0; i < list.length; i++) {
      final q = list[i];
      if (q.br != p.br || q.rgb != p.rgb || q.anchor != p.anchor) continue;
      final d = (q.timeOn(_sun) - p.timeOn(_sun)) % 86400;
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    return best;
  }

  /// Replace the point at [i]; returns where it landed after sorting.
  int _replacePoint(int i, WavePoint p) {
    final pts = [..._w.points]..removeAt(i);
    final list = WaveProgram.normalize([...pts, p], _sun);
    final at = _landed(list, p);
    _set(_w.copyWith(points: list), select: at < 0 ? null : at);
    return at;
  }

  void _addPoint(int t, int br, {int? rgb}) {
    if (_w.points.length >= WaveProgram.maxPoints) {
      toast(context, 'A wave holds up to ${WaveProgram.maxPoints} points. Delete one first.');
      return;
    }
    final p = WavePoint(t, br, rgb);
    final list = WaveProgram.normalize([..._w.points, p], _sun);
    final at = _landed(list, p);
    _set(_w.copyWith(points: list, curveOn: _w.points.isEmpty ? true : null), select: at < 0 ? null : at);
    _preview(p);
  }

  void _deletePoint(int i) {
    final pts = [..._w.points]..removeAt(i);
    _set(_w.copyWith(points: pts));
  }

  // ---------- light preview ----------
  void _preview(WavePoint p, {int ms = 2500}) {
    if (!_live || !_conn.isOnline || !_conn.supportsWave) return;
    final color = _w.colorOn ? (p.rgb ?? _own) : _own;
    _conn.send(Protocol.preview(p.br, rgb: color, ms: ms), key: 'preview').catchError((_) {});
  }

  void _endPreview() {
    if (!_conn.isOnline || !_conn.supportsWave) return;
    _conn.send(Protocol.preview(0, ms: 0), key: 'preview').catchError((_) {});
  }

  void _togglePlay() => _play == null ? _startPlay() : _stopPlay();

  /// The whole day in 12 seconds, on the chart and (with preview on) on the light.
  void _startPlay() {
    if (_w.points.isEmpty) return;
    _chart.currentState?.fitDay();
    const tick = Duration(milliseconds: 80);
    const perTick = 86400 / (12000 / 80);
    setState(() => _playSec = 0);
    _play = Timer.periodic(tick, (_) {
      // Points removed while playing (remove all, undo, another slot): stop.
      if (_w.points.isEmpty) {
        _stopPlay();
        return;
      }
      final s = (_playSec ?? 0) + perTick;
      if (s >= 86400) {
        _stopPlay();
        return;
      }
      setState(() => _playSec = s);
      if (_live && _conn.isOnline && _conn.supportsWave) {
        final curve = WaveCurve(_w.points, _sun);
        final rgb = _w.colorOn ? curve.colorAt(s, _own)! : _own;
        _conn.send(Protocol.preview(curve.at(s)!.round(), rgb: rgb, ms: 600), key: 'preview').catchError((_) {});
      }
    });
  }

  /// Stop playback if it runs; leaves a live preview alone otherwise.
  void _stopPlayIfRunning() {
    if (_play != null) _stopPlay();
  }

  void _stopPlay({bool silent = false}) {
    _play?.cancel();
    _play = null;
    if (silent) return;
    setState(() => _playSec = null);
    _endPreview();
  }

  // ---------- weekdays ----------
  /// Turn [day] on for the open slot (taking it from any other slot), or off.
  void _toggleDay(int day) {
    final bit = 1 << day;
    var week = _week;
    if (_w.days & bit != 0) {
      week = week.withSlot(_slot, _w.copyWith(days: _w.days & ~bit));
    } else {
      for (var i = 0; i < WaveProgram.slots; i++) {
        final w = week[i];
        week = week.withSlot(i, i == _slot ? w.copyWith(days: w.days | bit) : w.copyWith(days: w.days & ~bit));
      }
    }
    _setWeek(week, keepSel: true);
  }

  /// Open a new slot for other days, starting as a copy of the open wave.
  void _addSlot() {
    final i = [for (var k = 0; k < WaveProgram.slots; k++) k].firstWhere((k) => !_week[k].used && k != _slot, orElse: () => -1);
    if (i < 0) return;
    final days = _week.freeDays;
    _stopPlayIfRunning();
    _setWeek(_week.withSlot(i, _w.copyWith(days: days)));
    setState(() => _slot = i);
    if (days == 0) toast(context, 'Pick the days for this wave. Days move here from the other waves.');
  }

  void _removeSlot() {
    if (_slot == 0 && !_week.slots.skip(1).any((w) => w.used)) return;
    _stopPlayIfRunning();
    final freed = _w.days;
    var week = _week.withSlot(_slot, WaveProgram.unused);
    // the freed days go to the first wave still in use
    final keep = [for (var k = 0; k < WaveProgram.slots; k++) k].firstWhere((k) => week[k].used, orElse: () => 0);
    week = week.withSlot(keep, week[keep].copyWith(days: week[keep].days | freed));
    _setWeek(week);
    setState(() => _slot = keep);
  }

  // ---------- location ----------
  Future<void> _pickLocation() async {
    final v = await pickLocation(context, _conn.config?.loc ?? _conn.info?.loc);
    if (v == null || !mounted) return;
    try {
      await _conn.setLocation(v.$1.isNaN ? null : v);
      if (mounted) toast(context, v.$1.isNaN ? 'Location cleared. Sun points use ${hhmm(360)} and ${hhmm(1080)}.' : 'Location saved on the light');
    } catch (_) {
      if (mounted) toast(context, 'The light did not take the location. Check the connection and try again.');
    }
  }

  // ---------- save ----------
  Future<void> _save() async {
    setState(() => _saving = true);
    final edited = _week;
    try {
      var week = _week;
      for (var i = 0; i < WaveProgram.slots; i++) {
        week = week.withSlot(i, week[i].copyWith(points: WaveProgram.normalize(week[i].points, _sun)));
      }
      if (!_adv && week[0].needsProto3) {
        if (mounted) toast(context, 'Sun points, styles and pulse shapes need newer firmware. The light gets the closest match.');
      }
      for (var i = 0; i < (_adv ? WaveProgram.slots : 1); i++) {
        if (week[i] != _saved[i]) await _conn.writeWave(week[i], slot: i);
      }
      if (!mounted) return;
      setState(() {
        _saved = week;
        // edits made while saving stay; they are the next save
        if (_week == edited) {
          _sel = _remapSel(_w, week[_slot]);
          _week = week;
        }
      });
      toast(context, 'Wave saved to ${_conn.config?.name ?? 'the light'}');
    } catch (e) {
      if (mounted) toast(context, 'The light did not take the wave. Check the connection and try again.');
    }
    if (mounted) setState(() => _saving = false);
  }

  Future<bool> _confirmLeave() async {
    if (!_dirty) return true;
    return confirm(context,
        title: 'Leave without saving?',
        body: 'Your changes to the wave are not on the light yet.',
        action: 'Discard changes',
        destructive: true);
  }

  Future<void> _applyTemplate(WaveTemplate t) async {
    final ok = !_dirty && _w.points.isEmpty ||
        await confirm(context,
            title: 'Use "${t.name}"?',
            body: 'This replaces the points and pulses you are editing. Nothing changes on the light until you save.',
            action: 'Use template');
    if (!ok) return;
    _stopPlay(silent: true);
    setState(() => _playSec = null);
    // an unused slot takes the days no other slot has (none left: it stays off)
    _set(t.wave.copyWith(days: _w.used ? _w.days : _week.freeDays));
    _lastEdit = DateTime(0);
    setState(() => _tab = 0);
    _chart.currentState?.fitDay();
  }

  /// Use, rename, copy or delete a template. Built-in ones can only be used or copied.
  Future<void> _templateActions(WaveTemplate t) async {
    final store = AppScope.of(context).store;
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(t.name, style: LcText.heading), subtitle: Text(t.builtIn ? t.detailText : 'Yours')),
          ListTile(leading: const Icon(Icons.check_rounded), title: const Text('Use template'), onTap: () => Navigator.pop(context, 'use')),
          if (!t.builtIn)
            ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('Rename'), onTap: () => Navigator.pop(context, 'rename')),
          ListTile(leading: const Icon(Icons.copy_rounded), title: const Text('Make a copy'), onTap: () => Navigator.pop(context, 'copy')),
          if (!t.builtIn)
            ListTile(
              leading: Icon(Icons.delete_outline_rounded, color: Lc.of(context).danger),
              title: Text('Delete', style: TextStyle(color: Lc.of(context).danger)),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
        ]),
      ),
    );
    if (!mounted || v == null) return;
    switch (v) {
      case 'use':
        _applyTemplate(t);
      case 'rename':
        final name = await askText(context, title: 'Rename template', label: 'Template name', action: 'Rename', initial: t.name, maxLength: 24);
        if (name != null && name.trim().isNotEmpty) store.renameWaveTemplate(t.id, name.trim());
      case 'copy':
        final c = store.duplicateWaveTemplate(t);
        toast(context, 'Saved as "${c.name}"');
      case 'delete':
        if (await confirm(context, title: 'Delete "${t.name}"?', body: 'The template is removed from this phone.', action: 'Delete', destructive: true)) {
          store.removeWaveTemplate(t.id);
        }
    }
    if (mounted) setState(() {});
  }

  Future<void> _saveTemplate() async {
    final store = AppScope.of(context).store;
    final name = await askText(context, title: 'Save as template', label: 'Template name', action: 'Save template', maxLength: 24);
    if (name == null || name.trim().isEmpty) return;
    store.saveWaveTemplate(name.trim(), _w.copyWith(days: WaveDays.all));
    if (mounted) toast(context, 'Template "${name.trim()}" saved');
  }

  // ---------- full-screen chart ----------
  /// The chart over the whole screen, sideways, to shape the wave by hand.
  void _enterFull() {
    _stopPlay(silent: true);
    setState(() {
      _playSec = null;
      _full = true;
    });
    SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  void _exitFull() {
    setState(() => _full = false);
    _restoreScreen();
  }

  static void _restoreScreen() {
    // Turn back to portrait first: with auto-rotate off, clearing the lock
    // alone leaves the phone sideways. Then free it again for auto-rotate.
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    Future.delayed(const Duration(milliseconds: 800), () => SystemChrome.setPreferredOrientations(const []));
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  /// The open point moved by [dt] seconds, or its brightness by [dbr].
  void _nudge({int dt = 0, int dbr = 0}) {
    final i = _sel;
    if (i == null) return;
    final pt = _w.points[i];
    final t = (pt.timeOn(_sun) + dt) % 86400;
    final moved = (dt == 0 ? pt : pt.movedTo(t, _sun)).copyWith(br: (pt.br + dbr).clamp(0, 100));
    final at = _replacePoint(i, moved);
    if (at >= 0) {
      _preview(_w.points[at], ms: 1500);
      _chart.currentState?.reveal(_w.points[at].timeOn(_sun).toDouble());
    }
  }

  Future<void> _pickPointTime() async {
    final i = _sel;
    if (i == null) return;
    final t = await pickTime(context, _w.points[i].timeOn(_sun));
    if (t == null || !mounted || _sel != i) return;
    final at = _replacePoint(i, _w.points[i].movedTo(t, _sun));
    if (at >= 0) _chart.currentState?.reveal(_w.points[at].timeOn(_sun).toDouble());
  }

  Future<void> _pickPointColor() async {
    final i = _sel;
    if (i == null) return;
    var cur = _w.points[i];
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => StatefulBuilder(
        builder: (c, setSheet) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Lc.s5, 0, Lc.s5, Lc.s5),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Text('Point color', style: LcText.heading.copyWith(color: Lc.of(c).textPrimary)),
              const SizedBox(height: Lc.s3),
              ColorChoice(
                rgb: cur.rgb,
                ownRgb: _own,
                onChanged: (v) {
                  final idx = _sel;
                  if (idx == null) return;
                  final next = v == null ? _w.points[idx].copyWith(clearColor: true) : _w.points[idx].copyWith(rgb: v);
                  final at = _replacePoint(idx, next);
                  if (v != null && !_w.colorOn) _set(_w.copyWith(colorOn: true), select: at < 0 ? null : at);
                  if (at >= 0) _preview(_w.points[at]);
                  setSheet(() => cur = next);
                },
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _fullScreen(BuildContext context, Color accent, Color liveColor, double liveBr) {
    final p = Lc.of(context);
    final playing = _playSec != null;
    final sec = (_playSec ?? _nowSec).floor();
    return Scaffold(
      backgroundColor: p.bg,
      body: Stack(children: [
        AmbientBleed(colors: [liveColor], intensity: _w.isOn ? (0.3 + 0.6 * (liveBr.clamp(0, 100) / 100)) : 0.3),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Lc.s2, Lc.s1, Lc.s2, Lc.s2),
            child: Column(children: [
              Row(children: [
                IconButton(tooltip: 'Close full screen', onPressed: _exitFull, icon: const Icon(Icons.fullscreen_exit_rounded)),
                LightOrb(color: liveColor, on: liveBr > 0, brightness: liveBr.round(), glow: 0.7, size: 22),
                const SizedBox(width: Lc.s2),
                Text('${hhmmss(sec)} · ${liveBr.round()}%', style: LcText.number.copyWith(color: p.textPrimary, fontSize: 13)),
                const SizedBox(width: Lc.s3),
                if (_adv)
                  Flexible(
                    child: Text(WaveDays.text(_w.days),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: LcText.small.copyWith(color: p.textSecondary)),
                  ),
                const Spacer(),
                if (_w.points.isNotEmpty)
                  TextButton.icon(
                    onPressed: _togglePlay,
                    icon: Icon(playing ? Icons.stop_rounded : Icons.play_arrow_rounded),
                    label: Text(playing ? 'Stop' : 'Play day'),
                  ),
                IconButton(tooltip: 'Undo', onPressed: _undo.isEmpty ? null : _undoStep, icon: const Icon(Icons.undo_rounded)),
                IconButton(tooltip: 'Redo', onPressed: _redo.isEmpty ? null : _redoStep, icon: const Icon(Icons.redo_rounded)),
                if (_dirty) ...[
                  const SizedBox(width: Lc.s1),
                  FilledButton(
                    onPressed: _canSave ? _save : null,
                    child: Text(_saving ? 'Saving…' : 'Save'),
                  ),
                ],
              ]),
              const SizedBox(height: Lc.s1),
              Expanded(
                child: GlassCard(
                  padding: const EdgeInsets.fromLTRB(Lc.s1, Lc.s2, Lc.s1, Lc.s1),
                  child: _chart_(accent),
                ),
              ),
              const SizedBox(height: Lc.s2),
              SizedBox(height: 52, child: _sel == null ? _fullHint(context) : _fullPointBar(context, accent)),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _fullHint(BuildContext context) {
    final p = Lc.of(context);
    return Row(children: [
      const SizedBox(width: Lc.s2),
      Expanded(
        child: Text(
          _chart.currentState != null && _chart.currentState!.span < 86400
              ? _rangeText()
              : '${_lightSecs == null ? '' : '${_rangeText()} · '}drag a point to move it, double-tap to add one',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: LcText.small.copyWith(color: _tooLong ? _warn : p.textSecondary),
        ),
      ),
      IconButton(tooltip: 'Zoom out', onPressed: () => _chart.currentState?.zoom(0.5), icon: const Icon(Icons.zoom_out_rounded)),
      IconButton(tooltip: 'Zoom in', onPressed: () => _chart.currentState?.zoom(2), icon: const Icon(Icons.zoom_in_rounded)),
      IconButton(tooltip: 'Whole day', onPressed: () => _chart.currentState?.fitDay(), icon: const Icon(Icons.fit_screen_rounded)),
    ]);
  }

  /// The open point, under the chart: step through, time, brightness, color.
  Widget _fullPointBar(BuildContext context, Color accent) {
    final p = Lc.of(context);
    final i = _sel!;
    final pt = _w.points[i];
    Widget round(IconData icon, String tip, VoidCallback? on) =>
        IconButton(tooltip: tip, visualDensity: VisualDensity.compact, onPressed: on, icon: Icon(icon));
    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: Lc.s1),
      child: Row(children: [
        round(Icons.chevron_left_rounded, 'Previous point', () => _stepPoint(-1)),
        Text('${i + 1}/${_w.points.length}', style: LcText.small.copyWith(color: p.textSecondary)),
        round(Icons.chevron_right_rounded, 'Next point', () => _stepPoint(1)),
        _divider(p),
        round(Icons.remove_rounded, '1 minute earlier', () => _nudge(dt: -60)),
        TextButton(
          onPressed: _pickPointTime,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(hhmmss(pt.timeOn(_sun)), style: LcText.number.copyWith(color: p.textPrimary)),
            if (pt.onSun) Text(sunText(pt), style: LcText.small.copyWith(color: p.textSecondary, fontSize: 10)),
          ]),
        ),
        round(Icons.add_rounded, '1 minute later', () => _nudge(dt: 60)),
        _divider(p),
        round(Icons.brightness_low_rounded, 'Dimmer', () => _nudge(dbr: -1)),
        SizedBox(
          width: 48,
          child: Text('${pt.br}%', textAlign: TextAlign.center, style: LcText.number.copyWith(color: p.textPrimary)),
        ),
        round(Icons.brightness_high_rounded, 'Brighter', () => _nudge(dbr: 1)),
        _divider(p),
        Tooltip(
          message: 'Color',
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: _pickPointColor,
            child: Padding(
              padding: const EdgeInsets.all(Lc.s2),
              child: Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: rgbColor(pt.rgb ?? _own),
                  shape: BoxShape.circle,
                  border: Border.all(color: p.border, width: 2),
                ),
              ),
            ),
          ),
        ),
        const Spacer(),
        round(Icons.delete_outline_rounded, 'Delete point', () => _deletePoint(i)),
        round(Icons.close_rounded, 'Done', () => setState(() => _sel = null)),
      ]),
    );
  }

  Widget _divider(LcPalette p) => Container(width: 1, height: 26, margin: const EdgeInsets.symmetric(horizontal: Lc.s1), color: p.border);

  void _stepPoint(int d) {
    if (_sel == null || _w.points.isEmpty) return;
    final i = (_sel! + d) % _w.points.length;
    setState(() => _sel = i);
    _chart.currentState?.reveal(_w.points[i].timeOn(_sun).toDouble());
    _preview(_w.points[i]);
  }

  // ---------- UI ----------
  @override
  Widget build(BuildContext context) {
    if (_sel != null && _sel! >= _w.points.length) _sel = null; // never point past the list
    final p = Lc.of(context);
    final s = _conn.state;
    final accent = s == null ? p.brand : Lc.accentFrom(s.color, isDark: p.isDark);
    final name = _conn.config?.name ?? AppScope.of(context).store.lightById(widget.lightId)?.name ?? 'Light';
    final media = MediaQuery.of(context);
    final landscape = media.size.width > media.size.height;
    final activeSec = _playSec ?? _nowSec;
    final liveBr = waveBrightAt(_w, (activeSec * 1000).round(), s?.bright ?? 100, _sun);
    final liveRgb = (_w.colorOn && _w.points.isNotEmpty)
        ? (WaveCurve(_w.points, _sun).colorAt(activeSec, _own) ?? _own)
        : _own;
    final liveColor = rgbColor(liveRgb);

    return PopScope(
      canPop: !_dirty && !_full,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_full) {
          _exitFull();
          return;
        }
        if (await _confirmLeave() && context.mounted) {
          setState(() => _week = _saved);
          Navigator.of(context).pop();
        }
      },
      child: _full
          ? _fullScreen(context, accent, liveColor, liveBr)
          : Scaffold(
              backgroundColor: p.bg,
              appBar: AppBar(
                backgroundColor: Colors.transparent,
                surfaceTintColor: Colors.transparent,
                titleSpacing: 0,
                title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Light wave', style: LcText.heading.copyWith(color: p.textPrimary)),
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: LcText.small.copyWith(color: p.textSecondary)),
                ]),
                actions: [
                  IconButton(tooltip: 'Undo', onPressed: _undo.isEmpty ? null : _undoStep, icon: const Icon(Icons.undo_rounded)),
                  IconButton(tooltip: 'Redo', onPressed: _redo.isEmpty ? null : _redoStep, icon: const Icon(Icons.redo_rounded)),
                  PopupMenuButton<String>(
                    tooltip: 'More',
                    onSelected: (v) {
                      switch (v) {
                        case 'tpl':
                          _saveTemplate();
                        case 'revert':
                          _setWeek(_saved);
                        case 'clear':
                          _stopPlayIfRunning();
                          _set(_w.copyWith(points: const []));
                        case 'loc':
                          _pickLocation();
                        case 'live':
                          setState(() => _live = !_live);
                        case 'about':
                          _about();
                      }
                    },
                    itemBuilder: (_) => [
                      CheckedPopupMenuItem(value: 'live', checked: _live, child: const Text('Preview on the light')),
                      const PopupMenuItem(value: 'tpl', child: Text('Save as template')),
                      PopupMenuItem(value: 'revert', enabled: _dirty, child: const Text('Undo all changes')),
                      PopupMenuItem(value: 'clear', enabled: _w.points.isNotEmpty, child: const Text('Remove all points')),
                      if (_adv) PopupMenuItem(value: 'loc', enabled: _conn.isOnline, child: const Text('Light location')),
                      const PopupMenuItem(value: 'about', child: Text('How the wave works')),
                    ],
                  ),
                ],
              ),
              body: Stack(
                children: [
                  AmbientBleed(
                    colors: [liveColor],
                    intensity: _w.isOn ? (0.35 + 0.85 * (liveBr.clamp(0, 100) / 100)) : 0.35,
                  ),
                  SafeArea(
                    top: false,
                    child: Column(children: [
                      if (!_conn.supportsWave && _conn.info != null)
                        _UpdateBanner(
                          lightId: widget.lightId,
                          text: kOtaEnabled
                              ? 'This light\'s firmware only knows the 24-hour wave. Update it to save this wave.'
                              : 'This light\'s firmware is too old for this wave. It only knows the 24-hour wave.',
                        )
                      else if (kOtaEnabled && _conn.supportsWave && !_conn.supportsWeek)
                        _UpdateBanner(
                          lightId: widget.lightId,
                          soft: true,
                          text: 'Update the firmware for weekday waves, sunrise and sunset, smooth low dimming and pulse shapes.',
                        ),
                      if (!_conn.isOnline)
                        const _OfflineBanner()
                      else if (_conn.supportsWave && !_conn.wavesKnown)
                        _NoticeBanner(
                          text: _reading ? 'Reading the light\'s wave…' : 'Could not read the light\'s wave. Reconnect to try again.',
                        ),
                      if (_adv) _slotBar(context),
                      Expanded(
                        child: landscape
                            ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                Expanded(flex: 3, child: _chartBlock(context, accent, liveColor, liveBr)),
                                Expanded(flex: 2, child: _tabs(context, accent)),
                              ])
                            : Column(children: [
                                SizedBox(
                                  height: (media.size.height * 0.36).clamp(230, 400).toDouble(),
                                  child: _chartBlock(context, accent, liveColor, liveBr),
                                ),
                                Expanded(child: _tabs(context, accent)),
                              ]),
                      ),
                      _saveBar(context, accent),
                    ]),
                  ),
                ],
              ),
            ),
    );
  }

  void _about() => showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('How the wave works'),
          content: const Text(
            'The wave runs on the light by itself, using the clock, date and time zone the app sets when it '
            'connects. Daylight saving changes on its own.\n\n'
            'Moving brightness by hand or using a preset pauses the wave until midnight.\n\n'
            'Each wave runs on the days you pick. Days without a wave keep the light\'s own brightness.',
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
        ),
      );

  /// The chart itself, in the page or full screen (one at a time: same key).
  Widget _chart_(Color accent) => _w.points.isEmpty
      ? EmptyHint(onAdd: () => _addPoint(largestGapMid(_w.points, _sun), 60))
      : WaveChart(
          key: _chart,
          wave: _w,
          ownRgb: _own,
          accent: accent,
          sun: _sun,
          selected: _sel,
          nowSec: _playSec == null ? _nowSec : null,
          playSec: _playSec,
          onSelect: (i) {
            setState(() => _sel = i);
            if (i != null) _preview(_w.points[i]);
          },
          onMove: (i, t, br) {
            final pt = _w.points[i].movedTo(t, _sun).copyWith(br: br);
            final at = _replacePoint(i, pt);
            if (at >= 0) _preview(_w.points[at]);
          },
          onMoveEnd: () => _sel == null ? null : _preview(_w.points[_sel!], ms: 1200),
          onAdd: (t, br) => _addPoint(t, br),
          onRange: (_, _) => setState(() {}),
        );

  Widget _chartBlock(BuildContext context, Color accent, Color liveColor, double liveBr) {
    final p = Lc.of(context);
    final s = _conn.state;
    final playing = _playSec != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Lc.s3, 0, Lc.s3, 0),
      child: Column(children: [
        Row(children: [
          LightOrb(color: liveColor, on: liveBr > 0, brightness: liveBr.round(), glow: 0.75, size: 24),
          const SizedBox(width: Lc.s2),
          Expanded(
            child: Text(
              playing
                  ? '${hhmmss(_playSec!.floor())} · ${liveBr.round()}%'
                  : 'Now ${hhmm(_nowSec.floor() ~/ 60)} · ${liveBr.round()}%${s?.waveHeld == true ? ' · paused' : ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: LcText.number.copyWith(color: p.textPrimary, fontSize: 13),
            ),
          ),
          if (_w.points.isNotEmpty)
            TextButton.icon(
              onPressed: _togglePlay,
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              icon: Icon(playing ? Icons.stop_rounded : Icons.play_arrow_rounded, size: 20),
              label: Text(playing ? 'Stop' : 'Play day'),
            ),
        ]),
        const SizedBox(height: Lc.s1),
        Expanded(
          child: Stack(children: [
            Positioned.fill(
              child: GlassCard(
                padding: const EdgeInsets.fromLTRB(Lc.s1, Lc.s2, Lc.s1, Lc.s1),
                child: _chart_(accent),
              ),
            ),
            Positioned(
              right: 4,
              top: 4,
              child: IconButton.filledTonal(
                tooltip: 'Edit on a full-screen chart',
                visualDensity: VisualDensity.compact,
                onPressed: _enterFull,
                icon: const Icon(Icons.open_in_full_rounded, size: 18),
              ),
            ),
          ]),
        ),
        Row(children: [
          Expanded(
            child: Text(_rangeText(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: LcText.small.copyWith(color: _tooLong ? _warn : p.textSecondary, fontSize: 12)),
          ),
          IconButton(
            tooltip: 'Zoom out',
            visualDensity: VisualDensity.compact,
            onPressed: () => _chart.currentState?.zoom(0.5),
            icon: const Icon(Icons.zoom_out_rounded, size: 20),
          ),
          IconButton(
            tooltip: 'Zoom in',
            visualDensity: VisualDensity.compact,
            onPressed: () => _chart.currentState?.zoom(2, around: _sel == null ? null : _w.points[_sel!].timeOn(_sun).toDouble()),
            icon: const Icon(Icons.zoom_in_rounded, size: 20),
          ),
          IconButton(
            tooltip: 'Whole day',
            visualDensity: VisualDensity.compact,
            onPressed: () => _chart.currentState?.fitDay(),
            icon: const Icon(Icons.fit_screen_rounded, size: 20),
          ),
        ]),
      ]),
    );
  }

  // the photoperiod, worked out again only when the wave or sun changes
  WaveProgram? _litWave;
  SunTimes? _litSun;
  int? _lit;
  int? get _lightSecs {
    if (!identical(_litWave, _w) || _litSun != _sun) {
      _litWave = _w;
      _litSun = _sun;
      _lit = lightSeconds(_w, _sun);
    }
    return _lit;
  }

  static const _warn = Color(0xFFFFB454);
  bool get _aquarium => AppScope.of(context).store.aquarium;
  bool get _tooLong {
    final c = _chart.currentState;
    return _aquarium && (c == null || c.span >= 86400) && (_lightSecs ?? 0) > kAlgaeLightSeconds;
  }

  String _rangeText() {
    final c = _chart.currentState;
    if (c == null || c.span >= 86400) {
      final lit = _lightSecs;
      if (lit == null) return 'Drag points · double-tap to add';
      return '${lightText(lit)} of light${_aquarium && lit > kAlgaeLightSeconds ? ' · over 8 h can grow algae in planted tanks' : ''}';
    }
    return 'Showing ${hhmm(c.from.floor() ~/ 60)} to ${hhmm(c.to.floor() % 86400 ~/ 60)}';
  }

  /// Points, pulses and templates, one at a time.
  Widget _tabs(BuildContext context, Color accent) {
    final n = _w.points.length, np = _w.pulses.where((u) => u.on).length;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(Lc.s4, Lc.s1, Lc.s4, Lc.s2),
        child: SizedBox(
          width: double.infinity,
          child: SegmentedButton<int>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: 0, label: Text(n == 0 ? 'Points' : 'Points $n')),
              ButtonSegment(value: 1, label: Text(np == 0 ? 'Pulses' : 'Pulses $np')),
              const ButtonSegment(value: 2, label: Text('Templates')),
            ],
            selected: {_tab},
            onSelectionChanged: (v) => setState(() => _tab = v.first),
          ),
        ),
      ),
      Expanded(
        child: switch (_tab) {
          1 => _pulsesTab(context, accent),
          2 => _templatesTab(context, accent),
          _ => _pointsTab(context, accent),
        },
      ),
    ]);
  }

  Widget _pointsTab(BuildContext context, Color accent) {
    final p = Lc.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(Lc.s4, 0, Lc.s4, Lc.s5),
      children: [
        if (_conn.state?.waveHeld == true)
          Padding(
            padding: const EdgeInsets.only(bottom: Lc.s3),
            child: GlassCard(
              padding: const EdgeInsets.fromLTRB(Lc.s4, Lc.s2, Lc.s2, Lc.s2),
              child: Row(children: [
                Expanded(child: Text('Paused until midnight: brightness was set by hand.', style: LcText.small.copyWith(color: p.textPrimary))),
                TextButton(onPressed: () => _conn.send(Protocol.waveResume()).catchError((_) {}), child: const Text('Resume')),
              ]),
            ),
          ),
        if (_sel != null && _sel! < _w.points.length)
          PointEditor(
            key: ValueKey('pt$_sel'),
            point: _w.points[_sel!],
            index: _sel!,
            count: _w.points.length,
            ownRgb: _own,
            colorsOn: _w.colorOn,
            sun: _sun,
            advanced: _adv,
            accent: accent,
            onChanged: (pt) {
              final at = _replacePoint(_sel!, pt);
              if (at >= 0) {
                _preview(_w.points[at]);
                _chart.currentState?.reveal(_w.points[at].timeOn(_sun).toDouble());
              }
            },
            onTurnColorsOn: () => _set(_w.copyWith(colorOn: true), keepSel: true),
            onDelete: () => _deletePoint(_sel!),
            onStep: _stepPoint,
            onClose: () => setState(() => _sel = null),
          )
        else ...[
          Wrap(runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('The wave sets', style: LcText.small.copyWith(color: p.textSecondary)),
            const SizedBox(width: Lc.s2),
            _ToggleChip(
              label: 'Brightness',
              on: _w.curveOn,
              accent: accent,
              onTap: () => _set(_w.copyWith(curveOn: !_w.curveOn), keepSel: true),
            ),
            const SizedBox(width: 6),
            _ToggleChip(
              label: 'Color',
              on: _w.colorOn,
              accent: accent,
              onTap: () => _set(_w.copyWith(colorOn: !_w.colorOn), keepSel: true),
            ),
            // Moon only in aquarium mode, or when the wave already uses it,
            // so it can be turned off again.
            if (_conn.supportsFeed && (_aquarium || _w.moonOn)) ...[
              const SizedBox(width: 6),
              Tooltip(
                message: 'Night levels up to 10 % follow the moon: dark at new moon, full at full moon',
                child: _ToggleChip(
                  label: 'Moon',
                  on: _w.moonOn,
                  accent: accent,
                  onTap: () => _set(_w.copyWith(moonOn: !_w.moonOn), keepSel: true),
                ),
              ),
            ],
          ]),
          if (_w.moonOn && _conn.supportsFeed)
            Padding(
              padding: const EdgeInsets.only(top: Lc.s2),
              child: Text(
                'Moon tonight: ${_conn.info?.moon ?? (moonLight(DateTime.now()) * 100).round()} % lit. Night levels up to 10 % follow it.',
                style: LcText.small.copyWith(color: p.textSecondary),
              ),
            ),
          const SizedBox(height: Lc.s3),
          PointList(
            points: _w.points,
            ownRgb: _own,
            sun: _sun,
            onPick: (i) {
              setState(() => _sel = i);
              _chart.currentState?.reveal(_w.points[i].timeOn(_sun).toDouble());
              _preview(_w.points[i]);
            },
            onAdd: () {
              final t = largestGapMid(_w.points, _sun);
              _addPoint(t, (WaveCurve(_w.points, _sun).at(t.toDouble()) ?? 60).round());
              _chart.currentState?.reveal(t.toDouble());
            },
            onAddNow: () {
              final t = _nowSec.floor();
              _addPoint(t, (WaveCurve(_w.points, _sun).at(t.toDouble()) ?? 60).round());
              _chart.currentState?.reveal(t.toDouble());
            },
          ),
          if (_adv) ...[
            const SizedBox(height: Lc.s3),
            _sunCard(context),
          ],
        ],
      ],
    );
  }

  Widget _pulsesTab(BuildContext context, Color accent) {
    final p = Lc.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(Lc.s4, 0, Lc.s4, Lc.s5),
      children: [
        Text('Brightness rises and falls inside a time window. Where windows overlap, the first one wins.',
            style: LcText.small.copyWith(color: p.textSecondary)),
        for (var i = 0; i < _w.pulses.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: Lc.s3),
            child: PulseCard(
              key: ValueKey('pulse$i-${_w.pulses.length}'),
              number: i + 1,
              pulse: _w.pulses[i],
              accent: accent,
              advanced: _adv,
              onChanged: (u) => _set(_w.copyWith(pulses: [..._w.pulses]..[i] = u), keepSel: true),
              onDelete: () => _set(_w.copyWith(pulses: [..._w.pulses]..removeAt(i)), keepSel: true),
            ),
          ),
        const SizedBox(height: Lc.s3),
        if (_w.pulses.length < WaveProgram.maxPulses)
          OutlinedButton.icon(
            onPressed: () => _set(_w.copyWith(pulses: [..._w.pulses, const WavePulse()]), keepSel: true),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(_w.pulses.isEmpty ? 'Add a pulse' : 'Add another pulse'),
          ),
      ],
    );
  }

  Widget _templatesTab(BuildContext context, Color accent) {
    final p = Lc.of(context);
    final store = AppScope.of(context).store;
    final groups = <(String, List<WaveTemplate>)>[
      for (final g in templatesFor(store.aquarium).$1) (g, templatesFor(store.aquarium).$2.where((t) => t.group == g).toList()),
      if (store.waveTemplates.isNotEmpty) ('Yours', store.waveTemplates),
    ];
    return LayoutBuilder(builder: (context, box) {
      final cols = box.maxWidth > 560 ? 3 : 2;
      return ListView(
        padding: const EdgeInsets.fromLTRB(Lc.s4, 0, Lc.s4, Lc.s5),
        children: [
          Text('Tap one to start from it, then adjust. Long-press to copy, rename or delete.',
              style: LcText.small.copyWith(color: p.textSecondary)),
          for (final (title, list) in groups) ...[
            const SizedBox(height: Lc.s4),
            Text(title, style: LcText.bodyStrong.copyWith(color: p.textPrimary)),
            const SizedBox(height: Lc.s2),
            GridView.count(
              crossAxisCount: cols,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: Lc.s3,
              crossAxisSpacing: Lc.s3,
              childAspectRatio: 1.15,
              children: [
                for (final t in list)
                  GlassCard(
                    padding: const EdgeInsets.all(Lc.s3),
                    onTap: () => _applyTemplate(t),
                    onLongPress: () => _templateActions(t),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(child: WaveMini(wave: t.wave, ownRgb: _own, accent: accent)),
                      const SizedBox(height: Lc.s2),
                      Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: LcText.bodyStrong.copyWith(color: p.textPrimary, fontSize: 13.5)),
                      Text(t.builtIn ? t.detailText : 'Yours',
                          maxLines: 2, overflow: TextOverflow.ellipsis, style: LcText.small.copyWith(color: p.textSecondary, fontSize: 11.5, height: 1.25)),
                    ]),
                  ),
              ],
            ),
          ],
          const SizedBox(height: Lc.s4),
          OutlinedButton.icon(
            onPressed: _w.points.isEmpty ? null : _saveTemplate,
            icon: const Icon(Icons.bookmark_add_outlined, size: 18),
            label: const Text('Save this wave as a template'),
          ),
        ],
      );
    });
  }

  /// One chip per wave (each runs on some weekdays); "Days" picks the open one's days.
  Widget _slotBar(BuildContext context) {
    final p = Lc.of(context);
    final today = _conn.state?.waveSlot ?? -2;
    final shown = [for (var i = 0; i < WaveProgram.slots; i++) if (_week[i].used || i == _slot) i];
    final canAdd = shown.length < WaveProgram.slots;
    final free = _week.freeDays;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Lc.s3, 0, Lc.s2, Lc.s2),
      child: Row(children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final i in shown)
                Padding(
                  padding: const EdgeInsets.only(right: Lc.s2),
                  child: ChoiceChip(
                    selected: i == _slot,
                    avatar: i == today ? Icon(Icons.today_rounded, size: 16, color: p.textPrimary) : null,
                    label: Text(WaveDays.text(_week[i].days)),
                    tooltip: i == today ? 'Runs today' : null,
                    onSelected: (_) {
                      if (i != _slot) _stopPlayIfRunning();
                      setState(() {
                        _slot = i;
                        _sel = null;
                      });
                    },
                  ),
                ),
              if (canAdd)
                ActionChip(
                  avatar: const Icon(Icons.add_rounded, size: 18),
                  label: Text(free == 0 ? 'Other days' : WaveDays.text(free)),
                  tooltip: 'A different wave for other days',
                  onPressed: _addSlot,
                ),
            ]),
          ),
        ),
        TextButton.icon(
          onPressed: _daysSheet,
          icon: const Icon(Icons.edit_calendar_rounded, size: 18),
          label: const Text('Days'),
        ),
      ]),
    );
  }

  /// The weekdays of the open wave, and removing it.
  Future<void> _daysSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(builder: (c, setSheet) {
        final p = Lc.of(c);
        final accent = p.brand;
        final free = _week.freeDays;
        final canRemove = _week.slots.where((w) => w.used).length > 1 || _slot != 0;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Lc.s5, 0, Lc.s5, Lc.s4),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Days for this wave', style: LcText.heading.copyWith(color: p.textPrimary)),
              const SizedBox(height: Lc.s1),
              Text('A day taken here leaves the wave that had it. Dim days belong to another wave.',
                  style: LcText.small.copyWith(color: p.textSecondary)),
              const SizedBox(height: Lc.s4),
              Row(children: [
                for (final d in WaveDays.order)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: _DayDot(
                        label: WaveDays.short[d].substring(0, 2),
                        name: WaveDays.short[d],
                        on: _w.days >> d & 1 == 1,
                        elsewhere: _w.days >> d & 1 == 0 && free >> d & 1 == 0,
                        accent: accent,
                        onTap: () {
                          _toggleDay(d);
                          setSheet(() {});
                        },
                      ),
                    ),
                  ),
              ]),
              if (free != 0 && _week.slots.any((w) => w.used))
                Padding(
                  padding: const EdgeInsets.only(top: Lc.s3),
                  child: Text('No wave on ${WaveDays.text(free)}: the light keeps its own brightness then.',
                      style: LcText.small.copyWith(color: p.textSecondary)),
                ),
              const SizedBox(height: Lc.s4),
              Row(children: [
                if (canRemove)
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(c);
                      _removeSlot();
                    },
                    style: TextButton.styleFrom(foregroundColor: p.danger),
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: const Text('Remove this wave'),
                  ),
                const Spacer(),
                FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Done')),
              ]),
            ]),
          ),
        );
      }),
    );
  }

  Widget _sunCard(BuildContext context) {
    final p = Lc.of(context);
    final loc = _conn.config?.loc ?? _conn.info?.loc;
    final known = _conn.info?.date != null;
    return GlassCard(
      child: Row(children: [
        const Icon(Icons.wb_twilight_rounded, color: Color(0xFFFFC46B)),
        const SizedBox(width: Lc.s3),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Sunrise ${hhmm(_sun.rise ~/ 60)} · sunset ${hhmm(_sun.set ~/ 60)}',
                style: LcText.bodyStrong.copyWith(color: p.textPrimary)),
            Text(
              loc == null
                  ? 'No location on the light, so sun points use ${hhmm(360)} and ${hhmm(1080)}.'
                  : !known
                      ? 'The light needs the date from the app to follow the sun.'
                      : 'Today at ${loc.$1.toStringAsFixed(2)}, ${loc.$2.toStringAsFixed(2)}. Points can follow these.',
              style: LcText.small.copyWith(color: p.textSecondary),
            ),
          ]),
        ),
        TextButton(onPressed: _conn.isOnline ? _pickLocation : null, child: Text(loc == null ? 'Set' : 'Change')),
      ]),
    );
  }

  Widget _saveBar(BuildContext context, Color accent) {
    final p = Lc.of(context);
    return AnimatedSize(
      duration: Lc.settle,
      curve: Lc.curve,
      child: !_dirty
          ? const SizedBox(width: double.infinity)
          : Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(Lc.s3, Lc.s2, Lc.s3, Lc.s2),
              decoration: BoxDecoration(color: p.surfaceSolid, border: Border(top: BorderSide(color: p.border))),
              child: Row(children: [
                Expanded(
                  child: Text(
                    _conn.isOnline ? 'Unsaved changes' : 'Connect to save',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LcText.small.copyWith(color: p.textSecondary),
                  ),
                ),
                TextButton(onPressed: () => _setWeek(_saved), child: const Text('Discard')),
                const SizedBox(width: Lc.s1),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(Lc.touch, 46),
                    padding: const EdgeInsets.symmetric(horizontal: Lc.s4),
                  ),
                  onPressed: _canSave ? _save : null,
                  child: _saving
                      ? const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            LcLoader(size: 18),
                            SizedBox(width: Lc.s2),
                            Text('Saving…'),
                          ],
                        )
                      : const Text('Save to light'),
                ),
              ]),
            ),
    );
  }
}

class _ToggleChip extends StatelessWidget {
  final String label;
  final bool on;
  final Color accent;
  final VoidCallback onTap;
  const _ToggleChip({required this.label, required this.on, required this.accent, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    return Semantics(
      toggled: on,
      button: true,
      label: '$label follows the wave',
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: AnimatedContainer(
          duration: Lc.quick,
          padding: const EdgeInsets.symmetric(horizontal: Lc.s3, vertical: 6),
          decoration: BoxDecoration(
            color: on ? accent.withValues(alpha: 0.24) : p.surface,
            borderRadius: BorderRadius.circular(Lc.rPill),
            border: Border.all(color: on ? accent.withValues(alpha: 0.7) : p.border),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(on ? Icons.check_rounded : Icons.remove_rounded, size: 14, color: on ? p.textPrimary : p.textSecondary),
            const SizedBox(width: 4),
            Text(label, style: LcText.small.copyWith(fontSize: 12.5, color: on ? p.textPrimary : p.textSecondary, fontWeight: on ? FontWeight.w700 : FontWeight.w400)),
          ]),
        ),
      ),
    );
  }
}

/// One weekday of the open wave: filled when it runs that day, dimmed when
/// another wave has the day.
class _DayDot extends StatelessWidget {
  final String label, name;
  final bool on, elsewhere;
  final Color accent;
  final VoidCallback onTap;
  const _DayDot({required this.label, required this.name, required this.on, required this.elsewhere, required this.accent, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    return Semantics(
      toggled: on,
      button: true,
      label: '$name${elsewhere ? ', in another wave' : ''}',
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: AnimatedContainer(
          duration: Lc.quick,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on ? accent.withValues(alpha: 0.3) : p.surface,
            borderRadius: BorderRadius.circular(Lc.rPill),
            border: Border.all(color: on ? accent.withValues(alpha: 0.8) : p.border),
          ),
          child: Text(
            label,
            style: LcText.small.copyWith(
              fontSize: 12.5,
              fontWeight: on ? FontWeight.w700 : FontWeight.w400,
              color: on ? p.textPrimary : p.textSecondary.withValues(alpha: elsewhere ? 0.45 : 1),
            ),
          ),
        ),
      ),
    );
  }
}

class _UpdateBanner extends StatelessWidget {
  final String lightId;
  final String text;
  final bool soft; // a suggestion, not a blocker
  const _UpdateBanner({required this.lightId, required this.text, this.soft = false});

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Lc.s4, 0, Lc.s4, Lc.s2),
      child: GlassCard(
        tint: soft ? null : p.danger.withValues(alpha: 0.12),
        child: Row(children: [
          Expanded(
            child: Text(text, style: LcText.small.copyWith(color: p.textPrimary)),
          ),
          if (kOtaEnabled)
            TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => OtaScreen(lightId: lightId))),
              child: const Text('Update'),
            ),
        ]),
      ),
    );
  }
}

/// A short note above the editor, such as a wave that could not be read.
class _NoticeBanner extends StatelessWidget {
  final String text;
  const _NoticeBanner({required this.text});

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Lc.s4, 0, Lc.s4, Lc.s2),
      child: GlassCard(
        tint: p.danger.withValues(alpha: 0.12),
        child: Text(text, style: LcText.small.copyWith(color: p.textPrimary)),
      ),
    );
  }
}

class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner();

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Lc.s4, 0, Lc.s4, Lc.s2),
      child: Text('The light is offline. You can edit, and save once it connects.', style: LcText.small.copyWith(color: p.textSecondary)),
    );
  }
}

/// Shown in place of the chart when the wave has no points.
class EmptyHint extends StatelessWidget {
  final VoidCallback onAdd;
  const EmptyHint({super.key, required this.onAdd});

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('No points yet', style: LcText.heading.copyWith(color: p.textPrimary)),
        const SizedBox(height: Lc.s1),
        Text('Add a point, or pick a template below.', style: LcText.small.copyWith(color: p.textSecondary)),
        const SizedBox(height: Lc.s3),
        FilledButton.tonal(onPressed: onAdd, child: const Text('Add a point')),
      ]),
    );
  }
}
