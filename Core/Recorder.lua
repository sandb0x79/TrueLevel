--[[
  In-game data recorder. Off the combat log and off OnUpdate.

  Logs quest accept/turn-in (NPC/object + player uiMap percent), objective
  progress with position, throttled NPC sightings, unknown quest details,
  and taxi/boat usage. Compact SavedVariables with dedup and caps.
  Nothing is sent anywhere; share via the SavedVariables file or /tl export.
]]

local ns = TrueLevel
local Recorder = {}
ns.Recorder = Recorder

Recorder.VERSION = 1
Recorder.CAPS = {
  accept = 500,
  turnin = 500,
  obj = 1000,
  npc = 2000,
  unknown = 100,
  travel = 200,
  notOffered = 200,
}
-- Round coords to 0.1 so nearby samples collapse.
local GRID = 10
-- Mouseover / target: one sample per NPC per cell per this many seconds.
local NPC_THROTTLE = 8
local NPC_CELL = 1.5

local lastNpcAt = {}

function Recorder.resetThrottle()
  lastNpcAt = {}
end

local function round1(x)
  if not x then
    return nil
  end
  return math.floor(x * GRID + 0.5) / GRID
end

local function now()
  if GetTime then
    return GetTime()
  end
  return os.time()
end

function Recorder.defaults()
  return {
    ver = Recorder.VERSION,
    accept = {},
    turnin = {},
    obj = {},
    npc = {},
    unknown = {},
    travel = {},
    notOffered = {},
    stats = { dropped = 0, hoursHint = 0, started = 0 },
  }
end

function Recorder.enabled()
  local db = ns.accountDB or TrueLevelAccountDB
  if db and db.settings and db.settings.recorder ~= nil then
    return db.settings.recorder and true or false
  end
  if ns.Settings and ns.Settings.get then
    local v = ns.Settings.get("recorder")
    if v == nil then
      return true
    end
    return v and true or false
  end
  return true
end

function Recorder.store()
  local db = ns.accountDB
  if not db then
    if TrueLevelAccountDB then
      db = TrueLevelAccountDB
      ns.accountDB = db
    else
      TrueLevelAccountDB = { settings = { recorder = true }, recorder = Recorder.defaults() }
      db = TrueLevelAccountDB
      ns.accountDB = db
    end
  end
  db.recorder = db.recorder or Recorder.defaults()
  local r = db.recorder
  r.accept = r.accept or {}
  r.turnin = r.turnin or {}
  r.obj = r.obj or {}
  r.npc = r.npc or {}
  r.unknown = r.unknown or {}
  r.travel = r.travel or {}
  r.stats = r.stats or { dropped = 0, hoursHint = 0, started = 0 }
  if (r.stats.started or 0) == 0 then
    r.stats.started = now()
  end
  return r
end

local function count(t)
  local n = 0
  if type(t) ~= "table" then
    return 0
  end
  for _ in pairs(t) do
    n = n + 1
  end
  return n
end

function Recorder.counts(store)
  store = store or Recorder.store()
  return {
    accept = count(store.accept),
    turnin = count(store.turnin),
    obj = count(store.obj),
    npc = count(store.npc),
    unknown = count(store.unknown),
    notOffered = count(store.notOffered),
    travel = type(store.travel) == "table" and #store.travel or 0,
    dropped = store.stats and store.stats.dropped or 0,
  }
end

local function drop(store)
  store.stats = store.stats or { dropped = 0 }
  store.stats.dropped = (store.stats.dropped or 0) + 1
end

-- The player's map and position in percent. With onMap, the position is
-- read on that map instead of the best (smallest) one.
function Recorder.playerPos(onMap)
  local mapID = onMap
  if not mapID and ns.Compat and ns.Compat.bestMapForPlayer then
    mapID = ns.Compat.bestMapForPlayer()
  end
  if not mapID then
    return nil
  end
  local x, y
  if ns.Compat and ns.Compat.playerMapXY then
    x, y = ns.Compat.playerMapXY(mapID)
  end
  if ns.Util and ns.Util.toPercent then
    x, y = ns.Util.toPercent(x, y)
  elseif x and x <= 1 then
    x, y = x * 100, (y or 0) * 100
  end
  if not x or not y then
    return nil
  end
  return mapID, round1(x), round1(y)
end

