--[[
  Zone-aware planner.

  The linear engine still walks every step for progress counts and skip
  reasons. When the player’s mapID is known, this layer chooses *what to
  show* so the window guides from where they are instead of blindly
  driving the first unsatisfied step on the curated list.

  Backbone  = unique where.mapID values in guide order (the intended
              zone sequence).
  Focus     = current map if it still has real work (pickup / complete /
              turn-in / use); otherwise the next backbone zone with work,
              preferring zones that already have a quest in the log.
  Score     = hub work within ~180 yd first (pickups + ready turn-ins
              batched before leaving town), then estimated XP/minute
              with clustered objectives. Optional steps do not get the
              hub bonus unless they are "while you're here" (~30 yd).
              Inside a hub, the current step is the nearest required
              giver from the player (nearest-neighbor tour), not the
              highest XP/min score. Far turn-ins are held until the
              route passes their NPC unless a follow-up unlocks here.
              Same-zone always beats another zone. Earlier-zone leftovers
              (Stromgarde Badges while you stand in Theramore) are tagged
              "away". Live NPC target/gossip promotes a matching pickup
              or turn-in immediately. Hysteresis sticks the current step
              until another is clearly better.

  Pickup suggestions are unsatisfied accept steps in the focus zone that
  the player qualifies for and has not completed. They are first-class
  (they can be the current step, and extras are listed as pickups).

  Recomputed from Engine.resolve on quest-log / zone / level events
  (throttled in Events.lua). No OnUpdate.

  Without a mapID this module is not used; Engine.resolve stays linear so
  existing log-only tests keep their meaning.
]]

local ns = TrueLevel
local Planner = {}
ns.Planner = Planner

local KIND_SCORE = {
  turnin = 900,
  complete = 700,
  use = 650,
  accept = 520,
  goto = 120,
  bind = 100,
  taxi = 100,
  hearth = 80,
  train = 70,
}

local function stepMap(step)
  return step and step.where and step.where.mapID or nil
end

local function questWorkKind(kind)
  return kind == "accept" or kind == "complete" or kind == "turnin" or kind == "use"
end

