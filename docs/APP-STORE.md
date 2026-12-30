# Glovebook — App Store Submission Guide

- **Name:** `Glovebook`
- **Subtitle (≤30 chars):** `Zero Ads. No GPS. Local Log.` (28 chars — never include prices in subtitles or screenshots per Guideline 2.3.7)
- **Pricing:** Paid Upfront `$0.99` (0 StoreKit code, zero In-App Purchases badge)
- **Bundle ID Default:** `local.nilnag.glovebook.app`
- **Privacy Label:** `Data Not Collected`
- **Keywords (≤100 chars):** `car maintenance,fuel log,mpg tracker,gas mileage,oil change,service log,vehicle,ev charging,offline`

## Live URLs Required Before Submission

- Support URL: `https://nilnag.github.io/glovebook/support.html`
- Privacy Policy URL: `https://nilnag.github.io/glovebook/privacy.html`
- Marketing URL: `https://nilnag.github.io/glovebook/`
- Direct Contact Email: `nilnag@stevenhay.com`

## App Review Notes Summary

- Offline-first `SwiftData` storage with zero accounts, zero sign-in, zero ads, and zero background GPS/location permissions.
- Optional Private iCloud sync stores data exclusively inside the user's own Apple iCloud container (inaccessible to Nil Nag).
- Includes sample seed option only under `#if DEBUG` (excluded from Release builds) for clean screenshots.

## Screenshot Rules

- Export all screenshots as **opaque sRGB PNGs (`hasAlpha: no`)** — flatten simulator captures before uploading.
- Never display app purchase prices (such as $0.99) inside screenshots.
