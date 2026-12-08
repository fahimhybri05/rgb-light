import 'dart:typed_data';

/// What a point's time is measured from.
enum WaveAnchor {
  clock('Clock time'),
  sunrise('Sunrise'),
  sunset('Sunset');

  final String label;
  const WaveAnchor(this.label);
}

/// How the curve goes from a point to the next one.
enum WaveStyle {
  smooth('Smooth'),
  linear('Straight'),
  hold('Hold, then jump');

  final String label;
  const WaveStyle(this.label);
}

/// The shape of one pulse cycle.
enum PulseShape {
  breathe('Breathe'),
  triangle('Ramp'),
  candle('Candle'),
  blink('Blink'),
  heartbeat('Heartbeat');

  final String label;
  const PulseShape(this.label);
}

/// Today's sunrise and sunset, local seconds after midnight. The light works
/// these out from its location; without one both sides use [fallback].
class SunTimes {
  final int rise, set;
  const SunTimes(this.rise, this.set);
  static const fallback = SunTimes(6 * 3600, 18 * 3600);

  @override
  bool operator ==(Object other) => other is SunTimes && other.rise == rise && other.set == set;

  @override
  int get hashCode => Object.hash(rise, set);
}

/// One point of the wave curve: brightness (and optionally a color) at a time
/// of day, to the second, or at an offset from sunrise or sunset.
class WavePoint {
  /// [WaveAnchor.clock]: seconds after midnight, 0-86399. Sun anchors: seconds
  /// from sunrise or sunset, -43200..43200.
  final int t;
  final int br; // 0-100 %
  final int? rgb; // 0xRRGGBB, or null = the light's own color
  final WaveAnchor anchor;
  final WaveStyle style; // the stretch from this point to the next

  const WavePoint(this.t, this.br, [this.rgb, this.anchor = WaveAnchor.clock, this.style = WaveStyle.smooth]);

  bool get onSun => anchor != WaveAnchor.clock;

  /// Seconds after midnight on a day with [sun].
  int timeOn(SunTimes sun) => switch (anchor) {
        WaveAnchor.clock => t,
        WaveAnchor.sunrise => (sun.rise + t) % WaveProgram.day,
        WaveAnchor.sunset => (sun.set + t) % WaveProgram.day,
      };

  /// This point moved to second [sec] of a day with [sun], keeping its anchor.
  WavePoint movedTo(int sec, SunTimes sun) {
    if (!onSun) return copyWith(t: sec.clamp(0, WaveProgram.day - 1));
    final base = anchor == WaveAnchor.sunrise ? sun.rise : sun.set;
    var off = (sec - base) % WaveProgram.day;
    if (off > WaveProgram.day ~/ 2) off -= WaveProgram.day;
    return copyWith(t: off);
  }

  /// The same moment with another anchor.
  WavePoint withAnchor(WaveAnchor a, SunTimes sun) {
    if (a == anchor) return this;
    final sec = timeOn(sun);
    return WavePoint(0, br, rgb, a, style).movedTo(sec, sun);
  }

  WavePoint copyWith({int? t, int? br, int? rgb, bool clearColor = false, WaveAnchor? anchor, WaveStyle? style}) =>
      WavePoint(t ?? this.t, br ?? this.br, clearColor ? null : (rgb ?? this.rgb), anchor ?? this.anchor,
          style ?? this.style);

  @override
  bool operator ==(Object other) =>
      other is WavePoint &&
      other.t == t &&
      other.br == br &&
      other.rgb == rgb &&
      other.anchor == anchor &&
      other.style == style;

  @override
  int get hashCode => Object.hash(t, br, rgb, anchor, style);
}

/// A pulse: brightness rises and falls inside a time window.
class WavePulse {
  final bool on;
  final PulseShape shape;
  final int start, end; // seconds after midnight; equal = all day
  final int low, high; // % of the brightness in force
  final int periodMs; // one cycle, [minPeriodMs]-[maxPeriodMs]

  static const minPeriodMs = 500;
  static const maxPeriodMs = 12 * 3600 * 1000;

  const WavePulse({
    this.on = true,
    this.shape = PulseShape.breathe,
    this.start = 20 * 3600,
    this.end = 23 * 3600,
    this.low = 20,
    this.high = 100,
    this.periodMs = 4000,
  });

  bool get allDay => start == end;

