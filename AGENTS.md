# Glovebook — Agent Operating Rules

Native Apple (Swift 6 / SwiftUI + SwiftData for iOS 17+, iPadOS 17+, macOS 14+) car maintenance and fuel/MPG log by **Nil Nag** (`nilnag/glovebook`).

## Non-Negotiable Architecture & Ethics

- **Zero dependencies, zero telemetry, zero ads, zero StoreKit purchase code, zero GPS:** Paid Upfront `$0.99`. Read-only `AppTransaction.shared` plus one-time production `AppStore.requestReview(in:)` is allowed; never add purchase/IAP/subscription code, location permissions, analytics/ad/crash SDKs, or developer servers. Keep `PrivacyInfo.xcprivacy` aligned with App Store **`Data Not Collected`** and Required-Reason APIs (`CA92.1`, `C617.1`, `3B52.1`).
- **Swift 6 strict concurrency:** Keep `SWIFT_VERSION = 6.0` and complete concurrency checking enabled. Use `@MainActor @Observable` view models, pure `Sendable` types in `GlovebookCore`, and a dedicated `@ModelActor actor DataTransferActor` for CSV/package I/O, receipt compression/EXIF stripping, and PDF rendering.
- **Exact math & currency:** Store unit constants in `UnitConversions` (`1.609344`, `3.785411784`, `4.54609`). Use `Decimal` rounded half-up (`NSDecimalRound` `.plain`, scale 2). Always compute weighted totals for averages (`totalValidDistance / totalValidQuantity` or inverse for `/100km`). Handle partial fills, combined missed+partial fills, zero distance, backdated entries, and odometer rollbacks cleanly.
- **SwiftData + optional Private iCloud:** Always pass `cloudKitDatabase: iCloudEnabled ? .private("iCloud.\(bundleID)") : .none` (never leave `.automatic`). Keep all model properties optional/defaulted with zero `@Attribute(.unique)`. Keep `--no-icloud` as the default in `generate_project.py`.
- **Zero-dependency backups & receipt privacy:** Export/restore via `.glovebookbackup` document packages (`com.apple.package`). Strip EXIF/GPS metadata from receipt photos via `CGImageDestination`. Default `"Include VIN"` and `"Include License Plate"` toggles to OFF on the Resale Service Binder PDF.
- **License carve-outs:** `LICENSE` is verbatim `AGPL-3.0`. `site/LICENSE`, `Assets.xcassets/AppIcon.appiconset/LICENSE`, `docs/art/LICENSE` (covering `docs/art/` and `scripts/generate_art.py`), and `docs/screenshots/LICENSE` are verbatim `CC BY-NC-ND 4.0` with separate trademark reservation.

## Build, Signing & Test Hygiene

- **External build root:** Store intermediates, DerivedData, and caches under `~/Library/Developer/Projects/Glovebook/` (never inside this repo).
- **Generated Xcode project:** Never hand-edit `Glovebook.xcodeproj`; regenerate via `python3 generate_project.py`.
- **Fail-closed signing:** Verify archives with `python3 Tests/check_signing.py` (`codesign --verify --strict`). Pin `PATH="/usr/bin:/bin:/usr/sbin:/sbin"` for `xcodebuild -exportArchive`.
- **TDD offline gate:** Run `bash test.sh` before every commit.
