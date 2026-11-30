# Switchboard — Design spec (macOS)

Follows Apple's Human Interface Guidelines for macOS and the Liquid Glass design system (macOS 26 Tahoe). The canvas mockups show layout and content; this spec defines how it must look and behave in **Light, Dark and Liquid Glass**, including every system appearance and accessibility setting.

## 1. Principles
1. **System first.** Use standard SwiftUI/AppKit components (`MenuBarExtra`, `Picker(.segmented)`, `Toggle`, `Button`, `Menu`, `Table`, `NSPanel` toolbar). On macOS 26 they adopt Liquid Glass and the new control design automatically; custom drawing is the exception.
2. **Glass is for the functional layer, not content.** Liquid Glass floats controls and navigation above content. Lists of accounts and sessions are content: they sit on standard materials or plain backgrounds, never on custom glass.
3. **Use glass sparingly.** Apple: limit custom Liquid Glass to the most important functional elements. Switchboard has exactly two custom glass elements (§5): the floating bulk-action bar and the "needs you" badge chip.
4. **No glass on glass.** A glass surface never contains another custom glass surface; group neighbours in one `GlassEffectContainer` instead.
5. **Meaning never depends on colour or transparency alone.** Every state also has a symbol and text.
6. **Never hard-code appearance.** All colours are semantic or system colours that adapt to Light/Dark, accent colour, Clear/Tinted and contrast settings.

## 2. Platform targets
| macOS | Look |
|---|---|
| **26 Tahoe and later** (primary) | Full Liquid Glass: system glass on popover, panel toolbar, controls; custom glass per §5 |
| 14 Sonoma – 15 Sequoia (fallback) | Same layout; `glassEffect` replaced by standard materials (`.regularMaterial` / `NSVisualEffectView`), bordered controls. Wrap with `if #available(macOS 26, *)` in one `GlassStyle` helper so views never branch themselves. |

## 3. Appearances Switchboard must support
All are system-driven; the app follows them live (no restart).

| Setting (System Settings) | What changes in Switchboard |
|---|---|
| **Appearance: Light / Dark / Auto** | Semantic colours flip; glass adapts to content brightness behind it. Optional override in Settings › Appearance: System (default) / Light / Dark. |
| **Liquid Glass: Clear / Tinted** (macOS 26.1+) | Nothing to implement — system glass becomes more opaque in Tinted. Test both. |
| **Accent colour / highlight colour** | Primary buttons, selection, toggles use `Color.accentColor` — never a fixed blue. |
| **Icon & widget style: Default / Dark / Clear / Tinted** | App icon variants (§9) and widget rendering modes (§7). |
| **Reduce Transparency** | All glass and materials become opaque (system does this for standard components). Custom glass falls back to `windowBackgroundColor` / `controlBackgroundColor` fills. Read `@Environment(\.accessibilityReduceTransparency)`. |
| **Increase Contrast** (forces Reduce Transparency on Tahoe) | Add 1 pt `separatorColor` borders to cards, rows and bars; usage bars get a track outline; no tonal-only separation. `@Environment(\.colorSchemeContrast) == .increased`. |
| **Reduce Motion** | No glass morphing or springy transitions; crossfades ≤ 150 ms. `@Environment(\.accessibilityReduceMotion)`. |
| **Differentiate Without Colour** | State dots gain shapes (● working, ◐ idle, ! needs you); usage bars always show the percentage text. |

## 4. Colour
Use **semantic colours only**; they resolve per appearance and contrast automatically.

| Role | SwiftUI / AppKit |
|---|---|
| Primary text | `.primary` / `labelColor` |
| Secondary text (meta, reset times) | `.secondary` / `secondaryLabelColor` |
| Tertiary (hints) | `tertiaryLabelColor` — only ≥ 13 pt or non-essential text |
| Separators, card borders | `separatorColor` |
| Card / grouped background in popover | `.background.secondary` (fallback `controlBackgroundColor`) |
| Panel content background | `windowBackgroundColor` / `.background` |
| Primary action, selection, toggles | `Color.accentColor` |
| Destructive (Stop) | `.red` role via `Button(role: .destructive)` |

