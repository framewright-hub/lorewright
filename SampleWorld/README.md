# Blood Legacy

The sample world of Lorewright. A sword and sorcery saga in three books, set on two continents around an inland sea, with a thousand years of history behind it. Everything here was invented for the app and may be shipped and copied with it.

Open it in Lorewright (Open the Sample World, or File, Open, and choose this folder). The folder is also readable without the app: the world is one JSON file and every scene is a Markdown file.

## The story

A thousand years ago the archmage Mezra tried to bind the Iron Crown of Valmyr to her own blood. The rite failed on the sixth Hollow Day, the sea walls fell and the heart of the Empire of Valmyr drowned. The Sundered Sea now lies over it, between the northern continent of Tharn and the southern continent of Ymar.

In the year 1009 of the new reckoning, riders in the green of the royal house of Morvane burn Varrhold, a clan hall in the northern passes. Torvak Varr, the second son, survives with a scar and his grandmother's arm-ring, and swears the iron oath. He does not yet know why his family was killed: the blood of the last emperor runs in Clan Varr, and the sorceress queen of Nekhara needs it to finish Mezra's rite.

1. **The Iron Oath** (Book 1, 20 scenes). From the burning of Varrhold to the battle of the Red Ford. Torvak goes south as a sellsword, meets the outlawed claimant Ysolde Verrow, and ends the book in chains.
2. **Crown of Ash** (Book 2, 21 scenes). A slave galley, the corsair captain Sarai Santane, a king poisoned at the Midsummer feast, the fighting pits of Ashkaroth and the theft of the Iron Crown.
3. **The Last Blood** (Book 3, 21 scenes). War in the north, the siege and fall of Vessara, a new queen, and a return to drowned Valmyr on the sixth Hollow Day. The ending is still undecided, as in a real work in progress.

Book 1 is polished, Book 2 is a clean first draft and Book 3 is rough, with the author's notes still in the text. The point of view moves between Torvak, Ysolde, Sarai, the sorceress queen Ishara, the chronicler Odo of Ombrel and the steppe princess Ayana Orkhai.

## The world

- Two continents (Tharn, Ymar), one inland sea and two oceans.
- Five living kingdoms (Skarngard, Morvane, Ushtar, Nekhara, Velisse) and nine fallen states, from the Empire of Valmyr to the Khanate of Zherga, each with its founding, its end and its successors.
- 54 places with coordinates in miles, and two ships that serve as places for scenes at sea.
- Six great houses over four and five generations, 125 people in all, with marriages, fosterings, a hostage, a secret affair and two broken betrothals. Each house is traced back to its founder in a fallen state; twelve draft entries stand in for the generations the author has not named yet.
- Sixteen groups and factions, 28 concepts (faiths, laws, languages, coinage, magic, creatures) and twelve artefacts.
- 89 events of history, 32 of them changes of realm (foundings, falls, mergers, splits, conquests, renamings, successions), and dated relations between kingdoms and between houses.
- A few entries are still undecided (status "decide", with versions to choose from) or only drafts, as in any world being written.

## The calendar

The Reckoning of the Sundering counts years from the Sundering: years after it are AS (written without the suffix), years before it end in BS. There is no year 0.

- Twelve months of 30 days: Frostwane, Rainmoot, Seedfall, Bloodbloom, Sunforge, Highreap, Emberwane, Goldfall, Mistreach, Ravenmoon, Longnight, Wolfmoon.
- Then the Hollow Days: five days outside the months, six in every fourth year (1008, 1012, and 1 BS, the year of the Sundering). No blood may lawfully be shed in them.
- The year begins at the end of winter. A week has six days: Forgeday, Tideday, Hearthday, Swordday, Graveday, Restday.
- Dates are written day, month, year: `14 Rainmoot 1009`, `6 Hollow Days 1012`, `22 BS`, `about 415`. The world's range runs from 160 BS to 1015.

Travel is measured in straight lines between coordinates, at 30 miles a day on horseback.

## The folder

| Path | What it holds |
|---|---|
| `world.json` | The Codex (people, houses, places, states, groups, concepts, items), facts with their dates, events, relations, borders, the calendar, the maps, the book and part titles, and the steps of the app's tour |
| `manuscript/` | One Markdown file per scene, `b<book>-c<chapter>-s<scene>.md`, with its date, place and cast in the front matter |
| `maps/` | The map images: the known world, the two continents, the five kingdoms and every place |
| `comments.json` | The author's margin comments, anchored to phrases in the scenes |
| `notes-import.md` | An old notebook of the author's, for the Import Inbox |
| `key.json` | The answer key for the app's checker (kept in the source folder, not shipped in the app) |

## Mistakes on purpose

The books and the world data contain planted continuity errors, so that the Guardian, Lorewright's continuity checker, has something to find. Eighteen of them are found by its rules: twelve in the text of the scenes and six in the world data and maps. One more contradiction is found and has been marked on purpose by the author, because the plot needs it. Five further slips are beyond the rules and are left for a careful reader or the AI check. Twelve passages only look wrong and should stay unreported.

Which ones they are is left for you and the Guardian to find.
