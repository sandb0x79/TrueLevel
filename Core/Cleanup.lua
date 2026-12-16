--[[
  0.17.4 quest log cleanup: which quests in your log the current plan does
  not use, and why. Pure logic, no frames and no client calls; UI/Cleanup.lua
  shows the list and only a click on its own Yes button abandons a quest.
  TrueLevel never abandons on its own.

  The verdicts are the planner's own (Planner.isGreyInLog,
  Planner.shouldDeprioritize, the zone backbone), never a second planner.
  Rule of thumb: when unsure, a quest is not flagged.

  Never flagged:
    - the current or Next step's quest
    - a quest complete and ready to turn in
    - a class quest
    - a quest started by an item (the item is gone once accepted), or one
      whose objective items you already started collecting
    - an early step of a chain that the guide uses later, or whose chain
      still pays XP later (Notable / big XP / last quest not gray)

  Reasons, first match wins:
    "Gray: 15 XP"                                  Planner.isGreyInLog
    "Dungeon quest (level 42): the plan skips it"  also Elite / Group / Battleground
    "Kalimdor: not on route until level 42"        later zone on the route
    "Kalimdor: not on route"                       zone behind you or off it
    "No TrueLevel data, check it yourself"         no DB row, no guide step,
                                                   no objective progress; sorted last
]]

local ns = TrueLevel
local Cleanup = {}
ns.Cleanup = Cleanup

-- A zone the route reaches within this many levels is "on the route soon".
Cleanup.SOON_LEVELS = 3
-- How far a chain is followed forward (q[8] next quest links).
Cleanup.CHAIN_WALK = 30
-- Client quest log cap when the client does not say (classic: 20).
Cleanup.DEFAULT_CAP = 20
Cleanup.LOG_FULL_TEXT = "Quest log full: /tl cleanup"

local REASON_ORDER = { gray = 1, skipped = 2, continent = 3, nodata = 4 }

local function nonempty(list)
  return type(list) == "table" and #list > 0
end

local function questOfStep(step)
  return step and step.quest or nil
end

-- Quests the plan shows right now (current, Next, the pick before a pin).
local function usedNow(result)
  local used = {}
  if type(result) ~= "table" then
    return used
  end
  local list = { result.current, result.next, result.computed }
  for i = 1, 3 do
    local q = questOfStep(list[i])
    if q then
      used[q] = true
    end
  end
  return used
end

-- The guide's step for this quest: complete or turn-in first, else any.
local function guideStepFor(guide, questID)
  if not guide or type(guide.steps) ~= "table" then
    return nil
  end
  local any
  for i = 1, #guide.steps do
    local s = guide.steps[i]
    if s.quest == questID then
      if s.kind == "complete" or s.kind == "turnin" then
        return s
      end
      any = any or s
    end
  end
  return any
end

local function guideQuests(guide)
  local set = {}
  if guide and type(guide.steps) == "table" then
    for i = 1, #guide.steps do
      local q = guide.steps[i].quest
      if q then
        set[q] = true
      end
    end
  end
  return set
end

-- True when any objective item already has progress or sits in bags.
local function itemProgress(questID, row, world)
  local entry = world.onQuest and world.onQuest[questID]
  local objs = entry and entry.objectives
  if type(objs) == "table" then
    for i = 1, #objs do
      if (tonumber(objs[i].numFulfilled) or 0) > 0 then
        return true
      end
    end
  end
  local items = row and row[19]
  -- The client gave no objectives for a quest whose items the DB lists:
  -- progress cannot be told, so unsure.
  if nonempty(items) and not nonempty(objs) then
    return true
  end
  if nonempty(items) then
    for i = 1, #items do
      if ns.QuestDB.itemCount(world, items[i]) > 0 then
        return true
      end
    end
  end
  return false
end

-- An early chain step is kept when a later link is in the guide or shown
-- now, or the chain data says the rest of the chain is still worth it.
local function chainUsedLater(questID, world, inGuide, used)
  local QD = ns.QuestDB
  local info = QD.chainInfo and QD.chainInfo(questID)
  local row = QD.row(questID)
  local nextId = row and tonumber(row[8]) or 0
  if not info and nextId == 0 then
    return false
  end
  local seen = { [questID] = true }
  local id = nextId
  for _ = 1, Cleanup.CHAIN_WALK do
    if not id or id == 0 or seen[id] then
      break
    end
    seen[id] = true
    if inGuide[id] or used[id] then
      return true
    end
    local r = QD.row(id)
    id = r and tonumber(r[8]) or 0
  end
  if info and (info.index or 1) < (info.length or 1) then
    if info.notable or info.bigXP then
      return true
    end
    local grey = ns.Engine.greyLevel(world.level or 1)
    if (info.lastQlevel or 0) > grey then
      return true
    end
  end
  return false
end

