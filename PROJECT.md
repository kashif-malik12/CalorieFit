# CalorieFit

[Engineering](AGENTS.md) · [Change log](DECISIONS.md) · [Rules](NOTES.md)

CalorieFit is an Android food diary for people who want to log meals, track macros and time fasts without a required account, intrusive ads or a subscription barrier to basic tracking. Diary entries live on the device by default. Local logging must remain useful offline. The product earns repeat use by making the second and subsequent entries quicker and keeping the user in control of their data.

## Daily use

1. Choose targets and add a meal from local foods, a saved recipe, a description or a photo. Review ingredients, quantities and estimates before saving. Barcode lookup and online food searches may need connectivity.
2. Reuse meals, check calories and macros, review fasting history and manually record activity. Recipes can inform shopping lists. A widget or reminder can help users return without opening a new account.
3. Review trends, export a CSV or diary summary and choose whether to create a backup. Keep local restore separate from optional remote transfer.

**Current build (1.10.9+25, 2026-12-25)** — Added parallel photo food scanner (barcode, produce, image labeling), offline Nutrition-Label OCR, optional on-device Personal Visual Memory, offline barcode/USDA lookup caches, Snap-Now/Log-Later photo drafts, and library deduplication. Health Connect note: the PC source still displays a manual activity screen in place of Health Connect synchronization; reconcile the landing page claim with a tested Android release before promoting it.

## Distribution and priorities

Google Play is the primary channel. The [product site](https://caloriefit.tradister.com) and [Pages showcase](https://kashif-malik12.github.io/CalorieFit/) explain meal logging, fasting, privacy and optional online features. Educational articles, short videos and community posts should demonstrate concrete tasks. Keep marketing operations separate from private diary data.

Prioritize reliable offline entry, quick reuse, editable estimates, safe backup and restore, and parity between release claims and device behavior. Evaluate these through fixture tests and voluntary feedback. No paid conversion target or new tracking is assumed.

## Evidence and versions

The product description comes from `docs/index.html`, the product summary on home-web, and the Flutter flows in `lib/screens` and `lib/services`. The package is `com.caloriefit.app`. The Windows checkout at `F:/Dev Projects/CalorieFit` is the development source (currently `1.10.9+25` in `pubspec.yaml` and `version.json`). The older server checkout at `home-web:/home/deploy/projects/caloriefit` is behind `origin/main` and declares `1.10.2+18`. Static output and Google Play releases must be verified separately.
