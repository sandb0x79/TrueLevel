--[[
  /tl mapbounds: ask the client for the world bounds of the Forever maps
  that DB/MapBounds.lua has no row for, and save them so an offline tool
  can write the rows (tools/ingest_mapbounds.lua).

  DB/MapBounds.lua comes from tools/vendor/conversion.json, which lists
  these maps as "added" with no transform, so spawns and quest zones on
  them cannot be turned into world yards (no arrow, no distance).

  For each map the command reads two corners through
  Compat.worldPosFromMap (C_Map.GetWorldPosFromMapPos):
    (0,0) top-left     -> world X = top,    world Y = left
    (1,1) bottom-right -> world X = bottom, world Y = right
  which is the row QuestDB.pctToWorld reads:
    B[uiMapID] = { continent, left, right, top, bottom }
  (world X is north, world Y is west; see Compat.worldPosFromMap).

  Saved to TrueLevelAccountDB.mapBoundsCapture:
    { build = "1.60.1.69893", at = <epoch>, maps = { [id] = row },
      failed = { [id] = "reason" } }
  A map the client cannot answer goes to failed with its reason and is
  asked again on the next run (a map not loaded yet can answer later); a
  later success replaces the failure. One pass over a short list on a
  slash command; nothing runs per frame.
]]

local ns = TrueLevel
local MapCapture = {}
ns.MapCapture = MapCapture

-- Forever uiMap ids used by DB/Spawns.lua, DB/Quest.lua (quest zone),
-- DB/Triggers.lua or listed in conversion.json "added_maps", with no row
-- in DB/MapBounds.lua (checked 0.17.63).
MapCapture.MAPS = {
  { 2482, "Mount Hyjal" },
  { 2521, "Zephras Isle" },
  { 2524, "Darkspear Islands" },
  { 2548, "Riverglades" },
  { 2652, "Shen'dralas" },
  { 2665, "Zephras Isle" },
}

local function finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- One map: the bounds row, or nil and a short reason. Never errors.
function MapCapture.captureOne(mapID)
  local C = ns.Compat
  local ok, cont, top, left = pcall(C.worldPosFromMap, mapID, 0, 0)
  if not ok then
    return nil, "error"
  end
  local ok2, cont2, bottom, right = pcall(C.worldPosFromMap, mapID, 1, 1)
  if not ok2 then
    return nil, "error"
  end
  if not (finite(top) and finite(left) and finite(bottom) and finite(right)) then
    return nil, "no position"
  end
  cont = cont or cont2
  if not finite(cont) then
    return nil, "no continent"
  end
  if math.abs(left - right) < 1e-6 or math.abs(top - bottom) < 1e-6 then
    return nil, "zero size"
  end
  return { cont, left, right, top, bottom }
end

-- The client build string ("1.60.1.69893"), or nil.
local function clientBuild()
  if type(GetBuildInfo) ~= "function" then
    return nil
  end
  local ok, version, build = pcall(GetBuildInfo)
  if not ok or type(version) ~= "string" then
    return nil
  end
  if type(build) == "string" or type(build) == "number" then
    return version .. "." .. tostring(build)
  end
  return version
end

-- Map ids from "/tl mapbounds 2482 2548", or the default list.
local function parseIds(rest)
  local ids = {}
  for word in tostring(rest or ""):gmatch("%d+") do
    ids[#ids + 1] = { tonumber(word), nil }
  end
  if #ids == 0 then
    return MapCapture.MAPS
  end
  return ids
end

-- Runs the capture, saves it, returns the chat lines.
function MapCapture.command(rest)
  local db = ns.accountDB or TrueLevelAccountDB
  if type(db) ~= "table" then
    return { "mapbounds: saved variables are not loaded yet." }
  end
  local saved = db.mapBoundsCapture
  if type(saved) ~= "table" then
    saved = {}
    db.mapBoundsCapture = saved
  end
  saved.maps = type(saved.maps) == "table" and saved.maps or {}
  saved.failed = type(saved.failed) == "table" and saved.failed or {}
  saved.build = clientBuild()
  saved.at = ns.Compat.epoch and ns.Compat.epoch() or nil

  local list = parseIds(rest)
  local got, failed = 0, 0
  local lines = {}
  for i = 1, #list do
    local id, name = list[i][1], list[i][2]
    local row, why = MapCapture.captureOne(id)
    if row then
      saved.maps[id] = row
      saved.failed[id] = nil
      got = got + 1
    else
      saved.failed[id] = why
      failed = failed + 1
      lines[#lines + 1] = string.format("  %d %s: %s", id, name or "", why)
    end
  end
  table.insert(lines, 1, string.format("mapbounds: captured %d, failed %d (build %s). Saved in TrueLevelAccountDB.mapBoundsCapture; /reload or log out to write the file.",
    got, failed, tostring(saved.build or "?")))
  return lines
end