  /// Is second [s] of the day inside the window?
  bool holds(int s) {
    if (allDay) return true;
    return start < end ? s >= start && s < end : s >= start || s < end;
  }

  WavePulse copyWith({bool? on, PulseShape? shape, int? start, int? end, int? low, int? high, int? periodMs}) =>
      WavePulse(
        on: on ?? this.on,
        shape: shape ?? this.shape,
        start: start ?? this.start,
        end: end ?? this.end,
        low: low ?? this.low,
        high: high ?? this.high,
        periodMs: periodMs ?? this.periodMs,
      );

  @override
  bool operator ==(Object other) =>
      other is WavePulse &&
      other.on == on &&
      other.shape == shape &&
      other.start == start &&
      other.end == end &&
      other.low == low &&
      other.high == high &&
      other.periodMs == periodMs;

  @override
  int get hashCode => Object.hash(on, shape, start, end, low, high, periodMs);
}

/// Weekday bits of [WaveProgram.days]: bit 0 Sunday ... bit 6 Saturday.
abstract final class WaveDays {
  static const all = 0x7F;
  static const weekdays = 0x3E;
  static const weekend = 0x41;
  static const short = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

  /// Monday first, as most calendars show a week.
  static const order = [1, 2, 3, 4, 5, 6, 0];

  /// "Every day", "Mon–Fri", "Sat, Sun", "Mon, Wed, Fri", "No days".
  static String text(int mask) {
    if (mask & all == all) return 'Every day';
    if (mask == 0) return 'No days';
    if (mask == weekdays) return 'Mon–Fri';
    if (mask == weekend) return 'Sat, Sun';
    return [for (final d in order) if (mask >> d & 1 == 1) short[d]].join(', ');
  }
}

/// One light wave: the curve, pulses, and the weekdays it runs on. A device
/// holds up to [WaveProgram.slots] of them (docs/protocol.md, "Wave").
class WaveProgram {
  final bool curveOn; // brightness follows the curve
  final bool colorOn; // color follows the curve's point colors
  final bool moonOn; // night levels follow the moon's phase (protocol 4)
  final int days; // [WaveDays] bits; 0 = slot unused
  final List<WavePoint> points; // sorted by time
  final List<WavePulse> pulses; // the first enabled one whose window holds now wins

  static const maxPoints = 48;
  static const maxPulses = 4;
  static const slots = 3;
  static const day = 86400;

  const WaveProgram({
    this.curveOn = false,
    this.colorOn = false,
    this.moonOn = false,
    this.days = WaveDays.all,
    this.points = daylightPoints,
    this.pulses = const [WavePulse(on: false)],
  });

  /// An unused slot.
  static const unused = WaveProgram(days: 0, points: [], pulses: []);

  /// Same as resetWave() in the firmware.
  static const daylightPoints = [
    WavePoint(5 * 3600 + 1800, 5),
    WavePoint(7 * 3600, 35),
    WavePoint(9 * 3600, 85),
    WavePoint(10 * 3600 + 1800, 100),
    WavePoint(15 * 3600, 100),
    WavePoint(18 * 3600, 60),
    WavePoint(21 * 3600, 25),
    WavePoint(23 * 3600, 5),
  ];

  bool get used => days != 0;

  bool get anyPulseOn => pulses.any((p) => p.on);

  /// Does the wave change the light at all?
  bool get isOn => used && ((curveOn || colorOn) && points.isNotEmpty || anyPulseOn);

  bool get hasColors => points.any((p) => p.rgb != null);
  bool get usesSun => points.any((p) => p.onSun);

  /// Does it use anything a protocol 2 light (firmware 2.1) can't show?
  bool get needsProto3 =>
      usesSun || points.any((p) => p.style != WaveStyle.smooth) || pulses.any((u) => u.shape != PulseShape.breathe);

  WaveProgram copyWith({bool? curveOn, bool? colorOn, bool? moonOn, int? days, List<WavePoint>? points, List<WavePulse>? pulses}) =>
      WaveProgram(
        curveOn: curveOn ?? this.curveOn,
        colorOn: colorOn ?? this.colorOn,
        moonOn: moonOn ?? this.moonOn,
        days: days ?? this.days,
        points: points ?? this.points,
        pulses: pulses ?? this.pulses,
      );

