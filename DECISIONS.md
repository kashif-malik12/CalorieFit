# CalorieFit change log

[Product](PROJECT.md) · [Engineering](AGENTS.md) · [Rules](NOTES.md)

Record the date, what changed, why it changed and how it was verified. Append new entries at the end. Keep raw execution output in History.

## 2026-12-21 | Mobile development baseline

- **Historical marketing/doc `.md` files** removed on `2026-12-21` remain recoverable in Git history.

## 2026-12-22 | AgentHub continuity

Reconnected the checkout on the F drive. Six tasks across four conversations were preserved. The retired local handover and decision placeholders were backed up separately. No app release was made as part of this migration.

## 2026-12-22 | Documentation split

Separated product scope, technical guidance, change history and permanent rules so each can be updated independently. Verified the four files and preserved the previous guides in the migration backup.

## 2026-12-22 | Checked the current build against product copy

Compared the PC manifest, health screen, services and landing page with the older server checkout. The PC code explicitly disables Health Connect sync. The website advertises it. Flagged this for product reconciliation without changing code or public copy. Verified that the marketing workflow is manually triggered in GitHub and that the server schedules a separate dispatcher.
