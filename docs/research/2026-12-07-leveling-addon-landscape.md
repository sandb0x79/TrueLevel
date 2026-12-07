# Leveling-addon landscape for TrueLevel (researched 2026-12-07)

Source: deep-research agent, 2026-12-07. Sentiment is second-hand (Reddit was unfetchable). Verify API claims before building on them.

## Key facts

- WoW: Forever (interface 16001) shares Mainline WoW's UI/API (12.1.5 family) with Midnight secret-value restrictions, not the classic-era API. `GetSpellInfo`, `GetItemInfo` and old talent calls were reported missing in beta; unit names may be secret values (guard with `issecretvalue`); creature GUID spawn parts are obfuscated; realm-name APIs are blanking; trial accounts cannot send addon messages; combat-log reading is restricted. `WOW_PROJECT_ID` is 18; `_Forever.toc` is the flavor suffix. Sources: https://warcraft.wiki.gg/wiki/Patch_1.60.1/API_changes/notes, https://wowforeverguides.com/addons/developers
- Free GPL competitors already ship travel planning, hearth buttons, party sync and trainer reminders: Polestar (https://github.com/fitzforge/polestar) and OpenXP (https://www.curseforge.com/projects/1792509).
- Every rival found is a fixed step route. TrueLevel's dynamic planner is the differentiator (inference); route crowding and paywalls are the loudest complaints.
- Blizzard addon policy: free, no paid tiers (https://us.forums.blizzard.com/en/wow/t/ui-add-on-development-policy/24534).

## Competitors

| Addon | Licence / price | Notable features |
| --- | --- | --- |
| RestedXP | All Rights Reserved; guides $30/faction after 20 | Step window, arrow, auto accept/turn-in, flight/innkeeper/hearth automation, target macro + markers, split timer, quest-reward picks, junk sell, party step (beta), dungeon guide, Upgrade Finder |
| Zygor | $15/month | Travel system (flights, hearth, portals), 3D arrow, talent and gear advisors |
| Guidelime | Free, needs Questie on Forever | Guide framework and editor; step codes for hearth, fly, FP, train, vendor, repair, grind |
| Questie | GPL-3.0 | Map pins, tracker, party progress, journey log, DB search; arrow needs TomTom |
| WoW-Pro | CC BY-NC 3.0 | FP discovery and hearth-change detection, class/race conditionals |
| Polestar | GPL-3.0 | 69 simulated routes, travel planner with per-leg captions, hearth button, flight-map marker, trainer reminders, Pawn gear arrows, party sync, dungeon journal, skip with Undo, skip grey quests |
| OpenXP 2.0 | GPL-3.0 | Polestar-derived routes, `/oxp where`, flight timer, hearth reminders, optional Questie marks |

## Ranked feature ideas

1. Travel planner legs (flight, boat, hearth) with per-leg captions, hearth button with cooldown, flight-map destination marker. Medium. Hearth needs a secure button.
2. Crowd-aware alternates: offer the second-best zone or cluster. Small to medium. No rival has it.
3. Trainer reminders every two levels, new-spell card, riding at 40. Small to medium. Needs `C_Spell`.
4. Target list plus a marking macro for step mobs. Small to medium. Secret unit names; macro edits out of combat only.
5. Leveling split timer, XP/hour, XP per trip. Small.
6. Skip with Undo, auto-skip grey quests, "find my place". Small.
7. Class quests merged into the plan. Medium.
8. Vendor steps: junk sell, repair, ammo/food prompts. Small.
9. Party sync. Medium. Blank realm names, trial comms blocked.
10. Dungeon prompts. Medium to large.
11. Quest-reward / upgrade hints with Pawn import. Large; wrong advice costs trust.

Skip (duplicates Questie): objective tracker, quests-by-zone browser, DB search, party progress tooltips, journey log.

Copying Polestar or Questie code/data binds TrueLevel to GPL-3.0 (already GPL-3.0). WoW-Pro guides are non-commercial only.

## Verified in game (2026-12-07)

`/tl apicheck` on WoW: Forever, run by Gregg.

- Present: C_Spell.GetSpellCooldown, C_Spell.GetSpellInfo, C_Item.GetItemInfo, C_TaxiMap.GetAllTaxiNodes, Enum.FlightPathState, GetTaxiMapID, NumTaxiNodes, TaxiNodeName, TaxiNodeGetType, UnitName, UnitGUID, GetBindLocation, C_Container.GetItemCooldown, C_AddOns.IsAddOnLoaded, GetNumTrainerServices, GetTrainerServiceInfo, GetTrainerServiceLevelReq, GetTrainerServiceCost, IsTradeskillTrainer, issecretvalue.
- Missing: GetSpellCooldown, GetSpellInfo, GetItemInfo, GetItemCooldown, IsAddOnLoaded, C_Trainer.GetTrainerServiceInfo.
- Not yet verified (added to `/tl apicheck` in 0.10.0 for crowd detection): C_NamePlate.GetNamePlates, UnitExists, UnitIsPlayer, UnitIsUnit, UnitIsTapDenied. Crowd detection reads them through Core/Compat.lua and treats a missing API or a secret value as no signal.
