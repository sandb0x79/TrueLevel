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
-- 0.17.53: an elite quest's note (Planner.eliteNote), or nil. world falls
-- back to the last snapshot.
function Display.eliteNote(step, world)
  if not ns.Planner or not ns.Planner.eliteNote then
    return nil
  end
  return ns.Planner.eliteNote(step, world or ns.lastWorld)
end

-- "Title (Elite: group suggested)" for an elite step, else the title.
local function titleWithElite(step, world)
  local title = ns.Util.stepTitle(step)
  local elite = Display.eliteNote(step, world)
  if elite then
    return title .. " (" .. elite .. ")"
  end
  return title
end

function Display.stepNote(step, world)
  if not step then
    return nil
  end
  local bits = {}
  -- 0.17.53: an elite quest says so first, whatever else the step notes.
  local elite = Display.eliteNote(step, world)
  if elite then
    bits[#bits + 1] = elite
  end
  if step.note then
    bits[#bits + 1] = step.note
  elseif step.singleSpawn then
    bits[#bits + 1] = (ns.L and ns.L["RARE_SPAWN"]) or "rare/single spawn, may need to wait"
  elseif ns.debug and step.locationUnverified then
    bits[#bits + 1] = (ns.L and ns.L["LOCATION_UNVERIFIED"]) or "location unverified"
  elseif ns.debug and step.where and step.where.coordsVerified == false then
    bits[#bits + 1] = (ns.L and ns.L["UNVERIFIED"]) or "coords unverified"
  end
  -- 0.17.31: a target inside a known cave (DB/Caves.lua) says where the
  -- way in is; the arrow aims there first (Areas.caveEntranceStep).
  local cave = step.caveEntrance or (ns.Areas and ns.Areas.caveFor and ns.Areas.caveFor(step))
  if cave then
    bits[#bits + 1] = string.format(cave.note or "in cave, entrance at %.1f, %.1f", cave.entrance.x, cave.entrance.y)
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
function Display.skippedLine(progress, guide, world)
  local n = #ns.Engine.skipList(progress, guide, world)
  if n == 0 then
    return nil
  end
  return "Skipped (" .. n .. ")"
end

-- The window text when no step is left. A route emptied by skipped zones
-- is not a finished guide, so it says which zones are off.
function Display.doneText(result)
  local skips = result and result.zoneSkips or {}
  if #skips == 0 then
    return (ns.L and ns.L["GUIDE_DONE"]) or "This guide is complete."
  end
  local names = {}
  for i = 1, #skips do
    names[i] = skips[i].name
  end
  table.sort(names)
  return "Nothing left on your route. Skipped zones: " .. table.concat(names, ", ")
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
    -- 0.17.66: a trainer off the route says how far off it is.
    local off = where and tr.offRoute and string.format(" (%d yd off your route)", tr.offRoute) or ""
    return "Train" .. (where and (" at " .. where) or "") .. ": " .. r.text .. off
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
-- 0.17.12 (S3): Planner caps the lines; classQuests.all holds every offer's
-- line, so the text ends with "  +N" for the rest. Returns text, detail,
-- shown (see Display.overflowJoin).
function Display.classLine(result)
  local c = result and result.classQuests
  if not c or not c.lines or #c.lines == 0 then
    return nil
  end
  local text = table.concat(c.lines, "\n")
  local detail = {}
  local all = c.all or c.lines
  for i = 1, #all do
    detail[i] = all[i]
  end
  if #detail > #c.lines then
    text = text .. "  +" .. (#detail - #c.lines)
  end
  return text, detail, #c.lines
end

-- 0.17.34 "Camping 101: First Aid: raise First Aid to 20 (craft anywhere)",
-- one line per open skill-raise objective (QuestDB.skillReminders). A side
-- line only: it never pins or drives the arrow.
local function titleCase(s)
  return (s:gsub("(%a)([%w']*)", function(first, rest)
    return first:upper() .. rest
  end))
end

function Display.skillLine(result)
  local list = result and result.skillRaise
  if type(list) ~= "table" or #list == 0 then
    return nil
  end
  local verbs = (ns.QuestDB and ns.QuestDB.SKILL_VERB) or {}
  local lines = {}
  for i = 1, #list do
    local r = list[i]
    local verb = verbs[r.skill]
    local where = verb and ("(" .. verb .. " anywhere)") or "(anywhere)"
    local target = r.level and (" to " .. r.level) or ""
    lines[#lines + 1] = (r.title or "?") .. ": raise " .. titleCase(r.skill or "skill")
      .. target .. " " .. where
  end
  return table.concat(lines, "\n")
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
  local sk = Display.skillLine(result)
  if sk then
    bits[#bits + 1] = sk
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

-- The place the arrow names when its target is in another zone than the
-- player: "Arathi Highlands 21.0, 75.0", else nil. Zones compare through
-- Planner.zoneMapID so a subzone map is not another zone. Label and
-- coords come from Display.whereLabel, the same as the window header.
-- Tick-cheap: two table-walk lookups and one format, no search.
function Display.arrowPlace(step, playerMap)
  local w = step and step.where
  if not w or not w.mapID or not w.x or not w.y or not playerMap then
    return nil
  end
  local P = ns.Planner
  local zoneOf = P and P.zoneMapID
  if not zoneOf or zoneOf(w.mapID) == zoneOf(playerMap) then
    return nil
  end
  local label, x, y = Display.whereLabel(step)
  if not label or label == "" or not x or not y then
    return nil
  end
  return string.format("%s %.1f, %.1f", label, x, y)
end

-- The road hint line for a step the player is not in the zone of, or nil.
-- Only when no travel advice is already shown for the step (hearth, taxi,
-- crossing carry a travelCaption; the window checks result.travel) and
-- the player is not in flight (world.onTaxi).
function Display.roadLine(step, playerMap, world)
  if not step or (world and world.onTaxi) or step.travelCaption or step.crossContinent or not playerMap then
    return nil
  end
  local w = step.where
  if not w or not w.mapID or not ns.Travel or not ns.Travel.roadHint then
    return nil
  end
  return ns.Travel.roadHint(playerMap, w.mapID)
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
  -- 0.17.56: a mob to kill or a thing to loot (an item start) is not
  -- someone to talk to; fixed object givers and enders keep the arrival
  -- down-arrow.
  if step.itemStart then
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

-- The DB has no place for the step's objective (Areas.applyToStep sets
-- step.noData): "Drum of Crude Oil: location unknown" (0.17.62 wording).
function Display.noDataText(step)
  local text = (ns.L and ns.L["LOCATION_UNKNOWN"]) or "location unknown"
  if step and step.noDataName then
    return step.noDataName .. ": " .. text
  end
  return text
end

-- 0.17.61: the zone name and coords the header shows for a step's where.
-- A kill or use step aims at its objective spawns (Areas.applyToStep),
-- which the DB may store on a neighbour's map: Proving Your Worth (323)
-- aims at Raven Hill Cemetery, stored on the Westfall map at 70.7, 37.8,
-- and the header read "Duskwood  ·  70.7, 37.8", a spot near Darkshire.
-- For those steps the header reads the label Areas set (where.map, with
-- where.labelMapID, see labelWhere in Core/Areas.lua) and shows the same
-- point on that map, so it reads "Duskwood  ·  10.8, 31.4" and always
-- agrees with where.map. Review: this runs on every redraw with live
-- coords, so it never remaps: QuestDB.pointOnMap is bounds arithmetic
-- only (no search, no memo, no client ask). The yards still come from
-- where itself (Display.stepYards), the point the arrow and route use.
-- A where no labelWhere named (most accept and turn-in steps), or whose
-- mapID moved since (labelSrc differs), shows as stored.
function Display.whereLabel(step)
  local w = step and step.where
  if not w then
    return nil
  end
  local label, x, y = w.map, w.x, w.y
  local QuestDB = ns.QuestDB
  if w.mapID and x and y
    and w.labelMapID and w.labelSrc == w.mapID and w.labelMapID ~= w.mapID
    and QuestDB and QuestDB.pointOnMap and QuestDB.mapName(w.labelMapID) == label then
    local px, py = ns.Util.toPercent(x, y)
    local zx, zy = QuestDB.pointOnMap(w.mapID, px, py, w.labelMapID)
    if zx and zy then
      x, y = zx, zy
    else
      -- The point moved off the labelled zone's map (a live aim on the
      -- same stored map): name the stored map rather than mismatch.
      label = (QuestDB.mapName and QuestDB.mapName(w.mapID)) or label
    end
  end
  return label, x, y
end

-- One line: "Hillsbrad Foothills  ·  46.0, 31.0  ·  82 yd"
function Display.whereHint(step, world, live, liveOnly)
  local w = step and step.where
  if not w then
    return ""
  end
  local parts = {}
  local label, lx, ly = Display.whereLabel(step)
  if label and label ~= "" then
    parts[#parts + 1] = label
  end
  if lx and ly then
    parts[#parts + 1] = string.format("%.1f, %.1f", lx, ly)
  end
  -- 0.14.1: no circle fits the mob-level cap; we aim at the easiest one.
  if step.areaNote then
    parts[#parts + 1] = step.areaNote
  end
  if step.inArea then
    parts[#parts + 1] = (ns.L and ns.L["IN_AREA"]) or "In area"
  elseif step.noData and (not w.x or not w.y) then
    parts[#parts + 1] = Display.noDataText(step)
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
      local have, need = ns.Util.objectiveCounts(pick)
      if need then
        if name == "" then
          name = "Objective"
        end
        return Display.truncateEllipsis(
          string.format("%s (%d/%d)", name, have, need),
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
      -- 0.17.56: an item start's where is a mob or a thing to loot, never
      -- an NPC to talk to; the caption names the same dropper the window
      -- text does ("Loot the starting item from <mob>").
      if kind == "accept" and step.itemStart and not Display.isObjectGiver(step) then
        local cap = step.dropMob and ("Kill " .. npc .. " for the starting item") or ("Loot " .. npc)
        return Display.truncateEllipsis(cap, 40)
      end
      local verb = Display.isObjectGiver(step) and "Click " or "Talk to "
      return Display.truncateEllipsis(verb .. npc, 40)
    end
  end
  -- 0.17.41: a step that names its own leg ("Go to Sentinel Hill") says so;
  -- the zone-done goto's title is "Stormwind City done for your level".
  if step.legCaption and step.legCaption ~= "" then
    return Display.truncateEllipsis(step.legCaption, 40)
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
  -- Forever puts the count first: "2/10 Shadowmaw Panther slain".
  name = name:gsub("^%s*%d+%s*/%s*%d+%s*", "")
  return name
end

function Display.objectiveLine(obj)
  if not obj then
    return "", false
  end
  local finished = obj.finished and true or false
  local name = Display.stripObjectiveCount(obj.text)
  local have, need = ns.Util.objectiveCounts(obj)
  if need then
    if name == "" then
      name = "Objective"
    end
    return string.format("%s  %d/%d", name, have, need), finished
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

function Display.nextHint(step, world)
  if not step then
    return ""
  end
  local L = ns.L or {}
  local prefix = L["NEXT"] or "Next"
  return prefix .. ": " .. Display.kindLabel(step) .. "  " .. titleWithElite(step, world)
end

--[[
  0.17.12 (slice S3, ruling 5 of docs/plans/2026-12-08-guide-window-design.md):
  lists never drop silently. Display.overflowJoin(items, maxN, sep) joins
  the first maxN strings with sep and, when items were left out, ends with
  "  +N". Returns text, detail, shown: detail is a copy of every item (the
  row's hover tooltip), shown is how many of them the text holds (the
  first `shown` entries of detail). Pure.
]]
Display.OVERFLOW_MAX = 3 -- items a Pick up or Targets row shows before "+N"

function Display.overflowJoin(items, maxN, sep)
  items = items or {}
  maxN = maxN or Display.OVERFLOW_MAX
  local shown, detail = {}, {}
  for i = 1, #items do
    detail[i] = items[i]
    if i <= maxN then
      shown[i] = items[i]
    end
  end
  local text = table.concat(shown, sep or " · ")
  if #items > #shown then
    text = text .. "  +" .. (#items - #shown)
  end
  return text, detail, #shown
end

-- "Pick up: A · B · C  +5". Returns text, detail, shown (Display.overflowJoin);
-- the number of pick-ups is #detail.
function Display.pickupHint(pickups, maxN, world)
  if not pickups or #pickups == 0 then
    return ""
  end
  local L = ns.L or {}
  local names = {}
  for i = 1, #pickups do
    names[i] = titleWithElite(pickups[i], world)
  end
  local text, detail, shown = Display.overflowJoin(names, maxN, " · ")
  return (L["PICK_UP"] or "Pick up") .. ": " .. text, detail, shown
end

-- "Targets: A, B, C  +1" or nil for an empty list. Returns text, detail,
-- shown like Display.pickupHint.
function Display.targetsHint(list, maxN)
  local names = ns.Targeting and ns.Targeting.names(list) or {}
  if #names == 0 then
    return nil
  end
  local text, detail, shown = Display.overflowJoin(names, maxN, ", ")
  return "Targets: " .. text, detail, shown
end

-- A Later step's ready level, or nil.
local function laterLevel(s)
  local at = s.readyAt
  if not at and ns.Planner and ns.Planner.readyAtLevel then
    at = ns.Planner.readyAtLevel(s, ns.lastWorld)
  end
  return at
end

-- "Later (36): Title  +2". Returns text, detail ("Title (36)" per Later
-- step), shown (1).
function Display.laterHint(later, world)
  if not later or #later == 0 then
    return ""
  end
  local L = ns.L or {}
  local prefix = L["LATER"] or "Later"
  local detail = {}
  for i = 1, #later do
    local at = laterLevel(later[i])
    local title = titleWithElite(later[i], world)
    detail[i] = at and (title .. " (" .. tostring(at) .. ")") or title
  end
  local at = laterLevel(later[1])
  local title = titleWithElite(later[1], world)
  local text
  if at then
    text = prefix .. " (" .. tostring(at) .. "): " .. title
  else
    text = prefix .. ": " .. title
  end
  if #later > 1 then
    text = text .. "  +" .. (#later - 1)
  end
  return text, detail, 1
end

-- A log quest that needs a crafted item (its objective is made, not looted).
local function isCrafted(s)
  return s.kind == "complete" and ns.QuestDB and ns.QuestDB.isCraftedObjective
    and ns.QuestDB.isCraftedObjective(s.quest) and true or false
end

-- One Away step for the hover list: "Title (map)", or for a crafted
-- objective "Needs crafted item: Title (npc, map)".
local function awayItem(s, L)
  local title = ns.Util.stepTitle(s)
  local npc = s.where and s.where.npc
  local map = s.where and s.where.map
  if isCrafted(s) then
    local bit = (L["NEEDS_CRAFTED"] or "Needs crafted item") .. ": " .. title
    if npc and npc ~= "" and map and map ~= "" then
      return bit .. " (" .. npc .. ", " .. map .. ")"
    end
    if map and map ~= "" then
      return bit .. " (" .. map .. ")"
    end
    return bit
  end
  if map and map ~= "" then
    return title .. " (" .. map .. ")"
  end
  return title
end

-- 0.17.27: the window row key for the Away line: "crafted" when it leads
-- with a crafted objective (Display.awayHint prefers one), else "away".
function Display.awayKey(away)
  for i = 1, #(away or {}) do
    if isCrafted(away[i]) then
      return "crafted"
    end
  end
  return "away"
end

-- "Out of the way: Title (map)  +N" (a crafted objective is preferred and
-- reads "Needs crafted item: ..."). Returns text, detail, shown (1).
function Display.awayHint(away)
  if not away or #away == 0 then
    return ""
  end
  local L = ns.L or {}
  local s = away[1]
  for i = 1, #away do
    if isCrafted(away[i]) then
      s = away[i]
      break
    end
  end
  -- 0.17.12 (S3): the shown step first in detail, then the rest in order;
  -- the text ends with "  +N" for them.
  local detail = { awayItem(s, L) }
  for i = 1, #away do
    if away[i] ~= s then
      detail[#detail + 1] = awayItem(away[i], L)
    end
  end
  local text = detail[1]
  if not isCrafted(s) then
    text = (L["OUT_OF_WAY"] or "Out of the way") .. ": " .. text
  end
  if #away > 1 then
    text = text .. "  +" .. (#away - 1)
  end
  return text, detail, 1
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
    -- 0.17.31: a cave target gets the waypoint at its mouth, as the arrow does.
    if ns.Areas and ns.Areas.caveEntranceStep then
      local mouth = ns.Areas.caveEntranceStep(step, world and world.mapID, world and world.x, world and world.y)
      local mw = mouth and mouth.where
      if mw and mw.mapID and mw.x and mw.y then
        d = { mapID = mw.mapID, x = mw.x, y = mw.y }
      end
    end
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

-- Max quest level below you: 0 to 10, default 4.
function Display.clampUnderLevel(n)
  return Display.clamp(n, 0, 10, 4)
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
  local later = Display.laterHint(result and result.later, world)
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
-- names the locale string the builder used for that prefix. `short` is
-- the row's word in the collapsed Info summary (0.17.11, slice S2); an
-- info row with no `short` shows its first line there. Adding a window
-- line is one row here plus one add() in Display.windowModel.
-- 0.17.27: `color` (hex "rrggbb") is an Info row's colour: its bullet and
-- text when the footer is expanded, its word in the collapsed summary.
-- Every non-urgent info row has one (window_model_spec pins it); urgent
-- rows render orange in Soon and need none. Soft tones, so Info stays
-- quieter than Now and Soon.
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
  later = { tier = "info", short = "Later", color = "b4b4ac" }, -- light grey
  away = { tier = "info", short = "Away", color = "b4b4ac" }, -- light grey
  -- 0.17.27: the Away row when it leads with "Needs crafted item: ..."
  -- (Display.awayKey); same summary word, its own colour.
  crafted = { tier = "info", short = "Away", color = "e4a0b4" }, -- rose
  logFull = { tier = "info", urgent = true },
  crowd = { tier = "info", urgent = true },
  train = { tier = "info", short = "Train", color = "8fd48f" }, -- green
  bind = { tier = "info", short = "Hearth", color = "8cc4f0" }, -- light blue
  repair = { tier = "info", urgent = true },
  vendor = { tier = "info", short = "Vendor", color = "e6dc9a" }, -- light yellow
  classQuests = { tier = "info", short = "Class", color = "e8a868" }, -- soft orange
  skillRaise = { tier = "info", short = "Skill", color = "c8b4e8" }, -- lavender
  mount = { tier = "info", short = "Mount", color = "e0c060" }, -- gold
  party = { tier = "info", short = "Party", color = "aaa4f0" }, -- blue-violet
  partyNeed = { tier = "info", urgent = true },
  skipped = { tier = "info", short = "Skipped", color = "8a8a84" }, -- dim grey
  -- 0.17.11: the collapsed Info footer, built by Display.infoSummary. Its
  -- colour is the separators and "+N"; each word carries its row's colour.
  infoSummary = { tier = "info", color = "999994" }, -- grey
  -- 0.17.27: not a model row. The leveling timer footer
  -- ("Lv 36: 41m  |  12.3k XP/h") takes its colour from here (UI:create).
  timer = { tier = "info", color = "8a8a84" }, -- dim grey
}

-- 0.17.27: a row key's colour as { r, g, b } (0 to 1), or nil when its
-- ROW_TIERS entry has no `color`.
function Display.rowRGB(key)
  local entry = Display.ROW_TIERS[key]
  local hex = entry and entry.color
  if type(hex) ~= "string" or not hex:match("^%x%x%x%x%x%x$") then
    return nil
  end
  return {
    tonumber(hex:sub(1, 2), 16) / 255,
    tonumber(hex:sub(3, 4), 16) / 255,
    tonumber(hex:sub(5, 6), 16) / 255,
  }
end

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
function Display.bodyText(step, world)
  local body = step.text or ""
  local note = Display.stepNote(step, world)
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
  showObjectives (setting; only false drops the objectives row, 0.17.13 S4),
  progress (for the Skipped line), live (the player's position now,
  { mapID, x, y }, for the yards on the Where row). Rows come in build order; the window
  draws them grouped by Display.tierOrder. An urgent row's `tier` is
  "soon" and `home` keeps its table tier ("info"). A labelled row's text
  is the builder's text without the "<label>: " prefix. 0.17.12 (slice
  S3, ruling 5): Targets, Pick up, Later, Away and Class rows show the
  first items plus "+N"; `detail` is the full list (hover tooltip),
  `shown` how many of its first entries the text holds, and `count` the
  list length. The leveling timer is not a row:
  UI:syncTimer redraws it on its own beat.
  0.17.11 (slice S2): Later, Away, Class, Party and Skipped rows carry a
  `count` for the summary. With opts.infoCollapsed the non-urgent Info
  rows are replaced by one or two "infoSummary" rows (Display.infoSummary
  at opts.infoWidth pixels); each carries `detail`, the full Info lines,
  for the hover tooltip. Urgent rows are in Soon, so they stay.
]]
function Display.windowModel(result, world, opts)
  opts = opts or {}
  local rows = {}
  local function add(key, text, step, count)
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
      count = count,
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
    return row
  end
  -- 0.17.12 (S3): a list row. The builder returns text, detail, shown
  -- (Display.overflowJoin); the row keeps the full list as `detail` (the
  -- hover tooltip), `shown` items of it in the text, and counts them all.
  local function addList(key, step, text, detail, shown)
    local row = add(key, text, step, detail and #detail or nil)
    if row then
      row.detail, row.shown = detail, shown
    end
  end

  local guide = opts.guide
  if not result or result.done or not result.current then
    add("title", guide and guide.title or "TrueLevel")
    add("body", Display.doneText(result))
    if result and #(result.zoneSkips or {}) > 0 and opts.progress then
      -- Still clickable, so a zone can be put back from here.
      add("skipped", Display.skippedLine(opts.progress, guide, world))
    end
    return rows
  end

  local step = result.current
  add("title", ns.Util.stepTitle(step), step)
  add("meta", Display.metaLine(step))
  add("where", Display.whereHint(step, world, opts.live, opts.liveOnly))
  local travelText = Display.travelLine(result)
  if not travelText and world
    and not (ns.Travel and ns.Travel.crossing and step.where
      and ns.Travel.crossing(world.mapID, step, world.faction, world)) then
    -- A road hint only when no travel advice is shown; gone in the target zone.
    travelText = Display.roadLine(step, opts.live and opts.live.mapID or world.mapID, world)
  end
  add("travel", travelText)
  add("body", Display.bodyText(step, world))
  -- 0.17.13 (S4, ruling 6): objectives for the current step only, and
  -- none at all when the player turned them off (opts.showObjectives).
  if opts.showObjectives ~= false then
    add("objectives", Display.objectivesText(step, world), step)
  end
  addList("targets", nil, Display.targetsHint(result.targets))
  if opts.showNext and result.next then
    add("next", Display.nextHint(result.next, world), result.next)
  end
  addList("pickups", nil, Display.pickupHint(result.pickups, nil, world))
  addList("later", result.later and result.later[1] or nil, Display.laterHint(result.later, world))
  addList(Display.awayKey(result.away), nil, Display.awayHint(result.away))
  -- Same order as Display.reminderLines.
  add("logFull", Display.logFullLine(result))
  add("crowd", Display.crowdLine(result))
  add("train", Display.trainLine(result))
  add("bind", Display.bindLine(result))
  local repairText, vendorText = Display.vendorParts(result)
  add("repair", repairText)
  add("vendor", vendorText)
  addList("classQuests", nil, Display.classLine(result))
  add("skillRaise", Display.skillLine(result))
  add("mount", Display.mountLine(result))
  local partyText, needText = Display.partyParts(result)
  add("party", partyText, nil, Display.partyMemberCount(result))
  add("partyNeed", needText)
  if opts.progress and guide then
    local skipText = Display.skippedLine(opts.progress, guide, world)
    add("skipped", skipText, nil, skipText and tonumber(skipText:match("%((%d+)%)")))
  end
  if opts.infoCollapsed then
    rows = Display.collapseInfo(rows, opts.infoWidth)
  end
  return rows
end

-- 0.17.12 (slice S3): the gold header of a list row's hover tooltip, its
-- label (or summary word) and the list length: "Pick up (8)". nil for a
-- row with no detail list.
function Display.rowTipTitle(row)
  if not row or not row.detail then
    return nil
  end
  local entry = Display.ROW_TIERS[row.key] or {}
  local name = row.label or entry.label or entry.short
  if not name then
    return nil
  end
  return name .. " (" .. #row.detail .. ")"
end

-- Party members in the party block: its lines minus "Shared:" and the
-- "They need" lines (Party.lines order, see Display.partyParts).
function Display.partyMemberCount(result)
  local p = result and result.party
  if type(p) ~= "table" then
    return nil
  end
  local prefix = (ns.Party and ns.Party.NEED_PREFIX) or "They need: "
  local n = 0
  for i = 1, #p do
    local line = p[i]
    if type(line) == "string" and line:sub(1, #prefix) ~= prefix and line:sub(1, 8) ~= "Shared: " then
      n = n + 1
    end
  end
  return n
end

--[[
  0.17.11 (slice S2 of docs/plans/2026-12-08-guide-window-design.md).
  Display.infoSummary(rows, width) -> list of 0, 1 or 2 strings.
  One word per Info row (ROW_TIERS `short`, plus its `count` when it has
  one), joined with " · " and wrapped to `width` pixels at the Info font.
  Past two lines the second ends with "+N" for the rows left out. Rows
  not in the Info tier are ignored. Pure. 0.17.27: each word is wrapped
  in its row's ROW_TIERS colour ("|cffrrggbbLater 1|r"); the separators
  and "+N" stay plain, so they take the summary row's grey. The wrap
  counts visible characters only.
]]
Display.INFO_CHAR_PX = 5.5 -- average glyph width of the 10pt Info font
Display.INFO_SEP = " · "

-- Visible characters (UTF-8 aware, so "·" counts as one).
local function visibleLen(s)
  local _, n = s:gsub("[^\128-\191]", "")
  return n
end

function Display.infoBit(row)
  local entry = Display.ROW_TIERS[row.key] or {}
  if entry.short then
    if row.count and row.count > 0 then
      return entry.short .. " " .. row.count
    end
    return entry.short
  end
  return (row.text or ""):match("^[^\n]*")
end

function Display.infoSummary(rows, width)
  local bits, hexes = {}, {}
  for i = 1, #(rows or {}) do
    if rows[i].tier == "info" then
      bits[#bits + 1] = Display.infoBit(rows[i])
      local entry = Display.ROW_TIERS[rows[i].key]
      hexes[#bits] = entry and entry.color
    end
  end
  if #bits == 0 then
    return {}
  end
  local maxChars = math.floor((tonumber(width) or Display.contentWidth()) / Display.INFO_CHAR_PX)
  if maxChars < 12 then
    maxChars = 12
  end
  -- A line is a list of bit indexes. plain() is what the wrap measures;
  -- paint() is what the window shows (each word in its row's colour).
  local function plain(line)
    local out = {}
    for j = 1, #line do
      out[j] = bits[line[j]]
    end
    return table.concat(out, Display.INFO_SEP)
  end
  local function paint(line)
    local out = {}
    for j = 1, #line do
      local hex = hexes[line[j]]
      out[j] = hex and colorize(hex, bits[line[j]]) or bits[line[j]]
    end
    return table.concat(out, Display.INFO_SEP)
  end
  -- Greedy wrap: each line is a list of bits that fits maxChars (a lone
  -- bit always takes its line; the FontString clips it).
  local lines, cur = {}, {}
  for i = 1, #bits do
    local try = #cur > 0 and (plain(cur) .. Display.INFO_SEP .. bits[i]) or bits[i]
    if #cur > 0 and visibleLen(try) > maxChars then
      lines[#lines + 1] = cur
      cur = {}
    end
    cur[#cur + 1] = i
  end
  lines[#lines + 1] = cur
  if #lines <= 2 then
    local out = {}
    for i = 1, #lines do
      out[i] = paint(lines[i])
    end
    return out
  end
  -- Truncate to two lines: line two drops bits until "+N" fits.
  local second = lines[2]
  local left = #bits - #lines[1] - #second
  while #second > 1 and visibleLen(plain(second) .. "  +" .. left) > maxChars do
    second[#second] = nil
    left = left + 1
  end
  return { paint(lines[1]), paint(second) .. "  +" .. left }
end

-- Replaces the non-urgent Info rows with the summary rows. Each summary
-- row's detail is every Info line in full (the hover tooltip).
function Display.collapseInfo(rows, width)
  local kept, detail = {}, {}
  for i = 1, #rows do
    local row = rows[i]
    if row.tier == "info" then
      for line in (row.text .. "\n"):gmatch("([^\n]*)\n") do
        if line ~= "" then
          detail[#detail + 1] = line
        end
      end
      -- 0.17.12 (S3): the items a list row's "+N" stands for, indented.
      if row.detail then
        for j = (row.shown or 0) + 1, #row.detail do
          detail[#detail + 1] = "  " .. row.detail[j]
        end
      end
    else
      kept[#kept + 1] = row
    end
  end
  local lines = Display.infoSummary(rows, width)
  for i = 1, #lines do
    kept[#kept + 1] = { key = "infoSummary", tier = "info", home = "info", text = lines[i], detail = detail }
  end
  return kept
end
