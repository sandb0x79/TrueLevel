--[[
  Class trainer reminders (0.9.0).

  No per-class spell tables. What TrueLevel knows about your spells comes
  from the trainer window itself: TRAINER_SHOW records every service the
  trainer lists (name, rank, required level, cost, available / unavailable
  / used) per character, plus where that trainer stands. Later reminders
  then name the exact new spells and their total cost.

  Before any visit is recorded, the only reminder is the generic
  "New spells at your class trainer" (classic trains on even levels).
  Riding gets a one-line reminder at level 40.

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

-- TRAINER_SHOW / TRAINER_UPDATE: store the listed services and this
-- trainer's spot. Profession trainers are ignored. Returns the record.
function Trainer.capture(level)
  local C = ns.Compat
  local db = charDB()
  if not db or not C or not C.trainerServices then
    return nil
  end
  if C.isTradeskillTrainer and C.isTradeskillTrainer() then
    return nil
  end
  local services = C.trainerServices()
  if not services or #services == 0 then
    return nil
  end
  local rec = type(db.trainer) == "table" and db.trainer or {}
  rec.services = services
  rec.level = level or (C.playerLevel and C.playerLevel()) or rec.level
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

-- Recorded services not yet learned whose level is at most `level`.
-- Returns list, total cost, highest required level.
function Trainer.dueSpells(rec, level)
  local out, cost, top = {}, 0, 0
  if type(rec) ~= "table" or type(rec.services) ~= "table" or not level then
    return out, cost, top
  end
  for i = 1, #rec.services do
    local s = rec.services[i]
    if s.state ~= "used" and s.level and s.level <= level then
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

-- Current reminder or nil:
--   { exact = true, spells, cost, top, text }  from a recorded visit
--   { generic = true, text }                   before any visit
function Trainer.reminder(world)
  if not world or not world.level or not Trainer.enabled() then
    return nil
  end
  local rec = world.trainer
  if type(rec) == "table" and type(rec.services) == "table" then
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
  if type(rec) == "table" and type(rec.services) == "table" then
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

-- Planner hook. Returns nil (nothing due, or this reminder was skipped /
-- marked done) or { reminder, step, inZone, passing }. `step` is set only
-- with a recorded trainer spot in the player's zone (inZone) or in the
-- zone of the current step (passing).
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
  local here = world.mapID
  if ns.Planner and ns.Planner.zoneMapID then
    here = ns.Planner.zoneMapID(world.mapID) or world.mapID
  end
  local spot = here and spots[here]
  if spot then
    out.inZone = true
  else
    local dest = current and current.where and current.where.mapID
    spot = dest and spots[dest]
    out.passing = spot and true or nil
  end
  if not spot or not spot.x then
    return out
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
