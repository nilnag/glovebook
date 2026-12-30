# Glovebook — Phase 2 App-Level UX Requirements

- **App:** `Glovebook` (`nilnag/glovebook`)
- **v1 Ship Platforms:** iOS 17+ and iPadOS 17+ (`SWIFT_VERSION = 6.0`, strict complete concurrency; Mac App Store distribution explicitly deferred to **v1.1** while retaining `GlovebookCore` pure `Foundation` + `CryptoKit` local test portability)
- **Business & Privacy Contract:** Paid upfront `$0.99` · Zero subscriptions or StoreKit purchase code · Zero background GPS (`CoreLocation` and `URLSession` banned) · `GNU AGPL-3.0` app source (`LICENSE`) · App Store `Data Not Collected` (`PrivacyInfo.xcprivacy`)
- **Companion Product Record:** [`PRODUCT.md`](../../PRODUCT.md)
- **Studio Governance:** Nil Nag Cross-Studio Design Charter (endorsed studio brand model and operating principles `P-01`–`P-12`)

## Problem & Goal

Everyday drivers and EV owners want a calm, trustworthy place to log fuel or charging stops in under 10 seconds at the pump, check oil viscosity / filter codes / tire PSI / wiper sizes at the auto-parts counter, track time-or-distance maintenance intervals, and print or share a clean service history binder when selling their car.

Incumbent vehicle log apps frequently impose `$29.99–$39.99/year` subscriptions, inject ad banners and analytics trackers, demand always-on background GPS permissions, hide exports behind account walls, or compute misleading arithmetic-mean MPG figures that spike on partial fills and go negative after an odometer cluster replacement.

**Goal:** Lock the complete Phase 2 UX requirements for **Glovebook** v1 on **iOS 17+ and iPadOS 17+**—incorporating the user-approved **iOS/iPadOS-first v1 platform scope** (with Mac App Store deferred to v1.1), **1-Tap Global Quick-Log** across the three operational tabs (`Garage`, `Log`, and `Trends & Binder`) plus a hero primary CTA on `Garage`, exact `Decimal` and weighted-span fuel/BEV math, stakes-calibrated fail-closed privacy/restore approvals, Tufte-compliant quantitative charts with explicit chain-break gaps, and the standardized 6-item Nil Nag **Settings & Trust** anatomy—ready for Phase 3 `DESIGN.md` and SwiftUI alignment.

## Scope

### Approved Phase 2 Scope Deltas

1. **v1 Platform Scope — iOS 17+ & iPadOS 17+ First (Mac App Store Deferred to v1.1):**
   - **Ship v1 on iOS 17+ and iPadOS 17+.** Focus all Phase 3 visual polish, accessibility verification, real-device ergonomics, and App Store submission gates on iPhone and iPad.
   - **Defer Mac App Store distribution to v1.1:** Explicitly defer Mac App Sandbox container migration (`ENABLE_APP_SANDBOX`), Mac App Store signing/notarization, signed Mac archive scripts, and Mac App Store screenshots (documented under the Mac Distribution Checklist in `docs/APP-STORE.md`) to **v1.1**.
   - **Preserve fast local test architecture & align public repo/site copy in Phase 3:** Keep `Sources/GlovebookCore/` strictly pure `Foundation` + `CryptoKit` (`Tests/test_hygiene.py`) for sub-second `swift test` execution. Note honestly that the repository currently contains macOS 14+ local QA scaffolding (`macOS-Info.plist`, Mac icon slots in `Assets.xcassets/AppIcon.appiconset/Contents.json`, and `#if os(macOS)` helpers in `Sources/GlovebookApp/Views/PlatformSupport.swift`) AND that public docs/pages (`README.md`, `site/index.html`, `site/press.html`, `AGENTS.md`) currently still advertise Mac alongside iPhone and iPad; keeping local Mac QA builds compiling is permitted, while Phase 3 must align public copy and metadata to v1 iOS/iPadOS-first scope (and update umbrella `poc-02` / `nilnag.github.io` status when v1 ships).
2. **1-Tap Global Quick-Log (`<= 10 seconds` at the pump — Phase 3 UI Deliverable):**
   - Expose a persistent **`+` Quick-Log** toolbar action reachable in **1 tap from all three operational tabs** (`Garage`, `Log`, `Trends & Binder`), **plus** a large thumb-friendly **`Log Fill-Up`** (Gas/Diesel) or **`Log Charge`** (BEV) primary CTA directly on **`Garage`** (closing the current baseline gap where `+` on `Sources/GlovebookApp/Views/GarageTabView.swift` opens `Add Vehicle` and `Garage` quick actions only offer `Update Odometer`, `Import CSV`, and `Backup`, requiring navigation to `LogTabView.swift` to log fuel or charging).
   - Tapping quick-log opens `FuelEntrySheet` (`Sources/GlovebookApp/Views/EntrySheets.swift`) displaying the **active vehicle name** prominently, with immediate numeric keyboard focus on **Odometer** and the vehicle's last recorded reading displayed inline right beneath/beside the field.

### Full v1 Feature Scope

- **Multi-vehicle Garage** supporting **Gas / Diesel** (`US MPG`, `Metric L/100km`, `Metric km/L`, `UK Imp MPG`) and **Pure Electric (BEV)** (`mi/kWh`, `km/kWh`, `kWh/100km`).
- **Glovebox Quick-Specs Card** (oil viscosity, oil filter code, front/rear tire PSI, wiper sizes, coolant/bulb notes, license plate, custom notes, and hidden-by-default VIN with explicit `Show VIN` / `Hide VIN` toggle).
- **Passive Time + Distance Maintenance Reminders** (`Sources/GlovebookCore/MaintenanceReminders.swift` + optional local `UserNotifications` date reminders; zero background GPS).
- **Fuel/Charge & Service Logging** with bidirectional `Decimal` unit-price ↔ total-cost auto-calculation, full/partial/missed flags (or optional BEV `startSoC%` / `endSoC%`), shop vs. DIY service records, and local `~1,600 px` (`~250–300 KB`) receipt photos with `{GPS}` and camera EXIF stripped (`Sources/GlovebookServices/ReceiptImageProcessor.swift`).
- **Tufte-Governed Trends & 1-Tap Resale Service Binder PDF** (`Sources/GlovebookApp/Views/TrendCharts.swift`, `Sources/GlovebookServices/ResaleBinderPDFRenderer.swift`) with `Include VIN`, `Include License Plate`, and `Include Receipt Photos` switches **all OFF by default**.
- **Open Portability & Optional Private Sync:** RFC-4180 CSV import/export (`Fuelly`, `Road Trip`, and generic column presets in `Sources/GlovebookCore/CSVEngine.swift`), SHA-256 verified `.glovebookbackup` document package export/restore (`Sources/GlovebookCore/BackupPackage.swift`), and opt-in user-private Apple CloudKit record sync (**default OFF**).
- **Standardized 6-Item Nil Nag Settings & Trust Screen** (`Sources/GlovebookApp/Views/SettingsTrustView.swift`).

