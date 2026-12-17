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
      builds = { [id] = build }, ats = { [id] = epoch },
      failed = { [id] = "reason" } }
  builds/ats are per map (a later run on a newer client updates only the
  maps it captured); build/at are the last run.

  Every run also reads the control maps Duskwood (1431) and Durotar
  (1411), which have vendored rows, and every captured id that has a
  vendored row is compared with it: "<id> matches vendored row" or
  "<id> DIFFERS from vendored row (max diff N yd)". Controls are not
  stored. Both controls must print "matches" before the ingest is trusted.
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
  if cont ~= nil and cont2 ~= nil and cont ~= cont2 then
    return nil, "continent mismatch"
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
local MAX_IDS = 20
local MAX_ID = 2147483647
local function parseIds(rest)
  local ids = {}
  for word in tostring(rest or ""):gmatch("%d+") do
    local n = tonumber(word)
    if #ids < MAX_IDS and n and n >= 1 and n <= MAX_ID then
      ids[#ids + 1] = { n, nil }
    end
  end
  if #ids == 0 then
    return MapCapture.MAPS
  end
  return ids
end

MapCapture.CONTROLS = { 1431, 1411 }
local TOLERANCE = 2

-- Compares a captured row with the vendored row for the same map. Returns
-- a chat line, or nil when there is no vendored row to compare with.
local function checkLine(id, row)
  local vendored = ns._QD and ns._QD.B and ns._QD.B[id]
  if type(vendored) ~= "table" then
    return nil
  end
  local diff = 0
  for i = 2, 5 do
    local d = math.abs(row[i] - (vendored[i] or math.huge))
    if d > diff then
      diff = d
    end
  end
  if diff <= TOLERANCE and row[1] == vendored[1] then
    return string.format("%d matches vendored row", id)
  end
  return string.format("%d DIFFERS from vendored row (max diff %s yd)", id,
    diff == math.huge and "?" or string.format("%.0f", diff))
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
  saved.builds = type(saved.builds) == "table" and saved.builds or {}
  saved.ats = type(saved.ats) == "table" and saved.ats or {}
  saved.build = clientBuild()
  saved.at = ns.Compat.epoch and ns.Compat.epoch() or nil

  local list = parseIds(rest)
  local inList = {}
  for i = 1, #list do
    inList[list[i][1]] = true
  end
  for id in pairs(saved.failed) do
    if not inList[id] then
      saved.failed[id] = nil
    end
  end
  local got, failed = 0, 0
  local lines = {}
  local checks = {}
  for i = 1, #list do
    local id, name = list[i][1], list[i][2]
    local row, why = MapCapture.captureOne(id)
    if row then
      saved.maps[id] = row
      saved.builds[id] = saved.build
      saved.ats[id] = saved.at
      saved.failed[id] = nil
      got = got + 1
      lines[#lines + 1] = string.format("  %d %s: continent %s", id, name or "", tostring(row[1]))
      checks[#checks + 1] = checkLine(id, row)
    else
      saved.failed[id] = why
      failed = failed + 1
      lines[#lines + 1] = string.format("  %d %s: %s", id, name or "", why)
    end
  end
  -- Control maps with vendored rows; checked, never stored.
  for _, id in ipairs(MapCapture.CONTROLS) do
    if not inList[id] then
      local row, why = MapCapture.captureOne(id)
      if row then
        checks[#checks + 1] = checkLine(id, row)
      else
        checks[#checks + 1] = string.format("%d control map not answered by the client (%s)", id, why)
      end
    end
  end
  for i = 1, #checks do
    lines[#lines + 1] = checks[i]
  end
  table.insert(lines, 1, string.format("mapbounds: captured %d, failed %d (build %s). Saved in TrueLevelAccountDB.mapBoundsCapture; /reload or log out to write the file.",
    got, failed, tostring(saved.build or "?")))
  return lines
end
