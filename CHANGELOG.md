# Changelog

All notable changes to Lorewright. Versions follow semantic versioning.

## 0.2.1 (2026-12-09)

### Fixed
- Moving the World date slider no longer shifts the bar left and right: the date badge keeps the width of the longest date and the lock icon a fixed width.

## 0.2.0 (2026-12-09)

First complete MVP build.

### Writing
- Search across the manuscript and the Codex, with backlinks on every entry.
- Paragraph styles (heading, quote, list, author note) and `[[` link suggestions while typing.
- Move, merge and split scenes; scene snapshots with compare and restore.

### Keeping the world safe
- Automatic local backups with rotation (10 newest, one a day for 14 days, one a week for 8 weeks) and restore.
- History of every Codex entry with undo.

### Import Inbox
- Reads notes, Markdown, Word files and PDFs, including scanned PDFs (text recognition on this Mac).
- Proposes entries, facts, relations, other names and dates; finds conflicts with the Codex and lets you keep canon, replace it from a date, or mark it To Decide.
- Proposes facts from your own manuscript, with the scene as the source.
- Edit, merge and decide in bulk; undo a whole import.

### AI on this Mac (off by default)
- Apple Intelligence, Ollama or LM Studio, on this computer only. Any other address is refused.
- Check Scene Against Codex asks about each sentence that names an entry and takes a second look at every flag.
- Preview of exactly what the model reads; answers link to Codex entries; nothing in the Codex changes.
- Confidential projects; a log of every request in the last 30 days in the Privacy Center.

### First run
- A privacy step on first launch; a new world opens on its first scene.
- The sidebar shows Manuscript, Codex and Timeline first; other sections appear when they have something to show, or with View › Show All Sections.
- A four step tour of the sample world (Help › Sample World Tour).

### Release
- Apache License 2.0. Interface strings in a String Catalog. Text contrast at least 4.5:1 in light and dark mode.
- Zip and disk image with SHA-256 checksums signed with Ed25519; `scripts/verify-release.sh` checks them. Hardened Runtime.
- Updates from GitHub, off until you turn them on in the Privacy Center (also Lorewright › Check for Updates…). An update is installed only when its checksum and Framewright's Ed25519 signature match; worlds and settings are kept.

## 0.1.0 (2026-12-08)

First runnable build: manuscript editor with mentions, Codex with dated facts, Timeline, Guardian, sample world.
