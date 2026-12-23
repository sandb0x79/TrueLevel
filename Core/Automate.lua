--[[
  Auto-accept and auto-turn-in.

  Default: accept route quests, turn in when there is no reward choice.
  Shift pauses. Combat and lockdown skip. Never accept party-share /
  escort prompts (QUEST_ACCEPT_CONFIRM) or quests that cost gold.
  Calls only unprotected quest/gossip APIs from our event frame.
]]

local ns = TrueLevel
local Automate = {}
ns.Automate = Automate

function Automate.acceptMode()
  local m = ns.Settings and ns.Settings.get("autoAccept")
  if m == "off" or m == false then
    return "off"
  end
  if m == "all" then
    return "all"
  end
  return "route"
end

function Automate.turninEnabled()
  local v = ns.Settings and ns.Settings.get("autoTurnin")
  if v == nil then
    return true
  end
  return v and true or false
end

function Automate.autoPickReward()
  return ns.Settings and ns.Settings.get("autoPickReward") and true or false
end

function Automate.isRouteQuest(questID, result)
  if not questID or not result then
    return false
  end
  local function hit(st)
    return st and st.quest == questID
  end
  if hit(result.current) or hit(result.next) then
    return true
  end
  local lists = { result.pickups, result.whyList }
  for li = 1, #lists do
    local list = lists[li]
    if type(list) == "table" then
      for i = 1, #list do
        local st = list[i]
        if st and (st.quest == questID or (st.step and st.step.quest == questID)) then
          return true
        end
      end
    end
  end
  return false
end

-- The route's step for `questID` (current, next, pickups, whyList; an
-- accept step first), or nil. Its level and chain facts feed the
-- below-cutoff check, so a guide-only level is not read as level 0.
function Automate.routeStep(questID, result)
  if not questID or not result then
    return nil
  end
  local found
  local function look(st)
    if type(st) == "table" and st.quest == nil and type(st.step) == "table" then
      st = st.step
    end
    if type(st) == "table" and st.quest == questID and (not found or (found.kind ~= "accept" and st.kind == "accept")) then
      found = st
    end
  end
  look(result.current)
  look(result.next)
  local lists = { result.pickups, result.whyList }
  for li = 1, #lists do
    local list = lists[li]
    if type(list) == "table" then
      for i = 1, #list do
        look(list[i])
      end
    end
  end
  return found
end

local STEP_FACTS = { "qlevel", "chainIndex", "chainLength", "chainRestXP", "chainLastQlevel", "classQuest" }

-- Copies the route step's level and chain facts into a ctx (fields the
-- caller already set win).
function Automate.copyStepFacts(ctx, step)
  if not step then
    return ctx
  end
  for i = 1, #STEP_FACTS do
    local k = STEP_FACTS[i]
    if ctx[k] == nil then
      ctx[k] = step[k]
    end
  end
  return ctx
end

-- Pure decision. ctx fields: shift, combat, sharePrompt, gold, skipped,
-- elite, unavailable, route, mode, numChoices, autoPick, class, race.
function Automate.shouldAccept(questID, ctx)
  ctx = ctx or {}
  if not questID then
    return false, "no-quest"
  end
  if ctx.shift then
    return false, "shift"
  end
  if ctx.combat then
    return false, "combat"
  end
  if ctx.sharePrompt then
    return false, "share"
  end
  if (ctx.gold or 0) > 0 then
    return false, "gold"
  end
  if ctx.skipped then
    return false, "skipped"
  end
  if ctx.unavailable then
    return false, "unavailable"
  end
  -- 0.14.0: never another class's or race's quest, in any mode. Unknown
  -- class or race (secret, missing) means no filter.
  if ns.QuestDB and ns.QuestDB.classRaceOk
    and not ns.QuestDB.classRaceOk(questID, { class = ctx.class, race = ctx.race }) then
    return false, "class"
  end
  -- 0.17.50: never a battleground quest, in any mode, on the route or not
  -- (QuestDB.isBattleground, the planner's own predicate). A hand accept
  -- does not come through here.
  if ns.QuestDB and ns.QuestDB.isBattleground and ns.QuestDB.isBattleground(questID) then
    return false, "battleground"
  end
  -- 0.17.51: the same for an Ahn'Qiraj War Effort quest (QuestDB.isWarEffort).
  if ns.QuestDB and ns.QuestDB.isWarEffort and ns.QuestDB.isWarEffort(questID) then
    return false, "war effort"
  end
  -- 0.17.59: and for a quest Questie hides on Forever (QuestDB.isQuestieHidden).
  if ns.QuestDB and ns.QuestDB.isQuestieHidden and ns.QuestDB.isQuestieHidden(questID) then
    return false, "not on Forever"
  end
  local mode = ctx.mode or Automate.acceptMode()
  if mode == "off" then
    return false, "off"
  end
  -- 0.17.53: ctx.dungeon (a dungeon quest) is always refused here; an
  -- elite quest only solo (ctx.party false). A hand accept still works.
  if (ctx.dungeon or (ctx.elite and not ctx.party)) and mode ~= "all" then
    return false, "elite"
  end
  -- Red (+4 or more, or above Max quest level above you + 1) is never
  -- auto-accepted, even on the route.
  local player = ctx.level
  if not player and ns.lastWorld then
    player = ns.lastWorld.level
  end
  if player and ns.Planner and ns.Planner.isDeferred then
    local step = { kind = "accept", quest = questID, qlevel = ctx.qlevel }
    if ns.Planner.isDeferred(step, { level = player }) then
      return false, "over-level"
    end
  end
  -- Max quest level below you: route mode never takes a pickup the planner
  -- cut as too low (a chain opener whose chain ends in range is fine).
  -- "all" mode takes anything, as before.
  -- Reads ctx.level only (routeCtx fills it from the live world). The
  -- step carries the route step's level and chain facts (routeCtx copies
  -- them), so Planner.isBelowCutoff sees what the planner saw; class
  -- quests are exempt inside that one predicate.
  if mode ~= "all" and ctx.level and ns.Planner and ns.Planner.isBelowCutoff then
    local step = {
      kind = "accept", quest = questID, qlevel = ctx.qlevel,
      chainIndex = ctx.chainIndex, chainLength = ctx.chainLength,
      chainRestXP = ctx.chainRestXP, chainLastQlevel = ctx.chainLastQlevel,
      classQuest = ctx.classQuest,
    }
    if ns.Planner.isBelowCutoff(step, { level = ctx.level }) then
      return false, "under-level"
    end
  end
  if mode == "all" then
    return true, "all"
  end
  if ctx.route then
    return true, "route"
  end
  return false, "not-route"
