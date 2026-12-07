import 'package:material_ui/material_ui.dart';

/// Design tokens: "Dusk window".
///
/// The room is dusk violet, never black. The only accent is the light itself:
/// each screen takes its accent from the color of the light it shows. Glow
/// comes only from lights; panels are flat. See docs/app/design.md.
class Lc {
  // Palette
  static const dusk = Color(0xFF17162A); // background: the room after sunset
  static const twilight = Color(0xFF221F3A); // panels
  static const haze = Color(0xFF2E2A4D); // raised controls, slider tracks
  static const line = Color(0xFF3B3660); // hairlines, outlines
  static const moon = Color(0xFFECE8FF); // primary text
  static const ash = Color(0xFF9A94BD); // secondary text
  static const ember = Color(0xFFFF6B7A); // errors and destructive actions
  static const offGlass = Color(0xFF3A3656); // a window with the light off

  /// Accent when no light is in context (empty states, app-level screens):
  /// a warm lamp white, the color of preset 1.
  static const lamp = Color(0xFFFFD9A8);

  // Type
  static const display = 'Unbounded';
  static const body = 'Atkinson';

  // Spacing (4-pt grid)
  static const s1 = 4.0, s2 = 8.0, s3 = 12.0, s4 = 16.0, s5 = 24.0, s6 = 32.0, s7 = 48.0;

  // Radii: a hierarchy, not one value for everything
  static const rArch = 999.0; // window tops: lights only
  static const rPanel = 20.0;
  static const rControl = 14.0;
  static const rPill = 999.0;

  // Motion
  static const quick = Duration(milliseconds: 160); // answers a touch
  static const settle = Duration(milliseconds: 320); // a light changes color
  static const curve = Curves.easeOutCubic;

  /// Minimum touch target.
  static const touch = 48.0;

  /// Text color that reads on top of [c].
  static Color onColor(Color c) => c.computeLuminance() > 0.45 ? dusk : moon;

  /// A light's color made usable as a UI accent on dusk: very dark colors
  /// (or off) fall back to [lamp], so the accent never disappears.
  static Color accentFrom(Color c, {bool on = true}) {
    if (!on) return ash;
    final hsl = HSLColor.fromColor(c);
    if (hsl.lightness < 0.18) return lamp;
    return hsl.withLightness(hsl.lightness.clamp(0.45, 0.78)).toColor();
  }
}
