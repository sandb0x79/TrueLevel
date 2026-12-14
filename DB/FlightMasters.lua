--[[
  Classic-era flight masters: { name, faction, zone uiMapID, x, y }.

  name    = the part of TaxiNodeName() before the comma ("Theramore" from
            "Theramore, Dustwallow Marsh"). Matched case-insensitively.
  faction = "A" Alliance, "H" Horde. Shared goblin / neutral towns have
            one master per faction and are listed once per faction.
  x, y    = percent on the zone map. They feed the travel-time estimate
            and the "Walk to flight master" arrow, so a wrong spot points
            the player away from the master.

  Checked 2026-12-14 (0.17.54) against the Forever NPC spawns in
  TrueLevel-data/questiedb/foreverNpcDB.lua (npcFlags bit 8, flight
  master; zone ids through tools/area_map.lua). Every row matched within
  0.1 except four, corrected and tagged with the NPC id: Lakeshire (was
  30.6, 59.4, the classic spot), Stormwind and both Light's Hope Chapel
  rows (the Forever spawns sit 10 to 14 map percent from the classic
  spots; not yet confirmed in game). A spot
  this character saw on opening the taxi map (Travel.masterWhere) wins
  over the table.

  Hand-curated. Only nodes that exist in the 1.12 world are listed; nodes
  added in later expansions (Rebel Camp), a node whose position I could
  not place with confidence (Zoram'gar Outpost) and the druid-only
  Moonglade master are left out. A node that is not listed here
  is never suggested, even when the character knows it.
]]

local ns = TrueLevel
ns.TravelDB = ns.TravelDB or {}

ns.TravelDB.flightMasters = {
  -- Alliance, Eastern Kingdoms
  { "Stormwind", "A", 1453, 71.0, 72.5 }, -- 0.17.54 Forever: Dungar Longdrink (352)
  { "Ironforge", "A", 1455, 55.5, 47.7 },
  { "Sentinel Hill", "A", 1436, 56.6, 52.6 },
  { "Lakeshire", "A", 1433, 25.5, 59.4 }, -- 0.17.54 Forever: Ariena Stormfeather (931)
  { "Darkshire", "A", 1431, 77.5, 44.3 },
  { "Thelsamar", "A", 1432, 33.9, 50.9 },
  { "Menethil Harbor", "A", 1437, 9.5, 59.7 },
  { "Southshore", "A", 1424, 49.3, 52.3 },
  { "Refuge Pointe", "A", 1417, 45.8, 46.1 },
  { "Aerie Peak", "A", 1425, 11.1, 46.2 },
  { "Booty Bay", "A", 1434, 27.5, 77.8 },
  { "Thorium Point", "A", 1427, 37.9, 30.9 },
  { "Morgan's Vigil", "A", 1428, 84.3, 68.3 },
  { "Nethergarde Keep", "A", 1419, 65.5, 24.3 },
  { "Chillwind Camp", "A", 1422, 42.9, 85.1 },
  { "Light's Hope Chapel", "A", 1423, 71.8, 49.6 }, -- 0.17.54 Forever: Khaelyn Steelwing (12617)

  -- Alliance, Kalimdor
  { "Rut'theran Village", "A", 1438, 58.4, 94.0 },
  { "Auberdine", "A", 1439, 36.3, 45.6 },
  { "Astranaar", "A", 1440, 34.4, 48.0 },
  { "Stonetalon Peak", "A", 1442, 36.4, 7.2 },
  { "Nijel's Point", "A", 1443, 64.7, 10.5 },
  { "Feathermoon", "A", 1444, 30.2, 43.2 },
  { "Thalanaar", "A", 1444, 89.5, 45.9 },
  { "Theramore", "A", 1445, 67.5, 51.3 },
  { "Ratchet", "A", 1413, 63.1, 37.2 },
  { "Gadgetzan", "A", 1446, 51.0, 29.3 },
  { "Talrendis Point", "A", 1447, 11.9, 77.6 },
  { "Talonbranch Glade", "A", 1448, 62.5, 24.2 },
  { "Everlook", "A", 1452, 62.3, 36.6 },
  { "Marshal's Refuge", "A", 1449, 45.2, 5.8 },
  { "Cenarion Hold", "A", 1451, 50.6, 34.5 },

  -- Horde, Kalimdor
  { "Orgrimmar", "H", 1454, 45.1, 63.9 },
  { "Thunder Bluff", "H", 1456, 47.0, 49.8 },
  { "Crossroads", "H", 1413, 51.5, 30.3 },
  { "Ratchet", "H", 1413, 63.1, 37.2 },
  { "Camp Taurajo", "H", 1413, 44.4, 59.1 },
  { "Sun Rock Retreat", "H", 1442, 45.1, 59.8 },
  { "Splintertree Post", "H", 1440, 73.2, 61.6 },
  { "Shadowprey Village", "H", 1443, 21.6, 74.1 },
  { "Camp Mojache", "H", 1444, 75.4, 44.4 },
  { "Freewind Post", "H", 1441, 45.1, 49.1 },
  { "Brackenwall Village", "H", 1445, 35.6, 31.9 },
  { "Gadgetzan", "H", 1446, 51.6, 25.4 },
  { "Valormok", "H", 1447, 22.0, 49.6 },
  { "Bloodvenom Post", "H", 1448, 34.4, 53.9 },
  { "Everlook", "H", 1452, 60.5, 36.3 },
  { "Marshal's Refuge", "H", 1449, 45.2, 5.8 },
  { "Cenarion Hold", "H", 1451, 48.7, 36.7 },

  -- Horde, Eastern Kingdoms
  { "Undercity", "H", 1458, 63.3, 48.5 },
  { "The Sepulcher", "H", 1421, 45.6, 42.6 },
  { "Tarren Mill", "H", 1424, 60.1, 18.6 },
  { "Hammerfall", "H", 1417, 73.1, 32.7 },
  { "Kargath", "H", 1418, 4.0, 44.8 },
  { "Grom'gol", "H", 1434, 32.5, 29.3 },
  { "Booty Bay", "H", 1434, 26.9, 77.1 },
  { "Stonard", "H", 1435, 46.1, 54.8 },
  { "Revantusk Village", "H", 1425, 81.7, 81.8 },
  { "Thorium Point", "H", 1427, 34.8, 30.8 },
  { "Flame Crest", "H", 1428, 65.7, 24.2 },
  { "Light's Hope Chapel", "H", 1423, 70.5, 47.6 }, -- 0.17.54 Forever: Georgia (12636)
}
