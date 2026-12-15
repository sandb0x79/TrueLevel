# TrueLevel changes

Newest first. In game, `/tl news` shows the latest notes.

## 0.17.55
- Breadcrumbs end when their target is taken or done, from data, and a giver's whole list overrules an old offer. A level 23 dwarf priest stood on Elaine Carevin in Darkshire (75.3, 48.7) and the window said "Accept The Hermit"; her gossip had nothing for him. Three causes: (1) The Hermit (165) is a breadcrumb for Supplies from Darkshire (148), which he had turned in (Gather Rot Blossoms, later in that chain, was in his log), but the DB only inferred breadcrumbs from NextQuestInChain, which is 0 for 165; `tools/extract_serverdb.py` never read `quest_template.BreadcrumbForQuestId`. New `tools/build_breadcrumbs.py` writes `DB/Breadcrumbs.lua` (242 breadcrumbs: 124 from cMaNGOS classic-db, 91 Questie classicQuestFixes gap-fill, the rest Forever fixes; `forever_overlay` disables still drop), read by `QuestDB.breadcrumbTarget`, `isBreadcrumb` and `breadcrumbGone`; 73 of them were not breadcrumbs to the DB before, and 5 more now point at their real target. `QuestDB.relevantIds` also asks about each listed breadcrumb's target. (2) `QuestDB.startedByNpc` read the per-map starter index, which files a spawn under the smallest map rectangle: Darkshire sits in Deadwind Pass's rectangle, so talking to Elaine judged none of her quests (1593 quests from 588 givers were filed off their own spawn map). It now indexes by NPC id. (3) A quest the giver once offered stayed "confirmed" forever and `Availability.mark` refused it; a full offer list without it now clears the confirmation and marks it not offered. Spec: `tests/hermit_spec.lua`.

## 0.17.54
- Solo, an elite quest no longer holds its zone. A level 21 dwarf priest fighting at Stonewatch in Redridge (63.8, 50.8) was shown "Complete Shadow Magic. Elite: group suggested" with Eight-Legged Menaces (Duskwood, on-level, in the log) as Next: the route's zone stays wherever work is left, and a solo elite objective still counted as work, so Redridge kept the zone and its one quest led. Now a solo elite pickup or objective is not zone work while any zone has other work (`Planner.isSoloElite`, `Planner.eliteLastResort`), so the route moves to Duskwood with its travel leg. Being in the elite's area, in combat, or having it as the last pick does not keep it; a complete elite still turns in and holds its zone, and with nothing else left anywhere the elite is still offered. Travel cost plays no part.
- The Lakeshire flight master is where she stands on Forever. Standing beside Ariena Stormfeather (Redridge 25.7, 59.4), the window said "107 yd Walk to flight master Lakeshire" with the arrow pointing away: `DB/FlightMasters.lua` had the classic spot 30.6, 59.4. Every row was checked against Forever's NPC data (`TrueLevel-data/questiedb/foreverNpcDB.lua`, flight master NPCs): only Lakeshire (25.5, 59.4) was corrected, since Gregg saw it in game. Stormwind and both Light's Hope Chapel rows differ by 10 to 14 map percent, a suspected map-conversion offset, so they keep their old spots and the remembered flight-map spot corrects them in game; the other 56 matched. A test re-checks every row when the data checkout is present. Opening the taxi map now also remembers where you stood for the node you are at (`seenTaxi`, per character), and that spot wins over the table for the walk to the flight master and the flight time.

