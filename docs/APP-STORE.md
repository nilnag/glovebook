# Glovebook — App Store Submission Guide

## App Store Listing Metadata (Character- & Byte-Verified)

- **Title (≤30 chars):** `Glovebook: Car & Fuel Log` (25 chars)
- **Subtitle (≤30 chars):** `Zero Ads. No GPS. Local Log.` (28 chars)
- **Promotional Text (≤170 chars):** `Log fuel, charging, and service in one calm place. Works offline, never asks for your location, and makes a service history PDF when you sell your car.` (151 chars)
- **Bundle ID Default:** `local.nilnag.glovebook.app`
- **Primary Category:** Utilities · **Secondary Category:** Productivity
- **Privacy Label:** `Data Not Collected`
- **License:** `GNU AGPL-3.0` (app source on GitHub); official App Store releases are distributed under Apple's Standard EULA.

> Guideline 2.3.7 rule: Never place `$0.99` or any currency price inside the App Store Title, Subtitle, Promotional Text, Keywords, Description, or Screenshots. Keep third-party app, brand, and platform trademarks out of all App Store metadata.

### Multi-Locale Keywords (≤100 UTF-8 Bytes, Every Token >2 Chars, Zero Trademarks)

The US App Store indexes both `en-US` and `es-MX`.

| Locale | Keywords (≤100 UTF-8 bytes) | UTF-8 Bytes | Strategy |
| :--- | :--- | :--- | :--- |
| `en-US` | `maintenance,mpg tracker,gas mileage,oil change,service,vehicle,electric,offline,receipts,odometer` | 97 bytes | Core fuel, maintenance, EV, and receipt terms |
| `es-MX` *(indexes in US)* | `auto log,tire rotation,repairs,repair binder,pdf export,csv import,kwh,mechanic,mileage,car,fuel` | 96 bytes | Switching, resale binder, and EV energy terms |
| `en-GB` / `en-CA` / `en-AU` | `petrol,fuel economy,imperial mpg,mot,logbook,service history,car maintenance,electric,receipts,auto` | 99 bytes | UK, Canadian, and Australian wording |

> Known overlap: `en-US` repeats no Title or Subtitle word. The approved `es-MX` set repeats `car`, `fuel`, and `log`, and the approved `en-GB` set repeats `car` and `fuel`. `Tests/test_release_assets.py` pins these exceptions and rejects any new ones.

## Pricing & Zero-Nag Review Flow

- **Price:** Paid upfront at `$0.99`, with zero in-app purchases and zero subscriptions.
- **Read-only StoreKit usage:** Glovebook imports `StoreKit` only to read `AppTransaction.shared` and to call `AppStore.requestReview(in:)`. The first call confirms a production App Store install, so TestFlight and debug builds never use up the one request.
- **When it asks:** At most **once** per production install on iPhone or iPad. It can ask after the user saves a new fuel or service entry and the log holds at least **5** entries, or after the **1st Resale Service Binder PDF export**. It never asks while an error message is showing.
- **Settings link:** One quiet `"Rate on the App Store"` link sits in **Settings & Trust**. Nothing repeats.

## Live URLs Required Before Submission

- **Marketing URL:** `https://nilnag.github.io/glovebook/`
- **Privacy Policy URL:** `https://nilnag.github.io/glovebook/privacy.html`
- **Support URL:** `https://nilnag.github.io/glovebook/support.html`
- **Press Kit URL:** `https://nilnag.github.io/glovebook/press.html`
- **Direct Contact Email:** `nilnag@stevenhay.com`
- **Public Source Code:** `https://github.com/nilnag/glovebook`
- **Public Issue Tracker:** `https://github.com/nilnag/glovebook/issues`
- **Private Vulnerability Reporting:** `https://github.com/nilnag/glovebook/security`
- **Studio Website:** `https://nilnag.github.io/`

## App Store Description

Keep your car's fuel, charging, and service history in one private log. No ads, no accounts, and no location tracking.

Glovebook is for people who want to know what their car costs, what it needs next, and what to show a buyer. It works offline, and your records stay on your device unless you turn on optional private cloud sync.

### Log a Fill-Up or Charge at the Pump
- Open quick entry in one tap from Garage, Log, or Trends with the active vehicle named clearly at the top.
- Enter the odometer, quantity, and price. Glovebook works out the total or the unit price for you.
- See your last odometer reading while you type, and get a warning if a new reading looks wrong.
- Mark partial fill-ups or missed fuel and charging stops so they do not distort efficiency.

### See Real Efficiency in Your Units
- Use US MPG, L/100km, km/L, or Imperial MPG for gas and diesel cars.
- Use mi/kWh or kWh/100km for battery electric cars. Glovebook labels each result as exact or approximate.
- Follow efficiency and running costs in clear charts with breaks across missed stops, or read the same figures as a table.

