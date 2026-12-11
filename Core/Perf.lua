--[[
  /tl perf (0.16.3): time ONE resolve in game and say where the time goes.

  The offline benchmark leaves client APIs such as C_Map unset, so it cannot
  see what they cost. This runs one App:resolve("perf") with timers around:
    - every function field of ns.Compat,
    - the public function fields of the planner and UI modules (MODULES),
    - every client API those functions read from the global environment
      (C_* namespace functions, Capitalized globals such as UnitLevel or
      CreateVector2D, and issecretvalue).

  How it wraps, and why this way:
    - Module functions: the field in OUR table is swapped for a timing
      wrapper and swapped back afterwards.
    - Client APIs: Blizzard tables and globals are never written (writing
      even the same value back would taint them for secure code). Instead
      each wrapped addon function temporarily gets a proxy environment
      (setfenv) that hands out timing wrappers when the function reads
      C_Map, UnitLevel and so on; the original environment is put back.
    - Functions that are also reachable from _G, a C_ namespace or the Lua
      libraries are never given a proxy environment: they are not ours.
    - Restore runs whether the resolve errors or not (pcall).
    - A closure created inside a wrapped function during the run keeps the
      proxy environment. The run owns an active flag; once it ends, the
      proxy environment hands out the real global values (the real C_
      tables and functions, no wrappers, no namespace proxies) and every
      wrapper is a plain pass-through, so the closure behaves exactly as
      before.
    - Restore undoes every field swap and every environment individually
      (pcall each), carries on past a failure, and counts the failures. A
      function whose setfenv fails is simply left alone.
  Times are inclusive (a function's time includes what it calls), from
  debugprofilestop. A recursive function counts its nested calls again.
]]

local ns = TrueLevel
local Perf = {}
ns.Perf = Perf

-- Tables under ns whose function fields are timed. kind "compat" and
-- "module" pick the report list; "phase" feeds the header line only.
Perf.MODULES = {
  { name = "Compat", kind = "compat" },
  { name = "Engine", kind = "module" },
  { name = "Planner", kind = "module" },
  { name = "Areas", kind = "module" },
  { name = "QuestDB", kind = "module" },
  { name = "Travel", kind = "module" },
  { name = "Display", kind = "module" },
  { name = "Targeting", kind = "module" },
  { name = "Party", kind = "module" },
  { name = "UI", kind = "module" },
  -- The rest of App:resolve, so "rest" can be broken down.
  { name = "Snapshot", kind = "module" },
  { name = "Arrow", kind = "module" },
  { name = "MapOverlay", kind = "module" },
  { name = "HearthButton", kind = "module" },
  { name = "TargetButton", kind = "module" },
}

-- Lowercase client globals worth timing (Capitalized ones are timed by rule).
Perf.LOWER_API = { issecretvalue = true }

-- Never wrapped: the clock itself.
Perf.SKIP_API = { debugprofilestop = true }

-- Lua and WoW library tables whose functions are not ours.
local LIBRARIES = { "math", "string", "table", "bit", "coroutine", "os" }

-- 0.16.6: run.timeOnly (light mode) is a set of names; an entry outside
-- it is counted but never timed, so its wrapper costs almost nothing.
local function newEntry(run, kind, name)
  local e = run.entries[name]
  if not e then
    local timed = true
    if run.timeOnly then
      timed = run.timeOnly[name] == true
    end
    e = { kind = kind, name = name, calls = 0, ms = 0, timed = timed }
    run.entries[name] = e
  end
  return e
end

local function finish(run, entry, t0, ...)
  entry.ms = entry.ms + (run.clock() - t0)
  return ...
end

-- A timing wrapper. After the run ends it is a plain pass-through, so a
-- wrapper that was stored somewhere during the resolve stays harmless.
local function wrap(run, entry, fn)
  return function(...)
    if not run.active then
      return fn(...)
    end
    entry.calls = entry.calls + 1
    run.calls = run.calls + 1
    if not entry.timed then
      return fn(...)
    end
    run.timedCalls = (run.timedCalls or 0) + 1
    local t0 = run.clock()
    return finish(run, entry, t0, fn(...))
  end
end

local function isApiName(k)
  if type(k) ~= "string" or Perf.SKIP_API[k] then
    return false
  end
  return k:match("^%u") ~= nil or Perf.LOWER_API[k] == true
end

-- Read-only view of one C_ namespace: function reads get a timing wrapper.
-- Writes go straight through, exactly as the addon would have written.
local function namespaceProxy(run, nsName, real)
  local cache = {}
  return setmetatable({}, {
    __index = function(_, k)
      local v = real[k]
      if not run.active or type(v) ~= "function" then
        return v
      end
      local hit = cache[k]
      if not hit or hit.real ~= v then
        hit = { real = v, view = wrap(run, newEntry(run, "api", nsName .. "." .. tostring(k)), v) }
        cache[k] = hit
      end
      return hit.view
    end,
    __newindex = function(_, k, v)
      real[k] = v
    end,
  })
end

-- The environment a wrapped addon function sees during the run.
local function proxyEnv(run, realEnv)
  local cache = {}
  return setmetatable({}, {
    __index = function(_, k)
      local v = realEnv[k]
      if not run.active or not isApiName(k) and not (type(k) == "string" and k:match("^C_")) then
        return v
      end
      local hit = cache[k]
      if hit and hit.real == v then
        return hit.view
      end
      local view = v
      if type(v) == "table" and k:match("^C_") then
        view = namespaceProxy(run, k, v)
      elseif type(v) == "function" and isApiName(k) then
        view = wrap(run, newEntry(run, "api", k), v)
      end
      cache[k] = { real = v, view = view }
      return view
    end,
    __newindex = function(_, k, v)
      realEnv[k] = v
    end,
  })
end

-- Functions that belong to the client or Lua, not to TrueLevel.
function Perf.foreignFunctions(env)
  local out = {}
  for _, v in pairs(env) do
    if type(v) == "function" then
      out[v] = true
    end
  end
  for k, t in pairs(env) do
    if type(k) == "string" and k:match("^C_") and type(t) == "table" then
      for _, v in pairs(t) do
        if type(v) == "function" then
          out[v] = true
        end
      end
    end
  end
  for i = 1, #LIBRARIES do
    local t = env[LIBRARIES[i]]
    if type(t) == "table" then
      for _, v in pairs(t) do
        if type(v) == "function" then
          out[v] = true
        end
      end
    end
  end
  return out
end

function Perf.newRun(clock)
  return {
    clock = clock or ns.Compat.profileClock(),
    entries = {},
    swaps = {},
    envs = {},
    calls = 0,
    active = false,
  }
end

local function swapField(run, tbl, key, entry)
  local fn = tbl[key]
  tbl[key] = wrap(run, entry, fn)
  run.swaps[#run.swaps + 1] = { tbl = tbl, key = key, fn = fn }
end

-- A function whose setfenv fails is skipped and not recorded.
local function proxyEnvFor(run, fn, realEnv, env, foreign)
  if run.envs[fn] or foreign[fn] or getfenv(fn) ~= realEnv then
    return
  end
  if pcall(setfenv, fn, env) then
    run.envs[fn] = realEnv
  end
end

-- Swap every target field and environment. Each swap is recorded right
-- after it succeeded, so Perf.restore undoes exactly what got done even if
-- this stops half way.
function Perf.install(run)
  local realEnv = getfenv(1)
  local canEnv = type(setfenv) == "function" and type(getfenv) == "function"
  local foreign = canEnv and Perf.foreignFunctions(realEnv) or {}
  local env = canEnv and proxyEnv(run, realEnv) or nil
  for i = 1, #Perf.MODULES do
    local m = Perf.MODULES[i]
    local tbl = ns[m.name]
    if type(tbl) == "table" then
      local keys = {}
      for k, v in pairs(tbl) do
        if type(k) == "string" and type(v) == "function" then
          keys[#keys + 1] = k
        end
      end
      table.sort(keys)
      for j = 1, #keys do
        local fn = tbl[keys[j]]
        if canEnv then
          proxyEnvFor(run, fn, realEnv, env, foreign)
        end
        swapField(run, tbl, keys[j], newEntry(run, m.kind, m.name .. "." .. keys[j]))
      end
    end
  end
  if ns.App and type(ns.App.capture) == "function" then
    swapField(run, ns.App, "capture", newEntry(run, "phase", "App.capture"))
  end
  run.active = true
end

-- Put every field and environment back, newest first. Each undo step runs
-- under pcall and the loop goes on past a failure. Returns the number of
-- steps that failed.
function Perf.restore(run)
  run.active = false
  local failures = 0
  for i = #run.swaps, 1, -1 do
    local s = run.swaps[i]
    if not pcall(function()
      s.tbl[s.key] = s.fn
    end) then
      failures = failures + 1
    end
  end
  run.swaps = {}
  for fn, realEnv in pairs(run.envs) do
    if not pcall(setfenv, fn, realEnv) then
      failures = failures + 1
    end
  end
  run.envs = {}
  return failures
end

-- Cost of one timed wrapped call: N calls of an empty function through a
-- real wrapper, minus N plain calls. 0.16.6: measured at the start of every
-- run (it used to run after the run, and the saved log rounded it to 0.0).
Perf.PROBE_CALLS = 5000

local function wrapperCostMs(clock)
  local probe = { active = true, clock = clock, calls = 0, entries = {} }
  local empty = function() end
  local w = wrap(probe, newEntry(probe, "probe", "probe"), empty)
  local n = Perf.PROBE_CALLS
  local t0 = clock()
  for _ = 1, n do
    w()
  end
  local t1 = clock()
  for _ = 1, n do
    empty()
  end
  local t2 = clock()
  local per = ((t1 - t0) - (t2 - t1)) / n
  return per > 0 and per or 0
end
Perf.wrapperCostMs = wrapperCostMs

-- One instrumented resolve. resolve defaults to App:resolve("perf"); tests
-- pass their own. opts.timeOnly (light mode) limits timing to those names.
-- Returns the run (with total and ok / err) or nil, reason.
function Perf.run(resolve, clock, opts)
  if ns.Compat.inCombatLockdown() or ns.Compat.inCombat() then
    return nil, "out of combat only"
  end
  resolve = resolve or function()
    return ns.App:resolve("perf")
  end
  local run = Perf.newRun(clock)
  run.timeOnly = opts and opts.timeOnly or nil
  run.wrapperMs = wrapperCostMs(run.clock)
  local ok, err = pcall(Perf.install, run)
  if ok then
    local t0 = run.clock()
    ok, err = pcall(resolve)
    run.total = run.clock() - t0
  end
  local restored, failures = pcall(Perf.restore, run)
  if not restored then
    failures = 1
  end
  if failures and failures > 0 and ns.print then
    ns.print(string.format("perf: %d wrapped function(s) could not be restored, please /reload", failures))
  end
  run.restoreFailures = failures or 0
  run.ok, run.err = ok, err
  return run
end

-- 0.16.6 /tl perf light: a first resolve only counts calls; the second
-- times just the functions called at most LIGHT_MAX_CALLS times and counts
-- the rest, so the timed numbers carry little wrapper overhead.
Perf.LIGHT_MAX_CALLS = 100

function Perf.runLight(resolve, clock)
  local countRun, why = Perf.run(resolve, clock, { timeOnly = {} })
  if not countRun then
    return nil, why
  end
  if not countRun.ok then
    return countRun
  end
  local timeOnly = {}
  for name, e in pairs(countRun.entries) do
    if e.calls <= Perf.LIGHT_MAX_CALLS then
      timeOnly[name] = true
    end
  end
  -- Never time a name the count pass did not see (it may run hot now).
  local run, why2 = Perf.run(resolve, clock, { timeOnly = timeOnly })
  if run then
    run.light = true
  end
  return run, why2
end

-- Estimated wrapper overhead inside the totals, in ms.
local function overheadMs(run)
  return (run.timedCalls or 0) * (run.wrapperMs or 0)
end

local function msOf(run, name)
  local e = run.entries[name]
  return e and e.ms or 0
end

local function topEntries(run, kind, n)
  local list = {}
  for _, e in pairs(run.entries) do
    if e.kind == kind and e.calls > 0 then
      list[#list + 1] = e
    end
  end
  table.sort(list, function(a, b)
    if a.ms ~= b.ms then
      return a.ms > b.ms
    end
    return a.name < b.name
  end)
  local out = {}
  for i = 1, math.min(n, #list) do
    out[i] = list[i]
  end
  return out
end

local function top(run, kind, n)
  local list = topEntries(run, kind, n)
  local out = {}
  for i = 1, #list do
    out[i] = string.format("%s %.1f/%d", list[i].name, list[i].ms, list[i].calls)
  end
  return out
end

-- Five entries per chat line, the label on the first.
local function listLines(lines, label, items)
  if #items == 0 then
    lines[#lines + 1] = label .. " none"
    return
  end
  for i = 1, #items, 5 do
    local chunk = {}
    for j = i, math.min(i + 4, #items) do
      chunk[#chunk + 1] = items[j]
    end
    lines[#lines + 1] = (i == 1 and label .. " " or "  ") .. table.concat(chunk, ", ")
  end
end

-- Chat lines for one run (at most about 12).
function Perf.report(run)
  local lines = {}
  if not run.ok then
    lines[1] = "perf: resolve failed, everything restored: " .. tostring(run.err)
    return lines
  end
  local total = run.total or 0
  local capture = msOf(run, "App.capture")
  local engine = msOf(run, "Engine.resolve")
  lines[#lines + 1] = string.format("perf: total %.1f ms = capture %.1f + Engine.resolve %.1f + rest %.1f",
    total, capture, engine, total - capture - engine)
  lines[#lines + 1] = string.format("rest: render %.1f, arrow %.1f, overlay %.1f, targeting %.1f, party %.1f",
    msOf(run, "UI.render"),
    msOf(run, "Arrow.update") + msOf(run, "Travel.arrowStep"),
    msOf(run, "MapOverlay.show"),
    msOf(run, "Targeting.list") + msOf(run, "TargetButton.update"),
    msOf(run, "Party.windowLines"))
  lines[#lines + 1] = string.format("%d wrapped calls, %d timed at about %.5f ms each (about %.1f ms inside the numbers)%s; ms/calls, inclusive:",
    run.calls, run.timedCalls or 0, run.wrapperMs or 0, overheadMs(run), run.light and ", light" or "")
  listLines(lines, "Compat:", top(run, "compat", 10))
  listLines(lines, "client API:", top(run, "api", 10))
  listLines(lines, "modules:", top(run, "module", 10))
  return lines
end

-- 0.16.5: the saved log.
Perf.MAX_REPORTS = 20
Perf.DEFAULT_RUNS = 3
Perf.MAX_RUNS = 10
Perf.TOP_SAVED = 25

local function plainTop(run, kind)
  local list = topEntries(run, kind, Perf.TOP_SAVED)
  local out = {}
  for i = 1, #list do
    out[i] = { name = list[i].name, ms = list[i].ms, calls = list[i].calls }
  end
  return out
end

-- One run as plain numbers and strings (SavedVariables-safe).
function Perf.summarize(run)
  local total = run.total or 0
  local capture = msOf(run, "App.capture")
  local engine = msOf(run, "Engine.resolve")
  return {
    ok = run.ok and true or false,
    err = (not run.ok) and tostring(run.err) or nil,
    total = total,
    capture = capture,
    engine = engine,
    rest = total - capture - engine,
    render = msOf(run, "UI.render"),
    arrow = msOf(run, "Arrow.update") + msOf(run, "Travel.arrowStep"),
    overlay = msOf(run, "MapOverlay.show"),
    targeting = msOf(run, "Targeting.list") + msOf(run, "TargetButton.update"),
    party = msOf(run, "Party.windowLines"),
    calls = run.calls,
    timedCalls = run.timedCalls or 0,
    wrapperMs = run.wrapperMs or 0,
    overheadMs = overheadMs(run),
    light = run.light and true or nil,
    compat = plainTop(run, "compat"),
    api = plainTop(run, "api"),
    modules = plainTop(run, "module"),
  }
end

local function stamp()
  if type(date) == "function" then
    return date("%Y-%m-%d %H:%M:%S")
  end
  return type(time) == "function" and time() or 0
end

local function newReport(runs)
  local world = ns.lastWorld or {}
  local db = ns.accountDB or TrueLevelAccountDB
  local st = db and db.settings or {}
  return {
    when = stamp(),
    version = ns.version,
    level = world.level,
    zone = world.zone or world.mapID,
    efficiencyMode = st.efficiencyMode,
    overLevel = st.overLevel,
    underLevel = st.underLevel,
    overMobLevel = st.overMobLevel,
    runs = runs,
  }
end

-- Append a report, newest last, dropping the oldest beyond MAX_REPORTS.
function Perf.save(report)
  local db = ns.accountDB or TrueLevelAccountDB
  if type(db) ~= "table" then
    return false
  end
  if type(db.perfLog) ~= "table" then
    db.perfLog = {}
  end
  local log = db.perfLog
  log[#log + 1] = report
  while #log > Perf.MAX_REPORTS do
    table.remove(log, 1)
  end
  return true
end

-- The old chat report for the last run (one run is made if there is none).
function Perf.chat()
  if not Perf.lastRun then
    local run, why = Perf.run()
    if not run then
      return { why }
    end
    Perf.lastRun = run
  end
  return Perf.report(Perf.lastRun)
end

-- The slash command: chat lines to print. arg is nil or "" (3 runs), a run
-- count (1 to 10), "light" (3 light runs), "chat" or "clear".
function Perf.command(arg)
  arg = arg and tostring(arg):lower() or nil
  local light = false
  if arg == "chat" then
    return Perf.chat()
  elseif arg == "light" then
    light = true
    arg = nil
  elseif arg == "clear" then
    local db = ns.accountDB or TrueLevelAccountDB
    if type(db) == "table" then
      db.perfLog = {}
    end
    return { "perf: log cleared, /reload to write it" }
  end
  local n = math.floor(tonumber(arg) or Perf.DEFAULT_RUNS)
  n = math.max(1, math.min(Perf.MAX_RUNS, n))
  local runs, totals = {}, {}
  for i = 1, n do
    local run, why
    if light then
      run, why = Perf.runLight()
    else
      run, why = Perf.run()
    end
    if not run then
      return { why }
    end
    Perf.lastRun = run
    local sum = Perf.summarize(run)
    runs[i] = sum
    totals[i] = string.format("%.1f", sum.total)
  end
  if not Perf.save(newReport(runs)) then
    return { "perf: no account log available, use /tl perf chat" }
  end
  return { string.format("perf: %d%s runs, total ms %s saved, /reload to write the log", n, light and " light" or "",
    table.concat(totals, " / ")) }
end
