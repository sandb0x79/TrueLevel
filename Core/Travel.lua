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
-- feat/learn-flightpath: an unlearned master this close (yd) may start a
-- flight, because talking to it learns the node and opens the taxi map.
-- 150 yd is "in sight in the same town": Refuge Pointe's master stands a
-- few yards from the inn, and no two listed masters are this close.
Travel.LEARN_RADIUS = 150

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
-- Shared with SeenSpots.onInteract: the same zone-map read the flight
-- master spots use.
Travel.playerZoneXY = playerZoneXY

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
  -- A bind change settles any "Set hearth at X" reminder that was showing:
  -- it is not repeated for that inn, wherever the player actually bound.
  local hint = ns.lastResult and ns.lastResult.bindHint
  if hint and hint.inn then
    db.bindHandled = type(db.bindHandled) == "table" and db.bindHandled or {}
    db.bindHandled[Travel.key(hint.inn) or hint.inn] = true
  end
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
        if nodes[i].here then
          Travel.noteSeenMaster(db, key)
        end
      end
    end
  end
  return stored
end

-- A map percent is a number in 0..100.
function Travel.validPct(v)
  return type(v) == "number" and v >= 0 and v <= 100
end

-- 0.17.54: the taxi map opens only beside a flight master, so where the
-- player stands is where that master is on this server. Stored per
-- character (a faction sees its own masters) as seenTaxi[key] =
-- { mapID, x, y }; Travel.masterWhere prefers it over DB/FlightMasters.lua.
function Travel.noteSeenMaster(db, key)
  local zone, x, y = playerZoneXY()
  if not zone or not x or not y or not Travel.validPct(x) or not Travel.validPct(y) then
    return nil
  end
  db.seenTaxi = type(db.seenTaxi) == "table" and db.seenTaxi or {}
  db.seenTaxi[key] = { mapID = zone, x = x, y = y }
  return db.seenTaxi[key]
end

-- Where a DB/FlightMasters.lua row's master stands: the spot this
-- character saw (only when it is in the row's zone, so a bad read cannot
-- move a node across the map), else the table. Returns mapID, x, y.
function Travel.masterWhere(row, world)
  local seen = world and type(world.seenTaxi) == "table" and world.seenTaxi[Travel.key(row[1])]
  if type(seen) == "table" and seen.mapID == row[3] and Travel.validPct(seen.x) and Travel.validPct(seen.y) then
    return row[3], seen.x, seen.y
  end
  return row[3], row[4], row[5]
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
  if db and type(db.seenTaxi) == "table" then
    world.seenTaxi = db.seenTaxi
  end
  -- 0.11.0: on a taxi the window shows "In flight to X" and no new legs.
  world.onTaxi = ns.Compat and ns.Compat.onTaxi and ns.Compat.onTaxi() or false
  -- Only the node the player actually chose (TakeTaxiNode hook); without
  -- it the window says plain "In flight" rather than a guessed place.
  world.taxiDest = Travel.takenNode
  return world
end

-- 0.11.0 the node the last fly leg advised (session only).
Travel.flightDest = nil
-- The node name the player picked on the taxi map, set by the
-- TakeTaxiNode hook, cleared after landing.
Travel.takenNode = nil

-- Called by the TakeTaxiNode hook with the slot index clicked. 0.17.28:
-- TaxiNodeName(index) first, then the node whose `slot` is index. Never
-- list position: C_TaxiMap lists nodes in its own order, which named
-- Sentinel Hill on a Booty Bay to Stormwind flight. No name beats a wrong
-- one (the window then says plain "In flight"), and a new flight always
-- replaces the last one's node, even with nil.
function Travel.onTakeTaxi(index)
  Travel.takenNode = nil
  local C = ns.Compat
  local name = C and C.taxiNodeName and C.taxiNodeName(index)
  if name then
    Travel.takenNode = name
    return
  end
  local nodes = C and C.taxiNodes and C.taxiNodes()
  if type(nodes) ~= "table" then
    return
  end
  for i = 1, #nodes do
    if nodes[i].slot == index then
      Travel.takenNode = nodes[i].name
      return
    end
  end
end

-- After landing: forget the chosen node.
function Travel.landed()
  Travel.takenNode = nil
end

