import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../data/store.dart';
import '../models/home_models.dart';
import '../models/light_config.dart';
import 'background_clock.dart';
import 'light_connection.dart';
import 'link.dart';
import 'presence.dart';

/// Keeps a [LightConnection] for every light in the store, reconnects lights
/// that drop (with backoff), and sends one command to many lights at once.
///
/// With a [scanner], lights connect on their own: while the app is in front
/// and a known light is offline, it scans, and connects a known light as soon
/// as its advertisement is seen (for example right after it is powered on).
/// When Bluetooth is turned back on, every light is tried again.
class ConnectionManager extends ChangeNotifier {
  final AppStore store;
  final LightLink Function(String deviceId) linkFactory;

  /// Android handles about 7 links; keep one free for adding a new light.
  static const maxLinks = 6;

  /// Finds lights nearby; null turns auto-connect by scan off (tests).
  final LightScanner? scanner;

  ConnectionManager(this.store,
      {LightLink Function(String)? linkFactory, this.scanner, this.seenRetryGap = const Duration(seconds: 5)})
      : linkFactory = linkFactory ?? UniversalBleLink.new {
    store.addListener(_syncWithStore);
    final sc = scanner;
    if (sc != null) {
      _seenSub = sc.seen.listen(_onSeen);
      _adapterSub = sc.adapterOn.listen(_onAdapter);
      sc.isAdapterOn().then((on) {
        _adapterOn = on;
        _updateScan();
      }).catchError((Object _) {});
    }
  }

  StreamSubscription<String>? _seenSub;
  StreamSubscription<bool>? _adapterSub;
  bool _adapterOn = false;
  bool _scanning = false;
  bool _scanBusy = false;
  int _scanHolds = 0;
  final Map<String, int> _lastTry = {};

  /// A seen light is not tried again sooner than this (it advertises ~10 times a second).
  final Duration seenRetryGap;

  final Map<String, LightConnection> _conns = {};
  final Map<String, Timer> _retry = {};
  final Map<String, int> _attempts = {};
  bool _active = true;
  bool _disposed = false;

  LightConnection of(String id) => _conns.putIfAbsent(id, () => _create(id));

  LightConnection? maybe(String id) => _conns[id];

  LightConnection? byMac(String mac) {
    final l = store.lightByMac(mac);
    return l == null ? null : of(l.id);
  }

  int get onlineCount => _conns.values.where((c) => c.isOnline).length;

  /// Links in use or being set up: what counts against [maxLinks].
  int get _busyLinks => _conns.values.where((c) => c.status != LinkStatus.offline).length;

  LightConnection _create(String id) {
    final c = LightConnection(linkFactory(id));
    var was = LinkStatus.offline;
    c.addListener(() {
      // a forgotten light, or a disposed manager, no longer reacts to its link
      if (_disposed || !identical(_conns[id], c)) return;
      if (c.status == LinkStatus.online) {
        _attempts[id] = 0;
        final s = c.state;
        store.noteDevice(id, name: c.config?.name, mac: c.info?.mac, config: _configToKeep(id, c), rgb: s?.shownRgb);
      }
      if (was == LinkStatus.online && c.status == LinkStatus.offline) _scheduleRetry(id);
      final changed = was != c.status;
      was = c.status;
      if (changed) _updateScan();
      notifyListeners();
    });
    return c;
  }

  /// The config to store for a light. While its waves could not be read,
  /// `config.waves` holds defaults: keep the waves stored before instead, or
  /// store no config yet, so an export never carries made-up waves.
  LightConfig? _configToKeep(String id, LightConnection c) {
    final cfg = c.config;
    if (cfg == null || !c.supportsWave || c.wavesKnown) return cfg;
    final old = store.lightById(id)?.config;
    if (old == null) return null;
    final kept = cfg.copyWith(waves: old.waves);
    // the same result as last time: hand over the stored object, so the
    // store can tell nothing changed without encoding both
    return jsonEncode(kept.toJson()) == jsonEncode(old.toJson()) ? old : kept;
  }

