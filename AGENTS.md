# CalorieFit (`com.caloriefit.app`) — Single Source of Truth (`AGENTS.md`)

> **STRICT RULE FOR ALL AI MODELS (Antigravity, Codex, Claude, Gemini, etc.):**
> - **Use ONLY `AGENTS.md`** for all project instructions, architecture, plans, notes, and updates.
> - **Do NOT create any new `.md` files** in this repository (`NOTES.md` is only the pointer to this file).
> - **Local-first workflow:** Develop and test locally in `F:\Dev Projects\CalorieFit\`. Mainly a mobile app; do not modify `home-web` directly.

**Last updated:** `2026-12-21` · **Local root:** `F:\Dev Projects\CalorieFit\` · **GitHub:** `https://github.com/kashif-malik12/CalorieFit.git` (`main`) · **Status:** **Local Dev (Android App Primary)**

---

## 1. Project Overview
- **App Name:** **CalorieFit** (Android bundle: `com.caloriefit.app`)
- **Concept:** Offline-first, zero-tracker, privacy-focused calorie & Health Connect tracking app with AI meal/vision scanning, barcode lookup, fasting timer, analytics, and backup/sync.
- **Platforms:** Android (Google Play, 7 localized languages; current local line past `1.10.7 (23)`), plus static web/GitHub Pages showcase (`https://caloriefit.tradister.com`, `https://kashif-malik12.github.io/CalorieFit/`).
- **Primary Environment:** Developed locally on Windows (`F:\Dev Projects\CalorieFit\`). `home-web:/home/deploy/projects/caloriefit/` hosts static web output (`/var/www/caloriefit_web`) and the marketing campaign switch (`marketing/campaign.php`, `marketing/compose.campaign.yaml`).

---

## 2. Tech Stack & Codebase Map
- **Mobile Framework:** Flutter (`F:\flutter\bin`) + native Android Kotlin (`android/app/src/main/kotlin/com/caloriefit/app/`).
- **Local Data & Health:** SQLite (`sqflite`, plus `sqflite_sw.js` & `sqlite3.wasm` for web), Android Health Connect integration.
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

---

## 3. Build, Test & CI/CD
```powershell
Set-Location 'F:\Dev Projects\CalorieFit'
flutter pub get
flutter test
flutter build appbundle --release
```
- **GitHub Actions (`.github/workflows/`):**
  - `ci.yml` — Runs `flutter test` on push/PR to `main`.
  - `deploy_playstore.yml` — Releases to Google Play on `v*` tag / manual dispatch (uses GitHub Secret `PLAY_STORE_JSON_KEY`).
  - `daily_marketing.yml` — `09:00 UTC` daily marketing asset generation & Resend email dispatch (`RESEND_API_KEY` secret; auto-commits updated `docs/videos/*.mp4` to `origin/main` — **always `git pull --rebase` before pushing**).
- **Android Release Signing (Windows only):** `F:\Dev Projects\zRelease Keys\CalorieFit\` (`upload-keystore.jks`, `key.properties`) and `F:\Dev Projects\zRelease Keys\allonssy-play-publisher.json`. Never commit or push keystores.
- **Local Env File (untracked):** `F:\Dev Projects\CalorieFit\env\dart_defines.local.json` (`USDA_API_KEY`).

---

## 4. Secrets Zero-Leakage Policy & Notes
- Zero hardcoded API keys (`RESEND_API_KEY`, `USDA_API_KEY`, Play service account JSON, signing passwords) or `.env`/`.jks` files in Git.
- Always audit `git status` and `git diff --staged` before committing or pushing.
- **Historical marketing/doc `.md` files** removed on `2026-12-21` remain recoverable in Git history.
- Preserved non-doc `.md` files: `.agenthub/` (AgentHub internal memory), `output/vision/venv/` (Python package licenses), `ios/Runner/Assets.xcassets/LaunchImage.imageset/README.md` (Apple template placeholder).
- Backups on `home-web`: daily `02:45 UTC` `bundle_full_vps_backup.sh` → `mega:VPS_Backups/` (30-day retention). CalorieFit is **not** in `backup_to_github_vault.sh`.
