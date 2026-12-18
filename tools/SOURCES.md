# TrueLevel quest-DB sources

The files under `DB/` are generated. Do not edit them by hand.
Regenerate from the open server dump (primary) plus optional Questie
gap-fill:

```bash
# tools/cache/ is in .gitignore; both cache files are rebuilt offline.
# server.lua (about 7 s): the dump is kept at
# Game Dev/TrueLevel-data/serverdb/ (sha256 below), or fetch it again:
tools/fetch_serverdb.sh /tmp/serverdb
python3 tools/extract_serverdb.py \
  --sql /tmp/serverdb/ClassicDB_1_12_1_z2815.sql.gz \
  --maps tools/vendor/conversion.json \
  --out tools/cache/server.lua
# prints: wrote tools/cache/server.lua quests 4245 npcs 5745 objects 848

# recorded.lua, from a copy of the owner's SavedVariables (see the
# Recorded section). Not used for the shipped DB/: its quest rows are
# skeletons ("Quest 170", level 0, zone only) and the build replaces the
# whole Q row with them. Leave the file out of tools/cache/ (the build
# reads it by default) or pass --recorded <missing path>, until the
# ingest merges fields instead of rows.
luajit tools/ingest_recorded.lua --sv /path/to/TrueLevel.lua --out tools/cache/recorded.lua

# Optional: Questie Forever as cross-check / 9xxxx fill
tools/fetch_questdb.sh /tmp/qdb-src

# Full build, LuaJIT, from the addon root. Every input file runs in the
# empty sandbox of tools/questie_forever.lua (no io, os or loaders); the
# raw blobs are read one row at a time (LuaJIT allows 65536 constants per
# chunk). It also writes Chains, MobLevels (from --src), MapBounds and
# Areas into --out. Build into a scratch directory and compare first:
luajit tools/build_questdb.lua \
  --src /tmp/qdb-src \
  --server tools/cache/server.lua \
  --recorded /tmp/no-recorded.lua \
  --out /tmp/db-new

# Questie-free build (reports coverage lost):
luajit tools/build_questdb.lua --no-questie --server tools/cache/server.lua --out /tmp/db-no-questie

# 0.17.45: a full build is not a drop-in for DB/. DB/ has had targeted
# refreshes since the last full build (0.6.0) that the build does not
# reproduce: tools/refresh_forever.lua objective rows and the N/O/I rows
# they reach, tools/fix_forever_coef.lua and refresh_spawns.lua spawn
# repairs, item-link refreshes. A full build against the 2026-12-08
# QuestieDB download drops those (452 I, 373 N, 223 O rows, objectives on
# 41 + 35 Forever quests), and Q map (field 6) differs on 518 quests whose
# zone has no uiMap and falls back to the starter's first spawn map.
# Ship a full build only after reconciling those; re-run refresh_forever
# afterwards as below.

# Chains only, from the committed Quest.lua (re-run after any Quest.lua
# edit, including refresh_forever objective changes):
luajit tools/build_chains.lua --out DB

# Breadcrumbs (0.17.55): quest_template.BreadcrumbForQuestId, Questie
# classicQuestFixes gap-fill, foreverQuestFixes overrides (0 drops), and
# forever_overlay disables. Re-run after any Quest.lua row change.
# prints: wrote DB/Breadcrumbs.lua: 242 breadcrumbs (dump 124, classic fixes add 91, ...)
python3 tools/build_breadcrumbs.py \
  --sql <TrueLevel-data>/serverdb/ClassicDB_1_12_1_z2815.sql.gz \
  --classic-fixes <TrueLevel-data>/questie-classic/classicQuestFixes.lua \
  --forever-fixes <TrueLevel-data>/questiedb/foreverQuestFixes.lua --out DB

# Extractor self-check: exits non-zero if gameobject or creature loot,
# or id-0 creature or gameobject spawns, stop resolving.
python3 tools/extract_serverdb.py --selfcheck
python3 tools/spawns.py --selfcheck

# Refresh only item-to-object links (I[] rows) from a new server.lua when
# the Questie snapshot a full build needs is not at hand, then the areas:
luajit tools/refresh_item_links.lua --server tools/cache/server.lua --out DB
luajit tools/build_areas.lua --out DB

# Refresh only spawns (N[]/O[] rows) after an extractor fix: --old is the
# server.lua the previous extractor wrote, --new the fixed one. Only rows
# that still equal the old server spawns are replaced; rows already equal
# to the new spawns are reported as "already current". Then the areas:
luajit tools/refresh_spawns.lua --old server_before.lua --new tools/cache/server.lua --out DB
luajit tools/build_areas.lua --out DB

# 0.17.42 one-off repair, already applied to DB/: before 0.17.42,
# tools/coords.py converted the four maps conversion.json marks "changed"
# (1412, 1423, 1433, 1453) twice. This undoes it on rows the old extractor
# wrote, without the dump; a second run changes nothing. A full rebuild with
# the fixed coords.py makes it unnecessary. Then the areas and map bounds:
mkdir -p /tmp/before && for f in Spawns Vendors Crafted InnkeepersGen; do git show 754d530:DB/$f.lua > /tmp/before/$f.lua; done
git show a78b215:DB/Spawns.lua > /tmp/server_spawns.lua
git show 01610c2:DB/Spawns.lua > /tmp/questie_spawns.lua
luajit tools/fix_forever_coef.lua --before /tmp/before --server-spawns /tmp/server_spawns.lua --questie-spawns /tmp/questie_spawns.lua --out DB
# 0.17.63: fix_forever_coef.lua rewrites DB/Spawns.lua without the zone refile; if rerun, follow it with: luajit tools/apply_spawn_refile.lua
luajit tools/build_areas.lua --out DB
python3 tools/build_mapbounds.py

# Map bounds captured in game. conversion.json lists Forever's added maps
# (Mount Hyjal 2482, Zephras Isle 2521 and 2665, Darkspear Islands 2524,
# Riverglades 2548, Shen'dralas 2652) with no transform, so DB/MapBounds.lua
# had no row for them. In game, /tl mapbounds asks the client
# (C_Map.GetWorldPosFromMapPos at the map's corners) and saves the rows
# with the client build and a timestamp in TrueLevelAccountDB.mapBoundsCapture
# (WTF/Account/<ACCOUNT>/SavedVariables/TrueLevel.lua after /reload or
# logout). The ingest adds those rows, marked "-- captured in game, build
# <build>", and never replaces a vendored row; build_mapbounds.py keeps
# the captured rows when it regenerates the file. A quest whose zone gains
# a row stops being skipped by refresh_forever.lua (see below):
# Before the ingest, check the in-game chat: both control maps (1431, 1411)
# must print "matches vendored row"; a "DIFFERS" line means the capture axes
# are wrong and nothing may be ingested.
luajit tools/ingest_mapbounds.lua --sv "<WoW>/WTF/Account/<ACCOUNT>/SavedVariables/TrueLevel.lua" --out DB [--dry-run]

# 0.17.47 TrueLevel-owned spawn corrections: tools/spawn_drops.lua lists
# spawn points the upstream data copied onto the wrong entity (one row per
# dropped map group: entity, map, points, the entity they belong to, a
# reason). build_questdb.lua and refresh_forever.lua apply it before writing
# DB/Spawns.lua. Applied to the committed DB/ without the QuestieDB download
# by the repair route below (rewrites only the rows that change; a second run
# changes nothing). tests/copied_spawns_spec.lua fails if a dropped point is
# back. Add a row to the table, never edit DB/Spawns.lua by hand.
luajit tools/apply_spawn_drops.lua --out DB
luajit tools/build_areas.lua --out DB

# 0.17.63 TrueLevel-owned spawn re-filing: tools/spawn_refile.lua moves an
# objective point the source filed on a neighbour map (Raven Hill skeletons
# on Westfall) onto the map of its quest's zone, same world point, when the
# quest-zone vote (quests given within 300 yd) or, failing that, a vote of
# non-objective neighbours says it stands there, the zone is on the same
# continent, its rectangle holds the point, and neither map is a capital.
# A giver or ender of a quest stored on the point's map keeps it there.
# build_questdb.lua, refresh_forever.lua, refresh_spawns.lua and
# refresh_item_links.lua apply it after spawn_drops; the repair route below
# rewrites only the rows that change (a second run moves nothing).
# tests/refile_spawns_spec.lua fails if the committed DB is not its output.
# Points the vote cannot move (a capital-city tag, a giver kept by another
# zone's quest, no clear vote) go in tools/spawn_refile_exceptions.lua, one
# row per entity with the QuestieDB point that agrees; apply moves those
# first, through the same onMap guard.
luajit tools/apply_spawn_refile.lua --out DB
luajit tools/build_areas.lua --out DB

# 2026-12-17: repair route for stored quest zones the build now writes
# differently (Sunken Temple sort 1417 is not Arathi's uiMapID; Q92841's
# fallback reads its re-filed giver). Rewrites only the listed Q rows and
# the Z lines they move between; run after apply_spawn_refile. A second run
# repairs nothing. tests/quest_zone_spec.lua fails if 1417 is back.
luajit tools/apply_quest_zone_repair.lua --out DB [--dry-run]

# Coordinate self-check: exits non-zero when a reference NPC (Benedictus,
# Dungar Longdrink, read on the Forever minimap) converts more than 1.0 off.
python3 tools/coords.py

# Refresh only Forever objective data (quest ids >= 80000) from a QuestieDB
# download when server.lua and recorded.lua are not at hand. Rows a quest
# below 80000 references are never edited. --dry-run prints counts only.
# 0.17.62: it also fills the N/O rows of Forever quests' givers and enders
# (same rules: add missing, fill rows with no spawns), skipping quests the
# planner never routes (dungeon flag, or a stored zone with no MapBounds
# row: the Forever instance areas). Each filled giver/ender row is listed
# with its maps in the output; 77 on the 2026-12-08 download.
QDB_REF=<commit sha> tools/fetch_questdb.sh /tmp/qdb-src
luajit tools/refresh_forever.lua --src /tmp/qdb-src --out DB --dry-run
luajit tools/refresh_forever.lua --src /tmp/qdb-src --out DB
luajit tools/build_areas.lua --out DB
# After any tools/build_questdb.lua run, re-run tools/refresh_forever.lua (then
# build_areas): build_questdb's Questie loader does not read the Forever item
# base or fixes, and of the traces it takes only quest levels.
# refresh_forever also sets q[2] from foreverQuestTraces.lua under the same
# rule (questie-provenance Forever quests, trace last to set the level, old
# and new level above 0). It does not regenerate DB/Chains.lua; for a level
# change, recompute only the chain rows the changed quests reach.
# fetch_questdb.sh checks each file's sha256 against the table below when
# QDB_REF is the commit pinned there, and exits nonzero on a mismatch.

# Vendor-only quest reagents (npc_vendor, no creature/object loot)
python3 tools/extract_vendors.py \
    --sql /tmp/serverdb/ClassicDB_1_12_1_z2815.sql.gz \
    --maps tools/vendor/conversion.json \
    --out DB/Vendors.lua

# Innkeepers for the set-hearth reminder (NpcFlags 0x80; hand rows in
# DB/Inns.lua stay authoritative; unmatched spawns are listed on stderr)
python3 tools/extract_innkeepers.py \
    --sql /tmp/serverdb/ClassicDB_1_12_1_z2815.sql.gz \
    --out DB/InnkeepersGen.lua
```

