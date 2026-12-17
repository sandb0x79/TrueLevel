-- 0.17.63 fix/refile-spawns: an objective point the source filed on a
-- neighbour map is re-filed at build time onto the zone it stands in
-- (tools/spawn_refile.lua). Proving Your Worth (323, Duskwood) kills
-- Skeletal Raiders, Healers and Warders at Raven Hill, which the DB stored
-- on Westfall (1436) at 74.9,42.5: Planner.score dropped the step out of
-- the Duskwood focus and Areas.inAreaPoints found no mob on the player's
-- map. Hogger (176, Elwynn) was stored on Westfall at 69.1,23.4 the same way.
local H = arg.harness
local ns = TrueLevel
local REFILE = dofile((TrueLevelRoot or ".") .. "/tools/spawn_refile.lua")

local ELWYNN, DUSKWOOD, WESTFALL = 1429, 1431, 1436

local function yardsApart(B, a, b)
  local ax, ay = REFILE.toWorld(B, a[1], a[2], a[3])
  local bx, by = REFILE.toWorld(B, b[1], b[2], b[3])
  return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

-- Nearest stored point of N[id] to an old (map, x, y), with its map.
local function nearest(id, old)
  local B = ns._QD.B
  local best, bestD
  for _, grp in ipairs(ns._QD.N[id][2]) do
    for _, p in ipairs(grp[2]) do
      local d = yardsApart(B, old, { grp[1], p[1], p[2] })
      if not bestD or d < bestD then
        best, bestD = { grp[1], p[1], p[2] }, d
      end
    end
  end
  return best, bestD
end

local function onMap(id, ui)
  for _, grp in ipairs(ns._QD.N[id][2]) do
    if grp[1] == ui then
      return true
    end
  end
  return false
end

