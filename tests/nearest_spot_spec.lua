-- 0.17.52: a giver or ender with several spots in the zone follows the
-- player. Live (2026-12-14): a level 20 dwarf priest underwater in Loch
-- Modan at 48.05, 39.71, next to a Discarded Fishing Toolbox (O[665289],
-- three spots on 1432), was sent 263 yd to the 49.7, 53.8 toolbox. The
-- step was built at re-plan time from wherever the player stood then, and
-- re-plans run on events, not on movement, so its spot went stale.
local H = arg.harness
local ns = TrueLevel
local root = _G.TrueLevelRoot or "."

local LOCH = 1432

local function world(x, y, extra)
  local f = { level = 20, class = "PRIEST", race = "Dwarf", faction = "Alliance", mapID = LOCH, zone = "Loch Modan", x = x, y = y }
  for k, v in pairs(extra or {}) do
    f[k] = v
  end
  return ns.Snapshot.fromTest(f)
end

local function near(a, b)
  return a and b and math.abs(a - b) < 0.05
end

-- The real UI/Arrow.lua with stub widgets, as arrival_spec does.
local function withArrow(fn)
  local saved = { Arrow = ns.Arrow, player = _G.MockPlayer, accountDB = ns.accountDB }
  ns.accountDB = { settings = {} }
  assert(loadfile(root .. "/UI/Arrow.lua"))()
  local A = ns.Arrow
  local function text()
    return { SetText = function() end }
  end
  A.frame = { IsShown = function() return true end, Show = function() end, Hide = function() end }
  A.tex = { SetAlpha = function() end, SetTexCoord = function() end, SetRotation = function() end,
    SetTexture = function() end, GetTexture = function() return "Arrow3D" end }
  A.dist, A.obj = text(), text()
  local ok, err = pcall(fn, A)
  ns.Arrow = saved.Arrow
  _G.MockPlayer = saved.player
  ns.accountDB = saved.accountDB
  if not ok then
    error(err, 0)
  end
end

local function standAt(x, y)
  _G.MockPlayer = {
    level = 20, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = LOCH, bestMapID = LOCH, facing = 0,
    mapPositions = { [LOCH] = { x / 100, y / 100 } },
  }
end

