import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../data/store.dart';
import '../models/home_models.dart';
import 'light_connection.dart';
import 'link.dart';

/// Keeps a [LightConnection] for every light in the store, reconnects lights
/// that drop (with backoff), and sends one command to many lights at once.
class ConnectionManager extends ChangeNotifier {
  final AppStore store;
  final LightLink Function(String deviceId) linkFactory;

  /// Android handles about 7 links; keep one free for adding a new light.
  static const maxLinks = 6;

  ConnectionManager(this.store, {LightLink Function(String)? linkFactory})
      : linkFactory = linkFactory ?? UniversalBleLink.new {
    store.addListener(_syncWithStore);
  }

  final Map<String, LightConnection> _conns = {};
  final Map<String, Timer> _retry = {};
  final Map<String, int> _attempts = {};
  bool _active = true;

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
      if (c.status == LinkStatus.online) {
        _attempts[id] = 0;
        final s = c.state;
        store.noteDevice(id, name: c.config?.name, mac: c.info?.mac, config: c.config, rgb: s?.shownRgb);
      }
      if (was == LinkStatus.online && c.status == LinkStatus.offline) _scheduleRetry(id);
      was = c.status;
      notifyListeners();
    });
    return c;
  }

  /// Connect every known light (up to [maxLinks]), in parallel. Completes when
  /// every attempt has finished; failures retry on their own.
  Future<void> connectAll() async {
    _active = true;
    await Future.wait([for (final l in store.lights) _tryConnect(l.id)]);
  }

  Future<void> _tryConnect(String id) async {
    final c = of(id);
    if (c.status != LinkStatus.offline || !_active) return;
    if (_busyLinks >= maxLinks) {
      _scheduleRetry(id); // a slot may free up later
      return;
    }
    try {
      await c.connect();
    } catch (_) {
      _scheduleRetry(id);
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
  Future<void> retryNow(String id) async {
    _retry[id]?.cancel();
    _attempts[id] = 0;
    await of(id).connect();
  }

  /// App went to the background: stop retrying (connections stay until the OS drops them).
  void pause() {
    _active = false;
    for (final t in _retry.values) {
      t.cancel();
    }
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

  void _syncWithStore() {
    final ids = store.lights.map((l) => l.id).toSet();
    for (final id in _conns.keys.toList()) {
      if (!ids.contains(id)) {
        _retry.remove(id)?.cancel();
        final c = _conns.remove(id)!;
        // dispose on a later turn: this runs inside the store's notifyListeners
        c.disconnect().whenComplete(() => Future(c.dispose));
      }
    }
  }

  List<KnownLight> membersOf(LightGroup g) =>
      g.members.map(store.lightByMac).whereType<KnownLight>().toList();

  @override
  void dispose() {
    store.removeListener(_syncWithStore);
    for (final t in _retry.values) {
      t.cancel();
    }
    for (final c in _conns.values) {
      c.dispose();
    }
    super.dispose();
  }
}
