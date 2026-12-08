import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:universal_ble/universal_ble.dart';

import '../../app_scope.dart';
import '../../ble/connection_manager.dart';
import '../../ble/protocol.dart';
import '../../models/home_models.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/lc_logo.dart';
import '../../widgets/light_orb.dart';

class _Found {
  final BleDevice device;
  final AdvertState? adv;
  _Found(this.device, this.adv);
  String get name => (device.name?.isNotEmpty ?? false) ? device.name! : 'Unnamed light';
}

/// 3-step guided wizard: 1. Radar scan, 2. Guided pairing, 3. Name & place.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> with SingleTickerProviderStateMixin {
  final Map<String, _Found> _found = {};
  StreamSubscription<BleDevice>? _sub;
  late final AnimationController _radar = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200))..repeat();

  bool _scanning = false;
  String? _adding;
  String? _error;
  int _step = 1; // 1 = discover, 2 = pair, 3 = name & place
  int _scanGen = 0; // so an old 20 s timer cannot stop a newer search
  ConnectionManager? _held; // set while this screen pauses auto-connect scanning

  @override
  void initState() {
    super.initState();
    _sub = UniversalBle.scanStream.listen(_onDevice);
    // the app's auto-connect scan pauses while this screen owns the radio
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final lights = AppScope.of(context).lights;
      _held = lights;
      await lights.holdScan();
      if (mounted) _start();
    });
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
      _step = 1;
    });
    try {
      await UniversalBle.startScan(scanFilter: ScanFilter(withServices: [LcUuids.service]));
      final gen = ++_scanGen;
      Future.delayed(const Duration(seconds: 20), () {
        if (gen == _scanGen) _stop();
      });
    } catch (e) {
      if (!mounted) return;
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
    final p = Lc.of(context);
    final ok = await showModalBottomSheet<bool>(
      context: context,
      builder: (c) => Padding(
        padding: const EdgeInsets.fromLTRB(Lc.s5, 0, Lc.s5, Lc.s5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                LightOrb(
                  color: Color(0xFF000000 | (f.adv?.rgb ?? 0x8B7CFF)),
                  on: f.adv?.on ?? true,
                  brightness: f.adv?.bright ?? 85,
                  glow: 0.6,
                  size: 44,
                ),
                const SizedBox(width: Lc.s4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Pair with ${f.name}', style: LcText.title.copyWith(color: p.textPrimary)),
                      Text('Step 2 of 3 · Security check', style: LcText.small.copyWith(color: p.textSecondary)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: Lc.s4),
            GlassCard(
              child: Text(
                'Your phone will ask for a 6-digit PIN. Enter 123456, unless you already changed this light\'s PIN.',
                style: LcText.body.copyWith(color: p.textPrimary),
              ),
            ),
            const SizedBox(height: Lc.s5),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Start pairing')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;

    await _stop();
    final id = f.device.deviceId;
    final known = scope.store.lightById(id);
    setState(() {
      _adding = id;
      _step = 2;
    });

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
        setState(() {
          _adding = null;
          _step = 1;
        });
        toast(context, conn.problem ?? 'Could not pair. Check the PIN and try again.');
      }
      return;
    }
    final mac = conn.info?.mac ?? '';
    // An entry for the same light under another id (an imported one, or the
    // same light added before): this one takes its place. Groups and scenes
    // go by MAC, so they carry over. Done even if the user left this screen
    // during pairing, so the light is not listed twice.
    final twin = mac.isEmpty ? null : scope.store.lights.where((l) => l.mac == mac && l.id != id).firstOrNull;
    if (twin != null) scope.store.replaceLightId(twin.id);
    if (!mounted) return;

    setState(() => _step = 3);
    final current = conn.config?.name ?? f.name;
    final result = await _askNameAndGroup(initialName: twin?.name ?? current, conn: conn);
    final picked = Protocol.fitName(result.name ?? '');
    final finalName = picked.isEmpty ? current : picked;

    // Waves that could not be read are defaults, not the light's own: keep
    // the waves stored before (this entry or its twin), or store no config.
    final before = scope.store.lightById(id)?.config ?? twin?.config;
    var config = conn.config?.copyWith(name: finalName);
    if (config != null && conn.supportsWave && !conn.wavesKnown) {
      config = before == null ? null : config.copyWith(waves: before.waves);
    }
    scope.store.upsertLight((scope.store.lightById(id) ??
            KnownLight(id: id, mac: mac, name: finalName, addedAt: DateTime.now().millisecondsSinceEpoch))
        .copyWith(mac: mac, name: finalName, config: config));

    if (result.groupId != null && mac.isNotEmpty) {
      final grp = scope.store.groups.where((g) => g.id == result.groupId).firstOrNull;
      if (grp != null && !grp.members.contains(mac)) {
        scope.store.saveGroup(grp.copyWith(members: [...grp.members, mac]));
      }
    }

    if (finalName != current) {
      try {
        await conn.send(Protocol.name(finalName));
      } catch (_) {
        if (mounted) toast(context, 'The light did not take the new name.');
      }
    }
    if (twin?.config != null) {
      try {
        await conn.applyConfig(twin!.config!);
      } catch (_) {}
    }
    if (mounted) Navigator.pop(context);
  }

  Future<({String? name, String? groupId})> _askNameAndGroup({
    required String initialName,
    required dynamic conn,
  }) async {
    final scope = AppScope.of(context);
    String? pickedGroup;

    // The typed name, or null when the sheet was closed without saving.
    final name = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      builder: (_) => WithTextController(
        initial: initialName,
        builder: (_, ctl) => StatefulBuilder(
          builder: (c, set) {
            final p = Lc.of(c);
            return Padding(
              padding: EdgeInsets.fromLTRB(Lc.s5, 0, Lc.s5, MediaQuery.of(c).viewInsets.bottom + Lc.s5),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Name this light', style: LcText.title.copyWith(color: p.textPrimary)),
                  const SizedBox(height: Lc.s1),
                  Text('Step 3 of 3 · Almost done', style: LcText.small.copyWith(color: p.textSecondary)),
                  const SizedBox(height: Lc.s4),
                  TextField(
                    controller: ctl,
                    autofocus: true,
                    maxLength: 20,
                    style: LcText.body.copyWith(color: p.textPrimary),
                    decoration: const InputDecoration(labelText: 'Name, like Desk lamp or Bedside'),
                  ),
                  if (scope.store.groups.isNotEmpty) ...[
                    const SizedBox(height: Lc.s2),
                    Text('Add to a room (optional)', style: LcText.small.copyWith(color: p.textSecondary)),
                    const SizedBox(height: Lc.s2),
                    Wrap(
                      spacing: Lc.s2,
                      runSpacing: Lc.s2,
                      children: [
                        for (final g in scope.store.groups)
                          ChoiceChip(
                            label: Text(g.name),
                            selected: pickedGroup == g.id,
                            onSelected: (v) => set(() => pickedGroup = v ? g.id : null),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: Lc.s4),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => conn.send(Protocol.identify()).catchError((_) {}),
                        icon: const Icon(Icons.flare_rounded, size: 18),
                        label: const Text('Blink'),
                      ),
                      const SizedBox(width: Lc.s3),
                      Expanded(
                        child: FilledButton(
                          onPressed: () => Navigator.pop(c, ctl.text.trim()),
                          child: const Text('Save light'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
    return (name: name, groupId: pickedGroup);
  }

  @override
  void dispose() {
    _radar.dispose();
    _sub?.cancel();
    _scanGen++;
    final held = _held;
    _stop().whenComplete(() => held?.releaseScan());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final store = AppScope.of(context).store;
    final list = _found.values.toList()..sort((a, b) => (b.device.rssi ?? -999).compareTo(a.device.rssi ?? -999));

    return Scaffold(
      body: Stack(
        children: [
          AmbientBleed(colors: [p.brand], intensity: 0.9),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(Lc.s2, Lc.s2, Lc.s4, Lc.s2),
                  child: Row(
                    children: [
                      IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.arrow_back_rounded)),
                      Expanded(child: Text('Add a light', style: LcText.heading.copyWith(color: p.textPrimary))),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: Lc.s3, vertical: Lc.s1),
                        decoration: BoxDecoration(
                          color: p.surface,
                          borderRadius: BorderRadius.circular(Lc.rPill),
                          border: Border.all(color: p.border),
                        ),
                        child: Text('Step $_step of 3', style: LcText.small.copyWith(color: p.textSecondary)),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(Lc.s4, Lc.s2, Lc.s4, Lc.s6),
                    children: [
                      SizedBox(
                        height: 210,
                        child: AnimatedBuilder(
                          animation: _radar,
                          builder: (context, _) => CustomPaint(
                            painter: _RadarPainter(
                              progress: _scanning ? _radar.value : 0.35,
                              color: p.brand,
                              scanning: _scanning,
                            ),
                            child: Center(
                              child: _scanning
                                  ? const LcLoader(size: 64)
                                  : const LcLogo(size: 58, showTile: true),
                            ),
                          ),
                        ),
                      ),
                      Text(
                        _scanning ? 'Looking for lights nearby' : 'Search finished',
                        textAlign: TextAlign.center,
                        style: LcText.title.copyWith(color: p.textPrimary),
                      ),
                      const SizedBox(height: Lc.s1),
                      Text(
                        'Keep the light powered and within a few meters.',
                        textAlign: TextAlign.center,
                        style: LcText.small.copyWith(color: p.textSecondary),
                      ),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: Lc.s3),
                          child: GlassCard(
                            tint: p.danger.withValues(alpha: 0.12),
                            child: Text(_error!, style: LcText.body.copyWith(color: p.danger)),
                          ),
                        ),
                      const SizedBox(height: Lc.s5),
                      for (final f in list) _row(f, store.lightById(f.device.deviceId) != null),
                      if (!_scanning && list.isEmpty)
                        GlassCard(
                          child: Text(
                            'No lights found. Check that the light has power and the BLE firmware, then search again.',
                            style: LcText.body.copyWith(color: p.textSecondary),
                          ),
                        ),
                      const SizedBox(height: Lc.s4),
                      if (!_scanning)
                        OutlinedButton.icon(
                          onPressed: _start,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Search again'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(_Found f, bool added) {
    final p = Lc.of(context);
    final busy = _adding == f.device.deviceId;
    final rssi = f.device.rssi ?? -100;
    final signal = rssi > -60 ? 'Strong signal' : rssi > -80 ? 'Good signal' : 'Weak signal';
    final tooNew = (f.adv?.proto ?? 1) > kProtoVersion;
    final disabled = added || busy || _adding != null || tooNew;

    return Padding(
      padding: const EdgeInsets.only(bottom: Lc.s3),
      child: GlassCard(
        padding: const EdgeInsets.all(Lc.s3),
        onTap: disabled ? null : () => _add(f),
        child: Row(
          children: [
            LightOrb(
              color: Color(0xFF000000 | (f.adv?.rgb ?? 0x8B7CFF)),
              on: f.adv?.on ?? false,
              brightness: f.adv?.bright ?? 100,
              glow: 0.45,
              size: 44,
            ),
            const SizedBox(width: Lc.s4),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(f.name, style: LcText.bodyStrong.copyWith(color: p.textPrimary)),
                  Text(tooNew ? 'Needs a newer app' : signal, style: LcText.small.copyWith(color: p.textSecondary)),
                ],
              ),
            ),
            if (busy)
              const LcLoader(size: 26)
            else if (added)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: Lc.s3, vertical: Lc.s1),
                decoration: BoxDecoration(color: p.surfaceHigh, borderRadius: BorderRadius.circular(Lc.rPill)),
                child: Text('Added', style: LcText.small.copyWith(color: p.textSecondary)),
              )
            else
              Icon(Icons.chevron_right_rounded, color: p.textSecondary),
          ],
        ),
      ),
    );
  }
}

class _RadarPainter extends CustomPainter {
  final double progress;
  final Color color;
  final bool scanning;

  const _RadarPainter({required this.progress, required this.color, required this.scanning});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxR = math.min(size.width, size.height) * 0.48;
    for (var i = 0; i < 3; i++) {
      final t = scanning ? (progress + i / 3) % 1.0 : 0.3 + i * 0.25;
      final r = 26 + (maxR - 26) * t;
      final alpha = scanning ? (1.0 - t) * 0.35 : 0.12;
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = color.withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(_RadarPainter o) => o.progress != progress || o.color != color || o.scanning != scanning;
}