## 0.17.53
- Elite quests are a last resort when you are solo. A level 20 dwarf priest was sent to Shadow Magic (115, level 23, Marshal Marris in Lakeshire) and in Loch Modan to WANTED: Chok'sul, Vyrin's Revenge and Mercenaries, all elite ("+" in Questie's tracker); only guide steps knew they were elite. A quest is elite when the server tags it so (quest_template Type 1, now built into `DB/Elite.lua` by `tools/build_elite.py`: 259 quests) or the client tags a quest in your log "Elite" or "Group". Solo or in a raid, an elite pickup or objective (kill, loot and use steps included) never leads while other work, a town stop or a far step is left, and is never Next ahead of it; with nothing else left it is still offered. Complete everything still does elite quests, last when solo. Standing at or targeting an elite giver still lets its pickup lead. A complete one turns in as usual. In a party it is ordinary work.
- Wherever an elite quest shows (the step, Next, Pick up, Later, `/tl why`, `/tl avail`) it reads "Elite: group suggested", or a plain "Elite" in a party. Auto-accept refuses one while solo with the reason "elite" and takes it in a party; a hand accept always works. Dungeon quests are refused as before.

## 0.17.52
- A pickup or turn-in whose giver, object or ender stands in several places now follows you to the nearest one. A level 20 dwarf underwater in Loch Modan beside a Discarded Fishing Toolbox (48.1, 39.6) was sent 263 yd to the one at 49.7, 53.8: the spot was picked when the route was last built, and the route is rebuilt on events, not when you move. The arrow and the window now pick the nearest spot again from your live position (`QuestDB.aimNearestSpot`), within the same zone only; a spot a guide set, a checked-spot repoint or an area aim is left alone. An item-started quest dropped by several mobs names the mob the arrow now points at. The candidate spots are listed once per step and the pick runs only after you move about half a map-percent (or a second passes), so a tick costs a distance check.
- Trainer reminders no longer name spells already in your spellbook. The same priest trained everything and still read "Train: 13 new spells: Desperate Prayer (Rank 2), Dispel Magic (Rank 1), ...": the stored list is a snapshot of the trainer window. A service whose name is in the spellbook at its rank or higher is no longer due; the book is read again on `SPELLS_CHANGED` and `LEARNED_SPELL_IN_TAB`, and an unreadable book changes nothing. `/tl apicheck` lists the spellbook readers.

## 0.17.51
- Ahn'Qiraj War Effort quests leave the route and auto-accept. A level 20 dwarf in the Ironforge Military Ward was told "Accept Five Signets for War Supplies" (8846, Field Marshal Snowfall), a Commendation Signet turn-in; the war effort NPCs are not up on Forever. A quest is a war effort quest when Questie's AQWarEffortQuests list names it (now built into `DB/Events.lua` by `tools/build_events.lua`) or an objective is a Commendation Signet (21436, 21438): 109 quests, the 42 signet turn-ins and 67 supply collections. Auto-accept refuses them in every mode with the reason "war effort", and `/tl avail` names it. In the log one never leads and Cleanup lists it as "War Effort quest (level N): the plan skips it"; a complete one still turns in. The grep guard now requires every Core file that calls `isDungeon(` to call both `isBattleground(` and `isWarEffort(`.

## 0.17.50
- Battleground quests leave the route and auto-accept. A level 20 dwarf in Ironforge was sent to "Talk to Alliance Brigadier General" for Fight for Warsong Gulch (8372), which needs Warsong Gulch Marks of Honor. A quest is a battleground quest when its zone is a battleground map (Alterac Valley, Warsong Gulch, Arathi Basin) or an objective is a battleground mark, so Concerted Efforts in Ironforge counts and Alterac Mountains quests do not (208 quests). Auto-accept refuses them in every mode with the reason "battleground", and `/tl avail` names the same reason. A hand accept still works; in the log the quest never leads, in any mode, and Cleanup lists it as "Battleground quest (level N): the plan skips it".

## 0.17.49
- A zone on the other continent whose only work is turn-ins no longer becomes the route's zone while your continent still has work (turn-ins, pickups or objectives). A level 17 dwarf in Lakeshire with every quest complete was sent on the Menethil boat to turn in ... and that note you found (79008) at the Barrens remains, ahead of The Price of Shoes in Elwynn, a Defias Brotherhood step in Westfall and Stormpike's Delivery in Loch Modan. The route only looks ahead on its zone order for zones with a quest in your log, and those three sit before Redridge, so the Kalimdor turn-in was the one zone left. Now the earliest zone on your continent with a quest in your log comes first. Business in Auberdine (Darkshore) waits the same way.
- With nothing left on your continent, the far turn-in leads as before. A zone on the other continent with a pickup or an objective is a real leg of the route and keeps its place; its turn-ins ride along.

## 0.17.48
- The zone a quest place is shown in now comes from the game. Zone maps overlap (the Barrens map covers part of Dustwallow Marsh, Elwynn Forest holds Stormwind City), and TrueLevel used to pick the smallest map that holds a point: right for a city, wrong for neighbours. The turn-in of ... and that note you found (79008) at the Burned-Out Remains in the Barrens read "Dustwallow Marsh 20.8,38.5"; it now reads The Barrens 46.3,73.9. A quest's own zone still wins when its map holds the point, and when the game gives no answer the smallest map still decides.
- The game is asked only about a point that two or more zone maps hold, only when that point is shown or compared with your zone, and once per point per session (three map calls each). In the benchmark world (Stranglethorn Vale) the first route build asks about 112 points and later ones none; a Barrens player, 263. The quests-per-zone and quest-hub indexes still use the smallest map, so they ask nothing.
- `/tl apicheck` lists `C_Map.GetMapPosFromWorldPos` and `C_Map.GetMapInfoAtPosition`.

## 0.17.47
- Alliance: ... and that note you found (79008, started at the Burned-Out Remains in Westfall) now sends you to the Burned-Out Remains in the Barrens to turn it in, as the game does. The arrow pointed back at the Westfall remains the quest starts at, because the Barrens remains (object 415106) also carried a copy of the Westfall object's two spawn points, and the turn-in prefers the quest's own zone. The Horde quest of the same name (79007) still turns in at the Westfall remains.
- Build tools: `tools/spawn_drops.lua` is a TrueLevel-owned table of spawn points the upstream data copied onto the wrong entity, one row per dropped group with the entity it belongs to and a reason. `tools/build_questdb.lua` and `tools/refresh_forever.lua` apply it before writing `DB/Spawns.lua`; `tools/apply_spawn_drops.lua` applied it to the committed DB (one row). A test fails if a dropped point comes back.

## 0.17.46
- The "giver is not there" check now covers every quest an NPC gives, not only holiday and Scourge Invasion quests. On Of Mice and Milk (93928) the arrow sat at 7 yd on one of Mouse's four Westfall spots with no mouse there and the step never moved. Now, after 45 s at a spot without seeing the giver (as your target, mouseover, the NPC you talk to, your focus or a nameplate), that spot counts as checked and the arrow points at the giver's next nearest spot; only when every spot in the zone is checked, or the giver has one spot, is the quest set aside. Event givers keep the 20 s wait; every other giver gets 45 s per spot, because friendly nameplates are often off. The wait pauses in combat and while any gossip, quest, merchant, trainer, flight, mail, bank, auction or trade window is open. When the arrow's point is far from every known spot of a several-spot giver, a miss checks the spot nearest that point and moves on rather than setting the quest aside.
- Quests started by an object or an item are not watched. Checked spots and set-aside quests last for this session only, at most 10 min, and clear on a zone change, a level-up, talking to the giver or seeing the giver anywhere. `/tl why` names both: "Mouse was not at 1 of its 4 spots" while looking, "was not at any of its 4 spots" once set aside.
- New setting **Max quest level below you** (Route page, default 4), beside Max quest level above you. Pickups more than that many levels below you leave the route (at 15, level 10 and lower), so route auto-accept no longer takes them. Quests already in your log are still completed and turned in; level 0 quests (scale to you) are never cut; class quests are never cut (they give spells and class items); a low chain opener stays when its chain leads back into range; grey quests still follow Auto-skip grey. `/tl why` names the quests cut this way in your zone, and `/tl avail` reports them as "below cutoff (level X, lowest Y)". Route auto-accept now reads the route step's own level and chain, so it takes exactly what the route shows.

## 0.17.45
- 21 quests in Forever quest chains (for example Among the Faithful 92528 through Havoc in the Highlands 92550, Drum Up Trouble 92329) no longer carry the "notable reward" mark. The mark means the last quest has no objective; the 2026-12-08 Forever objective refresh gave those last quests objectives, but the chain table was not rebuilt then. Only that one flag changes.
- Build tools: every downloaded QuestieDB file and every generated cache file (`tools/cache/server.lua`, `recorded.lua`) now runs in an empty sandbox with no file, shell or loader access, in `tools/build_questdb.lua`, `tools/build_moblevels.lua`, `tools/refresh_item_links.lua` and `tools/refresh_spawns.lua` as it already did in `tools/questie_forever.lua`. The full quest-DB build runs under LuaJIT (raw blobs are read one row at a time), and the trace-level rule has one copy, `QF.trace_level`. `tests/sandbox_spec.lua` guards all three. No other shipped data changes.

## 0.17.44
- Twelve Forever quests now carry the level the game shows in the quest log. Delicate Instruments (Kobold Geomancers, Elwynn) was listed as level 10 and suggested at 14; the game has it at 8, so at 14 it is grey and no longer suggested. The others: Spark of Freedom 32 to 30, Bring Back a Bang 32 to 31, Rough Wolf Pelts 7 to 8, Defending the Dead 30 to 29, The Syndicate Sting 34 to 36, The Argent Emissary 13 to 12, Stolen Freewind Supplies 31 to 30, A Missing Hand and Threat from Below 11 to 9, Drive Them Out and The High Chieftain 9 to 11. Chain XP estimates that include these quests follow.
- The levels come from QuestieDB's in-game traces, read in QuestieDB's own order, so an authored Questie fix still wins (Applejack Still stays 1). Quests listed at level 0, which scale to your level, are unchanged.

## 0.17.43
- A kill objective you have finished no longer draws the Targets line, the "in view" notice or the arrow. On Protect the Frontier with Prowlers at 8/8 and Young Forest Bears at 1/5, the window still listed both, the arrow said "Prowler in view" and aimed 129 yd at Prowlers; now only the bears count. Each kill objective in the log is matched to its creature by name (or by order when the names do not match), and when the log cannot say which is which every creature still counts, as before.
- The crowd check counts only the creatures of objectives still open, so another player tapping Prowlers after your 8/8 no longer marks the bear area crowded.
- While an event, object or untyped objective of the quest is still open, every kill creature keeps counting, even when its kill lines are done (such an objective can be about any of them).
- The kill and loot circles built from the open spawns are kept until the quest log changes, instead of being rebuilt on every crowd tick and map refresh.

## 0.17.42
- NPC and object spots in Stormwind City, Mulgore, Redridge Mountains and Eastern Plaguelands are where the game shows them again. The data tools converted those four maps (the ones Forever redrew) twice, so Archbishop Benedictus sat at 58.6, 59.6 instead of 50.3, 45.4 and the arrow sent you to empty parts of The Canals. 438 spawn rows, 14 vendor rows, the three Stormwind auctioneers and the Bloodhoof Village innkeeper are corrected, and the kill and loot areas are rebuilt from them.
- Points stored on Elwynn Forest's map that lie inside Stormwind (Dungar Longdrink, Bolvar, Innkeeper Allison) now land in the right place on the Stormwind map: the same double conversion was in the runtime map bounds. Ironforge, Orgrimmar, Thunder Bluff, Darnassus and Undercity were not affected.

## 0.17.41
- A quest that several NPCs give or take now names the NPC the arrow points at. Report to Gryan Stoutmantle pointed at Marshal Dughan in Goldshire but said "Talk to Farmer Saldean", a Westfall farmer who also gives it. The pickup and turn-in steps now name the giver or ender whose spot was chosen, and a holiday giver set aside as absent is recorded under that same NPC. Quests with a single giver, and quests an object or a dropped item starts, are unchanged.
- The "zone done for your level" step's arrow label now reads where it sends you ("Go to Sentinel Hill") instead of "Go to Stormwind City done for your level".

## 0.17.40
- A quest whose giver hands you an item when you accept it (for example Stormpike's Delivery from Grimand Elmore, Report to Goldshire, or Westfall Stew) is a normal pickup again: "Pick up Stormpike's Delivery." Before, the guide showed it as an optional "Loot the item that starts..." step. Quests that only a dropped item starts, like Furlbrow's Deed, still get the loot step, and quests that only an object starts, like The Orc Report at the Loose Dirt, are unchanged.
- The quest log cleanup no longer keeps such a quest as "started by an item": the giver hands you the item again if you abandon it.

## 0.17.39
- Holiday and Scourge Invasion quests (for example Investigate the Scourge of Ironforge, or the Festive Gift under the Ironforge tree) are suggested only while the in-game calendar shows that event today. If the calendar gives no answer they stay hidden. A quest already in your log stays in the route.
- When you wait near a holiday or invasion pickup giver's spot for about 20 seconds (alive, out of combat) and the giver is nowhere to be seen, the guide sets that pickup aside for up to 10 minutes and moves on. Talking to the giver, changing zone or levelling up brings it back sooner. Ordinary quest givers are never set aside this way, and nothing is saved.
- `/tl probe` shows today's calendar holidays as TrueLevel reads them. The calendar is read for the current month and re-read when it updates; holiday names are matched in English (the Darkmoon Faire also by its calendar icon).
- Profession quests are suggested only to characters with that profession, for every quest the Questie data marks (141 quests, from `tools/build_skills.lua` into `DB/QuestSkills.lua`). For example, Supplying the Front at Tormus Deepforge needs Blacksmithing. Weapon skills and riding never hide a quest. This release adds a file to the addon: restart the game client after installing, a `/reload` is not enough.

## 0.17.38
- When the guide switched you away from a crowded kill area, that switch now ends as soon as the crowded quest is done. Before, it kept your other objectives in the same spot hidden for up to 10 minutes and could send you to a pickup in Ironforge while you stood in Gol'Bolar Quarry with open objectives.

## 0.17.37
- A short "what's new" note prints in chat the first time you log in after an update. `/tl news` shows it again, and Options > General can turn it off.

## 0.17.36
- `/tl profile export` and `/tl profile import` copy your settings and this character's skipped quests to another PC.

## 0.17.35
- In a town, quests ready to hand in and pickups there now come before objectives outside town, so the guide stops sending you out of Kharanos with a turn-in still waiting.
- Hub areas count as towns, and the guide no longer flips back and forth at the edge of town.

## 0.17.34
- "Raise your skill to N" objectives are shown as a side line instead of a route step, so they no longer block the guide.

## 0.17.33
- TrueLevel now reads your professions on WoW: Forever, so Camping 101 quests for a profession you do not know no longer show up in your route.

## 0.17.32
- Townspeople who have no quests for you are let go instead of staying as "Talk to ..." forever.
- Camping 101 quests only show up when you have the profession they need.

## 0.17.31
- Timed quests come first, so a quest with a running clock is not left to expire.
- Escort quests are handled the same way, and a finished escort's turn-in comes next.
- The arrow aims at a cave's entrance until you are at the mouth.
