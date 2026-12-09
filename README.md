# Lorewright 0.20.0

A macOS app for writers of long fiction: the manuscript and the world it happens in, in one place. Everything stays on this Mac. The only requests that can leave it are the update check and the AI Helper when you choose your ChatGPT or Claude plan or an API key; both are off until you turn them on, and a confidential project never leaves this Mac.

## Run it

1. **Installed copy:** `~/Applications/Lorewright.app` (open it from Finder or Spotlight).
2. **Disk image:** `dist/Lorewright-0.20.0.dmg`, drag the app to Applications.
3. **Zip:** `dist/Lorewright-0.20.0.zip` (checksums in `dist/SHA256SUMS`, signed with Ed25519 in `SHA256SUMS.sig`).
4. **From source:** `scripts/build-app.sh` builds `dist/Lorewright.app` (release, ad hoc signature, Hardened Runtime).

The app is not notarized. If macOS refuses to open a downloaded copy, right click the app and choose Open.

Requires macOS 14 or later (built for the host architecture).

## What is in this version

- **Manuscript:** books, chapters and scenes in a binder; TextKit 2 editor with Codex names highlighted (Draft names with a dashed underline); click a name to see its card for the scene's world date; "Add to Codex as Draft" in the editor's context menu; autosave and a snapshot of each scene before its first edit in a session.
- **World date:** one date for the whole app; it follows the scene you write unless you pin it.
- **Codex:** entries with Canon, Draft and To Decide status, aliases, birth and death dates, and facts in time (from a date until a date). The card shows what is true on the world date.
- **Timeline:** lifelines of the people on stage, scenes and events in world order or book order.
- **Atlas:** import your map (PNG, JPEG, TIFF, HEIC, WebP or PDF). The canonical version is locked with its SHA-256 and checked every time the Atlas opens; a change is a new version with a note, and older versions stay. Set the scale, put the places from the Codex on the map (their position becomes their coordinates, so the Guardian measures travel on the map), measure distances in miles and days, and follow a person's journey up to the world date. Maps of 16,000 pixels and more are shown as tiles.
- **Families:** the tree of a house on the world date (ages in the world's calendar, the dead dimmed, the unborn faint), parent links (adopted, born out of wedlock, uncertain, secret, the last shown only in author view), partners from Spouse facts, and personal relations with dates (ally, enemy, mentor, loyal, rival). GEDCOM 5.5.1 import and export for Gramps and other genealogy programs; world dates travel in `_WDATE`.
- **Factions:** a matrix of houses and groups (alliance, peace, tension, war, vassal) that follows the world date, the history of each pair, and the state of the world on that date: who rules what and who no longer exists.
- **Writer's workshop:** the manuscript as a cork board of index cards (drag to reorder, also between chapters) or as an outline with synopses, POV, world date, place and status; comments anchored to the words they are about; typewriter mode; book export as a print PDF (6 × 9 in, A5, or standard manuscript) and as EPUB 3.
- **Guardian:** seven continuity rules (alive, two places, travel, age, relation, changed facts, cause before effect) in the editor's margin while you write, reports per chapter, book or manuscript, “It Is on Purpose” remembered, an AI check of a scene or chapter on request, names found in English and in inflected Polish.
- **Publishing:** a series bible as PDF or EPUB, a static wiki and JSON for game engines, each stopping at a world date if you like; a read-only MCP server so Claude Desktop, the ChatGPT app and Codex can answer questions about your world.
- **Moving in and out:** Shortcuts and Siri actions; import from World Anvil, Campfire and Kanka exports through the Import Inbox; print templates from pocket paperback to the Polish standard page.
- **Atlas in time:** drawn borders, roads and names with world dates, map versions that follow the world date, and import from Azgaar's Fantasy Map Generator.
- **Realms:** the hierarchy of realms on the world date, from Part of and Vassal of relations and who rules a place.
- **Geography (World setup):** continents, seas and oceans, and states as objects of their own (a house can rule a state), with type, rulers over time, capital, terrain, climate, borders shown on both sides and relations from Factions.
- **History (World setup):** the lineage of realms on a time axis and the chronicle of any state, house, place or continent, filtered by kind, type or object; changes of realm (founded, fell, merged, split, conquered, renamed, succeeded) write the relations the realm tree reads, and can be undone.
- **Cartographer (World setup):** a map for every place, from continent to building, placed on the map above it so scale and coordinates pass down; pins with a map of their own open it, a path leads back, and touching regions of two states propose a border.
- **Globe (World setup):** the world as a planet built from the world map, or from the drawn continents when there is no image; turn and zoom from the whole planet to a town, borders, roads and places on the world date, names by distance, and a card that opens the Codex, the map and the history.
- **Family and bonds:** parents, spouses and children set from the person's card or the tree, and bonds outside blood (lovers, sworn siblings, mentors, guardians) drawn on the world date.
- **Import:** Scrivener projects (.scriv), Word, RTF, Markdown and text as a new book. Notes (Markdown, text, Word, PDF) feed the Import Inbox, which proposes names found with Apple's on-device language tools.
- **Export:** manuscript as Word or Markdown, whole project as plain files.
- **Parts, goals and custom fields:** parts inside books, words a day and per scene, your own fields on Codex entries.
- **Calendar (World setup › Time & Calendar):** Real, Lunar, Nordic or your own; leap years, weekdays, hours, named eras without a year 0, a range of years, approximate dates. Changing the calendar converts every date, with a preview and a backup.
- **Search:** full text (FTS5) and search by meaning, both on this Mac.
- **AI Helper** (off until you turn it on): ask about a scene or check it against the Codex with a model on this Mac (Apple Intelligence, Ollama, LM Studio), your ChatGPT or Claude plan through your own signed-in Codex or Claude Code, or an API key (OpenAI, Anthropic, DeepSeek, OpenRouter, Gemini, Groq, Mistral or your own server). Keys stay in the Keychain, you are asked once before anything leaves the Mac, and a confidential project only ever goes to a model on this Mac.
- **Settings** (button at the bottom of the sidebar, or Command-comma): theme, daily goal, updates, the AI Helper, and the Privacy Center with where the world is stored and which channels exist (all off until you turn them on). A sun and moon button next to the world date switches light and dark.

## Files

A world is a folder `Name.lorewright` in `~/Documents/Lorewright`: `world.json` (Codex, facts, events, calendar), `manuscript/*.md` (one scene per file with front matter) and `snapshots/`. You can read and edit them without the app.

## Development

- `swift build` builds the core library, the app and `lw-check`.
- `.build/release/lw-check SampleWorld` checks the sample world (Blood Legacy): the Guardian against `SampleWorld/key.json`, every scene finding anchored in its text, and world integrity (ids, references, dates, maps, comments), then runs the self-tests of the app's features on the fixture `Fixtures/saltmarch-world` (The Saltmarch Cycle). Any world folder works in place of `SampleWorld`. `--no-self-test` leaves the self-tests out, `lw-check` alone runs only them, `--quiet` hides the list of findings. Exit code 0 when everything passed.
- `docs/SAMPLE-WORLD.md` lists what a sample world needs and what `scripts/build-app.sh` ships of it (never `key.json`).
- Test launch arguments: `--sample [--fresh]`, `--section codex|timeline|guardian|import`, `--settings general|privacy`, `--perf-typing N`, `--perf-date N`, `--scene <id>`, `--entity <id>`, `--scan`, `--shot` (window 1440×900).

## Checking a download

```
scripts/verify-release.sh <folder with the zip, SHA256SUMS and SHA256SUMS.sig>
```

It checks the Ed25519 signature against the public key in `docs/release-key.pub`, the SHA-256 of each package, and the code signature with Hardened Runtime. The private signing key stays in `~/.config/lorewright/` on the build Mac and never enters the repository.

## Changelog

See [CHANGELOG.md](CHANGELOG.md).

License: Apache License 2.0, see [LICENSE](LICENSE).
