--[[
  Hearthstone and flight-path knowledge for the planner.

  Bind: GetBindLocation() names the inn's area ("Theramore Isle"). The
  static table in DB/Inns.lua turns that into a zone mapID; an inn it does
  not list is learned when you bind (HEARTHSTONE_BOUND) or when you stand
  in the bind area, and stored per character with the bind coords.

  Flights: TAXIMAP_OPENED reads the nodes this character can fly to
  (TaxiNodeGetType REACHABLE or CURRENT) and stores their names per
  character. Only nodes that are both known and listed in
  DB/FlightMasters.lua are ever used: an unknown or unlisted node has no
  position, so it is never suggested.

  Flight time is an estimate, not a route: walk to the nearest known
  master, a fixed overhead, the straight line between masters times a
  route factor at flight speed, then the walk from the far master.
]]

local ns = TrueLevel
local Travel = {}
ns.Travel = Travel

Travel.RUN_SPEED = 7 -- yd/s on foot, same as Planner.RUN_SPEED
Travel.FLIGHT_SPEED = 32 -- yd/s, classic taxi gryphon / wyvern
Travel.ROUTE_FACTOR = 1.3 -- flight paths bend around terrain
Travel.FLIGHT_OVERHEAD = 30 -- s: talk to the master, take off, land
Travel.FLY_MARGIN = 0.75 -- a flight must take at most 75% of the run
Travel.FLY_MIN_SAVING = 60 -- s: and save at least a minute
Travel.HEARTH_SECONDS = 25 -- s: 10 s cast plus the loading screen

local FACTION_CODE = { Alliance = "A", Horde = "H" }

local function charDB()
  return ns.charDB or TrueLevelCharDB
end

-- "Theramore, Dustwallow Marsh" -> "theramore". Case and the zone suffix
-- vary by client; the town part is what identifies the node.
function Travel.key(name)
  local C = ns.Compat
  if C and C.safeString then
    name = C.safeString(name)
  end
  if type(name) ~= "string" then
    return nil
  end
  local town = name:match("^([^,]+)") or name
  town = town:gsub("^%s+", ""):gsub("%s+$", ""):lower()
  if town == "" then
    return nil
  end
  return town
end

-- Bind ---------------------------------------------------------------

-- Zone mapID for an inn bind name: static table first, then this
-- character's learned bind. Returns mapID, x, y (x/y only when learned).
function Travel.innMapID(name)
  if not name then
    return nil
  end
  local db = charDB()
  local learned = db and type(db.bind) == "table" and db.bind or nil
  if learned and learned.name == name and learned.mapID then
    return learned.mapID, learned.x, learned.y
  end
  local inns = ns.TravelDB and ns.TravelDB.inns
  if inns and inns[name] then
    return inns[name], nil, nil
  end
  return nil
end

local function playerZoneXY()
  local C = ns.Compat
  if not C or not C.bestMapForPlayer then
    return nil
  end
  local best = C.bestMapForPlayer()
  local zone = best
  if ns.Planner and ns.Planner.zoneMapID then
    zone = ns.Planner.zoneMapID(best) or best
  end
  local x, y
  if zone and C.playerMapXY then
    x, y = C.playerMapXY(zone)
    if x and y and ns.Util and ns.Util.toPercent then
      x, y = ns.Util.toPercent(x, y)
    end
  end
  return zone, x, y
end

-- HEARTHSTONE_BOUND: store the zone (and coords) you stand in, per
-- character. Returns the stored entry or nil.
function Travel.onBound()
  local db = charDB()
  local C = ns.Compat
  if not db or not C or not C.bindZone then
    return nil
  end
  local name = C.bindZone()
  if not name or name == "" then
    return nil
  end
  local zone, x, y = playerZoneXY()
  if not zone then
    return nil
  end
  db.bind = { name = name, mapID = zone, x = x, y = y }
  return db.bind
end

-- Passive learn for clients without HEARTHSTONE_BOUND: standing in the
-- bind area (subzone text equals the bind name) records it once.
function Travel.learnBindHere()
  local db = charDB()
  local C = ns.Compat
  if not db or not C or not C.bindZone or not C.safeString or not GetSubZoneText then
    return nil
  end
  local name = C.safeString(C.bindZone())
  if not name or name == "" then
    return nil
  end
  if type(db.bind) == "table" and db.bind.name == name then
    return nil
  end
  if C.safeString(GetSubZoneText()) ~= name then
    return nil
  end
  return Travel.onBound()
end

-- Flights ------------------------------------------------------------

