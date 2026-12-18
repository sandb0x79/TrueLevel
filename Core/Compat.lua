--[[
  Forever API wrappers.

  Forever (1.60.1, interface 16001) is vanilla-era content on the modern
  client. Quest APIs live on C_QuestLog, not Classic Era globals such as
  GetQuestLogTitle. Every call here is documented for Forever 1.60.1;
  see docs/DEVELOPMENT.md for what is verified vs assumed.
]]

local ns = TrueLevel
local Compat = {}
ns.Compat = Compat

local function has(tbl, key)
  return type(tbl) == "table" and tbl[key] ~= nil
end

--[[
  Forever runs Mainline's 12.x API (Midnight), not the classic-era one,
  yet many classic globals still answer in game. Every wrapper below
  tries the Mainline C_ path first and falls back to the classic global.
  Only this file may call those globals; tests/package_spec.lua scans
  every TOC file and fails on a direct call anywhere else.
]]

-- Midnight secret values: a protected unit name, GUID or cooldown is an
-- opaque value that errors on string ops and comparisons.
function Compat.isSecret(v)
  return type(issecretvalue) == "function" and issecretvalue(v) and true or false
end

-- v when it is a plain, readable string; nil for a secret value or any
-- other type. Use it on every unit name, GUID or zone text before
-- matching, lowering or concatenating it.
function Compat.safeString(v)
  if Compat.isSecret(v) or type(v) ~= "string" then
    return nil
  end
  return v
end

function Compat.hasQuestLog()
  return type(C_QuestLog) == "table"
end

function Compat.isQuestCompleted(questID)
  if not questID then
    return false
  end
  if has(C_QuestLog, "IsQuestFlaggedCompleted") then
    return C_QuestLog.IsQuestFlaggedCompleted(questID) and true or false
  end
  return false
end

-- Forever/modern client may expose the full completed set in one call.
-- Assumed until playtested; Snapshot falls back to per-id flags if nil.
function Compat.getAllCompletedQuestIDs()
  if has(C_QuestLog, "GetAllCompletedQuestIDs") then
    return C_QuestLog.GetAllCompletedQuestIDs()
  end
  return nil
end

function Compat.isOnQuest(questID)
  if not questID then
    return false
  end
  if has(C_QuestLog, "IsOnQuest") then
    return C_QuestLog.IsOnQuest(questID) and true or false
  end
  return false
end

-- Failed escort / timed quest still in the log (C_QuestLog.IsFailed).
function Compat.isQuestFailed(questID)
  if questID and has(C_QuestLog, "IsFailed") then
    return C_QuestLog.IsFailed(questID) and true or false
  end
  return false
end

-- 0.17.31 timed quests ("Scalding Mornbrew Delivery"): questID -> seconds
-- left for every running quest timer, {} when the client answered and no
-- timer runs, nil when no timer API exists. Mainline
-- C_QuestLog.GetTimeAllowed(questID) (total, elapsed) is asked first for
-- each id in `questIDs`; the classic GetQuestTimers() list (seconds per
-- timer, mapped to a log index by GetQuestIndexForTimer) fills the rest.
-- Secret or non-numeric answers are skipped, never compared.
local function readSeconds(v)
  if Compat.isSecret(v) then
    return nil
  end
  return tonumber(v)
end

function Compat.questTimers(questIDs)
  local out
  if has(C_QuestLog, "GetTimeAllowed") and type(questIDs) == "table" then
    out = {}
    for i = 1, #questIDs do
      local id = questIDs[i]
      local ok, total, elapsed = pcall(C_QuestLog.GetTimeAllowed, id)
      total, elapsed = readSeconds(ok and total), readSeconds(ok and elapsed)
      if total and elapsed and total > 0 and total > elapsed then
        out[id] = total - elapsed
      end
    end
  end
  if type(GetQuestTimers) == "function" and type(GetQuestIndexForTimer) == "function" then
    out = out or {}
    pcall(function()
      local timers = { GetQuestTimers() }
      for i = 1, #timers do
        local left = readSeconds(timers[i])
        local index = readSeconds(GetQuestIndexForTimer(i))
        local info = index and Compat.getQuestLogInfo(index)
        local id = info and readSeconds(info.questID)
        if id and left and left > 0 and out[id] == nil then
          out[id] = left
        end
      end
    end)
  end
  return out
end

-- 0.17.31: true when the client tags the quest "Escort", false when a tag
-- API answered otherwise, nil when no tag API exists or the answer is
-- secret. Mainline C_QuestLog.GetQuestTagInfo(questID) (info.tagName)
-- first, then the classic GetQuestTagInfo(questID) (tagID, tagName).
-- Assumed until playtested: DB/Escorts.lua stays the reliable source.
local function isEscortName(name)
  if Compat.isSecret(name) then
    return nil
  end
  return type(name) == "string" and name:lower() == "escort"
end

-- The quest's tag name through either API: a string, false when the API
-- answered with no tag, nil when no tag API exists or the answer is secret.
local function questTagName(questID)
  if type(questID) ~= "number" then
    return nil
  end
  if has(C_QuestLog, "GetQuestTagInfo") then
    local ok, info = pcall(C_QuestLog.GetQuestTagInfo, questID)
    if ok and Compat.isSecret(info) then
      return nil
    end
    if ok and type(info) == "table" then
      if Compat.isSecret(info.tagName) then
        return nil
      end
      return type(info.tagName) == "string" and info.tagName or false
    end
    if ok then
      return false
    end
  end
  if type(GetQuestTagInfo) == "function" then
    local ok, _, tagName = pcall(GetQuestTagInfo, questID)
    if ok then
      if Compat.isSecret(tagName) then
        return nil
      end
      return type(tagName) == "string" and tagName or false
    end
  end
  return nil
end

-- 0.17.53: "Elite" or "Group" marks an elite quest.
local function isEliteName(name)
  if type(name) ~= "string" then
    return false
  end
  local low = name:lower()
  return low == "elite" or low == "group"
end

-- 0.17.53: escort and elite from ONE tag read (Snapshot asks once per log
-- quest). Each is true or false when a tag API answered, both nil when
-- no tag API exists or the answer is secret.
function Compat.questTagFlags(questID)
  local name = questTagName(questID)
  if name == nil then
    return nil, nil
  end
  return isEscortName(name or nil), isEliteName(name)
end

function Compat.questIsEscort(questID)
  local escort = Compat.questTagFlags(questID)
  return escort
end

-- 0.17.53: true when the client tags the quest "Elite" or "Group", false
-- when a tag API answered otherwise, nil when unknown. Same two APIs as
-- questIsEscort. Only ever adds to DB/Elite.lua (Planner.isEliteStep).
function Compat.questIsElite(questID)
  local _, elite = Compat.questTagFlags(questID)
  return elite
end

function Compat.isQuestCompleteInLog(questID)
  if not questID then
    return false
  end
  if has(C_QuestLog, "ReadyForTurnIn") then
    local ready = C_QuestLog.ReadyForTurnIn(questID)
    if ready then
      return true
    end
  end
  if has(C_QuestLog, "IsComplete") then
    return C_QuestLog.IsComplete(questID) and true or false
  end
  return false
end

-- Log completeness for turn-in gating. true / false when an API answered,
-- nil when nothing answered or the value is secret. C_QuestLog first, then
-- the classic GetQuestLogTitle isComplete (1 = complete) found by log scan.
function Compat.questIsComplete(questID)
  if type(questID) ~= "number" then
    return nil
  end
  local answered = false
  if has(C_QuestLog, "IsComplete") then
    local r = C_QuestLog.IsComplete(questID)
    if Compat.isSecret(r) then
      return nil
    end
    if r then
      return true
    end
    answered = true
  end
  if GetQuestLogTitle and GetNumQuestLogEntries then
    local n = GetNumQuestLogEntries()
    if type(n) == "number" and not Compat.isSecret(n) then
      for i = 1, n do
        local _, _, _, isHeader, _, isComplete, _, id = GetQuestLogTitle(i)
        if not isHeader and id == questID and not Compat.isSecret(isComplete) then
          return isComplete == 1 or isComplete == true
        end
      end
    end
  end
  if answered then
    return false
  end
  return nil
end

function Compat.getQuestObjectives(questID)
  if not questID or not has(C_QuestLog, "GetQuestObjectives") then
    return {}
  end
  local objectives = C_QuestLog.GetQuestObjectives(questID)
  return objectives or {}
end

function Compat.getQuestTitle(questID)
  if not questID or not has(C_QuestLog, "GetTitleForQuestID") then
    return nil
  end
  return C_QuestLog.GetTitleForQuestID(questID)
end

function Compat.numQuestLogEntries()
  if has(C_QuestLog, "GetNumQuestLogEntries") then
    local shown, num = C_QuestLog.GetNumQuestLogEntries()
    return shown or 0, num or 0
  end
  return 0, 0
end

function Compat.getQuestLogInfo(index)
  if has(C_QuestLog, "GetInfo") then
    return C_QuestLog.GetInfo(index)
  end
  return nil
end

-- 0.17.4 log cleanup: how many quests the log holds. Mainline
-- C_QuestLog.GetMaxNumQuestsCanAccept first, then the classic constant
-- MAX_QUESTLOG_QUESTS (read only), else nil (Core/Cleanup.lua uses 20).
function Compat.questLogCap()
  if has(C_QuestLog, "GetMaxNumQuestsCanAccept") then
    local ok, n = pcall(C_QuestLog.GetMaxNumQuestsCanAccept)
    n = ok and tonumber(n) or nil
    if n and n > 0 then
      return n
    end
  end
  local n = tonumber(MAX_QUESTLOG_QUESTS)
  if n and n > 0 then
    return n
  end
  return nil
end

local function questLogIndex(questID)
  if has(C_QuestLog, "GetLogIndexForQuestID") then
    return C_QuestLog.GetLogIndexForQuestID(questID)
  end
  if type(GetQuestLogIndexByID) == "function" then
    return GetQuestLogIndexByID(questID)
  end
  return nil
end

-- 0.17.4 abandon one quest. Call ONLY from a button OnClick (a hardware
-- event): UI/Cleanup.lua's own Yes button. Select, set, abandon: the
-- Mainline C_QuestLog path first, else the classic globals. Returns true
-- when the abandon call was made, false when the client has no way to do
-- it or the quest is not in the log. A blocked call is logged by
-- Core/Blocked.lua (/tl blocked).
function Compat.abandonQuest(questID)
  if not questID or Compat.inCombatLockdown() then
    return false
  end
  -- A quest already gone must not let the abandon fall on whatever entry
  -- happens to be selected.
  if has(C_QuestLog, "IsOnQuest") and not C_QuestLog.IsOnQuest(questID) then
    return false
  end
  local pick
  if has(C_QuestLog, "SetSelectedQuest") then
    pick = function()
      C_QuestLog.SetSelectedQuest(questID)
      return true
    end
  elseif type(SelectQuestLogEntry) == "function" then
    pick = function()
      local index = questLogIndex(questID)
      if not index or index <= 0 then
        return false
      end
      SelectQuestLogEntry(index)
      return true
    end
  end
  local setAbandon = (has(C_QuestLog, "SetAbandonQuest") and C_QuestLog.SetAbandonQuest)
    or (type(SetAbandonQuest) == "function" and SetAbandonQuest) or nil
  local abandon = (has(C_QuestLog, "AbandonQuest") and C_QuestLog.AbandonQuest)
    or (type(AbandonQuest) == "function" and AbandonQuest) or nil
  if not pick or not setAbandon or not abandon then
    return false
  end
  if not pick() then
    return false
  end
  setAbandon()
  abandon()
  return true
end

function Compat.playerLevel()
  if UnitLevel then
    return UnitLevel("player") or 1
  end
  return 1
end

-- 0.14.0: class and race files feed the class-quest filter
-- (QuestDB.classRaceOk). A secret, missing or erroring answer returns nil,
-- and nil means "no filtering", never an error.
function Compat.playerClass()
  if type(UnitClass) ~= "function" then
    return nil
  end
  local ok, _, classFile = pcall(UnitClass, "player")
  if not ok then
    return nil
  end
  return Compat.safeString(classFile)
end

function Compat.playerRace()
  if type(UnitRace) ~= "function" then
    return nil
  end
  local ok, _, raceFile = pcall(UnitRace, "player")
  if not ok then
    return nil
  end
  return Compat.safeString(raceFile)
end

function Compat.playerFaction()
  if UnitFactionGroup then
    return UnitFactionGroup("player")
  end
  return nil
end

function Compat.zoneText()
  if GetZoneText then
    return GetZoneText()
  end
  return nil
end

function Compat.unitName(unit)
  if not unit or not UnitName then
    return nil
  end
  local name = Compat.safeString(UnitName(unit))
  if name and name ~= "" then
    return name
  end
  return nil
end

-- True when this client can report unit GUIDs at all.
function Compat.hasUnitGUID()
  return UnitGUID ~= nil
