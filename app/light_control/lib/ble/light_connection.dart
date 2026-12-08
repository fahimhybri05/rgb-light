import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/time_zone.dart';
import '../models/device_info.dart';
import '../models/light_config.dart';
import '../models/light_state.dart';
import 'link.dart';
import 'protocol.dart';

enum LinkStatus { offline, connecting, pairing, online }

/// One light: connect, pair, keep its state, config and info current, and send
/// commands. Listen to it for changes.
class LightConnection extends ChangeNotifier {
  final LightLink link;

  LightConnection(this.link);

  String get id => link.deviceId;

  LinkStatus status = LinkStatus.offline;
  LightState? state;
  LightConfig? config;
  DeviceInfo? info;

  /// Last failure (connect, pairing, protocol), in user words.
  String? problem;

  /// Rejected commands and other notices, for a toast.
  final _errors = StreamController<String>.broadcast();
  Stream<String> get errors => _errors.stream;

  StreamSubscription<Uint8List>? _stateSub;
  StreamSubscription<bool>? _connSub;
  Timer? _clockTimer;
  Timer? _dayTimer;
  Future<void>? _connecting;
  int mtu = 23;
  bool _disposed = false;

  /// Counts connect attempts. A drop, a disconnect or dispose moves it on, so
  /// an attempt still waiting on the light sees that it is no longer current
  /// and stops, instead of going online without its subscriptions.
  int _attempt = 0;

  bool get isOnline => status == LinkStatus.online;

  /// The firmware speaks a newer protocol than this app.
  bool get needsAppUpdate => (info?.proto ?? 0) > kProtoVersion;

  /// The firmware has the free-point wave (protocol 2). Older firmware needs an update for it.
  bool get supportsWave => (info?.proto ?? 0) >= kWaveProto;

  /// The firmware has weekday waves, sun points, styles and shapes, the date
  /// and time zone (protocol 3).
  bool get supportsWeek => (info?.proto ?? 0) >= kWeekProto;

  /// The firmware has feeding light (protocol 4).
  bool get supportsFeed => (info?.proto ?? 0) >= kFeedProto;

  /// Today's sunrise and sunset as the light works them out.
  SunTimes get sun => info?.sun ?? SunTimes.fallback;

  /// Wave revision of the last wave read; a different `wq` in a notify means read again.
  int _waveRev = -1;
  bool _waveReading = false;

  /// True once every wave slot has been read from this light. Until then
  /// `config.waves` holds the default waves, which the light may not have:
  /// the wave editor and export must not treat them as the light's own.
  bool get wavesKnown => _wavesKnown;
  bool _wavesKnown = false;

  /// Own wave writes under way, and a change seen meanwhile: the waves are
  /// read again once the writes are done, never between them.
  int _ownWaveWrites = 0;
  bool _waveStale = false;

  /// Connect, pair, subscribe, read everything, set the clock. A second call
  /// while connecting waits for the same attempt.
  Future<void> connect() {
    if (isOnline) return Future.value();
    return _connecting ??= _connect().whenComplete(() => _connecting = null);
  }

  void _alive() {
    if (_disposed) throw StateError('closed');
  }

  Future<void> _connect() async {
    final attempt = ++_attempt;
    // Call after every await: stops this attempt if the light was closed,
    // dropped or disconnected while it waited.
    void current() {
      _alive();
      if (attempt != _attempt || status == LinkStatus.offline) throw const _Aborted();
    }

    _set(LinkStatus.connecting);
    problem = null;
    try {
      await link.connect();
      current();
      mtu = await link.requestMtu(517);
      current();
      _set(LinkStatus.pairing);
      await link.pair();
      current();
      _connSub?.cancel();
      _connSub = link.connected.listen((up) {
        if (!up) _dropped();
      });
      final stream = await link.subscribe(LcUuids.state);
      current();
      _stateSub?.cancel();
      _stateSub = stream.listen(_onState);
      await refresh();
      current();
      await syncClock();
      current();
      if (supportsWeek) await readInfo(); // the date is known now: today's sun times
      current();
      _clockTimer?.cancel();
      _clockTimer = Timer.periodic(const Duration(hours: 6), (_) => _resync());
      _armDayTimer();
      _set(LinkStatus.online);
    } catch (e) {
      // A dropped attempt keeps the reason the drop gave ("Connection lost.")
      problem = e is _Aborted ? (problem ?? 'Connection lost.') : _describe(e);
      await _teardown();
      try {
        await link.disconnect(); // don't leave the OS link up behind an "offline" light
      } catch (_) {}
      _set(LinkStatus.offline);
      rethrow;
    }
  }

  String _describe(Object e) {
    final s = e.toString().toLowerCase();
    if (s.contains('pair') || s.contains('auth') || s.contains('bond')) {
      return 'Pairing failed. Check the PIN and try again.';
    }
    if (s.contains('timeout')) return 'The light did not answer. Move closer and try again.';
    return 'Could not connect: $e';
  }

