local ns = TrueLevel

local frame = CreateFrame("Frame", "TrueLevelEventFrame")
ns.eventFrame = frame

local Events = {}
ns.Events = Events

local queued = false

-- Runs at the start of each sliced re-plan an event asked for.
local function autoResync()
  if ns.Settings.get("autoResync") then
    local guide = ns.App:activeGuide()
    local world = ns.lastWorld
    if guide and world then
      local progress = ns.Progress.forGuide(guide.id)
      local bad = ns.Engine.looksInconsistent(guide, world, progress)
      if bad then
        ns.Engine.resync(progress)
      end
    end
  end
end

-- 0.16.7: event bursts re-plan through App:requestResolve, which spreads
-- the work across frames (Core/Replan.lua) so a re-plan never hitches.
-- Accept / turn-in / progress re-plan at once (resolveNow) so automation
-- reads a fresh result.
local function doResolve(reason)
  ns.App:requestResolve(reason, autoResync)
end

local function queueResolve(reason)
  if queued then
    return
  end
  queued = true
  -- Coalesce quest-log / zone / level bursts. The re-plan itself is then
  -- sliced across frames by Core/Replan.lua.
  ns.Compat.after(0.15, function()
    queued = false
    doResolve(reason)
  end)
end

-- Accept / turn-in / progress / talking to a giver re-plan synchronously,
-- in this frame, so automation (Core/Automate.lua) reads a fresh
-- ns.lastResult. App:resolve cancels any sliced run in flight and drops a
-- queued rerun with it.
local function resolveNow(reason)
  queued = false
  autoResync()
  return ns.App:resolve(reason)
end

-- Last NPC seen per unit token. Mouseover and target fire many times a
-- second while the cursor sweeps a crowd; a resolve is only worth it when
-- the NPC under that token actually changed (matchesLiveNpc and the 30-yd
-- "Not here?" hint read these IDs). Players and empty space read as nil.
local lastUnitNpc = {}

function Events.unitChanged(unit)
  local C = ns.Compat
  local id = C and C.unitNpcId and C.unitNpcId(unit) or nil
  local key = id or false
  -- Players, objects and empty space have no NPC ID and all read as
  -- "no NPC", so sweeping the cursor over a crowd of players resolves
  -- nothing. Only a client without UnitGUID (a stub that cannot report
  -- NPC IDs at all) falls back to the unit name, so the name-matched
  -- pickups still react there; players are excluded even then.
  if id == nil and C and C.hasUnitGUID and not C.hasUnitGUID() then
    local isPlayer = C.unitIsPlayer and C.unitIsPlayer(unit)
    local name = not isPlayer and C.unitName and C.safeString(C.unitName(unit)) or nil
    key = name and ("name:" .. name) or false
  end
  local before = lastUnitNpc[unit]
  if before == nil then
    before = false
  end
  lastUnitNpc[unit] = key
  return key ~= before
end

-- Bag counts the planner reads come from world.itemCount (vendor reagents,
-- crafted turn-in items). Bag churn for anything else (loot, vendor trash,
-- consumables) cannot change a step, so it does not resolve.
function Events.bagsChanged()
  local world = ns.lastWorld
  if not world or type(world.itemCount) ~= "table" then
    return true
  end
  local C = ns.Compat
  if not C or not C.itemCount then
    return true
  end
  for itemId, had in pairs(world.itemCount) do
    if C.itemCount(itemId) ~= had then
      return true
    end
  end
  -- 0.13.0: food, water or ammo crossing a threshold changes a vendor stop.
  -- Last, because it reads the (2 s cached) bag scan; the item counts above
  -- are the cheap check.
  if ns.Vendor and ns.Vendor.needsChanged and ns.Vendor.needsChanged(world) then
    return true
  end
  return false
end

