local ns = TrueLevel

local frame = CreateFrame("Frame", "TrueLevelEventFrame")
ns.eventFrame = frame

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

local handlers = {}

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
  return resolveNow("accept")
end
handlers.QUEST_TURNED_IN = function(questID)
  if ns.Recorder then
    ns.Recorder.onQuestTurnedIn(questID)
  end
  return resolveNow("turnin")
end
handlers.GOSSIP_SHOW = function()
  return resolveNow("gossip")
end
handlers.QUEST_GREETING = function()
  return resolveNow("greeting")
end
handlers.QUEST_DETAIL = function()
  return resolveNow("detail")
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
handlers.QUEST_COMPLETE = questEvent("complete-dialog")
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
  return queueResolve("target")
end
handlers.UPDATE_MOUSEOVER_UNIT = function()
  if ns.Recorder then
    ns.Recorder.onUnit("mouseover")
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

for event in pairs(handlers) do
  frame:RegisterEvent(event)
end