  /// Read state, config, info and the wave again.
  Future<void> refresh() async {
    info = Protocol.parseInfo(await link.read(LcUuids.info)) ?? info;
    _onState(await link.read(LcUuids.state));
    final c = Protocol.parseConfig(await link.read(LcUuids.config));
    if (c != null) config = supportsWave ? c.copyWith(waves: config?.waves ?? c.waves) : c;
    if (supportsWave) await _readWaveOnConnect();
    _notify();
  }

  /// The phone may still have the light's service list from older firmware,
  /// without `wave`: then clear the cache, look again and retry once. A light
  /// whose wave still can't be read stays connected; only the wave editor can't
  /// save to it.
  Future<void> _readWaveOnConnect() async {
    try {
      await readWave();
      return;
    } catch (e) {
      debugPrint('Wave read failed ($e); clearing the GATT cache and trying again');
    }
    try {
      await link.rediscover();
      await readWave();
    } catch (e) {
      debugPrint('Wave still unreadable after rediscovery: $e');
      _errors.add('Could not read the light wave. Turn Bluetooth off and on, then reconnect.');
    }
  }

  /// Read the waves into [config]: 3 slots (protocol 3), or slot 0 (protocol 2).
  /// Throws [FormatException] when a slot cannot be decoded; [config] then
  /// keeps what it had, and [wavesKnown] does not change.
  Future<WaveWeek?> readWave() async {
    if (!supportsWave) return config?.waves;
    final rev = state?.waveRev ?? -1;
    final n = supportsWeek ? WaveProgram.slots : 1;
    var week = const WaveWeek([WaveProgram(), WaveProgram.unused, WaveProgram.unused]);
    for (var i = 0; i < n; i++) {
      final w = WaveProgram.decode(await link.read(LcUuids.waves[i]));
      if (w == null) throw FormatException('The light sent a wave the app cannot read (slot $i).');
      week = week.withSlot(i, w);
    }
    _waveRev = rev;
    _wavesKnown = true;
    config = (config ?? LightConfig(name: '')).copyWith(waves: week);
    _notify();
    return week;
  }

  /// Save the wave of [slot] on the light. Waits for the write, then keeps it in
  /// [config]. A protocol 2 light has only slot 0, and gets sun points at
  /// 06:00/18:00-based times, smooth styles and breathing pulses.
  Future<void> writeWave(WaveProgram w, {int slot = 0}) async {
    if (!supportsWave) throw StateError('Update the light\'s firmware to use this wave.');
    if (!supportsWeek && slot != 0) throw StateError('Update the light\'s firmware to use weekday waves.');
    if (!supportsFeed) w = w.copyWith(moonOn: false); // firmware 2.2.0 refuses the moon flag
    final bytes = supportsWeek ? w.encode() : w.encode(format: 1, sun: sun);
    _ownWaveWrites++;
    try {
      await _enqueue('wave$slot', LcUuids.waves[slot], bytes);
      final cur = config ?? LightConfig(name: '');
      config = cur.copyWith(waves: cur.waves.withSlot(slot, w));
      _waveStale = true; // read back once all writes are done: what the light keeps
      _notify();
    } finally {
      _ownWaveWrites--;
      if (_ownWaveWrites == 0) Future.microtask(_rereadIfStale);
    }
  }

  void _rereadIfStale() {
    if (_waveStale && _ownWaveWrites == 0 && !_disposed && isOnline) _rereadWave();
  }

  void _rereadWave() {
    if (_waveReading || _ownWaveWrites > 0) {
      _waveStale = true;
      return;
    }
    _waveStale = false;
    _waveReading = true;
    readWave().catchError((_) => null).whenComplete(() {
      _waveReading = false;
      _rereadIfStale(); // changed again while reading
    });
  }

  /// Save all wave slots (only slot 0 on a protocol 2 light).
  Future<void> writeWaves(WaveWeek week) async {
    for (var i = 0; i < (supportsWeek ? WaveProgram.slots : 1); i++) {
      await writeWave(week[i], slot: i);
    }
  }

  /// Apply a whole config (import, copy): the settings, then the waves on their
  /// own characteristics. Firmware without the new wave keeps its own wave.
  Future<void> applyConfig(LightConfig c, {bool withName = false}) async {
    await send(Protocol.config(c, withName: withName));
    if (supportsWave) await writeWaves(c.waves);
    await reloadConfig();
    if (supportsWeek) await readInfo();
  }

  /// Where the light is, for sunrise and sunset points (protocol 3). Null clears it.
  Future<void> setLocation((double, double)? loc) async {
    if (!supportsWeek) throw StateError('Update the light\'s firmware to use sunrise and sunset.');
    await send(loc == null ? Protocol.clearLocation() : Protocol.location(loc.$1, loc.$2));
    await reloadConfig();
    await readInfo();
  }

  Future<DeviceInfo?> readInfo() async {
    info = Protocol.parseInfo(await link.read(LcUuids.info)) ?? info;
    _notify();
    return info;
  }

  /// Clock again, and today's sun and date. Errors only logged: a timer runs it.
  void _resync() {
    if (!isOnline) return;
    syncClock()
        .then((_) => supportsWeek ? readInfo() : null)
        .catchError((Object e) {
          debugPrint('Clock sync failed: $e');
          return null;
        });
  }