local function neverFlag(questID, row, step, world, inGuide, used)
  if used[questID] then
    return "shown now"
  end
  local entry = world.onQuest[questID]
  if (entry and entry.complete) or ns.Engine.questReady(world, questID) then
    return "ready to turn in"
  end
  if ns.QuestDB.isClassQuest(questID) or (step and ns.Planner.isClassStep(step)) then
    return "class quest"
  end
  -- 0.17.40: a real item start only. An item an NPC or object hands you on
  -- accept comes back from that giver, so it does not keep the quest.
  if row and ns.QuestDB.isItemStart(questID) then
    return "started by an item"
  end
  if row and nonempty(row[19]) and itemProgress(questID, row, world) then
    return "objective items collected"
  end
  if chainUsedLater(questID, world, inGuide, used) then
    return "chain continues"
  end
  return nil
end

-- About the level the route reaches a zone: the planner's hub level when
-- the zone has a hub, else the lower quartile of the zone's quest levels
-- for this faction. nil when the zone has no usable quests.
local entryCache = {}
function Cleanup.zoneEntryLevel(mapID, faction)
  local hub = ns.Planner.hubLevel and ns.Planner.hubLevel(mapID, faction)
  if hub then
    return hub
  end
  local key = tostring(mapID) .. ":" .. tostring(faction)
  if entryCache[key] ~= nil then
    return entryCache[key] or nil
  end
  local QD = ns.QuestDB
  local ids = mapID and QD.zoneQuests and QD.zoneQuests(mapID)
  local levels = {}
  if ids then
    for i = 1, #ids do
      local r = QD.row(ids[i])
      local lv = r and tonumber(r[2]) or 0
      local fac = r and QD.factionOf(r[4])
      if lv > 0 and (not fac or not faction or fac == faction) then
        levels[#levels + 1] = lv
      end
    end
  end
  local out = false
  if #levels > 0 then
    table.sort(levels)
    out = levels[math.max(1, math.floor(#levels / 4 + 0.5))]
  end
  entryCache[key] = out
  return out or nil
end

local function stepMapID(step, row)
  local m = step and step.where and step.where.mapID
  if not m and row then
    m = tonumber(row[6])
    if m == 0 then
      m = nil
    end
  end
  return m
end

local function routeBackbone(world, guide)
  local bb = ns.QuestDB.backbone(world.faction)
  if #bb == 0 then
    bb = ns.Planner.backbone(guide)
  end
  return bb
end

-- "Kalimdor: not on route until level 42", "Kalimdor: not on route", or
-- nil when the quest is on this continent, on the way, or unsure.
local function continentReason(step, row, world, result, guide)
  local U, P = ns.Util, ns.Planner
  local m = stepMapID(step, row)
  if not m or not world.mapID or not U.crossContinent(world.mapID, m) then
    return nil
  end
  -- The plan is already heading to that continent.
  local heading = { result and result.current, result and result.next }
  for i = 1, 2 do
    local hm = heading[i] and heading[i].where and heading[i].where.mapID
    if hm and not U.crossContinent(hm, m) then
      return nil
    end
  end
  local name = U.continentName(m) or "Another continent"
  local bb = routeBackbone(world, guide)
  local zone = P.zoneMapID(m) or m
  local here = (result and result.focusMapID) or P.zoneMapID(world.mapID) or world.mapID
  local bi = P.backboneIndex(bb, zone)
  local hi = P.backboneIndex(bb, here)
  if bi and hi and bi > hi then
    local entry = Cleanup.zoneEntryLevel(zone, world.faction)
    if not entry then
      return nil
    end
    if entry - (world.level or 1) <= Cleanup.SOON_LEVELS then
      return nil
    end
    return name .. ": not on route until level " .. entry, "continent"
  end
  if bi and not hi then
    -- The player's zone is off the route: no way to say what comes next.
    return nil
  end
  return name .. ": not on route", "continent"
end

local function skippedReason(step, row, questID, world)
  local P = ns.Planner
  -- 0.17.50: a battleground quest is skipped in every mode and in a group
  -- (Planner.shouldDeprioritize, same QuestDB.isBattleground predicate).
  -- A ready quest is left alone: its reward is waiting.
  if ns.QuestDB.isBattleground(questID) and not ns.Engine.questReady(world, questID) then
    local lv = P.questLevel(step)
    local lvText = (lv and lv > 0) and (" (level " .. lv .. ")") or ""
    return "Battleground quest" .. lvText .. ": the plan skips it", "skipped"
  end
  -- 0.17.51: an Ahn'Qiraj War Effort quest likewise (QuestDB.isWarEffort).
  if ns.QuestDB.isWarEffort(questID) and not ns.Engine.questReady(world, questID) then
    local lv = P.questLevel(step)
    local lvText = (lv and lv > 0) and (" (level " .. lv .. ")") or ""
    return "War Effort quest" .. lvText .. ": the plan skips it", "skipped"
  end
  -- 0.17.59: a quest Questie hides on Forever likewise (QuestDB.isQuestieHidden).
  if ns.QuestDB.isQuestieHidden(questID) and not ns.Engine.questReady(world, questID) then
    local lv = P.questLevel(step)
    local lvText = (lv and lv > 0) and (" (level " .. lv .. ")") or ""
    return "Not a Forever quest" .. lvText .. ": the plan skips it", "skipped"
  end
  if P.settingsMode() == "complete" or P.isGrouped(world) then
    return nil
  end
  if not P.shouldDeprioritize(step, world) then
    return nil
  end
  local kind
  if ns.QuestDB.isDungeon(questID) then
    kind = "Dungeon"
  elseif step.elite then
    kind = "Elite"
  elseif step.group then
    kind = "Group"
  end
  if not kind then
    return nil
  end
  local lv = P.questLevel(step)
  local lvText = (lv and lv > 0) and (" (level " .. lv .. ")") or ""
  return kind .. " quest" .. lvText .. ": the plan skips it", "skipped"
end

-- One verdict for one quest in the log: reason, kind; or nil, whyKept.
function Cleanup.verdict(questID, world, result, guide, ctx)
  ctx = ctx or {}
  local inGuide = ctx.inGuide or guideQuests(guide)
  local used = ctx.used or usedNow(result)
  local QD, P = ns.QuestDB, ns.Planner
  local row = QD.row(questID)
  local step = guideStepFor(guide, questID)
  if not step and row then
    local kind = ns.Engine.questReady(world, questID) and "turnin" or "complete"
    step = QD.makeStep(kind, questID, world)
  end
  local kept = neverFlag(questID, row, step, world, inGuide, used)
  if kept then
    return nil, kept
  end
  if not step then
    local entry = world.onQuest and world.onQuest[questID]
    local objs = entry and entry.objectives
    if type(objs) == "table" then
      for i = 1, #objs do
        if (tonumber(objs[i].numFulfilled) or 0) > 0 then
          return nil, "no data, has progress"
        end
      end
    end
    return "No TrueLevel data, check it yourself", "nodata"
  end
  if P.isGreyInLog(step, world) then
    local xp = math.floor(P.estimatedXP(step, world) + 0.5)
    return "Gray: " .. xp .. " XP", "gray"
  end
  local r, k = skippedReason(step, row, questID, world)
  if r then
    return r, k
  end
  r, k = continentReason(step, row, world, result, guide)
  if r then
    return r, k
  end
  return nil, "used"
end

-- Every quest in the log the plan does not use:
-- { { questID, title, reason, kind }, ... }, gray first, then by title.
-- opts.titleOf(questID) supplies the live log title when there is one.
function Cleanup.scan(world, result, guide, opts)
  local out = {}
  if type(world) ~= "table" or type(world.onQuest) ~= "table" then
    return out
  end
  opts = opts or {}
  local ctx = { inGuide = guideQuests(guide), used = usedNow(result) }
  local ids = {}
  for id in pairs(world.onQuest) do
    ids[#ids + 1] = id
  end
  table.sort(ids)
  for i = 1, #ids do
    local id = ids[i]
    local reason, kind = Cleanup.verdict(id, world, result, guide, ctx)
    if reason then
      local title = opts.titleOf and opts.titleOf(id) or nil
      if type(title) ~= "string" or title == "" then
        title = ns.QuestDB.name(id) or ("Quest " .. tostring(id))
      end
      out[#out + 1] = { questID = id, title = title, reason = reason, kind = kind }
    end
  end
  table.sort(out, function(a, b)
    local oa, ob = REASON_ORDER[a.kind] or 9, REASON_ORDER[b.kind] or 9
    if oa ~= ob then
      return oa < ob
    end
    if a.title ~= b.title then
      return a.title < b.title
    end
    return a.questID < b.questID
  end)
  return out
end

-- Planned pickups (current, Next and the hub list), one per quest.
function Cleanup.plannedPickups(result)
  if type(result) ~= "table" then
    return 0
  end
  local seen, n = {}, 0
  local function add(step)
    if step and step.kind == "accept" then
      local key = step.quest or step.id
      if key ~= nil and not seen[key] then
        seen[key] = true
        n = n + 1
      end
    end
  end
  add(result.current)
  add(result.next)
  if type(result.pickups) == "table" then
    for i = 1, #result.pickups do
      add(result.pickups[i])
    end
  end
  return n
end

-- The window hint, once per resolve: the log is at the cap or one short
-- and the planned pickups do not fit. nil otherwise.
function Cleanup.logFullHint(count, cap, result)
  count, cap = tonumber(count), tonumber(cap)
  if not count or not cap or cap <= 0 then
    return nil
  end
  local free = cap - count
  if free > 1 then
    return nil
  end
  if Cleanup.plannedPickups(result) <= free then
    return nil
  end
  return Cleanup.LOG_FULL_TEXT
end