`tools/fetch_*.sh` is **not** required at addon load time. It only
refreshes GPL inputs when you rebuild `DB/`.

`tools/build_areas.lua` (also run from `build_questdb.lua`) clusters
packed creature/gameobject spawn coords into 1 to 3 circles per zone for
kill/loot/object objectives and writes `DB/Areas.lua`. No extra dump is
required; it reads the same packed `N`/`O`/`I` tables already generated
from cMaNGOS (primary), Questie gap-fill, and recorded data.

## Primary source: cMaNGOS classic-db (GPL-3.0)

| Input | Upstream | License |
| --- | --- | --- |
| `ClassicDB_1_12_1_z2815.sql.gz` | [cmangos/classic-db](https://github.com/cmangos/classic-db) `Full_DB/` | **GPL-3.0** (`LICENSE.md` in that repo) |
| Extracted cache | `tools/extract_serverdb.py` → `tools/cache/server.lua` | GPL-3.0 (derived) |
| Map bounds / Classic→Forever assignment | `tools/vendor/conversion.json` from [Questie/QuestieDB](https://github.com/Questie/QuestieDB) `data/Forever/conversion.json` | GPL-3.0 |

The dump the current `DB/` was built from:

- URL: <https://raw.githubusercontent.com/cmangos/classic-db/master/Full_DB/ClassicDB_1_12_1_z2815.sql.gz>
- sha256: `4f92db520868ab4e566726f68b5b2e380ae781209beaf22237b4f7f04600d0c0`

Loot links: a `gameobject_loot_template` entry is the template's `data1`
(chest and fishing-hole types only), and a `creature_loot_template` entry
is `creature_template.LootId`, never the entity id. Rows with a negative
`mincountOrRef` point into `reference_loot_template` and are skipped, not
expanded. In z2815 that leaves 31 quest items reachable only through a
reference (mostly raid tokens and shared world-drop tables); expanding
them would link generic items to hundreds of creatures.

Spawns: a `creature` or `gameobject` row with id 0 takes its entries from
`creature_spawn_entry` / `gameobject_spawn_entry` (guid, entry) or, failing
that, from `spawn_group_entry` of each spawn group of its kind (`spawn_group.Type`
0 creature, 1 gameobject) that holds the guid. The spawn is credited to every
listed entry. In z2815 that is 2802 creature and 3614 gameobject rows; 2
creature rows resolve to nothing. Every extractor reads spawns through
`tools/spawns.py` (`SpawnReader`), which applies this rule and exits 2 when
over 2% of id-0 rows of a kind stay unresolved; `tests/spawn_reader_spec.lua`
fails if another `tools/*.py` script parses the `creature` or `gameobject`
INSERTs itself.

cMaNGOS `COPYRIGHT.md` notes that *World of Warcraft* is a Blizzard
trademark and that the SQL is a fair-use demonstration of the
emulator. TrueLevel consumes the **world database facts** (quest ids,
starter/ender relations, spawn positions, loot sources, vendor lists,
race/class masks, levels, chains) and converts coordinates itself. We do
not ship the SQL dump.

`tools/extract_vendors.py` keeps only quest `objItems` that appear in
`npc_vendor` / `npc_vendor_template` **and** have no creature or
gameobject loot row. Those compact rows live in `DB/Vendors.lua`
(`ns._QD.V`). Items that also drop from mobs stay on the kill/loot
route.

`tools/extract_crafted.py` keeps quest `objItems` with a `spell_template`
CREATE_ITEM effect (24), no creature/object loot, and no vendor row.
Profession skill comes from `npc_trainer.reqskill`. Compact rows live in
`DB/Crafted.lua` (`ns._QD.R` recipes, `ns._QD.AH` outdoor Auctioneer
spawns from `creature_template.NpcFlags & 0x1000`).

### Why not VMaNGOS as the primary dump

VMaNGOS core is GPL-2.0-or-later. The companion `vmangos/database`
world dump was **not reachable** from this environment (GitHub 404 /
inaccessible). cMaNGOS classic-db is the same era of vanilla world
data, explicitly **GPL-3.0**, and matches TrueLevel’s license. If a
VMaNGOS dump becomes available, `extract_serverdb.py` accepts the
same table names (`quest_template`, `creature`, `creature_questrelation`,
`creature_involvedrelation`, `gameobject*`, `*_loot_template`).

We did not scrape Wowhead or any site whose terms forbid it.

## Gap-fill / cross-check: QuestieDB Forever (GPL-3.0)

Used **only** to fill Forever-only 9xxxx content and as a build-time
diff until our own data covers it. Per-record provenance in `ns._QD.P`
marks `questie` so those rows can be dropped later (`--no-questie`).

| Input | Upstream | License |
| --- | --- | --- |
| `foreverQuestDB.lua` and friends | QuestieDB `data/Forever/` | GPL-3.0 |
| `foreverBase*` + `foreverQuestTraces.lua` + `foreverQuestFixes.lua` | QuestieDB `src/corrections/Forever/` | GPL-3.0 |

`tools/build_questdb.lua` applies the quest layers as raw base, delta-base
(`foreverBaseQuest.lua`), traces (`traces/foreverQuestTraces.lua`, sha256
`4be47a0ad6fdd70063c2f25fc1f7ceb224178fbbf2f85eed5479ece2852098bd`, the
commit pinned below), then authored fixes, each file evaluated through
`tools/questie_forever.lua` (`QF.load_blob`, `QF.load_provider`). From the
traces it takes only `questLevel`, under the one rule `QF.trace_level`
that `tools/refresh_forever.lua` also calls: the traced level is taken
where it and the earlier layers' level are both above 0 (the planner reads 0 as "scales to the
player"; a traced level there is the tracer's own level). The other trace
fields are not taken: `requiredLevel` is not in the file; `startedBy_add` /
`finishedBy_add`, `objectives`, `objectivesText` and `reputationReward`
are what `tools/refresh_forever.lua` already reconciles for Forever quests
or what TrueLevel does not read, and taking them here would change rows
the cMaNGOS dump owns; `requiredRaces` / `requiredClasses` are aggregates
of who was seen taking a quest (often `NONE`), not a restriction, so
they could widen a faction-locked quest; `name` follows the server dump;
`triggerEnd` is read by `tools/build_triggers.lua`.

QuestieDB LICENSE.md also carries an “all rights reserved” disclaimer.
CurseForge lists the project as GPL-3.0, and the Questie team has
stated they are fine with GPLv3 forks of the data. TrueLevel is
GPL-3.0 so the combination is license-compatible.

`tools/questie_forever.lua` (used by `tools/refresh_forever.lua`) applies
every static layer in QuestieDB's own order: raw base, generated
delta-base (quest, npc, object, item), generated traces, then authored
`forever*Fixes.lua`. It skips the legacy `classic*Fixes` and the
per-faction Dynamic traces. Each file is evaluated in an empty sandbox
(no io, os or loaders), the raw DBs one row at a time. Its sandbox
(`QF.sandbox`, `QF.load_table`, `QF.load_blob`, `QF.load_provider`) is the
only way a tool runs a downloaded or generated data file;
`tests/sandbox_spec.lua` fails on a `tools/*.lua` loadstring without
setfenv or a dofile of a non-repo path.

Trace-level scope (0.17.45): `build_questdb.lua` runs `QF.trace_level` on
every quest the traces name, but the server dump overlaid afterwards
replaces every classic id, so in its output the rule reaches only
questie-provenance rows; `refresh_forever.lua` runs it on
questie-provenance Forever quests whose level the traces set last. The
two scopes reach the same rows; the shipped `DB/Quest.lua` levels come
from the `refresh_forever.lua` pass (0.17.44).

The QuestieDB Forever download the current Forever rows came from
(2026-12-08), upstream commit
[`f6192072275b54a910ce0d50873fd17e0356e0aa`](https://github.com/Questie/QuestieDB/commit/f6192072275b54a910ce0d50873fd17e0356e0aa)
(master, after tag v1.1.11 `3544060832c89501431f34cad50f08a036cb137c`;
the installed addon's `QuestieDB_Forever.toc` reads 1.1.11). Files are
`https://raw.githubusercontent.com/Questie/QuestieDB/<commit>/<path>`:

| Path | sha256 |
| --- | --- |
| `data/Forever/foreverQuestDB.lua` | `621d4a1670232c047e7d171d8f1fdbd31581458935ee59dd70836016838dc942` |
| `data/Forever/foreverNpcDB.lua` | `a8c4169690726323dac3c6441f74f7a4d9cafcc08ec42231d72ff28c9471f0ee` |
| `data/Forever/foreverObjectDB.lua` | `af4536c12c5b1da5fd32cb33be5c9c01d2436f97a5b9f60e2cdd238273b2cc09` |
| `data/Forever/foreverItemDB.lua` | `987d037b6df94d5b0b1dc326a1670581e3abb952736a4ae055fd9f161328b71c` |
| `data/Forever/conversion.json` | `0229566017126c2577e77d2bcc7c9f995648fb27ed32a7918fa44ace0664fb22` |
| `src/corrections/Forever/generated/foreverBaseQuest.lua` | `197dff16946293da0cd23722578cb383a498c6e8d046fc49a96a3777883a66c2` |
| `src/corrections/Forever/generated/foreverBaseNpc.lua` | `3a63d7b214417745bd2d5189b1ac95285dcd2537699cafece64ac1a5782c8b64` |
| `src/corrections/Forever/generated/foreverBaseObject.lua` | `ac3f587d5443f3a894a245a695eba3dcad8672769682ba9c6e09bb8860935218` |
| `src/corrections/Forever/generated/foreverBaseItem.lua` | `0901232641800ed8aa31008176f5bfd6877bd00af938af661274258b1b29643b` |
| `src/corrections/Forever/traces/foreverQuestTraces.lua` | `4be47a0ad6fdd70063c2f25fc1f7ceb224178fbbf2f85eed5479ece2852098bd` |
| `src/corrections/Forever/traces/foreverQuestRelationTraces.lua` | `a8e3302f49267496b7033bc231f6a9297cc80ef0bbcc99e376b144258c7f080a` |
| `src/corrections/Forever/traces/foreverNpcTraces.lua` | `2eed5bf32bea31da4387ea5e42927902dcb5f47f664e73a2aa3c649df91e1aa1` |
| `src/corrections/Forever/traces/foreverObjectTraces.lua` | `d62b54e2afb21b627feff760f7da150ce8c39ffe731f3e424adb98dc5da08887` |
| `src/corrections/Forever/traces/foreverItemTraces.lua` | `9b37eac9f1522ac9a605c4193eda84306dc0f87cd34642ff1cbf93c92b491777` |
| `src/corrections/Forever/foreverQuestFixes.lua` | `52c6865afdbf2c8190404ec2f0f9ace67df98a8c10ffccd0ed69277ad7afc373` |
| `src/corrections/Forever/foreverNPCFixes.lua` | `65b3708c8437940ef48e4e707c5b33abbb37154d6b81c26ed5288e1212a2f090` |
| `src/corrections/Forever/foreverObjectFixes.lua` | `1d096911a04b408cd290b69174ba512920b1e8116c541d624b48f081f3eb1ed9` |
| `src/corrections/Forever/foreverItemFixes.lua` | `d0922501a50f1bf88834e972344a46fdd5a6a1faf0a58c5b35cc04649041580a` |
| `src/corrections/enum/zones.lua` | `bf284c5ffbda077babac5b189a32c571df661c7f763977e5d052a0d76c026b2b` |
| `src/corrections/enum/expansions.lua` | `33ee6a3592f88883314f6afc3067c17d2d3c8f4d83ba45a10baefdcfa4b364f6` |

## Exploration triggers: DB/Triggers.lua (GPL-3.0)

`T[questID]={"objective text",{uiMapID,x,y},...}`: the area-trigger point
of an exploration ("event") objective, from QuestieDB `triggerEnd` (quest
key 9). Written by `tools/build_triggers.lua` for quests in DB/Quest.lua
only; re-run it after any DB/Quest.lua rebuild. It reads the Forever
download above with every static layer, plus the inherited legacy classic
quest fixes, which hold most classic triggers (the raw base has 33). Zones
map to uiMapIDs through `tools/area_map.lua`; legacy-fix points on a map
the Forever conversion changed get the `tools/vendor/conversion.json`
coefficients. Same commit as above:

| Path | sha256 |
| --- | --- |
| `src/corrections/Forever/legacy/classicQuestFixes.lua` | `76cd6a05f035826cabc6180a0ff2a1a37c5e7946c891eb0a06412fab5a4caf2e` |
| `data/Classic/classicQuestDB.lua` (checked, not read: its rows carry the same 33 triggers as the Forever raw base) | `bd44f6353531b4fe3b95eab3d469bef64ab41503646c509db73813f309ab3ad4` |

```bash
# classicQuestFixes.lua into its own empty folder, then:
luajit tools/build_triggers.lua --forever /tmp/qdb-src \
  --legacy /tmp/qdb-legacy/classicQuestFixes.lua --out DB
# prints: triggers: 157 quests (97 set by the legacy classic fixes), ...
```

## Recorded (in-game) and manual overlay

| Input | Where | Provenance |
| --- | --- | --- |
| Owner SavedVariables | `WTF\Account\<ACCOUNT>\SavedVariables\TrueLevel.lua` | `recorded` after `tools/ingest_recorded.lua` |
| `/tl export` string | same ingest tool | `recorded` |
| `tools/forever_overlay.lua` | this repo | `manual` (highest) |

Override hierarchy: **manual > recorded > server-db > questie**.

## Objective areas: DB/ObjectiveAreas.lua (manual)

`OA[questID]={"area name",uiMapID,x,y,r}`: one area per quest whose log shows objectives the data cannot place (no kill, object or item row anywhere). Written by `tools/build_objective_areas.lua` from `tools/forever_overlay.lua` `objectiveAreas`: each overlay row names the area, its map and the NPCs that stand there; the tool takes the centroid of those NPCs' spawn points in DB/Spawns.lua as the centre and their mean distance from it as the radius (at least 2.4). Re-run it after any DB/Spawns.lua rebuild. First row: From the Ashes (98221), the Angerfang Encampment from the Dragonmaw spawns 1034 to 1038 and 1057 (Wetlands 49.0, 48.3, r 4.2).

## Coordinate conversion

Mangos stores ADT world coordinates: **X north, Y west, Z up**.
Blizzard uiMap percents are 0 to 100 with (0,0) at the top-left of the
map texture. `tools/coords.py` uses `conversion.json` bounds:

```
pctX = 100 * (left - worldY) / (left - right)
pctY = 100 * (top  - worldX) / (top  - bottom)
```

If the map `changed` (Mulgore, EPL, Redridge, Stormwind assignment),
Forever scale/offset coefficients are applied. The smallest containing
outdoor map wins (Elwynn over Eastern Kingdoms). Points outside
-2..102 are dropped; survivors are clamped to 0 to 100 and clustered
to at most four points per entity per map.

Validated against Forever-verified Human 1 to 10 NPCs:

| NPC | Expected | Converted | Error (map %) |
| --- | --- | --- | --- |
| Marshal McBride (197) | 1429 48.8, 41.6 | 1429 48.9, 41.6 | 0.1 |
| Deputy Willem (823) | 1429 48.2, 42.8 | 1429 48.2, 42.9 | 0.1 |

## Compact schema

`Q[id] = { name, qlevel, minlevel, races, classes, uiMapID, flags, next,
starterNpcs, starterObjs, starterItems, enderNpcs, enderObjs,
preQuestSingle, preQuestGroup, exclusiveTo, objCreatures, objObjects,
objItems, parent }`

`flags`: bit0 dungeon/raid, bit1 repeatable, bit2 Forever-only id (≥90000).

`ns._QD.P[id]` is sparse provenance: `0` server-db, `1` questie,
`2` recorded, `3` manual. Missing `P[id]` means server-db.

`C[id] = { index, fullLen, restXP, otherZone, flags, lastQlevel }`
(chain remainder; only rows with `fullLen >= 2`). Built by
`tools/build_chains.lua` from NextQuestId, exclusive groups, and
breadcrumbs. `restXP` is unscaled base XP (45+qlevel*70); the planner
scales and discounts it at runtime. Flag bits: leaves-zone, notable
reward, big XP, elite follow-up, breadcrumb.

`ns._QD.Lv[npcId] = maxLevel`: sparse creature max levels for kill/loot
objectives (`DB/MobLevels.lua`, from Questie Forever npcData when present).
Used at runtime for kill-time / XP/min, not for the Later (level X) cutoff.

`V[itemId] = { name, buyCopper, { {npcId, name, mapID, x, y, faction}, ... } }`
Vendor-only quest reagents (`DB/Vendors.lua`, from cMaNGOS `npc_vendor`).
Used at runtime for **Buy N X from Vendor** steps.

Empty lists are the token `n`.

## Profession-gated quests (`DB/QuestSkills.lua`, 0.17.39)

`S[questID] = { skillLineId, skillValue }`, from Questie's `requiredSkill`
(quest field 18) in the local data checkout, no download:

- `Game Dev/TrueLevel-data/questie-classic/classicQuestDB.lua`
  (sha256 `bd44f6353531b4fe3b95eab3d469bef64ab41503646c509db73813f309ab3ad4`)
- `Game Dev/TrueLevel-data/questiedb/foreverQuestDB.lua`, wins on a conflict
  (sha256 `621d4a1670232c047e7d171d8f1fdbd31581458935ee59dd70836016838dc942`)

```bash
luajit tools/build_skills.lua --data ../TrueLevel-data --out DB
```

Only quest IDs in `DB/Quest.lua` are written (141 at 0.17.39, both sources
agree). `QuestDB.skillOk` gates only on skill lines in `Compat.PROFESSIONS`,
and only on having the profession, not its level.
