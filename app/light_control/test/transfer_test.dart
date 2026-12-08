import 'package:flutter_test/flutter_test.dart';
import 'package:light_control/data/store.dart';
import 'package:light_control/data/transfer.dart';
import 'package:light_control/models/home_models.dart';
import 'package:light_control/models/light_config.dart';

AppStore sample() {
  final s = AppStore(MemoryBackend());
  s.upsertLight(const KnownLight(
    id: 'a1',
    mac: 'aa:aa:aa:aa:aa:01',
    name: 'Desk',
    config: LightConfig(name: 'Desk', schedule: Schedule(enabled: true, onAt: 400), loc: (52.52, 13.405), waves: WaveWeek([WaveProgram(curveOn: true, colorOn: true, days: WaveDays.weekdays, points: [WavePoint(3600, 40, 0xff0000), WavePoint(-1800, 90, null, WaveAnchor.sunset, WaveStyle.hold)], pulses: [WavePulse(periodMs: 2500, shape: PulseShape.candle)]), WaveProgram(days: WaveDays.weekend), WaveProgram.unused])),
    addedAt: 1,
  ));
  s.upsertLight(const KnownLight(id: 'b1', mac: 'bb:bb:bb:bb:bb:02', name: 'Shelf', addedAt: 2));
  s.saveWaveTemplate('Mine', const WaveProgram(curveOn: true, points: [WavePoint(-600, 70, null, WaveAnchor.sunrise)]));
  s.saveGroup(const LightGroup(id: 'g1', name: 'Bedroom', members: ['aa:aa:aa:aa:aa:01', 'bb:bb:bb:bb:bb:02']));
  s.saveScene(const Scene(id: 's1', name: 'Evening', entries: [
    SceneEntry(mac: 'aa:aa:aa:aa:aa:01', on: true, r: 255, g: 120, b: 0, bright: 40),
    SceneEntry(mac: 'bb:bb:bb:bb:bb:02', on: false, r: 0, g: 0, b: 255, bright: 100, channels: 4),
  ]));
  return s;
}

void main() {
  test('export, wipe, import gives the same data', () {
    final a = sample();
    final text = ExportFile.fromStore(a).encode();
    final b = AppStore(MemoryBackend());
    applyImport(b, ExportFile.decode(text), ImportMode.replace);
    expect(b.lights.map((l) => [l.mac, l.name]), [
      ['aa:aa:aa:aa:aa:01', 'Desk'],
      ['bb:bb:bb:bb:bb:02', 'Shelf'],
    ]);
    expect(b.lightByMac('aa:aa:aa:aa:aa:01')!.config!.toJson(), a.lightByMac('aa:aa:aa:aa:aa:01')!.config!.toJson());
    expect(b.groups.single.toJson(), a.groups.single.toJson());
    expect(b.scenes.single.toJson(), a.scenes.single.toJson());
    expect(b.waveTemplates.single.toJson(), a.waveTemplates.single.toJson());
  });

  test('imported unknown lights use the MAC as device ID, upper case on Android', () {
    final b = AppStore(MemoryBackend());
    applyImport(b, ExportFile.decode(ExportFile.fromStore(sample()).encode()), ImportMode.merge);
    expect(b.lightByMac('aa:aa:aa:aa:aa:01')!.id, 'AA:AA:AA:AA:AA:01'); // Android wants upper case
  });

  test('merge keeps the local device ID and updates the rest', () {
    final local = sample();
    final other = sample();
    other.upsertLight(other.lightByMac('aa:aa:aa:aa:aa:01')!.copyWith(name: 'Desk lamp'));
    applyImport(local, ExportFile.decode(ExportFile.fromStore(other).encode()), ImportMode.merge);
    final l = local.lightByMac('aa:aa:aa:aa:aa:01')!;
    expect(l.id, 'a1');
    expect(l.name, 'Desk lamp');
    expect(local.lights.length, 2);
  });

  test('chosen lights export only their groups and scene entries', () {
    final f = ExportFile.fromStore(sample(), onlyMacs: {'bb:bb:bb:bb:bb:02'});
    expect(f.lights.single.mac, 'bb:bb:bb:bb:bb:02');
    expect(f.groups.single.members, ['bb:bb:bb:bb:bb:02']);
    expect(f.scenes.single.entries.single.mac, 'bb:bb:bb:bb:bb:02');
  });

  test('rejects other files and newer versions', () {
    expect(() => ExportFile.decode('hello'), throwsFormatException);
    expect(() => ExportFile.decode('{"format":"other"}'), throwsFormatException);
    expect(() => ExportFile.decode('{"format":"light-control","version":99}'), throwsFormatException);
  });

  test('store survives a save and load', () async {
    final backend = MemoryBackend();
    final a = sample();
    final s = AppStore(backend)..fromJson(a.toJson());
    await s.flush();
    final t = AppStore(backend);
    await t.load();
    expect(t.toJson(), a.toJson());
  });
}
