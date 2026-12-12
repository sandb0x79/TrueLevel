-- 0.17.47: Questie Forever gave object 415106 Burned-Out Remains (Barrens)
-- a copy of the Westfall points of 415107, the Westfall Burned-Out Remains.
-- They start and end the mirrored quests "... and that note you found":
-- Q79007 (Horde) starts at 415106 and ends at 415107, Q79008 (Alliance)
-- starts at 415107 and ends at 415106 or 417072, both in the Barrens. With
-- the copy, enderWhere preferred Q79008's map (Westfall) and sent Alliance
-- players back to the object the quest starts at. tools/spawn_drops.lua
-- drops the copied points in every build; this pins the turn-in and fails
-- if a dropped point comes back.
local H = arg.harness
local ns = TrueLevel
local QD = ns.QuestDB
local DROPS = dofile((_G.TrueLevelRoot or ".") .. "/tools/spawn_drops.lua")

local BARRENS, WESTFALL = 1413, 1436
local ALLIANCE_NOTE, HORDE_NOTE = 79008, 79007

local function at(mapID, x, y, faction, race)
  return ns.Snapshot.fromTest({
    level = 18, mapID = mapID, x = x, y = y, faction = faction, race = race, class = "WARRIOR",
  })
end

local function near(ax, ay, bx, by, tol)
  return math.abs(ax - bx) <= tol and math.abs(ay - by) <= tol
end

local function copyRow(row)
  local packed = {}
  for i, g in ipairs(row[2]) do
    local pts = {}
    for j, p in ipairs(g[2]) do pts[j] = { p[1], p[2] } end
    packed[i] = { g[1], pts }
  end
  return { row[1], packed }
end

H.describe("0.17.47 copied object spawns", function()
  H.it("Q79008 turns in at the Barrens, not at its Westfall starter", function()
    local step = QD.makeStep("turnin", ALLIANCE_NOTE, at(WESTFALL, 37, 50, "Alliance", "Human"))
    H.notNil(step and step.where, "turn-in point")
    local w = step.where
    H.isTrue(w.mapID ~= WESTFALL, "turn-in map: " .. tostring(w.mapID))
    -- firstPoint labels a point with the smallest map that holds it, so read
    -- it back on the Barrens map before comparing.
    local ui, x, y = QD.remapPoint(w.mapID, w.x, w.y, BARRENS)
    H.eq(ui, BARRENS)
    H.isTrue(near(x, y, 46.3, 73.9, 0.3), string.format("Barrens point %.1f,%.1f", x, y))
  end)

  H.it("Q79007 still turns in at the Westfall remains (415107)", function()
    local step = QD.makeStep("turnin", HORDE_NOTE, at(BARRENS, 46, 74, "Horde", "Orc"))
    local w = step and step.where
    H.notNil(w, "turn-in point")
    H.eq(w.mapID, WESTFALL)
    H.isTrue(near(w.x, w.y, 37.4, 50.6, 0.15), string.format("Westfall point %.1f,%.1f", w.x, w.y))
  end)

  H.it("no dropped spawn point is back in DB/Spawns.lua", function()
    H.isTrue(#DROPS.DROPS >= 1, "drop table is empty")
    local back = DROPS.reappeared(ns._QD.N, ns._QD.O)
    H.eq(#back, 0, "reappeared: " .. table.concat(back, "; "))
  end)

  H.it("every dropped point still belongs to the entity it was copied from", function()
    for _, d in ipairs(DROPS.DROPS) do
      H.isTrue(type(d.reason) == "string" and d.reason ~= "", "reason for " .. d.kind .. d.id)
      local owner = (d.kind == "N" and ns._QD.N or ns._QD.O)[d.copyOf]
      local probe = { [d.id] = owner }
      local found = d.kind == "N" and DROPS.reappeared(probe, {}) or DROPS.reappeared({}, probe)
      H.eq(#found, #d.points, d.kind .. d.copyOf .. " holds the points")
    end
  end)

  H.it("negative control: the guard sees a dropped point put back, and apply removes it", function()
    local row = copyRow(ns._QD.O[415106])
    row[2][#row[2] + 1] = { WESTFALL, { { 37.4, 50.6 }, { 37.5, 50.7 } } }
    local O = { [415106] = row, [415107] = copyRow(ns._QD.O[415107]) }
    H.eq(#DROPS.reappeared({}, O), 2)
    H.eq(DROPS.apply({}, O), 2)
    H.eq(#DROPS.reappeared({}, O), 0)
    H.eq(#O[415106][2], 1)
    H.eq(O[415106][2][1][1], BARRENS)
    H.eq(#O[415107][2][1][2], 2, "the owner keeps its points")
  end)
end)
