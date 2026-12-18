--[[
  0.17.1 blocked-action catcher. Loads FIRST (before TrueLevel.lua) so the
  frame listens from file load, before PLAYER_LOGIN. When the client blocks
  one of our calls (ADDON_ACTION_FORBIDDEN / ADDON_ACTION_BLOCKED) it records
  which function, when, whether in combat and the last events our own
  dispatcher handled, into TrueLevelAccountDB.blocked (last 20). The taint
  log cvar does not survive a client restart; this does. /tl blocked shows it.

  Every client call is guarded: this file must never raise an error.
]]

local _, ns = ...
ns = ns or TrueLevel or {}

local Blocked = {}
ns.Blocked = Blocked

Blocked.CAP = 20
Blocked.CRUMBS = 15
Blocked.SHOW = 5

local pending = {} -- entries recorded before the saved table exists
local crumbs = {} -- ring of the last event names handled
local crumbPos = 0

local function safe(fn, ...)
  local ok, a = pcall(fn, ...)
  if ok then
    return a
  end
  return nil
end

-- Names only, no args. Called from Core/Events.lua OnEvent.
function Blocked.crumb(event)
  crumbPos = crumbPos % Blocked.CRUMBS + 1
  crumbs[crumbPos] = tostring(event)
end

-- Oldest first.
function Blocked.lastEvents()
  local out = {}
  local n = #crumbs
  if n < Blocked.CRUMBS then
    for i = 1, n do
      out[i] = crumbs[i]
    end
  else
    for i = 1, n do
      out[i] = crumbs[(crumbPos + i - 1) % n + 1]
    end
  end
  return out
end

local function trim(list)
  while #list > Blocked.CAP do
    table.remove(list, 1)
  end
end

-- Moves buffered entries into the saved table. Oldest first in the saved list.
function Blocked.flush(db)
  if type(db) ~= "table" then
    return
  end
  if type(db.blocked) ~= "table" then
    db.blocked = {}
  end
  for i = 1, #pending do
    db.blocked[#db.blocked + 1] = pending[i]
  end
  pending = {}
  trim(db.blocked)
end

function Blocked.pendingCount()
  return #pending
end

function Blocked.onForbidden(event, addon, func)
  if addon ~= "TrueLevel" and addon ~= ns.addonName then
    return
  end
  local entry = {
    event = tostring(event),
    func = tostring(func),
    time = safe(time) or 0,
    uptime = safe(GetTime) or 0,
    lastEvents = Blocked.lastEvents(),
    inCombat = safe(InCombatLockdown) and true or false,
  }
  pending[#pending + 1] = entry
  trim(pending)
  Blocked.flush(ns.accountDB or TrueLevelAccountDB)
  if ns.print then
    safe(ns.print, "blocked call " .. entry.func .. " (logged, /tl blocked)")
  end
end

local function onEvent(_, event, a1, a2)
  local ok = pcall(function()
    if event == "ADDON_ACTION_FORBIDDEN" or event == "ADDON_ACTION_BLOCKED" then
      Blocked.onForbidden(event, a1, a2)
    elseif event == "ADDON_LOADED" then
      if a1 == "TrueLevel" or a1 == ns.addonName then
        if TrueLevelAccountDB == nil and #pending > 0 then
          TrueLevelAccountDB = {}
        end
        Blocked.flush(TrueLevelAccountDB)
      end
    elseif event == "PLAYER_LOGIN" then
      Blocked.flush(ns.accountDB or TrueLevelAccountDB)
    end
  end)
  return ok
end
Blocked.onEvent = onEvent

-- Newest first, at most SHOW lines.
function Blocked.lines(db)
  local list = type(db) == "table" and db.blocked or nil
  local out = {}
  local errs = ns.Events and ns.Events.recorderErrors
  if type(errs) == "table" then
    local names = {}
    for name in pairs(errs) do
      names[#names + 1] = name
    end
    table.sort(names)
    for _, name in ipairs(names) do
      out[#out + 1] = string.format("spot recorder error in %s x%d: %s", name, errs[name].count, errs[name].first)
    end
  end
  if type(list) ~= "table" or #list == 0 then
    if #out == 0 then
      out[1] = "No blocked calls logged."
    end
    return out
  end
  for i = #list, math.max(1, #list - Blocked.SHOW + 1), -1 do
    local e = list[i]
    out[#out + 1] = string.format(
      "%s %s up %.0fs%s after: %s",
      tostring(e.func),
      tostring(e.event),
      tonumber(e.uptime) or 0,
      e.inCombat and " (combat)" or "",
      table.concat(type(e.lastEvents) == "table" and e.lastEvents or {}, ",")
    )
  end
  return out
end

function Blocked.clear(db)
  pending = {}
  if type(db) == "table" then
    db.blocked = {}
  end
end

if CreateFrame then
  pcall(function()
    local f = CreateFrame("Frame", "TrueLevelBlockedFrame")
    f:RegisterEvent("ADDON_ACTION_FORBIDDEN")
    f:RegisterEvent("ADDON_ACTION_BLOCKED")
    f:RegisterEvent("ADDON_LOADED")
    f:RegisterEvent("PLAYER_LOGIN")
    f:SetScript("OnEvent", onEvent)
    Blocked.frame = f
  end)
end
