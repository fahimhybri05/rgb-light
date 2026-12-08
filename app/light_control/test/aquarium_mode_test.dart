// Aquarium mode: a saved app setting that picks the template set.
import 'package:flutter_test/flutter_test.dart';
import 'package:light_control/core/home_templates.dart';
import 'package:light_control/core/wave_templates.dart';
import 'package:light_control/data/store.dart';

void main() {
  test('aquarium mode is off by default and survives a save and load', () {
    final a = AppStore(MemoryBackend());
    expect(a.aquarium, isFalse);
    expect(a.toJson().containsKey('aquarium'), isFalse);
    a.setAquarium(true);
    final b = AppStore(MemoryBackend())..fromJson(a.toJson());
    expect(b.aquarium, isTrue);
    b.setAquarium(false);
    final c = AppStore(MemoryBackend())..fromJson(b.toJson());
    expect(c.aquarium, isFalse);
  });

  test('templates follow the mode, each in one of its groups', () {
    final (ag, at) = templatesFor(true);
    final (hg, ht) = templatesFor(false);
    expect(at, same(kWaveTemplates));
    expect(ht, same(kHomeTemplates));
    for (final t in at) {
      expect(ag, contains(t.group), reason: t.name);
    }
    for (final t in ht) {
      expect(hg, contains(t.group), reason: t.name);
    }
    expect(ht.map((t) => t.id).toSet().intersection(at.map((t) => t.id).toSet()), isEmpty);
  });
}
