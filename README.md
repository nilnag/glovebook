<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/art/repo-banner-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="docs/art/repo-banner-light.svg">
    <img src="docs/art/repo-banner-light.svg" alt="Glovebook — Private iPhone &amp; iPad car maintenance and fuel log. Zero ads. No GPS.">
  </picture>
</p>

# Glovebook

**Glovebook** is an honest, **$0.99 paid-upfront** open-source car maintenance and fuel/MPG log for **iPhone and iPad** (iOS 17+ and iPadOS 17+) from [**Nil Nag**](https://nilnag.github.io/).

- **Zero ads, zero analytics, zero accounts, zero background GPS, zero developer servers.**
- **App Store privacy label:** `Data Not Collected`. Records stay on your device by default. Optional Private iCloud Sync (default **OFF**, with upfront consent before enabling) covers text records only in your own private Apple iCloud container while receipt photos stay local on the device.
- **1-tap quick-log & honest efficiency math:** Persistent `+` quick-log across `Garage`, `Log`, and `Trends & Binder` with prominent active-vehicle sheet headers, US MPG, Metric `L/100km` / `km/L`, UK Imp MPG, and BEV (`mi/kWh`, `kWh/100km`) with matched-SoC (`±2%`) exact vs. rolling approximate labels and chain breaks across missed fills, missed EV charges, and odometer resets.
- **Zero lock-in:** Staged RFC-4180 CSV import (with pre-save sample parsed dates and line-accurate error preview) & export, Resale Service Binder PDF (VIN, plate, and receipt photos omitted by default), and zero-dependency `.glovebookbackup` package backup & restore.
- **Platform roadmap:** v1.0 targets **iOS 17+ and iPadOS 17+**. Mac App Store distribution is deferred to **v1.1** while `Sources/GlovebookCore/` and the `GlovebookMac` target remain buildable on macOS 14+ for fast local offline QA.
- **Website & docs:** [nilnag.github.io/glovebook/](https://nilnag.github.io/glovebook/) · **Support:** `nilnag@stevenhay.com`

## Build & Test

Requires Xcode with Swift 6 support. Build and cache products live outside the repository under `~/Library/Developer/Projects/Glovebook/`.

```sh
# Deterministic Swift 6 core/persistence/services tests + Python hygiene & asset tests
bash test.sh

# Debug builds: iOS Simulator (plus the iCloud variant) and macOS local QA target,
# with a basic bundle signing/structure check (check_signing.py --basic). Starts no simulator.
bash build.sh

# Release compile check for iOS devices and macOS local QA (unsigned)
bash build.sh --release

# Generate team-agnostic Xcode project (never hand-edit Glovebook.xcodeproj; defaults to --no-icloud)
python3 generate_project.py --bundle-id local.nilnag.glovebook.app

# Optional: enable Private iCloud compilation flag for iOS/iPadOS (requires Apple Developer iCloud container)
python3 generate_project.py --enable-icloud --team-id TEAM_ID --bundle-id com.example.glovebook

# iOS/iPadOS Release archive (put --upload first for TestFlight / App Store Connect,
# and --enable-icloud first to include iCloud sync)
bash archive-testflight.sh TEAM_ID com.example.glovebook 1
```

## Brand Art & Screenshots

Requires Python 3, Google Chrome or Chromium, and ImageMagick (`magick`). The script uses no third-party Python packages. It writes opaque sRGB PNGs with no metadata.

```sh
# Rebuild Take C app icons, site icon, banners, social preview, and key art
python3 scripts/generate_art.py

# Frame raw captures for the App Store and website. RAW_DIR must hold all 10 files:
# iphone-{pump,binder,trust,trends,glovebox}.png and ipad-{pump,binder,trust,trends,glovebox}.png
python3 scripts/generate_art.py --frame-screenshots RAW_DIR
```

## License & Contributor Grant

Source code is licensed under the **GNU Affero General Public License v3.0 (AGPL-3.0)** — see [`LICENSE`](LICENSE). Branding assets in `site/`, `Assets.xcassets/AppIcon.appiconset/`, `docs/art/`, `docs/screenshots/`, and `scripts/generate_art.py` are excluded from AGPL-3.0, licensed under **CC BY-NC-ND 4.0** (see each folder's `LICENSE`, and [`docs/art/LICENSE`](docs/art/LICENSE) for `scripts/generate_art.py`), and all trademark rights in **Nil Nag** and **Glovebook** names and logos are separately reserved. Official App Store releases are distributed by **Nil Nag** under Apple's Standard EULA (and official Google Play releases under our store terms).

By submitting a pull request or patch to this repository, you certify that you have the right to submit the work and you grant **Nil Nag** a perpetual, worldwide, non-exclusive, royalty-free copyright license to use, modify, sublicense, and distribute your contribution under GNU AGPL-3.0 and in official store releases distributed under Apple's Standard EULA and Google Play terms.

*Note: External code pull requests are held until a qualified IP attorney completes final review of the contributor grant above. Bug reports and design feedback are always welcome.*
