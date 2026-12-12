--[[
  Repair route for tools/spawn_drops.lua on the committed DB/, when a full
  build or tools/refresh_forever.lua run is not at hand (they need the
  QuestieDB download; both apply the same table themselves).

  Loads DB/Spawns.lua, applies the drops, and rewrites only the N/O lines
  whose spawns changed; every other byte of the file stays as it was. A
  second run changes nothing. Then rebuild the areas:

    luajit tools/apply_spawn_drops.lua --out DB [--dry-run]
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

local DROPS = dofile("tools/spawn_drops.lua")
local path = OUT .. "/Spawns.lua"

TrueLevel = {}
dofile(path)
local N, O = TrueLevel._QD.N, TrueLevel._QD.O
local removed = DROPS.apply(N, O)

-- Same encoding as tools/build_questdb.lua and tools/refresh_forever.lua.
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

local touched = {}
for _, drop in ipairs(DROPS.DROPS) do
  touched[drop.kind .. drop.id] = true
end

local f = assert(io.open(path, "rb"))
local text = f:read("*a")
f:close()

local changed = 0
local out = text:gsub("([NO])%[(%d+)%]=({\".-\",)([^\r\n]*)}(\r?\n)", function(kind, id, head, old, eol)
  if not touched[kind .. id] then
    return nil
  end
  local rows = kind == "N" and N or O
  local row = rows[tonumber(id)]
  if not row then
    error("spawn_drops names " .. kind .. "[" .. id .. "], which DB/Spawns.lua does not have")
  end
  local spawns = enc_spawns(row[2])
  if spawns == old then
    return nil
  end
  changed = changed + 1
  return kind .. "[" .. id .. "]=" .. head .. spawns .. "}" .. eol
end)

print(string.format("spawn_drops: removed %d points, rewrote %d rows%s", removed, changed, DRY and " (dry run)" or ""))
if not DRY and out ~= text then
  local w = assert(io.open(path, "wb"))
  w:write(out)
  w:close()
end
