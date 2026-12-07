import 'dart:async';

import 'package:flutter/foundation.dart';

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
  int mtu = 23;
  bool _disposed = false;

  bool get isOnline => status == LinkStatus.online;

  /// The firmware speaks a newer protocol than this app.
  bool get needsAppUpdate => (info?.proto ?? 0) > kProtoVersion;

  /// Connect, pair, subscribe, read everything, set the clock.
  Future<void> connect() async {
    if (status == LinkStatus.connecting || status == LinkStatus.pairing || isOnline) return;
    _set(LinkStatus.connecting);
    problem = null;
    try {
      await link.connect();
      mtu = await link.requestMtu(517);
      _set(LinkStatus.pairing);
      await link.pair();
      _connSub?.cancel();
      _connSub = link.connected.listen((up) {
        if (!up) _dropped();
      });
      final stream = await link.subscribe(LcUuids.state);
      _stateSub?.cancel();
      _stateSub = stream.listen(_onState);
      await refresh();
      await syncClock();
      _clockTimer?.cancel();
      _clockTimer = Timer.periodic(const Duration(hours: 6), (_) => syncClock());
      _set(LinkStatus.online);
    } catch (e) {
      problem = _describe(e);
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

  /// Read state, config and info again.
  Future<void> refresh() async {
    _onState(await link.read(LcUuids.state));
    config = Protocol.parseConfig(await link.read(LcUuids.config)) ?? config;
    info = Protocol.parseInfo(await link.read(LcUuids.info)) ?? info;
    _notify();
  }

  Future<DeviceInfo?> readInfo() async {
    info = Protocol.parseInfo(await link.read(LcUuids.info)) ?? info;
    _notify();
    return info;
  }

  Future<void> syncClock() => send(Protocol.time(DateTime.now()));

  void _onState(Uint8List bytes) {
    final v = Protocol.parseStateOrError(bytes);
    if (v is LightState) {
      state = v;
      _notify();
    } else if (v is DeviceError) {
      _errors.add(v.message);
    }
  }

  // ---------- Commands ----------
  // One write in flight per light. A command with a key replaces a waiting one
  // with the same key, so a dragged slider never piles up writes (same idea as
  // go()/run() in the web page of esp_32.ino).
  final List<(String?, Map<String, dynamic>, Completer<void>)> _queue = [];
  bool _busy = false;

  /// Send one op. [key] marks a slider stream: only its latest value is kept.
  Future<void> send(Map<String, dynamic> op, {String? key}) {
    if (key != null) {
      final i = _queue.indexWhere((q) => q.$1 == key);
      if (i >= 0) {
        final old = _queue[i];
        _queue[i] = (key, op, old.$3);
        return old.$3.future;
      }
    }
    final c = Completer<void>();
    _queue.add((key, op, c));
    _pump();
    return c.future;
  }

  Future<void> _pump() async {
    if (_busy || _queue.isEmpty) return;
    _busy = true;
    final (_, op, done) = _queue.removeAt(0);
    try {
      await link.write(LcUuids.command, Protocol.encode(op));
      done.complete();
    } catch (e) {
      done.completeError(e);
    }
    _busy = false;
    _pump();
  }

  /// Read config again after a change (state notifies don't carry it).
  Future<LightConfig?> reloadConfig() async {
    config = Protocol.parseConfig(await link.read(LcUuids.config)) ?? config;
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
    _teardown();
    problem = 'Connection lost.';
    _set(LinkStatus.offline);
  }

  Future<void> _teardown() async {
    _clockTimer?.cancel();
    await _stateSub?.cancel();
    await _connSub?.cancel();
    _stateSub = null;
    _connSub = null;
    for (final q in _queue) {
      if (!q.$3.isCompleted) q.$3.completeError(StateError('offline'));
    }
    _queue.clear();
    _busy = false;
  }

  Future<void> disconnect() async {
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
    _teardown();
    _errors.close();
    super.dispose();
  }
}
