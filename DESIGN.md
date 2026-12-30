---
name: Glovebook
description: Dual-firing clay and Onyina Jade visual system for Nil Nag's private iPhone and iPad vehicle maintenance and fuel logbook.
colors:
  onyina-jade-light: "#0D5E43"
  onyina-jade-light-high: "#064A33"
  onyina-jade-dark: "#53CFA0"
  onyina-jade-dark-high: "#70F0BE"
  fired-terracotta-light: "#8C3B08"
  fired-terracotta-light-high: "#6B2800"
  fired-terracotta-dark: "#F09A4F"
  fired-terracotta-dark-high: "#FFB878"
  kiln-gold-light: "#754300"
  kiln-gold-light-high: "#593100"
  kiln-gold-dark: "#F0BC54"
  kiln-gold-dark-high: "#FFD275"
  ember-crimson-light: "#9C1E19"
  ember-crimson-light-high: "#7A100C"
  ember-crimson-dark: "#FF857D"
  ember-crimson-dark-high: "#FFB8B3"
  kiln-iron-light: "#2C3E4C"
  kiln-iron-light-high: "#192630"
  kiln-iron-dark: "#8BB8D9"
  kiln-iron-dark-high: "#B3D7F2"
  chart-energy-light: "#06483E"
  chart-energy-light-high: "#03332B"
  chart-energy-dark: "#74ECC8"
  chart-energy-dark-high: "#96FAE0"
  chart-service-light: "#D66518"
  chart-service-light-high: "#B24B06"
  chart-service-dark: "#CA6A28"
  chart-service-dark-high: "#DF7A32"
  buff-ground: "#F3EAE0"
  buff-slip-slab: "#E8DDD0"
  buff-kiln-well: "#DDD0C0"
  buff-clay-border: "#CBBBA8"
  charred-earth-ink: "#1B1512"
  roasted-umber-muted: "#544840"
  roasted-umber-high: "#3A302A"
  sunlit-kaolin: "#FFF9F2"
  pure-white: "#FFFFFF"
  blackware-ground: "#171412"
  blackware-slab: "#221D19"
  blackware-kiln-well: "#110E0D"
  blackware-clay-border: "#2E2722"
  warm-kaolin-chalk: "#F4EFE8"
  burnished-ash-muted: "#B5AAA0"
  burnished-ash-high: "#D8CFC7"
typography:
  display:
    fontFamily: "-apple-system, BlinkMacSystemFont, SF Pro Display, Segoe UI, Helvetica, Arial, sans-serif"
    fontSize: "3.1rem"
    fontWeight: 750
    lineHeight: 1.14
    letterSpacing: "-0.026em"
  headline:
    fontFamily: "-apple-system, BlinkMacSystemFont, SF Pro Display, Segoe UI, Helvetica, Arial, sans-serif"
    fontSize: "1.85rem"
    fontWeight: 700
    lineHeight: 1.18
    letterSpacing: "-0.022em"
  title:
    fontFamily: "-apple-system, BlinkMacSystemFont, SF Pro Text, Segoe UI, Helvetica, Arial, sans-serif"
    fontSize: "1.0625rem"
    fontWeight: 600
    lineHeight: 1.3
    letterSpacing: "-0.015em"
  body:
    fontFamily: "-apple-system, BlinkMacSystemFont, SF Pro Text, Segoe UI, Helvetica, Arial, sans-serif"
    fontSize: "1rem"
    fontWeight: 400
    lineHeight: 1.5
  numeric:
    fontFamily: "-apple-system, BlinkMacSystemFont, SF Pro Text, Segoe UI, Helvetica, Arial, sans-serif"
    fontSize: "1.375rem"
    fontWeight: 700
    lineHeight: 1.25
    fontFeature: "tnum"
  label:
    fontFamily: "-apple-system, BlinkMacSystemFont, SF Pro Text, Segoe UI, Helvetica, Arial, sans-serif"
    fontSize: "0.9375rem"
    fontWeight: 600
    lineHeight: 1.25
    fontFeature: "tnum"
  code:
    fontFamily: "ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace"
    fontSize: "0.875rem"
    fontWeight: 400
    lineHeight: 1.4
