import 'package:material_ui/material_ui.dart';

/// Theme-adaptive color palette for "Afterglow".
@immutable
class LcPalette extends ThemeExtension<LcPalette> {
  final bool isDark;
  final Color bg;
  final Color surface;
  final Color surfaceSolid;
  final Color surfaceHigh;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color brand;
  final Color danger;
  final Color offOrb;

  const LcPalette({
    required this.isDark,
    required this.bg,
    required this.surface,
    required this.surfaceSolid,
    required this.surfaceHigh,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.brand,
    required this.danger,
    required this.offOrb,
  });

  static const dark = LcPalette(
    isDark: true,
    bg: Color(0xFF0A0A12),
    surface: Color(0x0FFFFFFF),
    surfaceSolid: Color(0xFF151424),
    surfaceHigh: Color(0x1CFFFFFF),
    border: Color(0x1AFFFFFF),
    textPrimary: Color(0xFFF4F3FA),
    textSecondary: Color(0xFFA09FB8),
    brand: Color(0xFF8B7CFF),
    danger: Color(0xFFFF6B7A),
    offOrb: Color(0xFF242238),
  );

  static const light = LcPalette(
    isDark: false,
    bg: Color(0xFFF4F3FA),
    surface: Color(0xC7FFFFFF),
    surfaceSolid: Color(0xFFFFFFFF),
    surfaceHigh: Color(0xF2FFFFFF),
    border: Color(0x14121026),
    textPrimary: Color(0xFF121026),
    textSecondary: Color(0xFF636080),
    brand: Color(0xFF6558F5),
    danger: Color(0xFFE0485A),
    offOrb: Color(0xFFDCD9EB),
  );

  @override
  LcPalette copyWith({
    bool? isDark,
    Color? bg,
    Color? surface,
    Color? surfaceSolid,
    Color? surfaceHigh,
    Color? border,
    Color? textPrimary,
    Color? textSecondary,
    Color? brand,
    Color? danger,
    Color? offOrb,
  }) {
    return LcPalette(
      isDark: isDark ?? this.isDark,
      bg: bg ?? this.bg,
      surface: surface ?? this.surface,
      surfaceSolid: surfaceSolid ?? this.surfaceSolid,
      surfaceHigh: surfaceHigh ?? this.surfaceHigh,
      border: border ?? this.border,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      brand: brand ?? this.brand,
      danger: danger ?? this.danger,
      offOrb: offOrb ?? this.offOrb,
    );
  }

  @override
  LcPalette lerp(ThemeExtension<LcPalette>? other, double t) {
    if (other is! LcPalette) return this;
    return LcPalette(
      isDark: t < 0.5 ? isDark : other.isDark,
      bg: Color.lerp(bg, other.bg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceSolid: Color.lerp(surfaceSolid, other.surfaceSolid, t)!,
      surfaceHigh: Color.lerp(surfaceHigh, other.surfaceHigh, t)!,
      border: Color.lerp(border, other.border, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      brand: Color.lerp(brand, other.brand, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      offOrb: Color.lerp(offOrb, other.offOrb, t)!,
    );
  }
}

/// Design tokens: "Afterglow".
class Lc {
  // Legacy dark constants kept for static contexts / fallbacks
  static const dusk = Color(0xFF0A0A12);
  static const twilight = Color(0xFF151424);
  static const haze = Color(0xFF222038);
  static const line = Color(0x1AFFFFFF);
  static const moon = Color(0xFFF4F3FA);
  static const ash = Color(0xFFA09FB8);
  static const ember = Color(0xFFFF6B7A);
  static const offGlass = Color(0xFF242238);
  static const lamp = Color(0xFF8B7CFF); // Iris Violet brand accent
  static const warmLamp = Color(0xFFFFD9A8);

  /// Read the active theme palette from context.
  static LcPalette of(BuildContext context) =>
      Theme.of(context).extension<LcPalette>() ?? LcPalette.dark;

  // Type
  static const display = 'Unbounded';
  static const body = 'Atkinson';

  // Spacing (4-pt grid)
  static const s1 = 4.0, s2 = 8.0, s3 = 12.0, s4 = 16.0, s5 = 24.0, s6 = 32.0, s7 = 48.0;

  // Radii
  static const rArch = 999.0;
  static const rPanel = 24.0;
  static const rControl = 16.0;
  static const rPill = 999.0;

  // Motion
  static const quick = Duration(milliseconds: 120);
  static const settle = Duration(milliseconds: 280);
  static const hero = Duration(milliseconds: 360);
  static const bleed = Duration(milliseconds: 450);
  static const curve = Curves.easeOutCubic;

  /// Minimum touch target.
  static const touch = 48.0;

  /// Text color that reads on top of [c].
  static Color onColor(Color c) => c.computeLuminance() > 0.45 ? const Color(0xFF121026) : const Color(0xFFF4F3FA);

  /// A light's color made usable as a UI accent on the active background.
  static Color accentFrom(Color c, {bool on = true, bool isDark = true}) {
    if (!on) return isDark ? LcPalette.dark.textSecondary : LcPalette.light.textSecondary;
    final hsl = HSLColor.fromColor(c);
    if (hsl.lightness < 0.16) return isDark ? LcPalette.dark.brand : LcPalette.light.brand;
    final minL = isDark ? 0.48 : 0.34;
    final maxL = isDark ? 0.78 : 0.54;
    return hsl.withLightness(hsl.lightness.clamp(minL, maxL)).toColor();
  }
}
