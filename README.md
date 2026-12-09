# Lorewright 0.2.0

A macOS app for writers of long fiction: the manuscript and the world it happens in, in one place. Everything stays on this Mac; the app has no networking code.

## Run it

1. **Installed copy:** `~/Applications/Lorewright.app` (open it from Finder or Spotlight).
2. **Disk image:** `dist/Lorewright-0.2.0.dmg`, drag the app to Applications.
3. **Zip:** `dist/Lorewright-0.2.0.zip` (checksums in `dist/SHA256SUMS`, signed with Ed25519 in `SHA256SUMS.sig`).
4. **From source:** `scripts/build-app.sh` builds `dist/Lorewright.app` (release, ad hoc signature, Hardened Runtime).

The app is not notarized. If macOS refuses to open a downloaded copy, right click the app and choose Open.

Requires macOS 14 or later (built for the host architecture).

## What is in this version

- **Manuscript:** books, chapters and scenes in a binder; TextKit 2 editor with Codex names highlighted (Draft names with a dashed underline); click a name to see its card for the scene's world date; "Add to Codex as Draft" in the editor's context menu; autosave and a snapshot of each scene before its first edit in a session.
- **World date:** one date for the whole app; it follows the scene you write unless you pin it.
- **Codex:** entries with Canon, Draft and To Decide status, aliases, birth and death dates, and facts in time (from a date until a date). The card shows what is true on the world date.
- **Timeline:** lifelines of the people on stage, scenes and events in world order or book order.
- **Guardian:** deterministic continuity rules (not alive on the date, two places at once, travel too fast, age, family relation, changed fact, cause after effect). "It Is on Purpose" keeps a deliberate contradiction out of the report.
- **Import:** Scrivener projects (.scriv), Word, RTF, Markdown and text as a new book. Notes (Markdown, text, Word, PDF) feed the Import Inbox, which proposes names found with Apple's on-device language tools.
- **Export:** manuscript as Word or Markdown, whole project as plain files.
- **Privacy Center:** where the world is stored and which channels exist (all off).

## Files

A world is a folder `Name.lorewright` in `~/Documents/Lorewright`: `world.json` (Codex, facts, events, calendar), `manuscript/*.md` (one scene per file with front matter) and `snapshots/`. You can read and edit them without the app.

## Development

- `swift build` builds the core library, the app and `lw-check`.
- `.build/release/lw-check SampleWorld` runs the Guardian on the sample world and compares it with `SampleWorld/key.json` (exit code 0 on a pass).
- Test launch arguments: `--sample [--fresh]`, `--section codex|timeline|guardian|import|privacy`, `--scene <id>`, `--entity <id>`, `--scan`, `--shot` (window 1440×900).

## Checking a download

```
scripts/verify-release.sh <folder with the zip, SHA256SUMS and SHA256SUMS.sig>
```

It checks the Ed25519 signature against the public key in `docs/release-key.pub`, the SHA-256 of each package, and the code signature with Hardened Runtime. The private signing key stays in `~/.config/lorewright/` on the build Mac and never enters the repository.

## Changelog

See [CHANGELOG.md](CHANGELOG.md).

License: Apache License 2.0, see [LICENSE](LICENSE).
