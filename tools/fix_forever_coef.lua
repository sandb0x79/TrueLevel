--[[
  One-off repair: undo the Forever coefficients the extractors applied twice.

  tools/coords.py (0.6.0 to 0.17.41) took a map's Forever bounds
  (conversion.json "target_bounds") and then also applied the Classic to
  Forever coefficients. Those coefficients map a percent measured on the
  Classic bounds ("source_bounds") onto the Forever bounds, so on the four
  maps the conversion changed (Mulgore 1412, Eastern Plaguelands 1423,
  Redridge 1433, Stormwind 1453) every extracted point was converted twice:
  stored = right * s + o. Archbishop Benedictus read 58.6,59.6; he stands at
  50.3,45.4. coords.py is fixed; this tool rewrites the rows the old
  extractor already wrote, since the cMaNGOS dump is not at hand:

    right = (stored - o) / s, rounded to 0.1 and kept inside 0..100.

  Which rows are extractor output:
    DB/Spawns.lua      an N/O row that still equals its row in --server-spawns
                       (the last build before the Questie refresh, a78b215)
                       and that differs there from --questie-spawns (the
                       Questie-only 0.5.0 build, 01610c2). Rows Questie or
                       the Forever refresh wrote are already Forever-correct.
    DB/Vendors.lua     every vendor spawn (all extractor output),
    DB/Crafted.lua     every AH row,
    DB/InnkeepersGen.lua every row whose DB/Inns.lua zone is a changed map;
                       each only while the line still equals its --before copy.
  Only points on a changed map are touched. A second run changes nothing:
  a rewritten line no longer equals its --before or --server-spawns copy.

  Usage (see tools/SOURCES.md):
    git show 754d530:DB/Spawns.lua > /tmp/before/Spawns.lua   (and Vendors,
      Crafted, InnkeepersGen)
    git show a78b215:DB/Spawns.lua > /tmp/server_spawns.lua
    git show 01610c2:DB/Spawns.lua > /tmp/questie_spawns.lua
    luajit tools/fix_forever_coef.lua --before /tmp/before \
      --server-spawns /tmp/server_spawns.lua --questie-spawns /tmp/questie_spawns.lua \
      --out DB [--dry-run]
    luajit tools/build_areas.lua --out DB
]]

local BEFORE, SERVER, QUESTIE, OUT, MAPS, DRY = nil, nil, nil, "DB", "tools/vendor/conversion.json", false
do
  local i = 1
  while i <= #arg do
    local a = arg[i]
    if a == "--before" then BEFORE = arg[i + 1]; i = i + 2
    elseif a == "--server-spawns" then SERVER = arg[i + 1]; i = i + 2
    elseif a == "--questie-spawns" then QUESTIE = arg[i + 1]; i = i + 2
    elseif a == "--out" then OUT = arg[i + 1]; i = i + 2
    elseif a == "--maps" then MAPS = arg[i + 1]; i = i + 2
    elseif a == "--dry-run" then DRY = true; i = i + 1
    else error("unknown argument " .. tostring(a)) end
  end
  assert(BEFORE and SERVER and QUESTIE, "need --before, --server-spawns and --questie-spawns")
end

local function readFile(path)
  local f = assert(io.open(path, "rb"))
  local text = f:read("*a")
  f:close()
  return text
end