-- Cheap live view for proximityMiss on a target change: the last snapshot
-- plus a fresh position and unit IDs. A full Snapshot.capture here doubled
-- the quest-log scan on every target change.
local function liveWorld()
  local base = ns.lastWorld
  if not base then
    return nil
  end
  local w = {}
  for k, v in pairs(base) do
    w[k] = v
  end
  local C = ns.Compat
  if C then
    w.mapID = C.bestMapForPlayer and C.bestMapForPlayer() or w.mapID
    if w.mapID and C.playerMapXY then
      local x, y = C.playerMapXY(w.mapID)
      if x and y then
        w.x, w.y = ns.Util.toPercent(x, y)
      end
    end
    if C.unitNpcId then
      w.targetNpcId = C.unitNpcId("target")
      w.mouseoverNpcId = C.unitNpcId("mouseover")
    end
    if C.unitName then
      w.targetNpcName = C.unitName("target")
      w.mouseoverNpcName = C.unitName("mouseover")
    end
  end
  return w
end

-- Core/Crowd.lua samples from this view every 2 s.
Events.liveWorld = liveWorld

-- 0.12.0 leveling timer. Reads the clock, level, XP and AFK flag through
-- Compat and hands them to the pure Core/Timer.lua. `levelHint` is the
-- PLAYER_LEVEL_UP argument, which can be ahead of UnitLevel.
function Events.timerPoll(levelHint)
  local T, C = ns.Timer, ns.Compat
  local charDB = ns.charDB or TrueLevelCharDB
  if not T or not C or not charDB then
    return
  end
  ns.timerSession = ns.timerSession or T.newSession()
  local level = C.playerLevelOrNil()
  if type(levelHint) == "number" and (not level or levelHint > level) then
    level = levelHint
  end
  local xp, max = C.playerXP()
  T.update(ns.timerSession, T.db(charDB), {
    now = C.time(),
    epoch = C.epoch(),
    afk = C.unitIsAFK("player"),
    level = level,
    xp = xp,
    max = max,
    hint = levelHint,
    maxLevel = C.maxPlayerLevel(),
    atMax = C.atMaxLevel(),
  })
  if ns.UI and ns.UI.syncTimer then
    ns.UI:syncTimer()
  end
  -- 0.17.5 mount savings: the gold clock follows the timer's non-AFK
  -- seconds (arithmetic only, no client call).
  if ns.Mount and charDB then
    ns.Mount.tick(ns.Mount.session(), ns.Mount.db(charDB), ns.timerSession.active)
  end
end

-- The footer line refreshes on this beat between XP events.
Events.TIMER_SECONDS = 10

local handlers = {}
Events.handlers = handlers

handlers.ADDON_LOADED = function(name)
  if name ~= ns.addonName then
    return
  end
  ns.App:init()
end

local seenEnteringWorld = false

handlers.PLAYER_LOGIN = function()
  -- 0.17.0 suggestion log: a new session unless this is a quick reload.
  if ns.Stats and ns.charDB then
    ns.Stats.startSession(ns.Stats.db(ns.charDB), ns.Compat.epoch())
  end
  if ns.News and ns.accountDB then
    ns.News.onLogin(ns.accountDB, ns.freshAccountDB, ns.version)
  end
  queueResolve("login")
  if ns.Travel then
    ns.Compat.hookTakeTaxi(ns.Travel.onTakeTaxi)
  end
  if ns.Crowd then
    ns.Crowd.start()
  end
  -- 0.16.0 party sync: register the prefix, start the 1 s send ticker.
  if ns.Party then
    ns.Party.onChange = function()
      queueResolve("party")
    end
    ns.Party.start()
    ns.Party.onRoster()
  end
  Events.timerPoll()
  if not Events.timerTicker then
    Events.timerTicker = ns.Compat.newTicker(Events.TIMER_SECONDS, function()
      Events.timerPoll()
    end)
  end
  -- Other addons finish loading after PLAYER_LOGIN; one line, once.
  if ns.Coexist then
    ns.Compat.after(6, function()
      ns.Coexist.announce()
    end)
  end
end

-- 0.17.6: the combat flags come from the PLAYER_REGEN pair. A loading
-- screen or a /reload mid-fight can drop PLAYER_REGEN_ENABLED, and a
-- hidden arrow stops its own OnUpdate, so resync them from the client.
function Events.resyncCombat()
  local fighting = ns.Compat.inCombat()
  if ns.UI and ns.UI.onCombat then
    ns.UI:onCombat(fighting)
  end
  if ns.Arrow and ns.Arrow.onCombat then
    ns.Arrow:onCombat(fighting)
  end
  if ns.CleanupUI and ns.CleanupUI.onCombat then
    ns.CleanupUI:onCombat(fighting)
  end
