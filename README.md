# TrueLevel

A self-contained leveling addon for **WoW: Forever** (Blizzard’s 2026 classic-era flavor). Short name, easy to rename: change the folder, the `.toc` filename, and the `## Title` line.

TrueLevel exists because step tracking that only increments a counter falls out of sync. This addon **never uses a step counter as source of truth**. Every login, reload, quest event, zone change, taxi, hearth, and level-up rebuilds a snapshot of the quest log plus completed-quest flags and walks the (curated or generated) route from the top. When your map is known, a zone-aware planner picks the next action from that unsatisfied set **plus the shipped quest database**: current zone first, pickups you qualify for, in-log completes at the nearest objective spawn, curated routes only as the zone-order backbone. Distant leftovers in the log are flagged out of the way instead of becoming the arrow destination.

You do **not** need Questie. The quest DB is built primarily from the
cMaNGOS classic world database (GPL-3.0). QuestieDB Forever is only a
build-time gap-fill for Forever-only 9xxxx content until our own data
covers it. See `tools/SOURCES.md`.

## Install

1. Copy this folder into the Forever AddOns directory so the paths look like:

   `World of Warcraft\_forever_\Interface\AddOns\TrueLevel\TrueLevel.toc`

   Release zips nest files under `TrueLevel/` (`TrueLevel/TrueLevel.toc`). Extract into `AddOns`, not into an extra wrapper folder. The zip does not include `tests/` or `tools/`.

2. The folder name and the `.toc` filename must both be `TrueLevel`.
3. Restart the client (new addons are not picked up by `/reload`).
4. At the character select screen, enable **TrueLevel**. You do not need Questie or TomTom.

CurseForge flavor: **Forever**. Game version: **1.60.1**. TOC interface: **16001**.

## What you get

