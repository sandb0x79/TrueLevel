local ns = TrueLevel
local Util = {}
ns.Util = Util

-- 0.16.2: per-resolve memo. Engine.resolve opens a scope; while it is open
-- Util.memo(name) returns a table that lives until the resolve ends, so a
-- helper can remember answers that cannot change inside one re-plan (the
-- world snapshot and the DB are fixed for its duration). Outside a resolve
-- Util.memo returns nil and every helper computes fresh.
local memoScope = nil
local memoStack = {}

function Util.beginMemoScope()
  memoStack[#memoStack + 1] = memoScope or false
  memoScope = {}
end

function Util.endMemoScope()
  local prev = memoStack[#memoStack]
  memoStack[#memoStack] = nil
  memoScope = prev or nil
end

function Util.memo(name)
  local scope = memoScope
  if not scope then
    return nil
  end
  local t = scope[name]
  if not t then
    t = {}
    scope[name] = t
  end
  return t
end

-- 0.16.7: the sliced re-plan (Core/Replan.lua) runs a resolve in a
-- coroutine across several frames. Its memo scopes belong to that
-- coroutine only: the driver swaps them in on each resume and out on each
-- yield, so the arrow tick and every other caller between slices see no
-- memo. A state is { scope = table or nil, stack = list }. Returns the
-- state that was installed before.
function Util.swapMemoState(state)
  local old = { scope = memoScope, stack = memoStack }
  memoScope = state and state.scope or nil
  memoStack = state and state.stack or {}
  return old
end

-- The slice in progress, set by the driver only while it resumes the
-- coroutine: { co = thread, clock = fn (ms), deadline = ms, count = n,
-- yields = n }. nil means "not sliced": maybeYield does nothing.
local slice = nil

-- Weighted calls between two clock reads. A loop with a heavy body passes
-- a larger weight so the clock is read more often.
Util.YIELD_EVERY = 8

function Util.setSlice(s)
  slice = s
end

-- True only inside the sliced coroutine while the driver is resuming it.
function Util.inSlice()
  return slice ~= nil and coroutine.running() == slice.co
end

-- A safe point for the sliced re-plan. Call it only from plain Lua loops:
-- Lua 5.1 cannot yield across pcall, a table.sort comparator, a gsub
-- callback or a metamethod, so never from code those can reach. Outside
-- the sliced coroutine (slash commands, /tl perf, tests) it returns at once.
-- coroutine.yield is looked up on each call (not cached in a local) so a
-- test can stand in for it.
function Util.maybeYield(weight)
  local s = slice
  if not s then
    return
  end
  s.count = s.count + (weight or 1)
  if s.count < Util.YIELD_EVERY then
    return
  end
  s.count = 0
  if coroutine.running() ~= s.co then
    return
  end
  if s.clock() >= s.deadline then
    s.yields = s.yields + 1
    coroutine.yield()
  end
end

function Util.copy(src)
  local dst = {}
  if not src then
    return dst
  end
  for k, v in pairs(src) do
    dst[k] = v
  end
  return dst
end

function Util.trim(s)
  return (tostring(s):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- 0.17.34 fix/skill-objectives: an objective's count as shown, have, need
-- (need nil when the objective has no count). The `finished` flag is the
-- truth: Forever reports "Raise your first aid skill to 20" as 1/1 while it
-- is still unfinished, so an unfinished objective never shows its count as
-- met (have is held at need - 1).
function Util.objectiveCounts(o)
  if type(o) ~= "table" then
    return 0, nil
  end
  local need = tonumber(o.numRequired)
  local have = tonumber(o.numFulfilled) or 0
  if not need or need <= 0 then
    return have, nil
  end
  if not o.finished and have >= need then
    have = need - 1
  end
  return have, need
end

function Util.startsWith(s, prefix)
  return string.sub(s, 1, #prefix) == prefix
end

function Util.keys(t)
  local list = {}
  for k in pairs(t or {}) do
    list[#list + 1] = k
  end
  return list
end

-- Guide coordinates are stored as 0-100 map percents. Live C_Map positions
-- often arrive as 0-1. Normalize both to 0-100.
function Util.toPercent(x, y)
  if not x or not y then
    return nil, nil
  end
  if x <= 1 and y <= 1 then
    return x * 100, y * 100
  end
  return x, y
end

-- 0.11.0: continent of a uiMapID from DB/MapBounds.lua (0 = Eastern
-- Kingdoms, 1 = Kalimdor), or nil when the map is not listed.
Util.CONTINENT_NAMES = { [0] = "Eastern Kingdoms", [1] = "Kalimdor" }

function Util.continentOf(mapID)
  local B = ns._QD and ns._QD.B
  local row = B and mapID and B[mapID]
  return row and row[1] or nil
end

function Util.continentName(mapID)
  local c = Util.continentOf(mapID)
  return c and Util.CONTINENT_NAMES[c] or nil
end

-- True only when both maps are known and sit on different continents.
function Util.crossContinent(mapA, mapB)
  local a, b = Util.continentOf(mapA), Util.continentOf(mapB)
  return a ~= nil and b ~= nil and a ~= b
end

function Util.distance(ax, ay, bx, by)
  ax, ay = Util.toPercent(ax, ay)
  bx, by = Util.toPercent(bx, by)
  if not ax or not bx then
    return nil
  end
  local dx, dy = ax - bx, ay - by
  return math.sqrt(dx * dx + dy * dy)
end

-- Fold an angle onto (-pi, pi].
function Util.normalizeAngle(a)
  if a == nil then
    return nil
  end
  local two = math.pi * 2
  a = a % two
  if a > math.pi then
    a = a - two
  end
  return a
end

-- Textures/Arrow3D.tga is a 64-frame sprite sheet (8x8 on 1024^2) of a 3D
-- gold arrow lying on the ground, rendered at a fixed camera tilt. Frame 0
-- points into the screen (forward). Heading is still atan2(dWest, dNorth)
-- - facing; the UI picks a cell with SetTexCoord and never SetRotation.
Util.ARROW_ART_OFFSET = 0
Util.ARROW_FRAMES = 64
Util.ARROW_COLS = 8
Util.ARROW_ROWS = 8

-- Continent yards from C_Map.GetWorldPosFromMapPos:
--   world X points north, world Y points west.
-- GetPlayerFacing: 0 = north, increasing counterclockwise (pi/2 = west).
-- Bearing counterclockwise from north: atan2(dWest, dNorth).
-- Sprite-sheet yaw (CCW from forward): rotation = bearing - facing.
-- Facing north + target west  → +pi/2 (frame N/4, arrow points left).
-- Facing north + target east  → -pi/2 (frame 3N/4, arrow points right).
-- Facing east (3pi/2) + north → +pi/2 after wrapping (arrow points left).
function Util.worldBearing(wx1, wy1, wx2, wy2)
  if wx1 == nil or wy1 == nil or wx2 == nil or wy2 == nil then
    return nil
  end
  local dNorth = wx2 - wx1
  local dWest = wy2 - wy1
  return math.atan2(dWest, dNorth)
end

-- Alias kept for older call sites; world X is north, Y is west.
function Util.worldHeading(wx1, wy1, wx2, wy2)
  return Util.worldBearing(wx1, wy1, wx2, wy2)
end

-- Map a signed heading in radians onto [0, nFrames). Frame 0 is yaw 0
-- (into the screen). +pi/2 → n/4, pi → n/2, -pi/2 → 3n/4. Lua 5.1 `%`
-- already wraps negatives (floor division).
function Util.arrowFrame(rotation, nFrames)
  nFrames = nFrames or Util.ARROW_FRAMES or 64
  if rotation == nil then
    return 0
  end
  local tau = math.pi * 2
  local t = rotation % tau
  if t < 0 then
    t = t + tau
  end
  local f = math.floor(t / tau * nFrames + 0.5)
  if f >= nFrames then
    f = 0
  elseif f < 0 then
    f = 0
  end
  return f
end

-- 4-arg SetTexCoord (left, right, top, bottom) for a sheet cell.
-- (0,0) is the top-left of the TGA as displayed.
function Util.arrowTexCoord(frame, nFrames, cols, rows)
  nFrames = nFrames or Util.ARROW_FRAMES or 64
  cols = cols or Util.ARROW_COLS or 8
  rows = rows or Util.ARROW_ROWS or 8
  frame = frame or 0
  if frame < 0 then
    frame = 0
  elseif frame >= nFrames then
    frame = frame % nFrames
  end
  local col = frame % cols
  local row = math.floor(frame / cols)
  if row >= rows then
    row = rows - 1
  end
  local u0 = col / cols
  local v0 = row / rows
  return u0, (col + 1) / cols, v0, (row + 1) / rows
end

function Util.arrowRotationWorld(wx1, wy1, wx2, wy2, facing)
  local bearing = Util.worldBearing(wx1, wy1, wx2, wy2)
  if bearing == nil or facing == nil then
    return nil
  end
  return bearing - facing + (Util.ARROW_ART_OFFSET or 0)
end

-- Last-resort heading when GetWorldPosFromMapPos is missing. Uses that map's
-- yard width/height so the two map-% axes are not treated as square.
function Util.bearingFromMapPercents(mapID, ax, ay, bx, by)
  ax, ay = Util.toPercent(ax, ay)
  bx, by = Util.toPercent(bx, by)
  if not ax or not bx then
    return nil
  end
  local w, h
  if ns.Compat and ns.Compat.mapWorldSize then
    w, h = ns.Compat.mapWorldSize(mapID)
  end
  w = w or 1
  h = h or 1
  local dEast = (bx - ax) / 100 * w
  local dSouth = (by - ay) / 100 * h
  local dNorth = -dSouth
  local dWest = -dEast
  return math.atan2(dWest, dNorth), dNorth, dWest
end

-- Map-% heading is not used for the arrow (axes are not square in yards, and
-- atan2(east, north) does not match GetPlayerFacing's west-positive sense).
function Util.mapHeading(px, py, tx, ty)
  px, py = Util.toPercent(px, py)
  tx, ty = Util.toPercent(tx, ty)
  if not px or not tx then
    return nil
  end
  local dWest = -(tx - px)
  local dNorth = -(ty - py)
  return math.atan2(dWest, dNorth)
end

function Util.arrowRotation(px, py, tx, ty, facing)
  local bearing = Util.mapHeading(px, py, tx, ty)
  if bearing == nil or facing == nil then
    return nil
  end
  return bearing - facing + (Util.ARROW_ART_OFFSET or 0)
end

-- Convert both points through GetWorldPosFromMapPos on their uiMapIDs, then
-- aim. Prefer this over map-% or UnitPosition (some builds swap UnitPosition's
-- x/y). Returns a table for the arrow and /tl arrowdebug.
function Util.arrowAim(mapA, ax, ay, mapB, bx, by, facing)
  mapB = mapB or mapA
  local continent1, wx1, wy1, continent2, wx2, wy2
  if ns.Compat and ns.Compat.worldPosFromMap then
    continent1, wx1, wy1 = ns.Compat.worldPosFromMap(mapA, ax, ay)
    continent2, wx2, wy2 = ns.Compat.worldPosFromMap(mapB, bx, by)
  end
  local bearing, dNorth, dWest, used
  if wx1 and wy1 and wx2 and wy2 then
    dNorth = wx2 - wx1
    dWest = wy2 - wy1
    bearing = math.atan2(dWest, dNorth)
    used = "world"
  else
    bearing, dNorth, dWest = Util.bearingFromMapPercents(mapA or mapB, ax, ay, bx, by)
    used = "mapsize"
  end
  local rotation
  if bearing ~= nil and facing ~= nil then
    rotation = bearing - facing + (Util.ARROW_ART_OFFSET or 0)
  end
  return {
    used = used,
    continent1 = continent1,
    continent2 = continent2,
    wx1 = wx1,
    wy1 = wy1,
    wx2 = wx2,
    wy2 = wy2,
    dNorth = dNorth,
    dWest = dWest,
    bearing = bearing,
    facing = facing,
    rotation = rotation,
    mapA = mapA,
    mapB = mapB,
    ax = ax,
    ay = ay,
    bx = bx,
    by = by,
  }
end

function Util.copperString(copper)
  copper = tonumber(copper) or 0
  if copper < 0 then
    copper = 0
  end
  local g = math.floor(copper / 10000)
  local s = math.floor((copper % 10000) / 100)
  local c = copper % 100
  if g > 0 then
    if s > 0 or c > 0 then
      return string.format("%dg %ds %dc", g, s, c)
    end
    return string.format("%dg", g)
  end
  if s > 0 then
    if c > 0 then
      return string.format("%ds %dc", s, c)
    end
    return string.format("%ds", s)
  end
  return string.format("%dc", c)
end

function Util.kindVerb(kind)
  local L = ns.L or {}
  local map = {
    accept = L["ACCEPT"] or "Accept",
    complete = L["COMPLETE"] or "Do",
    turnin = L["TURNIN"] or "Turn in",
    buy = L["BUY"] or "Buy",
    goto = L["GOTO"] or "Go to",
    ding = L["DING"] or "Level",
    bind = L["BIND"] or "Bind",
    hearth = L["HEARTH"] or "Hearth",
    train = L["TRAIN"] or "Train",
    taxi = L["TAXI"] or "Fly",
    use = L["USE"] or "Use",
  }
  return map[kind] or kind
end

function Util.stepTitle(step)
  if not step then
    return ""
  end
  if step.title and step.title ~= "" then
    return step.title
  end
  if step.quest and ns.Compat and ns.Compat.getQuestTitle then
    local live = ns.Compat.getQuestTitle(step.quest)
    if live and live ~= "" then
      return live
    end
  end
  if step.quest then
    return "Quest " .. tostring(step.quest)
  end
  return step.id or ""
end

function Util.contains(list, value)
  if not list then
    return false
  end
  for i = 1, #list do
    if list[i] == value then
      return true
    end
  end
  return false
end
