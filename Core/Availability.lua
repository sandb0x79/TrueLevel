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
-- 0.17.46: spots of a several-spot giver already dwelt at without seeing
-- it. questID -> { at, keys = { [spotKey] = true } }; the same
-- session-only life as absentMarks, and the TTL runs from the latest check.
local spotChecks = {}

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
  spotChecks[questID] = nil
  db.confirmed[questID] = true
  if db.unavailable[questID] then
    db.unavailable[questID] = nil
  end
end

-- How many quests this world reads as turned in. A "not-offered" mark is
-- stamped with it, and for a quest that lists a prerequisite it lapses once
-- it grows (pickupBlocked): a turn-in may have opened the prerequisite the
-- giver was waiting on. Cached per
-- completed table (Snapshot builds a fresh one each capture).
local doneCounts = setmetatable({}, { __mode = "k" })
function Availability.doneCount(world)
  local set = world and world.completed
  if type(set) ~= "table" then
    return nil
  end
  local n = doneCounts[set]
  if not n then
    n = 0
    for _ in pairs(set) do
      n = n + 1
    end
    doneCounts[set] = n
  end
  return n
end

-- Forget an old offer. Only a full offer list without the quest calls this
-- (onDialogue); weaker signals (no window, absent giver) leave it alone.
function Availability.unconfirm(questID)
  local db = charDB()
  if db and questID then
    db.confirmed[questID] = nil
  end
end

function Availability.unmark(questID)
  if questID then
    absentMarks[questID] = nil
    spotChecks[questID] = nil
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
    done = extra.done,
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

