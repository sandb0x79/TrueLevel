--[[
  Seen NPC spots (feat/seen-npc-spots).

  Forever has moved some NPCs away from their classic spawn (Thomas, N4982,
  is about 20 yd from DB/Spawns.lua's 49.7, 44.4 in Stormwind). Talking to
  an NPC means standing within interact range of it, so where the player
  stands at that moment is where that NPC is on this server: close enough
  for the arrow. The same idea as the flight master spots of 0.17.54
  (Travel.noteSeenMaster), widened to every NPC the DB knows.

  Stored per account (an NPC stands in the same place for every character)
  as TrueLevelAccountDB.seenNpc[npcId] = { mapID, x, y, at }, on the zone
  map, percent. Written only on interaction events (Events.NPC_SPOT_EVENTS);
  read at plan time through QuestDB.npcSpawns / QuestDB.npcPoint, which
  apply the sanity radius below. Nothing here runs per frame.
]]

local ns = TrueLevel
local SeenSpots = {}
ns.SeenSpots = SeenSpots

-- At most this many NPCs are kept; the oldest (smallest `at`) goes first.
SeenSpots.CAP = 2000
-- A seen spot replaces a DB point only when it is on the same map and
-- within this many yards of it (QuestDB.npcSpawns). A route-walking NPC or
-- a bad position read cannot move a point across the zone.
SeenSpots.RADIUS = 300
-- A new reading this close (map percent) to the stored one only refreshes
-- `at`, so standing at the same NPC does not churn the plan caches.
local SAME_PCT = 0.2

local function store(create)
  local db = ns.accountDB or TrueLevelAccountDB
  if type(db) ~= "table" then
    return nil
  end
  if type(db.seenNpc) ~= "table" then
    if not create then
      return nil
    end
    db.seenNpc = {}
  end
  return db.seenNpc
end

local function validPct(v)
  return type(v) == "number" and v >= 0 and v <= 100
end

local function now()
  if type(time) == "function" then
    local ok, t = pcall(time)
    if ok and type(t) == "number" then
      return t
    end
  end
  return os.time()
end

-- True when the quest DB has spawn points for npcId: only those NPCs have
-- a point a seen spot could correct.
local function known(npcId)
  local N = ns._QD and ns._QD.N
  local row = type(npcId) == "number" and N and N[npcId]
  return type(row) == "table" and type(row[2]) == "table"
end

-- True when npcId gives an escort quest (DB/Escorts.lua, the quest's starter
-- row q[9]): an escort walks away from its spawn, so where it was talked to
-- says nothing about where it stands. Runs only on an interaction.
local function isEscortNpc(npcId)
  local Q = ns._QD and ns._QD.Q
  if type(ns.Escorts) ~= "table" or type(Q) ~= "table" then
    return false
  end
  for questId in pairs(ns.Escorts) do
    local starters = Q[questId] and Q[questId][9]
    if type(starters) == "table" then
      for i = 1, #starters do
        if starters[i] == npcId then
          return true
        end
      end
    end
  end
  return false
end

-- The stored spot for npcId, or nil when there is none or it is malformed.
function SeenSpots.get(npcId)
  local t = store(false)
  local rec = t and t[npcId]
  if type(rec) ~= "table" or type(rec.mapID) ~= "number" or not validPct(rec.x) or not validPct(rec.y) then
    return nil
  end
  return rec
end

-- Stores mapID, x, y (zone map, percent) as npcId's seen spot. Returns the
-- stored record, or nil when nothing was stored (unknown NPC, escort NPC,
-- bad read, or the client's 0,0 for an instance or phased space).
function SeenSpots.note(npcId, mapID, x, y, at)
  if not known(npcId) or type(mapID) ~= "number" or not validPct(x) or not validPct(y) then
    return nil
  end
  if x == 0 and y == 0 then
    return nil
  end
  if isEscortNpc(npcId) then
    return nil
  end
  local t = store(true)
  if not t then
    return nil
  end
  at = at or now()
  local old = t[npcId]
  if type(old) == "table" and old.mapID == mapID and type(old.x) == "number" and type(old.y) == "number"
    and math.abs(old.x - x) < SAME_PCT and math.abs(old.y - y) < SAME_PCT then
    old.at = at
    return old
  end
  if old == nil then
    SeenSpots.trim(t, SeenSpots.CAP - 1)
  end
  -- A fresh table on every move: QuestDB's memo is keyed on the record.
  local rec = { mapID = mapID, x = x, y = y, at = at }
  t[npcId] = rec
  return rec
end

-- Drops the oldest entries until at most `keep` remain. Runs only when a
-- new NPC is stored, never per frame.
function SeenSpots.trim(t, keep)
  local n = 0
  for _ in pairs(t) do
    n = n + 1
  end
  while n > keep do
    local oldest, oldestAt
    for id, rec in pairs(t) do
      local at = type(rec) == "table" and type(rec.at) == "number" and rec.at or -1
      if not oldest or at < oldestAt then
        oldest, oldestAt = id, at
      end
    end
    t[oldest] = nil
    n = n - 1
  end
end

-- An interaction event: the NPC whose window opened, read from the
-- "questnpc" and "npc" units only (never "target": a quest detail from an
-- item or a party share would file the player's target at the player's
-- feet). Compat.unitGUID returns nil for a secret value, so a hidden read
-- stores nothing. Returns the stored record or nil.
function SeenSpots.onInteract()
  local C = ns.Compat
  if not C or not C.unitNpcId then
    return nil
  end
  if (C.isGhost and C.isGhost()) or (C.onTaxi and C.onTaxi()) then
    return nil
  end
  local npcId = C.unitNpcId("questnpc") or C.unitNpcId("npc")
  if not npcId then
    return nil
  end
  local T = ns.Travel
  if not T or not T.playerZoneXY then
    return nil
  end
  local zone, x, y = T.playerZoneXY()
  return SeenSpots.note(npcId, zone, x, y)
end

return SeenSpots