### Explicit Non-Goals for v1

- **Mac App Store distribution** (deferred to **v1.1**).
- **Plug-in Hybrid (PHEV) dual-fuel vehicles** (explicitly deferred to **v1.1** so dual-energy vehicles receive separate fuel and electricity ledgers rather than distorted single-fuel ratios).
- **Background GPS drive tracking, `CoreLocation`, `MapKit`, OBD-II dongles, or network requests (`URLSession` / `URLRequest`)** (permanently banned and enforced by `Tests/test_hygiene.py`).
- **Receipt photo CloudKit sync or automated OCR receipt redaction** (receipt JPEGs stay on-device and inside `.glovebookbackup` packages; the Binder PDF preview warns plainly that receipt images are not auto-redacted).

## User Model & Operating Contexts

### Modality Choice

**Native iOS / iPadOS Touch GUI (`Operate` mode).** Pump and charger logging requires large, high-contrast numeric fields operable with one thumb outdoors in `<= 10 seconds`, while parts-counter lookups, multi-year efficiency charts, CSV column previews, and Resale Service Binder PDF checks benefit from calm scannable cards on iPhone and multi-column layouts on iPadOS.

### Personas & Core Jobs

| Persona | Trigger Situation & Environment | Primary Job | Success Criteria |
| :--- | :--- | :--- | :--- |
| **1. Everyday Car or EV Owner (1–2 Vehicles)** *(Primary)* | • Standing one-handed at a dim night gas pump or bright sunlit EV charger (`<= 10s` budget).<br>• Standing in an auto-parts aisle looking for wiper blade lengths, oil weight, or filter code.<br>• Preparing to sell a used car privately without handing over home address or VIN prematurely. | Log fill-ups/charges effortlessly, look up vehicle specs instantly, catch upcoming maintenance calmly without GPS spying, and hand buyers a clean service PDF. | • Reaches Odometer input in **1 tap** from any of the three operational tabs (`Garage`, `Log`, or `Trends & Binder`), sees the active vehicle name prominently, and saves in `<= 10 seconds`.<br>• Reads Glovebox Quick-Specs immediately offline.<br>• Exports a Resale Service Binder PDF with `Include VIN`, `Include License Plate`, and `Include Receipt Photos` safely **OFF by default**. |
| **2. Mileage & Budget Switcher** *(Secondary)* | Leaving a subscription or ad-heavy fuel tracker (`Fuelly`, `Road Trip`, or a personal spreadsheet) with 3–10 years of historical fill-ups. | Import existing CSV history cleanly without losing notes or corrupting partial/missed spans, verify honest weighted efficiency and cost per mile/km, and keep full local `.glovebookbackup` archives. | • Previews parsed `Fuelly` / `Road Trip` / generic CSV rows (including sample parsed dates and line-accurate error reporting) before confirming import, with duplicate skipping.<br>• Sees exact weighted averages, honest chain breaks, and 1-tap `Show as Table` verification.<br>• Exports and restores `.glovebookbackup` packages cleanly offline. |

## Information Architecture & Core Flows

### 4-Tab Architecture + Persistent 1-Tap Global Quick-Log (`Sources/GlovebookApp/GlovebookApp.swift`)

Glovebook uses four top-level tabs on compact iPhone widths and an adaptive sidebar / multi-column hierarchy on regular-width iPadOS 17+:

1. **`Garage` (`car.fill` — `Sources/GlovebookApp/Views/GarageTabView.swift`):**
   - **Vehicle Switcher:** Horizontal pill bar (automatically stacking vertically at Accessibility Dynamic Type sizes `typeSize.isAccessibilitySize`) showing vehicle name, gas/EV icon, and active unit symbol.
   - **Primary Quick-Log Hero Bar (Phase 2 Delta):** Thumb-friendly primary **`Log Fill-Up`** (Gas/Diesel) or **`Log Charge`** (BEV) filled CTA paired with secondary **`Log Service`** and **`Update Odometer`** actions so the user's #1 job sits on the opening screen with zero tab switching.
   - **Glovebox Quick-Specs Card:** 2-column grid (1-column at AX sizes) for oil viscosity, oil filter, front/rear tire PSI, wipers, coolant, bulbs, license plate, notes, and masked `•••• hidden` VIN (`Show VIN` / `Hide VIN` resets automatically whenever `activeVehicleID` changes).
   - **Maintenance Due Card:** Multi-modal status rows (`OK`, `Soon`, `Due`, `Overdue`) with progress indicator and remaining days/distance summary.
   - **Quick Portability Row:** `Import CSV` and `Backup` shortcuts.
2. **`Log` (`fuelpump.fill` — `Sources/GlovebookApp/Views/LogTabView.swift`):**
   - Quick-action header (`Log Fill-Up` / `Log Charge` and `Log Service`) plus reverse-chronological month-grouped history of all fuel, charge, and service entries.
   - Each row displays tabular figures (`odometer`, `quantity`, `Decimal` cost, computed span efficiency or plain chain-state note such as `Baseline`, `Partial fill`, `Missed previous`, `Odometer reset`, or BEV `Exact` / `Approximate`, plus a receipt attachment icon) and opens its edit sheet on tap.
3. **`Trends & Binder` (`chart.line.uptrend.xyaxis` — `Sources/GlovebookApp/Views/TrendsBinderTabView.swift`):**
   - **Summary Card:** Vehicle header, 1-tap **`Show as Table` / `Show Charts`** toggle, and 4 metric tiles (`Weighted average` with exact/approximate qualifier, `Measured distance`, `Fuel/Charging cost per mi/km`, `Total spend`).
   - **Tufte Quantitative Charts / Accessible Tables (`TrendCharts.swift`):** Efficiency over time, energy cost per distance over time, spend by category, and spend by year.
   - **Resale Service Binder Card:** Plain privacy summary + **`Preview Binder`** button opening `BinderPreviewSheet.swift`.
   - **CSV & `.glovebookbackup` Transfer Card:** `Import CSV`, `Export CSV`, `Save Backup`, and `Restore Backup`.
