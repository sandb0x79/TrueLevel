# TrueLevel quest-DB sources

The files under `DB/` are generated. Do not edit them by hand.
Regenerate from the open server dump (primary) plus optional Questie
gap-fill:

```bash
tools/fetch_serverdb.sh /tmp/serverdb
python3 tools/extract_serverdb.py \
  --sql /tmp/serverdb/ClassicDB_1_12_1_z2815.sql.gz \
  --maps tools/vendor/conversion.json \
  --out tools/cache/server.lua

# Optional: Questie Forever as cross-check / 9xxxx fill
tools/fetch_questdb.sh /tmp/qdb-src

lua5.1 tools/build_questdb.lua \
  --src /tmp/qdb-src \
  --server tools/cache/server.lua \
  --recorded tools/cache/recorded.lua \
  --out DB

# Questie-free build (reports coverage lost):
lua5.1 tools/build_questdb.lua --no-questie --server tools/cache/server.lua --out /tmp/db-no-questie

# Extractor self-check: exits non-zero if gameobject or creature loot,
# or id-0 creature or gameobject spawns, stop resolving.
python3 tools/extract_serverdb.py --selfcheck
python3 tools/spawns.py --selfcheck

# Refresh only item-to-object links (I[] rows) from a new server.lua when
# the Questie snapshot a full build needs is not at hand, then the areas:
lua5.1 tools/refresh_item_links.lua --server tools/cache/server.lua --out DB
lua5.1 tools/build_areas.lua --out DB

# Refresh only spawns (N[]/O[] rows) after an extractor fix: --old is the
# server.lua the previous extractor wrote, --new the fixed one. Only rows
# that still equal the old server spawns are replaced; rows already equal
# to the new spawns are reported as "already current". Then the areas:
lua5.1 tools/refresh_spawns.lua --old server_before.lua --new tools/cache/server.lua --out DB
lua5.1 tools/build_areas.lua --out DB

# Vendor-only quest reagents (npc_vendor, no creature/object loot)
python3 tools/extract_vendors.py \
    --sql /tmp/serverdb/ClassicDB_1_12_1_z2815.sql.gz \
    --maps tools/vendor/conversion.json \
    --out DB/Vendors.lua
```

`tools/fetch_*.sh` is **not** required at addon load time. It only
refreshes GPL inputs when you rebuild `DB/`.

`tools/build_areas.lua` (also run from `build_questdb.lua`) clusters
packed creature/gameobject spawn coords into 1–3 circles per zone for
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
| `foreverBase*` + `foreverQuestFixes.lua` | QuestieDB `src/corrections/Forever/` | GPL-3.0 |

QuestieDB LICENSE.md also carries an “all rights reserved” disclaimer.
CurseForge lists the project as GPL-3.0, and the Questie team has
stated they are fine with GPLv3 forks of the data. TrueLevel is
GPL-3.0 so the combination is license-compatible.

## Recorded (in-game) and manual overlay

| Input | Where | Provenance |
| --- | --- | --- |
| Owner SavedVariables | `WTF\Account\<ACCOUNT>\SavedVariables\TrueLevel.lua` | `recorded` after `tools/ingest_recorded.lua` |
| `/tl export` string | same ingest tool | `recorded` |
| `tools/forever_overlay.lua` | this repo | `manual` (highest) |

Override hierarchy: **manual > recorded > server-db > questie**.

## Coordinate conversion

Mangos stores ADT world coordinates: **X north, Y west, Z up**.
Blizzard uiMap percents are 0–100 with (0,0) at the top-left of the
map texture. `tools/coords.py` uses `conversion.json` bounds:

```
pctX = 100 * (left - worldY) / (left - right)
pctY = 100 * (top  - worldX) / (top  - bottom)
```

If the map `changed` (Mulgore, EPL, Redridge, Stormwind assignment),
Forever scale/offset coefficients are applied. The smallest containing
outdoor map wins (Elwynn over Eastern Kingdoms). Points outside
−2..102 are dropped; survivors are clamped to 0–100 and clustered
to at most four points per entity per map.

Validated against Forever-verified Human 1–10 NPCs:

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

`ns._QD.Lv[npcId] = maxLevel` — sparse creature max levels for kill/loot
objectives (`DB/MobLevels.lua`, from Questie Forever npcData when present).
Used at runtime for kill-time / XP/min, not for the Later (level X) cutoff.

`V[itemId] = { name, buyCopper, { {npcId, name, mapID, x, y, faction}, ... } }`
— vendor-only quest reagents (`DB/Vendors.lua`, from cMaNGOS `npc_vendor`).
Used at runtime for **Buy N X from Vendor** steps.

Empty lists are the token `n`.
