--[[
  Classic-era inn bind locations -> zone uiMapID.

  GetBindLocation() returns the inn's area name ("Theramore Isle",
  "Goldshire"), not the zone. The planner compares zones, so this table
  turns the bind name into the zone mapID the quest DB uses
  (ns._QD.mapName in DB/Meta.lua). Hand-curated, not generated.

  Only inns whose area name and zone are certain are listed. City inns
  carry both the city name and the district name, because the client may
  report either. Anything missing is learned on bind (Core/Travel.lua
  stores the zone you stood in when HEARTHSTONE_BOUND fired), so a gap
  here costs one bind, never a wrong hearth.
]]

local ns = TrueLevel
ns.TravelDB = ns.TravelDB or {}

ns.TravelDB.inns = {
  -- Alliance towns
  ["Goldshire"] = 1429,
  ["Stormwind City"] = 1453,
  ["Trade District"] = 1453,
  ["Ironforge"] = 1455,
  ["The Commons"] = 1455,
  ["Kharanos"] = 1426,
  ["Thelsamar"] = 1432,
  ["Sentinel Hill"] = 1436,
  ["Lakeshire"] = 1433,
  ["Darkshire"] = 1431,
  ["Menethil Harbor"] = 1437,
  ["Southshore"] = 1424,
  ["Refuge Pointe"] = 1417,
  ["Aerie Peak"] = 1425,
  ["Dolanaar"] = 1438,
  ["Darnassus"] = 1457,
  ["Craftsmen's Terrace"] = 1457,
  ["Auberdine"] = 1439,
  ["Astranaar"] = 1440,
  ["Stonetalon Peak"] = 1442,
  ["Nijel's Point"] = 1443,
  ["Feathermoon Stronghold"] = 1444,
  ["Theramore Isle"] = 1445,

  -- Horde towns
  ["Razor Hill"] = 1411,
  ["Orgrimmar"] = 1454,
  ["Valley of Strength"] = 1454,
  ["Bloodhoof Village"] = 1412,
  ["Thunder Bluff"] = 1456,
  ["Brill"] = 1420,
  ["Undercity"] = 1458,
  ["The Sepulcher"] = 1421,
  ["Tarren Mill"] = 1424,
  ["Hammerfall"] = 1417,
  ["Kargath"] = 1418,
  ["Grom'gol Base Camp"] = 1434,
  ["Stonard"] = 1435,
  ["Revantusk Village"] = 1425,
  ["The Crossroads"] = 1413,
  ["Camp Taurajo"] = 1413,
  ["Sun Rock Retreat"] = 1442,
  ["Splintertree Post"] = 1440,
  ["Shadowprey Village"] = 1443,
  ["Camp Mojache"] = 1444,
  ["Freewind Post"] = 1441,

  -- Neutral goblin towns and outposts
  ["Booty Bay"] = 1434,
  ["Ratchet"] = 1413,
  ["Gadgetzan"] = 1446,
  ["Everlook"] = 1452,
  ["Cenarion Hold"] = 1451,
  ["Light's Hope Chapel"] = 1423,
}
