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