rounded:
  code: "5px"
  badge: "6px"
  pill: "8px"
  slab: "10px"
  button: "12px"
  chip: "14px"
  card: "16px"
spacing:
  xs: "6px"
  sm: "10px"
  md: "14px"
  lg: "16px"
  xl: "24px"
  xxl: "56px"
components:
  button-primary:
    backgroundColor: "{colors.onyina-jade-light}"
    textColor: "{colors.pure-white}"
    typography: "{typography.label}"
    rounded: "{rounded.button}"
    padding: "8px 12px"
    height: "44px"
  button-primary-high:
    backgroundColor: "{colors.onyina-jade-light-high}"
    textColor: "{colors.pure-white}"
  button-secondary:
    backgroundColor: "{colors.kiln-iron-light}"
    textColor: "{colors.pure-white}"
    typography: "{typography.label}"
    rounded: "{rounded.button}"
    padding: "8px 12px"
    height: "44px"
  button-destructive:
    backgroundColor: "{colors.ember-crimson-light}"
    textColor: "{colors.pure-white}"
    typography: "{typography.label}"
    rounded: "{rounded.button}"
    padding: "8px 12px"
    height: "44px"
  status-pill-ok:
    backgroundColor: "{colors.onyina-jade-light}"
    textColor: "{colors.pure-white}"
    typography: "{typography.label}"
    rounded: "{rounded.pill}"
    padding: "3px 8px"
  status-pill-soon:
    backgroundColor: "{colors.kiln-gold-light}"
    textColor: "{colors.pure-white}"
    typography: "{typography.label}"
    rounded: "{rounded.pill}"
    padding: "3px 8px"
  status-pill-due:
    backgroundColor: "{colors.fired-terracotta-light}"
    textColor: "{colors.pure-white}"
    typography: "{typography.label}"
    rounded: "{rounded.pill}"
    padding: "3px 8px"
  status-pill-overdue:
    backgroundColor: "{colors.ember-crimson-light}"
    textColor: "{colors.pure-white}"
    typography: "{typography.label}"
    rounded: "{rounded.pill}"
    padding: "3px 8px"
  web-button-primary:
    backgroundColor: "{colors.onyina-jade-light}"
    textColor: "{colors.sunlit-kaolin}"
    typography: "{typography.label}"
    rounded: "{rounded.pill}"
    padding: "10px 20px"
    height: "44px"
  web-clay-panel:
    backgroundColor: "{colors.buff-slip-slab}"
    textColor: "{colors.charred-earth-ink}"
    rounded: "{rounded.slab}"
    padding: "20px 22px"
  web-meta-seal:
    backgroundColor: "{colors.buff-kiln-well}"
    textColor: "{colors.charred-earth-ink}"
    typography: "{typography.label}"
    rounded: "{rounded.badge}"
    padding: "6px 12px"
---

# Design System: Glovebook

## Overview

**Creative North Star: "The Stitched Jade Logbook — Native Instrument & Dual-Firing Clay"**

Glovebook bridges Nil Nag's studio earthenware world (**Take C — Dual-Firing Clay**) with pure Apple Human Interface Guidelines utility. A physical glovebox maintenance book is a durable, grease-resistant record kept within arm's reach for years: bound in deep Onyina Jade cover cloth, stamped with a clear mechanical odometer dial, and ruled for fast penciled numbers at the fuel pump or charging stall.

Inside the native iOS 17+ and iPadOS 17+ app, Apple system grouped backgrounds (`systemGroupedBackground`, `secondarySystemGroupedBackground`, `tertiarySystemGroupedBackground`), native `SF Pro` Dynamic Type, and `SF Symbols` govern every container so the interface feels unmistakably at home on iPhone and iPad. Studio identity enters exclusively through `GarageTheme`—a strict four-way `(light, lightHigh, dark, darkHigh)` mineral pigment bridge across UIKit (`accessibilityContrast == .high`) and AppKit high-contrast appearances—plus the bound logbook app icon. On Glovebook's static Project Pages (`site/styles.css`) and SVG/PNG brand artwork (`scripts/generate_art.py`), the full Dual-Firing Clay surface palette (Warm Sun-Baked Buff Slip in daylight oxidation and Smoke-Fired Blackware in night reduction) frames screenshots, privacy tables, and press assets with zero JavaScript and zero external network calls.

