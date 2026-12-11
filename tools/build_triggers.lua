--[[
  Write DB/Triggers.lua: the exploration (area-trigger) point of every quest
  in DB/Quest.lua that has one, from QuestieDB's triggerEnd (quest key 9).

    luajit tools/build_triggers.lua --forever <questiedb dir> \
      [--legacy <classicQuestFixes.lua>] [--out DB] [--dry-run]

  --forever: the flat QuestieDB Forever download (tools/fetch_questdb.sh),
    read through tools/questie_forever.lua with every static layer.
  --legacy: QuestieDB src/corrections/Forever/legacy/classicQuestFixes.lua
    at the commit pinned in tools/SOURCES.md. Classic quests get most of
    their triggerEnd from these fixes (the raw base has 33); it runs in its
    upstream place, so the delta-base, traces and Forever fixes still win.
    A Forever fix that sets triggerEnd to {} clears the trigger.

  Coordinates: the Forever raw base is already in Forever map space (1699
  Rethban Caverns reads 14.05 there, 19.14 in data/Classic). The legacy
  fixes carry classic map percents, so a point they set, on a map the
  Forever conversion changed (tools/vendor/conversion.json "changed":
  true), gets the Forever coefficients: they map Classic percents to
  Forever. tools/coords.py now applies them only when a changed map has no
  target_bounds. Zones are mapped to
  uiMapIDs with tools/area_map.lua; an unmapped zone is dropped and counted.

  Row format (also in DB/Triggers.lua's header):
    T[questID]={"objective text",{uiMapID,x,y},{uiMapID,x,y},...}
  Points are map percents rounded to 0.1, at most MAX_POINTS per quest.
  Only quests in DB/Quest.lua are written, sorted by id, so a re-run on the
  same inputs writes the same file.
]]

local FOREVER_DIR, LEGACY, OUT, DRY = nil, nil, "DB", false
for i = 1, #arg do
  if arg[i] == "--forever" then FOREVER_DIR = arg[i + 1] end
  if arg[i] == "--legacy" then LEGACY = arg[i + 1] end
  if arg[i] == "--out" then OUT = arg[i + 1] or OUT end
  if arg[i] == "--dry-run" then DRY = true end
end
assert(FOREVER_DIR, "usage: build_triggers.lua --forever <questiedb dir> [--legacy <classicQuestFixes.lua>] [--out DB] [--dry-run]")

local MAX_POINTS = 4
local TRIGGER_END = 9
local FOREVER_IDS = 80000

local QF = dofile("tools/questie_forever.lua")
local toUi = dofile("tools/area_map.lua").toUi

TrueLevel = {}
dofile(OUT .. "/Quest.lua")
local Q = TrueLevel._QD.Q

-- Forever coefficients for maps the conversion changed: ui -> {sx, ox, sy, oy}.
local function readCoefficients(path)
  local f = assert(io.open(path, "rb"))
  local text = f:read("*a")
  f:close()
  local coef = {}
  for ui, chunk in text:gmatch('"ui_map_id":%s*(%d+),(.-)"area_transform_supported"') do
    if chunk:match('"changed":%s*(%a+)') == "true" then
      local function num(k)
        return tonumber(chunk:match('"' .. k .. '":%s*([-%d%.eE]+)'))
      end
      coef[tonumber(ui)] = { num("scale_x") or 1, num("offset_x") or 0, num("scale_y") or 1, num("offset_y") or 0 }
    end
  end
  return coef
end
local COEF = readCoefficients("tools/vendor/conversion.json")

local function round1(v)
  return math.floor(v * 10 + 0.5) / 10
end

-- triggerEnd {text, {[zone]={{x,y},...}}} -> {text, {ui,x,y}...} or nil.
local dropped, converted = 0, 0
local function convert(te, classicCoords)
  if type(te) ~= "table" or type(te[2]) ~= "table" then
    return nil
  end
  local zones = {}
  for zone in pairs(te[2]) do
    if type(zone) == "number" then
      zones[#zones + 1] = zone
    end
  end
  table.sort(zones)
  local out, seen = { type(te[1]) == "string" and te[1] or "" }, {}
  for _, zone in ipairs(zones) do
    local ui = toUi(zone)
    local pts = te[2][zone]
    if not ui then
      dropped = dropped + 1
    elseif type(pts) == "table" then
      for i = 1, #pts do
        local x, y = tonumber(pts[i][1]), tonumber(pts[i][2])
        local c = classicCoords and COEF[ui]
        if x and y and c then
          x, y = x * c[1] + c[2], y * c[3] + c[4]
          converted = converted + 1
        end
        if x and y and x >= 0 and x <= 100 and y >= 0 and y <= 100 and #out <= MAX_POINTS then
          x, y = round1(x), round1(y)
          local key = ui .. ":" .. x .. ":" .. y
          if not seen[key] then
            seen[key] = true
            out[#out + 1] = { ui, x, y }
          end
        end
      end
    end
  end
  return #out > 1 and out or nil
end

local db = QF.load(FOREVER_DIR, { legacyQuestFixes = LEGACY })
for _, l in ipairs(db.log) do
  if l:find("fail") or l:find("missing") or l:find("rejected") or l:find("classicQuestFixes") then
    print("  " .. l)
  end
end

local ids = {}
for id in pairs(Q) do
  ids[#ids + 1] = id
end
table.sort(ids)

local T, total, fromLegacy, cleared = {}, 0, 0, 0
for _, id in ipairs(ids) do
  local row = db.quests[id]
  local te = row and row[TRIGGER_END]
  local from = db.triggerFrom[id]
  if type(te) == "table" and next(te) == nil then
    cleared = cleared + 1
  elseif te ~= nil then
    local classicCoords = id < FOREVER_IDS and from == "classicQuestFixes.lua"
    T[id] = convert(te, classicCoords)
    if T[id] then
      total = total + 1
      if from == "classicQuestFixes.lua" then
        fromLegacy = fromLegacy + 1
      end
    end
  end
end

local lines = {
  "-- Generated by tools/build_triggers.lua from QuestieDB triggerEnd (GPL-3.0).",
  "-- Exploration / area-trigger objectives: where the quest's event completes.",
  "-- T[questID]={\"objective text\",{uiMapID,x,y},...}  map percents.",
  "-- Do not edit by hand. See tools/SOURCES.md.",
  "local ns=TrueLevel",
  "ns._QD=ns._QD or {}",
  "local T={}",
  "ns._QD.T=T",
}
for _, id in ipairs(ids) do
  local row = T[id]
  if row then
    local parts = { string.format("%q", row[1]) }
    for i = 2, #row do
      parts[#parts + 1] = string.format("{%d,%.1f,%.1f}", row[i][1], row[i][2], row[i][3])
    end
    lines[#lines + 1] = string.format("T[%d]={%s}", id, table.concat(parts, ","))
  end
end

print(string.format("triggers: %d quests (%d set by the legacy classic fixes), %d cleared by a fix, "
  .. "%d zone groups unmapped, %d points given Forever coefficients", total, fromLegacy, cleared, dropped, converted))
if T[578] then
  print(string.format("  578 %s -> %d %.1f, %.1f", T[578][1], T[578][2][1], T[578][2][2], T[578][2][3]))
end
if DRY then
  return
end
local f = assert(io.open(OUT .. "/Triggers.lua", "wb"))
f:write(table.concat(lines, "\n"), "\n")
f:close()
print("wrote " .. OUT .. "/Triggers.lua")
