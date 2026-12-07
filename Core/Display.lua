--[[
  Presentation helpers for the step window. Kept out of UI/ so the engine
  tests can cover where-hints, objective lines, and progress without frames.
]]

local ns = TrueLevel
local Display = {}
ns.Display = Display

function Display.kindLabel(step)
  if not step then
    return ""
  end
  return ns.Util.kindVerb(step.kind)
end

function Display.kindIcon(kind)
  if kind == "turnin" then
    return "Interface\\GossipFrame\\ActiveQuestIcon"
  end
  if kind == "accept" or kind == "complete" then
    return "Interface\\GossipFrame\\AvailableQuestIcon"
  end
  return "Interface\\Minimap\\Tracking\\None"
end

function Display.formatYards(mapDist)
  if not mapDist then
    return nil
  end
  return string.format("%.0f yd", mapDist * 4.5)
end

-- One line: "Hillsbrad Foothills  ·  46.0, 31.0  ·  210 yd"
function Display.whereHint(step, world)
  local w = step and step.where
  if not w then
    return ""
  end
  local parts = {}
  if w.map and w.map ~= "" then
    parts[#parts + 1] = w.map
  end
  if w.x and w.y then
    parts[#parts + 1] = string.format("%.1f, %.1f", w.x, w.y)
  end
  local sameMap = true
  if w.mapID and world and world.mapID and w.mapID ~= world.mapID then
    sameMap = false
  end
  if sameMap and world and w.x and world.x and world.y then
    local d = ns.Util.distance(world.x, world.y, w.x, w.y)
    if d then
      parts[#parts + 1] = Display.formatYards(d)
    end
  end
  return table.concat(parts, "  ·  ")
end

function Display.stripObjectiveCount(text)
  if not text or text == "" then
    return ""
  end
  local name = text:gsub("%s*:%s*%d+%s*/%s*%d+%s*$", "")
  name = name:gsub("%s+%d+%s*/%s*%d+%s*$", "")
  return name
end

function Display.objectiveLine(obj)
  if not obj then
    return "", false
  end
  local finished = obj.finished and true or false
  local name = Display.stripObjectiveCount(obj.text)
  if obj.numRequired and obj.numRequired > 0 then
    if name == "" then
      name = "Objective"
    end
    return string.format("%s  %d/%d", name, obj.numFulfilled or 0, obj.numRequired), finished
  end
  if obj.text and obj.text ~= "" then
    return obj.text, finished
  end
  return "", finished
end

function Display.objectiveLines(step, world)
  local lines = {}
  if not step or not world or not step.quest then
    return lines
  end
  if step.kind ~= "complete" then
    return lines
  end
  local q = world.onQuest[step.quest]
  if not q or not q.objectives then
    return lines
  end
  for i = 1, #q.objectives do
    local text, finished = Display.objectiveLine(q.objectives[i])
    if text ~= "" then
      lines[#lines + 1] = { text = text, finished = finished }
    end
  end
  return lines
end

function Display.progressFraction(doneCount, totalCount)
  if not totalCount or totalCount <= 0 then
    return 0
  end
  if not doneCount or doneCount < 0 then
    return 0
  end
  if doneCount > totalCount then
    return 1
  end
  return doneCount / totalCount
end

function Display.nextHint(step)
  if not step then
    return ""
  end
  local L = ns.L or {}
  local prefix = L["NEXT"] or "Next"
  return prefix .. ": " .. Display.kindLabel(step) .. "  " .. ns.Util.stepTitle(step)
end

function Display.pickupHint(pickups, maxN)
  if not pickups or #pickups == 0 then
    return ""
  end
  maxN = maxN or 3
  local L = ns.L or {}
  local names = {}
  local n = #pickups
  if n > maxN then
    n = maxN
  end
  for i = 1, n do
    names[#names + 1] = ns.Util.stepTitle(pickups[i])
  end
  return (L["PICK_UP"] or "Pick up") .. ": " .. table.concat(names, " · ")
end

function Display.awayHint(away)
  if not away or #away == 0 then
    return ""
  end
  local L = ns.L or {}
  local s = away[1]
  local title = ns.Util.stepTitle(s)
  local map = s.where and s.where.map
  if map and map ~= "" then
    return (L["OUT_OF_WAY"] or "Out of the way") .. ": " .. title .. " (" .. map .. ")"
  end
  return (L["OUT_OF_WAY"] or "Out of the way") .. ": " .. title
end

local FRAME_MIN_W, FRAME_MAX_W = 240, 520
local FRAME_MIN_H, FRAME_MAX_H = 96, 420

function Display.clampFrameSize(w, h)
  w = tonumber(w) or 300
  h = tonumber(h) or 118
  if w < FRAME_MIN_W then w = FRAME_MIN_W end
  if w > FRAME_MAX_W then w = FRAME_MAX_W end
  if h < FRAME_MIN_H then h = FRAME_MIN_H end
  if h > FRAME_MAX_H then h = FRAME_MAX_H end
  return w, h
end

function Display.frameSizeBounds()
  return FRAME_MIN_W, FRAME_MIN_H, FRAME_MAX_W, FRAME_MAX_H
end

function Display.clamp(value, lo, hi, fallback)
  value = tonumber(value)
  if not value then
    return fallback
  end
  if value < lo then
    return lo
  end
  if value > hi then
    return hi
  end
  return value
end

function Display.clampFontScale(s)
  return Display.clamp(s, 0.8, 1.6, 1)
end

function Display.clampBackdropAlpha(a)
  return Display.clamp(a, 0.35, 0.95, 0.82)
end

function Display.clampArrowSize(s)
  return Display.clamp(s, 36, 96, 56)
end

function Display.clampScale(s)
  return Display.clamp(s, 0.7, 1.6, 1)
end

-- Angle in degrees, 0 = east of the minimap, CCW as atan2(dy, dx).
function Display.minimapOffset(angleDeg, radius)
  radius = radius or 80
  angleDeg = tonumber(angleDeg) or -140
  local rad = math.rad(angleDeg)
  return math.cos(rad) * radius, math.sin(rad) * radius
end

function Display.minimapAngle(dx, dy)
  if not dx or not dy then
    return -140
  end
  return math.deg(math.atan2(dy, dx))
end

function Display.contentWidth(frameWidth)
  frameWidth = tonumber(frameWidth) or 300
  local pad = 12
  local icon = 18
  local w = frameWidth - pad * 2 - icon
  if w < 160 then
    w = 160
  end
  return w
end
