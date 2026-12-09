# The sample world

The app ships one sample world, Blood Legacy. Its source is `SampleWorld/` in this repository; Open the Sample World copies it to `~/Documents/Lorewright/Blood Legacy.lorewright` (the name is `AppModel.sampleName`).

## What the folder holds

| File | Shipped in the app | Notes |
|---|---|---|
| `world.json` | yes, required | Codex, facts, events, relations, borders, maps, calendar, `tour` |
| `manuscript/*.md` | yes, required | one scene per file, file name `<id>.md` |
| `comments.json` | yes, if present | comments anchored to quotes |
| `maps/` | yes, if present | map images, `maps/<map id>/v<n>-<name>` |
| `notes-import.md` | yes, if present | the notes the tour imports into the Import Inbox |
| `README.md` | yes, if present | |
| `key.json` | **never** | the answer key for `lw-check` |
| anything else (`check.py`, backups) | never | |

`scripts/build-app.sh` copies exactly the shipped files and stops when `world.json` or `manuscript/` is missing.

When the copy in Documents already exists (from an older version of the app), opening the sample adds only what the copy does not have yet: top-level keys of `world.json` it lacks, the maps with their files when it has no maps and no `maps/` folder, and `comments.json` when it has none. Nothing the writer changed is overwritten. A copy of The Saltmarch Cycle (the sample before Blood Legacy) is a different folder and is left alone.

## The tour: `tour` in world.json

The sample tour and the app's test hooks (`--ai-fake`, `--intent-test`, `--inbox-test`) point at a scene, a date, a place and a person. Every key is optional; without it the app finds something in the world itself.

```json
"tour": {
  "scene": "b2-c07-s2",
  "date": "14 Frostwane 1012",
  "earlyDate": "1 Rainmoot 1000",
  "place": "port-calder",
  "person": "ilvane-morrow",
  "issueRule": "age",
  "names": ["ilvane-morrow", "orrin-vael", "port-calder"],
  "text": {
    "names": "…",
    "date": "…",
    "guardian": "…",
    "margin": "…",
    "inbox": "…"
  }
}
```

(The ids and dates above are only examples of the form.)

| Key | Used by | Without it |
|---|---|---|
| `scene` | tour step 1 (the scene opens), step 4 (the margin finding); `--ai-fake` | the first scene, in manuscript order, with an open Guardian finding anchored in its text; else the first scene |
| `date` | tour step 1 sets the world date; step 2 names it; `--intent-test` looks the person up on it; `--inbox-test` replaces canon from it | the date of `scene` |
| `earlyDate` | tour step 2 sets the world date there first ("Try earlyDate, then date") | the earliest scene date |
| `place` | tour step 2 opens its Codex card ("who rules …") | the first canon place or state with a `ruledBy` fact; else the first canon place |
| `person` | `--intent-test` (look up, add a note, search by the first word of the name) | the first canon person with `born` who is on stage in `scene`; else the first canon person with `born`; else the first canon person |
| `issueRule` | tour step 4 goes to the open finding of this rule in `scene` | the first open finding in `scene` |
| `names` | tour step 1 text: "Click A, B or C" (entry ids) | up to three ids from `present` and `place` of `scene` |
| `text.names`, `text.date`, `text.guardian`, `text.margin`, `text.inbox` | the text of tour steps 1 to 5, in place of the generic one | a generic text built from the keys above |

Dates are written in the world's own calendar. Keep `scene` a scene that has an open finding (not marked on purpose) so step 4 shows the margin.

## Checking the sample: lw-check

```
swift build -c release
.build/release/lw-check SampleWorld
```

This is the acceptance gate for a new sample. It prints, and fails on:

1. **Guardian against `key.json`.** Every record in `rules` must be found, every record in `onPurpose` must be found and marked on purpose (by a matching record in `world.json` `onPurpose`), no record in `traps` may be found, and the Guardian may report nothing that is not in `rules` or `onPurpose`. The match is rule, scene (null for world data) and entity. Each miss is printed as `MISSED`, `NOT MARKED`, `TRAP SPRUNG` or `UNEXPECTED`.
2. **Guardian report.** Every scene finding must be anchored: its quote must stand in the scene text, which means the entity is named in that scene on one line. A scene whose own date lies outside the world's range needs no words. Offenders are printed as `NOT ANCHORED`.
3. **World integrity.** Ids are unique (entries, facts, relations, borders, events, maps, scenes, comments); every reference points at something that exists (`parents`, `family`, `continent`, `capital`, `seat`, fact entities and `location`/`ruledBy`/`spouse` values, relation and border sides, event `place`/`subjects`/`results`/`by`/`causedBy`/`made`, map `place`/`parent`/feature `entity`, scene `place`/`pov`/`present`, `onPurpose` and `key.json` scenes and entities); every date reads in the world's calendar; every map decodes and its files match their SHA-256; `comments.json` decodes and every quote stands in its scene; the Markdown of each scene reads back the same; persons have unique names (GEDCOM matches by name); notes hold no web links. Each offender is printed as `PROBLEM`. A broken reference that the Guardian itself reports for the same entry, event or map (a planted family, geography, history or maps error) is printed as `left to the Guardian` and does not fail. Scenes without a date or a place and other small things are printed as `warning`.

After the world check, `lw-check` runs the self-tests of the app's features on the frozen fixture `Fixtures/saltmarch-world` (The Saltmarch Cycle). They do not read the sample. Leave them out with `--no-self-test`; run only them with `lw-check` alone. Other options: `--quiet` (no list of findings), `--report-out <file>` (the Guardian report as Markdown), `--book-out <folder>`, `--publish-out <folder>`, `--ai <provider[:model]>` (the `ai` cases of `key.json` against a model; `--ai-dump` lists the sentences only). Exit code 0 when everything passed, 1 when something failed, 2 on a usage error.