end

function Automate.shouldTurnin(questID, ctx)
  ctx = ctx or {}
  if not questID then
    return false, "no-quest"
  end
  if ctx.shift then
    return false, "shift"
  end
  if ctx.combat then
    return false, "combat"
  end
  if (ctx.gold or 0) > 0 then
    return false, "gold"
  end
  local on = ctx.turnin
  if on == nil then
    on = Automate.turninEnabled()
  end
  if not on then
    return false, "off"
  end
  local n = ctx.numChoices or 0
  if n > 1 then
    if ctx.autoPick or Automate.autoPickReward() then
      return true, "pick-reward"
    end
    return false, "choices"
  end
  return true, "turnin"
end

function Automate.pickRewardIndex(choices)
  if type(choices) ~= "table" or #choices == 0 then
    return 1
  end
  local best, idx = -1, choices[1].index or 1
  for i = 1, #choices do
    local sell = tonumber(choices[i].sell) or 0
    local ii = choices[i].index or i
    if sell > best then
      best = sell
      idx = ii
    end
  end
  return idx
end

local function liveCtx(extra)
  extra = extra or {}
  local C = ns.Compat
  extra.shift = extra.shift or (C and C.shiftDown and C.shiftDown())
  extra.combat = extra.combat or (C and ((C.inCombat and C.inCombat()) or (C.inCombatLockdown and C.inCombatLockdown())))
  extra.gold = extra.gold or (C and C.questMoneyRequired and C.questMoneyRequired()) or 0
  return extra
end

local function routeCtx(questID, extra)
  extra = liveCtx(extra)
  local world = ns.lastWorld or {}
  local result = ns.lastResult
  extra.route = extra.route or Automate.isRouteQuest(questID, result)
  extra.level = extra.level or world.level
  Automate.copyStepFacts(extra, Automate.routeStep(questID, result))
  local C = ns.Compat
  extra.class = extra.class or world.class or (C and C.playerClass and C.playerClass())
  extra.race = extra.race or world.race or (C and C.playerRace and C.playerRace())
  -- 0.17.53: a dungeon quest is never auto-accepted outside "all"; an
  -- elite one (guide step, DB/Elite.lua) only while in a party.
  if extra.dungeon == nil and ns.QuestDB and ns.QuestDB.isDungeon then
    extra.dungeon = ns.QuestDB.isDungeon(questID)
  end
  if extra.elite == nil and ns.Planner and ns.Planner.isEliteStep then
    extra.elite = ns.Planner.isEliteStep(Automate.routeStep(questID, result) or { quest = questID }, world)
  end
  if extra.party == nil and ns.Planner and ns.Planner.inParty then
    extra.party = ns.Planner.inParty(world)
  end
  local guide = ns.App and ns.App.activeGuide and ns.App:activeGuide(world)
  local p
  if guide and ns.Progress then
    p = ns.Progress.forGuide(guide.id)
    extra.skipped = extra.skipped or (p and p.skippedQuests and p.skippedQuests[questID])
  end
  -- A pickup of a skipped zone is left to the player, like a skipped quest.
  if not extra.skipped and ns.Planner and ns.Planner.pickupZoneSkipped then
    local where = ns.QuestDB and ns.QuestDB.starterWhere(questID, world) or { mapID = world.mapID }
    extra.skipped = ns.Planner.pickupZoneSkipped(questID, where, world) and true or nil
  end
  if ns.Availability then
    local why = ns.Availability.pickupBlocked(questID, world, p)
    -- The NPC offering this exact quest is ground truth: a "skill" or
    -- "event" verdict (DB inference) does not outweigh it.
    if (why == "skill" or why == "event") and C and C.dialogQuestID and C.dialogQuestID() == questID then
      why = nil
    end
    extra.unavailable = extra.unavailable or (why and true or false)
  end
  return extra
