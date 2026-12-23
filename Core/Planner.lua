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
              Same-zone always beats another zone. Ready turn-ins and
              on-level completes in the current zone beat any cross-zone
              travel; zone advice is only injected when this zone is empty
              of stay-work. Earlier-zone leftovers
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
  buy = 760,
  complete = 700,
  use = 650,
  accept = 520,
  goto = 120,
  bind = 100,
  taxi = 100,
  hearth = 80,
  train = 70,
  vendor = 60,
}

local function stepMap(step)
  return step and step.where and step.where.mapID or nil
end

local function questWorkKind(kind)
  return kind == "accept" or kind == "complete" or kind == "turnin" or kind == "use" or kind == "buy"
end

-- 0.16.6: per-resolve step facts. One re-plan asked levelBand, mobFit,
-- isDeferred, isGrey, shouldDeprioritize and isKillObjective about the
-- same few dozen steps thousands of times (each ask re-reads the DB row,
-- the settings and the mob tables). Inside Engine.resolve (Util.memo
-- scope) the answers are kept per step table. An entry is only reused
-- while every step and world field those answers read is unchanged (the
-- signature below), so a step copied or edited mid-resolve is recomputed.
-- Settings, the DB and the learned mob levels cannot change inside one
-- resolve. Outside a resolve stepFacts returns nil and everything is
-- computed fresh.
local function stepFacts(step, world)
  if not step then
    return nil
  end
  local memo = ns.Util.memo("stepFacts")
  if not memo then
    return nil
  end
  local where = step.where
  local f = memo[step]
  -- The signature check is inline (no helper call): it runs thousands of
  -- times per re-plan.
  if f and f._world == world and f.where == where and f._mapID == (where and where.mapID)
    and f._level == (world and world.level)
    and f.quest == step.quest and f.kind == step.kind and f.qlevel == step.qlevel
    and f.kill == step.kill and f.mobLevel == step.mobLevel and f.grey == step.grey
    and f.elite == step.elite and f.group == step.group
    and f.locationUnverified == step.locationUnverified and f.optional == step.optional
    and f.verified == step.verified and f.title == step.title then
    return f
  end
  local mapID = where and where.mapID
  local level = world and world.level
  -- Signature fields are stored under their own names; answers use an a_
  -- prefix so they never collide with them.
  f = {
    _world = world, _level = level, _mapID = mapID,
    quest = step.quest, kind = step.kind, qlevel = step.qlevel, kill = step.kill,
    mobLevel = step.mobLevel, grey = step.grey, elite = step.elite, group = step.group,
    where = where, locationUnverified = step.locationUnverified, optional = step.optional,
    verified = step.verified, title = step.title,
  }
  memo[step] = f
  return f
end
Planner._stepFacts = stepFacts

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

-- 0.17.66: the capital cities are not on the backbone. A player standing
-- in one stands where its home zone does, so the route ahead and behind
-- is the same as just outside the gate (Bram landed in Ironforge on the
-- way to Wetlands and, with no place on the route, was sent back to
-- Elwynn).
Planner.CITY_ZONE = {
  [1453] = 1429, -- Stormwind City: Elwynn Forest
  [1455] = 1426, -- Ironforge: Dun Morogh
  [1457] = 1438, -- Darnassus: Teldrassil
  [1454] = 1411, -- Orgrimmar: Durotar
  [1456] = 1412, -- Thunder Bluff: Mulgore
  [1458] = 1420, -- Undercity: Tirisfal Glades
}

-- Backbone index of where the player stands: the zone, or a city's home zone.
function Planner.standIndex(backbone, mapID)
  return Planner.backboneIndex(backbone, mapID) or Planner.backboneIndex(backbone, Planner.CITY_ZONE[mapID or 0])
end

-- The guide's own requiresQuest list (all-of). A quest the player skipped
-- with /tl skip is NOT done here (fix/skip-cascade), the same as the DB
-- gate (QuestDB.prereqsOpen); like that gate, a live offer of this quest
-- (Availability.offeredNow) lets it through.
-- Returns met, plus the first requirement not done when not met.
local function prereqsMet(step, world)
  local req = step.requiresQuest
  if not req or #req == 0 then
    return true
  end
  for i = 1, #req do
    if not ns.Engine.questDone(world, req[i]) then
      local A = ns.Availability
      if A and A.offeredNow and step.quest and A.offeredNow(step.quest, world) then
        return true
      end
      return false, req[i]
    end
  end
  return true
end

-- Why a guide accept is waiting on the quest DB, keyed by step id:
-- "waits on <prereq title>". /tl why prints these for the active guide so a
-- stuck pickup is explainable. Cleared per step as soon as the gate opens or
-- the quest is taken, and wholesale when the planned guide changes (a
-- character switch reloads the UI, which starts a fresh table anyway).
Planner.prereqWaits = {}
local prereqWaitsGuide = nil

function Planner.resetPrereqWaits(guideId)
  Planner.prereqWaits = {}
  prereqWaitsGuide = guideId
end

-- True unless the quest DB holds `questID` back on prerequisites. The rule
-- itself lives in QuestDB.prereqsOpen (a skip is not done, a live offer
-- wins, matched by quest id only) so every pickup path shares one gate.
-- Returns met, plus the first missing prerequisite id when not met.
function Planner.dbPrereqsMet(questID, world)
  local Q = ns.QuestDB
  if not questID or not Q or not Q.prereqsOpen then
    return true
  end
  return Q.prereqsOpen(questID, world)
end

-- `progress` names a /tl skip'd prerequisite: "waits on Jungle Secrets
-- (skipped)", so the player sees the skip is what holds the follower.
local function noteWait(step, met, prereq, progress)
  if not step or not step.id then
    return
  end
  if met then
    Planner.prereqWaits[step.id] = nil
    return
  end
  local title
  if prereq and ns.QuestDB and ns.QuestDB.prereqName then
    title = ns.QuestDB.prereqName(prereq, progress and progress.skippedQuests)
  end
  Planner.prereqWaits[step.id] = "waits on " .. (title or "its quest chain")
end

