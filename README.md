# Lorewright 0.22.1

A macOS app for writers of long fiction: the manuscript and the world it happens in, in one place. Everything stays on this Mac. The only things that can leave it are the update check, the AI Helper when you choose your ChatGPT or Claude plan or an API key, and tasks and writing sessions in Reminders and Calendar when those use iCloud; all are off until you turn them on, and a confidential project never leaves this Mac.

[![Lorewright 0.20, a tour of every step: watch the film on YouTube](docs/screenshots/readme/tutorial-film.jpg)](https://youtu.be/YfrFse4iKnk)

**[Download the latest release](https://github.com/framewright-hub/lorewright/releases/latest)** · [Watch the tour (3 min 20 s)](https://youtu.be/YfrFse4iKnk) · [Case study](https://framewright.cloud/case-studies/lorewright?utm_source=github&utm_medium=referral&utm_campaign=lorewright-2026-12&utm_content=readme) · [The research behind it](https://framewright.cloud/blog/what-novelists-need-from-a-writing-app?utm_source=github&utm_medium=referral&utm_campaign=lorewright-2026-12&utm_content=readme)

Free and open source under the Apache 2.0 licence. No account, no subscription, no limit on words or entries.

## What it solves

Every long story reaches the same moment: how old is he now, what colour were his eyes in chapter one, who ruled this city that year, and could he really have ridden here in three days? The answers usually sit in several programs. The table shows the problems writers describe, how they are usually handled, and what Lorewright does.

| The problem | How it is usually handled | In Lorewright |
|---|---|---|
| The story lives in three programs and a spreadsheet | A manuscript editor (for example Scrivener), a world wiki (for example World Anvil, Campfire or Kanka) and a timeline tool (for example Aeon Timeline), kept in step by hand | One app. Books, chapters and scenes, the Codex, the timeline and the maps share one world date |
| Continuity is checked by hand | Sheets of traits and tables of chapters with dates. A world wiki stores facts and links, but does not read the manuscript against them | The Guardian reads every scene against the Codex and the calendar, by rules, and marks the line in the editor's margin |
| Ages and dates need arithmetic | A spreadsheet. A made up calendar with its own months makes the sums harder | The world's calendar counts days: real, lunar, Nordic or your own. Ages and travel times follow from it |
| A fact changes during the story | One sheet per character, edited over, or a note per book | Facts in time: each fact holds from a date until a date, and a card shows what is true on the date of the scene |
| A series has one world, but one project per book | A series bible in a separate project, copied instead of linked | One world holds every book. A series bible exports as PDF or EPUB and can stop at a world date |
| The world sits on someone else's server | A cloud subscription, with caps on the free plan. World Anvil's free plan allows 2 worlds and 10,000 manuscript words; Campfire's free plan stops at 25,000 words, 10 characters and 2 maps | A world is a folder of plain files on your Mac. Free, with no caps |
| The map changes without anyone deciding it | Image files with a version in the name | The canonical map is locked with its SHA-256. A change is a new version with a note. Borders, roads and names carry world dates |
| Travel takes as long as the plot needs | A table of distances next to the map, if anyone keeps one | Places sit on the map to scale. The Atlas measures a journey in miles and days, and the Guardian flags travel that is too fast |
| Years of notes and a draft are somewhere else | Retyping, or copy and paste | Import a Scrivener project, Word, RTF, Markdown or text as a book. Notes, and exports from World Anvil, Campfire and Kanka, go through the Import Inbox. Nothing enters the Codex until you accept it |
| AI near an unpublished manuscript | Often a cloud service by default | The check works by rules on the Mac. The AI Helper is off until you turn it on, can use a model on the Mac, and a confidential project never leaves it |
| Starting a first novel | A trial that ends, or a free plan that stops partway through the draft | A new world opens on its first scene. A sample world with a short tour shows every part in use |

Each tool named above is good at its own job; the table is about the gaps between them. The names belong to their owners, and Framewright is not affiliated with them. Vendor figures were read on the vendors' pricing pages on 10 December 2026: [World Anvil](https://www.worldanvil.com/pricing), [Campfire](https://campfirewriting.com/pricing).

## Workshop in 0.22

Press **Option-Command-B** to focus the section bar. Use the arrow keys to change sections and Tab to return to the content. The bar hides first as you narrow the window.

In Manuscript, press **Option-Command-I** to show or hide the inspector. Click a shield in the margin to see the Guardian finding alongside the scene date and cast. Click the finding to return to the marked words. The Scene and AI Helper tabs share the same space.

Click the world name to switch worlds or move a world to the Trash. Click the date in the toolbar to open the date slider.

## Screenshots

The screens show Blood Legacy, the made up sample world that ships with the app.

| | |
|---|---|
| ![The manuscript editor: the binder of chapters, the text with Codex names highlighted, an age mismatch in the text and the Guardian inspector](docs/screenshots/readme/01-manuscript.jpg) | ![The Cork Board: the scenes of a book as index cards with synopsis, world date and status](docs/screenshots/readme/02-cork-board.jpg) |
| **Manuscript.** Names from the Codex light up. The Guardian's note sits in the margin while you write. | **Cork Board.** The same scenes as index cards you can drag, also between chapters. |
| ![A Codex entry for a city with three facts in time saying which house ruled it from which date until which date, and the scenes where it appears](docs/screenshots/readme/03-codex.jpg) | ![The Timeline: a chart of characters, a dated list and details of the selected scene](docs/screenshots/readme/04-timeline.jpg) |
| **Codex.** Facts hold from a date until a date. The card answers for the world date. | **Timeline.** Select a point or a row to see the scene details. |
| ![Family trees in Blood Legacy, with dates and a legend for family ties](docs/screenshots/readme/05-families.jpg) | ![The globe showing Tharn, the oceans and named places in Blood Legacy](docs/screenshots/readme/06-globe.jpg) |
| **Families.** The tree follows the world date: the dead dimmed, the unborn faint. | **Globe.** From the whole planet down to a town, drawn for the world date. |
| ![The Guardian report: 18 findings to look at, 1 on purpose, 62 scenes checked, listed by rule](docs/screenshots/readme/07-guardian.jpg) | ![The Import Inbox: two conflicts with canon and five new names proposed from a notes file](docs/screenshots/readme/08-import-inbox.jpg) |
| **Guardian.** A report for a chapter, a book or the whole manuscript. | **Import Inbox.** Proposals from your notes. Nothing reaches the Codex until you decide. |
| ![Dashboard with Continue Writing and the seven tiles for Blood Legacy](docs/screenshots/readme/09-dashboard.jpg) | ![Tasks grouped by due date in Blood Legacy](docs/screenshots/readme/10-tasks.jpg) |
| **Dashboard.** Press Return to continue writing. | **Tasks.** Follow a task back to its scene or comment. |

## Run it

Download the zip or the disk image from the [latest release](https://github.com/framewright-hub/lorewright/releases/latest), or build from source:

1. **Installed copy:** `~/Applications/Lorewright.app` (open it from Finder or Spotlight).
2. **Disk image:** `dist/Lorewright-0.22.1.dmg`, drag the app to Applications.
3. **Zip:** `dist/Lorewright-0.22.1.zip` (checksums in `dist/SHA256SUMS`, signed with Ed25519 in `SHA256SUMS.sig`).
4. **From source:** `scripts/build-app.sh` builds `dist/Lorewright.app` (release, ad hoc signature, Hardened Runtime).

The app is not notarized. If macOS refuses to open a downloaded copy, right click the app and choose Open.

Requires macOS 14 or later (built for the host architecture).

## What is in this version

### Write

- **Dashboard:** the start screen of a world. Today's words against the daily goal and the writing streak, where the story stands (world date, book, chapter, scene, one click to continue), what needs you (Guardian findings by rule, the Import Inbox, open comments), the next tasks, the week with tasks and writing sessions, each book's words against its goal chapter by chapter, and the scenes changed last. Settings › General chooses whether a world opens on the Dashboard or on the last section.
- **Tasks:** a to-do list for the world, grouped like Reminders (overdue, today, upcoming, someday, done). Quick add reads “Revise Sablemouth tomorrow 9am #revise !high”. A task can link to a scene, chapter, book, Codex entry, Guardian finding, the Import Inbox or a comment, and closes by itself when the finding is gone, the Inbox is empty, the comment is resolved or a chapter reaches its word goal. Add Task is in the menu of a scene and a Codex entry, on Guardian findings and on comments, and as a Shortcuts action.
- **Reminders and Calendar** (off until you turn them on in the Privacy Center, never for a confidential world): each world's tasks in a Reminders list of their own, kept in step both ways, so a task ticked off on the iPhone is done in Lorewright too; writing sessions and milestones in a calendar named Lorewright, with today's word count written into a finished session; other calendars shown as Busy on the Dashboard if you allow it.
- **Manuscript:** books, chapters and scenes in a binder; TextKit 2 editor with Codex names highlighted (Draft names with a dashed underline); click a name to see its card for the scene's world date; "Add to Codex as Draft" in the editor's context menu; autosave and a snapshot of each scene before its first edit in a session.
- **Writer's workshop:** the manuscript as a cork board of index cards (drag to reorder, also between chapters) or as an outline with synopses, POV, world date, place and status; comments anchored to the words they are about; typewriter mode; book export as a print PDF (6 × 9 in, A5, or standard manuscript) and as EPUB 3.
- **Parts, goals and custom fields:** parts inside books, words a day and per scene, your own fields on Codex entries.
- **Search:** full text (FTS5) and search by meaning, both on this Mac.

### The world

- **World date:** one date for the whole app; it follows the scene you write unless you pin it.
- **Codex:** entries with Canon, Draft and To Decide status, aliases, birth and death dates, and facts in time (from a date until a date). The card shows what is true on the world date.
- **Timeline:** select a point on the chart or a row in the list to inspect a scene or event. Filter by book and switch between world order and book order.
- **Families:** the tree of a house on the world date (ages in the world's calendar, the dead dimmed, the unborn faint), parent links (adopted, born out of wedlock, uncertain, secret, the last shown only in author view), partners from Spouse facts, and personal relations with dates (ally, enemy, mentor, loyal, rival). GEDCOM 5.5.1 import and export for Gramps and other genealogy programs; world dates travel in `_WDATE`.
- **Family and bonds:** parents, spouses and children set from the person's card or the tree, and bonds outside blood (lovers, sworn siblings, mentors, guardians) drawn on the world date.
- **Factions:** a matrix of houses and groups (alliance, peace, tension, war, vassal) that follows the world date, the history of each pair, and the state of the world on that date: who rules what and who no longer exists.
- **Realms:** the hierarchy of realms on the world date, from Part of and Vassal of relations and who rules a place.
- **Atlas:** import your map (PNG, JPEG, TIFF, HEIC, WebP or PDF). The canonical version is locked with its SHA-256 and checked every time the Atlas opens; a change is a new version with a note, and older versions stay. Set the scale, put the places from the Codex on the map (their position becomes their coordinates, so the Guardian measures travel on the map), measure distances in miles and days, and follow a person's journey up to the world date. Maps of 16,000 pixels and more are shown as tiles.
- **Atlas in time:** drawn borders, roads and names with world dates, map versions that follow the world date, and import from Azgaar's Fantasy Map Generator.

### World setup

- **Calendar (World setup › Time & Calendar):** Real, Lunar, Nordic or your own; leap years, weekdays, hours, named eras without a year 0, a range of years, approximate dates. Changing the calendar converts every date, with a preview and a backup.
- **Geography:** continents, seas and oceans, and states as objects of their own (a house can rule a state), with type, rulers over time, capital, terrain, climate, borders shown on both sides and relations from Factions.
- **History:** the lineage of realms on a time axis and the chronicle of any state, house, place or continent, filtered by kind, type or object; changes of realm (founded, fell, merged, split, conquered, renamed, succeeded) write the relations the realm tree reads, and can be undone.
- **Cartographer:** a map for every place, from continent to building, placed on the map above it so scale and coordinates pass down; pins with a map of their own open it, a path leads back, and touching regions of two states propose a border.
- **Globe** combines the maps you place in Cartographer. Start with a world image or choose **Create World Grid**. Set **Part of** for each place, then use **Place on Parent Map** to mark its position and width. A child map can add islands even where its parent shows open water. Transparent images keep their cutouts. Use **Land for Globe** to correct a coastline. Choose **Show on Globe**, then scroll or pinch over a place to move from continent to country, region and town. **Zoom to Map** jumps to a placed map.

### Check

- **Guardian:** continuity rules in the editor's margin while you write and in reports per chapter, book or manuscript. The rules: not alive on this date, in two places at once, travel too fast, age does not match, family relation does not match, fact has changed, event before its cause, family dates do not fit, date outside the world's range, geography does not fit, history does not fit, map of a place does not fit. “It Is on Purpose” is remembered; an AI check of a scene or chapter is there on request; names are found in English and in inflected Polish.

### Bring in and take out

- **Import:** Scrivener projects (.scriv), Word, RTF, Markdown and text as a new book. Notes (Markdown, text, Word, PDF) feed the Import Inbox, which proposes names found with Apple's on-device language tools.
- **Moving in and out:** Shortcuts and Siri actions; import from World Anvil, Campfire and Kanka exports through the Import Inbox; print templates from pocket paperback to the Polish standard page.
- **Export:** manuscript as Word or Markdown, whole project as plain files.
- **Publishing:** a series bible as PDF or EPUB, a static wiki and JSON for game engines, each stopping at a world date if you like; a read-only MCP server so Claude Desktop, the ChatGPT app and Codex can answer questions about your world.

### Private by default

- **AI Helper** (off until you turn it on): ask about a scene or check it against the Codex with a model on this Mac (Apple Intelligence, Ollama, LM Studio), your ChatGPT or Claude plan through your own signed-in Codex or Claude Code, or an API key (OpenAI, Anthropic, DeepSeek, OpenRouter, Gemini, Groq, Mistral or your own server). Keys stay in the Keychain, you are asked once before anything leaves the Mac, and a confidential project only ever goes to a model on this Mac.
- **Settings** (button at the bottom of the sidebar, or Command-comma): theme, daily goal, updates, the AI Helper, and the Privacy Center with where the world is stored and which channels exist (all off until you turn them on). A sun and moon button at the bottom of the section bar switches light and dark.
- **Reminders and Calendar:** what goes there is the titles, notes and dates of the tasks you write, session times, milestones and, if you allow it, a word count; never scene text, Codex entries or maps. With an On My Mac account nothing leaves the Mac. The app is signed ad hoc, so macOS asks for access again after each update.

## What it does not do

- It runs only on a Mac, and the interface is in English. There is no Windows, phone or tablet version.
- It is for one writer on one computer. There is no shared editing and no sync service for the world itself; only tasks and writing sessions can go to Reminders and Calendar.
- The Guardian knows its rules and the facts in your Codex, and nothing more. It does not understand plot, and a fact that was never written down cannot be checked.
- The print PDF and the EPUB are clean and readable. They have not been tested against the requirements of every store or printer.
- Imports were checked on test projects, not on every real one, so keep your original files.
- It has no plot templates and no writing lessons.

## Files

A world is a folder `Name.lorewright` in `~/Documents/Lorewright`: `world.json` (Codex, facts, events, calendar), `manuscript/*.md` (one scene per file with front matter), `tasks.json`, `comments.json` and `snapshots/`. You can read and edit them without the app.

## Development

- `swift build` builds the core library, the app and `lw-check`.
- `.build/release/lw-check SampleWorld` checks the sample world (Blood Legacy): the Guardian against `SampleWorld/key.json`, every scene finding anchored in its text, and world integrity (ids, references, dates, maps, comments), then runs the self-tests of the app's features on the fixture `Fixtures/saltmarch-world` (The Saltmarch Cycle). Any world folder works in place of `SampleWorld`. `--no-self-test` leaves the self-tests out, `lw-check` alone runs only them, `--quiet` hides the list of findings. Exit code 0 when everything passed.
- `docs/SAMPLE-WORLD.md` lists what a sample world needs and what `scripts/build-app.sh` ships of it (never `key.json`).
- Test launch arguments: `--sample [--fresh]`, `--section codex|timeline|guardian|import`, `--settings general|privacy`, `--perf-typing N`, `--perf-date N`, `--scene <id>`, `--entity <id>`, `--scan`, `--shot` (window 1440×900; `--shot-width N` for another width), `--inspector scene|guardian|ai`, `--timeline-book N`, debug builds only: `--background` (no Dock icon, window parked past the screen edge, never takes the keyboard), `--state-log <file>` (one line per change of section, scene, focus and so on; a `click x y` line written to `<file>.cmd` is clicked in the window), `--task <id>`, `--tasks-fake-store` (sync against a list in memory), `--sync-test <report> [--sync-keep]` (sync end to end against the real Reminders and Calendar; use a copy of a world), `--sync-status <report>`.

## Checking a download

```
scripts/verify-release.sh <folder with the zip, SHA256SUMS and SHA256SUMS.sig>
```

It checks the Ed25519 signature against the public key in `docs/release-key.pub`, the SHA-256 of each package, and the code signature with Hardened Runtime. The private signing key stays in `~/.config/lorewright/` on the build Mac and never enters the repository.

## Changelog

See [CHANGELOG.md](CHANGELOG.md).

License: Apache License 2.0, see [LICENSE](LICENSE).
