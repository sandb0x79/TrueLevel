--[[
  Repair route for tools/spawn_refile.lua on the committed DB/, when a full
  build or tools/refresh_forever.lua run is not at hand (they apply the same
  transform themselves before writing DB/Spawns.lua).

  Loads DB/Quest.lua, DB/Spawns.lua and DB/MapBounds.lua, re-files the
  objective points that stand in their quest's zone but are filed on a
  neighbour map, and rewrites only the N/O lines whose spawns changed;
  every other byte of the file stays as it was. A second run changes
  nothing. Then rebuild the areas:

    luajit tools/apply_spawn_refile.lua --out DB [--dry-run]
    luajit tools/build_areas.lua --out DB
]]

local OUT, DRY = "DB", false
do
  local i = 1
  while i <= #arg do
    local a = arg[i]
    if a == "--out" then OUT = arg[i + 1]; i = i + 2
    elseif a == "--dry-run" then DRY = true; i = i + 1
    else error("unknown argument " .. tostring(a)) end
  end
end

local REFILE = dofile("tools/spawn_refile.lua")
local path = OUT .. "/Spawns.lua"
local B = REFILE.loadBounds(OUT .. "/MapBounds.lua")
local Q = REFILE.loadQuests(OUT .. "/Quest.lua")

TrueLevel = {}
dofile(path)
local N, O, I = TrueLevel._QD.N, TrueLevel._QD.O, TrueLevel._QD.I
local moves = REFILE.apply(N, O, I, Q, B)

-- Same encoding as tools/build_questdb.lua and tools/apply_spawn_drops.lua.
local function enc_spawns(packed)
  local b = {}
  for i = 1, #(packed or {}) do
    local ui, pts = packed[i][1], packed[i][2]
    if type(ui) == "number" and type(pts) == "table" and #pts > 0 then
      local p = {}
      for j = 1, #pts do
        p[j] = string.format("{%.1f,%.1f}", pts[j][1], pts[j][2])
      end
      b[#b + 1] = "{" .. ui .. ",{" .. table.concat(p, ",") .. "}}"
    end
  end
  return #b > 0 and "{" .. table.concat(b, ",") .. "}" or "n"
end

local touched, entities = {}, 0
for _, mv in ipairs(moves) do
  local k = mv.kind .. mv.id
  if not touched[k] then
    touched[k] = true
    entities = entities + 1
  end
  print(string.format("refile %s%d: %d %.1f,%.1f -> %d %.1f,%.1f (%s)",
    mv.kind, mv.id, mv.from, mv.x, mv.y, mv.to, mv.nx, mv.ny,
    mv.how == "exception" and "exception list" or mv.how .. " vote"))
end

local f = assert(io.open(path, "rb"))
local text = f:read("*a")
f:close()

local changed = 0
local out = text:gsub("([NO])%[(%d+)%]=({\".-\",)([^\r\n]*)}(\r?\n)", function(kind, id, head, old, eol)
  if not touched[kind .. id] then
    return nil
  end
  local row = (kind == "N" and N or O)[tonumber(id)]
  local spawns = enc_spawns(row[2])
  if spawns == old then
    return nil
  end
  changed = changed + 1
  return kind .. "[" .. id .. "]=" .. head .. spawns .. "}" .. eol
end)

print(string.format("spawn_refile: moved %d points on %d entities, rewrote %d rows%s",
  #moves, entities, changed, DRY and " (dry run)" or ""))
if not DRY and out ~= text then
  local w = assert(io.open(path, "wb"))
  w:write(out)
  w:close()
end