function Travel.noteFlight(result)
  local t = result and result.travel
  if t and t.kind == "taxi" and t.node then
    Travel.flightDest = t.node
  end
end

-- The step shown while flying: "In flight to Gadgetzan" (or "In flight"),
-- with the step that waits after landing as its text.
function Travel.inFlightStep(world, after)
  local node = world and world.taxiDest
  local where
  local rows = ns.TravelDB and ns.TravelDB.flightMasters
  if node and rows then
    for i = 1, #rows do
      local r = rows[i]
      if Travel.key(r[1]) == Travel.key(node) then
        local mapID, x, y = Travel.masterWhere(r, world)
        where = { mapID = mapID, x = x, y = y, npc = r[1] }
        break
      end
    end
  end
  return {
    id = "tl-inflight",
    kind = "taxi",
    title = node and ("In flight to " .. node) or "In flight",
    text = after and ("Then: " .. Travel.stepCaption(after)) or "",
    where = where,
    inFlight = true,
  }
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

-- 0.17.66 mountain passes. A run is measured as a straight line, which
-- crosses mountains no one can walk over: Ironforge to Menethil Harbor
-- looked like 1270 yd straight over the peaks, while the road goes east
-- into Loch Modan and north through the Dun Algaz tunnel. A pass joins two
-- sets of zones; a run from one side to the other is measured through its
-- `where` (approximate, coordsVerified = false like the docks). Only
-- known walls are listed; every other run stays a straight line.
-- Only flight and trainer decisions use these pass-aware runYards. Ranking
-- (Planner) and stepYards (Travel) still use the straight-line
-- Travel.distance, by design for now.
Travel.PASSES = {
  { name = "Dun Algaz", sideA = { [1426] = true, [1455] = true, [1432] = true }, sideB = { [1437] = true },
    where = { mapID = 1432, x = 24.0, y = 16.0, coordsVerified = false } },
}

local function zoneOf(mapID)
  local P = ns.Planner
  return P and P.zoneMapID and P.zoneMapID(mapID) or mapID
end

-- The pass a run from mapA to mapB must take, or nil.
function Travel.passBetween(mapA, mapB)
  local za, zb = zoneOf(mapA), zoneOf(mapB)
  for i = 1, #Travel.PASSES do
    local p = Travel.PASSES[i]
    if (p.sideA[za] and p.sideB[zb]) or (p.sideB[za] and p.sideA[zb]) then
      return p
    end
  end
  return nil
end

-- Road hints: text only, for a run between two zones that no straight line
-- describes. No coordinates on purpose: we have no verified gate spots, so
-- the arrow and the window say which road to take and nothing is aimed at.
-- Each row joins two sets of zones, both directions.
Travel.ROADS = {
  { sideA = { [1424] = true, [1416] = true }, sideB = { [1417] = true },
    text = "Take the road through Thoradin's Wall" },
}

-- The road hint for a run from fromMap to toMap, or nil (same zone, no row).
-- Zone-normalized so a subzone map counts as its zone. Pure table reads.
function Travel.roadHint(fromMap, toMap)
  if not fromMap or not toMap then
    return nil
  end
  local za, zb = zoneOf(fromMap), zoneOf(toMap)
  for i = 1, #Travel.ROADS do
    local r = Travel.ROADS[i]
    if (r.sideA[za] and r.sideB[zb]) or (r.sideB[za] and r.sideA[zb]) then
      return r.text
    end
  end
  return nil
end

-- Yards on foot: the straight line, or through the pass between the two
-- zones when one is listed. Nil when the distance is unknown.
function Travel.runYards(mapA, ax, ay, mapB, bx, by)
  local pass = mapA and mapB and Travel.passBetween(mapA, mapB)
  if pass then
    local w = pass.where
    local a = Travel.distance(mapA, ax, ay, w.mapID, w.x, w.y)
    local b = Travel.distance(w.mapID, w.x, w.y, mapB, bx, by)
    if a and b then
      return a + b
    end
  end
  return Travel.distance(mapA, ax, ay, mapB, bx, by)
end

