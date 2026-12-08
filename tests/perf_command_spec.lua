-- 0.16.3 /tl perf guards: one instrumented resolve puts every wrapped
-- function and every swapped environment back (also when the resolve
-- errors), times client APIs without writing to the client's tables, and
-- refuses to run in combat. Each guard has a negative control.
local H = arg.harness
local ns = TrueLevel

-- A clock that ticks 1 ms per read, so timings are deterministic.
local function tickClock()
  local t = 0
  return function()
    t = t + 1
    return t
  end
end

-- Every function field of every Perf target table, with its environment.
local function snapshot()
  local out = {}
  for i = 1, #ns.Perf.MODULES do
    local name = ns.Perf.MODULES[i].name
    local tbl = ns[name]
    if type(tbl) == "table" then
      for k, v in pairs(tbl) do
        if type(v) == "function" then
          out[name .. "." .. tostring(k)] = { fn = v, env = getfenv(v) }
        end
      end
    end
  end
  return out
end

-- How many entries differ between two snapshots (identity or environment).
local function changed(a, b)
  local n = 0
  for key, was in pairs(a) do
    local now = b[key]
    if not now or now.fn ~= was.fn or now.env ~= was.env then
      n = n + 1
    end
  end
  for key in pairs(b) do
    if not a[key] then
      n = n + 1
    end
  end
  return n
end

