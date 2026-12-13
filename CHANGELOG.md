# Changelog

All notable changes to Lorewright. Versions follow semantic versioning.

## 0.22.1 (2026-12-13)

### Globe and Cartographer

- Islands and offshore maps now appear where the parent map shows open water. In Blood Legacy, try Saltgallows and the submerged ruins of Valmyr.
- Scroll or pinch over a place to zoom through nested maps. Choose Zoom to Map in Globe or Show on Globe in Cartographer to go straight to a placed map.
- To build a planet from separate maps, choose Create World Grid in Cartographer, then use Place on Parent Map for each level. You can set the scale in miles later.
- Transparent maps keep separate islands. Use Land for Globe to adjust coastlines on illustrated maps.

## 0.22.0 (2026-12-13)

### Workshop

- Press Option-Command-B to focus the section bar. Use Up and Down to move through visible sections, Home and End to jump to either end, and Tab to return to the content. Narrow windows hide the section bar first.
- In Manuscript, switch between Scene, Guardian and AI Helper in the inspector. Click a shield in the margin to read the finding, then click the finding to return to the passage. Option-Command-I toggles the inspector. Comments open from the toolbar.
- Dashboard gives Continue Writing more space. Press Return to resume a scene. All seven tiles remain available.
- Timeline keeps the chart, list and details together. Select a point or row to see the corresponding world date. Filter by book or switch between World order and Book order. Arrow keys leave the list alone while the world date picker is open.

### Maps and worlds

- Globe uses the land area of each map. Adjust it with Land for Globe in Cartographer.
- The world switcher now offers Move to Trash with a confirmation step.

## 0.21.0 (2026-12-10)

