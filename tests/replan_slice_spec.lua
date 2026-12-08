-- 0.16.7 sliced re-plan (Core/Replan.lua). Every test drives a fake
-- millisecond clock, so the slicing is deterministic: no timing is trusted.
local H = arg.harness
local ns = TrueLevel
local root = TrueLevelRoot or "."
local R = ns.Replan
local U = ns.Util

ns.dprint = ns.dprint or function() end

-- Fake clock: every read advances it by `step` ms; advance(ms) jumps.
local function withClock(step, fn)
  local saved = R.clock
  local t = 0
  local clock = {}
  function clock.read()
    t = t + step
    return t
  end
  function clock.advance(ms)
    t = t + ms
  end
  R.clock = clock.read
  local ok, err = pcall(fn, clock)
  R.clock = saved
  R.cancel()
  if not ok then
    error(err, 0)
  end
end

-- Ticks until nothing runs or waits. Returns the number of ticks.
local function drain()
  for i = 1, 5000 do
    if not R.busy() and not R.queued() then
      return i - 1
    end
    R.tick()
  end
  error("the sliced re-plan never finished")
end

-- Deterministic dump: sorted keys, functions as "fn", a table seen before
-- as "<seen>". Two results with the same dump are byte-identical.
local function dump(v, seen, out, depth)
  local t = type(v)
  if t == "table" then
    if seen[v] or depth > 12 then
      out[#out + 1] = "<seen>"
      return
    end
    seen[v] = true
    local keys = {}
    for k in pairs(v) do
      keys[#keys + 1] = k
    end
    table.sort(keys, function(a, b)
      return type(a) .. tostring(a) < type(b) .. tostring(b)
    end)
    out[#out + 1] = "{"
    for i = 1, #keys do
      local k = keys[i]
      out[#out + 1] = type(k) == "table" and "<tablekey>" or tostring(k)
      out[#out + 1] = "="
      dump(v[k], seen, out, depth + 1)
      out[#out + 1] = ","
    end
    out[#out + 1] = "}"
  elseif t == "function" then
    out[#out + 1] = "fn"
  elseif t == "number" then
    out[#out + 1] = string.format("%.17g", v)
  else
    out[#out + 1] = t .. ":" .. tostring(v)
  end
end

local function dumpOf(v)
  local out = {}
  dump(v, {}, out, 0)
  return table.concat(out)
end

-- Lua 5.1 (the WoW client) cannot yield across pcall, xpcall, a
-- table.sort comparator or a gsub callback; LuaJIT can yield across some
-- of them, so the suite would miss it. This puts the 5.1 rule back: inside
-- any of them, coroutine.yield errors exactly as the client would.
local function withLua51Boundaries(fn)
  local real = { pcall = pcall, xpcall = xpcall, sort = table.sort, gsub = string.gsub, yield = coroutine.yield }
  local depth = {}
  local function key()
    return coroutine.running() or "main"
  end
  local function pack(...)
    return { n = select("#", ...), ... }
  end
  local function enter(f, ...)
    local k = key()
    depth[k] = (depth[k] or 0) + 1
    local res = pack(real.pcall(f, ...))
    depth[k] = depth[k] - 1
    return res
  end
  local function guarded(f)
    return function(...)
      local res = enter(f, ...)
      if not res[1] then
        error(res[2], 0)
      end
      return unpack(res, 2, res.n)
    end
  end
  _G.pcall = function(f, ...)
    local res = enter(f, ...)
    return unpack(res, 1, res.n)
  end
  _G.xpcall = function(f, handler)
    local res = enter(f)
    if not res[1] then
      return false, handler(res[2])
    end
    return unpack(res, 1, res.n)
  end
  table.sort = guarded(real.sort)
  string.gsub = guarded(real.gsub)
  coroutine.yield = function(...)
    if (depth[key()] or 0) > 0 then
      error("attempt to yield across C-call boundary", 2)
    end
    return real.yield(...)
  end
  local ok, err = real.pcall(fn)
  _G.pcall, _G.xpcall = real.pcall, real.xpcall
  table.sort, string.gsub, coroutine.yield = real.sort, real.gsub, real.yield
  if not ok then
    error(err, 0)
  end
end

-- The re-plan benchmark world (tools/bench_world.lua), in one mode.
local buildWorld = dofile(root .. "/tools/bench_world.lua")
local function withBenchWorld(mode, fn)
  local prevAccount, prevNs = TrueLevelAccountDB, ns.accountDB
  local prevChar, prevCharNs = TrueLevelCharDB, ns.charDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  TrueLevelCharDB = ns.Progress.defaultsChar()
  ns.charDB = TrueLevelCharDB
  ns.accountDB.settings.efficiencyMode = mode
  local world = buildWorld(false)
  local guide = ns.Registry.pickDefault(world)
  local ok, err = pcall(fn, world, guide)
  TrueLevelAccountDB, ns.accountDB = prevAccount, prevNs
  TrueLevelCharDB, ns.charDB = prevChar, prevCharNs
  if not ok then
    error(err, 0)
  end
end

local function slicedResolve(guide, world, budget, onSlice)
  return R.runToEnd(function()
    return ns.Engine.resolve(guide, world, ns.Progress.newEmpty())
  end, budget, onSlice)
end

H.describe("0.16.7 sliced re-plan: same plan as the synchronous resolve", function()
  for _, mode in ipairs({ "maxxp", "balanced" }) do
    H.it("bench world, " .. mode .. ": the sliced result is byte-identical and yields many times", function()
      withBenchWorld(mode, function(world, guide)
        ns.Engine.resolve(guide, world, ns.Progress.newEmpty()) -- warm the caches
        local sync = ns.Engine.resolve(guide, world, ns.Progress.newEmpty())
        H.notNil(sync.current, "setup: the bench world has a current step")
        withClock(0.25, function()
          local ok, sliced, run = slicedResolve(guide, world, R.BUDGET_MS)
          H.isTrue(ok, tostring(sliced))
          H.eq(dumpOf(sliced), dumpOf(sync), "sliced and sync results differ")
          H.isTrue(run.yields > 1, "a 3 ms budget on a 0.25 ms clock yields more than once")
          H.eq(run.slices, run.yields + 1)
          -- Negative control: a budget the run never reaches does not yield.
          local ok2, _, whole = slicedResolve(guide, world, 1e12)
          H.isTrue(ok2)
          H.eq(whole.yields, 0)
          H.eq(whole.slices, 1)
        end)
        -- Negative control for the dump: a different plan reads differently.
        local other = ns.Engine.resolve(guide, world, ns.Progress.newEmpty())
        other.current = other.next
        H.neq(dumpOf(other), dumpOf(sync))
      end)
    end)
  end

  H.it("outside a sliced run maybeYield never yields (sync path, tests)", function()
    local co = coroutine.create(function()
      for _ = 1, 100 do
        U.maybeYield(U.YIELD_EVERY)
      end
      return "done"
    end)
    local ok, out = coroutine.resume(co)
    H.isTrue(ok)
    H.eq(out, "done", "no slice installed: the loop ran to the end in one resume")
  end)
end)

H.describe("0.16.7 sliced re-plan: memo only inside the coroutine", function()
  H.it("no memo is visible between slices; one is visible inside", function()
    withBenchWorld("balanced", function(world, guide)
      local inside, between = 0, 0
      local realPlan = ns.Planner.plan
      ns.Planner.plan = function(...)
        if U.memo("probe") ~= nil then
          inside = inside + 1
        end
        return realPlan(...)
      end
      withClock(0.25, function()
        local ok, err = slicedResolve(guide, world, R.BUDGET_MS, function()
          if U.memo("probe") ~= nil then
            between = between + 1
          end
        end)
        ns.Planner.plan = realPlan
        H.isTrue(ok, tostring(err))
      end)
      ns.Planner.plan = realPlan
      H.eq(between, 0, "a memo leaked out between slices")
      H.eq(inside, 1, "negative control: the probe sees the memo inside the run")
      H.isNil(U.memo("probe"), "no memo after the run")
    end)
  end)
end)

H.describe("0.16.7 sliced re-plan: no yield across a C boundary", function()
  for _, mode in ipairs({ "maxxp", "balanced" }) do
    H.it("bench world, " .. mode .. ": never 'attempt to yield across' under Lua 5.1 rules", function()
      withBenchWorld(mode, function(world, guide)
        withLua51Boundaries(function()
          withClock(0.05, function()
            local ok, err, run = slicedResolve(guide, world, 0.1)
            H.isTrue(ok, "sliced resolve failed: " .. tostring(err))
            H.isTrue(run.yields > 50, "a tiny budget yields at many safe points")
          end)
        end)
      end)
    end)
  end

  H.it("negative control: a yield point under a sort comparator or a pcall fails", function()
    withLua51Boundaries(function()
      withClock(1, function()
        local ok, err = R.runToEnd(function()
          table.sort({ 3, 1, 2, 5, 4, 9, 7, 8, 6 }, function(a, b)
            U.maybeYield(U.YIELD_EVERY)
            return a < b
          end)
        end, 0)
        H.isFalse(ok)
        H.isTrue(tostring(err):find("attempt to yield across", 1, true) ~= nil, tostring(err))
        ok, err = R.runToEnd(function()
          pcall(function()
            U.maybeYield(U.YIELD_EVERY)
            error("unreachable", 0)
          end)
          error("pcall swallowed the yield error", 0)
        end, 0)
        H.isFalse(ok)
        H.isTrue(tostring(err):find("swallowed", 1, true) ~= nil, "the yield inside pcall errored: " .. tostring(err))
      end)
    end)
  end)
end)

-- A stand-in App: compute runs `work` safe points (optionally failing at
-- one), apply and resolve only record.
local function withFakeApp(opts, fn)
  local saved = ns.App
  local log = { computes = 0, applies = {}, syncs = {}, memoInside = 0 }
  ns.App = {
    compute = function()
      log.computes = log.computes + 1
      U.beginMemoScope()
      for i = 1, opts.work or 40 do
        if U.memo("fake") then
          log.memoInside = log.memoInside + 1
        end
        U.maybeYield(U.YIELD_EVERY)
        if opts.fail == i then
          error("boom at " .. i, 0)
        end
      end
      U.endMemoScope()
      return { n = log.computes }
    end,
    apply = function(_, reason)
      log.applies[#log.applies + 1] = reason
    end,
    resolve = function(_, reason)
      R.cancel()
      log.syncs[#log.syncs + 1] = reason
    end,
  }
  local ok, err = pcall(fn, log)
  ns.App = saved
  R.cancel()
  if not ok then
    error(err, 0)
  end
end

H.describe("0.16.7 sliced re-plan: the driver", function()
  H.it("one request runs across several ticks and applies once", function()
    withClock(1, function()
      withFakeApp({}, function(log)
        R.request("quest")
        H.isTrue(R.busy())
        local ticks = drain()
        H.isTrue(ticks > 1, "spread over more than one frame")
        H.eq(log.computes, 1)
        H.eq(#log.applies, 1)
        H.eq(log.applies[1], "quest")
        H.isTrue(R.last.slices > 1)
      end)
    end)
  end)

  H.it("requests during a run coalesce into exactly one more run", function()
    withClock(1, function()
      withFakeApp({}, function(log)
        R.request("a")
        R.tick()
        H.isTrue(R.busy(), "setup: still in flight after one slice")
        R.request("b")
        R.request("c")
        H.isTrue(R.queued())
        drain()
        H.eq(log.computes, 2, "one run plus exactly one rerun")
        H.eq(#log.applies, 2)
        H.eq(log.applies[2], "c", "the latest reason wins")
      end)
      -- Negative control: no request mid-run, no rerun.
      withFakeApp({}, function(log)
        R.request("a")
        R.tick()
        drain()
        H.eq(log.computes, 1)
      end)
    end)
  end)

  H.it("a request before the first slice joins that run", function()
    withClock(1, function()
      withFakeApp({}, function(log)
        R.request("a")
        R.request("b")
        drain()
        H.eq(log.computes, 1)
        H.eq(log.applies[1], "b")
      end)
    end)
  end)

  H.it("no memo between ticks; the run's own memo survives its yields", function()
    withClock(1, function()
      withFakeApp({ work = 30 }, function(log)
        R.request("a")
        local leaked = 0
        while R.busy() do
          R.tick()
          if U.memo("fake") ~= nil then
            leaked = leaked + 1
          end
        end
        H.eq(leaked, 0)
        H.eq(log.memoInside, 30, "negative control: inside, the memo is there on every pass")
      end)
    end)
  end)

  H.it("an error mid-run closes the memo, prints, and applies nothing", function()
    withClock(1, function()
      local saved = ns.dprint
      local printed = {}
      ns.dprint = function(msg)
        printed[#printed + 1] = msg
      end
      local ok, err = pcall(function()
        withFakeApp({ fail = 20 }, function(log)
          R.request("a")
          drain()
          H.eq(log.computes, 1)
          H.eq(#log.applies, 0, "a failed run applies nothing")
          H.isNil(U.memo("fake"), "memo closed")
          H.isTrue(tostring(R.lastError):find("boom at 20", 1, true) ~= nil, tostring(R.lastError))
          H.isTrue(#printed == 1 and printed[1]:find("boom at 20", 1, true) ~= nil, "printed via ns.dprint")
        end)
        -- Negative control: the same run without the failure applies.
        withFakeApp({}, function(log)
          R.request("a")
          drain()
          H.eq(#log.applies, 1)
        end)
      end)
      ns.dprint = saved
      if not ok then
        error(err, 0)
      end
    end)
  end)

  H.it("a run over 2 s is cancelled and one synchronous resolve runs", function()
    withClock(1, function(clock)
      withFakeApp({ work = 400 }, function(log)
        R.request("bags")
        R.tick()
        R.tick()
        H.eq(#log.syncs, 0, "negative control: a young run keeps slicing")
        clock.advance(R.MAX_MS + 1)
        R.tick()
        H.eq(#log.syncs, 1)
        H.eq(log.syncs[1], "bags")
        H.isFalse(R.busy())
        H.eq(#log.applies, 0, "the cancelled run never applies")
      end)
    end)
  end)
end)

H.describe("0.16.7 sliced re-plan: App", function()
  local function withApp(fn)
    withBenchWorld("balanced", function(world, guide)
      assert(loadfile(root .. "/TrueLevel.lua"))("TrueLevel", TrueLevel)
      local App = ns.App
      local savedCW, savedApply = App.captureWorld, App.apply
      App.captureWorld = function()
        return world, guide
      end
      ns.Progress.setGuideId(guide.id, true)
      local applies = 0
      App.apply = function(self, reason, plan)
        applies = applies + 1
        return savedApply(self, reason, plan)
      end
      local ok, err = pcall(fn, App, function()
        return applies
      end)
      App.captureWorld, App.apply = savedCW, savedApply
      ns.lastWorld, ns.lastResult = nil, nil
      if not ok then
        error(err, 0)
      end
    end)
  end

  H.it("requestResolve applies the same result App:resolve returns", function()
    withApp(function(App, applies)
      local sync = App:resolve("slash")
      local syncDump = dumpOf(sync)
      ns.lastResult = nil
      withClock(0.25, function()
        App:requestResolve("quest")
        H.isNil(ns.lastResult, "nothing is published before the run finishes")
        H.isTrue(drain() > 1)
      end)
      H.eq(applies(), 2)
      H.eq(dumpOf(ns.lastResult), syncDump)
    end)
  end)

  H.it("accept / turn-in re-plan at once and cancel the run in flight", function()
    withApp(function(App, applies)
      local Events = ns.Events
      local saved = ns.Recorder
      ns.Recorder = nil
      local ok, err = pcall(function()
        withClock(0.25, function()
          ns.lastResult = nil
          App:requestResolve("bags")
          R.tick()
          H.isTrue(R.busy(), "setup: a sliced run is in flight")
          App:requestResolve("bags")
          H.isTrue(R.queued(), "setup: a rerun is queued")
          Events.handlers.QUEST_TURNED_IN(1)
          H.notNil(ns.lastResult, "the fresh result is there with no frame advanced")
          H.isFalse(R.busy(), "the run in flight is cancelled")
          H.isFalse(R.queued(), "and so is the queued rerun")
          H.eq(drain(), 0)
          H.eq(applies(), 1, "nothing re-applied an older result")
        end)
        -- Negative control: routed through requestResolve, the result
        -- stays stale until frames run.
        withClock(0.25, function()
          ns.lastResult = nil
          App:requestResolve("turnin")
          H.isNil(ns.lastResult, "requestResolve leaves ns.lastResult stale")
        end)
      end)
      ns.Recorder = saved
      if not ok then
        error(err, 0)
      end
    end)
  end)

  H.it("a synchronous App:resolve cancels the run in flight", function()
    withApp(function(App, applies)
      withClock(0.25, function()
        App:requestResolve("quest")
        R.tick()
        H.isTrue(R.busy(), "setup: in flight")
        App:requestResolve("bags")
        H.isTrue(R.queued(), "setup: a rerun is queued")
        local r = App:resolve("skip")
        H.notNil(r and r.current, "the sync call still returns its result")
        H.isFalse(R.busy(), "the run is dropped")
        H.isFalse(R.queued(), "and so is the queued rerun")
        H.isNil(U.memo("evidence"), "its memo is closed")
        H.eq(drain(), 0)
        H.eq(applies(), 1, "only the synchronous resolve applied")
      end)
      -- Negative control: without the sync call the run applies.
      withClock(0.25, function()
        App:requestResolve("quest")
        R.tick()
        drain()
        H.eq(applies(), 2)
      end)
    end)
  end)
end)
