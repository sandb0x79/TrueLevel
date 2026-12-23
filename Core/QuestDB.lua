--[[
  Compact Forever quest DB (generated). Runtime helpers only; the tables
  themselves live in DB/*.lua. See tools/SOURCES.md for provenance.
]]

local ns = TrueLevel
local QuestDB = {}
ns.QuestDB = QuestDB

local RACE_BIT = {
  Human = 1,
  Orc = 2,
  Dwarf = 4,
  NightElf = 8,
  Scourge = 16,
  Undead = 16,
  Tauren = 32,
  Gnome = 64,
  Troll = 128,
}
local CLASS_BIT = {
  WARRIOR = 1,
  PALADIN = 2,
  HUNTER = 4,
  ROGUE = 8,
  PRIEST = 16,
  DEATHKNIGHT = 32,
  SHAMAN = 64,
  MAGE = 128,
  WARLOCK = 256,
  DRUID = 1024,
}

local FLAG_DUNGEON = 1
local FLAG_REPEATABLE = 2

local function bitset(mask, bit)
  mask = tonumber(mask) or 0
  bit = tonumber(bit) or 0
  if bit <= 0 then
    return false
  end
  return math.floor(mask / bit) % 2 == 1
end

function QuestDB.ready()
  return ns._QD and type(ns._QD.Q) == "table"
end

-- Hot: called thousands of times per re-plan, so QuestDB.ready() is inlined.
function QuestDB.row(id)
  local QD = id and ns._QD
  local Q = QD and QD.Q
  if type(Q) ~= "table" then
    return nil
  end
  return Q[id]
end

-- Sparse: missing P[id] means server-db (0). 1 questie, 2 recorded, 3 manual.
function QuestDB.provenance(id)
  if not id or not QuestDB.ready() then
    return nil
  end
  if not QuestDB.row(id) then
    return nil
  end
  if ns._QD.P and ns._QD.P[id] then
    return ns._QD.P[id]
  end
  return 0
end

function QuestDB.name(id)
  local q = QuestDB.row(id)
  return q and q[1] or nil
end

function QuestDB.mapName(mapID)
  if ns._QD and ns._QD.mapName and mapID then
    return ns._QD.mapName[mapID]
  end
  return nil
end

function QuestDB.factionOf(races)
  races = tonumber(races) or 0
  if races == 0 then
    return nil
  end
  local a = bitset(races, 1) or bitset(races, 4) or bitset(races, 8) or bitset(races, 64) or bitset(races, 4294967296)
  local h = bitset(races, 2) or bitset(races, 16) or bitset(races, 32) or bitset(races, 128) or bitset(races, 8589934592)
  if a and not h then
    return "Alliance"
  end
  if h and not a then
    return "Horde"
  end
  return nil
end

function QuestDB.hasFlag(id, bit)
  local q = QuestDB.row(id)
  if not q then
    return false
  end
  return bitset(q[7], bit)
end

function QuestDB.isDungeon(id)
  return QuestDB.hasFlag(id, FLAG_DUNGEON)
end

function QuestDB.isRepeatable(id)
  return QuestDB.hasFlag(id, FLAG_REPEATABLE)
end

-- 0.17.53: the server tags the quest Elite (quest_template.Type 1, the
-- "+" after Questie's level). From DB/Elite.lua (tools/build_elite.py).
-- Planner.isEliteStep adds guide steps marked elite and the client's live
-- quest tag; that is the predicate the planner, Automate and Display share.
function QuestDB.isElite(id)
  return id ~= nil and ns._QD ~= nil and ns._QD.EL ~= nil and ns._QD.EL[id] == true
end

-- 0.17.50: a battleground quest needs a battleground or its marks, so it
-- is never a route pickup or an auto-accept, and in the log it is skipped
-- like a dungeon quest. From data, not titles: the quest's zone is a
-- battleground map (Alterac Valley, Warsong Gulch, Arathi Basin, and the
-- Darkspear Islands, Forever's PvP island, 2524), or an
-- objective item is a battleground mark (Concerted Efforts in Ironforge).
-- Alterac Mountains (1416) is ordinary questing and is not caught.
-- The one predicate the planner, Automate and Cleanup share.
local BATTLEGROUND_MAP = { [1459] = true, [1460] = true, [1461] = true, [2524] = true }
local BATTLEGROUND_MARK = { [20558] = true, [20559] = true, [20560] = true }

function QuestDB.isBattleground(id)
  local q = QuestDB.row(id)
  if not q then
    return false
  end
  if BATTLEGROUND_MAP[q[6]] then
    return true
  end
  local items = q[19]
  if type(items) == "table" then
    for i = 1, #items do
      if BATTLEGROUND_MARK[items[i]] then
        return true
      end
    end
  end
  return false
end

-- 0.17.51: an Ahn'Qiraj War Effort quest (the supply collections and the
-- Commendation Signet turn-ins) needs the war effort NPCs, which Forever
-- does not run, so it is kept out exactly like a battleground quest: never
-- a route pickup or an auto-accept, skipped in the log, and a ready one
-- still turns in. From data: Questie's AQWarEffortQuests list
-- (ns._QD.WE, built by tools/build_events.lua into DB/Events.lua), or an
-- objective item is a Commendation Signet, so a signet row Questie does
-- not list is caught too. Every site that calls isBattleground calls this.
local COMMENDATION_SIGNET = { [21436] = true, [21438] = true } -- Alliance, Horde

function QuestDB.isWarEffort(id)
  local q = QuestDB.row(id)
  if not q then
    return false
  end
  if ns._QD and ns._QD.WE and ns._QD.WE[id] then
    return true
  end
  local items = q[19]
  if type(items) == "table" then
    for i = 1, #items do
      if COMMENDATION_SIGNET[items[i]] then
        return true
      end
    end
  end
  return false
end

-- 0.17.59: a quest Questie's own blacklist hides on Forever (Season of
-- Discovery quests such as Dragonslayer's Helm 78132 from Alonso, later
-- expansion rows, duplicates, quests not in the game). Nobody offers it, so
-- it is kept out exactly like a War Effort quest: never a route pickup or an
-- auto-accept, skipped in the log, and a ready one still turns in. From
-- data only: ns._QD.HID, built by tools/build_events.lua into
-- DB/Events.lua from QuestieQuestBlacklist:Load() evaluated for Forever.
-- Every site that calls isWarEffort calls this.
function QuestDB.isQuestieHidden(id)
  if not QuestDB.row(id) then
    return false
  end
  return (ns._QD and ns._QD.HID and ns._QD.HID[id]) == true
end

function QuestDB.raceOk(races, raceFile)
  races = tonumber(races) or 0
  if races == 0 or not raceFile then
    return true
  end
  local bit = RACE_BIT[raceFile]
  if not bit then
    return true
  end
  return bitset(races, bit)
end

function QuestDB.classOk(classes, classFile)
  classes = tonumber(classes) or 0
  if classes == 0 or not classFile then
    return true
  end
  local bit = CLASS_BIT[classFile]
  if not bit then
    return true
  end
  return bitset(classes, bit)
end

-- How many known classes a RequiredClasses mask names.
local function classCount(mask)
  mask = tonumber(mask) or 0
  local n = 0
  for _, bit in pairs(CLASS_BIT) do
    if bitset(mask, bit) then
      n = n + 1
    end
  end
  return n
end

-- 0.14.0 class quests. A quest with a RequiredClasses mask (cMaNGOS
-- quest_template, Questie gap-fill) is a class quest. 0.17.30: only when
-- the mask names 1 or 2 classes. A mask of 3 or more (Winter Veil's
-- "A Gently Shaken Gift", 1490) is an event or misc quest, not a class
-- quest; it still obeys classOk everywhere.
function QuestDB.isClassMask(mask)
  local n = classCount(mask)
  return n >= 1 and n <= 2
end

function QuestDB.isClassQuest(id)
  local q = QuestDB.row(id)
  return q and QuestDB.isClassMask(q[5]) or false
end

-- 0.17.30: faction home zones (uiMapID, ns._QD.mapName): capitals and
-- starting zones. Contested zones are absent and infer nothing.
local HOME_FACTION = {
  [1454] = "Horde", -- Orgrimmar
  [1411] = "Horde", -- Durotar
  [1456] = "Horde", -- Thunder Bluff
  [1412] = "Horde", -- Mulgore
  [1458] = "Horde", -- Undercity
  [1420] = "Horde", -- Tirisfal Glades
  [1421] = "Horde", -- Silverpine Forest
  [1413] = "Horde", -- The Barrens
  [2524] = "Horde", -- Darkspear Islands
  [1453] = "Alliance", -- Stormwind City
  [1429] = "Alliance", -- Elwynn Forest
  [1455] = "Alliance", -- Ironforge
  [1426] = "Alliance", -- Dun Morogh
  [1457] = "Alliance", -- Darnassus
  [1438] = "Alliance", -- Teldrassil
  [1432] = "Alliance", -- Loch Modan
  [1436] = "Alliance", -- Westfall
  [1439] = "Alliance", -- Darkshore
}

-- "Alliance", "Horde" or nil (contested or unknown zone).
function QuestDB.homeFaction(mapID)
  return mapID and HOME_FACTION[mapID] or nil
end

-- May a player of world.faction take this pickup? A races mask that names
-- a faction is QuestDB.eligible's job. With any mask that names no faction
-- (races 0, all-race masks like 255), the quest row's own zone decides,
-- else the placed step's zone: a home zone of the other faction drops it.
-- Unknown player faction or a contested zone: true, nothing is guessed.
function QuestDB.pickupFactionOk(id, step, world)
  local q = QuestDB.row(id)
  if not q or QuestDB.factionOf(q[4]) or not world or not world.faction then
    return true
  end
  local zone = q[6]
  if not zone or zone == 0 then
    zone = step and step.where and step.where.mapID
  end
  local home = QuestDB.homeFaction(zone)
  return not home or home == world.faction
end

-- True unless the DB row names other classes or races than the player's.
-- Unknown quest, unknown class or race (secret or missing): true, no filter.
function QuestDB.classRaceOk(id, world)
  local q = QuestDB.row(id)
  if not q then
    return true
  end
  world = world or {}
  return QuestDB.raceOk(q[4], world.race) and QuestDB.classOk(q[5], world.class)
end

local classIds -- [classFile] = { questId, ... }, built once per class
local classPred -- [questId] = { class quests whose next is questId }

-- Specs that swap ns._QD call this so the lazy class caches rebuild.
function QuestDB.resetCaches()
  classIds = nil
  classPred = nil
end

local function classQuestIds(classFile)
  classIds = classIds or {}
  if classIds[classFile] then
    return classIds[classFile]
  end
  local bit = CLASS_BIT[classFile]
  local list = {}
  if bit then
    for id, q in pairs(ns._QD.Q) do
      local mask = tonumber(q[5]) or 0
      if QuestDB.isClassMask(mask) and bitset(mask, bit) then
        list[#list + 1] = id
      end
    end
    table.sort(list)
  end
  classIds[classFile] = list
  return list
end

-- A class chain is offered from its head: a class quest whose predecessor
-- (a class quest naming it as next) is not done waits for that one, so
-- Speak with Ruga is the line, not Ruga's Trial as well. A /tl skip'd
-- predecessor still holds the chain (fix/skip-cascade); a live offer of
-- the follower releases it, the same as QuestDB.prereqsOpen.
local function waitsOnClassPred(id, world)
  if not classPred then
    classPred = {}
    for pid, q in pairs(ns._QD.Q) do
      local nxt = tonumber(q[8]) or 0
      if nxt ~= 0 and QuestDB.isClassMask(q[5]) then
        classPred[nxt] = classPred[nxt] or {}
        classPred[nxt][#classPred[nxt] + 1] = pid
      end
    end
  end
  local preds = classPred[id]
  if not preds then
    return false
  end
  local A = ns.Availability
  if A and A.offeredNow and A.offeredNow(id, world) then
    return false
  end
  for i = 1, #preds do
    local p = preds[i]
    if QuestDB.classRaceOk(p, world) and not (world.completed and world.completed[p]) then
      return true
    end
  end
  return false
end

-- Takeable quests for the player's own class, anywhere in the world, as
-- accept steps with a giver position. Empty when the class is unknown.
-- Same gates as QuestDB.candidates (faction, race, level, prereqs,
-- exclusive, breadcrumb, dungeon, repeatable) plus skipped, Later, grey,
-- chain head first (waitsOnClassPred), and 0.17.30 a races-0 pickup in the
-- other faction's home zone dropped (pickupFactionOk). Every class hint
-- (Planner.classOffers, classLines, bestClassStep) is built from this list.
function QuestDB.classOffers(world, skippedQuests)
  local out = {}
  if not QuestDB.ready() or not world or not CLASS_BIT[world.class or ""] then
    return out
  end
  local P = ns.Planner
  local ids = classQuestIds(world.class)
  for i = 1, #ids do
    local id = ids[i]
    local take = not (world.completed and world.completed[id])
      and not (world.onQuest and world.onQuest[id])
      and not (skippedQuests and skippedQuests[id])
      and QuestDB.eligible(id, world)
      and not QuestDB.isDungeon(id)
      and not QuestDB.isBattleground(id)
      and not QuestDB.isWarEffort(id)
      and not QuestDB.isQuestieHidden(id)
      and not QuestDB.isRepeatable(id)
      and not QuestDB.exclusiveBlocked(id, world)
      and not QuestDB.breadcrumbGone(id, world)
      and QuestDB.prereqsOpen(id, world)
      and not waitsOnClassPred(id, world)
    if take then
      local step = QuestDB.makeStep("accept", id, world)
      if step and step.where and step.where.mapID
        and QuestDB.pickupFactionOk(id, step, world)
        and not (P and P.isDeferred and P.isDeferred(step, world))
        and not (P and P.isGrey and P.isGrey(step, world)) then
        step.classQuest = true
        out[#out + 1] = step
      end
    end
  end
  return out
end

-- Pickups a giver only offers to a character who has a profession.
-- 0.17.39: DB/QuestSkills.lua (tools/build_skills.lua, Questie field 18)
-- gives questID -> { skillLineId, value } for every quest; only skill lines
-- in Compat.PROFESSIONS gate (weapon skills and riding never do), and only
-- on having the profession, since Compat.readSkills reports no levels.
-- SKILL_BY_TITLE (0.17.32) is the fallback for a quest with no data row,
-- keyed by title so one row covers every zone's copy. Values are the
-- lowercase skill-line name Compat.skillNames reports.
QuestDB.SKILL_BY_TITLE = {
  ["Camping 101: Alchemy"] = "alchemy",
  ["Camping 101: Blacksmithing"] = "blacksmithing",
  ["Camping 101: Enchanting"] = "enchanting",
  ["Camping 101: Engineering"] = "engineering",
  ["Camping 101: Herbalism"] = "herbalism",
  ["Camping 101: Leatherworking"] = "leatherworking",
  ["Camping 101: Mining"] = "mining",
  ["Camping 101: Skinning"] = "skinning",
  ["Camping 101: Tailoring"] = "tailoring",
  ["Camping 101: Cooking"] = "cooking",
  ["Camping 101: First Aid"] = "first aid",
  ["Camping 101: Fishing"] = "fishing",
}

-- Profession name (lowercase) for a skill-line ID, or nil when the ID is
-- not a profession TrueLevel can read.
local function professionName(skillLine)
  local C = ns.Compat
  local list = C and C.PROFESSIONS or {}
  for i = 1, #list do
    if list[i].skillLine == skillLine then
      return list[i].name
    end
  end
  return nil
end

-- The profession a pickup needs (lowercase name), or nil. A data row wins,
-- even when its skill is not a profession (then nothing is needed).
function QuestDB.requiredSkill(id)
  local data = ns._QD and ns._QD.SK and ns._QD.SK[id]
  if data then
    return professionName(data[1])
  end
  local q = QuestDB.row(id)
  return q and QuestDB.SKILL_BY_TITLE[q[1]] or nil
end

-- True unless the quest needs a skill and world.skills (a set of lowercase
-- skill names, nil when the client could not say) lacks it. Unknown skills
-- gate nothing.
function QuestDB.skillOk(id, world)
  local skills = world and world.skills
  if type(skills) ~= "table" then
    return true
  end
  local need = QuestDB.requiredSkill(id)
  return need == nil or skills[need] == true
end

--[[
  0.17.34 fix/skill-objectives: "Raise your <skill> skill to <N>" objectives.
  The player advances one by crafting, gathering or swinging a weapon, which
  works anywhere, so it is never a route step: the planner leaves out a
  Complete step whose only open objectives are skill raises, and the window
  shows a side line per such objective instead (Display.skillLine). A quest
  with other open objectives keeps its step for those.

  Detection reads the log objective text. Neither source has a structural
  signal: the generated DB encodes the objective as a creature objective on
  the quest's own trainer (Camping 101: First Aid lists Thamner Pol, its
  ender, in q[17]), and the client objective carries no skill type. English
  patterns, matched case-insensitively; a pattern captures skill, level.
]]
QuestDB.SKILL_OBJECTIVE_PATTERNS = {
  "raise your (.-) skill to (%d+)",
}

-- How the player raises a skill, for the side line's "(<verb> anywhere)".
-- Skills not listed (weapon skills, unknown ones) read "(anywhere)".
QuestDB.SKILL_VERB = {
  alchemy = "craft", blacksmithing = "craft", enchanting = "craft",
  engineering = "craft", leatherworking = "craft", tailoring = "craft",
  jewelcrafting = "craft", inscription = "craft", ["first aid"] = "craft",
  cooking = "cook", fishing = "fish",
  herbalism = "gather", mining = "gather", skinning = "gather",
}

-- The skill (lowercase) and level an objective asks for, or nil when it is
-- not a skill raise.
function QuestDB.skillObjective(o)
  local text = type(o) == "table" and o.text
  if type(text) ~= "string" or text == "" then
    return nil
  end
  local lower = text:lower()
  for i = 1, #QuestDB.SKILL_OBJECTIVE_PATTERNS do
    local skill, level = lower:match(QuestDB.SKILL_OBJECTIVE_PATTERNS[i])
    if skill and skill ~= "" then
      return skill, tonumber(level)
    end
  end
  return nil
end

-- The quest's unfinished skill-raise objectives as { skill, level } (empty
-- when none), and whether any other objective is still open.
function QuestDB.openSkillObjectives(id, world)
  local q = id and world and world.onQuest and world.onQuest[id]
  local out, otherOpen = {}, false
  if type(q) ~= "table" or q.complete or type(q.objectives) ~= "table" then
    return out, otherOpen
  end
  for i = 1, #q.objectives do
    local o = q.objectives[i]
    if type(o) == "table" and not o.finished then
      local skill, level = QuestDB.skillObjective(o)
      if skill then
        out[#out + 1] = { skill = skill, level = level }
      else
        otherOpen = true
      end
    end
  end
  return out, otherOpen
end

-- True when the quest is in the log and every open objective is a skill
-- raise: there is nothing to route to until the skill is reached.
function QuestDB.onlySkillObjectivesOpen(id, world)
  local open, otherOpen = QuestDB.openSkillObjectives(id, world)
  return #open > 0 and not otherOpen
end

-- Every open skill-raise objective in the log, sorted by quest id, as
-- { quest, title, skill, level }.
function QuestDB.skillReminders(world)
  local out = {}
  if not world or type(world.onQuest) ~= "table" then
    return out
  end
  local ids = {}
  for id in pairs(world.onQuest) do
    if type(id) == "number" then
      ids[#ids + 1] = id
    end
  end
  table.sort(ids)
  for i = 1, #ids do
    local id = ids[i]
    local open = QuestDB.openSkillObjectives(id, world)
    for j = 1, #open do
      out[#out + 1] = {
        quest = id,
        title = QuestDB.name(id) or ("Quest " .. id),
        skill = open[j].skill,
        level = open[j].level,
      }
    end
  end
  return out
end

function QuestDB.eligible(id, world)
  local q = QuestDB.row(id)
  if not q then
    return false
  end
  world = world or {}
  -- A quest already in the log stays eligible; the gate is for pickups.
  if not (world.onQuest and world.onQuest[id]) and not QuestDB.skillOk(id, world) then
    return false
  end
  -- 0.17.39: a world-event pickup only while its event runs.
  if not (world.onQuest and world.onQuest[id]) and QuestDB.eventHidden(id, world) then
    return false
  end
  local fac = QuestDB.factionOf(q[4])
  if fac and world.faction and fac ~= world.faction then
    return false
  end
  if not QuestDB.raceOk(q[4], world.race) then
    return false
  end
  if not QuestDB.classOk(q[5], world.class) then
    return false
  end
  local minL = q[3] or 0
  if world.level and minL > 0 and world.level < minL then
    return false
  end
  local qL = q[2] or 0
  if world.level and qL > 0 and qL > world.level + 5 then
    return false
  end
  return true
end

--[[
  World-event quests (0.17.39). DB/Events.lua (tools/build_events.lua, from
  Questie's holiday lists and its Scourge Invasion list) maps a quest ID to
  { event, fromDay/Month, toDay/Month }. The snapshot puts the events the
  client calendar shows today in world.events (a set of event names) and
  today's date in world.today ({ month, day }). No calendar answer means
  world.events is nil, and an unknown event counts as not running: a missing
  seasonal giver costs more than a missed seasonal quest. A quest in the log
  is never hidden (the callers check the log first).
]]

-- Calendar holiday titles name the event in their own words ("Feast of
-- Winter Veil", "Midsummer Fire Festival"): one lowercase fragment per event.
-- English only: on a client in another language no title matches, so every
-- event reads as not running (hidden) unless its texture matches below.
-- Fragments use a plain apostrophe; titles are normalised to it first.
QuestDB.EVENT_TITLES = {
  ["Winter Veil"] = "winter veil",
  ["Darkmoon Faire"] = "darkmoon",
  ["Lunar Festival"] = "lunar festival",
  ["Love is in the Air"] = "love is in the air",
  ["Children's Week"] = "children's week",
  ["Midsummer"] = "midsummer",
  ["Harvest Festival"] = "harvest festival",
  ["Hallow's End"] = "hallow's end",
  ["Scourge Invasion"] = "scourge invasion",
  ["Noblegarden"] = "noblegarden",
  ["Brewfest"] = "brewfest",
  ["Pilgrim's Bounty"] = "pilgrim's bounty",
  ["Day of the Dead"] = "day of the dead",
}

-- Holiday textures (GetHolidayInfo().texture file IDs) that name an event
-- in any language. Only the Darkmoon Faire ones are known: Questie's
-- DMF_CALENDAR_ICON_TEXTURES (Holidays/QuestieEvent.lua, start, ongoing and
-- end). Calendar event IDs are not used: no verified list exists offline.
QuestDB.EVENT_TEXTURES = {
  [235446] = "Darkmoon Faire",
  [235447] = "Darkmoon Faire",
  [235448] = "Darkmoon Faire",
}

-- The event a quest belongs to, or nil for an ordinary quest.
function QuestDB.eventOf(id)
  local ev = ns._QD and ns._QD.EV and ns._QD.EV[id]
  return ev and ev[1] or nil
end

-- Calendar holidays to a set of event names. Each entry is a title string
-- or a { title, texture } table (Compat.calendarHolidays). Nil in, nil out.
function QuestDB.eventsFromTitles(titles)
  if type(titles) ~= "table" then
    return nil
  end
  local set = {}
  for i = 1, #titles do
    local entry = titles[i]
    local title = type(entry) == "table" and entry.title or entry
    local texture = type(entry) == "table" and entry.texture or nil
    if texture and QuestDB.EVENT_TEXTURES[texture] then
      set[QuestDB.EVENT_TEXTURES[texture]] = true
    end
    local t = type(title) == "string" and string.lower(title) or ""
    -- The typographic apostrophe (U+2019) some clients use in "Hallow's End".
    t = string.gsub(t, "\226\128\153", "'")
    for event, frag in pairs(QuestDB.EVENT_TITLES) do
      if string.find(t, frag, 1, true) then
        set[event] = true
      end
    end
  end
  return set
end

-- "d/m" to a comparable month * 100 + day.
local function dayKey(dm)
  local slash = type(dm) == "string" and string.find(dm, "/", 1, true)
  local d = slash and tonumber(string.sub(dm, 1, slash - 1))
  local m = slash and tonumber(string.sub(dm, slash + 1))
  return d and m and (m * 100 + d) or nil
end

-- Is today inside a quest's own window? A window may wrap the new year.
local function inWindow(from, to, today)
  local a, b = dayKey(from), dayKey(to)
  if not a or not b then
    return true
  end
  if type(today) ~= "table" or not today.month or not today.day then
    return false
  end
  local k = today.month * 100 + today.day
  if a <= b then
    return k >= a and k <= b
  end
  return k >= a or k <= b
end

-- True when the quest is an event quest and its event is not known to be
-- running today (or today is outside the quest's own window).
function QuestDB.eventHidden(id, world)
  local ev = ns._QD and ns._QD.EV and ns._QD.EV[id]
  if not ev then
    return false
  end
  local events = world and world.events
  if type(events) ~= "table" or not events[ev[1]] then
    return true
  end
  return not inWindow(ev[2], ev[3], world.today)
end

function QuestDB.prereqsMet(id, world)
  local q = QuestDB.row(id)
  if not q then
    return false
  end
  world = world or {}
  local completed = world.completed or {}
  local preG = q[15]
  if type(preG) == "table" then
    for i = 1, #preG do
      if not completed[preG[i]] then
        return false
      end
    end
  end
  local preS = q[14]
  if type(preS) == "table" and #preS > 0 then
    local any = false
    for i = 1, #preS do
      if completed[preS[i]] then
        any = true
        break
      end
    end
    if not any then
      return false
    end
  end
  return true
end

-- First prerequisite still missing: an all-of (field 15) entry, else the
-- first any-of (field 14) entry. Only names the wait; prereqsMet decides.
local function firstMissingPrereq(row, completed)
  completed = completed or {}
  if type(row[15]) == "table" then
    for i = 1, #row[15] do
      if not completed[row[15][i]] then
        return row[15][i]
      end
    end
  end
  if type(row[14]) == "table" then
    return row[14][1]
  end
  return nil
end

-- The one prerequisite gate every pickup path uses (Planner.dbPrereqsMet,
-- QuestDB.candidates, classOffers, explainAccept, Availability.pickupBlocked).
-- world.completed can miss a quest and Forever's prereqs can differ from
-- the DB, so the DB lists yield to one kind of evidence: a quest the game
-- is offering (Availability.offeredNow) is takeable. Matched by quest id
-- only: titles collide on DB chains (People's Militia 12/13/14, Paval
-- Reethe 1252/1259, Black Shield 1253/1319/1320).
-- A /tl skip'd prerequisite does NOT count as done (fix/skip-cascade):
-- skipping Jungle Secrets made every quest after it in the chain a
-- phantom pickup, one skip after another. A skip hides that one quest;
-- its followers wait until the giver actually offers them.
-- Returns true, or false plus the first missing prerequisite id.
-- A quest the DB does not know is not gated.
function QuestDB.prereqsOpen(id, world)
  local q = id and QuestDB.row(id)
  if not q then
    return true
  end
  world = world or {}
  local A = ns.Availability
  if A and A.offeredNow and A.offeredNow(id, world) then
    return true
  end
  if QuestDB.prereqsMet(id, world) then
    return true
  end
  return false, firstMissingPrereq(q, world.completed)
end

-- "Jungle Secrets", or "Jungle Secrets (skipped)" when the player /tl
-- skip'd it, so /tl why and /tl avail say why the follower still waits.
function QuestDB.prereqName(pid, skippedQuests)
  local name = QuestDB.name(pid) or ("#" .. tostring(pid))
  if skippedQuests and skippedQuests[pid] then
    return name .. " (skipped)"
  end
  return name
end

function QuestDB.exclusiveBlocked(id, world)
  local q = QuestDB.row(id)
  if not q then
    return false
  end
  world = world or {}
  local excl = q[16]
  if type(excl) ~= "table" then
    return false
  end
  for i = 1, #excl do
    local other = excl[i]
    if world.completed and world.completed[other] then
      return true
    end
    if world.onQuest and world.onQuest[other] then
      return true
    end
  end
  return false
end

function QuestDB.zoneQuests(mapID)
  if not QuestDB.ready() or not mapID or not ns._QD.Z then
    return nil
  end
  return ns._QD.Z[mapID]
end

local startersByMap
-- map -> { { id, rec } }: starter spawns two or more rectangles hold, filed
-- under each holder and settled when that map is read (questsStartingOn).
local startersHeld

local function addStarterMap(id, ui)
  if not id or not ui then
    return
  end
  local bucket = startersByMap[ui]
  if not bucket then
    bucket = {}
    startersByMap[ui] = bucket
  end
  if not bucket._seen then
    bucket._seen = {}
  end
  if not bucket._seen[id] then
    bucket._seen[id] = true
    bucket[#bucket + 1] = id
  end
end

local function indexStarters()
  if startersByMap or not QuestDB.ready() then
    return
  end
  startersByMap, startersHeld = {}, {}
  local Q, N, O = ns._QD.Q, ns._QD.N, ns._QD.O
  local function walk(ids, lookup, id, zones)
    if type(ids) ~= "table" or not lookup then
      return
    end
    for i = 1, #ids do
      local row = lookup[ids[i]]
      local packed = row and row[2] -- spawn-read: whole-DB starters-per-map index, built once
      if type(packed) == "table" then
        for j = 1, #packed do
          local pts = packed[j][2]
          local x = type(pts) == "table" and pts[1] and pts[1][1]
          local y = type(pts) == "table" and pts[1] and pts[1][2]
          -- 0.17.55 (review): the quest's stored zone when the spawn is on
          -- it, else the spawn's own map; a point several rectangles hold
          -- is settled when its map is read (QuestDB.indexPoint).
          local ui, rec = QuestDB.indexPoint(packed[j][1], x, y, zones)
          if ui then
            addStarterMap(id, ui)
          elseif rec then
            for m in pairs(rec.holders) do
              local list = startersHeld[m] or {}
              startersHeld[m] = list
              list[#list + 1] = { id = id, rec = rec }
            end
          end
        end
      end
    end
  end
  for id, q in pairs(Q) do
    local zones = q[6] and { q[6] } or nil
    walk(q[9], N, id, zones)
    walk(q[10], O, id, zones)
  end
end

-- Quest ids that start on this map. Building the index asks the client
-- nothing; reading a map settles only the points whose rectangles include
-- it (once each per session, settleRecord), so a Darkshire giver whose
-- spawn Deadwind Pass's rectangle also holds is not listed in Deadwind.
function QuestDB.questsStartingOn(mapID)
  indexStarters()
  if not startersByMap or not mapID then
    return nil
  end
  local firm = startersByMap[mapID]
  local held = startersHeld[mapID]
  if not held then
    return firm
  end
  local out, seen = {}, {}
  for i = 1, firm and #firm or 0 do
    out[#out + 1] = firm[i]
    seen[firm[i]] = true
  end
  for i = 1, #held do
    local h = held[i]
    if not seen[h.id] and QuestDB.settleIndexed(h.rec) == mapID then
      seen[h.id] = true
      out[#out + 1] = h.id
    end
  end
  return #out > 0 and out or nil
end

-- Quest ids this NPC starts (field 9). Availability.onDialogue uses it to
-- judge DB-generated pickups, which are not guide steps.
-- 0.17.55: by NPC id alone, from its own index. It used to read the
-- per-map starter index, which files a spawn under the smallest map
-- rectangle holding it: Elaine Carevin (Darkshire 75.3, 48.7) sits in
-- Deadwind Pass's rectangle, so talking to her judged none of her quests
-- and The Hermit was never marked not-offered (1593 quests, 588 givers).
-- Which quests an NPC starts is not a question of where the NPC stands.
local startersByNpc, startersByNpcQ

function QuestDB.startedByNpc(npcId)
  if not npcId or not QuestDB.ready() then
    return {}
  end
  -- Rebuilt when the Q table is swapped (tests load fixtures).
  if not startersByNpc or startersByNpcQ ~= ns._QD.Q then
    startersByNpc, startersByNpcQ = {}, ns._QD.Q
    for id, q in pairs(ns._QD.Q) do
      local starters = q[9]
      if type(starters) == "table" then
        for j = 1, #starters do
          local list = startersByNpc[starters[j]] or {}
          startersByNpc[starters[j]] = list
          list[#list + 1] = id
        end
      end
    end
    for _, list in pairs(startersByNpc) do
      table.sort(list)
    end
  end
  return startersByNpc[npcId] or {}
end

function QuestDB.backbone(faction)
  if not QuestDB.ready() or not ns._QD.backbone then
    return {}
  end
  return ns._QD.backbone[faction] or ns._QD.backbone.Alliance or {}
end

local function boundsRow(ui)
  return ns._QD and ns._QD.B and ui and ns._QD.B[ui] or nil
end

local function inPct(x, y, pad)
  pad = pad or 0
  return x and y and x >= -pad and x <= 100 + pad and y >= -pad and y <= 100 + pad
end

local function pctToWorld(ui, x, y)
  local b = boundsRow(ui)
  if not b or not x or not y then
    return nil
  end
  local cont, left, right, top, bottom = b[1], b[2], b[3], b[4], b[5]
  local sx, ox, sy, oy = b[6], b[7], b[8], b[9]
  local rx, ry = x, y
  if sx and sx ~= 0 then
    rx = (x - (ox or 0)) / sx
  end
  if sy and sy ~= 0 then
    ry = (y - (oy or 0)) / sy
  end
  local dw, dh = left - right, top - bottom
  if math.abs(dw) < 1e-6 or math.abs(dh) < 1e-6 then
    return nil
  end
  local worldY = left - (rx / 100) * dw
  local worldX = top - (ry / 100) * dh
  return worldX, worldY, cont
end

local function worldToPct(ui, worldX, worldY)
  local b = boundsRow(ui)
  if not b or not worldX or not worldY then
    return nil
  end
  local left, right, top, bottom = b[2], b[3], b[4], b[5]
  local sx, ox, sy, oy = b[6], b[7], b[8], b[9]
  local dw, dh = left - right, top - bottom
  if math.abs(dw) < 1e-6 or math.abs(dh) < 1e-6 then
    return nil
  end
  local x = 100 * (left - worldY) / dw
  local y = 100 * (top - worldX) / dh
  if sx then
    x = x * sx + (ox or 0)
  end
  if sy then
    y = y * sy + (oy or 0)
  end
  if not inPct(x, y, 2) then
    return nil
  end
  if x < 0 then x = 0 elseif x > 100 then x = 100 end
  if y < 0 then y = 0 elseif y > 100 then y = 100 end
  return math.floor(x * 10 + 0.5) / 10, math.floor(y * 10 + 0.5) / 10
end

-- 0.16.2: remapPoint depends only on the static bounds table B, yet one
-- re-plan remapped about 1600 spawn points, each a scan over every map of
-- the continent. Answers are kept per (preferMap, ui, x, y) until B is
-- swapped (tests) or the memo reaches REMAP_MEMO_LIMIT points.
QuestDB.REMAP_MEMO_LIMIT = 20000
local remapMemo, remapMemoB, remapMemoSize = {}, nil, 0
QuestDB.remapComputed = 0

local remapPointUncached

-- 0.17.48: which zone holds a point is the client's call. Map rectangles
-- overlap, so the smallest one that holds a point is right for a city in
-- its zone (Stormwind in Elwynn) and wrong for a neighbour: Q79008's
-- turn-in at the Barrens remains read "Dustwallow Marsh", and Valley of
-- Trials NPCs filed on the Barrens map read the Barrens. Only a point two
-- or more rectangles hold is asked about, and only once it is shown or
-- compared (settleRecord, firstPoint). Answers (false for "no answer")
-- are kept per stored (map, x, y) for the session, and
-- QuestDB.clientZoneAsks counts real asks. With the API missing nothing is
-- kept, and the smallest rectangle decides as before. A transient failure
-- (a call erroring or answering nil, say during a loading screen) is kept
-- as a try count { n } and asked again on a later read, at most
-- ZONE_ASK_TRIES times per point, then given up as "no answer".
local clientZones = {}
QuestDB.clientZoneAsks = 0
QuestDB.ZONE_ASK_TRIES = 3

-- Returns zone (or nil) and final: true when the answer is settled for the
-- session, false when it may change (API missing, a transient failure).
local function clientZone(ui, x, y)
  local Compat = ns.Compat
  if not (Compat and Compat.hasZoneAtMapPos and Compat.hasZoneAtMapPos()) then
    return nil, false
  end
  local byUi = clientZones[ui]
  if not byUi then
    byUi = {}
    clientZones[ui] = byUi
  end
  local byX = byUi[x]
  if not byX then
    byX = {}
    byUi[x] = byX
  end
  local hit = byX[y]
  if hit ~= nil and type(hit) ~= "table" then
    return hit or nil, true
  end
  QuestDB.clientZoneAsks = QuestDB.clientZoneAsks + 1
  local zone, transient = Compat.zoneAtMapPos(ui, x, y)
  if not transient then
    byX[y] = zone or false
    return zone, true
  end
  local tries = (hit and hit[1] or 0) + 1
  if tries >= QuestDB.ZONE_ASK_TRIES then
    byX[y] = false
    return nil, true
  end
  byX[y] = { tries }
  return nil, false
end

-- The memoised remap record of a stored point (see remapPointUncached).
local function remapRecord(ui, x, y, preferMap)
  if not ui or type(x) ~= "number" or type(y) ~= "number" or x ~= x or y ~= y then
    return remapPointUncached(ui, x, y, preferMap)
  end
  local B = ns._QD and ns._QD.B
  if B ~= remapMemoB or remapMemoSize >= QuestDB.REMAP_MEMO_LIMIT then
    remapMemo, remapMemoB, remapMemoSize = {}, B, 0
  end
  local byPrefer = remapMemo[preferMap or false]
  if not byPrefer then
    byPrefer = {}
    remapMemo[preferMap or false] = byPrefer
  end
  local byUi = byPrefer[ui]
  if not byUi then
    byUi = {}
    byPrefer[ui] = byUi
  end
  local byX = byUi[x]
  if not byX then
    byX = {}
    byUi[x] = byX
  end
  local hit = byX[y]
  if not hit then
    hit = remapPointUncached(ui, x, y, preferMap)
    byX[y] = hit
    remapMemoSize = remapMemoSize + 1
  end
  return hit
end

-- A remap record: r[1], r[2], r[3] is the smallest rectangle's answer. When
-- two or more rectangles hold the point and preferMap did not decide,
-- r.holders is the set of those maps and r.src the stored point, so
-- settleRecord can ask the client later. A point one rectangle holds needs
-- no ask: the answer could only be that map.
remapPointUncached = function(ui, x, y, preferMap)
  if not ui or not x or not y then
    return { ui, x, y }
  end
  QuestDB.remapComputed = QuestDB.remapComputed + 1
  local worldX, worldY, cont = pctToWorld(ui, x, y)
  if not worldX then
    return { ui, x, y }
  end
  if preferMap and preferMap ~= ui then
    local px, py = worldToPct(preferMap, worldX, worldY)
    if px then
      return { preferMap, px, py }
    end
  end
  local bestUi, bestX, bestY, bestArea
  local firstHolder, holders
  local B = ns._QD and ns._QD.B
  if type(B) == "table" then
    for mapId, b in pairs(B) do
      if b[1] == cont then
        local px, py = worldToPct(mapId, worldX, worldY)
        if px then
          if not firstHolder then
            firstHolder = mapId
          else
            holders = holders or { [firstHolder] = true }
            holders[mapId] = true
          end
          local area = math.abs((b[2] - b[3]) * (b[4] - b[5]))
          if not bestArea or area < bestArea then
            bestUi, bestX, bestY, bestArea = mapId, px, py, area
          end
        end
      end
    end
  end
  if not bestUi then
    return { ui, x, y }
  end
  local r = { bestUi, bestX, bestY }
  if holders then
    r.holders, r.src, r.wx, r.wy = holders, { ui, x, y }, worldX, worldY
  end
  return r
end

-- The label a record shows: the zone the client names when it is one of
-- the rectangles holding the point, else the smallest rectangle. The
-- record keeps a settled answer (r.zone, false for "no answer"); with the
-- API missing or a transient failure nothing is kept (see clientZone).
local function settleRecord(r)
  if not r.holders then
    return r[1], r[2], r[3]
  end
  local z = r.zone
  if z == nil then
    local zone, final = clientZone(r.src[1], r.src[2], r.src[3])
    if not final then
      -- API missing or a transient failure: nothing kept, ask next time.
      return r[1], r[2], r[3]
    end
    z = false
    if zone and zone ~= r[1] and r.holders[zone] then
      local px, py = worldToPct(zone, r.wx, r.wy)
      if px then
        z = { zone, px, py }
      end
    end
    r.zone = z
  end
  if z then
    return z[1], z[2], z[3]
  end
  return r[1], r[2], r[3]
end

-- Barrens' texture covers Dustwallow. If a spawn was assigned to a parent
-- map, re-project onto the quest's zone, else onto the zone the client
-- names, else onto the smallest containing map.
function QuestDB.remapPoint(ui, x, y, preferMap)
  return settleRecord(remapRecord(ui, x, y, preferMap))
end

-- The smallest rectangle's answer alone, never asking the client. The
-- whole-DB indexes (quests starting per map, givers per map) use it: built
-- with remapPoint they would ask about over a thousand points at once.
function QuestDB.remapPointRect(ui, x, y, preferMap)
  local r = remapRecord(ui, x, y, preferMap)
  return r[1], r[2], r[3]
end

-- 0.17.61 (review): the same point on another map, by the bounds table
-- alone: no remap search, no memo entry, no client ask. Returns x, y in
-- percent, or nil when target is on another continent or does not hold
-- the point. The header uses it every redraw (Display.whereLabel), so it
-- must stay this cheap.
function QuestDB.pointOnMap(ui, x, y, target)
  if ui == target then
    return x, y
  end
  local worldX, worldY, cont = pctToWorld(ui, x, y)
  local b = boundsRow(target)
  if not worldX or not b or b[1] ~= cont then
    return nil
  end
  return worldToPct(target, worldX, worldY)
end

-- 0.17.55 (review): where a whole-DB index files one stored spawn point,
-- the rule starterWhere follows. `zones` lists the stored quest zones
-- (q[6]) that apply: a spawn stored on one of them, or inside its
-- rectangle, files there (Elaine Carevin, stored on Duskwood at 75.3,
-- 48.7, is Duskwood, though Deadwind Pass's smaller rectangle holds her
-- too). Otherwise the spawn's own map: returns ui, x, y when one rectangle
-- holds the point, else nil plus the remap record, for the caller to
-- settle (QuestDB.settleIndexed) when a map that holds it is read.
function QuestDB.indexPoint(ui, x, y, zones)
  if type(zones) == "table" then
    for i = 1, #zones do
      if zones[i] == ui then
        return ui, x, y
      end
    end
    for i = 1, #zones do
      local r = remapRecord(ui, x, y, zones[i])
      if r[1] == zones[i] then
        return r[1], r[2], r[3]
      end
    end
  end
  local r = remapRecord(ui, x, y)
  if r.holders then
    return nil, r
  end
  return r[1], r[2], r[3]
end

-- The 0.17.48 settle of an index record from QuestDB.indexPoint: the zone
-- the client names when it is a holder, else the smallest rectangle.
function QuestDB.settleIndexed(r)
  return settleRecord(r)
end

local function playerZoneOf(world)
  local mapID = world and world.mapID
  if ns.Planner and ns.Planner.zoneMapID then
    mapID = ns.Planner.zoneMapID(mapID) or mapID
  end
  return mapID
end

-- 0.16.6: firstPoint remapped every spawn point of a giver or objective on
-- every re-plan (about 3000 remapPoint calls live). The remapped points of
-- one packed DB entry ({ uiMap, points }) depend only on that entry,
-- preferMap and the bounds table B, so they are kept across resolves: weak
-- keys on the entry (static DB data), dropped whenever B is swapped (tests).
-- QuestDB.remappedBuilt counts real builds for the regression guard.
local remappedCache, remappedB = setmetatable({}, { __mode = "k" }), nil
QuestDB.remappedBuilt = 0

local function remappedEntry(entry, preferMap)
  local B = ns._QD and ns._QD.B
  if B ~= remappedB then
    remappedCache, remappedB = setmetatable({}, { __mode = "k" }), B
  end
  local byPrefer = remappedCache[entry]
  if not byPrefer then
    byPrefer = {}
    remappedCache[entry] = byPrefer
  end
  local key = preferMap or false
  local list = byPrefer[key]
  if list then
    return list
  end
  QuestDB.remappedBuilt = QuestDB.remappedBuilt + 1
  list = {}
  local ui0, pts = entry[1], entry[2]
  for j = 1, #pts do
    -- 0.17.48: the shared remap record, so a client answer is kept once.
    list[j] = remapRecord(ui0, pts[j][1], pts[j][2], preferMap)
  end
  byPrefer[key] = list
  return list
end

-- 0.17.48: drops every cached zone label (client answers, remapped points,
-- the starter index), so the next read asks again. For tests that swap
-- C_Map.
function QuestDB.resetZoneLabels()
  clientZones = {}
  remapMemo, remapMemoSize = {}, 0
  remappedCache = setmetatable({}, { __mode = "k" })
  startersByMap, startersHeld = nil, nil
end

-- feat/seen-npc-spots: an NPC's spawn points with the spot the player saw
-- it at (SeenSpots, written on gossip, quest, merchant, trainer and taxi
-- windows) in place of the nearest DB point. The swap happens only when the
-- seen spot is on the same map as that DB point and within
-- SeenSpots.RADIUS yards of it, so a route-walking NPC or a bad read
-- cannot move a point across the zone. Every step where built from an NPC's
-- spawn reads through QuestDB.npcSpawns (packed rows) or QuestDB.npcPoint
-- (one DB point); tests/seen_spots_guard.lua fails on a new site that
-- does not.

-- Yards between two points on one map, or nil without bounds.
local function yardsOnMap(ui, ax, ay, bx, by)
  local wx1, wy1 = pctToWorld(ui, ax, ay)
  local wx2, wy2 = pctToWorld(ui, bx, by)
  if not wx1 or not wx2 then
    return nil
  end
  local dx, dy = wx1 - wx2, wy1 - wy2
  return math.sqrt(dx * dx + dy * dy)
end

-- The seen record for npcId when it may stand in for a DB point at
-- (ui, x, y), else nil.
local function seenFor(npcId, ui, x, y)
  local S = ns.SeenSpots
  local rec = S and S.get and S.get(npcId)
  if not rec or rec.mapID ~= ui then
    return nil
  end
  local yd = yardsOnMap(ui, x, y, rec.x, rec.y)
  if not yd or yd > (S.RADIUS or 0) then
    return nil
  end
  return rec
end

-- One DB point of npcId (a DB/Vendors.lua row): returns mapID, x, y, the
-- seen spot when it passes seenFor.
function QuestDB.npcPoint(npcId, mapID, x, y)
  local rec = seenFor(npcId, mapID, x, y)
  if rec then
    return mapID, rec.x, rec.y
  end
  return mapID, x, y
end

-- Memo per NPC: the substituted list is the same table while the seen
-- record, the DB row and the bounds table are, so remappedEntry's
-- per-entry cache keeps working (a fresh table per call would rebuild it on
-- every re-plan).
local seenMemo = {}

function QuestDB.npcSpawns(npcId)
  local N = ns._QD and ns._QD.N
  local row = N and N[npcId]
  local packed = row and row[2] -- spawn-read: the accessor itself
  if type(packed) ~= "table" then
    return packed
  end
  local S = ns.SeenSpots
  local rec = S and S.get and S.get(npcId)
  if not rec then
    return packed
  end
  local B = ns._QD.B
  local m = seenMemo[npcId]
  if m and m.rec == rec and m.x == rec.x and m.y == rec.y and m.mapID == rec.mapID
    and m.packed == packed and m.B == B and m.radius == S.RADIUS then
    return m.out
  end
  -- The DB point nearest the seen spot, on its map, within the radius.
  local bestE, bestP, bestD
  for e = 1, #packed do
    local ui, pts = packed[e][1], packed[e][2]
    if ui == rec.mapID and type(pts) == "table" then
      for p = 1, #pts do
        local d = yardsOnMap(ui, pts[p][1], pts[p][2], rec.x, rec.y)
        if d and d <= (S.RADIUS or 0) and (not bestD or d < bestD) then
          bestE, bestP, bestD = e, p, d
        end
      end
    end
  end
  local out = packed
  if bestE then
    out = {}
    for e = 1, #packed do
      out[e] = packed[e]
    end
    local pts = {}
    for p = 1, #packed[bestE][2] do
      pts[p] = packed[bestE][2][p]
    end
    pts[bestP] = { rec.x, rec.y }
    out[bestE] = { packed[bestE][1], pts }
  end
  seenMemo[npcId] = { rec = rec, x = rec.x, y = rec.y, mapID = rec.mapID, packed = packed, B = B,
    radius = S.RADIUS, out = out }
  return out
end

-- Tests that swap the seen store or radius.
function QuestDB.resetSeenMemo()
  seenMemo = {}
end

-- An entity's packed spawns: NPCs read through npcSpawns, objects as stored.
local function spawnsOf(lookup, id)
  if lookup == (ns._QD and ns._QD.N) then
    return QuestDB.npcSpawns(id)
  end
  local row = lookup and lookup[id]
  return row and row[2] -- spawn-read: objects only, NPCs took npcSpawns above
end

-- Returns the chosen point and the index into packed it came from, so a
-- caller that pooled several entities can tell whose spawn won.
-- 0.17.48: the client is asked only about points shown or compared: a
-- point whose overlapping rectangles include the player's zone (the
-- client's answer could flip "same zone"), and the point chosen. Any
-- other point is not in the player's zone whatever the client says.
local function firstPoint(packed, world, preferMap)
  if type(packed) ~= "table" then
    return nil
  end
  local playerZone = playerZoneOf(world)
  local best, bestD, bestSame, bestIndex
  for i = 1, #packed do
    local pts = packed[i][2]
    if type(pts) == "table" then
      local list = remappedEntry(packed[i], preferMap)
      for j = 1, #pts do
        local r = list[j]
        local ui, x, y = r[1], r[2], r[3]
        if playerZone and r.holders and r.holders[playerZone] then
          ui, x, y = settleRecord(r)
        end
        local same = playerZone and ui == playerZone
        local d = 9999
        if same and world and world.x and x then
          d = ns.Util.distance(world.x, world.y, x, y) or 9999
        end
        if same then
          if not bestSame or d < (bestD or 9999) then
            bestSame = true
            bestD = d
            best = r
            bestIndex = i
          end
        elseif not bestSame then
          if not best then
            best = r
            bestIndex = i
          end
        end
      end
    end
  end
  if not best then
    return nil
  end
  do
    local ui, x, y = settleRecord(best)
    best = { mapID = ui, x = x, y = y }
  end
  best.map = QuestDB.mapName(best.mapID)
  return best, bestIndex
end

-- 0.17.41: pools every spawn of every id and returns the chosen point plus
-- the id whose spawn it is. Naming ids[1] instead sent Report to Gryan
-- Stoutmantle (109) to Marshal Dughan's spot as "Farmer Saldean".
local function entityWhere(ids, lookup, world, preferMap)
  if type(ids) ~= "table" or not lookup then
    return nil
  end
  local packedAll, owner = {}, {}
  for i = 1, #ids do
    local packed = spawnsOf(lookup, ids[i])
    if packed then
      for j = 1, #packed do
        packedAll[#packedAll + 1] = packed[j]
        owner[#packedAll] = ids[i]
      end
    end
  end
  local w, index = firstPoint(packedAll, world, preferMap)
  if not w then
    return nil
  end
  return w, owner[index]
end

-- An NPC giver or ender point carries npcId: the NPC whose spawn it is.
local function npcWhere(ids, world, preferMap)
  local w, npcId = entityWhere(ids, ns._QD.N, world, preferMap)
  if w then
    w.npcId = npcId
  end
  return w
end

local function itemDropWhere(itemIds, world, preferMap)
  if type(itemIds) ~= "table" or not ns._QD or not ns._QD.I then
    return nil
  end
  local npcIds, objIds = {}, {}
  for i = 1, #itemIds do
    local drop = ns._QD.I[itemIds[i]]
    if drop then
      local npcs, objs = drop[1], drop[2]
      if type(npcs) == "table" then
        for j = 1, #npcs do
          npcIds[#npcIds + 1] = npcs[j]
        end
      end
      if type(objs) == "table" then
        for j = 1, #objs do
          objIds[#objIds + 1] = objs[j]
        end
      end
    end
  end
  -- 0.17.56: the point carries the dropper whose spawn it is (dropNpcId or
  -- dropObjId), so makeStep names the mob the arrow points at. Naming the
  -- first level-fit dropper instead said Flesh Eater (far west Duskwood)
  -- while the arrow aimed at a skeleton beside the player.
  local w, owner = entityWhere(npcIds, ns._QD.N, world, preferMap)
  if w then
    w.dropNpcId = owner
    return w
  end
  w, owner = entityWhere(objIds, ns._QD.O, world, preferMap)
  if w then
    w.dropObjId = owner
  end
  return w
end

function QuestDB.starterWhere(id, world)
  local q = QuestDB.row(id)
  if not q or not ns._QD then
    return nil
  end
  local prefer = q[6]
  return npcWhere(q[9], world, prefer)
    or (entityWhere(q[10], ns._QD.O, world, prefer))
    or itemDropWhere(q[11], world, prefer)
end

-- 0.17.46: every known spawn point, in the player's zone, of the quest's
-- NPC givers (objects and items are not included): a list of
-- { mapID, x, y, npcId }, remapped and zone-settled the same way
-- starterWhere is, so a point here equals the one starterWhere would pick.
-- Empty when none.
function QuestDB.starterSpots(id, world)
  local out = {}
  local q = QuestDB.row(id)
  local N = ns._QD and ns._QD.N
  if not q or type(q[9]) ~= "table" or not N then
    return out
  end
  local zone = playerZoneOf(world)
  for i = 1, #q[9] do
    local npcId = q[9][i]
    local packed = QuestDB.npcSpawns(npcId)
    if type(packed) == "table" then
      for e = 1, #packed do
        if type(packed[e][2]) == "table" then
          local list = remappedEntry(packed[e], q[6])
          for j = 1, #list do
            local r = list[j]
            local ui, x, y = r[1], r[2], r[3]
            -- 0.17.48: settled the same way firstPoint settles a compared
            -- point, so a spot here is in the zone the client names.
            if zone and r.holders and r.holders[zone] then
              ui, x, y = settleRecord(r)
            end
            if zone and ui == zone then
              out[#out + 1] = { mapID = ui, x = x, y = y, npcId = npcId }
            end
          end
        end
      end
    end
  end
  return out
end

function QuestDB.enderWhere(id, world)
  local q = QuestDB.row(id)
  if not q or not ns._QD then
    return nil
  end
  local prefer = q[6]
  return npcWhere(q[12], world, prefer) or (entityWhere(q[13], ns._QD.O, world, prefer))
end

-- 0.17.52: re-plans run on events, not on movement, so a step built from a
-- giver, object or ender with several spots kept the spot nearest where
-- the player stood at the last re-plan (the Discarded Fishing Toolbox
-- pointed 263 yd south with another toolbox beside the player). makeStep
-- and objectiveWhere mark such a where with reaim ("starter" or "ender");
-- the arrow and the window call this with the live position, and it picks
-- the nearest spot again, the one starterWhere / enderWhere would pick
-- there. A where that was replaced (a guide spot, a checked-spot repoint,
-- an Areas copy) has no mark and is left alone, and the zone never changes
-- here: that is the planner's call. Changes step.where in place, the way
-- Areas.aimStep does. Returns true when the spot moved.
--
-- The arrow ticks every 0.08 s, so the work is split (review, 0.17.52):
--   once per step and zone: reaimSpots lists the candidate spots
--   once per map change:    playerZoneOf (it walks C_Map parents)
--   per tick:               a distance check, and when you moved about
--                           half a map-percent (or a second passed) a
--                           nearest pick over the list; no table is made.

-- The first pool starterWhere / enderWhere would use: npcWhere, then
-- objects, then (starters) the item droppers' mobs, then their objects.
-- Each is { ids, lookup, kind }; kind "npc" sets w.npcId, "drop" names the
-- drop mob on an itemStart step. The pick never depends on where you stand,
-- only on which pool has any spawn at all.
local function reaimPools(id, how)
  local q = QuestDB.row(id)
  local D = ns._QD
  if not q or not D then
    return nil
  end
  if how == "ender" then
    return { { q[12], D.N, "npc" }, { q[13], D.O, "obj" } }
  end
  local npcIds, objIds = {}, {}
  if type(q[11]) == "table" and D.I then
    for i = 1, #q[11] do
      local drop = D.I[q[11][i]]
      if drop and type(drop[1]) == "table" then
        for j = 1, #drop[1] do
          npcIds[#npcIds + 1] = drop[1][j]
        end
      end
      if drop and type(drop[2]) == "table" then
        for j = 1, #drop[2] do
          objIds[#objIds + 1] = drop[2][j]
        end
      end
    end
  end
  return { { q[9], D.N, "npc" }, { q[10], D.O, "obj" }, { npcIds, D.N, "drop" }, { objIds, D.O, "dropobj" } }
end

-- Candidate spots in `zone`, in the order firstPoint walks them, compared
-- at the coordinates firstPoint compares (settled only when the record's
-- rectangles include the zone). Each is { x, y, rec, owner, kind }.
-- Returns nil when no pool has a spawn, else the list (maybe empty).
local function reaimSpots(id, how, zone, prefer)
  local pools = reaimPools(id, how)
  if not pools then
    return nil
  end
  for p = 1, #pools do
    local ids, lookup, kind = pools[p][1], pools[p][2], pools[p][3]
    local out, any = {}, false
    if type(ids) == "table" and lookup then
      for i = 1, #ids do
        local packed = spawnsOf(lookup, ids[i])
        if packed then
          for e = 1, #packed do
            local pts = packed[e][2]
            if type(pts) == "table" then
              local list = remappedEntry(packed[e], prefer)
              for j = 1, #pts do
                any = true
                local r = list[j]
                local ui, x, y = r[1], r[2], r[3]
                if zone and r.holders and r.holders[zone] then
                  ui, x, y = settleRecord(r)
                end
                if zone and ui == zone then
                  out[#out + 1] = { x = x, y = y, rec = r, owner = ids[i], kind = kind }
                end
              end
            end
          end
        end
      end
    end
    if any then
      return out
    end
  end
  return nil
end

-- The "Loot the starting item from <mob>" step text, shared by makeStep and
-- the re-aim (which renames the mob when another dropper is nearer).
local function dropStartText(mob, title)
  return "Loot the starting item from " .. mob .. " (starts " .. title .. ")."
end

-- Re-pick when you moved this far (map percent, squared) or after this long.
local REAIM_MOVE2 = 0.5 * 0.5
local REAIM_EVERY = 1

function QuestDB.aimNearestSpot(step, live)
  local w = step and step.where
  local how = w and w.reaim
  if not how or step.area or not step.quest or not live or not live.x or not live.y then
    return false
  end
  local c = w.reaimCache
  if not c then
    c = {}
    w.reaimCache = c
  end
  local now = GetTime and GetTime() or 0
  if c.lx and live.mapID == c.map then
    local dx, dy = live.x - c.lx, live.y - c.ly
    if dx * dx + dy * dy < REAIM_MOVE2 and now - c.t < REAIM_EVERY then
      return false
    end
  end
  c.lx, c.ly, c.t = live.x, live.y, now
  local B = ns._QD and ns._QD.B
  if live.mapID ~= c.map or c.zone == nil or c.B ~= B then
    c.map = live.mapID
    local zone = playerZoneOf(live) or false
    if zone ~= c.zone or c.B ~= B then
      c.zone, c.B = zone, B
      local q = QuestDB.row(step.quest)
      -- Out of the spot's zone firstPoint has no nearest, only a first spot.
      c.spots = zone and zone == w.mapID and q and reaimSpots(step.quest, how, zone, q[6]) or false
    end
  end
  local spots = c.spots
  if not spots then
    return false
  end
  -- firstPoint's rule: the first strictly nearest same-zone spot.
  local best, bestD
  for i = 1, #spots do
    local s = spots[i]
    local d = ns.Util.distance(live.x, live.y, s.x, s.y) or 9999
    if not best or d < bestD then
      best, bestD = s, d
    end
  end
  if not best then
    return false
  end
  local ui, x, y = settleRecord(best.rec)
  if ui ~= w.mapID or not x or (x == w.x and y == w.y) then
    return false
  end
  w.x, w.y = x, y
  local D = ns._QD
  local row = D and D.N and D.N[best.owner]
  if best.kind == "npc" and row then
    w.npcId = best.owner
    w.npc = row[1]
  elseif best.kind == "drop" and step.dropMob and row and row[1] then
    -- An item start pools every dropper's spawns; the text names the one
    -- the arrow points at.
    w.dropNpcId = best.owner
    if row[1] ~= w.npc then
      w.npc = row[1]
      step.text = dropStartText(row[1], step.title or "")
    end
  elseif best.kind == "dropobj" and step.dropObject then
    -- 0.17.56: the same for an item only objects hold (a chest, a crate).
    local orow = D and D.O and D.O[best.owner]
    if orow and orow[1] then
      w.dropObjId = best.owner
    end
    if orow and orow[1] and orow[1] ~= w.npc then
      w.npc = orow[1]
      step.text = "Loot " .. orow[1] .. " (starts " .. (step.title or "") .. ")."
    end
  end
  return true
end

local function nonemptyIds(t)
  return type(t) == "table" and t[1] ~= nil
end

function QuestDB.hasListedObjectives(id)
  local q = QuestDB.row(id)
  if not q then
    return false
  end
  return nonemptyIds(q[17]) or nonemptyIds(q[18]) or nonemptyIds(q[19])
end

-- True only when the DB clearly gives the quest two or more objectives:
-- two or more of its id lists (creatures q[17], objects q[18], items
-- q[19]) are non-empty, or it lists two or more items (each item is its
-- own objective). Several creature or object ids alone can be one
-- objective ("Kill 10 gnolls" lists three gnoll ids), so they do not count.
function QuestDB.clearlyMultiObjective(id)
  local q = QuestDB.row(id)
  if not q then
    return false
  end
  local lists = 0
  for _, k in ipairs({ 17, 18, 19 }) do
    if nonemptyIds(q[k]) then
      lists = lists + 1
    end
  end
  return lists >= 2 or (type(q[19]) == "table" and #q[19] >= 2)
end

-- 0.17.40: true only when nobody hands you the quest: no NPC giver (q[9]),
-- no object giver (q[10]), and a start item (q[11]). The cMaNGOS build also
-- fills q[11] with the item an NPC hands you on accept (Stormpike's
-- Delivery, Report to Goldshire), so q[11] alone is not an item start.
function QuestDB.isItemStart(id)
  local q = QuestDB.row(id)
  if not q then
    return false
  end
  return nonemptyIds(q[11]) and not nonemptyIds(q[9]) and not nonemptyIds(q[10])
end

-- 0.17.9: true when the quest's giver (kind "accept") or ender (kind
-- "turnin") is a game object, not an NPC: the DB lists only objects for
-- that end of the quest (starters q[9] NPC / q[10] object, enders q[12] /
-- q[13]). The arrow then says "Click <name>", not "Talk to <name>".
function QuestDB.objectGiver(id, kind)
  local q = id and QuestDB.row(id)
  if not q then
    return false
  end
  if kind == "accept" then
    return (nonemptyIds(q[10]) and not nonemptyIds(q[9])) and true or false
  end
  if kind == "turnin" or kind == "complete" then
    return (nonemptyIds(q[13]) and not nonemptyIds(q[12])) and true or false
  end
  return false
end

-- 0.17.40: the accept step is a loot or click hint, not a talk-to pickup:
-- an item start (isItemStart) or a quest only a game object gives (Loose
-- Dirt starts The Orc Report). makeStep marks these steps itemStart.
function QuestDB.lootStart(id)
  return QuestDB.isItemStart(id) or QuestDB.objectGiver(id, "accept")
end

function QuestDB.startObjectName(id)
  local q = QuestDB.row(id)
  local oid = q and nonemptyIds(q[10]) and q[10][1]
  if oid and ns._QD and ns._QD.O and ns._QD.O[oid] then
    return ns._QD.O[oid][1]
  end
  return nil
end

-- Level-appropriate drop mob on the player's map for an item-started quest.
function QuestDB.startDropMobName(id, world)
  local q = QuestDB.row(id)
  if not q or not nonemptyIds(q[11]) or not ns._QD or not ns._QD.I or not ns._QD.N then
    return nil
  end
  local mapID = world and world.mapID
  local level = world and world.level
  local best, bestFit
  for i = 1, #q[11] do
    local drop = ns._QD.I[q[11][i]]
    local npcs = drop and drop[1]
    if type(npcs) == "table" then
      for j = 1, #npcs do
        local row = ns._QD.N[npcs[j]]
        if row and row[1] then
          local onMap = not mapID
          if mapID and type(row[2]) == "table" then -- spawn-read: map test for a mob name
            for k = 1, #row[2] do -- spawn-read: map test for a mob name
              if row[2][k][1] == mapID then
                onMap = true
                break
              end
            end
          end
          if onMap then
            local lv = QuestDB.npcMaxLevel(npcs[j])
            local fit = not level or not lv or lv <= level + 2
            if fit and not bestFit then
              best = row[1]
              bestFit = true
            elseif not best then
              best = row[1]
            end
          end
        end
      end
    end
  end
  return bestFit and best or nil
end

function QuestDB.enderNpcName(id)
  local q = QuestDB.row(id)
  local nid = q and nonemptyIds(q[12]) and q[12][1]
  if nid and ns._QD and ns._QD.N and ns._QD.N[nid] then
    return ns._QD.N[nid][1]
  end
  return nil
end

-- Vendor-only quest items (npc_vendor, no creature/object loot).
-- Faction ids from cMaNGOS creature_template.Faction.
local ALLIANCE_VENDOR_FACTION = {
  [12] = true, [23] = true, [53] = true, [54] = true, [55] = true, [56] = true,
  [57] = true, [64] = true, [79] = true, [80] = true, [122] = true, [123] = true,
  [124] = true, [157] = true, [875] = true, [894] = true, [1217] = true,
}
local HORDE_VENDOR_FACTION = {
  [29] = true, [68] = true, [71] = true, [83] = true, [85] = true, [98] = true,
  [104] = true, [105] = true, [106] = true, [118] = true, [125] = true,
  [126] = true, [714] = true, [1215] = true, [1494] = true,
}

function QuestDB.vendorRow(itemId)
  return ns._QD and ns._QD.V and ns._QD.V[itemId] or nil
end

function QuestDB.vendorFactionOk(fac, playerFaction)
  if not playerFaction or not fac or fac == 0 then
    return true
  end
  if ALLIANCE_VENDOR_FACTION[fac] then
    return playerFaction == "Alliance"
  end
  if HORDE_VENDOR_FACTION[fac] then
    return playerFaction == "Horde"
  end
  return true
end

function QuestDB.itemCount(world, itemId)
  if not itemId or not world then
    return 0
  end
  local bag = world.itemCount and world.itemCount[itemId]
  if type(bag) == "number" then
    return bag
  end
  return 0
end

function QuestDB.vendorObjective(id, world)
  local q = QuestDB.row(id)
  if not q or not nonemptyIds(q[19]) then
    return nil
  end
  local objs = world and world.onQuest and world.onQuest[id] and world.onQuest[id].objectives
  for i = 1, #q[19] do
    local itemId = q[19][i]
    local row = QuestDB.vendorRow(itemId)
    if row then
      local name = row[1] or ""
      local have, need, finished = 0, 1, false
      if type(objs) == "table" then
        local pick
        for j = 1, #objs do
          local text = objs[j].text or ""
          if name ~= "" and text:find(name, 1, true) then
            pick = objs[j]
            break
          end
        end
        if not pick and #objs == 1 then
          pick = objs[1]
        end
        if pick then
          have = pick.numFulfilled or 0
          need = pick.numRequired or 1
          finished = pick.finished and true or false
        end
      end
      local bags = QuestDB.itemCount(world, itemId)
      if bags > have then
        have = bags
      end
      return {
        itemId = itemId,
        name = name,
        buyPrice = row[2] or 0,
        have = have,
        need = need,
        remaining = math.max((need or 1) - have, 0),
        finished = finished or have >= (need or 1),
      }
    end
  end
  return nil
end

function QuestDB.vendorBuyNeeded(id, world)
  local obj = QuestDB.vendorObjective(id, world)
  if not obj then
    return false
  end
  if ns.Engine and ns.Engine.questReady and ns.Engine.questReady(world, id) then
    return false
  end
  return obj.remaining > 0
end

function QuestDB.pickVendor(itemId, world, cands)
  local row = QuestDB.vendorRow(itemId)
  if not row or type(row[3]) ~= "table" then
    return nil
  end
  local preferHub = {}
  if cands and ns.Planner and ns.Planner.hubLabel then
    for i = 1, #cands do
      local st = cands[i].step or cands[i]
      if st and st.where then
        preferHub[ns.Planner.hubLabel(st)] = true
      end
    end
  end
  local faction = world and world.faction
  local best, bestScore
  for i = 1, #row[3] do
    local rec = row[3][i]
    local npcId, name, mapID, x, y, fac = rec[1], rec[2], rec[3], rec[4], rec[5], rec[6]
    if npcId and mapID and x and QuestDB.vendorFactionOk(fac, faction) then
      mapID, x, y = QuestDB.npcPoint(npcId, mapID, x, y)
      local where = {
        mapID = mapID,
        map = QuestDB.mapName(mapID),
        x = x,
        y = y,
        npc = name,
      }
      local hub = (ns.Planner and ns.Planner.hubLabel({ where = where })) or (where.map or "")
      local yards = 4000
      if ns.Planner and ns.Planner.stepYards then
        yards = ns.Planner.stepYards({ where = where }, world) or 4000
      end
      local score = -yards
      if world and world.mapID and mapID == world.mapID then
        score = score + 4000
      end
      if preferHub[hub] then
        score = score + 8000
      end
      -- A vendor in a zone the player skips only when no other sells it.
      if ns.Planner and ns.Planner.zoneIsSkipped and ns.Planner.zoneIsSkipped(mapID) then
        score = score - 100000
      end
      if not best or score > bestScore then
        best = {
          npcId = npcId,
          name = name,
          hub = hub,
          where = where,
          yards = yards,
          buyPrice = row[2] or 0,
          itemName = row[1] or "",
        }
        bestScore = score
      end
    end
  end
  return best
end

function QuestDB.makeBuyStep(id, world, cands)
  local obj = QuestDB.vendorObjective(id, world)
  if not obj or obj.remaining <= 0 then
    return nil
  end
  local q = QuestDB.row(id)
  local vend = QuestDB.pickVendor(obj.itemId, world, cands)
  if not vend then
    return nil
  end
  local n = obj.remaining
  local price = ""
  if vend.buyPrice and vend.buyPrice > 0 and ns.Util and ns.Util.copperString then
    price = " (" .. ns.Util.copperString(vend.buyPrice) .. " each)"
  end
  local hub = vend.hub and vend.hub ~= "" and (" (" .. vend.hub .. ")") or ""
  local text = "Buy " .. n .. " " .. obj.name .. " from " .. (vend.name or "vendor") .. hub .. price .. "."
  return {
    id = "db-" .. id .. "-b",
    kind = "buy",
    quest = id,
    title = q and q[1] or obj.name,
    text = text,
    where = vend.where,
    qlevel = q and q[2] or nil,
    fromDB = true,
    itemId = obj.itemId,
    buyCount = n,
    buyPrice = vend.buyPrice,
    vendorNpc = vend.npcId,
  }
end

function QuestDB.buySteps(world, cands)
  local out = {}
  if not world or not world.onQuest then
    return out
  end
  for id in pairs(world.onQuest) do
    if QuestDB.vendorBuyNeeded(id, world) then
      local step = QuestDB.makeBuyStep(id, world, cands)
      if step and step.where then
        out[#out + 1] = step
      end
    end
  end
  return out
end

-- 0.16.6: answers that depend only on the static DB, kept per quest id for
-- one resolve (Util.memo scope). One re-plan asked objectiveMobLevel,
-- isKillLootObjective and craftedObjectiveItem about the same quests
-- hundreds of times (5000 npcMaxLevel reads). Outside a resolve the
-- compute function runs every time.
local MEMO_NIL = {}
local function perResolveById(name, compute)
  return function(id)
    local memo = id and ns.Util and ns.Util.memo and ns.Util.memo(name)
    if not memo then
      return compute(id)
    end
    local hit = memo[id]
    if hit == nil then
      hit = compute(id)
      if hit == nil then
        hit = MEMO_NIL
      end
      memo[id] = hit
    end
    if hit == MEMO_NIL then
      return nil
    end
    return hit
  end
end

-- Max creature level among kill/loot targets. Sparse Lv from DB/MobLevels.lua.
function QuestDB.npcMaxLevel(npcId)
  if not npcId or not ns._QD or not ns._QD.Lv then
    return nil
  end
  return ns._QD.Lv[npcId]
end

local function objectiveMobLevelUncached(id)
  local q = QuestDB.row(id)
  if not q then
    return nil
  end
  local best
  local function consider(npcId)
    local lv = QuestDB.npcMaxLevel(npcId)
    if lv and (not best or lv > best) then
      best = lv
    end
  end
  if type(q[17]) == "table" then
    for i = 1, #q[17] do
      consider(q[17][i])
    end
  end
  if type(q[19]) == "table" and ns._QD.I then
    for i = 1, #q[19] do
      local drop = ns._QD.I[q[19][i]]
      local npcs = drop and drop[1]
      if type(npcs) == "table" then
        for j = 1, #npcs do
          consider(npcs[j])
        end
      end
    end
  end
  return best
end
QuestDB.objectiveMobLevel = perResolveById("objMobLv", objectiveMobLevelUncached)

-- 0.10.1 easiest objective mob. DB/MobLevels.lua stores max level only,
-- so real levels seen in game (target / mouseover) are learned per npc id
-- into account SavedVariables and preferred over the DB.
QuestDB.LEARNED_MOB_CAP = 400

local mobCache = {}

local function learnedTable(create)
  local db = ns.accountDB or TrueLevelAccountDB
  if not db then
    return nil
  end
  if create and type(db.mobLevels) ~= "table" then
    db.mobLevels = {}
  end
  return type(db.mobLevels) == "table" and db.mobLevels or nil
end

function QuestDB.learnedMobLevel(npcId)
  local t = npcId and learnedTable(false)
  local v = t and t[npcId]
  return type(v) == "number" and v or nil
end

-- Only objective creatures are kept (DB/MobLevels.lua holds exactly
-- those), and only the lowest level seen. Bounded: once the table holds
-- LEARNED_MOB_CAP ids, new ids are ignored; known ids still lower.
function QuestDB.learnMobLevel(npcId, level)
  if type(npcId) ~= "number" or type(level) ~= "number" or level <= 0 then
    return false
  end
  if not ns._QD or not ns._QD.Lv or not ns._QD.Lv[npcId] then
    return false
  end
  local t = learnedTable(true)
  if not t then
    return false
  end
  local old = t[npcId]
  if old and old <= level then
    return false
  end
  if not old then
    local n = 0
    for _ in pairs(t) do
      n = n + 1
    end
    if n >= QuestDB.LEARNED_MOB_CAP then
      return false
    end
  end
  t[npcId] = level
  mobCache = {}
  return true
end

-- Event hook: target / mouseover. Secret or skull levels read as nil in
-- Compat.unitLevel and are never stored.
function QuestDB.learnUnitLevel(unit)
  local C = ns.Compat
  if not C or not C.unitNpcId or not C.unitLevel then
    return false
  end
  local id = C.unitNpcId(unit)
  if not id then
    return false
  end
  return QuestDB.learnMobLevel(id, C.unitLevel(unit))
end

function QuestDB.clearMobLevelCache()
  mobCache = {}
end

-- Learned min when seen, else the DB max.
function QuestDB.mobLevel(npcId)
  return QuestDB.learnedMobLevel(npcId) or QuestDB.npcMaxLevel(npcId)
end

-- 0.17.14: an item that drops from this many creatures or more is a world
-- drop (cloth, Green Hills pages, generic reagents). A mob in sight is no
-- sign of another quest's objective when every mob in the zone drops it.
QuestDB.GENERIC_DROP_SOURCES = 25

-- Every creature behind a kill/loot objective: direct kill targets and
-- the drop sources of each collected item. want (optional) is
-- { kill = bool, drop = bool, items = set, mobs = set, specificDrops = bool };
-- a false group leaves it out, items and mobs (Targeting.openWant) keep
-- only open item / kill objectives, specificDrops leaves out world drops.
function QuestDB.objectiveCreatures(id, want)
  local q = QuestDB.row(id)
  local out, seen = {}, {}
  if not q then
    return out
  end
  local function add(npcId)
    if npcId and not seen[npcId] then
      seen[npcId] = true
      out[#out + 1] = npcId
    end
  end
  local T = ns.Targeting
  if type(q[17]) == "table" and not (want and want.kill == false) then
    for i = 1, #q[17] do
      -- 0.17.43: a finished kill objective's creature is done (Prowler 8/8).
      if not (T and T.mobOpen) or T.mobOpen(want, q[17][i]) then
        add(q[17][i])
      end
    end
  end
  if type(q[19]) == "table" and ns._QD.I and not (want and want.drop == false) then
    for i = 1, #q[19] do
      local drop = ns._QD.I[q[19][i]]
      local npcs = drop and drop[1]
      if T and T.itemOpen and not T.itemOpen(want, q[19][i]) then
        npcs = nil
      end
      if want and want.specificDrops and type(npcs) == "table" and #npcs >= QuestDB.GENERIC_DROP_SOURCES then
        npcs = nil
      end
      if type(npcs) == "table" then
        for j = 1, #npcs do
          add(npcs[j])
        end
      end
    end
  end
  return out
end

-- True when any packed spawn point of npcId is on zoneMap, or inside one
-- of the quest's area circles (DB/Areas.lua, same uiMap).
local function spawnsHere(npcId, zoneMap, circles)
  local row = ns._QD.N and ns._QD.N[npcId]
  local packed = row and row[2] -- spawn-read: zone test, not a point
  if type(packed) ~= "table" then
    return false
  end
  for i = 1, #packed do
    local ui, pts = packed[i][1], packed[i][2]
    if zoneMap and ui == zoneMap then
      return true
    end
    if type(circles) == "table" and type(pts) == "table" then
      for c = 1, #circles do
        local circ = circles[c]
        if circ[1] == ui then
          for p = 1, #pts do
            local dx, dy = pts[p][1] - circ[2], pts[p][2] - circ[3]
            if dx * dx + dy * dy <= circ[4] * circ[4] then
              return true
            end
          end
        end
      end
    end
  end
  return false
end

-- True when npcId spawns on mapID or inside the quest's area circles.
function QuestDB.spawnsHere(npcId, questId, mapID)
  if not npcId or not ns._QD then
    return false
  end
  return spawnsHere(npcId, mapID, ns._QD.A and questId and ns._QD.A[questId] or nil)
end

-- Easiest objective mob for a kill/loot quest: the minimum level among
-- objective creatures placed in zoneMap or the quest's area cluster,
-- falling back to every source when none are placed there. Returns
-- level, npcId (nil when no creature has a known level).
-- maxLevel (optional) ignores creatures above it (spawn-table outliers).
function QuestDB.easiestMobLevel(id, zoneMap, maxLevel)
  if not id or not QuestDB.ready() then
    return nil
  end
  -- mobCache is cleared by learnMobLevel, so learned data is not in the key.
  local key = tostring(id) .. ":" .. tostring(zoneMap) .. ":" .. tostring(maxLevel)
  local hit = mobCache[key]
  if hit then
    return hit.level, hit.npc
  end
  local circles = ns._QD.A and ns._QD.A[id]
  local bestHere, npcHere, bestAll, npcAll
  local list = QuestDB.objectiveCreatures(id)
  for i = 1, #list do
    local npcId = list[i]
    local lv = QuestDB.mobLevel(npcId)
    if lv and (not maxLevel or lv <= maxLevel) then
      if not bestAll or lv < bestAll then
        bestAll, npcAll = lv, npcId
      end
      if spawnsHere(npcId, zoneMap, circles) and (not bestHere or lv < bestHere) then
        bestHere, npcHere = lv, npcId
      end
    end
  end
  local level, npc = bestHere or bestAll, bestHere and npcHere or npcAll
  mobCache[key] = { level = level, npc = npc }
  return level, npc
end

function QuestDB.itemHasDrops(itemId)
  if not itemId or not ns._QD or not ns._QD.I then
    return false
  end
  local drop = ns._QD.I[itemId]
  if not drop then
    return false
  end
  return nonemptyIds(drop[1]) or nonemptyIds(drop[2])
end

-- Profession-crafted quest item (cMaNGOS CREATE_ITEM spell, no loot, not vendored).
function QuestDB.craftedRow(itemId)
  return ns._QD and ns._QD.R and ns._QD.R[itemId] or nil
end

function QuestDB.isCraftedItem(itemId)
  local row = QuestDB.craftedRow(itemId)
  if not row then
    return false
  end
  local skill = row[2]
  return type(skill) == "string" and skill ~= ""
end

local function craftedObjectiveItemUncached(id)
  local q = QuestDB.row(id)
  if not q or not nonemptyIds(q[19]) then
    return nil
  end
  if nonemptyIds(q[17]) or nonemptyIds(q[18]) then
    return nil
  end
  for i = 1, #q[19] do
    local itemId = q[19][i]
    if QuestDB.isCraftedItem(itemId) and not QuestDB.itemHasDrops(itemId) and not QuestDB.vendorRow(itemId) then
      return itemId
    end
  end
  return nil
end
QuestDB.craftedObjectiveItem = perResolveById("craftedObj", craftedObjectiveItemUncached)

function QuestDB.isCraftedObjective(id)
  return QuestDB.craftedObjectiveItem(id) ~= nil
end

function QuestDB.craftText(itemId)
  local row = QuestDB.craftedRow(itemId)
  local skill = row and row[2] or ""
  local L = ns.L or {}
  if skill == "Blacksmithing" then
    return L["CRAFT_AH"] or "Buy on the Auction House or have a Blacksmith craft it."
  end
  if skill ~= "" then
    return "Buy on the Auction House or have a " .. skill .. " crafter make it."
  end
  return "Buy on the Auction House or obtain it from another player."
end

function QuestDB.craftedHaveItem(id, world)
  local itemId = QuestDB.craftedObjectiveItem(id)
  if not itemId then
    return false
  end
  local need = 1
  local qinfo = world and world.onQuest and world.onQuest[id]
  local objs = qinfo and qinfo.objectives
  if type(objs) == "table" then
    for i = 1, #objs do
      if objs[i].numRequired and objs[i].numRequired > 0 then
        need = objs[i].numRequired
        break
      end
    end
  end
  return QuestDB.itemCount(world, itemId) >= need
end

function QuestDB.pickAuctioneer(world)
  local list = ns._QD and ns._QD.AH
  if type(list) ~= "table" or #list == 0 then
    return nil
  end
  local faction = world and world.faction
  local best, bestScore
  for i = 1, #list do
    local rec = list[i]
    local mapID, x, y, name, fac, npcId = rec[1], rec[2], rec[3], rec[4], rec[5], rec[6]
    if mapID and x and QuestDB.vendorFactionOk(fac, faction) then
      -- Skip extra-flagged NPCs (e.g. Master Smith Burninate) unless they
      -- are actually named Auctioneer.
      if type(name) == "string" and name:find("Auctioneer", 1, true) then
        local where = {
          mapID = mapID,
          map = QuestDB.mapName(mapID),
          x = x,
          y = y,
          npc = name,
          coordsVerified = true,
        }
        local yards = 4000
        if ns.Planner and ns.Planner.stepYards then
          yards = ns.Planner.stepYards({ where = where }, world) or 4000
        end
        local score = -yards
        if world and world.mapID and mapID == world.mapID then
          score = score + 4000
        end
        if not bestScore or score > bestScore then
          bestScore = score
          best = { where = where, npcId = npcId, name = name }
        end
      end
    end
  end
  return best
end

local function isKillLootObjectiveUncached(id)
  local q = QuestDB.row(id)
  if not q then
    return false
  end
  if QuestDB.talkToOtherNpc(id) then
    return false
  end
  if QuestDB.isCraftedObjective(id) then
    return false
  end
  if nonemptyIds(q[17]) or nonemptyIds(q[18]) then
    return true
  end
  if nonemptyIds(q[19]) then
    for i = 1, #q[19] do
      if QuestDB.itemHasDrops(q[19][i]) then
        return true
      end
    end
  end
  return false
end
QuestDB.isKillLootObjective = perResolveById("killLoot", isKillLootObjectiveUncached)

-- True when the quest lists objectives the DB has no place for: items with
-- no I[] drop or object link, not crafted, not sold by a vendor (Forever's
-- Reduce, Reuse, Reconcile and its Drum of Crude Oil). The giver's spot is
-- not where those items are, so the step must not aim there.
local function objectiveNoDataUncached(id)
  local q = QuestDB.row(id)
  if not q or not nonemptyIds(q[19]) then
    return false
  end
  if nonemptyIds(q[17]) or nonemptyIds(q[18]) then
    return false
  end
  if QuestDB.isCraftedObjective(id) or QuestDB.talkToOtherNpc(id) then
    return false
  end
  for i = 1, #q[19] do
    local itemId = q[19][i]
    if QuestDB.itemHasDrops(itemId) or QuestDB.vendorRow(itemId) then
      return false
    end
  end
  return true
end
QuestDB.objectiveNoData = perResolveById("noData", objectiveNoDataUncached)

-- 0.17.62: true when the quest lists kill, object or item objectives and
-- the DB has a spawn for none of them anywhere: no N/O row with points,
-- no item dropped by a spawned NPC or object, none sold by a vendor, and
-- not crafted. Such a step used to fall back to the ender (when the giver
-- and ender differ) or the giver, so the arrow and the route sent the
-- player to an NPC that has nothing to do with the objective. Learned
-- spots (Recorder) are not read here; Areas.applyToStep merges them.
local function hasPoints(row)
  return type(row) == "table" and type(row[2]) == "table" and #row[2] > 0
end
local function objectiveUnlocatedUncached(id)
  local q = QuestDB.row(id)
  local QD = ns._QD
  if not q or not QD then
    return false
  end
  if not (nonemptyIds(q[17]) or nonemptyIds(q[18]) or nonemptyIds(q[19])) then
    return false
  end
  if QuestDB.isCraftedObjective(id) then
    return false
  end
  local N, O, I = QD.N or {}, QD.O or {}, QD.I or {}
  for _, nid in ipairs(q[17] or {}) do
    if hasPoints(N[nid]) then
      return false
    end
  end
  for _, oid in ipairs(q[18] or {}) do
    if hasPoints(O[oid]) then
      return false
    end
  end
  for _, itemId in ipairs(q[19] or {}) do
    if QuestDB.vendorRow(itemId) then
      return false
    end
    local drop = I[itemId]
    if drop then
      for _, nid in ipairs(drop[1] or {}) do
        if hasPoints(N[nid]) then
          return false
        end
      end
      for _, oid in ipairs(drop[2] or {}) do
        if hasPoints(O[oid]) then
          return false
        end
      end
    end
  end
  return true
end
QuestDB.objectiveUnlocated = perResolveById("unlocated", objectiveUnlocatedUncached)

-- 0.17.70: the hand-placed area of a quest whose objectives the data
-- cannot place (DB/ObjectiveAreas.lua, tools/build_objective_areas.lua):
-- { name, mapID, x, y, r }, or nil. From the Ashes (98221) has the
-- Angerfang Encampment for its four Attack Plans.
function QuestDB.objectiveArea(id)
  local row = id and ns._QD and ns._QD.OA and ns._QD.OA[id]
  if type(row) ~= "table" then
    return nil
  end
  return { name = row[1], mapID = row[2], x = row[3], y = row[4], r = row[5] }
end

-- 0.17.70: true when the quest is in the log with an open objective the DB
-- row does not list: no kill, object or item objective in the row, and an
-- unfinished log objective that is not a skill raise. Exploration events
-- (QuestDB.trigger, Areas.openEventOnly) and escorts have their own paths.
-- From the Ashes (98221) shows four "Attack Plan ... destroyed" objectives
-- and lists none, so the step fell back to the giver.
function QuestDB.unlistedObjectives(id, world)
  local q = QuestDB.row(id)
  if not q or nonemptyIds(q[17]) or nonemptyIds(q[18]) or nonemptyIds(q[19]) then
    return false
  end
  if ns.Escorts and ns.Escorts[id] then
    return false
  end
  -- A delivery (giver and ender differ) routes to its ender even with an
  -- open log objective, such as a letter it carries.
  if QuestDB.talkToOtherNpc(id) then
    return false
  end
  if ns.Areas and ns.Areas.openEventOnly and ns.Areas.openEventOnly(id, world) then
    return false
  end
  local _, otherOpen = QuestDB.openSkillObjectives(id, world)
  return otherOpen
end

-- 0.17.70: the one place that decides a step's objectives have no place in
-- the data: listed objectives with no spawn (objectiveUnlocated, DB only),
-- or open log objectives the DB does not list (unlistedObjectives). A
-- quest with a hand-placed objective area is never unlocated. Every reader
-- calls this, never objectiveUnlocated directly
-- (tests/unlisted_objectives_spec.lua guards it).
function QuestDB.isUnlocated(id, world)
  if QuestDB.objectiveArea(id) then
    return false
  end
  return QuestDB.objectiveUnlocated(id) or QuestDB.unlistedObjectives(id, world)
end

-- The where of a quest's objective area (QuestDB.objectiveArea): its
-- centre, labelled with the area name, or nil.
function QuestDB.objectiveAreaWhere(id)
  local a = QuestDB.objectiveArea(id)
  if not a then
    return nil
  end
  return { mapID = a.mapID, x = a.x, y = a.y, map = QuestDB.mapName(a.mapID), objectiveArea = a.name }
end

-- 0.17.62: the where of an unlocated objective (objectiveUnlocated): the
-- quest's stored zone, else the map of the giver's (or ender's) spot, with
-- no point and no NPC, so nothing aims or measures yards to it.
function QuestDB.unlocatedWhere(id, world)
  local q = QuestDB.row(id)
  local ui = q and tonumber(q[6])
  if not ui or ui == 0 or not QuestDB.mapName(ui) then
    local s = QuestDB.starterWhere(id, world) or QuestDB.enderWhere(id, world)
    ui = s and s.mapID
  end
  if not ui then
    return nil
  end
  return { mapID = ui, map = QuestDB.mapName(ui), unlocated = true }
end

-- The exploration (area-trigger) point of a quest from DB/Triggers.lua
-- (tools/build_triggers.lua): { text = "Locate the haunted island",
-- points = { { mapID, x, y }, ... } }, or nil when the data has none.
-- Exploration objectives are "event" objectives in the live log; the DB
-- lists no kill, object or item for them, so without this the step kept
-- the giver's spot.
function QuestDB.trigger(id)
  local row = id and ns._QD and ns._QD.T and ns._QD.T[id]
  if type(row) ~= "table" or type(row[2]) ~= "table" then
    return nil
  end
  local points = {}
  for i = 2, #row do
    local p = row[i]
    points[#points + 1] = { mapID = p[1], x = p[2], y = p[3] }
  end
  return { text = row[1], points = points }
end

function QuestDB.starterNpcId(id)
  local q = QuestDB.row(id)
  if not q or not nonemptyIds(q[9]) then
    return nil
  end
  return q[9][1]
end

function QuestDB.enderNpcId(id)
  local q = QuestDB.row(id)
  if not q or not nonemptyIds(q[12]) then
    return nil
  end
  return q[12][1]
end

-- Speak-with / delivery whose complete action is talking to a different NPC
-- than the giver (The Deserters 1286: Vimes → Balos). Not a no-objective
-- same-desk turn-in.
function QuestDB.talkToOtherNpc(id)
  local s, e = QuestDB.starterNpcId(id), QuestDB.enderNpcId(id)
  return s ~= nil and e ~= nil and s ~= e
end

-- A pure errand: an NPC gives it, another NPC takes it, and the data
-- lists nothing to do between (Land Ho! 663). A kill, object or item
-- objective, an exploration point, a hand-placed objective area or an
-- escort is work, and a quest handed in to its own giver may hide an
-- objective the data does not list (From the Ashes 98221), so none of
-- those is an errand.
QuestDB.isErrand = perResolveById("isErrand", function(id)
  return QuestDB.talkToOtherNpc(id)
    and not QuestDB.hasListedObjectives(id)
    and not QuestDB.trigger(id)
    and not QuestDB.objectiveArea(id)
    and not (ns.Escorts and ns.Escorts[id])
end)

-- Every quest that `id` leads to: its next in chain, its breadcrumb
-- target, and the quests listing it as a prerequisite. The reverse index
-- is built once for the whole DB.
local waitingIndex, waitingFor
function QuestDB.followUps(id)
  local all = ns._QD and ns._QD.Q or {}
  local waiting = waitingIndex
  if waitingFor ~= all then
    waiting = {}
    for qid, q in pairs(all) do
      ns.Util.maybeYield()
      for field = 14, 15 do
        local pre = q[field]
        for i = 1, #(type(pre) == "table" and pre or {}) do
          local list = waiting[pre[i]] or {}
          waiting[pre[i]] = list
          list[#list + 1] = qid
        end
      end
    end
    waitingIndex, waitingFor = waiting, all
  end
  local out, seen = {}, {}
  local function add(qid)
    if qid and qid ~= 0 and not seen[qid] and QuestDB.row(qid) then
      seen[qid] = true
      out[#out + 1] = qid
    end
  end
  local row = QuestDB.row(id)
  add(row and row[8])
  add(QuestDB.breadcrumbTarget(id))
  local list = waiting[id] or {}
  for i = 1, #list do
    add(list[i])
  end
  return out
end

function QuestDB.objectivePoints(id)
  if not id or not ns.Areas then
    return {}
  end
  local byMap = ns.Areas.pointsByMapForQuest(id)
  local out = {}
  for ui, pts in pairs(byMap) do
    for i = 1, #pts do
      out[#out + 1] = { mapID = ui, x = pts[i].x, y = pts[i].y }
    end
  end
  return out
end

function QuestDB.objectiveWhere(id, world)
  local q = QuestDB.row(id)
  if not q or not ns._QD then
    return nil
  end
  local fromObj = entityWhere(q[17], ns._QD.N, world)
    or entityWhere(q[18], ns._QD.O, world)
    or itemDropWhere(q[19], world)
  if fromObj then
    return fromObj
  end
  if QuestDB.isCraftedObjective(id) then
    local ah = QuestDB.pickAuctioneer(world)
    if ah and ah.where then
      return ah.where
    end
    return nil
  end
  -- 0.17.70: a hand-placed area for objectives the data cannot place.
  local area = QuestDB.objectiveAreaWhere(id)
  if area then
    return area
  end
  -- 0.17.62: objectives listed but none has a spawn: the zone, no point.
  -- Neither the ender nor the giver is where they are. 0.17.70: also open
  -- log objectives the DB does not list (QuestDB.isUnlocated).
  if QuestDB.isUnlocated(id, world) then
    return QuestDB.unlocatedWhere(id, world)
  end
  -- No kill/collect list: "complete" means talk to the ender when the
  -- giver and ender differ. Falling back to the starter pointed Deserters
  -- part 1 at Vimes instead of Balos Jacken.
  if QuestDB.talkToOtherNpc(id) then
    -- 0.17.52: follows the player to the nearest ender spot (aimNearestSpot).
    local w = QuestDB.enderWhere(id, world)
    if w then
      w.reaim = "ender"
    end
    return w
  end
  return QuestDB.starterWhere(id, world)
end

function QuestDB.relevantIds(world)
  local seen, list = {}, {}
  local function add(id)
    if id and not seen[id] then
      seen[id] = true
      list[#list + 1] = id
    end
  end
  world = world or {}
  if world.onQuest then
    for id in pairs(world.onQuest) do
      add(id)
    end
  end
  local zone = QuestDB.zoneQuests(world.mapID)
  if zone then
    for i = 1, #zone do
      add(zone[i])
    end
  end
  -- prereqs of zone quests so Snapshot can mark chains complete
  local extra = {}
  for i = 1, #list do
    extra[#extra + 1] = list[i]
  end
  for i = 1, #extra do
    local q = QuestDB.row(extra[i])
    if q then
      local preS, preG = q[14], q[15]
      if type(preS) == "table" then
        for j = 1, #preS do
          add(preS[j])
        end
      end
      if type(preG) == "table" then
        for j = 1, #preG do
          add(preG[j])
        end
      end
    end
    -- 0.17.55: a breadcrumb's target too, which may start in another zone,
    -- so breadcrumbGone sees it turned in.
    add(QuestDB.breadcrumbTarget(extra[i]))
  end
  return list
end

-- 0.17.41: names the NPC whose spawn the point came from (w.npcId). A point
-- from an object or an item drop has no npcId and keeps the first listed NPC.
local function whereWithNpc(id, w, npcField)
  if not w then
    return nil
  end
  local q = QuestDB.row(id)
  local ids = q and q[npcField]
  local nid = w.npcId or (type(ids) == "table" and ids[1])
  if nid and ns._QD and ns._QD.N and ns._QD.N[nid] then
    w.npc = ns._QD.N[nid][1]
  end
  return w
end

function QuestDB.makeStep(kind, id, world)
  local q = QuestDB.row(id)
  if not q then
    return nil
  end
  local where
  -- 0.17.52: an accept or turn-in spot follows the player between re-plans
  -- (aimNearestSpot); reaim names the picker that chose it.
  if kind == "accept" then
    where = whereWithNpc(id, QuestDB.starterWhere(id, world), 9)
    if where then
      where.reaim = "starter"
    end
  elseif kind == "turnin" then
    where = whereWithNpc(id, QuestDB.enderWhere(id, world), 12)
    if where then
      where.reaim = "ender"
    end
  else
    where = QuestDB.objectiveWhere(id, world)
    -- 0.17.62: an unlocated objective never falls back to the giver.
    if not where and not QuestDB.isUnlocated(id, world) then
      where = QuestDB.starterWhere(id, world)
    end
  end
  if where and not where.map then
    where.map = QuestDB.mapName(where.mapID)
  end
  local verb
  if kind == "accept" then
    verb = "Pick up"
  elseif kind == "turnin" then
    verb = "Turn in"
  else
    verb = "Complete"
  end
  local grey = false
  if world and world.level and q[2] and ns.Engine then
    grey = q[2] <= ns.Engine.greyLevel(world.level)
  end
  local step = {
    id = "db-" .. id .. "-" .. string.sub(kind, 1, 1),
    kind = kind,
    quest = id,
    title = q[1],
    text = verb .. " " .. q[1] .. ".",
    where = where,
    qlevel = q[2],
    fromDB = true,
    optional = grey,
    grey = grey,
  }
  if kind == "accept" and QuestDB.lootStart(id) then
    step.itemStart = true
    step.optional = true
    local obj = QuestDB.startObjectName(id)
    -- 0.17.56: name the dropper whose spawn the point is; fall back to the
    -- level-fit pick only when the point came from no dropper.
    local N, O = ns._QD and ns._QD.N, ns._QD and ns._QD.O
    local dropNpc = where and where.dropNpcId and N and N[where.dropNpcId] and N[where.dropNpcId][1]
    local dropObj = where and where.dropObjId and O and O[where.dropObjId] and O[where.dropObjId][1]
    local tagged = where and (where.dropNpcId or where.dropObjId)
    local mob = dropNpc or (not tagged and QuestDB.startDropMobName(id, world)) or nil
    if obj then
      step.text = "Loot " .. obj .. " (starts " .. q[1] .. ")."
      if where and (not where.npc or where.npc == "") then
        where.npc = obj
      end
    elseif dropObj then
      step.text = "Loot " .. dropObj .. " (starts " .. q[1] .. ")."
      if where and (not where.npc or where.npc == "") then
        where.npc = dropObj
        step.dropObject = true
      end
    elseif mob then
      step.text = dropStartText(mob, q[1])
      if where and (not where.npc or where.npc == "") then
        where.npc = mob
        -- 0.17.52: the re-aim renames the mob when another dropper is nearer.
        step.dropMob = true
      end
    else
      step.text = "Loot the item that starts " .. q[1] .. "."
    end
  end
  if QuestDB.isCraftedObjective(id) and kind == "complete" then
    local itemId = QuestDB.craftedObjectiveItem(id)
    step.optional = true
    step.crafted = true
    step.itemId = itemId
    step.text = QuestDB.craftText(itemId)
    local ah = QuestDB.pickAuctioneer(world)
    if ah and ah.where then
      step.where = ah.where
    end
  end
  if ns.Areas and ns.Areas.applyToStep then
    return ns.Areas.applyToStep(step, world)
  end
  return step
end

-- A /tl skip'd prerequisite is not done here either (QuestDB.prereqsOpen);
-- Planner.mergeDB drops the skipped quests themselves.
function QuestDB.candidates(world)
  local out = {}
  if not QuestDB.ready() or not world then
    return out
  end
  local seen = {}
  local function consider(id)
    if not id or seen[id] then
      return
    end
    seen[id] = true
    if world.completed and world.completed[id] then
      return
    end
    if not QuestDB.eligible(id, world) then
      return
    end
    local inLog = world.onQuest and world.onQuest[id]
    if not inLog then
      if QuestDB.isDungeon(id) or QuestDB.isBattleground(id) or QuestDB.isWarEffort(id)
        or QuestDB.isQuestieHidden(id) or QuestDB.isRepeatable(id) then
        return
      end
      if QuestDB.exclusiveBlocked(id, world) then
        return
      end
      if QuestDB.breadcrumbGone(id, world) then
        return
      end
      if not QuestDB.prereqsOpen(id, world) then
        return
      end
      local step = QuestDB.makeStep("accept", id, world)
      if step and step.where then
        out[#out + 1] = step
      end
      return
    end
    if ns.Engine and ns.Engine.questReady(world, id) then
      local step = QuestDB.makeStep("turnin", id, world)
      if step then
        out[#out + 1] = step
      end
      return
    end
    local step = QuestDB.makeStep("complete", id, world)
    if step then
      out[#out + 1] = step
    end
  end

  -- 0.16.7: maybeYield is a sliced re-plan safe point (plain loops only).
  local maybeYield = ns.Util.maybeYield
  local zoneMap = playerZoneOf(world) or world.mapID
  local zone = QuestDB.zoneQuests(zoneMap)
  if zone then
    for i = 1, #zone do
      maybeYield()
      consider(zone[i])
    end
  end
  local starters = QuestDB.questsStartingOn(zoneMap)
  if starters then
    for i = 1, #starters do
      maybeYield()
      consider(starters[i])
    end
  end
  if world.onQuest then
    for id in pairs(world.onQuest) do
      maybeYield(4) -- a log quest costs more (objectives, areas)
      consider(id)
    end
  end
  return out
end

local function missingPrereqLabel(id, world, skippedQuests)
  local q = QuestDB.row(id)
  if not q then
    return "?"
  end
  local completed = (world and world.completed) or {}
  local names = {}
  local function add(list)
    if type(list) ~= "table" then
      return
    end
    for i = 1, #list do
      local pid = list[i]
      if pid and not completed[pid] then
        names[#names + 1] = QuestDB.prereqName(pid, skippedQuests)
      end
    end
  end
  add(q[14])
  add(q[15])
  if #names == 0 then
    return "prereq"
  end
  return "prereq (" .. table.concat(names, ", ") .. ")"
end

-- Why this quest is not a pickup, or nil if it looks takeable here.
-- `skippedQuests` (optional) only names a /tl skip'd prerequisite as
-- "(skipped)" in the prereq reason; a skip never opens the gate.
-- `farErrands` (optional) is what the last plan left off the route as not
-- worth the walk: { [questId] = "1941 yd" }.
function QuestDB.explainAccept(id, world, skippedQuests, farErrands)
  if not id then
    return "not in DB"
  end
  world = world or {}
  local q = QuestDB.row(id)
  if not q then
    return "not in DB"
  end
  if world.completed and world.completed[id] then
    return "completed"
  end
  if world.onQuest and world.onQuest[id] then
    return "in-log"
  end
  if QuestDB.eventHidden(id, world) then
    return "event (" .. QuestDB.eventOf(id) .. " not running)"
  end
  local fac = QuestDB.factionOf(q[4])
  if fac and world.faction and fac ~= world.faction then
    return "faction (" .. fac .. ")"
  end
  if not QuestDB.raceOk(q[4], world.race) then
    return "race"
  end
  if not QuestDB.classOk(q[5], world.class) then
    return "class"
  end
  local minL = q[3] or 0
  local player = world.level or 1
  if minL > 0 and player < minL then
    return "minLevel " .. tostring(minL)
  end
  if not QuestDB.skillOk(id, world) then
    return "skill (needs " .. QuestDB.requiredSkill(id) .. ")"
  end
  local qL = q[2] or 0
  if QuestDB.isDungeon(id) then
    return "dungeon"
  end
  if QuestDB.isBattleground(id) then
    return "battleground"
  end
  if QuestDB.isWarEffort(id) then
    return "war effort"
  end
  if QuestDB.isQuestieHidden(id) then
    return "not on Forever"
  end
  if QuestDB.isRepeatable(id) then
    return "repeatable"
  end
  if QuestDB.exclusiveBlocked(id, world) then
    return "exclusive"
  end
  if QuestDB.breadcrumbGone(id, world) then
    local nxt = QuestDB.breadcrumbTarget(id)
    local nname = nxt and QuestDB.name(nxt)
    if nname then
      return "breadcrumb (already have " .. nname .. ")"
    end
    return "breadcrumb"
  end
  if not QuestDB.prereqsOpen(id, world) then
    return missingPrereqLabel(id, world, skippedQuests)
  end
  local cap = 5
  if ns.Planner and ns.Planner.overLevelLimit then
    cap = ns.Planner.overLevelLimit()
  end
  if qL > 0 and qL - player > cap then
    return "over-level (quest level " .. tostring(qL) .. ")"
  end
  if qL > 0 and qL > player + 5 then
    return "over-level (quest level " .. tostring(qL) .. ")"
  end
  -- Max quest level below you: the planner's own predicate, so /tl avail
  -- never calls a quest "green" that the route has cut.
  if ns.Planner and ns.Planner.isBelowCutoff
    and ns.Planner.isBelowCutoff({ kind = "accept", quest = id, qlevel = qL }, world) then
    return "below cutoff (level " .. tostring(qL) .. ", lowest "
      .. tostring(ns.Planner.lowestQuestLevel(world)) .. ")"
  end
  if ns.Planner and ns.Planner.levelBand then
    local band = ns.Planner.levelBand({ kind = "accept", quest = id, qlevel = qL }, world)
    if band == "grey" then
      return "grey (quest level " .. tostring(qL) .. ")"
    end
    if band == "green" then
      return "green (quest level " .. tostring(qL) .. ")"
    end
  end
  local mark = ns.Availability and ns.Availability.getMark and ns.Availability.getMark(id)
  if mark then
    return mark.reason or "unavailable"
  end
  local where = QuestDB.starterWhere(id, world)
  if not where or not where.x then
    return "no starter location"
  end
  if ns.Planner and ns.Planner.pickupZoneSkipped and ns.Planner.pickupZoneSkipped(id, where, world) then
    return "zone skipped"
  end
  local playerZone = playerZoneOf(world)
  if playerZone and where.mapID and where.mapID ~= playerZone then
    return "wrong zone (" .. (where.map or QuestDB.mapName(where.mapID) or tostring(where.mapID)) .. ")"
  end
  if farErrands and farErrands[id] then
    return "not worth the trip (" .. farErrands[id] .. ")"
  end
  return nil, where
end

function QuestDB.zoneAcceptReport(world, opts)
  opts = opts or {}
  local offered, excluded = {}, {}
  if not world then
    return { offered = offered, excluded = excluded }
  end
  local seen = {}
  local playerZone = playerZoneOf(world) or world.mapID
  local function consider(id)
    if not id or seen[id] then
      return
    end
    seen[id] = true
    local q = QuestDB.row(id)
    if not q then
      return
    end
    local reason, where = QuestDB.explainAccept(id, world, opts.skippedQuests, opts.farErrands)
    if reason == "completed" or reason == "in-log" then
      return
    end
    where = where or QuestDB.starterWhere(id, world)
    if where and playerZone and where.mapID and where.mapID ~= playerZone then
      if reason == nil then
        reason = "wrong zone (" .. (where.map or tostring(where.mapID)) .. ")"
      end
    end
    if not where or not where.x then
      if not reason then
        reason = "no starter location"
      end
      -- Still list same-zone-index quests with no coords.
      if not QuestDB.zoneQuests(playerZone) then
        return
      end
      local onZone = false
      local z = QuestDB.zoneQuests(playerZone)
      if z then
        for i = 1, #z do
          if z[i] == id then
            onZone = true
            break
          end
        end
      end
      if not onZone then
        return
      end
    end
    local yards = 4000
    if where and where.x and world.x and ns.Util then
      if where.mapID == playerZone or where.mapID == world.mapID then
        yards = (ns.Util.distance(world.x, world.y, where.x, where.y) or 100) * 40
      end
    end
    if opts.offered and opts.offered[id] then
      reason = nil
    end
    local row = {
      quest = id,
      title = q[1],
      reason = reason,
      yards = yards,
      qlevel = q[2],
      minLevel = q[3],
      where = where,
      -- 0.17.53: "Elite: group suggested" (or "Elite" in a party), nil otherwise.
      elite = ns.Planner and ns.Planner.eliteNote and ns.Planner.eliteNote({ kind = "accept", quest = id }, world) or nil,
    }
    if reason then
      excluded[#excluded + 1] = row
    else
      offered[#offered + 1] = row
    end
  end
  local zone = QuestDB.zoneQuests(playerZone)
  if zone then
    for i = 1, #zone do
      consider(zone[i])
    end
  end
  local starters = QuestDB.questsStartingOn(playerZone)
  if starters then
    for i = 1, #starters do
      consider(starters[i])
    end
  end
  local function byYards(a, b)
    local af = (a.reason and a.reason:find("^faction", 1) and 1) or 0
    local bf = (b.reason and b.reason:find("^faction", 1) and 1) or 0
    if af ~= bf then
      return af < bf
    end
    if (a.yards or 4000) ~= (b.yards or 4000) then
      return (a.yards or 4000) < (b.yards or 4000)
    end
    return (a.quest or 0) < (b.quest or 0)
  end
  table.sort(offered, byYards)
  table.sort(excluded, byYards)
  local player = world.level or 1
  local filtered, seenTitle = {}, {}
  for i = 1, #excluded do
    local row = excluded[i]
    local reason = row.reason or ""
    local skip = reason:find("^faction", 1) or reason:find("^class", 1) or reason == "repeatable"
    if not skip and reason:find("^minLevel", 1) then
      local n = tonumber(reason:match("%d+"))
      if n and n > player + 6 then
        skip = true
      end
    end
    if not skip and row.qlevel and row.qlevel >= 50 and row.qlevel > player + 8 then
      skip = true
    end
    local key = (row.title or "") .. "\0" .. reason
    if not skip and not seenTitle[key] then
      seenTitle[key] = true
      filtered[#filtered + 1] = row
    end
  end
  return { offered = offered, excluded = filtered, mapID = playerZone }
end

local function listHas(arr, id)
  if type(arr) ~= "table" then
    return false
  end
  for i = 1, #arr do
    if arr[i] == id then
      return true
    end
  end
  return false
end

-- 0.17.55: the quest a breadcrumb leads to, from DB/Breadcrumbs.lua
-- (tools/build_breadcrumbs.py: quest_template.BreadcrumbForQuestId, Questie
-- gap-fill, Forever overrides), else NextQuestInChain when isBreadcrumb
-- infers it. The Hermit (165) leads to Supplies from Darkshire (148) with
-- NextQuestInChain 0, so only the table knows it. Nil for a plain quest.
function QuestDB.breadcrumbTarget(id, Q)
  local BC = ns._QD and ns._QD.BC
  if id and BC and BC[id] then
    return BC[id]
  end
  Q = Q or (ns._QD and ns._QD.Q)
  if id and QuestDB.isBreadcrumb(id, Q) then
    return Q[id][8]
  end
  return nil
end

-- Breadcrumb: listed in DB/Breadcrumbs.lua, or this quest's next is a real
-- quest that does not require us (Morgan Stern 1260 → Mudrock 1204), or we
-- are exclusive with our next.
function QuestDB.isBreadcrumb(id, Q)
  Q = Q or (ns._QD and ns._QD.Q)
  local q = Q and Q[id]
  if not q then
    return false
  end
  local BC = ns._QD and ns._QD.BC
  if BC and BC[id] then
    return true
  end
  local nxt = q[8]
  if not nxt or nxt == 0 then
    return false
  end
  if listHas(q[16], nxt) then
    return true
  end
  local nq = Q[nxt]
  if not nq then
    return false
  end
  if listHas(nq[14], id) or listHas(nq[15], id) then
    return false
  end
  return true
end

-- The server stops offering a breadcrumb once its target is in the log or
-- turned in.
function QuestDB.breadcrumbGone(id, world)
  local nxt = QuestDB.breadcrumbTarget(id)
  if not nxt then
    return false
  end
  world = world or {}
  if ns.Engine then
    return ns.Engine.questOn(world, nxt) or ns.Engine.questDone(world, nxt)
  end
  return (world.onQuest and world.onQuest[nxt] ~= nil)
    or (world.completed and world.completed[nxt] == true)
end

local CHAIN_LEAVES = 1
local CHAIN_NOTABLE = 2
local CHAIN_BIGXP = 4
local CHAIN_ELITE = 8
local CHAIN_BREADCRUMB = 16

function QuestDB.baseXP(qlevel)
  qlevel = tonumber(qlevel) or 1
  return 45 + qlevel * 70
end

-- Compact chain rows: C[id] = {index, fullLen, restXP, otherZone, flags, lastQlevel}
-- Only stored for quests with fullLen >= 2. Built at generate time; filled
-- from Q at runtime if the file is missing.
function QuestDB.computeChains(Q)
  Q = Q or (ns._QD and ns._QD.Q)
  local C = {}
  if type(Q) ~= "table" then
    return C
  end
  local pred = {}
  for id, q in pairs(Q) do
    local n = q[8]
    if n and n ~= 0 then
      pred[n] = pred[n] or {}
      pred[n][#pred[n] + 1] = id
    end
  end
  local function walk(id)
    local list, seen = {}, {}
    while id and Q[id] and not seen[id] do
      seen[id] = true
      list[#list + 1] = id
      local n = Q[id][8]
      if not n or n == 0 then
        break
      end
      id = n
    end
    return list
  end
  local function orFlag(flags, bit)
    if not bitset(flags, bit) then
      return flags + bit
    end
    return flags
  end
  local seenHead = {}
  for id in pairs(Q) do
    local head, g = id, 0
    while pred[head] and pred[head][1] and g < 16 do
      head = pred[head][1]
      g = g + 1
    end
    if not seenHead[head] then
      seenHead[head] = true
      local fwd = walk(head)
      if #fwd >= 2 then
        local last = Q[fwd[#fwd]]
        local lastQl = last and last[2] or 0
        local suffix = {}
        suffix[#fwd + 1] = 0
        for i = #fwd, 1, -1 do
          local nq = Q[fwd[i]]
          suffix[i] = (suffix[i + 1] or 0) + QuestDB.baseXP(nq and nq[2])
        end
        for i = 1, #fwd do
          local qid = fwd[i]
          local q = Q[qid]
          local rest = suffix[i + 1] or 0
          local flags, other = 0, 0
          local here = q and q[6] or 0
          for j = i + 1, #fwd do
            local nq = Q[fwd[j]]
            if nq then
              local z = nq[6] or 0
              if z ~= 0 and here ~= 0 and z ~= here then
                other = other ~= 0 and other or z
                flags = orFlag(flags, CHAIN_LEAVES)
              end
              if nq[7] and math.floor(nq[7]) % 2 == 1 then
                flags = orFlag(flags, CHAIN_ELITE)
              end
            end
          end
          local own = QuestDB.baseXP(q and q[2])
          if rest > own * 2.5 or (lastQl or 0) >= ((q and q[2]) or 0) + 4 then
            flags = orFlag(flags, CHAIN_BIGXP)
          end
          if last then
            local hasObj = (type(last[17]) == "table" and last[17][1])
              or (type(last[18]) == "table" and last[18][1])
              or (type(last[19]) == "table" and last[19][1])
            if not hasObj or bitset(flags, CHAIN_BIGXP) then
              flags = orFlag(flags, CHAIN_NOTABLE)
            end
          end
          if QuestDB.isBreadcrumb(qid, Q) then
            flags = orFlag(flags, CHAIN_BREADCRUMB)
          end
          C[qid] = { i, #fwd, rest, other, flags, lastQl }
        end
      end
    end
  end
  return C
end

function QuestDB.ensureChains()
  if not ns._QD then
    return
  end
  if type(ns._QD.C) ~= "table" then
    ns._QD.C = QuestDB.computeChains(ns._QD.Q)
  end
end

function QuestDB.ensureAreas()
  if not ns._QD then
    return
  end
  if type(ns._QD.A) == "table" then
    return ns._QD.A
  end
  if ns.Areas and ns.Areas.computeAreas then
    ns._QD.A = ns.Areas.computeAreas(ns._QD.Q, ns._QD.N, ns._QD.O, ns._QD.I)
  else
    ns._QD.A = {}
  end
  return ns._QD.A
end

function QuestDB.chainInfo(id)
  if not id then
    return nil
  end
  QuestDB.ensureChains()
  local row = ns._QD and ns._QD.C and ns._QD.C[id]
  if type(row) ~= "table" then
    return nil
  end
  local flags = row[5] or 0
  return {
    index = row[1] or 1,
    length = row[2] or 1,
    restXP = row[3] or 0,
    otherZone = row[4] or 0,
    flags = flags,
    lastQlevel = row[6] or 0,
    leavesZone = bitset(flags, CHAIN_LEAVES),
    notable = bitset(flags, CHAIN_NOTABLE),
    bigXP = bitset(flags, CHAIN_BIGXP),
    elite = bitset(flags, CHAIN_ELITE),
    breadcrumb = bitset(flags, CHAIN_BREADCRUMB),
  }
end

