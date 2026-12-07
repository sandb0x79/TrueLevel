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

function QuestDB.row(id)
  if not id or not QuestDB.ready() then
    return nil
  end
  return ns._QD.Q[id]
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

function QuestDB.eligible(id, world)
  local q = QuestDB.row(id)
  if not q then
    return false
  end
  world = world or {}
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

function QuestDB.backbone(faction)
  if not QuestDB.ready() or not ns._QD.backbone then
    return {}
  end
  return ns._QD.backbone[faction] or ns._QD.backbone.Alliance or {}
end

local function firstPoint(packed, world)
  if type(packed) ~= "table" then
    return nil
  end
  local best, bestD, bestSame
  for i = 1, #packed do
    local ui = packed[i][1]
    local pts = packed[i][2]
    if type(pts) == "table" then
      for j = 1, #pts do
        local x, y = pts[j][1], pts[j][2]
        local same = world and world.mapID and ui == world.mapID
        local d = 9999
        if same and world.x and x then
          d = ns.Util.distance(world.x, world.y, x, y) or 9999
        end
        if same then
          if not bestSame or d < (bestD or 9999) then
            bestSame = true
            bestD = d
            best = { mapID = ui, x = x, y = y }
          end
        elseif not bestSame then
          if not best then
            best = { mapID = ui, x = x, y = y }
          end
        end
      end
    end
  end
  if not best then
    return nil
  end
  best.map = QuestDB.mapName(best.mapID)
  return best
end

local function entityWhere(ids, lookup, world)
  if type(ids) ~= "table" or not lookup then
    return nil
  end
  local packedAll = {}
  for i = 1, #ids do
    local row = lookup[ids[i]]
    if row and row[2] then
      local packed = row[2]
      for j = 1, #packed do
        packedAll[#packedAll + 1] = packed[j]
      end
    end
  end
  return firstPoint(packedAll, world)
end

function QuestDB.starterWhere(id, world)
  local q = QuestDB.row(id)
  if not q or not ns._QD then
    return nil
  end
  return entityWhere(q[9], ns._QD.N, world) or entityWhere(q[10], ns._QD.O, world)
end

function QuestDB.enderWhere(id, world)
  local q = QuestDB.row(id)
  if not q or not ns._QD then
    return nil
  end
  return entityWhere(q[12], ns._QD.N, world) or entityWhere(q[13], ns._QD.O, world)
end

local function itemDropWhere(itemIds, world)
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
  return entityWhere(npcIds, ns._QD.N, world) or entityWhere(objIds, ns._QD.O, world)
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
  -- No kill/collect list: "complete" means talk to the ender when the
  -- giver and ender differ. Falling back to the starter pointed Deserters
  -- part 1 at Vimes instead of Balos Jacken.
  if QuestDB.talkToOtherNpc(id) then
    return QuestDB.enderWhere(id, world)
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
  end
  return list
end

local function whereWithNpc(id, w, npcField)
  if not w then
    return nil
  end
  local q = QuestDB.row(id)
  local ids = q and q[npcField]
  if type(ids) == "table" and ids[1] and ns._QD and ns._QD.N and ns._QD.N[ids[1]] then
    w.npc = ns._QD.N[ids[1]][1]
  end
  return w
end

function QuestDB.makeStep(kind, id, world)
  local q = QuestDB.row(id)
  if not q then
    return nil
  end
  local where
  if kind == "accept" then
    where = whereWithNpc(id, QuestDB.starterWhere(id, world), 9)
  elseif kind == "turnin" then
    where = whereWithNpc(id, QuestDB.enderWhere(id, world), 12)
  else
    where = QuestDB.objectiveWhere(id, world) or QuestDB.starterWhere(id, world)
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
  return {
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
end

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
      if QuestDB.isDungeon(id) or QuestDB.isRepeatable(id) then
        return
      end
      if QuestDB.exclusiveBlocked(id, world) then
        return
      end
      if not QuestDB.prereqsMet(id, world) then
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

  local zone = QuestDB.zoneQuests(world.mapID)
  if zone then
    for i = 1, #zone do
      consider(zone[i])
    end
  end
  if world.onQuest then
    for id in pairs(world.onQuest) do
      consider(id)
    end
  end
  return out
end