### Stay Ahead of Maintenance
- Set reminders by time, distance, or both. Whichever comes first counts.
- Distance reminders update when you log an entry or an odometer reading. Glovebook never follows your drives.
- Keep oil type, tire pressure, wiper sizes, and other quick specs ready for the parts store.

### Hand Buyers a Resale Service Binder
- Turn your service history into a clean PDF that you can print or share.
- The VIN, license plate, and receipt photos are left out unless you add them.
- Receipt photos are not redacted, so check them for printed personal details before you include them.

### Bring Your Records In, and Take Them Out
- Preview sample parsed dates, skipped duplicates, and exact line errors before importing fuel-log CSV exports.
- Export fill-ups and charges as CSV at any time.
- Save a full backup with every vehicle, entry, reminder, and receipt photo on your device. Merge it later, or use it to replace your log.

### Private and Open by Design
- Glovebook never asks for your location, and it has no ads, trackers, or developer servers.
- Location and camera details are removed from receipt photos before they are saved.
- Optional private cloud sync is off by default. It covers records, not receipt photos.
- Built with screen reader support and adjustable text sizes in mind.
- The full app source is in a public open-source repository under GNU AGPL-3.0.

## 5-Frame Screenshot Storyboard & Asset Matrix

Export every App Store and website screenshot as an **opaque sRGB PNG (`hasAlpha: no`, no `tRNS` chunk)** with **zero currency prices** and **zero competitor or third-party brand names**.

> **Pre-submission requirement:** The current simulator demo captures are illustrative. They exist for layout checks and the website only, and **must be replaced with measured real-device captures** before you submit to App Store Connect.

### 5-Frame Storyboard

| Frame | Slug | Headline | Visual Focus |
| :--- | :--- | :--- | :--- |
| **1** | `01-pump` | `"Log Fill-Ups at the Pump"` | Log Fill-Up form with the last odometer reading, quantity, and price fields |
| **2** | `02-binder` | `"1-Tap Resale Service Binder"` | PDF preview with the VIN, license plate, and receipt photo switches **OFF by default** |
| **3** | `03-trust` | `"No Ads. No GPS. Open Source."` | Settings & Trust with Private Sync and the Privacy & Trust list |
| **4** | `04-trends` | `"US, Metric, UK & EV Ready"` | Trends with the weighted average and efficiency chart |
| **5** | `05-glovebox` | `"Import Your Fuel-Log CSV"` | Garage with Glovebox Quick-Specs, Import CSV, and Backup |

### Asset Matrix

