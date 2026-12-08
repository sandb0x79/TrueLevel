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
end

function Availability.getMark(questID)
  local db = charDB()
  if not db or not questID then
    return nil
  end
  return db.unavailable[questID]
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
  db.confirmed[questID] = true
  if db.unavailable[questID] then
    db.unavailable[questID] = nil
  end
end

function Availability.unmark(questID)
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

-- Why this pickup cannot be taken. Nil if it looks takeable (or already in log).
-- `progress` (optional): /tl skip'd prerequisites count as met.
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
    -- One shared gate (QuestDB.prereqsOpen): skips count, a live offer wins.
    if Q.prereqsOpen and not Q.prereqsOpen(questID, world, progress and progress.skippedQuests) then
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
    -- Levelling past it can unlock the offer, so the mark lapses on level-up.
    if (mark.reason or "not-offered") == "not-offered" and mark.level and world.level
      and world.level > mark.level then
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
  if why == "breadcrumb" or why == "exclusive" or why == "not-offered" then
    return why
  end
  return nil
end

-- Accepts this NPC should be offering. A quest already marked "not-offered"
-- is still listed, so a later offer can confirm it and clear the mark.
local function pendingAcceptsForNpc(npcId, npcName, guide, world, progress)
  local out = {}
  if not guide or not guide.steps then
    return out
  end
  for i = 1, #guide.steps do
    local step = guide.steps[i]
    if step.kind == "accept" and step.quest then
      local blocked = Availability.pickupBlocked(step.quest, world, progress)
      if not blocked or blocked == "not-offered" then
        local match = false
        if npcId and ns.Planner and ns.Planner.npcIdsForStep then
          local ids = ns.Planner.npcIdsForStep(step)
          if type(ids) == "table" then
            for j = 1, #ids do
              if ids[j] == npcId then
                match = true
                break
              end
            end
          end
        end
        if not match and npcName and step.where and step.where.npc then
          match = string.lower(npcName) == string.lower(step.where.npc)
        end
        if match then
          out[#out + 1] = step
        end
      end
    end
  end
  return out
end

-- Gossip / greeting / detail: confirm offered pickups, mark missing ones.
-- Returns true if anything was newly marked unavailable.
--
-- fullList is true only for GOSSIP_SHOW / QUEST_GREETING, where `available`
-- is the NPC's whole offer list. A QUEST_DETAIL view shows one quest, so it
-- can confirm that quest but never mark the others. An empty list is not
-- evidence either (stale API, or the list had not populated yet): it only
-- remembers the NPC for proximityMiss.
function Availability.onDialogue(world, available, npcId, npcName, dialogQuestID, fullList)
  world = world or ns.lastWorld or {}
  available = available or {}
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
  local canMark = fullList and #available > 0
  for i = 1, #pending do
    local step = pending[i]
    local offered = Availability.gossipHasQuest(available, step.quest, step.title)
      or (dialogQuestID and dialogQuestID == step.quest)
    if offered then
      Availability.confirm(step.quest)
      anyOffered = true
    elseif canMark then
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
  local ids = ns.Planner and ns.Planner.npcIdsForStep and ns.Planner.npcIdsForStep(step)
  local match = false
  if npcId and type(ids) == "table" then
    for i = 1, #ids do
      if ids[i] == npcId then
        match = true
        break
      end
    end
  end
  if not match and npcName and step.where and step.where.npc then
    match = string.lower(npcName) == string.lower(step.where.npc)
  end
  if not match then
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
