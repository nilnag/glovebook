<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/art/repo-banner-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="docs/art/repo-banner-light.svg">
    <img src="docs/art/repo-banner-light.svg" alt="Glovebook — Offline car maintenance &amp; fuel log. Zero ads. No GPS.">
  </picture>
</p>

# Glovebook

**Glovebook** is an honest, **$0.99 paid-upfront** open-source car maintenance and fuel/MPG log for iPhone, iPad, and Mac from [**Nil Nag**](https://nilnag.github.io/).

- **Zero ads, zero analytics, zero accounts, zero background GPS, zero developer servers.**
- **App Store privacy label:** `Data Not Collected`. Records stay on your device. If you turn on optional Private iCloud sync, it covers records only, in your own private Apple iCloud container. Receipt photos always stay local on the device.
- **Global units on Day 1:** US MPG, Metric `L/100km` / `km/L`, UK Imp MPG, and BEV (`mi/kWh`, `kWh/100km`).
- **Zero lock-in:** RFC-4180 CSV import/export, Resale Service Binder PDF (VIN and plate omitted by default), and zero-dependency `.glovebookbackup` package backup & restore.
- **Website & docs:** [nilnag.github.io/glovebook/](https://nilnag.github.io/glovebook/) · **Support:** `nilnag@stevenhay.com`

## Build & Test

Requires Xcode with Swift 6 support. Build and cache products live outside the repository under `~/Library/Developer/Projects/Glovebook/`.

```sh
# Deterministic Swift 6 core tests + Python project-generator tests
bash test.sh

# Debug builds: iOS Simulator (plus the iCloud variant) and macOS, with a basic
# bundle signing/structure check (check_signing.py --basic). Starts no simulator.
bash build.sh

# Release compile check for iOS devices and macOS (unsigned)
bash build.sh --release

# Generate team-agnostic Xcode project (never hand-edit Glovebook.xcodeproj; defaults to --no-icloud)
python3 generate_project.py --bundle-id local.nilnag.glovebook.app

# Optional: enable Private iCloud compilation flag (requires Apple Developer iCloud container)
python3 generate_project.py --enable-icloud --team-id TEAM_ID --bundle-id com.example.glovebook

# Release archive (put --upload first for TestFlight / App Store Connect,
# and --enable-icloud first to include iCloud sync)
bash archive-testflight.sh TEAM_ID com.example.glovebook 1
```

## Brand Art & Screenshots

Requires Python 3, Google Chrome or Chromium, and ImageMagick (`magick`). The script uses no third-party Python packages. It writes opaque sRGB PNGs with no metadata.

```sh
# Rebuild app icons, site icon, banners, social preview, and key art
python3 scripts/generate_art.py

# Frame raw captures for the App Store and website. RAW_DIR must hold all 10 files:
# iphone-{pump,binder,trust,trends,glovebox}.png and ipad-{pump,binder,trust,trends,glovebox}.png
python3 scripts/generate_art.py --frame-screenshots RAW_DIR
```

## License & Contributor Grant

Source code is licensed under the **GNU Affero General Public License v3.0 (AGPL-3.0)** — see [`LICENSE`](LICENSE). Branding assets in `site/`, `Assets.xcassets/AppIcon.appiconset/`, `docs/art/`, `docs/screenshots/`, and `scripts/generate_art.py` are excluded from AGPL-3.0, licensed under **CC BY-NC-ND 4.0** (see each folder's `LICENSE`, and [`docs/art/LICENSE`](docs/art/LICENSE) for `scripts/generate_art.py`), and all trademark rights in **Nil Nag** and **Glovebook** names and logos are separately reserved. Official App Store releases are distributed by **Nil Nag** under Apple's Standard EULA (and official Google Play releases under our store terms).

By submitting a pull request or patch to this repository, you certify that you have the right to submit the work and you grant **Nil Nag** a perpetual, worldwide, non-exclusive, royalty-free copyright license to use, modify, sublicense, and distribute your contribution under GNU AGPL-3.0 and in official store releases distributed under Apple's Standard EULA and Google Play terms.

*Note: External code pull requests are held until a qualified IP attorney completes final review of the contributor grant above. Bug reports and design feedback are always welcome.*