-- 0.11.0 cross-continent legs -------------------------------------------
-- Boats and zeppelins between the continents (continent ids as in
-- DB/MapBounds.lua: 0 Eastern Kingdoms, 1 Kalimdor). `where` is the dock on
-- the departure side, so the arrow can point at it. Dock coords are from
-- the Classic maps and are not yet checked on Forever (coordsVerified).
Travel.CROSSINGS = {
  { faction = "Alliance", from = 1, to = 0, text = "Boat from Theramore to Menethil Harbor",
    where = { mapID = 1445, map = "Dustwallow Marsh", x = 71.6, y = 56.4, npc = "Theramore docks", coordsVerified = false } },
  { faction = "Alliance", from = 0, to = 1, text = "Boat from Menethil Harbor to Theramore",
    where = { mapID = 1437, map = "Wetlands", x = 4.9, y = 63.4, npc = "Menethil Harbor docks", coordsVerified = false } },
  { faction = "Alliance", from = 1, to = 0, text = "Boat from Auberdine to Menethil Harbor",
    where = { mapID = 1439, map = "Darkshore", x = 32.4, y = 43.8, npc = "Auberdine docks", coordsVerified = false } },
  { faction = nil, from = 1, to = 0, text = "Boat from Ratchet to Booty Bay",
    where = { mapID = 1413, map = "The Barrens", x = 63.7, y = 38.6, npc = "Ratchet docks", coordsVerified = false } },
  { faction = nil, from = 0, to = 1, text = "Boat from Booty Bay to Ratchet",
    where = { mapID = 1434, map = "Stranglethorn Vale", x = 25.8, y = 73.1, npc = "Booty Bay docks", coordsVerified = false } },
  { faction = "Horde", from = 1, to = 0, text = "Zeppelin from Orgrimmar to Undercity or Grom'gol",
    where = { mapID = 1411, map = "Durotar", x = 50.8, y = 13.8, npc = "Orgrimmar zeppelin tower", coordsVerified = false } },
  { faction = "Horde", from = 0, to = 1, text = "Zeppelin from Undercity to Orgrimmar",
    where = { mapID = 1420, map = "Tirisfal Glades", x = 60.7, y = 58.8, npc = "Undercity zeppelin tower", coordsVerified = false } },
  { faction = "Horde", from = 0, to = 1, text = "Zeppelin from Grom'gol to Orgrimmar",
    where = { mapID = 1434, map = "Stranglethorn Vale", x = 31.6, y = 29.2, npc = "Grom'gol zeppelin tower", coordsVerified = false } },
}

