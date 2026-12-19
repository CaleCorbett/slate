# Changelog

All notable changes to **Slate** are documented in this file.

The format follows [Semantic Versioning](https://semver.org/). Prior to `2.0.0`, releases were not tagged; `2.0.0` consolidates the feature wave (PRs #33–#45), security/storage hardening waves (PRs #51–#59), and the workflow expansion shipped through December 2026.

## [2.1.0] - 2026-12-19 (Build 66)

### Added
- **6 new AI workflow actions** powered by your configured provider (Anthropic, OpenAI, Grok, or Ollama):
  - **Draft Email with AI…** (`TaskRowView`) — pre-fills `mailto:` subject and body from task title and meeting notes.
  - **Polish & Auto-Tag (AI)** (`TaskRowView`) — tightens vague titles/notes, applies lowercase `#tags`, and preserves trailing `Source:` hyperlinks.
  - **Split Brain Dump with AI** (`ImportTasksSheet`) — parses rambling notes into structured tasks with list assignment and `#tags`.
  - **AI Daily Summary** (`EndOfDayWrapUpView`) — generates a concise executive end-of-day standup narrative ready to copy.
  - **AI Time-Block on Calendar** (`TaskRowView`) — estimates duration (`15`/`30`/`45`/`60`/`90m`) and books the next open calendar slot.
  - **AI Triage** (`StaleReviewSheet`) — recommends `KEEP`, `BREAKDOWN`, or `DROP` with a short rationale for 30-day-old `Someday` items.

## [2.0.2] - 2026-12-19 (Build 65)

### Improved
- **Clean source attribution in task notes (`SourceNoteFormatter`)**: automatically strips verbose Plaud recording IDs, transcript prefixes, and `Meeting Recordings row: Untitled.` boilerplate from the top of task notes and appends a compact, hyperlinked `Source: [Plaud · 67:04](https://web.plaud.ai/file/...)` line (plus Notion/generic `From <Source>` URL support).
- **Friendly clickable source pills** in expanded task rows display summarized labels (e.g., `Plaud · 67:04 ↗`) with full URL tooltips.
- Runs idempotently on existing notes at startup and on incoming Notion syncs.

## [2.0.1] - 2026-12-19 (Build 64)

### Security
- **Enabled full macOS App Sandbox** (direct distribution profile) in `App-Entitlements.plist` with least-privilege entitlements: outbound network client (Notion/AI), loopback network server (Agent Bridge), user-selected file read/write (backup restore/import/export), Calendars, Reminders, and Apple Events (with `NSAppleEventsUsageDescription`).
- Isolated storage is now OS-enforced inside `~/Library/Containers/com.cale.Slate/Data/Library/Application Support/Slate/`.
- Skipped legacy unsandboxed `default.store` migration when running inside the App Sandbox.

## [2.0.0] - 2026-12-19 (Build 63)

### Added
- **Snooze / "Resurface On" dates** (`snoozedUntil`, automatic resurfacing, context menu presets, filter-bar snoozed pill).
- **End-of-Day Wrap-Up Ritual** (`EndOfDayWrapUpView`): review completed items, snooze/move leftovers, copy Markdown summary, and archive completed tasks.
- **"Waiting On" follow-ups** integrated with one-click email compose (`Create Email & Follow Up in 3d…`).
- **Inline search & lightweight `#tags`** extracted from titles/notes plus explicit tag normalization and clickable filter chips.
- **Full keyboard-first triage**: added `x` (complete/reopen), `e` (edit), `s` (snooze to tomorrow 9 AM), and `/` (toggle filter bar).
- **Notion sync status & conflict resolution UI**: header sync/error/conflict pill and *Keep Slate* / *Keep Notion* popover for dual-side edits.
- **Selective backup restore (diff preview)**: *Compare…* sheet (`BackupDiffSheet`) showing missing and modified tasks vs. a snapshot with per-item checkboxes.
- **Calendar time-blocking**: find the next open slot and create a 30-minute Calendar event directly from a task.
- **WidgetKit snapshot bridge & scaffold**: atomic `0600` `today-widget.json` export plus `Widgets/SlateWidget.swift`.
- **Two-way Notion sync** (`NotionSyncService`) with Keychain-stored API token.
- **Periodic local backups & in-app restore** (`BackupService`) with retention pruning and automatic pre-restore safety snapshots.
- **One-click email compose** (`EmailComposeService`) from email-related tasks.
- **Menu bar snoozed-count indicator** alongside inline quick-add.

### Security & Reliability
- Isolated SwiftData store at `~/Library/Application Support/Slate/Slate.store` (never shares `default.store`), preserving WAL/SHM on recovery and warning on in-memory fallback (#51).
- Hardened `AgentBridgeService` HTTP parser, DoS/concurrency limits, read timeouts, field-length bounds, recurrence allowlist, `0700` directory permissions, and auth/Origin/Host CSRF gates (#52, `2b2db14`).
- Eliminated AppleScript interpolation and `AIService` range crash (#53).
- Fixed task lifecycle data loss across Archive/Undo/AutoMove/Reminders/Importer/AI Day Planning (#54).
- Hardened CLI/MCP/Shortcuts task completion, URL encoding, and `slate://` validation (#55, #58).
- Framed AI prompts, hardened Mail/browser URL capture, bounded Services input, and sanitized CLI output (#59).
- Bounded JSON/text importer file size, task counts, and field lengths; pre-compiled `QuickAddParser` regexes (`2b2db14`).

### Earlier Milestones (PRs #33–#45)
- macOS Focus Filters (#45), Calendar Peek (#44), sub-checklists (#43), task focus timer (#42), `⌘K` Command Palette (#41), Apple Reminders/Things importer (#40), App Intents & Shortcuts (#39), macOS Services menu (#38), frontmost-app quick-add autofill (#37), Someday stale decay (#36), natural-language recurring tasks (#35), daily rollover (#34), and Today cleared celebration (#33).