4. **`Settings & Trust` (`shield.checkered` — `Sources/GlovebookApp/Views/SettingsTrustView.swift`):**
   - Per-vehicle unit preset & ISO currency pickers (with non-conversion safeguard), `"Soon"` reminder thresholds (`Days`, `Miles`, `Kilometers`) + local `Date reminders` switch, **Private iCloud Sync** toggle (default **OFF**), and the standardized 6-item Nil Nag trust sections.

### Persistent 1-Tap Global Quick-Log & `<= 10-Second` Pump Flow

```mermaid
flowchart LR
    A["Operational Tabs: Garage, Log, or Trends & Binder (+ Toolbar Button or Garage Primary CTA)"] -- "1 Tap" --> B["FuelEntrySheet Opens Showing Active Vehicle Name + Numeric Focus on Odometer"]
    B --> C["Inline Hint Shows Previous Odometer Reading & Unit"]
    C --> D["Enter Odometer -> Quantity -> Unit Price or Total Cost (Decimal Auto-Computes Counterpart)"]
    D --> E{"FuelCalculator.validateEntry"}
    E -- ".valid" --> F["Save to SwiftData + Recompute Canonical Chain + Dismiss with Toast & Haptic"]
    E -- ".softWarning (Rollback or >2,000 mi / 3,200 km Jump)" --> G["Non-Clearing Inline Confirmation: Fix Reading vs. Save & Break Chain / Save Anyway"]
    E -- ".hardError (Qty <= 0, Odo < 0, Cost < 0)" --> H["Inline Field Error Banner (All Typed Values Preserved)"]
```

- **Global toolbar `+` contract (*Phase 3 deliverable*):** On the three operational tabs (`Garage`, `Log`, and `Trends & Binder`), a top-trailing `44×44pt` `+` button triggers `FuelEntrySheet` for the active vehicle in **1 tap** (replacing the current baseline `+` on `GarageTabView.swift`, which adds a vehicle, and adding the toolbar action to `Log` and `Trends & Binder`, with a secondary long-press or adjacent `Log Service` affordance that never adds an extra tap to the primary fuel/charge path). When no vehicle exists yet, tapping `+` opens `VehicleEditorSheet` (`Add First Vehicle`).
- **Pump ergonomics & multi-vehicle clarity rules:**
  - **Prominent active vehicle name (*Phase 3 deliverable*):** Both `FuelEntrySheet` (`Log Fill-Up` / `Log Charge`) and `ServiceEntrySheet` (`Log Service`)—as well as `OdometerSheet`—must display the **active vehicle name** prominently at the top of the sheet (e.g., navigation subtitle or top vehicle context header pill; baseline `EntrySheets.swift` currently omits `vehicle.name`) so two-car owners never log to the wrong vehicle.
  - `Odometer` field auto-focuses on presentation with `.keyboardType(.decimalPad)` and shows `Last reading: <value> <unit>` right below the field so the driver spots transposed digits before saving.
  - **Quantity** (or **Energy added**) is **always entered directly**; entering **Unit Price** auto-calculates **Total Cost** (`Decimal`, rounded half-up to scale 2), or entering **Total Cost** auto-calculates **Unit Price** (scale 3)—never back-calculating Quantity from rounded prices (`$0.00` total cost is explicitly valid for free EV charging).
  - `Full Fill` defaults to **ON** (`isFull = true`) and `Missed Previous Fill` defaults to **OFF** (`missedPrevious = false`) so most standard full-tank stops require zero toggle taps. BEV mode omits the `"Partial Fill"` / `"Full tank"` switch, offers optional `Start SoC %` and `End SoC %` (`0–100%`), discloses plainly that **`Exact (matched SoC ±2%)`** assumes no unlogged intervening charging sessions, and provides an optional **`"Missed previous charge"`** chain-break toggle (**Phase 3 enhancement**; baseline `FuelEntrySheet` currently hides `missedPrevious` for BEV) so EV drivers can break the chain cleanly after an unlogged charge.

### iPadOS 17+ Adaptive Layout Contract

- **Regular horizontal size class (`iPadOS 17+`):**
  - Adapt top-level navigation cleanly for iPadOS 17+ (`TabView` / sidebar adaptation) while keeping the 1-tap `+` quick-log action permanently visible in the top toolbar across `Garage`, `Log`, and `Trends & Binder`.
  - Use balanced 2-column / readable-width card layouts on `Garage` (Specs + Maintenance side by side when width permits) and `Trends & Binder` (Summary + Charts in readable containers rather than over-stretched single-column line charts across a 13-inch canvas), collapsing smoothly to single-column stacks in Slide Over and Accessibility Dynamic Type (`AX1`–`AX5`).
  - Keep modal entry and preview sheets (`sheetSizing()` in `Sources/GlovebookApp/Views/PlatformSupport.swift`) comfortably proportioned with full hardware keyboard traversal (`Tab` between numeric fields, `Return` / `Cmd+S` to save, `Esc` to cancel).

## Design & Decisions

### Exact Math, Ordering & Storage Invariants

