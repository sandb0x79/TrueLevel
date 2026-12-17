--[[
  Repair route for the quest-zone fix in tools/build_questdb.lua (zone audit
  2026-12-17), on the committed DB/, when a full build is not at hand.

  The build read quest zone sort 1417 (AreaTable Sunken Temple) as Arathi
  Highlands' uiMapID 1417, so the Sunken Temple quests below were stored on
  Arathi; and Q92841's zone fallback read a misfiled giver point. For each
  row still stored on its wrong zone this sets field 6 to the build's own
  fallback (tools/quest_zone.lua: first spawn map of the givers, start
  objects, enders, kill targets; 0 if none), and for the Sunken Temple rows
  sets the dungeon bit in field 7: what the fixed build writes. Run it after
  tools/apply_spawn_refile.lua, so the fallback reads re-filed points.
  It rewrites only those Q lines in DB/Quest.lua and the Z lines of
  DB/Index.lua whose quest lists change; every other byte stays. A second run
  changes nothing.

    luajit tools/apply_quest_zone_repair.lua --out DB [--dry-run]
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

-- Rows to repair: id, the wrong stored zone, and whether the fixed build
-- also sets the dungeon bit. Each row is repaired only while the quest is
-- still stored on `from`.
local REPAIR = {}
-- QuestieDB Forever zone sort 1417 (SUNKEN_TEMPLE): an instance, not Arathi.
for _, id in ipairs({ 1445, 1446, 1475, 3373, 3380, 3446, 3447, 3528, 4146, 8733 }) do
  REPAIR[#REPAIR + 1] = { id = id, from = 1417, dungeon = true }
end
-- Valley of Bones: no zone of its own (sort 16651, Shen'dralas, has no
-- zone map), so the fallback read its giver Warug, filed on Mulgore. The
-- build now applies tools/spawn_refile_exceptions.lua (Warug to Desolace)
-- before the fallback.
REPAIR[#REPAIR + 1] = { id = 92841, from = 1412, dungeon = false }

local QZONE = dofile("tools/quest_zone.lua")
local REFILE = dofile("tools/spawn_refile.lua")

local Q = REFILE.loadQuests(OUT .. "/Quest.lua")
TrueLevel = { _QD = {} }
dofile(OUT .. "/Spawns.lua")
local N, O = TrueLevel._QD.N, TrueLevel._QD.O
TrueLevel = { _QD = {} }
dofile(OUT .. "/Index.lua")
local Z = TrueLevel._QD.Z

local function readAll(path)
  local f = assert(io.open(path, "rb"))
  local text = f:read("*a")
  f:close()
  return text
end
local function writeAll(path, text)
  local w = assert(io.open(path, "wb"))
  w:write(text)
  w:close()
end

-- id -> { zone = new field 6, flags = new field 7 }
local fix, zonesTouched, n = {}, {}, 0
for _, rep in ipairs(REPAIR) do
  local id = rep.id
  local q = Q[id]
  if q and q[6] == rep.from then
    local old = q[6]
    local ui = QZONE.fallbackUi(q, N, O)
    local flags = tonumber(q[7]) or 0
    if rep.dungeon and flags % 2 == 0 then
      flags = flags + 1
    end
    fix[id] = { zone = ui, flags = flags }
    n = n + 1
    print(string.format("Q%d %s: zone %d -> %d, flags %d -> %d", id, q[1], old, ui, q[7] or 0, flags))
    -- Move the quest in the zone index.
    local from = Z[old] or {}
    for i = #from, 1, -1 do
      if from[i] == id then
        table.remove(from, i)
      end
    end
    zonesTouched[old] = true
    if ui > 0 then
      Z[ui] = Z[ui] or {}
      table.insert(Z[ui], id)
      table.sort(Z[ui])
      zonesTouched[ui] = true
    end
  end
end

-- Quest.lua: fields 6 and 7 follow name, level, min level, races, classes.
local qtext = readAll(OUT .. "/Quest.lua")
local qrows = 0
local qout = qtext:gsub("Q%[(%d+)%]=({\".-\",%-?%d+,%-?%d+,[%d.e+]+,%d+,)(%d+),(%d+),", function(id, head, zone, flags)
  local f = fix[tonumber(id)]
  if not f then
    return nil
  end
  qrows = qrows + 1
  return "Q[" .. id .. "]=" .. head .. f.zone .. "," .. f.flags .. ","
end)

-- Index.lua: one Z line per zone; a zone left empty loses its line.
local function encList(t)
  local b = {}
  for i = 1, #t do
    b[i] = tostring(t[i])
  end
  return "{" .. table.concat(b, ",") .. "}"
end
local itext = readAll(OUT .. "/Index.lua")
local iout = itext:gsub("Z%[(%d+)%]=[^\r\n]*(\r?\n)", function(ui, eol)
  ui = tonumber(ui)
  if not zonesTouched[ui] then
    return nil
  end
  zonesTouched[ui] = "written"
  if not Z[ui] or #Z[ui] == 0 then
    return ""
  end
  return "Z[" .. ui .. "]=" .. encList(Z[ui]) .. eol
end)
for ui, state in pairs(zonesTouched) do
  -- A quest landing on a zone with no line yet would need a new sorted line.
  assert(state == "written" or not Z[ui] or #Z[ui] == 0, "no Z line for uiMapID " .. ui)
end

print(string.format("quest_zone_repair: repaired %d quests%s", n, DRY and " (dry run)" or ""))
if not DRY and n > 0 then
  assert(qrows == n, "Quest.lua row pattern missed a repaired quest")
  writeAll(OUT .. "/Quest.lua", qout)
  writeAll(OUT .. "/Index.lua", iout)
end