-- Split into lines without their CR/LF; remember the line ending.
local function lines(text)
  local out = {}
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do
    out[#out + 1] = line
  end
  if out[#out] == "" then
    out[#out] = nil
  end
  return out, text:find("\r\n", 1, true) and "\r\n" or "\n"
end

-- Same parse as tools/build_triggers.lua: ui -> {sx, ox, sy, oy}.
local function readCoefficients(path)
  local coef = {}
  for ui, chunk in readFile(path):gmatch('"ui_map_id":%s*(%d+),(.-)"area_transform_supported"') do
    if chunk:match('"changed":%s*(%a+)') == "true" then
      local function num(k)
        return tonumber(chunk:match('"' .. k .. '":%s*([-%d%.eE]+)'))
      end
      coef[tonumber(ui)] = { num("scale_x") or 1, num("offset_x") or 0, num("scale_y") or 1, num("offset_y") or 0 }
    end
  end
  return coef
end
local COEF = readCoefficients(MAPS)

local function fix(ui, x, y)
  local c = COEF[ui]
  x, y = tonumber(x), tonumber(y)
  local nx = math.max(0, math.min(100, (x - c[2]) / c[1]))
  local ny = math.max(0, math.min(100, (y - c[4]) / c[3]))
  return string.format("%.1f", nx), string.format("%.1f", ny)
end

local counts = {}
local function count(file, ui)
  counts[file] = counts[file] or {}
  counts[file][ui] = (counts[file][ui] or 0) + 1
end

-- Rewrite the points of every {ui,{{x,y},...}} entry on a changed map.
local function fixSpawnRow(s, file)
  local out, pos = {}, 1
  while true do
    local a, b, ui = s:find("{(%d+),{", pos)
    if not a then break end
    out[#out + 1] = s:sub(pos, b)
    pos = b + 1
    ui = tonumber(ui)
    local hit = false
    while true do
      local pa, pb, x, y = s:find("^{(%-?[%d%.]+),(%-?[%d%.]+)}", pos)
      if not pa then break end
      if COEF[ui] then
        x, y = fix(ui, x, y)
        hit = true
      end
      out[#out + 1] = "{" .. x .. "," .. y .. "}"
      pos = pb + 1
      if s:sub(pos, pos) ~= "," then break end
      out[#out + 1] = ","
      pos = pos + 1
    end
    if hit then count(file, ui) end
  end
  out[#out + 1] = s:sub(pos)
  return table.concat(out)
end

local function rowsById(path)
  local rows = {}
  for _, line in ipairs((lines(readFile(path)))) do
    local kind, id = line:match("^([NO])%[(%d+)%]=")
    if kind then rows[kind .. id] = line end
  end
  return rows
end

local function process(name, rewrite)
  local path = OUT .. "/" .. name
  local text = readFile(path)
  local cur, eol = lines(text)
  local before = {}
  for _, l in ipairs((lines(readFile(BEFORE .. "/" .. name)))) do before[l] = true end
  local changed = 0
  for i, line in ipairs(cur) do
    local new = rewrite(line, before[line])
    if new and new ~= line then
      cur[i] = new
      changed = changed + 1
    end
  end
  if not DRY and changed > 0 then
    local f = assert(io.open(path, "wb"))
    f:write(table.concat(cur, eol), eol)
    f:close()
  end
  return changed
end

local server, questie = rowsById(SERVER), rowsById(QUESTIE)
local summary = {}

summary[#summary + 1] = { "Spawns.lua", process("Spawns.lua", function(line)
  local kind, id = line:match("^([NO])%[(%d+)%]=")
  if not kind then return nil end
  local key = kind .. id
  if server[key] ~= line or questie[key] == line then return nil end
  return fixSpawnRow(line, "Spawns.lua")
end) }

summary[#summary + 1] = { "Vendors.lua", process("Vendors.lua", function(line, unchanged)
  if not unchanged or not line:match("^V%[") then return nil end
  return (line:gsub('{(%d+),("[^"]*"),(%d+),(%-?[%d%.]+),(%-?[%d%.]+),', function(npc, nm, ui, x, y)
    ui = tonumber(ui)
    if not COEF[ui] then return nil end
    count("Vendors.lua", ui)
    x, y = fix(ui, x, y)
    return "{" .. npc .. "," .. nm .. "," .. ui .. "," .. x .. "," .. y .. ","
  end))
end) }

summary[#summary + 1] = { "Crafted.lua", process("Crafted.lua", function(line, unchanged)
  if not unchanged then return nil end
  local ui, x, y, rest = line:match("^AH%[#AH%+1%]={(%d+),(%-?[%d%.]+),(%-?[%d%.]+),(.*)$")
  ui = tonumber(ui)
  if not ui or not COEF[ui] then return nil end
  count("Crafted.lua", ui)
  x, y = fix(ui, x, y)
  return "AH[#AH+1]={" .. ui .. "," .. x .. "," .. y .. "," .. rest
end) }

-- Inn bind name -> zone uiMapID, from the ns.TravelDB.inns table.
local innZone = {}
do
  local text = readFile(OUT .. "/Inns.lua")
  local s = assert(text:find("ns.TravelDB.inns = {", 1, true))
  local e = assert(text:find("}", s, true))
  for nm, ui in text:sub(s, e):gmatch('%["([^"]+)"%]%s*=%s*(%d+)') do
    innZone[nm] = tonumber(ui)
  end
end

summary[#summary + 1] = { "InnkeepersGen.lua", process("InnkeepersGen.lua", function(line, unchanged)
  if not unchanged then return nil end
  local head, nm, x, y, tail = line:match('^(K%["([^"]+)"%].-{ "[^"]*", )(%-?[%d%.]+), (%-?[%d%.]+)(.*)$')
  if not head then return nil end
  local ui = innZone[nm]
  if not ui or not COEF[ui] then return nil end
  count("InnkeepersGen.lua", ui)
  x, y = fix(ui, x, y)
  return head .. x .. ", " .. y .. tail
end) }

for _, s in ipairs(summary) do
  local per = {}
  for ui, n in pairs(counts[s[1]] or {}) do per[#per + 1] = ui .. ":" .. n end
  table.sort(per)
  print(string.format("%s%s lines=%d entries %s", DRY and "[dry-run] " or "", s[1], s[2], table.concat(per, " ")))
end