end

function Compat.unitGUID(unit)
  if not unit or not UnitGUID then
    return nil
  end
  return Compat.safeString(UnitGUID(unit))
end

-- 0.10.1 learned mob levels. A plain positive number, or nil for a
-- secret value, a skull (-1), "??", no unit or no API. Callers only ever
-- learn from a real level, so a hidden one never reads as level 0.
function Compat.unitLevel(unit)
  if not unit or type(UnitLevel) ~= "function" then
    return nil
  end
  local ok, v = pcall(UnitLevel, unit)
  if not ok or Compat.isSecret(v) or type(v) ~= "number" or v <= 0 then
    return nil
  end
  return v
end

function Compat.unitNpcId(unit)
  if ns.Recorder and ns.Recorder.unitNpcId then
    return ns.Recorder.unitNpcId(unit)
  end
  return nil
end

-- 0.10.0 crowd signals. Each unit read is tri-state: true, false, or nil
-- for "unknown" (no API, or a Midnight secret value). Callers count only
-- a plain true, so a secret never reads as a crowd.
local function unitFlag(fn, ...)
  if type(fn) ~= "function" then
    return nil
  end
  local ok, v = pcall(fn, ...)
  if not ok or Compat.isSecret(v) then
    return nil
  end
  return v and true or false
end

function Compat.unitExists(unit)
  return unitFlag(UnitExists, unit)
end

function Compat.unitIsPlayer(unit)
  return unitFlag(UnitIsPlayer, unit)
end

function Compat.unitIsUnit(a, b)
  return unitFlag(UnitIsUnit, a, b)
end

-- Group membership, tri-state like the rest: party and raid members are
-- not "other players" for the crowd count.
function Compat.unitInParty(unit)
  return unitFlag(UnitInParty, unit)
end

function Compat.unitInRaid(unit)
  return unitFlag(UnitInRaid, unit)
end

-- True when someone outside your group already tapped this unit.
function Compat.unitIsTapDenied(unit)
  return unitFlag(UnitIsTapDenied, unit)
end

-- 0.17.6 arrow "targeted" / "in view": tri-state like the rest (nil when
-- the client has no answer or the answer is secret).
function Compat.unitIsDead(unit)
  return unitFlag(UnitIsDead, unit)
end

function Compat.unitCanAttack(a, b)
  return unitFlag(UnitCanAttack, a, b)
end

-- 0.16.0 party sync (Core/Party.lua). Unverified on Forever; every call
-- is pcall-guarded and listed in /tl apicheck.

-- "solo", "party" or "raid"; nil when unknown. Party sync runs only in
-- "party".
-- Instance (LFG) groups are not "party": only the home group counts when
-- the client has LE_PARTY_CATEGORY_HOME.
function Compat.groupKind()
  local home = LE_PARTY_CATEGORY_HOME
  local inGroup = unitFlag(IsInGroup, home)
  if inGroup == nil then
    return nil
  end
  if not inGroup then
    return "solo"
  end
  if unitFlag(IsInRaid, home) then
    return "raid"
  end
  return "party"
end

-- Name and realm of a unit as plain strings. The realm is "" when the
-- client leaves it blank (same realm, or a blanked realm API); a secret
-- name reads as nil.
function Compat.unitNameRealm(unit)
  if not unit or type(UnitName) ~= "function" then
    return nil, nil
  end
  local ok, name, realm = pcall(UnitName, unit)
  if not ok then
    return nil, nil
  end
  name = Compat.safeString(name)
  if not name or name == "" then
    return nil, nil
  end
  return name, Compat.safeString(realm) or ""
end

-- The player's realm without spaces, or nil when blank or unreadable.
function Compat.playerRealm()
  if type(GetNormalizedRealmName) ~= "function" then
    return nil
  end
  local ok, v = pcall(GetNormalizedRealmName)
  v = ok and Compat.safeString(v) or nil
  if not v or v == "" then
    return nil
  end
  return v
end

