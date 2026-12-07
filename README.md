# TrueLevel

A step-by-step leveling guide for **WoW: Forever** (Blizzard’s 2026 classic-era flavor). Short name, easy to rename: change the folder, the `.toc` filename, and the `## Title` line.

TrueLevel exists because step tracking that only increments a counter falls out of sync. This addon **never uses a step counter as source of truth**. Every login, reload, quest event, zone change, taxi, hearth, and level-up rebuilds a snapshot of the quest log plus completed-quest flags and walks the guide from the top.

## Install

1. Copy this folder into the Forever AddOns directory so the paths look like:

   `World of Warcraft\_forever_\Interface\AddOns\TrueLevel\TrueLevel.toc`

2. The folder name and the `.toc` filename must both be `TrueLevel`.
3. Restart the client (new addons are not picked up by `/reload`).
4. At the character select screen, enable **TrueLevel**. You do not need Questie or TomTom.

CurseForge flavor: **Forever**. Game version: **1.60.1**. TOC interface: **16001**.

## What you get

- A compact step window that sits next to the minimap / quest tracker: gold quest title, white objectives with live `0/8` progress, a one-line zone + coords + distance hint, a slim route bar, icon buttons with tooltips, a corner resize grip, and a right-click menu
- A waypoint arrow (on by default) with yard text, and the destination zone name when you are on another map
- A minimap button (drag around the rim; left-click toggles the window, right-click opens options)
- A real **Interface → AddOns → TrueLevel** options panel (scale, font size, backdrop opacity, arrow size, lock, minimap button, reset position)
- Per-character progress in SavedVariables
- `/tl resync` plus automatic resync on login if the displayed step no longer matches the log
- Auto guide pick by **faction + level**; `/tl guide <id>` locks, `/tl guide auto` unlocks
- Mid-route join: grey / earlier-bracket quests do not rewind you unless they are still in the log
- Guides:
  - **Human 1–10**, Northshire & Elwynn
  - **Alliance 30–45** (STV, Hillsbrad, Arathi, Desolace, Dustwallow, STV return, Swamp, Badlands, Tanaris start)
  - **Alliance 45–60** (lean: Feralas → Hinterlands → Searing Gorge → Azshara / Rogue 50 → Un'Goro → Felwood → Winterspring → Burning Steppes → WPL/EPL → Silithus)

## Slash commands

| Command | Effect |
| --- | --- |
| `/tl` | Toggle the window |
| `/tl next` or `/tl done` | Mark the current step done (for bind/train/goto) |
| `/tl prev` | Previous step (undoes skip/done, or pins an already-finished step) |
| `/tl skip` | Skip this step. Same-quest leftovers and `requiresQuest` follow-ups will not trap you. If you accept the quest anyway, the live log wins. |
| `/tl resync` | Recompute from level, zone, and quest log. Clears a Previous pin. |
| `/tl lock` | Lock or unlock dragging |
| `/tl arrow` | Toggle the arrow |
| `/tl scale 1.0` | UI scale, 0.7–1.6 |
| `/tl opt` | Open Interface options (TrueLevel) |
| `/tl minimap` | Toggle the minimap button |
| `/tl where` | Print current map id and coordinates (useful for adding steps) |
| `/tl guide` | List guides (current marked `*`) |
| `/tl guide <id>` | Lock this guide (overrides auto pick) |
| `/tl guide auto` | Unlock and pick again by faction + level |
| `/tl reset` | Clear skip/done overrides for this character on the current guide |
| `/tl debug` | Extra chat about resync |

## How tracking works

```
world snapshot          user overrides
(quest log, completed,  (skip, mark done,
 level, zone, xy)        display pin)
        \                /
         \              /
          v            v
     walk the guide from step 1
     current = first applicable unsatisfied step
```

| Situation | What happens |
| --- | --- |
| Reload / relog | Snapshot is rebuilt; completed quests and the log put you back on the right step |
| Quest done out of order | Later completed quests do **not** skip an earlier unfinished one |
| Abandon | Accept becomes current again (quest is not flagged completed) |
| Shared / escort accept | `QUEST_ACCEPTED` / log scan; accept is satisfied if the quest is in the log |
| Missed event | `QUEST_LOG_UPDATE` and login both recompute from the log, not from the event payload |
| Already finished the zone | Completed flags skip those steps |
| Skip a side quest | Later steps of **that** quest, and follow-ups listed in `requiresQuest`, are skipped. Unrelated quests are not |
| Drop in mid-route (e.g. 34 with a partial log) | Grey quests and earlier brackets are skipped unless that quest is in the log. A *later* guide quest in the log means you already moved on. Completed later quests do **not** skip earlier unfinished **required** ones. Optional leftovers still in the log (a Hillsbrad cloak while Dustwallow is in the log) are deferred, not current; `/tl prev` can pin one back |
| Level crosses a bracket | Unlocked characters auto-switch (30–45 → 45–60). Locked `/tl guide` stays put |

## Adding a guide

Guides are Lua tables. Engine code does not hard-code routes.

1. Read the header in `Guides/Format.lua`.
2. Copy `Guides/Alliance_Human_1_10.lua` as a template.
3. Register with `ns.Registry.register({ ... })`.
4. Add the file to `TrueLevel.toc`.
5. Use stable `id` strings on steps; SavedVariables keys off them. Do not renumber.

Minimal step:

```lua
{
  id = "n-783-a",
  kind = "accept",          -- accept | complete | turnin | goto | ding | bind | hearth | train | taxi | use
  quest = 783,
  title = "A Threat Within",
  text = "Talk to Deputy Willem in front of Northshire Abbey.",
  where = { mapID = 1429, map = "Elwynn Forest", x = 48.2, y = 42.8, npc = "Deputy Willem", coordsVerified = true },
  verified = true,
}
```

`x` / `y` are 0–100 map percents (`/way Elwynn Forest 48.2 42.8`). In game, `/tl where` prints the live map id and position.

## Tests

The step engine and display helpers run offline against a mock Forever `C_QuestLog`. Lua 5.1 (the language Forever uses):

```bash
lua tests/run.lua
```

No busted install is required. The runner covers accept/complete/turn-in, abandon, out-of-order quests, skips, previous, reload-style persistence, login resync, Human 1–10 placement, mid-route join at 34, leftover optional deferral (Theramore vs Bartolo), grey-quest skip, class gates, multi-zone bracket selection, and display helpers (where hint, `0/8` objectives, progress bar).

## Verified vs assumed

**Verified (docs / client data, not yet playtested in this repo):**

- TOC `## Interface: 16001` for Forever 1.60.1 ([Warcraft Wiki TOC format](https://warcraft.wiki.gg/wiki/TOC_format), ForeverMeta, several Forever addons)
- Forever is **not** Classic Era. It is vanilla-era content on the **modern** API (`C_QuestLog`, `C_Map`, `GetPlayerFacing`, `C_Timer`). Classic Era addons do not load.
- `WOW_PROJECT_ID` is `WOW_PROJECT_CAMELOT` (18). Install folder is `_forever_`.
- Elwynn Forest `uiMapID` **1429** (Forever client data, build 1.60.1.70888)
- Human 1–10 **quest IDs** in the shipped guide: Forever records on Questing.wiki / Wowhead Forever (checked 2026-09-28 to 2026-10-01). Deputy Willem **48.2, 42.8** and Marshal McBride **48.8, 41.6** are from those Forever records.
- Alliance 30–45 **quest IDs** for Stranglethorn (Nesingwary, Rebel Camp, Booty Bay, Bloodsail), Hillsbrad Alliance, Arathi Alliance, Desolace Alliance, and Rogue 20 / 50 class quests: Questing.wiki Forever records (2026-09-29/30) / Wowhead Forever
- Forever boats: Stormwind Harbor ↔ Auberdine; one-way loop Auberdine → Menethil → Southshore → Auberdine (no direct Menethil–Auberdine); Menethil left dock ↔ Theramore; Booty Bay ↔ Ratchet
- Zone `uiMapID`s used in 30–60 (STV 1434, Hillsbrad 1424, Arathi 1417, Desolace 1443, Dustwallow 1445, Tanaris 1446, Feralas 1444, etc.) from Forever 1.60.1 client data

**Assumed until in-game confirmation:**

- NPC/objective coordinates (Classic-era public map percents on Forever uiMapIDs). The UI labels them “coords unverified” unless `coordsVerified` is set
- Dustwallow, Swamp of Sorrows, Badlands, Tanaris, and the entire 45–60 file: Classic-era quest IDs, marked unverified for Forever
- Class letter quest IDs 3100–3105 and `Report to Gryan Stoutmantle` (109)
- Hearth spell ID `8690`
- Arrow yard estimate (`distance * 4.5`) is a rough map-percent conversion, not true yards. v0.2.0 used `Interface\Minimap\MinimapArrow` at 48px with **0.35 alpha on another map** and tiny `GameFontNormalSmall` distance, which is why the arrow was effectively invisible in Theramore while the step was still in Hillsbrad. v0.3.0 uses `Rotating-MinimapArrow`, full opacity, `GameFontNormal` yards (or the destination zone name off-map), and is on by default.
- `C_Map.SetUserWaypoint` / `C_SuperTrack` work; the custom arrow does not depend on them
- Fonts `GameFontNormal`, `GameFontHighlight`, `GameFontHighlightSmall` exist (retail-style UI)
- Forever secret-value restrictions should not affect this addon (no combat-log parsing, no unit health math)

**Deliberately omitted**

- Forever-only “Paxton’s stolen library” chain (quest IDs 91741+). It needs an in-game route before it belongs in a linear 1–10 guide.
- Fiora Longears (`1132`) — disputed on Forever; not used as a Desolace breadcrumb
- Alliance **10–30** (Westfall, Loch Modan, Darkshore, Redridge, Duskwood, Wetlands, Ashenvale, Thousand Needles). A level 29 Alliance character is sent to the 30–45 ding and waits.
- Full elite / dungeon / attunement side chains (Zul'Farrak, Uldaman, Maraudon Azure Key is optional)

Quest names, IDs, NPC names, and coordinates are facts. Step text is original. This addon does not copy code or guide wording from OpenXP, RestedXP, or other incompatible licenses.

## What’s next

- Alliance **10–30** in the same table format (Westfall through Ashenvale / Wetlands)
- Thicken 45–60 (more Un'Goro / Felwood / WPL cauldron returns, Forever-confirm IDs)
- In-game pass: leftover coordinates with `/tl where`, Dustwallow Forever IDs, Harbor boat slip
- Horde starter (Durotar 1–10) and Horde 30–60
- Optional Questie tooltip nicety (not required)
- CurseForge project + packager metadata once you publish

## License

MIT. See `LICENSE`.
