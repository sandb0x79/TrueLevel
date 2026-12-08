--[[
  Presentation helpers for the step window. Kept out of UI/ so the engine
  tests can cover where-hints, objective lines, and progress without frames.
]]

local ns = TrueLevel
local Display = {}
ns.Display = Display

-- 0.11.0: the small grey caveat after the step text. `note` is for
-- players; `dev` (guide-author notes such as "quest ID assumed from
-- Classic") shows only while /tl debug is on.
function Display.stepNote(step)
  if not step then
    return nil
  end
  local bits = {}
  if step.note then
    bits[#bits + 1] = step.note
  elseif step.singleSpawn then
    bits[#bits + 1] = (ns.L and ns.L["RARE_SPAWN"]) or "rare/single spawn, may need to wait"
  elseif ns.debug and step.locationUnverified then
    bits[#bits + 1] = (ns.L and ns.L["LOCATION_UNVERIFIED"]) or "location unverified"
  elseif ns.debug and step.where and step.where.coordsVerified == false then
    bits[#bits + 1] = (ns.L and ns.L["UNVERIFIED"]) or "coords unverified"
  end
  if ns.debug and step.dev then
    bits[#bits + 1] = "[dev] " .. step.dev
  end
  if #bits == 0 then
    return nil
  end
  return table.concat(bits, "  ")
end

-- 0.11.0 "Skipped (N)" window line; nil when nothing is skipped.
function Display.skippedLine(progress, guide)
  local n = #ns.Engine.skipList(progress, guide)
  if n == 0 then
    return nil
  end
  return "Skipped (" .. n .. ")"
end

function Display.kindLabel(step)
  if not step then
    return ""
  end
  local v = ns.Util.kindVerb(step.kind)
  if step.singleSpawn then
    local rare = (ns.L and ns.L["RARE_SPAWN"]) or "rare/single spawn, may need to wait"
    return v .. "  ·  " .. rare
  end
  return v
end

-- 0.9.0 step-window lines. Travel: the leg captions. Train: the trainer
-- reminder, unless the Train step is already the current step.
function Display.travelLine(result)
  local t = result and result.travel
  if not t then
    return nil
  end
  return t.caption or t.text
end

function Display.trainLine(result)
  local tr = result and result.train
  if not tr or tr.isCurrent or not tr.reminder then
    return nil
  end
  local r = tr.reminder
  if r.exact then
    local where = tr.step and tr.step.where and tr.step.where.map
    return "Train" .. (where and (" at " .. where) or "") .. ": " .. r.text
  end
  return r.text
end

function Display.bindLine(result)
  local b = result and result.bindHint
  if not b or b.isCurrent or not b.step then
    return nil
  end
  return b.step.text
end

-- 0.13.0 vendor lines (repair, ammo, food, water), one per need.
function Display.vendorLine(result)
  local v = result and result.vendor
  if not v or not v.lines or #v.lines == 0 then
    return nil
  end
  return table.concat(v.lines, "\n")
end

-- 0.14.0 "Class quest available: <title> in <zone>" lines (Planner.classLines).
function Display.classLine(result)
  local c = result and result.classQuests
  if not c or not c.lines or #c.lines == 0 then
    return nil
  end
  return table.concat(c.lines, "\n")
end

-- 0.16.0 Party block (Core/Party.lua windowLines): nil when solo or off.
function Display.partyBlock(result)
  local p = result and result.party
  if type(p) ~= "table" or #p == 0 then
    return nil
  end
  return "Party\n" .. table.concat(p, "\n")
end

-- Train and set-hearth lines share the reminder slot.
-- 0.10.0: "Crowded here: try X (N yd)" from Planner.crowdCheck.
function Display.crowdLine(result)
  local c = result and result.crowd
  return c and c.text or nil
end

-- 0.17.4: "Quest log full: /tl cleanup", set once per resolve by App:apply.
function Display.logFullLine(result)
  local s = result and result.logFull
  return type(s) == "string" and s ~= "" and s or nil
end

-- 0.17.5: "Mount: 23g / 120g, on track for 40" (Core/Mount.lua), set once
-- per resolve by App:apply and again on PLAYER_MONEY.
function Display.mountLine(result)
  local st = result and result.mount
  if not st or not ns.Mount then
    return nil
  end
  return ns.Mount.line(st)
end

function Display.reminderLines(result)
  local bits = {}
  local lf = Display.logFullLine(result)
  if lf then
    bits[#bits + 1] = lf
  end
  local c = Display.crowdLine(result)
  if c then
    bits[#bits + 1] = c
  end
  local t = Display.trainLine(result)
  if t then
    bits[#bits + 1] = t
  end
  local b = Display.bindLine(result)
  if b then
    bits[#bits + 1] = b
  end
  local v = Display.vendorLine(result)
  if v then
    bits[#bits + 1] = v
  end
  local cq = Display.classLine(result)
  if cq then
    bits[#bits + 1] = cq
  end
  local m = Display.mountLine(result)
  if m then
    bits[#bits + 1] = m
  end
  if #bits == 0 then
    return nil
  end
  return table.concat(bits, "\n")
end

function Display.kindIcon(kind)
  if kind == "turnin" then
    return "Interface\\GossipFrame\\ActiveQuestIcon"
  end
  if kind == "buy" or kind == "vendor" then
    return "Interface\\GossipFrame\\VendorGossipIcon"
  end
  if kind == "accept" or kind == "complete" then
    return "Interface\\GossipFrame\\AvailableQuestIcon"
  end
  return "Interface\\Minimap\\Tracking\\None"
end

function Display.formatYards(yards)
  if yards == nil then
    return nil
  end
  return string.format("%.0f yd", yards)
end

function Display.objectiveRemaining(step, world)
  if not step or step.kind ~= "complete" or not world or not step.quest then
    return false
  end
  local q = world.onQuest and world.onQuest[step.quest]
  local objs = q and q.objectives
  if not objs or #objs == 0 then
    return not (q and q.complete)
  end
  for i = 1, #objs do
    if not objs[i].finished then
      return true
    end
  end
  return false
end

-- Empty kill/loot pin: once the player is inside ~30 yd and the objective
-- is still unfinished, point them at /tl skip instead of sitting at 0 yd.
function Display.notHereHint(step, yards, world)
  if not step or step.inArea then
    return nil
  end
  local limit = (ns.Planner and ns.Planner.WHILE_HERE_YARDS) or 30
  if not yards or yards > limit then
    return nil
  end
  if step.locationUnverified or step.preciseArrow == false then
    return (ns.L and ns.L["LOCATION_UNVERIFIED"]) or "location unverified"
  end
  local kill = ns.Planner and ns.Planner.isKillObjective and ns.Planner.isKillObjective(step)
  if kill and Display.objectiveRemaining(step, world) then
    return (ns.L and ns.L["NOT_HERE"]) or "Not here? /tl skip"
  end
  return nil
end

function Display.arrowDistance(step, yards, world)
  if step and step.inArea then
    return (ns.L and ns.L["IN_AREA"]) or "In area"
  end
  local skip = Display.notHereHint(step, yards, world)
  if skip then
    return skip
  end
  return Display.formatYards(yards)
end

-- 0.16.8 arrival spin. Near the NPC of a "go talk to them" step the arrow
-- turns to point straight down and spins (Textures/ArrowDown.tga).
-- Entered at ARRIVE_YARDS, left only past LEAVE_YARDS, so standing on the
-- edge does not flicker between the two looks.
Display.ARRIVE_YARDS = 10
Display.LEAVE_YARDS = 13
Display.SPIN_PERIOD = 1.5 -- seconds per full turn

-- Step kinds that mean "go talk to this NPC": quest pickup and turn-in,
-- plus the vendor, trainer and innkeeper stops whose where is that NPC.
Display.TALK_KINDS = {
  accept = true,
  turnin = true,
  buy = true,
  vendor = true,
  train = true,
  bind = true,
}

-- True when step can show the arrival look at all. Area, escort,
-- unverified, cross-continent and travel-leg steps never can: their
-- where is not an NPC you are about to talk to.
function Display.isTalkStep(step)
  if not step or not Display.TALK_KINDS[step.kind] then
    return false
  end
  if not step.where or not step.where.x then
    return false
  end
  if step.inArea or step.area or step.follow then
    return false
  end
  if step.locationUnverified or step.preciseArrow == false then
    return false
  end
  if step.crossContinent or step.travelCaption then
    return false
  end
  return true
end

-- Arrival with hysteresis: wasArrived is the state from the last tick.
function Display.arrivalState(step, yards, wasArrived)
  if yards == nil or not Display.isTalkStep(step) then
    return false
  end
  if wasArrived then
    return yards <= Display.LEAVE_YARDS
  end
  return yards <= Display.ARRIVE_YARDS
end

-- Spin frame in [0, nFrames) after t seconds of arrival: one turn per period.
function Display.spinFrame(t, nFrames, period)
  nFrames = nFrames or 64
  period = period or Display.SPIN_PERIOD
  if not t or t < 0 or period <= 0 then
    return 0
  end
  return math.floor((t % period) / period * nFrames) % nFrames
end

-- One line: "Hillsbrad Foothills  ·  46.0, 31.0  ·  82 yd"
function Display.whereHint(step, world, live, liveOnly)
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
  -- 0.14.1: no circle fits the mob-level cap; we aim at the easiest one.
  if step.areaNote then
    parts[#parts + 1] = step.areaNote
  end
  if step.inArea then
    parts[#parts + 1] = (ns.L and ns.L["IN_AREA"]) or "In area"
  elseif step.locationUnverified and (not w.x or not w.y) then
    parts[#parts + 1] = (ns.L and ns.L["LOCATION_UNVERIFIED"]) or "location unverified"
  elseif world and w.mapID and ns.Travel and ns.Travel.crossing
    and ns.Travel.crossing(world.mapID, step, world.faction, world) then
    -- 0.11.0: never yards between continents; name the crossing instead.
    parts[#parts + 1] = ns.Travel.crossing(world.mapID, step, world.faction, world).caption
  elseif w.x and ((live and live.x and live.y) or (not liveOnly and world and world.x and world.y)) then
    -- 0.17.9: `live` is the player's position now, read the way the arrow
    -- reads it (UI.livePosition), so the window and the arrow agree. The
    -- resolve-time world position can be stale or on a subzone map. With
    -- liveOnly (window, minimap) no live position means no yards, never
    -- the stale snapshot.
    local yards
    if live and live.x and live.y then
      yards = Display.stepYards(step, live.mapID, live.x, live.y)
    else
      yards = Display.stepYards(step, world.mapID, world.x, world.y)
    end
    if yards then
      parts[#parts + 1] = Display.arrowDistance(step, yards, world)
    end
  end
  return table.concat(parts, "  ·  ")
end

function Display.truncateEllipsis(text, maxLen)
  maxLen = maxLen or 40
  if not text or text == "" then
    return ""
  end
  if #text <= maxLen then
    return text
  end
  if maxLen <= 3 then
    return "..."
  end
  return string.sub(text, 1, maxLen - 3) .. "..."
end

-- 0.17.9: the step's where is a game object (a chest, a book, a wanted
-- poster), not an NPC. A guide can say so with where.object = true; else
-- the quest DB decides from the quest's giver or ender.
function Display.isObjectGiver(step)
  local w = step and step.where
  if w and w.object ~= nil then
    return w.object == true
  end
  if not step or not step.quest or not ns.QuestDB or not ns.QuestDB.objectGiver then
    return false
  end
  return ns.QuestDB.objectGiver(step.quest, step.kind)
end

-- 0.17.9: yards from a player position to the step's where, the one
-- formula the arrow and the window both use so they always agree. x, y and
-- the where coords may be fractions or percents (Util.toPercent).
function Display.stepYards(step, mapID, x, y)
  local w = step and step.where
  if not w or not w.x or not w.y or not x or not y or not ns.Compat or not ns.Compat.worldDistance then
    return nil
  end
  local px, py = ns.Util.toPercent(x, y)
  local tx, ty = ns.Util.toPercent(w.x, w.y)
  local targetMap = w.mapID
  return ns.Compat.worldDistance(mapID or targetMap, px, py, targetMap or mapID, tx, ty)
end

-- Short caption under the waypoint arrow, e.g. "Kill 10 Mirefin Murlocs (3/10)"
-- or "Talk to Captain Vimes". Truncated to ~40 characters.
function Display.arrowObjective(step, world)
  if not step then
    return ""
  end
  if step.inArea then
    return (ns.L and ns.L["IN_AREA"]) or "In area"
  end
  local kind = step.kind
  if kind == "complete" and world and step.quest then
    local q = world.onQuest and world.onQuest[step.quest]
    local objs = q and q.objectives
    if objs and #objs > 0 then
      local pick
      for i = 1, #objs do
        if not objs[i].finished then
          pick = objs[i]
          break
        end
      end
      pick = pick or objs[1]
      local name = Display.stripObjectiveCount(pick.text)
      if pick.numRequired and pick.numRequired > 0 then
        if name == "" then
          name = "Objective"
        end
        return Display.truncateEllipsis(
          string.format("%s (%d/%d)", name, pick.numFulfilled or 0, pick.numRequired),
          40
        )
      end
      if pick.text and pick.text ~= "" then
        return Display.truncateEllipsis(pick.text, 40)
      end
    end
  end
  if kind == "buy" then
    local n = step.buyCount or 0
    local name = step.where and step.where.npc
    local item = ""
    if ns.QuestDB and step.itemId and ns.QuestDB.vendorRow then
      local row = ns.QuestDB.vendorRow(step.itemId)
      item = row and row[1] or ""
    end
    if item == "" and step.title then
      item = step.title
    end
    local cap = "Buy " .. tostring(n) .. " " .. item
    if name and name ~= "" then
      cap = cap .. " (" .. name .. ")"
    end
    return Display.truncateEllipsis(cap, 40)
  end
  local npc = step.where and step.where.npc
  if npc and npc ~= "" then
    if kind == "accept" or kind == "turnin" or kind == "complete" then
      local verb = Display.isObjectGiver(step) and "Click " or "Talk to "
      return Display.truncateEllipsis(verb .. npc, 40)
    end
  end
  if step.title and step.title ~= "" then
    return Display.truncateEllipsis(ns.Util.kindVerb(kind) .. " " .. step.title, 40)
  end
  return ""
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

function Display.laterHint(later)
  if not later or #later == 0 then
    return ""
  end
  local L = ns.L or {}
  local s = later[1]
  local at = s.readyAt
  if not at and ns.Planner and ns.Planner.readyAtLevel then
    at = ns.Planner.readyAtLevel(s, ns.lastWorld)
  end
  local title = ns.Util.stepTitle(s)
  local prefix = L["LATER"] or "Later"
  if at then
    return prefix .. " (" .. tostring(at) .. "): " .. title
  end
  return prefix .. ": " .. title
end

function Display.awayHint(away)
  if not away or #away == 0 then
    return ""
  end
  local L = ns.L or {}
  local s = away[1]
  for i = 1, #away do
    local cand = away[i]
    if cand.kind == "complete" and ns.QuestDB and ns.QuestDB.isCraftedObjective
      and ns.QuestDB.isCraftedObjective(cand.quest) then
      s = cand
      break
    end
  end
  local title = ns.Util.stepTitle(s)
  if s.kind == "complete" and ns.QuestDB and ns.QuestDB.isCraftedObjective
    and ns.QuestDB.isCraftedObjective(s.quest) then
    local bit = (L["NEEDS_CRAFTED"] or "Needs crafted item") .. ": " .. title
    local npc = s.where and s.where.npc
    local map = s.where and s.where.map
    if npc and npc ~= "" and map and map ~= "" then
      return bit .. " (" .. npc .. ", " .. map .. ")"
    end
    if map and map ~= "" then
      return bit .. " (" .. map .. ")"
    end
    return bit
  end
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
  return Display.clamp(s, 36, 96, 64)
end

function Display.clampOverLevel(n)
  return Display.clamp(n, 0, 10, 2)
end

-- 0.10.1 click a step line. Area steps aim at the nearest cluster on the
-- player's map; anything else at step.where. Returns {mapID, x, y} in
-- map percents, or nil.
function Display.mapDestination(step, world)
  if not step then
    return nil
  end
  local A = ns.Areas
  if A and A.isAreaObjective and A.isAreaObjective(step, world) then
    local cs = step.area or A.clustersForQuest(step.quest, world)
    local c = A.chooseCluster(cs, world and world.x, world and world.y, world and world.mapID)
      or A.chooseCluster(cs, nil, nil, nil)
    if c then
      return { mapID = c.mapID or c[1], x = c.x or c[2], y = c.y or c[3] }
    end
  end
  local w = step.where
  if w and w.mapID and w.x and w.y then
    return { mapID = w.mapID, x = w.x, y = w.y }
  end
  return nil
end

-- Left-click: open the map on the zone and drop a TrueLevel-owned
-- waypoint (Compat.setWaypoint tracks ownership and super-tracks it).
-- In combat the map stays shut and the destination is printed instead.
-- Returns "opened", "printed" or "none".
function Display.showStepOnMap(step, world)
  local d = Display.mapDestination(step, world)
  if not d then
    return "none"
  end
  local C = ns.Compat
  if C and C.inCombatLockdown and C.inCombatLockdown() then
    local zone = ns.QuestDB and ns.QuestDB.mapName and ns.QuestDB.mapName(d.mapID) or tostring(d.mapID)
    if ns.print then
      ns.print(string.format("%s: %s %.1f, %.1f", ns.Util.stepTitle(step), tostring(zone), d.x, d.y))
    end
    return "printed", d
  end
  if C then
    C.openWorldMap(d.mapID)
    C.setWaypoint(d.mapID, d.x, d.y)
  end
  return "opened", d
end

-- Shift-click: quest link into chat when a link API exists, else nothing.
function Display.linkStep(step)
  local C = ns.Compat
  local link = step and step.quest and C and C.questLink(step.quest)
  if not link then
    return false
  end
  return C.insertChatLink(link)
end

function Display.onStepClick(step, world)
  if ns.Compat and ns.Compat.shiftDown() then
    return Display.linkStep(step) and "linked" or "none"
  end
  return (Display.showStepOnMap(step, world))
end

-- Re-anchor a frame TOPLEFT to UIParent's BOTTOMLEFT at its current
-- left/top (same effective scale, so nothing moves on screen) and return
-- the point to save. Sizing from BOTTOMRIGHT then keeps the top-left still.
function Display.anchorTopLeft(f, parent)
  local left, top = f:GetLeft(), f:GetTop()
  if not left or not top then
    return nil
  end
  f:ClearAllPoints()
  f:SetPoint("TOPLEFT", parent, "BOTTOMLEFT", left, top)
  return { "TOPLEFT", "BOTTOMLEFT", left, top }
end

-- 0.10.1 Max mob level above you: same range and default as overLevel.
function Display.clampOverMobLevel(n)
  return Display.clamp(n, 0, 10, 2)
end

function Display.clampAreaOpacity(a)
  return Display.clamp(a, 0.1, 0.7, 0.35)
end

function Display.efficiencyModeLabel(mode)
  if mode == "maxxp" then
    return "Max XP"
  end
  if mode == "complete" then
    return "Complete everything"
  end
  return "Balanced"
end

function Display.autoAcceptLabel(mode)
  if mode == "all" then
    return "All quests"
  end
  if mode == "off" or mode == false then
    return "Off"
  end
  return "Route quests"
end

function Display.whyPickLine(result)
  return result and result.whyPick or ""
end

function Display.chainLine(result, world)
  local step = result and result.current
  if not step or not ns.Planner or not ns.Planner.chainLabel then
    return ""
  end
  return ns.Planner.chainLabel(step, world) or ""
end

function Display.tooltipLines(result, world)
  local lines = {}
  local why = Display.whyPickLine(result)
  if why and why ~= "" then
    lines[#lines + 1] = why
  end
  local chain = Display.chainLine(result, world)
  if chain and chain ~= "" and (not why or not why:find(chain, 1, true)) then
    lines[#lines + 1] = chain
  end
  local later = Display.laterHint(result and result.later)
  if later and later ~= "" then
    lines[#lines + 1] = later
  end
  return lines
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

-- 0.9.0: LibDBIcon's rim placement, natively. Quadrants are numbered
-- 1 (+x,-y) 2 (-x,-y) 3 (+x,+y) 4 (-x,+y); true = that quadrant is round.
Display.MINIMAP_SHAPES = {
  ["ROUND"] = { true, true, true, true },
  ["SQUARE"] = { false, false, false, false },
  ["CORNER-TOPLEFT"] = { false, false, false, true },
  ["CORNER-TOPRIGHT"] = { false, false, true, false },
  ["CORNER-BOTTOMLEFT"] = { false, true, false, false },
  ["CORNER-BOTTOMRIGHT"] = { true, false, false, false },
  ["SIDE-LEFT"] = { false, true, false, true },
  ["SIDE-RIGHT"] = { true, false, true, false },
  ["SIDE-TOP"] = { false, false, true, true },
  ["SIDE-BOTTOM"] = { true, true, false, false },
  ["TRICORNER-TOPLEFT"] = { false, true, true, true },
  ["TRICORNER-TOPRIGHT"] = { true, false, true, true },
  ["TRICORNER-BOTTOMLEFT"] = { true, true, false, true },
  ["TRICORNER-BOTTOMRIGHT"] = { true, true, true, false },
}
Display.MINIMAP_RIM = 5 -- pixels past the edge, as LibDBIcon

-- Offset from the minimap centre for a button at angleDeg on a minimap of
-- width x height. Round quadrants use the ellipse; square ones push out
-- along the diagonal and clamp to the square's edge.
function Display.minimapRimOffset(angleDeg, width, height, shape)
  local rad = math.rad(tonumber(angleDeg) or -140)
  local x, y = math.cos(rad), math.sin(rad)
  local q = 1
  if x < 0 then
    q = q + 1
  end
  if y > 0 then
    q = q + 2
  end
  local quads = Display.MINIMAP_SHAPES[shape or "ROUND"] or Display.MINIMAP_SHAPES.ROUND
  local w = (tonumber(width) or 140) / 2 + Display.MINIMAP_RIM
  local h = (tonumber(height) or tonumber(width) or 140) / 2 + Display.MINIMAP_RIM
  if quads[q] then
    return x * w, y * h
  end
  local diagW = math.sqrt(2 * w * w) - 10
  local diagH = math.sqrt(2 * h * h) - 10
  return math.max(-w, math.min(x * diagW, w)), math.max(-h, math.min(y * diagH, h))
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

-- 0.17.7 window model (docs/plans/2026-12-08-guide-window-design.md,
-- rulings 2 and 4). The window is a list of rows; each row key has one
-- entry here. `tier` is now (what to do), soon (what is next) or info
-- (everything else). `urgent` marks an info row that windowModel lifts
-- into Soon (0.17.9, slice S1, Gregg's question 2). `label` is the muted
-- label column of a Soon row: windowModel strips "<label>: " off the
-- builder's text, so the text column holds only the value. `labelKey`
-- names the locale string the builder used for that prefix. Adding a
-- window line is one row here plus one add() in Display.windowModel.
Display.ROW_TIERS = {
  title = { tier = "now" },
  meta = { tier = "now" },
  where = { tier = "now" },
  travel = { tier = "now" },
  body = { tier = "now" },
  objectives = { tier = "now" },
  targets = { tier = "soon", label = "Targets" },
  next = { tier = "soon", label = "Next", labelKey = "NEXT" },
  pickups = { tier = "soon", label = "Pick up", labelKey = "PICK_UP" },
  later = { tier = "info" },
  away = { tier = "info" },
  logFull = { tier = "info", urgent = true },
  crowd = { tier = "info", urgent = true },
  train = { tier = "info" },
  bind = { tier = "info" },
  repair = { tier = "info", urgent = true },
  vendor = { tier = "info" },
  classQuests = { tier = "info" },
  mount = { tier = "info" },
  party = { tier = "info" },
  partyNeed = { tier = "info", urgent = true },
  skipped = { tier = "info" },
}

-- Window order of the tiers; rows render grouped in this order.
Display.TIER_ORDER = { "now", "soon", "info" }

-- 0.17.9: the vendor line split so the repair need can be urgent. Returns
-- repairText, otherText (either may be nil). Vendor.planInfo lists each
-- line's need kind in `kinds`; repair is first in Vendor.NEED_ORDER, so
-- the two joined in this order are today's vendor line.
function Display.vendorParts(result)
  local v = result and result.vendor
  if not v or not v.lines or #v.lines == 0 then
    return nil, nil
  end
  local kinds = v.kinds or {}
  local repair, other = {}, {}
  for i = 1, #v.lines do
    local list = kinds[i] == "repair" and repair or other
    list[#list + 1] = v.lines[i]
  end
  local function join(list)
    return #list > 0 and table.concat(list, "\n") or nil
  end
  return join(repair), join(other)
end

-- 0.17.9: the party block split so "They need" can be urgent. Returns
-- blockText ("Party" header, members, Shared), needText ("They need"
-- lines). Party.lines puts the need lines last, so block .. "\n" .. need
-- is today's Display.partyBlock.
function Display.partyParts(result)
  local p = result and result.party
  if type(p) ~= "table" or #p == 0 then
    return nil, nil
  end
  local prefix = (ns.Party and ns.Party.NEED_PREFIX) or "They need: "
  local block, need = {}, {}
  for i = 1, #p do
    local line = p[i]
    local list = (type(line) == "string" and line:sub(1, #prefix) == prefix) and need or block
    list[#list + 1] = line
  end
  local blockText = #block > 0 and ("Party\n" .. table.concat(block, "\n")) or nil
  local needText = #need > 0 and table.concat(need, "\n") or nil
  return blockText, needText
end

-- Rows grouped by tier (now, soon, info), keeping model order inside a
-- tier. Pure; the renderer draws the result top to bottom.
function Display.tierOrder(rows)
  local out = {}
  for t = 1, #Display.TIER_ORDER do
    local tier = Display.TIER_ORDER[t]
    for i = 1, #rows do
      if rows[i].tier == tier then
        out[#out + 1] = rows[i]
      end
    end
  end
  return out
end

local function colorize(hex, text)
  return "|cff" .. hex .. text .. "|r"
end

-- Meta line: "Turn in  ·  Optional  ·  <npc>".
function Display.metaLine(step)
  local bits = { Display.kindLabel(step) }
  if step.optional then
    bits[#bits + 1] = (ns.L and ns.L["OPTIONAL"]) or "Optional"
  end
  if step.where and step.where.npc then
    bits[#bits + 1] = step.where.npc
  end
  return table.concat(bits, "  ·  ")
end

-- Step text plus the grey caveat from Display.stepNote.
function Display.bodyText(step)
  local body = step.text or ""
  local note = Display.stepNote(step)
  if note then
    body = body .. "  " .. colorize("9a9488", note)
  end
  return body
end

-- One line per objective: white while open, grey once finished.
function Display.objectivesText(step, world)
  local objs = Display.objectiveLines(step, world)
  if #objs == 0 then
    return nil
  end
  local bits = {}
  for i = 1, #objs do
    local o = objs[i]
    bits[#bits + 1] = colorize(o.finished and "888888" or "ffffff", o.text)
  end
  return table.concat(bits, "\n")
end

--[[
  Display.windowModel(result, world, opts) -> ordered list of rows
  { key, tier, label, text, detail, step }. Pure: reads only its inputs.
  A row whose text is empty is left out, so the list is what the window
  shows. opts: guide (title when the guide is done), showNext (setting),
  progress (for the Skipped line), live (the player's position now,
  { mapID, x, y }, for the yards on the Where row). Rows come in build order; the window
  draws them grouped by Display.tierOrder. An urgent row's `tier` is
  "soon" and `home` keeps its table tier ("info"). A labelled row's text
  is the builder's text without the "<label>: " prefix. detail stays nil
  until overflow counts (S3). The leveling timer is not a row:
  UI:syncTimer redraws it on its own beat.
]]
function Display.windowModel(result, world, opts)
  opts = opts or {}
  local rows = {}
  local function add(key, text, step)
    if type(text) ~= "string" or text == "" then
      return
    end
    local entry = Display.ROW_TIERS[key] or {}
    local home = entry.tier or "info"
    local row = {
      key = key,
      tier = entry.urgent and "soon" or home,
      home = home,
      urgent = entry.urgent or nil,
      text = text,
      step = step,
    }
    if entry.label then
      local label = (entry.labelKey and ns.L and ns.L[entry.labelKey]) or entry.label
      local prefix = label .. ": "
      if text:sub(1, #prefix) == prefix then
        row.label = label
        row.text = text:sub(#prefix + 1)
      end
    end
    rows[#rows + 1] = row
  end

  local guide = opts.guide
  if not result or result.done or not result.current then
    add("title", guide and guide.title or "TrueLevel")
    add("body", (ns.L and ns.L["GUIDE_DONE"]) or "This guide is complete.")
    return rows
  end

  local step = result.current
  add("title", ns.Util.stepTitle(step), step)
  add("meta", Display.metaLine(step))
  add("where", Display.whereHint(step, world, opts.live, opts.liveOnly))
  add("travel", Display.travelLine(result))
  add("body", Display.bodyText(step))
  add("objectives", Display.objectivesText(step, world), step)
  add("targets", ns.Targeting and ns.Targeting.line(result.targets) or nil)
  if opts.showNext and result.next then
    add("next", Display.nextHint(result.next), result.next)
  end
  add("pickups", Display.pickupHint(result.pickups, 3))
  add("later", Display.laterHint(result.later), result.later and result.later[1] or nil)
  add("away", Display.awayHint(result.away))
  -- Same order as Display.reminderLines.
  add("logFull", Display.logFullLine(result))
  add("crowd", Display.crowdLine(result))
  add("train", Display.trainLine(result))
  add("bind", Display.bindLine(result))
  local repairText, vendorText = Display.vendorParts(result)
  add("repair", repairText)
  add("vendor", vendorText)
  add("classQuests", Display.classLine(result))
  add("mount", Display.mountLine(result))
  local partyText, needText = Display.partyParts(result)
  add("party", partyText)
  add("partyNeed", needText)
  if opts.progress and guide then
    add("skipped", Display.skippedLine(opts.progress, guide))
  end
  return rows
end
