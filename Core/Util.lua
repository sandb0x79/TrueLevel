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

-- Compass heading to a map-percent point. Map y grows south (down), x east.
-- GetPlayerFacing is 0 = north, increasing counterclockwise, so this heading
-- uses the same convention: atan2(east, north) = atan2(dx, -dy).
function Util.mapHeading(px, py, tx, ty)
  px, py = Util.toPercent(px, py)
  tx, ty = Util.toPercent(tx, ty)
  if not px or not tx then
    return nil
  end
  local dx = tx - px
  local dy = ty - py
  return math.atan2(dx, -dy)
end

-- Rotation for Texture:SetRotation (CCW-positive) on a chevron that points
-- up = forward. Facing north at a target to the east must rotate clockwise
-- (negative) so the arrow points right, not left.
function Util.arrowRotation(px, py, tx, ty, facing)
  local goal = Util.mapHeading(px, py, tx, ty)
  if not goal or facing == nil then
    return nil
  end
  return facing - goal
end

-- Same rotation from world yards (x east, y north) when the two points are
-- on different uiMapIDs.
function Util.worldHeading(x1, y1, x2, y2)
  if not x1 or not x2 then
    return nil
  end
  return math.atan2(x2 - x1, y2 - y1)
end

function Util.arrowRotationWorld(x1, y1, x2, y2, facing)
  local goal = Util.worldHeading(x1, y1, x2, y2)
  if not goal or facing == nil then
    return nil
  end
  return facing - goal
end

function Util.kindVerb(kind)
  local L = ns.L or {}
  local map = {
    accept = L["ACCEPT"] or "Accept",
    complete = L["COMPLETE"] or "Do",
    turnin = L["TURNIN"] or "Turn in",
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