local function parseCreatureId(guid)
  if ns.Compat and ns.Compat.safeString then
    guid = ns.Compat.safeString(guid)
  end
  if type(guid) ~= "string" then
    return nil
  end
  -- Creature-0-server-instance-zone-id-spawn  (modern)
  local id = guid:match("[Cc]reature%-%d+%-%d+%-%d+%-%d+%-(%d+)")
  if id then
    return tonumber(id)
  end
  -- GameObject-0-...-id-spawn
  id = guid:match("[Gg]ame[Oo]bject%-%d+%-%d+%-%d+%-%d+%-(%d+)")
  if id then
    return tonumber(id), "object"
  end
  -- Classic hex GUID: 0xF13xxxNNNNNNNN where bits encode type+id. Skip.
  return nil
end

function Recorder.unitNpcId(unit)
  local C = ns.Compat
  if not unit or not C or not C.unitGUID then
    return nil
  end
  local guid = C.unitGUID(unit)
  local id, kind = parseCreatureId(guid)
  if kind == "object" then
    return nil, id
  end
  return id, nil
end

function Recorder.talkingNpc()
  local npc, obj
  npc = Recorder.unitNpcId("questnpc")
  if npc then
    return npc, nil
  end
  npc = Recorder.unitNpcId("npc")
  if npc then
    return npc, nil
  end
  npc, obj = Recorder.unitNpcId("target")
  return npc, obj
end

local function inCombat()
  if UnitAffectingCombat then
    return UnitAffectingCombat("player") and true or false
  end
  return false
end

function Recorder.logAccept(questID, npcID, objID, ui, x, y)
  if not questID then
    return false
  end
  local store = Recorder.store()
  if store.accept[questID] then
    return false
  end
  if count(store.accept) >= Recorder.CAPS.accept then
    drop(store)
    return false
  end
  store.accept[questID] = { npc = npcID or 0, obj = objID or 0, ui = ui or 0, x = x or 0, y = y or 0 }
  return true
end

function Recorder.logTurnin(questID, npcID, objID, ui, x, y)
  if not questID then
    return false
  end
  local store = Recorder.store()
  if store.turnin[questID] then
    return false
  end
  if count(store.turnin) >= Recorder.CAPS.turnin then
    drop(store)
    return false
  end
  store.turnin[questID] = { npc = npcID or 0, obj = objID or 0, ui = ui or 0, x = x or 0, y = y or 0 }
  return true
end

-- objIndex (0.17.73) joins the key only when given, so one kill that counts
-- for two objectives keeps a row for each and older keys stay unchanged.
local function objKey(questID, kind, entity, ui, x, y, objIndex)
  local key = string.format("%d:%s:%d:%d:%.1f:%.1f", questID, kind or "?", entity or 0, ui or 0, x or 0, y or 0)
  if objIndex then
    key = key .. ":" .. objIndex
  end
  return key
end

-- Learned spawn spots: an objective progress sample ("p") is where the
-- player stood when a kill or loot counted, so near a mob that spawns
-- there. Core/Areas.lua merges these into the step's spawn points at
-- resolve. Samples are stored on the zone map (Planner.zoneMapID). Per
-- quest, a new sample within SPOT_YARDS of a kept one on the same map is
-- skipped, and each zone map keeps at most SPOT_CAP, the oldest sample
-- (by time) evicted to make room, so one map never blocks another.
Recorder.SPOT_YARDS = 25
Recorder.SPOT_CAP = 8

local function spotYards(ui, ax, ay, bx, by)
  if ns.Compat and ns.Compat.worldDistance then
    local d = ns.Compat.worldDistance(ui, ax, ay, ui, bx, by)
    if d then
      return d
    end
  end
  -- No map size known: about 25 yd on a typical zone is half a percent.
  local dx, dy = ax - bx, ay - by
  return math.sqrt(dx * dx + dy * dy) * (Recorder.SPOT_YARDS / 0.5)
end

local function nearKept(kept, ui, x, y)
  for i = 1, #kept do
    local k = kept[i]
    if k.mapID == ui and spotYards(ui, k.x, k.y, x, y) <= Recorder.SPOT_YARDS then
      return true
    end
  end
  return false
end

local function usableSpot(e)
  return type(e) == "table" and e.k == "p" and (e.ui or 0) ~= 0 and e.x and e.y
    and not (e.x == 0 and e.y == 0)
end

-- The zone map a sample is filed under (a city or subzone ID folds into
-- its zone, the map the spawn DB uses).
function Recorder.zoneOf(ui)
  local P = ns.Planner
  return P and P.zoneMapID and P.zoneMapID(ui) or ui