| Domain | Locked Rule | Code Anchor |
| :--- | :--- | :--- |
| **Exact Unit Constants** | `1 mile = 1.609344 km`, `1 US gallon = 3.785411784 L`, `1 Imperial gallon = 4.54609 L` — single source of truth, zero duplicated magic floats. | `Sources/GlovebookCore/UnitConversions.swift` |
| **`Decimal` Half-Up Currency** | Store and compute all money values in `Decimal` (never `Double`/`Float`). Round displayed currency and `costPerDistance` half-up to scale `2` (`NSDecimalRound` with `.plain`, scale `2`, or `.rounded(rule: .toNearestOrAwayFromZero)`). Exclude baseline-only fuel stops from `costPerDistance` numerator so unmeasured pre-baseline fuel never inflates cost per mile/km. | `Sources/GlovebookCore/UnitConversions.swift`, `Sources/GlovebookCore/FuelCalculator.swift` |
| **Weighted Period & Lifetime Averages** | Always compute `totalValidDistance / totalValidQuantity` (for `MPG`, `Imp MPG`, `km/L`, `mi/kWh`, `km/kWh`) or `100.0 × totalValidQuantity / totalValidDistance` (for `L/100km`, `kWh/100km`) across closed valid spans — **never** an arithmetic average of per-fill ratios. | `Sources/GlovebookCore/FuelCalculator.swift`, `Sources/GlovebookCore/BEVCalculator.swift` |
| **Canonical Sorting & Deterministic Recompute** | Sort entries by **`(date ascending, odometer ascending, createdAt ascending)`** (with UUID string tie-breaker and non-finite defense) and recompute the entire chain deterministically after every insert, edit, delete, CSV import, or backdated entry. | `Sources/GlovebookCore/FuelCalculator.swift` (`CanonicalSortKey`) |
| **Gas/Diesel Span Edge Cases** | • **First fill:** `isFull == true` sets initial baseline (`efficiency = nil`, `.initialBaseline`); `isFull == false` waits for first full fill.<br>• **Partial fill (`!isFull && !missedPrevious`):** Adds `quantity` to `partialAccumulator` when baseline exists; emits `efficiency = nil` (`.partialPending`) until next full fill closes the span.<br>• **Missed previous (`missedPrevious && isFull`):** Breaks prior chain (`partialAccumulator = 0`, `efficiency = nil`, `.missedBreak`) and sets new baseline at `currentOdo`.<br>• **Combined Missed + Partial (`missedPrevious && !isFull`):** Breaks prior chain, resets `partialAccumulator = 0`, emits `efficiency = nil`, and **clears `lastFullOdo = nil`** until a later full fill.<br>• **Zero distance (`delta == 0`):** Emits `efficiency = nil` (`.zeroDistance`), never `NaN`/`Inf`.<br>• **Odometer rollback (`currentOdo < previousOdo`):** Breaks chain cleanly (`partialAccumulator = 0`, `efficiency = nil`, `.odometerRollback`), establishing a new baseline only when `rollbackApproved && isFull`; unapproved rollbacks leave baseline `nil` so typos never invent phantom distance. | `Sources/GlovebookCore/FuelCalculator.swift` |
| **BEV Exact vs. Approximate & PHEV Deferral** | BEV sessions require no `"full"` flag and allow `$0` free charging. Spans between **matched ending SoC within `±2.0%`** close non-overlapping exact spans (`.exactMatchedSoC`)—**explicitly assuming no unlogged intervening charging sessions**—while open sessions without a matched SoC anchor report `.approximateRolling`. Phase 3 adds an optional **`"Missed previous charge"`** (`missedPrevious`) chain-break toggle for BEV sessions so EV drivers clear prior SoC anchors and break rolling spans cleanly after an unlogged charge. PHEV dual-ledger vehicles are deferred to **v1.1**. | `Sources/GlovebookCore/BEVCalculator.swift`, `Sources/GlovebookApp/Views/EntrySheets.swift` |
| **Maintenance Reminders & Month-End Clamping** | Evaluate time interval and distance interval (`whichever comes first`). Clamp month additions via `Calendar.current.date(byAdding: .month, value: intervalMonths, to: lastServiceDate)` (`Jan 31 + 1 month → Feb 28 / Feb 29`). User-configurable `"Soon"` defaults: `<= 30 days` OR `<= 500 mi` (`<= 800 km`). Zero background GPS. | `Sources/GlovebookCore/MaintenanceReminders.swift` |
| **SwiftData + Optional Private CloudKit** | Always construct `ModelConfiguration` with explicit `cloudKitDatabase: iCloudEnabled ? .private("iCloud.\(bundleID)") : .none` (never `.automatic`, enforced by `Tests/test_hygiene.py`). Keep all stored attributes optional/defaulted, zero `@Attribute(.unique)`, deterministic `recordID` + `updatedAt` deduplication, and `--no-icloud` default in `generate_project.py`. | `Sources/GlovebookApp/Persistence/GlovebookModels.swift`, `generate_project.py` |
| **Receipt Hygiene & `.glovebookbackup`** | Downsample receipt photos to `~1,600 px` JPEG (`~250–300 KB`), strip `{GPS}` and camera EXIF via `CGImageDestination`, delete orphan files on entry deletion, and package full backups as `.glovebookbackup` (`com.apple.package` directory with `manifest.json` SHA-256 checksums, JSON tables used for restore, a human-readable multi-vehicle `records.csv` reference copy, and `receipts/`). | `Sources/GlovebookServices/ReceiptImageProcessor.swift`, `Sources/GlovebookCore/BackupPackage.swift` |

## Approval & Confirmation Design

Glovebook applies `approval-confirmation` principles so routine pump logging stays effortless while irreversible, chain-breaking, or PII-exposing operations require informed, fail-closed consent.

### Stakes Calibration Matrix

