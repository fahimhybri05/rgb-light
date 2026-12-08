import 'dart:convert';
import 'dart:typed_data';

import '../models/device_info.dart';
import '../models/light_config.dart';
import '../models/light_state.dart';

/// GATT UUIDs; must match firmware/light_control/config.h (docs/protocol.md).
class LcUuids {
  static const service = '4c430001-f8b6-4b18-8302-fd5fe540b5b4';
  static const state = '4c430002-f8b6-4b18-8302-fd5fe540b5b4';
  static const command = '4c430003-f8b6-4b18-8302-fd5fe540b5b4';
  static const config = '4c430004-f8b6-4b18-8302-fd5fe540b5b4';
  static const info = '4c430005-f8b6-4b18-8302-fd5fe540b5b4';
  static const otaCtrl = '4c430006-f8b6-4b18-8302-fd5fe540b5b4';
  static const otaData = '4c430007-f8b6-4b18-8302-fd5fe540b5b4';
  static const wave = '4c430008-f8b6-4b18-8302-fd5fe540b5b4'; // protocol 2: wave slot 0
  static const wave1 = '4c430009-f8b6-4b18-8302-fd5fe540b5b4'; // protocol 3
  static const wave2 = '4c43000a-f8b6-4b18-8302-fd5fe540b5b4'; // protocol 3
  static const waves = [wave, wave1, wave2];
}

/// Highest protocol version this app understands.
const int kProtoVersion = 4;

/// First protocol with the free-point wave (`wave` characteristic, `preview` op).
const int kWaveProto = 2;

/// First protocol with weekday waves (3 slots), sun points, point styles, pulse
/// shapes, the date and time zone in `time`, and the `loc` op.
const int kWeekProto = 3;

/// Feeding light (`feed` op, `fd` in state), firmware 2.2.1.
const int kFeedProto = 4;
const int kCompanyId = 0xFFFF;
const int kDefaultPasskey = 123456;

/// A rejected command, from an error notify on `state`.
class DeviceError {
  final String err;
  final String op;
  const DeviceError(this.err, this.op);

  /// Message for the user, in the interface's voice.
  String get message => switch (err) {
        'bad json' || 'bad op' => 'The light did not understand "$op". Update its firmware.',
        'bad value' => 'The light rejected a value in "$op".',
        'too long' => 'That name is too long. Use up to 20 characters.',
        'busy' => 'The light is busy. Try again.',
        _ => 'The light rejected "$op": $err.',
      };
}

/// What a scan sees in the advertising data, before connecting.
class AdvertState {
  final int proto;
  final bool on;
  final int rgb;
  final int bright;
  const AdvertState(this.proto, this.on, this.rgb, this.bright);
}

/// All JSON shapes of the BLE protocol live here, and only here.
class Protocol {
  static Uint8List encode(Map<String, dynamic> m) => Uint8List.fromList(utf8.encode(jsonEncode(m)));

  static Map<String, dynamic>? _decode(List<int> bytes) {
    try {
      final v = jsonDecode(utf8.decode(bytes));
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null;
    }
  }

  /// A `state` value or notify: either a [LightState] or a [DeviceError].
  static Object? parseStateOrError(List<int> bytes) {
    final j = _decode(bytes);
    if (j == null) return null;
    if (j.containsKey('err')) return DeviceError('${j['err']}', '${j['op'] ?? ''}');
    return parseState(j);
  }