### Dashboard
- A new start screen for each world, first in the Write group (Command-Shift-1). Seven tiles: Today (words against the daily goal, the streak and the last two weeks), Where the story stands (the world date, book, chapter and scene you were in, with Continue Writing), Needs you (Guardian findings by rule, the Import Inbox, open comments), Up next, This week, Books (words against each book's goal, chapter by chapter) and Recently changed.
- Every tile opens the section it comes from. A tile can be hidden from its context menu, and Show All Tiles brings them back.
- Settings › General › Open worlds on: the Dashboard, or the section you were in last.

### Tasks
- A to-do list for each world (Command-Shift-2), kept in `tasks.json` in the world folder, so it travels with backups. Groups as in Reminders: overdue, today, upcoming, someday and done.
- Quick add reads dates, times, priority and kind: “Revise Sablemouth tomorrow 9am #revise !high” is a revision task for tomorrow at 9:00, high priority, linked to the scene named Sablemouth.
- A task can link to a scene, chapter, book, Codex entry, Guardian finding, the Import Inbox or a comment, and it closes by itself when the finding is gone, the Inbox is empty, the comment is resolved or the chapter reaches its word goal.
- Add Task is in the context menu of scenes and Codex entries, on Guardian findings (Make a Task), on comments (Task) and in the Import Inbox (Remind Me to Review). New Task is Control-Command-T.
- Shortcuts action Add Lorewright Task, with the same quick add.

### Reminders and Calendar
- Off until you turn it on in the Privacy Center, and never for a confidential world.
- Each world's tasks go to a Reminders list of their own, “Lorewright · <world>”, both ways: done, dates, notes and priority changed on an iPhone come back, and a task made in that list becomes a task in Lorewright. When both sides changed the same field, the newer change wins. A reminder deleted in Reminders leaves the task in Lorewright, marked, for you to decide.
- Writing sessions and milestones go to a calendar named Lorewright, shared by your worlds. Plan Sessions on the Dashboard adds sessions on chosen weekdays; each links back to the Dashboard or a scene with a lorewright:// link. A finished session can carry today's word count, never a scene title.
- Other calendars can show as Busy on the Dashboard. Only the time is read.
- Remove Lorewright Items takes the list, the milestones and the sessions out of Reminders and Calendar. The tasks stay in Lorewright.
- The app is signed ad hoc, so macOS forgets the access after each update. Opening a world with sync on asks again.
- Tested end to end against Reminders and Calendar with iCloud.

### Other
- The world switcher at the top of the sidebar is headed Universum.
- The sample world has tasks of its own, with their dates moved to the week you open it.
- The sidebar footer names what leaves the Mac: AI questions, tasks, sessions, or nothing.

## 0.20.1 (2026-12-10)

### Privacy Center
- The connection to Claude and ChatGPT has a row of its own: it says whether Lorewright is added to Claude Desktop or to the ChatGPT app and Codex, what those apps can read, and opens the settings for it. The old line said the connection was not in this version.
- The introduction names all three channels: the AI Helper, the update check and the connection to Claude and ChatGPT. All three are off until you turn them on.

### Documentation
- The README opens with the tour film, a table of what Lorewright solves, screenshots of the sample world and the feature list by area.

## 0.20.0 (2026-12-09)

### Sample world: Blood Legacy
- The sample world is now Blood Legacy, a sword and sorcery trilogy: three books in parts and chapters, 62 scenes, a thousand years of history and a calendar of its own, with 62 maps, from the whole world down to single places.
- Two continents, a sea and two oceans, five living kingdoms and nine fallen ones, six houses with their lines back to the old realms, and 18 continuity mistakes left in for the Guardian to find.
- It shows every part of the app with something in it: the Codex, families and factions, realms and borders over time, History, the Atlas, Cartographer and the Globe.
- Its Guardian report has findings of every rule, in the books and in the world data: from someone on stage after their death to a border that outlives its realm, a date outside the world's range and a map that does not fit.
- Open the Sample World copies it to ~/Documents/Lorewright/Blood Legacy.lorewright. A copy of The Saltmarch Cycle from an earlier version stays where it is, as your own world.
- The tour follows the sample's own scenes, people and dates.

### Large worlds
- Timeline: the lanes of a large cast scroll, and they span the years of the scenes, so a long history no longer presses every scene into the right edge.
- Factions: the matrix scrolls sideways when there are more houses and realms than fit the window.

### For developers
- `lw-check <world folder>` checks any world: the Guardian against its key.json, every scene finding anchored in its text, and the integrity of ids, references, dates, maps and comments, with each problem named. The self-tests of the app's features run on The Saltmarch Cycle, kept as a fixture in Fixtures/saltmarch-world; `--no-self-test` leaves them out, `lw-check` alone runs only them.
- What a sample world needs, and the optional `tour` settings in world.json, are in docs/SAMPLE-WORLD.md.

## 0.18.0 (2026-12-09)

### Globe (World setup)
- The world is a planet. Globe shows it as a sphere you turn by dragging and zoom by scrolling or pinching, from the whole planet down to one town; a double click flies closer. Zoom In, Zoom Out, Show the World Map and Show the Whole Planet are buttons too.
- The surface comes from the world map. A map twice as wide as it is tall is the whole planet; any other world map lies on the planet as one region, sized by its scale. Maps of places placed in Cartographer lie on top of it at their own detail, so close up a city map takes over.
- With no map image the globe is drawn from the continents and states of Geography: their regions on an ocean with ice at the poles.
- Planet: how far it is around the equator (Earth Size sets 24,900 miles) and the latitude and longitude of the middle of the world map. Refused with a reason: a planet smaller than 100 miles, a map middle beyond 80 degrees.
- Layers on the world date: realm borders, roads and rivers, names, places, a grid of latitude and longitude, a night side. Borders and roads are the layers and features of the Atlas maps visible on that date; places appear and disappear with their founding and end.
- Names come by distance: continents and seas from far away, realms closer, towns close up; where names would overlap, places win.
- A click on a place or a realm shows its card: where it lies, its ruler on the world date, latitude and longitude, Open in Codex, Open Map (Cartographer), History and Go There.
- Globe is in the sidebar under World setup and on Command Shift 8.

### Faster
- Cartographer's tree and the Globe look up capitals once instead of once per place (1,000 places: names in 12 ms instead of 830 ms).

## 0.17.0 (2026-12-09)

### Cartographer (World setup)
- Every place can have a map of its own: a continent, a state, a city, a building. Cartographer lists places as a tree by where they lie on the world date (a capital lies in its state, a state on its continent, a place in what it is Part of); a map icon marks the ones with a map.
- A place without a map offers Import Map Image… or Start a Blank Sheet (a parchment grid). A map of a place is an Atlas map pinned to it, so versions, the lock, layers in time, drawing and journeys work the same.
- Place on Parent Map: two clicks mark where the new map lies on the map above it. Its scale and coordinates then come from the parent, so a pin set on the city map lands in the right spot on the world map. Refused with a reason: a map placed on itself or its own part, a frame too small to read.
- A pin whose place has a map shows a magnifier; a click opens that map. The path at the top (World › Westmarch › Free City of Calder › Port Calder) goes back up. Maps of places show as frames on the map above them.
- New Place Here adds a place that is Part of the open one, for districts and buildings. On a map of a place, only its own parts can be pinned, so a pin there never moves a place that lies elsewhere.
- Border proposals: regions drawn for two states (or houses) that touch, with no border between them yet, are offered on the world map with Add Land Border.
- The Codex card of a place has Open Map; Geography links to it.
- Guardian, Map of a place does not fit: a map of a missing entry or of a person, a map placed on a missing parent, two maps for one place, a pin of a part outside its place's map.
- In The Saltmarch Cycle: the Morrow and Dask lands on the world map now belong to the Salt March and the Lands of Dask.

## 0.16.0 (2026-12-09)

### History (World setup)
- History shows the lineage of realms on a time axis (a bar from founding to end, dashed links where one realm follows another, the world date as a line) and a chronicle below it.
- Filter by kind (continents, seas and oceans, states, houses, groups, places) or by type of state (Kingdom, March, Free city and every type in use), and by one object. A click on a bar opens its chronicle.
- A chronicle gathers what is dated about an object: its founding and end, changes of realm, events at it or at places inside it, rulers and who it rules, relations, dated borders, terrain and former names. Rows after the world date are dimmed; a switch hides rulers, relations and borders.
- Change of Realm records how the political map changes: Founded, Fell, Merged, Split, Conquered by, Renamed and Succeeded by. Each one is an event (so the Timeline shows it) and writes the relations and dates the realm tree and Atlas already read: Part of, Vassal of, a new kind Succeeded by, founding and end dates, the end of a ruler. A rename keeps the old name as an alias and a dated fact.
- A change remembers what it wrote: removing it from the chronicle puts everything back, after a backup.
- Refused with a reason: a change to a realm that had already ended or was not yet founded, the same realm on both sides, a merger of one, a split into one, an empty new name, a date the calendar cannot read.
- Event adds a plain event about one or more objects, for their chronicles.
- Guardian, History does not fit: a change on a day a side did not exist, a successor that ends before the realm it follows, a successor that starts while that realm still lasts.
- Geography links to the chronicle of each continent, sea and state.
- In The Saltmarch Cycle: the Kingdom of Tolle (500 to 548) splits into the Salt March and the Lands of Dask, and Calder Free Port becomes the Free City of Calder in 571.

## 0.15.0 (2026-12-09)

### Geography (World setup)
- Continents, seas and oceans, and states, each an entry in the Codex of its own kind, so search, Guardian, export and MCP see them. Geography lists them and opens a card for each; the Codex links to it.
- A state is its own object, not a house. Its type is Kingdom, Country, Empire, Lands of…, Principality, Duchy, March, Barony, County, Republic, Free city, Confederation, Tribal lands, or your own. It has founding and end dates, a capital, a continent, terrain, climate, area and population.
- Ruled by: a house, a group or a person rules a state from a date; a new ruler ends the old one on that day, and the list of rulers stays. The realm tree in Factions follows.
- Terrain from a list (mountains, hills, wetlands, coast and more) or your own words; a dated Terrain fact in the Codex changes it from its date, such as a marsh drained in 640. Climate from a list.
- Borders: land, river, mountains, coast or sea, with dates. A border is kept once and shows on both sides. Refused with a reason: a border with itself, a second open border of the same kind, a person as a side, a date the calendar cannot read.
- Relations of a state are the Factions records (alliance, peace, tension, war, vassal of, part of), added from its card. Contains lists what lies inside it on the world date; a place can be added there.
- Guardian, Geography does not fit: a border that begins before a state was founded or outlives it, a capital that is not a place.
- Borders convert with the calendar like every other date.
- In The Saltmarch Cycle: the continents Westmarch and the Ashen Reach, the Salt Sea and the Grey Ocean, and three states. The Salt March is ruled by House Morrow, the Lands of Dask by House Dask, and the Free City of Calder passes from the Free Council to the Calder Guild in 608. Heron Hall, Saltmarch and the Grey Reach now lie in the Salt March, and Dask Tower in the Lands of Dask.

## 0.14.0 (2026-12-09)

### World setup
- A new group in the sidebar, World setup, above World. Time & Calendar is in it now; Geography, History, Cartographer and Globe follow in the next releases.

### Time & Calendar
- Four kinds of calendar. Real: as on Earth, with the Gregorian leap years and real weekdays. Lunar: months from new moon to new moon, a leap month in 7 years of every 19, and the moon's phase at every date. Nordic: the Old Norse reckoning, twelve months of 30 days and four extra nights, a summer eke week in 5 years of every 28, names in Old Norse with their meaning on hover. Custom: your own months and lengths, your own week and a leap rule.
- Hours in a day. A time may follow a date ("3 Thaw 612, 14:00").
- Eras instead of AD and BC: a name for the years from 1 on and, if you want, for the years before. The short form comes from the first letters ("After the Drowning" is AD) and can be changed. There is no year 0; "3 Thaw 120 BD" and "3 Thaw -120" are the same day.
- A range of years: Guardian reports canon dates outside it, and the world date and the Timeline stay inside it.
- Changing the calendar of a world that has dates: a preview of every date before and after, a backup first, then every date in the Codex, facts, relations, events and scene headers is rewritten. By default the day count is kept (the same day stays the same day); you can keep the year numbers instead. Dates that cannot be read stay as they are and are listed. Dates inside the prose are not changed.
- New worlds can start with the Real, Lunar or Nordic calendar.
- The Saltmarch Cycle names its eras, After and Before the Reckoning, and spans the years 500 to 700.

### Fixes
- Ages count a birthday after a leap day correctly.

## 0.13.0 (2026-12-09)

### Family from the person card
- A person's entry in the Codex has a Family and Bonds card: father, mother, other parents, spouses and children can be set there. It is the same data the Families tree draws, so a change on either side shows on both.
- Choose or create: type a name, pick someone, or create them on the spot as a Draft person. Adding a father who already has a tree puts the person on that tree; adding someone new starts one.
- Each parent keeps the kind of link (by birth, adopted, out of wedlock, uncertain, secret). A parent without a recorded sex gets it from the role.
- Refused with a reason: being one's own parent or ancestor, a woman as father, a second father or mother by birth (an adoptive one is fine).
- Sex and House can be set in the entry. Show in Families opens the tree on that person.

### Bonds outside blood
- New bonds between people: Lover, Betrothed, Sworn sibling, Mentor and Apprentice, Guardian and Ward, Foster parent and Foster child. Each has dates and can be secret (author view only).
- Families draws them as coloured lines on the world date, with a toggle per kind and a legend. People tied to a tree only by a bond get a row of their own, Tied by bonds only.
- In The Saltmarch Cycle: Corin and Ilvane are secret lovers (607 to 609), Hesk and Captain Rhess are sworn, Bren was betrothed to Maelis until his death.

### Guardian
- New rule, Family dates do not fit: a parent born after the child, a mother who died before the birth (a father long before it), a bond that starts after a death or before a birth.

### Fixes
- Families remembers Everyone with a family instead of jumping back to the first house.

## 0.12.0 (2026-12-09)

### Realm hierarchy
- Factions opens with the realm tree on the world date: who sits under whom, read from Part of and Vassal of relations and from who rules a place. In The Saltmarch Cycle, Port Calder moves from the Free Council to the Calder Guild on 1 Harvest 608.
- Move Under sets a new overlord from a date: the old link ends on that date and the past stays as it was. Ranks (kingdom, duchy, march, free city…) show beside the names.
- Circles (a realm under its own vassal) and two overlords from the same day are reported and do not break the tree.
- New relation kind Part of, shown in the matrix as Part of and Holds.

### Safety and robustness
- Settings files of Claude Desktop and Codex are never overwritten when they exist but cannot be read, and they keep their file permissions.
- Imports from other tools read only plain files inside the export, check the size before reading, and refuse a zip that would unpack to more than 1 GB.
- Restoring a backup swaps files in one step, so a failed copy cannot leave a world without its files.
- Reset Sample World asks first and moves the old copy to the Trash.
- The updater's helper gives up after two minutes if the old app does not quit, and downloads are capped in size.
- Release scripts: the version is checked before it is used in file names, a stale dmg cannot slip into SHA256SUMS, temporary folders are cleaned up, the signing key is created readable by its owner only, and verify-release also checks the zip's own signature and fails clearly without Hardened Runtime.

## 0.11.1 (2026-12-09)

- The dialog for a drawn region, line or name shows its three fields (name, from, until) at full width with labels; before, they collapsed to slivers.

## 0.11.0 (2026-12-09)

### Atlas in time
- Drawn layers over a map: regions, roads and rivers, and names, each with optional world dates. As the world date moves, the Free Council's Calder gives way to the Guild's on 1 Harvest 608 in The Saltmarch Cycle. The map file itself stays locked and unchanged.
- Map versions can carry a world date; the Atlas then shows the version for the world date, and View still pins one.
- Places with a founding or an end (founded, built, destroyed, abandoned and similar fields) appear on the map only in between.
- Import from Azgaar's Fantasy Map Generator: the full JSON export with its map image. Towns become places with coordinates and realms become groups, through the Import Inbox; known places without coordinates get them as a proposal. Realm names and markers become drawn layers, and a map without a scale takes Azgaar's.

## 0.10.0 (2026-12-09)

### Publishing and integrations, stage 4 part 2
- Shortcuts and Siri: Look Up in Lorewright (an entry as the canon has it, with age and state on a world date), World on a Date, Add Note to Entry and Open Entry. They read the world you have open, or the one opened last, and nothing leaves your Mac.
- Import from World Anvil, Campfire or Kanka (File menu): choose the export zip, its folder or a JSON file. Entries arrive in the Import Inbox with their kind, aliases, birth and death and the text as a note, without HTML or BBCode; names the Codex already knows become other names or stay out. Nothing enters the Codex until you accept it, and the whole import can be undone.
- Print templates for Export Book: paperbacks of 6 × 9, 5.5 × 8.5 and 5 × 8 in, A5, large print at 16 pt, manuscripts on Letter and A4, and the Polish standard page (A4, Courier, 30 lines of 60 characters, 1800 characters a page).

## 0.9.0 (2026-12-09)

### Publishing and integrations, stage 4 part 1
- Publish World (File › Publish World): a series bible as PDF or EPUB for an editor, a translator or a co-writer, with every entry, its facts, dates and sources, the timeline, the relations between houses, and where each entry first appears in the manuscript.
- A static wiki: a folder of plain web pages, one per entry, with a timeline. No script and nothing loaded from elsewhere; it opens from disk or any web host, and Lorewright uploads nothing.
- Game engine JSON: entries, facts as states with start and end days, events, relations and the calendar, with days as whole numbers.
- Every export can stop at a world date, so a reader of Book 1 does not learn what happens in Book 2, and can leave drafts out.
- Claude and ChatGPT (Settings › Claude & ChatGPT): add Lorewright to Claude Desktop, the ChatGPT app or Codex and ask about your world in the chat you already use. Five read-only tools: list worlds, search the world, read an entry (with age and state on a date), the world on a date, and the timeline. A world marked confidential answers nothing.

## 0.8.0 (2026-12-09)

### Guardian, stage 3
- The Guardian in the margin: while you write, a shield on the line marks a finding and its words are underlined. Click the shield to read it, mark it on purpose, or open the entry. Findings marked on purpose stay as a quiet mark.
- Reports for a chapter, a book or the whole manuscript: pick the scope in the Guardian, see the findings by rule and by chapter, and export the report as Markdown, with what was checked and what was marked on purpose.
- Names in Polish: set the manuscript language to Polish and the editor, the Guardian and the AI Helper find inflected forms (Ilvany, Heskiem, Calderze as Ilvane, Hesk, Calder). The language is detected from the text when a world opens.
- “The tithe” at the start of a sentence is found as the alias “the tithe”.
- AI check of a whole chapter, beside the scene. Every AI finding waits for your decision: keep it in the Guardian (it then shows in the margin and the report), mark it on purpose, or dismiss it. Decisions are remembered, so a decided sentence is not raised again.
- The tour has a step for the Guardian in the margin.

## 0.7.2 (2026-12-09)

- The sample world's map is a JPEG instead of a PNG: the download is about 7 MB smaller and the map looks the same.

## 0.7.1 (2026-12-09)

- Worlds in the sidebar: the open world sits above Write; click it to switch to another world in a popover, without going back to the start screen. The section you were in stays open.
- The sample world has a drawn map of the Saltmarch in the Atlas, with every place pinned and to scale.
- The sample world shows the workshop: every scene has a synopsis for the Cork Board and the Outline, and three comments (one resolved) sit in the text.
- A sample world copied by an earlier version gains the map and the comments the next time you open it.

## 0.7.0 (2026-12-09)

### Writer's workshop
- The Manuscript has three modes: Write, Cork Board and Outline (View menu, ⌃⌘1 to ⌃⌘3).
- Cork Board: every scene as an index card with its synopsis (or its opening lines), status, POV, world date, word count and open comments. Drag a card to reorder it, also into another chapter or book; double-click to write.
- Outline: the whole book as a table of scenes; type synopses straight into it.
- Comments: select words and press ⌥⌘M (or right-click, Add Comment). The words get a brass wash in the text; the Comments card lists them, finds them again after edits, says when the words are gone, and keeps resolved ones apart. Comments are stored in comments.json and never go into an export.
- Typewriter Mode (⌥⌘T): the line you are writing stays in the middle of the view.
- Export Book as PDF: title page, chapters on new pages, running heads and page numbers, mirrored margins, hyphenated justified text; paperback 6 × 9 in, A5, or a standard manuscript (Times 12, double spaced).
- Export Book as EPUB 3, with a table of contents and a title page, for Apple Books, Kobo and store upload forms.
- Exports leave out author notes, comments and synopses, and print [[links]] as plain names; *italic* and **bold** are kept.

## 0.6.0 (2026-12-09)

### Families
- New Families section: the tree of a house, or of everyone with a family, drawn for the world date. Ages are counted in the world's calendar; the dead are dimmed and people not yet born are faint.
- Parent links: by birth, adopted, born out of wedlock, uncertain, or secret. Secret parents show only in author view and are left out of a GEDCOM export made without it.
- Partners come from Spouse facts with dates; a couple with children and no marriage recorded is drawn dashed.
- Personal relations with dates: ally, enemy, mentor, loyal, rival.
- GEDCOM 5.5.1 export and import. World dates are written as `_WDATE`, the entry id as `_LWID`, so a file comes back to the same people; new people arrive as Draft.

### Factions
- New Factions section: a matrix of houses and groups on the world date (alliance, peace, tension, war, vassal), the history of each pair, and adding a relation with from and until dates.
- State of the world on the date: who rules which place, which relations hold, which houses and groups do not exist yet or any more.
- The sample world has relations to show this; a sample copied by an older version gets them the next time it opens.

## 0.5.0 (2026-12-09)

### Atlas
- New Atlas section: import a map as an image or PDF. Each import is a numbered version with its SHA-256; the canonical version is locked, its file is made read-only and checked every time the Atlas opens, and a changed or missing file is reported.
- A new version needs a note on what changed and why. Older versions stay and can be viewed or made canonical again.
- Scale: click two points and type the miles between them, or put two places that already have coordinates where they lie and Lorewright works out the scale.
- Places from the Codex as pins. Putting a place on the map writes its coordinates in miles, so the Guardian's travel rule measures on the map.
- Measure: distance in miles and days for every travel speed of the world.
- Journey: the stops of a person, scene by scene, up to the world date, with each leg's miles, days available and days needed; legs that are too fast are drawn dashed in red.
- Large maps are cut into tiles once per version (a 16,384 by 12,288 map in about 3 seconds) and shown as Core Animation layers, so panning and zooming stay smooth.

## 0.4.0 (2026-12-09)

### AI Helper
- New AI Helper tab in Settings, as in Passage: three ways to run it. On this Mac (Apple Intelligence, Ollama, LM Studio), with your ChatGPT or Claude plan through the Codex or Claude Code program you installed and signed in to, or with an API key (OpenAI, Anthropic, DeepSeek, OpenRouter with free models, Gemini, Groq, Mistral, or any OpenAI-compatible server).
- Model lists read from each provider, keys saved in the Keychain, a sign-in command to copy for a plan, and Test Connection.
- Lorewright asks once per provider before anything leaves the Mac. The preview shows where the text goes, and every request is listed in Privacy.
- A confidential project is still only ever read by a model on this Mac; plans and keys are refused for it. API addresses must use https (plain http only for a server on this Mac).
- The plan programs run without tools and without your own Claude Code or Codex setup (hooks, plugins, MCP servers).

## 0.3.1 (2026-12-09)

### Changed
- Settings moved from a separate window into the main window: a Settings button at the bottom of the sidebar (as in Passage), with General and Privacy tabs. Command-comma and Lorewright > Settings open the same place, and the button shows "Update" when a new version is ready.

## 0.3.0 (2026-12-09)

### Writing
- Parts inside a book: part headings in the binder, "New Part", "Move Chapter to Part", part titles in Word and Markdown export.
- Writing goals: words a day for the world and a word goal per scene, with progress in the binder and the scene header.
- Hovering a Codex name in the editor shows its card for the world date.

### Codex
- Custom fields per entry, and fields every entry of a kind gets.
- Faster pickers for place and point of view: a searchable list instead of a menu with every entry.

### Calendar
- Months of different lengths and named weekdays; a Gregorian preset for new worlds.
- Approximate dates ("about 600", "early spring 612", "Frost 611") understood by the Guardian and the timeline.

### Search
- Full text search (SQLite FTS5) over scenes and the Codex, ranked, with prefix matching.
- Search by meaning with Apple's on-device sentence embeddings (modest quality, nothing leaves the Mac).

### Settings
- New Settings window (Lorewright > Settings): General (theme, daily goal, updates) and Privacy, which now holds the Privacy Center.
- Light and dark switch next to the world date lock.

### Speed
- Tested on a world of 5,000 entries, 15,000 facts and about 150,000 words: typing p99 5.4 ms, changing the world date 33 to 82 ms p99, a 300 page PDF read by the Import Inbox in about 4 s.
- The Guardian scans names with one index instead of a pattern per name and runs in the background on large worlds.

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