  /// Points sorted by their time on a day with [sun]; clock points get unique
  /// times (a point landing on a taken second moves to the next free one), sun
  /// offsets are kept within ±12 h.
  static List<WavePoint> normalize(List<WavePoint> pts, [SunTimes sun = SunTimes.fallback]) {
    final out = <WavePoint>[];
    final taken = <int>{};
    final clock = pts.where((p) => !p.onSun).toList()..sort((a, b) => a.t.compareTo(b.t));
    for (final p in clock) {
      var t = p.t.clamp(0, day - 1);
      while (taken.contains(t)) {
        t = (t + 1) % day;
      }
      taken.add(t);
      out.add(p.copyWith(t: t, br: p.br.clamp(0, 100)));
    }
    for (final p in pts.where((p) => p.onSun)) {
      out.add(p.copyWith(t: p.t.clamp(-day ~/ 2, day ~/ 2), br: p.br.clamp(0, 100)));
    }
    return _stableSort(out, (p) => p.timeOn(sun));
  }

  /// The points as the light places them today: each at its time on a day with
  /// [sun], sorted, equal times one second apart, any pushed past midnight
  /// dropped. Same as waveResolve() in the firmware.
  static List<WavePoint> resolve(List<WavePoint> pts, SunTimes sun) {
    final r = _stableSort([for (final p in pts) WavePoint(p.timeOn(sun), p.br, p.rgb, WaveAnchor.clock, p.style)],
        (p) => p.t);
    for (var i = 1; i < r.length; i++) {
      if (r[i].t <= r[i - 1].t) r[i] = r[i].copyWith(t: r[i - 1].t + 1);
    }
    while (r.isNotEmpty && r.last.t >= day) {
      r.removeLast();
    }
    return r;
  }

  /// The program with sun points turned into clock times for [sun], styles
  /// smooth and pulses breathing: what a protocol 2 light can show.
  WaveProgram plain(SunTimes sun) => copyWith(
        points: [for (final p in resolve(points, sun)) p.copyWith(style: WaveStyle.smooth)],
        pulses: [for (final u in pulses) u.copyWith(shape: PulseShape.breathe)],
      );

  // ---------- Binary (the wave characteristics) ----------
  // Header, format 2: version, flags (bit 0 curve, bit 1 color), days, points, pulses.
  // Point, 8 bytes: t u24, br, flags (bit 0 has color, bits 1-2 anchor, bits 3-4
  //   style), r, g, b. Sun-anchored t = offset + 43200.
  // Pulse, 13 bytes: flags (bit 0 on, bits 1-3 shape), start u24, end u24, low,
  //   high, period ms u32.
  // All little-endian. At most 5 + 48 x 8 + 4 x 13 = 441 bytes.
  // Format 1 (protocol 2, firmware 2.1) has a 4-byte header without days, and
  // only bit 0 in the point and pulse flags.

  static const sunBias = 43200;

  /// [format] 1 for a protocol 2 light; sun points then use [sun].
  Uint8List encode({int format = 2, SunTimes sun = SunTimes.fallback}) {
    if (format == 1) return plain(sun)._encode(1);
    return _encode(2);
  }