- A compact step window that sits next to the minimap / quest tracker: gold quest title, white objectives with live `0/8` progress, a one-line zone + coords + distance hint, a slim route bar, icon buttons with tooltips, a corner resize grip, and a right-click menu
- A waypoint arrow (on by default) drawn from `Textures/Arrow3D.tga` (64-frame 8×8 sprite sheet of a gold 3D arrow lying on the ground: wide head, short slim shaft, fixed ~52° camera tilt; each heading fits in ~80% of its cell with a transparent margin; `SetTexCoord` picks the cell, no `SetRotation`; default size 64px). `Textures/Arrow.tga` is the flat fallback. Heading is still `atan2(dWest, dNorth) - facing`. World-pos yards on the same map; destination zone name when you are off-map; a short objective caption under the yards (on by default, Settings toggle). Kill / loot / object steps aim at the nearest edge of a spawn cluster; once you are inside (the window says **In area**) the arrow points at the nearest known spawn of a still-open objective, `32 yd` over `Bloodscalp Warrior` (0.16.4). Within 10 yd of the NPC of a talk step (accept, turn-in, buy, vendor, trainer or innkeeper) the arrow switches to `Textures/ArrowDown.tga`, our own render of the same gold arrow pointing straight down and spinning once every 1.5 s, until you are more than 13 yd away, with the yards still shown (0.17.3; `python3 tools/build_arrow_sheet.py --down` rebuilds it)
- Soft world-map area highlights for spread kill/loot/object objectives (1–3 clustered circles per zone from the spawn DB). The minimap gets a faint tint or rim tick when that area is in range. Pins stay on single points: NPC pickups, turn-ins, talk-to, and lone objects. Pins and areas clear when the step changes, completes, is skipped, or the quest is turned in / abandoned
- A minimap button (LibDBIcon-style: 31×31 button, round icon inside `MiniMap-TrackingBorder`; drag around the rim; left-click toggles the window, right-click opens options)
- A real **Interface → AddOns → TrueLevel** options panel (scale, font size, backdrop opacity, arrow size, lock, minimap button, map pins, area highlights and opacity, arrow objective text, auto-accept / auto-turn-in, efficiency mode, **Max quest level above you** (default +2), **Max quest level below you** (default 4), **Max mob level above you** (default +2), reset position)
- Level-fit scoring on every candidate (in-log, turn-in, pickup). Quests above **Max quest level above you** (default +2) stay in the log as **Later (level X)** and are never current, including in-log kills. Ready turn-ins of over-level quests still go. Ready turn-ins and on-level completes in the **current zone** beat any cross-zone travel; the planner only names the next hub (e.g. Stranglethorn / Rebel Camp) when this zone is empty of stay-work. `/tl why` names skipped over-level work. **Max mob level above you** (0.10.1, default +2) also holds a kill / loot step as **Later (level X)** when its *easiest* objective mob (lowest level among kill targets and drop sources placed in the step's zone or area, else all sources) is more than that many levels above you; one high outlier source never hides a quest whose easiest mob fits, and `/tl why` names the mob. The DB knows only each mob's max level, so targeting or mousing over an objective mob records its real level (account-wide, bounded; skull and hidden levels ignored) and that wins over the DB. Since 0.14.1 the same cap picks the area: each objective circle carries the level of the creatures it was built from (creatures more than 3 levels apart never share a circle, and a big circle with no spawn near its middle splits), and the arrow, **In area**, map highlight and map click use only circles whose easiest mob fits, nearest first; when none fit they show the easiest circle with a "(mobs level N+)" note.
- Far deliveries (turn-in, talk-to, complete-on-accept item quests like The Orc Report) are **held** while this leg still has objectives. `/tl why` says e.g. `Held: deliver when you return to Theramore with 2 other turn-ins`. Item/object-started quests show as optional loot hints. Vendor-only reagents (Soothing Spices) become a **Buy N X from Vendor (hub)** stop, routed like any other town stop, then the turn-in goes back to the quest NPC. Live `GetItemCount` skips the buy when the bags already have enough. Profession-crafted / AH-only objectives (Moonsteel Broadsword for Jarl Needs a Blade) sit under **Needs crafted item** and are never the main step until the item is in bags; the turn-in is then a normal step. `/tl skip` skips that whole quest, not one objective.
- A delivery that is nearer than the leg's nearest objective, or a short detour on the way there (250 yd), is not held and goes first
- **Hearth and flight paths** (0.8.0): the bind inn resolves to its zone (static inn table in `DB/Inns.lua`, plus learned on bind with coords), so **Hearth to X** shows when your hearthstone is off cooldown, you are bound in the destination zone, and the run is long. Opening a flight master records the nodes this character knows; with two known nodes from `DB/FlightMasters.lua` (both factions), the planner adds **Fly to X from Y (about N min vs M min running)** when the flight is clearly faster (at most 75% of the run and a minute saved), never inside your current zone and never while this zone still has on-level work
- **Travel legs, trainer reminders, other addons** (0.9.0):
  - The step window shows the leg sequence (`Walk to flight master Sentinel Hill > Fly to Lakeshire > Turn in X`, `Hearth to Theramore Isle > Talk to Morgan Stern`). A fly leg points the arrow at the origin flight master, and opening the flight map rings the destination node (FlightMapFrame, TaxiFrame fallback). A hearth leg puts `Hearth to X (N yd run)` under the arrow and shows a secure Hearthstone button with a cooldown swipe; it is created, shown and hidden only out of combat. A hearth on cooldown is ignored unless it is ready within 2 minutes (`Hearth ready in 60s`). The cooldown now reads the Hearthstone item first, which the Mainline spell read missed.
  - Opening your class trainer records its spells (level, cost, available / unavailable / known) and where it stands. Level-up reminders then name the exact new spells and total cost; before the first visit the only reminder is `New spells at your class trainer` on even levels, plus riding at 40. In the recorded trainer's zone, **Train at <city>** becomes the step when that zone has no on-level quest work; otherwise it is a line in the window. Skippable; Settings toggle **Trainer reminders** (on by default).
  - Standing at a listed innkeeper (`DB/Inns.lua`) in a hub that holds most of the zone's quest work, with your bind elsewhere, shows **Set hearth at X (talk to Innkeeper Y)**. Not repeated after a bind or a skip, and never ahead of on-level quest work here.
  - Other loaded addons that overlap a feature (Questie, TomTom, RestedXP, Zygor, Guidelime, Leatrix Plus and others, by folder name only) get one login line and toggles under **Settings > Other addons** to turn the TrueLevel side off. Nothing changes unless you choose it. `/tl addons` prints the report; `/tl addons mute` hides the login line.
- **Click a step line** (0.10.1): click the title, objectives, Next or Later line to open the world map on that step (nearest area for kill / loot work) with a TrueLevel waypoint, cleared like the other TrueLevel pins. In combat it prints the destination instead. Shift-click links the quest in chat. The resize grip no longer makes the window jump; the window now saves a top-left position.
- **Crowd-aware alternates** (0.10.0): while you stand inside the current kill / loot area, a 2 s ticker (never per frame) reads quest mobs tapped by someone outside your group, other players on the nameplates, and whether your objective count moved. Tapped quest mobs (or 3+ other players) plus no progress for 3 minutes inside the area shows `Crowded here: try <alternate> (N yd)`; `/tl why` lists the signals. The alternate is the best-ranked other on-level quest work outside the crowded circles (never grey, red, deferred, held or crafted-hold), else the recommended hub of a zone on the same continent; with none, no hint. A secret or unknown unit read is no signal, never a crowd. **Settings > Crowded objective: switch to the alternate for 10 min** (off by default) demotes the crowded step for 10 minutes, then it comes back. `/tl crowd` prints the signals
- The minimap button sits on the rim at the real minimap size and shape (LibDBIcon geometry, honours `GetMinimapShape`), and TrueLevel has an addon compartment entry on Mainline clients (left-click window, right-click options)
- **Clear instructions, skip with Undo** (0.11.0):
  - Turn-in, complete, use and buy steps for a quest that is not in your log are never current or Next, from any path (planner, guide walk, or a `/tl prev` pin).
  - No yards between continents. The window and arrow show `<Continent>: <travel hint>` instead (e.g. `Eastern Kingdoms: Boat from Theramore to Menethil Harbor`), from the step's `travel` field or the boat / zeppelin table in `Core/Travel.lua`, and the arrow points at the dock on your side.
  - Guide-author caveats (`dev = "..."`, such as "quest ID assumed from Classic") show only with `/tl debug`.
  - When your zone has no on-level work left, the step says so: **Dustwallow Marsh done for your level** / `Go to Rebel Camp (Stranglethorn Vale): <travel leg>`, with the arrow on that leg, plus one reason line (`Tanaris quests start at 43 (you are 34); Desolace has 12 on-level quests`). Optional curated steps elsewhere never outrank it, hubs a known flight reaches are preferred, and **Next** never names a goto into a zone whose quests are all Later at your settings.
  - Fly legs read `Walk to flight master Theramore > Fly to Gadgetzan > Run to Gadgetzan (about N min vs M min running)`, landing at the known node nearest the target, arrow on the origin master.
  - On a flight path (`UnitOnTaxi`, listed in `/tl apicheck`) the step is **In flight to <node>** with the step after landing as Next; nothing is re-planned until you land.
  - Every skip (button, `/tl skip`, `/tl skipstep`) acts on the step the window shows and goes on a per-character undo stack (newest 20). An **Undo** button shows for 10 s; `/tl undo` reverts the last skip. Skipping a quest hides every generated step for it (DB buy / complete / turn-in included).
  - **Skipped (N)** in the window: click to list skips and unskip one (`/tl skipped`, `/tl unskip <n>`).
  - **Auto-skip grey quests** (Settings, on by default): grey quests not in your log never become steps; grey quests in your log are named once in chat (`Grey: abandon or finish? X`) and never forced.
- **Leveling timer** (0.12.0): a footer line in the step window, `Lv 34: 41m  |  12.3k XP/h  |  next in 52m` (Settings **Show leveling timer**, on by default). Time on a level counts only while you are logged in and not AFK (`UnitIsAFK`; the line says `AFK (paused)`), so a break does not crater the rate. XP/h is the last 30 active minutes, or the whole session when shorter, and shows after a minute of play. XP comes from `UnitXP` / `UnitXPMax` on `PLAYER_XP_UPDATE` and `PLAYER_LEVEL_UP`, with the ding rollover counted once whichever event lands first; a missing or secret value is no signal. `/played` is not read, so the level you were on when TrueLevel first saw you is marked partial. Per-character history (seconds per level, ding timestamps) lives in SavedVariables. Logic is in `Core/Timer.lua`, tested with a fake clock.
- **Vendor stops** (0.13.0): at any merchant TrueLevel sells grey items (Settings **Auto-sell grey items**, on by default; at most 40 per visit, each slot re-read before it is sold, stops when the window closes) and repairs when you can afford it (**Auto-repair**, on), printing the copper earned and the repair cost. Nothing is sold or repaired in combat lockdown. Below a durability threshold (default 30%) a low-priority **Repair at X** stop appears; hunters get an ammo stop below 200 and everyone from level 6 a food stop (mana classes also water) below 10, naming the level-appropriate vendor item. Mages get no food or water stops. Stops only point at a merchant in your own zone: beside it they beat far steps but never a nearby quest step; otherwise they ride along as a window line (the merchant in your next step's zone, or "the next merchant"). Each stop is skippable. Merchants are learned on every visit (name, spot, repair, ammo, food, water) per faction; innkeepers serve food and water before any visit. `/tl vendor` prints junk value, durability, ammo and food / water counts. Logic is in `Core/Vendor.lua`.
- **Class quests** (0.14.0): quests for your class and race (the RequiredClasses / RequiredRaces masks from cMaNGOS `quest_template`) are ordinary candidates when level-eligible, with a "Class quest" reason in the window; other classes' and races' quests are never shown or auto-accepted, from any source. A class quest in your zone or the zone you are working toward obeys the usual distance rules; one elsewhere (a trainer in a capital) is a window line, "Class quest available: <title> in <zone>", and becomes the step only when your zone is done. A chain is offered from its head. Settings **Include class quests** (on by default); each one is skippable. An unknown or secret class means no filtering.
- **Target list** (0.15.0): kill / loot steps show `Targets: Crystal Spine Basilisk` in the window: the step's objective creatures (kill targets and loot-drop sources) plus the Next step's when it is a kill / loot step in the same zone, filtered by the same mob-level rule as the area circles, the current step's creatures first (lowest level first) and the Next step's only in the slots left over, at most 4. A secure **Target** button left of the hearth button runs `/cleartarget [dead]` then `/targetexact <name>` (most wanted name last, 255 characters max); keybinding **Target quest mob** under Key Bindings > AddOns. Its text and visibility change only out of combat; a change in combat waits for combat to end. The list holds only creatures of still-open objectives, creatures that spawn on your map first. Names come from the English database (enUS client); a name containing `;`, `[` or a line break is left out of the macro. `/tl target` prints the list; `/tl target macro` creates or updates the per-character macro `TLTarget` out of combat (an account-wide macro of that name is left alone). Logic is in `Core/Targeting.lua`.
- Quest-mob marking (0.15.0) was removed in 0.16.1 because the client blocks `SetRaidTarget` for addons.
- Re-planning is faster (0.16.2): one re-plan on a full quest log in Stranglethorn Vale dropped from about 17 ms to about 5.5 ms in the offline benchmark (`luajit -joff tools/bench_resolve.lua`), and the map-position calls to the client per re-plan from 1878 to 37.
- `/tl perf [n]` (0.16.3, log 0.16.5): times n re-plans in a row in game (default 3, 1 to 10) and saves each run to `TrueLevelAccountDB.perfLog` (newest last, last 20 reports): total split into capture, planner and the rest (render, arrow, map overlay, targeting, party), wrapped call count, and the 25 costliest Compat wrappers, client API calls and planner or UI functions with call counts. Chat gets one line; `/reload` writes the log. `/tl perf chat` prints the short report for the last run, `/tl perf clear` empties the log. Out of combat only; every wrapped function is put back after each run, also when the re-plan errors, and the client's own tables are never written.
- 0.16.6 re-plan: per-resolve step facts (level band, mob fit, deferred, grey, deprioritize, leg work), per-id DB memos, remapped spawn lists kept across re-plans and a stepYards memo cut the wrapped calls of one re-plan from about 63,000 to 23,000 on the Stranglethorn bench world. `/tl perf light` times only functions called at most 100 times per re-plan and just counts the rest; every run now measures its wrapper cost at the start and saves it with an overhead estimate.
- 0.16.7 no re-plan hitch: a re-plan started by the game (quest log, zone, level, bags, target, combat end, crowd check, party) is spread over several frames in slices of about 3 ms instead of running 30 to 45 ms in one frame, so the window, arrow and buttons update about 0.1 to 0.2 s after the event. Slash commands, Skip, Undo, Resync, Settings and `/tl perf` still re-plan at once, and so do quest accept and turn-in. Logic is in `Core/Replan.lua`; `tools/bench_resolve.lua` prints the longest slice.
- 0.16.8 in-area arrow skips spots you already checked: the database only knows where a mob can spawn, so a spawn spot you walk within 25 yd of, or one of that mob's spots within 40 yd of you when quest progress arrives, is skipped for 5 minutes and the arrow points at the next nearest unchecked spot. Checked spots last for the session (not saved) and survive re-plans. When every known spot is checked the arrow stays faded and points at the one that comes back first. Progress comes from quest objective updates (0.17.2; the combat log was dropped); constants `VISIT_YARDS`, `KILL_YARDS`, `RESPAWN_SECONDS` in `UI/Arrow.lua`.
- **Suggestion log** (0.17.0): to measure whether suggestions get better, each character keeps a local log of the last 500 top steps in `TrueLevelCharDB.stats`: quest, step kind (accept, complete, turnin, goto, taxi and so on, as the planner names them), map, level, when it was shown and when it ended, XP gained meanwhile (from the leveling timer, no extra XP reads) and an outcome. A record opens when the top step changes and closes when it changes again. Outcomes: **done** (its own quest progressed, was accepted or turned in while it was top, or the planner reads it as satisfied when it leaves the top: arrived, objectives done, level reached), **other** (progress on a different quest: you went off-plan), **skipped** (`/tl skip` or the Skip button), **replaced** (a re-plan swapped it with no progress). A step still open at logout is closed as logout and left out of the rates. A login more than 10 minutes after the last logged activity starts a new session; a quicker reload keeps it. `/tl stats` prints this session and the earlier sessions together: follow rate (done / (done + other)), skip rate, XP/h (over the records' non-AFK time) and the median minutes per done step by kind, in at most 5 lines; `/tl stats reset` clears the log. It works only on a top-step change, a quest progress event and a skip, never per frame, and nothing in it is sent anywhere (party sync does not read it). Logic is in `Core/Stats.lua`.
- **Blocked-call log** (0.17.1): `Core/Blocked.lua` loads first and listens for the client's ADDON_ACTION_FORBIDDEN and ADDON_ACTION_BLOCKED from file load. A blocked TrueLevel call is saved to `TrueLevelAccountDB.blocked` (last 20: function, time, combat flag, last 15 events handled) and chat prints one line; `/tl blocked` shows the newest 5, `/tl blocked clear` empties it. Survives a restart, unlike the taint log.
- **Combat log dropped** (0.17.2): the login popup "TrueLevel has been blocked from an action only available to the Blizzard UI" came from registering `COMBAT_LOG_EVENT_UNFILTERED` (added in 0.16.8), which this client restricts for addons; a `pcall` around `RegisterEvent` does not stop the popup. The registration, `Compat.combatLogKill` and its `/tl apicheck` row are gone. Kill marking now uses quest objective updates (`QUEST_WATCH_UPDATE`, `QUEST_LOG_CRITERIA_UPDATE`): any objective update while an in-area list is built marks every cached spot within 40 yd of you checked (`Arrow:markProgress`). `Events.RESTRICTED` lists events that are never registered, and `tests/restricted_events_spec.lua` fails if a handler for one is added.
- **Log cleanup** (0.17.4): `/tl cleanup` (or "Log cleanup" in the window's right-click menu) lists quests in your log the current plan does not use, with the reason (`Gray: 8 XP`, `Kalimdor: not on route until level 40`, `Dungeon quest (level 27): the plan skips it`, `No data for this quest`); class quests, item-started quests, quests with objective items collected, chain steps used later, ready turn-ins and the current step are never listed. TrueLevel never abandons on its own: Abandon opens TrueLevel's own confirm and only its Yes abandons, out of combat only. When the log is at the cap (or one short) and the planned pickups will not fit, the window shows `Quest log full: /tl cleanup`.
- **Mount savings** (0.17.5): from level 30 until riding is learned the window shows `Mount: 23g / 120g, on track for 40` (or `about 18g short at 40`, `97g to go` at 40, `enough saved`). Target is riding training plus the cheapest mount: an estimate (100g training, 20g mount; WoW: Forever guides disagree on the mount, so the higher figure) until you open the riding trainer or a mount vendor, whose listed price (any reputation discount included) is saved per character and wins. Gold/h counts only money gains over non-AFK time (any gold gain counts as income, including mail and trades), this session and across sessions; with the leveling timer's XP/h it projects your gold at 40. Computed per re-plan and on `PLAYER_MONEY`, never per frame. Settings **Mount savings line** (on by default); `/tl mount` prints the breakdown. Riding detection reads English names as a fallback. Logic is in `Core/Mount.lua`.
- **Arrow in combat** (0.17.6): with **Hide window and arrow in combat** on, the arrow stays hidden for the whole fight, even when kill progress re-plans mid-fight. With it off, an in-area step shows a faded `In combat` instead of aiming at another spawn spot (unless a targeted or visible objective mob matches, then it reads `<name>: targeted` as usual), and normal aim returns when combat ends; travel and talk steps keep pointing. A loading screen or `/reload` mid-fight resyncs the combat state, so the arrow and window never stay hidden after the fight.
- **Window model** (0.17.7): the guide window is now built from one ordered list of rows (`Display.windowModel`), each tagged Now, Soon or Info in a data table (`Display.ROW_TIERS`), ahead of the tiered window in `docs/plans/2026-12-08-guide-window-design.md`. The window looks the same. Fix: Font scale now also resizes the travel, reminder, party and Skipped lines.
- **Arrow hunts by what you find** (0.17.8): on kill and loot steps a targeted or visible quest mob is named anywhere, not only in the area. Kill and mob-loot progress records where you stood as a learned spawn spot (8 per quest per zone, oldest dropped; never as a ghost or on a flight), merged live into the area. A kill-more-than-one objective is never tagged a single spawn. In the area the arrow fades to "Hunting: <objective> have/need" and only points at the nearest unchecked spot after 60 s with no progress (paused in combat).
- **Tiered window** (0.17.9): the guide window reads as three blocks split by thin dividers: Now (the step, big type), Soon (Targets, Next and Pick up with a muted label column) and Info (everything else, grey and smaller). Urgent reminders (quest log full, crowded, repair below your threshold, a party member's "They need") jump up into Soon. The window sizes itself to its rows and never draws over the buttons; rows that do not fit are counted on a "+N more" line. The distance on the Where line now follows you live and always matches the arrow, and the arrow says "Click <name>" when a quest giver or turn-in is an object (a book, a chest, a poster).
- **Info footer folds** (0.17.10): the Info block collapses to one or two grey summary lines such as `Later 1 · Away 1 · Train · Mount · Skipped 3`; hover it for every Info line in full, click it or the `[+]` to expand, `[-]` to fold it back. Collapsed by default and remembered per account (Settings: **Collapse the Info footer to a summary line**). Urgent reminders still show in Soon while it is folded, and party members fold into `Party 2` while "They need" stays in Soon.
- **Accept steps wait on prerequisites** (0.17.11): a guide or DB accept step is offered only once the quest data says its earlier quests are done (a quest skipped with /tl skip counts as done, and a quest the game is offering right now always passes). Blocked steps show "waits on <quest>" in /tl why. 27 guide accept steps gained their missing requiresQuest, and four chains gained their in-between quest (Favor for Krazek, Paval Reethe, Vimes' Black Shield, Return to Chillwind Camp).
- **Long lists show "+N"** (0.17.12): Pick up and Targets show three names, Later and Away show one, then "+N" for the rest; hover any list row for the full list, with its count in the tooltip title.
- **Objectives toggle** (0.17.13): `/tl addons off objectives` (or Settings, Other addons, on the Questie row) hides the objective counts in the window when another addon already shows them. On by default.
- **Settings pages** (0.17.14): Options, AddOns, TrueLevel now has short sub-pages (General, Window, Arrow & map, Route, Automation, Vendor & restock, Party, Other addons, Advanced). Every option has a hover tooltip naming its slash command. General has Tools buttons (Log cleanup, Why this step, Skipped quests, Resync, Help), also in the window menu.
- **Tablets and arrow** (0.17.15): Kurzen's Mystery points at each open tablet (Bal'l Ruins, Vile Reef, Zul'Kunda) instead of one spot; the quest-item to object links from the DB extractor are fixed for the tablets, and a guard spec blocks new bad links. The arrow keeps pointing at the objective while a mob is in view (the mob shows as a caption), and unrelated mobs no longer trigger a notice.
- **Givers with nothing to offer** (0.17.16): right-click a pick-up's giver up close and if no dialogue opens within 2 seconds, or the NPC opens one quest window directly (no chat menu), TrueLevel treats its other expected pick-ups as not offered and moves on; /tl why says "<NPC> had nothing to offer". The quest comes back the next time that NPC lists it.
- **Quest item links rebuilt** (0.17.17): the quest DB's item-to-object and item-to-mob links were regenerated from the cMaNGOS classic-db dump with a fixed extractor (412 object links corrected). The extractor now exits with an error if loot links fail to resolve, and a guard spec blocks bad links from returning.
- **Skips no longer unlock chains** (0.17.18): a skipped quest no longer counts as done for the quests after it. Followers wait (/tl why: "X waits on Y (skipped)") unless their NPC actually offers them. Completion checks are cached and fall back per quest when the bulk list comes back empty; /tl apicheck shows the completion APIs.
- **Missing mob spawns filled** (0.17.19): the DB extractor now resolves spawns the classic-db dump stores in side tables (creature_spawn_entry, gameobject_spawn_entry, spawn groups); 150 mobs and 13 objects gained locations, including Shadowmaw Panthers. One shared spawn reader serves every extractor, and a spec fails if a guide sends you to a mob with no spawns.
- **No doubled counts** (0.17.19): Forever objective text puts the count first ("2/10 Shadowmaw Panther slain"); the window and arrow no longer show it twice.
- **No giver fallback for unknown objectives** (0.17.20): when the data has no location for an objective, the window says "<item>: location not in data" and the arrow stops pointing at the quest giver. TrueLevel now learns spots where you loot those items (never at the AH, mail, bank, a vendor or a trade).
- **More Forever objective locations** (0.17.21): Forever quest objectives refreshed from QuestieDB; quests with no objective located drop from 772 to 456. Classic quests unchanged.
- **Arrow holds where you get kills** (0.17.22): each kill or loot progress marks a hot spot; for a minute of hunting after it the arrow keeps you within 60 yd of it instead of sending you to a far database spawn.
- **Exploration objectives** (0.17.23): 157 quests carry their exploration spot (DB/Triggers.lua, from QuestieDB); the arrow aims at it once it is the last open objective, and an exploration objective with no spot says "location not in data" instead of pointing at the giver.
- **Excelsior text** (0.17.24): the Elder Saltwater Crocolisk step says northwest coast, where its spawns are.
- **Set hearth suggestions** (0.17.25): 26 more innkeepers (from the server data, faction-aware), and the reminder fires when the inn is the zone's busiest pickup and turn-in hub, e.g. "Set hearth at Booty Bay (talk to Innkeeper Skindle)".
- **Not-offered stays put** (0.17.26): a quest the giver did not offer is no longer suggested again on every level-up when you already had its level; it comes back only if you were below its level, or when the giver offers it.
- **Colour-coded Info** (0.17.27): the expanded Info lines are a bullet list, each line and its bullet in its own colour (hearth light blue, train green, mount gold, vendor light yellow, class quests orange, party blue-violet, a crafted-item need rose, later and away light grey, skipped and the level timer dim grey); the collapsed summary colours each word the same way.
- **In-flight destination** (0.17.28): "In flight to X" names the node you actually clicked (the taxi slot, not the flight map's list order, which once named Sentinel Hill on a Booty Bay to Stormwind flight); when no name can be read it says plain "In flight", and a node left from an earlier flight is cleared on a new flight, login or reload. The flight-map ring follows the same rule.
- **Trainer visit clears the reminder** (0.17.29): WoW: Forever lists trainer spells as name, type, level, rank (not classic's name, rank, type), so no visit was ever recorded and "New spells at your class trainer" stayed after training; both orders are read now, and `C_Trainer.GetTrainerType` decides class versus profession or pet trainer (an unknown answer counts as class). Any class trainer visit hides the generic line until your next level, even when the list cannot be read, and an empty list after training means nothing is due. `/tl trainer` with the trainer window open prints which API answers, the raw trainer-type answers, the service count and the first 5 rows; elsewhere it prints the saved visit. Run it at your next trainer visit if the line misbehaves.
- **Class quest hints respect faction** (0.17.30): a class mask naming 3 or more classes (Winter Veil's "A Gently Shaken Gift") is an event quest, not a class quest, and a class quest with no race mask that starts in the other faction's capital or starting zone is no longer offered, so a new dwarf priest is not sent to Orgrimmar.
- **Timed quests come first** (0.17.31): while a quest in your log has a running timer ("Scalding Mornbrew Delivery"), its turn-in (or its objective, when not done yet) is the step ahead of everything else, and the reason line shows the time left at the last update ("Timed quest: 1:36 left, do it first"). Escorts come next: an escort in progress stays the step, and a finished escort's turn-in is pinned the same way (escorts are the DB/Escorts.lua list plus any quest the client tags "Escort"). Order: the soonest timer, then an escort in progress, then a finished escort's turn-in. A failed, skipped or expired quest is not pushed. Timers are read from `C_QuestLog.GetTimeAllowed`, falling back to `GetQuestTimers`, and re-read on `QUEST_TIMERS_CHANGED`.
- **Caves** (0.17.31): a step whose target is inside a known cave (hand-curated `DB/Caves.lua`, seeded with the Coldridge Valley troll cave for "The Stolen Journal") shows a grey "in cave, entrance at x, y" note, and the arrow aims at the cave mouth ("Cave entrance") until you are at it or inside. New file in the TOC: restart the client, a `/reload` does not load it.
- **Empty givers let go** (0.17.32): a giver whose gossip opens with no quests ("Greetings, traveler." from Eric Brighthammer in Kharanos after the Camping 101 quests you can take) now ends the "Talk to" step: the list is read again half a second later, and if the window is still open and still empty, every pickup that giver still had (guide steps and the quest-DB pickups alike) is set aside as not offered. A later gossip that offers one brings it back. Camping 101 quests also need their profession: on an English client the skill list is read, and "Camping 101: Leatherworking" is only suggested when you know Leatherworking.
- **Professions read on Forever** (0.17.33): WoW: Forever's skill list comes back empty, so the Camping 101 gate never closed. Professions are now read from `GetProfessions` when the client has it, then the skill list, then the profession rank spells you know (Apprentice through Artisan, any locale); when none of them answers, nothing is gated. `/tl probe` prints which source answered and what it found, the open NPC window (kind, whether the list API answered, how many quests it lists), the last window with its empty-list re-check, and the not-offered marks for your target or the last NPC.
- **Skill objectives are side lines** (0.17.34): an objective like "Raise your first aid skill to 20" (every Camping 101 quest, and any quest whose objective text reads "Raise your <skill> skill to <N>") is done anywhere, so it is no longer the main step or the arrow target. It shows as a Skill line in the window ("Camping 101: First Aid: raise First Aid to 20 (craft anywhere)"); a quest with other open objectives keeps its step for those, and once the skill is reached the turn-in is routed as usual. An unfinished objective also no longer reads "1/1" (WoW: Forever reports that count before the skill is reached).
- **Town stops first** (0.17.35): while you are in a town (within 250 yd of its innkeeper), the ready turn-ins and required pickups there come before any objective whose area lies outside the town, nearest first. In Kharanos, "Beer Basted Boar Ribs" and the airfield pickups now come before the Grizzled Den for "Flintfire's Shipment". A running quest timer or an escort still comes first, and a turn-in elsewhere in the zone is never pulled in. A quest hub with no inn (three or more quest givers within 60 yd of their centre, such as Anvilmar) counts as a town with a 120 yd radius. Once one of its stops is your pick, a town lasts 50 yd past its radius so the arrow does not flip at the line, and a town stop is never more than 300 yd from you.
- **Crowd switch ends with its quest** (0.17.38): a crowd demotion (auto-switch on) now ends as soon as the crowded quest has no open objectives (turned in, ready to turn in or abandoned), not only after its 10 min. Before, a turned-in "Those Blasted Troggs!" kept every Gol'Bolar Quarry objective demoted, and the main step became "Talk to Jemma Quikswitch" 900 yd away in Ironforge.
- **Event quests and absent givers** (0.17.39): holiday quests (Winter Veil, Darkmoon Faire, Lunar Festival and the rest) and Scourge Invasion quests are pickups only while the in-game calendar shows that event today; no calendar answer hides them. The list is generated from Questie by `tools/build_events.lua` into `DB/Events.lua`. A quest already in your log is never hidden. Separately, when you wait alive and out of combat within 30 yd of an event pickup giver's spot for about 20 s and the giver never shows up as your target, mouseover or a nameplate, the pickup is set aside as not offered for up to 10 min, this session only (`/tl why` names it; talking to the giver, a zone change or a level-up brings it back). Since 0.17.46 every NPC giver is watched: ordinary givers on a 45 s wait per spot (paused while any NPC or service window is open), and a giver with several spots in the zone sends the arrow to its next spot before the pickup is set aside. `/tl probe` prints today's calendar holidays as TrueLevel reads them (English titles; the Darkmoon Faire also by icon). Profession pickups: every quest Questie marks with a required skill (141, generated by `tools/build_skills.lua` into `DB/QuestSkills.lua`) is suggested only when you have that profession, for example Supplying the Front (Blacksmithing); weapon skills and riding never gate.
- **Objective mob in sight** (0.17.6): the game gives addons no position for hostile mobs, so on an in-area step the arrow used to aim at a far unchecked spawn spot while the mob stood in front of you. Now, when your target is a live, attackable mob not tapped by someone else and named by an open kill objective (the current step, or any log quest with spawns on this map, the same source as the Targets line), the arrow fades and reads `<name>: targeted`; a matching mob on a visible nameplate reads `<name> in view`. Untarget it, or kill it, and normal aim returns.
- 0.16.11 Targets order: the current step's creatures always come first and the Next step's only fill the slots left over. Before, one lowest-level-first sort ran over both steps, so on Tiger Mastery (Elder Stranglethorn Tiger, level 35) with Next Bloodscalp Ears the four level-34 Bloodscalps took every slot and the tiger was missing; the Target button macro follows the same order (the current step's most wanted name runs last).
- 0.16.10 review fixes: (its combat-log kill marking was replaced in 0.17.2, see below) expired checked spots are dropped on each re-plan.
- 0.16.9 corpse arrow: while you are a released ghost (`UnitIsGhost`) the arrow points at your corpse, `Your corpse` under the yards at full alpha; with the corpse on another map or not known yet it is faded with `other zone`. Dead but not released, the arrow is unchanged. The corpse is read once per death (`C_DeathInfo.GetCorpseMapPosition` on your map, then its parent; a miss is retried on a map change or after 5 s), so a tick costs no more than the step arrow; `PLAYER_DEAD`, `PLAYER_ALIVE` and `PLAYER_UNGHOST` drop it and the arrow returns to the step. Both APIs are listed in `/tl apicheck`; the step window is unchanged.
- **Party sync** (0.16.0): TrueLevel users in the same party (not a raid) share level, map, current step and quest-log progress over addon messages (prefix `TrueLevel`, channel PARTY only, protocol v1, each message at most 250 bytes), sent on change at most once per 3 s with a 60 s heartbeat. The window shows a **Party** block: `Name (lvl): <their current quest>`, `Shared: <quests in both logs>` and `They need: <title> (2/8)` for a shared quest where a member is behind you. Names come from your own party unit reads and titles from your own database; received text is never shown. Only senders who are party1 to party4 are accepted; every field is parsed strictly (exact field counts, numbers within range, at most 40 quests and 4 members) and anything else is dropped; members expire after 5 minutes of silence or when they leave. **Party-aware routing** (on by default) adds a small score bonus to steps of quests you share with a member in the same zone; it never changes the distance bands, never pulls you to another zone and holds no turn-ins. If the client refuses to send (trial accounts cannot send addon messages) chat says `Party sync unavailable (trial account or blocked)` once and sending stops for the session. Party sync is on by default. What is shared: your level, map, current quest step and quest-log progress (quest ids with counts), nothing else, and only with TrueLevel users in your home party; it pauses in raids and instance (LFG) groups. To turn it off, untick **Party sync** in Settings, which stops sending and ignores incoming messages. Settings **Party sync** and **Party-aware routing**; `/tl party` prints members and send status. Logic is in `Core/Party.lua`.
- Fully standalone: no Dependencies line, and a test fails if any file other than the name table in `Core/Coexist.lua` references another addon
- Per-character progress in SavedVariables
- `/tl resync` plus automatic resync on login if the displayed step no longer matches the log
- Auto guide pick by **faction + level**; `/tl guide <id>` locks, `/tl guide auto` unlocks. Brackets with no curated file (Alliance 10–30, Horde, Thousand Needles, …) use the quest DB automatically
- Mid-route join: grey / earlier-bracket quests do not rewind you unless they are still in the log
- A compact Forever quest DB (all 1–60 quests, both factions) used for eligibility, chains, starters/enders, objective coordinates, and clustered area circles for kill/loot/object steps
- Guides (curated backbone + speed tricks; the DB fills every other zone):
  - **Human 1–10**, Northshire & Elwynn
  - **Alliance 30–45** (STV, Hillsbrad, Arathi, Desolace, Dustwallow, STV return, Swamp, Badlands, Tanaris start)
  - **Alliance 45–60** (lean: Feralas → Hinterlands → Searing Gorge → Azshara / Rogue 50 → Un'Goro → Felwood → Winterspring → Burning Steppes → WPL/EPL → Silithus)

## Slash commands

| Command | Effect |
| --- | --- |
| `/tl` | Toggle the window |
| `/tl next` or `/tl done` | Mark the current step done (for bind/train/goto) |
| `/tl prev` | Previous step (undoes skip/done, or pins an already-finished step) |
| `/tl skip` | Skip the current **quest** (pickup, every objective, and the turn-in). Persisted per character until `/tl unskip`, even if the quest stays in the log. |
| `/tl skipstep` | Skip only this step (old behavior). An unready turn-in still will not become current. |
| `/tl unskip` | Undo the last skip and clear a per-character “not offered” mark. `/tl unskip <n>` unskips entry n of `/tl skipped`. |
| `/tl undo` | Same as `/tl unskip` (the window's Undo button, shown 10 s after a skip). |
| `/tl skipped` | List skipped quests and steps, numbered. |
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
| `/tl arrowdebug` | Print player/target map and world positions, facing, bearing, and rotation |
| `/tl addons` | Other loaded addons that overlap TrueLevel. `/tl addons off <feature>` / `on <feature>` (guide, autoquest, arrow, pins), `/tl addons mute` |
| `/tl crowd` | Crowd signals for the current kill / loot area: inside, quest mobs tapped by others, other players, seconds without progress, the alternate, auto-switch and any demotion |
| `/tl party` | Party sync: send status, then each synced member with addon version, level, map, quest count and last seen |
| `/tl target` | Quest mobs for the current step (and a same-zone kill / loot Next), current step first, then lowest level. `/tl target macro` creates or updates the per-character `TLTarget` macro (out of combat) |
| `/tl timer` | Time per level (ding to ding, logged in and not AFK; `*` marks a level TrueLevel did not see start) and session stats: active time, XP gained, session XP/h, last-30-min XP/h and the next-level estimate. `/tl timer reset` clears the session stats and keeps the per-level history. Session stats also reset on /reload or relog |
| `/tl stats` | Suggestion log: this session and earlier sessions, follow rate, skip rate, XP/h, median minutes per done step by kind. `/tl stats reset` clears it |
| `/tl apicheck` | Print which Mainline C_ functions, classic globals and `issecretvalue` exist on this client |
| `/tl why` | Print the pick reason (including **Held: deliver when you return to …**), then the top planner candidates with distance, score, flags, chain remainder, and **Later (level X)** for over-level in-log quests |
| `/tl perf [n]` | Time n re-plans (default 3, out of combat) and save them to `TrueLevelAccountDB.perfLog` (last 20 reports; one chat line, `/reload` writes it). `/tl perf chat` prints the old short report for the last run, `/tl perf clear` empties the log. Debug only; everything it wraps is restored |
| `/tl recorder` | Recorder status. `/tl recorder on` / `off` to toggle (on by default) |
| `/tl export` | Copyable recorder string. Nothing is sent anywhere. |
| `/tl news` | What's new in the latest updates. A short note also prints once after each update (Options > General turns that off). The full history is in `CHANGELOG.md` |
| `/tl profile export` | Copyable profile string: your settings and this character's skipped quests (see below) |
| `/tl profile import` | Opens a box to paste a profile string into, then Import |

## Moving your setup to another PC (0.17.36)

On the old PC, type `/tl profile export` (or Options > TrueLevel > Advanced > Export profile), press Ctrl+C on the highlighted string, and get it to the other PC however you like (a note, a message to yourself). On the new PC, log in the same character, type `/tl profile import`, paste with Ctrl+V into the box and press Import. Chat prints what came in, such as "Imported 5 changed settings, 12 skipped quests", plus one line for every automation setting the import changed (auto accept, auto turn-in, auto repair, party sync and so on) with its old and new value, and the route re-plans. Import is refused during combat.

- **What travels:** every TrueLevel setting except the guide window's screen position (`point`, which depends on the screen) and whether the window is hidden, plus this character's skipped quests (each guide's skips go back to the same guide) and its "not offered" marks.
- **What does not:** the window position and size, the recorder data (use `/tl export`), the leveling timer, the suggestion log and the mob-level cache.
- **Safe to paste:** the string starts with `TLP1|` and ends in a checksum, so a string cut short or changed is refused with one line in chat and nothing changes, and so is a string with more than 2000 skipped quests or 2000 marks. Unknown settings, values of the wrong type, quests missing from the quest database and unknown guides are skipped, every value goes through the same limits as the Options sliders, and skips and marks are only ever added: an import never unskips anything.

## How tracking works

```
world snapshot          user overrides
(quest log, completed,  (skip, mark done,
 level, zone, xy)        display pin)
        \                /
         \              /
          v            v
     walk the guide from step 1
     (progress counts + skip reasons)

     if mapID is known:
       Planner scores unsatisfied *guide* steps
       plus DB candidates (eligible, prereqs met, not dungeon/repeatable)
       focus = current zone if it has work
                else next backbone zone (curated order, else DB faction order)
       current = best same-zone action
                 (in-log complete/turn-in, then pickup)
                 complete arrows use nearest objective spawn
       pickups = other accepts here you qualify for
       away    = in-log quests whose zone is not focus
                 (grey / far leftovers)
     else:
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
| Drop in mid-route (e.g. 34 with a partial log) | Grey quests and earlier brackets are skipped unless that quest is in the log. A *later* guide quest in the log means you already moved on for skip logic. The **displayed** step prefers work in your current zone: pickups you qualify for, then completes/turn-ins you already have here. Stromgarde Badges still in the log while you stand in Theramore is tagged out of the way, not current. `/tl prev` can pin a leftover back |
| Level crosses a bracket | Unlocked characters auto-switch (30–45 → 45–60). Locked `/tl guide` stays put |

## Quest database (v0.6.0)

`DB/Quest.lua`, `DB/Spawns.lua`, `DB/Index.lua` are generated by
`tools/build_questdb.lua`. **Primary source** is the cMaNGOS classic world
SQL dump (GPL-3.0). QuestieDB Forever is a gap-fill / cross-check only.

```bash
tools/fetch_serverdb.sh /tmp/serverdb
python3 tools/extract_serverdb.py \
  --sql /tmp/serverdb/ClassicDB_1_12_1_z2815.sql.gz \
  --maps tools/vendor/conversion.json \
  --out tools/cache/server.lua

tools/fetch_questdb.sh /tmp/qdb-src   # optional gap-fill
lua5.1 tools/build_questdb.lua \
  --src /tmp/qdb-src \
  --server tools/cache/server.lua \
  --recorded tools/cache/recorded.lua \
  --out DB

# Questie-free (reports how much coverage that loses):
lua5.1 tools/build_questdb.lua --no-questie --server tools/cache/server.lua --out /tmp/db-no-questie
```

Each quest row carries id, name, quest/min level, race/class masks, uiMapID,
starter/ender NPC/object/item ids, kill/collect objective ids, prereq single
and group, exclusive group, next-in-chain, and packed flags (dungeon/raid,
repeatable, Forever-only 9xxxx). `ns._QD.P[id]` is sparse provenance:
**0 server-db** (default), **1 questie**, **2 recorded**, **3 manual**.
Override hierarchy: **manual > recorded > server-db > questie**.

Spawns are clustered to at most four points per entity per map. The planner
skips dungeon and repeatable quests unless they are already in the log.

This build: **5964** quests (4244 server-db + 1720 Questie gap-fill, of which
1382 are Forever-only 9xxxx). Alliance 3184 / Horde 1791 / both 989, 5635
with a starter, 6657 NPCs + 1420 objects + 1590 items, 5576 entities with
coordinates, 52 outdoor maps. Overlay-disabled: 1 (1132). `--no-questie`
keeps **4244** quests on 49 maps: you lose the 1720 Questie-only rows
(~29%), including every 9xxxx Forever-only quest, until recorded/manual
data replaces them.

World coordinates from mangos (X north, Y west) are converted with
`tools/coords.py` using `conversion.json` bounds:

```
pctX = 100 * (left - worldY) / (left - right)
pctY = 100 * (top  - worldX) / (top  - bottom)
```

The smallest *interior* outdoor map wins (Elwynn over Eastern Kingdoms;
Arathi over a Hillsbrad edge). Validated against Forever-verified Human
1–10 NPCs: Marshal McBride **0.1** map-% error (48.9, 41.6 vs 48.8, 41.6),
Deputy Willem **0.1** (48.2, 42.9 vs 48.2, 42.8).

On-disk `DB/*.lua` is **1.3 MB**. Loading the tables in Lua 5.1 takes
**9.8 MB** (`collectgarbage("count")` after a full collect).
Expect a similar in-game Lua memory hit when the addon loads.

**Accuracy (honest):** cMaNGOS classic-db is a 1.12.1 world dump, not a live
Forever server. Coordinates are converted Classic-era percents on Forever
uiMapIDs unless a curated step sets `coordsVerified`. 9xxxx / Hyjal /
Riverglades / Darkspear / Skyborne rows still come from Questie until the
in-game recorder covers them. TrueLevel’s overlay (`tools/forever_overlay.lua`)
currently disables Fiora Longears (1132). Boats/travel notes are documented
there, not scraped from Wowhead.

## In-game recorder and feeding data back in

The recorder is **on by default** (toggle in Interface options or
`/tl recorder off`). It does not hook the combat log or OnUpdate. It
writes a compact table into account SavedVariables:

`World of Warcraft\_forever_\WTF\Account\<ACCOUNT>\SavedVariables\TrueLevel.lua`

Logged: quest accept/turn-in NPC or object id + player `uiMapID` percent;
objective progress with position; throttled NPC sightings on target /
mouseover; quest title/level for ids not in our DB; taxi and boat use.
Dedup + caps keep the file small. **Nothing is sent anywhere** (WoW addons
cannot make network calls). `/tl export` shows a copyable `TL6|…` string
for the same payload.

**Owner ingest workflow** (this is how recorded data gets into the next
DB build — I can pull the SavedVariables file off the PC):

1. Play. Logout (or `/reload`) so the client flushes SavedVariables.
2. Copy `TrueLevel.lua` from the path above, or paste a `/tl export` string.
3. From the repo:

```bash
lua5.1 tools/ingest_recorded.lua \
  --sv /path/to/TrueLevel.lua \
  --out tools/cache/recorded.lua

# optional extra exports:
lua5.1 tools/ingest_recorded.lua \
  --sv /path/to/TrueLevel.lua \
  --export 'TL6|1|a7:197:0:1429:48.8:41.6' \
  --out tools/cache/recorded.lua

lua5.1 tools/build_questdb.lua \
  --src /tmp/qdb-src \
  --server tools/cache/server.lua \
  --recorded tools/cache/recorded.lua \
  --out DB
```

Ingest clusters positions into spawn points and tags them provenance
`recorded`, which wins over server-db and Questie but loses to
`tools/forever_overlay.lua`.

Size estimate: about **10–40 KB of SavedVariables per hour** of questing
(dozens of accepts/turn-ins, a few hundred throttled NPC samples). A
quiet hour is closer to 10 KB; a busy leveling hour with many new NPCs
is closer to 40 KB. Caps stop unbounded growth (500 accepts, 500
turn-ins, 1000 objective events, 2000 NPC ids, 200 travel samples).

## Zone planner (v0.4.0 / v0.5.0)

The owner’s in-game report on v0.3.0 was that TrueLevel “just reads my current quests” and sent a 34 Rogue in Theramore to Stromgarde Badges (Arathi 26, 58) because that required quest was in the log. Linear “first unsatisfied step” plus “log always wins” does that.

v0.4.0 layers `Core/Planner.lua` on top of that walk when `world.mapID` is set:

1. Collect unsatisfied **actionable** steps (you can actually accept / complete / turn in / travel). Completes and turn-ins require the quest to be in the log; follow-up accepts require `requiresQuest` turned in.
2. Same-zone accepts that the linear engine skipped as “already moved on” (`later-progress` / `optional-deferred`) are put back as **pickups**, so standing in Dustwallow still suggests The Black Shield and Soothing Spices even if Swamp of Sorrows is also in the log.
3. **Focus zone** = current map if it has quest work; else the next backbone zone (unique `mapID`s in guide order) that still has work, preferring zones that already have a log quest *at or after* where you are. Earlier-zone leftovers do not yank you backward.
4. **Score** in the focus zone (v0.6.2 / v0.7.0): required work within ~180 yd is batched first (town pickups before you leave). Optional steps are deferred unless they are “while you’re here” (~30 yd) or Efficiency is Complete everything. Inside a hub the current step is a nearest-neighbor tour from the player (required at your feet first), not the highest XP/min score. Remaining work is scored by estimated XP/minute (quest XP scaled by your level vs the quest level, so grey is nearly worthless) over run time, a known flight hop if it is faster, and a small objective-time estimate. A chain opener also gets a discounted share of remaining chain XP (precomputed from NextQuestId / exclusive / breadcrumb); far, other-zone, over-level, elite, and unverified Forever follow-ups shrink that share. Chain value is only a booster inside XP/min — it never overrides nearby/required-first. Overlapping objectives are clustered and done in one pass. Ready far turn-ins wait until the route passes their NPC, unless a follow-up unlocks in this hub or the step is tagged as an upgrade. Solo players skip elite/group/dungeon pickups, grey errands, and quests more than 3 levels above you (Settings). A pickup that is already done, under-level, exclusive-blocked, a used breadcrumb, or marked “not offered” on this character is skipped. Optional quests whose IDs are unverified on Forever stay low-confidence until gossip actually offers them. Targeting or gossiping with a pending giver promotes that pickup/turn-in immediately (unverified optionals only on a real offer); the current step sticks until another is clearly better. Hover the title for a why line plus chain remainder (“Chain 1/4: +9,800 XP total, ends with item reward”); `/tl why` prints the top 5 candidates with distance, score, flags, and chain text. Efficiency mode: Balanced (default), Max XP, or Complete everything. Auto-accept (route quests by default) and auto-turn-in are on; hold Shift to pause. Escorts, party shares, gold-cost quests, and reward-choice turn-ins are never automated unless you opt in.
5. In-log quests whose map is not the focus are tagged **away** (“Out of the way: Stromgarde Badges (Arathi Highlands)”) — do them when the route is there, or abandon.

Without a mapID (tests, or a failed `C_Map` read) the display stays linear.

### Planner data coverage (honest)

v0.6.0 ships a full 1–60 DB, so the planner works in every outdoor zone for
both factions. Curated files still win ties (speed tricks, boat notes).
DB-only zones have no hand-written speed route.

| Bracket / zone | Pickup / routing quality | Notes |
| --- | --- | --- |
| Human 1–10 Elwynn | Good | Forever-verified IDs; curated + DB |
| Alliance 30–45 STV, Hillsbrad, Arathi, Desolace | Good for routing | Forever-verified IDs; DB fills missing hubs |
| Alliance 30–45 Dustwallow | Usable, unverified IDs | Classic-era IDs (`Uq`) plus DB. Confirm 1204/1252/1284/1253/1218 on Forever in-game |
| Alliance 30–45 Swamp, Badlands, Tanaris | DB-backed | Curated file is thin; DB supplies the rest |
| Alliance 45–60 | Lean curated, DB elsewhere | Feralas → Hinterlands → … as in the file |
| Alliance 10–30 (Westfall, Loch, Darkshore, Redridge, Duskwood, Wetlands, Ashenvale) | DB only | No curated file. Synthetic `db-alliance` guide. Assumed Classic IDs/coords |
| Thousand Needles | DB only | Works while standing there even if 30–45 is the loaded curated guide |
| Horde (Durotar through 60) | DB only | Synthetic `db-horde`. Assumed Classic IDs/coords |
| Dungeon / elite / attunement | In the DB, skipped | Planner ignores them unless they are already in the log |

Unverified in this repo (need a live Forever client): the TGA arrow against terrain, Settings canvas on 1.60.1, and Dustwallow quest IDs.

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
  kind = "accept",          -- accept | complete | turnin | buy | goto | ding | bind | hearth | train | taxi | use
  quest = 783,
  title = "A Threat Within",
  text = "Talk to Deputy Willem in front of Northshire Abbey.",
  where = { mapID = 1429, map = "Elwynn Forest", x = 48.2, y = 42.8, npc = "Deputy Willem", coordsVerified = true },
  verified = true,
}
```

`x` / `y` are 0–100 map percents (`/way Elwynn Forest 48.2 42.8`). In game, `/tl where` prints the live map id and position.

## Tests

The step engine, planner, quest DB, and display helpers run offline against a mock Forever `C_QuestLog`. Lua 5.1 (the language Forever uses):

```bash
lua tests/run.lua
```

No busted install is required. The runner covers accept/complete/turn-in, abandon, out-of-order quests, skips, previous, reload-style persistence, login resync, Human 1–10 placement, mid-route join at 34, leftover optional deferral (Theramore vs Bartolo), the v0.4.0 Theramore + Stromgarde Badges screenshot (Dustwallow action + pickups, Arathi flagged away), the v0.6.1 Deserters turn-in vs pickup and arrow heading/yards cases, the v0.6.2 Theramore hub-first vs Lost Point route, the v0.6.3 eight-compass plus Morgan Stern screenshot arrow cases, the v0.6.4 inn ordering case (required Morgan Stern at 5 yd before optional Guard Byron at 27 yd), live NPC promote, hysteresis, v0.7.1 area clustering / nearest-edge arrow / pin cleanup on step change, the v0.7.2 Dreadmurk Shore case (player 34, Mudrock 38 → Later (36)), the v0.7.3 / v0.7.4 Swamplight Manor case (0/3 empty bags → Theramore buy spices + Aden, not Jarl; bags already full skip the buy), the v0.7.5 in-zone stay-work cases (ready Jarl turn-in and on-level kill beat Desolace travel; leftover optional Byron cannot empty the zone), the Swamplight Manor level-fit case (in-log Mudrock 38 at 34 / slider 3 is Later, Jarl Needs Eyes 35 is current), the v0.7.6 / v0.7.7 sprite-sheet angle-to-frame mapping (wraparound, 0, π/2, π, −π/2) and per-cell transparent margin, the v0.7.8 Moonsteel / Razorspine case (crafted AH, no 0-yd kill pin; `/tl skip` hides the whole quest; unready turn-ins never current), the zip layout (`TrueLevel/TrueLevel.toc`, no `tests/` or `tools/`), a scripted Theramore + Lost Point walk that must not skip a nearby giver, clustering, hold-turn-in, skip grey/elite, grey-quest skip, class gates, multi-zone bracket selection, display helpers, DB integrity (dangling refs, coord ranges, chains), Thousand Needles, low-level Horde Durotar, Alliance 10–30 Westfall, recorder event/dedup/cap/export, ingest clustering, provenance precedence, unavailable/breadcrumb pickup handling, auto-accept/turn-in decisions, and chain XP scoring (low-XP opener vs standalone; leave-zone and over-level discounts).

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
- 0.16.0 APIs, listed in `/tl apicheck`: `C_ChatInfo.RegisterAddonMessagePrefix`, `C_ChatInfo.SendAddonMessage`, `Enum.SendAddonMessageResult`, `Enum.RegisterAddonMessagePrefixResult`, `IsInGroup`, `IsInRaid`, `GetNormalizedRealmName`, the `CHAT_MSG_ADDON` and `GROUP_ROSTER_UPDATE` events, and the realm half of `UnitName`. Assumed: a trial account's send returns a non-Success result (not a silent drop); a throttle or not-in-group result is treated as transient and does not stop sending
- 0.15.0 APIs, listed in `/tl apicheck`: `CreateMacro`, `EditMacro`, `GetMacroIndexByName`, `GetNumMacros`, `MAX_CHARACTER_MACROS`; every call is pcall-guarded
- Arrow yards and heading both use `C_Map.GetWorldPosFromMapPos` (fallback `GetMapWorldSize`) on the step’s `uiMapID`. Map-% axes are not square in yards; v0.6.2 still aimed with map percents and `facing - atan2(east, north)`, which pointed the chevron **left** at Morgan Stern (57 yd, almost due north). Continent axes are world **X north, Y west**. `GetPlayerFacing` is 0 = north, CCW (`pi/2` = west). Bearing is `atan2(dWest, dNorth)`. v0.7.7 picks a pre-rendered yaw from that angle with `SetTexCoord` on a 64-frame sheet (no `SetRotation`; rotating a foreshortened 2D texture shears on diagonals). Each heading fits in ~80% of its cell with a fully transparent 10% margin. `/tl arrowdebug` prints both map and world numbers plus the sheet frame. v0.6.0’s `distance * 4.5` reported ~9 yd for the 1.5 map-% Vimes gap. v0.2.0 used `Interface\Minimap\MinimapArrow` at 48px with **0.35 alpha on another map**. v0.3.0 used `Rotating-MinimapArrow` plus a `WHITE8X8` glow (opaque black square on Forever). v0.4.0 ships `Textures/Arrow.tga` (64×64 gold chevron, 32-bit alpha, `BLEND`). Regenerating the sheet: `python3 tools/build_arrow_sheet.py`.
- In-area arrow (0.16.4): inside a kill / loot / object area the arrow no longer reads a faded `In area / In area`. It points at the nearest known spawn of a still-open objective at full alpha, yards over the target name, and re-aims every tick as you move. Candidates are the same spawns, mob-level rule and open-objective filter as the area circles and the `Targets:` line, on the step's map, at most 200 (nearest to you when the resolve ran), converted to world yards once per resolve (`Areas.inAreaPoints`, `Arrow:buildInAreaTargets`). The list keeps the 200 spawns nearest you when it is built, so on a map with more than 200 known spawns the arrow can miss a far one until the next re-plan. Map frames are cached for the session (a failed read is retried after 5 seconds). A tick places the player through a per-map linear transform built from three conversions, so it makes no `GetWorldPosFromMapPos` call. With no known spawn the arrow stays faded and shows `In area` once (caption line, or the yards line when captions are off).
- `C_Map.SetUserWaypoint` / `C_SuperTrack` work; the custom arrow does not depend on them
- Fonts `GameFontNormal`, `GameFontHighlight`, `GameFontHighlightSmall` exist (retail-style UI)
- Forever secret-value restrictions should not affect this addon (no combat-log parsing, no unit health math)

**Deliberately omitted**

- Forever-only “Paxton’s stolen library” chain (quest IDs 91741+). It needs an in-game route before it belongs in a linear 1–10 guide.
- Fiora Longears (`1132`) — disputed on Forever; not used as a Desolace breadcrumb
- Hand-written Alliance **10–30** and Horde routes (the DB covers those zones without speed tricks)
- Full elite / dungeon / attunement side chains as a *route* (Zul'Farrak, Uldaman, Maraudon Azure Key). They are in the DB and skipped unless already in the log.

Quest names, IDs, NPC names, and coordinates are facts. Step text is original. This addon does not copy code or guide wording from OpenXP, RestedXP, or other incompatible licenses.

## What’s next

- Curated Alliance **10–30** and Horde speed routes on top of the DB
- Thicken 45–60 (more Un'Goro / Felwood / WPL cauldron returns, Forever-confirm IDs)
- In-game pass: leftover coordinates with `/tl where`, Dustwallow Forever IDs, Harbor boat slip
- Phase Questie out: record 9xxxx in-game, then `--no-questie`
- Forever overlay growth as differences are verified in-client
- CurseForge project + packager metadata once you publish

## License

**GPL-3.0**. See `LICENSE`. The generated quest DB is derived primarily
from [cmangos/classic-db](https://github.com/cmangos/classic-db) (GPL-3.0),
with QuestieDB Forever (GPL-3.0) as optional gap-fill. Attribution and
the coordinate-conversion method are in `tools/SOURCES.md`. Quest names,
IDs, NPC names, and coordinates are facts. Step text is original. This
addon does not copy code or guide wording from OpenXP, RestedXP, or
other incompatible licenses.