  /// Connect every known light (up to [maxLinks]), in parallel. Completes when
  /// every attempt has finished; failures retry on their own.
  Future<void> connectAll() async {
    _active = true;
    // the first check may have run before the Bluetooth permission was granted
    final sc = scanner;
    if (sc != null && !_adapterOn) {
      try {
        _adapterOn = await sc.isAdapterOn();
      } catch (_) {}
    }
    _updateScan();
    // Android sets the clocks of lights that ask while the app is closed
    if (store.lights.isNotEmpty && _adapterOn) BackgroundClock.start();
    await Future.wait([for (final l in store.lights) _tryConnect(l.id)]);
  }

  /// iOS names a light by a UUID it makes up when pairing. A light imported
  /// from an Android export has only its MAC there: it can't be reached until
  /// it is added from a scan, so it is neither tried nor scanned for.
  bool _reachable(String id) => defaultTargetPlatform != TargetPlatform.iOS || !isMac(id);

  /// Connect one light if a link is free, and retry later if it fails.
  /// [byUser] (a tap on "Connect"): also connects while paused, joins an
  /// attempt already under way, and throws when it fails, with the reason in
  /// the connection's `problem`.
  Future<void> _tryConnect(String id, {bool byUser = false}) async {
    if (!_reachable(id)) {
      if (!byUser) return;
      of(id).problem = 'Add this light again from a scan to use it on this phone.';
      throw StateError('not reachable on this phone');
    }
    final c = of(id);
    if (c.status != LinkStatus.offline) {
      if (byUser) await c.connect(); // waits for the attempt under way
      return;
    }
    if (!_active && !byUser) return;
    if (_busyLinks >= maxLinks) {
      _scheduleRetry(id); // a slot may free up later
      if (!byUser) return;
      c.problem = 'Too many lights are connected. Close one and try again.';
      throw StateError('no free link');
    }
    _lastTry[id] = DateTime.now().millisecondsSinceEpoch;
    try {
      await c.connect();
    } catch (_) {
      _scheduleRetry(id);
      if (byUser) rethrow;
    }
  }

  /// A Light Control device advertised. If it is a known light that is
  /// offline, connect now rather than at its next backoff retry.
  void _onSeen(String deviceId) {
    if (!_active) return;
    final id = _knownId(deviceId);
    if (id == null) return;
    final c = maybe(id);
    if (c != null && c.status != LinkStatus.offline) return;
    final last = _lastTry[id] ?? 0;
    if (DateTime.now().millisecondsSinceEpoch - last < seenRetryGap.inMilliseconds) return;
    _retry.remove(id)?.cancel();
    _attempts[id] = 0;
    _tryConnect(id);
  }

  /// Device IDs are MACs on Android; lights imported from a file may use another case.
  String? _knownId(String deviceId) {
    if (store.lightById(deviceId) != null) return deviceId;
    final low = deviceId.toLowerCase();
    for (final l in store.lights) {
      if (l.id.toLowerCase() == low) return l.id;
    }
    return null;
  }

  void _onAdapter(bool on) {
    final was = _adapterOn;
    _adapterOn = on;
    if (on && !was && _active) {
      // Bluetooth came back: try every light at once, without backoff
      for (final t in _retry.values) {
        t.cancel();
      }
      _retry.clear();
      _attempts.clear();
      _lastTry.clear();
      connectAll();
    }
    if (!on) _scanning = false; // the OS stops scans when Bluetooth goes off
    _updateScan();
  }

  /// Another screen (adding a light) needs the radio: stop auto-scan until
  /// [releaseScan]. Calls nest.
  Future<void> holdScan() async {
    _scanHolds++;
    await _updateScan();
  }

  void releaseScan() {
    if (_scanHolds > 0) _scanHolds--;
    _updateScan();
  }

