import 'package:material_ui/material_ui.dart';

/// The app-wide clock format, from Settings. Every time the app shows goes
/// through [hhmm] / [hhmmss] (core/wave_curve.dart), which read this.
/// main.dart sets it before each build of the app.
bool appUse24h = true;

/// Carries the clock format in the theme, so every widget that reads the theme
/// (all of them, through `Lc.of`) rebuilds when it changes.
class TimeFormatExt extends ThemeExtension<TimeFormatExt> {
  final bool use24h;
  const TimeFormatExt(this.use24h);

  @override
  TimeFormatExt copyWith({bool? use24h}) => TimeFormatExt(use24h ?? this.use24h);

  @override
  TimeFormatExt lerp(TimeFormatExt? other, double t) => t < 0.5 || other == null ? this : other;

  @override
  bool operator ==(Object other) => other is TimeFormatExt && other.use24h == use24h;

  @override
  int get hashCode => use24h.hashCode;
}

/// Hour 0-23 as shown on a 12-hour clock: 12, 1 … 11.
int hour12(int h) => h % 12 == 0 ? 12 : h % 12;

/// "AM" or "PM" for hour 0-23.
String amPm(int h) => h < 12 ? 'AM' : 'PM';
