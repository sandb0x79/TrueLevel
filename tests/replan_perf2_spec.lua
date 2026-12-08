-- 0.16.6 re-plan cost guards. Count-based, never timed: the per-resolve
-- step facts, the per-id QuestDB memos, the cross-resolve remapped spawn
-- points and the stepYards memo each keep a repeat from doing the work
-- again. Every guard has a negative control showing the counter would see
-- the repeat. Timing lives in tools/bench_resolve.lua, outside the suite.
local H = arg.harness
local ns = TrueLevel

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

-- Wrapped calls of one resolve, counted the way /tl perf counts them.
local function countResolve(world)
  local guide = ns.Registry.pickDefault(world)
  local tick = 0
  local run = ns.Perf.run(function()
    ns.Engine.resolve(guide, world, ns.Progress.newEmpty())
  end, function()
    tick = tick + 1
    return tick
  end)
  H.isTrue(run and run.ok, "counted resolve ran: " .. tostring(run and run.err))
  return run
end

local function calls(run, name)
  local e = run.entries[name]
  return e and e.calls or 0
end

-- Counts QuestDB.row reads while fn runs.
local function countRows(fn)
  local real = ns.QuestDB.row
  local n = 0
  ns.QuestDB.row = function(id)
    n = n + 1
    return real(id)
  end
  local ok, err = pcall(fn)
  ns.QuestDB.row = real
  H.isTrue(ok, tostring(err))
  return n
end

-- Kill step for Raptor Mastery (195), in the log above.
local function raptorStep()
  return { kind = "complete", quest = 195, where = { mapID = 1434, x = 30, y = 30 } }
end

H.describe("replan perf (0.16.6 count guards)", function()
  H.it("asking levelBand, isDeferred and isGrey 50 times in one resolve reads the DB a bounded number of times", function()
    local world, step = stvWorld(), raptorStep()
    ns.Util.beginMemoScope()
    local n = countRows(function()
      for _ = 1, 50 do
        ns.Planner.levelBand(step, world)
        ns.Planner.isDeferred(step, world)
        ns.Planner.isGrey(step, world)
        ns.Planner.mobFit(step, world)
      end
    end)
    ns.Util.endMemoScope()
    H.isTrue(n <= 20, string.format("row reads %d", n))
  end)

  H.it("negative control: the same asks outside a resolve read the DB every time", function()
    local world, step = stvWorld(), raptorStep()
    local n = countRows(function()
      for _ = 1, 50 do
        ns.Planner.levelBand(step, world)
        ns.Planner.isDeferred(step, world)
        ns.Planner.isGrey(step, world)
        ns.Planner.mobFit(step, world)
      end
    end)
    H.isTrue(n > 20, string.format("row reads %d", n))
  end)

  H.it("a step edited inside a resolve is recomputed, not served stale", function()
    local world, step = stvWorld(), raptorStep()
    ns.Util.beginMemoScope()
    local before = ns.Planner.levelBand(step, world)
    step.qlevel = 60
    local after = ns.Planner.levelBand(step, world)
    local copy = { kind = "complete", quest = 195, where = step.where, qlevel = 60 }
    local fresh = ns.Planner.levelBand(copy, world)
    ns.Util.endMemoScope()
    H.isTrue(before ~= "red", "level 30ish raptors are not red at 35 (" .. tostring(before) .. ")")
    H.eq(after, "red", "qlevel 60 after the edit")
    H.eq(fresh, "red", "fresh step agrees")
  end)

  H.it("stepYards answers a repeated (where, from) pair from its memo", function()
    local world = stvWorld()
    local real = ns.Compat.worldDistance
    local n = 0
    ns.Compat.worldDistance = function(...)
      n = n + 1
      return real(...)
    end
    ns.Util.beginMemoScope()
    local where = { mapID = 1434, x = 40, y = 20 }
    local a = ns.Planner.stepYards({ where = where }, world)
    for _ = 1, 30 do
      ns.Planner.stepYards({ where = where }, world)
    end
    local moved = ns.Planner.stepYards({ where = { mapID = 1434, x = 41, y = 20 } }, world)
    ns.Util.endMemoScope()
    -- Negative control: outside a resolve every ask measures again.
    local outside = n
    ns.Planner.stepYards({ where = where }, world)
    ns.Planner.stepYards({ where = where }, world)
    ns.Compat.worldDistance = real
    H.eq(outside, 2, "one measure for the repeated pair, one for the moved point")
    H.eq(n - outside, 2, "unscoped asks are measured each time")
    H.isTrue(a ~= moved, "a moved point is not served the old distance")
  end)

  H.it("a second identical resolve builds no remapped spawn list again", function()
    local world = stvWorld()
    countResolve(world)
    local built = ns.QuestDB.remappedBuilt
    local run = countResolve(world)
    H.eq(ns.QuestDB.remappedBuilt - built, 0, "remapped lists reused")
    H.eq(calls(run, "QuestDB.remapPoint"), 0, "no remapPoint call on a warm resolve")
  end)

  H.it("negative control: a swapped bounds table rebuilds the remapped lists", function()
    local world = stvWorld()
    countResolve(world)
    local saved = ns._QD.B
    local copy = {}
    for k, v in pairs(saved) do
      copy[k] = v
    end
    ns._QD.B = copy
    local built = ns.QuestDB.remappedBuilt
    local ok, err = pcall(countResolve, world)
    ns._QD.B = saved
    H.isTrue(ok, tostring(err))
    H.isTrue(ns.QuestDB.remappedBuilt - built > 0, "fresh bounds rebuild the lists")
  end)

  H.it("a resolve makes at most half the wrapped calls it makes with every memo off", function()
    local world = stvWorld()
    countResolve(world)
    local with = countResolve(world).calls
    -- Negative control: Util.memo answering nil switches every per-resolve
    -- memo off, which is what the pre-0.16.6 call counts looked like.
    local realMemo = ns.Util.memo
    ns.Util.memo = function()
      return nil
    end
    local ok, run = pcall(countResolve, world)
    ns.Util.memo = realMemo
    H.isTrue(ok, tostring(run))
    local without = run.calls
    H.isTrue(with * 2 <= without, string.format("with memos %d, without %d", with, without))
  end)
end)