-- A client-shaped C_ namespace that records every write made to it.
local function recordingNamespace(fns)
  local writes = {}
  local store = {}
  for k, v in pairs(fns) do
    store[k] = v
  end
  local t = setmetatable({}, {
    __index = store,
    __newindex = function(_, k, v)
      writes[#writes + 1] = k
      store[k] = v
    end,
  })
  return t, writes
end

-- Runs fn with a probe module in Perf.MODULES and stub client globals.
local function withProbe(fn)
  local savedLockdown, savedCombat = _G.InCombatLockdown, _G.UnitAffectingCombat
  local savedModules = ns.Perf.MODULES
  local ns_, writes = recordingNamespace({
    Triple = function()
      return 1, nil, 3
    end,
  })
  _G.C_PerfProbe = ns_
  _G.InCombatLockdown = function()
    return false
  end
  _G.UnitAffectingCombat = function()
    return false
  end
  ns.PerfProbe = {
    triple = function()
      return C_PerfProbe.Triple()
    end,
  }
  local modules = {}
  for i = 1, #savedModules do
    modules[i] = savedModules[i]
  end
  modules[#modules + 1] = { name = "PerfProbe", kind = "module" }
  ns.Perf.MODULES = modules
  local ok, err = pcall(fn, writes)
  ns.Perf.MODULES = savedModules
  ns.PerfProbe = nil
  _G.C_PerfProbe = nil
  _G.InCombatLockdown, _G.UnitAffectingCombat = savedLockdown, savedCombat
  if not ok then
    error(err, 0)
  end
end

H.describe("0.16.3 /tl perf restores what it wraps", function()
  H.it("every wrapped function and environment is back after a normal resolve", function()
    withProbe(function()
      local before = snapshot()
      local original = ns.Compat.inCombatLockdown
      local sawWrapper, sawEnv
      local run = ns.Perf.run(function()
        sawWrapper = ns.Compat.inCombatLockdown ~= original
        sawEnv = getfenv(original) ~= _G
        ns.Compat.inCombatLockdown()
        ns.PerfProbe.triple()
      end, tickClock())
      H.isTrue(run.ok, "resolve should succeed: " .. tostring(run.err))
      -- Not vacuous: during the run the field and the environment were swapped.
      H.isTrue(sawWrapper, "Compat field was not wrapped during the run")
      H.isTrue(sawEnv, "Compat environment was not swapped during the run")
      H.eq(changed(before, snapshot()), 0, "functions or environments left changed")
      H.eq(ns.Compat.inCombatLockdown, original)
    end)
  end)

  H.it("everything is back after a forced error in the resolve", function()
    withProbe(function()
      local before = snapshot()
      local reached = false
      local run = ns.Perf.run(function()
        reached = true
        ns.PerfProbe.triple()
        error("forced perf failure")
      end, tickClock())
      H.isTrue(reached)
      H.isFalse(run.ok, "the forced error should surface")
      H.isTrue(tostring(run.err):find("forced perf failure", 1, true) ~= nil)
      H.eq(changed(before, snapshot()), 0, "functions or environments left changed after an error")
      local lines = ns.Perf.report(run)
      H.isTrue(lines[1]:find("resolve failed", 1, true) ~= nil, lines[1])
    end)
  end)

  H.it("negative control: install without restore is caught by the same check", function()
    withProbe(function()
      local before = snapshot()
      local run = ns.Perf.newRun(tickClock())
      ns.Perf.install(run)
      local n = changed(before, snapshot())
      ns.Perf.restore(run)
      H.isTrue(n > 0, "the identity check must see installed wrappers")
      H.eq(changed(before, snapshot()), 0)
    end)
  end)
end)

H.describe("0.16.3 /tl perf survives a failing setfenv and leaves closures untouched", function()
  H.it("a setfenv failure on one function skips it, restores the rest, and does not raise", function()
    withProbe(function()
      local before = snapshot()
      local target = ns.Compat.inCombatLockdown
      local other = ns.Compat.inCombat
      local realSetfenv = _G.setfenv
      local function run1(failOn)
        _G.setfenv = function(fn, env)
          if fn == failOn then
            error("stubbed setfenv failure")
          end
          return realSetfenv(fn, env)
        end
        local targetEnv, otherEnv
        local ok, run = pcall(ns.Perf.run, function()
          targetEnv, otherEnv = getfenv(target), getfenv(other)
        end, tickClock())
        _G.setfenv = realSetfenv
        return ok, run, targetEnv, otherEnv
      end
      local ok, run, targetEnv, otherEnv = run1(target)
      H.isTrue(ok, "the run must not raise: " .. tostring(run))
      H.isTrue(run.ok, tostring(run.err))
      H.isTrue(targetEnv == _G, "the failing function should keep its environment")
      H.isTrue(otherEnv ~= _G, "the other function should still get the proxy environment")
      H.eq(changed(before, snapshot()), 0, "functions or environments left changed")
      -- Negative control: without the failure the same function does get swapped.
      ok, run, targetEnv = run1(nil)
      H.isTrue(ok and run.ok)
      H.isTrue(targetEnv ~= _G, "control: the target should be swapped when setfenv works")
      H.eq(changed(before, snapshot()), 0)
    end)
  end)

  H.it("a closure created during the run sees the real globals after the run ends", function()
    withProbe(function()
      local real = { Triple = function() return 1 end, Other = function() return 2 end }
      _G.C_PerfProbe = real
      ns.PerfProbe.make = function()
        return function()
          return C_PerfProbe
        end
      end
      local closure, during
      local run = ns.Perf.run(function()
        closure = ns.PerfProbe.make()
        during = closure()
      end, tickClock())
      H.isTrue(run.ok, tostring(run.err))
      -- Negative control: during the run the closure sees a proxy, not the real table.
      H.isFalse(rawequal(during, real), "control: the closure should see a proxy during the run")
      local after = closure()
      H.isTrue(rawequal(after, real), "after the run the closure must see the real table")
      local n = 0
      for _ in pairs(after) do
        n = n + 1
      end
      H.eq(n, 2, "pairs over the real namespace must work")
      H.isTrue(rawequal(after.Triple, real.Triple), "functions must be the real ones, not wrappers")
    end)
  end)
end)

H.describe("0.16.3 /tl perf times client APIs without writing to them", function()
  H.it("counts C_ and global calls, keeps every return value, never writes the namespace", function()
    withProbe(function(writes)
      local savedNs, savedLockdown = C_PerfProbe, InCombatLockdown
      local got
      local run = ns.Perf.run(function()
        got = { ns.PerfProbe.triple() }
        got.n = select("#", ns.PerfProbe.triple())
        ns.Compat.inCombatLockdown()
      end, tickClock())
      H.isTrue(run.ok, tostring(run.err))
      H.eq(got[1], 1)
      H.isNil(got[2])
      H.eq(got[3], 3)
      H.eq(got.n, 3, "return count must survive the wrapper")
      H.eq(run.entries["C_PerfProbe.Triple"].calls, 2)
      H.eq(run.entries["PerfProbe.triple"].calls, 2)
      H.eq(run.entries["InCombatLockdown"].calls, 1)
      H.eq(run.entries["Compat.inCombatLockdown"].calls, 1)
      H.eq(#writes, 0, "the C_ namespace must never be written")
      H.isTrue(rawequal(C_PerfProbe, savedNs) and rawequal(InCombatLockdown, savedLockdown),
        "client globals must keep their identity")
      local lines = ns.Perf.report(run)
      H.isTrue(#lines <= 15, "report is " .. #lines .. " lines")
      local text = table.concat(lines, "\n")
      H.isTrue(text:find("client API: C_PerfProbe.Triple", 1, true) ~= nil, text)
      H.isTrue(lines[1]:find("^perf: total") ~= nil, lines[1])
    end)
  end)

  H.it("never swaps the environment of a function the client also holds", function()
    withProbe(function()
      local shared = function()
        return 1
      end
      local own = function()
        return 2
      end
      _G.PerfProbeShared = shared
      ns.PerfProbe.shared = shared
      ns.PerfProbe.own = own
      local sharedEnv, ownEnv
      local run = ns.Perf.run(function()
        sharedEnv, ownEnv = getfenv(shared), getfenv(own)
      end, tickClock())
      _G.PerfProbeShared = nil
      H.isTrue(run.ok, tostring(run.err))
      H.isTrue(sharedEnv == _G, "a function reachable from _G got a proxy environment")
      -- Negative control: the same kind of function that only the addon holds does get one.
      H.isTrue(ownEnv ~= _G, "the addon-only function should get the proxy environment")
      H.isTrue(getfenv(own) == _G)
    end)
  end)
end)

H.describe("0.16.3 /tl perf is out of combat only", function()
  H.it("refuses in combat and does not resolve", function()
    withProbe(function()
      _G.UnitAffectingCombat = function()
        return true
      end
      local called = false
      local run, why = ns.Perf.run(function()
        called = true
      end, tickClock())
      H.isNil(run)
      H.eq(why, "out of combat only")
      H.isFalse(called)
      local lines = ns.Perf.command()
      H.eq(#lines, 1)
      H.eq(lines[1], "out of combat only")
      -- Negative control: out of combat the same call runs the resolve.
      _G.UnitAffectingCombat = function()
        return false
      end
      run = ns.Perf.run(function()
        called = true
      end, tickClock())
      H.isTrue(called and run and run.ok)
    end)
  end)
end)

H.describe("0.16.5 /tl perf saves to the account log", function()
  local function withDb(fn)
    local savedDb, savedAcc, savedPrint = TrueLevelAccountDB, ns.accountDB, ns.print
    TrueLevelAccountDB = { settings = { efficiencyMode = "balanced", overLevel = 2, overMobLevel = 2 } }
    ns.accountDB = TrueLevelAccountDB
    local ok, err = pcall(fn)
    TrueLevelAccountDB, ns.accountDB, ns.print = savedDb, savedAcc, savedPrint
    if not ok then
      error(err, 0)
    end
  end

  H.it("records n runs in one report and answers with one chat line", function()
    withProbe(function()
      withDb(function()
        local before = snapshot()
        local lines = ns.Perf.command("4")
        H.eq(#lines, 1)
        H.isTrue(lines[1]:find("^perf: 4 runs, total ms .* saved, /reload to write the log$") ~= nil, lines[1])
        local log = TrueLevelAccountDB.perfLog
        H.eq(#log, 1)
        H.eq(#log[1].runs, 4)
        H.eq(log[1].version, ns.version)
        H.eq(log[1].efficiencyMode, "balanced")
        H.eq(type(log[1].runs[1].total), "number")
        H.isTrue(#log[1].runs[1].compat <= 25)
        H.eq(changed(before, snapshot()), 0, "functions or environments left changed after several runs")
        -- Clamp: 0 gives 1 run, 99 gives 10, nothing gives 3.
        ns.Perf.command("0")
        ns.Perf.command("99")
        H.eq(#ns.Perf.command(nil), 1)
        H.eq(#log[2].runs, 1)
        H.eq(#log[3].runs, 10)
        H.eq(#log[4].runs, 3)
        H.eq(changed(before, snapshot()), 0)
      end)
    end)
  end)

  H.it("keeps at most 20 reports, dropping the oldest, and clear empties the log", function()
    withProbe(function()
      withDb(function()
        for i = 1, 22 do
          ns.Perf.save({ marker = i })
        end
        local log = TrueLevelAccountDB.perfLog
        H.eq(#log, 20)
        H.eq(log[1].marker, 3)
        H.eq(log[20].marker, 22)
        local lines = ns.Perf.command("clear")
        H.eq(#lines, 1)
        H.eq(#TrueLevelAccountDB.perfLog, 0)
      end)
    end)
  end)

  H.it("chat prints the old report for the last run", function()
    withProbe(function()
      withDb(function()
        ns.Perf.command("1")
        local lines = ns.Perf.command("chat")
        H.isTrue(#lines > 1 and lines[1]:find("^perf: total") ~= nil, tostring(lines[1]))
      end)
    end)
  end)
end)
