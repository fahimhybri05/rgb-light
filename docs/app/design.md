# Design system: "Dusk window"

Files: `lib/theme/tokens.dart`, `lib/theme/app_theme.dart`, `lib/widgets/`.

## Idea

The subject is small lamps lit around a home in the evening, including grow and aquarium-style light (UV, daylight curve). The app is a **room at dusk**: violet-dark, calm and flat. Every light is a **glowing arch window** in that room.

- **The light is the only accent.** A screen about one light takes its accent from that light's color. The app has no brand color of its own.
- **Only lights glow.** The arch windows carry a soft colored glow that scales with brightness. Panels, buttons and cards are flat, with no shadows.
- **One memorable element:** the arch. It appears on the light tiles, the light hero, the presets, the scenes, the scan list and the Android widget. Everything around it stays quiet.
- **One hand.** Navigation and section tabs sit at the bottom, and power buttons sit under each tile. Touch targets are 48 dp or more.

## Color

| Token | Hex | Use |
|---|---|---|
| `Lc.dusk` | `#17162A` | Background: the room after sunset (violet, not black) |
| `Lc.twilight` | `#221F3A` | Panels, bottom bars, sheets |
| `Lc.haze` | `#2E2A4D` | Raised controls, slider tracks, chips |
| `Lc.line` | `#3B3660` | Hairlines, outlines |
| `Lc.moon` | `#ECE8FF` | Primary text, primary buttons |
| `Lc.ash` | `#9A94BD` | Secondary text, icons |
| `Lc.ember` | `#FF6B7A` | Errors and destructive actions only |
| `Lc.offGlass` | `#3A3656` | A window whose light is off |
| `Lc.lamp` | `#FFD9A8` | Warm lamp white: the accent where no light is in context |

**Accent from a light.** `Lc.accentFrom(color, on:)` clamps the lightness to 0.45–0.78, so a light's color stays visible on dusk. Colors darker than 0.18 lightness fall back to `lamp`, and an off light gives `ash`.

**Text on a color.** `Lc.onColor(color)` picks `dusk` or `moon` by luminance, for example for the preset numbers.

## Type

Two families, both bundled (SIL OFL, in `assets/fonts/`), so the app looks the same offline.

- **Unbounded** (`Lc.display`): wide and rounded, like a lamp's shade. Used for the titles, light names in headings, the big brightness number and numeric values.
- **Atkinson Hyperlegible** (`Lc.body`): made for legibility, which helps in a dark room. Used for body text, labels and buttons.

The scale (`LcText`) is modular, about 1.25 from 15 px:

| Style | Family | Size / weight | Use |
|---|---|---|---|
| `hero` | Unbounded | 44 / 600, tight tracking | Brightness number |
| `title` | Unbounded | 24 / 500 | Screen titles, sheet titles |
| `heading` | Unbounded | 17 / 500 | Panel titles, app bar |
| `number` | Unbounded | 15 / 500, tabular figures | Slider values, times |
| `body` | Atkinson | 15 / 400, 1.45 line height | Text |
| `bodyStrong` | Atkinson | 15 / 700 | Buttons, names |
| `small` | Atkinson | 13 / 400, `ash` | Help lines, status |

All labels are in sentence case. There are no all-caps eyebrows, no numbered markers and no middle-dot meta strings.

## Spacing, radii, motion

- **Spacing:** a 4-pt grid, `s1`–`s7` = 4, 8, 12, 16, 24, 32 and 48.
- **Radii** form a hierarchy:
  - arch tops (lights only)
  - 20 for panels
  - 14 for controls and slider tracks
  - pills for buttons and chips
- **Motion:**
  - `quick` (160 ms) answers a touch.
  - `settle` (320 ms, ease-out cubic) moves a window to a new color or brightness.
  - There is no motion the user did not cause.

## Components (`lib/widgets/`)

- **`ArchWindow`** (`arch_window.dart`):
  - The signature shape, with an arch top and rounded bottom corners.
  - The glass is a radial gradient, brightest low in the window like a lamp. The glow is the window's shape, blurred, at an opacity that scales with brightness.
  - An off light is dim glass with a hairline rim.
  - Color and brightness animate over `settle`.
  - `glow` scales the glow down for small uses: 0.6 on tiles, 0.25–0.35 for swatches.
- **`LcSlider`** (`lc_slider.dart`):
  - A tactile slider built on Flutter's `Slider`, so keyboard, focus and screen readers keep working.
  - The track is 44 dp thick, with a gradient fill up to the thumb.
  - The thumb is a white capsule inside the track.
  - A haptic tick every 10 %. The label sits on the left, the value on the right in `number` style.
- **`WaveChart`** (`wave_chart.dart`):
  - The daylight curve with its area filled in the light's accent, and a dashed "now" line.
  - Drag to set an hour; a live readout shows "06:00 at 15%".
  - It uses `WaveCurve`, which matches the firmware's curve exactly.
- **`Panel`, `SwitchRow`, `EmptyState`, `confirm()`, `askText()`, `toast()`** (`common.dart`):
  - Panels are flat containers with a `heading` title.
  - In a `SwitchRow` the whole row is the touch target.
  - Confirm dialogs name the action on their button ("Delete group", not "OK"). Destructive ones use `ember`.

## Writing

- Name actions by what they do: "Save schedule", "Install update", "Forget light". The resulting toast uses the same verb: "Schedule saved".
- Errors say what happened and what to do: "The light did not answer. Your changes are not saved yet." They never apologize.
- Empty states point to the next step: "Add your first light".

## Accessibility

- Touch targets are at least 48 dp.
- Light tiles, preset tiles and color swatches have semantic labels ("Desk, 62%", "Use preset 2, 100 percent", "Orange").
- The brightness hero reads as one value.
- The sliders announce their formatted values.
- The wave chart points screen-reader users to the exact per-hour fields.
- Text contrast: `moon` on `dusk` is about 14:1, and `ash` on `dusk` about 6:1.