  static LightState parseState(Map<String, dynamic> j) {
    int n(String k, int d) => j[k] is num ? (j[k] as num).toInt() : d;
    final p = <PresetSwatch>[];
    final raw = j['p'];
    for (final e in (raw is List ? raw : const [])) {
      if (e is List && e.length >= 2 && e[1] is num) {
        p.add(PresetSwatch(int.tryParse('${e[0]}', radix: 16) ?? 0, (e[1] as num).toInt()));
      }
    }
    return LightState(
      seq: n('seq', 0),
      r: n('r', 255),
      g: n('g', 255),
      b: n('b', 255),
      bright: n('br', 100),
      on: n('on', 0) == 1,
      channels: n('ch', 7),
      waveActive: n('wa', 0) == 1,
      brightNow: n('wb', n('br', 100)),
      waveHeld: n('wh', 0) == 1,
      waveRev: n('wq', -1),
      waveSlot: n('ws', -2),
      waveRgb: j['wc'] is String ? int.tryParse(j['wc'] as String, radix: 16) : null,
      identifying: n('id', 0) == 1,
      feedEnds: n('fd', 0) > 0 ? DateTime.now().add(Duration(seconds: n('fd', 0))) : null,
      presets: p,
    );
  }

  static LightConfig? parseConfig(List<int> bytes) {
    final j = _decode(bytes);
    return j == null ? null : LightConfig.fromJson(j);
  }

  static DeviceInfo? parseInfo(List<int> bytes) {
    final j = _decode(bytes);
    return j == null ? null : DeviceInfo.fromJson(j);
  }

  /// Manufacturer data payload (after the company ID): [proto, flags, r, g, b, br].
  /// Flags: bit 0 on, bit 1 the light asks for the time (firmware 2.2.2).
  static AdvertState? parseAdvert(List<int> payload) {
    if (payload.length < 6) return null;
    return AdvertState(payload[0], payload[1] & 1 == 1, payload[2] << 16 | payload[3] << 8 | payload[4], payload[5]);
  }

  // ---------- Command builders (op on `command`) ----------
  static String hex(int rgb) => (rgb & 0xFFFFFF).toRadixString(16).padLeft(6, '0');

  static Map<String, dynamic> setColor(int rgb, {int? bright}) =>
      {'op': 'set', 'c': hex(rgb), 'br': ?bright};

  static Map<String, dynamic> setPower(bool on) => {'op': 'set', 'on': on ? 1 : 0};

  /// Brightness turns the light on too, like the web page's slider.
  static Map<String, dynamic> setBrightness(int br) => {'op': 'set', 'on': 1, 'br': br.clamp(0, 100)};

  /// Mixer: levels in %, and channel switches (a missing switch is off).
  static Map<String, dynamic> setMix(List<int> pct, List<bool> onOff) => {
        'op': 'set',
        'mx': 1,
        'rp': pct[0],
        'gp': pct[1],
        'bp': pct[2],
        if (onOff[0]) 'ro': 1,
        if (onOff[1]) 'go': 1,
        if (onOff[2]) 'bo': 1,
      };

  /// A full look in one write (scenes): color, channels, brightness, power.
  static Map<String, dynamic> setLook({
    required int r,
    required int g,
    required int b,
    required int channels,
    required int bright,
    required bool on,
  }) =>
      {
        'op': 'set',
        'mx': 1,
        'rp': toPct(r),
        'gp': toPct(g),
        'bp': toPct(b),
        if (channels & 1 != 0) 'ro': 1,
        if (channels & 2 != 0) 'go': 1,
        if (channels & 4 != 0) 'bo': 1,
        'br': bright,
        'on': on ? 1 : 0,
      };

  static Map<String, dynamic> usePreset(int n) => {'op': 'preset', 'n': n};
  static Map<String, dynamic> savePreset(int n) => {'op': 'preset', 'n': n, 'save': 1};

  static Map<String, dynamic> schedule(Schedule s, List<Preset> presets) => {
        'op': 'sched',
        ...s.toJson(),
        'pe': presets.map((p) => p.scheduled ? 1 : 0).toList(),
        'pt': presets.map((p) => p.at).toList(),
      };

  /// The phone's clock. [tz] is the POSIX time zone rule (core/time_zone.dart);
  /// protocol 3 lights keep the date and follow daylight saving with it, older
  /// ones read only `s`.
  static Map<String, dynamic> time(DateTime now, {String? tz}) => {
        'op': 'time',
        's': now.hour * 3600 + now.minute * 60 + now.second,
        if (tz != null) ...{'utc': now.millisecondsSinceEpoch ~/ 1000, 'tz': tz},
      };