end

Automate.routeCtx = routeCtx

function Automate.onDetail()
  local C = ns.Compat
  if not C then
    return false
  end
  local questID = C.dialogQuestID and C.dialogQuestID()
  if not questID then
    return false
  end
  local ok = Automate.shouldAccept(questID, routeCtx(questID))
  if not ok or not C.acceptQuest then
    return false
  end
  C.acceptQuest()
  return true
end

-- questID of the route step whose title matches, for lists that carry only
-- titles. Same case-insensitive title match as Availability.gossipHasQuest.
-- Ambiguity guards (0.12.1): the title must appear on exactly one offered
-- entry (entries) and match exactly one distinct route quest, else nil.
local function questIdByTitle(title, result, entries)
  if type(title) ~= "string" or not result or not ns.Availability then
    return nil
  end
  local want = title:lower()
  local same = 0
  for i = 1, #(entries or {}) do
    local t = entries[i] and entries[i].title
    if type(t) == "string" and t:lower() == want then
      same = same + 1
    end
  end
  if same > 1 then
    return nil
  end
  local found, count = nil, 0
  local function try(st)
    if st and st.quest and ns.Availability.gossipHasQuest({ { title = title } }, nil, st.title) then
      if st.quest ~= found then
        found = st.quest
        count = count + 1
      end
    end
  end
  try(result.current)
  try(result.next)
  local lists = { result.pickups, result.whyList }
  for li = 1, #lists do
    local list = lists[li]
    if type(list) == "table" then
      for i = 1, #list do
        try(list[i])
        try(list[i] and list[i].step)
      end
    end
  end
  if count == 1 then
    return found
  end
  return nil
end

-- kind is "gossip" or "greeting" (from Events); it picks the Compat list
-- and the select call.
function Automate.onGossip(kind)
  local C = ns.Compat
  if not C or not C.availableQuests then
    return false
  end
  local available = C.availableQuests(kind)
  local active = C.activeQuests and C.activeQuests(kind) or {}
  local result = ns.lastResult
  local did = false
  for i = 1, #available do
    local q = available[i]
    local id = q and (q.questID or questIdByTitle(q.title, result, available))
    if id and Automate.shouldAccept(id, routeCtx(id)) then
      if C.selectAvailableQuest then
        C.selectAvailableQuest(id, q.index, kind)
        did = true
        break
      end
    end
  end
  if not did and Automate.turninEnabled() then
    for i = 1, #active do
      local q = active[i]
      local id = q and (q.questID or questIdByTitle(q.title, result, active))
      -- Only turn in an entry whose log entry is complete; an incomplete
      -- one is skipped so a complete one later in the list still goes.
      local complete = id and C.questIsComplete and C.questIsComplete(id)
      if id and complete and Automate.shouldTurnin(id, routeCtx(id, { turnin = true })) then
        if C.selectActiveQuest then
          C.selectActiveQuest(id, q.index, kind)
          did = true
          break
        end
      end
    end
  end
  return did
end

function Automate.onProgress()
  local C = ns.Compat
  if not C then
    return false
  end
  if C.isQuestCompletable and not C.isQuestCompletable() then
    return false
  end
  local questID = C.dialogQuestID and C.dialogQuestID()
  local ok = Automate.shouldTurnin(questID or 0, routeCtx(questID, { turnin = true }))
  if not ok or not C.completeQuest then
    return false
  end
  C.completeQuest()
  return true
end

function Automate.onComplete()
  local C = ns.Compat
  if not C then
    return false
  end
  local n = C.numQuestChoices and C.numQuestChoices() or 0
  local questID = C.dialogQuestID and C.dialogQuestID()
  local ctx = routeCtx(questID, { turnin = true, numChoices = n })
  local ok, why = Automate.shouldTurnin(questID or 0, ctx)
  if not ok or not C.getQuestReward then
    return false
  end
  local idx = 1
  if why == "pick-reward" and C.questChoiceValues then
    idx = Automate.pickRewardIndex(C.questChoiceValues())
  elseif n <= 1 then
    idx = n == 1 and 1 or 0
  end
  C.getQuestReward(idx)
  return true
end