-- Does this QuestDB row list a prerequisite (q[14] any-of or q[15] all-of,
-- the lists QuestDB.prereqsMet reads)? A row with none cannot be opened by
-- a turn-in, so its "not-offered" mark keeps across turn-ins.
local function listsPrereq(row)
  if not row then
    return false
  end
  for _, i in ipairs({ 14, 15 }) do
    if type(row[i]) == "table" and #row[i] > 0 then
      return true
    end
  end
  return false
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
    local notOffered = (mark.reason or "not-offered") == "not-offered"
    local row = Q and Q.row and Q.row(questID)
    local hasPrereq = listsPrereq(row)
    -- A "not-offered" mark is a snapshot of one conversation at one level.
    -- Levelling past it can unlock the offer, so the mark lapses on level-up,
    -- but only when the player was below the quest's min level when marked
    -- (or the quest has no DB row). 0.17.60: this holds for every quest. A
    -- mark taken at or above min level on a quest with no listed
    -- prerequisite (Chef Grual's Seasoned Wolf Kabobs, marked at 23) keeps
    -- until a real offer from the giver confirms it (Availability.confirm).
    local minL = row and row[3]
    if notOffered and mark.level and world.level and world.level > mark.level
      and (type(minL) ~= "number" or mark.level < minL) then
      Availability.unmark(questID)
      return nil
    end
    -- A turn-in since the mark may have satisfied a prerequisite the giver
    -- was holding the quest on, so the mark lapses when the completed count
    -- grows past its stamp (an old mark with no stamp keeps). Only a quest
    -- that lists a prerequisite can open that way: Chef Grual's Seasoned
    -- Wolf Kabobs lists none and must not come back after every turn-in. A
    -- breadcrumb whose target is done never gets here: breadcrumbGone
    -- answers first.
    local nowDone = mark.done and notOffered and hasPrereq
      and Availability.doneCount(world)
    if nowDone and nowDone > mark.done then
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
  -- 0.17.55: by NPC id, wherever the map index files the NPC's spawn.
  if npcId and Q and Q.startedByNpc and Q.eligible then
    local ids = Q.startedByNpc(npcId)
    for i = 1, #ids do
      local id = ids[i]
      if not seen[id] and Q.eligible(id, world) and not (Q.isDungeon and Q.isDungeon(id))
        and not (Q.isBattleground and Q.isBattleground(id))
        and not (Q.isWarEffort and Q.isWarEffort(id))
        and not (Q.isQuestieHidden and Q.isQuestieHidden(id))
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
-- frameOnly is true when fullList came from a quest frame opened with no
-- list first: it may mark, but never voids an old offer (unconfirm).
function Availability.onDialogue(world, available, npcId, npcName, dialogQuestID, fullList, emptyChecked,
    frameOnly)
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
  -- Only a gossip / greeting list whose absence of the quest is certain
  -- voids an old offer: a re-read empty list, or entries carrying quest ids
  -- (an id match was possible). A titles-only list can miss on a title
  -- mismatch, and a quest frame opened straight from the NPC (frameOnly)
  -- may show one quest of several, so neither overrules a confirmation.
  local idsSeen = false
  for i = 1, #available do
    if type(available[i]) == "table" and available[i].questID then
      idsSeen = true
      break
    end
  end
  local canUnconfirm = canMark and not frameOnly
    and (idsSeen or (#available == 0 and emptyChecked == true))
  local done = Availability.doneCount(world)
  for i = 1, #pending do
    local step = pending[i]
    local offered = Availability.gossipHasQuest(available, step.quest, step.title)
      or (dialogQuestID and dialogQuestID == step.quest)
    if offered then
      Availability.confirm(step.quest)
      anyOffered = true
    elseif canMark and not Availability.inLogOrDone(step.quest, world) then
      -- A quest in the log or turned in is not an offer either way.
      -- 0.17.55: the giver's whole list without it is a newer answer than
      -- an old offer, so the confirmation lapses here (The Hermit, offered
      -- once beside Deliveries to Sven, then gone once Supplies from
      -- Darkshire was done). A later offer confirms it again. Only a list
      -- that could have matched by id (canUnconfirm, above) does this.
      if canUnconfirm then
        Availability.unconfirm(step.quest)
      end
      if Availability.mark(step.quest, "not-offered", {
        level = world.level,
        done = done,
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
      done = Availability.doneCount(world),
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
    done = Availability.doneCount(world),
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
    done = w.done,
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
      local where = (m.spots and m.spots > 1) and ("at any of its " .. m.spots .. " spots") or "at the spot"
      lines[#lines + 1] = (m.npcName or "The giver") .. " was not " .. where .. ": " .. title
        .. " set aside for up to 10 min (see them, talk to them, change zone or level up to bring it back)"
    end
  end
  -- 0.17.46: a several-spot giver still being looked for.
  ids = {}
  for id in pairs(spotChecks) do
    ids[#ids + 1] = id
  end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local c = Availability.spotCheck(id)
    if c and not absentMark(id) then
      local title = ns.QuestDB and ns.QuestDB.row and ns.QuestDB.row(id)
      title = title and title[1] or ("quest " .. tostring(id))
      lines[#lines + 1] = (c.npcName or "The giver") .. " was not at " .. c.count .. " of its "
        .. c.total .. " spots: " .. title .. " points at the next nearest spot"
    end
  end
  return lines
end

--[[
  Giver not there (0.17.39, every NPC giver since 0.17.46).

  Standing next to the spot of the current accept step's giver proves
  nothing by itself, and the game gives no NPC positions. What an addon can
  see is units: the target, the mouseover, the NPC you talk to, the focus
  and the nameplates. So "not present" means: out of combat, within
  ABSENT_YARDS of the giver's spot for the dwell (absentDwell) of samples,
  and the giver never showed up as any of those units. Seeing the giver at
  any sample starts the clock over.

  0.17.46: every pickup whose giver is an NPC is watched (objects and item
  starts are not; they cannot be seen as units). A giver the data places at
  several spots in this zone (Mouse, N[6271], four Westfall spots) is
  looked for spot by spot: a miss marks the spots near you checked
  (spotChecks near the top) and the planner points the step at the giver's
  nearest unchecked spot (repointGiver). Only when every known spot in the
  zone is checked, or the giver has one spot, is the pickup set aside
  ("not-offered" via "absent") and the planner moves on.

  Dwell: ABSENT_SECONDS (20 s) for an event pickup only; every ordinary
  giver gets ABSENT_STATIC_SECONDS (45 s) per spot, one spot or several,
  because friendly nameplates are often off and a present giver must then
  be targeted, moused over or talked to before it counts as seen. A player
  who came for the quest does one of those well inside 45 s. A real giver
  set aside hides real work, so the watch errs toward not marking.

  Guards: never a pickup the event gate already hides. Marks and checked
  spots live in session memory, lapse after ABSENT_TTL, and are dropped on a
  zone change, a level-up, talking to the giver, or seeing the giver as any
  unit above (absentSeen, every sample, whatever the current step); they
  are never saved and never sent to the recorder. Dwell does not count in
  combat, dead, as a ghost, without a position, or while any NPC or service
  window is open (gossip, quest, merchant, trainer, flight map, mail, bank,
  auction, trade): the player is busy with someone else then. Core/Crowd.lua's 2 s
  ticker drives the samples. The clock is dropped whenever the current step
  is not that same open pickup any more.
]]
Availability.ABSENT_YARDS = 30
Availability.ABSENT_SECONDS = 20
Availability.ABSENT_STATIC_SECONDS = 45
-- A gap between samples (loading screen, paused ticker) adds at most this.
Availability.ABSENT_MAX_GAP = 5

local absent = nil -- { quest, dwell, last, spots }

function Availability.absentReset()
  absent = nil
end

-- Forget every absent mark, checked spot and the running clock (zone
-- change, level-up).
function Availability.absentClear()
  absent = nil
  absentMarks = {}
  spotChecks = {}
end

function Availability.absentState()
  return absent
end

-- Seconds of dwell before a miss counts: see the block comment above.
function Availability.absentDwell(isEvent)
  if isEvent then
    return Availability.ABSENT_SECONDS
  end
  return Availability.ABSENT_STATIC_SECONDS
end

-- The units the client lets us see right now, as { id, name } pairs.
local function visibleNpcs()
  local C = ns.Compat
  local out = {}
  if not C then
    return out
  end
  local units = { "target", "mouseover", "npc", "focus" }
  local plates = C.nameplateUnits and C.nameplateUnits() or {}
  for i = 1, #plates do
    units[#units + 1] = plates[i]
  end
  for i = 1, #units do
    local u = units[i]
    if C.unitExists and C.unitExists(u) == true then
      local id = C.unitNpcId and C.unitNpcId(u)
      local name = C.unitName and C.safeString and C.safeString(C.unitName(u))
      if id or name then
        out[#out + 1] = { id = id, name = name }
      end
    end
  end
  return out
end

local function anyVisible(step, seen)
  for i = 1, #seen do
    if stepGiverMatches(step, seen[i].id, seen[i].name) then
      return true
    end
  end
  return false
end

-- Drops every absent mark and checked-spot set whose giver is in view now.
-- Returns true when it dropped any (the caller re-plans).
function Availability.absentSeen(seen)
  if next(absentMarks) == nil and next(spotChecks) == nil then
    return false
  end
  seen = seen or visibleNpcs()
  if #seen == 0 then
    return false
  end
  local dropped = false
  for _, set in ipairs({ absentMarks, spotChecks }) do
    for q, m in pairs(set) do
      local probe = { kind = "accept", quest = q, where = { npc = m.npcName } }
      if anyVisible(probe, seen) then
        absentMarks[q] = nil
        spotChecks[q] = nil
        dropped = true
      end
    end
  end
  return dropped
end

-- An NPC gives this pickup (not an object or an item). A quest the data
-- knows with no NPC giver is an object or item start; a guide step with
-- no data row counts when it names an NPC.
local function npcGiver(step)
  local ids = ns.Planner and ns.Planner.npcIdsForStep and ns.Planner.npcIdsForStep(step)
  if type(ids) == "table" and #ids > 0 then
    return true
  end
  if step.where and step.where.npcId then
    return true
  end
  local q = ns.QuestDB and ns.QuestDB.row and ns.QuestDB.row(step.quest)
  if q then
    return false
  end
  return step.where and step.where.npc and step.where.npc ~= "" and true or false
end

local function spotKey(s)
  return string.format("%s:%d:%d", tostring(s.mapID), math.floor(s.x * 10 + 0.5), math.floor(s.y * 10 + 0.5))
end

local function spotYards(s, from)
  if not ns.Planner or not ns.Planner.stepYards then
    return 4000
  end
  return ns.Planner.stepYards({ where = s }, from, from)
end

local function giverSpots(quest, world)
  local Q = ns.QuestDB
  return Q and Q.starterSpots and Q.starterSpots(quest, world) or {}
end

-- The live checked-spot set for a pickup ({ at, keys, npcName, total,
-- count }), or nil once it lapsed (ABSENT_TTL from the latest check).
function Availability.spotCheck(questID)
  local c = questID and spotChecks[questID]
  if c and Availability.now() - c.at > Availability.ABSENT_TTL then
    spotChecks[questID] = nil
    return nil
  end
  if c then
    local n = 0
    for _ in pairs(c.keys) do
      n = n + 1
    end
    c.count = n
  end
  return c
end

-- A full dwell without the giver. Marks the spots near you (and near the
-- step's point) checked; with an unchecked spot left the step moves on to
-- it, else the pickup is set aside. Always returns true (re-plan).
local function absentMiss(step, world, now, spots)
  local q = step.quest
  local name = step.where and step.where.npc
  local c = Availability.spotCheck(q) or { keys = {}, npcName = name }
  c.at, c.total = now, #spots
  local at = step.where and type(step.where.x) == "number" and step.where or nil
  local matched = false
  for i = 1, #spots do
    local s = spots[i]
    if spotYards(s, world) <= Availability.ABSENT_YARDS
      or (at and spotYards(s, { mapID = at.mapID or world.mapID, x = at.x, y = at.y }) <= Availability.ABSENT_YARDS) then
      c.keys[spotKey(s)] = true
      matched = true
    end
  end
  -- A step point no data spot sits near (a guide's own coords) still
  -- checks one spot of a several-spot giver, the one nearest the step's
  -- point, so the arrow moves on instead of setting the pickup aside.
  if #spots > 1 and not matched then
    local from = at and { mapID = at.mapID or world.mapID, x = at.x, y = at.y } or world
    local best, bestD
    for i = 1, #spots do
      local d = spotYards(spots[i], from)
      if not bestD or d < bestD then
        best, bestD = spots[i], d
      end
    end
    c.keys[spotKey(best)] = true
    matched = true
  end
  if #spots > 1 and matched then
    for i = 1, #spots do
      if not c.keys[spotKey(spots[i])] then
        spotChecks[q] = c
        return true
      end
    end
  end
  spotChecks[q] = nil
  local ids = ns.Planner and ns.Planner.npcIdsForStep and ns.Planner.npcIdsForStep(step)
  absentMarks[q] = {
    reason = "not-offered",
    via = "absent",
    at = now,
    level = world.level,
    -- 0.17.41: the giver the step points at, not the first listed one.
    npc = (step.where and step.where.npcId) or (type(ids) == "table" and ids[1]) or nil,
    npcName = name,
    spots = (#spots > 1 and matched) and #spots or nil,
  }
  return true
end

-- 0.17.46: an accept step whose giver has checked spots, pointed at the
-- giver's nearest unchecked spot in this zone (a copy; the step itself is
-- never changed). Any other step comes back as it is.
function Availability.repointGiver(step, world)
  if not step or step.kind ~= "accept" or not step.quest or not world then
    return step
  end
  local c = Availability.spotCheck(step.quest)
  if not c then
    return step
  end
  local best, bestD
  local spots = giverSpots(step.quest, world)
  for i = 1, #spots do
    local s = spots[i]
    if not c.keys[spotKey(s)] then
      local d = spotYards(s, world)
      if not bestD or d < bestD then
        best, bestD = s, d
      end
    end
  end
  local w = step.where
  if not best or (w and w.mapID == best.mapID and w.x == best.x and w.y == best.y) then
    return step
  end
  local copy = {}
  for k, v in pairs(step) do
    copy[k] = v
  end
  local where = {}
  for k, v in pairs(w or {}) do
    where[k] = v
  end
  where.mapID, where.x, where.y, where.npcId = best.mapID, best.x, best.y, best.npcId
  -- 0.17.61 (review): named by the one rule Areas uses (labelWhere).
  if ns.Areas and ns.Areas.labelWhere then
    ns.Areas.labelWhere(where, step.quest)
  else
    where.map = ns.QuestDB.mapName and ns.QuestDB.mapName(best.mapID) or where.map
  end
  -- 0.17.52: the checked spots own this aim; the nearest-spot re-aim
  -- (QuestDB.aimNearestSpot) must not send it back to a checked one.
  where.reaim, where.reaimCache = nil, nil
  local row = ns._QD and ns._QD.N and ns._QD.N[best.npcId]
  where.npc = (row and row[1]) or where.npc
  copy.where = where
  return copy
end

-- One sample. Returns true when it marked the pickup, checked a spot, or
-- dropped a mark because its giver came into view (the caller re-plans).
-- The unit read (visibleNpcs) is built only when a mark or checked spot
-- exists, or once the step gates below pass: Crowd's ticker exits cheap.
function Availability.absentTick(step, world, now)
  local seen = nil
  if next(absentMarks) ~= nil or next(spotChecks) ~= nil then
    seen = visibleNpcs()
  end
  local dropped = Availability.absentSeen(seen)
  if not step or step.kind ~= "accept" or not step.quest or step.itemStart or not world or not now then
    absent = nil
    return dropped
  end
  -- An event pickup the event gate already hides is not watched.
  local Q = ns.QuestDB
  local isEvent = Q and Q.eventOf and Q.eventOf(step.quest) and true or false
  if isEvent and Q.eventHidden and Q.eventHidden(step.quest, world) then
    absent = nil
    return dropped
  end
  if type(world.x) ~= "number" or type(world.y) ~= "number" then
    absent = nil
    return dropped
  end
  if not npcGiver(step) or Availability.isConfirmed(step.quest) or Availability.getMark(step.quest)
    or Availability.inLogOrDone(step.quest, world) then
    absent = nil
    return dropped
  end
  local yards = ns.Planner and ns.Planner.stepYards and ns.Planner.stepYards(step, world) or 4000
  if yards > Availability.ABSENT_YARDS then
    absent = nil
    return dropped
  end
  seen = seen or visibleNpcs()
  if anyVisible(step, seen) then
    absent = nil
    return dropped
  end
  if not absent or absent.quest ~= step.quest then
    absent = { quest = step.quest, dwell = 0, last = now, spots = giverSpots(step.quest, world) }
    return dropped
  end
  local gap = math.min(math.max(now - absent.last, 0), Availability.ABSENT_MAX_GAP)
  absent.last = now
  local C = ns.Compat
  if world.inCombat or (C and C.inCombat and C.inCombat())
    or (C and C.unitIsDead and C.unitIsDead("player") == true)
    or (C and C.isGhost and C.isGhost())
    or (C and C.dialogueOpen and C.dialogueOpen())
    or (C and C.serviceFrameOpen and C.serviceFrameOpen()) then
    return dropped
  end
  absent.dwell = absent.dwell + gap
  if absent.dwell < Availability.absentDwell(isEvent) then
    return dropped
  end
  local spots = absent.spots
  absent = nil
  return absentMiss(step, world, now, spots)
end
