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
  Score     = finish in-log work here first, then nearby pickups, then
              travel. Same-zone always beats another zone. Distance and
              guide index are tie-breakers. Earlier-zone leftovers in the
              log (Stromgarde Badges while you stand in Theramore) are
              tagged "away" — do them when the route is in that zone, or
              abandon.

  Pickup suggestions are unsatisfied accept steps in the focus zone that
  the player qualifies for and has not completed. They are first-class
  (they can be the current step, and extras are listed as pickups).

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

function Planner.score(step, world, focusMapID, index)
  local mapID = stepMap(step)
  if not mapID or mapID ~= focusMapID then
    return -100000 + (index or 0)
  end
  local kind = step.kind
  local s = 20000 + (KIND_SCORE[kind] or 0)
  if (kind == "complete" or kind == "turnin" or kind == "use") and ns.Engine.questOn(world, step.quest) then
    s = s + 400
  end
  if kind == "accept" then
    s = s + 180
  end
  if step.optional then
    s = s - 90
  end
  local qlevel = step.qlevel
  if qlevel and world.level then
    -- Prefer on-level work over something already going grey.
    s = s + math.max(0, qlevel - ns.Engine.greyLevel(world.level)) * 4
  end
  if world.x and step.where and step.where.x then
    local d = ns.Util.distance(world.x, world.y, step.where.x, step.where.y)
    if d then
      s = s - d * 8
    end
  end
  s = s - (index or 0) * 0.05
  return s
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
    elseif ok and (why == "later-progress" or why == "optional-deferred") and step.kind == "accept" then
      -- Linear skip says you already moved on, but a zone planner should
      -- still offer pickups in the zone you are standing in.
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

function Planner.plan(guide, world, progress, reasons)
  progress = progress or ns.Progress.newEmpty()
  local cands = Planner.candidates(guide, world, progress, reasons)
  local backbone = Planner.backbone(guide)
  local byMap = groupByMap(cands)
  local focus, whyFocus = Planner.pickFocus(world, byMap, backbone)

  local ranked = {}
  if focus and byMap[focus] then
    for i = 1, #byMap[focus] do
      ranked[#ranked + 1] = byMap[focus][i]
    end
  end
  table.sort(ranked, function(a, b)
    local sa = Planner.score(a.step, world, focus, a.index)
    local sb = Planner.score(b.step, world, focus, b.index)
    if sa == sb then
      return a.index < b.index
    end
    return sa > sb
  end)

  local current = ranked[1] and ranked[1].step or nil
  local currentIndex = ranked[1] and ranked[1].index or nil
  local nextStep = ranked[2] and ranked[2].step or nil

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
      local da = (world.x and a.where and a.where.x) and (ns.Util.distance(world.x, world.y, a.where.x, a.where.y) or 50) or 50
      local db = (world.x and b.where and b.where.x) and (ns.Util.distance(world.x, world.y, b.where.x, b.where.y) or 50) or 50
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
  }
end