end

-- Newest first: sample time, then the write order, then the key.
local function newerFirst(a, b)
  if (a.t or 0) ~= (b.t or 0) then
    return (a.t or 0) > (b.t or 0)
  end
  if (a.n or 0) ~= (b.n or 0) then
    return (a.n or 0) > (b.n or 0)
  end
  return a.key < b.key
end

-- Per quest index of learned spots, built on first read and dropped by
-- logObjective (or invalidateSpots), so a resolve never walks store.obj.
-- Tied to the obj table it was built from.
local spotCache = { obj = nil, byQuest = {} }

function Recorder.invalidateSpots()
  spotCache.obj, spotCache.byQuest = nil, {}
end

-- 0.17.73: a spot belongs to one objective, e.o (its quest-log index),
-- so the dedupe and the per-map cap run per objective. Rows saved before
-- 0.17.73 have no e.o and form one group of their own (obj = nil).
local function buildSpots(obj, questID)
  local rows = {}
  for key, e in pairs(obj) do
    if usableSpot(e) and e.q == questID then
      rows[#rows + 1] = { key = key, t = e.t, n = e.n, ui = e.ui, x = e.x, y = e.y, o = e.o }
    end
  end
  table.sort(rows, newerFirst)
  local kept, keptBy, perMap = {}, {}, {}
  for i = 1, #rows do
    local r = rows[i]
    local group = r.o or "none"
    keptBy[group] = keptBy[group] or {}
    perMap[group] = perMap[group] or {}
    if (perMap[group][r.ui] or 0) < Recorder.SPOT_CAP and not nearKept(keptBy[group], r.ui, r.x, r.y) then
      perMap[group][r.ui] = (perMap[group][r.ui] or 0) + 1
      local spot = { mapID = r.ui, x = r.x, y = r.y, t = r.t or 0, key = r.key, obj = r.o, learned = true }
      keptBy[group][#keptBy[group] + 1] = spot
      kept[#kept + 1] = spot
    end
  end
  return kept
end

-- The spots of one objective: objIndex, or false for the spots saved
-- with no objective.
local function spotsOf(list, objIndex)
  local out = {}
  for i = 1, #list do
    if (list[i].obj or false) == objIndex then
      out[#out + 1] = list[i]
    end
  end
  return out
end

-- The quest's learned spots, deduped and capped per map and objective,
-- newest first (older saved data may hold near-duplicates):
-- { { mapID =, x =, y =, t =, key =, obj =, learned = true }, ... }.
-- obj is the quest-log index of the objective the spot was learned for,
-- nil for a spot saved before 0.17.73. With objIndex, only that
-- objective's spots (false: only the spots with no objective). Areas
-- reads them through Areas.openLearnedSpots, which drops the spots of
-- finished objectives. Reads only; never creates the store. The full
-- list is cached: do not modify.
function Recorder.learnedSpots(questID, objIndex)
  local db = ns.accountDB or TrueLevelAccountDB
  local obj = questID and db and db.recorder and db.recorder.obj
  if type(obj) ~= "table" then
    return {}
  end
  if spotCache.obj ~= obj then
    spotCache.obj, spotCache.byQuest = obj, {}
  end
  local list = spotCache.byQuest[questID]
  if not list then
    list = buildSpots(obj, questID)
    spotCache.byQuest[questID] = list
  end
  if objIndex ~= nil then
    return spotsOf(list, objIndex)
  end
  return list
end

-- Room for one more spot of questID's objective objIndex on map ui: when
-- the map is full, the oldest kept sample there is deleted. False for a
-- near-duplicate.
local function makeRoom(store, questID, objIndex, ui, x, y)
  local spots = Recorder.learnedSpots(questID, objIndex or false)
  if nearKept(spots, ui, x, y) then
    return false
  end
  local onMap, oldest = 0, nil
  for i = 1, #spots do
    if spots[i].mapID == ui then
      onMap = onMap + 1
      oldest = spots[i] -- newest first, so the last one on ui is the oldest
    end
  end
  if onMap >= Recorder.SPOT_CAP and oldest then
    store.obj[oldest.key] = nil
  end
  return true
end

-- objIndex (optional): the quest-log index of the objective that
-- progressed, saved as row.o so the spot serves that objective only.
function Recorder.logObjective(questID, kind, entity, ui, x, y, objIndex)
  if not questID then
    return false
  end
  local store = Recorder.store()
  local key = objKey(questID, kind, entity, ui, x, y, kind == "p" and objIndex or nil)
  if store.obj[key] then
    return false
  end
  local spot = kind == "p" and ui and ui ~= 0 and x and y and true or false
  if spot and not makeRoom(store, questID, objIndex, ui, x, y) then
    return false
  end
  Recorder.invalidateSpots()
  if count(store.obj) >= Recorder.CAPS.obj then
    drop(store)
    return false
  end
  local row = { q = questID, k = kind or "?", e = entity or 0, ui = ui or 0, x = x or 0, y = y or 0 }
  if spot then
    -- Sample time (wall clock) and a write counter for the eviction order.
    store.spotSeq = (store.spotSeq or 0) + 1
    row.t = ns.Compat and ns.Compat.epoch and ns.Compat.epoch() or 0
    row.n = store.spotSeq
    row.o = objIndex
  end
  store.obj[key] = row
  return true
end

function Recorder.logNpc(npcID, ui, x, y)
  if not npcID or npcID == 0 or not ui then
    return false
  end
  x, y = round1(x), round1(y)
  local store = Recorder.store()
  local bucket = store.npc[npcID]
  local isNew = type(bucket) ~= "table"
  if isNew then
    if count(store.npc) >= Recorder.CAPS.npc then
      drop(store)
      return false
    end
    bucket = {}
    store.npc[npcID] = bucket
  end
  for i = 1, #bucket do
    local s = bucket[i]
    if s.ui == ui and math.abs((s.x or 0) - (x or 0)) < NPC_CELL and math.abs((s.y or 0) - (y or 0)) < NPC_CELL then
      s.n = (s.n or 1) + 1
      s.x = round1(((s.x or x) * (s.n - 1) + (x or 0)) / s.n)
      s.y = round1(((s.y or y) * (s.n - 1) + (y or 0)) / s.n)
      return true
    end
  end
  -- New spawn cell: one new point per NPC per throttle window.
  local t = now()
  if lastNpcAt[npcID] and (t - lastNpcAt[npcID]) < NPC_THROTTLE then
    return false
  end
  lastNpcAt[npcID] = t
  -- Cap samples per NPC.
  if #bucket >= 6 then
    drop(store)
    return false
  end
  bucket[#bucket + 1] = { ui = ui, x = x, y = y, n = 1 }
  return true
end

function Recorder.logNotOffered(questID, npcID, level, reason)
  if not questID then
    return false
  end
  local store = Recorder.store()
  store.notOffered = store.notOffered or {}
  if store.notOffered[questID] then
    return false
  end
  if count(store.notOffered) >= Recorder.CAPS.notOffered then
    drop(store)
    return false
  end
  store.notOffered[questID] = {
    npc = npcID or 0,
    level = tonumber(level) or 0,
    reason = tostring(reason or "not-offered"),
  }
  return true
end

function Recorder.logUnknown(questID, title, level, objectives)
  if not questID then
    return false
  end
  local store = Recorder.store()
  if store.unknown[questID] then
    return false
  end
  if count(store.unknown) >= Recorder.CAPS.unknown then
    drop(store)
    return false
  end
  store.unknown[questID] = {
    title = tostring(title or ""),
    level = tonumber(level) or 0,
    obj = tostring(objectives or ""),
  }
  return true
end

function Recorder.logTravel(kind, ui, x, y)
  local store = Recorder.store()
  store.travel = store.travel or {}
  x, y = round1(x), round1(y)
  local last = store.travel[#store.travel]
  if last and last.k == kind and last.ui == ui and last.x == x and last.y == y then
    return false
  end
  if #store.travel >= Recorder.CAPS.travel then
    drop(store)
    return false
  end
  store.travel[#store.travel + 1] = { k = kind or "taxi", ui = ui or 0, x = x or 0, y = y or 0 }
  return true
end

local function maybeUnknown(questID)
  if not questID or not ns.QuestDB or not ns.QuestDB.ready then
    return
  end
  if ns.QuestDB.row(questID) then
    return
  end
  local title, level
  if ns.Compat then
    title = ns.Compat.getQuestTitle and ns.Compat.getQuestTitle(questID)
  end
  if C_QuestLog and C_QuestLog.GetQuestObjectives then
    local objs = C_QuestLog.GetQuestObjectives(questID) or {}
    local bits = {}
    for i = 1, #objs do
      bits[#bits + 1] = objs[i].text or ""
    end
    Recorder.logUnknown(questID, title, level, table.concat(bits, ";"))
  else
    Recorder.logUnknown(questID, title, level, "")
  end
end

function Recorder.onQuestAccepted(questIndex, questID)
  if not Recorder.enabled() then
    return
  end
  questID = questID or questIndex
  local ui, x, y = Recorder.playerPos()
  local npc, obj = Recorder.talkingNpc()
  Recorder.logAccept(questID, npc, obj, ui, x, y)
  maybeUnknown(questID)
end

function Recorder.onQuestTurnedIn(questID)
  if not Recorder.enabled() then
    return
  end
  local ui, x, y = Recorder.playerPos()
  local npc, obj = Recorder.talkingNpc()
  Recorder.logTurnin(questID, npc, obj, ui, x, y)
end

-- True when questID has a kill or mob-loot objective: only those place
-- the player near a spawn when progress counts. Bag items, mail, bank and
-- flight progress are not spots. An item objective the DB has no place for
-- (QuestDB.objectiveNoData) is sampled too: the spot is all we will know.
function Recorder.killLootQuest(questID)
  local QD = ns.QuestDB
  if QD and QD.objectiveNoData and QD.objectiveNoData(questID) then
    return true
  end
  return QD and QD.isKillLootObjective and QD.isKillLootObjective(questID) and true or false
end

-- 0.17.73: which objective a progress event counted. A spot serves only
-- that objective (A Noble Brew, 335: the Tear of Tilloa looted in Duskwood
-- is no place to look for the Musquash Root). lastCounts holds each
-- quest's last read of numFulfilled per objective; pending holds a sample
-- whose objective the log did not show yet (Classic fires the watch event
-- before the log has the new count), settled by onLogUpdate.
local lastCounts, pending = {}, {}
Recorder.PENDING_READS = 3

-- Forget everything: a full resync rereads the log from scratch.
function Recorder.resetProgress()
  lastCounts, pending = {}, {}
end

-- Forget one quest: it left the log (abandoned or turned in), so a later
-- accept starts from a fresh baseline and no stale sample settles into it.
function Recorder.forgetQuest(questID)
  if questID then
    lastCounts[questID] = nil
    pending[questID] = nil
  end
end

local function secret(v)
  local C = ns.Compat
  return C and C.isSecret and C.isSecret(v) or false
end

-- Each objective's count, or nil when any value cannot be read (a Midnight
-- secret value errors on comparison; an unreadable log is no evidence).
local function countsOf(objs)
  if type(objs) ~= "table" or secret(objs) then
    return nil
  end
  local out = {}
  for i = 1, #objs do
    local o = objs[i]
    if type(o) ~= "table" or secret(o) or secret(o.numFulfilled) or secret(o.finished) then
      return nil
    end
    local n = tonumber(o.numFulfilled)
    if not n then
      n = o.finished and 1 or 0
    end
    out[i] = n
  end
  return out
end

-- The last planner snapshot's counts for questID, read when this session
-- has no baseline yet, so the first kill after login has one. The
-- snapshot predates the event (the re-plan it triggers is queued).
local function snapshotCounts(questID)
  local w = ns.lastWorld
  local q = type(w) == "table" and type(w.onQuest) == "table" and w.onQuest[questID]
  return type(q) == "table" and countsOf(q.objectives) or nil
end

-- The log indices of every objective whose count rose since the last read
-- (one update can raise two), or an empty list. Every readable read
-- becomes the next baseline; an unreadable one leaves the baseline alone.
local function progressedObjectives(questID, objs)
  local now = countsOf(objs)
  if not now then
    return {}
  end
  local before = lastCounts[questID] or snapshotCounts(questID)
  lastCounts[questID] = now
  local risen = {}
  if before then
    for i = 1, #now do
      if now[i] > (before[i] or 0) then
        risen[#risen + 1] = i
      end
    end
  end
  return risen
end

local function readObjectives(questID)
  local C = ns.Compat
  local objs = C and C.getQuestObjectives and C.getQuestObjectives(questID)
  if type(objs) ~= "table" or secret(objs) then
    return {}
  end
  return objs
end

-- Seed the baseline when a quest is accepted, so its first count has one.
function Recorder.seedProgress(questID)
  if not questID then
    return
  end
  Recorder.forgetQuest(questID)
  local now = countsOf(readObjectives(questID))
  if now and #now > 0 then
    lastCounts[questID] = now
  end
end

-- A pending sample settles once the log shows which objective counted;
-- after PENDING_READS log updates that show nothing it is dropped (a spot
-- that cannot be told apart is not saved, see Areas.openLearnedSpots). A
-- skip sample (progress while dead, on a taxi, at a service window or on
-- a quest that is not sampled) only absorbs the late count into the
-- baseline, so it is never credited to a later spot.
function Recorder.onLogUpdate()
  for questID, p in pairs(pending) do
    local risen = progressedObjectives(questID, readObjectives(questID))
    if #risen > 0 then
      pending[questID] = nil
      if not p.skip then
        for i = 1, #risen do
          Recorder.logObjective(questID, "p", p.npc, p.ui, p.x, p.y, risen[i])
        end
      end
    else
      p.reads = p.reads + 1
      if p.reads >= Recorder.PENDING_READS then
        pending[questID] = nil
      end
    end
  end
end

-- Park a sample until the log shows its count. A sample already waiting
-- for this quest is kept: the first event is the one that counted.
local function park(questID, sample)
  if not pending[questID] then
    sample.reads = 0
    pending[questID] = sample
  end
end

function Recorder.onObjective(questID)
  if not Recorder.enabled() or not questID then
    return
  end
  -- Read the log first, before any early return, so progress that is not
  -- a spot still moves the baseline and is never credited to a later one.
  local objs = readObjectives(questID)
  local risen = #objs >= 2 and progressedObjectives(questID, objs) or {}
  local function skip()
    if #objs >= 2 and #risen == 0 then
      park(questID, { skip = true })
    end
  end
  local C = ns.Compat
  if C and ((C.isGhost and C.isGhost()) or (C.onTaxi and C.onTaxi())) then
    return skip()
  end
  if not Recorder.killLootQuest(questID) then
    return skip()
  end
  -- A quest sampled only because the DB has no place for its item: AH,
  -- mail, bank, trade and vendor progress is not a spot.
  local QD = ns.QuestDB
  local isKill = QD and QD.isKillLootObjective and QD.isKillLootObjective(questID)
  if not isKill and C and C.serviceFrameOpen and C.serviceFrameOpen() then
    return skip()
  end
  local ui = Recorder.playerPos()
  if not ui then
    return skip()
  end
  -- File the sample on the zone map, with the position read on that map.
  local x, y
  ui, x, y = Recorder.playerPos(Recorder.zoneOf(ui))
  local npc = Recorder.unitNpcId("target") or 0
  -- One objective (or a log that cannot be read): the spot is its, or
  -- unknown as before. Two or more: file it under each one that counted.
  if #objs < 2 then
    Recorder.logObjective(questID, "p", npc, ui, x, y, #objs == 1 and 1 or nil)
    return
  end
  if #risen > 0 then
    -- The log caught up: a waiting skip sample has nothing left to absorb.
    if pending[questID] and pending[questID].skip then
      pending[questID] = nil
    end
    for i = 1, #risen do
      Recorder.logObjective(questID, "p", npc, ui, x, y, risen[i])
    end
    return
  end
  -- Not in the log yet: this read is the baseline; onLogUpdate settles it.
  park(questID, { npc = npc, ui = ui, x = x, y = y })
end

function Recorder.onUnit(unit)
  if not Recorder.enabled() then
    return
  end
  -- Sightings are throttled; skip in combat to stay off the hot path.
  if inCombat() then
    return
  end
  local npc = Recorder.unitNpcId(unit)
  if not npc then
    return
  end
  local ui, x, y = Recorder.playerPos()
  Recorder.logNpc(npc, ui, x, y)
end

function Recorder.onTaxi()
  if not Recorder.enabled() then
    return
  end
  local ui, x, y = Recorder.playerPos()
  Recorder.logTravel("taxi", ui, x, y)
end

function Recorder.onBoat()
  if not Recorder.enabled() then
    return
  end
  local ui, x, y = Recorder.playerPos()
  Recorder.logTravel("boat", ui, x, y)
end

-- Compact copyable string. WoW addons cannot make network calls.
local function esc(s)
  s = tostring(s or "")
  s = s:gsub("[|;]", " ")
  s = s:gsub("%s+", " ")
  return s
end

function Recorder.encode(store)
  store = store or Recorder.store()
  local parts = { "TL6", tostring(Recorder.VERSION) }
  local function add(tag, body)
    parts[#parts + 1] = tag .. body
  end
  for id, r in pairs(store.accept or {}) do
    add("a", string.format("%d:%d:%d:%d:%.1f:%.1f", id, r.npc or 0, r.obj or 0, r.ui or 0, r.x or 0, r.y or 0))
  end
  for id, r in pairs(store.turnin or {}) do
    add("t", string.format("%d:%d:%d:%d:%.1f:%.1f", id, r.npc or 0, r.obj or 0, r.ui or 0, r.x or 0, r.y or 0))
  end
  for _, r in pairs(store.obj or {}) do
    add("o", string.format("%d:%s:%d:%d:%.1f:%.1f", r.q or 0, r.k or "p", r.e or 0, r.ui or 0, r.x or 0, r.y or 0))
  end
  for id, bucket in pairs(store.npc or {}) do
    for i = 1, #bucket do
      local s = bucket[i]
      add("n", string.format("%d:%d:%.1f:%.1f:%d", id, s.ui or 0, s.x or 0, s.y or 0, s.n or 1))
    end
  end
  for id, u in pairs(store.unknown or {}) do
    add("u", string.format("%d:%d:%s", id, u.level or 0, esc(u.title)))
  end
  for id, m in pairs(store.notOffered or {}) do
    add("m", string.format("%d:%d:%d:%s", id, m.npc or 0, m.level or 0, esc(m.reason)))
  end
  for i = 1, #(store.travel or {}) do
    local t = store.travel[i]
    add("x", string.format("%s:%d:%.1f:%.1f", t.k or "taxi", t.ui or 0, t.x or 0, t.y or 0))
  end
  return table.concat(parts, "|")
end

function Recorder.decode(s)
  local store = Recorder.defaults()
  if type(s) ~= "string" or s:sub(1, 3) ~= "TL6" then
    return nil, "not a TrueLevel export"
  end
  for rec in string.gmatch(s, "[^|]+") do
    local tag = rec:sub(1, 1)
    local body = rec:sub(2)
    if rec == "TL6" or rec == "1" or rec:match("^%d+$") then
      -- header / version
    elseif tag == "a" or tag == "t" then
      local qid, npc, obj, ui, x, y = body:match("^(%d+):(%d+):(%d+):(%d+):(%-?[%d.]+):(%-?[%d.]+)$")
      if qid then
        local row = { npc = tonumber(npc), obj = tonumber(obj), ui = tonumber(ui), x = tonumber(x), y = tonumber(y) }
        if tag == "a" then
          store.accept[tonumber(qid)] = row
        else
          store.turnin[tonumber(qid)] = row
        end
      end
    elseif tag == "o" then
      local qid, k, e, ui, x, y = body:match("^(%d+):(%w+):(%d+):(%d+):(%-?[%d.]+):(%-?[%d.]+)$")
      if qid then
        local key = objKey(tonumber(qid), k, tonumber(e), tonumber(ui), tonumber(x), tonumber(y))
        store.obj[key] = { q = tonumber(qid), k = k, e = tonumber(e), ui = tonumber(ui), x = tonumber(x), y = tonumber(y) }
      end
    elseif tag == "n" then
      local id, ui, x, y, n = body:match("^(%d+):(%d+):(%-?[%d.]+):(%-?[%d.]+):(%d+)$")
      if id then
        id = tonumber(id)
        store.npc[id] = store.npc[id] or {}
        store.npc[id][#store.npc[id] + 1] = { ui = tonumber(ui), x = tonumber(x), y = tonumber(y), n = tonumber(n) }
      end
    elseif tag == "u" then
      local id, level, title = body:match("^(%d+):(%d+):(.*)$")
      if id then
        store.unknown[tonumber(id)] = { title = title or "", level = tonumber(level) or 0, obj = "" }
      end
    elseif tag == "m" then
      local id, npc, level, reason = body:match("^(%d+):(%d+):(%d+):(.*)$")
      if id then
        store.notOffered[tonumber(id)] = { npc = tonumber(npc) or 0, level = tonumber(level) or 0, reason = reason or "not-offered" }
      end
    elseif tag == "x" then
      local k, ui, x, y = body:match("^(%w+):(%d+):(%-?[%d.]+):(%-?[%d.]+)$")
      if k then
        store.travel[#store.travel + 1] = { k = k, ui = tonumber(ui), x = tonumber(x), y = tonumber(y) }
      end
    end
  end
  return store
end

function Recorder.statusLine()
  local on = Recorder.enabled()
  local c = Recorder.counts()
  return string.format(
    "recorder %s  accept=%d turnin=%d obj=%d npc=%d unknown=%d travel=%d dropped=%d",
    on and "on" or "off",
    c.accept, c.turnin, c.obj, c.npc, c.unknown, c.travel, c.dropped
  )
end

function Recorder.setEnabled(on)
  local db = ns.accountDB or TrueLevelAccountDB
  if db then
    db.settings = db.settings or {}
    db.settings.recorder = on and true or false
  end
  if ns.Settings and ns.Settings.set then
    ns.Settings.set("recorder", on and true or false)
  end
end

-- Size estimate: one accept ~ 40 bytes in SV, one NPC sample ~ 35, export is denser.
function Recorder.estimateBytes(store)
  store = store or Recorder.store()
  local c = Recorder.counts(store)
  return c.accept * 48 + c.turnin * 48 + c.obj * 56 + c.npc * 40 + c.unknown * 80 + c.travel * 32 + 64
end

function Recorder.showExport()
  local s = Recorder.encode()
  if ns.print then
    ns.print(Recorder.statusLine())
    ns.print("Nothing is sent anywhere. Copy the string below, or pull WTF\\Account\\<ACCOUNT>\\SavedVariables\\TrueLevel.lua")
  end
  if not CreateFrame then
    if ns.print then
      ns.print(s)
    end
    return s
  end
  Recorder.showTextDialog("TrueLevel recorder export", s)
  return s
end

-- 0.17.36: one copy / paste dialog for every string TrueLevel shows or
-- takes (/tl export, /tl profile export and import). One frame, reused:
-- `title` heads it, `text` fills the box (highlighted for Ctrl+C when not
-- empty). With `action` ({ label, run = function(text), maxLetters }) a
-- second button passes the box's text to run; run returning true closes
-- the dialog.
function Recorder.showTextDialog(title, text, action)
  if not CreateFrame then
    return nil
  end
  if not Recorder._export then
    local f = CreateFrame("Frame", "TrueLevelExportFrame", UIParent, "BackdropTemplate")
    f:SetSize(520, 180)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    if f.SetBackdrop then
      f:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
      })
      f:SetBackdropColor(0.06, 0.06, 0.07, 0.96)
    end
    local titleText = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    titleText:SetPoint("TOPLEFT", 12, -10)
    local box = CreateFrame("EditBox", "TrueLevelExportBox", f, "InputBoxTemplate")
    box:SetPoint("TOPLEFT", 16, -36)
    box:SetPoint("BOTTOMRIGHT", -16, 40)
    box:SetAutoFocus(true)
    box:SetMultiLine(true)
    box:SetMaxLetters(0)
    box:SetScript("OnEscapePressed", function() f:Hide() end)
    local close = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    close:SetSize(80, 22)
    close:SetPoint("BOTTOMRIGHT", -12, 10)
    close:SetText("Close")
    close:SetScript("OnClick", function() f:Hide() end)
    local act = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    act:SetSize(80, 22)
    act:SetPoint("RIGHT", close, "LEFT", -8, 0)
    act:SetScript("OnClick", function()
      local run = Recorder._exportAction
      if run and run(box:GetText()) then
        f:Hide()
      end
    end)
    f:SetScript("OnMouseDown", function(self) self:StartMoving() end)
    f:SetScript("OnMouseUp", function(self) self:StopMovingOrSizing() end)
    f:SetMovable(true)
    f:EnableMouse(true)
    Recorder._export = f
    Recorder._exportBox = box
    Recorder._exportTitle = titleText
    Recorder._exportButton = act
  end
  Recorder._exportTitle:SetText(title or "TrueLevel")
  Recorder._exportAction = action and action.run or nil
  if action then
    Recorder._exportButton:SetText(action.label or "OK")
    Recorder._exportButton:Show()
  else
    Recorder._exportButton:Hide()
  end
  -- An import box (action.maxLetters) stops at the importer's own length
  -- cap; an export box has no limit (0).
  Recorder._exportBox:SetMaxLetters(action and action.maxLetters or 0)
  Recorder._exportBox:SetText(text or "")
  if text and text ~= "" then
    Recorder._exportBox:HighlightText()
  end
  Recorder._export:Show()
  return Recorder._export
end

return Recorder
