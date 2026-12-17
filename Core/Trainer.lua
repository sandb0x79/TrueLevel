--[[
  Class trainer reminders (0.9.0).

  No per-class spell tables. What TrueLevel knows about your spells comes
  from the trainer window itself: TRAINER_SHOW records every service the
  trainer lists (name, rank, required level, cost, available / unavailable
  / used) per character, plus where that trainer stands. Later reminders
  then name the exact new spells and their total cost.

  Without a readable list, the only reminder is the generic
  "New spells at your class trainer" (classic trains on even levels). A
  class trainer visit hides it at the level of that visit (0.17.29), even
  when the list could not be read. Riding gets a one-line reminder at 40.

  The planner step "Train at <city>" (Planner.plan) only exists once a
  trainer spot is recorded, is skippable, and never beats on-level quest
  work in the current zone.
]]

local ns = TrueLevel
local Trainer = {}
ns.Trainer = Trainer

Trainer.RIDING_LEVEL = 40
Trainer.GENERIC_TEXT = "New spells at your class trainer"

local function charDB()
  return ns.charDB or TrueLevelCharDB
end

function Trainer.enabled()
  return not (ns.Settings and ns.Settings.get and ns.Settings.get("trainerReminders") == false)
end

-- 12345 copper -> "1g 23s 45c". Zero -> "0c".
function Trainer.money(copper)
  copper = math.floor(tonumber(copper) or 0)
  local g = math.floor(copper / 10000)
  local s = math.floor((copper % 10000) / 100)
  local c = copper % 100
  local bits = {}
  if g > 0 then
    bits[#bits + 1] = g .. "g"
  end
  if s > 0 then
    bits[#bits + 1] = s .. "s"
  end
  if c > 0 or #bits == 0 then
    bits[#bits + 1] = c .. "c"
  end
  return table.concat(bits, " ")
end

-- The trainer window is open (TRAINER_SHOW until TRAINER_CLOSED, set by
-- Core/Events.lua). Only /tl trainer reads it.
Trainer.windowOpen = false

-- TRAINER_SHOW / TRAINER_UPDATE: store the listed services and this
-- trainer's spot. Profession and pet trainers are ignored (an unknown
-- answer counts as a class trainer). Returns the record.
-- 0.17.29: every class trainer visit stores `visit`, the level it happened
-- at, whatever the list says; it hides the generic reminder at that level.
-- An empty list is stored as an empty list, unless a non-empty list is
-- already stored: that one is kept, with spells at or below the level marked
-- used. A list whose rows could not be
-- read stores no services at all, dropping an older list, so a stale list
-- never names spells just trained.
function Trainer.capture(level)
  local C = ns.Compat
  local db = charDB()
  if not db or not C or not C.trainerServices then
    return nil
  end
  local kind = C.trainerKind and C.trainerKind() or "class"
  if kind ~= "class" then
    return nil
  end
  -- 0.17.52: a purchase changes the spellbook too; read it again.
  Trainer.forgetSpellbook()
  local services, listed = C.trainerServices()
  if services and #services == 0 and (listed or 0) > 0 then
    services = nil
  end
  local rec = type(db.trainer) == "table" and db.trainer or {}
  local atLevel = level or (C.playerLevel and C.playerLevel()) or rec.level
  if services and #services == 0 and type(rec.services) == "table" and #rec.services > 0 then
    -- An empty list over a stored non-empty one: the trainer listing nothing
    -- means nothing at or below this level is still due, so keep the old
    -- list with those entries marked used. (If the list had not loaded yet,
    -- TRAINER_UPDATE refills it.) With no prior list, the empty list is stored.
    for _, s in ipairs(rec.services) do
      if type(s.level) == "number" and type(atLevel) == "number" and s.level <= atLevel then
        s.state = "used"
      end
    end
    services = rec.services
  end
  rec.services = services
  rec.level = atLevel
  rec.visit = rec.level
  rec.spots = type(rec.spots) == "table" and rec.spots or {}
  local best = C.bestMapForPlayer and C.bestMapForPlayer()
  local zone = best
  if ns.Planner and ns.Planner.zoneMapID then
    zone = ns.Planner.zoneMapID(best) or best
  end
  if zone then
    local x, y
    if C.playerMapXY then
      x, y = C.playerMapXY(zone)
      if x and y and ns.Util and ns.Util.toPercent then
        x, y = ns.Util.toPercent(x, y)
      end
    end
    rec.spots[zone] = {
      mapID = zone,
      x = x,
      y = y,
      map = (C.zoneText and C.safeString(C.zoneText())) or (C.mapName and C.mapName(zone)) or nil,
      npc = C.unitName and C.safeString(C.unitName("npc")) or nil,
    }
  end
  db.trainer = rec
  return rec
end

-- Snapshot hook: the record and the setting travel on the world.
function Trainer.fillWorld(world)
  if not world then
    return world
  end
  local db = charDB()
  if db and type(db.trainer) == "table" then
    world.trainer = db.trainer
  end
  return world
end

-- 0.17.52: the stored list is a snapshot of the trainer window, and the
-- spells bought after it (no TRAINER_UPDATE, or a list read before the
-- purchase) stayed "due" (a level 20 priest who trained everything kept
-- "13 new spells"). The spellbook (Compat.knownSpellRanks) now has the last
-- word: a service whose name is known at its rank or higher is not due.
-- The read is kept until SPELLS_CHANGED / LEARNED_SPELL_IN_TAB or a trainer
-- capture forgets it. An unreadable or empty book filters nothing, and is
-- kept as `false` until then too, so a resolve does not rescan it.
local knownCache = nil

function Trainer.forgetSpellbook()
  knownCache = nil
end

function Trainer.knownSpells()
  if knownCache == nil then
    local C = ns.Compat
    knownCache = C and C.knownSpellRanks and C.knownSpellRanks() or false
  end
  return knownCache or nil
end

local function isKnown(known, s)
  local have = known and s.name and known[s.name]
  return have ~= nil and have >= ns.Compat.rankNumber(s.rank)
end

-- Recorded services not yet learned whose level is at most `level`.
-- Returns list, total cost, highest required level. `known` (a
-- knownSpellRanks set) defaults to the spellbook.
function Trainer.dueSpells(rec, level, known)
  local out, cost, top = {}, 0, 0
  if type(rec) ~= "table" or type(rec.services) ~= "table" or not level then
    return out, cost, top
  end
  if known == nil then
    known = Trainer.knownSpells()
  end
  for i = 1, #rec.services do
    local s = rec.services[i]
    if s.state ~= "used" and s.level and s.level <= level and not isKnown(known, s) then
      out[#out + 1] = s
      cost = cost + (s.cost or 0)
      if s.level > top then
        top = s.level
      end
    end
  end
  return out, cost, top
end

local function spellList(list, max)
  local names = {}
  for i = 1, math.min(#list, max or #list) do
    local s = list[i]
    names[#names + 1] = s.rank and s.rank ~= "" and (s.name .. " (" .. s.rank .. ")") or s.name
  end
  if max and #list > max then
    names[#names + 1] = "+" .. (#list - max) .. " more"
  end
  return table.concat(names, ", ")
end

-- A record whose list names at least one service. An empty or missing list
-- says nothing about later levels, so those fall back to the generic text.
local function hasList(rec)
  return type(rec) == "table" and type(rec.services) == "table" and #rec.services > 0
end

-- Current reminder or nil:
--   { exact = true, spells, cost, top, text }  from a recorded list
--   { generic = true, text }                   no list; hidden at the level
--                                              of the last visit
function Trainer.reminder(world)
  if not world or not world.level or not Trainer.enabled() then
    return nil
  end
  local rec = world.trainer
  if hasList(rec) then
    local due, cost, top = Trainer.dueSpells(rec, world.level)
    if #due == 0 then
      return nil
    end
    return {
      exact = true,
      spells = due,
      cost = cost,
      top = top,
      text = string.format("%d new spell%s: %s (%s)", #due, #due == 1 and "" or "s",
        spellList(due, 4), Trainer.money(cost)),
    }
  end
  if type(rec) == "table" and rec.visit == world.level then
    return nil
  end
  if world.level >= 2 then
    return { generic = true, text = Trainer.GENERIC_TEXT }
  end
  return nil
end

-- PLAYER_LEVEL_UP chat line, or nil. With a record: only when spells
-- unlock at exactly this level. Without: even levels. Riding at 40.
function Trainer.levelUpText(world, level)
  if not level or not Trainer.enabled() then
    return nil
  end
  local bits = {}
  local rec = world and world.trainer
  if hasList(rec) then
    local fresh, cost = {}, 0
    local due = Trainer.dueSpells(rec, level)
    for i = 1, #due do
      if due[i].level == level then
        fresh[#fresh + 1] = due[i]
      end
    end
    if #fresh > 0 then
      for i = 1, #due do
        cost = cost + (due[i].cost or 0)
      end
      bits[#bits + 1] = string.format("Level %d: %s (%d to train, %s total)", level,
        spellList(fresh, 4), #due, Trainer.money(cost))
    end
  elseif level % 2 == 0 then
    bits[#bits + 1] = "Level " .. level .. ": " .. Trainer.GENERIC_TEXT
  end
  if level == Trainer.RIDING_LEVEL then
    bits[#bits + 1] = "Riding is now available at your riding trainer"
  end
  if #bits == 0 then
    return nil
  end
  return table.concat(bits, ". ")
end

local function zoneOf(mapID)
  local P = ns.Planner
  return mapID and P and P.zoneMapID and P.zoneMapID(mapID) or mapID
end

-- 0.17.66: a recorded trainer more than this many yards off the walked
-- route is named with its detour, so the line says why it is there.
Trainer.ON_ROUTE_YARDS = 400

-- Which recorded trainer fits the trip to `current` best. A spot can be
-- named when it is in the player's zone, in the current step's zone, or
-- within ON_ROUTE_YARDS of the walked route (Travel.walkSegments); among
-- those the smallest detour wins, the player's zone first on a tie or when
-- no detour can be measured. Bram landed in Ironforge on the way to
-- Goldshire with trainers recorded in Ironforge, Dun Morogh and
-- Stormwind: this used to name the Ironforge one only because he stood
-- there. Returns spot, zone mapID, detour yards (nil when unmeasured).
function Trainer.pickSpot(world, spots, current)
  if type(spots) ~= "table" then
    return nil
  end
  local here = zoneOf(world.mapID)
  local destZone = zoneOf(current and current.where and current.where.mapID)
  local T = ns.Travel
  local segs = T and T.walkSegments and T.walkSegments(world, current) or {}
  local zones = {}
  for zone, spot in pairs(spots) do
    if type(spot) == "table" and spot.x and spot.y then
      zones[#zones + 1] = zone
    end
  end
  table.sort(zones)
  local best, bestZone, bestDetour
  for i = 1, #zones do
    local zone = zones[i]
    local spot = spots[zone]
    local detour = T and T.detour and T.detour(segs, { mapID = spot.mapID or zone, x = spot.x, y = spot.y }) or nil
    local named = zone == here or zone == destZone or (detour and detour <= Trainer.ON_ROUTE_YARDS)
    if named then
      local better
      if not best then
        better = true
      elseif detour and bestDetour then
        better = detour < bestDetour
      elseif detour or bestDetour then
        better = detour ~= nil
      else
        better = zone == here
      end
      if better then
        best, bestZone, bestDetour = spot, zone, detour
      end
    end
  end
  return best, bestZone, bestDetour
end

-- Planner hook. Returns nil (nothing due, or this reminder was skipped /
-- marked done) or { reminder, step, inZone, passing, offRoute }. `step` is
-- the recorded trainer Trainer.pickSpot chose; inZone when it is in the
-- player's zone (only then can it become the step), passing otherwise.
-- offRoute is its detour in yards when that is over ON_ROUTE_YARDS.
function Trainer.planStep(world, progress, current)
  local r = Trainer.reminder(world)
  if not r then
    return nil
  end
  local out = { reminder = r }
  if not r.exact then
    return out
  end
  local id = "tl-train-" .. tostring(r.top)
  if progress and ((progress.skipped and progress.skipped[id]) or (progress.forceDone and progress.forceDone[id])) then
    return nil
  end
  local spots = world.trainer and world.trainer.spots
  if type(spots) ~= "table" then
    return out
  end
  local spot, zone, detour = Trainer.pickSpot(world, spots, current)
  if not spot then
    return out
  end
  local here = zoneOf(world.mapID)
  if zone == here then
    out.inZone = true
  else
    out.passing = true
  end
  if detour and detour > Trainer.ON_ROUTE_YARDS then
    out.offRoute = math.floor(detour + 0.5)
  end
  local city = spot.map or "your trainer"
  out.step = {
    id = id,
    kind = "train",
    title = "Train at " .. city,
    text = r.text,
    optional = true,
    trainer = true,
    where = { mapID = spot.mapID, x = spot.x, y = spot.y, map = spot.map, npc = spot.npc },
  }
  return out
end

-- 0.17.29 /tl trainer: chat lines. With the trainer window open: which
-- API branch answers, the raw trainer-type answers, the service count and
-- the first 5 rows unparsed. Closed: the stored record and visit level.
local function raw(v)
  local C = ns.Compat
  if C and C.isSecret and C.isSecret(v) then
    return "<secret>"
  end
  if type(v) == "string" then
    return '"' .. v .. '"'
  end
  return tostring(v)
end

function Trainer.diagnose()
  local C = ns.Compat
  local lines = {}
  if Trainer.windowOpen and C and C.trainerProbe then
    local p = C.trainerProbe(5)
    lines[#lines + 1] = "Trainer window: API " .. (p.branch or "none")
      .. ", kind " .. (C.trainerKind and C.trainerKind() or "?")
    lines[#lines + 1] = "  C_Trainer.GetTrainerType " .. (p.hasGetType and raw(p.getType) or "absent")
      .. ", IsTradeskillTrainer " .. (p.hasIsTradeskill and raw(p.isTradeskill) or "absent")
    lines[#lines + 1] = "  " .. raw(p.count) .. " services listed"
    for i = 1, #p.rows do
      local r = p.rows[i]
      local vals = {}
      for j = 1, 5 do
        vals[j] = raw(r.info[j])
      end
      lines[#lines + 1] = string.format("  %d: info(%s) level %s cost %s", i,
        table.concat(vals, ", "), raw(r.level), raw(r.cost))
    end
    local services, listed = C.trainerServices()
    lines[#lines + 1] = string.format("  parsed %d of %s rows", services and #services or 0, raw(listed))
    return lines
  end
  local db = charDB()
  local rec = db and db.trainer
  if type(rec) ~= "table" then
    lines[#lines + 1] = "Trainer: no visit recorded. Open your class trainer and run /tl trainer there."
    return lines
  end
  local list = type(rec.services) == "table" and (#rec.services .. " services") or "no readable list"
  lines[#lines + 1] = string.format("Trainer: visit at level %s, %s", tostring(rec.visit or rec.level), list)
  local due = Trainer.dueSpells(rec, C and C.playerLevel and C.playerLevel() or rec.level)
  lines[#lines + 1] = "  due now: " .. (#due > 0 and spellList(due, 4) or "nothing")
  return lines
end
