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