-- The crossing for a trip from `fromMap` to the step's map, or nil when
-- both sit on one continent (or either is unknown). A guide step may carry
-- its own `travel` hint, which wins over the table. A dock in the player's
-- own zone wins over the faction's first listed crossing.
-- Returns { continent, hint, caption, where }; caption is
-- "<Continent>: <hint>", the text shown instead of yards.
function Travel.crossing(fromMap, step, faction, world)
  local toMap = step and step.where and step.where.mapID
  local U = ns.Util
  if not U or not U.crossContinent(fromMap, toMap) then
    return nil
  end
  local fromC, toC = U.continentOf(fromMap), U.continentOf(toMap)
  -- In a dock zone, that dock; otherwise the faction-matching dock nearest
  -- the player (same continent), falling back to the first listed.
  local pick, inZone, nearest, nearestYards
  for i = 1, #Travel.CROSSINGS do
    local c = Travel.CROSSINGS[i]
    if c.from == fromC and c.to == toC and (not c.faction or not faction or c.faction == faction) then
      pick = pick or c
      if not inZone and c.where.mapID == fromMap then
        inZone = c
      end
      local here = world and world.x and world.y and Travel.distance(fromMap, world.x, world.y, c.where.mapID, c.where.x, c.where.y)
      if here and (not nearestYards or here < nearestYards) then
        nearest, nearestYards = c, here
      end
    end
  end
  pick = inZone or nearest or pick
  -- No dock row and not Kalimdor or the Eastern Kingdoms: nothing to show.
  if not pick and toC ~= 0 and toC ~= 1 then
    return nil
  end
  local name = U.continentName(toMap) or "Other continent"
  local hint = step.travel or (pick and pick.text) or ("Travel to " .. name)
  local caption = name .. ": " .. hint
  if pick and pick.where and pick.where.coordsVerified == false then
    caption = caption .. " (dock location approximate)"
  end
  return {
    continent = name,
    hint = hint,
    caption = caption,
    where = pick and pick.where or nil,
  }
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
      local mapID, x, y = Travel.masterWhere(r, world)
      out[#out + 1] = { name = r[1], mapID = mapID, x = x, y = y }
    end
  end
  return out
end

-- feat/learn-flightpath: the nearest listed master of the player's
-- faction that this character has NOT learned, within LEARN_RADIUS yd, as
-- a knownNodes-style entry with learn = true; else nil. Talking to an
-- Alliance (or Horde) master learns its node for free, so it can start a
-- flight, but it is never a landing node. The row scan is cached on the
-- world snapshot per position, so the planner's many flightPlan calls in
-- one re-plan scan the table once; "not known" is read fresh every call,
-- so a node captured on TAXIMAP_OPENED stops counting at once.
function Travel.learnableNode(world)
  local rows = ns.TravelDB and ns.TravelDB.flightMasters
  local code = world and FACTION_CODE[world.faction or ""]
  if not rows or not code or not world.mapID or not world.x or not world.y then
    return nil
  end
  local c = world._learnNear
  if not c or c.mapID ~= world.mapID or c.x ~= world.x or c.y ~= world.y then
    -- Every own-faction row within the radius, nearest first.
    local near = {}
    for i = 1, #rows do
      local r = rows[i]
      if r[2] == code then
        local mapID, x, y = Travel.masterWhere(r, world)
        local d = Travel.distance(world.mapID, world.x, world.y, mapID, x, y)
        if d and d <= Travel.LEARN_RADIUS then
          near[#near + 1] = { name = r[1], mapID = mapID, x = x, y = y, yards = d, learn = true }
        end
      end
    end
    table.sort(near, function(a, b)
      return a.yards < b.yards
    end)
    c = { mapID = world.mapID, x = world.x, y = world.y, near = near }
    world._learnNear = c
  end
  local known = type(world.knownTaxi) == "table" and world.knownTaxi or {}
  for i = 1, #c.near do
    local n = c.near[i]
    if not known[Travel.key(n.name)] then
      return n
    end
  end
  return nil
end

-- Fly plan for a step in another zone, or nil when flying is not clearly
-- faster than running (or not possible with the known nodes).
-- The origin may be an unlearned master beside the player
-- (Travel.learnableNode); the landing node is always a known one.
-- Returns { node, origin, seconds, runSeconds, learn }; learn is true
-- when the origin still has to be learned.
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
  local origins = nodes
  local learnable = Travel.learnableNode(world)
  if learnable then
    origins = { learnable }
    for i = 1, #nodes do
      origins[#origins + 1] = nodes[i]
    end
  end
  if #origins < 2 then
    return nil
  end
  local runYards = Travel.runYards(world.mapID, world.x, world.y, dest.mapID, dest.x, dest.y)
  if not runYards then
    return nil
  end
  local origin, toOrigin
  for i = 1, #origins do
    local d = Travel.runYards(world.mapID, world.x, world.y, origins[i].mapID, origins[i].x, origins[i].y)
    if d and (not toOrigin or d < toOrigin) then
      origin, toOrigin = origins[i], d
    end
  end
  if not origin then
    return nil
  end
  -- Landing nodes come from the known list only: you cannot fly to a node
  -- you have not learned.
  local target, fromTarget
  for i = 1, #nodes do
    local n = nodes[i]
    if n ~= origin then
      local d = Travel.runYards(n.mapID, n.x, n.y, dest.mapID, dest.x, dest.y)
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
  return {
    node = target.name,
    origin = origin.name,
    learn = origin.learn or nil,
    seconds = seconds,
    runSeconds = runSeconds,
    originWhere = { mapID = origin.mapID, x = origin.x, y = origin.y },
    nodeWhere = { mapID = target.mapID, x = target.x, y = target.y },
  }
end

-- 0.17.66 the stretches of a trip to `step` walked on foot: player to the
-- step, or, when a flight is advised, player to the origin master and the
-- landing node to the step. Each is { a, b } with mapID/x/y points. A
-- flight leg is not walked, so nothing can be visited on it.
function Travel.walkSegments(world, step)
  local dest = step and step.where
  if not world or not world.mapID or not world.x or not dest or not dest.mapID or not dest.x then
    return {}
  end
  local me = { mapID = world.mapID, x = world.x, y = world.y }
  local plan = Travel.flightPlan(world, step)
  if plan then
    return { { me, plan.originWhere }, { plan.nodeWhere, dest } }
  end
  return { { me, dest } }
end

-- Extra yards on foot to call at `p` along the cheapest of `segs`, or nil
-- when no stretch can be measured to it (another continent, no segments).
function Travel.detour(segs, p)
  local best
  for i = 1, #(segs or {}) do
    local a, b = segs[i][1], segs[i][2]
    local ap = Travel.runYards(a.mapID, a.x, a.y, p.mapID, p.x, p.y)
    local pb = Travel.runYards(p.mapID, p.x, p.y, b.mapID, b.x, b.y)
    local ab = Travel.runYards(a.mapID, a.x, a.y, b.mapID, b.x, b.y)
    if ap and pb and ab then
      local d = math.max(0, ap + pb - ab)
      if not best or d < best then
        best = d
      end
    end
  end
  return best
end

-- Set-hearth reminder ------------------------------------------------

Travel.BIND_NEAR_YARDS = 400 -- "at or passing" the innkeeper
Travel.BIND_HUB_YARDS = 500 -- quest work this close to the inn is "at the hub"
Travel.BIND_MIN_WORK = 2

local function workKind(kind)
  return kind == "accept" or kind == "complete" or kind == "turnin" or kind == "use" or kind == "buy"
end

-- Accepts and turn-ins: the stops that bring you back to a hub.
local function npcKind(kind)
  return kind == "accept" or kind == "turnin"
end

-- May a player of `faction` bind at this DB/Inns.lua innkeeper row?
-- Row field 4 is the side: "A" Alliance, "H" Horde, "N" or nil both.
-- A nil faction (unreadable) means both: no side is guessed.
function Travel.innSideOk(row, faction)
  local side = row and row[4]
  if side == "A" then
    return faction == nil or faction == "Alliance"
  elseif side == "H" then
    return faction == nil or faction == "Horde"
  end
  return true
end

-- Upcoming work around an inn spot. near/total: every work step in the
-- zone and those within BIND_HUB_YARDS of the inn. npcNear: accepts and
-- turn-ins at the hub. rival: the most accepts and turn-ins gathered
-- around any one other spot in the zone (outside the hub), so the inn
-- can be compared with the zone's other quest hubs.
local function hubCounts(P, cands, world, where)
  local total, near, npcNear = 0, 0, 0
  local away = {}
  for j = 1, #(cands or {}) do
    local st = cands[j].step or cands[j]
    if workKind(st.kind) and not (P.isDeferred and P.isDeferred(st, world))
      and not (P.isGrey and P.isGrey(st, world)) then
      total = total + 1
      local atHub = P.stepYards(st, world, where) <= Travel.BIND_HUB_YARDS
      if atHub then
        near = near + 1
      end
      if npcKind(st.kind) then
        if atHub then
          npcNear = npcNear + 1
        elseif st.where and st.where.x then
          away[#away + 1] = st
        end
      end
    end
  end
  local rival = 0
  for a = 1, #away do
    local around = 0
    for b = 1, #away do
      if P.stepYards(away[b], world, away[a].where) <= Travel.BIND_HUB_YARDS then
        around = around + 1
      end
    end
    if around > rival then
      rival = around
    end
  end
  return near, total, npcNear, rival
end

-- "Set hearth at <inn> (talk to <innkeeper>)" when the player stands at
-- or passes a listed innkeeper of their side in the focus zone, that inn
-- is the zone's quest hub, and the bind is elsewhere or unknown. The inn
-- is the hub when either rule holds:
--   all work: at least half of the zone's upcoming work steps (kills
--     included) sit within BIND_HUB_YARDS of the inn;
--   quest givers: at least as many of the zone's upcoming accepts and
--     turn-ins sit at the inn as around any other one spot in the zone.
--     A big zone spreads its kills (Stranglethorn), so the first rule
--     misses the hub where the quest givers are (Booty Bay); a majority
--     of accepts and turn-ins misses it too while the north camps still
--     hold a share (7 of 15 at Booty Bay with the Rebel Camp ahead, 7
--     around the Rebel Camp), so the rule asks for the busiest hub, not
--     half of them. A tie counts: the bind it replaces is in another
--     zone, so any busiest in-zone inn beats it.
-- Both rules want at least BIND_MIN_WORK steps at the hub. Nil when bound
-- in that zone, when the inn was skipped or marked done, or when a bind
-- change already settled it.
-- Returns { inn, step } or nil.
function Travel.bindSuggestion(world, progress, cands, focus)
  local P = ns.Planner
  local inns = ns.TravelDB and ns.TravelDB.inns
  local keepers = ns.TravelDB and ns.TravelDB.innkeepers
  if not world or not P or not inns or not keepers or not world.x then
    return nil
  end
  local here = P.zoneMapID and P.zoneMapID(world.mapID) or world.mapID
  if not here or here ~= focus or P.zoneIsSkipped(here) then
    return nil
  end
  if world.bindMapID and world.bindMapID == here then
    return nil
  end
  local db = charDB()
  local handled = db and type(db.bindHandled) == "table" and db.bindHandled or {}
  local names = {}
  for name in pairs(keepers) do
    names[#names + 1] = name
  end
  table.sort(names)
  for i = 1, #names do
    local name = names[i]
    local k = keepers[name]
    local key = Travel.key(name)
    local id = "tl-bind-" .. tostring(key)
    local skipped = ns.Engine.stepDismissed(progress, id)
    if inns[name] == here and not handled[key] and not skipped and world.bindZone ~= name
      and Travel.innSideOk(k, world.faction) then
      local where = { mapID = here, x = k[2], y = k[3], map = name, npc = k[1] }
      if P.stepYards({ where = where }, world) <= Travel.BIND_NEAR_YARDS then
        local near, total, npcNear, rival = hubCounts(P, cands, world, where)
        local allWork = near >= Travel.BIND_MIN_WORK and near * 2 >= total
        local givers = npcNear >= Travel.BIND_MIN_WORK and npcNear >= rival
        if allWork or givers then
          return {
            inn = name,
            work = near,
            step = {
              id = id,
              kind = "bind",
              title = "Set hearth at " .. name,
              text = "Set hearth at " .. name .. " (talk to " .. k[1] .. ")",
              optional = true,
              where = where,
            },
          }
        end
      end
    end
  end
  return nil
end

-- Legs ---------------------------------------------------------------

-- "Turn in The Orc Report", "Do Kill Murlocs", "Go to Lakeshire".
function Travel.stepCaption(step)
  if not step then
    return ""
  end
  if step.legCaption then
    return step.legCaption
  end
  local title = ns.Util and ns.Util.stepTitle and ns.Util.stepTitle(step) or step.title or ""
  local verb = ns.Util and ns.Util.kindVerb and ns.Util.kindVerb(step.kind) or nil
  if verb and verb ~= "" and title ~= "" then
    return verb .. " " .. title
  end
  return title ~= "" and title or (verb or "")
end

-- The first leg of a fly advice: "Walk to flight master Darkshire", or
-- for an origin still to be learned "Talk to the flight master (learn
-- Refuge Pointe)". DB/FlightMasters.lua has no NPC names, so the master
-- is not named.
function Travel.originText(advice)
  local origin = tostring(advice and advice.origin)
  if advice and advice.learn then
    return "Talk to the flight master (learn " .. origin .. ")"
  end
  return "Walk to flight master " .. origin
end

-- Ordered legs for a travel advice: each { kind, text, where }.
-- taxi:   walk to the origin master > fly to the landing node > the step
-- hearth: hearth to the bind > the step
function Travel.legs(advice, step)
  if not advice then
    return nil
  end
  local legs = {}
  if advice.kind == "taxi" then
    legs[#legs + 1] = {
      kind = "walk",
      text = Travel.originText(advice),
      where = advice.originWhere,
    }
    legs[#legs + 1] = {
      kind = "fly",
      text = "Fly to " .. tostring(advice.node),
      where = advice.nodeWhere,
    }
  elseif advice.kind == "hearth" then
    legs[#legs + 1] = { kind = "hearth", text = "Hearth to " .. tostring(advice.bind or "your bind") }
  else
    return nil
  end
  if step then
    local cap = Travel.stepCaption(step)
    if advice.kind == "taxi" then
      -- 0.11.0: after landing you run to the target.
      local w = step.where
      local place = (w and w.npc) or (ns.Util and ns.Util.stepTitle and ns.Util.stepTitle(step)) or ""
      cap = place ~= "" and ("Run to " .. place) or cap
    end
    if cap ~= "" then
      legs[#legs + 1] = { kind = "step", text = cap, where = step.where }
    end
  end
  return legs
end

-- " (about N min vs M min running)" for a fly plan.
function Travel.timeSuffix(advice)
  if not advice or not advice.seconds or not advice.runSeconds then
    return ""
  end
  return string.format(" (about %d min vs %d min running)",
    math.max(1, math.floor(advice.seconds / 60 + 0.5)),
    math.floor(advice.runSeconds / 60 + 0.5))
end

-- One line for the step window: "Walk to ... > Fly to ... > Turn in X".
function Travel.legCaption(legs)
  if type(legs) ~= "table" or #legs == 0 then
    return nil
  end
  local bits = {}
  for i = 1, #legs do
    bits[#bits + 1] = legs[i].text
  end
  return table.concat(bits, " > ")
end

-- The step the arrow should aim at. A chosen fly leg points at the origin
-- flight master, not the quest target; anything else keeps the step.
-- Hearth (and the "ready in Ns" hint) keep the step's target but carry a
-- travelCaption the arrow shows even with objective text off, because
-- many players hide the step window.
function Travel.arrowStep(result, world)
  local step = result and result.current
  local t = result and result.travel
  if step and t and (t.kind == "hearth" or t.kind == "hearthwait") then
    local copy = {}
    for k, v in pairs(step) do
      copy[k] = v
    end
    if t.kind == "hearth" then
      local yards = t.runYards
      if not yards and ns.Planner and ns.Planner.stepYards and world then
        yards = ns.Planner.stepYards(step, world)
      end
      copy.travelCaption = "Hearth to " .. tostring(t.bind or "your bind")
        .. (yards and yards < 4000 and string.format(" (%d yd run)", math.floor(yards + 0.5)) or "")
    else
      copy.travelCaption = t.text
    end
    return copy
  end
  -- 0.11.0: another continent never shows yards. Aim at the dock on this
  -- side when one is listed, and caption "<Continent>: <hint>".
  local cross = step and world and Travel.crossing(world.mapID, step, world.faction, world)
  if cross then
    local copy = {}
    for k, v in pairs(step) do
      copy[k] = v
    end
    -- fix/note-quest: like the 0.17.66 fly caption, the crossing caption
    -- ends with the step the trip serves ("Kalimdor: Boat from Booty Bay
    -- to Ratchet > Turn in ... and that note you found").
    local why = Travel.stepCaption(step)
    copy.travelCaption = cross.caption .. (why ~= "" and (" > " .. why) or "")
    copy.crossContinent = cross.continent
    if cross.where then
      copy.where = cross.where
    end
    return copy
  end
  if not step or not t or t.kind ~= "taxi" or not t.originWhere or not t.originWhere.x then
    return step
  end
  local w = t.originWhere
  -- 0.17.66: the caption ends with the step the flight serves. "Fly to
  -- Ironforge" alone left Bram guessing (it was for a Wetlands turn-in,
  -- while he thought the step was in Goldshire).
  local why = Travel.stepCaption(step)
  return {
    travelCaption = Travel.originText(t) .. " > Fly to " .. tostring(t.node)
      .. (why ~= "" and (" > " .. why) or ""),
    id = (step.id or "step") .. "@flight",
    kind = "taxi",
    title = "Flight master " .. tostring(t.origin),
    text = "Fly to " .. tostring(t.node),
    where = {
      mapID = w.mapID,
      x = w.x,
      y = w.y,
      map = ns.Compat and ns.Compat.mapName and ns.Compat.mapName(w.mapID) or nil,
      npc = "Flight master " .. tostring(t.origin),
    },
  }
end

-- Index into a Compat.taxiNodes() list of the node named like `node`
-- (Travel.key match), or nil.
function Travel.matchNode(nodes, node)
  local want = Travel.key(node)
  if not want or type(nodes) ~= "table" then
    return nil
  end
  for i = 1, #nodes do
    if Travel.key(nodes[i].name) == want then
      return i
    end
  end
  return nil
end