end

-- 0.17.39: the calendar's day events arrive after Compat.openCalendar asks
-- for them; re-plan so event pickups appear once the holiday is known.
handlers.CALENDAR_UPDATE_EVENT_LIST = function()
  if ns.Compat.calendarInvalidate then
    ns.Compat.calendarInvalidate()
  end
  queueResolve("calendar")
end

handlers.PLAYER_ENTERING_WORLD = function()
  if ns.Snapshot and ns.Snapshot.rearmBulk then
    ns.Snapshot.rearmBulk()
  end
  -- 0.17.28: login, reload or a loading screen off a taxi: no flight is
  -- under way, so forget any taken node (a loading screen mid-flight keeps it).
  if ns.Travel and not ns.Compat.onTaxi() then
    ns.Travel.landed()
  end
  Events.resyncCombat()
  ns.Compat.after(0.4, function()
    if ns.MinimapButton and not ns.MinimapButton.button then
      ns.MinimapButton:create()
    end
    if not seenEnteringWorld then
      seenEnteringWorld = true
      local guide = ns.App:activeGuide()
      if guide then
        ns.Engine.resync(ns.Progress.forGuide(guide.id))
      end
    end
    ns.App:requestResolve("login")
  end)
end

-- 0.17.2: quest objective progress (a kill counts, an item looted counts)
-- marks the cached in-area spots near you checked, so the arrow moves on
-- to the next camp (UI/Arrow.lua markProgress). This replaces the combat
-- log, which this client blocks addons from (blocked-action popup).
local function arrowProgress(questID)
  local A = ns.Arrow
  if A and A.onProgress then
    A:onProgress(questID)
  end
end

-- 0.17.0 suggestion log: a quest progress signal (accept, turn-in,
-- objective update) marks the open record. Called before the re-plan
-- the same event triggers, so the record closes with it counted.
function Events.statsProgress(questID, hitOnly)
  local charDB = ns.charDB
  if not ns.Stats or not charDB or ns.Compat.isSecret(questID) then
    return
  end
  ns.Stats.onProgress(ns.Stats.db(charDB), tonumber(questID), ns.Compat.epoch(), hitOnly)
end

local function questEvent(reason)
  return function()
    queueResolve(reason)
  end
end

-- 0.17.73: the learned-spot bookkeeping on quest events runs protected, so
-- a value the recorder cannot read never stops the re-plan that follows.
-- A failure counts in Events.recorderErrors, shown by /tl blocked, and
-- prints one chat line the first time per name.
Events.recorderErrors = {}
local function recorderProgress(name, ...)
  local R = ns.Recorder
  if R and R[name] then
    local ok, err = pcall(R[name], ...)
    if not ok then
      local e = Events.recorderErrors[name]
      if not e then
        e = { count = 0, first = tostring(err) }
        Events.recorderErrors[name] = e
        if ns.print then
          ns.print("spot recorder error in " .. name .. " (see /tl blocked)")
        end
      end
      e.count = e.count + 1
    end
  end
end
Events.recorderProgress = recorderProgress

handlers.QUEST_ACCEPTED = function(a, b)
  recorderProgress("onQuestAccepted", a, b or a)
  recorderProgress("seedProgress", b or a)
  Events.statsProgress(b or a)
  return resolveNow("accept")
end
handlers.QUEST_TURNED_IN = function(questID)
  -- A turn-in changes completion: drop the cached per-id "not done" answers.
  if ns.Snapshot and ns.Snapshot.forgetNotDone then
    ns.Snapshot.forgetNotDone(questID)
  end
  recorderProgress("onQuestTurnedIn", questID)
  recorderProgress("forgetQuest", questID)
  Events.statsProgress(questID)
  return resolveNow("turnin")
end
local function dialogueNpc()
  local C = ns.Compat
  local world = ns.lastWorld or {}
  local npcId = world.talkNpcId or (C and C.unitNpcId and (C.unitNpcId("questnpc") or C.unitNpcId("npc") or C.unitNpcId("target")))
  local npcName = world.talkNpcName or (C and C.unitName and (C.unitName("questnpc") or C.unitName("npc") or C.unitName("target")))
  return npcId, npcName
