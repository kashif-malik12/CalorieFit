# CalorieFit permanent rules

[Product](PROJECT.md) · [Engineering](AGENTS.md) · [Change log](DECISIONS.md)

> **LOCKED — OWNER-ONLY FILE:** Do NOT edit, modify, overwrite, delete, or reformat this file unless the owner explicitly instructs you to change it with specific instructions, or the owner edits it manually. Agents may read this file and propose changes in chat only.

- Keep local diary entry available without an account or network. Explain which optional features transfer data before enabling them.
- Estimates must be reviewable. Match scanner and Health Connect claims to demonstrated behavior in the named build. Never use diary data as marketing material.

- Work locally on the Android app first. Do not change the live marketing host directly.
- Keep Health Connect data and food logs private. Preserve offline operation and the zero-tracker design.
- Keep signing material outside the checkout. Verify Flutter tests and affected platforms before releasing.

## Working agreements

- Keep credentials, private records, access tokens and raw logs out of project documents and commits. Review the diff before sharing changes.
- Preserve unrelated work. Obtain approval before publishing, deploying or running external actions.
- Use `DECISIONS.md` for dated changes, their rationale and verification. Keep task conversations in History.

## Hosting Lock (VM-Only)
- **The CalorieFit web host (`caloriefit.tradister.com`) is hosted on the VM (`web-hosting-01` / `home-web`) and stays on the VM.** Do NOT migrate, move, or redeploy it to another host or cloud platform unless the owner gives explicit, specific instructions. (The Android app source is developed locally in `F:\Dev Projects\CalorieFit\`.)

## Secrets & Keys (Strictly Private)
- Never expose, publish, hardcode, paste, log, or commit any API key (`RESEND_API_KEY`, `USDA_API_KEY`), Play service account JSON, signing passwords, tokens, private keys, `.env`, or `.jks` files anywhere public (Git repos, public web roots, docs, issues, screenshots, prompts, or chat).
- Keep all secrets and keys strictly private in local/VM-only environment files or encrypted vaults excluded via `.gitignore`.
- **Leak incident rule:** If a secret or key is ever exposed (in Git, logs, screenshots, or chat), treat it as compromised — stop, notify the owner, revoke/rotate it immediately, and purge it.
- Always audit `git status` and `git diff --staged` before committing or pushing.

## Operational Guardrails
- **No destructive actions without approval:** Do NOT run `rm -rf`, `git reset --hard`, `git clean`, `docker system prune`, drop databases, overwrite `.env`, or wipe live web roots without explicit owner confirmation.
- **Backup before risky changes:** Take and verify a backup before database migrations, schema edits, bulk updates/deletes, or container/service rebuilds.
- **Network & port lock:** Keep internal apps, APIs, and databases bound to `127.0.0.1` or Tailscale only. Never bind to `0.0.0.0` or open public firewall ports without explicit owner approval.
- **Separate approvals:** Editing code does **not** authorize committing, pushing, deploying, sending emails, posting publicly, submitting forms/tenders, or changing billing. Obtain explicit approval for each action and scope.
- **Public vs. private data:** Never put real user, Health Connect, diary, customer, PII, or personal financial data in demos, test fixtures, screenshots, or public marketing.
- **Doc sprawl lock:** Keep only the 4 canonical root docs (`AGENTS.md`, `NOTES.md`, `PROJECT.md`, `DECISIONS.md`). Local Windows checkout (`F:\Dev Projects\CalorieFit\`) is canonical for Android app work; do NOT create extra `.md` files or overwrite a newer copy with an older one.

## Strict 4-File Documentation Lock (NO NEW `.md` FILES)
- **ONLY these 4 `.md` files are allowed in this project:** `AGENTS.md`, `NOTES.md`, `PROJECT.md`, and `DECISIONS.md`.
- **Do NOT create ANY new `.md` file** (no `TODO.md`, `PLAN.md`, `SUMMARY.md`, `REPORT.md`, `CHECKLIST.md`, etc.) anywhere in the repo unless the owner explicitly orders a specific new file by name. Merge all checklists, plans, notes, and summaries into the existing 4 files (`PROJECT.md` for scope/to-dos, `DECISIONS.md` for changelog, `AGENTS.md` for engineering guide; `NOTES.md` stays owner-locked).

## QA & Handover (Local n8n Automation Server)
- **Where possible, use the local `n8n` automation server (`Automation-01` / `automation-01`, `127.0.0.1:5678`, backed by local Ollama on `ai-server-01`) to run token-free QA tests before handover.**
- Prefer automated local `n8n` workflows (zero cloud LLM tokens) for repeatable end-to-end, regression, and API-contract checks before reporting work as ready for handover.

## AI CLI Configs, PATs & Client Key Defaults (Mandatory — 2026-12-28)
- **Never commit AI CLI / MCP config files** (`.gemini/settings.json`, `.claude/settings.local.json`, `.cursor/mcp.json`, `.codex/config.toml`, `mcp.json`, `.mcp.json`) — always keep them in `.gitignore`.
- **Never commit personal access tokens (PATs)** in source or configs (Supabase `sbp_*`, GitHub `ghp_*`/`github_pat_*`, Vercel `vcp_*`/`vercel_*`, Cloudflare `cfut_*`, Resend `re_*`, OpenAI/Anthropic `sk-*`, Stripe `sk_live_*`/`whsec_*`).
- **No hardcoded `AIza...` key `defaultValue` fallbacks** in client source code (e.g., Dart `String.fromEnvironment(..., defaultValue: '')`); inject client keys at build time via `--dart-define` / `.env.local` and keep every GCP API key restricted by app/referrer/IP and minimal API targets.
- **If a PAT or secret is ever committed:** revoke/rotate it immediately at the provider first, remove it with `git rm --cached`, add it to `.gitignore`, and verify with `F:\Dev Projects\Run Security Audit.bat`.