-- Lines for /tl why: active-guide accepts the guide requiresQuest gate or
-- the DB gate is holding, in guide order ("waits on Jungle Secrets
-- (skipped)" when the missing quest was /tl skip'd). With `world`, a step
-- whose quest is already in the log or done is left out; with `progress`,
-- so is one whose quest was /tl skip'd.
function Planner.formatPrereqWaits(guide, world, progress, limit)
  local lines = {}
  if not guide or not guide.steps then
    return lines
  end
  limit = limit or 5
  local skipped = progress and progress.skippedQuests
  for i = 1, #guide.steps do
    local st = guide.steps[i]
    local why = st.id and Planner.prereqWaits[st.id]
    local q = st.quest
    local stale = q and ((world and (ns.Engine.questOn(world, q) or ns.Engine.questDone(world, q)))
      or (skipped and skipped[q]))
    if why and not stale then
      lines[#lines + 1] = "Waiting: " .. (st.title or tostring(q)) .. " " .. why
    end
  end
  -- Skipped-prerequisite waits first (stable), then the cap.
  local first, rest = {}, {}
  for i = 1, #lines do
    local t = (lines[i]:find("(skipped)", 1, true) and first or rest)
    t[#t + 1] = lines[i]
  end
  for i = 1, #rest do
    first[#first + 1] = rest[i]
  end
  lines = first
  if #lines > limit then
    local extra = #lines - limit
    for i = #lines, limit + 1, -1 do
      lines[i] = nil
    end
    lines[#lines + 1] = "(+" .. extra .. " more waiting)"
  end
  return lines
end

-- A candidate is an unsatisfied applicable step the player can actually
-- act on in the focus zone (or, for routing, travel into it).
-- `progress` is optional; when given, a wait on a /tl skip'd prerequisite
-- is named "(skipped)" for /tl why. A skip never counts as met.
function Planner.isActionable(step, world, why, progress)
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
      noteWait(step, true) -- taken or done: nothing left to wait on
      return false
    end
    local reqMet, reqMissing = prereqsMet(step, world)
    if not reqMet then
      noteWait(step, false, reqMissing, progress)
      return false
    end
    -- The quest DB's own prerequisites gate every accept, guide or generated:
    -- a giver will not offer the quest until its chain is turned in
    -- (The Hidden Key waits on Bookie Herod, which waits on Jungle Secrets).
    local met, missing = Planner.dbPrereqsMet(q, world)
    noteWait(step, met, missing, progress)
    if not met then
      return false
    end
    if ns.Availability and ns.Availability.pickupGone and ns.Availability.pickupGone(q, world) then
      return false
    end
    return true
  end
  if kind == "buy" then
    if ns.Engine.questDone(world, q) or not ns.Engine.questOn(world, q) then
      return false
    end
    return ns.QuestDB and ns.QuestDB.vendorBuyNeeded and ns.QuestDB.vendorBuyNeeded(q, world) and true or false
  end
  if kind == "complete" or kind == "use" then
    if not (ns.Engine.questOn(world, q) and not ns.Engine.questDone(world, q)) then
      return false
    end
    if kind == "complete" and ns.QuestDB and ns.QuestDB.vendorBuyNeeded and ns.QuestDB.vendorBuyNeeded(q, world) then
      -- Buy the reagent first; the giver turn-in waits until bags are full.
      return false
    end
    if kind == "complete" and ns.QuestDB and ns.QuestDB.onlySkillObjectivesOpen
      and ns.QuestDB.onlySkillObjectivesOpen(q, world) then
      -- 0.17.34: only "raise your skill" left; that is a side line
      -- (Display.skillLine), not a place to go.
      return false
    end
    return true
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
Planner.HOLD_YARDS = 200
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
    return 2
  end
  if n < 0 then
    return 0
  end
  if n > 10 then
    return 10
  end
  return n
end

-- Max quest level below you (Settings "underLevel", default 4). At 15
-- with 4, pickups of level 10 and below leave the route; 11 and up stay.
function Planner.underLevelLimit()
  local n = ns.Settings and tonumber(ns.Settings.get("underLevel"))
  if not n then
    return 4
  end
  if n < 0 then
    return 0
  end
  if n > 10 then
    return 10
  end
  return n
end

-- Lowest quest level a pickup may have and still join the route.
function Planner.lowestQuestLevel(world)
  return ((world and world.level) or 1) - Planner.underLevelLimit()
end

function Planner.overMobLevelLimit()
  local n = ns.Settings and tonumber(ns.Settings.get("overMobLevel"))
  if not n then
    return 2
  end
  if n < 0 then
    return 0
  end
  if n > 10 then
    return 10
  end
  return n
end

-- 0.10.1 Max mob level above you. For a kill/loot step, the easiest
-- objective mob (lowest level placed in the step's zone or area cluster,
-- learned in game when seen) must fit. Returns mobLevel, npcId, blocked.
-- The easiest mob, not the toughest: one high outlier source (a 40
-- Darkmist Widow) still cannot hide a quest whose easiest mob fits.
Planner.MOB_OUTLIER = 5 -- mob levels above quest level that are ignored
Planner.MOB_READY_CAP = 3 -- mob-driven Later never passes quest level + this

local function mobFitUncached(step, world)
  if not step or not step.quest or not Planner.isKillObjective(step) then
    return nil, nil, false
  end
  if not ns.QuestDB or not ns.QuestDB.easiestMobLevel then
    return nil, nil, false
  end
  local zone = step.where and step.where.mapID
  if not zone then
    local q = ns.QuestDB.row and ns.QuestDB.row(step.quest)
    zone = q and q[6] or nil
  end
  -- No player level, no opinion (never treat a missing level as level 1).
  if not world or not world.level then
    return nil, nil, false
  end
  -- A mob far above the quest level is a spawn-table outlier, not the
  -- quest's mob: ignore anything more than MOB_OUTLIER above the quest.
  local ql = Planner.questLevel(step)
  local maxLevel = ql > 0 and (ql + Planner.MOB_OUTLIER) or nil
  local lv, npc = ns.QuestDB.easiestMobLevel(step.quest, zone, maxLevel)
  if not lv then
    return nil, nil, false
  end
  local player = world.level
  return lv, npc, (lv - player) > Planner.overMobLevelLimit()
end

function Planner.mobFit(step, world)
  local f = stepFacts(step, world)
  if f and f.a_mobDone then
    return f.a_mobLv, f.a_mobNpc, f.a_mobBlocked
  end
  local lv, npc, blocked = mobFitUncached(step, world)
  if f then
    f.a_mobDone, f.a_mobLv, f.a_mobNpc, f.a_mobBlocked = true, lv, npc, blocked
  end
  return lv, npc, blocked
end

-- Published quest level (guide or DB). Spawn-table outliers do not change
-- this: Later (level X) is quest − max-above-you, so Mudrock 38 → Later 36.
function Planner.questLevel(step)
  if not step then
    return 0
  end
  local ql = tonumber(step.qlevel) or 0
  if step.quest and ns.QuestDB and ns.QuestDB.row then
    local q = ns.QuestDB.row(step.quest)
    if q and tonumber(q[2]) and q[2] > ql then
      ql = q[2]
    end
  end
  return ql
end

-- Tougher of quest level and kill/loot target max. Used for XP/min and
-- kill-time, not for the red/Later cutoff (a 40 Darkmist Widow must not
-- hide Jarl Needs Eyes 35; borers at 43 must not hide a 38).
function Planner.combatLevel(step, world)
  local ql = Planner.questLevel(step)
  local mob = step.mobLevel
  if not mob and step.quest and ns.QuestDB and ns.QuestDB.objectiveMobLevel then
    mob = ns.QuestDB.objectiveMobLevel(step.quest)
  end
  if mob and mob > ql then
    ql = mob
  end
  if ql <= 0 then
    return (world and world.level) or 1
  end
  return ql
end

function Planner.effectiveLevel(step, world)
  return Planner.combatLevel(step, world)
end

function Planner.levelDiff(step, world)
  local player = (world and world.level) or 1
  return Planner.effectiveLevel(step, world) - player
end

-- grey / green / yellow / orange / red relative to the player.
-- Ideal band is about -5 through Max quest level above you (default +2).
-- Anything above that slider is red, including in-log kills: a 38 at 34
-- with the slider at 3 is Later, not orange-current.
local function levelBandUncached(step, world)
  if not step then
    return "yellow"
  end
  local player = (world and world.level) or 1
  local ql = Planner.questLevel(step)
  if ql <= 0 then
    ql = Planner.effectiveLevel(step, world)
  end
  if ns.Engine and ql <= ns.Engine.greyLevel(player) then
    return "grey"
  end
  local diff = ql - player
  local cap = Planner.overLevelLimit()
  if diff > cap then
    return "red"
  end
  local _, _, mobBlocked = Planner.mobFit(step, world)
  if mobBlocked then
    return "red"
  end
  if diff == cap and Planner.isKillObjective(step) then
    return "orange"
  end
  if diff >= -2 then
    return "yellow"
  end
  return "green"
end

function Planner.levelBand(step, world)
  local f = stepFacts(step, world)
  if f and f.a_band ~= nil then
    return f.a_band
  end
  local v = levelBandUncached(step, world)
  if f then
    f.a_band = v
  end
  return v
end

function Planner.isKillObjective(step)
  if not step or (step.kind ~= "complete" and step.kind ~= "use") then
    return false
  end
  if step.kill or step.mobLevel then
    return true
  end
  if step.quest and ns.QuestDB and ns.QuestDB.isKillLootObjective then
    return ns.QuestDB.isKillLootObjective(step.quest)
  end
  return false
end

function Planner.isGrouped(world)
  if world and world.grouped then
    return true
  end
  if GetNumGroupMembers then
    local n = GetNumGroupMembers()
    if n and n > 0 then
      return true
    end
  end
  return false
end

-- 0.17.53: in a home party (not a raid, not solo). world.groupKind comes
-- from Snapshot (Compat.groupKind), read once per snapshot; a world
-- without it counts as solo (no client call per step).
function Planner.inParty(world)
  return (world and world.groupKind) == "party"
end

-- 0.17.60: the client's live Elite tag for a quest NOT in the log
-- (Compat.questIsElite answers those too). DB/Elite.lua misses some
-- (Gerenzo's Orders, 1090 and 1092, from Piznik in Stonetalon).
-- A true answer is kept for the session: one API call per elite id.
-- A false answer is kept for ELITE_FALSE_TTL seconds, then asked again:
-- the client can answer "no tag" for a quest whose data it has not
-- loaded yet, and that must not hide an elite for the whole session.
-- A nil answer is kept only for the rest of this plan (Util.memo).
Planner.ELITE_FALSE_TTL = 120
local liveEliteTags = {}
local liveEliteFalseAt = {}

-- Specs that stub the tag API call this.
function Planner.resetEliteTagCache()
  liveEliteTags = {}
  liveEliteFalseAt = {}
end

-- The client clock (Compat.time), 0 when there is none.
local function eliteClock()
  return ns.Compat and ns.Compat.time and ns.Compat.time() or 0
end

local function liveEliteTag(id)
  if liveEliteTags[id] then
    return true
  end
  -- A clock of 0 (none) or one that ran backwards counts as expired.
  local falseAt = liveEliteFalseAt[id]
  local now = eliteClock()
  if falseAt and now > 0 and now >= falseAt and now - falseAt < Planner.ELITE_FALSE_TTL then
    return false
  end
  local unknown = ns.Util.memo("liveEliteUnknown")
  if unknown and unknown[id] then
    return false
  end
  local C = ns.Compat
  local elite = nil
  if C and C.questIsElite then
    elite = C.questIsElite(id)
  end
  if elite == nil then
    if unknown then
      unknown[id] = true
    end
    return false
  end
  if elite == true then
    liveEliteTags[id] = true
    liveEliteFalseAt[id] = nil
    return true
  end
  liveEliteFalseAt[id] = eliteClock()
  return false
end

-- 0.17.53: an elite quest step: a guide step marked elite, a quest the
-- server tags Elite (QuestDB.isElite, DB/Elite.lua), or a quest in the
-- log the client tags Elite or Group (Snapshot's onQuest[id].eliteTag).
-- 0.17.60: a quest not in the log asks the client's tag too (liveEliteTag).
-- The live tag only ever adds an elite; it never clears DB/Elite.lua.
function Planner.isEliteStep(step, world)
  if not step then
    return false
  end
  if step.elite then
    return true
  end
  local id = step.quest
  if not id then
    return false
  end
  if ns.QuestDB and ns.QuestDB.isElite and ns.QuestDB.isElite(id) then
    return true
  end
  local q = world and world.onQuest and world.onQuest[id]
  if q ~= nil then
    -- Snapshot read this log quest's tag already this plan.
    return q.eliteTag == true
  end
  return liveEliteTag(id)
end

-- 0.17.53: solo (or in a raid), an elite step that is not a ready
-- delivery is a last resort. 0.17.54: it is also not work that holds a
-- zone (zoneHasStayWork, zoneHasQuestWork) while any zone has other work.
function Planner.isSoloElite(step, world)
  return Planner.isEliteStep(step, world) and not Planner.inParty(world)
    and not Planner.isDelivery(step, world)
end

Planner.ELITE_SOLO_NOTE = "Elite: group suggested"
Planner.ELITE_PARTY_NOTE = "Elite"

-- The note an elite step carries wherever it is shown (window rows, /tl
-- why, /tl avail): "Elite: group suggested" solo, a plain "Elite" in a
-- party, nil for any other step.
function Planner.eliteNote(step, world)
  if not Planner.isEliteStep(step, world) then
    return nil
  end
  if Planner.inParty(world) then
    return Planner.ELITE_PARTY_NOTE
  end
  return Planner.ELITE_SOLO_NOTE
end

-- Player level at which a deferred quest is allowed again (quest − cap).
function Planner.readyAtLevel(step, world)
  local ql = Planner.questLevel(step)
  if ql <= 0 then
    ql = Planner.effectiveLevel(step, world)
  end
  local cap = Planner.overLevelLimit()
  local at = ql - cap
  -- Kill/loot: also wait until the easiest objective mob fits.
  local mob = Planner.mobFit(step, world)
  if mob then
    local want = mob - Planner.overMobLevelLimit()
    if ql > 0 and want > ql + Planner.MOB_READY_CAP then
      want = ql + Planner.MOB_READY_CAP
    end
    if want > at then
      at = want
    end
  end
  if at < 1 then
    at = 1
  end
  return at
end

-- Over the "max quest level above you" slider: kept in the log as Later,
-- never the current step. In-log completes and kill objectives use the
-- same cutoff as pickups. Ready turn-ins of already-complete quests stay
-- current even when the quest is over-level. Spawn-table max mob (a 40
-- Darkmist Widow on a 35) does not hide the quest; Later is quest level.
local function isDeferredUncached(step, world)
  if not step or not questWorkKind(step.kind) then
    return false
  end
  if step.kind == "turnin" then
    return false
  end
  local player = (world and world.level) or 1
  local cap = Planner.overLevelLimit()
  local ql = Planner.questLevel(step)
  if ql > 0 and ql - player > cap then
    return true
  end
  return Planner.levelBand(step, world) == "red"
end

function Planner.isDeferred(step, world)
  local f = stepFacts(step, world)
  if f and f.a_deferred ~= nil then
    return f.a_deferred
  end
  local v = isDeferredUncached(step, world)
  if f then
    f.a_deferred = v
  end
  return v
end

local function isGreyUncached(step, world)
  if not step then
    return false
  end
  if step.grey then
    return true
  end
  return Planner.levelBand(step, world) == "grey"
end

function Planner.isGrey(step, world)
  local f = stepFacts(step, world)
  if f and f.a_grey ~= nil then
    return f.a_grey
  end
  local v = isGreyUncached(step, world)
  if f then
    f.a_grey = v
  end
  return v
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
  local cap = Planner.overLevelLimit()
  if diff > cap then
    return 0.08
  end
  if diff == cap then
    return 0.32
  end
  if diff >= -2 then
    return 1.0
  end
  return 0.55
end

function Planner.estimatedXP(step, world)
  local qlevel = Planner.effectiveLevel(step, world)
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

function Planner.objectiveSeconds(step, world)
  if not step then
    return 20
  end
  local kind = step.kind
  if kind == "accept" or kind == "turnin" then
    return 12
  end
  if kind == "complete" or kind == "use" then
    local sec = 25
    if step.quest and ns.QuestDB and ns.QuestDB.hasListedObjectives and ns.QuestDB.hasListedObjectives(step.quest) then
      sec = 75
    end
    if Planner.isKillObjective(step) then
      local diff = Planner.levelDiff(step, world)
      if diff >= 3 then
        -- Lower hit chance and more damage taken: a +3 kill takes ~2× as
        -- long, +4 and up much more. That tanks XP/min even when nearby.
        sec = sec * (1.55 + 0.45 * (diff - 2))
      end
    end
    if step.singleSpawn then
      -- Named / rare single spawns often need a wait. Do not beat on-level
      -- verified camp work on XP/min.
      sec = sec * 4
    end
    return sec
  end
  return 20
end

local function stepYardsUncached(step, world, from)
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

-- 0.16.6: kept per (step, from) for one resolve; reused only while the
-- step's where table and both ends' map, x and y are unchanged.
function Planner.stepYards(step, world, from)
  from = from or world
  local where = step and step.where
  local memo = where and from and ns.Util.memo("stepYards")
  if not memo then
    return stepYardsUncached(step, world, from)
  end
  local wx, wy, fx, fy = where.x, where.y, from.x, from.y
  if type(wx) ~= "number" or type(wy) ~= "number" or type(fx) ~= "number" or type(fy) ~= "number"
    or wx ~= wx or wy ~= wy or fx ~= fx or fy ~= fy then
    return stepYardsUncached(step, world, from)
  end
  -- The answer reads only these six values, so they are the key (a
  -- throwaway { where = w } step or from table still hits).
  local t = memo
  local keys = { where.mapID or false, wx, wy, from.mapID or false, fx }
  for i = 1, 5 do
    local nxt = t[keys[i]]
    if not nxt then
      nxt = {}
      t[keys[i]] = nxt
    end
    t = nxt
  end
  local d = t[fy]
  if d == nil then
    d = stepYardsUncached(step, world, from)
    t[fy] = d
  end
  return d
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

local function shouldDeprioritizeUncached(step, world)
  if not step then
    return false
  end
  -- Complete everything still respects Max quest level above you.
  if Planner.isDeferred(step, world) then
    return true
  end
  -- 0.17.50: a battleground quest needs a battleground or its marks, so it
  -- never leads, in any mode (Complete everything cannot quest it either).
  -- A ready quest (marks in hand) still turns in, so its turn-in may lead.
  -- 0.17.51: an Ahn'Qiraj War Effort quest (QuestDB.isWarEffort) the same.
  -- 0.17.59: and a quest Questie hides on Forever (QuestDB.isQuestieHidden).
  if
    step.quest
    and ns.QuestDB
    and ns.QuestDB.isBattleground
    and (ns.QuestDB.isBattleground(step.quest) or ns.QuestDB.isWarEffort(step.quest)
      or ns.QuestDB.isQuestieHidden(step.quest))
    and step.kind ~= "turnin"
    and not (ns.Engine and ns.Engine.questReady and ns.Engine.questReady(world, step.quest))
  then
    return true
  end
  -- 0.17.53: solo (or in a raid), an elite quest is a last resort: weight
  -- 60 in nearbyWeight, below every on-level step, town stop and far
  -- step. In a party it is ordinary work. A ready elite still turns in.
  -- It runs before the mode check: Complete everything still does elite
  -- quests, last when solo.
  if Planner.isSoloElite(step, world) then
    return true
  end
  local mode = Planner.settingsMode()
  if mode == "complete" then
    return false
  end
  if step.group then
    return true
  end
  if step.quest and ns.QuestDB and ns.QuestDB.isDungeon and ns.QuestDB.isDungeon(step.quest) then
    return true
  end
  if Planner.isGrey(step, world) then
    return true
  end
  return false
end

function Planner.shouldDeprioritize(step, world)
  local f = stepFacts(step, world)
  if f and f.a_deprio ~= nil then
    return f.a_deprio
  end
  local v = shouldDeprioritizeUncached(step, world)
  if f then
    f.a_deprio = v
  end
  return v
end

-- Known hop only. No pathfinding, no per-frame taxi scan.
function Planner.flightSeconds(from, destStep)
  if destStep and destStep.flightSeconds then
    return destStep.flightSeconds
  end
  if from and from.flightSeconds and destStep and destStep.id and from.flightSeconds[destStep.id] then
    return from.flightSeconds[destStep.id]
  end
  -- Known flight masters (Core/Travel.lua). Nil inside the player's zone
  -- and whenever the flight is not clearly faster than running.
  local plan = ns.Travel and ns.Travel.flightPlan and ns.Travel.flightPlan(from, destStep)
  return plan and plan.seconds or nil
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

-- Ready deliveries: turn-ins and complete-on-accept / empty-objective talk-tos
-- (The Orc Report is IsComplete the moment the Spy's Report is used).
local function isDeliveryUncached(step, world)
  if not step then
    return false
  end
  if step.kind == "turnin" then
    return true
  end
  if step.kind == "complete" and step.quest and ns.Engine and ns.Engine.questReady then
    return ns.Engine.questReady(world, step.quest) and true or false
  end
  return false
end

function Planner.isDelivery(step, world)
  local f = stepFacts(step, world)
  if f and f.a_delivery ~= nil then
    return f.a_delivery
  end
  local v = isDeliveryUncached(step, world)
  if f then
    f.a_delivery = v
  end
  return v
end

-- Group nearby hand-ins (Theramore isle vs Swamplight Manor vs Shady Rest).
function Planner.hubLabel(step)
  if not step or not step.where then
    return "town"
  end
  local w = step.where
  local x, y = w.x, w.y
  if w.mapID == 1445 and x then
    if x >= 62 then
      return "Theramore"
    end
    if x >= 50 and (y or 50) <= 35 then
      return "Swamplight Manor"
    end
    if x <= 40 then
      return "Shady Rest"
    end
  end
  if w.npc and w.npc ~= "" then
    return w.npc
  end
  return w.map or "town"
end

-- Unfinished objectives / nearby pickups on this outing. Far ready
-- deliveries do not count: they are what we are holding.
function Planner.legHasWork(cands, world, from)
  if not cands then
    return false
  end
  from = from or world
  local here = from and from.mapID
  for i = 1, #cands do
    local step = cands[i].step or cands[i]
    if questWorkKind(step.kind)
      and not Planner.shouldDeprioritize(step, world)
      and not Planner.isGrey(step, world)
      and not Planner.isDeferred(step, world)
      and not Planner.isLowConfidence(step, world) then
      if Planner.isDelivery(step, world) then
        if Planner.stepYards(step, world, from) <= Planner.HOLD_YARDS then
          return true
        end
      elseif step.kind == "complete" or step.kind == "use" then
        local ready = ns.Engine and ns.Engine.questReady and ns.Engine.questReady(world, step.quest)
        if not ready then
          local sm = stepMap(step)
          if not sm or not here or sm == here then
            return true
          end
        end
      elseif step.kind == "accept" or step.kind == "buy" then
        if Planner.stepYards(step, world, from) <= Planner.CLUSTER_YARDS then
          return true
        end
      end
    end
  end
  return false
end

-- Hold a far ready delivery (turn-in, talk-to, complete-on-accept) while
-- this leg still has level-fit objectives or pickups. ~200 yd or another
-- hub. Nearby hand-ins still go. Follow-ups that unlock here, and steps
-- tagged upgrade, are not held.
-- 0.16.6: the step filter of nearestLegWork, kept in the step facts. One
-- re-plan ran nearestLegWork 20 times over the same 100 or so candidates,
-- five checks each.
local function legWorkStep(step, world)
  local f = stepFacts(step, world)
  if f and f.a_legWork ~= nil then
    return f.a_legWork
  end
  local v = questWorkKind(step.kind)
    and not Planner.isDelivery(step, world)
    and not Planner.shouldDeprioritize(step, world)
    and not Planner.isGrey(step, world)
    and not Planner.isDeferred(step, world)
    and not Planner.isLowConfidence(step, world)
  v = v and true or false
  if f then
    f.a_legWork = v
  end
  return v
end

-- Nearest unfinished leg work (objectives, nearby pickups / buys), the same
-- set legHasWork counts. Returns the step and its yards, or nil.
function Planner.nearestLegWork(cands, world, from)
  if not cands then
    return nil
  end
  from = from or world
  local here = from and from.mapID
  local best, bestYards
  for i = 1, #cands do
    local step = cands[i].step or cands[i]
    if legWorkStep(step, world) then
      local yards = Planner.stepYards(step, world, from)
      local counts = false
      if step.kind == "complete" or step.kind == "use" then
        local ready = ns.Engine and ns.Engine.questReady and ns.Engine.questReady(world, step.quest)
        local sm = stepMap(step)
        counts = not ready and (not sm or not here or sm == here)
      elseif step.kind == "accept" or step.kind == "buy" then
        counts = yards <= Planner.CLUSTER_YARDS
      end
      if counts and (not bestYards or yards < bestYards) then
        best, bestYards = step, yards
      end
    end
  end
  return best, bestYards
end

-- A delivery costs at most this many extra yards over the straight run to
-- the nearest objective and it is "on the way", not a detour to hold.
Planner.DETOUR_YARDS = 250

-- Hold a far delivery only when the leg's objective work is nearer.
-- 0.8.0: Balos Jacken ~550 yd was held behind Mirefin Heads ~1280 yd
-- because any delivery past HOLD_YARDS was held while the leg was busy.
-- With cands, a delivery that is nearer than the nearest objective, or a
-- short detour on the way there, goes now.
function Planner.holdFarTurnin(step, world, busy, cands)
  if not Planner.isDelivery(step, world) then
    return false
  end
  local yards = Planner.stepYards(step, world)
  if yards <= Planner.HOLD_YARDS then
    return false
  end
  if step.upgrade or Planner.followUpInHub(step, world) then
    return false
  end
  if not busy then
    return false
  end
  if Planner.deliveryOnTheWay(step, world, cands) then
    return false
  end
  return true
end

-- True when a ready delivery is nearer than the leg's nearest objective
-- work, or costs at most DETOUR_YARDS extra on the way to it. Such a
-- delivery is neither held nor ranked behind that objective.
function Planner.deliveryOnTheWay(step, world, cands)
  if not cands or not step or not step.where or not step.where.x then
    return false
  end
  if not Planner.isDelivery(step, world) then
    return false
  end
  -- Only a delivery on the player's own map can be on the way; a
  -- cross-map one would otherwise borrow ON_THE_WAY_WEIGHT from far off.
  local here = world and world.mapID
  if not here or (stepMap(step) or here) ~= here then
    return false
  end
  -- stepYards answers 4000 when it has no distance; that is unknown, not
  -- far, so neither side may compare with it.
  local work, workYards = Planner.nearestLegWork(cands, world)
  if not work or not workYards or workYards >= 4000 then
    return false
  end
  local yards = Planner.stepYards(step, world)
  if yards >= 4000 then
    return false
  end
  if yards <= workYards then
    return true
  end
  local onward = Planner.stepYards(work, world, {
    x = step.where.x, y = step.where.y, mapID = step.where.mapID or (world and world.mapID),
  })
  return yards + onward - workYards <= Planner.DETOUR_YARDS
end

-- Rank weight for a delivery that is on the way: just ahead of the solo
-- orange / +3 kill band (42) so a far kill cannot outrank a nearer
-- turn-in, but still behind hub work inside NEAR_YARDS (10 to 40).
Planner.ON_THE_WAY_WEIGHT = 41

function Planner.formatHeld(ranked, world)
  if not ranked then
    return ""
  end
  local byHub, order = {}, {}
  for i = 1, #ranked do
    local e = ranked[i]
    if e.held then
      local hub = Planner.hubLabel(e.step)
      if not byHub[hub] then
        byHub[hub] = { n = 0, titles = {} }
        order[#order + 1] = hub
      end
      byHub[hub].n = byHub[hub].n + 1
      byHub[hub].titles[#byHub[hub].titles + 1] = e.step.title or e.step.id
    end
  end
  if #order == 0 then
    return ""
  end
  local hub = order[1]
  local info = byHub[hub]
  local total = 0
  for i = 1, #ranked do
    local st = ranked[i].step
    if Planner.isDelivery(st, world) and Planner.hubLabel(st) == hub then
      total = total + 1
    end
  end
  local others = math.max(total - 1, 0)
  if others > 0 then
    return "Held: deliver when you return to " .. hub .. " with " .. others
      .. " other turn-in" .. (others == 1 and "" or "s")
  end
  return "Held: deliver when you return to " .. hub
end

-- Hearth would beat running if the stone were ready: bound in the
-- destination zone (same zone included, e.g. Lost Point -> Theramore in
-- Dustwallow), a long run, and with learned bind coords a clearly shorter
-- trip from the inn. Planner.hearthHelps adds "and the stone is ready".
function Planner.hearthWouldHelp(world, destStep)
  if not world or not destStep or not destStep.where then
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
  local runSeconds = Planner.stepYards(destStep, world) / Planner.RUN_SPEED
  if runSeconds < 45 then
    return false
  end
  -- Bind coords known (learned on bind): the hearth must land clearly
  -- nearer than the run, or the destination is not really "at the inn".
  if world.bindX and world.bindY and destStep.where.x then
    local fromInn = Planner.stepYards(destStep, world, { x = world.bindX, y = world.bindY, mapID = world.bindMapID })
    local hearthSeconds = (ns.Travel and ns.Travel.HEARTH_SECONDS or 25) + fromInn / Planner.RUN_SPEED
    if hearthSeconds + 30 > runSeconds then
      return false
    end
  end
  return true
end

function Planner.hearthHelps(world, destStep)
  if not world or not world.hearthReady then
    return false
  end
  return Planner.hearthWouldHelp(world, destStep)
end

-- A stone on cooldown is only worth a hint when it is ready this soon.
Planner.HEARTH_WAIT_HINT = 120

function Planner.hubHasWork(cands, world)
  if not cands then
    return false
  end
  local mode = Planner.settingsMode()
  for i = 1, #cands do
    local step = cands[i].step
    if questWorkKind(step.kind) and not Planner.shouldDeprioritize(step, world) and not Planner.isGrey(step, world) and not Planner.isDeferred(step, world) then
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
  if kind == "buy" and step.vendorNpc then
    return { step.vendorNpc }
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
  return ns.Availability.stepGiverMatches(step, npcId, npcName)
end

-- Lower is better. Required givers at your feet beat optional givers at
-- your feet; optional only joins the tour when it is within WHILE_HERE
-- (or anywhere in the hub under Complete everything). Far work shares
-- weight 50 and is ordered by score instead.
-- Crafted/AH complete: never the main step until the item is in bags.
function Planner.isCraftedHold(step, world)
  if not step or step.kind ~= "complete" then
    return false
  end
  if not step.quest or not ns.QuestDB or not ns.QuestDB.isCraftedObjective then
    return false
  end
  if not ns.QuestDB.isCraftedObjective(step.quest) then
    return false
  end
  if ns.Engine and ns.Engine.questReady and ns.Engine.questReady(world, step.quest) then
    return false
  end
  if ns.QuestDB.craftedHaveItem and ns.QuestDB.craftedHaveItem(step.quest, world) then
    return false
  end
  return true
end

local function isLowConfidenceUncached(step, world)
  if not step then
    return false
  end
  if (step.kind == "complete" or step.kind == "use") and step.locationUnverified then
    return true
  end
  if step.kind ~= "accept" then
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

function Planner.isLowConfidence(step, world)
  local f = stepFacts(step, world)
  if f and f.a_lowConf ~= nil then
    return f.a_lowConf
  end
  local v = isLowConfidenceUncached(step, world)
  if f then
    f.a_lowConf = v
  end
  return v
end

-- Escort quests (Stinky's Escape 1222 / 1270). The objective is an event
-- ("Help Stinky find Bogbean Leaves"), not a kill, item or object, so the
-- DB has no objective list and the generic complete step aims at the ender
-- in town. While the escort runs it must stay the current step and follow
-- the player, never be held as a far delivery or handed to another target.
--
-- Exploration quests also carry live "event" objectives, so the objective
-- type cannot mark an escort. Only quests in the curated DB/Escorts.lua
-- allowlist pin, and only while they are in the log, not complete and not
-- failed: abandoning, failing or finishing the escort releases the pin.
function Planner.isEscortQuest(questID)
  return questID ~= nil and ns.Escorts ~= nil and ns.Escorts[questID] == true
end

-- 0.17.31: an escort is either on the allowlist above or carries the
-- client's "Escort" quest tag (Compat.questIsEscort, captured by Snapshot
-- as onQuest[id].escortTag). The tag only ever adds escorts.
function Planner.isEscortInLog(world, questID)
  if Planner.isEscortQuest(questID) then
    return true
  end
  local q = world and world.onQuest and world.onQuest[questID]
  return q ~= nil and q.escortTag == true
end

-- The open objective of an allowlisted escort in progress, or nil. An
-- escort whose objectives the client has not filled in yet still pins
-- (an empty placeholder is returned); one whose every objective is
-- finished does not: its turn-in is pinned by Planner.escortTurninStep.
function Planner.escortObjective(world, questID)
  if not Planner.isEscortInLog(world, questID) then
    return nil
  end
  local q = world and world.onQuest and world.onQuest[questID]
  if not q or q.complete or q.failed then
    return nil
  end
  if type(q.objectives) ~= "table" or #q.objectives == 0 then
    return {}
  end
  for i = 1, #q.objectives do
    local o = q.objectives[i]
    if type(o) == "table" and not o.finished then
      return o
    end
  end
  return nil
end

-- The step to show while an escort runs, or nil. Follows the player: the
-- arrow sits on the player's own position, so it never points elsewhere.
function Planner.escortStep(world, progress)
  if not world or not world.onQuest then
    return nil
  end
  local ids = {}
  for id in pairs(world.onQuest) do
    ids[#ids + 1] = id
  end
  table.sort(ids)
  for i = 1, #ids do
    local id = ids[i]
    local skipped = progress and progress.skippedQuests and progress.skippedQuests[id]
    local obj = not skipped and Planner.escortObjective(world, id)
    if obj then
      local Q = ns.QuestDB
      local row = Q and Q.row and Q.row(id)
      local title = (row and row[1]) or obj.text or ("Quest " .. id)
      local starter = Q and Q.starterNpcId and Q.starterNpcId(id)
      local npc = starter and ns._QD and ns._QD.N and ns._QD.N[starter] and ns._QD.N[starter][1] or nil
      local what = (obj.text and obj.text ~= "") and obj.text or title
      return {
        id = "db-" .. id .. "-c",
        kind = "complete",
        quest = id,
        title = title,
        text = "Escort: " .. what .. (npc and (" (follow " .. npc .. ")") or "") .. ".",
        where = {
          mapID = world.mapID,
          x = world.x,
          y = world.y,
          map = (Q and Q.mapName and Q.mapName(world.mapID)) or world.zone,
          npc = npc,
        },
        qlevel = row and row[2] or nil,
        fromDB = true,
        escort = true,
        follow = true,
        preciseArrow = false,
        locationUnverified = false,
      }
    end
  end
  return nil
end

-- True while this log quest's timer runs and the quest has not failed.
function Planner.timerRunning(world, questID)
  local timers = world and world.questTimers
  local left = type(timers) == "table" and questID and timers[questID]
  local q = questID and world and world.onQuest and world.onQuest[questID]
  return q ~= nil and not q.failed and type(left) == "number" and left > 0
end

-- 0.17.31 timed quests. A quest whose timer is running (world.questTimers,
-- questID -> seconds left) outranks every other step until the timer runs
-- out, the quest fails or it is turned in: its turn-in when the log says
-- complete, else its objective. A failed or skipped quest never pins.
function Planner.timedQuestIds(world, progress)
  local ids = {}
  local timers = world and world.questTimers
  if type(timers) ~= "table" or not world.onQuest then
    return ids
  end
  for id in pairs(timers) do
    local skipped = progress and progress.skippedQuests and progress.skippedQuests[id]
    if not skipped and Planner.timerRunning(world, id) then
      ids[#ids + 1] = id
    end
  end
  -- Soonest timer first; ties by id so the pick is stable.
  table.sort(ids, function(a, b)
    if timers[a] ~= timers[b] then
      return timers[a] < timers[b]
    end
    return a < b
  end)
  return ids
end

-- "1:36" for 96 seconds, "12:05" for 725.
function Planner.formatTimeLeft(seconds)
  local s = math.max(0, math.floor(tonumber(seconds) or 0))
  return string.format("%d:%02d", math.floor(s / 60), s % 60)
end

-- A copy of the candidate step for `questID` of `kind`, and its index, or
-- nil. Pins are copies so the candidate list itself is never edited.
local function pinCandidate(cands, questID, kind)
  for j = 1, #(cands or {}) do
    local st = cands[j].step
    if st.quest == questID and st.kind == kind then
      local copy = {}
      for k, v in pairs(st) do
        copy[k] = v
      end
      return copy, cands[j].index
    end
  end
  return nil
end

-- The candidate step to pin for the soonest running timer, or nil. The
-- copy is marked timed = true with timeLeft (seconds at capture).
function Planner.timedStep(cands, world, progress)
  local ids = Planner.timedQuestIds(world, progress)
  for i = 1, #ids do
    local id = ids[i]
    local want = world.onQuest[id].complete and "turnin" or "complete"
    local copy, index = pinCandidate(cands, id, want)
    if copy then
      copy.timed = true
      copy.timeLeft = world.questTimers[id]
      return copy, index
    end
  end
  return nil
end

-- 0.17.31: a finished escort's turn-in, pinned after any running timer
-- (it has no deadline, the timer does). Failed or skipped: never.
function Planner.escortTurninStep(cands, world, progress)
  if not world or not world.onQuest then
    return nil
  end
  local ids = {}
  for id, q in pairs(world.onQuest) do
    local skipped = progress and progress.skippedQuests and progress.skippedQuests[id]
    if q.complete and not q.failed and not skipped and Planner.isEscortInLog(world, id) then
      ids[#ids + 1] = id
    end
  end
  table.sort(ids)
  for i = 1, #ids do
    local copy, index = pinCandidate(cands, ids[i], "turnin")
    if copy then
      copy.escortTurnin = true
      return copy, index
    end
  end
  return nil
end

-- 0.13.0 vendor stops (Core/Vendor.lua): near the merchant a stop beats
-- far steps (50) and loses to every nearby quest step (all below 49);
-- farther away it only wins when nothing else is left.
Planner.VENDOR_NEAR_WEIGHT = 49
Planner.VENDOR_FAR_WEIGHT = 75

function Planner.nearbyWeight(step, yards, world)
  yards = yards or 4000
  if step and step.vendorStop then
    if yards <= Planner.NEAR_YARDS then
      return Planner.VENDOR_NEAR_WEIGHT + yards / 10000
    end
    return Planner.VENDOR_FAR_WEIGHT
  end
  if not step or not questWorkKind(step.kind) then
    return 50
  end
  if Planner.isDeferred(step, world) then
    return 95
  end
  -- 0.17.53: a deprioritized step (an elite solo, a dungeon or group
  -- quest, grey) sinks to 60 for every step kind. It runs before the kill
  -- branches below, whose 42 would otherwise let an elite objective lead.
  if Planner.shouldDeprioritize(step, world) or Planner.isGrey(step, world) then
    return 60
  end
  local band = Planner.levelBand(step, world)
  local combatDiff = Planner.levelDiff(step, world)
  if Planner.isKillObjective(step) and not Planner.isGrouped(world) and combatDiff >= 3 then
    return 42 + yards / 1000
  end
  if band == "orange" and Planner.isKillObjective(step) and not Planner.isGrouped(world) then
    return 42 + yards / 1000
  end
  if Planner.isCraftedHold(step, world) then
    return 70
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
  if step.singleSpawn then
    return 45 + yards / 1000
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

local function whyEntry(e, world)
  local st = e.step
  -- /tl why names the easiest objective mob when it is what holds a step.
  local mobLevel, mobNpc, mobWhy = Planner.mobFit(st, world)
  local mobName = mobNpc and ns._QD and ns._QD.N and ns._QD.N[mobNpc] and ns._QD.N[mobNpc][1] or nil
  return {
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
    later = Planner.isDeferred(st, world) and true or false,
    readyAt = Planner.isDeferred(st, world) and Planner.readyAtLevel(st, world) or nil,
    band = Planner.levelBand(st, world),
    mobLevel = mobWhy and mobLevel or nil,
    mobName = mobWhy and mobName or nil,
    elite = Planner.eliteNote(st, world),
  }
end

function Planner.buildWhyList(ranked, world, n)
  n = n or Planner.WHY_LIMIT
  local out = {}
  if not ranked then
    return out
  end
  local seen = {}
  for i = 1, math.min(n, #ranked) do
    local e = ranked[i]
    out[#out + 1] = whyEntry(e, world)
    seen[e.step.id] = true
  end
  -- Held far deliveries and over-level in-log work often score below the
  -- top 5; still show them in /tl why so the skip reason is visible.
  for i = 1, #ranked do
    local e = ranked[i]
    if e.step and not seen[e.step.id] and (e.held or Planner.isDeferred(e.step, world)) then
      out[#out + 1] = whyEntry(e, world)
      seen[e.step.id] = true
    end
  end
  return out
end

function Planner.formatLater(later)
  local lines = {}
  if not later or #later == 0 then
    return lines
  end
  for i = 1, #later do
    local s = later[i]
    local at = s.readyAt or Planner.readyAtLevel(s)
    local title = s.title or (ns.Util and ns.Util.stepTitle and ns.Util.stepTitle(s)) or tostring(s.quest or s.id)
    lines[#lines + 1] = "Later (" .. tostring(at) .. "): " .. title
  end
  return lines
end

function Planner.formatAvail(report)
  local lines = {}
  if not report then
    return { "No zone pickup report." }
  end
  local mapName = report.mapID and ns.QuestDB and ns.QuestDB.mapName and ns.QuestDB.mapName(report.mapID)
  lines[#lines + 1] = "avail (" .. (mapName or tostring(report.mapID or "?")) .. "):"
  local offered = report.offered or {}
  if #offered == 0 then
    lines[#lines + 1] = "  offered: (none)"
  else
    for i = 1, math.min(8, #offered) do
      local r = offered[i]
      local ql = r.qlevel and ("[" .. tostring(r.qlevel) .. "] ") or ""
      lines[#lines + 1] = string.format(
        "  offered: %s%s  %.0f yd%s",
        ql,
        r.title or ("#" .. tostring(r.quest)),
        r.yards or 0,
        r.elite and ("  (" .. r.elite .. ")") or ""
      )
    end
  end
  local excluded = report.excluded or {}
  if #excluded == 0 then
    lines[#lines + 1] = "  excluded: (none)"
  else
    for i = 1, math.min(16, #excluded) do
      local r = excluded[i]
      local ql = r.qlevel and ("[" .. tostring(r.qlevel) .. "] ") or ""
      lines[#lines + 1] = string.format(
        "  skipped: %s%s  %.0f yd  (%s)",
        ql,
        r.title or ("#" .. tostring(r.quest)),
        r.yards or 0,
        (r.reason or "?") .. (r.elite and (", " .. r.elite) or "")
      )
    end
    if #excluded > 16 then
      lines[#lines + 1] = "  … " .. tostring(#excluded - 16) .. " more"
    end
  end
  return lines
end

function Planner.availReport(world, result, progress)
  if not ns.QuestDB or not ns.QuestDB.zoneAcceptReport then
    return { offered = {}, excluded = {} }
  end
  local offered = {}
  if result then
    if result.current and result.current.kind == "accept" and result.current.quest then
      offered[result.current.quest] = true
    end
    if result.pickups then
      for i = 1, #result.pickups do
        local q = result.pickups[i].quest
        if q then
          offered[q] = true
        end
      end
    end
    if result.whyList then
      for i = 1, #result.whyList do
        local e = result.whyList[i]
        if e.kind == "accept" and e.quest and not e.later then
          offered[e.quest] = true
        end
      end
    end
  end
  local farErrands = {}
  for i = 1, #(result and result.farErrands or {}) do
    local e = result.farErrands[i]
    farErrands[e.step.quest] = Planner.errandDistance(e.yards)
  end
  return ns.QuestDB.zoneAcceptReport(world, {
    offered = offered,
    farErrands = farErrands,
    skippedQuests = progress and progress.skippedQuests,
  })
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
    if e.elite then
      flags[#flags + 1] = e.elite
    end
    if e.later then
      flags[#flags + 1] = "over-level, later@" .. tostring(e.readyAt or "?")
    end
    if e.mobLevel then
      flags[#flags + 1] = "easiest mob " .. tostring(e.mobLevel) .. (e.mobName and (" " .. e.mobName) or "")
    end
    if e.band and e.band ~= "yellow" and e.band ~= "green" then
      flags[#flags + 1] = e.band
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
    -- 0.16.7 sliced re-plan safe point: each row is up to n distance checks.
    ns.Util.maybeYield(ns.Util.YIELD_EVERY)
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
  local band = Planner.levelBand(step, world)
  local combatDiff = Planner.levelDiff(step, world)
  if band == "orange" then
    s = s - 12000
    if Planner.isKillObjective(step) and not Planner.isGrouped(world) then
      s = s - 18000
    end
  elseif band == "green" or band == "yellow" then
    s = s + 2400
  end
  if Planner.isKillObjective(step) and not Planner.isGrouped(world) and combatDiff >= 3 then
    s = s - 9000 * (combatDiff - 2)
  end
  -- Nearby *required* quest work always beats a far target. Optional steps
  -- used to get the same +80000, and a −90 optional penalty could not win
  -- against XP/min or a noisy distance. They only get a smaller "while
  -- you're here" bump inside 30 yd. Red/over-level work does not get this.
  if yards <= Planner.NEAR_YARDS and not grey and questWorkKind(kind) and band ~= "red" then
    if step.optional then
      if yards <= Planner.WHILE_HERE_YARDS then
        s = s + 25000
      end
    else
      s = s + 80000
    end
  end
  if Planner.holdFarTurnin(step, world, ctx.hubBusy, ctx.legCands) then
    s = s - 30000
  end

  local kindW = KIND_SCORE[kind] or 0
  if mode == "maxxp" then
    kindW = kindW * 0.45
  end
  s = s + kindW
  if (kind == "complete" or kind == "turnin" or kind == "use" or kind == "buy") and ns.Engine.questOn(world, step.quest) then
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
  local xpm = xp / math.max(travelT + Planner.objectiveSeconds(step, world), 10)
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
  return s + Planner.partyBonus(step, world, mapID, ctx)
end

-- 0.16.0 party-aware routing (Core/Party.lua): a small score bonus for a
-- step of a quest in your log and a synced member's log while that member
-- is in the step's zone. Score only: nearbyWeight, which compareRanked
-- sorts by first, is untouched, so the bonus reorders within a band and
-- never pulls you to another zone (Planner.score already returns early off
-- the focus zone). No turn-in is held for the party.
-- ctx.partyCache is one table per plan: the member list and each zone
-- lookup are worked out once, not once per candidate.
function Planner.partyBonus(step, world, mapID, ctx)
  local P = ns.Party
  if not P or not step or not step.quest or not questWorkKind(step.kind) or not P.routingOn() then
    return 0
  end
  local cache = ctx and ctx.partyCache or {}
  if not cache.list then
    cache.list = P.members(P.now())
    cache.zones = {}
  end
  local list = cache.list
  if #list == 0 then
    return 0
  end
  local function zoneOf(id)
    local z = cache.zones[id]
    if z == nil then
      z = Planner.zoneMapID(id) or false
      cache.zones[id] = z
    end
    return z or nil
  end
  return P.routeBonus(step.quest, zoneOf(mapID), world, list, zoneOf)
end

-- 0.17.35 town stops first. In Kharanos, "Flintfire's Shipment" (its
-- yeti cave is outside town, but the aimed cave edge was 59 yd off) sat
-- in the same nearby band (weight 10 + yd/1000) as the ready turn-in at
-- Ragnar and the airfield pickups, and won on distance. A town is the
-- nearest anchor the player stands near: an inn (centred on its
-- innkeeper, DB/InnkeepersGen.lua, radius TOWN_YARDS) or a quest hub
-- with no inn (Anvilmar, the Coldridge camps: see Planner.questHubs,
-- radius HUB_TOWN_YARDS). While you are in one, ready turn-ins and
-- required pickups within its radius rank ahead of any objective whose
-- area lies outside it; among town stops the order stays nearest first.
-- Timed and escort pins run later in Planner.plan and still win. Far
-- turn-ins are never town stops, so this never pulls you across the zone.
Planner.TOWN_YARDS = 250
-- A hub is smaller than an inn town: its givers stand within
-- HUB_MEMBER_YARDS of their centre, so its stops reach HUB_TOWN_YARDS.
Planner.HUB_TOWN_YARDS = 120
Planner.HUB_MEMBER_YARDS = 60
Planner.HUB_MIN_NPCS = 3
-- Hysteresis: you enter a town at its radius, and while the last pick
-- was one of its stops (progress.lastTownAnchor) it lasts out to radius
-- + TOWN_EXIT_PAD, so stepping across the line does not flip the weights.
Planner.TOWN_EXIT_PAD = 50
-- 0.17.57: the town core is radius - TOWN_CORE_MARGIN (200 yd for an
-- inn, 70 for a hub). Objective work puts a town behind you only once
-- you are past the core: the outer ring is where the kill areas begin
-- (Gregg's Duskwood spiders at 249 yd), while an area that reaches the
-- inn itself (Kharanos) is still "in town before starting work".
Planner.TOWN_CORE_MARGIN = 50
-- A town stop is also never more than this far from the player (no
-- 480 yd walk back across a big town).
Planner.TOWN_STOP_MAX_YARDS = 300
-- Town stops beyond WHILE_HERE (weights below 1) rank at 5 + yd/1000:
-- ahead of the nearby band (10), and an objective outside town is
-- pushed to at least OUT_OF_TOWN_WEIGHT, behind every town stop.
Planner.TOWN_STOP_WEIGHT = 5
Planner.OUT_OF_TOWN_WEIGHT = 10

-- Inn names per zone, sorted once (the innkeeper rows are read live, so
-- a spec that removes one still sees it gone).
local innNamesByZone, innNamesFor
local function innNames(zone)
  local keepers = ns.TravelDB and ns.TravelDB.innkeepers
  local inns = ns.TravelDB and ns.TravelDB.inns
  if not keepers or not inns or not zone then
    return {}
  end
  if innNamesFor ~= keepers then
    innNamesByZone, innNamesFor = {}, keepers
  end
  local list = innNamesByZone[zone]
  if not list then
    list = {}
    for name in pairs(keepers) do
      if inns[name] == zone then
        list[#list + 1] = name
      end
    end
    table.sort(list)
    innNamesByZone[zone] = list
  end
  return list
end

-- Yards between two percent points on one map.
local function mapYards(mapID, ax, ay, bx, by)
  local d = ns.Compat and ns.Compat.worldDistance and ns.Compat.worldDistance(mapID, ax, ay, mapID, bx, by)
  if d then
    return d
  end
  local pct = ns.Util.distance(ax, ay, bx, by)
  return pct and pct * 40 or 4000
end

-- Quest givers and enders per map: { [mapID] = { { npc, x, y, side } } },
-- read once from the quest DB. side is "Alliance" or "Horde" when every
-- quest the NPC starts or ends is for that side only, else nil.
local giversByMap, giversHeld, giversFor
local function questGivers()
  local QD = ns._QD
  local Q, N = QD and QD.Q, QD and QD.N
  if type(Q) ~= "table" or type(N) ~= "table" then
    return {}
  end
  if giversFor == Q then
    return giversByMap
  end
  local sides = {} -- npc -> "Alliance" / "Horde" / "both"
  local zoneSets = {} -- npc -> { [stored quest zone q[6]] = true }
  local function note(ids, side, zone)
    if type(ids) ~= "table" then
      return
    end
    for i = 1, #ids do
      local was = sides[ids[i]]
      if was == nil then
        sides[ids[i]] = side or "both"
      elseif was ~= side then
        sides[ids[i]] = "both"
      end
      if zone then
        local set = zoneSets[ids[i]] or {}
        zoneSets[ids[i]] = set
        set[zone] = true
      end
    end
  end
  for _, q in pairs(Q) do
    local side = ns.QuestDB.factionOf(q[4])
    note(q[9], side, q[6])
    note(q[12], side, q[6])
  end
  local ids = {}
  for npc in pairs(sides) do
    ids[#ids + 1] = npc
  end
  table.sort(ids)
  local byMap, held = {}, {}
  for i = 1, #ids do
    local npc = ids[i]
    local row = N[npc]
    local packed = row and row[2] -- spawn-read: whole-DB givers-per-map index, built once
    if type(packed) == "table" then
      local seen = {}
      local zones = {}
      for z in pairs(zoneSets[npc] or {}) do
        zones[#zones + 1] = z
      end
      table.sort(zones)
      local side = sides[npc]
      side = side ~= "both" and side or nil
      for j = 1, #packed do
        local pts = packed[j][2]
        local x = type(pts) == "table" and pts[1] and pts[1][1]
        local y = type(pts) == "table" and pts[1] and pts[1][2]
        if x and y then
          -- 0.17.55 (review): a whole-DB index, so the client is not asked
          -- here. A spawn on a stored zone of one of the NPC's quests files
          -- there; else its own map, and a point several rectangles hold
          -- is settled when its map is read (Planner.giversOn).
          local ui, rx, ry = ns.QuestDB.indexPoint(packed[j][1], x, y, zones)
          if ui then
            if not seen[ui] then
              seen[ui] = true
              local list = byMap[ui] or {}
              byMap[ui] = list
              list[#list + 1] = { npc = npc, x = rx or x, y = ry or y, side = side }
            end
          elseif rx then
            for m in pairs(rx.holders) do
              local list = held[m] or {}
              held[m] = list
              list[#list + 1] = { npc = npc, rec = rx, side = side }
            end
          end
        end
      end
    end
  end
  giversByMap, giversHeld, giversFor = byMap, held, Q
  return byMap
end

-- Quest givers and enders standing on one map: the firm entries of
-- questGivers plus the overlapping-rectangle spawns the client (or, with
-- no answer, the smallest rectangle) settles onto this map.
function Planner.giversOn(mapID)
  local byMap = questGivers()
  local firm = byMap[mapID] or {}
  local held = giversHeld and giversHeld[mapID]
  if not held then
    return firm
  end
  local out, seen = {}, {}
  for i = 1, #firm do
    out[#out + 1] = firm[i]
    seen[firm[i].npc] = true
  end
  for i = 1, #held do
    local h = held[i]
    if not seen[h.npc] then
      local ui, x, y = ns.QuestDB.settleIndexed(h.rec)
      if ui == mapID then
        seen[h.npc] = true
        out[#out + 1] = { npc = h.npc, x = x, y = y, side = h.side }
      end
    end
  end
  return out
end

-- Quest hubs on one map, built once per map and cached: clusters of at
-- least HUB_MIN_NPCS distinct quest givers or enders that all stand
-- within HUB_MEMBER_YARDS of the cluster centre (the anchor). A hub
-- inside an inn town is left to the inn. side is set only when every
-- member serves that side alone.
local hubsByMap, hubsFor = {}, nil

-- One map point as plain yard coordinates, so the hub build compares
-- squared distances in arithmetic with no API call per pair. Same source
-- order as mapYards: world position, then the map's size, then percent.
local function yardPoint(mapID, x, y)
  local C = ns.Compat
  if C and C.worldPosFromMap then
    local _, wx, wy = C.worldPosFromMap(mapID, x, y)
    if wx and wy then
      return wx, wy
    end
  end
  local w, h
  if C and C.mapWorldSize then
    w, h = C.mapWorldSize(mapID)
  end
  local px, py = ns.Util.toPercent(x, y)
  if px then
    if w and h then
      return px / 100 * w, py / 100 * h
    end
    return px * 40, py * 40
  end
  return nil, nil
end

function Planner.questHubs(mapID)
  if not mapID then
    return {}
  end
  local Q = ns._QD and ns._QD.Q
  if hubsFor ~= nil and hubsFor == Q and hubsByMap[mapID] then
    return hubsByMap[mapID]
  end
  -- 0.17.35: not built yet. In combat, skip hubs for this plan (inns still
  -- work) and build them on the next plan out of combat.
  if ns.Compat and (ns.Compat.inCombat() or ns.Compat.inCombatLockdown()) then
    return {}
  end
  local pts = Planner.giversOn(mapID)
  if hubsFor ~= giversFor or hubsFor == nil then
    hubsByMap, hubsFor = {}, giversFor
  end
  local R = Planner.HUB_MEMBER_YARDS
  local R2 = R * R
  local cell = math.max(R, 1)
  -- Plain yard coordinates once per point, then a grid of R-sized cells:
  -- a neighbour within R is always in the same or an adjacent cell.
  local px, py, grid = {}, {}, {}
  local function cellOf(wx, wy)
    return math.floor(wx / cell), math.floor(wy / cell)
  end
  for i = 1, #pts do
    local wx, wy = yardPoint(mapID, pts[i].x, pts[i].y)
    if wx then
      px[i], py[i] = wx, wy
      local cx, cy = cellOf(wx, wy)
      local key = cx .. ":" .. cy
      local bucket = grid[key]
      if not bucket then
        bucket = {}
        grid[key] = bucket
      end
      bucket[#bucket + 1] = i
    end
  end
  -- Point indexes within R yards of (wx, wy), in index order, leaving out
  -- the ones already in a hub when skipUsed is set.
  local used, hubs = {}, {}
  local function near(wx, wy, skipUsed)
    local found = {}
    local cx, cy = cellOf(wx, wy)
    for gx = cx - 1, cx + 1 do
      for gy = cy - 1, cy + 1 do
        local bucket = grid[gx .. ":" .. gy]
        if bucket then
          for k = 1, #bucket do
            local j = bucket[k]
            if not (skipUsed and used[j]) then
              local dx, dy = px[j] - wx, py[j] - wy
              if dx * dx + dy * dy <= R2 then
                found[#found + 1] = j
              end
            end
          end
        end
      end
    end
    table.sort(found)
    return found
  end
  -- Seeds with the most neighbours go first.
  local count = {}
  for i = 1, #pts do
    count[i] = px[i] and #near(px[i], py[i], false) or 0
  end
  local order = {}
  for i = 1, #pts do
    order[i] = i
  end
  table.sort(order, function(a, b)
    if count[a] ~= count[b] then
      return count[a] > count[b]
    end
    return pts[a].npc < pts[b].npc
  end)
  local function gather(cx, cy)
    local wx, wy = yardPoint(mapID, cx, cy)
    if not wx then
      return {}
    end
    return near(wx, wy, true)
  end
  local function centre(members)
    local sx, sy = 0, 0
    for _, j in ipairs(members) do
      sx, sy = sx + pts[j].x, sy + pts[j].y
    end
    return sx / #members, sy / #members
  end
  for _, i in ipairs(order) do
    if not used[i] and count[i] >= Planner.HUB_MIN_NPCS then
      local members = gather(pts[i].x, pts[i].y)
      if #members >= Planner.HUB_MIN_NPCS then
        local cx, cy = centre(members)
        members = gather(cx, cy)
        if #members >= Planner.HUB_MIN_NPCS then
          cx, cy = centre(members)
          local side = pts[members[1]].side
          local npcs = {}
          for _, j in ipairs(members) do
            used[j] = true
            npcs[#npcs + 1] = pts[j].npc
            if pts[j].side ~= side then
              side = nil
            end
          end
          hubs[#hubs + 1] = { x = cx, y = cy, side = side, npcs = npcs }
        end
      end
    end
  end
  -- An inn town already covers a hub around its innkeeper.
  local keepers = ns.TravelDB and ns.TravelDB.innkeepers or {}
  local out = {}
  for _, hub in ipairs(hubs) do
    local nearInn = false
    for _, name in ipairs(innNames(mapID)) do
      local k = keepers[name]
      if k and mapYards(mapID, hub.x, hub.y, k[2], k[3]) <= Planner.TOWN_YARDS then
        nearInn = true
        break
      end
    end
    if not nearInn then
      out[#out + 1] = hub
    end
  end
  hubsByMap[mapID] = out
  return out
end

-- Specs that swap ns._QD, the innkeeper table or HUB_* call this.
function Planner.resetTownCaches()
  innNamesByZone, innNamesFor = nil, nil
  giversByMap, giversHeld, giversFor = nil, nil, nil
  hubsByMap, hubsFor = {}, nil
end

-- The town you are standing in: { key, name, where, radius } or nil.
-- name is nil for a hub (the label then says "nearby"). stickyKey is the
-- anchor of the last pick (progress.lastTownAnchor): that town lasts out
-- to its radius + TOWN_EXIT_PAD.
function Planner.currentTown(world, zone, stickyKey)
  if not world or not world.x or not zone then
    return nil
  end
  local here = Planner.zoneMapID(world.mapID) or world.mapID
  if here ~= zone then
    return nil
  end
  local best, bestYards
  local function consider(town)
    local d = Planner.stepYards({ where = town.where }, world)
    local limit = town.radius + (town.key == stickyKey and Planner.TOWN_EXIT_PAD or 0)
    if d <= limit and (not bestYards or d < bestYards) then
      best, bestYards = town, d
    end
  end
  local keepers = ns.TravelDB and ns.TravelDB.innkeepers
  if keepers then
    for _, name in ipairs(innNames(zone)) do
      local k = keepers[name]
      if k and (not ns.Travel or not ns.Travel.innSideOk or ns.Travel.innSideOk(k, world.faction)) then
        consider({
          key = "inn:" .. name,
          name = name,
          radius = Planner.TOWN_YARDS,
          where = { mapID = zone, x = k[2], y = k[3], map = name, npc = k[1] },
        })
      end
    end
  end
  for i, hub in ipairs(Planner.questHubs(zone)) do
    -- A hub serves both sides unless every giver there is one side's.
    if not hub.side or not world.faction or hub.side == world.faction then
      consider({
        key = "hub:" .. zone .. ":" .. i,
        radius = Planner.HUB_TOWN_YARDS,
        where = { mapID = zone, x = hub.x, y = hub.y },
      })
    end
  end
  return best
end

local function townYards(town, mapID, x, y)
  return Planner.stepYards({ where = { mapID = mapID, x = x, y = y } }, town.where, town.where)
end

local function townRadius(town)
  return town.radius or Planner.TOWN_YARDS
end

-- A ready turn-in or required pickup whose NPC stands in the town and
-- within TOWN_STOP_MAX_YARDS of you. Grey, over-level, elite (solo) and
-- unverified steps keep their own weight.
function Planner.isTownStop(step, world, town)
  if not town or town.behind or not step or step.optional or step.vendorStop then
    return false
  end
  if step.kind ~= "turnin" and step.kind ~= "accept" then
    return false
  end
  local w = step.where
  if not w or not w.x then
    return false
  end
  if Planner.isDeferred(step, world) or Planner.isGrey(step, world) or Planner.isLowConfidence(step, world)
    or Planner.shouldDeprioritize(step, world) then
    return false
  end
  if townYards(town, w.mapID or town.where.mapID, w.x, w.y) > townRadius(town) then
    return false
  end
  return Planner.stepYards(step, world) <= Planner.TOWN_STOP_MAX_YARDS
end

-- An objective (complete / use) whose every area, or its target when it
-- has no area, lies outside the town. The aimed edge is not the test:
-- the Grizzled Den edge sits near Kharanos while the yetis do not.
function Planner.isOutOfTownObjective(step, town)
  if not town or not step or (step.kind ~= "complete" and step.kind ~= "use") then
    return false
  end
  local radius = townRadius(town)
  local area = step.area
  if type(area) == "table" and #area > 0 then
    for i = 1, #area do
      local c = area[i]
      local ui, x, y = c.mapID or c.ui or c[1], c.x or c[2], c.y or c[3]
      if x and y and townYards(town, ui or town.where.mapID, x, y) <= radius then
        return false
      end
    end
    return true
  end
  local w = step.where
  if not w or not w.x then
    return false
  end
  return townYards(town, w.mapID or town.where.mapID, w.x, w.y) > radius
end

-- 0.17.57: you stand in the town core, within radius - TOWN_CORE_MARGIN
-- of its centre (no position counts as in the core: nothing changes).
function Planner.inTownCore(town, world)
  if not town or not world or not world.x then
    return true
  end
  local core = townRadius(town) - Planner.TOWN_CORE_MARGIN
  return Planner.stepYards({ where = town.where }, world) <= core
end

-- 0.17.57: you stand inside the area of a required objective in ranked
-- (the "In area" state). Optional, deferred, grey, unverified and
-- deprioritized objectives do not count.
function Planner.inObjectiveArea(ranked, world)
  if not ranked or not world or not world.x or not ns.Areas or not ns.Areas.inArea then
    return false
  end
  local here = Planner.zoneMapID(world.mapID) or world.mapID
  for i = 1, #ranked do
    local st = ranked[i].step
    -- The cheap area test runs before the heavier step filters.
    if st and (st.kind == "complete" or st.kind == "use") and not st.optional
      and type(st.area) == "table" and #st.area > 0
      and ns.Areas.inArea(st.area, world.x, world.y, here)
      and not Planner.isDeferred(st, world) and not Planner.isGrey(st, world)
      and not Planner.isLowConfidence(st, world) and not Planner.shouldDeprioritize(st, world) then
      return true
    end
  end
  return false
end

-- Kill, loot and object counts per quest in the log, for "objective
-- progress since the town stops led". Talk and event objectives are left
-- out: those are done in town.
local function objectiveCounts(world)
  local counts = {}
  for questID, q in pairs(world and world.onQuest or {}) do
    local sum = 0
    local objs = q.objectives or {}
    -- An untyped objective counts when it pairs by name with a DB item
    -- (Targeting.itemObjectives; A Noble Brew); asked only when needed.
    local pair
    for i, o in ipairs(objs) do
      local counted = o.type == "item" or o.type == "monster" or o.type == "object"
      if not counted and o.type == nil and o.numFulfilled then
        if not pair then
          local row = ns.QuestDB and ns.QuestDB.row and ns.QuestDB.row(questID)
          pair = ns.Targeting and ns.Targeting.itemObjectives and ns.Targeting.itemObjectives(objs, row) or {}
        end
        counted = pair[i] ~= nil
      end
      if counted and o.numFulfilled then
        sum = sum + o.numFulfilled
      end
    end
    counts[questID] = sum
  end
  return counts
end

-- 0.17.57: town stops lead only until you are out working. Gregg stood
-- among the Duskwood spiders 249 yd from the Darkshire innkeeper, inside
-- the town radius, and was sent back for a pickup. Once you stand in an
-- objective's area, or a kill or loot count has risen since the last
-- plan in which the town stops led, the town is "behind you"
-- (progress.townBehind = its key) and its stops keep their own weight
-- until you leave it (radius + TOWN_EXIT_PAD) and come back. Only the
-- stops lose their lead: objectives outside the town still rank after
-- objectives inside it, as before.
-- Both signals count only once you have left the town core (see
-- TOWN_CORE_MARGIN): an objective circle that reaches the inn, or a
-- count that rises in town (a bought quest item, a party member's kill
-- credit, a rat killed by the inn), leaves the town stops leading.
-- zone is the planning zone: with no position, or a position in another
-- zone (loading screen, instance), the mark is kept, not cleared.
-- Returns the town for the town rule, marked behind = true when behind.
function Planner.townAfterWork(town, ranked, world, progress, zone)
  if not progress then
    return town
  end
  if not town then
    local here = world and world.x and (Planner.zoneMapID(world.mapID) or world.mapID)
    if here and here == zone then
      -- A known position in the zone, past radius + pad of the town.
      progress.townBehind, progress.townCounts = nil, nil
    end
    return nil
  end
  local inCore = Planner.inTownCore(town, world)
  local behind = progress.townBehind == town.key
  local counts
  if not behind and not inCore then
    behind = Planner.inObjectiveArea(ranked, world)
    counts = objectiveCounts(world)
    local base = progress.townCounts
    if not behind and base and base.key == town.key then
      for questID, n in pairs(counts) do
        local before = base.counts[questID]
        if before and n > before then
          behind = true
          break
        end
      end
    end
  end
  if behind then
    progress.townBehind, progress.townCounts = town.key, nil
    -- currentTown builds a fresh table each call, so it is marked in place.
    town.behind = true
    return town
  end
  progress.townBehind = nil
  -- The baseline is taken only outside the core: a rise in town is not work.
  progress.townCounts = counts and { key = town.key, counts = counts } or nil
  return town
end

-- The rank weight after the town rule; unchanged outside a town.
function Planner.townWeight(e, world, town)
  local weight = e.weight or 50
  if not town then
    return weight
  end
  if Planner.isTownStop(e.step, world, town) then
    return math.min(weight, Planner.TOWN_STOP_WEIGHT + (e.yards or 0) / 1000)
  end
  if weight < Planner.OUT_OF_TOWN_WEIGHT and Planner.isOutOfTownObjective(e.step, town) then
    return Planner.OUT_OF_TOWN_WEIGHT + (e.yards or 0) / 1000
  end
  return weight
end

local function describePick(current, meta, ranked, world, town)
  if not current then
    return nil
  end
  if Planner.hearthHelps(world, current) then
    return "Hearth to " .. (current.where.map or "your bind") .. " (faster than running)"
  end
  if town and Planner.isTownStop(current, world, town) then
    local n = 0
    for i = 1, #ranked do
      if Planner.isTownStop(ranked[i].step, world, town) then
        n = n + 1
      end
    end
    if n > 1 then
      return "Town stops first (" .. n .. (town.name and (" in " .. town.name) or " nearby") .. ")"
    end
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

local function skippedOverLevelWhy(ranked, world, current)
  if not ranked then
    return nil
  end
  local bits = {}
  local seen = {}
  for i = 1, #ranked do
    local st = ranked[i].step
    local q = st and st.quest
    if q and not seen[q] and Planner.isDeferred(st, world) and (not current or st.id ~= current.id) then
      seen[q] = true
      local at = Planner.readyAtLevel(st, world)
      local title = st.title or tostring(q)
      bits[#bits + 1] = title .. " (over-level, Later " .. tostring(at) .. ")"
      if #bits >= 3 then
        break
      end
    end
  end
  if #bits == 0 then
    return nil
  end
  return "Skipped " .. table.concat(bits, "; ")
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

-- Walk C_Map parents until we hit a known outdoor zone (Theramore keep → 1445).
function Planner.zoneMapID(mapID)
  if not mapID then
    return nil
  end
  local names = ns._QD and ns._QD.mapName
  if names and names[mapID] then
    return mapID
  end
  local guard = 0
  local id = mapID
  while id and guard < 8 do
    guard = guard + 1
    if names and names[id] then
      return id
    end
    local parent = ns.Compat.mapParentID(id)
    if not parent or parent == id then
      break
    end
    id = parent
  end
  return mapID
end

-- Skipped zones (/tl skipzone, TrueLevelCharDB.skippedZones): the player
-- took a whole zone off the route until they put it back. One predicate,
-- Planner.skippedZoneOf, is asked by every place that offers route work.
-- Travelling through a skipped zone (flights, roads, boats) is not work and
-- is never asked about.

-- The zone a map belongs to when it is one the player can skip, or nil.
function Planner.knownZone(mapID)
  local z = Planner.zoneMapID(mapID)
  local names = ns._QD and ns._QD.mapName
  return z and names and names[z] and z or nil
end

function Planner.zoneName(zone)
  return (ns.QuestDB and ns.QuestDB.mapName(zone)) or (ns.Compat and ns.Compat.mapName(zone))
    or ("map " .. tostring(zone))
end

-- The skipped zone this map lies in, or nil. Subzone maps walk C_Map
-- parents, so the answer is kept per map for one resolve.
function Planner.zoneIsSkipped(mapID)
  local zones = ns.Progress.skippedZones()
  if not mapID or next(zones) == nil then
    return nil
  end
  local memo = ns.Util.memo("skipZoneMap")
  local z = memo and memo[mapID]
  if not z then
    z = Planner.zoneMapID(mapID) or mapID
    if memo then
      memo[mapID] = z
    end
  end
  return zones[z] and z or nil
end

-- The skipped zone a pickup belongs to: the giver's (`where`), else the one
-- its objective is known to be in. An unknown objective skips nothing.
function Planner.pickupZoneSkipped(questID, where, world)
  local z = Planner.zoneIsSkipped(where and where.mapID)
  if z or not questID or not ns.QuestDB or next(ns.Progress.skippedZones()) == nil then
    return z
  end
  local memo = ns.Util.memo("skipZoneObjective")
  local map = memo and memo[questID]
  if map == nil then
    local obj = ns.QuestDB.objectiveWhere(questID, world)
    map = obj and obj.mapID or false
    if memo then
      memo[questID] = map
    end
  end
  return Planner.zoneIsSkipped(map or nil)
end

-- The skipped zone that takes this step off the route, or nil. Kept anyway:
-- the NPC in front of you, a quest with a running timer and an escort in
-- progress.
function Planner.skippedZoneOf(step, world)
  if not step or next(ns.Progress.skippedZones()) == nil then
    return nil
  end
  local z
  if step.kind == "accept" then
    z = Planner.pickupZoneSkipped(step.quest, step.where, world)
  else
    z = Planner.zoneIsSkipped(stepMap(step))
  end
  if not z or Planner.timerRunning(world, step.quest)
    or (step.quest and Planner.escortObjective(world, step.quest))
    or Planner.matchesLiveNpc(step, world) then
    return nil
  end
  return z
end

-- What the skipped zones took off the route: a list of
-- { mapID, name, quests }, one per zone, for /tl why and the empty window.
function Planner.noteZoneSkip(list, zone, step)
  local e
  for i = 1, #list do
    if list[i].mapID == zone then
      e = list[i]
    end
  end
  if not e then
    e = { mapID = zone, name = Planner.zoneName(zone), quests = 0, seen = {} }
    list[#list + 1] = e
  end
  if step.quest and not e.seen[step.quest] then
    e.seen[step.quest] = true
    e.quests = e.quests + 1
  end
end

-- Takes every step of a skipped zone off the route. Filters `cands` in
-- place and returns the list above.
function Planner.dropSkippedZones(cands, world)
  local list = {}
  if next(ns.Progress.skippedZones()) == nil then
    return list
  end
  local n = #cands
  local kept = 0
  for i = 1, n do
    ns.Util.maybeYield()
    local e = cands[i]
    local zone = Planner.skippedZoneOf(e.step, world)
    if zone then
      Planner.noteZoneSkip(list, zone, e.step)
    else
      kept = kept + 1
      cands[kept] = e
    end
  end
  for i = n, kept + 1, -1 do
    cands[i] = nil
  end
  return list
end

-- /tl why: "Zone skipped: Arathi Highlands (5 quests)", or nil.
function Planner.zoneSkipWhy(list)
  local bits = {}
  for i = 1, #(list or {}) do
    local e = list[i]
    bits[i] = e.name .. (e.quests > 0 and (" (" .. e.quests .. (e.quests == 1 and " quest)" or " quests)")) or "")
  end
  if #bits == 0 then
    return nil
  end
  table.sort(bits)
  return "Zone skipped: " .. table.concat(bits, ", ")
end

-- Letters only and no leading "The", so "barrens" and "ungoro" both work.
local function zoneKey(name)
  return (tostring(name):lower():gsub("^%s*the%s+", ""):gsub("[^%a]", ""))
end

-- The zone a typed name means: the whole name, else a prefix only one zone
-- has. `only` (optional, a set of zone ids) limits the search. Returns the
-- zone, or nil and the sorted names of the zones that fit.
function Planner.findZone(text, only)
  local want = zoneKey(text)
  local hits, fits = {}, {}
  if want == "" then
    return nil, fits
  end
  for zone, name in pairs(ns._QD and ns._QD.mapName or {}) do
    if not only or only[zone] then
      local key = zoneKey(name)
      if key == want then
        return zone, { name }
      end
      if key:sub(1, #want) == want then
        hits[#hits + 1] = zone
        fits[#fits + 1] = name
      end
    end
  end
  table.sort(fits)
  return #hits == 1 and hits[1] or nil, fits
end

-- Ready turn-ins, vendor buys, and on-level completes in this zone. These
-- must beat cross-zone travel; optional unverified pickups do not qualify.
-- 0.17.54: a solo elite (Planner.isSoloElite) is not stay-work unless
-- eliteOk (Planner.eliteLastResort: no zone has any other work), so it
-- cannot hold the zone focus while on-level work waits elsewhere.
local function zoneHasStayWork(cands, world, eliteOk)
  if not cands then
    return false
  end
  for i = 1, #cands do
    local st = cands[i].step or cands[i]
    local kind = st.kind
    if kind == "turnin" and not Planner.isGrey(st, world) then
      return true
    end
    if kind == "buy" then
      return true
    end
    if (kind == "complete" or kind == "use")
      and not Planner.isDeferred(st, world)
      and not Planner.isGrey(st, world)
      and not Planner.isCraftedHold(st, world)
      and not st.locationUnverified
      and (eliteOk or not Planner.isSoloElite(st, world)) then
      return true
    end
  end
  return false
end

local function zoneHasQuestWork(cands, world, requireFit, eliteOk)
  if not cands then
    return false
  end
  if requireFit and zoneHasStayWork(cands, world, eliteOk) then
    return true
  end
  for i = 1, #cands do
    local step = cands[i].step
    if questWorkKind(step.kind) then
      if not requireFit then
        return true
      end
      if not Planner.isDeferred(step, world) and not Planner.isGrey(step, world)
        and (eliteOk or not Planner.isSoloElite(step, world)) then
        return true
      end
    end
  end
  return false
end

-- 0.17.54: true when no zone has fit work other than solo elites, so the
-- elite is the last resort and may hold a zone again. Computed once per
-- plan and passed to the zone checks as eliteOk.
function Planner.eliteLastResort(world, byMap)
  for _, cands in pairs(byMap or {}) do
    if zoneHasQuestWork(cands, world, true, false) then
      return false
    end
  end
  return true
end

-- A low-priority reminder (Train, Set-hearth) may replace `current` only
-- when the pick it would hide is in the player's own zone (or there is no
-- pick); a pick in another zone keeps its fly/hearth leg and the reminder
-- rides along as a window line.
local function reminderMayReplace(world, current)
  if not current then
    return true
  end
  -- 0.17.31: a pinned step (escort in progress or done, running quest
  -- timer) is never hidden behind a reminder.
  if current.escort or current.timed or current.escortTurnin then
    return false
  end
  local dest = current.where and current.where.mapID
  if not dest then
    return true
  end
  local here = Planner.zoneMapID(world.mapID) or world.mapID
  local there = Planner.zoneMapID(dest) or dest
  return here == nil or there == here
end

local function zoneHasAny(cands)
  return cands and #cands > 0
end

-- 0.17.49: a zone whose only quest work is turn-ins.
local function onlyTurnins(cands, world, eliteOk)
  local any = false
  for i = 1, #(cands or {}) do
    local st = cands[i].step
    if st.kind == "turnin" then
      any = true
    elseif questWorkKind(st.kind) and not Planner.isDeferred(st, world) and not Planner.isGrey(st, world)
      and (eliteOk or not Planner.isSoloElite(st, world)) then
      return false
    end
  end
  return any
end

-- 0.17.49: true when a zone on the player's continent (here or elsewhere,
-- before or after here on the backbone) has work the route would do.
function Planner.continentHasWork(world, byMap, eliteOk)
  if eliteOk == nil then
    eliteOk = Planner.eliteLastResort(world, byMap)
  end
  local here = world and (Planner.zoneMapID(world.mapID) or world.mapID)
  if not here or not ns.Util.continentOf(here) then
    return false
  end
  for mapID, cands in pairs(byMap) do
    if not ns.Util.crossContinent(here, mapID) and ns.Util.continentOf(mapID)
      and zoneHasQuestWork(cands, world, true, eliteOk) then
      return true
    end
  end
  return false
end

-- 0.17.49: a zone on another continent whose only work is turn-ins never
-- takes the focus while this continent still has work (Gregg's level 17
-- dwarf in Redridge was sent on the Menethil boat to turn in "... and
-- that note you found" ahead of Price of Shoes in Elwynn). With nothing
-- left here it may lead; a far zone with pickups or objectives (a real
-- leg of the route) is not held, and its turn-ins ride along.
function Planner.holdFarContinent(world, mapID, cands, sameWork, eliteOk)
  local here = world and (Planner.zoneMapID(world.mapID) or world.mapID)
  return sameWork and ns.Util.crossContinent(here, mapID) and onlyTurnins(cands, world, eliteOk) or false
end

-- True when this zone holds a log quest whose work is more than a ready
-- turn-in: an objective the player can do now, or a class quest.
local function hasLogObjective(cands, world, eliteOk)
  for i = 1, #(cands or {}) do
    local st = cands[i].step
    if st.quest and questWorkKind(st.kind) and ns.Engine.questOn(world, st.quest)
      and (Planner.isClassStep(st) or (st.kind ~= "turnin"
        and not Planner.isDeferred(st, world) and not Planner.isGrey(st, world)
        and (eliteOk or not Planner.isSoloElite(st, world)))) then
      return true
    end
  end
  return false
end

-- eliteOk: Planner.eliteLastResort, computed here when the caller does
-- not pass it. Solo, a zone whose only work is elite does not hold the
-- focus while any zone has other work. turninsHeld: Planner.loneTurnins
-- left at least one turn-in out of byMap.
function Planner.pickFocus(world, byMap, backbone, eliteOk, turninsHeld)
  if eliteOk == nil then
    eliteOk = Planner.eliteLastResort(world, byMap)
  end
  local here = Planner.zoneMapID(world and world.mapID) or (world and world.mapID)
  if here and zoneHasQuestWork(byMap[here], world, true, eliteOk) then
    return here, "here"
  end

  local hereIdx = Planner.standIndex(backbone, here)
  local sameWork = Planner.continentHasWork(world, byMap, eliteOk)
  local function held(mapID)
    return Planner.holdFarContinent(world, mapID, byMap[mapID], sameWork, eliteOk)
  end

  -- Zones that already have a quest in the log, at or after the current
  -- backbone index (so Arathi leftovers do not yank you backward).
  -- sameMap: the earliest log zone on this continent at any index, the
  -- pick when the only log zone ahead is a held far turn-in.
  local bestMap, bestIdx, sameMap, sameIdx, skippedFar
  -- farMap: the earliest zone on another continent whose only log claim is
  -- ready turn-ins (Reclaimers' Business in Desolace, 1453), pickups there
  -- or not. legMap: the earliest log zone on this continent, at any index,
  -- with work besides ready turn-ins (Hemet Nesingwary in Stranglethorn).
  local farMap, farIdx, legMap, legIdx, farTurnins
  local farRule = Planner.settingsMode() ~= "complete"
  for mapID, cands in pairs(byMap) do
    if held(mapID) then
      skippedFar = true
    elseif zoneHasQuestWork(cands, world, true, eliteOk) then
      -- 0.17.66: a log quest's place on the route is the later of its
      -- step's zone and its quest zone (DB row field 6). The Stalvan chain
      -- is Duskwood work that ends at Innkeeper Farley in Goldshire; it is
      -- not an Elwynn leftover, so Darkshire does not skip it for Wetlands.
      local hasLog, ahead = false, nil
      local zoneIdx = Planner.backboneIndex(backbone, mapID) or 1000
      for i = 1, #cands do
        local q = cands[i].step.quest
        if q and ns.Engine.questOn(world, q) then
          hasLog = true
          local row = ns.QuestDB and ns.QuestDB.row and ns.QuestDB.row(q)
          local home = row and Planner.backboneIndex(backbone, row[6])
          local place = home and math.max(zoneIdx, home) or zoneIdx
          if (not hereIdx or place >= hereIdx) and (not ahead or place < ahead) then
            ahead = place
          end
        end
      end
      if hasLog then
        local idx = ahead or zoneIdx
        local far = farRule and ns.Util.crossContinent(here, mapID)
          and not hasLogObjective(cands, world, eliteOk)
        if far then
          farTurnins = true
          if (not hereIdx or idx >= hereIdx)
            and (not farIdx or idx < farIdx or (idx == farIdx and mapID < farMap)) then
            farIdx, farMap = idx, mapID
          end
        elseif not hereIdx or idx >= hereIdx then
          -- Equal places (two zones holding one zone's chain) break on mapID,
          -- so the pick does not depend on table order.
          if not bestIdx or idx < bestIdx or (idx == bestIdx and mapID < bestMap) then
            bestIdx = idx
            bestMap = mapID
          end
        end
        if not ns.Util.crossContinent(world and world.mapID, mapID)
          and (not sameIdx or idx < sameIdx or (idx == sameIdx and mapID < sameMap)) then
          sameIdx = idx
          sameMap = mapID
        end
        if not ns.Util.crossContinent(here, mapID) and not onlyTurnins(cands, world, eliteOk)
          and (not legIdx or idx < legIdx or (idx == legIdx and mapID < legMap)) then
          legIdx, legMap = idx, mapID
        end
      end
    end
  end
  if farRule and legMap and (farTurnins or skippedFar or turninsHeld) then
    -- A far turn-in was passed over for work here: the leg you already hold
    -- a quest for is that work, before pickups in zones you have none in.
    return bestMap or legMap, "log-zone"
  end
  if farMap and (not bestIdx or farIdx < bestIdx or (farIdx == bestIdx and farMap < bestMap)) then
    bestMap = farMap
  end
  if bestMap then
    return bestMap, "log-zone"
  end

  local startAt = hereIdx or 1
  for i = startAt, #backbone do
    if not held(backbone[i]) and zoneHasQuestWork(byMap[backbone[i]], world, true, eliteOk) then
      return backbone[i], "backbone"
    end
  end
  if skippedFar and sameMap then
    return sameMap, "log-zone"
  end
  for i = 1, #backbone do
    if not held(backbone[i]) and zoneHasAny(byMap[backbone[i]]) then
      return backbone[i], "backbone-travel"
    end
  end

  -- Only earlier-zone leftovers remain.
  local leftover, leftoverIdx
  for mapID, cands in pairs(byMap) do
    if held(mapID) then
      -- 0.17.49: a far turn-in waits while this continent has work
    elseif zoneHasQuestWork(cands, world, true, eliteOk) or zoneHasQuestWork(cands, world, false) then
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
  if guide.id ~= prereqWaitsGuide then
    -- Another guide: its waits (keyed by step id) say nothing about this one.
    Planner.resetPrereqWaits(guide.id)
  end
  for i = 1, #guide.steps do
    ns.Util.maybeYield() -- 0.16.7 sliced re-plan safe point
    local step = guide.steps[i]
    local ok, why
    if reasons and reasons[i] then
      why = reasons[i]
      ok = not (type(why) == "string" and why:sub(1, 5) == "need-")
    else
      ok, why = ns.Engine.stepSatisfied(step, world, progress, guide)
    end
    if not ok and Planner.isActionable(step, world, why, progress) then
      list[#list + 1] = { step = step, index = i, why = why }
    elseif ok and (why == "later-progress" or why == "optional-deferred" or why == "grey") and step.kind == "accept" then
      -- Linear skip says you already moved on (or the quest is grey), but a
      -- zone planner should still see those pickups: Balanced/Max XP
      -- deprioritize them, Complete everything still offers them.
      if Planner.isActionable(step, world, "need-accept", progress) then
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

function Planner.mergeDB(cands, world, guide, progress)
  if not ns.QuestDB or not ns.QuestDB.ready() or not world then
    return
  end
  -- Tiny unit-test guides must stay linear/zone-scored on their own steps.
  if isProductGuide(guide) then
    local extra = ns.QuestDB.candidates(world)
    local index = 200000
    for i = 1, #extra do
      ns.Util.maybeYield()
      local step = extra[i]
      if not hasQuestKind(cands, step.quest, step.kind) then
        -- Curated files keep control of maps they already cover. Fill from the
        -- DB on synthetic guides, uncovered maps (TN / 10-30), and in-log work
        -- the file never mentioned.
        local allow = true
        if progress and progress.skippedQuests and step.quest and progress.skippedQuests[step.quest] then
          allow = false
        elseif step.kind == "accept" and not (guide and guide.synthetic) then
          local itemStart = ns.QuestDB.lootStart and ns.QuestDB.lootStart(step.quest)
          if itemStart then
            -- Optional loot hints, even on maps the file already covers.
            allow = true
          else
            -- Curated files used to block every extra NPC accept on maps they
            -- already cover, so Dustwallow never offered Stinky / Hungry.
            -- Same-zone gap-fill is allowed; other-zone NPC accepts stay out
            -- (wrong-uiMap leaks used to teleport Barrens givers here).
            local playerZone = Planner.zoneMapID(world and world.mapID) or (world and world.mapID)
            local m = step.where and step.where.mapID
            if m and playerZone and m == playerZone then
              allow = true
            else
              allow = false
            end
          end
          -- Green leftovers (Highperch Venom 30 at 34) must not steal the
          -- current step from in-range yellow pickups / hub work.
          if allow then
            local band = Planner.levelBand(step, world)
            if band == "green" or band == "grey" then
              allow = false
            end
          end
        end
        if allow and Planner.isActionable(step, world, "need-" .. step.kind, progress) then
          index = index + 1
          cands[#cands + 1] = { step = step, index = index, why = "db" }
        end
      end
    end
  end
  -- If the dump put a giver on the wrong uiMap (Jarl/Loose Dirt on Barrens),
  -- reuse the curated step's Dustwallow coords for the same quest.
  -- 0.17.75: only a guide step of the same kind lends its spot. The Malin's
  -- Request (690) turn-in at Skuerto in Arathi took the accept step's
  -- Stormwind spot (Archmage Malin) while the player stood in Stormwind.
  if guide and guide.steps and world and world.mapID then
    for i = 1, #cands do
      local st = cands[i].step
      if st.quest and st.where and st.where.mapID ~= world.mapID then
        -- NPC pickups that leaked via a wrong dump map must not teleport onto
        -- this zone. Item/object starts and in-log complete/turn-in may.
        if not (st.kind == "accept" and not st.itemStart) then
          for j = 1, #guide.steps do
            local g = guide.steps[j]
            if g.quest == st.quest and g.kind == st.kind and g.where and g.where.mapID == world.mapID and g.where.x then
              local copy = shallow(st)
              local where = {}
              for k, v in pairs(g.where) do
                where[k] = v
              end
              copy.where = where
              cands[i].step = copy
              break
            end
          end
        end
      end
    end
  end
  -- Complete-step arrows should point at the nearest objective spawn
  -- (or the nearest edge of a clustered area), not the quest-giver.
  for i = 1, #cands do
    ns.Util.maybeYield(2)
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

-- 0.13.0: repair / ammo / food / water stops at a known merchant in the
-- player's own zone (Core/Vendor.lua). Runs before dropSkipped, so a
-- skipped stop id is filtered like every other step.
function Planner.injectVendorStops(cands, world)
  if not cands or not ns.Vendor or not ns.Vendor.stops then
    return
  end
  local extra = ns.Vendor.stops(world)
  for i = 1, #extra do
    cands[#cands + 1] = { step = extra[i], index = 400000 + i, why = "vendor" }
  end
end

function Planner.injectBuys(cands, world)
  if not cands or not ns.QuestDB or not ns.QuestDB.buySteps then
    return
  end
  local extra = ns.QuestDB.buySteps(world, cands)
  local index = 300000
  for i = 1, #extra do
    local step = extra[i]
    if not hasQuestKind(cands, step.quest, "buy")
      and Planner.isActionable(step, world, "need-buy") then
      index = index + 1
      cands[#cands + 1] = { step = step, index = index, why = "need-buy" }
    end
  end
end

local ALLIANCE_HUBS = {
  { mapID = 1434, map = "Stranglethorn Vale", hub = "Rebel Camp", x = 38.0, y = 3.4, lo = 30, hi = 37 },
  { mapID = 1443, map = "Desolace", hub = "Nijel's Point", x = 66.4, y = 11.8, lo = 30, hi = 39 },
  { mapID = 1417, map = "Arathi Highlands", hub = "Refuge Pointe", x = 45.8, y = 47.6, lo = 30, hi = 40 },
  { mapID = 1424, map = "Hillsbrad Foothills", hub = "Southshore", x = 49.3, y = 52.3, lo = 20, hi = 33 },
  { mapID = 1445, map = "Dustwallow Marsh", hub = "Theramore", x = 67.5, y = 47.9, lo = 35, hi = 45 },
  { mapID = 1435, map = "Swamp of Sorrows", hub = "the Harborage", x = 26.0, y = 31.4, lo = 35, hi = 45 },
  { mapID = 1446, map = "Tanaris", hub = "Gadgetzan", x = 51.0, y = 29.3, lo = 40, hi = 50 },
  { mapID = 1444, map = "Feralas", hub = "Feathermoon Stronghold", x = 30.2, y = 43.2, lo = 40, hi = 50 },
  { mapID = 1436, map = "Westfall", hub = "Sentinel Hill", x = 56.4, y = 52.6, lo = 10, hi = 20 },
  { mapID = 1433, map = "Redridge Mountains", hub = "Lakeshire", x = 26.8, y = 44.3, lo = 15, hi = 25 },
  { mapID = 1431, map = "Duskwood", hub = "Darkshire", x = 73.5, y = 46.9, lo = 18, hi = 30 },
  { mapID = 1437, map = "Wetlands", hub = "Menethil Harbor", x = 9.5, y = 59.7, lo = 20, hi = 30 },
  { mapID = 1440, map = "Ashenvale", hub = "Astranaar", x = 34.4, y = 48.0, lo = 18, hi = 30 },
  { mapID = 1418, map = "Badlands", hub = "the Alliance camp", x = 53.8, y = 43.3, lo = 35, hi = 45 },
}

local HORDE_HUBS = {
  { mapID = 1413, map = "The Barrens", hub = "the Crossroads", x = 52.2, y = 30.6, lo = 10, hi = 25 },
  { mapID = 1441, map = "Thousand Needles", hub = "Freewind Post", x = 45.1, y = 49.1, lo = 25, hi = 35 },
  { mapID = 1443, map = "Desolace", hub = "Shadowprey Village", x = 24.7, y = 68.7, lo = 30, hi = 39 },
  { mapID = 1445, map = "Dustwallow Marsh", hub = "Brackenwall Village", x = 35.6, y = 31.9, lo = 35, hi = 45 },
  { mapID = 1434, map = "Stranglethorn Vale", hub = "Grom'gol", x = 32.5, y = 29.4, lo = 30, hi = 37 },
  { mapID = 1424, map = "Hillsbrad Foothills", hub = "Tarren Mill", x = 62.3, y = 20.8, lo = 20, hi = 33 },
}

-- 0.17.4: the level at which the route reaches this zone's hub (its lo),
-- for Core/Cleanup.lua. nil for a zone without a hub row.
function Planner.hubLevel(mapID, faction)
  local hubs = faction == "Horde" and HORDE_HUBS or ALLIANCE_HUBS
  for i = 1, #hubs do
    if hubs[i].mapID == mapID then
      return hubs[i].lo
    end
  end
  return nil
end

local function kalimdor(mapID)
  return mapID and mapID >= 1411 and mapID <= 1452 and not (
    mapID == 1417 or mapID == 1418 or mapID == 1424 or mapID == 1425
    or mapID == 1434 or mapID == 1435 or mapID == 1436 or mapID == 1437
    or mapID == 1429 or mapID == 1431 or mapID == 1432 or mapID == 1433
  )
end

function Planner.recommendZones(world, guide, skipMap)
  local player = (world and world.level) or 1
  local faction = (world and world.faction) or (guide and guide.faction) or "Alliance"
  local hubs = faction == "Horde" and HORDE_HUBS or ALLIANCE_HUBS
  local backbone = guide and Planner.backbone(guide) or {}
  local here = world and world.mapID
  local scored = {}
  local cap = Planner.overLevelLimit()
  for i = 1, #hubs do
    local h = hubs[i]
    if h.mapID ~= skipMap and h.mapID ~= here and player + 2 >= h.lo and player <= h.hi + 2
      and not Planner.zoneIsSkipped(h.mapID) then
      local ids = ns.QuestDB and ns.QuestDB.zoneQuests and ns.QuestDB.zoneQuests(h.mapID)
      local n, xp = 0, 0
      if ids then
        for j = 1, #ids do
          local qid = ids[j]
          local q = ns.QuestDB.row(qid)
          if q then
            local ql = q[2] or 0
            local diff = ql - player
            local on = world.onQuest and world.onQuest[qid]
            local done = world.completed and world.completed[qid]
            if not on and not done and diff <= cap and diff >= -5
              and not (ns.QuestDB.classRaceOk and not ns.QuestDB.classRaceOk(qid, world)) then
              if ns.QuestDB.factionOf then
                local f = ns.QuestDB.factionOf(q[4])
                if not f or f == faction then
                  n = n + 1
                  xp = xp + ((45 + ql * 70) * Planner.xpScale(ql, player))
                end
              else
                n = n + 1
                xp = xp + (45 + ql * 70)
              end
            end
          end
        end
      end
      if n > 0 then
        -- 0.11.0: a hub a known flight reaches is preferred.
        local flyBonus = 1
        if ns.Travel and ns.Travel.flightPlan and world and world.knownTaxi then
          local hubStep = { where = { mapID = h.mapID, x = h.x, y = h.y } }
          if ns.Travel.flightPlan(world, hubStep) then
            flyBonus = 1.3
          end
        end
        local travel = 1
        if here and h.mapID then
          local sameLand = kalimdor(here) == kalimdor(h.mapID)
          travel = sameLand and 1.0 or 1.55
        end
        local prior = 1
        local idx = Planner.backboneIndex(backbone, h.mapID)
        local hereIdx = Planner.standIndex(backbone, here)
        if idx and hereIdx and idx == hereIdx + 1 then
          prior = 1.45
        elseif idx then
          prior = 1.15
        end
        local fit = 1
        if player >= h.lo and player <= h.hi then
          fit = 1.25
        end
        scored[#scored + 1] = {
          hub = h,
          n = n,
          score = (n * 40 + xp / 80) * prior * fit * flyBonus / travel,
        }
      end
    end
  end
  table.sort(scored, function(a, b)
    return a.score > b.score
  end)
  local out = {}
  for i = 1, math.min(2, #scored) do
    local copy = { n = scored[i].n }
    for k, v in pairs(scored[i].hub) do
      copy[k] = v
    end
    out[#out + 1] = copy
  end
  return out
end

function Planner.zoneAdviceStep(world, guide, skipMap)
  local recs = Planner.recommendZones(world, guide, skipMap)
  if #recs == 0 then
    return nil, recs
  end
  local a, b = recs[1], recs[2]
  local text
  if b then
    text = "Head to " .. a.map .. " (" .. a.hub .. ") or " .. b.map .. " (" .. b.hub .. ")."
  else
    text = "Head to " .. a.map .. " (" .. a.hub .. ")."
  end
  if skipMap == 1445 or (world and world.mapID == 1445) then
    text = text .. " Fly from Theramore when you can."
  elseif skipMap == 1437 or (world and world.mapID == 1437) then
    text = text .. " Fly from Menethil Harbor when you can."
  end
  local step = {
    id = "tl-zone-" .. tostring(a.mapID),
    kind = "goto",
    title = a.map,
    text = text,
    where = {
      mapID = a.mapID,
      map = a.map,
      x = a.x,
      y = a.y,
      npc = a.hub,
    },
    qlevel = world and world.level or a.lo,
    zoneAdvice = true,
    onLevel = a.n,
  }
  return step, recs
end

-- Travel hint for the chosen step: hearth when it helps, else a flight to
-- a known node in another zone. Never a flight while the player's own
-- zone still has stay-work or on-level quest work.
-- Each advice carries `legs` (Travel.legs) and a one-line `caption` for
-- the step window. A hearth on cooldown that is ready within
-- HEARTH_WAIT_HINT seconds gives a "hearthwait" hint with no legs, and only
-- when no flight applies.
local function withLegs(advice, step)
  if advice and ns.Travel and ns.Travel.legs then
    advice.legs = ns.Travel.legs(advice, step)
    advice.caption = ns.Travel.legCaption(advice.legs)
    if advice.kind == "taxi" and advice.caption then
      advice.caption = advice.caption .. ns.Travel.timeSuffix(advice)
    end
  end
  return advice
end

local function hearthWaitHint(world, step)
  local wait = world.hearthWait
  if world.hearthReady or not wait or wait <= 0 or wait > Planner.HEARTH_WAIT_HINT then
    return nil
  end
  if not Planner.hearthWouldHelp(world, step) then
    return nil
  end
  local secs = math.floor(wait + 0.5)
  return {
    kind = "hearthwait",
    wait = secs,
    bind = world.bindZone,
    text = "Hearth ready in " .. secs .. "s",
    caption = "Hearth ready in " .. secs .. "s",
  }
end

function Planner.travelAdvice(world, step, byMap)
  if not world or not step or not step.where then
    return nil
  end
  if Planner.hearthHelps(world, step) then
    local bind = world.bindZone or step.where.map or "your bind"
    return withLegs({
      kind = "hearth",
      bind = bind,
      runYards = Planner.stepYards(step, world),
      text = "Hearth to " .. bind,
    }, step)
  end
  local here = Planner.zoneMapID(world.mapID) or world.mapID
  local destMap = step.where.mapID
  if not here or not destMap or destMap == here then
    return hearthWaitHint(world, step)
  end
  local hereCands = byMap and byMap[here]
  local eliteOk = Planner.eliteLastResort(world, byMap)
  if zoneHasStayWork(hereCands, world, eliteOk) or zoneHasQuestWork(hereCands, world, true, eliteOk) then
    return hearthWaitHint(world, step)
  end
  local plan = ns.Travel and ns.Travel.flightPlan and ns.Travel.flightPlan(world, step)
  if not plan then
    return hearthWaitHint(world, step)
  end
  return withLegs({
    kind = "taxi",
    node = plan.node,
    origin = plan.origin,
    learn = plan.learn,
    seconds = plan.seconds,
    runSeconds = plan.runSeconds,
    originWhere = plan.originWhere,
    nodeWhere = plan.nodeWhere,
    text = string.format("Fly to %s from %s (about %d min vs %d min running)",
      plan.node, plan.origin, math.max(1, math.floor(plan.seconds / 60 + 0.5)),
      math.floor(plan.runSeconds / 60 + 0.5)),
  }, step)
end

-- 0.10.0 crowd-aware alternates (verdict from Core/Crowd.lua).
-- An alternate is on-level quest work (green / yellow band, never grey, red,
-- deferred, held, crafted-hold or unverified) outside the crowded step's
-- circles, in the planner's own ranked order; else the recommended hub of a
-- zone on the same continent. No alternate means no hint.
function Planner.crowdAlternate(current, ranked, from, world, guide, focus)
  local C = ns.Crowd
  local clusters = C.clustersFor(current, from)
  for i = 1, #ranked do
    local e = ranked[i]
    local st = e.step
    local w = st.where
    if st.id ~= current.id and st.quest ~= current.quest and questWorkKind(st.kind)
      and not e.held
      and not Planner.isDeferred(st, from)
      and not Planner.isGrey(st, from)
      and not Planner.isCraftedHold(st, from)
      and (e.live or not Planner.isLowConfidence(st, from))
      and not C.inDemotedArea(st) then
      local band = Planner.levelBand(st, from)
      local outside = w and w.x and w.y and not (type(clusters) == "table" and #clusters > 0
        and ns.Areas.inArea(clusters, w.x, w.y, w.mapID or from.mapID))
      if (band == "green" or band == "yellow") and outside then
        return st, e.yards or Planner.stepYards(st, from)
      end
    end
  end
  local advice = Planner.zoneAdviceStep(world, guide, focus)
  local here = from and from.mapID
  if advice and here and advice.where and kalimdor(here) == kalimdor(advice.where.mapID) then
    return advice, Planner.stepYards(advice, from)
  end
  return nil
end

function Planner.crowdCheck(current, ranked, from, world, guide, focus)
  local C = ns.Crowd
  if not C or not current then
    return nil
  end
  local v = C.assess(current, from)
  if not v.crowded then
    return nil
  end
  local alt, yards = Planner.crowdAlternate(current, ranked, from, world, guide, focus)
  if not alt then
    return nil
  end
  local altTitle = alt.zoneAdvice and (tostring(alt.where.map) .. " (" .. tostring(alt.where.npc) .. ")")
    or ns.Util.stepTitle(alt)
  local dist = (yards and yards < 4000) and (" (" .. math.floor(yards + 0.5) .. " yd)") or ""
  local out = {
    signals = v,
    alternate = alt,
    yards = yards,
    crowdedId = current.id,
    crowdedTitle = ns.Util.stepTitle(current),
    text = "Crowded here: try " .. altTitle .. dist,
  }
  out.why = "Crowded: " .. C.detail(v) .. "; alternate " .. altTitle .. dist
  return out
end

-- 0.11.0 "zone done for your level". When the player's own zone has no
-- on-level quest work left, the current step says so plainly instead of
-- showing an optional curated step (or a travel step into a zone that is
-- itself all Later) somewhere else:
--   title  "Dustwallow Marsh done for your level"
--   text   "Go to Rebel Camp (Stranglethorn Vale): Boat from Theramore ..."
-- In-log quest work in another zone (a turn-in waiting in Arathi) keeps its
-- own step and travel legs. The destination is the pick when it is required
-- and its zone has on-level work, else the recommended hub, else the pick.
local function zoneLabel(mapID, world)
  local hubs = (world and world.faction == "Horde") and HORDE_HUBS or ALLIANCE_HUBS
  for i = 1, #hubs do
    if hubs[i].mapID == mapID then
      return hubs[i].map
    end
  end
  local name = ns.Compat and ns.Compat.mapName and ns.Compat.mapName(mapID)
  if type(name) == "string" and name ~= "" then
    return name
  end
  return world and world.zone or nil
end

local function legText(world, target, byMap)
  local cross = ns.Travel and ns.Travel.crossing and ns.Travel.crossing(world.mapID, target, world.faction, world)
  if cross then
    return cross.hint
  end
  local adv = Planner.travelAdvice(world, target, byMap)
  if adv and adv.kind == "taxi" then
    return adv.caption or (ns.Travel.originText(adv) .. " > Fly to " .. tostring(adv.node))
  elseif adv and adv.kind == "hearth" then
    return adv.text
  end
  return nil
end

-- 0.11.0 one-line reason: why the guide's next zone is not offered and
-- why the target is. "Tanaris quests start at 40 (you are 34); Desolace
-- has 12 on-level quests".
function Planner.laterZoneWhy(world, byMap, zone)
  local bucket = zone and byMap and byMap[zone]
  if not bucket then
    return nil
  end
  local low
  for i = 1, #bucket do
    local st = bucket[i].step
    if questWorkKind(st.kind) then
      local ql = Planner.questLevel(st)
      if ql > 0 and (not low or ql < low) then
        low = ql
      end
    end
  end
  if not low then
    return nil
  end
  return (zoneLabel(zone, world) or "That zone") .. " quests start at " .. low
    .. " (you are " .. tostring(world.level or "?") .. ")"
end

function Planner.zoneDoneStep(world, guide, byMap, current, droppedZone, eliteOk)
  if eliteOk == nil then
    eliteOk = Planner.eliteLastResort(world, byMap)
  end
  local here = world and (Planner.zoneMapID(world.mapID) or world.mapID)
  if not here or zoneHasQuestWork(byMap and byMap[here], world, true, eliteOk) then
    return nil
  end
  local target = current
  if current then
    local m = stepMap(current)
    local zone = m and (Planner.zoneMapID(m) or m)
    if not zone or zone == here then
      return nil
    end
    local inLogWork = current.quest and current.kind ~= "accept" and ns.Engine.questOn(world, current.quest)
    if inLogWork and not current.optional then
      return nil
    end
    -- A required pick into a zone whose quest work is all Later (the
    -- Badlands goto at 34) is replaced; a required pick into a zone with
    -- on-level work, or a plain curated travel step, keeps its own step.
    local allLater = byMap and zoneHasQuestWork(byMap[zone], world, false) and not zoneHasQuestWork(byMap[zone], world, true, true)
    if not (current.optional or current.zoneAdvice or allLater) then
      return nil
    end
    target = Planner.zoneAdviceStep(world, guide, here)
    if not target and not current.optional and not current.zoneAdvice then
      target = current
    end
  else
    target = Planner.zoneAdviceStep(world, guide, here)
  end
  if not target or not target.where or not target.where.x then
    return nil
  end
  local hereName = zoneLabel(here, world) or "This zone"
  local w = target.where
  local zoneName = w.map or zoneLabel(w.mapID, world)
  local place = w.npc or ns.Util.stepTitle(target)
  local dest = place
  if zoneName and zoneName ~= place then
    dest = place .. " (" .. zoneName .. ")"
  end
  local leg = legText(world, target, byMap)
  local bits = {}
  local laterWhy = Planner.laterZoneWhy(world, byMap, droppedZone)
  if laterWhy then
    bits[#bits + 1] = laterWhy
  end
  if target.onLevel and zoneName then
    bits[#bits + 1] = zoneName .. " has " .. target.onLevel .. " on-level quest" .. (target.onLevel == 1 and "" or "s")
  end
  local why = #bits > 0 and table.concat(bits, "; ") or nil
  local where = {}
  for k, v in pairs(w) do
    where[k] = v
  end
  return {
    id = "tl-zone-done-" .. tostring(here),
    kind = "goto",
    title = hereName .. (Planner.zoneIsSkipped(here) and " skipped" or " done for your level"),
    text = "Go to " .. dest .. (leg and (": " .. leg) or "") .. (why and ("\n" .. why) or ""),
    why = why,
    legCaption = "Go to " .. place,
    where = where,
    qlevel = world.level,
    zoneDone = true,
    target = target,
  }
end

-- 0.11.0 auto-skip grey quests (Settings, default on).
function Planner.autoSkipGrey()
  return not (ns.Settings and ns.Settings.get and ns.Settings.get("autoSkipGrey") == false)
end

-- 0.11.0: one filter over every candidate source (curated steps, QuestDB
-- rows, injected buy stops). A skipped quest hides every generated step for
-- it (db-<quest>-a / -c / -b / -t included); a skipped or Next'd
-- (forceDone) step id hides that step (Engine.stepDismissed); with auto-skip grey on, a grey quest that is not in the log never
-- becomes a step; a quest below Max quest level below you that is not in
-- the log never becomes one either (Planner.isBelowCutoff). Filters
-- `cands` in place and returns the steps the level cutoff dropped, one per
-- quest, for /tl why.
function Planner.dropSkipped(cands, world, progress)
  local skippedQuests = progress and progress.skippedQuests or {}
  local grey = Planner.autoSkipGrey()
  local keep = {}
  local lowCut, seenLow = {}, {}
  for i = 1, #cands do
    local st = cands[i].step
    local q = st.quest
    local drop = ns.Engine.stepDismissed(progress, st.id)
      or (q and skippedQuests[q] and not ns.Engine.questDone(world, q))
      or (grey and q and not ns.Engine.questOn(world, q) and Planner.isGrey(st, world))
    if not drop and q and not ns.Engine.questOn(world, q) and Planner.isBelowCutoff(st, world) then
      drop = true
      if not seenLow[q] then
        seenLow[q] = true
        lowCut[#lowCut + 1] = st
      end
    end
    if not drop then
      keep[#keep + 1] = cands[i]
    end
  end
  for i = 1, #cands do
    cands[i] = keep[i]
  end
  return lowCut
end

-- Max quest level below you: true when a quest sits under the cutoff
-- (Planner.lowestQuestLevel). Level 0 scales to the player and is never
-- cut. A chain opener stays when a later quest in its chain ends at or
-- above the cutoff, so a low first step still leads somewhere useful.
-- Grey quests belong to the "Auto-skip grey quests" setting, not to this
-- cutoff, so turning that setting off brings grey pickups back. Class
-- quests are never cut (they give spells and class items). This is the
-- one predicate the planner (dropSkipped), auto-accept
-- (Automate.shouldAccept) and /tl avail (QuestDB.explainAccept) share, so
-- they cannot disagree. Callers decide what "in the log" means.
function Planner.isBelowCutoff(step, world)
  if not step or not step.quest then
    return false
  end
  if Planner.isClassStep(step) then
    return false
  end
  local ql = Planner.questLevel(step)
  if ql <= 0 then
    return false
  end
  local lowest = Planner.lowestQuestLevel(world)
  if ql >= lowest then
    return false
  end
  if Planner.isGrey(step, world) then
    return false
  end
  local info = Planner.chainMeta(step, world)
  if info and (info.index or 1) < (info.length or 1) and (info.lastQlevel or 0) >= lowest then
    return false
  end
  return true
end

-- /tl why: name up to three quests the level cutoff took off the route.
-- `zones` (a set of zone map ids: the player's zone and the focus zone)
-- limits the names to quests picked up there, so far-off cut quests do
-- not sit in the message for the whole guide. Without `zones` every cut
-- quest counts.
function Planner.belowCutoffWhy(cut, world, zones)
  if not cut or #cut == 0 then
    return nil
  end
  if zones then
    local here = {}
    for i = 1, #cut do
      local m = stepMap(cut[i])
      local z = m and (Planner.zoneMapID(m) or m)
      if z and zones[z] then
        here[#here + 1] = cut[i]
      end
    end
    cut = here
  end
  if #cut == 0 then
    return nil
  end
  local lowest = Planner.lowestQuestLevel(world)
  local bits = {}
  for i = 1, math.min(#cut, 3) do
    local st = cut[i]
    bits[#bits + 1] = (st.title or tostring(st.quest)) .. " (level "
      .. tostring(Planner.questLevel(st)) .. ", below " .. tostring(lowest) .. ")"
  end
  local text = "Skipped " .. table.concat(bits, "; ")
  if #cut > 3 then
    text = text .. " and " .. (#cut - 3) .. " more below the level cutoff"
  end
  return text
end

-- Grey work already in the log: shown once as a notice, never forced.
function Planner.isGreyInLog(step, world)
  return Planner.autoSkipGrey() and step.quest and step.kind ~= "turnin"
    and ns.Engine.questOn(world, step.quest) and Planner.isGrey(step, world) or false
end

-- 0.14.0 class quests (Settings "Include class quests", default on).
Planner.CLASS_LINE_LIMIT = 2

function Planner.includeClassQuests()
  return not (ns.Settings and ns.Settings.get and ns.Settings.get("includeClassQuests") == false)
end

function Planner.isClassStep(step)
  if not step then
    return false
  end
  if step.classQuest then
    return true
  end
  return step.quest and ns.QuestDB and ns.QuestDB.isClassQuest
    and ns.QuestDB.isClassQuest(step.quest) or false
end

-- One filter over every candidate source, after mergeDB and injectBuys
-- (those bypass Engine.stepSatisfied). Another class's or race's quest
-- never stays unless it is already in the log (then the DB mask is the
-- thing that is wrong). With Include class quests off, own-class pickups
-- that are not in the log go too. Filters `cands` in place.
function Planner.dropOtherClass(cands, world)
  if not cands or not ns.QuestDB or not ns.QuestDB.classRaceOk then
    return
  end
  local include = Planner.includeClassQuests()
  local keep = {}
  for i = 1, #cands do
    local st = cands[i].step
    local q = st.quest
    local drop = false
    if q and not ns.Engine.questOn(world, q) then
      if not ns.QuestDB.classRaceOk(q, world) then
        drop = true
      elseif not include and st.kind == "accept" and Planner.isClassStep(st) then
        drop = true
      end
    end
    if not drop then
      keep[#keep + 1] = cands[i]
    end
  end
  for i = #cands, 1, -1 do
    cands[i] = keep[i]
  end
end

-- Far errands. Gregg's level 35 priest in Southshore was sent 1941 yd to
-- Faldir's Cove for Land Ho! (663), a talk-to quest worth 700 XP, with
-- every other quest there still over his level. A pickup of that kind
-- (QuestDB.isErrand) stays on the route only when the trip buys something
-- else too.
Planner.ERRAND_YARDS = 300
-- The errand you are already walking to stays a little longer, so the
-- route does not flip on the 300 yd line.
Planner.ERRAND_KEEP_YARDS = 350

-- A quest the player could work on at this level. Level and eligibility
-- only; the callers add the prerequisites.
local function questFits(id, world)
  local Q = ns.QuestDB
  local row = Q.row(id)
  if not row or ns.Engine.questOn(world, id) or ns.Engine.questDone(world, id)
    or not Q.eligible(id, world) or Q.isDungeon(id) or Q.isBattleground(id)
    or Q.isWarEffort(id) or Q.isQuestieHidden(id) or Q.isRepeatable(id)
    or Q.exclusiveBlocked(id, world) or Q.breadcrumbGone(id, world) then
    return false
  end
  local st = { kind = "accept", quest = id, qlevel = row[2], title = row[1] }
  return not Planner.isDeferred(st, world) and not Planner.isGrey(st, world)
    and not Planner.isSoloElite(st, world) and not Planner.isBelowCutoff(st, world)
end

-- True when the quest's objective or its turn-in lies in `zone`. Where its
-- giver stands says nothing: Find Agmond (738) is given in Loch Modan and
-- done in the Badlands. objectiveWhere answers the giver's spot for a
-- quest with no listed objective, so it is asked only when there is one.
local function questWorksIn(id, zone, world)
  local function inZone(where)
    local m = where and where.mapID
    return m ~= nil and (Planner.zoneMapID(m) or m) == zone
  end
  if inZone(ns.QuestDB.enderWhere(id, world)) then
    return true
  end
  local row = ns.QuestDB.row(id)
  local listed = type(row[17]) == "table" or type(row[18]) == "table" or type(row[19]) == "table"
    or ns.QuestDB.objectiveArea(id) ~= nil
  if listed then
    return inZone(ns.QuestDB.objectiveWhere(id, world))
  end
  local trigger = ns.QuestDB.trigger(id)
  for i = 1, #(trigger and trigger.points or {}) do
    if inZone(trigger.points[i]) then
      return true
    end
  end
  return false
end

-- True when turning `id` in opens a quest that fits now. With `zone`, only
-- a quest that is worked on or turned in there counts.
local function opensFitQuest(id, world, skippedQuests, zone)
  local list = ns.QuestDB.followUps(id)
  for i = 1, #list do
    local nextId = list[i]
    local othersDone = true
    local all = ns.QuestDB.row(nextId)[15]
    for j = 1, #(type(all) == "table" and all or {}) do
      if all[j] ~= id and not ns.Engine.questDone(world, all[j]) then
        othersDone = false
      end
    end
    if othersDone and not skippedQuests[nextId] and questFits(nextId, world)
      and (not zone or questWorksIn(nextId, zone, world))
      and not Planner.pickupZoneSkipped(nextId, ns.QuestDB.starterWhere(nextId, world), world) then
      return true
    end
  end
  return false
end

-- Quest work that makes a place worth going to. Another errand does not.
local function worthTheTrip(step, world)
  local f = stepFacts(step, world)
  if f and f.a_worth ~= nil then
    return f.a_worth
  end
  local v = questWorkKind(step.kind)
    and not (step.kind == "accept" and ns.QuestDB.isErrand(step.quest))
    and not Planner.isDeferred(step, world) and not Planner.isGrey(step, world)
    and not Planner.isSoloElite(step, world) and not Planner.isCraftedHold(step, world)
    and not Planner.isLowConfidence(step, world)
  v = v and true or false
  if f then
    f.a_worth = v
  end
  return v
end

-- Pickup spots in a zone the player is not in. The candidate list holds
-- only the guide's own pickups there (Planner.mergeDB fills the player's
-- zone alone), so a hub the guide does not list is read from the DB, with
-- mergeDB's rules. Kept per map for one resolve.
local function pickupSpotsOn(mapID, world, skippedQuests)
  local memo = ns.Util.memo("errandPickups")
  if memo and memo[mapID] then
    return memo[mapID]
  end
  local Q = ns.QuestDB
  local out = {}
  local ids = Q.questsStartingOn(mapID) or {}
  for i = 1, #ids do
    ns.Util.maybeYield()
    local id = ids[i]
    if not skippedQuests[id] and questFits(id, world) and not Q.isErrand(id) and Q.prereqsOpen(id, world)
      and not (ns.Availability and ns.Availability.pickupGone and ns.Availability.pickupGone(id, world))
      and Planner.levelBand({ kind = "accept", quest = id, qlevel = Q.row(id)[2] }, world) ~= "green" then
      local where = Q.starterWhere(id, world)
      if where and where.x and not Planner.pickupZoneSkipped(id, where, world) then
        out[#out + 1] = where
      end
    end
  end
  if memo then
    memo[mapID] = out
  end
  return out
end

local function workNear(spot, world, cands, skippedQuests)
  for i = 1, #cands do
    ns.Util.maybeYield()
    local st = cands[i].step
    if st.where and st.where.x and worthTheTrip(st, world)
      and Planner.stepYards(st, world, spot) <= Planner.CLUSTER_YARDS then
      return true
    end
  end
  local zone = Planner.zoneMapID(spot.mapID) or spot.mapID
  if zone and zone ~= (Planner.zoneMapID(world.mapID) or world.mapID) then
    local spots = pickupSpotsOn(zone, world, skippedQuests)
    for i = 1, #spots do
      if Planner.stepYards({ where = spots[i] }, world, spot) <= Planner.CLUSTER_YARDS then
        return true
      end
    end
  end
  return false
end

-- True (and the yards) when this pickup is an errand too far off to be
-- worth the walk. Cheap tests first; the scan over the candidates runs
-- only for an errand that is really far. An unknown distance (4000)
-- counts as far only for a giver in another zone: with no player position,
-- or in the giver's own zone, it says nothing, so the pickup stays.
function Planner.isFarErrand(step, world, cands, progress)
  if not step or step.kind ~= "accept" or not step.quest or not step.where or not step.where.x
    or not world or not ns.QuestDB or not ns.QuestDB.isErrand
    or Planner.settingsMode() == "complete"
    or not ns.QuestDB.isErrand(step.quest) or ns.Engine.questOn(world, step.quest)
    or Planner.isClassStep(step) or Planner.matchesLiveNpc(step, world) then
    return false
  end
  local limit = progress and progress.lastStepId == step.id and Planner.ERRAND_KEEP_YARDS or Planner.ERRAND_YARDS
  local here = Planner.zoneMapID(world.mapID) or world.mapID
  local yards = Planner.stepYards(step, world, Planner.playerAnchor(world, here))
  if yards <= limit then
    return false
  end
  if yards >= 4000 and (not world.x
    or (Planner.zoneMapID(step.where.mapID) or step.where.mapID) == here) then
    return false
  end
  local skippedQuests = progress and progress.skippedQuests or {}
  if opensFitQuest(step.quest, world, skippedQuests) then
    return false
  end
  local ender = ns.QuestDB.enderWhere(step.quest, world)
  if not ender or not ender.x then
    return false -- no turn-in spot to judge that side by
  end
  if workNear(step.where, world, cands, skippedQuests) or workNear(ender, world, cands, skippedQuests) then
    return false
  end
  local flight = ns.Travel and ns.Travel.flightPlan and ns.Travel.flightPlan(world, step)
  if flight and Planner.stepYards(step, world, flight.nodeWhere) <= Planner.ERRAND_YARDS then
    return false
  end
  return true, yards
end

-- Takes the far errands off the route, and a "goto" step that only leads
-- to one (Faldir's Cove). Filters `cands` in place and returns the dropped
-- errands as { step, yards } for /tl why and /tl avail; its `ids` holds
-- every dropped step id, gotos too, for the engine's fallback. Last resort: with
-- no other fit work on the player's continent nothing is dropped.
function Planner.dropFarErrands(cands, world, progress)
  local far, isFar = {}, {}
  for i = 1, #cands do
    ns.Util.maybeYield()
    local st = cands[i].step
    local drop, yards = Planner.isFarErrand(st, world, cands, progress)
    if drop then
      far[#far + 1] = { step = st, yards = yards }
      isFar[st] = true
    end
  end
  if #far == 0 then
    return far
  end
  local continent = ns.Util.continentOf(Planner.zoneMapID(world.mapID) or world.mapID)
  local otherWork = false
  for i = 1, #cands do
    local st = cands[i].step
    local m = stepMap(st)
    if continent and m and ns.Util.continentOf(m) == continent and worthTheTrip(st, world) then
      otherWork = true
      break
    end
  end
  if not otherWork then
    return {}
  end
  local skippedQuests = progress and progress.skippedQuests or {}
  local function leadsToErrand(st)
    if st.kind ~= "goto" or not st.where or not st.where.x then
      return false
    end
    for i = 1, #far do
      if Planner.stepYards(far[i].step, world, st.where) <= Planner.CLUSTER_YARDS then
        return not workNear(st.where, world, cands, skippedQuests)
      end
    end
    return false
  end
  local keep = {}
  far.ids = {}
  for i = 1, #cands do
    local st = cands[i].step
    if not isFar[st] and not leadsToErrand(st) then
      keep[#keep + 1] = cands[i]
    elseif st.id then
      far.ids[st.id] = true
    end
  end
  for i = #cands, 1, -1 do
    cands[i] = keep[i]
  end
  return far
end

-- "1941 yd", or "far away" when the distance is not known.
function Planner.errandDistance(yards)
  if not yards or yards >= 4000 then
    return "far away"
  end
  return string.format("%.0f yd", yards)
end

-- /tl why: name up to three far errands picked up in `zones` (the player's
-- zone and the focus zone, as in belowCutoffWhy). An over-level one waits
-- for its level first, so it is not named here.
function Planner.farErrandWhy(far, world, zones)
  local bits, seen, more = {}, {}, 0
  for i = 1, #(far or {}) do
    local st = far[i].step
    local m = stepMap(st)
    if m and zones[Planner.zoneMapID(m) or m] and not seen[st.quest] and not Planner.isDeferred(st, world) then
      seen[st.quest] = true
      if #bits < 3 then
        bits[#bits + 1] = (st.title or tostring(st.quest)) .. " (" .. Planner.errandDistance(far[i].yards) .. ")"
      else
        more = more + 1
      end
    end
  end
  if #bits == 0 then
    return nil
  end
  return "Not worth the trip: " .. table.concat(bits, "; ") .. (more > 0 and (" and " .. more .. " more") or "")
end

-- Lone far turn-ins. Gregg's level 35 priest in Hillsbrad was sent to Loch
-- Modan to turn in Ironband Wants You! (707) and nothing else. A ready
-- turn-in in another zone, with no other work in that zone, no flight that
-- lands beside its NPC and no follow-up to do there, waits until the
-- player is in the zone or the route goes there for another reason.

-- A capital counts as its home zone: a turn-in in Stormwind is next door
-- from Elwynn, not a trip.
local function homeZone(mapID)
  local zone = Planner.zoneMapID(mapID) or mapID
  return Planner.CITY_ZONE[zone] or zone
end

-- The zone of such a turn-in, or nil. Cheap tests first; the DB pickups of
-- the zone are read last. An unknown distance (4000) counts as far: the
-- NPC is in another zone. With no player position nothing is held.
local function loneTurninZone(step, world, cands, progress, nodes)
  if not step.quest or not step.where or not step.where.mapID or not world.x then
    return nil
  end
  local zone = Planner.zoneMapID(step.where.mapID) or step.where.mapID
  local here = Planner.zoneMapID(world.mapID) or world.mapID
  if homeZone(zone) == homeZone(here) or Planner.isClassStep(step) or Planner.isEscortInLog(world, step.quest)
    or Planner.timerRunning(world, step.quest) or Planner.matchesLiveNpc(step, world) then
    return nil
  end
  -- Just over the zone line is not far (same limits as a far errand).
  local limit = progress and progress.lastStepId == step.id and Planner.ERRAND_KEEP_YARDS or Planner.ERRAND_YARDS
  if Planner.stepYards(step, world, Planner.playerAnchor(world, here)) <= limit then
    return nil
  end
  for i = 1, #nodes do
    if Planner.stepYards({ where = nodes[i] }, world, step.where) <= Planner.ERRAND_YARDS then
      return nil
    end
  end
  for i = 1, #cands do
    ns.Util.maybeYield()
    local st = cands[i].step
    local m = stepMap(st)
    if m and st.quest ~= step.quest and homeZone(m) == homeZone(zone) and worthTheTrip(st, world) then
      return nil
    end
  end
  local skippedQuests = progress and progress.skippedQuests or {}
  if opensFitQuest(step.quest, world, skippedQuests, zone) or #pickupSpotsOn(zone, world, skippedQuests) > 0 then
    return nil
  end
  return zone
end

-- The lone far turn-ins of this plan as a list of { step, zone, entry }.
-- `isHeld` marks the candidate entries to leave out of the zone choice (a
-- "goto" that only leads to one included), `ids` their step ids for the
-- engine's fallback. `cands` keeps them all, for Away. Last resort: with
-- no other fit work on the player's continent nothing is held.
function Planner.loneTurnins(cands, world, progress)
  local list = { isHeld = {}, ids = {} }
  if not world or not world.mapID or not ns.QuestDB or Planner.settingsMode() == "complete" then
    return list
  end
  local nodes
  for i = 1, #cands do
    ns.Util.maybeYield()
    local e = cands[i]
    if e.step.kind == "turnin" then
      nodes = nodes or (ns.Travel and ns.Travel.knownNodes and ns.Travel.knownNodes(world)) or {}
      local zone = loneTurninZone(e.step, world, cands, progress, nodes)
      if zone then
        list[#list + 1] = { step = e.step, zone = zone, entry = e }
        list.isHeld[e] = true
      end
    end
  end
  if #list == 0 then
    return list
  end
  local continent = ns.Util.continentOf(Planner.zoneMapID(world.mapID) or world.mapID)
  local otherWork = false
  for i = 1, #cands do
    local st = cands[i].step
    local m = stepMap(st)
    if continent and m and not list.isHeld[cands[i]] and ns.Util.continentOf(m) == continent
      and worthTheTrip(st, world) then
      otherWork = true
      break
    end
  end
  if not otherWork then
    return { isHeld = {}, ids = {} }
  end
  for i = 1, #cands do
    local e = cands[i]
    if e.step.kind == "goto" and e.step.where and e.step.where.x then
      for j = 1, #list do
        if Planner.stepYards(list[j].step, world, e.step.where) <= Planner.CLUSTER_YARDS then
          list.isHeld[e] = true
          list[j].gotos = list[j].gotos or {}
          table.insert(list[j].gotos, e)
        end
      end
    end
    if list.isHeld[e] and e.step.id then
      list.ids[e.step.id] = true
    end
  end
  return list
end

-- The route goes to `focus` for another reason: its held turn-ins ride
-- along, and so do the gotos that lead to them.
function Planner.releaseLoneTurnins(lone, focus, byMap)
  local function release(entry)
    local mapID = lone.isHeld[entry] and stepMap(entry.step)
    if mapID then
      byMap[mapID] = byMap[mapID] or {}
      table.insert(byMap[mapID], entry)
    end
    lone.isHeld[entry] = nil
    if entry.step.id then
      lone.ids[entry.step.id] = nil
    end
  end
  for i = #lone, 1, -1 do
    local held = lone[i]
    if held.zone == focus then
      release(held.entry)
      for j = 1, #(held.gotos or {}) do
        release(held.gotos[j])
      end
      table.remove(lone, i)
    end
  end
end

-- /tl why: "Held: Ironband Wants You! (Loch Modan)", up to three, or nil.
function Planner.loneTurninWhy(lone)
  local bits = {}
  for i = 1, math.min(#lone, 3) do
    local st = lone[i].step
    bits[i] = (st.title or tostring(st.quest)) .. " (" .. Planner.zoneName(lone[i].zone) .. ")"
  end
  if #bits == 0 then
    return nil
  end
  return "Held: " .. table.concat(bits, "; ") .. (#lone > 3 and (" and " .. (#lone - 3) .. " more") or "")
end

-- Own-class pickups anywhere (QuestDB.classOffers) that the candidate list
-- does not already hold and that are not skipped. Product guides only,
-- like mergeDB: tiny unit-test guides stay on their own steps. An offer in
-- a skipped zone is left out and noted on `zoneSkips` (optional).
function Planner.classOffers(world, progress, cands, guide, zoneSkips)
  if not world or not isProductGuide(guide) or not Planner.includeClassQuests()
    or not ns.QuestDB or not ns.QuestDB.classOffers then
    return {}
  end
  local all = ns.QuestDB.classOffers(world, progress and progress.skippedQuests)
  local out = {}
  for i = 1, #all do
    local st = all[i]
    if not ns.Engine.stepDismissed(progress, st.id) and not hasQuestKind(cands, st.quest, "accept")
      and Planner.isActionable(st, world, "need-accept", progress) then
      local zone = Planner.skippedZoneOf(st, world)
      if not zone then
        out[#out + 1] = st
      elseif zoneSkips then
        Planner.noteZoneSkip(zoneSkips, zone, st)
      end
    end
  end
  return out
end

local function offerZone(step)
  local m = stepMap(step)
  return m and (Planner.zoneMapID(m) or m)
end

-- Offers in `zone` (the player's zone, or the focus zone: on the route)
-- join `cands` (and `byMap` when given) as ordinary candidates that obey
-- the same distance and zone rules. Returns the offers left over, which
-- stay window lines.
function Planner.joinClassOffers(offers, cands, zone, byMap)
  local rest = {}
  for i = 1, #offers do
    local st = offers[i]
    if zone and offerZone(st) == zone then
      local e = { step = st, index = 500000 + #cands, why = "class" }
      cands[#cands + 1] = e
      if byMap then
        local m = stepMap(st)
        byMap[m] = byMap[m] or {}
        byMap[m][#byMap[m] + 1] = e
      end
    else
      rest[#rest + 1] = st
    end
  end
  return rest
end

-- "Class quest available: <title> in <zone>", one per distinct title and
-- zone, at most CLASS_LINE_LIMIT. Highest quest level first. Returns
-- lines, steps, all: `all` is the line for every distinct offer (0.17.12,
-- slice S3: the window shows "+N" for the rest and lists them on hover).
function Planner.classLines(offers)
  local sorted = {}
  for i = 1, #offers do
    sorted[i] = offers[i]
  end
  table.sort(sorted, function(a, b)
    if (a.qlevel or 0) ~= (b.qlevel or 0) then
      return (a.qlevel or 0) > (b.qlevel or 0)
    end
    return (a.quest or 0) < (b.quest or 0)
  end)
  local lines, seen, steps, all = {}, {}, {}, {}
  for i = 1, #sorted do
    local st = sorted[i]
    local zone = (st.where and st.where.map) or "another zone"
    local key = (st.title or "?") .. "|" .. zone
    if not seen[key] then
      seen[key] = true
      steps[#steps + 1] = st
      local line = "Class quest available: " .. (st.title or "?") .. " in " .. zone
      all[#all + 1] = line
      if #lines < Planner.CLASS_LINE_LIMIT then
        lines[#lines + 1] = line
      end
    end
  end
  return lines, steps, all
end

-- Best class step for the zone-done moment: same continent as the player
-- first, then nearest, then highest quest level, then lowest quest id.
function Planner.bestClassStep(steps, world, current)
  local function key(st)
    local pm = st.where and st.where.mapID
    local same = not ns.Util.crossContinent(world and world.mapID, pm)
    local d
    if same and ns.Travel and ns.Travel.distance and world and world.x and st.where then
      d = ns.Travel.distance(world.mapID, world.x, world.y, pm, st.where.x, st.where.y)
    end
    return same and 0 or 1, d or math.huge
  end
  local best, bestI, bc, bd
  for i = 1, #steps do
    local st = steps[i]
    local c, d = key(st)
    local better = not best
    if best and not better then
      if c ~= bc then
        better = c < bc
      elseif d ~= bd then
        better = d < bd
      elseif (st.qlevel or 0) ~= (best.qlevel or 0) then
        better = (st.qlevel or 0) > (best.qlevel or 0)
      else
        better = (st.quest or 0) < (best.quest or 0)
      end
    end
    if better then
      best, bestI, bc, bd = st, i, c, d
    end
  end
  return best, bestI
end

-- noHold: the second try of a plan that held a far turn-in and then found
-- no step at all (see the end of this function).
function Planner.plan(guide, world, progress, reasons, noHold)
  progress = progress or ns.Progress.newEmpty()
  -- 0.17.38: a crowd demotion whose quest is finished ends before anything
  -- reads it (sticky, first pick, crowd re-pick, the notice replay).
  if ns.Crowd and ns.Crowd.dropFinished then
    ns.Crowd.dropFinished(world)
  end
  local cands = Planner.candidates(guide, world, progress, reasons)
  Planner.mergeDB(cands, world, guide, progress)
  -- 0.17.46: a giver missed at some of its spots: point at the next one.
  if ns.Availability and ns.Availability.repointGiver then
    for i = 1, #cands do
      cands[i].step = ns.Availability.repointGiver(cands[i].step, world)
    end
  end
  -- 0.16.7: a sliced re-plan safe point between phases (this function's
  -- own body is plain Lua, never under a pcall or a comparator).
  local function phase()
    ns.Util.maybeYield(ns.Util.YIELD_EVERY)
  end
  phase()
  Planner.injectBuys(cands, world)
  Planner.injectVendorStops(cands, world)
  phase()
  local lowCut = Planner.dropSkipped(cands, world, progress)
  Planner.dropOtherClass(cands, world)
  phase()
  local zoneSkips = Planner.dropSkippedZones(cands, world)
  phase()
  local farErrands = Planner.dropFarErrands(cands, world, progress)
  phase()
  local hereZone = world and (Planner.zoneMapID(world.mapID) or world.mapID)
  local classOffers = Planner.joinClassOffers(Planner.classOffers(world, progress, cands, guide, zoneSkips), cands, hereZone)
  phase()
  local backbone = Planner.backbone(guide)
  if #backbone == 0 or (guide and guide.synthetic) then
    if ns.QuestDB and ns.QuestDB.ready() then
      backbone = ns.QuestDB.backbone(world and world.faction)
    end
  end
  -- Held far turn-ins stay in `cands` (Away) but have no say in the zone.
  local lone = noHold and { isHeld = {}, ids = {} } or Planner.loneTurnins(cands, world, progress)
  local routed = cands
  if #lone > 0 then
    routed = {}
    for i = 1, #cands do
      if not lone.isHeld[cands[i]] then
        routed[#routed + 1] = cands[i]
      end
    end
  end
  phase()
  local byMap = groupByMap(routed)
  -- 0.17.54: solo elites hold no zone while any zone has other work.
  local eliteOk = Planner.eliteLastResort(world, byMap)
  phase()
  local focus, whyFocus = Planner.pickFocus(world, byMap, backbone, eliteOk, #lone > 0)
  Planner.releaseLoneTurnins(lone, focus, byMap)
  phase()
  if focus and focus ~= hereZone and #classOffers > 0 then
    classOffers = Planner.joinClassOffers(classOffers, cands, focus, byMap)
  end
  local from = Planner.playerAnchor(world, focus)
  phase()

  local ranked = {}
  if focus and byMap[focus] then
    for i = 1, #byMap[focus] do
      ranked[#ranked + 1] = byMap[focus][i]
    end
  end
  clusterCandidates(ranked, from)
  phase()
  local hubBusy = Planner.hubHasWork(ranked, from)
  phase()
  local legBusy = hubBusy or Planner.legHasWork(ranked, from)
  phase()
  local headingWhere
  local partyCache = {}
  -- 0.17.35: the town you stand in, read once from the player position
  -- (not the Next anchor), so the town rule ranks Next the same way.
  -- The town of the last pick lasts a little past its radius (exit pad).
  -- 0.17.57: a town left behind for objective work also lasts to the
  -- exit pad, so its stops wait for the next pass through it.
  local town = Planner.currentTown(from, focus,
    progress and (progress.lastTownAnchor or progress.townBehind))
  town = Planner.townAfterWork(town, ranked, from, progress, focus)
  local function decorate(fromPos)
    for i = 1, #ranked do
      -- 0.16.7 sliced re-plan safe point. A heavy body (score, holds,
      -- leg checks), so the clock is read on every candidate.
      ns.Util.maybeYield(ns.Util.YIELD_EVERY)
      local e = ranked[i]
      local live = Planner.matchesLiveNpc(e.step, world)
      local ctx = {
        partyCache = partyCache,
        from = fromPos,
        hubBusy = legBusy,
        clusterSize = e.clusterSize,
        headingWhere = headingWhere,
        live = live,
        legCands = ranked,
      }
      if e.step.area and ns.Areas and ns.Areas.aimStep then
        e.step = ns.Areas.aimStep(e.step, fromPos, headingWhere)
      end
      e.yards = Planner.stepYards(e.step, from, fromPos)
      e.score = Planner.score(e.step, from, focus, e.index, ctx)
      e.live = live
      e.held = Planner.holdFarTurnin(e.step, from, legBusy, ranked)
      e.weight = Planner.nearbyWeight(e.step, e.yards, from)
      if not e.held and e.weight > Planner.ON_THE_WAY_WEIGHT
        and Planner.deliveryOnTheWay(e.step, from, ranked) then
        e.weight = Planner.ON_THE_WAY_WEIGHT + (e.yards or 0) / 10000
      end
      e.weight = Planner.townWeight(e, from, town)
    end
  end
  local function rankFrom(fromPos)
    decorate(fromPos)
    table.sort(ranked, Planner.compareRanked)
  end
  rankFrom(from)
  phase()

  local function hasIdeal()
    for i = 1, #ranked do
      local st = ranked[i].step
      if questWorkKind(st.kind) and not Planner.isDeferred(st, from) and not Planner.isGrey(st, from) then
        local band = Planner.levelBand(st, from)
        if band == "green" or band == "yellow" then
          return true
        end
      end
    end
    return false
  end

  -- 0.10.0: a step demoted by crowd auto-switch (Core/Crowd.lua) is
  -- skipped on the first pass only, so it still wins when nothing else is.
  local function crowdDemoted(st)
    return ns.Crowd and ns.Crowd.inDemotedArea(st) or false
  end

  local function firstUsable(skipDemoted)
    local ideal = hasIdeal()
    local heldStay
    for i = 1, #ranked do
      local e = ranked[i]
      local st = e.step
      if Planner.isDeferred(st, from) then
        -- keep in-log, never current
      elseif st.vendorStop and (e.yards or 4000) > Planner.NEAR_YARDS then
        -- 0.13.0: a far vendor stop is only a window line (Vendor.planInfo),
        -- never current, so it cannot pre-empt zone-done, heldStay or travel
      elseif Planner.isGreyInLog(st, from) then
        -- 0.11.0: grey in-log work is a one-time notice, never forced
      elseif skipDemoted and crowdDemoted(st) then
        -- crowded: try other work for a while
      elseif Planner.isCraftedHold(st, from) then
        -- crafted/AH: never the main step until the item is in bags
      elseif Planner.isLowConfidence(st, from) and not e.live then
        -- skip unverified optionals / unverified complete pins
      elseif e.held and not e.live then
        -- Far delivery, but keep as a fallback so a leftover optional
        -- cannot empty the zone and inject cross-zone travel.
        if not heldStay and questWorkKind(st.kind) then
          heldStay = e
        end
      elseif ideal and not questWorkKind(st.kind)
        and not (st.vendorStop and (e.yards or 4000) <= Planner.NEAR_YARDS) then
        -- skip taxi/goto while on-level quest work exists (a vendor stop
        -- you are standing next to still counts; its weight keeps it
        -- behind every nearby quest step)
      else
        -- Do not skip in-range kills because a spawn-table outlier (Darkmist
        -- Widow 40 on Jarl Needs Eyes 35) made combatLevel look +6.
        return e, i
      end
    end
    return heldStay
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
      if Planner.isDeferred(sticky.step, from) then
        keep = false
      elseif sticky.held or Planner.holdFarTurnin(sticky.step, from, legBusy, ranked) then
        -- A newly accepted far delivery must not stick over local objectives.
        keep = false
      elseif Planner.isCraftedHold(sticky.step, from) then
        keep = false
      elseif Planner.isLowConfidence(sticky.step, from) and not sticky.live then
        keep = false
      elseif crowdDemoted(sticky.step) then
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
  phase()

  local function takeCurrent()
    local meta = firstUsable(true)
    if not meta or meta.held then
      -- Demotion never promotes a held delivery or empties the zone.
      meta = firstUsable(false) or meta
    end
    if meta and meta.held then
      meta.held = false
    end
    return meta
  end

  local currentMeta = takeCurrent()
  local current = currentMeta and currentMeta.step or nil
  if current and current.where and Planner.stepYards(current, from) > Planner.NEAR_YARDS then
    headingWhere = current.where
    rankFrom(from)
    currentMeta = takeCurrent()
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
  phase()
  -- 0.17.31 pin order (Gregg's call): the soonest running quest timer
  -- first, then an escort in progress, then a finished escort's turn-in.
  -- A timed escort keeps the escort step (it follows the NPC) and its time.
  local timed, timedIndex = Planner.timedStep(cands, world, progress)
  local escort = Planner.escortStep(world, progress)
  if timed and escort and escort.quest == timed.quest then
    escort.timeLeft = timed.timeLeft
    timed = nil
  elseif timed then
    escort = nil
  end
  if timed then
    current = timed
    currentMeta = { step = timed, index = timedIndex, timed = true }
  end
  -- An escort in progress: the NPC walks off without you.
  if escort then
    current = escort
    currentMeta = { step = escort, index = 0, escort = true }
    headingWhere = nil
  end
  -- Then a finished escort's turn-in (no deadline, so after any timer).
  local escortDone, escortDoneIndex
  if not escort and not timed then
    escortDone, escortDoneIndex = Planner.escortTurninStep(cands, world, progress)
  end
  if escortDone then
    current = escortDone
    currentMeta = { step = escortDone, index = escortDoneIndex, escortTurnin = true }
  end
  local pinned = escort or timed or escortDone
  phase()
  -- 0.10.0 crowd check: names an alternate and, with auto-switch on,
  -- demotes the crowded step and re-picks. Runs on the player-ranked list.
  local crowd
  if not pinned and current then
    crowd = Planner.crowdCheck(current, ranked, from, world, guide, focus)
    if crowd and ns.Crowd.autoSwitch() then
      -- Demote, re-pick, and keep the demotion only when the pick really
      -- moved. A hub-only alternate (outside `ranked`) leaves the crowded
      -- step as the pick: undo and keep the "try <hub>" hint.
      local crowdedStep = current
      local made = ns.Crowd.demote(crowdedStep, from)
      local meta = takeCurrent()
      local picked = meta and meta.step
      if picked and picked.id ~= crowd.crowdedId then
        currentMeta, current = meta, picked
        crowd.switched = true
        crowd.text = "Crowded at " .. crowd.crowdedTitle .. ": switched to "
          .. ns.Util.stepTitle(current) .. " for "
          .. math.floor(ns.Crowd.DEMOTE_SECONDS / 60) .. " min"
        ns.Crowd.setNotice(crowdedStep.id, crowd.text, crowd.why)
      elseif made then
        ns.Crowd.undemote(crowdedStep.id)
      end
    elseif not crowd and ns.Crowd then
      -- The samples were cleared by the demotion; replay its notice.
      crowd = ns.Crowd.activeNotice()
    end
  end
  phase()
  -- 0.17.35: remember the town whose stop is the pick, for the exit pad.
  if progress then
    progress.lastTownAnchor = town and current and Planner.isTownStop(current, from, town) and town.key or nil
  end
  local whyList = Planner.buildWhyList(ranked, from, Planner.WHY_LIMIT)
  phase()
  local currentIndex = currentMeta and currentMeta.index or nil
  local whyPick = escort and ("Escort in progress: stay with the NPC"
      .. (escort.timeLeft and (" (" .. Planner.formatTimeLeft(escort.timeLeft) .. " left)") or ""))
    or timed and ("Timed quest: " .. Planner.formatTimeLeft(timed.timeLeft) .. " left, do it first")
    or escortDone and "Escort done: turn it in first"
    or appendChain(describePick(current, currentMeta, ranked, from, town), current, from)
  local skippedBit = skippedOverLevelWhy(ranked, from, current)
  if skippedBit then
    if whyPick and whyPick ~= "" then
      whyPick = whyPick .. "  ·  " .. skippedBit
    else
      whyPick = skippedBit
    end
  end
  local lowZones = {}
  if hereZone then
    lowZones[hereZone] = true
  end
  if focus then
    lowZones[focus] = true
  end
  local lowBit = Planner.belowCutoffWhy(lowCut, world, lowZones)
  if lowBit then
    if whyPick and whyPick ~= "" then
      whyPick = whyPick .. "  ·  " .. lowBit
    else
      whyPick = lowBit
    end
  end
  local farBit = Planner.farErrandWhy(farErrands, world, lowZones)
  if farBit then
    if whyPick and whyPick ~= "" then
      whyPick = whyPick .. "  ·  " .. farBit
    else
      whyPick = farBit
    end
  end
  phase()
  local heldBit = Planner.formatHeld(ranked, from)
  if heldBit ~= "" then
    if whyPick and whyPick ~= "" then
      whyPick = whyPick .. "  ·  " .. heldBit
    else
      whyPick = heldBit
    end
  end
  phase()
  if crowd and crowd.why then
    if whyPick and whyPick ~= "" then
      whyPick = whyPick .. "  ·  " .. crowd.why
    else
      whyPick = crowd.why
    end
  end
  -- 0.11.0: Next never names a travel step into a zone whose quest work is
  -- all Later at the current settings (the "Next: Go to Gadgetzan" at 34).
  local droppedZone
  local function nextFits(st)
    if questWorkKind(st.kind) then
      return true
    end
    local m = stepMap(st)
    local z = m and (Planner.zoneMapID(m) or m)
    local bucket = z and byMap[z]
    if bucket and zoneHasQuestWork(bucket, world, false) and not zoneHasQuestWork(bucket, world, true, true) then
      droppedZone = droppedZone or z
      return false
    end
    return true
  end
  local nextStep
  if current and current.where and current.where.x and #ranked > 1 then
    -- Nearest-neighbor from the current stop, still required-before-optional
    -- and while-you're-here for free optionals (Byron after Stern).
    local curId = current.id
    rankFrom({ x = current.where.x, y = current.where.y, mapID = current.where.mapID or from.mapID })
    for i = 1, #ranked do
      local e = ranked[i]
      if e.step.id ~= curId
        and not e.held
        and not Planner.isDeferred(e.step, from)
        and (e.live or not Planner.isLowConfidence(e.step, from))
        and nextFits(e.step) then
        nextStep = e.step
        break
      end
    end
  else
    for i = 1, #ranked do
      local e = ranked[i]
      if (not current or e.step.id ~= current.id)
        and not e.held
        and not Planner.isDeferred(e.step, from)
        and (e.live or not Planner.isLowConfidence(e.step, from))
        and nextFits(e.step) then
        nextStep = e.step
        break
      end
    end
  end
  phase()

  if not nextStep and focus then
    local hereIdx = Planner.backboneIndex(backbone, focus) or 0
    for i = hereIdx + 1, #backbone do
      local bucket = byMap[backbone[i]]
      if bucket and #bucket > 0 then
        if zoneHasQuestWork(bucket, world, false) and not zoneHasQuestWork(bucket, world, true, true) then
          droppedZone = droppedZone or backbone[i]
        else
          table.sort(bucket, function(a, b)
            return a.index < b.index
          end)
          nextStep = bucket[1].step
          break
        end
      end
    end
  end
  phase()

  local pickups, away, seenAway = {}, {}, {}
  if focus and byMap[focus] then
    for i = 1, #byMap[focus] do
      local step = byMap[focus][i].step
      if step.kind == "accept" and (not current or step.id ~= current.id) and not Planner.isDeferred(step, from) then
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
  phase()

  for i = 1, #cands do
    local step = cands[i].step
    local m = stepMap(step)
    local q = step.quest
    if q and Planner.isCraftedHold(step, world) and not seenAway[q] then
      seenAway[q] = true
      away[#away + 1] = step
    elseif q and m and focus and m ~= focus and ns.Engine.questOn(world, q) and not seenAway[q] then
      seenAway[q] = true
      away[#away + 1] = step
    end
  end
  phase()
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

  local greyInLog, seenGrey = {}, {}
  for i = 1, #cands do
    local step = cands[i].step
    if Planner.isGreyInLog(step, world) and not seenGrey[step.quest] then
      seenGrey[step.quest] = true
      greyInLog[#greyInLog + 1] = step
    end
  end
  phase()

  local later, seenLater = {}, {}
  for i = 1, #cands do
    local step = cands[i].step
    local q = step.quest
    if q and ns.Engine.questOn(world, q) and Planner.isDeferred(step, world) and not seenLater[q] then
      seenLater[q] = true
      local copy = {}
      for k, v in pairs(step) do
        copy[k] = v
      end
      copy.readyAt = Planner.readyAtLevel(step, world)
      copy.levelBand = "red"
      later[#later + 1] = copy
    end
  end
  phase()
  table.sort(later, function(a, b)
    if (a.readyAt or 0) ~= (b.readyAt or 0) then
      return (a.readyAt or 0) < (b.readyAt or 0)
    end
    return (a.title or "") < (b.title or "")
  end)

  -- Other-zone leftovers that are not over-level stay in Away.
  local awayFit = {}
  for i = 1, #away do
    if not seenLater[away[i].quest] then
      awayFit[#awayFit + 1] = away[i]
    end
  end
  phase()
  away = awayFit

  if not current then
    -- Cross-zone travel only when this zone has no ready turn-in, buy,
    -- or on-level complete left. /tl why uses the advice text as the reason.
    if not zoneHasStayWork(ranked, from, eliteOk) then
      local advice = Planner.zoneAdviceStep(world, guide, focus)
      if advice then
        current = advice
        whyPick = advice.text
        currentIndex = 900000
      end
    end
  elseif current and current.zoneAdvice then
    whyPick = current.text
  end

  -- 0.11.0: this zone is done for your level; say so, never an optional
  -- curated step elsewhere.
  if not pinned then
    local done = Planner.zoneDoneStep(world, guide, byMap, current, droppedZone, eliteOk)
    if done then
      -- The replaced pick (optional, or a zone that is all Later) and its
      -- Next are not worth a line; a kept target rides as Next.
      if done.target and done.target == current then
        nextStep = current
      else
        nextStep = nil
      end
      current = done
      currentIndex = 900001
      whyPick = done.title .. ". " .. done.text
    end
  end

  -- 0.14.0 class quests. Far own-class pickups are window lines; they
  -- become the step only when this zone is done (the zone-done or travel
  -- advice step is the pick), never across the world while work is here.
  local classLines, classSteps, classAll = Planner.classLines(classOffers)
  local classInfo
  if #classSteps > 0 then
    classInfo = { lines = classLines, steps = classSteps, all = classAll, isCurrent = false }
    if not pinned and current and (current.zoneDone or current.zoneAdvice) then
      -- The travel advice stays the pick. A class quest takes over only
      -- inside the advised leg (the advised zone, or the same continent as
      -- the player and the advised target); otherwise it rides as Next
      -- (when Next is free) or stays a window line.
      local pick, idx = Planner.bestClassStep(classSteps, world, current)
      if pick then
        local tMap = current.where and current.where.mapID
        local pm = pick.where and pick.where.mapID
        local function zoneOf(m)
          return m and (Planner.zoneMapID(m) or m)
        end
        local inLeg = tMap and pm and (zoneOf(pm) == zoneOf(tMap)
          or (not ns.Util.crossContinent(world.mapID, tMap) and not ns.Util.crossContinent(world.mapID, pm)))
        local rest = {}
        for i = 1, #classSteps do
          if i ~= idx then
            rest[#rest + 1] = classSteps[i]
          end
        end
        if inLeg then
          local zone = (pick.where and pick.where.map) or "another zone"
          whyPick = "Class quest: " .. (pick.title or "?") .. " in " .. zone .. ". " .. (current.title or "")
          current = pick
          currentIndex = 970000
          nextStep = nil
          classInfo.isCurrent = true
          local restLines, _, restAll = Planner.classLines(rest)
          classInfo.lines, classInfo.all = restLines, restAll
        elseif not nextStep then
          nextStep = pick
          local restLines, _, restAll = Planner.classLines(rest)
          classInfo.lines, classInfo.all = restLines, restAll
        end
      end
    end
  end
  if current and not (classInfo and classInfo.isCurrent) and Planner.isClassStep(current) then
    if whyPick and whyPick ~= "" then
      whyPick = whyPick .. "  ·  Class quest"
    else
      whyPick = "Class quest"
    end
  end

  -- Trainer reminder (Core/Trainer.lua). Low priority by construction: it
  -- never enters the ranking. It becomes the step only in the recorded
  -- trainer's own zone while that zone has no on-level quest work (turn-ins
  -- and pickups included); otherwise it rides along as plan.train for the
  -- window line. Skippable: /tl skip or /tl next records its id.
  local train = ns.Trainer and ns.Trainer.planStep and ns.Trainer.planStep(world, progress, current) or nil
  if train and train.step and train.inZone then
    local here = Planner.zoneMapID(world.mapID) or world.mapID
    if not zoneHasQuestWork(byMap[here], world, true, eliteOk) and reminderMayReplace(world, current) then
      current = train.step
      currentIndex = 950000
      whyPick = "Train: " .. (train.reminder.text or "")
        .. (train.offRoute and string.format(" (%d yd off your route)", train.offRoute) or "")
      train.isCurrent = true
    end
  end

  -- Set-hearth reminder (Core/Travel.lua), same low-priority rule: the
  -- step only when this zone has no on-level quest work, else a line.
  local bindHint = ns.Travel and ns.Travel.bindSuggestion
    and ns.Travel.bindSuggestion(world, progress, byMap[focus], focus) or nil
  if bindHint and not (train and train.isCurrent) then
    local here = Planner.zoneMapID(world.mapID) or world.mapID
    if not zoneHasQuestWork(byMap[here], world, true, eliteOk) and reminderMayReplace(world, current) then
      current = bindHint.step
      currentIndex = 960000
      whyPick = bindHint.step.text
      bindHint.isCurrent = true
    end
  end

  -- Last resort, asked of the plan itself: the other work counted by
  -- loneTurnins may not be pickable (over level, crafted, demoted). A held
  -- turn-in beats an empty window.
  if not current and #lone > 0 then
    return Planner.plan(guide, world, progress, reasons, true)
  end

  -- After every rewrite of the reason above, so it always shows.
  local loneBit = Planner.loneTurninWhy(lone)
  if loneBit then
    if whyPick and whyPick ~= "" then
      whyPick = whyPick .. "  ·  " .. loneBit
    else
      whyPick = loneBit
    end
  end

  -- Vendor lines (Core/Vendor.lua): needs whose stop is not the pick.
  local vendor = ns.Vendor and ns.Vendor.planInfo and ns.Vendor.planInfo(world, progress, current) or nil

  -- Fly hint: prefix the reason; the hearth hint already leads describePick.
  -- 0.11.0: on a taxi, no new legs; Engine shows "In flight to X".
  local travel = not world.onTaxi and Planner.travelAdvice(world, current, byMap) or nil
  if travel and travel.kind == "taxi" then
    if whyPick and whyPick ~= "" then
      whyPick = travel.text .. "  ·  " .. whyPick
    else
      whyPick = travel.text
    end
  end

  return {
    crowd = crowd,
    travel = travel,
    train = train,
    bindHint = bindHint,
    vendor = vendor,
    classQuests = classInfo,
    current = current,
    next = nextStep,
    index = currentIndex,
    focusMapID = focus,
    focusWhy = whyFocus,
    pickups = pickups,
    away = away,
    later = later,
    grey = greyInLog,
    farErrands = farErrands,
    loneTurnins = lone,
    zoneSkips = zoneSkips,
    mode = focus and "zone" or "linear",
    whyPick = whyPick,
    whyList = whyList,
  }
end
