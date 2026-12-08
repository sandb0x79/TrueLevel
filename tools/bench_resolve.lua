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
local Q = ns._QD.Q

local runs = tonumber(arg and arg[1]) or 20

-- Quest log as measured live. true = objectives complete.
local LOG = {
  { 1203, false }, -- Jarl Needs a Blade (Dustwallow)
  { 1177, false }, -- Hungry!
  { 1204, false }, -- Mudrock Soup and Bugs
  { 540, false }, -- Preserving Knowledge (Arathi)
  { 1453, true }, -- Reclaimers' Business in Desolace
  { 96782, false }, -- Covert Extraction (Alterac)
  { 191, true }, -- Panther Mastery
  { 575, true }, -- Supply and Demand
  { 201, true }, -- Investigate the Camp
  { 187, false }, -- Tiger Mastery
  { 203, true }, -- The Second Rebellion
  { 195, false }, -- Raptor Mastery
  { 204, true }, -- Bad Medicine
  { 189, false }, -- Bloodscalp Ears
  { 605, false }, -- Singing Blue Shards
}
local LOG_SIZE = 39

local function allianceOk(r)
  local f = ns.QuestDB.factionOf(r[4])
  return f == nil or f == "Alliance"
end

-- Human rogue. Releases before 0.14.0 have no QuestDB.classRaceOk, so the
-- same masks are read directly (Human race bit 1, Rogue class bit 8).
local function classRaceOk(id, r)
  if ns.QuestDB.classRaceOk then
    return ns.QuestDB.classRaceOk(id, { race = "Human", class = "ROGUE" })
  end
  local races, classes = tonumber(r[4]) or 0, tonumber(r[5]) or 0
  return (races == 0 or races % 2 == 1) and (classes == 0 or math.floor(classes / 8) % 2 == 1)
end

local function sortedIds()
  local ids = {}
  for id in pairs(Q) do
    ids[#ids + 1] = id
  end
  table.sort(ids)
  return ids
end

local function buildWorld()
  local onQuest, completed = {}, {}
  for i = 1, #LOG do
    onQuest[LOG[i][1]] = { complete = LOG[i][2] }
  end
  local ids = sortedIds()
  -- Fill the log to 39: Alterac (1416), Arathi (1417), Badlands (1418) first,
  -- then any level 30 to 38 Alliance quest, lowest id first (deterministic).
  local function fill(mapFilter)
    local count = 0
    for _ in pairs(onQuest) do
      count = count + 1
    end
    for i = 1, #ids do
      if count >= LOG_SIZE then
        return
      end
      local id, r = ids[i], Q[ids[i]]
      local lvl = tonumber(r[2]) or 0
      if not onQuest[id] and lvl >= 30 and lvl <= 38 and allianceOk(r) and mapFilter(r[6]) then
        if classRaceOk(id, r) and not ns.QuestDB.isDungeon(id) then
          onQuest[id] = { complete = false }
          count = count + 1
        end
      end
    end
  end
  fill(function(m)
    return m == 1416 or m == 1417 or m == 1418
  end)
  fill(function()
    return true
  end)
  -- Completed: transitive prerequisites of every log quest, plus the
  -- Alliance quests up to level 25 a level 35 character has behind it.
  local function markPrereqs(id, depth)
    local r = Q[id]
    if not r or depth > 20 then
      return
    end
    for _, field in ipairs({ 14, 15 }) do
      local pre = r[field]
      if type(pre) == "table" then
        for j = 1, #pre do
          local p = math.abs(pre[j])
          if not completed[p] then
            completed[p] = true
            markPrereqs(p, depth + 1)
          end
        end
      end
    end
  end
  for id in pairs(onQuest) do
    markPrereqs(id, 0)
  end
  -- "sparse" keeps only the prerequisites (a worst case: every low quest
  -- still looks open); the default also marks the low Alliance backlog done.
  local upTo = (arg and arg[2] == "sparse") and 0 or 25
  for i = 1, #ids do
    local id, r = ids[i], Q[ids[i]]
    if (tonumber(r[2]) or 99) <= upTo and allianceOk(r) and not onQuest[id] then
      completed[id] = true
    end
  end
  return ns.Snapshot.fromTest({
    level = 35,
    class = "ROGUE",
    race = "Human",
    faction = "Alliance",
    zone = "Stranglethorn Vale",
    mapID = 1434,
    x = 47.5,
    y = 9.0,
    completed = completed,
    onQuest = onQuest,
    hearthReady = true,
    bindZone = "Booty Bay",
  })
end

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
  }
end
if not (arg and arg[3] == "nomap") then
  installClientMap()
end

local function now()
  return os.clock() * 1000
end

_G.TrueLevelAccountDB = _G.TrueLevelAccountDB or { settings = {} }
ns.accountDB = _G.TrueLevelAccountDB
ns.accountDB.settings = ns.accountDB.settings or {}
-- Efficiency mode (live report: maxxp). Default balanced, like a new install.
local mode = arg and arg[4] or "balanced"
ns.accountDB.settings.efficiencyMode = mode

local world = buildWorld()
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
local progress = ns.Progress.newEmpty()
local r = ns.Engine.resolve(guide, world, progress)
if _G.TL_BENCH_HOOK then
  _G.TL_BENCH_HOOK(ns)
end
apiCalls = {}
local t0 = now()
for _ = 1, runs do
  progress = ns.Progress.newEmpty()
  r = ns.Engine.resolve(guide, world, progress)
end
local per = (now() - t0) / runs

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
