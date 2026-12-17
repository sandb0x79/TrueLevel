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

  Bit-only rows (DUNGEON_BIT below): quests QuestieDB sorts into an instance
  area get the dungeon bit in field 7 and keep their zone. The tool also
  keeps DB/stats.json dungeonOrRaid equal to the bit count. Re-run
  tools/build_chains.lua afterwards: chain rows carry the flags.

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

-- Bit-only rows: QuestieDB sorts each into an instance area (zones.lua
-- "Classic dungeons and raids" and "Forever: instance areas"), and the
-- build now sets the dungeon bit for that (tools/quest_zone.lua
-- instanceSort; its INSTANCE_SORT_EXCEPTIONS, Q1489 and Q1490, are not
-- listed). The zone stays; only field 7 gains bit 1, while it lacks it.
-- Q167 and Q168 (Deadmines) were offered as Stormwind pickups.
local DUNGEON_BIT = {
  167, 168, 959, 962, 1051, 1113, 6981, 92065, 92066, 92070, 92343, 92344,
  92401, 92415, 92421, 92422, 92456, 92457, 92458, 92489, 94968, 94969, 94972, 94973,
  94974, 94975, 94980, 94981, 94982, 94983, 94984, 94997, 94998, 95056, 95189, 95195,
  95204, 95216, 95250, 95262, 95263, 95309, 95454, 95483, 95646, 95647, 95663, 95664,
  95682, 95697, 95737, 95772, 95775, 95776, 95787, 95788, 95789, 95790, 95791, 95795,
  95809, 95810, 95924, 95925, 95926, 95928, 96246, 96332, 96334, 96337, 96369, 96376,
  96377, 96381, 96393, 96394, 96403, 96602, 96603, 96609, 96771, 96772, 96774, 96812,
  96984, 96986, 96987, 96988, 97049, 97130, 97173, 97198, 97288, 97289, 97291, 97292,
  97327, 98815, 98823, 98824,
}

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

-- Bit-only repairs: no zone change, so the zone index is untouched.
local nBit = 0
for _, id in ipairs(DUNGEON_BIT) do
  local q = Q[id]
  local flags = q and tonumber(q[7]) or 0
  if q and not fix[id] and flags % 2 == 0 then
    fix[id] = { zone = q[6], flags = flags + 1 }
    q[7] = flags + 1
    nBit = nBit + 1
    print(string.format("Q%d %s: dungeon bit, flags %d -> %d", id, q[1], flags, flags + 1))
  end
end
n = n + nBit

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

-- stats.json: dungeonOrRaid is the count of rows with the dungeon bit, as
-- the build counts it.
for id, f in pairs(fix) do
  Q[id][7] = f.flags
end
local nDungeon = 0
for _, q in pairs(Q) do
  if (tonumber(q[7]) or 0) % 2 == 1 then
    nDungeon = nDungeon + 1
  end
end
local stext = readAll(OUT .. "/stats.json")
local sout, sn = stext:gsub('("dungeonOrRaid":%s*)%d+', "%1" .. nDungeon)
assert(sn == 1, "stats.json has no dungeonOrRaid")

print(string.format("quest_zone_repair: repaired %d quests (%d dungeon bit only), dungeonOrRaid %d%s",
  n, nBit, nDungeon, DRY and " (dry run)" or ""))
if not DRY and n > 0 then
  assert(qrows == n, "Quest.lua row pattern missed a repaired quest")
  writeAll(OUT .. "/Quest.lua", qout)
  writeAll(OUT .. "/Index.lua", iout)
  writeAll(OUT .. "/stats.json", sout)
end
