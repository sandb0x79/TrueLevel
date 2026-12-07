--[[
  Forever API wrappers.

  Forever (1.60.1, interface 16001) is vanilla-era content on the modern
  client. Quest APIs live on C_QuestLog, not Classic Era globals such as
  GetQuestLogTitle. Every call here is documented for Forever 1.60.1;
  see README for what is verified vs assumed.
]]

local ns = TrueLevel
local Compat = {}
ns.Compat = Compat

local function has(tbl, key)
  return type(tbl) == "table" and tbl[key] ~= nil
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

function Compat.playerLevel()
  if UnitLevel then
    return UnitLevel("player") or 1
  end
  return 1
end

function Compat.playerClass()
  if UnitClass then
    local _, classFile = UnitClass("player")
    return classFile
  end
  return nil
end

function Compat.playerRace()
  if UnitRace then
    local _, raceFile = UnitRace("player")
    return raceFile
  end
  return nil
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

function Compat.mapName(mapID)
  if mapID and C_Map and C_Map.GetMapInfo then
    local info = C_Map.GetMapInfo(mapID)
    if info then
      return info.name
    end
  end
  return nil
end

function Compat.playerFacing()
  if GetPlayerFacing then
    return GetPlayerFacing()
  end
  return nil
end

function Compat.inCombat()
  if UnitAffectingCombat then
    return UnitAffectingCombat("player") and true or false
  end
  return false
end

function Compat.inCombatLockdown()
  if InCombatLockdown then
    return InCombatLockdown() and true or false
  end
  return false
end

function Compat.after(seconds, fn)
  if C_Timer and C_Timer.After then
    C_Timer.After(seconds, fn)
  else
    fn()
  end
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
  if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
    C_SuperTrack.SetSuperTrackedUserWaypoint(true)
  end
  return true
end

function Compat.clearWaypoint()
  if C_Map and C_Map.ClearUserWaypoint then
    C_Map.ClearUserWaypoint()
  end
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