H.describe("/tl perf light (0.16.6)", function()
  H.it("light times only the rarely called functions and counts the rest", function()
    local world = stvWorld()
    local guide = ns.Registry.pickDefault(world)
    local t = 0
    local run = ns.Perf.runLight(function()
      ns.Engine.resolve(guide, world, ns.Progress.newEmpty())
    end, function()
      t = t + 1
      return t
    end)
    H.isTrue(run and run.ok and run.light, "light run finished")
    local hot = run.entries["QuestDB.row"]
    local rare = run.entries["Engine.resolve"]
    H.isTrue(hot and hot.calls > ns.Perf.LIGHT_MAX_CALLS, "QuestDB.row is hot")
    H.eq(hot.ms, 0, "hot function is counted, not timed")
    H.isTrue(rare and rare.ms > 0, "Engine.resolve is timed")
    H.isTrue(run.timedCalls < run.calls, "fewer timed than counted calls")
  end)

  H.it("negative control: a full run times the hot functions too", function()
    local world = stvWorld()
    local guide = ns.Registry.pickDefault(world)
    local t = 0
    local run = ns.Perf.run(function()
      ns.Engine.resolve(guide, world, ns.Progress.newEmpty())
    end, function()
      t = t + 1
      return t
    end)
    H.isTrue(run.entries["QuestDB.row"].ms > 0, "QuestDB.row timed in a full run")
    H.eq(run.timedCalls, run.calls, "every wrapped call timed")
  end)

  H.it("the wrapper cost is measured at run start and saved", function()
    local t = 0
    local run = ns.Perf.run(function() end, function()
      t = t + 1
      return t
    end)
    -- A counter clock: the wrapped loop ticks twice per call more than the
    -- plain loop, so the cost reads exactly 2 ticks.
    H.eq(run.wrapperMs, 2, "wrapper cost from the start-of-run probe")
    local sum = ns.Perf.summarize(run)
    H.eq(sum.wrapperMs, 2, "saved with the run")
    H.isTrue(sum.overheadMs ~= nil, "overhead estimate saved")
  end)
end)
