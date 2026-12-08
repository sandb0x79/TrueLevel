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
GetItemCount = function(itemId)
  local p = _G.MockPlayer or {}
  local bags = p.itemCount or {}
  return bags[itemId] or 0
end
UnitAffectingCombat = function()
  return _G.MockPlayer and _G.MockPlayer.combat or false
end
GetTime = function()
  return _G.MockNow or 0
end
GetPlayerFacing = function()
  return _G.MockPlayer and _G.MockPlayer.facing or 0
end
GetSpellCooldown = function(id)
  local p = _G.MockPlayer or {}
  if id == 8690 then
    if p.hearthReady == false then
      return 1, 3600
    end
    return 0, 0
  end
  return 0, 0
end
GetBindLocation = function()
  local p = _G.MockPlayer or {}
  return p.bindZone or p.zone
end
CreateVector2D = function(x, y)
  return {
    x = x,
    y = y,
    GetXY = function(self)
      return self.x, self.y
    end,
  }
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
UnitName = function(unit)
  local p = _G.MockPlayer or {}
  if unit == "target" then
    return p.targetName
  end
  if unit == "mouseover" then
    return p.mouseoverName
  end
  if unit == "npc" or unit == "questnpc" then
    return p.npcName
  end
  return p.name
end
GetQuestID = function()
  local p = _G.MockPlayer or {}
  return p.dialogQuestID
end

local MAP_WORLD = 4000

local function mapFrac(x, y)
  if not x or not y then
    return nil, nil
  end
  if x > 1 or y > 1 then
    return x / 100, y / 100
  end
  return x, y
end

C_Map = {
  GetBestMapForUnit = function()
    local p = _G.MockPlayer or {}
    return p.bestMapID or p.mapID or 1429
  end,
  GetPlayerMapPosition = function(mapID)
    local p = _G.MockPlayer or {}
    if mapID and p.mapPositions and p.mapPositions[mapID] then
      local xy = p.mapPositions[mapID]
      local x, y = xy[1], xy[2]
      return {
        GetXY = function()
          return x, y
        end,
      }
    end
    local best = p.bestMapID or p.mapID
    if mapID and best and mapID ~= best then
      return nil
    end
    local x, y = p.x or 0.482, p.y or 0.428
    return {
      GetXY = function()
        return x, y
      end,
    }
  end,
  GetMapInfo = function(id)
    if id == 1429 then
      return { name = "Elwynn Forest", parentMapID = 1414 }
    end
    if id == 1445 then
      return { name = "Dustwallow Marsh", parentMapID = 1414 }
    end
    if id == 5000 then
      return { name = "Foothold Citadel", parentMapID = 1445 }
    end
    return { name = "Unknown" }
  end,
  GetMapWorldSize = function(mapID)
    if mapID == 5000 then
      return 400, 400
    end
    return MAP_WORLD, MAP_WORLD
  end,
  -- Continent yards: world X north, world Y west. Child map 5000 (Theramore)
  -- shares Dustwallow 1445 space. Other zones are offset so cross-map
  -- distances are not accidentally ~0.
  GetWorldPosFromMapPos = function(mapID, pos)
    local fx, fy
    if pos.GetXY then
      fx, fy = pos:GetXY()
    else
      fx, fy = pos.x, pos.y
    end
    if mapID == 5000 then
      fx = 0.667 + (fx - 0.5) * 0.1
      fy = 0.472 + (fy - 0.5) * 0.1
      mapID = 1445
    end
    local ox, oy = 0, 0
    if mapID == 1424 then
      ox = 20000
    elseif mapID == 1429 then
      oy = 20000
    end
    -- Map %: x east, y south. World: X north = (1-fy)*size, Y west = (1-fx)*size.
    return 1, { x = ox + (1 - fy) * MAP_WORLD, y = oy + (1 - fx) * MAP_WORLD }
  end,
}

local M = {}

function M.reset()
  completed = {}
  log = {}
  -- A fresh mock client is a fresh session: drop Snapshot's carried completions.
  if _G.TrueLevel and TrueLevel.Snapshot and TrueLevel.Snapshot.resetCompletedCache then
    TrueLevel.Snapshot.resetCompletedCache()
  end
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
