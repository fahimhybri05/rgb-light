// What the app hands the Android home-screen widgets (WidgetData in
// LightWidgetProvider.kt reads these).
import 'package:flutter_test/flutter_test.dart';
import 'package:light_control/data/store.dart';
import 'package:light_control/features/widget/home_widget_bridge.dart';
import 'package:light_control/models/home_models.dart';
import 'package:light_control/models/light_state.dart';

void main() {
  AppStore store() {
    final s = AppStore(MemoryBackend());
    s.upsertLight(const KnownLight(id: 'aa:01', mac: 'aa:01', name: 'Tank', addedAt: 1));
    s.upsertLight(const KnownLight(id: 'aa:02', mac: 'aa:02', name: 'Shelf', addedAt: 2));
    s.upsertLight(const KnownLight(id: 'ios-uuid', mac: '', name: 'No MAC', addedAt: 3));
    s.saveGroup(const LightGroup(id: 'g1', name: 'Room', members: ['aa:01', 'aa:02', 'gone']));
    return s;
  }

  test('targets: each light with a MAC, then each group with its known members', () {
    final t = widgetTargets(store());
    expect(t.map((e) => e['id']), ['aa:01', 'aa:02', 'g1']);
    expect(t[0], {'id': 'aa:01', 'name': 'Tank', 'macs': ['aa:01'], 'group': false});
    expect(t[2]['macs'], ['aa:01', 'aa:02']);
    expect(t[2]['group'], true);
  });

  test('a widget acts on its own target, or the old shared one', () {
    final s = store();
    expect(targetMacs(s, 'aa:02'), ['aa:02']);
    expect(targetMacs(s, 'g1'), ['aa:01', 'aa:02', 'gone']);
    expect(targetMacs(s, 'unknown'), isEmpty);
    expect(targetMacs(s, ''), isEmpty);
    s.setWidgetTarget('aa:01');
    expect(targetMacs(s, ''), ['aa:01']);
    expect(targetMacs(s), ['aa:01']);
  });

  test('a light as the widget shows it: color shown, brightness in force', () {
    const st = LightState(on: true, r: 255, g: 128, b: 0, channels: 5, brightNow: 42);
    final w = widgetLight(st);
    expect(w['on'], 1);
    expect(w['rgb'], 0xFF0000); // green channel off
    expect(w['br'], 42);
    expect(w['reach'], 1);
  });
}
