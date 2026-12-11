--[[
  Pickup availability.

  A guide accept is only offered when the character can actually take it:
  not completed, level and prereqs met, exclusive group free, breadcrumb
  still valid, and (when we have looked) the NPC still has it on Forever.
  Live misses are stored per character and fed to the recorder.
]]

local ns = TrueLevel
local Availability = {}
ns.Availability = Availability

Availability.PROXIMITY_YARDS = 8

-- Session: NPC IDs whose gossip/greeting offered nothing matching a pending pickup.
local emptyGossip = {}

local function charDB()
  local db = ns.charDB or TrueLevelCharDB
  if not db then
    return nil
  end
  db.unavailable = db.unavailable or {}
  db.confirmed = db.confirmed or {}
  return db
end

function Availability.resetSession()
  emptyGossip = {}
  Availability.absentClear()
end

-- Absent-giver marks (0.17.39, see absentTick at the end of the file).
-- Session memory only, never TrueLevelCharDB: questID -> { reason, via,
-- at, level, npc, npcName }. A mark lapses ABSENT_TTL seconds after it was
-- made, and absentClear drops them all (zone change, level-up).
local absentMarks = {}
Availability.ABSENT_TTL = 600

-- The clock absent marks are read against (Core/Crowd.lua's ticker
-- stamps them with the same Compat.time clock).
function Availability.now()
  return ns.Compat and ns.Compat.time and ns.Compat.time() or 0
end

local function absentMark(questID)
  local m = absentMarks[questID]
  if m and Availability.now() - m.at > Availability.ABSENT_TTL then
    absentMarks[questID] = nil
    return nil
  end
  return m
end

-- The saved mark for a pickup, else a live absent-giver mark, or nil.
function Availability.getMark(questID)
  if not questID then
    return nil
  end
  local db = charDB()
  local row = db and db.unavailable[questID]
  return row or absentMark(questID)
end

function Availability.isConfirmed(questID)
  local db = charDB()
  return db and questID and db.confirmed[questID] and true or false
end

function Availability.confirm(questID)
  if not questID then
    return
  end
  local db = charDB()
  if not db then
    return
  end
  absentMarks[questID] = nil
  db.confirmed[questID] = true
  if db.unavailable[questID] then
    db.unavailable[questID] = nil
  end
end

function Availability.unmark(questID)
  if questID then
    absentMarks[questID] = nil
  end
  local db = charDB()
  if not db or not questID then
    return
  end
  db.unavailable[questID] = nil
end

function Availability.mark(questID, reason, extra)
  extra = extra or {}
  if not questID then
    return false
  end
  local db = charDB()
  if not db then
    return false
  end
  if db.confirmed[questID] then
    return false
  end
  local row = db.unavailable[questID]
  if row and row.reason == reason then
    return false
  end
  db.unavailable[questID] = {
    reason = reason or "not-offered",
    level = extra.level,
    npc = extra.npc,
    npcName = extra.npcName,
    via = extra.via,
    at = extra.at or (GetTime and GetTime()) or 0,
  }
  if ns.Recorder and ns.Recorder.logNotOffered then
    ns.Recorder.logNotOffered(questID, extra.npc, extra.level, reason or "not-offered")
  end
  return true
end