| Stakes Tier | Trigger Workflow | Pre-Action Preview (`< 30s`) | Modification Options | Cancel / Dismiss Default |
| :--- | :--- | :--- | :--- | :--- |
| **1. Routine** | Normal fuel, charge, odometer, or service save (`EntryValidationResult.valid`) | Live inline calculation of unit price / total cost and previous odometer hint. | Edit any field immediately or tap any saved row in `Log` later to revise. | Cancel / swipe-to-dismiss discards unsaved sheet edits cleanly (confirming discard only if user typed unsaved changes — *baseline prototype gap: no discard-unsaved-edits confirmation exists yet; added in Phase 3 Step 2*). |
| **2. Notable** | **Odometer Anomaly** (`currentOdo < previousOdo` rollback or `delta > 2,000 mi / 3,200 km` jump) & **Unit Change with Existing Readings** | • *Odometer:* Shows previous reading vs. entered reading and exact difference (`-420 mi` or `+3,450 mi`).<br>• *Unit change (`SettingsTrustView.swift`):* Shows concrete numeric example (*"Saved numbers stay the same and are not converted. For example, 100 mi would read as 100 km, and gal as L."*). | • *Odometer:* **`Fix Reading`** (returns focus to Odometer without clearing input), toggle **`Missed Previous Fill`** for unlogged road-trip stops, or **`Save & Break Chain`** (`rollbackApproved = true`) / **`Save Anyway`**.<br>• *Units:* **`Keep Current Units`** vs. **`Change to <Preset>`**. | **Fail closed:** Sheet stays open with all typed fields intact (for odometer) or keeps existing unit preset unchanged. |
| **3. Significant** | **Resale Service Binder PDF Export** (`BinderPreviewSheet.swift`), **Private iCloud Sync Enablement**, & **Incomplete Secondary-Device Backup** | • *Binder PDF:* Renders live PDF preview (`ResaleBinderPDFRenderer`) with **`Include VIN`**, **`Include License Plate`**, and **`Include Receipt Photos`** switches **ALL OFF by default**, plus explicit notice: *"Receipt photos are not redacted. Check them for printed personal details before you include them."*<br>• *Private Sync:* Explains before enabling that text records sync to the user's private Apple iCloud storage (inaccessible to Nil Nag) and receipt photos stay on-device (*baseline prototype gap: `SettingsTrustView.swift` currently calls `setICloudSync` directly from the toggle without a pre-enable confirmation step or receipt-photo-stays-local footer note; confirmation dialog added in Phase 3 Step 5*).<br>• *Backup missing synced photos:* Names exact count of receipt photos stored on another device (`FileTransferHost`). | • *Binder PDF:* Opt in individually to VIN, license plate, or receipt photos and re-preview live before sharing/printing.<br>• *Backup:* **`Save Without Them`** or **`Cancel`** to export from the device holding the photos. | **Fail closed:** Binder resets PII toggles to **OFF** on every fresh open; cancelling sync keeps `cloudKitDatabase: .none`; cancelling export writes nothing. |
| **4. Critical** | **`.glovebookbackup` Restore** (`RestorePreviewSheet`) & **Deleting Entry with Receipt / Deleting Vehicle** | • *Restore:* Runs SHA-256 verification on every file listed in `manifest.json` *before* showing preview counts (vehicles, fuel/charge entries, service entries, reminders, receipt photos, export date).<br>• *Delete:* Explicitly warns *"This also deletes its receipt photo. You cannot undo this."* when `hasReceipt == true`, names deleted records/receipts when deleting a vehicle, **and explicitly warns on BOTH `Replace My Log` (`.replaceAll` restore, already in `SettingsTrustView.swift`) AND `Delete Vehicle` (`VehicleEditorSheet` in `GarageEditors.swift`, Phase 3 alignment) whenever Private iCloud Sync is ON** that replacing or deleting removes those records across **all synced devices** and cannot be undone. | • *Restore:* Explicit non-binary choice between **`Merge with My Log`** (safe UUID `recordID` + `updatedAt` merge preserving local records) and **`Replace My Log`** (secondary destructive confirmation before wiping current store and synced devices). | **Fail closed:** Dismissing `RestorePreviewSheet` or failing any checksum check performs zero `SwiftData` or receipt file writes. |

## Failure & Recovery Choreography

Following `failure-choreography` principles, Glovebook preserves user input across every validation or I/O failure, separates preserved vs. rejected records clearly, and never leaves `SwiftData` in a half-mutated state.

### Preserved, Lost & Uncertain State Matrix

| Failure / Edge Scenario | Preserved State | Lost / Rejected State | Uncertain State & Verification | User Recovery Options |
| :--- | :--- | :--- | :--- | :--- |
| **1. Inline form validation failure** (e.g., `quantity <= 0`, `odometer < 0`, `cost < 0`, `SoC` outside `0...100`) | Every typed field, selected date, notes text, and attached receipt photo remain in the open sheet. | Zero user keystrokes lost. | None. | Fix the highlighted field inline and tap **`Save`**. |
| **2. Corrupted `.glovebookbackup` manifest or SHA-256 mismatch** | Existing local `SwiftData` database and local `ReceiptFileStore` JPEGs remain 100% untouched (validation runs in background `DataTransferActor` before any live mutation). | Damaged backup archive is rejected in full before partial writes can occur. | Specific corrupted or missing package member identified by SHA-256 / schema check. | Read plain error naming the damaged or missing file → **`Choose another backup`** or **`Save a new backup from the device that holds the records`**. *(Never tell users to extract/import `records.csv` from a damaged `.glovebookbackup`: `com.apple.package` is opaque on iOS, `records.csv` mixes every vehicle and record type while `Import CSV` targets one vehicle, and `records.csv` writes `full_fill` which mismatches `.generic` aliases so partial fills would silently become full fills. Any future multi-vehicle CSV recovery would require dedicated `record_type` and `vehicle_id` importer support.)* |
| **3. Malformed rows or date ambiguity in CSV import** (`CSVEngine.swift` + `CSVImportSheet.swift` — *staged preview is a baseline prototype gap*) | *Target Phase 3 staged flow:* All valid parsed rows and auto-detected column mappings (`Fuelly`, `Road Trip`, or generic) are staged in `CSVImportPlan` for pre-commit inspection (including **sample parsed dates** to catch `MM/dd` vs. `dd/MM` ambiguity) while leaving the existing `SwiftData` log untouched until confirmed. *(Baseline prototype gap: `CSVImportSheet.swift` currently commits rows immediately upon file selection via `model.importCSV` with no preview or bulk undo; Phase 3 Step 3 builds the staged **Parse → Preview → Confirm / Cancel** flow + tests.)* | Only malformed rows (bad date/number/missing required column) and exact duplicates are excluded. | Rejected rows listed with **exact 1-based physical line numbers** and plain reasons alongside sample parsed dates so the user can cross-check their CSV file before committing. | Inspect target vehicle name, sample parsed dates, valid count, duplicate-skipped count, and line-numbered rejected list → tap **`Import Valid Rows`** or **`Cancel`** to edit the CSV first. |
| **4. Private iCloud Sync turned OFF or iCloud unavailable** | 100% of vehicles, fuel/charge logs, service records, reminders, and local receipt photos remain intact in local `SwiftData` (`cloudKitDatabase: .none`). | Live CloudKit push/pull stops while OFF; zero local records deleted. | If offline edits occurred on two devices while ON, reconnecting resolves deterministically by `recordID` + latest `updatedAt` (`HiddenRecordMergeTests`). | Keep using Glovebook 100% offline, re-enable **Private Sync** later, or transfer full logs + receipts via `.glovebookbackup`. |
| **5. Approved odometer rollback / cluster replacement** | Entire prior vehicle history, earlier closed efficiency spans, and total spend remain intact. | Only the single transition span across the odometer reset has `efficiency = nil` (`.odometerRollback`). | None — `OdometerChain` never emits negative MPG or phantom miles. | Continue logging normally; if the rollback entry was a full fill (`isFull == true`), it immediately anchors the new baseline for future fills. |
| **6. Local store open failure on launch (`RootView` `.failed`)** | On-disk store files preserved untouched (never silently deleted or overwritten on migration/read error). | Current launch session blocked until store opens. | Store availability. | Calm `Your Log Could Not Be Opened` screen with plain message and **`Try Again`** button + support guidance (`nilnag@stevenhay.com`). |

### Calibrated Failure Explanation Depth (L1 / L2 / L3)

