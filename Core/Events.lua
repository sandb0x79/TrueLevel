local ns = TrueLevel

local frame = CreateFrame("Frame", "TrueLevelEventFrame")
ns.eventFrame = frame

local Events = {}
ns.Events = Events

local queued = false
local function doResolve(reason)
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
  ns.App:resolve(reason)
end

local function queueResolve(reason)
  if queued then
    return
  end
  queued = true
  -- Coalesce quest-log / zone / level bursts. Planner is not OnUpdate.
  ns.Compat.after(0.15, function()
    queued = false
    doResolve(reason)
  end)
end

-- Accept / turn-in / talking to a giver should re-plan this frame, not
-- 150 ms later, so the step under the cursor becomes current immediately.
local function resolveNow(reason)
  queued = false
  doResolve(reason)
end

-- Last NPC seen per unit token. Mouseover and target fire many times a
-- second while the cursor sweeps a crowd; a resolve is only worth it when
-- the NPC under that token actually changed (matchesLiveNpc and the 30-yd
-- "Not here?" hint read these IDs). Players and empty space read as nil.
local lastUnitNpc = {}

function Events.unitChanged(unit)
  local C = ns.Compat
  local id = C and C.unitNpcId and C.unitNpcId(unit) or nil
  local name = id == nil and C and C.unitName and C.unitName(unit) or nil
  -- Without an NPC ID (stubbed client), fall back to the name so the
  -- name-matched pickups still react; players have no ID either, which is
  -- why the ID wins whenever it exists.
  local key = id or (name and ("name:" .. name)) or false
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
  queueResolve("login")
end

handlers.PLAYER_ENTERING_WORLD = function()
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
    ns.App:resolve("login")
  end)
end

local function questEvent(reason)
  return function()
    queueResolve(reason)
  end
end

handlers.QUEST_ACCEPTED = function(a, b)
  if ns.Recorder then
    ns.Recorder.onQuestAccepted(a, b or a)
  end
  if ns.Planner and ns.Planner.noteAccepted then
    ns.Planner.noteAccepted(b or a)
  end
  return resolveNow("accept")
end
handlers.QUEST_TURNED_IN = function(questID)
  if ns.Recorder then
    ns.Recorder.onQuestTurnedIn(questID)
  end
  return resolveNow("turnin")
end
local function dialogueNpc()
  local C = ns.Compat
  local world = ns.lastWorld or {}
  local npcId = world.talkNpcId or (C and C.unitNpcId and (C.unitNpcId("questnpc") or C.unitNpcId("npc") or C.unitNpcId("target")))
  local npcName = world.talkNpcName or (C and C.unitName and (C.unitName("questnpc") or C.unitName("npc") or C.unitName("target")))
  return npcId, npcName
end

local function onDialogue(reason)
  local C = ns.Compat
  local world = ns.lastWorld or {}
  local npcId, npcName = dialogueNpc()
  local available = C and C.availableQuests and C.availableQuests() or {}
  local dialogQuestID = C and C.dialogQuestID and C.dialogQuestID()
  -- Only gossip / greeting list every offer. QUEST_DETAIL shows one quest,
  -- so it may confirm that quest but must never mark the others missing.
  local fullList = reason == "gossip" or reason == "greeting"
  if ns.Availability and ns.Availability.onDialogue then
    ns.Availability.onDialogue(world, available, npcId, npcName, dialogQuestID, fullList)
  end
  if ns.Automate then
    if reason == "detail" and ns.Automate.onDetail then
      ns.Automate.onDetail()
    elseif (reason == "gossip" or reason == "greeting") and ns.Automate.onGossip then
      ns.Automate.onGossip()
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
  if ns.Automate and ns.Automate.onProgress then
    ns.Automate.onProgress()
  end
  return resolveNow("progress")
end
handlers.QUEST_ACCEPT_CONFIRM = function()
  -- Party-share / escort confirmation. Never auto-accept.
  return resolveNow("accept-confirm")
end
handlers.QUEST_REMOVED = questEvent("removed")
handlers.QUEST_LOG_UPDATE = questEvent("log")
handlers.QUEST_WATCH_UPDATE = function(questID)
  if ns.Recorder then
    ns.Recorder.onObjective(questID)
  end
  return questEvent("watch")()
end
handlers.QUEST_LOG_CRITERIA_UPDATE = function(questID)
  if ns.Recorder then
    ns.Recorder.onObjective(questID)
  end
  return questEvent("criteria")()
end
handlers.QUEST_COMPLETE = function()
  if ns.Automate and ns.Automate.onComplete then
    ns.Automate.onComplete()
  end
  return questEvent("complete-dialog")()
end
handlers.QUEST_AUTOCOMPLETE = questEvent("autocomplete")
handlers.PLAYER_LEVEL_UP = questEvent("level")
handlers.ZONE_CHANGED = questEvent("zone")
handlers.ZONE_CHANGED_NEW_AREA = questEvent("zone")
handlers.ZONE_CHANGED_INDOORS = questEvent("zone")
handlers.PLAYER_CONTROL_LOST = function()
  if ns.Recorder then
    ns.Recorder.onBoat()
  end
  return questEvent("control")()
end
handlers.PLAYER_CONTROL_GAINED = questEvent("control")
handlers.TAXIMAP_OPENED = function()
  if ns.Recorder then
    ns.Recorder.onTaxi()
  end
  return questEvent("taxi")()
end
handlers.TAXIMAP_CLOSED = questEvent("taxi")
handlers.PLAYER_TARGET_CHANGED = function()
  if ns.Recorder then
    ns.Recorder.onUnit("target")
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
  end
  return queueResolve("target")
end
handlers.UPDATE_MOUSEOVER_UNIT = function()
  if ns.Recorder then
    ns.Recorder.onUnit("mouseover")
  end
  if not Events.unitChanged("mouseover") then
    return
  end
  return queueResolve("mouseover")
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
end

handlers.PLAYER_REGEN_ENABLED = function()
  if ns.UI then
    ns.UI:onCombat(false)
  end
  if ns.Arrow then
    ns.Arrow:onCombat(false)
  end
  queueResolve("regen")
end

frame:SetScript("OnEvent", function(_, event, ...)
  local fn = handlers[event]
  if fn then
    fn(...)
  end
end)

-- One event the client does not know (renamed or missing on Forever) must
-- not abort registration of the rest. Returns the events that failed.
function Events.registerAll(target)
  local failed = {}
  for event in pairs(handlers) do
    local ok = pcall(target.RegisterEvent, target, event)
    if not ok then
      failed[#failed + 1] = event
    end
  end
  table.sort(failed)
  if #failed > 0 and ns.dprint then
    ns.dprint("events not registered: " .. table.concat(failed, ", "))
  end
  return failed
end

Events.registerAll(frame)
