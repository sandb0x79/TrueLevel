-- 0.16.2 re-plan cost guards. Count-based, never timed: a resolve asks the
-- client for each map point at most once, reuses remapped spawn points on
-- the next resolve, and walks the guide a bounded number of times. Each
-- guard has a negative control that shows the counter would catch a repeat.
-- Timing lives in tools/bench_resolve.lua, outside the suite.
local H = arg.harness
local ns = TrueLevel

-- Kurzen's Compound, Stranglethorn Vale: the world of the live measurement.
local function stvWorld()
  return ns.Snapshot.fromTest({
    level = 35,
    class = "ROGUE",
    race = "Human",
    faction = "Alliance",
    zone = "Stranglethorn Vale",
    mapID = 1434,
    x = 47.5,
    y = 9.0,
    completed = { [185] = true, [186] = true, [190] = true, [194] = true },
    onQuest = {
      [191] = { complete = true },
      [187] = { complete = false },
      [195] = { complete = false },
      [189] = { complete = false },
      [605] = { complete = false },
      [575] = { complete = true },
    },
  })
end

-- Client-shaped C_Map that records every GetWorldPosFromMapPos key.
local function withCountingMap(fn)
  local saved, savedVec = C_Map, CreateVector2D
  local B = ns._QD.B
  local asked = {}
  C_Map = {
    GetBestMapForUnit = function()
      return 1434
    end,
    GetWorldPosFromMapPos = function(mapID, pos)
      local key = tostring(mapID) .. ":" .. tostring(pos.x) .. ":" .. tostring(pos.y)
      asked[key] = (asked[key] or 0) + 1
      asked.total = (asked.total or 0) + 1
      local b = B[mapID]
      if not b then
        return nil, nil
      end
      return b[1], { x = b[4] + (b[5] - b[4]) * pos.y, y = b[2] + (b[3] - b[2]) * pos.x }
    end,
  }
  CreateVector2D = nil
  local ok, err = pcall(fn, asked)
  C_Map, CreateVector2D = saved, savedVec
  if not ok then
    error(err, 0)
  end
end

local function maxRepeat(asked)
  local worst = 0
  for k, n in pairs(asked) do
    if k ~= "total" and n > worst then
      worst = n
    end
  end
  return worst
end

H.describe("replan perf (0.16.2 count guards)", function()
  H.it("a resolve asks the client for each map point at most once", function()
    withCountingMap(function(asked)
      local world = stvWorld()
      local guide = ns.Registry.pickDefault(world)
      ns.Engine.resolve(guide, world, ns.Progress.newEmpty())
      H.isTrue((asked.total or 0) > 0, "resolve measured distances through C_Map")
      H.eq(maxRepeat(asked), 1, "no point converted twice in one resolve")
    end)
  end)

  H.it("negative control: outside a resolve repeats are counted", function()
    withCountingMap(function(asked)
      ns.Compat.worldPosFromMap(1434, 50, 50)
      ns.Compat.worldPosFromMap(1434, 50, 50)
      H.eq(maxRepeat(asked), 2, "the counter sees an uncached repeat")
    end)
  end)

  H.it("a second identical resolve remaps no spawn point again", function()
    local world = stvWorld()
    local guide = ns.Registry.pickDefault(world)
    ns.Engine.resolve(guide, world, ns.Progress.newEmpty())
    local before = ns.QuestDB.remapComputed
    ns.Engine.resolve(guide, world, ns.Progress.newEmpty())
    H.eq(ns.QuestDB.remapComputed - before, 0, "remapPoint answered from its memo")
  end)

  H.it("negative control: a swapped bounds table clears the remap memo", function()
    local world = stvWorld()
    local guide = ns.Registry.pickDefault(world)
    ns.Engine.resolve(guide, world, ns.Progress.newEmpty())
    local savedB = ns._QD.B
    local copy = {}
    for k, v in pairs(savedB) do
      copy[k] = v
    end
    ns._QD.B = copy
    local before = ns.QuestDB.remapComputed
    local ok, err = pcall(ns.Engine.resolve, guide, world, ns.Progress.newEmpty())
    ns._QD.B = savedB
    H.isTrue(ok, tostring(err))
    H.isTrue(ns.QuestDB.remapComputed - before > 0, "fresh bounds are remapped again")
  end)

  -- The step loop used to rescan the rest of the guide per step, so
  -- isApplicable ran O(steps^2) times. Cap: a few passes over the guide.
  local function countApplicable(fn)
    local real = ns.Engine.isApplicable
    local calls = 0
    ns.Engine.isApplicable = function(...)
      calls = calls + 1
      return real(...)
    end
    local ok, err = pcall(fn)
    ns.Engine.isApplicable = real
    if not ok then
      error(err, 0)
    end
    return calls
  end

  H.it("a resolve walks the guide a bounded number of times", function()
    local world = stvWorld()
    local guide = ns.Registry.pickDefault(world)
    local n = #guide.steps
    local calls = countApplicable(function()
      ns.Engine.resolve(guide, world, ns.Progress.newEmpty())
    end)
    H.isTrue(calls <= 8 * n, string.format("isApplicable %d calls for %d steps", calls, n))
  end)

  H.it("negative control: the same step checks outside a resolve exceed the cap", function()
    local world = stvWorld()
    local guide = ns.Registry.pickDefault(world)
    local n = #guide.steps
    local progress = ns.Progress.newEmpty()
    local calls = countApplicable(function()
      for i = 1, n do
        ns.Engine.stepSatisfied(guide.steps[i], world, progress, guide)
      end
    end)
    H.isTrue(calls > 8 * n, string.format("unscoped scan %d calls for %d steps", calls, n))
  end)

  -- A resolve that raises must still close its memo scope.
  local function raisingResolve(resolveFn)
    local real = ns.Engine.isApplicable
    ns.Engine.isApplicable = function()
      ns.Util.memo("probe").x = true
      error("boom", 0)
    end
    local world = stvWorld()
    local guide = ns.Registry.pickDefault(world)
    local ok, err = pcall(resolveFn, guide, world, ns.Progress.newEmpty())
    ns.Engine.isApplicable = real
    return ok, err
  end

  H.it("a resolve that errors rethrows and closes the memo scope", function()
    local ok, err = raisingResolve(ns.Engine.resolve)
    H.isTrue(not ok and tostring(err):find("boom", 1, true) ~= nil, "resolve rethrows the error")
    H.isTrue(ns.Util.memo("probe") == nil, "memo scope closed after the error")
  end)

  H.it("negative control: a scope opened without pcall stays open after an error", function()
    -- Engine.resolve minus the pcall: the error skips endMemoScope.
    local ok = raisingResolve(function(guide, world, progress)
      ns.Util.beginMemoScope()
      ns.Engine.isApplicable(guide.steps[1], world, progress, guide)
      ns.Util.endMemoScope()
    end)
    local leaked = ns.Util.memo("probe") ~= nil
    ns.Util.endMemoScope()
    H.isTrue(not ok and leaked, "unprotected scope is left open")
    H.isTrue(ns.Util.memo("probe") == nil, "cleanup closed it")
  end)
end)
