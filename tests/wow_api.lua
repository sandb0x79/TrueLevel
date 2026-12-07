-- Minimal Forever-shaped quest log used by Snapshot.capture tests.
-- Not a full client; just the C_QuestLog surface the addon reads.

local completed = {}
local log = {} -- questID -> { complete, objectives, title }

C_QuestLog = {
  IsQuestFlaggedCompleted = function(id)
    return completed[id] == true
  end,
  IsOnQuest = function(id)
    return log[id] ~= nil
  end,
  IsComplete = function(id)
    return log[id] and log[id].complete or false
  end,
  ReadyForTurnIn = function(id)
    return log[id] and log[id].complete or false
  end,
  GetQuestObjectives = function(id)
    return log[id] and log[id].objectives or {}
  end,
  GetTitleForQuestID = function(id)
    return log[id] and log[id].title or nil
  end,
  GetNumQuestLogEntries = function()
    local n = 0
    for _ in pairs(log) do
      n = n + 1
    end
    return n, n
  end,
  GetInfo = function(index)
    local i = 0
    for id, q in pairs(log) do
      i = i + 1
      if i == index then
        return { questID = id, title = q.title or "", isHeader = false }
      end
    end
    return nil
  end,
}

UnitLevel = function()
  return _G.MockPlayer and _G.MockPlayer.level or 1
end
UnitClass = function()
  local c = _G.MockPlayer and _G.MockPlayer.class or "WARRIOR"
  return c, c
end
UnitRace = function()
  local r = _G.MockPlayer and _G.MockPlayer.race or "Human"
  return r, r
end
UnitFactionGroup = function()
  return _G.MockPlayer and _G.MockPlayer.faction or "Alliance"
end
GetZoneText = function()
  return _G.MockPlayer and _G.MockPlayer.zone or "Elwynn Forest"
end
UnitAffectingCombat = function()
  return _G.MockPlayer and _G.MockPlayer.combat or false
end
GetTime = function()
  return _G.MockNow or 0
end
UnitGUID = function(unit)
  local p = _G.MockPlayer or {}
  if unit == "target" then
    return p.targetGUID
  end
  if unit == "mouseover" then
    return p.mouseoverGUID
  end
  if unit == "npc" or unit == "questnpc" then
    return p.npcGUID
  end
  return p.guid
end

C_Map = {
  GetBestMapForUnit = function()
    return _G.MockPlayer and _G.MockPlayer.mapID or 1429
  end,
  GetPlayerMapPosition = function()
    local p = _G.MockPlayer or {}
    local x, y = p.x or 0.482, p.y or 0.428
    return {
      GetXY = function()
        return x, y
      end,
    }
  end,
  GetMapInfo = function(id)
    if id == 1429 then
      return { name = "Elwynn Forest" }
    end
    return { name = "Unknown" }
  end,
}

local M = {}

function M.reset()
  completed = {}
  log = {}
  _G.MockPlayer = { level = 1, class = "WARRIOR", race = "Human", faction = "Alliance", mapID = 1429, x = 0.482, y = 0.428, zone = "Elwynn Forest" }
end

function M.complete(id)
  completed[id] = true
  log[id] = nil
end

function M.accept(id, fields)
  fields = fields or {}
  log[id] = {
    complete = fields.complete or false,
    objectives = fields.objectives or {},
    title = fields.title,
  }
end

function M.abandon(id)
  log[id] = nil
end

M.reset()
return M
