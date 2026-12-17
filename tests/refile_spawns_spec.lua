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