  Uint8List _encode(int format) {
    final pts = normalize(points).take(maxPoints).toList();
    final pul = pulses.take(maxPulses).toList();
    final b = BytesBuilder();
    void u24(int v) => b.add([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF]);
    void u32(int v) => b.add([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);
    final flags = (curveOn ? 1 : 0) | (colorOn ? 2 : 0) | (format == 2 && moonOn ? 4 : 0);
    b.add(format == 1 ? [1, flags, pts.length, pul.length] : [2, flags, days & 0x7F, pts.length, pul.length]);
    for (final p in pts) {
      u24(p.onSun ? p.t + sunBias : p.t);
      final c = p.rgb ?? 0xFFFFFF;
      final f = (p.rgb == null ? 0 : 1) | (format == 1 ? 0 : p.anchor.index << 1 | p.style.index << 3);
      b.add([p.br.clamp(0, 100), f, (c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF]);
    }
    for (final u in pul) {
      b.addByte((u.on ? 1 : 0) | (format == 1 ? 0 : u.shape.index << 1));
      u24(u.start.clamp(0, day - 1));
      u24(u.end.clamp(0, day - 1));
      b.add([u.low.clamp(0, 100), u.high.clamp(0, 100)]);
      u32(u.periodMs.clamp(WavePulse.minPeriodMs, WavePulse.maxPeriodMs));
    }
    return b.toBytes();
  }

  /// Formats 1 and 2. Null when the bytes are not a valid wave.
  static WaveProgram? decode(List<int> d) {
    if (d.length < 4 || (d[0] != 1 && d[0] != 2)) return null;
    final v2 = d[0] == 2;
    final hdr = v2 ? 5 : 4;
    if (d.length < hdr) return null;
    final days = v2 ? d[2] : WaveDays.all;
    final n = d[hdr - 2], np = d[hdr - 1];
    if (days > 0x7F || n > maxPoints || np > maxPulses || d.length != hdr + n * 8 + np * 13) return null;
    int u24(int i) => d[i] | d[i + 1] << 8 | d[i + 2] << 16;
    int u32(int i) => u24(i) | d[i + 3] << 24;
    final pts = <WavePoint>[];
    var i = hdr;
    for (var k = 0; k < n; k++, i += 8) {
      final f = d[i + 4];
      final a = v2 ? (f >> 1) & 3 : 0, s = v2 ? (f >> 3) & 3 : 0;
      if (a > 2 || s > 2) return null;
      final anchor = WaveAnchor.values[a];
      pts.add(WavePoint(
        anchor == WaveAnchor.clock ? u24(i) : u24(i) - sunBias,
        d[i + 3],
        f & 1 == 1 ? d[i + 5] << 16 | d[i + 6] << 8 | d[i + 7] : null,
        anchor,
        WaveStyle.values[s],
      ));
    }
    final pul = <WavePulse>[];
    for (var k = 0; k < np; k++, i += 13) {
      final sh = v2 ? (d[i] >> 1) & 7 : 0;
      if (sh >= PulseShape.values.length) return null;
      pul.add(WavePulse(
        on: d[i] & 1 == 1,
        shape: PulseShape.values[sh],
        start: u24(i + 1),
        end: u24(i + 4),
        low: d[i + 7],
        high: d[i + 8],
        periodMs: u32(i + 9),
      ));
    }
    if (d[1] > (v2 ? 7 : 3)) return null;
    return WaveProgram(curveOn: d[1] & 1 == 1, colorOn: d[1] & 2 == 2, moonOn: v2 && d[1] & 4 == 4, days: days, points: pts, pulses: pul);
  }

  // ---------- JSON (app data, templates and export files) ----------
  // A point is [t, br], [t, br, "rrggbb"|null] or [t, br, "rrggbb"|null, anchor, style].
  Map<String, dynamic> toJson() => {
        'ce': curveOn ? 1 : 0,
        'cc': colorOn ? 1 : 0,
        if (moonOn) 'mo': 1,
        'd': days,
        'pts': [
          for (final p in points)
            [
              p.t,
              p.br,
              if (p.rgb != null || p.onSun || p.style != WaveStyle.smooth) p.rgb?.toRadixString(16).padLeft(6, '0'),
              if (p.onSun || p.style != WaveStyle.smooth) ...[p.anchor.index, p.style.index],
            ],
        ],
        'pul': [
          for (final u in pulses)
            {
              'on': u.on ? 1 : 0,
              if (u.shape != PulseShape.breathe) 'sh': u.shape.index,
              's': u.start,
              'e': u.end,
              'lo': u.low,
              'hi': u.high,
              'ms': u.periodMs,
            },
        ],
      };

  /// Reads this format, the one without days, anchors, styles or shapes
  /// (app 2.1), and the 24-hour wave of protocol 1 (firmware 2.0).
  static WaveProgram fromJson(Map<String, dynamic> j) {
    if (!j.containsKey('pts')) return fromLegacy(j);
    int n(Object? v, int d) => v is num ? v.toInt() : d;
    T pick<T>(List<T> values, Object? v) {
      final i = n(v, 0);
      return i >= 0 && i < values.length ? values[i] : values[0];
    }

    final pts = <WavePoint>[];
    for (final e in j['pts'] as List? ?? const []) {
      if (e is List && e.length >= 2) {
        pts.add(WavePoint(
          n(e[0], 0),
          n(e[1], 0),
          e.length > 2 && e[2] != null ? int.tryParse('${e[2]}', radix: 16) : null,
          pick(WaveAnchor.values, e.length > 3 ? e[3] : 0),
          pick(WaveStyle.values, e.length > 4 ? e[4] : 0),
        ));
      }
    }
    final pul = <WavePulse>[];
    for (final e in j['pul'] as List? ?? const []) {
      if (e is Map) {
        pul.add(WavePulse(
          on: e['on'] == 1,
          shape: pick(PulseShape.values, e['sh']),
          // clamped: an import may hold anything, and a period of 0 would divide by zero
          start: n(e['s'], 0).clamp(0, day - 1),
          end: n(e['e'], 0).clamp(0, day - 1),
          low: n(e['lo'], 20).clamp(0, 100),
          high: n(e['hi'], 100).clamp(0, 100),
          periodMs: n(e['ms'], 4000).clamp(WavePulse.minPeriodMs, WavePulse.maxPeriodMs),
        ));
      }
    }
    return WaveProgram(
      curveOn: j['ce'] == 1,
      colorOn: j['cc'] == 1,
      moonOn: j['mo'] == 1,
      days: n(j['d'], WaveDays.all) & WaveDays.all,
      points: normalize(pts).take(maxPoints).toList(),
      pulses: pul.take(maxPulses).toList(),
    );
  }

  /// The wave of protocol 1: 24 hourly values and one pulse with minutes and a
  /// period in seconds. Same conversion as loadLegacyWave() in the firmware.
  static WaveProgram fromLegacy(Map<String, dynamic> j) {
    final h = j['h'];
    final hours = h is List && h.length == 24 ? [for (final v in h) (v as num).toInt().clamp(0, 100)] : null;
    int n(String k, int d) => (j[k] as num?)?.toInt() ?? d;
    return WaveProgram(
      curveOn: j['ce'] == 1,
      points: hours == null ? daylightPoints : [for (var i = 0; i < 24; i++) WavePoint(i * 3600, hours[i])],
      pulses: [
        WavePulse(
          on: j['pe'] == 1,
          start: n('ps', 20 * 60) * 60,
          end: n('pt', 23 * 60) * 60,
          low: n('pl', 20),
          high: n('ph', 100),
          periodMs: (((j['pp'] as num?)?.toDouble() ?? 4) * 1000).round().clamp(WavePulse.minPeriodMs, WavePulse.maxPeriodMs),
        ),
      ],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is WaveProgram &&
      other.curveOn == curveOn &&
      other.colorOn == colorOn &&
      other.moonOn == moonOn &&
      other.days == days &&
      _listEq(other.points, points) &&
      _listEq(other.pulses, pulses);

  @override
  int get hashCode => Object.hash(curveOn, colorOn, moonOn, days, Object.hashAll(points), Object.hashAll(pulses));
}

/// The waves of one light: [WaveProgram.slots] slots, each for some weekdays.
/// On a given day the light runs the first slot whose days hold that day.
class WaveWeek {
  final List<WaveProgram> slots;

  const WaveWeek([this.slots = const [WaveProgram(), WaveProgram.unused, WaveProgram.unused]]);

  WaveProgram operator [](int i) => slots[i];

  WaveWeek withSlot(int i, WaveProgram w) => WaveWeek([for (var k = 0; k < slots.length; k++) k == i ? w : slots[k]]);

  /// Slot the light runs on [weekday] (0 Sunday), or -1.
  int slotFor(int weekday) {
    for (var i = 0; i < slots.length; i++) {
      if (slots[i].days >> weekday & 1 == 1) return i;
    }
    return -1;
  }

  /// Days no slot covers.
  int get freeDays => WaveDays.all & ~slots.fold<int>(0, (m, w) => m | w.days);

  bool get isOn => slots.any((w) => w.isOn);

  List<dynamic> toJson() => [for (final w in slots) w.toJson()];

  static WaveWeek fromJson(Object? j) {
    if (j is! List) return const WaveWeek();
    final s = [
      for (final e in j.take(WaveProgram.slots))
        e is Map ? WaveProgram.fromJson(Map<String, dynamic>.from(e)) : WaveProgram.unused,
    ];
    while (s.length < WaveProgram.slots) {
      s.add(WaveProgram.unused);
    }
    return WaveWeek(s);
  }

  @override
  bool operator ==(Object other) => other is WaveWeek && _listEq(other.slots, slots);

  @override
  int get hashCode => Object.hashAll(slots);
}

List<T> _stableSort<T>(List<T> l, int Function(T) key) {
  final idx = [for (var i = 0; i < l.length; i++) i]..sort((a, b) {
      final c = key(l[a]).compareTo(key(l[b]));
      return c != 0 ? c : a.compareTo(b);
    });
  return [for (final i in idx) l[i]];
}

bool _listEq<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
