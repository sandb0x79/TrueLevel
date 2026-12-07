# TrueLevel quest-DB sources

The files under `DB/` are generated. Do not edit them by hand.
Regenerate:

```bash
tools/fetch_questdb.sh /tmp/qdb-src
lua5.1 tools/build_questdb.lua --src /tmp/qdb-src --out DB
```

`tools/fetch_questdb.sh` is **not** required at addon load time. It only
refreshes the GPL inputs when Forever (or QuestieDB) patches.

## Chosen source: QuestieDB Forever (GPL-3.0)

| Input | Upstream | License |
| --- | --- | --- |
| `foreverQuestDB.lua`, `foreverNpcDB.lua`, `foreverObjectDB.lua`, `foreverItemDB.lua` | [Questie/QuestieDB](https://github.com/Questie/QuestieDB) `data/Forever/` | GPL-3.0 (CurseForge + team consent for GPLv3 forks) |
| `foreverBaseQuest.lua`, `foreverBaseNpc.lua`, `foreverBaseObject.lua` | QuestieDB `src/corrections/Forever/generated/` | GPL-3.0 |
| `foreverQuestFixes.lua` | QuestieDB `src/corrections/Forever/` | GPL-3.0 |
| `conversion.json` | QuestieDB `data/Forever/` (Classic 1.15.9 → Forever 1.60.1 uiMapID / AreaTable) | GPL-3.0 |
| `zones.lua` | QuestieDB `src/corrections/enum/zones.lua` | GPL-3.0 |
| TrueLevel overlay | `tools/forever_overlay.lua` | GPL-3.0 (this project) |

QuestieDB LICENSE.md also carries an “all rights reserved” disclaimer.
CurseForge lists the project as GPL-3.0, and the Questie team has stated
they are fine with GPLv3 forks of the data. TrueLevel is GPL-3.0 so the
combination is license-compatible. Attribution is this file plus the
header comment on every generated `DB/*.lua`.

## Why not cMaNGOS / VMaNGOS as the primary dump

cMaNGOS and VMaNGOS classic world databases are GPL and would also be
legal. QuestieDB Forever is already:

- converted onto Forever `uiMapID`s (Mulgore / EPL / Redridge / Stormwind
  assignment changes are in `conversion.json`)
- merged with a generated Forever delta (9xxxx quests, new NPCs)
- patched by authored `foreverQuestFixes.lua`

Re-extracting from mangos SQL and redoing that conversion would duplicate
work and likely be *less* accurate for Forever. We did not scrape Wowhead
or any site whose terms forbid it.

## What “Forever” means in this dump (honest)

QuestieDB’s own conversion notes call the Forever files a **converted Era
baseline, not complete Forever content**. TrueLevel therefore ships:

1. Classic 1–60 quests remapped to Forever maps (assumed, unless a
   curated guide step is marked `verified`).
2. Forever-only quest IDs in the 9xxxx range from `foreverBaseQuest`
   (present in the DB; not in-game verified one by one).
3. A small TrueLevel overlay (`tools/forever_overlay.lua`) for differences
   we have actually checked (currently: disable quest 1132).

See README “Verified vs assumed” for travel / boats / missing continents.

## Compact schema

`Q[id] = { name, qlevel, minlevel, races, classes, uiMapID, flags, next,
starterNpcs, starterObjs, starterItems, enderNpcs, enderObjs,
preQuestSingle, preQuestGroup, exclusiveTo, objCreatures, objObjects,
objItems, parent }`

`flags`: bit0 dungeon/raid, bit1 repeatable, bit2 Forever-only id (≥90000).

Empty lists are the token `n`. Spawns are clustered to at most four
points per entity per map so the in-game table stays small.
