--[[
  Builds a world snapshot the engine can evaluate without talking to WoW.
  In game this reads C_QuestLog. Tests inject a table of the same shape.
]]

local ns = TrueLevel
local Snapshot = {}
ns.Snapshot = Snapshot

function Snapshot.empty()
  return {
    level = 1,
    class = nil,
    race = nil,
    faction = nil,
    zone = nil,
    mapID = nil,
    x = nil,
    y = nil,
    completed = {},
    onQuest = {},
    inCombat = false,
    hearthReady = false,
    bindZone = nil,
    bindMapID = nil,
    bindX = nil,
    bindY = nil,
    knownTaxi = nil,
    talkNpcId = nil,
    talkNpcName = nil,
    targetNpcId = nil,
    targetNpcName = nil,
    mouseoverNpcId = nil,
    mouseoverNpcName = nil,
    dialogQuestID = nil,
    availableQuests = nil,
    questTimers = nil, -- questID -> seconds left (Compat.questTimers)
    itemCount = {},
  }
end

local function collectQuestIds(guide)
  local seen, list = {}, {}
  if not guide or not guide.steps then
    return list
  end
  for i = 1, #guide.steps do
    local q = guide.steps[i].quest
    if q and not seen[q] then
      seen[q] = true
      list[#list + 1] = q
    end
    local req = guide.steps[i].requiresQuest
    if req then
      for j = 1, #req do
        if not seen[req[j]] then
          seen[req[j]] = true
          list[#list + 1] = req[j]
        end
      end
    end
  end
  return list
end

-- Player identity and position only: no completed-quest or quest-log scan.
-- Enough for Registry.pickDefault (level, faction) without paying for a
-- second full capture on every resolve.
function Snapshot.captureIdentity()
  local world = Snapshot.empty()
  local C = ns.Compat
  if not C then
    return world
  end
  world.level = C.playerLevel()
  world.class = C.playerClass()
  world.race = C.playerRace()
  world.faction = C.playerFaction()
  world.zone = C.zoneText()
  world.mapID = C.bestMapForPlayer()
  world.inCombat = C.inCombat()
  -- 0.17.39 world events: today's calendar holidays as event names (nil =
  -- unknown, event pickups hidden) and today's date for per-quest windows.
  if C.calendarHolidays and ns.QuestDB and ns.QuestDB.eventsFromTitles then
    world.events = ns.QuestDB.eventsFromTitles(C.calendarHolidays())
  end
  world.today = C.calendarToday and C.calendarToday() or nil
  if C.hearthCooldownLeft then
    world.hearthWait = C.hearthCooldownLeft()
  end
  if world.hearthWait ~= nil then
    world.hearthReady = world.hearthWait == 0
  elseif C.hearthReady then
    world.hearthReady = C.hearthReady()
  end
  if C.bindZone then
    world.bindZone = C.bindZone()
  end
  -- Bind name -> zone mapID (+ learned coords) and known flight nodes.
  if ns.Travel and ns.Travel.fillWorld then
    ns.Travel.fillWorld(world)
  end
  -- Recorded trainer services and spots (Core/Trainer.lua).
  if ns.Trainer and ns.Trainer.fillWorld then
    ns.Trainer.fillWorld(world)
  end
  -- Supplies, durability and learned merchants (Core/Vendor.lua).
  if ns.Vendor and ns.Vendor.fillWorld then
    ns.Vendor.fillWorld(world)
  end

  if world.mapID then
    local x, y = C.playerMapXY(world.mapID)
    if x and y then
      world.x, world.y = ns.Util.toPercent(x, y)
    end
  end
  return world
end

-- Quest ids the per-id fallback has seen completed this session. A
-- character switch reloads the UI, so this never mixes characters.
local knownDone = {}

-- Negative per-id answers, id -> GetTime() when asked. App:capture runs on
-- many events, so a "not done" answer is reused for NOT_DONE_TTL seconds;
-- QUEST_TURNED_IN forgets them all (Snapshot.forgetNotDone), so a turn-in
-- is seen on the next capture, not a minute later.
local knownNotDone = {}
Snapshot.NOT_DONE_TTL = 60

-- True once the bulk completion call answered {} this session. A client
-- whose bulk call exists but returns nothing is not asked again; the
-- per-id path answers instead. Reset with the caches below.
local bulkEmpty = false

-- Ask the bulk completion call again (PLAYER_ENTERING_WORLD: a loading
-- screen can turn an empty answer into a real one).
function Snapshot.rearmBulk()
  bulkEmpty = false
end

-- Forget the carried completions (tests that reset the mock client).
function Snapshot.resetCompletedCache()
  knownDone = {}
  knownNotDone = {}
  bulkEmpty = false
end

-- Forget the cached "not done" answers (a quest was just turned in). The
-- turned-in quest itself is carried as done, so a client flag that lags
-- the event cannot re-cache it as not done for a minute.
function Snapshot.forgetNotDone(turnedIn)
  knownNotDone = {}
  if turnedIn and not (ns.QuestDB and ns.QuestDB.isRepeatable and ns.QuestDB.isRepeatable(turnedIn)) then
    knownDone[turnedIn] = true
  end
end

local function nowSeconds()
  local C = ns.Compat
  if C and C.time then
    return C.time()
  end
  return GetTime and GetTime() or nil
end

function Snapshot.capture(guide)
  local world = Snapshot.captureIdentity()
  local C = ns.Compat
  if not C then
    return world
  end
  -- Lowercase skill-line names, or nil when unknown (QuestDB.skillOk).
  world.skills = C.skillNames and C.skillNames() or nil

  local ids = collectQuestIds(guide)
  if ns.QuestDB and ns.QuestDB.ready() then
    local extra = ns.QuestDB.relevantIds(world)
    local seen = {}
    for i = 1, #ids do
      seen[ids[i]] = true
    end
    for i = 1, #extra do
      if not seen[extra[i]] then
        seen[extra[i]] = true
        ids[#ids + 1] = extra[i]
      end
    end
  end

  local allDone = not bulkEmpty and C.getAllCompletedQuestIDs and C.getAllCompletedQuestIDs()
  -- An empty bulk answer is no answer (fix/skip-cascade): a client whose
  -- bulk call exists but returns {} would otherwise never be asked per id,
  -- and every quest would read as not done.
  if type(allDone) == "table" and #allDone == 0 then
    bulkEmpty = true
  end
  if type(allDone) == "table" and #allDone > 0 then
    knownDone = {}
    for i = 1, #allDone do
      world.completed[allDone[i]] = true
    end
  else
    -- Per-id fallback: also check the DB prerequisites of every listed
    -- quest, or the planner's DB prereq gate would wait on a quest the
    -- player turned in long ago but this scan never asked about.
    local Q = ns.QuestDB
    if Q and Q.row then
      local seen, n = {}, #ids
      for i = 1, n do
        seen[ids[i]] = true
      end
      for i = 1, n do
        local row = Q.row(ids[i])
        for _, f in ipairs({ 14, 15 }) do
          local pre = row and row[f]
          if type(pre) == "table" then
            for j = 1, #pre do
              if not seen[pre[j]] then
                seen[pre[j]] = true
                ids[#ids + 1] = pre[j]
              end
            end
          end
        end
      end
    end
    -- Completion is monotonic (a turned-in quest stays turned in), so ids a
    -- past capture saw done are carried over and only the rest are asked.
    for id in pairs(knownDone) do
      world.completed[id] = true
    end
    -- A "not done" answer younger than NOT_DONE_TTL is reused, not re-asked.
    local now = nowSeconds()
    for i = 1, #ids do
      local id = ids[i]
      local askedAt = knownNotDone[id]
      local fresh = askedAt and now and (now - askedAt) < Snapshot.NOT_DONE_TTL
      if not knownDone[id] and not fresh then
        if C.isQuestCompleted(id) then
          knownNotDone[id] = nil
          if not (ns.QuestDB and ns.QuestDB.isRepeatable and ns.QuestDB.isRepeatable(id)) then
            knownDone[id] = true
          end
          world.completed[id] = true
        elseif now then
          knownNotDone[id] = now
        end
      end
    end
  end

  for i = 1, #ids do
    local q = ids[i]
    if C.isOnQuest(q) then
      world.onQuest[q] = {
        complete = C.isQuestCompleteInLog(q),
        failed = C.isQuestFailed and C.isQuestFailed(q) or nil,
        objectives = C.getQuestObjectives(q),
      }
    end
  end

  local function unitPair(unit)
    local id = C.unitNpcId and C.unitNpcId(unit) or nil
    local name = C.unitName and C.unitName(unit) or nil
    return id, name
  end
  world.talkNpcId, world.talkNpcName = unitPair("questnpc")
  if not world.talkNpcId and not world.talkNpcName then
    world.talkNpcId, world.talkNpcName = unitPair("npc")
  end
  world.targetNpcId, world.targetNpcName = unitPair("target")
  world.mouseoverNpcId, world.mouseoverNpcName = unitPair("mouseover")
  if C.dialogQuestID then
    world.dialogQuestID = C.dialogQuestID()
  end
  if C.availableQuests then
    world.availableQuests = C.availableQuests("gossip")
  end

  -- Scan the log so shared / unexpected quests still move the engine.
  local shown, numQuests = C.numQuestLogEntries()
  local logged = 0
  for i = 1, shown do
    local info = C.getQuestLogInfo(i)
    if info and info.questID and not info.isHeader then
      local q = info.questID
      logged = logged + 1
      if not world.onQuest[q] then
        world.onQuest[q] = {
          complete = C.isQuestCompleteInLog(q),
          failed = C.isQuestFailed and C.isQuestFailed(q) or nil,
          objectives = C.getQuestObjectives(q),
        }
      end
    end
  end
  -- 0.17.31 timed quests: seconds left per running quest timer (nil when
  -- the client has no timer API). The planner pins the soonest one.
  if C.questTimers then
    local logIds = {}
    for q in pairs(world.onQuest) do
      logIds[#logIds + 1] = q
    end
    table.sort(logIds)
    world.questTimers = C.questTimers(logIds)
  end
  -- 0.17.31: the client's "Escort" tag adds escorts beyond DB/Escorts.lua
  -- (Planner.isEscortInLog). One pass covers both onQuest fills above.
  if C.questIsEscort then
    for q, entry in pairs(world.onQuest) do
      entry.escortTag = C.questIsEscort(q) == true or nil
    end
  end
  -- 0.17.53: the client's "Elite" tag adds elites beyond DB/Elite.lua
  -- (Planner.isEliteStep), and the group kind decides whether an elite is
  -- a last resort (solo) or normal work (a party).
  if C.questIsElite then
    for q, entry in pairs(world.onQuest) do
      entry.eliteTag = C.questIsElite(q) == true or nil
    end
  end
  world.groupKind = C.groupKind and C.groupKind() or nil
  -- 0.17.4 log-full hint (Core/Cleanup.lua): quests in the log and the cap.
  -- Collapsed headers hide entries from the scan, so the client's quest
  -- count wins when it is larger.
  world.questCount = math.max(tonumber(numQuests) or 0, logged)
  world.questCap = C.questLogCap and C.questLogCap() or nil

  world.itemCount = {}
  if ns.QuestDB and ns.QuestDB.vendorRow and C.itemCount and world.onQuest then
    local seen = {}
    for qid in pairs(world.onQuest) do
      local q = ns.QuestDB.row(qid)
      local oi = q and q[19]
      if type(oi) == "table" then
        for i = 1, #oi do
          local itemId = oi[i]
          if itemId and not seen[itemId] then
            local track = ns.QuestDB.vendorRow(itemId)
              or (ns.QuestDB.isCraftedItem and ns.QuestDB.isCraftedItem(itemId))
            if track then
              seen[itemId] = true
              world.itemCount[itemId] = C.itemCount(itemId)
            end
          end
        end
      end
    end
  end

  return world
end

function Snapshot.fromTest(fields)
  local world = Snapshot.empty()
  for k, v in pairs(fields or {}) do
    world[k] = v
  end
  world.completed = world.completed or {}
  world.onQuest = world.onQuest or {}
  world.itemCount = world.itemCount or {}
  return world
end