H.describe("0.17.52 multi-spot giver: aim follows the player", function()
  H.it("a toolbox step planned at the south spot re-aims at the one beside you", function()
    local step = ns.QuestDB.makeStep("accept", 86614, world(50, 56))
    H.isTrue(near(step.where.x, 49.7) and near(step.where.y, 53.8), "planned at the south toolbox")
    withArrow(function(A)
      standAt(48.05, 39.71)
      A:update(step, world(50, 56))
      A:tick()
      local w = A.step.where
      H.isTrue(near(w.x, 48.1) and near(w.y, 39.6), "aim " .. tostring(w.x) .. ", " .. tostring(w.y))
      H.eq(w.mapID, LOCH)
      H.eq(w.npc, "Discarded Fishing Toolbox")
    end)
  end)

  H.it("the shared re-aim follows a walk across all three spots", function()
    local step = ns.QuestDB.makeStep("accept", 86614, world(50, 56))
    ns.QuestDB.aimNearestSpot(step, { mapID = LOCH, x = 45, y = 44 })
    H.isTrue(near(step.where.x, 45.6) and near(step.where.y, 43.4), "west toolbox")
    ns.QuestDB.aimNearestSpot(step, { mapID = LOCH, x = 48, y = 40 })
    H.isTrue(near(step.where.x, 48.1) and near(step.where.y, 39.6), "north toolbox")
    ns.QuestDB.aimNearestSpot(step, { mapID = LOCH, x = 50, y = 55 })
    H.isTrue(near(step.where.x, 49.7) and near(step.where.y, 53.8), "south toolbox")
  end)

  H.it("a turn-in at a multi-spot ender re-aims the same way", function()
    -- Silver of the Waves ends at N[1684]; a synthetic ender step keeps the
    -- test off any one NPC's spawn count: the re-aim must match enderWhere.
    local w0 = world(50, 56, { onQuest = { [86614] = { complete = true, objectives = {} } } })
    local step = ns.QuestDB.makeStep("turnin", 86614, w0)
    H.notNil(step.where)
    local live = { mapID = step.where.mapID, x = 10, y = 90 }
    ns.QuestDB.aimNearestSpot(step, live)
    local want = ns.QuestDB.enderWhere(86614, live)
    H.eq(step.where.x, want.x)
    H.eq(step.where.y, want.y)
  end)

  H.it("leaves guide steps, other zones and checked-spot repoints alone", function()
    local guideStep = { kind = "accept", quest = 86614, where = { mapID = LOCH, x = 49.7, y = 53.8 } }
    ns.QuestDB.aimNearestSpot(guideStep, { mapID = LOCH, x = 48, y = 40 })
    H.eq(guideStep.where.y, 53.8)
    local step = ns.QuestDB.makeStep("accept", 86614, world(50, 56))
    -- Out of zone (a live read that fell back to another map): no nearest,
    -- so the planned spot stays.
    local away = ns.QuestDB.makeStep("accept", 86614, world(48, 40))
    H.eq(away.where.y, 39.6)
    H.isTrue(not ns.QuestDB.aimNearestSpot(away, { mapID = 1429, x = 50, y = 50 }), "other zone")
    H.eq(away.where.y, 39.6)
    step.where.reaim = nil -- a copy that replaced the target (repointGiver, a guide spot)
    ns.QuestDB.aimNearestSpot(step, { mapID = LOCH, x = 48, y = 40 })
    H.eq(step.where.y, 53.8)
  end)

  H.it("an Areas copy drops the mark and keeps its own aim", function()
    local step = ns.QuestDB.makeStep("accept", 86614, world(50, 56))
    H.eq(step.where.reaim, "starter")
    local copy = ns.Areas.pinTrigger(step, world(50, 56), { points = { { mapID = LOCH, x = 10, y = 10 } } })
    H.isTrue(copy.where.reaim == nil, "Areas copy keeps no mark")
    ns.QuestDB.aimNearestSpot(copy, { mapID = LOCH, x = 48, y = 40 })
    H.eq(copy.where.x, 10)
  end)
end)