We reject fake leather stitching inside app chrome, skeuomorphic dashboard gauges on operational forms, cartoon cars, wearable glove puns, GPS map pins, neon dark-mode telemetry glows, custom embedded app fonts that fight Dynamic Type, and continuous chart trend lines drawn dishonestly across unmeasured mileage gaps.

**Key Characteristics:**
- Native-first SwiftUI surface architecture (`systemGroupedBackground` and `secondarySystemGroupedBackground`) paired with a 4-way `(light, lightHigh, dark, darkHigh)` mineral token bridge (`GarageTheme`).
- Deep Onyina Jade signature product accent differentiating Glovebook from Shrinkroll's Indigo Slip and Nil Nag's Fired Terracotta umbrella mark while sharing the same warm mineral temperature.
- High-trust pump ergonomics: persistent top-trailing `44×44pt` `+` quick-log toolbar across operational tabs, active-vehicle context headers on every entry sheet, and `monospacedDigit()` tabular figures on all readings and costs.
- Honest Tufte quantitative charts that break `LineMark` series across missed fills, unlogged BEV charges, and odometer rollbacks, encode BEV accuracy by symbol shape (`circle` vs. `diamond`) rather than color alone, and pair VoiceOver `AXChartDescriptorRepresentable` audio graphs with a 1-tap `Show as Table` toggle.
- Zero-JS, zero-CSS-`url(` Project Pages (`site/styles.css`) expressing Warm Sun-Baked Buff Slip (`#F3EAE0`) and Smoke-Fired Blackware (`#171412`) with automatic `@media (prefers-contrast: more)` WCAG AAA flattening.

## Colors

Glovebook pairs Deep Onyina Jade as its primary signature and `"OK"` verification pigment with kiln-fired mineral status tones (`Kiln Gold`, `Fired Terracotta`, `Ember Crimson`, and `Kiln Iron`), resolved four ways across Light, Light Increase Contrast, Dark, and Dark Increase Contrast modes.

### Primary
- **Onyina Jade (`GarageTheme.jade` & `jadeButton`):** Primary app tint, active vehicle switcher chip, primary `Log Fill-Up` / `Log Charge` CTA, `"OK"` maintenance status accent, and Project Pages interactive accent (`#0D5E43` Light, `#064A33` Light High Contrast, `#53CFA0` Dark, `#70F0BE` Dark High Contrast; solid CTA and pill fill `#0D5E43` normal / `#064A33` High Contrast paired with `#FFFFFF` ink at `>= 7.65:1` normal and `>= 10.32:1` High Contrast).
- **Chart Energy Jade (`GarageTheme.chartEnergy`):** Primary Swift Charts series pigment for fuel/charging efficiency, cost-per-distance curves, and full-height (`16pt`) energy spend bars (`#06483E` Light, `#03332B` Light High Contrast, `#74ECC8` Dark, `#96FAE0` Dark High Contrast; `>= 9.39:1` graphical contrast across all card and grouped surfaces).