-- TAXIMAP_OPENED: record every node this character can fly to.
-- Compat.taxiNodes reads C_TaxiMap or the classic globals; without a
-- known/unknown split it returns nil and nothing is stored rather than
-- guessing. Returns the number of nodes recorded.
function Travel.captureTaxi()
  local db = charDB()
  local C = ns.Compat
  local nodes = db and C and C.taxiNodes and C.taxiNodes()
  if not nodes then
    return 0
  end
  db.knownTaxi = type(db.knownTaxi) == "table" and db.knownTaxi or {}
  local stored = 0
  for i = 1, #nodes do
    if nodes[i].known then
      local key = Travel.key(nodes[i].name)
      if key then
        db.knownTaxi[key] = true
        stored = stored + 1
      end
    end
  end
  return stored
end

-- Snapshot hook: bind zone/coords and the known-node set.
function Travel.fillWorld(world)
  if not world then
    return world
  end
  if world.bindZone then
    Travel.learnBindHere()
    local m, x, y = Travel.innMapID(world.bindZone)
    world.bindMapID = m
    world.bindX, world.bindY = x, y
  end
  local db = charDB()
  if db and type(db.knownTaxi) == "table" then
    world.knownTaxi = db.knownTaxi
  end
  return world
end

local function continent(mapID)
  local B = ns._QD and ns._QD.B
  local row = B and mapID and B[mapID]
  return row and row[1] or nil
end

-- World yards between two map points, nil across continents.
function Travel.distance(mapA, ax, ay, mapB, bx, by)
  if not mapA or not mapB or not ax or not bx then
    return nil
  end
  local ca, cb = continent(mapA), continent(mapB)
  if ca and cb and ca ~= cb then
    return nil
  end
  if ns.Compat and ns.Compat.worldDistance then
    return ns.Compat.worldDistance(mapA, ax, ay, mapB, bx, by)
  end
  return nil
end

-- Listed flight masters this character knows, for its faction.
function Travel.knownNodes(world)
  local out = {}
  local known = world and world.knownTaxi
  local rows = ns.TravelDB and ns.TravelDB.flightMasters
  local code = world and FACTION_CODE[world.faction or ""]
  if type(known) ~= "table" or not rows or not code then
    return out
  end
  for i = 1, #rows do
    local r = rows[i]
    if r[2] == code and known[Travel.key(r[1])] then
      out[#out + 1] = { name = r[1], mapID = r[3], x = r[4], y = r[5] }
    end
  end
  return out
end

-- Fly plan for a step in another zone, or nil when flying is not clearly
-- faster than running (or not possible with the known nodes).
-- Returns { node, origin, seconds, runSeconds }.
function Travel.flightPlan(world, destStep)
  local dest = destStep and destStep.where
  if not world or not world.mapID or not world.x or not dest or not dest.mapID or not dest.x then
    return nil
  end
  local here = world.mapID
  if ns.Planner and ns.Planner.zoneMapID then
    here = ns.Planner.zoneMapID(world.mapID) or world.mapID
  end
  if dest.mapID == here then
    return nil
  end
  local nodes = Travel.knownNodes(world)
  if #nodes < 2 then
    return nil
  end
  local runYards = Travel.distance(world.mapID, world.x, world.y, dest.mapID, dest.x, dest.y)
  if not runYards then
    return nil
  end
  local origin, toOrigin
  for i = 1, #nodes do
    local d = Travel.distance(world.mapID, world.x, world.y, nodes[i].mapID, nodes[i].x, nodes[i].y)
    if d and (not toOrigin or d < toOrigin) then
      origin, toOrigin = nodes[i], d
    end
  end
  if not origin then
    return nil
  end
  local target, fromTarget
  for i = 1, #nodes do
    local n = nodes[i]
    if n ~= origin then
      local d = Travel.distance(n.mapID, n.x, n.y, dest.mapID, dest.x, dest.y)
      if d and (not fromTarget or d < fromTarget) then
        target, fromTarget = n, d
      end
    end
  end
  if not target then
    return nil
  end
  local air = Travel.distance(origin.mapID, origin.x, origin.y, target.mapID, target.x, target.y)
  if not air then
    return nil
  end
  local seconds = (toOrigin + fromTarget) / Travel.RUN_SPEED
    + Travel.FLIGHT_OVERHEAD
    + air * Travel.ROUTE_FACTOR / Travel.FLIGHT_SPEED
  local runSeconds = runYards / Travel.RUN_SPEED
  if seconds > runSeconds * Travel.FLY_MARGIN or runSeconds - seconds < Travel.FLY_MIN_SAVING then
    return nil
  end
  return { node = target.name, origin = origin.name, seconds = seconds, runSeconds = runSeconds }
end
