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

function QuestDB.starterWhere(id, world)
  local q = QuestDB.row(id)
  if not q or not ns._QD then
    return nil
  end
  return entityWhere(q[9], ns._QD.N, world)
    or entityWhere(q[10], ns._QD.O, world)
    or itemDropWhere(q[11], world)
end

function QuestDB.enderWhere(id, world)
  local q = QuestDB.row(id)
  if not q or not ns._QD then
    return nil
  end
  return entityWhere(q[12], ns._QD.N, world) or entityWhere(q[13], ns._QD.O, world)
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

function QuestDB.isItemStart(id)
  local q = QuestDB.row(id)
  if not q then
    return false
  end
  if nonemptyIds(q[11]) then
    return true
  end
  return nonemptyIds(q[10]) and not nonemptyIds(q[9])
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
          if mapID and type(row[2]) == "table" then
            for k = 1, #row[2] do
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

-- Max creature level among kill/loot targets. Sparse Lv from DB/MobLevels.lua.
function QuestDB.npcMaxLevel(npcId)
  if not npcId or not ns._QD or not ns._QD.Lv then
    return nil
  end
  return ns._QD.Lv[npcId]
end

function QuestDB.objectiveMobLevel(id)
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

function QuestDB.isKillLootObjective(id)
  local q = QuestDB.row(id)
  if not q then
    return false
  end
  if QuestDB.talkToOtherNpc(id) then
    return false
  end
  return nonemptyIds(q[17]) or nonemptyIds(q[19])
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
  if kind == "accept" and QuestDB.isItemStart(id) then
    step.itemStart = true
    step.optional = true
    local obj = QuestDB.startObjectName(id)
    local mob = QuestDB.startDropMobName(id, world)
    if obj then
      step.text = "Loot " .. obj .. " (starts " .. q[1] .. ")."
      if where and (not where.npc or where.npc == "") then
        where.npc = obj
      end
    elseif mob then
      step.text = "Loot the starting item from " .. mob .. " (starts " .. q[1] .. ")."
      if where and (not where.npc or where.npc == "") then
        where.npc = mob
      end
    else
      step.text = "Loot the item that starts " .. q[1] .. "."
    end
  end
  if ns.Areas and ns.Areas.applyToStep then
    return ns.Areas.applyToStep(step, world)
  end
  return step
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
      if QuestDB.breadcrumbGone(id, world) then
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

-- Breadcrumb: this quest's next is a real quest that does not require us
-- (Morgan Stern 1260 → Mudrock 1204), or we are exclusive with our next.
function QuestDB.isBreadcrumb(id, Q)
  Q = Q or (ns._QD and ns._QD.Q)
  local q = Q and Q[id]
  if not q then
    return false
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

function QuestDB.breadcrumbGone(id, world)
  if not QuestDB.isBreadcrumb(id) then
    return false
  end
  world = world or {}
  local nxt = QuestDB.row(id)[8]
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