### Secondary
- **Fired Terracotta (`GarageTheme.rust` & `rustButton`):** `"Due"` maintenance status accent, missed-fill / missed-charge log pill fill, ambiguous slash-date highlight in staged CSV previews (paired with `exclamationmark.triangle.fill` and explicit `Day/month?` badge), and unredacted receipt photo caution notice (`#8C3B08` Light, `#6B2800` Light High Contrast, `#F09A4F` Dark, `#FFB878` Dark High Contrast; solid pill fill `#8C3B08` / `#6B2800` with `#FFFFFF`).
- **Chart Service Terracotta (`GarageTheme.chartService`):** Companion Swift Charts series pigment for slimmer (`10pt`) maintenance and repair spend bars, separated from `chartEnergy` by `2.45:1–2.86:1` grayscale luminance ratio (`|ΔL| >= 0.235` in OKLab) as well as hue (`ΔE_OKLab >= 0.260` deuteranopia, `>= 0.183` protanopia) while clearing `>= 3.28:1` standard and `>= 4.00:1` High Contrast graphical contrast across all card and sheet surfaces (`#D66518` Light, `#B24B06` Light High Contrast, `#CA6A28` Dark, `#DF7A32` Dark High Contrast).
- **Kiln Iron (`GarageTheme.iron` & `ironButton`):** Neutral secondary action fill for `Log Service`, `Update Odometer`, `Import CSV`, `Backup`, unit symbol pills, and DIY/Shop badges (`#2C3E4C` Light, `#192630` Light High Contrast, `#8BB8D9` Dark, `#B3D7F2` Dark High Contrast; solid fill `#2C3E4C` / `#192630` with `#FFFFFF`).

### Tertiary
- **Kiln Gold (`GarageTheme.brass` & `brassButton`):** `"Soon"` maintenance reminder threshold accent and partial-fill log pill (`#754300` Light, `#593100` Light High Contrast, `#F0BC54` Dark, `#FFD275` Dark High Contrast; solid pill fill `#754300` / `#593100` with `#FFFFFF`).
- **Ember Crimson (`GarageTheme.crimson` & `crimsonButton`):** `"Overdue"` maintenance status, inline form validation errors (`ProblemRow`), swipe-to-delete tint, and destructive `Replace My Log` confirmation buttons (`#9C1E19` Light, `#7A100C` Light High Contrast, `#FF857D` Dark, `#FFB8B3` Dark High Contrast — `>= 7.33:1` even on `#363638` elevated Dark High Contrast sheet cells; solid fill `#9C1E19` / `#7A100C` with `#FFFFFF`).

### Neutral
- **Native System Grouped Surfaces (`GarageTheme.screenBackground`, `cardBackground`, `raisedBackground`, `separator`):** Pure `UIColor.systemGroupedBackground`, `secondarySystemGroupedBackground`, `tertiarySystemGroupedBackground`, and `separator` on iOS/iPadOS (and semantic AppKit equivalents on macOS test builds) so cards, grouped forms, and sheets honor native dark-mode elevation and material adaptation automatically.
- **Mineral Caption Ink (`GarageTheme.muted`):** Supporting metadata, chart annotations, form footers, and secondary subtitles tuned for high legibility across native and clay surfaces (`#544840` Light, `#3A302A` Light High Contrast, `#B5AAA0` Dark, `#D8CFC7` Dark High Contrast).
- **Project Pages Dual-Firing Clay Surfaces (`site/styles.css`):** Sun-Baked Buff Ground (`#F3EAE0`), Raised Slip Slab (`#E8DDD0`), Debossed Kiln Well (`#DDD0C0`), Clay Border (`#CBBBA8`), and Charred-Earth Ink (`#1B1512`) in Light Mode; Smoke-Fired Blackware Ground (`#171412`), Blackware Slab (`#221D19`), Blackware Well (`#110E0D`), Clay Border (`#2E2722`), and Warm Kaolin Chalk (`#F4EFE8`) in Dark Mode; flattening to `#FFFFFF` / `#F6F1EB` (Light) and `#080706` / `#12100E` (Dark) under `@media (prefers-contrast: more)`.

### Named Rules

**The Native Surface / Studio Pigment Bridge Rule.** Inside the SwiftUI app, background planes, list rows, grouped form cells, and sheet chrome must always use Apple semantic system colors (`systemGroupedBackground`, `secondarySystemGroupedBackground`, `tertiarySystemGroupedBackground`), while brand character and status semantics enter strictly through `GarageTheme`'s 4-way mineral foregrounds and dark-mineral button/pill fills. Warm Buff Slip (`#F3EAE0`) and Smoke-Fired Blackware (`#171412`) canvas fills belong exclusively to Project Pages (`site/styles.css`) and brand art (`scripts/generate_art.py`).

