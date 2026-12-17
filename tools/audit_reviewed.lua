--[[
  Zone audit rows reviewed by hand (tools/audit_zones.lua classifier), and
  the Status lines printed at the top of docs/audits/zone-audit.md.

  A row the automatic classes do not explain is "suspicious" until it is
  either fixed through the pipeline or listed here with a one-line reason.
  Keys are the row's list and quest, plus the objective for check 2:
    "2a Q123 I456"  "2b Q123 N789"  "2c Q123 N789"  "2d Q123 O42"
    "giver Q123"    "4 Q123"
  A key whose row no longer appears is reported as stale, so a fix that
  makes a row go away also asks for its line here to be removed.
]]

return {
  status = {
    "Fixed (2026-12-17 triage): 12 NPC spawn rows re-filed onto the zone they stand in, through `tools/spawn_refile_exceptions.lua` (read by tools/spawn_refile.lua; every row cites the QuestieDB Forever point that agrees): Gazz'uz (Durotar, not Orgrimmar), the Boulder Lode Mine Venture Co. (Barrens, not Durotar), the south-coast Blackfathom naga and Fallenroot satyrs (Darkshore, not Felwood), Khan Jehn (Desolace, not Mulgore), Weldon Barov (Western Plaguelands, not Alterac), Overlord Ror (Felwood, not Ashenvale), Angus Stern (Stormwind City, not Elwynn). Check 2c went from 15 to 7.",
    "Fixed (2026-12-17): the build read the Sunken Temple quest sort (AreaTable 1417) as Arathi Highlands' uiMapID 1417, so the ten Sunken Temple quests were stored on Arathi and Zapper Fuel (4146) had no dungeon flag. tools/area_map.lua keeps area 1417 out of every uiMapID fallback; tools/apply_quest_zone_repair.lua moved the ten onto their giver's map with the flag (tests/quest_zone_spec.lua).",
    "Fixed (2026-12-17 weak-match review): the Felpaw Village furbolgs and Nafien (Felwood, not Darkshore or Winterspring) and Warug (Desolace, not Mulgore) re-filed; Valley of Bones (92841) moved from Mulgore to Desolace, and the build now applies the exception list before its quest zone fallback.",
    "Accepted: every other row of 2a, 2b, 2d, the givers outside their quest zone and check 4 is explained by a class below (dungeon, event, class quest, capital city, travel or delivery, chain, sources agree) or by a reviewed reason in tools/audit_reviewed.lua.",
    "Needs an in-game check: Image of Archmage Modera (N269127) and Credit (N270573) stand on the Silverpine/Alterac and Alterac/Hillsbrad borders; QuestieDB files them as DB/ does, the audit vote says the other side. Confirm the zone text where they stand before moving either.",
  },
  rows = {
    -- 2b: objective not in the quest zone
    ["2b Q50 I6037"] = "Truesilver Bar: any smelted or mined bar counts; its 15 sources are ore veins on both continents",
    ["2b Q4521 N7451"] = "Timbermaw quest given at Bloodvenom Post; the owlbeasts live in Winterspring, through the Timbermaw tunnel",
    ["2b Q4521 N7450"] = "Timbermaw quest given at Bloodvenom Post; the owlbeasts live in Winterspring, through the Timbermaw tunnel",
    ["2b Q4741 N7453"] = "Timbermaw quest given at Bloodvenom Post; the owlbeasts live in Winterspring, through the Timbermaw tunnel",
    ["2b Q1131 I5837"] = "given in Thunder Bluff (QuestieDB sorts it to Thunder Bluff, 1638); Steelsnap roams north Thousand Needles. The quest zone is where the giver stands",
    ["2b Q4300 I11477"] = "given in Orgrimmar by N8659 (QuestieDB sorts it to Orgrimmar, 1637); the weapons drop from Tanaris and Un'Goro mobs. The quest zone is where the giver stands",
    -- 2c: in zone only through a point filed on another map
    ["2c Q92434 N269127"] = "border NPC: QuestieDB files it on Silverpine 68.6,45.1 as DB/ does; gives three Silverpine and two Alterac quests; in-game check",
    ["2c Q98095 N270573"] = "kill credit on the Alterac/Hillsbrad border: QuestieDB files it on Alterac 38.6,95.1 as DB/ does; in-game check",
    -- 2d: in zone, far from the giver
    ["2d Q6148 N12339"] = "Demetria walks the Scarlet road near Tyr's Hand; QuestieDB has no spawn for her; Nathanos is at Marris Stead",
    ["2d Q1172 O20359"] = "the Wyrmbog egg field in south Dustwallow (QuestieDB 48-57,72-84); Draz'Zilb is at Brackenwall in the north",
    ["2d Q1177 I5847"] = "Mudrock turtles live along the north and east coast; Mudcrush Durtfeet's hut is inland, a long walk",
    -- givers outside their quest zone
    ["giver Q8461"] = "Timbermaw Hold quest (QuestieDB sort 1216, the hold between Felwood and Winterspring), stored Winterspring; Nafien and the Felpaw furbolgs are on the Felwood side (re-filed 2026-12-17). Zone choice: in-game check",
  },
}