  /// Where the light is, for sunrise and sunset points (protocol 3).
  static Map<String, dynamic> location(double lat, double lon) => {
        'op': 'loc',
        'lat': double.parse(lat.toStringAsFixed(4)),
        'lon': double.parse(lon.toStringAsFixed(4)),
      };
  static Map<String, dynamic> clearLocation() => {'op': 'loc', 'clear': 1};

  static Map<String, dynamic> waveResume() => {'op': 'wave', 'resume': 1};

  /// Feeding light: [bright] % for [minutes] (1-60), then normal again (protocol 4).
  static Map<String, dynamic> feed(int minutes, int bright) =>
      {'op': 'feed', 'min': minutes.clamp(1, 60), 'br': bright.clamp(0, 100)};
  static Map<String, dynamic> feedStop() => {'op': 'feed', 'min': 0};

  /// Algae control: all light [percent] lower for [days], then normal (protocol 4).
  static Map<String, dynamic> dim(int percent, int days) =>
      {'op': 'dim', 'pct': percent.clamp(1, 90), 'days': days.clamp(1, 60)};
  static Map<String, dynamic> dimStop() => {'op': 'dim', 'pct': 0};

  /// Show [bright] % in [rgb] for [ms], without saving or pausing anything (protocol 2).
  /// ms 0 ends a preview early.
  static Map<String, dynamic> preview(int bright, {int? rgb, int ms = 1500}) =>
      {'op': 'preview', 'br': bright.clamp(0, 100), 'c': ?(rgb == null ? null : hex(rgb)), 'ms': ms.clamp(0, 5000)};

  /// Apply a whole config. Leave out the name when copying to another light.
  /// The waves are not part of it: they go to the wave characteristics.
  ///
  /// The light refuses the whole op when the name is empty or over 20 bytes,
  /// and says so only later in a notify. So the name is cut to fit, and left
  /// out when nothing is left of it; the rest of the config still applies.
  static Map<String, dynamic> config(LightConfig c, {bool withName = false}) {
    final m = c.toJson()..remove('waves');
    final name = withName ? fitName(c.name) : '';
    if (name.isEmpty) {
      m.remove('name');
    } else {
      m['name'] = name;
    }
    return {'op': 'config', ...m};
  }

  static Map<String, dynamic> name(String n) => {'op': 'name', 'name': fitName(n)};

  /// The light keeps at most 20 bytes of UTF-8: cut a longer name at a
  /// whole character instead of having the light refuse it.
  static String fitName(String n) {
    n = n.trim();
    var out = '';
    for (final r in n.runes) {
      final next = out + String.fromCharCode(r);
      if (utf8.encode(next).length > 20) break;
      out = next;
    }
    return out;
  }
  static Map<String, dynamic> identify([int ms = 3000]) => {'op': 'identify', 'ms': ms};
  static Map<String, dynamic> pin(String pin) => {'op': 'pin', 'pin': pin};
  static Map<String, dynamic> factory() => {'op': 'factory'};

  // ---------- OTA (`ota_ctrl`, `ota_data`) ----------
  static Map<String, dynamic> otaBegin(int size, String sha256, String ver) =>
      {'op': 'begin', 'size': size, 'sha256': sha256, 'ver': ver};
  static Map<String, dynamic> otaEnd() => {'op': 'end'};
  static Map<String, dynamic> otaAbort() => {'op': 'abort'};

  /// ota_data packet: uint32 little-endian offset, then the data.
  static Uint8List otaPacket(int offset, List<int> data) {
    final b = Uint8List(4 + data.length);
    ByteData.view(b.buffer).setUint32(0, offset, Endian.little);
    b.setRange(4, b.length, data);
    return b;
  }

  static Map<String, dynamic>? parseOta(List<int> bytes) => _decode(bytes);

  // Same rounding as the firmware's toPct()/fromPct()
  static int toPct(int v) => (v * 100 + 127) ~/ 255;
  static int fromPct(int p) => (p * 255 + 50) ~/ 100;
}