**The Four-Way Contrast & Non-Color Redundancy Rule.** Every `GarageTheme` semantic token must resolve all four `(light, lightHigh, dark, darkHigh)` trait combinations (`>= 4.5:1` text in standard modes and `>= 7:1` WCAG AAA text across all High Contrast surfaces including `#363638` elevated sheet cells; `>= 3:1` WCAG 1.4.11 graphical contrast in standard modes and `>= 4:1` in High Contrast for chart marks with `>= 2.45:1` inter-series grayscale luminance ratio), and every status, date-ambiguity, spend-split, or accuracy distinction must pair color with an explicit word label and SF Symbol or mark geometry (`OK` + `checkmark`, `Soon` + `clock`, `Due` + `bell.fill`, `Overdue` + `exclamationmark.triangle.fill`; ambiguous CSV slash date + `exclamationmark.triangle.fill` + `Day/month?`; BEV `Exact` filled circle vs. `Approx` stroked diamond; `16pt` tall Energy bar vs. `10pt` slim Service bar with per-year text breakdown).

## Typography

**Native App Typeface:** Apple's system `SF Pro` via SwiftUI semantic text styles (`.title2`, `.title3`, `.headline`, `.subheadline`, `.body`, `.footnote`, `.caption`, `.caption2`), scaling fluidly across every Dynamic Type step through `AX5` with zero fixed point-size overrides.
**Project Pages Typeface:** System UI sans stack (`-apple-system, BlinkMacSystemFont, "SF Pro Display", "SF Pro Text", "Segoe UI", Helvetica, Arial, sans-serif`) for instant zero-network rendering, paired with system monospace (`ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace`) exclusively for file extensions, diagnostic codes (`GB-CSV-L4`), and manifest identifiers (`CA92.1`).

### Hierarchy
- **Web Display (`h1`)** (750 weight, `clamp(2.1rem, 4.5vw, 3.1rem)`, line-height `1.14`, tracking `-0.026em`, max-width `20ch`): Primary Project Pages commitment headline.
- **Web Section Headline (`h2`)** (700 weight, `clamp(1.45rem, 2.7vw, 1.85rem)`, line-height `1.14`, `56px` top margin): Major web section breaks.
- **Native Card & Summary Metric (`.title2.bold().monospacedDigit()`)** (700 weight, Dynamic Type `.title2`, tabular numerals): Four-up KPI figures at the top of `Trends & Binder` (weighted average efficiency, measured distance, cost per distance, total spend).
- **Native Section Header (`.headline`)** (600 weight, Dynamic Type `.headline`, `.isHeader` accessibility trait): Card headers (`Glovebox Quick-Specs`, `Maintenance Due`, `Resale Service Binder`) and active-vehicle sheet banners (`VehicleContextHeader`).
- **Editable Numeric Input (`.body.weight(.semibold).monospacedDigit()`)** (600 weight, Dynamic Type `.body`, trailing-aligned in standard sizes, tabular numerals): Odometer, fuel/energy quantity, unit price, total cost, and SoC fields (`NumberRow`).
- **Action & Pill Label (`.subheadline.weight(.semibold)` / `.caption.weight(.semibold)`)** (600 weight, wrapping enabled, never truncated): Primary/secondary `FilledButtonStyle` buttons and `SolidPill` status badges.
- **Diagnostic & Identifier Code (`.footnote.monospaced()`)** (400 weight, Dynamic Type `.footnote`, text-selectable): Copyable PII-free Level 3 error tokens (`GB-BKP-SHA256-MISMATCH`, `GB-CSV-L2`).

### Named Rules

**The Tabular Odometer & Currency Rule.** Every odometer reading, distance countdown, fuel or kWh quantity, unit price, currency total, chart axis label, staged CSV row count, and Project Pages comparison table applies `.monospacedDigit()` (SwiftUI) or `font-variant-numeric: tabular-nums` (CSS) so digits align cleanly down columns without jitter.

## Layout

Glovebook organizes vehicle care into four top-level tabs (`Garage`, `Log`, `Trends`, `Settings`) with adaptive iPhone and iPad container discipline:

