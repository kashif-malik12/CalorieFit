# CalorieFit engineering guide

Read [permanent rules](NOTES.md) first, then [product scope](PROJECT.md) and the latest [changes](DECISIONS.md). Preserve manual notes. Update product and engineering guides on request.

## What runs locally

Start with the PC checkout. `lib/main.dart` opens the screens. `lib/data/db.dart` uses SQLite for diary data. `ai_nutrition_estimator.dart` uses local ingredient heuristics. `food_vision_service.dart` uses ML Kit and native image classification support. Check editable quantities before persistence. `barcode_service.dart` and `open_food_facts_service.dart` call Open Food Facts. In `backup_sync_service.dart` distinguish JSON export and restore from `syncWithCloud`.

`lib/screens/health_hub_screen.dart` and the main menu open `health_sync_screen.dart`. This build explicitly disables Health Connect sync. `lib/services/health_sync_service.dart` calculates step estimates. `health_export_service.dart` exports summaries. Neither establishes working Android sync.

Use synthetic entries to test offline add and reuse, unknown barcode, corrected photo estimate, fasting across midnight, export and restore. Check permissions and transfer behavior on an actual release candidate before advertising integrations. The older server source and `/var/www/caloriefit_web` serve different roles.

## Tech Stack & Codebase Map
- **Mobile Framework:** Flutter (`F:\flutter\bin`) + native Android Kotlin (`android/app/src/main/kotlin/com/caloriefit/app/`).
- **Local Data & Health:** SQLite (`sqflite`, plus `sqflite_sw.js` & `sqlite3.wasm` for web), manual activity and step entry in the current PC build.
- **Vision / On-Device ML (Local Dec 2026 work):**
  - `android/app/src/main/kotlin/com/caloriefit/app/ProduceClassifier.kt` + `android/app/src/main/assets/`
  - `scripts/vision/` (local training/export scripts; `output/vision/venv/` is an untracked Python venv — leave third-party package licenses untouched)
- **Key Source Directories:**
  - `lib/data/` — Local DB (`db.dart`), models (`models.dart`).
  - `lib/screens/` — Food scanner, AI meal estimator, barcode scanner, fasting, analytics, health hub/sync, onboarding wizard, reports, backup sync dialog.
  - `lib/services/` — `food_vision_service.dart`, `ai_nutrition_estimator.dart`, `barcode_service.dart`, `food_search.dart`, `health_sync_service.dart`, `backup_sync_service.dart`, `report_service.dart`, `app_update_service.dart`, `app_localization.dart`.
  - `lib/settings/`, `lib/widgets/` — Target settings, modern dashboard & meal cards.
  - `marketing/` — Synced from `home-web` on `2026-12-21`: `campaign.php`, `compose.campaign.yaml`, `daily_email_dispatcher.py`, `send_direct_action_email.py` (kept newer local version), `.gitignore`.
  - `docs/` — Static GitHub Pages HTML (`index.html`, `creator.html`, `hub/index.html`, `articles/`, `videos/`).
  - `test/` — Flutter unit/widget tests (`new_features_test.dart`).

## Build, Test & CI/CD
```powershell
Set-Location 'F:\Dev Projects\CalorieFit'
flutter pub get
flutter test
flutter build appbundle --release
```
- **GitHub Actions (`.github/workflows/`):**
  - `ci.yml` — Runs `flutter test` on push/PR to `main`.
  - `deploy_playstore.yml` — Releases to Google Play on `v*` tag / manual dispatch (uses GitHub Secret `PLAY_STORE_JSON_KEY`).
  - `daily_marketing.yml` is a manual GitHub workflow. The separate home-web cron runs `marketing/daily_email_dispatcher.py --next` at 09:00 server time. Do not run it during a local test. Check `update-play-listing.yml` for listing changes.
- **Android Release Signing (Windows only):** `F:\Dev Projects\zRelease Keys\CalorieFit\` (`upload-keystore.jks`, `key.properties`) and `F:\Dev Projects\zRelease Keys\allonssy-play-publisher.json`. Never commit or push keystores.
- **Local Env File (untracked):** `F:\Dev Projects\CalorieFit\env\dart_defines.local.json` (`USDA_API_KEY`).

- Preserved non-doc `.md` files: `.agenthub/` (AgentHub internal memory), `output/vision/venv/` (Python package licenses), `ios/Runner/Assets.xcassets/LaunchImage.imageset/README.md` (Apple template placeholder).
- Backups on `home-web`: daily `02:45 UTC` `bundle_full_vps_backup.sh` → `mega:VPS_Backups/` (30-day retention). CalorieFit is **not** in `backup_to_github_vault.sh`.
- **Security Audit (`$0` tokens, read-only):** Run **`F:\Dev Projects\Run Security Audit.bat`** (calls `F:\Dev Projects\Automation n8n\scripts\run-all-security-audits.ps1`; daily task **`SecurityAudit-Daily-Quick`** at `08:30`; report at `F:\Dev Projects\Automation n8n\reports\security-summary-latest.html`).