  /// Just after local midnight: the new day's sun times, date and weekday.
  void _armDayTimer() {
    _dayTimer?.cancel();
    final now = DateTime.now();
    final next = DateTime(now.year, now.month, now.day + 1, 0, 0, 30);
    _dayTimer = Timer(next.difference(now), () {
      _resync();
      if (isOnline) _armDayTimer();
    });
  }

  /// Send the phone's time, with the date and time zone rule (older firmware
  /// reads only the time of day).
  Future<void> syncClock() {
    String? tz;
    try {
      tz = posixTz();
    } catch (_) {}
    return send(Protocol.time(DateTime.now(), tz: tz));
  }

  void _onState(Uint8List bytes) {
    final v = Protocol.parseStateOrError(bytes);
    if (v is LightState) {
      state = v;
      // another phone (or a factory reset) changed the wave: read it again
      if (supportsWave && v.waveRev >= 0 && _waveRev >= 0 && v.waveRev != _waveRev) _rereadWave();
      _notify();
    } else if (v is DeviceError) {
      _errors.add(v.message);
    }
  }

  // ---------- Commands ----------
  // One write in flight per light. A command with a key replaces a waiting one
  // with the same key, so a dragged slider never piles up writes (same idea as
  // go()/run() in the web page of esp_32.ino).
  // Wave writes go through the same queue, so they stay in order with commands.
  final List<(String?, String, Uint8List, Completer<void>)> _queue = [];
  bool _busy = false;

  /// Send one op. [key] marks a slider stream: only its latest value is kept.
  Future<void> send(Map<String, dynamic> op, {String? key}) =>
      _enqueue(key, LcUuids.command, Protocol.encode(op));

  /// Moves on at every teardown. A write that started before it belongs to
  /// the old link: when it ends, it must not touch [_busy] or start the next
  /// write, or two writes could be in flight on the new link.
  int _queueEpoch = 0;

  Future<void> _enqueue(String? key, String characteristic, Uint8List bytes) {
    if (key != null) {
      final i = _queue.indexWhere((q) => q.$1 == key);
      if (i >= 0) {
        // The new value goes to the back of the queue, so it is never sent
        // before a command queued after the old value (a preset tapped after
        // a slider moved). Waiting callers keep the same future.
        final old = _queue.removeAt(i);
        _queue.add((key, characteristic, bytes, old.$4));
        return old.$4.future;
      }
    }
    final c = Completer<void>();
    _queue.add((key, characteristic, bytes, c));
    _pump();
    return c.future;
  }

  Future<void> _pump() async {
    if (_busy || _queue.isEmpty) return;
    _busy = true;
    final epoch = _queueEpoch;
    final (_, characteristic, bytes, done) = _queue.removeAt(0);
    try {
      await link.write(characteristic, bytes);
      if (!done.isCompleted) done.complete();
    } catch (e) {
      if (!done.isCompleted) done.completeError(e);
    }
    if (epoch != _queueEpoch) return; // the link went down meanwhile: a newer pump owns the queue
    _busy = false;
    _pump();
  }

  /// Read config again after a change (state notifies don't carry it).
  Future<LightConfig?> reloadConfig() async {
    final c = Protocol.parseConfig(await link.read(LcUuids.config));
    if (c != null) config = supportsWave && config != null ? c.copyWith(waves: config!.waves) : c;
    _notify();
    return config;
  }

  /// Optimistic local update while a slider moves; the notify confirms it.
  void preview(LightState s) {
    state = s;
    _notify();
  }

  // ---------- Disconnect ----------
  void _dropped() {
    if (status == LinkStatus.offline) return;
    _attempt++; // a connect attempt still running stops at its next step
    _teardown();
    problem = 'Connection lost.';
    _set(LinkStatus.offline);
  }

  Future<void> _teardown() async {
    _clockTimer?.cancel();
    _dayTimer?.cancel();
    await _stateSub?.cancel();
    await _connSub?.cancel();
    _stateSub = null;
    _connSub = null;
    for (final q in _queue) {
      if (!q.$4.isCompleted) q.$4.completeError(StateError('offline'));
    }
    _queue.clear();
    _queueEpoch++;
    _busy = false;
    // The next link must read the waves in full; an old revision would make
    // a notify on the new link start a second read that races the first.
    _waveRev = -1;
  }

  Future<void> disconnect() async {
    _attempt++;
    await _teardown();
    try {
      await link.disconnect();
    } catch (_) {}
    _set(LinkStatus.offline);
  }

  void _set(LinkStatus s) {
    status = s;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _attempt++;
    final up = status != LinkStatus.offline;
    _teardown();
    // Close the OS link too, or it stays up with nothing listening to it
    if (up) {
      try {
        link.disconnect().catchError((Object _) {});
      } catch (_) {}
    }
    _errors.close();
    super.dispose();
  }
}

/// A connect attempt that was dropped or replaced while it waited.
class _Aborted implements Exception {
  const _Aborted();
  @override
  String toString() => 'Connection lost.';
}