- **Persistent 1-Tap Quick-Log (`QuickLogToolbarModifier`):** All three operational tabs (`Garage`, `Log`, `Trends & Binder`) carry a top-trailing `44×44pt` `+` primary toolbar button that opens `FuelEntrySheet` for the active vehicle in 1 tap (or `VehicleEditorSheet` when no vehicle exists) and exposes `Log Fill-Up`/`Log Charge`, `Log Service`, and `Update Odometer` on long-press context menu.
- **Adaptive iPadOS 17+ Regular-Width Grids:** On regular horizontal size classes (`horizontalSizeClass == .regular` below accessibility text sizes), `GarageTabView` pairs `Glovebox Quick-Specs` and `Maintenance Due` side-by-side (`14pt` spacing) and `TrendsBinderTabView` pairs `Resale Service Binder` and `CSV / Backup` portability cards in two equal columns, constrained within `.readableContentWidth(960)` so cards and charts never over-stretch across a 13-inch iPad canvas.
- **Accessibility Reflow (`AdaptiveRow`):** Whenever `dynamicTypeSize.isAccessibilitySize` (`AX1–AX5`) is active, horizontal control rows, vehicle switcher bars, two-column iPad card pairs, and 2-up quick-spec grids collapse automatically into full-width vertical stacks with multi-line wrapping labels.
- **Project Pages Container (`.wrap`):** Centered `900px` max-width canvas (`28px 24px 76px` desktop padding; `20px 18px 56px` at `@media (max-width: 640px)`) with responsive `auto-fit` screenshot and feature panels (`minmax(220px, 1fr)` and `minmax(260px, 1fr)`) and horizontally scrollable `.table-wrap` regions (`min-width: 560px` inner table).
- **Touch Target Floor:** Every interactive button, toolbar item, vehicle chip, VIN reveal toggle, table/chart switcher, and web navigation or footer link enforces at least `44×44pt` (`44×44px` on web).

## Elevation & Depth

Glovebook separates native app elevation from web earthenware relief so each platform honors its own physical medium:

- **Native App Tonal Layering (Zero Drop Shadows):** Inside SwiftUI, cards (`.garageCard()`) sit flat on `GarageTheme.screenBackground` (`systemGroupedBackground`) using `GarageTheme.cardBackground` (`secondarySystemGroupedBackground`), while chart callouts step up to `GarageTheme.raisedBackground` (`tertiarySystemGroupedBackground`). Modal entry editors use native system sheets with grouped form sections.
- **Project Pages Three-Plane Clay Relief (`site/styles.css`):** Web pages model a single earthenware slab lit from 135 degrees top-left across Ground (`--bg`), Raised Slab (`--card`), and Recessed Kiln Well (`--tint`).
- **Shadow Vocabulary (Web Only):**
  - **Raised Clay Panel (`.panel`, `.shot-card`, `.table-wrap`):** `inset 0 1px 0 var(--slab-catchlight), 0 2px 5px rgba(27, 21, 18, 0.08), 0 8px 18px -6px var(--slab-crease)` — crisp top inner catchlight paired with a grounded umber/charcoal contact shadow.
  - **Primary Jade Web Button (`.button`):** `inset 0 1px 0 rgba(255, 255, 255, 0.18), 0 2px 6px -1px var(--slab-crease)` — subtle top bevel catchlight and contact crease.
  - **Recessed Kiln Well (`.meta-strip span`, `.note-bar`, `.callout`, `.badge-ok`, `.badge-note`):** `inset 1px 1px 2px var(--well-top-crease), 0 1px 0 var(--well-bottom-lip)` — pressed top-left inner shadow with a 1px bottom lip highlight; stripped completely (`box-shadow: none` + `1.5px` borders) under `@media (prefers-contrast: more)`.

### Named Rules

**The Zero-Shadow Native Card Rule.** Native SwiftUI cards, pills, and buttons never apply custom drop shadows, inner bevel overlays, or clay grain textures; native hierarchy relies strictly on Apple grouped background tokens and crisp solid mineral fills, reserving 135-degree clay catchlights and debossed wells for static Project Pages and brand art.

## Shapes

