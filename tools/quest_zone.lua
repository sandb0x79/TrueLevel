--[[
  A quest's stored zone (DB/Quest.lua field 6) when the server row gives
  none, and the check that keeps instance area ids off the zone maps.

    local QZONE = dofile("tools/quest_zone.lua")
    QZONE.fallbackUi(q, N, O)      --> uiMapID or 0
    QZONE.areaCollisions(Q, sortOf) --> list of problem strings

  fallbackUi is the build's own rule (tools/build_questdb.lua, and the
  repair route tools/apply_quest_zone_repair.lua): the first spawn map of
  the quest's givers (q[9], NPCs), then its start objects (q[10]), its
  enders (q[12], NPCs), then its kill targets (q[17], NPCs); 0 if none.
  N and O are id -> { name, packed spawns } as in DB/Spawns.lua.
]]

local AM = dofile("tools/area_map.lua")

local M = {}

local function firstSpawnUi(list, lookup)
  if type(list) ~= "table" then
    return 0
  end
  for i = 1, #list do
    local row = lookup[list[i]]
    if row and row[2] and row[2][1] then
      return row[2][1][1]
    end
  end
  return 0
end

function M.fallbackUi(q, N, O)
  local ui = firstSpawnUi(q[9], N)
  if ui == 0 then
    ui = firstSpawnUi(q[10], O)
  end
  if ui == 0 then
    ui = firstSpawnUi(q[12], N)
  end
  if ui == 0 then
    ui = firstSpawnUi(q[17], N)
  end
  return ui
end

-- Shipped-data check. sortOf(id) is the quest's zone sort from QuestieDB
-- (an AreaTable id, or nil). A quest sorted to an area id that only shares
-- a uiMapID's number (area_map.AREA_NOT_UI) must not be stored on that map
-- and must carry the dungeon bit (field 7, bit 1).
function M.areaCollisions(Q, sortOf)
  local out = {}
  for id, q in pairs(Q) do
    local zs = sortOf(id)
    if zs and AM.AREA_NOT_UI[zs] then
      if q[6] == zs then
        out[#out + 1] = string.format("Q%d stored on uiMapID %d (area %d is an instance)", id, zs, zs)
      end
      if (tonumber(q[7]) or 0) % 2 == 0 then
        out[#out + 1] = string.format("Q%d sorted to instance area %d has no dungeon bit", id, zs)
      end
    end
  end
  table.sort(out)
  return out
end

return M
