-- The re-plan benchmark world (not shipped: tools/ is excluded from the
-- install). Alliance level 35 rogue at Kurzen's Compound, Stranglethorn
-- Vale, quest log 39 of 40, as measured live on 2026-12-07, rebuilt from
-- the real DB. Used by tools/bench_resolve.lua and by
-- tests/replan_slice_spec.lua (0.16.7), so both read the same world.
--
--   local buildWorld = dofile(root .. "/tools/bench_world.lua")
--   local world = buildWorld(sparse)

local ns = TrueLevel
local Q = ns._QD.Q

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

local function buildWorld(sparse)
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
  local upTo = sparse and 0 or 25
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

return buildWorld
