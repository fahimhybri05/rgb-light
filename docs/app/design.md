# Design system: "Afterglow"

Files: `lib/theme/tokens.dart`, `lib/theme/app_theme.dart`, `lib/widgets/`.

## Idea

The subject is small lamps lit around a home in the evening, including grow and aquarium-style light. The app is an **atmospheric room at night**: deep midnight ink (`#0A0A12`) by default, with a **Daylight** light mode (`#F4F3FA`) selectable in Settings. Every light is a **Luminous Orb** whose color and glow spill into the surrounding canvas.

- **Ambient color bleed:** Screens with active lights (Home, Light Detail, Onboarding, Wave Editor) render a soft, large radial gradient (`AmbientBleed`) behind the top of the screen, crossfading over `450 ms` as lights change.
- **The light is the accent:** Inside Light Detail and Wave Editor, controls inherit `Lc.accentFrom()` from the light's own color. Where no light is in context, the brand accent is iris violet (`#8B7CFF` dark / `#6558F5` light).
- **Frosted depth:** Cards (`GlassCard`) use translucent glass with a subtle top-rim specular gradient, `1 px` hairline borders, and a soft ambient shadow in **Daylight** light mode for crisp separation over `#F4F3FA`. Bottom bars (`FloatingNavPill` and Light Detail's 5-tab deck) use `BackdropFilter` blur (`sigma 20`).
- **One hand & mobile-first:** Navigation and section decks sit in floating pills at the bottom, power toggles sit within thumb reach, compact phones (`< 360 dp`) scale spacing/typography cleanly without clipping, and rotating a phone into landscape splits hero visuals and controls side-by-side. Minimum touch target is `48 dp`.

## Color (`LcPalette`)

| Token | Dark ("Midnight Ink") | Light ("Daylight") | Use |
|---|---|---|---|
| `bg` | `#0A0A12` | `#F4F3FA` | Base scaffold background |
| `surface` | `rgba(255,255,255, 0.06)` | `rgba(255,255,255, 0.78)` | Frosted glass cards & sheets |
| `surfaceSolid` | `#151424` | `#FFFFFF` | Opaque dialogs, menus, bottom sheets |
| `surfaceHigh` | `rgba(255,255,255, 0.11)` | `rgba(255,255,255, 0.95)` | Raised controls, active pills, slider tracks |
| `border` | `rgba(255,255,255, 0.10)` | `rgba(18,16,38, 0.08)` | `1 px` frosted hairline |
| `textPrimary` | `#F4F3FA` | `#121026` | Primary text, headings, values |
| `textSecondary` | `#A09FB8` | `#636080` | Secondary text, status lines, icons |
| `brand` | `#8B7CFF` | `#6558F5` | Iris violet app-level accent |
| `danger` | `#FF6B7A` | `#E0485A` | Errors and destructive actions |
| `offOrb` | `#242238` | `#DCD9EB` | Smoky dim glass when a light is off |

**Accent from a light.** `Lc.accentFrom(color, on:, isDark:)` clamps lightness (`0.48–0.78` on dark, `0.34–0.54` on light) so any light's color stays readable. Very dark colors fall back to `brand`, and an off light uses `textSecondary`.

**Text on a color.** `Lc.onColor(color)` picks dark ink or light moon text by luminance, for example on preset numbers.

## Type

Two families, both bundled offline (SIL OFL, in `assets/fonts/`):

- **Unbounded** (`Lc.display`): geometric display font for titles, headings, the hero brightness number, and numeric values.
- **Atkinson Hyperlegible** (`Lc.body`): high-legibility sans for body text, labels, and buttons.

| Style | Family | Size / weight | Use |
|---|---|---|---|
| `hero` | Unbounded | 48 / 600, tight tracking, tabular | Brightness number |
| `title` | Unbounded | 24 / 600 | Screen titles, sheet titles |
| `heading` | Unbounded | 16 / 600 | Card titles, app bar |
| `number` | Unbounded | 14 / 500, tabular figures | Slider values, times |
| `body` | Atkinson | 15 / 400, 1.45 line height | Text |
| `bodyStrong` | Atkinson | 15 / 700 | Buttons, names |
| `small` | Atkinson | 13 / 400 | Help lines, status |

All labels are in sentence case.

## Spacing, radii, motion

- **Spacing:** 4-pt grid, `s1`–`s7` = `4, 8, 12, 16, 24, 32, 48`.
- **Radii:**
  - `24` (`rPanel`) for frosted cards and panels
  - `16` (`rControl`) for slider tracks and inputs
  - `999` (`rPill`) for navigation pills, chips, and buttons
- **Motion:**
  - `quick` (`120 ms`) answers a touch (`TactilePress` scale to `0.96`)
  - `settle` (`280 ms`, `easeOutCubic`) animates orb color, brightness, and numeric counters
  - `hero` (`360 ms`) flies the `LightOrb` via `Hero` from Home tiles to Light Detail
  - `bleed` (`450 ms`) crossfades the ambient background glow

## Brand mark, loader & launcher icons

Defined in `lib/widgets/lc_logo.dart` (`LcLogo`, `LcLoader`, `LcLogoPainter`):

- **Mark (`LcLogo`):** A luminous 3D glass prism sphere (Iris Violet, Warm Coral-Amber, and Lagoon Cyan caustics) enclosing a glowing white **Daylight S-Wave** filament, framed by dual broken **spectrum orbit arcs** (`#FF7A45 → #FF4D8D → #8B7CFF → #38E4FF`) and a glowing white photon node. `showTile: true` frames it inside a Midnight Ink squircle badge with a specular glass rim.
- **Animated loader (`LcLoader`):** Animates the exact logo across all loading, connecting, pairing, scanning, saving, scene-applying, and OTA states—rotating the spectrum orbit and photon node, breathing the prism core, and flowing the wave filament. Passing `progress` (`0.0..1.0`) switches the outer ring to a determinate spectrum progress arc (used during firmware updates). Respects system reduced-motion settings.
- **Launcher icons:** Rendered directly from `LcLogoPainter` across Android (`mipmap-anydpi-v26` adaptive foreground/background XML + `mipmap-*` squircle and round PNGs), iOS (`AppIcon.appiconset` opaque RGB PNGs), and Web (`web/favicon.png` + `web/icons/`).

## Components (`lib/widgets/`)

- **`LcLogo`, `LcLoader`** (`lc_logo.dart`): Vector brand mark and animated brand loader (indeterminate and determinate `progress`).
- **`LightOrb`** (`light_orb.dart`): 3-layer luminous glass sphere (outer blurred halo scaled by brightness, radial glass gradient with specular highlight, subtle inner rim). Off lights render as smoky glass (`offOrb`). Supports `heroTag`.
- **`GlassCard`, `TactilePress`, `AmbientBleed`, `FloatingNavPill`** (`glass_card.dart`): Directional-lit frosted containers (with Light-mode ambient shadow), scale+haptic press wrapper, radial background bleed, and blurred floating bottom navigation pill.
- **`LcSlider`** (`lc_slider.dart`): Thick `46 dp` gradient-filled track with capsule thumb and 10 % haptic detents, built on Flutter's `Slider` for accessibility.
- **`WaveChart`, `WaveMini`** (`wave_chart.dart`): Pinch-to-zoom, pan-and-drag multi-point wave curve with color band, pulse windows, sun markers, and play-head matching `WaveCurve`.
- **`Panel`, `SwitchRow`, `EmptyState`, `confirm()`, `askText()`, `toast()`** (`common.dart`): Theme-adaptive glass panels, full-row switch targets, centered frosted empty states (with `LightOrb` or `LcLogo` stage), and action-named dialogs.
