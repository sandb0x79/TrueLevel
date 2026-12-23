--[[
  Step engine.

  Current step = the first applicable step that is not satisfied by:
    1. live world state (quest log + completed-quest flags + level + position)
    2. user overrides (skip / mark done)

  Events never increment a counter. Every login and every quest/zone/level
  event rebuilds a snapshot and walks the guide from the top. That is why
  a missed event, a reload, an out-of-order turn-in, or a shared quest
  cannot silently desync the guide.

  When the snapshot has a mapID, Planner.lua then picks the displayed
  current/next step from the unsatisfied set: current zone first, in-log
  work here, then pickups, with the curated route as the zone-order
  backbone. Distant log leftovers are tagged away instead of current.
]]

local ns = TrueLevel
local Engine = {}
ns.Engine = Engine

local TRAVEL = {
  goto = true,
  train = true,
  bind = true,
  hearth = true,
  taxi = true,
}

function Engine.isTravelKind(kind)
  return TRAVEL[kind] and true or false
end

-- Per-guide lookup tables, built once per guide and reused by every resolve.
-- isBehind / isOptionalDeferred run for each step, and each used to rescan
-- the guide for a step index and a quest's first index (O(n^3) per resolve).
-- The cache is keyed weakly by the guide table and rebuilt when its steps
-- table or step count changes, so a regenerated DB guide never reads stale
-- indexes.
local indexCache = setmetatable({}, { __mode = "k" })

