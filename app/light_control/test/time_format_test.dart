import 'package:flutter_test/flutter_test.dart';
import 'package:light_control/core/time_format.dart';
import 'package:light_control/core/wave_curve.dart';
import 'package:light_control/core/wave_templates.dart';
import 'package:light_control/data/store.dart';

void main() {
  tearDown(() => appUse24h = true);

  test('24-hour clock', () {
    appUse24h = true;
    expect(hhmm(0), '00:00');
    expect(hhmm(18 * 60 + 5), '18:05');
    expect(hhmmss(13 * 3600 + 7), '13:00:07');
    expect(hhmmss(13 * 3600, short: true, compact: true), '13:00');
  });

  test('12-hour clock with AM/PM', () {
    appUse24h = false;
    expect(hhmm(0), '12:00 AM');
    expect(hhmm(12 * 60), '12:00 PM');
    expect(hhmm(18 * 60 + 5), '6:05 PM');
    expect(hhmm(24 * 60, compact: true), '12 AM');
    expect(hhmmss(13 * 3600 + 7), '1:00:07 PM');
    expect(hhmmss(9 * 3600 + 1800, short: true), '9:30 AM');
    expect(hhmmss(9 * 3600, short: true, compact: true), '9 AM');
    expect(kWaveTemplates.firstWhere((t) => t.id == 'aq-low-tech').detailText, 'No CO₂: 6 hours at 60 %, 11:30 AM to 5:00 PM');
  });

  test('the setting is saved with the app data', () {
    final a = AppStore(MemoryBackend());
    expect(a.timeFormat, '24h');
    a.setTimeFormat('12h');
    a.setTimeFormat('bogus');
    expect(a.timeFormat, '12h');
    final b = AppStore(MemoryBackend())..fromJson(a.toJson());
    expect(b.timeFormat, '12h');
  });
}
