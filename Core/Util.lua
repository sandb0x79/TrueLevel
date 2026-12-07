local ns = TrueLevel
local Util = {}
ns.Util = Util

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

-- Textures/Arrow3D.tga: gold arrow viewed from above, tip at the top of the
-- image. SetRotation(0) already points up = forward. No extra art offset.
-- GROUND_TILT < 1 foreshortens the texture so it reads as lying on the
-- ground pointing ahead, not as a flat HUD chevron aimed at the top of
-- the screen. Heading math is still atan2(dWest, dNorth) - facing.
Util.ARROW_ART_OFFSET = 0
Util.ARROW_GROUND_TILT = 0.56

-- Continent yards from C_Map.GetWorldPosFromMapPos:
--   world X points north, world Y points west.
-- GetPlayerFacing: 0 = north, increasing counterclockwise (pi/2 = west).
-- Bearing counterclockwise from north: atan2(dWest, dNorth).
-- Texture:SetRotation is CCW-positive on an up-pointing chevron:
--   rotation = bearing - facing.
-- Facing north + target west  → +pi/2 (arrow points left).
-- Facing north + target east  → -pi/2 (arrow points right).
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