H.describe("0.17.63 refile: objective points stored on the zone they stand in", function()
  H.it("Proving Your Worth's skeletons are on Duskwood, a few yards from the old Westfall points", function()
    local old = {
      [1110] = { WESTFALL, 74.9, 42.5 },
      [787] = { WESTFALL, 74.6, 43.1 },
      [785] = { WESTFALL, 74.6, 37.5 },
    }
    for id, pt in pairs(old) do
      H.isFalse(onMap(id, WESTFALL), "N" .. id .. " still has a Westfall point")
      local at, d = nearest(id, pt)
      H.eq(at[1], DUSKWOOD, "N" .. id .. " map")
      H.isTrue(at[2] < 30, "west Duskwood, x=" .. tostring(at[2]))
      H.isTrue(d < 5, string.format("N%d moved %.1f yd", id, d))
    end
  end)

  H.it("Hogger is on Elwynn at 27.0,86.7, where the Westfall point stood", function()
    -- His other point (Westfall 68.2,29.0) has no clear quest vote: kept.
    for _, grp in ipairs(ns._QD.N[448][2]) do
      for _, p in ipairs(grp[2]) do
        H.isFalse(grp[1] == WESTFALL and p[1] == 69.1 and p[2] == 23.4, "the old Westfall point is back")
      end
    end
    local at, d = nearest(448, { WESTFALL, 69.1, 23.4 })
    H.eq(at[1], ELWYNN)
    H.isTrue(math.abs(at[2] - 27.0) < 0.2 and math.abs(at[3] - 86.7) < 0.2,
      string.format("%.1f,%.1f", at[2], at[3]))
    H.isTrue(d < 5, string.format("moved %.1f yd", d))
  end)

  H.it("standing at Raven Hill, the kill step is Duskwood work with mobs in the area", function()
    local w = ns.Snapshot.fromTest({ mapID = DUSKWOOD, x = 0.162, y = 0.375, level = 25, faction = "Alliance",
      onQuest = { [323] = { objectives = { { finished = false, text = "x" } } } } })
    local step = ns.QuestDB.makeStep("complete", 323, w)
    H.eq(step.where.mapID, DUSKWOOD, "bucketed and scored in the Duskwood focus")
    local pts = ns.Areas.inAreaPoints(step, w, DUSKWOOD, 16.2, 37.5)
    H.isTrue(#pts > 0, "the in-area arrow sees the skeletons on the player's map")
  end)

  H.it("the committed DB is the pipeline's output: a rerun moves nothing", function()
    local function copy(t)
      if type(t) ~= "table" then return t end
      local c = {}
      for k, v in pairs(t) do c[k] = copy(v) end
      return c
    end
    local QD = ns._QD
    local moves = REFILE.apply(copy(QD.N), copy(QD.O), QD.I, QD.Q, QD.B)
    H.eq(#moves, 0, "run luajit tools/apply_spawn_refile.lua --out DB, then tools/build_areas.lua")
  end)
end)

-- A synthetic world: maps 1 and 2 share continent 0 (2 is the north-west
-- quarter of 1), map 3 is on continent 1 with the same world box.
local B = {
  [1] = { 0, 1000, 0, 1000, 0 },
  [2] = { 0, 1000, 500, 1000, 500 },
  [3] = { 1, 1000, 0, 1000, 0 },
}

local function world()
  local N = {
    [10] = { "Giver A", { { 1, { { 25, 25 } } } } },
    [11] = { "Giver B", { { 1, { { 75, 75 } } } } },
    [12] = { "Giver C", { { 1, { { 25, 75 } } } } },
    [100] = { "Inside", { { 1, { { 25, 25 } } } } },        -- map 2 holds it: moves
    [101] = { "Outside", { { 1, { { 75, 75 } } } } },       -- map 2 does not hold it
    [102] = { "Other continent", { { 1, { { 25, 75 } } } } }, -- zone 3 is continent 1
  }
  local function q(zone, giver, kill)
    return { "q", 1, 1, 0, 0, zone, 0, 0, giver and { giver } or nil, nil, nil, nil, nil,
      nil, nil, nil, kill and { kill } or nil }
  end
  local Q = {
    q(2, 10), q(2, 10), q(2, nil, 100),
    q(2, 11), q(2, 11), q(2, nil, 101),
    q(3, 12), q(3, 12), q(3, nil, 102),
  }
  return N, {}, {}, Q
end

-- The guard: every move stays on its continent and inside the target map.
local function badMoves(moves)
  local bad = {}
  for _, mv in ipairs(moves) do
    if B[mv.from][1] ~= B[mv.to][1] or mv.nx < 0 or mv.nx > 100 or mv.ny < 0 or mv.ny > 100 then
      bad[#bad + 1] = mv.kind .. mv.id
    end
  end
  return bad
end

H.describe("0.17.63 refile: never across continents or outside the target map", function()
  H.it("onMap refuses another continent and a point outside the rectangle", function()
    local x, y = REFILE.onMap(B, 1, 25, 25, 2)
    H.eq(x, 50)
    H.eq(y, 50)
    H.isNil(REFILE.onMap(B, 1, 75, 75, 2), "outside map 2")
    H.isNil(REFILE.onMap(B, 1, 25, 25, 3), "another continent")
  end)

  H.it("only the point inside the same-continent zone moves", function()
    local N, O, I, Q = world()
    local moves = REFILE.apply(N, O, I, Q, B)
    H.eq(#moves, 1)
    H.eq(moves[1].id, 100)
    H.eq(#badMoves(moves), 0)
    H.eq(N[100][2][1][1], 2)
    H.eq(N[100][2][1][2][1][1], 50)
    H.eq(N[101][2][1][1], 1, "outside the rectangle: kept")
    H.eq(N[102][2][1][1], 1, "zone on another continent: kept")
    H.eq(#REFILE.apply(N, O, I, Q, B), 0, "a second run moves nothing")
  end)

  H.it("negative control: without the onMap guard the check catches both bad moves", function()
    local saved = REFILE.onMap
    REFILE.onMap = function(b, ui, x, y, target)
      return REFILE.toPct(b, target, REFILE.toWorld(b, ui, x, y))
    end
    local N, O, I, Q = world()
    local ok, moves = pcall(REFILE.apply, N, O, I, Q, B)
    REFILE.onMap = saved
    H.isTrue(ok, tostring(moves))
    local bad = badMoves(moves)
    table.sort(bad)
    H.eq(table.concat(bad, ","), "N101,N102")
  end)
end)

-- 2026-12-17 zone audit triage: tools/spawn_refile_exceptions.lua lists the
-- objective points the vote cannot move (a capital-city tag, a giver kept by
-- another zone's quest, no clear vote), each with the QuestieDB point that
-- agrees. Gazz'uz (Q832) was filed on Orgrimmar at Skull Rock, the Boulder
-- Lode Mine Venture Co. (Q896) on Durotar.

-- Exception rows whose entity still has a point on `from` (the committed DB
-- is not the pipeline's output for that row).
local function leftOnFrom(N, O, list)
  local out = {}
  for _, ex in ipairs(list) do
    local row = (ex.kind == "N" and N or O)[ex.id]
    for _, grp in ipairs(row and row[2] or {}) do
      if grp[1] == ex.from then out[#out + 1] = ex.kind .. ex.id end
    end
  end
  return out
end

H.describe("zone audit triage: the refile exception list", function()
  H.it("every row names its evidence and is applied in the committed DB", function()
    local QD = ns._QD
    local list = REFILE.exceptions()
    H.isTrue(#list >= 12, "rows: " .. #list)
    for _, ex in ipairs(list) do
      H.isTrue(type(ex.why) == "string" and ex.why:match("QuestieDB") ~= nil, ex.kind .. ex.id .. " cites its source")
      local row = (ex.kind == "N" and QD.N or QD.O)[ex.id]
      local onTo = false
      for _, grp in ipairs(row[2]) do
        if grp[1] == ex.to then onTo = true end
      end
      H.isTrue(onTo, ex.kind .. ex.id .. " has a point on " .. ex.to)
    end
    H.eq(table.concat(leftOnFrom(QD.N, QD.O, list), ","), "",
      "run luajit tools/apply_spawn_refile.lua --out DB, then tools/build_areas.lua")
  end)

  H.it("Gazz'uz is on Durotar at Skull Rock, where QuestieDB has him", function()
    local at = nearest(3204, { 1454, 72.8, 87.6 })
    H.eq(at[1], 1411)
    H.isTrue(math.abs(at[2] - 51.8) < 0.3 and math.abs(at[3] - 10.0) < 0.3,
      string.format("%.1f,%.1f", at[2], at[3]))
  end)

  H.it("an exception moves only points the target map holds, once", function()
    local N = {
      [200] = { "Two points", { { 1, { { 25, 25 }, { 75, 75 } } } } },
    }
    local list = { { kind = "N", id = 200, from = 1, to = 2, why = "test" } }
    local moves = REFILE.applyExceptions(N, {}, B, list)
    H.eq(#moves, 1, "the point outside map 2 stays")
    H.eq(N[200][2][1][1], 1)
    H.eq(N[200][2][1][2][1][1], 75)
    H.eq(N[200][2][2][1], 2)
    H.eq(N[200][2][2][2][1][1], 50)
    H.eq(#REFILE.applyExceptions(N, {}, B, list), 0, "a second run moves nothing")
    H.eq(table.concat(leftOnFrom(N, {}, list), ","), "N200", "the kept point is reported")
  end)

  H.it("negative control: an exception row the DB has not applied is caught", function()
    local N = { [3204] = { "Gazz'uz", { { 1454, { { 72.8, 87.6 } } } } } }
    local list = { { kind = "N", id = 3204, from = 1454, to = 1411, why = "QuestieDB" } }
    H.eq(table.concat(leftOnFrom(N, {}, list), ","), "N3204")
  end)
end)

-- The list is a real input to REFILE.apply: the same table with the row
-- moves the point, with {} it stays (no quest votes for N300).
H.describe("zone audit triage: REFILE.apply reads the exception list it is given", function()
  local function lone()
    return { [300] = { "No vote", { { 1, { { 25, 25 } } } } } }
  end
  local row = { kind = "N", id = 300, from = 1, to = 2, why = "test" }

  H.it("with the row, apply moves the point onto map 2", function()
    local N = lone()
    local moves = REFILE.apply(N, {}, {}, {}, B, { row })
    H.eq(#moves, 1)
    H.eq(moves[1].how, "exception")
    H.eq(N[300][2][1][1], 2)
    H.eq(N[300][2][1][2][1][1], 50)
  end)

  H.it("control: with an empty list, apply leaves it on map 1", function()
    local N = lone()
    H.eq(#REFILE.apply(N, {}, {}, {}, B, {}), 0)
    H.eq(N[300][2][1][1], 1)
    H.eq(N[300][2][1][2][1][1], 25)
  end)

  H.it("a point the target group already holds is not duplicated", function()
    local N = { [301] = { "Both maps", { { 1, { { 25, 25 } } }, { 2, { { 50.05, 50 } } } } } }
    local moves = REFILE.applyExceptions(N, {}, B, { { kind = "N", id = 301, from = 1, to = 2, why = "test" } })
    H.eq(#moves, 1)
    H.eq(#N[301][2], 1, "only the map 2 group is left")
    H.eq(#N[301][2][1][2], 1, "one point, not two")
  end)
end)