| Asset Set | Exact Filenames | Resolution (px) | Format |
| :--- | :--- | :--- | :--- |
| **iPhone (6.3" / Medium)** | `docs/screenshots/iphone-medium-01-pump.png`, `iphone-medium-02-binder.png`, `iphone-medium-03-trust.png`, `iphone-medium-04-trends.png`, `iphone-medium-05-glovebox.png` | `1206×2622` | Opaque sRGB PNG (`hasAlpha: no`) |
| **iPad Pro 13"** | `docs/screenshots/ipad-13-01-pump.png`, `ipad-13-02-binder.png`, `ipad-13-03-trust.png`, `ipad-13-04-trends.png`, `ipad-13-05-glovebox.png` | `2064×2752` | Opaque sRGB PNG (`hasAlpha: no`) |
| **Universal Header (16:9)** | `docs/screenshots/universal-header-16x9.png` | `5244×2950` | Opaque sRGB PNG (`hasAlpha: no`) |
| **Website Gallery** | `site/screenshots/01-pump.png`, `02-binder.png`, `03-trust.png`, `04-trends.png`, `05-glovebox.png` | `603×1311` | Opaque sRGB PNG (`hasAlpha: no`) |

## App Review Notes

- **Sign-in NOT required:** Glovebook has zero accounts, zero sign-in, zero ads, zero analytics, and zero developer servers. Logging, trends, reminders, the binder, CSV, and backups all work offline.
- **Local storage:** Records are stored on the device with `SwiftData`. Receipt photos are stored as files in the app's own container.
- **Zero location permissions:** Glovebook never requests location. Distance reminders update only when the user logs an entry or an odometer reading.
- **Optional Private Sync:** Off by default, on iPhone and iPad. When on, records are stored in the user's own private Apple iCloud container, which Nil Nag cannot access. Receipt photos do not sync. Default open-source builds (built without `--enable-icloud`) leave sync out, and so does the Mac app.
- **Other permissions:** Notification permission is requested only when the user turns on **Date reminders**. Receipt photos come in through the system photo picker, so Glovebook sees only the photos the user picks.
- **Privacy Manifest (`PrivacyInfo.xcprivacy`):** Matches **`Data Not Collected`** (`NSPrivacyTracking = false`, with empty `NSPrivacyTrackingDomains` and `NSPrivacyCollectedDataTypes`). It declares exactly two Required-Reason API categories:
  - `NSPrivacyAccessedAPICategoryUserDefaults` — **`CA92.1`** (app settings and the one-time review flag)
  - `NSPrivacyAccessedAPICategoryFileTimestamp` — **`C617.1`** (file attributes of receipt photos inside the app container) and **`3B52.1`** (file attributes of `.glovebookbackup` files that the user selects in the file picker). Both check that each item is a plain file of the expected size.
- **StoreKit usage:** Paid upfront with zero in-app purchases or subscriptions. `StoreKit` is used only for the read-only `AppTransaction.shared` environment check and one production `AppStore.requestReview(in:)` call.
- **Demo data:** Sample vehicles and entries exist only under `#if DEBUG` and are excluded from Release builds.

## Release Setup Checks

- [ ] **Turn sync on for the store build:** `archive-testflight.sh` leaves iCloud out by default. Pass `--enable-icloud` for the App Store archive, or remove the sync claims from the listing and website.
- [ ] **Deploy the CloudKit schema to Production:** In CloudKit Console, deploy the schema of the app's private container from Development to Production. TestFlight and App Store builds use Production, so sync fails there without this step. Then confirm sync in a TestFlight build on **2 devices**. The archive flag and entitlement checks do not prove that the schema is deployed.
- [ ] **Point the rating link at the app:** `"Rate on the App Store"` opens the store's home page until the app has its own App Store ID.
- [x] **Camera usage key settled for v1.0 (`R1`):** `NSCameraUsageDescription` has been removed from `iOS-Info.plist` because v1.0 imports receipts strictly through the system `PhotosPicker`. Re-introduce a scoped camera string only in `v1.1` (`R2`) when optional camera receipt/VIN scan is wired.

### Mac Distribution Checklist (Deferred to v1.1)

v1.0 targets **iOS 17+ and iPadOS 17+** first. The `GlovebookMac` target is retained in **local QA** only, and the macOS icon slots remain wired in `Assets.xcassets/AppIcon.appiconset/Contents.json`. Finish every item below in **v1.1** before claiming that the Mac app is ready for TestFlight or the Mac App Store.

- [ ] **Mac App Sandbox:** `GlovebookMac` builds with `ENABLE_APP_SANDBOX = NO`. The Mac App Store requires the sandbox. Turn it on with user-selected file access, then test import, export, backup, and restore again.
- [ ] **Existing Mac data:** The sandbox moves the app's storage into a container. Decide how local QA records move there, and update the Mac steps in `site/privacy.html`.
- [ ] **Signing and archive:** `archive-testflight.sh` archives iOS only. Add a signed Mac App Store archive script, or sign with Developer ID and notarize for direct download.
- [ ] **Mac icon:** Confirm that the signed Release app shows the icon in Finder and the Dock.
- [ ] **Mac screenshots:** Capture and review Mac screenshots at a size App Store Connect accepts. None exist yet.

## Physical Real-Device QA Checklist (Required Before Public Submission)

- [ ] **iCloud Private Sync on 2 devices:** Turn sync on for both devices and confirm that records appear on each. Edit the same record on both while offline, reconnect, and confirm that the newer edit wins with no lost records. Confirm that receipt photos stay on the device that added them.
- [ ] **Receipt photo EXIF/GPS strip:** Add a real camera photo that has location data. Save a backup, open the stored JPEG in a metadata viewer, and confirm that no GPS or camera details remain.
- [ ] **Resale Binder PDF export and printing:** Confirm that the VIN, license plate, and receipt photos are OFF by default. Export and print the PDF with the switches off, then on.
- [ ] **CSV import:** Import a generic file, a real Fuelly export, and a real Road Trip export. Check dates, units, prices, and partial and missed fill-ups. Import each file twice and confirm that duplicates are skipped.
- [ ] **`.glovebookbackup` round trip:** Save a backup, then restore it with **Merge with My Log** and with **Replace My Log**. Confirm that every record and photo returns.
- [ ] **Airplane Mode:** Confirm that logging, trends, reminders, the binder, CSV, and backups all work offline.
- [ ] **VoiceOver:** Use every tab, sheet, and chart with VoiceOver. Confirm clear labels and targets of at least `44×44pt`.
- [ ] **Dynamic Type XXL:** Test up to the largest accessibility text size, with no clipped text or broken layouts.
- [ ] **Reduce Motion:** Turn on Reduce Motion and confirm that transitions respect it.
- [ ] **Native macOS 14 build:** Build and run the Mac app on macOS 14. Check logging, file import and export, the binder, and window resizing.
- [ ] **Real fill-up timing:** Time a real fill-up entry on a physical device. Keep all copy untimed until you have a measured result.
- [ ] **Sample-content review:** Check every screenshot, and every page of each PDF shown in one. Confirm zero currency amounts or codes, and zero vehicle, platform, or other-app trademarks. Use fictional vehicle names only.
- [ ] **Real-device screenshots and 20-second silent demo clip:** Replace every simulator capture with opaque sRGB PNGs at the sizes above. Record the demo clip for the Press Kit.