-- party1..party4 that exist, each { unit, name, realm, guid }. A member
-- whose name is secret or unreadable is left out, so its messages drop.
function Compat.partyRoster()
  local out = {}
  for i = 1, 4 do
    local unit = "party" .. i
    if unitFlag(UnitExists, unit) then
      local name, realm = Compat.unitNameRealm(unit)
      if name then
        out[#out + 1] = { unit = unit, name = name, realm = realm or "", guid = Compat.unitGUID(unit) }
      end
    end
  end
  return out
end

-- True when the prefix is registered (or already was), false when the
-- client refused it, nil when there is no API.
function Compat.registerAddonPrefix(prefix)
  local fn = C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix
  if type(fn) ~= "function" then
    fn = RegisterAddonMessagePrefix
  end
  if type(fn) ~= "function" then
    return nil
  end
  local ok, v = pcall(fn, prefix)
  if not ok then
    return false
  end
  if Compat.isSecret(v) then
    return nil
  end
  local R = type(Enum) == "table" and Enum.RegisterAddonMessagePrefixResult or nil
  if type(v) == "number" and R then
    return v == R.Success or v == R.DuplicatePrefix
  end
  return v ~= false
end

-- Sends one addon message. Returns callOk (false when the call raised or
-- there is no API), the raw result (true, false, an
-- Enum.SendAddonMessageResult number, or nil for none or secret) and the
-- result enum table when the client has one.
function Compat.sendAddonMessage(prefix, text, channel)
  local fn = C_ChatInfo and C_ChatInfo.SendAddonMessage
  if type(fn) ~= "function" then
    fn = SendAddonMessage
  end
  if type(fn) ~= "function" then
    return false, nil, nil
  end
  local ok, v = pcall(fn, prefix, text, channel)
  if not ok then
    return false, nil, nil
  end
  if Compat.isSecret(v) then
    v = nil
  end
  local E = type(Enum) == "table" and Enum.SendAddonMessageResult or nil
  return true, v, type(E) == "table" and E or nil
end

-- File id of the INV_Misc_QuestionMark icon.
Compat.MACRO_ICON = 134400

-- Macro index by name, nil when absent, unknown or secret.
function Compat.macroIndexByName(name)
  if type(GetMacroIndexByName) ~= "function" then
    return nil
  end
  local ok, v = pcall(GetMacroIndexByName, name)
  if not ok or Compat.isSecret(v) or type(v) ~= "number" or v <= 0 then
    return nil
  end
  return v
end

-- Highest account-wide macro index (MAX_ACCOUNT_MACROS, else 120).
function Compat.maxAccountMacros()
  return tonumber(MAX_ACCOUNT_MACROS) or 120
end

-- Used and maximum per-character macro slots, or nil, nil.
function Compat.characterMacroSlots()
  if type(GetNumMacros) ~= "function" then
    return nil, nil
  end
  local ok, _, numChar = pcall(GetNumMacros)
  if not ok or type(numChar) ~= "number" then
    return nil, nil
  end
  local maxChar = tonumber(MAX_CHARACTER_MACROS) or 18
  return numChar, maxChar
end

-- Both refuse in combat lockdown; never call from a secure path.
function Compat.createMacro(name, body, perCharacter)
  if Compat.inCombatLockdown() or type(CreateMacro) ~= "function" then
    return false
  end
  local ok, id = pcall(CreateMacro, name, Compat.MACRO_ICON, body, perCharacter and true or false)
  return ok and id ~= nil and id ~= 0
end

function Compat.editMacro(index, name, body)
  if Compat.inCombatLockdown() or type(EditMacro) ~= "function" or not index then
    return false
  end
  local ok = pcall(EditMacro, index, name, Compat.MACRO_ICON, body)
  return ok and true or false
end

Compat.MAX_NAMEPLATES = 40

-- Unit tokens of the visible nameplates. C_NamePlate.GetNamePlates first
-- (each plate carries namePlateUnitToken), then the nameplate1..40 tokens.
-- A secret token is dropped.
function Compat.nameplateUnits()
  local out = {}
  if C_NamePlate and C_NamePlate.GetNamePlates then
    local ok, plates = pcall(C_NamePlate.GetNamePlates)
    if ok and type(plates) == "table" then
      for i = 1, math.min(#plates, Compat.MAX_NAMEPLATES) do
        local p = plates[i]
        local token = type(p) == "table" and (p.namePlateUnitToken
          or (type(p.UnitFrame) == "table" and p.UnitFrame.unit)) or nil
        token = Compat.safeString(token)
        if token then
          out[#out + 1] = token
        end
      end
      return out
    end
  end
  if type(UnitExists) ~= "function" then
    return out
  end
  for i = 1, Compat.MAX_NAMEPLATES do
    local token = "nameplate" .. i
    if Compat.unitExists(token) == true then
      out[#out + 1] = token
    end
  end
  return out
end

-- Seconds on the client clock, or nil when the client has no clock.
function Compat.time()
  if GetTime then
    local t = GetTime()
    if type(t) == "number" and not Compat.isSecret(t) then
      return t
    end
  end
  return nil
end

-- 0.12.0 leveling timer reads. Each returns nil for "no signal" (missing
-- API, secret or non-number value), never an error.

-- 0.17.39 world events. Today's date on the server calendar as
-- { year, month, day }, or nil. C_DateAndTime first (server time), then
-- the date() global (local time).
function Compat.calendarToday()
  local fn = C_DateAndTime and C_DateAndTime.GetCurrentCalendarTime
  if type(fn) == "function" then
    local ok, t = pcall(fn)
    if ok and type(t) == "table" and not Compat.isSecret(t.month) and type(t.month) == "number"
      and type(t.monthDay) == "number" then
      return { year = t.year, month = t.month, day = t.monthDay }
    end
  end
  if type(date) == "function" then
    local ok, t = pcall(date, "*t")
    if ok and type(t) == "table" and type(t.month) == "number" and type(t.day) == "number" then
      return { year = t.year, month = t.month, day = t.day }
    end
  end
  return nil
end

-- Ask the server for a month's calendar; CALENDAR_UPDATE_EVENT_LIST
-- follows. Asked again when the month turns (calendarOpened holds the
-- year * 100 + month last asked for).
local calendarOpened = nil
function Compat.openCalendar(today)
  today = today or Compat.calendarToday()
  if not C_Calendar or not today then
    return
  end
  local month = (today.year or 0) * 100 + today.month
  if calendarOpened == month then
    return
  end
  calendarOpened = month
  if type(C_Calendar.OpenCalendar) == "function" then
    pcall(C_Calendar.OpenCalendar)
  end
end

-- Point the calendar at today's month before a read. SetMonth(0) is an
-- offset from the month already shown, so it never moves it back; the
-- absolute call does. Offset 0 in the reads below then means this month.
-- SetAbsMonth can itself fire CALENDAR_UPDATE_EVENT_LIST, which drops the
-- cache and re-plans, so it is called only when the shown month differs
-- from today's (GetMonthInfo(0)). With no usable GetMonthInfo it pins once
-- per month asked for (calendarPinned), never on every cache miss.
local calendarPinned = nil
local function pinCalendarMonth(today)
  if type(C_Calendar.SetAbsMonth) ~= "function" or not today.year then
    return
  end
  if type(C_Calendar.GetMonthInfo) == "function" then
    local ok, info = pcall(C_Calendar.GetMonthInfo, 0)
    if ok and type(info) == "table" then
      local m, y = info.month, info.year
      if not Compat.isSecret(m) and not Compat.isSecret(y)
        and type(m) == "number" and type(y) == "number" then
        if m ~= today.month or y ~= today.year then
          pcall(C_Calendar.SetAbsMonth, today.month, today.year)
        end
        return
      end
    end
  end
  local month = today.year * 100 + today.month
  if calendarPinned == month then
    return
  end
  calendarPinned = month
  pcall(C_Calendar.SetAbsMonth, today.month, today.year)
end

-- A texture from the calendar: a file ID or a path, or nil.
local function calendarTexture(v)
  if Compat.isSecret(v) then
    return nil
  end
  if type(v) == "number" or type(v) == "string" then
    return v
  end
  return nil
end

-- One day event as { title, texture }, or nil. GetDayEvent gives the title
-- and the calendar type (player and guild events are skipped);
-- GetHolidayInfo gives the holiday texture and, on clients whose day event
-- has no title, the name.
local function readDayEvent(day, i)
  local title, texture
  if type(C_Calendar.GetDayEvent) == "function" then
    local ok, ev = pcall(C_Calendar.GetDayEvent, 0, day, i)
    if ok and type(ev) == "table" then
      local kind = Compat.safeString(ev.calendarType)
      if kind and kind ~= "HOLIDAY" then
        return nil
      end
      title = Compat.safeString(ev.title)
      texture = calendarTexture(ev.iconTexture)
    end
  end
  if type(C_Calendar.GetHolidayInfo) == "function" then
    local ok, info = pcall(C_Calendar.GetHolidayInfo, 0, day, i)
    if ok and type(info) == "table" then
      title = title or Compat.safeString(info.name)
      texture = calendarTexture(info.texture) or texture
    end
  end
  if (type(title) == "string" and title ~= "") or texture then
    return { title = title, texture = texture }
  end
  return nil
end

-- Today's answer, kept until the day changes or calendarInvalidate runs
-- (CALENDAR_UPDATE_EVENT_LIST): { day = key, list = holidays or false }.
local calendarCache = nil
function Compat.calendarInvalidate()
  calendarCache = nil
end

-- Today's calendar holidays as a list of { title, texture }, or nil when
-- the client has no calendar or it answered nothing (unknown: event
-- pickups stay hidden). Every read goes through pcall with secret guards.
function Compat.calendarHolidays()
  if not C_Calendar or type(C_Calendar.GetNumDayEvents) ~= "function" then
    return nil
  end
  local today = Compat.calendarToday()
  if not today then
    return nil
  end
  local key = (today.year or 0) * 10000 + today.month * 100 + today.day
  if calendarCache and calendarCache.day == key then
    return calendarCache.list or nil
  end
  Compat.openCalendar(today)
  pinCalendarMonth(today)
  local list = nil
  local ok, n = pcall(C_Calendar.GetNumDayEvents, 0, today.day)
  if ok and not Compat.isSecret(n) and type(n) == "number" and n > 0 then
    list = {}
    for i = 1, n do
      list[#list + 1] = readDayEvent(today.day, i)
    end
    if #list == 0 then
      list = nil
    end
  end
  calendarCache = { day = key, list = list or false }
  return list
end

-- The titles of today's holidays (the /tl probe line), or nil.
function Compat.calendarHolidayTitles()
  local list = Compat.calendarHolidays()
  if not list then
    return nil
  end
  local titles = {}
  for i = 1, #list do
    titles[#titles + 1] = list[i].title or "?"
  end
  return titles
end

-- Wall-clock seconds (the time() global) for ding timestamps, or nil.
function Compat.epoch()
  if type(time) == "function" then
    local ok, t = pcall(time)
    if ok and type(t) == "number" and not Compat.isSecret(t) then
      return t
    end
  end
  return nil
end

-- The player's level as a plain number, or nil. Unlike playerLevel()
-- this never guesses 1, so the timer cannot start a wrong level clock.
function Compat.playerLevelOrNil()
  if type(UnitLevel) ~= "function" then
    return nil
  end
  local ok, v = pcall(UnitLevel, "player")
  if not ok or Compat.isSecret(v) or type(v) ~= "number" or v < 1 then
    return nil
  end
  return v
end

-- Current XP and XP needed for the level, or nil, nil.
function Compat.playerXP()
  if type(UnitXP) ~= "function" or type(UnitXPMax) ~= "function" then
    return nil, nil
  end
  local ok1, xp = pcall(UnitXP, "player")
  local ok2, max = pcall(UnitXPMax, "player")
  if not ok1 or not ok2 or Compat.isSecret(xp) or Compat.isSecret(max) then
    return nil, nil
  end
  if type(xp) ~= "number" or type(max) ~= "number" or max <= 0 then
    return nil, nil
  end
  return xp, max
end

-- The live level cap: GetMaxLevelForPlayerExpansion, then GetMaxPlayerLevel,
-- else 60. nil when the API answers with a secret value.
function Compat.maxPlayerLevel()
  local fns = { GetMaxLevelForPlayerExpansion, GetMaxPlayerLevel }
  for i = 1, 2 do
    local fn = fns[i]
    if type(fn) == "function" then
      local ok, v = pcall(fn)
      if ok then
        if Compat.isSecret(v) then
          return nil
        end
        if type(v) == "number" and v >= 1 then
          return v
        end
      end
    end
  end
  return 60
end

-- True when the player cannot level further: IsPlayerAtEffectiveMaxLevel
-- if the client has it, else level >= the cap. nil when unknown or secret.
function Compat.atMaxLevel()
  if type(IsPlayerAtEffectiveMaxLevel) == "function" then
    local ok, v = pcall(IsPlayerAtEffectiveMaxLevel)
    if ok and not Compat.isSecret(v) and type(v) == "boolean" then
      return v
    end
  end
  local level, max = Compat.playerLevelOrNil(), Compat.maxPlayerLevel()
  if not level or not max then
    return nil
  end
  return level >= max
end

-- True / false while UnitIsAFK answers; nil when it is missing or secret.
function Compat.unitIsAFK(unit)
  return unitFlag(UnitIsAFK, unit or "player")
end

function Compat.hasAFKCheck()
  return type(UnitIsAFK) == "function"
end

-- A repeating timer (C_Timer.NewTicker). Returns the handle, or nil when
-- the client has no ticker; never an OnUpdate.
function Compat.newTicker(seconds, fn)
  if C_Timer and C_Timer.NewTicker then
    return C_Timer.NewTicker(seconds, fn)
  end
  return nil
end

-- Quest ID of the gossip / greeting / detail frame, when the client exposes it.
function Compat.dialogQuestID()
  if GetQuestID then
    local id = tonumber(GetQuestID())
    if id and id > 0 then
      return id
    end
  end
  return nil
end

function Compat.shiftDown()
  return IsShiftKeyDown and IsShiftKeyDown() and true or false
end

function Compat.questMoneyRequired()
  if GetQuestMoneyToGet then
    return tonumber(GetQuestMoneyToGet()) or 0
  end
  return 0
end

function Compat.dialogTitle()
  if GetTitleText then
    local t = GetTitleText()
    if type(t) == "string" and t ~= "" then
      return t
    end
  end
  return nil
end

local function packGossip(list)
  local out = {}
  if type(list) ~= "table" then
    return out
  end
  for i = 1, #list do
    local q = list[i]
    if type(q) == "table" then
      out[#out + 1] = {
        questID = q.questID or q.QuestID,
        title = q.title or q.Title,
        index = i,
      }
    end
  end
  return out
end

-- QUEST_GREETING lists (the QuestFrame panel, not the GossipFrame). On
-- Forever C_GossipInfo exists but answers empty here, so the greeting
-- globals are the source. GetAvailableQuestInfo returns several values
-- (isTrivial, frequency, isRepeatable, isLegendary, questID): the questID
-- is the 5th, and a secret or non-number value is dropped.
-- True only while the QuestFrame greeting panel is up, so the no-kind
-- fallback never reads stale greeting globals outside a greeting.
function Compat.greetingShown()
  local panel = QuestFrameGreetingPanel or QuestFrame
  if type(panel) == "table" and type(panel.IsShown) == "function" then
    return panel:IsShown() and true or false
  end
  return false
end

-- True while any NPC window is up: gossip, quest, vendor, trainer or
-- flight map. The no-dialogue watch never judges an interaction then.
function Compat.dialogueOpen()
  local frames = { GossipFrame, QuestFrame, MerchantFrame, ClassTrainerFrame, TaxiFrame }
  for i = 1, 5 do
    local f = frames[i]
    if type(f) == "table" and type(f.IsShown) == "function" and f:IsShown() then
      return true
    end
  end
  return false
end

-- True while a mailbox, bank, auction house, merchant or trade window is
-- up. Objective progress then comes from a service, not from a spot.
function Compat.serviceFrameOpen()
  local frames = { MailFrame, BankFrame, AuctionFrame, MerchantFrame, TradeFrame }
  for i = 1, 5 do
    local f = frames[i]
    if type(f) == "table" and type(f.IsShown) == "function" and f:IsShown() then
      return true
    end
  end
  return false
end

-- Is the unit within the client's short interact check (index 3, about
-- 10 yards)? true / false, or nil when the client has no such check or
-- refuses it (it is restricted in combat on some clients).
function Compat.interactClose(unit)
  if type(CheckInteractDistance) ~= "function" then
    return nil
  end
  local ok, v = pcall(CheckInteractDistance, unit, 3)
  if not ok or Compat.isSecret(v) then
    return nil
  end
  return v and true or false
end

-- Second return: true when GetNumAvailableQuests existed and answered.
local function greetingAvailable()
  local out = {}
  if not GetNumAvailableQuests then
    return out, false
  end
  local n = GetNumAvailableQuests() or 0
  if Compat.isSecret(n) or type(n) ~= "number" then
    return out, false
  end
  for i = 1, n do
    local title, questID
    if GetAvailableTitle then
      title = Compat.safeString(GetAvailableTitle(i))
    end
    if GetAvailableQuestInfo then
      local _, _, _, _, id = GetAvailableQuestInfo(i)
      if type(id) == "number" and not Compat.isSecret(id) and id > 0 then
        questID = id
      end
    end
    out[#out + 1] = { title = title, questID = questID, index = i }
  end
  return out, true
end

local function greetingActive()
  local out = {}
  if not GetNumActiveQuests then
    return out
  end
  local n = GetNumActiveQuests() or 0
  if Compat.isSecret(n) or type(n) ~= "number" then
    return out
  end
  for i = 1, n do
    local title, questID
    if GetActiveTitle then
      title = Compat.safeString(GetActiveTitle(i))
    end
    if GetActiveQuestID then
      local id = GetActiveQuestID(i)
      if type(id) == "number" and not Compat.isSecret(id) and id > 0 then
        questID = id
      end
    end
    out[#out + 1] = { title = title, questID = questID, index = i }
  end
  return out
end

-- kind "greeting": QUEST_GREETING globals. kind "gossip": C_GossipInfo, then
-- the old gossip globals. No kind: gossip first, and the greeting lists when
-- the gossip list is empty.
function Compat.availableQuests(kind)
  if kind == "greeting" then
    return greetingAvailable()
  end
  -- Second return `answered`: a real API function existed and was called,
  -- so an empty list is evidence, not just a missing API.
  local out, answered = {}, false
  if has(C_GossipInfo, "GetAvailableQuests") then
    out = packGossip(C_GossipInfo.GetAvailableQuests())
    answered = true
  end
  if #out == 0 and GetGossipAvailableQuests then
    out = Compat.packGossipValues(GetGossipAvailableQuests())
    answered = true
  end
  if #out == 0 and kind ~= "gossip" and Compat.greetingShown() then
    local g, gAnswered = greetingAvailable()
    out = g
    answered = answered or gAnswered
  end
  return out, answered
end

-- Flat GetGossipAvailableQuests() returns. The values per quest differ by
-- client (2 on 1.12, 7 or 8 on later builds), and booleans such as
-- isTrivial = false sit between titles, so neither a fixed stride nor a
-- "stop at the first false" loop is safe. Titles are the only strings, so
-- each string starts a quest; the questID is the 8th value of a block only
-- when the block is that long and the value is a number.
function Compat.packGossipValues(...)
  local out = {}
  local n = select("#", ...)
  local raw = { ... }
  local starts = {}
  for i = 1, n do
    if type(raw[i]) == "string" then
      starts[#starts + 1] = i
    end
  end
  for k = 1, #starts do
    local first = starts[k]
    local nextStart = starts[k + 1] or (n + 1)
    local questID
    if nextStart - first >= 8 and type(raw[first + 7]) == "number" then
      questID = raw[first + 7]
    end
    out[#out + 1] = { title = raw[first], questID = questID, index = k }
  end
  return out
end

function Compat.activeQuests(kind)
  if kind == "greeting" then
    return greetingActive()
  end
  local out = {}
  if has(C_GossipInfo, "GetActiveQuests") then
    out = packGossip(C_GossipInfo.GetActiveQuests())
  end
  if #out == 0 and kind ~= "gossip" and Compat.greetingShown() then
    out = greetingActive()
  end
  return out
end

-- kind "greeting" selects by list index through the QuestFrame globals.
function Compat.selectAvailableQuest(questID, index, kind)
  if kind == "greeting" and SelectAvailableQuest and index then
    SelectAvailableQuest(index)
    return true
  end
  if has(C_GossipInfo, "SelectAvailableQuest") and (questID or index) then
    C_GossipInfo.SelectAvailableQuest(questID or index)
    return true
  end
  if SelectAvailableQuest and index then
    SelectAvailableQuest(index)
    return true
  end
  if SelectGossipAvailableQuest and index then
    SelectGossipAvailableQuest(index)
    return true
  end
  return false
end

function Compat.selectActiveQuest(questID, index, kind)
  if kind == "greeting" and SelectActiveQuest and index then
    SelectActiveQuest(index)
    return true
  end
  if has(C_GossipInfo, "SelectActiveQuest") and (questID or index) then
    C_GossipInfo.SelectActiveQuest(questID or index)
    return true
  end
  if SelectActiveQuest and index then
    SelectActiveQuest(index)
    return true
  end
  if SelectGossipActiveQuest and index then
    SelectGossipActiveQuest(index)
    return true
  end
  return false
end

function Compat.acceptQuest()
  if AcceptQuest then
    AcceptQuest()
    return true
  end
  return false
end

function Compat.completeQuest()
  if CompleteQuest then
    CompleteQuest()
    return true
  end
  return false
end

function Compat.isQuestCompletable()
  if IsQuestCompletable then
    return IsQuestCompletable() and true or false
  end
  return false
end

function Compat.numQuestChoices()
  if GetNumQuestChoices then
    return tonumber(GetNumQuestChoices()) or 0
  end
  return 0
end

function Compat.getQuestReward(index)
  if GetQuestReward then
    GetQuestReward(index or 0)
    return true
  end
  return false
end

-- Vendor sell price (copper) of an item link or ID; nil when unknown.
-- GetItemInfo's 11th return is sellPrice on both C_Item and the global.
function Compat.itemSellPrice(item)
  if not item then
    return nil
  end
  local price
  if C_Item and C_Item.GetItemInfo then
    price = select(11, C_Item.GetItemInfo(item))
  end
  if price == nil and GetItemInfo then
    price = select(11, GetItemInfo(item))
  end
  if Compat.isSecret(price) then
    return nil
  end
  return tonumber(price)
end

-- An item's name from the client cache, or nil while the client has not
-- loaded it yet (GetItemInfo's first return).
function Compat.itemName(itemID)
  if not itemID then
    return nil
  end
  local name
  if C_Item and C_Item.GetItemInfo then
    name = C_Item.GetItemInfo(itemID)
  end
  if name == nil and GetItemInfo then
    name = GetItemInfo(itemID)
  end
  if Compat.isSecret(name) or type(name) ~= "string" or name == "" then
    return nil
  end
  return name
end

function Compat.questChoiceValues()
  local n = Compat.numQuestChoices()
  local out = {}
  for i = 1, n do
    local sell = 0
    local link
    if GetQuestItemLink then
      link = GetQuestItemLink("choice", i)
    end
    if link then
      sell = Compat.itemSellPrice(link) or 0
    end
    out[#out + 1] = { index = i, sell = sell }
  end
  return out
end


function Compat.bestMapForPlayer()
  if C_Map and C_Map.GetBestMapForUnit then
    return C_Map.GetBestMapForUnit("player")
  end
  return nil
end

function Compat.playerMapXY(mapID)
  if not mapID or not (C_Map and C_Map.GetPlayerMapPosition) then
    return nil, nil
  end
  local pos = C_Map.GetPlayerMapPosition(mapID, "player")
  if not pos then
    return nil, nil
  end
  if pos.GetXY then
    return pos:GetXY()
  end
  return pos.x, pos.y
end

local function mapFrac(x, y)
  x, y = ns.Util.toPercent(x, y)
  if not x or not y then
    return nil, nil
  end
  return x / 100, y / 100
end

local function vecXY(pos)
  if not pos then
    return nil, nil
  end
  if pos.GetXY then
    return pos:GetXY()
  end
  if pos.x ~= nil and pos.y ~= nil then
    return pos.x, pos.y
  end
  return nil, nil
end

-- C_Map.GetWorldPosFromMapPos → continent, world position in yards.
-- WoW continent axes: world X = north, world Y = west. Do not treat the
-- vector as (east, north). UnitPosition("player") is not used for aiming:
-- some builds return (y, x). Convert both ends through this helper instead.
-- 0.16.2: one re-plan asked for the same few dozen points about 1900
-- times, and each ask builds two Vector2D objects in the client. While
-- Engine.resolve runs (Util.memo scope) answers are kept per (map, x, y).
-- Outside a resolve nothing is cached, so a swapped C_Map (tests, a map
-- change) is always read fresh.
local worldPosFromMapUncached

function Compat.worldPosFromMap(mapID, x, y)
  local memo = ns.Util and ns.Util.memo and ns.Util.memo("worldPos")
  if not memo or not mapID or type(x) ~= "number" or type(y) ~= "number" or x ~= x or y ~= y then
    return worldPosFromMapUncached(mapID, x, y)
  end
  local byMap = memo[mapID]
  if not byMap then
    byMap = {}
    memo[mapID] = byMap
  end
  local byX = byMap[x]
  if not byX then
    byX = {}
    byMap[x] = byX
  end
  local hit = byX[y]
  if not hit then
    local c, wx, wy = worldPosFromMapUncached(mapID, x, y)
    hit = { c, wx, wy }
    byX[y] = hit
  end
  return hit[1], hit[2], hit[3]
end

worldPosFromMapUncached = function(mapID, x, y)
  if not mapID or not x or not y or not (C_Map and C_Map.GetWorldPosFromMapPos) then
    return nil, nil, nil
  end
  local fx, fy = mapFrac(x, y)
  if not fx then
    return nil, nil, nil
  end
  local vec = { x = fx, y = fy }
  if CreateVector2D then
    vec = CreateVector2D(fx, fy)
  end
  local a, b = C_Map.GetWorldPosFromMapPos(mapID, vec)
  if type(b) == "table" then
    local wx, wy = vecXY(b)
    return a, wx, wy
  end
  if type(a) == "table" then
    local wx, wy = vecXY(a)
    return nil, wx, wy
  end
  return nil, nil, nil
end

-- 0.17.48: the zone that holds a map point, asked of the client. The point
-- goes to world yards on its own map, onto its continent's map, and
-- GetMapInfoAtPosition names the zone there. Checked on Forever: Barrens
-- 46.3,73.9 reads The Barrens (1413), Stormwind 50.3,45.4 reads Stormwind
-- City (1453). Continent maps are keyed by the continent id the first call
-- returns; any other world (a battleground) gets nil. Three client calls,
-- each pcall-guarded, so callers cache the answer (QuestDB.remapPoint).
-- Returns zone, transient. zone is nil when the API is missing or there is
-- no answer. transient is true when the miss may pass (a call erroring or
-- answering nil, as during a loading screen), so the caller may ask again;
-- a definite miss (an unknown continent, the continent itself, a secret
-- value) returns nil alone.
Compat.CONTINENT_MAPS = { [0] = 1415, [1] = 1414 }

function Compat.hasZoneAtMapPos()
  return (C_Map and C_Map.GetWorldPosFromMapPos and C_Map.GetMapPosFromWorldPos
    and C_Map.GetMapInfoAtPosition) and true or false
end

function Compat.zoneAtMapPos(mapID, x, y)
  if not mapID or not Compat.hasZoneAtMapPos() then
    return nil
  end
  local fx, fy = mapFrac(x, y)
  if not fx then
    return nil
  end
  local vec = { x = fx, y = fy }
  if CreateVector2D then
    vec = CreateVector2D(fx, fy)
  end
  local ok, cont, world = pcall(C_Map.GetWorldPosFromMapPos, mapID, vec)
  if not ok or type(world) ~= "table" or type(cont) ~= "number" then
    return nil, true
  end
  local contMap = Compat.CONTINENT_MAPS[cont]
  if not contMap then
    return nil
  end
  local ok2, _, pos = pcall(C_Map.GetMapPosFromWorldPos, cont, world, contMap)
  local px, py = vecXY(ok2 and type(pos) == "table" and pos or nil)
  if type(px) ~= "number" or type(py) ~= "number" then
    return nil, true
  end
  local ok3, info = pcall(C_Map.GetMapInfoAtPosition, contMap, px, py)
  if not ok3 or type(info) ~= "table" then
    return nil, true
  end
  local zone = info.mapID
  if type(zone) ~= "number" or Compat.isSecret(zone) or zone == contMap then
    return nil
  end
  return zone
end

function Compat.mapWorldSize(mapID)
  if mapID and C_Map and C_Map.GetMapWorldSize then
    local w, h = C_Map.GetMapWorldSize(mapID)
    if w and h and w > 0 and h > 0 then
      return w, h
    end
  end
  return nil, nil
end

-- Yard distance between two map-percent points. Uses world positions so the
-- player and the target can live on different uiMapIDs (Theramore child vs
-- Dustwallow 1445) as long as both convert. Falls back to GetMapWorldSize
-- on the same map — never a guessed yards-per-percent constant.
function Compat.worldDistance(mapA, ax, ay, mapB, bx, by)
  mapB = mapB or mapA
  -- 0.11.0: yards between continents are meaningless (world coordinates
  -- restart per continent). Callers show a travel hint instead.
  if ns.Util and ns.Util.crossContinent and ns.Util.crossContinent(mapA, mapB) then
    return nil
  end
  local _, x1, y1 = Compat.worldPosFromMap(mapA, ax, ay)
  local _, x2, y2 = Compat.worldPosFromMap(mapB, bx, by)
  if x1 and y1 and x2 and y2 then
    local dx, dy = x1 - x2, y1 - y2
    return math.sqrt(dx * dx + dy * dy)
  end
  if mapA and mapB and mapA == mapB then
    local w, h = Compat.mapWorldSize(mapA)
    if w and h then
      ax, ay = ns.Util.toPercent(ax, ay)
      bx, by = ns.Util.toPercent(bx, by)
      if ax and bx then
        local dx = (ax - bx) / 100 * w
        local dy = (ay - by) / 100 * h
        return math.sqrt(dx * dx + dy * dy)
      end
    end
  end
  return nil
end

-- Prefer the step's map so a Theramore sub-map still reads Dustwallow percents.
function Compat.playerXYForStep(stepMapID)
  if stepMapID then
    local x, y = Compat.playerMapXY(stepMapID)
    if x and y then
      return stepMapID, x, y
    end
  end
  local best = Compat.bestMapForPlayer()
  if not best then
    return nil, nil, nil
  end
  local x, y = Compat.playerMapXY(best)
  return best, x, y
end

-- Parent map id of a map, or nil (no API, an error or no parent).
function Compat.mapParentID(mapID)
  if not mapID or not (C_Map and C_Map.GetMapInfo) then
    return nil
  end
  local ok, info = pcall(C_Map.GetMapInfo, mapID)
  if not ok or type(info) ~= "table" then
    return nil
  end
  local p = info.parentMapID
  if type(p) == "number" and not Compat.isSecret(p) then
    return p
  end
  return nil
end

function Compat.mapName(mapID)
  if mapID and C_Map and C_Map.GetMapInfo then
    local info = C_Map.GetMapInfo(mapID)
    if info then
      return info.name
    end
  end
  return nil
end

-- 0.16.9: true while the player is a released ghost. A corpse that has
-- not released yet reads false. pcall-guarded, listed in /tl apicheck.
function Compat.isGhost()
  if not UnitIsGhost then
    return false
  end
  local ok, ghost = pcall(UnitIsGhost, "player")
  return ok and ghost == true
end

-- 0.16.9: the player's corpse on uiMap mapID as map fractions (0..1), or
-- nil when it is not on that map, the API is missing or it errors.
function Compat.corpseMapPosition(mapID)
  if not mapID or not (C_DeathInfo and C_DeathInfo.GetCorpseMapPosition) then
    return nil, nil
  end
  local ok, pos = pcall(C_DeathInfo.GetCorpseMapPosition, mapID)
  if not ok or not pos then
    return nil, nil
  end
  local x, y
  if type(pos) == "table" and pos.GetXY then
    x, y = pos:GetXY()
  elseif type(pos) == "table" then
    x, y = pos.x, pos.y
  end
  if type(x) ~= "number" or type(y) ~= "number" or Compat.isSecret(x) or Compat.isSecret(y) then
    return nil, nil
  end
  if x == 0 and y == 0 then
    return nil, nil -- the client's "no corpse here" vector
  end
  return x, y
end

function Compat.playerFacing()
  if GetPlayerFacing then
    local f = GetPlayerFacing()
    if f == nil then
      return nil
    end
    return f
  end
  return nil
end

-- Raw UnitPosition("player") → a, b, posZ, instanceID. Order of a,b is
-- build-dependent; /tl arrowdebug prints it next to GetWorldPosFromMapPos
-- so it can be compared in-game. Not used for aiming.
function Compat.unitPositionRaw()
  if not UnitPosition then
    return nil
  end
  return UnitPosition("player")
end

-- start, duration of a spell cooldown. Mainline C_Spell returns a table
-- (startTime, duration); the classic global returns two numbers.
function Compat.spellCooldown(spellID)
  if C_Spell and C_Spell.GetSpellCooldown then
    local info = C_Spell.GetSpellCooldown(spellID)
    if type(info) == "table" then
      return info.startTime, info.duration
    end
  end
  if GetSpellCooldown then
    return GetSpellCooldown(spellID)
  end
  return nil
end

-- Hearthstone (spell 8690) ready? Unknown APIs, or a cooldown hidden as a
-- secret value, return nil, not false.
function Compat.hearthReady()
  local start, duration = Compat.spellCooldown(8690)
  if Compat.isSecret(start) or Compat.isSecret(duration) then
    return nil
  end
  start, duration = tonumber(start), tonumber(duration)
  if start == nil or duration == nil then
    return nil
  end
  if duration == 0 or start == 0 then
    return true
  end
  local now = GetTime and GetTime() or 0
  return (start + duration) <= now
end

-- Seconds until the Hearthstone is usable: 0 ready, nil unknown. The item
-- cooldown (6948) is read first, then the spell (8690). Secrets read nil.
function Compat.hearthCooldownLeft()
  if Compat.hasItem(6948) == false then
    return math.huge -- no Hearthstone in the bags: never ready, no leg, no button
  end
  local start, duration = Compat.itemCooldown(6948)
  if start == nil then
    start, duration = Compat.spellCooldown(8690)
    if Compat.isSecret(start) or Compat.isSecret(duration) then
      return nil
    end
    start, duration = tonumber(start), tonumber(duration)
  end
  if start == nil or duration == nil then
    return nil
  end
  if duration == 0 or start == 0 then
    return 0
  end
  local now = GetTime and GetTime() or 0
  local left = start + duration - now
  return left > 0 and left or 0
end

function Compat.bindZone()
  if GetBindLocation then
    return Compat.safeString(GetBindLocation())
  end
  return nil
end

-- Flight nodes on the open taxi map as { name = string|nil, known = bool },
-- or nil when this client exposes no node API. Mainline: C_TaxiMap with
-- Enum.FlightPathState (Current 0, Reachable 1, Unreachable 2). Classic:
-- NumTaxiNodes / TaxiNodeName / TaxiNodeGetType ("CURRENT", "REACHABLE").
-- `here` marks the node the player stands at (Current / "CURRENT").
-- Without a known/unknown split nothing is returned rather than guessing.
function Compat.taxiNodes()
  if C_TaxiMap and C_TaxiMap.GetAllTaxiNodes then
    local mapID = (GetTaxiMapID and GetTaxiMapID()) or Compat.bestMapForPlayer()
    local list = mapID and C_TaxiMap.GetAllTaxiNodes(mapID)
    if type(list) == "table" and #list > 0 then
      local S = type(Enum) == "table" and Enum.FlightPathState or nil
      local current = S and S.Current or 0
      local reachable = S and S.Reachable or 1
      local out = {}
      for i = 1, #list do
        local node = list[i]
        if type(node) == "table" then
          local state = node.state
          out[#out + 1] = {
            name = Compat.safeString(node.name),
            known = state == current or state == reachable,
            here = state == current, -- 0.17.54: the node you stand at
            nodeID = node.nodeID,
            -- 0.17.28: the TakeTaxiNode index; list order is not slot order.
            slot = type(node.slotIndex) == "number" and node.slotIndex or nil,
          }
        end
      end
      return out
    end
  end
  if NumTaxiNodes and TaxiNodeName and TaxiNodeGetType then
    local out = {}
    for i = 1, (NumTaxiNodes() or 0) do
      local kind = TaxiNodeGetType(i)
      out[#out + 1] = {
        name = Compat.safeString(TaxiNodeName(i)),
        known = kind == "REACHABLE" or kind == "CURRENT",
        here = kind == "CURRENT",
        slot = i,
      }
    end
    return out
  end
  return nil
end

-- 0.17.28: the name of taxi slot `index` (the TakeTaxiNode argument), or
-- nil when TaxiNodeName is missing, errors, or reads secret or empty.
function Compat.taxiNodeName(index)
  if type(TaxiNodeName) ~= "function" or type(index) ~= "number" then
    return nil
  end
  local ok, name = pcall(TaxiNodeName, index)
  name = ok and Compat.safeString(name) or nil
  if name == "" then
    return nil
  end
  return name
end

-- 0.9.0 ----------------------------------------------------------------

-- start, duration of an item cooldown (Hearthstone 6948). Mainline
-- C_Container first, then C_Item, then the classic global. A secret or
-- missing value returns nil.
-- Is itemID in the bags? true / false, or nil when no count API answers.
function Compat.hasItem(itemID)
  local n
  if C_Item and C_Item.GetItemCount then
    n = C_Item.GetItemCount(itemID)
  elseif type(GetItemCount) == "function" then
    n = GetItemCount(itemID, false)
  end
  if Compat.isSecret(n) then
    return nil
  end
  n = tonumber(n)
  if n == nil then
    return nil
  end
  return n > 0
end

function Compat.itemCooldown(itemID)
  if Compat.hasItem(itemID) == false then
    return nil
  end
  local start, duration
  if C_Container and C_Container.GetItemCooldown then
    start, duration = C_Container.GetItemCooldown(itemID)
  elseif C_Item and C_Item.GetItemCooldown then
    start, duration = C_Item.GetItemCooldown(itemID)
  elseif GetItemCooldown then
    start, duration = GetItemCooldown(itemID)
  end
  if Compat.isSecret(start) or Compat.isSecret(duration) then
    return nil
  end
  start, duration = tonumber(start), tonumber(duration)
  if not start or not duration then
    return nil
  end
  return start, duration
end

-- 0.17.29: which trainer is open: "class", "tradeskill" or "pet".
-- Forever answers C_Trainer.GetTrainerType() (Enum.TrainerType: 0 general,
-- 2 tradeskills, 3 pet), which wins; otherwise IsTradeskillTrainer from
-- C_Trainer or the classic global. A secret, missing or unknown answer
-- reads as "class", so a class trainer visit is never lost to it.
Compat.TRAINER_TYPES = { [2] = "tradeskill", [3] = "pet" }

function Compat.trainerKind()
  local getType = C_Trainer and C_Trainer.GetTrainerType
  if getType then
    local t = getType()
    if not Compat.isSecret(t) and tonumber(t) then
      return Compat.TRAINER_TYPES[tonumber(t)] or "class"
    end
  end
  local isTradeskill = (C_Trainer and C_Trainer.IsTradeskillTrainer) or IsTradeskillTrainer
  if isTradeskill then
    local v = isTradeskill()
    if v and not Compat.isSecret(v) then
      return "tradeskill"
    end
  end
  return "class"
end

-- Is the open trainer a profession trainer? See trainerKind.
function Compat.isTradeskillTrainer()
  return Compat.trainerKind() == "tradeskill"
end

local function serviceState(v)
  if v == "available" or v == "unavailable" or v == "used" or v == "header" then
    return v
  end
  return nil
end

-- 0.17.29: the trainer service API this client uses: "C_Trainer",
-- "globals" or nil (no trainer API), plus its functions.
local function trainerApi()
  if C_Trainer and C_Trainer.GetNumTrainerServices and C_Trainer.GetTrainerServiceInfo then
    return "C_Trainer", C_Trainer.GetNumTrainerServices, C_Trainer.GetTrainerServiceInfo,
      C_Trainer.GetTrainerServiceLevelReq, C_Trainer.GetTrainerServiceCost
  end
  if GetNumTrainerServices and GetTrainerServiceInfo then
    return "globals", GetNumTrainerServices, GetTrainerServiceInfo,
      GetTrainerServiceLevelReq, GetTrainerServiceCost
  end
  return nil
end

-- One positional GetTrainerServiceInfo answer as name, rank, state, level.
-- Classic answers name, rank, serviceType. Forever answers name,
-- serviceType, <unused>, level, rank, with level 0 for a known service
-- (QuestieTrace's trainer tracker reads it the same way). The second value
-- being a service type picks the Forever order; a rank never is one.
local function positionalService(a, b, c, d, e)
  if Compat.isSecret(b) then
    return nil
  end
  local bIsState = serviceState(b) ~= nil
  if not bIsState then
    return a, b, c, nil
  end
  return a, e, b, d
end

-- Services in the open trainer window as
-- { name, rank, level, cost, state = "available"|"unavailable"|"used" }
-- (headers dropped), or nil when this client has no trainer API. The
-- second value is the number of rows the client listed, headers and
-- unreadable rows included, so a caller can tell an empty list (0) from
-- rows it could not read.
-- C_Trainer is read first and may answer a table or positional values;
-- the classic GetTrainerService* globals are the fallback. A secret name
-- skips that row; a secret level or cost reads as nil.
function Compat.trainerServices()
  local branch, count, info, levelOf, costOf = trainerApi()
  if not branch then
    return nil
  end
  local function num(v)
    if Compat.isSecret(v) then
      return nil
    end
    return tonumber(v)
  end
  local out = {}
  local n = num(count()) or 0
  for i = 1, n do
    local a, b, c, d, e = info(i)
    local name, rank, state, level, cost
    if type(a) == "table" then
      name = a.name or a.serviceName
      rank = a.subText or a.rank or a.serviceSubText
      state = a.serviceType or a.state or a.category
      level = a.reqLevel or a.levelReq or a.requiredLevel
      cost = a.cost or a.moneyCost
    else
      name, rank, state, level = positionalService(a, b, c, d, e)
    end
    state = serviceState(not Compat.isSecret(state) and state or nil)
    name = Compat.safeString(name)
    if name and state and state ~= "header" then
      if level == nil and levelOf then
        level = levelOf(i)
      end
      if cost == nil and costOf then
        cost = costOf(i)
      end
      level = num(level)
      -- Forever answers level 0 for a service the player knows.
      if state == "used" and level == 0 then
        level = nil
      end
      out[#out + 1] = {
        name = name,
        rank = Compat.safeString(rank),
        level = level,
        cost = num(cost) or 0,
        state = state,
      }
    end
  end
  return out, n
end

-- 0.17.29 /tl trainer: what the trainer API answers, unparsed. Returns
-- { branch, getType, isTradeskill, count, rows = { { info = {5 values},
-- level, cost } } } for the first `max` rows. Values stay raw (secret
-- ones included) for the caller to format.
function Compat.trainerProbe(max)
  local out = { rows = {} }
  out.hasGetType = (C_Trainer and C_Trainer.GetTrainerType) and true or false
  if out.hasGetType then
    out.getType = C_Trainer.GetTrainerType()
  end
  local isTradeskill = (C_Trainer and C_Trainer.IsTradeskillTrainer) or IsTradeskillTrainer
  out.hasIsTradeskill = isTradeskill and true or false
  if isTradeskill then
    out.isTradeskill = isTradeskill()
  end
  local branch, count, info, levelOf, costOf = trainerApi()
  out.branch = branch
  if not branch then
    return out
  end
  out.count = count()
  local n = (not Compat.isSecret(out.count) and tonumber(out.count)) or 0
  for i = 1, math.min(n, max or 5) do
    out.rows[i] = {
      info = { info(i) },
      level = levelOf and levelOf(i),
      cost = costOf and costOf(i),
    }
  end
  return out
end

-- Minimap shape for the rim placement. GetMinimapShape is the shared
-- convention minimap skins define (no Blizzard API); absent means ROUND.
function Compat.minimapShape()
  if type(GetMinimapShape) == "function" then
    local ok, shape = pcall(GetMinimapShape)
    if ok and type(shape) == "string" then
      return shape
    end
  end
  return "ROUND"
end

-- Is another addon loaded? Name lookup only: TrueLevel never calls into
-- another addon. C_AddOns first, then the classic global.
function Compat.addonLoaded(name)
  if type(name) ~= "string" then
    return false
  end
  if C_AddOns and C_AddOns.IsAddOnLoaded then
    return C_AddOns.IsAddOnLoaded(name) and true or false
  end
  if IsAddOnLoaded then
    return IsAddOnLoaded(name) and true or false
  end
  return false
end

-- 0.11.0: true while the player rides a flight path. A secret or missing
-- read is "not on a taxi".
function Compat.onTaxi()
  if type(UnitOnTaxi) ~= "function" then
    return false
  end
  local v = UnitOnTaxi("player")
  if Compat.isSecret(v) then
    return false
  end
  return v and true or false
end

-- Run fn(index) after the player clicks a flight node. hooksecurefunc runs
-- after the secure function and cannot taint it; a client without either
-- global just gets false.
function Compat.hookTakeTaxi(fn)
  if type(hooksecurefunc) ~= "function" or type(TakeTaxiNode) ~= "function" then
    return false
  end
  hooksecurefunc("TakeTaxiNode", function(index)
    pcall(fn, index)
  end)
  return true
end

--[[
  0.13.0 vendor stops (Core/Vendor.lua). Bags, durability, ammo, merchant
  repair and the merchant's item list. C_Container first, then the classic
  global. A secret value reads as nil (no signal), so the caller takes no
  action on it. None of these were verified on Forever when written; all
  are listed in /tl apicheck.
]]

local function plainNumber(v)
  if Compat.isSecret(v) then
    return nil
  end
  return tonumber(v)
end

-- Bags 0..4 (backpack plus four bag slots).
Compat.BAG_LAST = 4

local function containerSlots(bag)
  if C_Container and C_Container.GetContainerNumSlots then
    return plainNumber(C_Container.GetContainerNumSlots(bag))
  end
  if type(GetContainerNumSlots) == "function" then
    return plainNumber(GetContainerNumSlots(bag))
  end
  return nil
end

-- One slot as { bag, slot, itemID, count, quality, noValue, locked }, or
-- nil when empty or unreadable. C_Container answers a table; the classic
-- global answers positional values. Secret fields read as nil.
function Compat.containerItem(bag, slot)
  local itemID, count, quality, noValue, locked
  if C_Container and C_Container.GetContainerItemInfo then
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if type(info) ~= "table" then
      return nil
    end
    itemID, count, quality = info.itemID, info.stackCount, info.quality
    noValue, locked = info.hasNoValue, info.isLocked
  elseif type(GetContainerItemInfo) == "function" then
    local _, c, l, q, _, _, _, _, nv, id = GetContainerItemInfo(bag, slot)
    itemID, count, quality, noValue, locked = id, c, q, nv, l
  else
    return nil
  end
  itemID = plainNumber(itemID)
  if not itemID then
    return nil
  end
  return {
    bag = bag,
    slot = slot,
    itemID = itemID,
    count = plainNumber(count) or 1,
    quality = plainNumber(quality),
    noValue = (not Compat.isSecret(noValue)) and noValue and true or false,
    locked = (not Compat.isSecret(locked)) and locked and true or false,
  }
end

-- Every readable bag slot, or nil when no container API answers.
function Compat.bagItems()
  if not (C_Container and C_Container.GetContainerNumSlots) and type(GetContainerNumSlots) ~= "function" then
    return nil
  end
  local out = {}
  for bag = 0, Compat.BAG_LAST do
    local n = containerSlots(bag) or 0
    for slot = 1, n do
      local it = Compat.containerItem(bag, slot)
      if it then
        out[#out + 1] = it
      end
    end
  end
  return out
end

-- Sell (at an open merchant) or use one bag slot. False when no API.
function Compat.useContainerItem(bag, slot)
  if C_Container and C_Container.UseContainerItem then
    C_Container.UseContainerItem(bag, slot)
    return true
  end
  if type(UseContainerItem) == "function" then
    UseContainerItem(bag, slot)
    return true
  end
  return false
end

-- classID, subclassID for an item without a server round trip, or nil.
function Compat.itemClass(itemID)
  if not itemID then
    return nil
  end
  local classID, subclassID
  if C_Item and C_Item.GetItemInfoInstant then
    classID, subclassID = select(6, C_Item.GetItemInfoInstant(itemID))
  elseif type(GetItemInfoInstant) == "function" then
    classID, subclassID = select(6, GetItemInfoInstant(itemID))
  end
  return plainNumber(classID), plainNumber(subclassID)
end

-- Lowest durability over equipped slots 1..18, as a whole percent, or nil
-- when nothing equipped has durability or the API is missing / secret.
function Compat.lowestDurability()
  if type(GetInventoryItemDurability) ~= "function" then
    return nil
  end
  local low
  for slot = 1, 18 do
    local cur, max = GetInventoryItemDurability(slot)
    cur, max = plainNumber(cur), plainNumber(max)
    if cur and max and max > 0 then
      local pct = math.floor(cur * 100 / max)
      if not low or pct < low then
        low = pct
      end
    end
  end
  return low
end

-- Count reported for the ammo slot (inventory slot 0), or nil.
function Compat.ammoSlotCount()
  if type(GetInventoryItemID) == "function" then
    local id = GetInventoryItemID("player", 0)
    if Compat.isSecret(id) or not id then
      return nil
    end
  end
  if type(GetInventoryItemCount) == "function" then
    return plainNumber(GetInventoryItemCount("player", 0))
  end
  return nil
end

function Compat.money()
  if type(GetMoney) == "function" then
    return plainNumber(GetMoney())
  end
  return nil
end

-- Does the open merchant repair? true / false, or nil when unknown.
function Compat.canMerchantRepair()
  if type(CanMerchantRepair) ~= "function" then
    return nil
  end
  local v = CanMerchantRepair()
  if Compat.isSecret(v) then
    return nil
  end
  return v and true or false
end

-- Cost to repair everything, in copper, or nil.
function Compat.repairAllCost()
  if type(GetRepairAllCost) ~= "function" then
    return nil
  end
  return plainNumber((GetRepairAllCost()))
end

function Compat.repairAll()
  if type(RepairAllItems) == "function" then
    RepairAllItems()
    return true
  end
  return false
end

-- Item IDs the open merchant sells, or nil when the API is missing.
function Compat.merchantItemIDs()
  if type(GetMerchantNumItems) ~= "function" or type(GetMerchantItemID) ~= "function" then
    return nil
  end
  local out = {}
  local n = plainNumber(GetMerchantNumItems()) or 0
  for i = 1, n do
    local id = plainNumber(GetMerchantItemID(i))
    if id then
      out[#out + 1] = id
    end
  end
  return out
end

-- 0.17.5 mount savings (Core/Mount.lua). Item class 15 (Miscellaneous),
-- subclass 5 (Mount).
Compat.MOUNT_ITEM_CLASS = 15
Compat.MOUNT_ITEM_SUBCLASS = 5

-- Price (copper, as listed: any reputation discount included) and
-- usability of merchant row `i`, or nil. C_MerchantFrame first, then the
-- classic global (name, texture, price, quantity, numAvailable,
-- isPurchasable, isUsable).
local function merchantRow(i)
  if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
    local ok, info = pcall(C_MerchantFrame.GetItemInfo, i)
    if ok and type(info) == "table" then
      local usable = info.isUsable
      if Compat.isSecret(usable) then
        usable = nil
      end
      return plainNumber(info.price), usable
    end
  end
  if type(GetMerchantItemInfo) == "function" then
    local ok, _, _, price, _, _, _, usable = pcall(GetMerchantItemInfo, i)
    if ok then
      if Compat.isSecret(usable) then
        usable = nil
      end
      return plainNumber(price), usable
    end
  end
  return nil
end

-- Mount items the open merchant sells as { itemID, price, usable }, or nil
-- when the API is missing. Only mount rows pay for the price read.
function Compat.merchantMounts()
  if type(GetMerchantNumItems) ~= "function" or type(GetMerchantItemID) ~= "function" then
    return nil
  end
  local out = {}
  local n = plainNumber(GetMerchantNumItems()) or 0
  for i = 1, n do
    local id = plainNumber(GetMerchantItemID(i))
    local classID, subID = Compat.itemClass(id)
    if classID == Compat.MOUNT_ITEM_CLASS and subID == Compat.MOUNT_ITEM_SUBCLASS then
      local price, usable = merchantRow(i)
      if price then
        out[#out + 1] = { itemID = id, price = price, usable = usable }
      end
    end
  end
  return out
end

-- Riding spells (Apprentice, Journeyman, Expert, Artisan Riding).
Compat.RIDING_SPELLS = { 33388, 33391, 34090, 34091 }

-- Does the player know riding? true / false, or nil when no API answers.
-- The riding spells first (IsPlayerSpell, then IsSpellKnown), then a
-- skill line whose name contains "Riding" (classic era riding skills).
function Compat.ridingKnown()
  local answered = false
  local spellCheck = (type(IsPlayerSpell) == "function" and IsPlayerSpell)
    or (type(IsSpellKnown) == "function" and IsSpellKnown) or nil
  if spellCheck then
    for i = 1, #Compat.RIDING_SPELLS do
      local ok, v = pcall(spellCheck, Compat.RIDING_SPELLS[i])
      if ok and not Compat.isSecret(v) then
        answered = true
        if v then
          return true
        end
      end
    end
  end
  if type(GetNumSkillLines) == "function" and type(GetSkillLineInfo) == "function" then
    local ok, n = pcall(GetNumSkillLines)
    n = ok and plainNumber(n) or 0
    for i = 1, n do
      local okLine, name = pcall(GetSkillLineInfo, i)
      name = okLine and Compat.safeString(name) or nil
      if name then
        answered = true
        if string.lower(name):find("riding", 1, true) then
          return true
        end
      end
    end
  end
  if answered then
    return false
  end
  return nil
end

-- Professions TrueLevel can read, keyed by the lowercase name
-- QuestDB.SKILL_BY_TITLE uses. skillLine is the locale-free skill-line ID
-- GetProfessionInfo reports; spells are the Classic rank spells
-- (Apprentice, Journeyman, Expert, Artisan), which a character knows only
-- while it has the profession (0.17.33).
Compat.PROFESSIONS = {
  { name = "first aid", skillLine = 129, spells = { 3273, 3274, 7924, 10846 } },
  { name = "mining", skillLine = 186, spells = { 2575, 2576, 3564, 10248 } },
  { name = "herbalism", skillLine = 182, spells = { 2366, 2368, 3570, 11993 } },
  { name = "skinning", skillLine = 393, spells = { 8613, 8617, 8618, 10768 } },
  { name = "blacksmithing", skillLine = 164, spells = { 2018, 3100, 3538, 9785 } },
  { name = "leatherworking", skillLine = 165, spells = { 2108, 3104, 3811, 10662 } },
  { name = "tailoring", skillLine = 197, spells = { 3908, 3909, 3910, 12180 } },
  { name = "engineering", skillLine = 202, spells = { 4036, 4037, 4038, 12656 } },
  { name = "alchemy", skillLine = 171, spells = { 2259, 3101, 3464, 11611 } },
  { name = "enchanting", skillLine = 333, spells = { 7411, 7412, 7413, 13920 } },
  { name = "cooking", skillLine = 185, spells = { 2550, 3102, 3413, 18260 } },
  { name = "fishing", skillLine = 356, spells = { 7620, 7731, 7732, 18248 } },
}

-- "Attack", which every character knows: a spell API that says no to it
-- (and to every profession spell) is not really answering, so the spell
-- source stays silent then.
Compat.ALWAYS_KNOWN_SPELL = 6603

local function englishClient()
  local okLocale, locale = pcall(GetLocale or function() return nil end)
  locale = okLocale and Compat.safeString(locale) or nil
  return locale == "enUS" or locale == "enGB"
end

-- Source 1: GetProfessions + GetProfessionInfo (later clients). Matched by
-- skill-line ID, so any locale works; by name only on an English client.
-- Answers only when it finds at least one profession.
local function skillsFromProfessions()
  if type(GetProfessions) ~= "function" or type(GetProfessionInfo) ~= "function" then
    return nil
  end
  local byLine = {}
  for i = 1, #Compat.PROFESSIONS do
    local p = Compat.PROFESSIONS[i]
    byLine[p.skillLine] = p.name
  end
  local ok, a, b, c, d, e, f = pcall(GetProfessions)
  if not ok then
    return nil
  end
  local indexes = { a, b, c, d, e, f }
  local out, any = {}, false
  for slot = 1, 6 do
    local index = plainNumber(indexes[slot])
    if index then
      local okInfo, name, _, _, _, _, _, skillLine = pcall(GetProfessionInfo, index)
      if okInfo then
        local key = byLine[plainNumber(skillLine) or -1]
        name = Compat.safeString(name)
        if not key and name and englishClient() then
          key = string.lower(name)
        end
        if key then
          out[key] = true
          any = true
        end
      end
    end
  end
  return any and out or nil
end

-- Source 2: the skill lines. Only on an English client (the names are
-- localized and the gate table is English). Classic lists only the visible
-- rows: a collapsed header hides its skills, so absence proves nothing.
-- Unknown (nil) then, never expanded. Also nil when the API is missing or
-- lists nothing (Forever lists nothing, 0.17.33).
local function skillsFromSkillLines()
  if type(GetNumSkillLines) ~= "function" or type(GetSkillLineInfo) ~= "function" then
    return nil
  end
  if not englishClient() then
    return nil
  end
  local ok, n = pcall(GetNumSkillLines)
  n = ok and plainNumber(n) or 0
  local out, any, sawExpanded = {}, false, false
  for i = 1, n do
    local okLine, name, isHeader, isExpanded = pcall(GetSkillLineInfo, i)
    if okLine and isHeader then
      if isExpanded then
        sawExpanded = true
      else
        return nil
      end
    end
    name = okLine and Compat.safeString(name) or nil
    if name then
      out[string.lower(name)] = true
      any = true
    end
  end
  if not sawExpanded then
    return nil
  end
  return any and out or nil
end

-- true when IsPlayerSpell or IsSpellKnown says the spell is known, false
-- when one gave a plain "no" and none said yes, nil when neither answered.
local function spellKnown(spellID)
  local answered = false
  local fns = { IsPlayerSpell, IsSpellKnown }
  for i = 1, 2 do
    local fn = fns[i]
    if type(fn) == "function" then
      local ok, v = pcall(fn, spellID)
      if ok and v ~= nil and not Compat.isSecret(v) then
        answered = true
        if v then
          return true
        end
      end
    end
  end
  if answered then
    return false
  end
  return nil
end

-- Source 3: spell knowledge over every rank spell of each profession, any
-- locale. Answers when a profession spell is known, or when the API proves
-- it works by knowing Attack (then the set is empty: no professions).
local function skillsFromSpells()
  if type(IsPlayerSpell) ~= "function" and type(IsSpellKnown) ~= "function" then
    return nil
  end
  local out, any = {}, false
  for i = 1, #Compat.PROFESSIONS do
    local p = Compat.PROFESSIONS[i]
    for j = 1, #p.spells do
      if spellKnown(p.spells[j]) then
        out[p.name] = true
        any = true
        break
      end
    end
  end
  -- 0.17.33 review: an empty set is unknown, not "no professions". If the
  -- client hides profession rank spells, failing closed would hide every
  -- Camping 101 pickup; the empty-gossip re-check still clears a giver.
  if any then
    return out
  end
  return nil
end

-- Tried in order; the first source that answers wins (/tl probe prints
-- which one).
Compat.SKILL_SOURCES = {
  { name = "professions", read = skillsFromProfessions },
  { name = "skill lines", read = skillsFromSkillLines },
  { name = "spells", read = skillsFromSpells },
}

-- The player's professions as a set of lowercase names ("herbalism" =
-- true), for profession-gated pickups (QuestDB.skillOk), plus the name of
-- the source that answered. nil, nil when no source can say: unknown, so
-- nothing is gated.
function Compat.readSkills()
  for i = 1, #Compat.SKILL_SOURCES do
    local src = Compat.SKILL_SOURCES[i]
    local ok, set = pcall(src.read)
    if ok and type(set) == "table" then
      return set, src.name
    end
  end
  return nil, nil
end

function Compat.skillNames()
  return (Compat.readSkills())
end

-- 0.17.52: the rank number in a spellbook or trainer subtext, read from its
-- digits so any locale works ("Rank 3" -> 3); 0 when it has none.
function Compat.rankNumber(sub)
  sub = Compat.safeString(sub)
  return (sub and tonumber(sub:match("(%d+)"))) or 0
end

-- The spellbook as tabs ({ offset, count }) plus a reader for one slot
-- (name, subtext): C_SpellBook first, the classic globals after.
local function spellBookSource()
  local function num(v)
    return not Compat.isSecret(v) and tonumber(v) or nil
  end
  local tabs = {}
  local SB = C_SpellBook
  if type(SB) == "table" and SB.GetNumSpellBookSkillLines and SB.GetSpellBookSkillLineInfo
      and SB.GetSpellBookItemName then
    local bank = (type(Enum) == "table" and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player) or 0
    for t = 1, num(SB.GetNumSpellBookSkillLines()) or 0 do
      local info = SB.GetSpellBookSkillLineInfo(t)
      if type(info) == "table" then
        tabs[#tabs + 1] = { num(info.itemIndexOffset), num(info.numSpellBookItems) }
      end
    end
    return tabs, function(i)
      return SB.GetSpellBookItemName(i, bank)
    end
  end
  local nameOf = GetSpellBookItemName or GetSpellName
  if type(GetNumSpellTabs) == "function" and type(GetSpellTabInfo) == "function" and type(nameOf) == "function" then
    local book = BOOKTYPE_SPELL or "spell"
    for t = 1, num(GetNumSpellTabs()) or 0 do
      local _, _, offset, count = GetSpellTabInfo(t)
      tabs[#tabs + 1] = { num(offset), num(count) }
    end
    return tabs, function(i)
      return nameOf(i, book)
    end
  end
  return nil
end

local function readSpellBook()
  local tabs, nameOf = spellBookSource()
  if not tabs then
    return nil
  end
  local set, any = {}, false
  for t = 1, #tabs do
    local offset, count = tabs[t][1], tabs[t][2]
    if offset and count then
      for i = offset + 1, offset + count do
        local name, sub = nameOf(i)
        name = Compat.safeString(name)
        if name then
          any = true
          local rank = Compat.rankNumber(sub)
          if (set[name] or -1) < rank then
            set[name] = rank
          end
        end
      end
    end
  end
  return any and set or nil
end

-- 0.17.52: the player's spellbook as { [spell name] = highest known rank
-- number (0 for a spell with no rank) }, so a trainer service already
-- learned is never "due" (Trainer.dueSpells). nil when the book cannot be
-- read or reads empty (every character knows spells): no signal. Secret
-- names are skipped. pcall-guarded, listed in /tl apicheck.
function Compat.knownSpellRanks()
  local ok, set = pcall(readSpellBook)
  if ok and type(set) == "table" then
    return set
  end
  return nil
end

-- /tl apicheck: which Mainline C_ functions and classic globals answer on
-- this client. One line each, "yes" or "no".
Compat.API_CHECK = {
  { "MerchantFrame", function() return MerchantFrame end },
  { "MailFrame", function() return MailFrame end },
  { "BankFrame", function() return BankFrame end },
  { "AuctionFrame", function() return AuctionFrame end },
  { "TradeFrame", function() return TradeFrame end },
  { "C_Spell.GetSpellCooldown", function() return C_Spell and C_Spell.GetSpellCooldown end },
  { "C_Spell.GetSpellInfo", function() return C_Spell and C_Spell.GetSpellInfo end },
  { "C_Item.GetItemInfo", function() return C_Item and C_Item.GetItemInfo end },
  { "C_TaxiMap.GetAllTaxiNodes", function() return C_TaxiMap and C_TaxiMap.GetAllTaxiNodes end },
  { "Enum.FlightPathState", function() return type(Enum) == "table" and Enum.FlightPathState end },
  { "GetTaxiMapID", function() return GetTaxiMapID end },
  { "GetSpellCooldown", function() return GetSpellCooldown end },
  { "GetSpellInfo", function() return GetSpellInfo end },
  { "GetItemInfo", function() return GetItemInfo end },
  { "NumTaxiNodes", function() return NumTaxiNodes end },
  { "TaxiNodeName", function() return TaxiNodeName end },
  { "TaxiNodeGetType", function() return TaxiNodeGetType end },
  { "UnitName", function() return UnitName end },
  { "UnitOnTaxi", function() return UnitOnTaxi end },
  { "UnitGUID", function() return UnitGUID end },
  -- no-dialogue giver watch (Core/Availability.lua watchGiver)
  { "CheckInteractDistance", function() return CheckInteractDistance end },
  -- 0.16.9 corpse arrow while you are a ghost
  { "UnitIsGhost", function() return UnitIsGhost end },
  { "C_DeathInfo.GetCorpseMapPosition", function() return C_DeathInfo and C_DeathInfo.GetCorpseMapPosition end },
  { "GetBindLocation", function() return GetBindLocation end },
  { "C_Container.GetItemCooldown", function() return C_Container and C_Container.GetItemCooldown end },
  { "C_Trainer.GetTrainerServiceInfo", function() return C_Trainer and C_Trainer.GetTrainerServiceInfo end },
  { "C_AddOns.IsAddOnLoaded", function() return C_AddOns and C_AddOns.IsAddOnLoaded end },
  { "GetItemCooldown", function() return GetItemCooldown end },
  { "GetNumTrainerServices", function() return GetNumTrainerServices end },
  { "GetTrainerServiceInfo", function() return GetTrainerServiceInfo end },
  { "GetTrainerServiceLevelReq", function() return GetTrainerServiceLevelReq end },
  { "GetTrainerServiceCost", function() return GetTrainerServiceCost end },
  { "IsTradeskillTrainer", function() return IsTradeskillTrainer end },
  { "IsAddOnLoaded", function() return IsAddOnLoaded end },
  { "C_NamePlate.GetNamePlates", function() return C_NamePlate and C_NamePlate.GetNamePlates end },
  { "UnitExists", function() return UnitExists end },
  { "UnitLevel", function() return UnitLevel end },
  -- 0.14.0 class quests (player class and race files)
  { "UnitClass", function() return UnitClass end },
  { "UnitRace", function() return UnitRace end },
  -- 0.12.0 leveling timer level cap
  { "GetMaxLevelForPlayerExpansion", function() return GetMaxLevelForPlayerExpansion end },
  { "GetMaxPlayerLevel", function() return GetMaxPlayerLevel end },
  { "IsPlayerAtEffectiveMaxLevel", function() return IsPlayerAtEffectiveMaxLevel end },
  -- 0.10.1 click a step line to show it on the map
  { "OpenWorldMap", function() return OpenWorldMap end },
  { "WorldMapFrame.SetMapID", function() return WorldMapFrame and WorldMapFrame.SetMapID end },
  { "C_Map.SetUserWaypoint", function() return C_Map and C_Map.SetUserWaypoint end },
  -- 0.17.48 the zone that holds a DB point (Compat.zoneAtMapPos)
  { "C_Map.GetMapPosFromWorldPos", function() return C_Map and C_Map.GetMapPosFromWorldPos end },
  { "C_Map.GetMapInfoAtPosition", function() return C_Map and C_Map.GetMapInfoAtPosition end },
  { "UiMapPoint.CreateFromCoordinates", function() return UiMapPoint and UiMapPoint.CreateFromCoordinates end },
  { "C_SuperTrack.SetSuperTrackedUserWaypoint", function() return C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint end },
  { "C_QuestLog.GetQuestLink", function() return C_QuestLog and C_QuestLog.GetQuestLink end },
  { "GetQuestLink", function() return GetQuestLink end },
  -- Quest completion: Snapshot asks the bulk call, else the per-id flag.
  -- "yes" only means the function exists, not that it answers truthfully.
  { "C_QuestLog.IsQuestFlaggedCompleted", function() return C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted end },
  { "C_QuestLog.GetAllCompletedQuestIDs", function() return C_QuestLog and C_QuestLog.GetAllCompletedQuestIDs end },
  { "GetQuestsCompleted", function() return GetQuestsCompleted end },
  { "ChatFrameUtil.InsertLink", function() return ChatFrameUtil and ChatFrameUtil.InsertLink end },
  { "ChatEdit_InsertLink", function() return ChatEdit_InsertLink end },
  { "UnitIsPlayer", function() return UnitIsPlayer end },
  { "UnitIsUnit", function() return UnitIsUnit end },
  { "UnitInParty", function() return UnitInParty end },
  { "UnitInRaid", function() return UnitInRaid end },
  { "UnitIsTapDenied", function() return UnitIsTapDenied end },
  -- 0.17.6 arrow: a live objective mob targeted or on a nameplate
  { "UnitIsDead", function() return UnitIsDead end },
  { "UnitCanAttack", function() return UnitCanAttack end },
  { "C_NamePlate.GetNamePlates", function() return C_NamePlate and C_NamePlate.GetNamePlates end },
  -- 0.12.1 QUEST_GREETING lists and selects
  { "GetNumAvailableQuests", function() return GetNumAvailableQuests end },
  { "GetAvailableTitle", function() return GetAvailableTitle end },
  { "GetAvailableQuestInfo", function() return GetAvailableQuestInfo end },
  { "GetNumActiveQuests", function() return GetNumActiveQuests end },
  { "GetActiveTitle", function() return GetActiveTitle end },
  { "GetActiveQuestID", function() return GetActiveQuestID end },
  { "SelectAvailableQuest", function() return SelectAvailableQuest end },
  { "SelectActiveQuest", function() return SelectActiveQuest end },
  { "GetQuestID", function() return GetQuestID end },
  { "C_QuestLog.IsComplete", function() return C_QuestLog and C_QuestLog.IsComplete end },
  { "GetQuestLogTitle", function() return GetQuestLogTitle end },
  { "GetNumQuestLogEntries", function() return GetNumQuestLogEntries end },
  { "QuestFrameGreetingPanel", function() return QuestFrameGreetingPanel end },
  -- 0.12.0 leveling timer
  { "UnitXP", function() return UnitXP end },
  { "UnitXPMax", function() return UnitXPMax end },
  { "UnitIsAFK", function() return UnitIsAFK end },
  { "time", function() return time end },
  { "issecretvalue", function() return issecretvalue end },
  -- 0.13.0 vendor stops (junk sell, repair, durability, ammo, restock)
  { "C_Container.GetContainerNumSlots", function() return C_Container and C_Container.GetContainerNumSlots end },
  { "C_Container.GetContainerItemInfo", function() return C_Container and C_Container.GetContainerItemInfo end },
  { "C_Container.UseContainerItem", function() return C_Container and C_Container.UseContainerItem end },
  { "GetContainerNumSlots", function() return GetContainerNumSlots end },
  { "GetContainerItemInfo", function() return GetContainerItemInfo end },
  { "UseContainerItem", function() return UseContainerItem end },
  { "C_Item.GetItemInfoInstant", function() return C_Item and C_Item.GetItemInfoInstant end },
  { "GetItemInfoInstant", function() return GetItemInfoInstant end },
  { "GetInventoryItemDurability", function() return GetInventoryItemDurability end },
  { "GetInventoryItemID", function() return GetInventoryItemID end },
  { "GetInventoryItemCount", function() return GetInventoryItemCount end },
  { "GetMoney", function() return GetMoney end },
  { "CanMerchantRepair", function() return CanMerchantRepair end },
  { "GetRepairAllCost", function() return GetRepairAllCost end },
  { "RepairAllItems", function() return RepairAllItems end },
  { "GetMerchantNumItems", function() return GetMerchantNumItems end },
  { "GetMerchantItemID", function() return GetMerchantItemID end },
  -- 0.15.0 target button and the TLTarget macro
  { "CreateMacro", function() return CreateMacro end },
  { "EditMacro", function() return EditMacro end },
  { "GetMacroIndexByName", function() return GetMacroIndexByName end },
  { "GetNumMacros", function() return GetNumMacros end },
  { "MAX_CHARACTER_MACROS", function() return MAX_CHARACTER_MACROS end },
  { "MAX_ACCOUNT_MACROS", function() return MAX_ACCOUNT_MACROS end },
  -- 0.16.0 party sync (Core/Party.lua)
  { "IsInGroup", function() return IsInGroup end },
  { "C_ChatInfo.RegisterAddonMessagePrefix", function() return C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix end },
  { "C_ChatInfo.SendAddonMessage", function() return C_ChatInfo and C_ChatInfo.SendAddonMessage end },
  { "Enum.SendAddonMessageResult", function() return type(Enum) == "table" and Enum.SendAddonMessageResult end },
  { "Enum.RegisterAddonMessagePrefixResult", function() return type(Enum) == "table" and Enum.RegisterAddonMessagePrefixResult end },
  { "RegisterAddonMessagePrefix", function() return RegisterAddonMessagePrefix end },
  { "SendAddonMessage", function() return SendAddonMessage end },
  { "IsInRaid", function() return IsInRaid end },
  { "GetNormalizedRealmName", function() return GetNormalizedRealmName end },
  -- 0.17.4 log cleanup (abandon on the player's own click, log cap)
  { "C_QuestLog.SetSelectedQuest", function() return C_QuestLog and C_QuestLog.SetSelectedQuest end },
  { "C_QuestLog.SetAbandonQuest", function() return C_QuestLog and C_QuestLog.SetAbandonQuest end },
  { "C_QuestLog.AbandonQuest", function() return C_QuestLog and C_QuestLog.AbandonQuest end },
  { "C_QuestLog.GetLogIndexForQuestID", function() return C_QuestLog and C_QuestLog.GetLogIndexForQuestID end },
  { "C_QuestLog.GetMaxNumQuestsCanAccept", function() return C_QuestLog and C_QuestLog.GetMaxNumQuestsCanAccept end },
  { "SelectQuestLogEntry", function() return SelectQuestLogEntry end },
  { "SetAbandonQuest", function() return SetAbandonQuest end },
  { "AbandonQuest", function() return AbandonQuest end },
  { "GetQuestLogIndexByID", function() return GetQuestLogIndexByID end },
  { "MAX_QUESTLOG_QUESTS", function() return MAX_QUESTLOG_QUESTS end },
  -- 0.17.5 mount savings (Core/Mount.lua)
  { "C_MerchantFrame.GetItemInfo", function() return C_MerchantFrame and C_MerchantFrame.GetItemInfo end },
  { "GetMerchantItemInfo", function() return GetMerchantItemInfo end },
  { "IsPlayerSpell", function() return IsPlayerSpell end },
  { "IsSpellKnown", function() return IsSpellKnown end },
  -- 0.17.52 trainer reminders skip spells already in the spellbook.
  { "C_SpellBook.GetSpellBookItemName", function() return C_SpellBook and C_SpellBook.GetSpellBookItemName end },
  { "GetSpellBookItemName", function() return GetSpellBookItemName end },
  { "GetNumSpellTabs", function() return GetNumSpellTabs end },
  { "spellbook readable (knownSpellRanks)", function() return Compat.knownSpellRanks() end },
  { "GetNumSkillLines", function() return GetNumSkillLines end },
  { "GetSkillLineInfo", function() return GetSkillLineInfo end },
  { "GetProfessions", function() return GetProfessions end },
  { "GetProfessionInfo", function() return GetProfessionInfo end },
  { "riding spell IDs known (RIDING_SPELLS)", function() return Compat.ridingKnown() end },
  { "GetNumSkillLines answers", function() return type(GetNumSkillLines) == "function" and select(2, pcall(GetNumSkillLines)) end },
  -- 0.17.14 settings sub-pages: which options API this client takes.
  { "Settings.RegisterCanvasLayoutCategory", function() return type(Settings) == "table" and Settings.RegisterCanvasLayoutCategory end },
  { "Settings.RegisterCanvasLayoutSubcategory", function() return type(Settings) == "table" and Settings.RegisterCanvasLayoutSubcategory end },
  { "InterfaceOptions_AddCategory", function() return InterfaceOptions_AddCategory end },
  { "InterfaceOptionsFrame_OpenToCategory", function() return InterfaceOptionsFrame_OpenToCategory end },
}

function Compat.apiReport()
  local lines = { "TrueLevel API check (yes = exists on this client):" }
  for i = 1, #Compat.API_CHECK do
    local row = Compat.API_CHECK[i]
    local ok, v = pcall(row[2])
    lines[#lines + 1] = "  " .. row[1] .. ": " .. ((ok and v ~= nil and v ~= false) and "yes" or "no")
  end
  return lines
end

function Compat.inCombat()
  if UnitAffectingCombat then
    return UnitAffectingCombat("player") and true or false
  end
  return false
end

-- 0.16.3 /tl perf: the millisecond clock (debugprofilestop). Offline it
-- falls back to os.clock, else a clock that always reads 0.
function Compat.profileClock()
  if type(debugprofilestop) == "function" then
    return debugprofilestop
  end
  if type(os) == "table" and type(os.clock) == "function" then
    return function()
      return os.clock() * 1000
    end
  end
  return function()
    return 0
  end
end

function Compat.inCombatLockdown()
  if InCombatLockdown then
    return InCombatLockdown() and true or false
  end
  return false
end

-- True when a real timer exists (Compat.after otherwise runs fn at once).
function Compat.hasTimer()
  return (C_Timer and C_Timer.After) ~= nil
end

function Compat.after(seconds, fn)
  if C_Timer and C_Timer.After then
    C_Timer.After(seconds, fn)
  else
    fn()
  end
end

-- The user waypoint TrueLevel itself placed, or nil. clearWaypoint only
-- removes a waypoint while it is still ours, so a pin the player set by hand
-- (or another addon set) survives every resolve.
local ownWaypoint = nil

local function sameWaypoint(point, own)
  if not point or not own then
    return false
  end
  local px, py
  if point.position then
    px, py = vecXY(point.position)
  end
  if px == nil then
    px, py = point.x, point.y
  end
  local mapID = point.uiMapID or point.mapID
  if mapID ~= own.mapID or not px or not py then
    return false
  end
  return math.abs(px - own.x) < 0.0005 and math.abs(py - own.y) < 0.0005
end

function Compat.ownsWaypoint()
  return ownWaypoint ~= nil
end

-- Best-effort user waypoint. Arrow rendering does not depend on this.
function Compat.setWaypoint(mapID, x, y)
  if not mapID or not x or not y then
    return false
  end
  local px, py = ns.Util.toPercent(x, y)
  px, py = px / 100, py / 100
  if not (C_Map and C_Map.CanSetUserWaypointOnMap and C_Map.SetUserWaypoint) then
    return false
  end
  if not C_Map.CanSetUserWaypointOnMap(mapID) then
    return false
  end
  local point
  if UiMapPoint and UiMapPoint.CreateFromCoordinates then
    point = UiMapPoint.CreateFromCoordinates(mapID, px, py)
  elseif UiMapPoint and UiMapPoint.CreateFromVector2D then
    point = UiMapPoint.CreateFromVector2D(mapID, { x = px, y = py })
  end
  if not point then
    return false
  end
  C_Map.SetUserWaypoint(point)
  ownWaypoint = { mapID = mapID, x = px, y = py }
  if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
    C_SuperTrack.SetSuperTrackedUserWaypoint(true)
  end
  return true
end

-- 0.10.1 click a step line: open the world map on a zone. Out of combat
-- only (the caller checks); OpenWorldMap first, else WorldMapFrame.
function Compat.openWorldMap(mapID)
  if not mapID then
    return false
  end
  if type(OpenWorldMap) == "function" then
    return pcall(OpenWorldMap, mapID) and true or false
  end
  if WorldMapFrame and WorldMapFrame.SetMapID then
    if type(ShowUIPanel) == "function" and WorldMapFrame.IsShown and not WorldMapFrame:IsShown() then
      pcall(ShowUIPanel, WorldMapFrame)
    end
    return pcall(WorldMapFrame.SetMapID, WorldMapFrame, mapID) and true or false
  end
  return false
end

-- Chat link for a quest id, or nil when no link API exists.
function Compat.questLink(questID)
  if not questID then
    return nil
  end
  local fn = (C_QuestLog and C_QuestLog.GetQuestLink) or GetQuestLink
  if type(fn) ~= "function" then
    return nil
  end
  local ok, link = pcall(fn, questID)
  return ok and Compat.safeString(link) or nil
end

function Compat.insertChatLink(link)
  if not link then
    return false
  end
  if ChatFrameUtil and ChatFrameUtil.InsertLink then
    return pcall(ChatFrameUtil.InsertLink, link) and true or false
  end
  if type(ChatEdit_InsertLink) == "function" then
    return pcall(ChatEdit_InsertLink, link) and true or false
  end
  return false
end

-- Clear only a waypoint TrueLevel set. If the player has since replaced it
-- with their own, forget ours and leave theirs alone.
function Compat.clearWaypoint()
  if not ownWaypoint then
    return false
  end
  local own = ownWaypoint
  ownWaypoint = nil
  if not (C_Map and C_Map.ClearUserWaypoint) then
    return false
  end
  if C_Map.GetUserWaypoint then
    local current = C_Map.GetUserWaypoint()
    if not current or not sameWaypoint(current, own) then
      return false
    end
  end
  C_Map.ClearUserWaypoint()
  return true
end

-- Bag count for vendor-bought quest reagents (GetItemCount, not including bank).
function Compat.itemCount(itemId)
  if not itemId then
    return 0
  end
  if type(GetItemCount) == "function" then
    local n = GetItemCount(itemId, false)
    return tonumber(n) or 0
  end
  return 0
end

-- Forever is vanilla-era content on a modern client (interface 16001).
-- Prefer the Dragonflight+ Settings API; fall back to Interface Options.
function Compat.registerOptionsCategory(panel, title)
  if not panel then
    return "none"
  end
  panel.name = title or "TrueLevel"
  if type(Settings) == "table" and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
    local category = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
    if category then
      Settings.RegisterAddOnCategory(category)
      ns.optionsCategory = category
      return "settings"
    end
  end
  if InterfaceOptions_AddCategory then
    InterfaceOptions_AddCategory(panel)
    return "interface-options"
  end
  return "standalone"
end

-- 0.17.14: a child page under the TrueLevel entry (the "+" in Options >
-- AddOns). Modern clients take a canvas subcategory of the parent's
-- category; older ones take panel.parent = the parent's name.
function Compat.registerOptionsSubcategory(parentPanel, panel, title)
  if not parentPanel or not panel then
    return "none"
  end
  panel.name = title or "Page"
  panel.parent = parentPanel.name
  local parentCat = ns.optionsCategory
  if parentCat and type(Settings) == "table" and Settings.RegisterCanvasLayoutSubcategory then
    local sub = Settings.RegisterCanvasLayoutSubcategory(parentCat, panel, panel.name)
    if sub then
      return "settings"
    end
    return "standalone"
  end
  if InterfaceOptions_AddCategory then
    InterfaceOptions_AddCategory(panel)
    return "interface-options"
  end
  return "standalone"
end

-- 0.17.14: hover help for option rows (GameTooltip).
function Compat.showTooltip(owner, title, lines)
  if not GameTooltip or not owner then
    return false
  end
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:SetText(title or "", 1, 0.82, 0)
  for i = 1, lines and #lines or 0 do
    if lines[i] and lines[i] ~= "" then
      GameTooltip:AddLine(lines[i], 0.9, 0.9, 0.9, true)
    end
  end
  GameTooltip:Show()
  return true
end

function Compat.hideTooltip()
  if GameTooltip then
    GameTooltip:Hide()
  end
end

function Compat.openOptionsCategory(panel)
  if type(Settings) == "table" and Settings.OpenToCategory then
    local cat = ns.optionsCategory
    if cat then
      local id = panel and panel.name
      if cat.GetID then
        id = cat:GetID()
      elseif cat.ID then
        id = cat.ID
      end
      Settings.OpenToCategory(id)
      return true
    end
    if panel and panel.name then
      Settings.OpenToCategory(panel.name)
      return true
    end
  end
  if InterfaceOptionsFrame_OpenToCategory and panel then
    InterfaceOptionsFrame_OpenToCategory(panel)
    InterfaceOptionsFrame_OpenToCategory(panel)
    return true
  end
  return false
end
