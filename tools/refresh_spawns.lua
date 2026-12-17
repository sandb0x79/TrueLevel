--[[
  Refresh creature and object spawns (N[id][2], O[id][2]) in DB/Spawns.lua
  after an extractor fix, without a full tools/build_questdb.lua run.

    luajit tools/refresh_spawns.lua --old server_before.lua --new server_after.lua --out DB
    luajit tools/build_areas.lua --out DB

  --old is tools/cache/server.lua written by the extractor BEFORE the fix
  (run tools/extract_serverdb.py from the previous commit), --new is the
  one written after it. A row is replaced only when all three hold:
    - the old and new server spawns differ (the fix changed this entity);
    - the row in DB/Spawns.lua equals the old server spawns exactly, so it
      came from the server overlay and no later source (Questie, Forever
      patches, recorded data) edited it;
    - the row exists in DB/Spawns.lua (no rows are added).
  A row that already equals the new server spawns is left unchanged and
  listed as "already current" (so a rerun reports every fixed row there).
  Any other row whose DB spawns differ from the old server is left
  unchanged and listed as "kept", so another source's spawns are never
  overwritten.
  Every other N/O/I row is written back unchanged with the encoders
  build_questdb uses, so the rest of the file does not churn.

  Why: before this tool, tools/extract_serverdb.py read only creature.id
  and gameobject.id, so spawns whose entry lives in creature_spawn_entry,
  gameobject_spawn_entry or spawn_group_entry (id 0) were dropped, and
  Shadowmaw Panther (684) had no spawns at all.
]]

local OLD, NEW, OUT
OUT = "DB"
for i = 1, #arg do
  if arg[i] == "--old" then OLD = arg[i + 1] end
  if arg[i] == "--new" then NEW = arg[i + 1] end
  if arg[i] == "--out" then OUT = arg[i + 1] or OUT end
end
assert(OLD and NEW, "usage: refresh_spawns.lua --old <server.lua> --new <server.lua> [--out DB]")

local path = OUT .. "/Spawns.lua"
local f = assert(io.open(path, "r"))
local text = f:read("*a")
f:close()
-- Keep the generated header (comment lines and namespace setup) verbatim.
local header = assert(text:match("^(.-)local N,O,I={},{},{}\n"), "unexpected Spawns.lua layout")

TrueLevel = {}
dofile(path)
local QD = TrueLevel._QD
local N, O, I = QD.N, QD.O, QD.I
-- server.lua files are generated data: run them in the empty sandbox.
local QF = dofile("tools/questie_forever.lua")
local old, new = QF.load_table(OLD), QF.load_table(NEW)
for _, s in ipairs({ old, new }) do
  assert(type(s) == "table" and type(s.npcs) == "table" and type(s.objects) == "table",
    "no npcs/objects in a server file")
end

-- Encoders copied from tools/build_questdb.lua so unchanged rows round-trip.
local function esc(s)
  s = tostring(s)
  s = s:gsub("\\", "\\\\"):gsub("\"", "\\\""):gsub("\n", " ")
  return s
end

local function enc_list(t)
  if not t or #t == 0 then
    return "n"
  end
  return "{" .. table.concat(t, ",") .. "}"
end

local function enc_spawns(packed)
  if type(packed) ~= "table" or #packed == 0 then
    return "n"
  end
  local b = {}
  for i = 1, #packed do
    local ui, pts = packed[i][1], packed[i][2]
    if type(ui) == "number" and type(pts) == "table" and #pts > 0 then
      local p = {}
      for j = 1, #pts do
        p[j] = string.format("{%.1f,%.1f}", pts[j][1], pts[j][2])
      end
      b[#b + 1] = "{" .. ui .. ",{" .. table.concat(p, ",") .. "}}"
    end
  end
  if #b == 0 then
    return "n"
  end
  return "{" .. table.concat(b, ",") .. "}"
end

local function sorted_ids(t)
  local ids = {}
  for id in pairs(t) do
    ids[#ids + 1] = id
  end
  table.sort(ids)
  return ids
end

-- Rows the refresh leaves alone although the server spawns changed, each
-- with its reason. tools/coords.py places a point in the smallest zone
-- rectangle that holds it, and these new spawns land in the wrong zone.
local SKIP = {
  objects = {
    -- Musty Tome (The Annals of Darrowshire, 5154) sits in the Ruins of
    -- Andorhal, Western Plaguelands 43.4, 69.7; the Alterac Mountains
    -- rectangle also holds that point and is smaller, so coords.py gives
    -- Alterac 79.8, 6.8 and tests/tablet_objects_spec.lua flags I[12900].
    [176150] = true,
  },
}

local function refresh(kind, T)
  local filled, grew, current, kept = 0, 0, {}, {}
  for _, id in ipairs(sorted_ids(new[kind])) do
    local before = enc_spawns((old[kind][id] or {}).spawns)
    local after = enc_spawns(new[kind][id].spawns)
    local row = T[id]
    if SKIP[kind] and SKIP[kind][id] then
      print(string.format("refresh_spawns: %s %d skipped (see SKIP)", kind, id))
    elseif row and before ~= after then
      local db = enc_spawns(row[2])
      if db == after then
        -- Already the fixed output (a rerun, or a source that agrees).
        current[#current + 1] = id
      elseif db == before then
        if before == "n" then filled = filled + 1 else grew = grew + 1 end
        row[2] = new[kind][id].spawns
      else
        kept[#kept + 1] = id
      end
    end
  end
  print(string.format("refresh_spawns: %s filled %d (had none), replaced %d (had some), already current %d: %s",
    kind, filled, grew, #current, table.concat(current, ",")))
  print(string.format("refresh_spawns: %s kept %d (DB row from another source): %s",
    kind, #kept, table.concat(kept, ",")))
end
refresh("npcs", N)
refresh("objects", O)

-- 0.17.47: keep the copied points in tools/spawn_drops.lua dropped.
dofile("tools/spawn_drops.lua").apply(N, O)
-- 0.17.63: re-file objective points onto the zone they stand in (tools/spawn_refile.lua).
dofile("tools/spawn_refile.lua").applyFromDir(N, O, I, nil, OUT)

local sb = { header, "local N,O,I={},{},{}\nns._QD.N=N\nns._QD.O=O\nns._QD.I=I\n" }
for _, id in ipairs(sorted_ids(N)) do
  sb[#sb + 1] = string.format("N[%d]={\"%s\",%s}\n", id, esc(N[id][1]), enc_spawns(N[id][2]))
end
for _, id in ipairs(sorted_ids(O)) do
  sb[#sb + 1] = string.format("O[%d]={\"%s\",%s}\n", id, esc(O[id][1]), enc_spawns(O[id][2]))
end
for _, id in ipairs(sorted_ids(I)) do
  sb[#sb + 1] = string.format("I[%d]={%s,%s}\n", id, enc_list(I[id][1]), enc_list(I[id][2]))
end

local out = assert(io.open(path, "wb"))
out:write(table.concat(sb))
out:close()
print("refresh_spawns: wrote " .. path)