- **Native Garage Cards (`16pt` continuous corner radius):** `.garageCard()` containers (`14pt` internal padding) grouping quick-specs, reminders, trend charts, and portability actions.
- **Vehicle Switcher & Toast Containers (`14pt` corner radius):** Active/inactive vehicle chips and transient bottom confirmation toasts (`16pt` horizontal, `12pt` vertical padding).
- **Filled Action Buttons (`12pt` corner radius):** `FilledButtonStyle` controls (`minHeight: 44pt`) across hero quick-log bars, empty states, and staged import actions.
- **Status & Metadata Pills (`8pt` native corner radius; `6px` web badge radius):** `SolidPill` badges (`8pt` horizontal, `3pt` vertical padding) and chart selection callouts.
- **Web Clay Panels & Controls (`10px` panel radius; `8px` button/note radius; `5px` inline `code` radius):** Full four-sided `1px solid var(--border)` hairlines (`1.5px` under `prefers-contrast: more`).
- **App Icon Emblem Geometry (`Assets.xcassets/AppIcon.appiconset`):** Bound Onyina Jade glovebox logbook cover with tighter spine corners (`44px` at `1024×1024`) on the left stitched spine band, broader fore-edge corners (`84px`) on the right, three horizontal bookbinding thread stitches, and a centered circular recessed odometer dial (`146px` radius) housing a semicircular gauge sweep, terracotta needle, and three-drum odometer window.

## Components

### Filled Mineral Button (`FilledButtonStyle`)
 High-confidence full-width action control for logging and data portability.
- **Shape & sizing:** `12pt` corner radius, `12pt` horizontal / `8pt` vertical padding, `maxWidth: .infinity`, `minHeight: 44pt`.
- **Color roles:** `#FFFFFF` `.subheadline.weight(.semibold)` label over `GarageTheme.jadeButton` (`#0D5E43` / `#064A33`) for primary actions (`Log Fill-Up`, `Log Charge`, `Import Valid Rows`, `Preview Binder`, `Merge with My Log`), `GarageTheme.ironButton` (`#2C3E4C` / `#192630`) for secondary actions (`Log Service`, `Update Odometer`, `Import CSV`, `Backup`), or `GarageTheme.crimsonButton` (`#9C1E19` / `#7A100C`) for destructive `Replace My Log`.
- **States:** Reduces opacity to `0.8` when pressed (`configuration.isPressed`); switches background to `GarageTheme.disabledFill` (`systemGray`) when disabled.

### Solid Status & Metadata Pill (`SolidPill`)
Compact high-contrast badge for reminder urgency, unit symbols, efficiency figures, and DIY/Shop attribution.
- **Shape & anatomy:** `8pt` corner radius, `8pt` horizontal / `3pt` vertical padding, optional leading decorative SF Symbol (`accessibilityHidden(true)`), `.caption.weight(.semibold)` `#FFFFFF` text, combined into one accessibility element.
- **Color roles:** `jadeButton` (`OK` / measured efficiency), `brassButton` (`Soon` / `Partial`), `rustButton` (`Due` / `Missed fill` / `Missed charge`), `crimsonButton` (`Overdue`), and `ironButton` (unit symbol / `Shop` / `DIY` / sync `Off`).

### Active-Vehicle Sheet Header (`VehicleContextHeader`)
Top form banner inside `FuelEntrySheet`, `ServiceEntrySheet`, `OdometerSheet`, `RuleEditorSheet`, and `CSVImportSheet` preventing wrong-vehicle entries.
- **Anatomy:** Leading powertrain SF Symbol (`bolt.car.fill` or `car.fill`) tinted in `GarageTheme.jade`, `.headline` vehicle name above `.caption` unit preset display name in `GarageTheme.muted`, and trailing `ironButton` `SolidPill` displaying the efficiency unit symbol (`MPG`, `L/100km`, `mi/kWh`), exposed with `.isHeader` accessibility trait.

