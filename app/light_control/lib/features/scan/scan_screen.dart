import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:universal_ble/universal_ble.dart';

import '../../app_scope.dart';
import '../../ble/protocol.dart';
import '../../models/home_models.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/arch_window.dart';
import '../../widgets/common.dart';

class _Found {
  final BleDevice device;
  final AdvertState? adv;
  _Found(this.device, this.adv);
  String get name => (device.name?.isNotEmpty ?? false) ? device.name! : 'Unnamed light';
}

/// Find lights nearby, pair with one, name it.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final Map<String, _Found> _found = {};
  StreamSubscription<BleDevice>? _sub;
  bool _scanning = false;
  String? _adding; // device being paired
  String? _error;

  @override
  void initState() {
    super.initState();
    _sub = UniversalBle.scanStream.listen(_onDevice);
    _start();
  }

  void _onDevice(BleDevice d) {
    AdvertState? adv;
    for (final m in d.manufacturerDataList) {
      if (m.companyId == kCompanyId) adv = Protocol.parseAdvert(m.payload);
    }
    if (!mounted) return;
    setState(() => _found[d.deviceId] = _Found(d, adv));
  }

  Future<void> _start() async {
    setState(() {
      _error = null;
      _scanning = true;
    });
    try {
      await UniversalBle.startScan(scanFilter: ScanFilter(withServices: [LcUuids.service]));
      // Scanning drains the battery: stop after 20 s; the user can search again
      Future.delayed(const Duration(seconds: 20), _stop);
    } catch (e) {
      setState(() {
        _scanning = false;
        _error = 'Could not search. Check that Bluetooth is on and allowed for Light Control.';
      });
    }
  }

  Future<void> _stop() async {
    if (!_scanning) return;
    try {
      await UniversalBle.stopScan();
    } catch (_) {}
    if (mounted) setState(() => _scanning = false);
  }

  Future<void> _add(_Found f) async {
    final scope = AppScope.of(context);
    final ok = await confirm(
      context,
      title: 'Pair with ${f.name}',
      body: 'Your phone will ask for a PIN. Enter the light\'s PIN: 123456, unless you changed it.',
      action: 'Pair',
    );
    if (!ok || !mounted) return;
    await _stop();
    final id = f.device.deviceId;
    final known = scope.store.lightById(id);
    setState(() => _adding = id);
    if (known == null) {
      scope.store.upsertLight(KnownLight(
        id: id,
        mac: '',
        name: f.name,
        lastRgb: f.adv?.rgb ?? 0xFFFFFF,
        addedAt: DateTime.now().millisecondsSinceEpoch,
      ));
    }
    final conn = scope.lights.of(id);
    try {
      await conn.connect();
    } catch (_) {
      if (known == null) scope.store.removeLight(id);
      if (mounted) {
        setState(() => _adding = null);
        toast(context, conn.problem ?? 'Could not pair.');
      }
      return;
    }
    if (!mounted) return;
    // A light imported earlier (same MAC, other ID) becomes this one
    final mac = conn.info?.mac ?? '';
    final twin = scope.store.lightByMac(mac);
    if (twin != null && twin.id != id) scope.store.removeLight(twin.id);
    final current = conn.config?.name ?? f.name;
    final name = await askText(context,
        title: 'Name this light', label: 'Name, like Desk or Aquarium', initial: twin?.name ?? current, action: 'Save name');
    final finalName = (name == null || name.isEmpty) ? current : name;
    scope.store.upsertLight((scope.store.lightById(id) ??
            KnownLight(id: id, mac: mac, name: finalName, addedAt: DateTime.now().millisecondsSinceEpoch))
        .copyWith(mac: mac, name: finalName, config: conn.config?.copyWith(name: finalName)));
    if (finalName != current) {
      try {
        await conn.send(Protocol.name(finalName));
      } catch (_) {}
    }
    // Apply a config remembered from an import, if any
    if (twin?.config != null) {
      try {
        await conn.send(Protocol.config(twin!.config!));
        await conn.reloadConfig();
      } catch (_) {}
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    final list = _found.values.toList()..sort((a, b) => (b.device.rssi ?? -999).compareTo(a.device.rssi ?? -999));
    return Scaffold(
      appBar: AppBar(title: const Text('Add a light')),
      body: ListView(
        padding: const EdgeInsets.all(Lc.s4),
        children: [
          Text(
            _scanning ? 'Searching for lights nearby' : 'Search finished',
            style: LcText.heading,
          ),
          const SizedBox(height: Lc.s1),
          Text('Keep the light powered and within a few meters.', style: LcText.small),
          const SizedBox(height: Lc.s3),
          if (_scanning) const LinearProgressIndicator(minHeight: 2),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: Lc.s3), child: Text(_error!, style: LcText.body.copyWith(color: Lc.ember))),
          const SizedBox(height: Lc.s4),
          for (final f in list) _row(f, store.lightById(f.device.deviceId) != null),
          if (!_scanning && list.isEmpty)
            Text('No lights found. Check the light has power and the BLE firmware, then search again.',
                style: LcText.body.copyWith(color: Lc.ash)),
          const SizedBox(height: Lc.s5),
          if (!_scanning) OutlinedButton(onPressed: _start, child: const Text('Search again')),
        ],
      ),
    );
  }

  Widget _row(_Found f, bool added) {
    final busy = _adding == f.device.deviceId;
    final rssi = f.device.rssi ?? -100;
    final signal = rssi > -60 ? 'Strong signal' : rssi > -80 ? 'Good signal' : 'Weak signal';
    final tooNew = (f.adv?.proto ?? 1) > kProtoVersion;
    return Padding(
      padding: const EdgeInsets.only(bottom: Lc.s3),
      child: Material(
        color: Lc.twilight,
        borderRadius: BorderRadius.circular(Lc.rPanel),
        child: InkWell(
          borderRadius: BorderRadius.circular(Lc.rPanel),
          onTap: added || busy || _adding != null || tooNew ? null : () => _add(f),
          child: Padding(
            padding: const EdgeInsets.all(Lc.s3),
            child: Row(
              children: [
                SizedBox(
                  width: 40,
                  height: 56,
                  child: ArchWindow(
                    color: Color(0xFF000000 | (f.adv?.rgb ?? 0x3A3656)),
                    on: f.adv?.on ?? false,
                    brightness: f.adv?.bright ?? 100,
                    glow: 0.3,
                  ),
                ),
                const SizedBox(width: Lc.s4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(f.name, style: LcText.bodyStrong),
                      Text(tooNew ? 'Needs a newer app' : signal, style: LcText.small),
                    ],
                  ),
                ),
                if (busy)
                  const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                else if (added)
                  Text('Added', style: LcText.small)
                else
                  const Icon(Icons.chevron_right, color: Lc.ash),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
