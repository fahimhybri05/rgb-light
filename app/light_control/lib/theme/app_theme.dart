import 'package:material_ui/material_ui.dart';

import '../core/time_format.dart';
import 'tokens.dart';

/// Type scale (modular, ratio ~1.25 from 15 px body).
class LcText {
  static const hero = TextStyle(
    fontFamily: Lc.display,
    fontSize: 48,
    fontWeight: FontWeight.w600,
    height: 1.0,
    letterSpacing: -1.5,
    fontFeatures: [FontFeature.tabularFigures()],
  );
  static const title = TextStyle(
    fontFamily: Lc.display,
    fontSize: 24,
    fontWeight: FontWeight.w600,
    height: 1.15,
    letterSpacing: -0.5,
  );
  static const heading = TextStyle(
    fontFamily: Lc.display,
    fontSize: 16,
    fontWeight: FontWeight.w600,
    height: 1.25,
  );
  static const number = TextStyle(
    fontFamily: Lc.display,
    fontSize: 14,
    fontWeight: FontWeight.w500,
    height: 1.2,
    fontFeatures: [FontFeature.tabularFigures()],
  );
  static const body = TextStyle(fontFamily: Lc.body, fontSize: 15, height: 1.45);
  static const bodyStrong = TextStyle(fontFamily: Lc.body, fontSize: 15, height: 1.45, fontWeight: FontWeight.w700);
  static const small = TextStyle(fontFamily: Lc.body, fontSize: 13, height: 1.4);
}

ThemeData buildTheme([Brightness brightness = Brightness.dark, bool use24h = true]) {
  final p = brightness == Brightness.dark ? LcPalette.dark : LcPalette.light;
  final scheme = ColorScheme(
    brightness: brightness,
    primary: p.brand,
    onPrimary: Colors.white,
    secondary: p.textSecondary,
    onSecondary: p.bg,
    error: p.danger,
    onError: Colors.white,
    surface: p.bg,
    onSurface: p.textPrimary,
    surfaceContainer: p.surfaceSolid,
    surfaceContainerHigh: p.surfaceHigh,
    outline: p.border,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    extensions: [p, TimeFormatExt(use24h)],
    scaffoldBackgroundColor: p.bg,
    fontFamily: Lc.body,
    textTheme: TextTheme(
      headlineLarge: LcText.title.copyWith(color: p.textPrimary),
      titleLarge: LcText.heading.copyWith(color: p.textPrimary),
      titleMedium: LcText.bodyStrong.copyWith(color: p.textPrimary),
      bodyLarge: LcText.body.copyWith(color: p.textPrimary),
      bodyMedium: LcText.body.copyWith(color: p.textPrimary),
      bodySmall: LcText.small.copyWith(color: p.textSecondary),
      labelLarge: LcText.bodyStrong.copyWith(color: p.textPrimary),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: LcText.heading.copyWith(color: p.textPrimary),
      foregroundColor: p.textPrimary,
    ),
    dividerTheme: DividerThemeData(color: p.border, thickness: 1, space: 1),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: p.surfaceSolid,
      contentTextStyle: LcText.body.copyWith(color: p.textPrimary),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Lc.rControl),
        side: BorderSide(color: p.border),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surfaceSolid,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Lc.rPanel),
        side: BorderSide(color: p.border),
      ),
      titleTextStyle: LcText.heading.copyWith(color: p.textPrimary),
      contentTextStyle: LcText.body.copyWith(color: p.textPrimary),
    ),
    // Solid colors: the default picker uses surfaceContainerHigh, which is
    // see-through in the dark palette, so the screen behind showed through.
    timePickerTheme: _timePicker(p),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.surfaceSolid,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      showDragHandle: true,
      dragHandleColor: p.border,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surface,
      labelStyle: LcText.small.copyWith(color: p.textSecondary),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(Lc.rControl), borderSide: BorderSide(color: p.border)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(Lc.rControl), borderSide: BorderSide(color: p.border)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(Lc.rControl), borderSide: BorderSide(color: p.brand, width: 1.5)),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : p.textSecondary),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.brand : p.surfaceHigh),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(Lc.touch, 52),
        shape: const StadiumBorder(),
        textStyle: LcText.bodyStrong,
        backgroundColor: p.brand,
        foregroundColor: Colors.white,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(Lc.touch, 52),
        shape: const StadiumBorder(),
        side: BorderSide(color: p.border),
        foregroundColor: p.textPrimary,
        textStyle: LcText.bodyStrong,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: p.textPrimary,
        textStyle: LcText.bodyStrong,
        minimumSize: const Size(Lc.touch, Lc.touch),
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: p.textSecondary,
      titleTextStyle: LcText.body.copyWith(color: p.textPrimary),
      subtitleTextStyle: LcText.small.copyWith(color: p.textSecondary),
      minVerticalPadding: 12,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: p.brand, linearTrackColor: p.surfaceHigh),
  );
}

TimePickerThemeData _timePicker(LcPalette p) {
  // an opaque step above the dialog, for the dial and the number boxes
  final well = p.isDark ? const Color(0xFF222036) : const Color(0xFFECEAF6);
  Color sel(Color on, Color off) =>
      WidgetStateColor.resolveWith((s) => s.contains(WidgetState.selected) ? on : off);
  final r = BorderRadius.circular(Lc.rControl);
  return TimePickerThemeData(
    backgroundColor: p.surfaceSolid,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Lc.rPanel),
      side: BorderSide(color: p.border),
    ),
    helpTextStyle: LcText.small.copyWith(color: p.textSecondary),
    hourMinuteShape: RoundedRectangleBorder(borderRadius: r),
    hourMinuteColor: sel(p.brand.withValues(alpha: p.isDark ? 0.28 : 0.16), well),
    hourMinuteTextColor: sel(p.isDark ? Colors.white : p.brand, p.textPrimary),
    dialBackgroundColor: well,
    dialHandColor: p.brand,
    dialTextColor: sel(Colors.white, p.textPrimary),
    dayPeriodShape: RoundedRectangleBorder(borderRadius: r),
    dayPeriodBorderSide: BorderSide(color: p.border),
    dayPeriodColor: p.brand.withValues(alpha: p.isDark ? 0.28 : 0.16),
    dayPeriodTextColor: sel(p.isDark ? Colors.white : p.brand, p.textSecondary),
    entryModeIconColor: p.textSecondary,
    cancelButtonStyle: TextButton.styleFrom(foregroundColor: p.textSecondary, textStyle: LcText.bodyStrong),
    confirmButtonStyle: TextButton.styleFrom(foregroundColor: p.brand, textStyle: LcText.bodyStrong),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: well,
      contentPadding: EdgeInsets.zero,
      border: OutlineInputBorder(borderRadius: r, borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(borderRadius: r, borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(borderRadius: r, borderSide: BorderSide(color: p.brand, width: 2)),
    ),
  );
}
