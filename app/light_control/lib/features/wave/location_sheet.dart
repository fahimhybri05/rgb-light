import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/sun.dart';
import '../../core/wave_curve.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';

/// Where the light is, so it can work out sunrise and sunset. Returns the new
/// location, `(double.nan, double.nan)` to clear it, or null when cancelled.
Future<(double, double)?> pickLocation(BuildContext context, (double, double)? current) =>
    showModalBottomSheet<(double, double)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _LocationSheet(current: current),
    );

class _LocationSheet extends StatefulWidget {
  final (double, double)? current;
  const _LocationSheet({required this.current});

  @override
  State<_LocationSheet> createState() => _LocationSheetState();
}

class _LocationSheetState extends State<_LocationSheet> {
  late final _lat = TextEditingController(text: widget.current?.$1.toStringAsFixed(4) ?? '');
  late final _lon = TextEditingController(text: widget.current?.$2.toStringAsFixed(4) ?? '');
  bool _finding = false;
  String? _problem;

  @override
  void dispose() {
    _lat.dispose();
    _lon.dispose();
    super.dispose();
  }

  (double, double)? get _value {
    final a = double.tryParse(_lat.text.trim().replaceAll(',', '.'));
    final b = double.tryParse(_lon.text.trim().replaceAll(',', '.'));
    if (a == null || b == null || a < -90 || a > 90 || b < -180 || b > 180) return null;
    return (a, b);
  }

  Future<void> _usePhone() async {
    setState(() {
      _finding = true;
      _problem = null;
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw 'Location is off on this phone. Turn it on, or type the coordinates.';
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        throw 'Location access was not allowed. Type the coordinates instead.';
      }
      final pos = await Geolocator.getLastKnownPosition() ??
          await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(accuracy: LocationAccuracy.low, timeLimit: Duration(seconds: 20)),
          );
      if (!mounted) return; // the sheet closed while finding: its fields are gone
      // two decimals (about 1 km) is plenty for sun times
      _lat.text = pos.latitude.toStringAsFixed(2);
      _lon.text = pos.longitude.toStringAsFixed(2);
    } catch (e) {
      _problem = e is String ? e : 'Could not get this phone\'s location. Type the coordinates instead.';
    }
    if (mounted) setState(() => _finding = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final v = _value;
    final sun = v == null ? null : sunToday(v.$1, v.$2);
    return Padding(
      padding: EdgeInsets.fromLTRB(Lc.s4, 0, Lc.s4, Lc.s4 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Light location', style: LcText.heading.copyWith(color: p.textPrimary)),
        const SizedBox(height: Lc.s1),
        Text(
          'The light works out sunrise and sunset from this, every day, by itself. '
          'A town-level location is enough; it stays on the light.',
          style: LcText.small.copyWith(color: p.textSecondary),
        ),
        const SizedBox(height: Lc.s4),
        OutlinedButton.icon(
          onPressed: _finding ? null : _usePhone,
          icon: const Icon(Icons.my_location_rounded, size: 18),
          label: Text(_finding ? 'Finding this phone' : 'Use this phone\'s location'),
        ),
        if (_problem != null) ...[
          const SizedBox(height: Lc.s2),
          Text(_problem!, style: LcText.small.copyWith(color: p.danger)),
        ],
        const SizedBox(height: Lc.s3),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _lat,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
              decoration: const InputDecoration(labelText: 'Latitude', hintText: '52.52'),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(width: Lc.s3),
          Expanded(
            child: TextField(
              controller: _lon,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
              decoration: const InputDecoration(labelText: 'Longitude', hintText: '13.40'),
              onChanged: (_) => setState(() {}),
            ),
          ),
        ]),
        const SizedBox(height: Lc.s3),
        Text(
          sun != null
              ? 'Today there: sunrise ${hhmm(sun.rise ~/ 60)}, sunset ${hhmm(sun.set ~/ 60)} (this phone\'s time zone).'
              : 'Latitude −90 to 90, longitude −180 to 180. East and north are positive.',
          style: LcText.small.copyWith(color: p.textSecondary),
        ),
        const SizedBox(height: Lc.s4),
        Row(children: [
          if (widget.current != null)
            TextButton(
              onPressed: () => Navigator.pop(context, (double.nan, double.nan)),
              style: TextButton.styleFrom(foregroundColor: p.danger),
              child: const Text('Clear location'),
            ),
          const Spacer(),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          const SizedBox(width: Lc.s2),
          FilledButton(onPressed: v == null ? null : () => Navigator.pop(context, v), child: const Text('Save location')),
        ]),
      ]),
    );
  }
}
