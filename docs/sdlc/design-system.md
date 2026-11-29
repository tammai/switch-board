# Design system

<!-- Project-owned. Every UI change follows it: `.claude/rules/sdlc-ui.md` loads with UI files and `sdlc:ui-reviewer` checks diffs against it. This file points at the source of truth and copies no values. -->

## Source of truth
- Spec: [`docs/DESIGN.md`](../DESIGN.md), the whole design system: principles, appearances, colour, materials and Liquid Glass, typography, widgets, symbols, layout, motion, accessibility and the QA matrix. It wins wherever this file is silent.
- Library: standard SwiftUI and AppKit components (`MenuBarExtra`, `Picker(.segmented)`, `Toggle`, `Button`, `Menu`, `Table`, `NSPanel`); no third-party UI library.
- Tokens: semantic system colours and text styles (DESIGN.md §4, §6); there is no tokens file.
- Glass: one `GlassStyle` helper wraps `if #available(macOS 26, *)`; views never branch themselves (DESIGN.md §2, §5).
- Icons: SF Symbols from the table in DESIGN.md §8; never emoji as icons.
- Fonts: SF Pro through text styles only.
- Themes: Light, Dark and Liquid Glass (Clear and Tinted), following the system live.

## Tokens
- Color roles: DESIGN.md §4 (semantic roles, usage thresholds, session states, account identity colours).
- Spacing: DESIGN.md §10 (popover 360 pt wide, padding 14, section spacing 12, row padding 8, hit target 28).
- Type: DESIGN.md §6; live numbers use `.monospacedDigit()`.
- Radius / shadow / motion: concentric radii (§10); motion per §11.

## Components to reuse
| Need | Use | Not |
|---|---|---|
| Tabs | `Picker(.segmented)` | a custom tab bar |
| Primary row action | `Button` with `.borderedProminent` | custom glass inside the popover |
| Destructive action | `Button(role: .destructive)` | a red-tinted plain button |
| Session list in the panel | `Table` with `.searchable` | a hand-built grid |
| Glass or material background | the `GlassStyle` helper | `glassEffect` or `#available` in a view |

## Patterns
- Layout, forms, feedback, empty and error states: DESIGN.md §5, §10 and §12.
- Every state has a symbol and text as well as a colour.

## Don't
- No custom glass beyond the bulk-action bar and the "needs you" chip; no glass on glass.
- No hard-coded colours, fixed point sizes or fixed blue; no opaque background painted over the popover.
- No main window, no Dock icon.

## Changing the system
A new token, component or glass element is proposed in the feature's design or in review, approved by Tam, then added to `docs/DESIGN.md` in the same change.