function Planner.backbone(guide)
  local order, seen = {}, {}
  if not guide or not guide.steps then
    return order
  end
  for i = 1, #guide.steps do
    local m = stepMap(guide.steps[i])
    if m and not seen[m] then
      seen[m] = true
      order[#order + 1] = m
    end
  end
  return order
end

function Planner.backboneIndex(backbone, mapID)
  if not mapID then
    return nil
  end
  for i = 1, #backbone do
    if backbone[i] == mapID then
      return i
    end
  end
  return nil
end

local function prereqsMet(step, world)
  local req = step.requiresQuest
  if not req or #req == 0 then
    return true
  end
  for i = 1, #req do
    if not ns.Engine.questDone(world, req[i]) then
      return false
    end
  end
  return true
end

-- A candidate is an unsatisfied applicable step the player can actually
-- act on in the focus zone (or, for routing, travel into it).
function Planner.isActionable(step, world, why)
  if not step then
    return false
  end
  local kind = step.kind
  if kind == "ding" then
    return false
  end
  local q = step.quest
  if kind == "accept" then
    if ns.Engine.questOn(world, q) or ns.Engine.questDone(world, q) then
      return false
    end
    if not prereqsMet(step, world) then
      return false
    end
    if ns.Availability and ns.Availability.pickupGone and ns.Availability.pickupGone(q, world) then
      return false
    end
    return true
  end
  if kind == "complete" or kind == "use" then
    return ns.Engine.questOn(world, q) and not ns.Engine.questDone(world, q)
  end
  if kind == "turnin" then
    if ns.Engine.questDone(world, q) then
      return false
    end
    if not ns.Engine.questOn(world, q) then
      return false
    end
    -- Empty-objective / ready quests can be turned in now; otherwise the
    -- matching complete step is the action.
    return ns.Engine.questReady(world, q)
  end
  if ns.Engine.isTravelKind(kind) then
    return why == "need-travel"
  end
  return false
end

-- Hub radius: pickups / ready turn-ins / nearby objectives inside this
-- band are batched before any far target. Vanilla run ~7 yd/s.
-- WHILE_HERE: optional steps only join the town tour when they are
-- basically free (standing next to the giver) or Complete-everything.
Planner.NEAR_YARDS = 180
Planner.WHILE_HERE_YARDS = 30
Planner.CLUSTER_YARDS = 220
Planner.RUN_SPEED = 7
Planner.HYSTERESIS_YARDS = 20
Planner.HYSTERESIS_SCORE = 800
Planner.WHY_LIMIT = 5

function Planner.settingsMode()
  local m = ns.Settings and ns.Settings.get("efficiencyMode")
  if m == "maxxp" or m == "complete" or m == "balanced" then
    return m
  end
  return "balanced"
end

function Planner.overLevelLimit()
  local n = ns.Settings and tonumber(ns.Settings.get("overLevel"))
  if not n then
    return 3
  end
  if n < 0 then
    return 0
  end
  if n > 10 then
    return 10
  end
  return n
end

function Planner.isGrey(step, world)
  if not step then
    return false
  end
  if step.grey then
    return true
  end
  local qlevel = step.qlevel
  if qlevel and world and world.level and ns.Engine then
    return qlevel <= ns.Engine.greyLevel(world.level)
  end
  return false
end

-- Vanilla-ish quest XP, scaled by colour so grey is almost worthless.
function Planner.xpScale(qlevel, playerLevel)
  if not qlevel or not playerLevel then
    return 0.85
  end
  if ns.Engine and qlevel <= ns.Engine.greyLevel(playerLevel) then
    return 0.02
  end
  local diff = qlevel - playerLevel
  if diff > Planner.overLevelLimit() then
    return 0.12
  end
  if diff >= 3 then
    return 1.05
  end
  if diff >= -2 then
    return 1.0
  end
  return 0.5
end

function Planner.estimatedXP(step, world)
  local qlevel = (step and step.qlevel) or (world and world.level) or 1
  local player = (world and world.level) or qlevel
  return (45 + qlevel * 70) * Planner.xpScale(qlevel, player)
end

local function commaXP(n)
  n = math.floor((tonumber(n) or 0) + 0.5)
  local s = tostring(n)
  local k
  while true do
    s, k = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
    if k == 0 then
      break
    end
  end
  return s
end

-- Remaining-chain metadata. Tests may inject chainRestXP / chainLength on the step.
function Planner.chainMeta(step, world)
  if not step then
    return nil
  end
  local info
  if step.chainRestXP or step.chainLength then
    info = {
      index = step.chainIndex or 1,
      length = step.chainLength or 1,
      restXP = step.chainRestXP or 0,
      lastQlevel = step.chainLastQlevel or step.qlevel or (world and world.level) or 1,
      leavesZone = step.chainLeavesZone and true or false,
      notable = step.chainNotable and true or false,
      elite = step.chainElite and true or false,
      unverified = step.verified == false or step.chainUnverified and true or false,
    }
  elseif step.quest and ns.QuestDB and ns.QuestDB.chainInfo then
    info = ns.QuestDB.chainInfo(step.quest)
    if info then
      info.unverified = step.verified == false
    end
  end
  if not info or (info.length or 1) < 2 then
    return nil
  end
  return info
end

-- Discounted remaining chain XP. Never used outside XP/min (nearby/optional
-- ranks stay in nearbyWeight). Far / other-zone / over-level / elite /
-- unverified follow-ups shrink the share.
function Planner.chainShare(step, world)
  local info = Planner.chainMeta(step, world)
  if not info then
    return 0
  end
  local player = (world and world.level) or info.lastQlevel or 1
  local rest = (info.restXP or 0) * Planner.xpScale(info.lastQlevel or player, player)
  if rest <= 0 then
    return 0
  end
  local remain = math.max((info.length or 1) - (info.index or 1), 1)
  local share = 0.82 ^ math.min(remain - 1, 6)
  if info.leavesZone or step.chainLeavesZone then
    share = share * 0.42
  end
  local over = Planner.overLevelLimit()
  local lastQl = info.lastQlevel or player
  if lastQl > player + over then
    share = share * 0.22
  elseif lastQl > player then
    share = share * 0.55
  end
  if info.elite or step.chainElite then
    share = share * 0.35
  end
  if info.unverified or step.chainUnverified then
    share = share * 0.4
  end
  return rest * share
end

function Planner.chainLabel(step, world)
  local info = Planner.chainMeta(step, world)
  if not info then
    return nil
  end
  local own = Planner.estimatedXP(step, world)
  local rest = info.restXP or 0
  local player = (world and world.level) or info.lastQlevel or 1
  rest = rest * Planner.xpScale(info.lastQlevel or player, player)
  local total = own + rest
  local bit = "Chain " .. tostring(info.index or 1) .. "/" .. tostring(info.length or 1)
    .. ": +" .. commaXP(total) .. " XP total"
  if info.notable then
    bit = bit .. ", ends with item reward"
  end
  return bit
end

function Planner.objectiveSeconds(step)
  if not step then
    return 20
  end
  local kind = step.kind
  if kind == "accept" or kind == "turnin" then
    return 12
  end
  if kind == "complete" or kind == "use" then
    if step.quest and ns.QuestDB and ns.QuestDB.hasListedObjectives and ns.QuestDB.hasListedObjectives(step.quest) then
      return 75
    end
    return 25
  end
  return 20
end

function Planner.stepYards(step, world, from)
  from = from or world
  if not step or not step.where or not step.where.x or not from or not from.x then
    return 4000
  end
  local toMap = step.where.mapID or from.mapID
  local fromMap = from.mapID
  if ns.Compat and ns.Compat.worldDistance then
    local d = ns.Compat.worldDistance(fromMap, from.x, from.y, toMap, step.where.x, step.where.y)
    if d then
      return d
    end
  end
  -- Percent fallback is only valid on the same uiMapID. Mixing a Theramore
  -- inn child-map percent with Dustwallow 1445 made Guard Byron look closer
  -- than Morgan Stern even when the player was standing on Stern.
  if fromMap and toMap and fromMap ~= toMap then
    return 4000
  end
  local pct = ns.Util.distance(from.x, from.y, step.where.x, step.where.y)
  if pct then
    return pct * 40
  end
  return 4000
end

-- Prefer the player's position on the focus/zone map so an inn sub-map
-- still measures Dustwallow percents. Tests inject x/y on the zone map
-- already and are left alone.
function Planner.playerAnchor(world, mapID)
  if not world then
    return world
  end
  mapID = mapID or world.mapID
  if world.mapID and mapID and world.mapID == mapID and world.x then
    return world
  end
  if ns.Compat and ns.Compat.playerXYForStep and mapID then
    local m, x, y = ns.Compat.playerXYForStep(mapID)
    if x and y then
      if ns.Util and ns.Util.toPercent then
        x, y = ns.Util.toPercent(x, y)
      end
      if x and y then
        local from = {}
        for k, v in pairs(world) do
          from[k] = v
        end
        from.mapID = m or mapID
        from.x, from.y = x, y
        return from
      end
    end
  end
  return world
end

function Planner.shouldDeprioritize(step, world)
  local mode = Planner.settingsMode()
  if mode == "complete" or not step then
    return false
  end
  if step.kind ~= "accept" then
    return false
  end
  if step.elite or step.group then
    return true
  end
  if step.quest and ns.QuestDB and ns.QuestDB.isDungeon and ns.QuestDB.isDungeon(step.quest) then
    return true
  end
  if step.qlevel and world and world.level and step.qlevel > world.level + Planner.overLevelLimit() then
    return true
  end
  if Planner.isGrey(step, world) then
    return true
  end
  return false
end

-- Known hop only. No pathfinding, no per-frame taxi scan.
function Planner.flightSeconds(from, destStep)
  if destStep and destStep.flightSeconds then
    return destStep.flightSeconds
  end
  if from and from.flightSeconds and destStep and destStep.id and from.flightSeconds[destStep.id] then
    return from.flightSeconds[destStep.id]
  end
  return nil
end

function Planner.followUpInHub(step, world)
  local id = step and step.quest
  if not id or not ns.QuestDB or not ns.QuestDB.row then
    return false
  end
  local row = ns.QuestDB.row(id)
  local nextId = row and row[8]
  if not nextId or nextId == 0 then
    return false
  end
  local where = ns.QuestDB.starterWhere and ns.QuestDB.starterWhere(nextId, world)
  if not where or not where.x then
    return false
  end
  return Planner.stepYards({ where = where }, world) <= Planner.NEAR_YARDS
end

-- Hold a far ready turn-in while hub work is still sitting next to the player,
-- unless turning it in unlocks a follow-up in this hub or it is tagged upgrade.
function Planner.holdFarTurnin(step, world, hubBusy)
  if not step or step.kind ~= "turnin" then
    return false
  end
  if Planner.settingsMode() == "complete" then
    return false
  end
  if Planner.stepYards(step, world) <= Planner.NEAR_YARDS then
    return false
  end
  if step.upgrade or Planner.followUpInHub(step, world) then
    return false
  end
  return hubBusy and true or false
end

function Planner.hearthHelps(world, destStep)
  if not world or not world.hearthReady or not destStep or not destStep.where then
    return false
  end
  local destMap, destName = destStep.where.mapID, destStep.where.map
  local bound = false
  if world.bindMapID and destMap and world.bindMapID == destMap then
    bound = true
  elseif world.bindZone and destName and world.bindZone == destName then
    bound = true
  end
  if not bound then
    return false
  end
  return Planner.stepYards(destStep, world) / Planner.RUN_SPEED >= 45
end

function Planner.hubHasWork(cands, world)
  if not cands then
    return false
  end
  local mode = Planner.settingsMode()
  for i = 1, #cands do
    local step = cands[i].step
    if questWorkKind(step.kind) and not Planner.shouldDeprioritize(step, world) and not Planner.isGrey(step, world) then
      local yards = Planner.stepYards(step, world)
      if not step.optional and yards <= Planner.NEAR_YARDS then
        return true
      end
      if step.optional and yards <= Planner.WHILE_HERE_YARDS then
        return true
      end
      if step.optional and mode == "complete" and yards <= Planner.NEAR_YARDS then
        return true
      end
    end
  end
  return false
end

function Planner.npcIdsForStep(step)
  if not step or not step.quest or not ns.QuestDB or not ns.QuestDB.row then
    return nil
  end
  local q = ns.QuestDB.row(step.quest)
  if not q then
    return nil
  end
  local kind = step.kind
  if kind == "turnin" then
    return q[12]
  end
  if kind == "complete" and ns.QuestDB.talkToOtherNpc and ns.QuestDB.talkToOtherNpc(step.quest) then
    return q[12]
  end
  if kind == "accept" then
    return q[9]
  end
  return nil
end

function Planner.matchesLiveNpc(step, world)
  if not step or not world then
    return false
  end
  local kind = step.kind
  if kind ~= "accept" and kind ~= "turnin" then
    if not (kind == "complete" and step.quest and ns.QuestDB and ns.QuestDB.talkToOtherNpc and ns.QuestDB.talkToOtherNpc(step.quest)) then
      return false
    end
  end
  if world.dialogQuestID and step.quest and world.dialogQuestID == step.quest then
    return true
  end
  if world.availableQuests and step.quest and ns.Availability and ns.Availability.gossipHasQuest then
    if ns.Availability.gossipHasQuest(world.availableQuests, step.quest, step.title) then
      return true
    end
  end
  -- Unverified optional pickups only promote when the client actually offers them.
  if Planner.isLowConfidence(step, world) then
    return false
  end
  local npcId = world.talkNpcId or world.targetNpcId or world.mouseoverNpcId
  local npcName = world.talkNpcName or world.targetNpcName or world.mouseoverNpcName
  if npcId then
    local ids = Planner.npcIdsForStep(step)
    if type(ids) == "table" then
      for i = 1, #ids do
        if ids[i] == npcId then
          return true
        end
      end
    end
  end
  if npcName and step.where and step.where.npc then
    if string.lower(npcName) == string.lower(step.where.npc) then
      return true
    end
  end
  return false
end

-- Lower is better. Required givers at your feet beat optional givers at
-- your feet; optional only joins the tour when it is within WHILE_HERE
-- (or anywhere in the hub under Complete everything). Far work shares
-- weight 50 and is ordered by score instead.
function Planner.isLowConfidence(step, world)
  if not step or step.kind ~= "accept" then
    return false
  end
  if not step.optional then
    return false
  end
  if step.verified ~= false then
    return false
  end
  if ns.Availability and ns.Availability.isConfirmed and ns.Availability.isConfirmed(step.quest) then
    return false
  end
  if world and world.dialogQuestID and step.quest and world.dialogQuestID == step.quest then
    return false
  end
  if world and world.availableQuests and ns.Availability and ns.Availability.gossipHasQuest then
    if ns.Availability.gossipHasQuest(world.availableQuests, step.quest, step.title) then
      return false
    end
  end
  return true
end

function Planner.nearbyWeight(step, yards, world)
  yards = yards or 4000
  if not step or not questWorkKind(step.kind) then
    return 50
  end
  if Planner.shouldDeprioritize(step, world) or Planner.isGrey(step, world) then
    return 60
  end
  if Planner.isLowConfidence(step, world) then
    if yards <= Planner.WHILE_HERE_YARDS then
      return 28 + yards / 1000
    end
    if yards <= Planner.NEAR_YARDS then
      return 40 + yards / 1000
    end
    return 55
  end
  if yards <= Planner.WHILE_HERE_YARDS then
    local opt = step.optional and 1 or 0
    return opt * 0.5 + yards / 1000
  end
  if not step.optional and yards <= Planner.NEAR_YARDS then
    return 10 + yards / 1000
  end
  if step.optional and yards <= Planner.NEAR_YARDS then
    if Planner.settingsMode() == "complete" then
      return 15 + yards / 1000
    end
    return 25 + yards / 1000
  end
  return 50
end

function Planner.compareRanked(a, b)
  local al, bl = a.live and 1 or 0, b.live and 1 or 0
  if al ~= bl then
    return al > bl
  end
  if a.weight ~= b.weight then
    return a.weight < b.weight
  end
  if (a.weight or 50) < 50 and a.yards ~= b.yards then
    return (a.yards or 4000) < (b.yards or 4000)
  end
  if a.score ~= b.score then
    return (a.score or 0) > (b.score or 0)
  end
  return (a.index or 0) < (b.index or 0)
end

function Planner.buildWhyList(ranked, world, n)
  n = n or Planner.WHY_LIMIT
  local out = {}
  if not ranked then
    return out
  end
  for i = 1, math.min(n, #ranked) do
    local e = ranked[i]
    local st = e.step
    out[#out + 1] = {
      id = st.id,
      title = st.title,
      quest = st.quest,
      kind = st.kind,
      npc = st.where and st.where.npc or nil,
      yards = e.yards,
      score = e.score,
      weight = e.weight,
      optional = st.optional and true or false,
      held = e.held and true or false,
      live = e.live and true or false,
      grey = Planner.isGrey(st, world) and true or false,
      reason = e.why,
      chain = Planner.chainLabel(st, world),
      lowConfidence = Planner.isLowConfidence(st, world) and true or false,
    }
  end
  return out
end

function Planner.formatWhy(whyList)
  local lines = {}
  if not whyList or #whyList == 0 then
    return { "No candidate steps." }
  end
  for i = 1, #whyList do
    local e = whyList[i]
    local flags = {}
    if e.optional then
      flags[#flags + 1] = "optional"
    end
    if e.held then
      flags[#flags + 1] = "held"
    end
    if e.live then
      flags[#flags + 1] = "live-npc"
    end
    if e.grey then
      flags[#flags + 1] = "grey"
    end
    if e.lowConfidence then
      flags[#flags + 1] = "low-confidence"
    end
    if e.reason and e.reason ~= "" then
      flags[#flags + 1] = tostring(e.reason)
    end
    local flagStr = #flags > 0 and table.concat(flags, ", ") or "-"
    local npc = e.npc and (" @ " .. e.npc) or ""
    local chain = e.chain and ("  " .. e.chain) or ""
    lines[#lines + 1] = string.format(
      "%d. %s %s%s  %.0f yd  score %.0f  [%s]%s",
      i,
      e.kind or "?",
      e.title or e.id or "?",
      npc,
      e.yards or 0,
      e.score or 0,
      flagStr,
      chain
    )
  end
  return lines
end

local function clusterCandidates(list, world)
  local n = #list
  local parent = {}
  for i = 1, n do
    parent[i] = i
  end
  local function find(i)
    while parent[i] ~= i do
      parent[i] = parent[parent[i]]
      i = parent[i]
    end
    return i
  end
  for i = 1, n do
    local a = list[i].step
    if a.where and a.where.x then
      for j = i + 1, n do
        local b = list[j].step
        if b.where and b.where.x then
          local d = Planner.stepYards(b, world, { x = a.where.x, y = a.where.y, mapID = a.where.mapID or world.mapID })
          if d <= Planner.CLUSTER_YARDS then
            parent[find(i)] = find(j)
          end
        end
      end
    end
  end
  local sizes = {}
  for i = 1, n do
    local r = find(i)
    sizes[r] = (sizes[r] or 0) + 1
    list[i].clusterId = r
  end
  for i = 1, n do
    list[i].clusterSize = sizes[list[i].clusterId] or 1
  end
end

function Planner.score(step, world, focusMapID, index, ctx)
  ctx = ctx or {}
  local mapID = stepMap(step)
  if not mapID or mapID ~= focusMapID then
    return -100000 + (index or 0)
  end
  local mode = Planner.settingsMode()
  local from = ctx.from or world
  local yards = Planner.stepYards(step, world, from)
  local grey = Planner.isGrey(step, world)

  if Planner.shouldDeprioritize(step, world) then
    return -40000 - yards
  end

  local s = 10000
  local kind = step.kind
  -- Nearby *required* quest work always beats a far target. Optional steps
  -- used to get the same +80000, and a −90 optional penalty could not win
  -- against XP/min or a noisy distance. They only get a smaller "while
  -- you're here" bump inside 30 yd.
  if yards <= Planner.NEAR_YARDS and not grey and questWorkKind(kind) then
    if step.optional then
      if yards <= Planner.WHILE_HERE_YARDS then
        s = s + 25000
      end
    else
      s = s + 80000
    end
  end
  if Planner.holdFarTurnin(step, world, ctx.hubBusy) then
    s = s - 30000
  end

  local kindW = KIND_SCORE[kind] or 0
  if mode == "maxxp" then
    kindW = kindW * 0.45
  end
  s = s + kindW
  if (kind == "complete" or kind == "turnin" or kind == "use") and ns.Engine.questOn(world, step.quest) then
    s = s + 250
  end
  if kind == "accept" then
    s = s + 120
  end
  if step.optional then
    s = s - 2000
  end
  if ctx.live then
    s = s + 200000
  end
  if step.fromDB then
    s = s - 200
  end
  if grey then
    s = s - 800
  end

  -- Prefer a chain whose next pickup stays in this hub / cluster.
  if step.quest and ns.QuestDB and ns.QuestDB.row then
    local row = ns.QuestDB.row(step.quest)
    local nextId = row and row[8]
    if nextId and nextId ~= 0 and ns.QuestDB.starterWhere then
      local nw = ns.QuestDB.starterWhere(nextId, world)
      if nw and nw.x and step.where and step.where.x then
        local d = Planner.stepYards({ where = nw }, world, { x = step.where.x, y = step.where.y, mapID = step.where.mapID })
        if d <= Planner.CLUSTER_YARDS then
          s = s + 180
        end
      end
    end
  end

  -- Pickup whose kill/turn-in area sits in the cluster we are already headed to.
  if ctx.headingWhere and kind == "accept" and step.quest and ns.QuestDB and ns.QuestDB.objectiveWhere then
    local obj = ns.QuestDB.objectiveWhere(step.quest, world)
    if obj and obj.x then
      local d = Planner.stepYards({ where = obj }, world, ctx.headingWhere)
      if d <= Planner.CLUSTER_YARDS then
        s = s + 420
      end
    end
  end

  local xp = Planner.estimatedXP(step, world) + Planner.chainShare(step, world)
  local travelT = yards / Planner.RUN_SPEED
  local flightT = Planner.flightSeconds(from, step)
  if flightT and flightT < travelT then
    travelT = flightT
  end
  if Planner.hearthHelps(world, step) then
    travelT = math.min(travelT, 18)
  end
  local cluster = ctx.clusterSize or 1
  if cluster > 1 then
    travelT = travelT / math.min(cluster, 4)
    xp = xp + (cluster - 1) * xp * 0.35
  end
  local xpm = xp / math.max(travelT + Planner.objectiveSeconds(step), 10)
  local xpmW = 8
  if mode == "maxxp" then
    xpmW = 18
  elseif mode == "complete" then
    xpmW = 3
  end
  s = s + xpm * xpmW

  local distW = 8
  if mode == "complete" then
    distW = 10
  end
  if yards > Planner.NEAR_YARDS then
    distW = distW + 5
  end
  s = s - yards * distW
  s = s - (index or 0) * 0.05
  return s
end

local function describePick(current, meta, ranked, world)
  if not current then
    return nil
  end
  if Planner.hearthHelps(world, current) then
    return "Hearth to " .. (current.where.map or "your bind") .. " (faster than running)"
  end
  local yards = Planner.stepYards(current, world)
  if yards <= Planner.NEAR_YARDS then
    local n = 0
    for i = 1, #ranked do
      local s = ranked[i].step
      if s.id ~= current.id and questWorkKind(s.kind) and Planner.stepYards(s, world) <= Planner.NEAR_YARDS then
        n = n + 1
      end
    end
    if current.optional and yards <= Planner.WHILE_HERE_YARDS then
      return "While you're here"
    end
    if n > 0 then
      return "Town pickups first (" .. (n + 1) .. " nearby)"
    end
    return "Nearby (within 180 yd)"
  end
  local size = meta and meta.clusterSize or 1
  local place = (current.where and (current.where.npc or current.where.map)) or "this area"
  if size > 1 then
    return "On the way: " .. size .. " quests near " .. place
  end
  if current.where and current.where.npc then
    return "Next closest: " .. current.where.npc
  end
  return "Nearest remaining work"
end

local function appendChain(text, step, world)
  local chain = Planner.chainLabel(step, world)
  if chain and chain ~= "" then
    if text and text ~= "" then
      return text .. "  ·  " .. chain
    end
    return chain
  end
  return text
end

local function zoneHasQuestWork(cands)
  if not cands then
    return false
  end
  for i = 1, #cands do
    if questWorkKind(cands[i].step.kind) then
      return true
    end
  end
  return false
end

local function zoneHasAny(cands)
  return cands and #cands > 0
end

function Planner.pickFocus(world, byMap, backbone)
  local here = world and world.mapID
  if here and zoneHasQuestWork(byMap[here]) then
    return here, "here"
  end

  local hereIdx = Planner.backboneIndex(backbone, here)

  -- Zones that already have a quest in the log, at or after the current
  -- backbone index (so Arathi leftovers do not yank you backward).
  local bestMap, bestIdx
  for mapID, cands in pairs(byMap) do
    if zoneHasQuestWork(cands) then
      local hasLog = false
      for i = 1, #cands do
        local q = cands[i].step.quest
        if q and ns.Engine.questOn(world, q) then
          hasLog = true
          break
        end
      end
      if hasLog then
        local idx = Planner.backboneIndex(backbone, mapID) or 1000
        if not hereIdx or idx >= hereIdx then
          if not bestIdx or idx < bestIdx then
            bestIdx = idx
            bestMap = mapID
          end
        end
      end
    end
  end
  if bestMap then
    return bestMap, "log-zone"
  end

  local startAt = hereIdx or 1
  for i = startAt, #backbone do
    if zoneHasQuestWork(byMap[backbone[i]]) then
      return backbone[i], "backbone"
    end
  end
  for i = 1, #backbone do
    if zoneHasAny(byMap[backbone[i]]) then
      return backbone[i], "backbone-travel"
    end
  end

  -- Only earlier-zone leftovers remain.
  local leftover, leftoverIdx
  for mapID, cands in pairs(byMap) do
    if zoneHasQuestWork(cands) then
      local idx = Planner.backboneIndex(backbone, mapID) or 1000
      if not leftoverIdx or idx < leftoverIdx then
        leftoverIdx = idx
        leftover = mapID
      end
    end
  end
  return leftover, leftover and "leftover" or "none"
end

function Planner.candidates(guide, world, progress, reasons)
  local list = {}
  if not guide then
    return list
  end
  for i = 1, #guide.steps do
    local step = guide.steps[i]
    local ok, why
    if reasons and reasons[i] then
      why = reasons[i]
      ok = not (type(why) == "string" and why:sub(1, 5) == "need-")
    else
      ok, why = ns.Engine.stepSatisfied(step, world, progress, guide)
    end
    if not ok and Planner.isActionable(step, world, why) then
      list[#list + 1] = { step = step, index = i, why = why }
    elseif ok and (why == "later-progress" or why == "optional-deferred" or why == "grey") and step.kind == "accept" then
      -- Linear skip says you already moved on (or the quest is grey), but a
      -- zone planner should still see those pickups: Balanced/Max XP
      -- deprioritize them, Complete everything still offers them.
      if Planner.isActionable(step, world, "need-accept") then
        list[#list + 1] = { step = step, index = i, why = why }
      end
    end
  end
  return list
end

local function groupByMap(cands)
  local byMap = {}
  for i = 1, #cands do
    local m = stepMap(cands[i].step)
    if m then
      local bucket = byMap[m]
      if not bucket then
        bucket = {}
        byMap[m] = bucket
      end
      bucket[#bucket + 1] = cands[i]
    end
  end
  return byMap
end

local function hasQuestKind(cands, quest, kind)
  for i = 1, #cands do
    local s = cands[i].step
    if s.quest == quest and s.kind == kind then
      return true
    end
  end
  return false
end

local function shallow(step)
  local copy = {}
  for k, v in pairs(step) do
    copy[k] = v
  end
  return copy
end

local function guideCoversMap(guide, mapID)
  if not guide or not guide.steps or not mapID then
    return false
  end
  for i = 1, #guide.steps do
    local s = guide.steps[i]
    local m = s.where and s.where.mapID
    if m == mapID and questWorkKind(s.kind) then
      return true
    end
  end
  return false
end

local function isProductGuide(guide)
  if not guide or not guide.id then
    return false
  end
  if guide.synthetic then
    return true
  end
  local id = guide.id
  return id:find("^alliance%-") or id:find("^horde%-") or id:find("^db%-")
end

function Planner.mergeDB(cands, world, guide)
  if not ns.QuestDB or not ns.QuestDB.ready() or not world then
    return
  end
  -- Tiny unit-test guides must stay linear/zone-scored on their own steps.
  if isProductGuide(guide) then
    local extra = ns.QuestDB.candidates(world)
    local index = 200000
    for i = 1, #extra do
      local step = extra[i]
      if not hasQuestKind(cands, step.quest, step.kind) then
        -- Curated files keep control of maps they already cover. Fill from the
        -- DB on synthetic guides, uncovered maps (TN / 10-30), and in-log work
        -- the file never mentioned.
        local allow = true
        if step.kind == "accept" and not (guide and guide.synthetic) then
          local m = step.where and step.where.mapID
          if m and guideCoversMap(guide, m) then
            allow = false
          end
        end
        if allow and Planner.isActionable(step, world, "need-" .. step.kind) then
          index = index + 1
          cands[#cands + 1] = { step = step, index = index, why = "db" }
        end
      end
    end
  end
  -- Complete-step arrows should point at the nearest objective spawn
  -- (or the nearest edge of a clustered area), not the quest-giver.
  for i = 1, #cands do
    local st = cands[i].step
    if st.kind == "complete" and st.quest then
      if ns.Areas and ns.Areas.applyToStep then
        cands[i].step = ns.Areas.applyToStep(st, world)
      elseif not st.fromDB then
        local w = ns.QuestDB.objectiveWhere(st.quest, world)
        if w and w.x then
          local copy = shallow(st)
          copy.where = w
          cands[i].step = copy
        end
      end
    end
  end
end

function Planner.plan(guide, world, progress, reasons)
  progress = progress or ns.Progress.newEmpty()
  local cands = Planner.candidates(guide, world, progress, reasons)
  Planner.mergeDB(cands, world, guide)
  local backbone = Planner.backbone(guide)
  if #backbone == 0 or (guide and guide.synthetic) then
    if ns.QuestDB and ns.QuestDB.ready() then
      backbone = ns.QuestDB.backbone(world and world.faction)
    end
  end
  local byMap = groupByMap(cands)
  local focus, whyFocus = Planner.pickFocus(world, byMap, backbone)
  local from = Planner.playerAnchor(world, focus)

  local ranked = {}
  if focus and byMap[focus] then
    for i = 1, #byMap[focus] do
      ranked[#ranked + 1] = byMap[focus][i]
    end
  end
  clusterCandidates(ranked, from)
  local hubBusy = Planner.hubHasWork(ranked, from)
  local headingWhere
  local function decorate(fromPos)
    for i = 1, #ranked do
      local e = ranked[i]
      local live = Planner.matchesLiveNpc(e.step, world)
      local ctx = {
        from = fromPos,
        hubBusy = hubBusy,
        clusterSize = e.clusterSize,
        headingWhere = headingWhere,
        live = live,
      }
      if e.step.area and ns.Areas and ns.Areas.aimStep then
        e.step = ns.Areas.aimStep(e.step, fromPos, headingWhere)
      end
      e.yards = Planner.stepYards(e.step, from, fromPos)
      e.score = Planner.score(e.step, from, focus, e.index, ctx)
      e.live = live
      e.held = Planner.holdFarTurnin(e.step, from, hubBusy)
      e.weight = Planner.nearbyWeight(e.step, e.yards, from)
    end
  end
  local function rankFrom(fromPos)
    decorate(fromPos)
    table.sort(ranked, Planner.compareRanked)
  end
  rankFrom(from)

  local function firstUsable()
    local fallback = ranked[1]
    for i = 1, #ranked do
      local e = ranked[i]
      if e.live or not Planner.isLowConfidence(e.step, from) then
        return e, i
      end
    end
    return fallback, 1
  end

  -- Stick the current step unless another candidate is clearly better
  -- (live NPC, required vs optional, much closer, or a large score gap).
  local stickyId = progress and progress.lastStepId
  if stickyId and ranked[1] and not ranked[1].live then
    local sticky
    for i = 1, #ranked do
      if ranked[i].step.id == stickyId then
        sticky = ranked[i]
        break
      end
    end
    local win = ranked[1]
    if sticky and win and win.step.id ~= stickyId then
      local keep = true
      if Planner.isLowConfidence(sticky.step, from) and not sticky.live then
        keep = false
      elseif sticky.step.optional and not win.step.optional and (win.weight or 50) < 25 then
        keep = false
      elseif (win.weight or 50) + 0.4 < (sticky.weight or 50) then
        keep = false
      elseif (win.yards or 4000) + Planner.HYSTERESIS_YARDS < (sticky.yards or 4000)
        and (win.weight or 50) <= (sticky.weight or 50) + 0.05 then
        keep = false
      elseif (win.score - sticky.score) >= Planner.HYSTERESIS_SCORE
        and (win.weight or 50) <= (sticky.weight or 50) then
        keep = false
      end
      if keep then
        local idx
        for i = 1, #ranked do
          if ranked[i].step.id == stickyId then
            idx = i
            break
          end
        end
        if idx and idx > 1 then
          local held = ranked[idx]
          table.remove(ranked, idx)
          table.insert(ranked, 1, held)
        end
      end
    end
  end

  local currentMeta = firstUsable()
  local current = currentMeta and currentMeta.step or nil
  if current and current.where and Planner.stepYards(current, from) > Planner.NEAR_YARDS then
    headingWhere = current.where
    rankFrom(from)
    currentMeta = firstUsable()
    current = currentMeta and currentMeta.step or nil
  elseif hubBusy then
    for i = 1, #ranked do
      local st = ranked[i].step
      if st.where and Planner.stepYards(st, from) > Planner.NEAR_YARDS then
        headingWhere = st.where
        break
      end
    end
  end
  local whyList = Planner.buildWhyList(ranked, from, Planner.WHY_LIMIT)
  local currentIndex = currentMeta and currentMeta.index or nil
  local whyPick = appendChain(describePick(current, currentMeta, ranked, from), current, from)
  local nextStep
  if current and current.where and current.where.x and #ranked > 1 then
    -- Nearest-neighbor from the current stop, still required-before-optional
    -- and while-you're-here for free optionals (Byron after Stern).
    local curId = current.id
    rankFrom({ x = current.where.x, y = current.where.y, mapID = current.where.mapID or from.mapID })
    for i = 1, #ranked do
      local e = ranked[i]
      if e.step.id ~= curId and (e.live or not Planner.isLowConfidence(e.step, from)) then
        nextStep = e.step
        break
      end
    end
  else
    for i = 1, #ranked do
      local e = ranked[i]
      if (not current or e.step.id ~= current.id) and (e.live or not Planner.isLowConfidence(e.step, from)) then
        nextStep = e.step
        break
      end
    end
  end

  if not nextStep and focus then
    local hereIdx = Planner.backboneIndex(backbone, focus) or 0
    for i = hereIdx + 1, #backbone do
      local bucket = byMap[backbone[i]]
      if bucket and #bucket > 0 then
        table.sort(bucket, function(a, b)
          return a.index < b.index
        end)
        nextStep = bucket[1].step
        break
      end
    end
  end

  local pickups, away, seenAway = {}, {}, {}
  if focus and byMap[focus] then
    for i = 1, #byMap[focus] do
      local step = byMap[focus][i].step
      if step.kind == "accept" and (not current or step.id ~= current.id) then
        pickups[#pickups + 1] = step
      end
    end
    table.sort(pickups, function(a, b)
      local oa, ob = a.optional and true or false, b.optional and true or false
      if oa ~= ob then
        return not oa
      end
      local da = Planner.stepYards(a, from)
      local db = Planner.stepYards(b, from)
      if da == db then
        return (a.id or "") < (b.id or "")
      end
      return da < db
    end)
  end

  for i = 1, #cands do
    local step = cands[i].step
    local m = stepMap(step)
    local q = step.quest
    if q and m and focus and m ~= focus and ns.Engine.questOn(world, q) and not seenAway[q] then
      seenAway[q] = true
      away[#away + 1] = step
    end
  end
  local focusIdx = Planner.backboneIndex(backbone, focus) or 0
  table.sort(away, function(a, b)
    local ia = Planner.backboneIndex(backbone, stepMap(a)) or 0
    local ib = Planner.backboneIndex(backbone, stepMap(b)) or 0
    local la, lb = ia < focusIdx, ib < focusIdx
    if la ~= lb then
      return la
    end
    local oa, ob = a.optional and true or false, b.optional and true or false
    if oa ~= ob then
      return not oa
    end
    -- Among leftovers, the later zone on the backbone is the one the
    -- linear engine would have yanked you back to (Stromgarde, not STV).
    if la and ia ~= ib then
      return ia > ib
    end
    return ia < ib
  end)

  return {
    current = current,
    next = nextStep,
    index = currentIndex,
    focusMapID = focus,
    focusWhy = whyFocus,
    pickups = pickups,
    away = away,
    mode = focus and "zone" or "linear",
    whyPick = whyPick,
    whyList = whyList,
  }
end
