#!/usr/bin/env luajit
-- Re-plan benchmark (not shipped: tools/ is excluded from the install).
--
-- Rebuilds the world measured live on 2026-12-07 (Alliance level 35 rogue
-- at Kurzen's Compound, Stranglethorn Vale, quest log 39 of 40) from the real
-- DB and times ns.Engine.resolve on it. Run from the addon root with the JIT
-- off, which is the closest match to the WoW client's interpreter:
--
--   luajit -joff tools/bench_resolve.lua [runs] [dense|sparse] [map|nomap] [maxxp|balanced|complete]
--
-- Prints ms per resolve and the chosen step, so a speed change that also
-- changed the pick is visible at once. 0.16.6: it also prints the call
-- counts of ONE resolve, counted the way /tl perf counts them in game
-- (Perf.run wraps every module function), so the bench and a live
-- /tl perf log can be compared number for number.

local root = arg and arg[0] and arg[0]:match("(.+)[/\\]tools[/\\]") or "."
_G.TrueLevelRoot = root
dofile(root .. "/tests/loader.lua")
dofile(root .. "/tests/wow_api.lua")
local ns = TrueLevel

local runs = tonumber(arg and arg[1]) or 20

-- The world itself lives in tools/bench_world.lua (shared with the tests).
local buildWorld = dofile(root .. "/tools/bench_world.lua")

-- Client-shaped C_Map. The test harness leaves C_Map nil, so every
-- Compat map call short-circuits; the live client instead builds Vector2D
-- objects (CreateFromMixins copies every mixin method into a new table) and
-- crosses into C for each one. This stub does the same work from
-- DB/MapBounds.lua and counts the calls. Pass "nomap" as the third
-- argument to time the pure planner without it.
local apiCalls = {}
local function count(name)
  apiCalls[name] = (apiCalls[name] or 0) + 1
end
local function installClientMap()
  local B = ns._QD.B
  local Vector2DMixin = {}
  for _, m in ipairs({ "GetXY", "SetXY", "ScaleBy", "DivideBy", "Add", "Subtract", "Cross", "Dot",
    "IsZero", "GetLengthSquared", "GetLength", "Normalize", "RotateDirection", "Clone", "IsEqualTo",
    "OnLoad", "Init" }) do
    Vector2DMixin[m] = function(self)
      return self.x, self.y
    end
  end
  local function newVec(x, y)
    count("CreateVector2D")
    local v = {}
    for k, f in pairs(Vector2DMixin) do
      v[k] = f
    end
    v.x, v.y = x, y
    return v
  end
  _G.CreateVector2D = newVec
  _G.C_Map = {
    GetBestMapForUnit = function()
      count("GetBestMapForUnit")
      return 1434
    end,
    GetPlayerMapPosition = function(mapID)
      count("GetPlayerMapPosition")
      if mapID == 1434 then
        return newVec(0.475, 0.09)
      end
      return nil
    end,
    GetWorldPosFromMapPos = function(mapID, pos)
      count("GetWorldPosFromMapPos")
      local b = B[mapID]
      if not b then
        return nil, nil
      end
      local wx = b[4] + (b[5] - b[4]) * pos.y
      local wy = b[2] + (b[3] - b[2]) * pos.x
      return b[1], newVec(wx, wy)
    end,
    GetMapWorldSize = function(mapID)
      count("GetMapWorldSize")
      local b = B[mapID]
      if not b then
        return 0, 0
      end
      return math.abs(b[2] - b[3]), math.abs(b[4] - b[5])
    end,
    GetMapInfo = function(mapID)
      count("GetMapInfo")
      return { mapID = mapID, name = "Map" .. tostring(mapID), parentMapID = B[mapID] and (B[mapID][1] == 0 and 1415 or 1414) or nil }
    end,
    -- 0.17.48 zone of a point (Compat.zoneAtMapPos). The continent "map
    -- position" carries the world yards through, and the zone named is the
    -- smallest rectangle holding them, so the pick matches the fallback.
    GetMapPosFromWorldPos = function(cont, world, contMap)
      count("GetMapPosFromWorldPos")
      return contMap, newVec(world.x, world.y)
    end,
    GetMapInfoAtPosition = function(contMap, wx, wy)
      count("GetMapInfoAtPosition")
      local cont = contMap == 1415 and 0 or 1
      local best, bestArea
      for id, b in pairs(B) do
        if b[1] == cont and (wy - b[2]) * (wy - b[3]) <= 0 and (wx - b[4]) * (wx - b[5]) <= 0 then
          local area = math.abs((b[2] - b[3]) * (b[4] - b[5]))
          if not bestArea or area < bestArea then
            best, bestArea = id, area
          end
        end
      end
      return best and { mapID = best, name = "Map" .. best, parentMapID = contMap } or nil
    end,
  }
end
if not (arg and arg[3] == "nomap") then
  installClientMap()
end

local function now()
  return os.clock() * 1000
end
-- os.clock ticks in whole milliseconds on Windows, too coarse for 3 ms
-- slices. LuaJIT's ffi reaches the performance counter there.
do
  local okFfi, ffi = pcall(require, "ffi")
  if okFfi and ffi.os == "Windows" then
    ffi.cdef("int QueryPerformanceCounter(int64_t *c); int QueryPerformanceFrequency(int64_t *f);")
    local buf = ffi.new("int64_t[1]")
    ffi.C.QueryPerformanceFrequency(buf)
    local freq = tonumber(buf[0])
    now = function()
      ffi.C.QueryPerformanceCounter(buf)
      return tonumber(buf[0]) * 1000 / freq
    end
  end
end

_G.TrueLevelAccountDB = _G.TrueLevelAccountDB or { settings = {} }
ns.accountDB = _G.TrueLevelAccountDB
ns.accountDB.settings = ns.accountDB.settings or {}
-- Efficiency mode (live report: maxxp). Default balanced, like a new install.
local mode = arg and arg[4] or "balanced"
ns.accountDB.settings.efficiencyMode = mode

local world = buildWorld(arg and arg[2] == "sparse")
-- Optional hooks for a driver script loaded with luajit -e: TL_BENCH_WORLD
-- edits the world (other zones, levels), TL_BENCH_HOOK wraps functions
-- after the warm-up, TL_BENCH_DONE receives the last result.
if _G.TL_BENCH_WORLD then
  _G.TL_BENCH_WORLD(world, ns)
end
local guide = ns.Registry.pickDefault(world)
local logCount = 0
for _ in pairs(world.onQuest) do
  logCount = logCount + 1
end

-- Warm up once (first call builds any lazy caches), then time.
-- 0.17.48: the warm-up is the session's first re-plan, which fills the
-- zone-label caches, so its client calls are printed as "cold".
local progress = ns.Progress.newEmpty()
local coldT0 = now()
local r = ns.Engine.resolve(guide, world, progress)
local coldMs = now() - coldT0
local coldCalls = apiCalls
local coldAsks = ns.QuestDB.clientZoneAsks or 0
if _G.TL_BENCH_HOOK then
  _G.TL_BENCH_HOOK(ns)
end
apiCalls = {}
local warmAsks0 = ns.QuestDB.clientZoneAsks or 0
local t0 = now()
for _ = 1, runs do
  progress = ns.Progress.newEmpty()
  r = ns.Engine.resolve(guide, world, progress)
end
local per = (now() - t0) / runs

-- 0.16.7 sliced re-plan: the same resolve through Replan.runToEnd, as the
-- event paths run it in game. With the 3 ms budget the longest slice is
-- the budget plus the longest stretch between two clock reads; budget 0
-- yields at every clock read, so its longest slice IS that stretch.
-- A garbage-collector step lands inside whichever slice allocates when it
-- is due, so each budget is measured with the collector on (as in game)
-- and stopped (the planner's own granularity).
local sliced = {}
if ns.Replan and ns.Replan.runToEnd then
  ns.Replan.clock = now
  for _, pass in ipairs({ { ns.Replan.BUDGET_MS, "on" }, { 0, "on" }, { ns.Replan.BUDGET_MS, "off" }, { 0, "off" } }) do
    local budget, gc = pass[1], pass[2]
    collectgarbage("collect")
    if gc == "off" then
      collectgarbage("stop")
    end
    local worst = { slices = 0, maxSliceMs = 0 }
    local same = true
    for _ = 1, runs do
      local ok, out, stats = ns.Replan.runToEnd(function()
        return ns.Engine.resolve(guide, world, ns.Progress.newEmpty())
      end, budget)
      if not ok then
        print("sliced run failed: " .. tostring(out))
        break
      end
      local function id(x)
        return x and x.id
      end
      same = same and id(out.current) == id(r.current) and id(out.next) == id(r.next)
      worst.slices = math.max(worst.slices, stats.slices)
      worst.maxSliceMs = math.max(worst.maxSliceMs, stats.maxSliceMs)
    end
    collectgarbage("restart")
    sliced[#sliced + 1] = { budget = budget, gc = gc, slices = worst.slices, maxSliceMs = worst.maxSliceMs, same = same }
  end
end

local function idOf(s)
  return s and tostring(s.id) or "nil"
end
local function textOf(s)
  return s and tostring(s.text) or ""
end
print(string.format("guide=%s log=%d runs=%d", tostring(guide and guide.id), logCount, runs))
print(string.format("current=%s | %s", idOf(r.current), textOf(r.current)))
print(string.format("next=%s | %s", idOf(r.next), textOf(r.next)))
print(string.format("mode=%s pickups=%d", tostring(r.planMode), r.pickups and #r.pickups or 0))
local names = {}
for k in pairs(apiCalls) do
  names[#names + 1] = k
end
table.sort(names)
for i = 1, #names do
  print(string.format("api %s per resolve=%d", names[i], apiCalls[names[i]] / runs))
end
print(string.format("ms_per_resolve=%.2f", per))
local coldNames = {}
for k in pairs(coldCalls) do
  coldNames[#coldNames + 1] = k
end
table.sort(coldNames)
for i = 1, #coldNames do
  print(string.format("cold api %s first resolve=%d", coldNames[i], coldCalls[coldNames[i]]))
end
print(string.format("cold ms_first_resolve=%.2f zone_asks=%d warm zone_asks_per_resolve=%g",
  coldMs, coldAsks, ((ns.QuestDB.clientZoneAsks or 0) - warmAsks0) / runs))
for i = 1, #sliced do
  local sl = sliced[i]
  print(string.format("sliced budget=%gms gc=%s slices=%d max_slice_ms=%.2f same_pick=%s",
    sl.budget, sl.gc, sl.slices, sl.maxSliceMs, tostring(sl.same)))
end

-- Call counts of one resolve, wrapped exactly like /tl perf (a counter as
-- the clock, so no timing noise). Printed after the timing so the wrappers
-- never touch the timed runs.
local HOT = {
  "QuestDB.row", "QuestDB.remapPoint", "Planner.questLevel", "Planner.overLevelLimit",
  "Compat.worldPosFromMap", "Planner.levelBand", "Planner.isDeferred", "Planner.mobFit",
  "Compat.worldDistance", "Planner.stepYards", "Planner.shouldDeprioritize", "Planner.isGrey",
  "Areas.applyToStep", "QuestDB.makeStep", "QuestDB.objectiveWhere",
}
local tick = 0
local run = ns.Perf.run(function()
  progress = ns.Progress.newEmpty()
  ns.Engine.resolve(guide, world, progress)
end, function()
  tick = tick + 1
  return tick
end)
if not run or not run.ok then
  print("counts failed: " .. tostring(run and run.err))
else
  print(string.format("mode=%s wrapped_calls_per_resolve=%d", mode, run.calls))
  for i = 1, #HOT do
    local e = run.entries[HOT[i]]
    print(string.format("count %-28s %6d", HOT[i], e and e.calls or 0))
  end
  if _G.TL_BENCH_COUNTS then
    _G.TL_BENCH_COUNTS(run, ns)
  end
end
if _G.TL_BENCH_DONE then
  _G.TL_BENCH_DONE(r, ns)
end
