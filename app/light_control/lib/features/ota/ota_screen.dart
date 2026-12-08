import 'dart:convert';

import 'package:battery_plus/battery_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../app_scope.dart';
import '../../ble/ota_service.dart';
import '../../models/device_info.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/lc_logo.dart';

/// Firmware shipped inside the app: assets/firmware/light_control.bin plus
/// version.json ({"version":"2.0.0"}). Missing when the app was built without it.
class BundledFirmware {
  final String version;
  final Uint8List bytes;
  BundledFirmware(this.version, this.bytes);

  static Future<BundledFirmware?> load() async {
    try {
      final v = jsonDecode(await rootBundle.loadString('assets/firmware/version.json'));
      final b = await rootBundle.load('assets/firmware/light_control.bin');
      return BundledFirmware('${v['version']}', b.buffer.asUint8List());
    } catch (_) {
      return null;
    }
  }
}

/// Update one light's firmware over Bluetooth.
class OtaScreen extends StatefulWidget {
  final String lightId;
  const OtaScreen({super.key, required this.lightId});

  @override
  State<OtaScreen> createState() => _OtaScreenState();
}

enum _Phase { choose, sending, done, failed }

class _OtaScreenState extends State<OtaScreen> {
  BundledFirmware? _bundled;
  Uint8List? _image;
  String _version = '';
  String _source = '';
  _Phase _phase = _Phase.choose;
  double _progress = 0;
  String? _message;
  OtaService? _ota;

  @override
  void initState() {
    super.initState();
    BundledFirmware.load().then((b) {
      if (!mounted || b == null) return;
      setState(() {
        _bundled = b;
        _image = b.bytes;
        _version = b.version;
        _source = 'Included with the app';
      });
    });
  }

  Future<void> _pick() async {
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty) return;
    final f = files.first;
    if (!f.name.endsWith('.bin')) {
      if (mounted) toast(context, 'Choose the firmware .bin file (light_control.ino.bin).');
      return;
    }
    final bytes = await f.xFile.readAsBytes();
    // ESP32 app images start with the magic byte 0xE9
    if (bytes.isEmpty || bytes[0] != 0xE9) {
      if (mounted) toast(context, 'This is not an ESP32 firmware image. Use light_control.ino.bin, not the merged file.');
      return;
    }
    setState(() {
      _image = bytes;
      _version = 'from file';
      _source = f.name;
    });
  }

  Future<void> _start() async {
    final conn = AppScope.of(context).lights.of(widget.lightId);
    final battery = Battery();
    try {
      final level = await battery.batteryLevel;
      final state = await battery.batteryState;
      if (level < 30 && state != BatteryState.charging && state != BatteryState.full) {
        if (mounted) toast(context, 'Charge your phone to at least 30% first. An update takes a few minutes.');
        return;
      }
    } catch (_) {}
    if (!conn.isOnline) {
      if (mounted) toast(context, 'Connect to the light first.');
      return;
    }
    setState(() {
      _phase = _Phase.sending;
      _progress = 0;
    });
    await WakelockPlus.enable();
    _ota = OtaService(conn);
    try {
      await _ota!.run(_image!, _version, (p) {
        if (mounted) setState(() => _progress = p);
      });
      if (!mounted) return;
      setState(() {
        _phase = _Phase.done;
        _message = 'The light is restarting with the new firmware. It reconnects in a few seconds.';
      });
    } on OtaException catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.failed;
        _message = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.failed;
        _message = 'The update stopped: $e. The light keeps its current firmware.';
      });
    } finally {
      await WakelockPlus.disable();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final conn = AppScope.of(context).lights.of(widget.lightId);
    final current = conn.info?.fw ?? '?';
    final newer = _bundled != null && _image == _bundled!.bytes && compareVersions(_bundled!.version, current) > 0;
    return PopScope(
      canPop: _phase != _Phase.sending,
      child: Scaffold(
        appBar: AppBar(title: const Text('Update firmware')),
        body: ListView(
          padding: const EdgeInsets.all(Lc.s4),
          children: [
            Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('Installed: $current', style: LcText.body.copyWith(color: p.textPrimary)),
                const SizedBox(height: Lc.s1),
                Text(_image == null ? 'No firmware chosen' : 'New: $_version ($_source)', style: LcText.body.copyWith(color: p.textPrimary)),
                if (_bundled != null && _image == _bundled!.bytes && !newer)
                  Text('This light already has this version or newer.', style: LcText.small.copyWith(color: p.textSecondary)),
                const SizedBox(height: Lc.s3),
                if (_phase == _Phase.choose)
                  OutlinedButton(onPressed: _pick, child: const Text('Choose a .bin file')),
              ]),
            ),
            const SizedBox(height: Lc.s4),
            if (_phase == _Phase.sending) ...[
              Panel(
                child: Column(
                  children: [
                    LcLoader(size: 84, progress: _progress),
                    const SizedBox(height: Lc.s3),
                    Text('${(_progress * 100).round()}%', style: LcText.title.copyWith(color: p.textPrimary)),
                    const SizedBox(height: Lc.s3),
                    LinearProgressIndicator(value: _progress, minHeight: 8, borderRadius: BorderRadius.circular(4)),
                    const SizedBox(height: Lc.s3),
                    Text(
                      'Sending firmware over Bluetooth. Keep your phone near the light and this screen open.',
                      textAlign: TextAlign.center,
                      style: LcText.small.copyWith(color: p.textSecondary),
                    ),
                    const SizedBox(height: Lc.s4),
                    OutlinedButton(onPressed: () => _ota?.cancel(), child: const Text('Cancel update')),
                  ],
                ),
              ),
              const SizedBox(height: Lc.s3),
            ],
            if (_message != null)
              Text(_message!, style: LcText.body.copyWith(color: _phase == _Phase.failed ? p.danger : p.textPrimary)),
            if (_phase == _Phase.choose) ...[
              Text('Takes 2 to 4 minutes. The light keeps working until it restarts at the end. '
                  'If anything goes wrong, it keeps its current firmware.',
                  style: LcText.small),
              const SizedBox(height: Lc.s5),
              FilledButton(onPressed: _image == null ? null : _start, child: const Text('Install update')),
            ],
            if (_phase == _Phase.done || _phase == _Phase.failed) ...[
              const SizedBox(height: Lc.s5),
              FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
            ],
          ],
        ),
      ),
    );
  }
}
