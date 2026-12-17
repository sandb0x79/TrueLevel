--[[
  Refresh item drop links (I[item], both npcDrops and objDrops) in
  DB/Spawns.lua from a fresh tools/cache/server.lua, without a full
  tools/build_questdb.lua run.

  WARNING: this OVERWRITES the whole I[id] row (both the creature and the
  object column) for every item server.lua lists. It does not merge. If
  the server dump omits a link that a Questie-derived or recorded build
  had added to that row, the link is wiped. Review the I[] diff after
  every run, and use the full build_questdb.lua when its inputs exist.

    luajit tools/refresh_item_links.lua --server tools/cache/server.lua --out DB
    luajit tools/build_areas.lua --out DB

  Why: before 0.17.15 tools/extract_serverdb.py wrote gameobject loot
  template ids as object ids, so I[] pointed at the wrong objects. A full
  rebuild also needs the Questie snapshot and recorded data it was built
  with; this tool changes only what the extractor fix explains:
    - I[id] for every item the server dump lists is replaced by the server
      row (npcDrops, objDrops), exactly as build_questdb's overlay does.
    - An object or creature a new link names that O[] or N[] lacks is
      added from the server dump (name, spawns).
  Every other N/O/I row is written back unchanged, with the same encoders
  build_questdb uses, so the rest of the file does not churn.
]]

local SERVER, OUT = "tools/cache/server.lua", "DB"
for i = 1, #arg do
  if arg[i] == "--server" then SERVER = arg[i + 1] or SERVER end
  if arg[i] == "--out" then OUT = arg[i + 1] or OUT end
end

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
-- server.lua is generated data: run it in the empty sandbox, not dofile.
local server = dofile("tools/questie_forever.lua").load_table(SERVER)
assert(type(server) == "table" and type(server.items) == "table", "no items in " .. SERVER)

local function list_or_nil(t)
  if type(t) ~= "table" or #t == 0 then
    return nil
  end
  return t
end

local changed, added, added_npc = 0, 0, 0
local function key(t)
  return t and table.concat(t, ",") or ""
end
for id, e in pairs(server.items) do
  local old = I[id]
  local row = { list_or_nil(e.npcDrops), list_or_nil(e.objDrops) }
  if not old or key(old[1]) ~= key(row[1]) or key(old[2]) ~= key(row[2]) then
    changed = changed + 1
  end
  I[id] = row
end
for _, row in pairs(I) do
  for _, oid in ipairs(row[2] or {}) do
    local so = server.objects and server.objects[oid]
    if not O[oid] and so then
      O[oid] = { so.name or "", so.spawns }
      added = added + 1
    end
  end
  for _, nid in ipairs(row[1] or {}) do
    local sn = server.npcs and server.npcs[nid]
    if not N[nid] and sn then
      N[nid] = { sn.name or "", sn.spawns }
      added_npc = added_npc + 1
    end
  end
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
print("refresh_item_links: I rows changed " .. changed .. ", O rows added " .. added
  .. ", N rows added " .. added_npc .. ", wrote " .. path)