function Engine.guideIndex(guide)
  if not guide or not guide.steps then
    return nil
  end
  local steps = guide.steps
  local n = #steps
  local idx = indexCache[guide]
  if idx and idx.steps == steps and idx.n == n then
    return idx
  end
  idx = { steps = steps, n = n, byId = {}, firstOfQuest = {}, kinds = {}, acceptsOf = {} }
  for i = 1, n do
    local s = steps[i]
    if s.id ~= nil and idx.byId[s.id] == nil then
      idx.byId[s.id] = i
    end
    local q = s.quest
    if q then
      if idx.firstOfQuest[q] == nil then
        idx.firstOfQuest[q] = i
      end
      local k = idx.kinds[q]
      if not k then
        k = {}
        idx.kinds[q] = k
      end
      if s.kind then
        k[s.kind] = true
      end
      if s.kind == "accept" then
        local list = idx.acceptsOf[q]
        if not list then
          list = {}
          idx.acceptsOf[q] = list
        end
        list[#list + 1] = s
      end
    end
  end
  indexCache[guide] = idx
  return idx
end

function Engine.findStep(guide, id)
  if not guide or not id then
    return nil, nil
  end
  local idx = Engine.guideIndex(guide)
  local i = idx and idx.byId[id]
  if i and guide.steps[i] and guide.steps[i].id == id then
    return guide.steps[i], i
  end
  -- Cache miss or a step edited in place: fall back to the scan.
  for j = 1, #guide.steps do
    if guide.steps[j].id == id then
      return guide.steps[j], j
    end
  end
  return nil, nil
end

function Engine.isApplicable(step, world)
  if not step then
    return false
  end
  if step.class and world.class and step.class ~= world.class then
    return false
  end
  if step.race and world.race and step.race ~= world.race then
    return false
  end
  if step.faction and world.faction and step.faction ~= world.faction then
    return false
  end
  -- minLevel hides a step until the player is high enough (e.g. Rogue 50).
  if step.minLevel and world.level and world.level < step.minLevel then
    return false
  end
  return true
end

-- Classic-era trivial (grey) threshold. Quests at or below this level
-- no longer pull a mid-route joiner backward unless they are in the log.
function Engine.greyLevel(playerLevel)
  playerLevel = playerLevel or 0
  if playerLevel <= 5 then
    return 0
  end
  if playerLevel <= 39 then
    return playerLevel - math.floor(playerLevel / 10) - 5
  end
  if playerLevel <= 59 then
    return playerLevel - math.floor(playerLevel / 5) - 1
  end
  return playerLevel - 9
end

function Engine.questDone(world, questID)
  return questID and world.completed[questID] == true
end

function Engine.questOn(world, questID)
  return questID and world.onQuest[questID] ~= nil
end

-- 0.11.0: complete / turn-in / use / buy work exists only while its quest
-- is in the log (or already turned in, so /tl prev can still pin a finished
-- step for review). A quest the player never picked up must never be the
-- current or Next step, from any path: planner, linear walk, or a pin.
local LOG_KINDS = { complete = true, turnin = true, use = true, buy = true }

function Engine.questStepLive(step, world)
  if not step or not step.quest or not LOG_KINDS[step.kind] then
    return true
  end
  return Engine.questOn(world, step.quest) or Engine.questDone(world, step.quest) or false
end

-- 0.17.34: a Complete step whose only open objectives are "raise your
-- <skill> skill to N" (QuestDB.onlySkillObjectivesOpen). It is never the
-- current or Next step; the window shows it as a side line.
function Engine.skillOnlyStep(step, world)
  if not step or step.kind ~= "complete" or not step.quest then
    return false
  end
  local QDB = ns.QuestDB
  return QDB and QDB.onlySkillObjectivesOpen and QDB.onlySkillObjectivesOpen(step.quest, world) or false
end

-- True when the live log still has unfinished objective counts. Empty
-- GetQuestObjectives is not "open" by itself (Forever speak-with).
function Engine.objectivesOpen(world, questID)
  local q = questID and world.onQuest and world.onQuest[questID]
  if not q or q.complete then
    return false
  end
  local objs = q.objectives
  if objs then
    for i = 1, #objs do
      local o = objs[i]
      if not o.finished then
        return true
      end
      local need, have = o.numRequired, o.numFulfilled
      if need and have and have < need then
        return true
      end
    end
    -- Explicit empty {} is Forever speak-with / a fixture, not 0/N.
    return false
  end
  if ns.QuestDB and ns.QuestDB.hasListedObjectives and ns.QuestDB.hasListedObjectives(questID) then
    return true
  end
  return false
end

local function guideHasKind(guide, quest, kind)
  if not guide or not quest or not guide.steps then
    return false
  end
  local idx = Engine.guideIndex(guide)
  local k = idx and idx.kinds[quest]
  return k and k[kind] and true or false
end

-- Live C_QuestLog wins. A turn-in is ready only when the quest is in the
-- log AND (ReadyForTurnIn / IsComplete, or every listed objective is done).
-- Empty GetQuestObjectives is NOT automatically ready: Forever often
-- returns {} for speak-with quests (The Deserters part 1) until the NPC
-- sets the complete flag. Uncertain IDs (no DB row) also wait for that flag.
function Engine.questReady(world, questID)
  local q = questID and world.onQuest[questID]
  if not q then
    return false
  end
  if q.complete then
    return true
  end
  if ns.QuestDB and ns.QuestDB.craftedHaveItem and ns.QuestDB.craftedHaveItem(questID, world) then
    return true
  end
  local objs = q.objectives
  if objs and #objs > 0 then
    for i = 1, #objs do
      if not objs[i].finished then
        return false
      end
    end
    return true
  end
  -- Empty / missing objectives, complete flag false.
  if ns.QuestDB and ns.QuestDB.hasListedObjectives and ns.QuestDB.hasListedObjectives(questID) then
    return false
  end
  if ns.QuestDB and ns.QuestDB.talkToOtherNpc and ns.QuestDB.talkToOtherNpc(questID) then
    return false
  end
  if not ns.QuestDB or not ns.QuestDB.row or not ns.QuestDB.row(questID) then
    -- Uncertain mapping: prefer the live flag over assuming a turn-in.
    return false
  end
  -- Same-NPC or object-started with no kill/collect list: no-objective turn-in.
  return true
end

local function firstIndexOfQuest(guide, quest)
  if not guide or not quest then
    return nil
  end
  local idx = Engine.guideIndex(guide)
  return idx and idx.firstOfQuest[quest] or nil
end

-- 0.16.2: laterQuestEvidence and isOptionalDeferred each rescanned the rest
-- of the guide for every step (O(n^2) per resolve). Inside a resolve the
-- world is fixed, so one pass records, for the qualifying steps (quest set,
-- applicable, quest in the log or turned in):
--   onLast / anyLast:   the highest such step index (log only / log or done)
--   onFirst / anyFirst: the highest first-index of such a step's quest
--   reqFirst:           as anyFirst, counting non-optional steps only
-- "Is there such a step after idx" is then "that maximum > idx": a step of
-- quest q always sits at or after first(q), so first(q) > idx implies the
-- step is after idx too. Outside a resolve the scans below still run.
local function evidenceSummary(guide, world)
  local memo = ns.Util.memo("evidence")
  if not memo then
    return nil
  end
  local steps = guide.steps
  local n = #steps
  local sum = memo[guide]
  if sum and sum.world == world and sum.steps == steps and sum.n == n then
    return sum
  end
  local idx = Engine.guideIndex(guide)
  if not idx then
    return nil
  end
  sum = { world = world, steps = steps, n = n, onLast = 0, anyLast = 0, onFirst = 0, anyFirst = 0, reqFirst = 0 }
  for j = 1, n do
    local s = steps[j]
    local q = s.quest
    if q and Engine.isApplicable(s, world) then
      local on = Engine.questOn(world, q)
      if on or Engine.questDone(world, q) then
        local first = idx.firstOfQuest[q] or 0
        sum.anyLast = j
        if first > sum.anyFirst then
          sum.anyFirst = first
        end
        if not s.optional and first > sum.reqFirst then
          sum.reqFirst = first
        end
        if on then
          sum.onLast = j
          if first > sum.onFirst then
            sum.onFirst = first
          end
        end
      end
    end
  end
  memo[guide] = sum
  return sum
end

local function laterQuestEvidence(step, world, guide, logOnly, newQuestOnly)
  if not guide then
    return false
  end
  local _, idx = Engine.findStep(guide, step.id)
  if not idx then
    return false
  end
  local sum = evidenceSummary(guide, world)
  if sum then
    if newQuestOnly then
      return (logOnly and sum.onFirst or sum.anyFirst) > idx
    end
    return (logOnly and sum.onLast or sum.anyLast) > idx
  end
  for i = idx + 1, #guide.steps do
    local s = guide.steps[i]
    local q = s.quest
    if q and Engine.isApplicable(s, world) then
      if newQuestOnly then
        local first = firstIndexOfQuest(guide, q)
        if not first or first <= idx then
          q = nil
        end
      end
      if q then
        if Engine.questOn(world, q) then
          return true
        end
        if not logOnly and Engine.questDone(world, q) then
          return true
        end
      end
    end
  end
  return false
end

-- Mid-route join: do not rewind to grey / earlier-bracket quests the player
-- never picked up. Anything still in the log always wins.
function Engine.isBehind(step, world, progress, guide)
  local q = step.quest
  if Engine.questOn(world, q) then
    return false
  end
  local player = world.level or 1
  local qlevel = step.qlevel
  if qlevel and qlevel <= Engine.greyLevel(player) then
    return true, "grey"
  end
  if step.maxLevel and player > step.maxLevel then
    return true, "out-of-bracket"
  end
  if guide and guide.maxLevel and player > guide.maxLevel then
    return true, "out-of-bracket"
  end
  -- A later *new* quest in the log means they already moved on.
  -- Interleaved complete/turnin of a quest that started earlier does not count
  -- (Human 1-10 weaves Kobold Cleanup around Eagan).
  if not TRAVEL[step.kind] and laterQuestEvidence(step, world, guide, true, true) then
    return true, "later-progress"
  end
  return false
end

-- Optional leftovers must not rewind a player who already has later required
-- guide work. "Log always wins" still applies to required quests; an optional
-- still in the log (Bartolo's cloak while Dustwallow is in the log) is
-- deferred, not current. /tl prev can pin it back.
function Engine.isOptionalDeferred(step, world, guide)
  if not step or not step.optional or not guide then
    return false
  end
  local _, idx = Engine.findStep(guide, step.id)
  if not idx then
    return false
  end
  local sum = evidenceSummary(guide, world)
  if sum then
    return sum.reqFirst > idx
  end
  for i = idx + 1, #guide.steps do
    local s = guide.steps[i]
    if s and not s.optional and Engine.isApplicable(s, world) then
      local q = s.quest
      -- Same-quest complete/turnin of something that started earlier does not
      -- count (Hillsbrad weaves Bartolo accept in front of Farren completes).
      local first = q and firstIndexOfQuest(guide, q)
      if first and first > idx then
        if Engine.questOn(world, q) or Engine.questDone(world, q) then
          return true
        end
      end
    end
  end
  return false
end

-- A skipped quest never satisfies a prerequisite (fix/skip-cascade): a step
-- whose guide requiresQuest names a /tl skip'd quest that is not done WAITS.
-- It is not satisfied, so it is not counted as progress, and the planner's
-- requiresQuest gate holds it (and records "waits on X (skipped)" for
-- /tl why). This helper only keeps such a step from being picked as the
-- current step by the plain guide walk or by Previous. Returns the skipped
-- requirement it waits on, or nil. A live offer of the step's quest
-- (Availability.offeredNow) wins, the same as the planner's gate.
function Engine.waitsOnSkipped(step, world, progress, guide)
  local req = step and step.requiresQuest
  local skipped = progress and progress.skippedQuests
  if not skipped then
    return nil
  end
  if (not req or #req == 0) and guide and step
    and (step.kind == "complete" or step.kind == "buy") then
    -- A complete or buy step carries no requiresQuest: it waits when its
    -- quest's own accept step in the guide waits (quest not yet in the log).
    local q = step.quest
    local idx = q and Engine.guideIndex(guide)
    local accepts = idx and idx.acceptsOf[q]
    if accepts and not Engine.questOn(world, q) and not Engine.questDone(world, q) then
      for i = 1, #accepts do
        local r = Engine.waitsOnSkipped(accepts[i], world, progress)
        if r then
          return r
        end
      end
    end
    return nil
  end
  if not req or #req == 0 then
    return nil
  end
  local q = step.quest
  if q and (Engine.questOn(world, q) or Engine.questDone(world, q)) then
    return nil
  end
  for i = 1, #req do
    local r = req[i]
    if skipped[r] and not Engine.questDone(world, r) and not Engine.questOn(world, r) then
      local A = ns.Availability
      if q and A and A.offeredNow and A.offeredNow(q, world) then
        return nil
      end
      return r
    end
  end
  return nil
end

local function questOverrideSkip(step, world, progress)
  local q = step.quest
  if not q or not progress.skippedQuests[q] then
    return false
  end
  -- /tl skip hides the whole quest until /tl unskip, even if it stays in
  -- the log. Live completion (turned in) still drops it from the route.
  if Engine.questDone(world, q) then
    return false
  end
  return true
end

-- complete/turnin of a quest whose own accept step was skipped, and which
-- is not actually in the log. An accept that only waits on a skipped
-- prerequisite does not count: its quest is not skipped, it waits.
local function sameQuestAcceptSkipped(step, world, progress, guide)
  if not step.quest or not guide then
    return false
  end
  if step.kind ~= "complete" and step.kind ~= "turnin" then
    return false
  end
  if Engine.questOn(world, step.quest) or Engine.questDone(world, step.quest) then
    return false
  end
  local idx = Engine.guideIndex(guide)
  local accepts = idx and idx.acceptsOf[step.quest] or {}
  for i = 1, #accepts do
    local s = accepts[i]
    if progress.skipped[s.id] then
      return true
    end
  end
  return false
end

function Engine.stepSatisfied(step, world, progress, guide)
  if not Engine.isApplicable(step, world) then
    return true, "not-applicable"
  end
  if progress.forceDone[step.id] then
    return true, "force-done"
  end
  if progress.skipped[step.id] then
    return true, "skipped"
  end
  if questOverrideSkip(step, world, progress) then
    return true, "quest-skipped"
  end
  -- Own-quest skip on a later step, but never hide a quest the player has.
  -- A skipped PREREQUISITE satisfies nothing here: see Engine.waitsOnSkipped.
  if not Engine.questOn(world, step.quest) and not Engine.questDone(world, step.quest) then
    if sameQuestAcceptSkipped(step, world, progress, guide) then
      return true, "quest-skipped"
    end
  end

  if Engine.isOptionalDeferred(step, world, guide) then
    return true, "optional-deferred"
  end

  local behind, behindWhy = Engine.isBehind(step, world, progress, guide)
  if behind then
    return true, behindWhy
  end

  local kind = step.kind
  local q = step.quest

  if kind == "accept" then
    if Engine.questOn(world, q) or Engine.questDone(world, q) then
      return true, "accepted"
    end
    if ns.Availability and ns.Availability.pickupGone then
      local gone = ns.Availability.pickupGone(q, world, progress)
      if gone then
        return true, "unavailable"
      end
    end
    return false, "need-accept"
  end

  if kind == "buy" then
    if Engine.questDone(world, q) or Engine.questReady(world, q) then
      return true, "bought"
    end
    if ns.QuestDB and ns.QuestDB.vendorBuyNeeded and not ns.QuestDB.vendorBuyNeeded(q, world) then
      return true, "in-bags"
    end
    return false, "need-buy"
  end

  if kind == "complete" then
    if Engine.questDone(world, q) or Engine.questReady(world, q) then
      return true, "objectives-done"
    end
    if ns.QuestDB and ns.QuestDB.craftedHaveItem and ns.QuestDB.craftedHaveItem(q, world) then
      return true, "in-bags"
    end
    return false, "need-complete"
  end

  if kind == "turnin" then
    if Engine.questDone(world, q) then
      return true, "turned-in"
    end
    if not Engine.questOn(world, q) then
      return true, "not-in-log"
    end
    if not Engine.questReady(world, q) then
      -- Never generate a turn-in while listed objectives are still open,
      -- even if the matching complete was skipstep'd. Speak-with quests
      -- with empty objectives and no complete step still use this row as
      -- the "go talk" action (Mathias, Simple Request).
      if Engine.objectivesOpen(world, q) or guideHasKind(guide, q, "complete") then
        return true, "objectives-open"
      end
    end
    return false, "need-turnin"
  end

  if kind == "ding" then
    if (world.level or 0) >= (step.level or 0) then
      return true, "level"
    end
    -- Optional level checkpoints must not stall a player who is still below them.
    if step.optional then
      return true, "optional-ding"
    end
    return false, "need-level"
  end

  if kind == "use" then
    if Engine.questDone(world, q) or Engine.questReady(world, q) then
      return true, "used"
    end
    if laterQuestEvidence(step, world, guide) then
      return true, "passed"
    end
    return false, "need-use"
  end

  if TRAVEL[kind] then
    if step.arrive and step.where and world.x and world.y then
      local w = step.where
      if not w.mapID or not world.mapID or w.mapID == world.mapID then
        local d = ns.Util.distance(world.x, world.y, w.x, w.y)
        local radius = step.arriveRadius or 2.5
        if d and d <= radius then
          return true, "arrived"
        end
      end
    end
    if laterQuestEvidence(step, world, guide) then
      return true, "passed"
    end
    return false, "need-travel"
  end

  return false, "unknown-kind"
end

local function clearStaleQuestSkips(world, progress)
  -- Only drop a skip after the quest is actually turned in. Staying in the
  -- log used to unsink /tl skip, which then offered the unready turn-in.
  for q, _ in pairs(progress.skippedQuests) do
    if Engine.questDone(world, q) then
      progress.skippedQuests[q] = nil
    end
  end
end

local resolveInner

-- 0.16.2: every Util.memo table lives for exactly one resolve; the planner
-- work itself is in resolveInner.
--
-- 0.16.7: inside the sliced re-plan (Core/Replan.lua) there is no pcall,
-- because Lua 5.1 cannot yield across one. An error there kills the
-- coroutine instead; the driver catches it and drops the coroutine's memo
-- state, so the scope is closed either way.
local function endScope(...)
  ns.Util.endMemoScope()
  return ...
end

function Engine.resolve(guide, world, progress)
  local U = ns.Util
  U.beginMemoScope()
  if U.inSlice() then
    return endScope(resolveInner(guide, world, progress))
  end
  local res = { pcall(resolveInner, guide, world, progress) }
  U.endMemoScope()
  if not res[1] then
    error(res[2], 0)
  end
  return unpack(res, 2, #res)
end

-- The skipped zone that takes this step off the route, or nil.
local function zoneSkipped(step, world)
  return ns.Planner and ns.Planner.skippedZoneOf(step, world) or nil
end

-- The first two open steps of the plain guide walk that drop(step) lets
-- through, and the index of the first.
local function openSteps(guide, world, progress, reasons, drop)
  local first, firstIndex
  for i = 1, #guide.steps do
    ns.Util.maybeYield()
    local step = guide.steps[i]
    local why = reasons[i]
    if type(why) == "string" and why:sub(1, 5) == "need-"
      and not Engine.waitsOnSkipped(step, world, progress, guide)
      and not Engine.skillOnlyStep(step, world) and not drop(step) then
      if first then
        return first, firstIndex, step
      end
      first, firstIndex = step, i
    end
  end
  return first, firstIndex, nil
end

resolveInner = function(guide, world, progress)
  progress = progress or ns.Progress.newEmpty()
  progress.skipped = progress.skipped or {}
  progress.skippedQuests = progress.skippedQuests or {}
  progress.forceDone = progress.forceDone or {}

  clearStaleQuestSkips(world, progress)

  local current, nextStep, currentIndex
  local reasons = {}
  local totalCount, doneCount = 0, 0
  local maybeYield = ns.Util.maybeYield
  for i = 1, #guide.steps do
    maybeYield() -- 0.16.7 sliced re-plan safe point (plain loop)
    local step = guide.steps[i]
    local ok, why = Engine.stepSatisfied(step, world, progress, guide)
    reasons[i] = why
    if Engine.isApplicable(step, world) then
      totalCount = totalCount + 1
      if ok then
        doneCount = doneCount + 1
      end
    end
    -- A step waiting on a skipped prerequisite is open (not done) but is
    -- never the plain walk's current or next step.
    if not ok and not Engine.waitsOnSkipped(step, world, progress, guide)
      and not Engine.skillOnlyStep(step, world) then
      if not current then
        current = step
        currentIndex = i
      elseif not nextStep then
        nextStep = step
      end
    end
  end

  local planned
  local zoneSkips = {}
  if world.mapID and ns.Planner then
    planned = ns.Planner.plan(guide, world, progress, reasons)
    zoneSkips = planned and planned.zoneSkips or zoneSkips
  end
  if planned and planned.current then
    current = planned.current
    currentIndex = planned.index
    nextStep = planned.next
  elseif current then
    -- The plan picked nothing, so the plain walk leads. It obeys what the
    -- plan left off the route: a far errand stays only when nothing else is
    -- open, a step of a skipped zone or a held far turn-in never does.
    local farIds = planned and planned.farErrands and planned.farErrands.ids or {}
    local heldIds = planned and planned.loneTurnins and planned.loneTurnins.ids or {}
    local function isOff(step)
      return step and (farIds[step.id] or heldIds[step.id])
    end
    local anyZone = next(ns.Progress.skippedZones()) ~= nil
    if anyZone or isOff(current) or isOff(nextStep) then
      local function inSkippedZone(step)
        local zone = zoneSkipped(step, world)
        if zone then
          ns.Planner.noteZoneSkip(zoneSkips, zone, step)
        end
        return zone ~= nil
      end
      local first, firstIndex, second = openSteps(guide, world, progress, reasons, function(step)
        return isOff(step) or inSkippedZone(step)
      end)
      local mustGo = anyZone or heldIds[current.id]
      if not first and mustGo then
        first, firstIndex, second = openSteps(guide, world, progress, reasons, function(step)
          return heldIds[step.id] or inSkippedZone(step)
        end)
      end
      if first or mustGo then
        current, currentIndex, nextStep = first, firstIndex, second
      end
    end
  end

  -- 0.11.0: while on a taxi the step is "In flight to X" with the pick
  -- that waits after landing as Next; landing (PLAYER_CONTROL_GAINED)
  -- resolves again and resumes normally.
  if world.onTaxi and ns.Travel and ns.Travel.inFlightStep then
    nextStep = current
    current = ns.Travel.inFlightStep(world, nextStep)
    currentIndex = nil
  end

  local computedId = current and current.id or nil
  local inconsistent = false
  if progress.lastStepId and progress.lastStepId ~= computedId then
    inconsistent = true
  end

  local display = current
  local displayNext = nextStep
  if progress.pinnedStepId then
    local pin, pinIndex = Engine.findStep(guide, progress.pinnedStepId)
    if pin and Engine.isApplicable(pin, world) and Engine.questStepLive(pin, world)
      and not zoneSkipped(pin, world) then
      display = pin
      displayNext = current
      -- If the pin is the same as the computed current, drop the pin.
      if pin.id == computedId then
        progress.pinnedStepId = nil
        display = current
        displayNext = nextStep
      else
        currentIndex = pinIndex
      end
    else
      progress.pinnedStepId = nil
    end
  end

  -- Engine-level audit: whatever path chose them, quest work whose quest
  -- is not in the log is never shown as current or Next.
  if display and not Engine.questStepLive(display, world) then
    display, displayNext = displayNext, nil
  end
  if display and not Engine.questStepLive(display, world) then
    display = nil
  end
  if displayNext and not Engine.questStepLive(displayNext, world) then
    displayNext = nil
  end

  progress.lastStepId = display and display.id or nil

  return {
    current = display,
    next = displayNext,
    computed = current,
    index = currentIndex,
    inconsistent = inconsistent,
    done = display == nil,
    reasons = reasons,
    doneCount = doneCount,
    totalCount = totalCount,
    pickups = planned and planned.pickups or nil,
    away = planned and planned.away or nil,
    focusMapID = planned and planned.focusMapID or nil,
    planMode = planned and planned.mode or "linear",
    whyPick = planned and planned.whyPick or nil,
    crowd = planned and planned.crowd or nil,
    travel = planned and planned.travel or nil,
    train = planned and planned.train or nil,
    bindHint = planned and planned.bindHint or nil,
    vendor = planned and planned.vendor or nil,
    classQuests = planned and planned.classQuests or nil,
    skillRaise = ns.QuestDB and ns.QuestDB.skillReminders and ns.QuestDB.skillReminders(world) or nil,
    whyList = planned and planned.whyList or nil,
    later = planned and planned.later or nil,
    grey = planned and planned.grey or nil,
    farErrands = planned and planned.farErrands or nil,
    loneTurnins = planned and planned.loneTurnins or nil,
    -- What the skipped zones took off the route (Planner.noteZoneSkip).
    zoneSkips = zoneSkips,
  }
end

local function markQuestSteps(progress, guide, quest)
  local ids = {}
  if not quest then
    return ids
  end
  if guide and guide.steps then
    for i = 1, #guide.steps do
      local s = guide.steps[i]
      if s.quest == quest and s.id then
        progress.skipped[s.id] = true
        ids[#ids + 1] = s.id
      end
    end
  end
  return ids
end

-- 0.11.0: every skip pushes one record on progress.skipOrder, the
-- per-character undo stack; only the newest UNDO_LIMIT records are kept
-- (older skips stay skipped and remain in the Skipped list).
Engine.UNDO_LIMIT = 20

-- Steps the planner builds fresh every resolve; skipping one is a no-op.
function Engine.isGeneratedId(id)
  return type(id) == "string" and (id:find("^tl%-zone%-done%-") ~= nil or id == "tl-inflight")
end

local function pushUndo(progress, rec)
  progress.skipOrder = progress.skipOrder or {}
  local order = progress.skipOrder
  order[#order + 1] = rec
  while #order > Engine.UNDO_LIMIT do
    table.remove(order, 1)
  end
end

-- Skip the whole quest (pickup, objectives, turn-in). Persisted per character.
function Engine.skip(progress, step, guide)
  if not step or Engine.isGeneratedId(step.id) then
    return
  end
  progress.pinnedStepId = nil
  if not step.quest then
    progress.skipped[step.id] = true
    pushUndo(progress, { id = step.id, scope = "step" })
    return
  end
  local ids = markQuestSteps(progress, guide, step.quest)
  if step.id then
    progress.skipped[step.id] = true
  end
  progress.skippedQuests[step.quest] = true
  pushUndo(progress, {
    id = step.id,
    quest = step.quest,
    scope = "quest",
    stepIds = ids,
  })
end

-- Skip a whole zone for this character (Planner.skippedZoneOf). It goes on
-- the active guide's undo stack like any other skip.
function Engine.skipZone(progress, zone)
  ns.Progress.setZoneSkipped(zone, true)
  if progress then
    pushUndo(progress, { zone = zone, scope = "zone" })
  end
end

-- Old single-step skip: hide this step only. Turn-ins still require
-- IsComplete / finished objectives (see stepSatisfied).
function Engine.skipStep(progress, step)
  if not step or Engine.isGeneratedId(step.id) then
    return
  end
  progress.skipped[step.id] = true
  progress.pinnedStepId = nil
  pushUndo(progress, {
    id = step.id,
    quest = step.quest,
    scope = "step",
  })
end

-- Quest id a generated step id belongs to ("db-565-b" -> 565), or nil.
local function questOfId(guide, id)
  local step = guide and Engine.findStep(guide, id)
  if step and step.quest then
    return step.quest
  end
  local q = type(id) == "string" and id:match("^db%-(%d+)%-")
  return q and tonumber(q) or nil
end

local function questTitle(guide, q)
  if guide and guide.steps then
    for i = 1, #guide.steps do
      local s = guide.steps[i]
      if s.quest == q and s.title then
        return s.title
      end
    end
  end
  local row = ns.QuestDB and ns.QuestDB.row and ns.QuestDB.row(q)
  if row and row[1] then
    return row[1]
  end
  return "Quest " .. tostring(q)
end

-- 0.13.0: "tl-vendor-<need>-<level>" ids get a readable skip-list title.
local VENDOR_SKIP_TITLE = {
  repair = "Repair stop",
  food = "Food restock",
  water = "Water restock",
  ammo = "Ammo restock",
}

local function vendorSkipTitle(id)
  local need, level = tostring(id):match("^tl%-vendor%-(%a+)%-(%d+)$")
  local base = need and VENDOR_SKIP_TITLE[need]
  if not base then
    return nil
  end
  if need == "repair" then
    return base .. " (level " .. level .. ")"
  end
  return base
end

-- 0.14.2: a saved skipped id whose step no longer exists (a guide re-keyed
-- its quest ids) must not show raw in the Skipped list. Generated ids (db-,
-- tl-, alliance-, horde-) are not in the guide on purpose and are kept.
local function isStaleSkipId(guide, id)
  if not guide or type(id) ~= "string" then
    return false
  end
  if id:find("^db%-") or id:find("^tl%-") or id:find("^alliance%-") or id:find("^horde%-") then
    return false
  end
  return Engine.findStep(guide, id) == nil
end

function Engine.pruneStaleSkips(progress, guide)
  if not progress or not guide then
    return
  end
  for id in pairs(progress.skipped or {}) do
    if isStaleSkipId(guide, id) then
      progress.skipped[id] = nil
    end
  end
  local order = progress.skipOrder
  if order then
    for i = #order, 1, -1 do
      if order[i].scope == "step" and isStaleSkipId(guide, order[i].id) then
        table.remove(order, i)
      end
    end
  end
end

-- fix/note-quest: readable titles for the generated trainer and bind ids.
local function generatedTitle(id)
  local s = tostring(id)
  if s:find("^tl%-train%-") then
    return "Trainer visit"
  end
  local bind = s:match("^tl%-bind%-(.+)$")
  if bind then
    return "Hearth bind (" .. bind .. ")"
  end
  return nil
end

-- fix/note-quest: a step id Next (forceDone) dismissed that only Skipped
-- can bring back: the planner built it (db-*, tl-*), so Previous, which
-- walks guide.steps, never reaches it. Guide steps stay with Previous;
-- generated-every-resolve ids (zone done, in flight) hide nothing.
function Engine.isNextDismissal(guide, id)
  if type(id) ~= "string" or Engine.isGeneratedId(id) then
    return false
  end
  if not (id:find("^db%-") or id:find("^tl%-")) then
    return false
  end
  return not (guide and Engine.findStep(guide, id))
end

-- A Next'd generated step that can no longer come back is left out of the
-- list (world optional): its quest is turned in, or a vendor stop is from
-- a lower level band (the stop id carries the level it was made for).
local function nextEntryLive(id, world)
  if not world then
    return true
  end
  local q = tonumber(id:match("^db%-(%d+)%-") or "")
  if q and world.completed and Engine.questDone(world, q) then
    return false
  end
  local lvl = tonumber(id:match("^tl%-vendor%-%a+%-(%d+)$") or "")
  if lvl and world.level and lvl < world.level then
    return false
  end
  return true
end

-- 0.11.0 Skipped (N): one entry per skipped quest, plus one per skipped
-- step that is not part of a skipped quest. Sorted by title.
-- fix/note-quest: plus one per generated step dismissed with Next
-- (Engine.isNextDismissal), titled "<title> (Next)" and flagged next = true.
-- Skipped zones come first, titled "<zone> (whole zone)".
-- Each entry: { key, title, quest = q }, { key, title, id = stepId } or
-- { key, title, zone = mapID }.
function Engine.skipList(progress, guide, world)
  local out = {}
  if not progress then
    return out
  end
  local quests = progress.skippedQuests or {}
  for q in pairs(quests) do
    out[#out + 1] = { key = "q" .. tostring(q), quest = q, title = questTitle(guide, q) }
  end
  Engine.pruneStaleSkips(progress, guide)
  local skipped = progress.skipped or {}
  for id in pairs(skipped) do
    local q = questOfId(guide, id)
    if not (q and quests[q]) then
      local step = guide and Engine.findStep(guide, id)
      local title = vendorSkipTitle(id) or generatedTitle(id) or (step and (step.title or step.text)) or (q and questTitle(guide, q)) or tostring(id)
      out[#out + 1] = { key = "s" .. tostring(id), id = id, title = title }
    end
  end
  for id in pairs(progress.forceDone or {}) do
    local q = questOfId(guide, id)
    if not skipped[id] and not (q and quests[q]) and Engine.isNextDismissal(guide, id) and nextEntryLive(id, world) then
      local base = vendorSkipTitle(id) or generatedTitle(id) or (q and questTitle(guide, q)) or tostring(id)
      out[#out + 1] = { key = "n" .. tostring(id), id = id, title = base .. " (Next)", next = true }
    end
  end
  for zone in pairs(ns.Progress.skippedZones()) do
    out[#out + 1] = { key = "z" .. tostring(zone), zone = zone, title = ns.Planner.zoneName(zone) .. " (whole zone)" }
  end
  table.sort(out, function(a, b)
    if (a.zone ~= nil) ~= (b.zone ~= nil) then
      return a.zone ~= nil
    end
    if a.title == b.title then
      return a.key < b.key
    end
    return a.title < b.title
  end)
  return out
end

-- Unskip one entry from Engine.skipList; drops its undo records too.
function Engine.unskipEntry(progress, guide, entry)
  if not progress or not entry then
    return false
  end
  if entry.zone then
    ns.Progress.setZoneSkipped(entry.zone, false)
    return true
  end
  local q = entry.quest
  if q then
    progress.skippedQuests[q] = nil
    for id in pairs(progress.skipped) do
      if questOfId(guide, id) == q then
        progress.skipped[id] = nil
      end
    end
    -- A Next on one of its generated steps is part of the same dismissal.
    for id in pairs(progress.forceDone or {}) do
      if questOfId(guide, id) == q and Engine.isNextDismissal(guide, id) then
        progress.forceDone[id] = nil
      end
    end
    if ns.Availability and ns.Availability.unmark then
      ns.Availability.unmark(q)
    end
  elseif entry.id then
    progress.skipped[entry.id] = nil
    if progress.forceDone then
      progress.forceDone[entry.id] = nil
    end
  end
  local order = progress.skipOrder or {}
  for i = #order, 1, -1 do
    local rec = order[i]
    -- Any scope: a record for this quest or id must not outlive the skip.
    if (q and (rec.quest == q or (rec.id and questOfId(guide, rec.id) == q))) or (entry.id and rec.id == entry.id) then
      table.remove(order, i)
    end
  end
  progress.pinnedStepId = nil
  return true
end

-- 0.11.0: grey quests already in the log are named once per character
-- ("Grey: abandon or finish? X"), never forced. Returns the new lines and
-- marks them seen.
function Engine.greyNotices(result, progress)
  local lines = {}
  local grey = result and result.grey
  if not grey or not progress then
    return lines
  end
  progress.greySeen = progress.greySeen or {}
  for i = 1, #grey do
    local q = grey[i].quest
    if q and not progress.greySeen[q] then
      progress.greySeen[q] = true
      lines[#lines + 1] = "Grey: abandon or finish? " .. ns.Util.stepTitle(grey[i])
    end
  end
  return lines
end

function Engine.unskip(progress, guide)
  if not progress then
    return nil
  end
  progress.skipOrder = progress.skipOrder or {}
  local rec = progress.skipOrder[#progress.skipOrder]
  if not rec then
    return nil
  end
  progress.skipOrder[#progress.skipOrder] = nil
  local scope = rec.scope
  if scope == "zone" then
    ns.Progress.setZoneSkipped(rec.zone, false)
    return rec
  end
  if scope == "next" then
    -- fix/note-quest: Next on a generated step (Engine.markDone).
    if rec.id and progress.forceDone then
      progress.forceDone[rec.id] = nil
    end
    progress.pinnedStepId = nil
    return rec
  end
  if not scope then
    -- Legacy records set both skipped[id] and skippedQuests[quest].
    scope = rec.quest and "quest" or "step"
  end
  if rec.id then
    progress.skipped[rec.id] = nil
  end
  if rec.stepIds then
    for i = 1, #rec.stepIds do
      progress.skipped[rec.stepIds[i]] = nil
    end
  elseif scope == "quest" and rec.quest and guide and guide.steps then
    for i = 1, #guide.steps do
      local s = guide.steps[i]
      if s.quest == rec.quest and s.id then
        progress.skipped[s.id] = nil
      end
    end
  end
  if scope == "quest" and rec.quest then
    progress.skippedQuests[rec.quest] = nil
    if ns.Availability and ns.Availability.unmark then
      ns.Availability.unmark(rec.quest)
    end
  end
  progress.pinnedStepId = nil
  return rec
end

-- One predicate for "the player dismissed this step id": /tl skip
-- (progress.skipped) or Next / Done (progress.forceDone). Every filter over
-- generated steps (db-*, tl-train-*, tl-bind-*, vendor stops) asks this, so
-- a Next on a step the guide does not own is not forgotten at the next
-- re-plan (fix/note-quest; tests/forcedone_db_spec.lua guards the sites).
function Engine.stepDismissed(progress, id)
  if not progress or id == nil then
    return false
  end
  return ((progress.skipped and progress.skipped[id]) or (progress.forceDone and progress.forceDone[id])) and true or false
end

function Engine.markDone(progress, step, guide)
  if not step then
    return
  end
  progress.pinnedStepId = nil
  -- If Previous pinned an already-finished step, Next just releases the pin.
  -- markDone on a live step records a user override so travel/train/bind
  -- steps can advance without a matching quest event.
  progress.forceDone[step.id] = true
  -- fix/note-quest: Next on a generated step goes on the undo stack too,
  -- so /tl unskip and Previous can bring it back (Previous never reaches
  -- it through guide.steps).
  if guide and Engine.isNextDismissal(guide, step.id) then
    pushUndo(progress, { id = step.id, quest = step.quest, scope = "next" })
  end
end

-- fix/note-quest: Previous first undoes a Next on a generated step when
-- that is the newest record on the undo stack. Returns true when it did.
local function previousUndoesNext(progress)
  local order = progress.skipOrder
  local rec = order and order[#order]
  if not rec or rec.scope ~= "next" then
    return false
  end
  order[#order] = nil
  if rec.id then
    progress.forceDone[rec.id] = nil
  end
  progress.pinnedStepId = nil
  return true
end

-- shown (optional): the step the window shows (App:shownStep); without it
-- a fresh resolve stands in.
function Engine.previous(guide, world, progress, shown)
  if previousUndoesNext(progress) then
    return
  end
  local showing = shown
  if not showing then
    showing = Engine.resolve(guide, world, progress).current
  end
  if not showing then
    -- Guide finished: pin the last applicable step.
    for i = #guide.steps, 1, -1 do
      if Engine.isApplicable(guide.steps[i], world) and not zoneSkipped(guide.steps[i], world) then
        progress.pinnedStepId = guide.steps[i].id
        return
      end
    end
    return
  end

  local _, index = Engine.findStep(guide, showing.id)
  if not index then
    return
  end
  for i = index - 1, 1, -1 do
    local step = guide.steps[i]
    if Engine.isApplicable(step, world) and not zoneSkipped(step, world) then
      if progress.forceDone[step.id] then
        progress.forceDone[step.id] = nil
        progress.pinnedStepId = nil
        return
      end
      if progress.skipped[step.id] then
        progress.skipped[step.id] = nil
        if step.quest then
          progress.skippedQuests[step.quest] = nil
        end
        progress.pinnedStepId = nil
        return
      end
      local ok, why = Engine.stepSatisfied(step, world, progress, guide)
      if not Engine.questStepLive(step, world) then
        -- 0.11.0: never pin quest work for a quest the player does not have.
      elseif not ok and Engine.waitsOnSkipped(step, world, progress, guide) then
        -- Waits on a skipped prerequisite: never pinned, walk past it.
      elseif ok and (why == "quest-skipped" or why == "grey" or why == "later-progress" or why == "out-of-bracket" or why == "objectives-open" or why == "not-in-log") then
        -- Cascade from an earlier skip, unready turn-in, or a mid-route join.
      else
        -- World already satisfies it (turned in, etc.). Pin for display only.
        progress.pinnedStepId = step.id
        return
      end
    end
  end
end

function Engine.resync(progress)
  progress.pinnedStepId = nil
end

-- True when the displayed step cannot be the right place given the log.
-- Used to trigger an automatic resync (clear pin, recompute).
function Engine.looksInconsistent(guide, world, progress)
  if progress.pinnedStepId then
    local pin = Engine.findStep(guide, progress.pinnedStepId)
    if not pin then
      return true, "missing-pin"
    end
  end
  if progress.lastStepId then
    local last = Engine.findStep(guide, progress.lastStepId)
    if last and last.quest then
      local ok = Engine.stepSatisfied(last, world, progress, guide)
      -- Showing an accept for a quest that is already turned in, etc.
      if ok and not progress.pinnedStepId then
        return true, "last-already-satisfied"
      end
    end
  end
  return false, nil
end