  bool get _wantScan =>
      scanner != null &&
      _active &&
      _adapterOn &&
      _scanHolds == 0 &&
      _busyLinks < maxLinks &&
      store.lights.any((l) => _reachable(l.id) && maybe(l.id)?.status != LinkStatus.online);

  /// Start or stop the background scan to match [_wantScan].
  Future<void> _updateScan() async {
    final sc = scanner;
    if (sc == null || _scanBusy || _disposed) return;
    _scanBusy = true;
    try {
      // loop: the wish may change while a start or stop is in flight
      while (_wantScan != _scanning) {
        final start = _wantScan;
        try {
          if (start) {
            await sc.start();
          } else {
            await sc.stop();
          }
          _scanning = start;
        } catch (e) {
          debugPrint('Auto-connect scan ${start ? 'start' : 'stop'} failed: $e');
          break;
        }
      }
    } finally {
      _scanBusy = false;
    }
  }

  /// 2 s, 4 s, 8 s ... up to 60 s between tries, while the app is in front.
  void _scheduleRetry(String id) {
    if (!_active || store.lightById(id) == null) return;
    final n = (_attempts[id] ?? 0) + 1;
    _attempts[id] = n;
    _retry[id]?.cancel();
    _retry[id] = Timer(Duration(seconds: min(60, 1 << min(n, 6))), () => _tryConnect(id));
  }

  /// Try now: the user pulled to refresh or tapped "Connect".
  /// Throws when it fails; a retry is then scheduled as for any failed attempt.
  Future<void> retryNow(String id) async {
    _retry.remove(id)?.cancel();
    _attempts[id] = 0;
    await _tryConnect(id, byUser: true);
  }

  /// App went to the background: stop retrying (connections stay until the OS drops them).
  void pause() {
    _active = false;
    for (final t in _retry.values) {
      t.cancel();
    }
    _updateScan();
  }

  void resume() => connectAll();

  /// Send one op to several lights in parallel. Returns the MACs reached.
  Future<Set<String>> sendTo(Iterable<String> macs, Map<String, dynamic> Function(String mac) op) async {
    final reached = <String>{};
    await Future.wait(macs.map((mac) async {
      final c = byMac(mac);
      if (c == null || !c.isOnline) return;
      try {
        await c.send(op(mac));
        reached.add(mac);
      } catch (_) {}
    }));
    return reached;
  }

  /// Save the same waves (and the light location, when given) on several
  /// lights, so they run in step; their clocks come from the same phone. Lights
  /// with protocol 2 get slot 0 only. Returns the macs reached.
  Future<Set<String>> wavesTo(Iterable<String> macs, WaveWeek week, {(double, double)? loc}) async {
    final reached = <String>{};
    await Future.wait(macs.map((mac) async {
      final c = byMac(mac);
      if (c == null || !c.isOnline || !c.supportsWave) return;
      try {
        if (loc != null && c.supportsWeek) await c.setLocation(loc);
        await c.writeWaves(week);
        reached.add(mac);
      } catch (_) {}
    }));
    return reached;
  }

  void _syncWithStore() {
    final ids = store.lights.map((l) => l.id).toSet();
    for (final id in _conns.keys.toList()) {
      if (!ids.contains(id)) {
        _retry.remove(id)?.cancel();
        _lastTry.remove(id);
        final c = _conns.remove(id)!;
        // dispose on a later turn: this runs inside the store's notifyListeners
        c.disconnect().whenComplete(() => Future(c.dispose));
      }
    }
    _updateScan();
  }

  List<KnownLight> membersOf(LightGroup g) =>
      g.members.map(store.lightByMac).whereType<KnownLight>().toList();

  @override
  void dispose() {
    _disposed = true;
    store.removeListener(_syncWithStore);
    _seenSub?.cancel();
    _adapterSub?.cancel();
    if (_scanning) scanner?.stop().catchError((Object _) {});
    for (final t in _retry.values) {
      t.cancel();
    }
    for (final c in _conns.values) {
      c.dispose();
    }
    super.dispose();
  }
}
