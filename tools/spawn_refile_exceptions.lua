--[[
  Explicit spawn re-files the zone vote in tools/spawn_refile.lua cannot
  make (zone audit, docs/audits/zone-audit.md, check 2c leftovers).

  Each row moves every point of one entity filed on map `from` onto map
  `to`, same world point, through the same guard as the vote
  (spawn_refile.onMap: same continent, and the target rectangle holds the
  point; a point the guard refuses stays where it is). A second run finds
  nothing left on `from`, so it moves nothing.

  Add a row only with evidence that the point stands in `to`: the vendored
  QuestieDB Forever spawn files it there, and the quest that uses it is
  stored on `to`. The vote misses these because a capital city is never a
  source or target, the entity also gives a quest stored on `from`, or no
  quest is given close enough to decide. Never edit DB/Spawns.lua by hand.

  Used by tools/spawn_refile.lua (M.apply, before the vote passes) and
  tests/refile_spawns_spec.lua.
]]

return {
  -- Q832 Burning Shadows (Durotar): Gazz'uz is at Skull Rock, outside the
  -- Orgrimmar gate. QuestieDB: Durotar 51.8,10.1. The Orgrimmar map's
  -- rectangle holds the point, and a capital is never a vote target.
  { kind = "N", id = 3204, from = 1454, to = 1411, why = "Q832: Skull Rock is Durotar (QuestieDB Durotar 51.8,10.1)" },

  -- Q896 Miner's Fortune (The Barrens): Boulder Lode Mine sits west of the
  -- Southfury, in the Barrens. QuestieDB files all three there (60,4).
  { kind = "N", id = 3283, from = 1411, to = 1413, why = "Q896: Boulder Lode Mine (QuestieDB Barrens 60.2,3.5)" },
  { kind = "N", id = 3286, from = 1411, to = 1413, why = "Q896: Boulder Lode Mine (QuestieDB Barrens 59.6-62.0,2.8-5.3)" },
  { kind = "N", id = 9336, from = 1411, to = 1413, why = "Q896: Boss Copperplug, Boulder Lode Mine (QuestieDB Barrens 60.0,4.1)" },

  -- Q1275 Researching the Corruption and Q1442 Seeking the Kor Gem
  -- (Darkshore): the Blackfathom naga and Fallenroot satyrs on the south
  -- Darkshore coast. QuestieDB: Darkshore 30-35,91-94.
  { kind = "N", id = 4788, from = 1448, to = 1439, why = "Q1275: south Darkshore coast (QuestieDB Darkshore 31,93)" },
  { kind = "N", id = 4789, from = 1448, to = 1439, why = "Q1275: south Darkshore coast (QuestieDB Darkshore 32.1,93.1 and 34.0,94.4)" },
  { kind = "N", id = 4802, from = 1448, to = 1439, why = "Q1275/Q1442: south Darkshore coast (QuestieDB Darkshore 30-33,91-94)" },
  { kind = "N", id = 4803, from = 1448, to = 1439, why = "Q1275/Q1442: south Darkshore coast (QuestieDB Darkshore 30-35,91-94)" },

  -- Q1374 / Q93128 Khan Jehn (Desolace): Magram Village. QuestieDB:
  -- Desolace 66.0,80.4. A lone spawn no quest is given near.
  { kind = "N", id = 5601, from = 1412, to = 1443, why = "Q1374/Q93128: Magram Village (QuestieDB Desolace 66.0,80.4)" },

  -- Q5342 The Last Barov (Western Plaguelands): Weldon Barov stands in
  -- Chillwind Camp. QuestieDB: Western Plaguelands 43.5,83.7. He also gives
  -- Barov Family Fortune (5343, stored Alterac), which kept him on Alterac.
  { kind = "N", id = 11023, from = 1416, to = 1422, why = "Q5342/Q5344: Chillwind Camp (QuestieDB Western Plaguelands 43.5,83.7)" },

  -- Q6162 A Husband's Last Battle (Felwood): Overlord Ror at Deadwood
  -- Village. QuestieDB: Felwood 48.2,94.3.
  { kind = "N", id = 9464, from = 1440, to = 1448, why = "Q6162: Deadwood Village (QuestieDB Felwood 48.2,94.3)" },

  -- Q1271 Feast at the Blue Recluse (stored Dustwallow, its destination):
  -- Angus Stern stands in the Blue Recluse, Stormwind City. QuestieDB:
  -- Stormwind City 51.8,93.6. The city map sits inside Elwynn's rectangle.
  { kind = "N", id = 1141, from = 1429, to = 1453, why = "Q1271 giver: the Blue Recluse (QuestieDB Stormwind City 51.8,93.6)" },

  -- Q8461 Deadwood of the North: the Felpaw Village furbolgs and Nafien at
  -- the Timbermaw tunnel stand in north Felwood; Darkshore's and
  -- Winterspring's rectangles hold the points (weak-match review 2026-12-17).
  { kind = "N", id = 7156, from = 1439, to = 1448, why = "Q8461: Felpaw Village (QuestieDB Felwood 60.1-63.7,5.8-13.2)" },
  { kind = "N", id = 7157, from = 1439, to = 1448, why = "Q8461: Felpaw Village (QuestieDB Felwood 59.8-63.7,5.6-13.0)" },
  { kind = "N", id = 7158, from = 1439, to = 1448, why = "Q8461: Felpaw Village (QuestieDB Felwood 60.1-64.0,5.9-12.7)" },
  { kind = "N", id = 15395, from = 1452, to = 1448, why = "Q8461 giver: Timbermaw tunnel, Felwood side (QuestieDB Felwood 64.8,8.1)" },

  -- Q92743/Q92841: Warug stands in east Desolace (Q92743 is stored on
  -- Desolace); Mulgore's rectangle holds the point. The zone fallback had
  -- put Q92841 on Mulgore from this point (weak-match review 2026-12-17).
  { kind = "N", id = 5398, from = 1412, to = 1443, why = "Q92743/Q92841 giver: east Desolace (QuestieDB Desolace 75.0,68.2)" },
}