**Usage thresholds** (5-hour and weekly bars): < 60 % `systemGreen`, 60–84 % `systemOrange`, ≥ 85 % `systemRed`; track `quaternaryLabelColor`. Always paired with "72 % · resets 11:00" text. In Increase Contrast, bars add an outline.

**Session states:** working = accent colour, idle = `secondaryLabelColor`, needs you = `systemRed`, ended unexpectedly = `systemOrange`; each with an SF Symbol (§8).

**Account identity colours:** user picks from 8 system colours that adapt to Light/Dark — orange, blue, purple, teal, pink, indigo, brown, gray (System default is always gray). Used only as small dots/tags, never as text or large fills.

**Contrast:** text ≥ 4.5 : 1 against its actual background in Light, Dark, Clear and Tinted; verify on bright and dark wallpapers (glass shows what's behind it).

## 5. Materials and Liquid Glass per surface
| Surface | Material | Implementation notes |
|---|---|---|
| **Menu bar item** | System menu bar (glass on Tahoe) | **Template image** (monochrome, system tints it). 5-hour ring drawn as template; only the ≥ 85 % state may use `systemRed` (setting: "Colour the menu bar icon when near a limit", on). Badge for "needs you" = small filled red circle with count. |
| **Popover** (`MenuBarExtra(.window)`) | System-provided glass window background | Don't paint an opaque background over it. Content cards use the grouped background (§4) — standard material, not glass. Segmented tab bar = native `Picker(.segmented)` (adopts glass). |
| **Popover controls** | System | Primary row action *Switch Code* = `.borderedProminent`; others `.bordered`; text links `.link`. No custom glass inside the popover (glass on glass). |
| **Sessions panel** (`NSPanel`, utility style) | Toolbar: system glass (`.toolbar` + window style `.titleBar`); content: `windowBackgroundColor` | `Table` with standard row striping; search via `.searchable`; group-by = segmented picker in toolbar. Content scrolls under the glass toolbar (scroll edge effect, system default). |
| **Bulk-action bar** (custom glass #1) | `glassEffect(.regular.interactive(), in: .capsule)` | Floats at the bottom centre of the panel when ≥ 1 row is selected; its buttons sit in one `GlassEffectContainer` and morph in/out with `glassEffectID` (crossfade under Reduce Motion). Opaque capsule with border under Reduce Transparency. |
| **"Needs you" chip** (custom glass #2) | `glassEffect(.regular.tint(.red), in: .capsule)` | Filter chip in the Sessions tab/panel toolbar; tint only because it carries meaning. |
| **Menus** (Move to account, row ⋯) | System `Menu` | Morphs from its button on Tahoe automatically. |
| **Sheets** (Add account, uninstall confirmation) | System sheet | Standard. |
| **Notifications** | System banners | Text only; actions via `UNNotificationAction`. |
| **Widgets** | System widget glass | See §7. |

Glass variant rule: always **`.regular`**. `.clear` is only for elements over visually rich media, which Switchboard doesn't have.

## 6. Typography
SF Pro through **text styles only** (no fixed point sizes in code), so text scales with the system text-size setting where supported.

| Use | Style |
|---|---|
| Popover title "Switchboard" | `.headline` |
| Account / session name | `.body.weight(.semibold)` (popover: `.callout.weight(.semibold)`) |
| Meta (project, where, plan) | `.caption` + `.secondary` |
| Bar labels, percentages, reset times | `.caption` with `.monospacedDigit()` |
| Section headers in Settings | `.caption.weight(.semibold)` + `.secondary` |
| Widget large number (72 %) | `.title2.weight(.bold)` + `.monospacedDigit()` |

Numbers that update live always use monospaced digits so rows don't jitter.

## 7. Widgets
- `containerBackground(.fill.tertiary, for: .widget)` — the system applies its glass/clear/tinted treatment; never draw a custom opaque card.
- Support all rendering modes via `@Environment(\.widgetRenderingMode)`:
  - **fullColor** (Default/Dark style): colours as §4.
  - **accented** (Tinted style): mark usage bars, rings and the active marker with `.widgetAccentable()`; everything else monochrome. States must still read without colour (text + symbols).
  - **vibrant** (Clear style / desktop over wallpaper): rely on hierarchy (`.primary`/`.secondary`), not colour; keep text on the glass, never over raw wallpaper.
- Interactive *Switch* buttons: `Button(intent:)`, `.buttonStyle(.bordered)`; they become glass in Clear/Tinted automatically.
- Stale data: `.secondary` text "as of 09:12" and reduced-opacity bars (but not below 3 : 1).

## 8. Iconography — SF Symbols
Rendering: hierarchical by default, monochrome in menu bar and accented widgets. Weight matches adjacent text.

| Meaning | Symbol |
|---|---|
| Account | `person.crop.circle` |
| System default account | `person.crop.circle.badge.checkmark` |
| Orca-owned | `square.stack.3d.up` (label "Orca") |
| Switch | `arrow.triangle.2.circlepath` |
| Terminal / VS Code | `terminal` / `chevron.left.forwardslash.chevron.right` |
| Pop out panel | `rectangle.portrait.on.rectangle.portrait` |
| Focus session | `scope` |
| Move to account | `arrow.right.circle` |
| Stop | `stop.circle` |
| Working / idle / needs you | `circle.fill` (accent) / `moon.zzz` / `exclamationmark.bubble.fill` (red) |
| Usage | `gauge.with.dots.needle.67percent` |
| Refresh | `arrow.clockwise` |
| Settings | `gearshape` |

## 9. App icon
Layered icon built in **Icon Composer** with Default (light), Dark, Clear and Tinted variants: a simple switch/track glyph on a single-colour field; no text; legible at 16 pt in the Clear and Tinted styles. Menu bar uses the separate template image (§5).

## 10. Layout and shape
- Popover width 360 pt; outer padding 14 pt; section spacing 12 pt; row padding 8 pt; minimum hit target 28 pt (macOS) for row actions.
- Corner radii **concentric** with their container (inner radius = outer radius − padding); on Tahoe prefer the system's concentric shape APIs over hand-tuned radii.
- Panel: default 960 × 600 pt, min 720 × 420, remembers size/position; "Stay on top" sets `.floating` level.
- Widgets: system small / medium / large sizes; content insets from `.containerRelativeFrame`/system margins, not fixed values.

## 11. Motion
- Tab changes: system segmented behaviour.
- Bulk bar and chip: glass morph (`withAnimation(.smooth)` + `glassEffectID`).
- Switching: the active marker moves to the new row with a matched-geometry transition; usage bars animate width changes ≤ 300 ms.
- Reduce Motion: replace all of the above with crossfades; no bouncing.

## 12. Accessibility
- VoiceOver labels on every icon-only control ("Pop out sessions dashboard", "Switch Code to Personal"); rows read as "Work, Orca account, Max 5x, 72 percent of 5-hour limit, resets 11:00, active".
- Full keyboard: popover tabs ⌘1–5, panel ↑↓ ↩ ⌘M ⌫, Esc closes. Global (changeable in Settings › Shortcuts): ⌃⌥⌘C popover, ⌃⌥⌘S Sessions panel, ⌃⌥⌘1–9 switch Code to account N.
- All §3 settings honoured; no information carried by colour, transparency or motion alone.

## 13. QA matrix
Test every screen (popover tabs, panel, widgets S/M/L, notifications) in:
- Light × Dark
- Liquid Glass Clear × Tinted
- Reduce Transparency on; Increase Contrast on
- Reduce Motion on; Differentiate Without Colour on
- Icon & widget style Default, Dark, Clear, Tinted
- Bright wallpaper and dark wallpaper; two different accent colours
- macOS 15 fallback build
Snapshot tests cover Light/Dark × Increase Contrast for popover and widgets; the rest is a manual checklist in `docs/`.

## 14. Windows (Phase 5) equivalents
Light/Dark/High Contrast from system theme; Mica for the flyout and panel background, Acrylic only for transient surfaces; Fluent semantic brushes; Segoe Fluent Icons mapped from §8; same no-colour-only rule.
