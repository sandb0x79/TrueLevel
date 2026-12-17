-- 2026-12-17 zone audit: tools/build_questdb.lua read quest zone sort 1417
-- (AreaTable Sunken Temple) as Arathi Highlands' uiMapID 1417, so the ten
-- Sunken Temple quests were stored on Arathi and Zapper Fuel (4146, no
-- dungeon bit) was routable there. tools/area_map.lua now keeps such ids
-- out of every uiMapID fallback, and tools/apply_quest_zone_repair.lua
-- repaired DB/Quest.lua. This pins the shipped data and the helper.
local H = arg.harness
local ns = TrueLevel
local root = TrueLevelRoot or "."
local AM = dofile(root .. "/tools/area_map.lua")
local QZONE = dofile(root .. "/tools/quest_zone.lua")
local QUESTIE = root .. "/../TrueLevel-data/questiedb"

H.describe("zone audit: instance area ids are never read as zone maps", function()
  H.it("area 1417 (Sunken Temple) has no zone map; area 45 is Arathi, uiMapID 1418 stays itself", function()
    H.eq(AM.toUi(1417), nil)
    H.eq(AM.toUi(45), 1417)
    H.eq(AM.toUi(1418), 1418)
    H.isTrue(not AM.isUiMapId(1417))
  end)

  H.it("shipped DB: every quest QuestieDB sorts to Sunken Temple is off Arathi and flagged dungeon", function()
    local f = io.open(QUESTIE .. "/foreverQuestDB.lua", "rb")
    if not f then
      print("quest_zone_spec: skipped QuestieDB check (TrueLevel-data not present)")
      return
    end
    f:close()
    local db = dofile(root .. "/tools/questie_forever.lua").load(QUESTIE)
    local function sortOf(id)
      local r = db.quests[id]
      return r and tonumber(r[17])
    end
    local n = 0
    for id in pairs(ns._QD.Q) do
      if sortOf(id) == 1417 then n = n + 1 end
    end
    H.isTrue(n >= 10, "quests sorted to 1417: " .. n)
    H.eq(table.concat(QZONE.areaCollisions(ns._QD.Q, sortOf), "; "), "",
      "run luajit tools/apply_quest_zone_repair.lua --out DB")
  end)

  H.it("negative control: a quest stored on 1417 with no dungeon bit is caught twice", function()
    local Q = {
      [4146] = { "Zapper Fuel", 52, 47, 178, 0, 1417, 0 },
      [690] = { "Malin's Request", 40, 32, 77, 0, 1417, 0 }, -- an Arathi quest, sort 45
    }
    local sort = { [4146] = 1417, [690] = 45 }
    local got = QZONE.areaCollisions(Q, function(id) return sort[id] end)
    H.eq(#got, 2, table.concat(got, "; "))
  end)
end)

-- 2026-12-17: 100 quests QuestieDB sorts into an instance area (Q167 and
-- Q168 in the Deadmines, 93 Forever instance-area quests) had no dungeon
-- bit, so the planner offered them as open-world pickups. The build now
-- sets it (tools/quest_zone.lua instanceSort) and
-- tools/apply_quest_zone_repair.lua set it on DB/.
H.describe("zone audit: every quest sorted into an instance area is a dungeon quest", function()
  H.it("shipped DB: no instance-area sort without the dungeon bit, except the talk-only steps", function()
    local names, instance = QZONE.readZones(QUESTIE .. "/zones.lua")
    if not names then
      print("quest_zone_spec: skipped instance-area check (TrueLevel-data not present)")
      return
    end
    local db = dofile(root .. "/tools/questie_forever.lua").load(QUESTIE)
    local function sortOf(id)
      local r = db.quests[id]
      return r and tonumber(r[17])
    end
    H.isTrue(instance[1581] and instance[16620], "Deadmines and Alcaz Prison read as instance areas")
    H.eq(table.concat(QZONE.missingDungeonBit(ns._QD.Q, sortOf, instance), "; "), "",
      "run luajit tools/apply_quest_zone_repair.lua --out DB")
    -- The exceptions are real: sorted into an instance, and left without the bit.
    for id in pairs(QZONE.INSTANCE_SORT_EXCEPTIONS) do
      H.isTrue(instance[sortOf(id)], "Q" .. id .. " is sorted into an instance area")
      H.eq(ns._QD.Q[id][7] % 2, 0, "Q" .. id .. " stays an open-world talk")
    end
  end)

  H.it("negative control: a Deadmines quest with no bit is caught; an exception and a flagged row are not", function()
    local Q = {
      [167] = { "Oh Brother. . .", 20, 15, 77, 0, 1453, 0 },
      [168] = { "Collecting Memories", 18, 13, 77, 0, 1453, 1 },
      [1489] = { "Hamuul Runetotem", 18, 10, 178, 0, 1456, 0 },
      [783] = { "A Threat Within", 1, 1, 77, 0, 1429, 0 }, -- Elwynn, open world
    }
    local sort = { [167] = 1581, [168] = 1581, [1489] = 718, [783] = 12 }
    local got = QZONE.missingDungeonBit(Q, function(id) return sort[id] end, { [1581] = true, [718] = true })
    H.eq(table.concat(got, "; "), "Q167 sorted to instance area 1581 has no dungeon bit")
  end)
end)

H.describe("zone audit: the quest zone fallback is the build's rule", function()
  H.it("givers first, then start objects, enders, kill targets; 0 when none spawn", function()
    local N = { [1] = { "g", { { 1413, { { 1, 1 } } } } }, [2] = { "e", { { 1446, { { 1, 1 } } } } } }
    local O = { [5] = { "o", { { 1425, { { 1, 1 } } } } } }
    H.eq(QZONE.fallbackUi({ [9] = { 1 }, [10] = { 5 } }, N, O), 1413)
    H.eq(QZONE.fallbackUi({ [9] = { 99 }, [10] = { 5 } }, N, O), 1425)
    H.eq(QZONE.fallbackUi({ [12] = { 2 } }, N, O), 1446)
    H.eq(QZONE.fallbackUi({ [9] = { 99 } }, N, O), 0)
  end)
end)