- **Level 1 (Task summary — always visible):** Plain sentence stating what did not complete and reassuring what is safe (e.g., *"Backup could not be restored. Your current log was not changed."*).
- **Level 2 (Actionable cause — always visible):** Specific human-readable reason and recovery step (e.g., *"The file receipts/9f2c...jpg did not match its verification checksum. Choose another backup, or save a new backup from the device that holds the records."* or, in the Phase 3 staged CSV preview, *"Skipped 2 rows with missing odometer values (lines 14, 89). 142 valid rows are ready to import."*).
- **Level 3 (Technical detail — copyable for issues/support):** Exact parser/manifest diagnostic code without leaking personal vehicle VINs, plates, or receipt images.

## Tufte Quantitative Graphics & Trust Calibration

All quantitative displays in `Trends & Binder` (`Sources/GlovebookApp/Views/TrendCharts.swift` and `TrendsBinderTabView.swift`) and status indicators on `Garage` are governed by `tufte` and `trust-calibration` rules: geometry must tell the truth before styling is applied.

### Mandatory Figure & Status Integrity Rules

1. **Aligned Time & Unit Scales + Tabular Digits:**
   - X-axes respect true calendar spacing (`month + day` under 120 days; `month + year` for `>= 120` days), never equal-spaced ordinal indices that disguise 6-month gaps as 1-week intervals.
   - All numeric readouts across summary tiles, chart callouts, `TrendTables`, `Log` rows, and Resale Service Binder PDF tables use monospaced tabular digits (`.monospacedDigit()`).
2. **Meaningful Zero Baseline for Spend Bars vs. Disclosed Range for Rate Lines:**
   - `Spend by Category` and `Spend by Year` horizontal bar charts anchor strictly at **`0`** (`xStart = 0`) so bar length is directly proportional to `Decimal` currency spend, with small visual separation between Energy and Service segments and direct trailing totals.
   - `Efficiency` and `Cost per mi/km` positional line-and-point plots use data-fit y-scales (`includesZero: false`) with visible y-axis tick labels and a dashed horizontal **`Weighted average`** reference rule (`RuleMark`; *baseline prototype gap: currently only the efficiency chart draws this reference rule — adding it to the cost-per-distance chart is scheduled in Phase 3 Step 4*).
3. **Explicit Line Breaks Across Chain Resets & Missing Intervals (Phase 3 Chart Upgrade):**
   - *Baseline audit finding:* Current `TrendCharts.swift` connects all `stats.points` in one unbroken `LineMark` series, which draws a misleading continuous slope across a missed fill (`.missedBreak`) or an odometer rollback/replacement (`.odometerRollback`).
   - *Locked requirement:* Segment efficiency and cost `LineMark` paths by contiguous chain segment identifier (`series: .value("Chain", point.chainSegmentID)`) so **every missed fill or odometer rollback renders an explicit visual break in the connecting line**, while single-point isolated closed spans render clearly via their `PointMark` dot without inventing continuity across unmeasured travel.
4. **Explicit Weighted-Average & Denominator Labeling:**
   - Never label a summary simply `"Average MPG"`. Always label it **`Weighted average`** (or **`Weighted average (exact)`** / **`Weighted average (approximate)`** for BEV) alongside **`Measured distance`** so the rate's denominator travels directly with the figure.
5. **BEV Exact vs. Approximate Multi-Modal Encoding & Unlogged-Charge Disclosure:**
   - Distinguish matched-SoC (`±2%`) exact spans from open rolling spans using **distinct symbol geometry + text labels** (filled circle `Exact (matched SoC ±2%)` vs. stroked hollow diamond `Approximate` + direct point/callout/table label), never color alone.
   - Explicitly state beside BEV **`Exact (matched SoC ±2%)`** that accuracy **assumes no unlogged intervening charging sessions**, and pair it with the Phase 3 **`"Missed previous charge"`** chain-break toggle so EV drivers can break the chain cleanly after an unlogged charge.
6. **Multi-Modal Maintenance Status Encoding:**
   - `Garage` reminder pills (`RuleRow`) always combine **SF Symbol icon + plain text word + 4-way high-contrast semantic fill** (`OK` + `checkmark`, `Soon` + `clock`, `Due` + `bell.fill`, `Overdue` + `exclamationmark.triangle.fill`) so status remains unmistakable in grayscale, Dark Mode, and Increase Contrast.
7. **1-Tap `Show as Table` + `AXChartDescriptorRepresentable` Parity (*Phase 3 Audio Graph Deliverable*):**
   - Keep the 1-tap **`Show as Table` / `Show Charts`** button at the top of `Trends & Binder` (`TrendTables`), automatically switch spend bars to crisp tabular rows at Accessibility Dynamic Type sizes (`typeSize.isAccessibilitySize`), and implement `AXChartDescriptorRepresentable` audio graph descriptors on `Efficiency` and `Cost` charts in Phase 3 (*baseline prototype gap*) so VoiceOver users get both structured audio graph exploration and row-by-row table reading.

## UX Microcopy Standards

### Standardized 6-Item Nil Nag "Settings & Trust" Anatomy

Per Section 3 of the Nil Nag Cross-Studio Design Charter, `Sources/GlovebookApp/Views/SettingsTrustView.swift` presents all six studio trust items in calm plain language:

