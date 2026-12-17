--[[
  A quest's stored zone (DB/Quest.lua field 6) when the server row gives
  none, and the check that keeps instance area ids off the zone maps.

    local QZONE = dofile("tools/quest_zone.lua")
    QZONE.fallbackUi(q, N, O)      --> uiMapID or 0
    QZONE.areaCollisions(Q, sortOf) --> list of problem strings
    QZONE.readZones(path)           --> names, instance (QuestieDB zones.lua)
    QZONE.instanceSort(id, sort, instance)       --> true if the dungeon bit is due
    QZONE.missingDungeonBit(Q, sortOf, instance) --> list of problem strings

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

-- QuestieDB zones.lua: id -> constant name for every zone, and the set of
-- instance areas, the ids under its "Classic dungeons and raids" and
-- "Forever: instance areas" comment blocks. Shared by tools/build_questdb.lua
-- (the dungeon bit) and tools/audit_zones.lua. Returns nil when the file is
-- not there.
function M.readZones(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local names, instance = {}, {}
  local inInstances = false
  for line in f:lines() do
    if line:match("^%s*%-%-") then
      inInstances = (line:match("Classic dungeons and raids") or line:match("Forever: instance areas")) ~= nil
    end
    local nm, id = line:match("^%s*([%u%d_]+)%s*=%s*(%d+)")
    if nm then
      names[tonumber(id)] = nm
      if inInstances then
        instance[tonumber(id)] = true
      end
    end
  end
  f:close()
  return names, instance
end

-- Quests QuestieDB sorts into an instance area that are still not dungeon
-- quests: the one place the dungeon-bit rule makes an exception. Each is a
-- talk-only step the player does in the open world.
M.INSTANCE_SORT_EXCEPTIONS = {
  -- Hamuul Runetotem (Thunder Bluff) sends you on to Nara Wildmane; no
  -- objectives. QuestieDB sorts both to Wailing Caverns, the chain's goal.
  [1489] = "Hamuul Runetotem, talk only",
  [1490] = "Nara Wildmane, talk only",
}

-- The dungeon bit (DB/Quest.lua field 7, bit 1) is due when QuestieDB sorts
-- the quest into an instance area. Before this, 100 such quests (Q167 and
-- Q168 in the Deadmines, the Forever instance areas) had no bit, so the
-- planner offered them as open-world pickups (2026-12-17).
function M.instanceSort(id, sort, instance)
  return sort ~= nil and instance[sort] == true and not M.INSTANCE_SORT_EXCEPTIONS[id]
end

-- Shipped-data check: every quest with an instance-area sort has the bit.
function M.missingDungeonBit(Q, sortOf, instance)
  local out = {}
  for id, q in pairs(Q) do
    local zs = sortOf(id)
    if M.instanceSort(id, zs, instance) and (tonumber(q[7]) or 0) % 2 == 0 then
      out[#out + 1] = string.format("Q%d sorted to instance area %d has no dungeon bit", id, zs)
    end
  end
  table.sort(out)
  return out
end

return M