-- Review (0.17.52): the per-tick re-aim picks from a list cached per step,
-- so it must still agree with starterWhere / enderWhere wherever you stand,
-- and cost nothing while you have not moved past the threshold.
H.describe("0.17.52 re-aim: cached list, same pick, cheap ticks", function()
  local walk = { { 45, 44 }, { 48, 40 }, { 50, 55 }, { 47, 47 }, { 49, 46.5 }, { 46.5, 50 }, { 30, 70 }, { 60, 20 } }

  H.it("agrees with starterWhere and enderWhere at every point of a walk", function()
    local savedNow = _G.MockNow
    _G.MockNow = 0
    local accept = ns.QuestDB.makeStep("accept", 86614, world(50, 56))
    local w0 = world(50, 56, { onQuest = { [86614] = { complete = true, objectives = {} } } })
    local turnin = ns.QuestDB.makeStep("turnin", 86614, w0)
    for i = 1, #walk do
      local live = { mapID = LOCH, x = walk[i][1], y = walk[i][2] }
      ns.QuestDB.aimNearestSpot(accept, live)
      local want = ns.QuestDB.starterWhere(86614, live)
      H.isTrue(accept.where.x == want.x and accept.where.y == want.y,
        "starter at " .. live.x .. "," .. live.y .. ": " .. tostring(accept.where.x) .. " vs " .. tostring(want.x))
      if turnin.where.mapID == LOCH then
        ns.QuestDB.aimNearestSpot(turnin, live)
        local wantE = ns.QuestDB.enderWhere(86614, live)
        H.isTrue(turnin.where.x == wantE.x and turnin.where.y == wantE.y, "ender at " .. live.x .. "," .. live.y)
      end
    end
    _G.MockNow = savedNow
  end)

  H.it("a tick inside the threshold asks no map parent and builds no table", function()
    local savedNow = _G.MockNow
    _G.MockNow = 100
    local step = ns.QuestDB.makeStep("accept", 86614, world(50, 56))
    local live = { mapID = LOCH, x = 48.05, y = 39.71 }
    ns.QuestDB.aimNearestSpot(step, live)
    H.isTrue(near(step.where.x, 48.1), "first pick")
    local C, P, U = ns.Compat, ns.Planner, ns.Util
    local origParent, origZone, origDist = C.mapParentID, P.zoneMapID, U.distance
    local parents, zones, dists = 0, 0, 0
    C.mapParentID = function(...) parents = parents + 1 return origParent(...) end
    P.zoneMapID = function(...) zones = zones + 1 return origZone(...) end
    U.distance = function(...) dists = dists + 1 return origDist(...) end
    local ok, err = pcall(function()
      -- Jitter well under half a map-percent, inside the same second.
      -- LuaJIT's trace compiler allocates on its own; measure the code.
      if jit and jit.off then
        jit.off()
      end
      collectgarbage("collect")
      collectgarbage("stop")
      local before = collectgarbage("count")
      for i = 1, 2000 do
        live.x = 48.05 + (i % 7) * 0.03
        live.y = 39.71 - (i % 5) * 0.03
        ns.QuestDB.aimNearestSpot(step, live)
      end
      local grew = collectgarbage("count") - before
      collectgarbage("restart")
      H.eq(parents, 0)
      H.eq(zones, 0)
      H.eq(dists, 0)
      H.isTrue(grew < 1, "allocated " .. grew .. " KB over 2000 still ticks")
      -- Control: a real move (or a second later) does pick again, still
      -- without walking map parents on the same map.
      live.x, live.y = 45, 44
      ns.QuestDB.aimNearestSpot(step, live)
      H.isTrue(dists > 0, "a move past the threshold picks")
      H.eq(zones, 0)
      H.isTrue(near(step.where.x, 45.6), "west toolbox")
      dists = 0
      live.x, live.y = 45.01, 44.01
      _G.MockNow = 101.5
      ns.QuestDB.aimNearestSpot(step, live)
      H.isTrue(dists > 0, "a second later picks again")
    end)
    collectgarbage("restart")
    if jit and jit.on then
      jit.on()
    end
    C.mapParentID, P.zoneMapID, U.distance = origParent, origZone, origDist
    _G.MockNow = savedNow
    if not ok then
      error(err, 0)
    end
  end)

  H.it("an item start names the dropper the arrow now points at", function()
    local D = ns._QD
    local Q, N, I = 990501, 990601, 990701
    D.Q[Q] = { "Drop Test", 18, 10, 255, 0, LOCH, 0, 0, nil, nil, { I } }
    D.N[N] = { "North Gnasher", { { LOCH, { { 40.0, 30.0 } } } } }
    D.N[N + 1] = { "South Gnasher", { { LOCH, { { 40.0, 70.0 } } } } }
    D.I[I] = { { N, N + 1 }, nil }
    local ok, err = pcall(function()
      local savedNow = _G.MockNow
      _G.MockNow = 0
      local step = ns.QuestDB.makeStep("accept", Q, world(40, 31))
      H.isTrue(step.itemStart, "item start")
      H.eq(step.where.y, 30)
      H.eq(step.where.npc, "North Gnasher")
      H.isTrue(step.text:find("North Gnasher", 1, true) ~= nil, step.text)
      ns.QuestDB.aimNearestSpot(step, { mapID = LOCH, x = 40, y = 69 })
      _G.MockNow = savedNow
      H.eq(step.where.y, 70)
      H.eq(step.where.npc, "South Gnasher")
      H.isTrue(step.text:find("South Gnasher", 1, true) ~= nil, step.text)
      H.isTrue(step.where.npcId == nil, "a drop mob is not a giver")
    end)
    D.Q[Q], D.N[N], D.N[N + 1], D.I[I] = nil, nil, nil, nil
    if not ok then
      error(err, 0)
    end
  end)
end)