1. **Data storage & sync status:** Clear statement that all records and receipt photos stay locally on this device (`SwiftData` with `cloudKitDatabase: .none`) unless the user turns on optional **Private iCloud Sync** (default **OFF**, storing records in the user's private Apple iCloud container at `$0` developer server cost while receipt photos stay local), and that Glovebook **never tracks drives in the background or requests GPS/location**.
2. **Privacy summary (`Data Not Collected`):** Plain-language summary matching `PrivacyInfo.xcprivacy` (`NSPrivacyTracking = false`, zero accounts, zero analytics/ad/crash SDKs, zero network calls) and naming the exact declared Required-Reason API codes (`CA92.1` user settings/review flag, `C617.1` container receipt file attributes, `3B52.1` user-picked backup file attributes—verified against `site/privacy.html` and `docs/APP-STORE.md` by `Tests/test_release_assets.py`).
3. **Open source & support:** Direct links to the public `GNU AGPL-3.0` repository (`https://github.com/nilnag/glovebook`), GitHub Issues (`https://github.com/nilnag/glovebook/issues` — *currently missing in `SettingsTrustView.swift`; added in Phase 3*), direct non-GitHub support email (`mailto:nilnag@stevenhay.com` and `https://nilnag.github.io/glovebook/support.html`), and **Private Vulnerability Reporting** (`https://github.com/nilnag/glovebook/security` — *currently missing in `SettingsTrustView.swift`; added in Phase 3*).
4. **Data export & portability:** Dedicated **`Data Export / Portability`** row (*currently missing in `SettingsTrustView.swift`; added in Phase 3*) providing direct explanation and shortcut access to open RFC-4180 **CSV Import & Export** (fill-ups and charges) and full **`.glovebookbackup` Package Save & Restore** (vehicles, entries, reminders, human-readable CSV reference copy, and receipt JPEGs) with zero account or paywall gate.
5. **Quiet rating row:** One `"Rate on the App Store"` link, paired in code (`Sources/GlovebookCore/ReviewPromptPolicy.swift`) with at most **one** non-repeating production `AppStore.requestReview(in:)` call (guarded by read-only `AppTransaction.shared` `.production` verification) only after saving at least the **5th** fuel/service entry or exporting the **1st** Resale Service Binder PDF—never while an error notice is visible.
6. **Quiet studio shelf:** A restrained `"More Apps by Nil Nag"` section linking quietly to sibling apps (such as `Shrinkroll`) and `https://nilnag.github.io/` with zero popups, badges, or upsell banners.

### Interface Copy Rules (`ux-writing`)

- **ISO 24495-1:2023 plain language:** 7th–8th grade reading level, active voice, `2–4` word verb-first action buttons (`Log Fill-Up`, `Log Charge`, `Log Service`, `Fix Reading`, `Save & Break Chain`, `Preview Binder`, `Import Valid Rows`, `Merge with My Log`, `Replace My Log`), and `8–14` word helper/error lines.
- **Zero blame & zero ambiguity:** Never say `"Invalid input"` or `"Illegal odometer"`; state the exact rule (`"Quantity must be more than zero."`, `"Odometer is lower than the last reading (42,180 mi)."`). Always clarify when numbers are **not** converted during a unit change.
- **Strict App Store listing & demo screenshot hygiene:** Keep currency prices/symbols (`$0.99`, `$`, `USD`) and all blocked vehicle/platform/competitor trademarks out of `docs/APP-STORE.md` listing fields, demo fixtures (`DemoFixtures.swift`), and screenshot captions (`Tests/test_release_assets.py`).

## Steps & Handoff to Phase 3

Phase 3 (`DESIGN.md` & SwiftUI Visual/UX Alignment) will execute these ordered deliverables from [`PRODUCT.md`](../../PRODUCT.md) and this requirements plan:

1. **Author `DESIGN.md` (planned in Phase 3):** Bridge the Nil Nag Cross-Studio Design Charter's 4-way `(light, lightHigh, dark, darkHigh)` Deep Onyina Jade signature tint, status tokens (`OK` Onyina Jade, `Soon` Kiln Gold, `Due` Fired Terracotta, `Overdue` Ember Crimson), and Swift Charts series tokens (`chartEnergy`, `chartService`) into `GarageTheme` on pure native iOS/iPadOS semantic surfaces (`SF Pro` Dynamic Type, `SF Symbols`, zero web textures).
2. **Implement 1-Tap Global Quick-Log, `Garage` Primary CTA, Active Vehicle Entry Header & BEV `"Missed previous charge"` Toggle:**
   - Add the persistent top-toolbar `+` quick-log action across all three operational tabs (`Garage`, `Log`, and `Trends & Binder`), and promote **`Log Fill-Up` / `Log Charge`** (plus secondary `Log Service`) into the primary action slot on `Sources/GlovebookApp/Views/GarageTabView.swift`, opening `FuelEntrySheet` (`Sources/GlovebookApp/Views/EntrySheets.swift`) with immediate numeric focus on `Odometer` and inline previous-reading hint.
   - Display the **active vehicle name** prominently inside `FuelEntrySheet` (`Log Fill-Up` / `Log Charge`), `ServiceEntrySheet` (`Log Service`), and `OdometerSheet` (`Sources/GlovebookApp/Views/EntrySheets.swift`, `GarageEditors.swift`) so multi-vehicle owners never log to the wrong vehicle.
   - Add an optional **`"Missed previous charge"`** chain-break toggle for BEV entries in `FuelEntrySheet`, update `BEVChargeSession` / `BEVCalculator` (`Sources/GlovebookCore/BEVCalculator.swift`) and `VehicleStats.swift` (plus unit tests) to clear prior SoC anchors and break rolling spans after an unlogged charge, and state explicitly beside BEV `Exact (matched SoC ±2%)` that accuracy assumes no unlogged intervening charging sessions.
   - Add a discard-unsaved-edits confirmation guard on entry sheets when the user typed changes before cancelling or dismissing (*baseline prototype gap*).
3. **Build Staged CSV Parse → Preview → Confirm / Cancel Workflow + Tests:**
   - Close the baseline prototype gap in `Sources/GlovebookApp/Views/CSVImportSheet.swift` (which currently imports immediately upon file selection with no preview or bulk undo): stage parsed files into `CSVImportPlan` first (`AppViewModel+Files.swift` / `DataTransferActor+Transfer.swift`) and present a **Preview** step showing the target vehicle name, unit non-conversion notice, **sample parsed dates** (catching `MM/dd` vs. `dd/MM` ambiguity before writing to `SwiftData`), valid row count, duplicate-skipped count, and 1-based physical line numbers for rejected rows, committing only when the user taps **`Import Valid Rows`** (or discarding cleanly on **`Cancel`**), backed by automated unit and persistence tests.
4. **Upgrade `TrendCharts` Contiguous-Chain Line Breaks, Cost Reference Rule & `AXChartDescriptorRepresentable`:** Update `Sources/GlovebookApp/State/VehicleStats.swift` and `Sources/GlovebookApp/Views/TrendCharts.swift` so efficiency and cost `LineMark` series break cleanly across `.missedBreak`, BEV missed-charge breaks, and `.odometerRollback` resets rather than connecting across unlogged intervals, add the dashed **`Weighted average`** `RuleMark` to the cost-per-distance chart (matching the efficiency chart), and add `AXChartDescriptorRepresentable` audio graph descriptors alongside `Show as Table`.
5. **Complete Missing Settings & Trust Rows, Private Sync Consent, Synced Vehicle-Delete Warning & iPadOS 17+ Adaptive Polish:**
   - Add the **3 specific missing rows** in `Sources/GlovebookApp/Views/SettingsTrustView.swift`: **`GitHub Issues`** link (`https://github.com/nilnag/glovebook/issues`), **`Private Vulnerability Reporting`** link (`https://github.com/nilnag/glovebook/security`), and **`Data Export / Portability`** row/shortcut.
   - Add an explicit **pre-enable Private iCloud Sync confirmation dialog** in `Sources/GlovebookApp/Views/SettingsTrustView.swift` (closing the baseline gap where the toggle calls `setICloudSync` directly) explaining that text records sync to user-private Apple iCloud storage (inaccessible to Nil Nag), that **receipt photos stay on-device**, and that cancelling keeps sync **OFF** (`cloudKitDatabase: .none`).
   - Add the explicit **synced-device deletion warning** to **`Delete Vehicle`** in `Sources/GlovebookApp/Views/GarageEditors.swift` (`VehicleEditorSheet`) whenever Private iCloud Sync (`model.iCloudSyncEnabled`) is ON, matching `RestorePreviewSheet`'s `Replace My Log` cross-device deletion warning.
   - Refine regular-width iPadOS 17+ column proportions, keyboard navigation, and `AX5` Dynamic Type wrapping across all 4 tabs and sheets; reconcile the `NSCameraUsageDescription` plist item noted in `docs/APP-STORE.md` (either wire camera receipt capture or remove the unused plist key before App Store submission).
6. **Align Public Copy & Metadata with v1 iOS/iPadOS-First Scope & Run Release Gates:**
   - Update `README.md`, `site/index.html`, `site/press.html`, `site/support.html`, `site/privacy.html`, and `AGENTS.md` to reflect the locked **v1 iOS 17+ & iPadOS 17+ first** release scope (with Mac App Store distribution deferred to v1.1 while preserving clean local macOS 14+ QA builds), and note updating the umbrella `poc-02` / `nilnag.github.io` status when v1 ships.
   - Regenerate `Glovebook.xcodeproj` via `python3 generate_project.py` if files change, pass `bash test.sh`, and run Light, Dark, Increase Contrast, and `AX5` simulator verification on iPhone and 13-inch iPad.

## Verification

1. **Planning Gate:**
   - `agent-kit plan-gate check docs/plans/2026-12-30-glovebook-ux-requirements.md --repo .` (run from repository root) exits `0` with zero blocking placeholders and zero broken submodule paths.
2. **`impeccable` Product Context Gate:**
   - Running `impeccable context` from the repository root (`.`) resolves `PRODUCT.md` cleanly with `platform: "ios"` and **no** `PLATFORM_INFERRED` warning.
3. **Automated Offline Test & Hygiene Gate (`bash test.sh`):**
   - `GlovebookCoreTests`, `GlovebookPersistenceTests`, and `GlovebookServicesTests` pass 100% offline (`UnitConversions`, `FuelCalculator`, `BEVCalculator`, `MaintenanceReminders`, `CSVEngine`, `BackupPackage`, `ReviewPromptPolicy`, `DataTransferActor`, `HiddenRecordMergeTests`, `ReceiptImageProcessor`, `ResaleBinderPDFRenderer`).
   - `Tests/test_hygiene.py`, `Tests/test_project_generator.py`, and `Tests/test_release_assets.py` pass with zero forbidden `CoreLocation`/`URLSession`/StoreKit/`@Attribute(.unique)`/`.automatic` tokens, exact `PrivacyInfo.xcprivacy` parity (`CA92.1`, `C617.1`, `3B52.1`), verified `docs/APP-STORE.md` metadata rules, and opaque sRGB PNG validation.
4. **Pre-Submission Physical Real-Device QA Gate (`docs/APP-STORE.md`):**
   - Complete the iOS/iPadOS physical hardware checks in `docs/APP-STORE.md` (timed `<= 10s` physical gas-pump fill-up entry, Production CloudKit 2-device sync & offline conflict merge, receipt EXIF/GPS strip inspection, Resale Binder PDF default-OFF PII export & print check, real `Fuelly` / `Road Trip` CSV import, `.glovebookbackup` Merge & Replace round-trips, Airplane Mode, VoiceOver `44×44pt` & chart/table parity, Dynamic Type XXL, Reduce Motion, and real-device opaque sRGB screenshots).

## Risks & Re-plan

| Risk | Likelihood / Impact | Mitigation & Re-plan Trigger |
| :--- | :--- | :--- |
| **1-tap `+` toolbar button conflicts with existing `Add Vehicle` `+` on `Garage`** | High (known baseline collision in `GarageTabView.swift`) / Low | Replace the ambiguous bare `+` (`Add Vehicle`) on `Garage` when a vehicle already exists with an explicit vehicle-switcher `+ Add Vehicle` chip/menu action, reserving the primary quick-log CTA and consistent quick-log toolbar affordance for 1-tap `Log Fill-Up` / `Log Charge`. |
| **Unredacted home address or card digits on user receipt photos shared in Binder PDF** | Medium / High (personal privacy leak to car buyers) | Keep `Include Receipt Photos` **OFF by default** alongside `Include VIN` and `Include License Plate`, and display an explicit plain-language warning directly beneath the switch that photos are not automatically redacted. |
| **Production CloudKit schema not promoted before `--enable-icloud` App Store build** | Medium / High (silent sync failure in TestFlight / App Store) | Keep `--no-icloud` default for open-source builds (`cloudKitDatabase: .none`), gate App Store `--enable-icloud` submission on explicit CloudKit Console Development → Production deployment plus 2-device TestFlight verification (`docs/APP-STORE.md`). Re-plan v1 to ship local-only (`--no-icloud` + remove sync claims from listing) if Production CloudKit 2-device QA uncovers any entitlement blocker. |
| **Ambiguous date formats (`MM/DD/YYYY` vs. `DD/MM/YYYY`) in third-party CSV imports** | Medium / Medium | *Baseline prototype gap:* `CSVImportSheet.swift` currently commits rows immediately upon file selection and `CSVEngine.parseDate` parses slash dates as `MM/dd/yyyy` (`M/d/yy`). Phase 3 Step 3 builds the staged **Parse → Preview → Confirm / Cancel** flow displaying sample parsed dates and 1-based physical line numbers for unparseable rows before any `SwiftData` write. Re-plan to add an explicit `MM/DD` vs. `DD/MM` date-order picker in `CSVImportSheet` if real-world UK/Commonwealth CSV test fixtures show ambiguous all-numeric `<= 12` day/month dates. |
