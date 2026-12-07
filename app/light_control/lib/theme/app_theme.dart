import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// Type scale (modular, ratio ~1.25 from 15 px body).
class LcText {
  static const hero = TextStyle(fontFamily: Lc.display, fontSize: 44, fontWeight: FontWeight.w600, height: 1.0, letterSpacing: -1.2, color: Lc.moon);
  static const title = TextStyle(fontFamily: Lc.display, fontSize: 24, fontWeight: FontWeight.w500, height: 1.15, letterSpacing: -0.4, color: Lc.moon);
  static const heading = TextStyle(fontFamily: Lc.display, fontSize: 17, fontWeight: FontWeight.w500, height: 1.25, color: Lc.moon);
  static const number = TextStyle(fontFamily: Lc.display, fontSize: 15, fontWeight: FontWeight.w500, height: 1.2, color: Lc.moon, fontFeatures: [FontFeature.tabularFigures()]);
  static const body = TextStyle(fontFamily: Lc.body, fontSize: 15, height: 1.45, color: Lc.moon);
  static const bodyStrong = TextStyle(fontFamily: Lc.body, fontSize: 15, height: 1.45, fontWeight: FontWeight.w700, color: Lc.moon);
  static const small = TextStyle(fontFamily: Lc.body, fontSize: 13, height: 1.4, color: Lc.ash);
}

ThemeData buildTheme() {
  const scheme = ColorScheme.dark(
    surface: Lc.dusk,
    onSurface: Lc.moon,
    surfaceContainer: Lc.twilight,
    surfaceContainerHigh: Lc.haze,
    primary: Lc.lamp,
    onPrimary: Lc.dusk,
    secondary: Lc.ash,
    error: Lc.ember,
    outline: Lc.line,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: Lc.dusk,
    fontFamily: Lc.body,
    textTheme: const TextTheme(
      headlineLarge: LcText.title,
      titleLarge: LcText.heading,
      titleMedium: LcText.bodyStrong,
      bodyLarge: LcText.body,
      bodyMedium: LcText.body,
      bodySmall: LcText.small,
      labelLarge: LcText.bodyStrong,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Lc.dusk,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: LcText.heading,
      foregroundColor: Lc.moon,
    ),
    dividerTheme: const DividerThemeData(color: Lc.line, thickness: 1, space: 1),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: Lc.haze,
      contentTextStyle: LcText.body,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Lc.rControl)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Lc.twilight,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Lc.rPanel)),
      titleTextStyle: LcText.heading,
      contentTextStyle: LcText.body,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Lc.twilight,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      showDragHandle: true,
      dragHandleColor: Lc.line,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Lc.dusk,
      labelStyle: LcText.small,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(Lc.rControl), borderSide: const BorderSide(color: Lc.line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(Lc.rControl), borderSide: const BorderSide(color: Lc.line)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(Lc.rControl), borderSide: const BorderSide(color: Lc.moon, width: 1.5)),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Lc.dusk : Lc.ash),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Lc.lamp : Lc.haze),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(Lc.touch, 52),
        shape: const StadiumBorder(),
        textStyle: LcText.bodyStrong,
        backgroundColor: Lc.moon,
        foregroundColor: Lc.dusk,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(Lc.touch, 52),
        shape: const StadiumBorder(),
        side: const BorderSide(color: Lc.line),
        foregroundColor: Lc.moon,
        textStyle: LcText.bodyStrong,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: Lc.moon, textStyle: LcText.bodyStrong, minimumSize: const Size(Lc.touch, Lc.touch)),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: Lc.ash,
      titleTextStyle: LcText.body,
      subtitleTextStyle: LcText.small,
      minVerticalPadding: 12,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: Lc.moon, linearTrackColor: Lc.haze),
  );
}