end

-- True once a gossip or greeting list opened in the current NPC
-- interaction. A quest frame reached by clicking in that list shows one of
-- several offers; a quest frame that opens straight from the right-click
-- (no list first) is the NPC's whole offer: the client skips the list when
-- there is only one thing to show.
local listSeen = false
local interactionToken = 0
-- noteDialogue's empty-list re-check: seconds to wait, and a token that
-- any later window bumps so a stale re-check does nothing.
Events.EMPTY_LIST_RECHECK = 0.5
local emptyRecheckToken = 0

function Events.interactionEnded()
  listSeen = false
end

-- GOSSIP_CLOSED / QUEST_FINISHED: the gossip frame also closes when a click
-- in it opens the quest frame, so the interaction only ends when, a moment
-- later, no NPC window is open.
local function maybeInteractionEnded()
  interactionToken = interactionToken + 1
  local token = interactionToken
  ns.Compat.after(0.5, function()
    if token == interactionToken and not (ns.Compat.dialogueOpen and ns.Compat.dialogueOpen()) then
      Events.interactionEnded()
    end
  end)
end

-- Availability's view of a dialogue. reason: gossip, greeting, detail,
-- progress or complete.
local function noteDialogue(reason)
  local C = ns.Compat
  local world = ns.lastWorld or {}
  local npcId, npcName = dialogueNpc()
  local isList = reason == "gossip" or reason == "greeting"
  if isList then
    listSeen = true
    -- A list (re)opened: the interaction is live, cancel a pending end.
    interactionToken = interactionToken + 1
  end
  -- gossip and greeting are different frames with different APIs; detail
  -- has no list of its own, so it asks with no kind. Progress and complete
  -- frames list nothing.
  local available, answered = {}, false
  if reason ~= "progress" and reason ~= "complete" then
    local kind = isList and reason or nil
    if C and C.availableQuests then
      available, answered = C.availableQuests(kind)
      available = available or {}
    end
  end
  local dialogQuestID = C and C.dialogQuestID and C.dialogQuestID()
  -- Only gossip / greeting list every offer. A quest frame reached from
  -- that list shows one quest, so it may confirm that quest but must never
  -- mark the others missing. A quest frame opened directly from a real NPC
  -- (no list this interaction) IS the whole offer: just that one quest.
  local fullList = isList
  local frameOnly = false
  if not isList and not listSeen and dialogQuestID and C and C.unitNpcId
    and (C.unitNpcId("questnpc") or C.unitNpcId("npc")) then
    available = { { questID = dialogQuestID } }
    fullList = true
    -- It may mark the others, never void an old offer: the client can show
    -- one quest's detail for an NPC that has more (Availability.onDialogue).
    frameOnly = true
  end
  -- Any newer window voids a pending empty-list re-check.
  emptyRecheckToken = emptyRecheckToken + 1
  if ns.Availability and ns.Availability.onDialogue then
    ns.Availability.onDialogue(world, available, npcId, npcName, dialogQuestID, fullList, nil, frameOnly)
  end
  -- 0.17.33: what the last window said, for /tl probe.
  local last = {
    reason = reason, npcId = npcId, npcName = npcName,
    answered = answered, count = #available, recheck = "not needed",
  }
  Events.lastDialogue = last
  local canRecheck = answered and npcId and C and C.after and C.hasTimer and C.hasTimer()
  if isList and #available == 0 and not canRecheck then
    last.recheck = (not answered and "skipped: no list API answered")
      or (not npcId and "skipped: no NPC id") or "skipped: no timer"
  end
  -- 0.17.32: a gossip / greeting that lists no quest at all ("Greetings,
  -- traveler." from Eric Brighthammer) proves nothing at the event: the
  -- list may not have populated yet. Read it again a moment later; if the
  -- window is still open on the same NPC and still empty, that is the whole
  -- offer, so the giver's remaining pickups are marked not-offered.
  -- Only when the client actually answered and a real timer exists
  -- (Compat.after runs at once without one, which proves nothing).
  if isList and #available == 0 and canRecheck then
    local token = emptyRecheckToken
    last.recheck = "waiting"
    C.after(Events.EMPTY_LIST_RECHECK, function()
      if token ~= emptyRecheckToken then
        last.recheck = "voided by a newer window"
        return
      end
      if not (C.dialogueOpen and C.dialogueOpen()) then
        last.recheck = "window closed"
        return
      end
      if dialogueNpc() ~= npcId then
        last.recheck = "NPC changed"
        return
      end
      local again, againAnswered = {}, false
      if C.availableQuests then
        again, againAnswered = C.availableQuests(reason)
        again = again or {}
      end
      if not againAnswered then
        last.recheck = "re-read: no list API answered"
        return
      end
      local marked = ns.Availability.onDialogue(ns.lastWorld or world, again, npcId, npcName, nil, true,
        #again == 0)
      last.recheck = "re-read " .. #again .. " offers, " .. (marked and "marked pickups" or "nothing new marked")
      if marked then
        resolveNow("unavailable")
      end
    end)
  end
end

local function onDialogue(reason)
  noteDialogue(reason)
  if ns.Automate then
    if reason == "detail" and ns.Automate.onDetail then
      ns.Automate.onDetail()
    elseif (reason == "gossip" or reason == "greeting") and ns.Automate.onGossip then
      ns.Automate.onGossip(reason)
    end
  end
  return resolveNow(reason)
end

handlers.GOSSIP_SHOW = function()
  return onDialogue("gossip")
end
handlers.QUEST_GREETING = function()
  return onDialogue("greeting")
end
handlers.QUEST_DETAIL = function()
  return onDialogue("detail")
end
handlers.QUEST_PROGRESS = function()
  noteDialogue("progress")
  if ns.Automate and ns.Automate.onProgress then
    ns.Automate.onProgress()
  end
  return resolveNow("progress")
end
handlers.QUEST_ACCEPT_CONFIRM = function()
  -- Party-share / escort confirmation. Never auto-accept.
  return resolveNow("accept-confirm")
end
handlers.QUEST_REMOVED = function(questID)
  -- Abandoned or turned in: a re-accept starts from a fresh baseline.
  recorderProgress("forgetQuest", questID)
  return questEvent("removed")()
end
handlers.QUEST_LOG_UPDATE = function()
  -- 0.17.73: settles a learned spot whose objective the log shows late.
  recorderProgress("onLogUpdate")
  return questEvent("log")()
end
-- 0.17.31: a quest timer started, stopped or expired; the planner pins
-- the soonest running timer (Planner.timedStep).
handlers.QUEST_TIMERS_CHANGED = questEvent("timers")
handlers.QUEST_WATCH_UPDATE = function(questID)
  recorderProgress("onObjective", questID)
  Events.statsProgress(questID, true)
  arrowProgress(questID)
  return questEvent("watch")()
end
handlers.QUEST_LOG_CRITERIA_UPDATE = function(questID)
  recorderProgress("onObjective", questID)
  Events.statsProgress(questID)
  arrowProgress(questID)
  return questEvent("criteria")()
end
handlers.QUEST_COMPLETE = function()
  noteDialogue("complete")
  if ns.Automate and ns.Automate.onComplete then
    ns.Automate.onComplete()
  end
  return questEvent("complete-dialog")()
end
handlers.GOSSIP_CLOSED = maybeInteractionEnded
handlers.QUEST_FINISHED = maybeInteractionEnded

-- NPC windows outside the quest dialogue path. Each one voids the
-- no-dialogue watch in the dispatcher below.
Events.WINDOW_EVENTS = {
  MERCHANT_SHOW = true,
  TRAINER_SHOW = true,
  TAXIMAP_OPENED = true,
}
-- Windows that open only beside an NPC: each stores where the player
-- stands as that NPC's seen spot (Core/SeenSpots.lua).
Events.NPC_SPOT_EVENTS = {
  GOSSIP_SHOW = true,
  QUEST_GREETING = true,
  QUEST_DETAIL = true,
  QUEST_PROGRESS = true,
  QUEST_COMPLETE = true,
  MERCHANT_SHOW = true,
  TRAINER_SHOW = true,
  TAXIMAP_OPENED = true,
}
handlers.QUEST_AUTOCOMPLETE = questEvent("autocomplete")
handlers.PLAYER_LEVEL_UP = function(level)
  local newLevel = not ns.Compat.isSecret(level) and tonumber(level) or nil
  Events.timerPoll(newLevel)
  if ns.Trainer then
    local world = ns.lastWorld
    local text = ns.Trainer.levelUpText(world, newLevel or (world and world.level))
    if text then
      ns.print(text)
    end
  end
  -- 0.17.39: a level-up ends every absent-giver mark too.
  if ns.Availability and ns.Availability.absentClear then
    ns.Availability.absentClear()
  end
  return questEvent("level")()
end
-- 0.12.0 leveling timer. XP changes only feed the timer; they never
-- re-plan (quest and level events already do that).
handlers.PLAYER_XP_UPDATE = function(unit)
  if unit == nil or ns.Compat.safeString(unit) == "player" then
    Events.timerPoll()
  end
end
-- AFK on or off: close the interval under the old state right away.
handlers.PLAYER_FLAGS_CHANGED = function(unit)
  if unit == nil or ns.Compat.safeString(unit) == "player" then
    Events.timerPoll()
  end
end
-- Last tick before SavedVariables are written.
handlers.PLAYER_LOGOUT = function()
  Events.timerPoll()
end
local function onTrainer()
  local rec
  if ns.Trainer then
    rec = ns.Trainer.capture()
  end
  -- 0.17.5 mount savings: the riding price and whether riding is known.
  -- Trainer.capture skips profession trainers, so read the list here then.
  if ns.Mount then
    local services = rec and rec.services
    if not services and ns.Compat.trainerServices then
      services = ns.Compat.trainerServices()
    end
    ns.Mount.onTrainer(services)
  end
  return queueResolve("trainer")
end
handlers.TRAINER_SHOW = function()
  if ns.Trainer then
    ns.Trainer.windowOpen = true
  end
  return onTrainer()
end
handlers.TRAINER_UPDATE = onTrainer
-- A learned or unlearned profession changes which skill pickups are open.
-- 0.17.52: a learned spell also leaves the trainer reminder (the spellbook
-- is read again on the next resolve).
handlers.SPELLS_CHANGED = function()
  if ns.Trainer and ns.Trainer.forgetSpellbook then
    ns.Trainer.forgetSpellbook()
  end
  return queueResolve("spells")
end
handlers.LEARNED_SPELL_IN_TAB = handlers.SPELLS_CHANGED
local trainerClosed = questEvent("trainer")
handlers.TRAINER_CLOSED = function(...)
  if ns.Trainer then
    ns.Trainer.windowOpen = false
  end
  return trainerClosed(...)
end
-- 0.13.0 vendor stops: sell junk and repair at any merchant, learn where
-- it stands and what it sells; a re-plan on close picks up the changes.
handlers.MERCHANT_SHOW = function()
  if ns.Vendor then
    ns.Vendor.onMerchantShow()
  end
  -- 0.17.5 mount savings: a mount vendor's real price replaces the estimate.
  if ns.Mount then
    ns.Mount.onMerchant()
  end
end
-- 0.17.5 mount savings: count income and refresh the "Mount:" line. No
-- re-plan.
handlers.PLAYER_MONEY = function()
  if ns.Mount then
    ns.Mount.onMoney()
  end
end
handlers.MERCHANT_CLOSED = function()
  if ns.Vendor then
    ns.Vendor.onMerchantClosed()
  end
  return queueResolve("merchant")
end
handlers.UPDATE_INVENTORY_DURABILITY = function()
  if ns.Vendor and ns.Vendor.needsChanged(ns.lastWorld) then
    return queueResolve("durability")
  end
end
handlers.BAG_UPDATE_COOLDOWN = function()
  if ns.HearthButton then
    ns.HearthButton:updateCooldown()
  end
end
handlers.ZONE_CHANGED = questEvent("zone")
-- 0.17.39: a new zone ends every absent-giver mark (session marks only).
handlers.ZONE_CHANGED_NEW_AREA = function()
  if ns.Availability and ns.Availability.absentClear then
    ns.Availability.absentClear()
  end
  queueResolve("zone")
end
handlers.ZONE_CHANGED_INDOORS = questEvent("zone")
handlers.PLAYER_CONTROL_LOST = function()
  if ns.Recorder then
    ns.Recorder.onBoat()
  end
  return questEvent("control")()
end
-- UnitOnTaxi can still read true at this event; look again after a second
-- so the window leaves "In flight" once the flight really ended.
handlers.PLAYER_CONTROL_GAINED = function()
  ns.Compat.after(1, function()
    if ns.Travel and not ns.Compat.onTaxi() then
      ns.Travel.landed()
    end
    queueResolve("control")
  end)
  return queueResolve("control")
end
handlers.TAXIMAP_OPENED = function()
  if ns.Recorder then
    ns.Recorder.onTaxi()
  end
  if ns.Travel then
    ns.Travel.captureTaxi()
  end
  if ns.FlightMarker then
    ns.FlightMarker:onOpened()
  end
  return questEvent("taxi")()
end
-- Guarded by registerAll: a client without this event just skips it, and
-- Travel.learnBindHere still learns the bind from the subzone text.
handlers.HEARTHSTONE_BOUND = function()
  if ns.Travel then
    ns.Travel.onBound()
  end
  return queueResolve("bind")
end
handlers.TAXIMAP_CLOSED = function()
  if ns.FlightMarker then
    ns.FlightMarker:hide()
  end
  return questEvent("taxi")()
end
handlers.PLAYER_TARGET_CHANGED = function()
  if ns.Recorder then
    ns.Recorder.onUnit("target")
  end
  -- 0.17.6: a targeted objective mob replaces the spawn aim at once.
  if ns.Arrow and ns.Arrow.tick then
    ns.Arrow:tick()
  end
  if ns.QuestDB and ns.QuestDB.learnUnitLevel then
    if ns.QuestDB.learnUnitLevel("target") then
      -- A learned level can change Later; one coalesced resolve covers it.
      queueResolve("moblevel")
    end
  end
  -- A new target with no NPC window open starts a new interaction.
  if not (ns.Compat.dialogueOpen and ns.Compat.dialogueOpen()) then
    Events.interactionEnded()
  end
  if not Events.unitChanged("target") then
    return
  end
  if ns.Availability and ns.Availability.proximityMiss then
    local world = liveWorld()
    local step = ns.lastResult and ns.lastResult.current
    if world and step and ns.Availability.proximityMiss(world, step) then
      return resolveNow("unavailable")
    end
    -- The giver up close with nothing to say: no window opens at all, so
    -- watch for one (Core/Availability.lua watchGiver).
    if world and step and ns.Availability.watchGiver then
      ns.Availability.watchGiver(world, step, function()
        resolveNow("unavailable")
      end)
    end
  end
  return queueResolve("target")
end
handlers.UPDATE_MOUSEOVER_UNIT = function()
  if ns.Recorder then
    ns.Recorder.onUnit("mouseover")
  end
  if ns.QuestDB and ns.QuestDB.learnUnitLevel then
    if ns.QuestDB.learnUnitLevel("mouseover") then
      queueResolve("moblevel")
    end
  end
  if not Events.unitChanged("mouseover") then
    return
  end
  return queueResolve("mouseover")
end

-- 0.16.0 party sync. Core/Party.lua parses strictly and drops anything not
-- from a party member; a store change re-plans through Party.onChange.
handlers.CHAT_MSG_ADDON = function(prefix, text, channel, sender)
  if ns.Party then
    ns.Party.onAddonMessage(prefix, text, channel, sender)
  end
end
handlers.GROUP_ROSTER_UPDATE = function()
  if ns.Party then
    ns.Party.onRoster()
  end
end

handlers.UNIT_SPELLCAST_SUCCEEDED = function(unit, _, spellID)
  if unit ~= "player" then
    return
  end
  -- 8690 is Hearthstone in vanilla-era data; Forever assumed the same.
  if spellID == 8690 then
    queueResolve("hearth")
  end
end

-- BAG_UPDATE fires once per bag slot change; BAG_UPDATE_DELAYED fires once
-- after the burst, which is all the vendor-count skip needs.
handlers.BAG_UPDATE_DELAYED = function()
  if not Events.bagsChanged() then
    return
  end
  return queueResolve("bags")
end
handlers.PLAYER_REGEN_DISABLED = function()
  if ns.UI then
    ns.UI:onCombat(true)
  end
  if ns.Arrow then
    ns.Arrow:onCombat(true)
  end
  -- 0.17.4 Log cleanup buttons are off in combat.
  if ns.CleanupUI then
    ns.CleanupUI:onCombat(true)
  end
end

handlers.PLAYER_REGEN_ENABLED = function()
  if ns.UI then
    ns.UI:onCombat(false)
  end
  if ns.Arrow then
    ns.Arrow:onCombat(false)
  end
  if ns.CleanupUI then
    ns.CleanupUI:onCombat(false)
  end
  -- Secure hearth button changes asked for during combat.
  if ns.HearthButton then
    ns.HearthButton:flush()
  end
  -- 0.15.0: Target button macrotext / visibility asked for during combat.
  if ns.TargetButton then
    ns.TargetButton:flush()
  end
  queueResolve("regen")
end

-- 0.16.9: a new death, a release or a resurrection drops the cached corpse
-- point. While UnitIsGhost is true the arrow points at the corpse
-- (UI/Arrow.lua showCorpse); otherwise it shows the step again.
local function corpseChanged()
  if ns.Arrow and ns.Arrow.clearCorpse then
    ns.Arrow:clearCorpse()
  end
end
handlers.PLAYER_DEAD = corpseChanged
handlers.PLAYER_ALIVE = corpseChanged
handlers.PLAYER_UNGHOST = corpseChanged

frame:SetScript("OnEvent", function(_, event, ...)
  -- 0.17.1: names only, for /tl blocked (Core/Blocked.lua).
  if ns.Blocked then
    ns.Blocked.crumb(event)
  end
  -- Windows that do not pass through Availability.onDialogue still prove
  -- the interaction did something (Availability.watchGiver).
  if Events.WINDOW_EVENTS[event] and ns.Availability and ns.Availability.dialogueSeen then
    ns.Availability.dialogueSeen()
  end
  -- feat/seen-npc-spots: an NPC window opened, so the player stands beside
  -- that NPC. Stored before the handler so the re-plan it asks for aims
  -- at the seen spot.
  if Events.NPC_SPOT_EVENTS[event] and ns.SeenSpots then
    ns.SeenSpots.onInteract()
  end
  local fn = handlers[event]
  if fn then
    fn(...)
  end
end)

-- An event that fails to register falls back to an older event with the
-- same handler. BAG_UPDATE fires per bag slot, but the handler is gated by
-- bagsChanged and queueResolve coalesces the burst, so vendor and crafted
-- item counts still update on a client without BAG_UPDATE_DELAYED.
-- 0.17.2: events a handler must never be registered for. The combat log is
-- restricted for addons on this client: even a pcall-guarded RegisterEvent
-- raises the "blocked from an action only available to the Blizzard UI"
-- popup at load. tests/restricted_events_spec.lua fails if one is added.
Events.RESTRICTED = {
  COMBAT_LOG_EVENT_UNFILTERED = true,
  COMBAT_LOG_EVENT = true,
}

Events.fallbacks = {
  BAG_UPDATE_DELAYED = "BAG_UPDATE",
}

-- One event the client does not know (renamed or missing on Forever) must
-- not abort registration of the rest. Returns the events that failed.
function Events.registerAll(target)
  local failed = {}
  local events = {}
  for event in pairs(handlers) do
    if not Events.RESTRICTED[event] then
      events[#events + 1] = event
    end
  end
  table.sort(events)
  for _, event in ipairs(events) do
    local ok = pcall(target.RegisterEvent, target, event)
    if not ok then
      failed[#failed + 1] = event
      local alt = Events.fallbacks[event]
      if alt and handlers[alt] == nil and not Events.RESTRICTED[alt] then
        handlers[alt] = handlers[event]
        if not pcall(target.RegisterEvent, target, alt) then
          handlers[alt] = nil
          failed[#failed + 1] = alt
        end
      end
    end
  end
  table.sort(failed)
  if #failed > 0 and ns.dprint then
    ns.dprint("events not registered: " .. table.concat(failed, ", "))
  end
  return failed
end

Events.registerAll(frame)