function Availability.listUnavailable()
  local db = charDB()
  local out = {}
  if not db then
    return out
  end
  for id, row in pairs(db.unavailable) do
    out[#out + 1] = { quest = id, reason = row.reason, level = row.level, npc = row.npc }
  end
  table.sort(out, function(a, b)
    return (a.quest or 0) < (b.quest or 0)
  end)
  return out
end

function Availability.gossipHasQuest(available, questID, title)
  if type(available) ~= "table" or (not questID and not title) then
    return false
  end
  local want = title and string.lower(title) or nil
  for i = 1, #available do
    local q = available[i]
    if type(q) == "table" then
      if questID and q.questID and q.questID == questID then
        return true
      end
      if want and q.title and string.lower(q.title) == want then
        return true
      end
    end
  end
  return false
end

-- The game is (or was) offering this quest: the open gossip/greeting list
-- has it, the quest detail dialog shows it, or an earlier offer confirmed
-- it. An offer beats the quest DB's prerequisite list. Matched by quest id
-- only, never by title: titles collide on DB chains (People's Militia
-- 12/13/14), so a title match would release a later part early.
function Availability.offeredNow(questID, world)
  if not questID then
    return false
  end
  world = world or {}
  if world.dialogQuestID and world.dialogQuestID == questID then
    return true
  end
  if Availability.gossipHasQuest(world.availableQuests, questID, nil) then
    return true
  end
  return Availability.isConfirmed(questID)
end

-- The quest is in the log or already done.
function Availability.inLogOrDone(questID, world)
  world = world or {}
  if ns.Engine then
    return (ns.Engine.questOn(world, questID) or ns.Engine.questDone(world, questID)) and true or false
  end
  return ((world.onQuest and world.onQuest[questID]) or (world.completed and world.completed[questID])) and true or false
end

-- Why this pickup cannot be taken. Nil if it looks takeable (or already in log).
-- `progress` (optional, unused by the prereq gate): a /tl skip'd
-- prerequisite is not met (fix/skip-cascade).
function Availability.pickupBlocked(questID, world, progress)
  if not questID then
    return nil
  end
  world = world or {}
  if ns.Engine then
    if ns.Engine.questOn(world, questID) or ns.Engine.questDone(world, questID) then
      return nil
    end
  elseif (world.onQuest and world.onQuest[questID]) or (world.completed and world.completed[questID]) then
    return nil
  end
  local Q = ns.QuestDB
  if Q and Q.row and Q.row(questID) then
    local q = Q.row(questID)
    local minL = q[3] or 0
    if world.level and minL > 0 and world.level < minL then
      return "level"
    end
    -- 0.17.39: guide accepts too, not only the DB candidates (QuestDB.eligible).
    if Q.eventHidden and Q.eventHidden(questID, world) then
      return "event"
    end
    -- A profession pickup (DB/QuestSkills.lua) for a character without it.
    if Q.skillOk and not Q.skillOk(questID, world) then
      return "skill"
    end
    -- One shared gate (QuestDB.prereqsOpen): a skip is not done, a live offer wins.
    if Q.prereqsOpen and not Q.prereqsOpen(questID, world) then
      return "prereq"
    end
    if Q.exclusiveBlocked and Q.exclusiveBlocked(questID, world) then
      return "exclusive"
    end
    if Q.breadcrumbGone and Q.breadcrumbGone(questID, world) then
      return "breadcrumb"
    end
  end
  local mark = Availability.getMark(questID)
  if mark then
    -- A "not-offered" mark is a snapshot of one conversation at one level.
    -- Levelling past it can unlock the offer, so the mark lapses on level-up,
    -- but only if the player was below the quest's min level when marked.
    local minL = Q and Q.row and Q.row(questID) and Q.row(questID)[3]
    if (mark.reason or "not-offered") == "not-offered" and mark.level and world.level
      and world.level > mark.level and (type(minL) ~= "number" or mark.level < minL) then
      Availability.unmark(questID)
      return nil
    end
    return mark.reason or "not-offered"
  end
  return nil
end

-- Pickups that are gone for this character (not merely under-level).
function Availability.pickupGone(questID, world, progress)
  local why = Availability.pickupBlocked(questID, world, progress)
  if why == "breadcrumb" or why == "exclusive" or why == "not-offered" or why == "event"
    or why == "skill" then
    return why
  end
  return nil
end

-- Is this NPC the step's giver? By NPC id (Planner.npcIdsForStep), else by
-- the step's NPC name. The one matcher for onDialogue, proximityMiss and
-- the no-dialogue watch.
local function stepGiverMatches(step, npcId, npcName)
  if npcId and ns.Planner and ns.Planner.npcIdsForStep then
    local ids = ns.Planner.npcIdsForStep(step)
    if type(ids) == "table" then
      for j = 1, #ids do
        if ids[j] == npcId then
          return true
        end
      end
    end
  end
  if npcName and step.where and step.where.npc then
    return string.lower(npcName) == string.lower(step.where.npc)
  end
  return false
end
Availability.stepGiverMatches = stepGiverMatches

-- Accepts this NPC should be offering. A quest already marked "not-offered"
-- is still listed, so a later offer can confirm it and clear the mark.
local function pendingAcceptsForNpc(npcId, npcName, guide, world, progress)
  local out = {}
  local seen = {}
  local function consider(step)
    if step.kind == "accept" and step.quest and not seen[step.quest] then
      local blocked = Availability.pickupBlocked(step.quest, world, progress)
      if (not blocked or blocked == "not-offered") and stepGiverMatches(step, npcId, npcName) then
        seen[step.quest] = true
        out[#out + 1] = step
      end
    end
  end
  if guide and guide.steps then
    for i = 1, #guide.steps do
      consider(guide.steps[i])
    end
  end
  -- 0.17.32: the planner also offers DB pickups (QuestDB.candidates) that
  -- are not guide steps; this NPC's eligible ones count too, or an empty
  -- giver keeps "Talk to <giver>" forever (Eric Brighthammer, Kharanos).
  local Q = ns.QuestDB
  if npcId and Q and Q.startedByNpc and Q.eligible then
    local mapID = world.mapID
    if ns.Planner and ns.Planner.zoneMapID then
      mapID = ns.Planner.zoneMapID(mapID) or mapID
    end
    local ids = Q.startedByNpc(npcId, mapID)
    for i = 1, #ids do
      local id = ids[i]
      if not seen[id] and Q.eligible(id, world) and not (Q.isDungeon and Q.isDungeon(id))
        and not (Q.isRepeatable and Q.isRepeatable(id)) then
        consider({ kind = "accept", quest = id, title = Q.name and Q.name(id) or nil })
      end
    end
  end
  return out
end

-- Gossip / greeting / detail: confirm offered pickups, mark missing ones.
-- Returns true if anything was newly marked unavailable.
--
-- fullList is true only when `available` is the NPC's whole offer list:
-- GOSSIP_SHOW / QUEST_GREETING, or a quest frame (detail, progress,
-- complete) the right-click opened directly with no list first, where the
-- one quest shown is the whole offer (Core/Events.lua noteDialogue). A quest
-- frame reached from a list can confirm its quest but never mark the
-- others. An empty list on its own is not evidence (stale API, or the list
-- had not populated yet): it only remembers the NPC for proximityMiss.
-- emptyChecked is true when Events re-read the still-open window a moment
-- later and it was still empty (0.17.32): that IS the whole offer, nothing.
function Availability.onDialogue(world, available, npcId, npcName, dialogQuestID, fullList, emptyChecked)
  world = world or ns.lastWorld or {}
  available = available or {}
  -- A window opened, so any no-dialogue watch on this NPC is void.
  Availability.dialogueSeen()
  local guide = ns.App and ns.App.activeGuide and ns.App:activeGuide(world)
  local progress = guide and ns.Progress and ns.Progress.forGuide(guide.id) or nil
  local pending = pendingAcceptsForNpc(npcId, npcName, guide, world, progress)
  if dialogQuestID then
    Availability.confirm(dialogQuestID)
  end
  -- A quest the DB holds back on prerequisites but this NPC offers anyway:
  -- remember the offer so the planner's DB gate stops waiting on it.
  for i = 1, #available do
    local q = type(available[i]) == "table" and available[i].questID
    if q and ns.QuestDB and ns.QuestDB.row and ns.QuestDB.row(q) and ns.QuestDB.prereqsMet
      and not ns.QuestDB.prereqsMet(q, world) then
      Availability.confirm(q)
    end
  end
  local marked = false
  local anyOffered = false
  local canMark = fullList and (#available > 0 or emptyChecked == true)
  for i = 1, #pending do
    local step = pending[i]
    local offered = Availability.gossipHasQuest(available, step.quest, step.title)
      or (dialogQuestID and dialogQuestID == step.quest)
    if offered then
      Availability.confirm(step.quest)
      anyOffered = true
    elseif canMark and not Availability.inLogOrDone(step.quest, world) then
      -- A quest in the log or turned in is not an offer either way.
      if Availability.mark(step.quest, "not-offered", {
        level = world.level,
        npc = npcId,
      }) then
        marked = true
      end
    end
  end
  if fullList and npcId and not anyOffered and #pending > 0 then
    emptyGossip[npcId] = true
  end
  return marked
end

-- Standing on the giver, targetable, already saw an empty gossip for this NPC.
function Availability.proximityMiss(world, step)
  if not world or not step or step.kind ~= "accept" or not step.quest then
    return false
  end
  if Availability.isConfirmed(step.quest) then
    return false
  end
  local guide = ns.App and ns.App.activeGuide and ns.App:activeGuide(world)
  local progress = guide and ns.Progress and ns.Progress.forGuide(guide.id) or nil
  if Availability.pickupBlocked(step.quest, world, progress) then
    return false
  end
  local yards = ns.Planner and ns.Planner.stepYards and ns.Planner.stepYards(step, world) or 4000
  if yards > Availability.PROXIMITY_YARDS then
    return false
  end
  local npcId = world.talkNpcId or world.targetNpcId or world.mouseoverNpcId
  local npcName = world.talkNpcName or world.targetNpcName or world.mouseoverNpcName
  if not stepGiverMatches(step, npcId, npcName) then
    return false
  end
  if npcId and emptyGossip[npcId] then
    return Availability.mark(step.quest, "not-offered", {
      level = world.level,
      npc = npcId,
    })
  end
  return false
end

--[[
  Giver with nothing to say (the no-dialogue watch).

  Right-clicking an NPC that has no quest and no gossip opens no window, so
  no GOSSIP_SHOW / QUEST_GREETING / QUEST_DETAIL ever fires and onDialogue
  never runs. Classic has no event for "interact that did nothing", so the
  signal is: the current accept step's giver became the target, the player
  is within a few yards, and no NPC window opened within GIVER_EMPTY_WAIT
  seconds. Plain targeting without a right-click looks the same, so a mark
  can be false; it recovers on the next real dialogue with that NPC, because
  onDialogue confirms an offered quest and confirm clears the mark.
]]
Availability.GIVER_EMPTY_YARDS = 5
Availability.GIVER_EMPTY_WAIT = 2

-- The open watch: { token, quest, npcId, npcName, level }. A newer watch
-- or any NPC window bumps the token, which voids the pending timer.
local giverWatch = nil
local watchToken = 0

-- Any NPC window opened (gossip, greeting, quest, vendor, trainer, taxi):
-- the interaction did something, so the open watch is void.
function Availability.dialogueSeen()
  watchToken = watchToken + 1
  giverWatch = nil
end

-- Safe moment to judge an interaction: out of combat, no NPC window open.
local function quietMoment()
  local C = ns.Compat
  if C and C.inCombat and C.inCombat() then
    return false
  end
  if C and C.dialogueOpen and C.dialogueOpen() then
    return false
  end
  return true
end

-- Close enough to have right-clicked: the step's spot is within
-- GIVER_EMPTY_YARDS, and the client's own interact check (when it has one)
-- does not say the target is out of reach.
local function closeToGiver(world, step)
  local yards = ns.Planner and ns.Planner.stepYards and ns.Planner.stepYards(step, world) or 4000
  if yards > Availability.GIVER_EMPTY_YARDS then
    return false
  end
  local C = ns.Compat
  if C and C.interactClose and C.interactClose("target") == false then
    return false
  end
  return true
end

-- PLAYER_TARGET_CHANGED: start a watch when the new target is the current
-- accept step's giver, up close, at a quiet moment. `onMarked` runs when the
-- watch ends in a mark (Events re-plans there). Returns true if a watch began.
function Availability.watchGiver(world, step, onMarked)
  giverWatch = nil
  if not world or not step or step.kind ~= "accept" or not step.quest then
    return false
  end
  if not (ns.Compat and ns.Compat.hasTimer and ns.Compat.hasTimer()) then
    return false
  end
  if Availability.isConfirmed(step.quest) or not quietMoment() then
    return false
  end
  local guide = ns.App and ns.App.activeGuide and ns.App:activeGuide(world)
  local progress = guide and ns.Progress and ns.Progress.forGuide(guide.id) or nil
  if Availability.pickupBlocked(step.quest, world, progress) then
    return false
  end
  local npcId, npcName = world.targetNpcId, world.targetNpcName
  if not stepGiverMatches(step, npcId, npcName) or not closeToGiver(world, step) then
    return false
  end
  watchToken = watchToken + 1
  local token = watchToken
  giverWatch = {
    token = token,
    quest = step.quest,
    npcId = npcId,
    npcName = npcName or (step.where and step.where.npc),
    level = world.level,
  }
  ns.Compat.after(Availability.GIVER_EMPTY_WAIT, function()
    if Availability.finishGiverWatch(token) and onMarked then
      onMarked()
    end
  end)
  return true
end

-- The watch timer: mark the quest "not-offered" when this watch is still
-- the open one, no window opened, and the same giver is still targeted.
-- Returns true if it marked.
function Availability.finishGiverWatch(token)
  local w = giverWatch
  if not w or w.token ~= token then
    return false
  end
  giverWatch = nil
  if not quietMoment() then
    return false
  end
  local C = ns.Compat
  local nowId = C and C.unitNpcId and C.unitNpcId("target")
  local nowName = C and C.unitName and C.safeString(C.unitName("target"))
  local same = (w.npcId and nowId == w.npcId) or (not w.npcId and w.npcName and nowName == w.npcName)
  if not same then
    return false
  end
  if C and C.interactClose and C.interactClose("target") == false then
    return false
  end
  return Availability.mark(w.quest, "not-offered", {
    level = w.level,
    npc = w.npcId,
    npcName = w.npcName,
    via = "no-dialogue",
  })
end

-- /tl why: one line per pickup the no-dialogue watch set aside.
function Availability.formatNoDialogue()
  local db = charDB()
  local lines = {}
  if not db then
    return lines
  end
  for _, row in ipairs(Availability.listUnavailable()) do
    local full = db.unavailable[row.quest]
    if full and full.via == "no-dialogue" then
      local title = ns.QuestDB and ns.QuestDB.row and ns.QuestDB.row(row.quest)
      title = title and title[1] or ("quest " .. tostring(row.quest))
      lines[#lines + 1] = (full.npcName or "The giver") .. " had nothing to offer: "
        .. title .. " set aside (talk to them again to bring it back)"
    end
  end
  local ids = {}
  for id in pairs(absentMarks) do
    ids[#ids + 1] = id
  end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local m = absentMark(id)
    if m then
      local title = ns.QuestDB and ns.QuestDB.row and ns.QuestDB.row(id)
      title = title and title[1] or ("quest " .. tostring(id))
      lines[#lines + 1] = (m.npcName or "The giver") .. " was not at the spot: " .. title
        .. " set aside for up to 10 min (talk to them, change zone or level up to bring it back)"
    end
  end
  return lines
end

--[[
  Giver not there (0.17.39).

  Standing next to the spot of the current accept step's giver proves
  nothing by itself, and the game gives no NPC positions. What an addon can
  see is units: the target, the mouseover and the nameplates. So "not
  present" means: out of combat, within ABSENT_YARDS of the giver's spot for
  ABSENT_SECONDS of samples, and the giver never showed up as any of those
  units. Then the pickup is marked "not-offered" (via "absent") and the
  planner moves on. Seeing the giver at any sample starts the clock over.

  Round 2 limits, because the evidence is weak (friendly nameplates are
  often off): only world-event pickups are watched (a holiday or invasion
  giver can be missing while the calendar says the event runs), and never
  one the event gate already hides. The mark lives in session memory
  (absentMarks near the top), lapses after ABSENT_TTL, and is dropped on a
  zone change, a level-up, or talking to the giver; it is never saved and
  never sent to the recorder. Dwell does not count in combat, dead, as a
  ghost, or without a position. Object and item starters are not watched;
  only NPC givers can be seen. Core/Crowd.lua's 2 s ticker drives the
  samples. The clock is dropped whenever the current step is not that same
  open pickup any more.
]]
Availability.ABSENT_YARDS = 30
Availability.ABSENT_SECONDS = 20
-- A gap between samples (loading screen, paused ticker) adds at most this.
Availability.ABSENT_MAX_GAP = 5

local absent = nil -- { quest, dwell, last }

function Availability.absentReset()
  absent = nil
end

-- Forget every absent mark and the running clock (zone change, level-up).
function Availability.absentClear()
  absent = nil
  absentMarks = {}
end

function Availability.absentState()
  return absent
end

-- Is the step's giver among the units the client lets us see right now?
local function giverVisible(step)
  local C = ns.Compat
  if not C then
    return false
  end
  local units = { "target", "mouseover" }
  local plates = C.nameplateUnits and C.nameplateUnits() or {}
  for i = 1, #plates do
    units[#units + 1] = plates[i]
  end
  for i = 1, #units do
    local u = units[i]
    if C.unitExists and C.unitExists(u) == true then
      local id = C.unitNpcId and C.unitNpcId(u)
      local name = C.unitName and C.safeString and C.safeString(C.unitName(u))
      if stepGiverMatches(step, id, name) then
        return true
      end
    end
  end
  return false
end

-- One sample. Returns true when it marked the pickup (the caller re-plans).
function Availability.absentTick(step, world, now)
  if not step or step.kind ~= "accept" or not step.quest or step.itemStart or not world or not now then
    absent = nil
    return false
  end
  -- Event pickups only, and only while the event gate lets them through.
  local Q = ns.QuestDB
  if not (Q and Q.eventOf and Q.eventOf(step.quest))
    or (Q.eventHidden and Q.eventHidden(step.quest, world)) then
    absent = nil
    return false
  end
  if type(world.x) ~= "number" or type(world.y) ~= "number" then
    absent = nil
    return false
  end
  local hasGiver = (step.where and step.where.npc and step.where.npc ~= "")
    or (ns.Planner and ns.Planner.npcIdsForStep and #(ns.Planner.npcIdsForStep(step) or {}) > 0)
  if not hasGiver or Availability.isConfirmed(step.quest) or Availability.getMark(step.quest)
    or Availability.inLogOrDone(step.quest, world) then
    absent = nil
    return false
  end
  local yards = ns.Planner and ns.Planner.stepYards and ns.Planner.stepYards(step, world) or 4000
  if yards > Availability.ABSENT_YARDS or giverVisible(step) then
    absent = nil
    return false
  end
  if not absent or absent.quest ~= step.quest then
    absent = { quest = step.quest, dwell = 0, last = now }
    return false
  end
  local gap = math.min(math.max(now - absent.last, 0), Availability.ABSENT_MAX_GAP)
  absent.last = now
  local C = ns.Compat
  if world.inCombat or (C and C.inCombat and C.inCombat())
    or (C and C.unitIsDead and C.unitIsDead("player") == true)
    or (C and C.isGhost and C.isGhost()) then
    return false
  end
  absent.dwell = absent.dwell + gap
  if absent.dwell < Availability.ABSENT_SECONDS then
    return false
  end
  absent = nil
  local ids = ns.Planner and ns.Planner.npcIdsForStep and ns.Planner.npcIdsForStep(step)
  absentMarks[step.quest] = {
    reason = "not-offered",
    via = "absent",
    at = now,
    level = world.level,
    -- 0.17.41: the giver the step points at, not the first listed one.
    npc = (step.where and step.where.npcId) or (type(ids) == "table" and ids[1]) or nil,
    npcName = step.where and step.where.npc,
  }
  return true
end