### Editor Sheet Toolbar & Unsaved-Changes Guard (`EditorToolbar`)
Shared modal form chrome protecting pump and service edits against accidental swipe dismissal.
- **Anatomy & states:** Inline navigation title, `.grouped` form style, interactive keyboard dismissal, `Cancel` and `Save` (`Cmd+S`) toolbar buttons disabled while `isBusy`, `.interactiveDismissDisabled(hasUnsavedChanges || isBusy)`, and a confirmation dialog (`Discard unsaved changes?` -> `Discard Changes` / `Keep Editing`) whenever modified fields exist.

### Tufte Broken-Chain Trend Charts (`TrendCharts` & `TrendTables`)
Minimalist Swift Charts visualizations for efficiency, cost per distance, and spend breakdown.
- **Anatomy:** `.garageCard()` container with `.headline` header, explicit muted caption naming the dashed `RuleMark` weighted average (plotted at 4-decimal exact precision on cost charts to match 4-decimal points without half-cent drift), `2pt` `GarageTheme.chartEnergy` `LineMark` partitioned by `series: .value("Chain", point.chainSegmentID)` so lines break across missed stops, invalid entries, and odometer rollbacks, `60pt²` `PointMark` symbols (`circle` for exact / fuel spans, stroked `diamond` for BEV approximate spans), stepped `16pt` vs. `10pt` stacked spend bars paired with inline per-year text breakdowns, interactive `chartXSelection` callout pill, `AXChartDescriptorRepresentable` audio graph descriptor, and 1-tap `Show as Table` toggle in `TrendsBinderTabView`.

### Project Pages Clay Panel & Pressed Seal (`.panel`, `.shot-card`, `.meta-strip span`, `.badge-ok`)
Zero-JS static web containers across `site/index.html`, `press.html`, `support.html`, and `privacy.html`.
- **Anatomy:** `10px`-radius `--card` slabs with `1px solid var(--border)` edges and 135-degree top catchlight, paired with non-interactive `6px`-radius `--tint` debossed metadata seals (`$0.99 once`, `Data Not Collected`, `GNU AGPL-3.0`) marked by a `6px` Onyina Jade dot (`--pine`).

## Do's and Don'ts

### Do:
- **Do** resolve every custom app color through `GarageTheme`'s 4-way `(light, lightHigh, dark, darkHigh)` bridge on top of native Apple grouped background tokens.
- **Do** display `VehicleContextHeader` at the top of vehicle-scoped entry, odometer, reminder, and CSV import sheets so multi-vehicle owners always see which car they are modifying.
- **Do** partition efficiency and cost-per-distance `LineMark` series by `chainSegmentID` so unlogged fills, missed BEV charges, and odometer rollbacks render as visible gaps rather than interpolated slopes.
- **Do** stage CSV imports into a non-mutating preview showing target vehicle, unit non-conversion notice, sample parsed dates, duplicate count, and 1-based error line numbers before writing to `SwiftData`.
- **Do** keep `site/styles.css` completely free of CSS `url(`, `@import`, `@font-face`, and external asset fetches, and keep `docs/art/repo-banner-{light,dark}.svg` free of `<style>`, `<script>`, and `<image>` tags.

### Don't:
- **Don't** depict a wearable hand glove, cartoon car, speedometer flame, or GPS map pin in any Glovebook icon, banner, or empty state; the mark is strictly a stitched-spine glovebox logbook and recessed odometer dial.
- **Don't** hardcode fixed font sizes or custom font families inside the SwiftUI app; always use semantic Dynamic Type styles with `.monospacedDigit()` on numeric readings and costs.
- **Don't** show `$0.99` pricing, currency symbols, or platform/competitor trademarks inside App Store screenshot demo runs (`DemoFixtures`) or `docs/APP-STORE.md` metadata fields.
- **Don't** encode status urgency or BEV exact-vs-approximate accuracy by color alone; always pair fill/tint tokens with explicit text labels and distinct SF Symbols or chart symbol shapes.
- **Don't** request Camera, Location, Contacts, Tracking, or Microphone permissions in `R1` (`iOS-Info.plist` carries zero `NSCameraUsageDescription` or `NSLocation*` keys; receipt import uses out-of-process `PhotosPicker`).
