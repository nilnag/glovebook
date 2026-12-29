# Glovebook

**Glovebook** is an honest, **$0.99 paid-upfront** open-source car maintenance and fuel/MPG log for iPhone, iPad, and Mac from [**Nil Nag**](https://nilnag.github.io/).

- **Zero ads, zero analytics, zero accounts, zero background GPS, zero developer servers.**
- **App Store privacy label:** `Data Not Collected` (all logs and receipts stay on-device, or inside your own optional private Apple iCloud container).
- **Global units on Day 1:** US MPG, Metric `L/100km` / `km/L`, UK Imp MPG, and BEV (`mi/kWh`, `kWh/100km`).
- **Zero lock-in:** RFC-4180 CSV import/export, Resale Service Binder PDF (VIN and plate omitted by default), and zero-dependency `.glovebookbackup` package backup & restore.
- **Website & docs:** [nilnag.github.io/glovebook/](https://nilnag.github.io/glovebook/) · **Support:** `nilnag@stevenhay.com`

## Build & Test

Requires Xcode with Swift 6 support. Build and cache products live outside the repository under `~/Library/Developer/Projects/Glovebook/`.

```sh
# Deterministic Swift 6 core tests + Python project-generator tests
bash test.sh

# Generate team-agnostic Xcode project (defaults to --no-icloud for personal builds)
python3 generate_project.py --bundle-id local.nilnag.glovebook.app

# Optional: enable Private iCloud compilation flag (requires Apple Developer iCloud container)
python3 generate_project.py --enable-icloud --team-id TEAM_ID --bundle-id com.example.glovebook

# Release archive (add --upload for TestFlight / App Store Connect)
bash archive-testflight.sh TEAM_ID com.example.glovebook 1
```

## License & Contributor Grant

Source code is licensed under the **GNU Affero General Public License v3.0 (AGPL-3.0)** — see [`LICENSE`](LICENSE). Branding assets in `site/`, `Assets.xcassets/AppIcon.appiconset/`, and `docs/screenshots/` are excluded from AGPL-3.0, licensed under **CC BY-NC-ND 4.0** (see each folder's `LICENSE`), and all trademark rights in **Nil Nag** and **Glovebook** names and logos are separately reserved. Official App Store releases are distributed by **Nil Nag** under Apple's Standard EULA (and official Google Play releases under our store terms).

By submitting a pull request or patch to this repository, you certify that you have the right to submit the work and you grant **Nil Nag** a perpetual, worldwide, non-exclusive, royalty-free copyright license to use, modify, sublicense, and distribute your contribution under GNU AGPL-3.0 and in official store releases distributed under Apple's Standard EULA and Google Play terms.

*Note: External code pull requests are held until a qualified IP attorney completes final review of the contributor grant above. Bug reports and design feedback are always welcome.*
