--[[
  Ingest TrueLevel SavedVariables files and/or /tl export strings.

  Aggregates clustered spawn points and writes tools/cache/recorded.lua
  with provenance 'recorded'. Build merges it above server-db and below
  the manual overlay:

    lua5.1 tools/ingest_recorded.lua \
      --sv /path/to/TrueLevel.lua \
      --export TL6|1|a7.197.0.1429.48.8.41.6 \
      --out tools/cache/recorded.lua

  Windows SavedVariables path:
    World of Warcraft\_forever_\WTF\Account\<ACCOUNT>\SavedVariables\TrueLevel.lua
]]

local OUT = "tools/cache/recorded.lua"
local inputs = {}
for i = 1, #arg do
  if arg[i] == "--out" then
    OUT = arg[i + 1] or OUT
  elseif arg[i] == "--sv" or arg[i] == "--file" then
    inputs[#inputs + 1] = { kind = "sv", path = arg[i + 1] }
  elseif arg[i] == "--export" then
    inputs[#inputs + 1] = { kind = "export", data = arg[i + 1] }
  elseif arg[i] == "--export-file" then
    inputs[#inputs + 1] = { kind = "export-file", path = arg[i + 1] }
  end
end

local function read(path)
  local f, err = io.open(path, "r")
  if not f then
    return nil, err
  end
  local t = f:read("*a")
  f:close()
  return t
end

local function write(path, body)
  local f, err = io.open(path, "w")
  assert(f, err)
  f:write(body)
  f:close()
end

-- Minimal SavedVariables sandbox: only TrueLevelAccountDB assignment.
local function load_sv(path)
  local text = assert(read(path), "missing " .. path)
  local env = {}
  local fn, err = loadstring(text, path)
  assert(fn, err)
  setfenv(fn, env)
  fn()
  local db = env.TrueLevelAccountDB or env.TrueLevelCharDB
  if type(db) ~= "table" then
    error("no TrueLevelAccountDB in " .. path)
  end
  return db.recorder
end

-- Load Recorder.decode without the rest of the addon.
local recorderChunk
do
  local text = assert(read("Core/Recorder.lua"), "missing Core/Recorder.lua")
  -- Strip the ns wiring; keep functions by evaluating against a stub.
  local stub = { TrueLevel = {} }
  stub.TrueLevel.Settings = { get = function() return true end }
  local fn, err = loadstring(text, "Core/Recorder.lua")
  assert(fn, err)
  setfenv(fn, setmetatable(stub, { __index = _G }))
  fn()
  recorderChunk = stub.TrueLevel.Recorder
end

local PROV = dofile("tools/provenance.lua")

local function merge_store(dst, src)
  if type(src) ~= "table" then
    return
  end
  dst.accept = dst.accept or {}
  dst.turnin = dst.turnin or {}
  dst.obj = dst.obj or {}
  dst.npc = dst.npc or {}
  dst.unknown = dst.unknown or {}
  dst.travel = dst.travel or {}
  for id, row in pairs(src.accept or {}) do
    dst.accept[id] = dst.accept[id] or row
  end
  for id, row in pairs(src.turnin or {}) do
    dst.turnin[id] = dst.turnin[id] or row
  end
  for k, row in pairs(src.obj or {}) do
    dst.obj[k] = dst.obj[k] or row
  end
  for id, bucket in pairs(src.npc or {}) do
    dst.npc[id] = dst.npc[id] or {}
    for i = 1, #bucket do
      dst.npc[id][#dst.npc[id] + 1] = bucket[i]
    end
  end
  for id, row in pairs(src.unknown or {}) do
    dst.unknown[id] = dst.unknown[id] or row
  end
  for i = 1, #(src.travel or {}) do
    dst.travel[#dst.travel + 1] = src.travel[i]
  end
end

-- Cluster NPC samples: 8% cells, keep up to 4 centroids (same as server extract).
local function cluster_bucket(bucket, maxn)
  maxn = maxn or 4
  local byUi = {}
  for i = 1, #bucket do
    local s = bucket[i]
    local ui = tonumber(s.ui)
    if ui then
      byUi[ui] = byUi[ui] or {}
      local n = tonumber(s.n) or 1
      for _ = 1, math.min(n, 8) do
        byUi[ui][#byUi[ui] + 1] = { tonumber(s.x) or 0, tonumber(s.y) or 0 }
      end
    end
  end
  local packed = {}
  for ui, pts in pairs(byUi) do
    if #pts <= maxn then
      local out = {}
      for i = 1, #pts do
        out[i] = { math.floor(pts[i][1] * 10 + 0.5) / 10, math.floor(pts[i][2] * 10 + 0.5) / 10 }
      end
      packed[#packed + 1] = { ui, out }
    else
      local cells = {}
      for i = 1, #pts do
        local x, y = pts[i][1], pts[i][2]
        local k = math.floor(x / 8) * 1000 + math.floor(y / 8)
        local c = cells[k]
        if not c then
          c = { n = 0, sx = 0, sy = 0 }
          cells[k] = c
        end
        c.n = c.n + 1
        c.sx = c.sx + x
        c.sy = c.sy + y
      end
      local list = {}
      for _, c in pairs(cells) do
        list[#list + 1] = c
      end
      table.sort(list, function(a, b) return a.n > b.n end)
      local out = {}
      for i = 1, math.min(maxn, #list) do
        out[i] = { math.floor(list[i].sx / list[i].n * 10 + 0.5) / 10, math.floor(list[i].sy / list[i].n * 10 + 0.5) / 10 }
      end
      packed[#packed + 1] = { ui, out }
    end
  end
  table.sort(packed, function(a, b) return a[1] < b[1] end)
  return packed
end

local function lua_list(xs)
  if not xs or #xs == 0 then
    return "n"
  end
  return "{" .. table.concat(xs, ",") .. "}"
end

local function lua_spawns(packed)
  if not packed or #packed == 0 then
    return "n"
  end
  local parts = {}
  for i = 1, #packed do
    local ui, pts = packed[i][1], packed[i][2]
    local inner = {}
    for j = 1, #pts do
      inner[j] = string.format("{%.1f,%.1f}", pts[j][1], pts[j][2])
    end
    parts[#parts + 1] = string.format("{%d,{%s}}", ui, table.concat(inner, ","))
  end
  return "{" .. table.concat(parts, ",") .. "}"
end

local function esc(s)
  s = tostring(s or "")
  s = s:gsub("\\", "\\\\"):gsub("\"", "\\\""):gsub("\n", " ")
  return s
end

-- If invoked as a library (tests), export helpers and skip CLI.
if arg and arg[0] and tostring(arg[0]):find("ingest_recorded", 1, true) then
  if #inputs == 0 then
    io.stderr:write("usage: lua5.1 tools/ingest_recorded.lua --sv TrueLevel.lua [--export TL6|...] --out tools/cache/recorded.lua\n")
    os.exit(1)
  end

  local agg = recorderChunk.defaults()
  for i = 1, #inputs do
    local inp = inputs[i]
    local store
    if inp.kind == "sv" then
      store = load_sv(inp.path)
    elseif inp.kind == "export" then
      store = recorderChunk.decode(inp.data)
    elseif inp.kind == "export-file" then
      store = recorderChunk.decode(assert(read(inp.path)))
    end
    merge_store(agg, store)
  end

  local quests, npcs = {}, {}
  local function ensure_q(id)
    quests[id] = quests[id] or { name = "", qlevel = 0, minlevel = 0, races = 0, classes = 0, zone = 0, next = 0, dungeon = false, repeatable = false, sn = {}, so = {}, si = {}, en = {}, eo = {}, preS = {}, excl = {}, oc = {}, oo = {}, oi = {} }
    return quests[id]
  end
  local function add_unique(list, v)
    if not v or v == 0 then
      return
    end
    for i = 1, #list do
      if list[i] == v then
        return
      end
    end
    list[#list + 1] = v
  end

  for id, row in pairs(agg.accept) do
    local q = ensure_q(id)
    add_unique(q.sn, row.npc)
    add_unique(q.so, row.obj)
    if (q.zone or 0) == 0 then
      q.zone = row.ui or 0
    end
  end
  for id, row in pairs(agg.turnin) do
    local q = ensure_q(id)
    add_unique(q.en, row.npc)
    add_unique(q.eo, row.obj)
  end
  for _, row in pairs(agg.obj) do
    local q = ensure_q(row.q)
    if row.k == "k" then
      add_unique(q.oc, row.e)
    elseif row.k == "i" then
      add_unique(q.oi, row.e)
    elseif row.k == "o" then
      add_unique(q.oo, row.e)
    end
  end
  for id, u in pairs(agg.unknown) do
    local q = ensure_q(id)
    if (q.name or "") == "" then
      q.name = u.title or ""
    end
    q.qlevel = u.level or q.qlevel
  end
  for id, bucket in pairs(agg.npc) do
    npcs[id] = { name = "", spawns = cluster_bucket(bucket) }
  end

  -- Named dump, same shape as tools/cache/server.lua so build_questdb can overlay it.
  local buf = {
    "-- Generated by tools/ingest_recorded.lua. Provenance: recorded.\n",
    "local n=nil\nreturn {\n",
    "source='recorded',\n",
    "license='GPL-3.0',\n",
    "provenance=" .. tostring(PROV.RECORDED) .. ",\n",
    "quests={\n",
  }
  local qids = {}
  for id in pairs(quests) do
    qids[#qids + 1] = id
  end
  table.sort(qids)
  for i = 1, #qids do
    local id = qids[i]
    local q = quests[id]
    if q.name == "" then
      q.name = "Quest " .. id
    end
    buf[#buf + 1] = string.format(
      "[%d]={name=\"%s\",qlevel=%d,minlevel=%d,races=%d,classes=%d,zone=%d,next=0,dungeon=false,repeatable=false,sn=%s,so=%s,si=n,en=%s,eo=%s,preS=n,excl=n,oc=%s,oo=%s,oi=%s},\n",
      id, esc(q.name), q.qlevel or 0, q.minlevel or 0, q.races or 0, q.classes or 0, q.zone or 0,
      lua_list(q.sn), lua_list(q.so), lua_list(q.en), lua_list(q.eo),
      lua_list(q.oc), lua_list(q.oo), lua_list(q.oi)
    )
  end
  buf[#buf + 1] = "},\nnpcs={\n"
  local nids = {}
  for id in pairs(npcs) do
    nids[#nids + 1] = id
  end
  table.sort(nids)
  for i = 1, #nids do
    local id = nids[i]
    local e = npcs[id]
    buf[#buf + 1] = string.format("[%d]={name=\"%s\",spawns=%s},\n", id, esc(e.name), lua_spawns(e.spawns))
  end
  buf[#buf + 1] = "},\nobjects={},\nitems={},\n}\n"
  os.execute("mkdir -p tools/cache")
  write(OUT, table.concat(buf))
  print("wrote", OUT, "quests", #qids, "npcs", #nids)
else
  -- library
  return {
    merge_store = merge_store,
    cluster_bucket = cluster_bucket,
    load_sv = load_sv,
    recorder = recorderChunk,
    PROV = PROV,
  }
end
