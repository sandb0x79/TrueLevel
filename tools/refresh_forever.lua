--[[
  Refresh Forever-only objective data (quest ids >= 80000) in DB/Quest.lua
  and DB/Spawns.lua from a QuestieDB Forever download, without a full
  tools/build_questdb.lua run (which also needs tools/cache/server.lua and
  tools/cache/recorded.lua).

    luajit tools/refresh_forever.lua --src <questiedb dir> --out DB [--dry-run]
    luajit tools/build_areas.lua --out DB

  --src holds the files tools/SOURCES.md lists, flat in one directory;
  tools/questie_forever.lua reads them with every static correction layer.
  --dry-run prints the counts and samples and writes nothing.

  What may change, and nothing else:
    - Q[id] objective fields (kill q[17], object q[18], item q[19]) for a
      Forever quest whose provenance is questie (P[id] == 1), set to
      QuestieDB's objectives when QuestieDB lists any. Other fields, and
      quests from server-db, recorded or manual data, are left alone.
    - Q[id] quest level q[2] for the same quests, when the last layer that
      set questLevel is foreverQuestTraces.lua (db.levelFrom), under the
      rule tools/questie_forever.lua QF.trace_level holds for this tool and
      tools/build_questdb.lua alike: a 0 means "scales to the player".
    - N/O/I rows reachable from those quests' objectives, and (0.17.62)
      the N/O rows of every Forever quest's givers and enders (Q fields
      9/10 and 12/13), under the same rules:
        * a row a quest below 80000 references (directly or through an
          I[] row) is never added or edited, only counted;
        * a missing row is added from QuestieDB;
        * an existing row that gives no location (N/O with no spawns, I
          with no spawned source) is filled: N/O take QuestieDB spawns, I
          merges QuestieDB's links;
        * any other existing row is kept and only counted.
  So a classic quest's rows (cMaNGOS) are never edited. New Forever quests
  missing from DB/Quest.lua are only counted: adding them also needs the
  zone index and chains, which only the full build writes.

  Spawn packing and the encoders are copied from tools/build_questdb.lua so
  the written rows match a full build, and unchanged rows round-trip.
]]

local SRC, OUT, DRY, SELFTEST = nil, "DB", false, false
for i = 1, #arg do
  if arg[i] == "--src" then SRC = arg[i + 1] end
  if arg[i] == "--out" then OUT = arg[i + 1] or OUT end
  if arg[i] == "--dry-run" then DRY = true end
  if arg[i] == "--selftest" then SELFTEST, DRY = true, true end
end
assert(SRC, "usage: refresh_forever.lua --src <questiedb dir> [--out DB] [--dry-run] [--selftest]")

local FOREVER = 80000
local QUESTIE = 1 -- tools/provenance.lua M.QUESTIE

local function slurp(path)
  local f = assert(io.open(path, "rb"))
  -- The working copy may be CRLF (core.autocrlf); rows are written with LF.
  local t = f:read("*a"):gsub("\r\n", "\n")
  f:close()
  return t
end

TrueLevel = {}
for _, f in ipairs({ "Quest", "Spawns", "Index", "Vendors", "Crafted" }) do
  dofile(OUT .. "/" .. f .. ".lua")
end
local QD = TrueLevel._QD
local Q, N, O, I, P = QD.Q, QD.N, QD.O, QD.I, QD.P
local V, R = QD.V or {}, QD.R or {}
local qText, sText = slurp(OUT .. "/Quest.lua"), slurp(OUT .. "/Spawns.lua")
local qHeader = assert(qText:match("^(.-)local Q={}\n"), "unexpected Quest.lua layout")
local sHeader = assert(sText:match("^(.-)local N,O,I={},{},{}\n"), "unexpected Spawns.lua layout")

local QF = dofile("tools/questie_forever.lua")
local db = QF.load(SRC)
for _, l in ipairs(db.log) do
  print("  " .. l)
end

-- ---------------------------------------------------------------------------
-- AreaTable id -> uiMapID (tools/area_map.lua); packing copied from
-- tools/build_questdb.lua.
-- ---------------------------------------------------------------------------
local toUi = dofile("tools/area_map.lua").toUi

local function cluster(points, maxn)
  if not points or #points == 0 then
    return nil
  end
  if #points <= maxn then
    local out = {}
    for i = 1, #points do
      local x, y = tonumber(points[i][1]), tonumber(points[i][2])
      if x and y and x >= 0 and x <= 100 and y >= 0 and y <= 100 then
        out[#out + 1] = { math.floor(x * 10 + 0.5) / 10, math.floor(y * 10 + 0.5) / 10 }
      end
    end
    return out
  end
  local cells = {}
  for i = 1, #points do
    local x, y = tonumber(points[i][1]), tonumber(points[i][2])
    if x and y and x >= 0 and x <= 100 and y >= 0 and y <= 100 then
      local k = math.floor(x / 8) * 1000 + math.floor(y / 8)
      local c = cells[k]
      if not c then
        c = { n = 0, sx = 0, sy = 0 }
        cells[k] = c
      end
      c.n, c.sx, c.sy = c.n + 1, c.sx + x, c.sy + y
    end
  end
  local list = {}
  for _, c in pairs(cells) do
    list[#list + 1] = { c.n, c.sx / c.n, c.sy / c.n }
  end
  table.sort(list, function(a, b) return a[1] > b[1] end)
  local out = {}
  for i = 1, math.min(maxn, #list) do
    out[i] = { math.floor(list[i][2] * 10 + 0.5) / 10, math.floor(list[i][3] * 10 + 0.5) / 10 }
  end
  return out
end

local function pack_spawns(spawnTable, fallbackUi)
  if type(spawnTable) ~= "table" then
    return nil
  end
  -- Sorted areas so the output does not depend on pairs() order.
  local areas = {}
  for area, pts in pairs(spawnTable) do
    if type(area) == "number" and type(pts) == "table" and type(pts[1]) == "table" then
      areas[#areas + 1] = area
    end
  end
  table.sort(areas)
  local packed, leftover = {}, {}
  for _, area in ipairs(areas) do
    local pts = spawnTable[area]
    local ui = toUi(area)
    if ui then
      local c = cluster(pts, 4)
      if c and #c > 0 then
        packed[#packed + 1] = { ui, c }
      end
    else
      for i = 1, #pts do
        leftover[#leftover + 1] = pts[i]
      end
    end
  end
  if #leftover > 0 and fallbackUi then
    local c = cluster(leftover, 4)
    if c and #c > 0 then
      packed[#packed + 1] = { fallbackUi, c }
    end
  end
  return #packed > 0 and packed or nil
end

local function ids_of(list)
  if type(list) ~= "table" then
    return nil
  end
  local out = {}
  for i = 1, #list do
    local v = list[i]
    if type(v) == "table" then
      v = v[1]
    end
    if type(v) == "number" then
      out[#out + 1] = v
    end
  end
  return #out > 0 and out or nil
end

-- QuestieDB entity -> { name, packed spawns } the way build_questdb packs it.
local function questie_npc(id)
  local row = db.npcs[id]
  if not row then
    return nil
  end
  local zid = tonumber(row[9])
  return { type(row[1]) == "string" and row[1] or "", pack_spawns(row[7], zid and toUi(zid)) }
end
local function questie_obj(id)
  local row = db.objects[id]
  if not row then
    return nil
  end
  local zid = tonumber(row[5]) or tonumber(row[9])
  local fb = zid and toUi(zid)
  return { type(row[1]) == "string" and row[1] or "", pack_spawns(row[4], fb) or pack_spawns(row[7], fb) }
end

-- ---------------------------------------------------------------------------
-- Location of a quest's objectives in a given DB state.
-- ---------------------------------------------------------------------------
local function spawned(row)
  return row ~= nil and type(row[2]) == "table" and #row[2] > 0
end
local function item_located(id)
  if V[id] or R[id] then
    return true
  end
  local row = I[id]
  if not row then
    return false
  end
  for _, nid in ipairs(row[1] or {}) do
    if spawned(N[nid]) then
      return true
    end
  end
  for _, oid in ipairs(row[2] or {}) do
    if spawned(O[oid]) then
      return true
    end
  end
  return false
end
-- Returns objectives, located, items with no I[] row.
local function locate(q)
  local total, found, noI = 0, 0, 0
  for _, id in ipairs(q[17] or {}) do
    total = total + 1
    if spawned(N[id]) then found = found + 1 end
  end
  for _, id in ipairs(q[18] or {}) do
    total = total + 1
    if spawned(O[id]) then found = found + 1 end
  end
  for _, id in ipairs(q[19] or {}) do
    total = total + 1
    if item_located(id) then found = found + 1 end
    if not I[id] then noI = noI + 1 end
  end
  return total, found, noI
end

local function census()
  local c = { forever = 0, none = 0, some = 0, noI = 0, noneSet = {}, someSet = {} }
  for id, q in pairs(Q) do
    if id >= FOREVER then
      c.forever = c.forever + 1
      local total, found, noI = locate(q)
      if total > 0 and found == 0 then
        c.none = c.none + 1
        c.noneSet[id] = true
      elseif found < total then
        c.some = c.some + 1
        c.someSet[id] = true
      end
      c.noI = c.noI + noI
    end
  end
  return c
end

local before = census()
local copy = function(t)
  local o = {}
  for k, v in pairs(t) do o[k] = v end
  return o
end
local snapQ, snapN, snapO, snapI = {}, copy(N), copy(O), copy(I)

-- Rows a quest below 80000 references; those are never edited.
local classicN, classicO, classicI = {}, {}, {}
for id, q in pairs(Q) do
  if id < FOREVER then
    for _, f in ipairs({ 9, 12, 17 }) do
      for _, x in ipairs(q[f] or {}) do classicN[x] = true end
    end
    for _, f in ipairs({ 10, 13, 18 }) do
      for _, x in ipairs(q[f] or {}) do classicO[x] = true end
    end
    for _, f in ipairs({ 11, 19 }) do
      for _, x in ipairs(q[f] or {}) do classicI[x] = true end
    end
  end
end
for iid in pairs(classicI) do
  local row = I[iid]
  if row then
    for _, x in ipairs(row[1] or {}) do classicN[x] = true end
    for _, x in ipairs(row[2] or {}) do classicO[x] = true end
  end
end

local function key(t)
  return t and table.concat(t, ",") or ""
end
local function spawn_key(p)
  if type(p) ~= "table" then
    return ""
  end
  local b = {}
  for i = 1, #p do
    local pts = {}
    for j = 1, #p[i][2] do
      pts[j] = p[i][2][j][1] .. "," .. p[i][2][j][2]
    end
    b[i] = p[i][1] .. ":" .. table.concat(pts, ";")
  end
  return table.concat(b, "|")
end

-- Content snapshots for the self-check: every Q row (fields 1..20) and the
-- content key of every N/O/I row, taken before any edit.
local function ser(v)
  if type(v) ~= "table" then
    return type(v) .. ":" .. tostring(v)
  end
  local ks = {}
  for k in pairs(v) do ks[#ks + 1] = k end
  table.sort(ks, function(a, b) return tostring(a) < tostring(b) end)
  local b = {}
  for i, k in ipairs(ks) do b[i] = tostring(k) .. "=" .. ser(v[k]) end
  return "{" .. table.concat(b, ",") .. "}"
end
local function row_key(T, row)
  if T == I then
    return key(row[1]) .. "/" .. key(row[2])
  end
  return tostring(row[1]) .. "#" .. spawn_key(row[2])
end
local snapQAll, snapKey = {}, { [N] = {}, [O] = {}, [I] = {} }
for id, q in pairs(Q) do
  local f = {}
  for i = 1, 20 do f[i] = ser(q[i]) end
  snapQAll[id] = f
end
for T, keys in pairs(snapKey) do
  for id, row in pairs(T) do keys[id] = row_key(T, row) end
end

local stats = {
  qObjChanged = 0, qOtherDiffers = 0, qSkippedProv = 0, qMissing = 0,
  nAdded = 0, nFilled = 0, nKept = 0, oAdded = 0, oFilled = 0, oKept = 0,
  iAdded = 0, iFilled = 0, iKept = 0, classicTouched = 0, qLevelChanged = 0,
}
local levelChanges = {}

-- Q rows.
for id, row in pairs(db.quests) do
  if type(id) == "number" and id >= FOREVER and type(row) == "table" and type(row[1]) == "string" then
    local q = Q[id]
    if not q then
      stats.qMissing = stats.qMissing + 1
    elseif P[id] ~= QUESTIE then
      stats.qSkippedProv = stats.qSkippedProv + 1
    else
      local obj = type(row[10]) == "table" and row[10] or {}
      local oc, oo, oi = ids_of(obj[1]), ids_of(obj[2]), ids_of(obj[3])
      if (oc or oo or oi) and (key(oc) ~= key(q[17]) or key(oo) ~= key(q[18]) or key(oi) ~= key(q[19])) then
        snapQ[id] = { q[17], q[18], q[19] }
        q[17], q[18], q[19] = oc, oo, oi
        stats.qObjChanged = stats.qObjChanged + 1
      end
      -- Scope: this caller edits only questie-provenance Forever quests, and
      -- only when the traces were the last layer to set the level (an
      -- authored fix wins). The rule itself is QF.trace_level.
      local traced = db.levelFrom[id] == QF.TRACES and QF.trace_level(q[2], row[5])
      if traced then
        levelChanges[#levelChanges + 1] = string.format("%d %s: %d -> %d", id, q[1], q[2], traced)
        q[2] = traced
        stats.qLevelChanged = stats.qLevelChanged + 1
      end
      if row[1] ~= q[1] or (tonumber(row[5]) or 0) ~= q[2] or (tonumber(row[4]) or 0) ~= q[3] then
        stats.qOtherDiffers = stats.qOtherDiffers + 1
      end
    end
  end
end

-- N/O rows: add missing, fill empty non-classic rows, keep the rest.
local function refresh_entity(T, id, classic, fetch, prefix)
  local fresh = fetch(id)
  if not fresh then
    return
  end
  local cur = T[id]
  if classic[id] then
    if spawn_key(cur and cur[2]) ~= spawn_key(fresh[2]) then
      stats[prefix .. "Kept"] = stats[prefix .. "Kept"] + 1
    end
  elseif not cur then
    T[id] = fresh
    stats[prefix .. "Added"] = stats[prefix .. "Added"] + 1
  elseif not spawned(cur) and fresh[2] then
    T[id] = { cur[1] ~= "" and cur[1] or fresh[1], fresh[2] }
    stats[prefix .. "Filled"] = stats[prefix .. "Filled"] + 1
  elseif spawn_key(cur[2]) ~= spawn_key(fresh[2]) then
    stats[prefix .. "Kept"] = stats[prefix .. "Kept"] + 1
  end
end

local foreverItems, foreverN, foreverO = {}, {}, {}
for id, q in pairs(Q) do
  if id >= FOREVER then
    for _, x in ipairs(q[17] or {}) do foreverN[x] = true end
    for _, x in ipairs(q[18] or {}) do foreverO[x] = true end
    for _, x in ipairs(q[19] or {}) do foreverItems[x] = true end
  end
end
-- A Forever quest's own start object (Q field 10, starterObjs) is not a drop
-- source for that quest's item objectives: the object only hands out the
-- quest, so linking it would send the arrow there.
local startObjOf = {}
for id, q in pairs(Q) do
  if id >= FOREVER and q[10] and #q[10] > 0 then
    for _, iid in ipairs(q[19] or {}) do
      startObjOf[iid] = startObjOf[iid] or {}
      for _, x in ipairs(q[10]) do startObjOf[iid][x] = true end
    end
  end
end
-- I rows first, so their sources join the N/O pass.
for iid in pairs(foreverItems) do
  local row = db.items[iid]
  local nd, od = row and ids_of(row[2]), row and ids_of(row[3])
  if od and startObjOf[iid] then
    local kept = {}
    for _, x in ipairs(od) do
      if not startObjOf[iid][x] then kept[#kept + 1] = x end
    end
    od = #kept > 0 and kept or nil
  end
  if nd or od then
    local cur = I[iid]
    if classicI[iid] then
      if not cur or key(nd) ~= key(cur[1]) or key(od) ~= key(cur[2]) then
        stats.iKept = stats.iKept + 1
      end
    elseif not cur then
      I[iid] = { nd, od }
      stats.iAdded = stats.iAdded + 1
    elseif not item_located(iid) then
      local function union(a, b)
        local seen, out = {}, {}
        for _, l in ipairs({ a or {}, b or {} }) do
          for _, x in ipairs(l) do
            if not seen[x] then seen[x] = true; out[#out + 1] = x end
          end
        end
        return #out > 0 and out or nil
      end
      local merged = { union(cur[1], nd), union(cur[2], od) }
      if key(merged[1]) ~= key(cur[1]) or key(merged[2]) ~= key(cur[2]) then
        I[iid] = merged
        stats.iFilled = stats.iFilled + 1
      end
    elseif key(nd) ~= key(cur[1]) or key(od) ~= key(cur[2]) then
      stats.iKept = stats.iKept + 1
    end
  end
  local cur = I[iid]
  if cur and not classicI[iid] then
    for _, x in ipairs(cur[1] or {}) do foreverN[x] = true end
    for _, x in ipairs(cur[2] or {}) do foreverO[x] = true end
  end
end
for id in pairs(foreverN) do
  refresh_entity(N, id, classicN, questie_npc, "n")
end
for id in pairs(foreverO) do
  refresh_entity(O, id, classicO, questie_obj, "o")
end

-- 0.17.62: givers and enders of Forever quests, by the same rules as the
-- objective rows above (classic rows only counted, missing rows added,
-- rows with no spawns filled). Before this only objective rows were
-- reached, so a Forever giver whose spawn QuestieDB holds stayed with no
-- location and its quest never became a pickup (QuestDB.candidates needs
-- a where). Rows already handled as objectives are not counted twice.
-- A quest the planner never routes is left out: one flagged dungeon (q[7]
-- bit 1), or one whose stored zone (q[6]) is set but has no
-- DB/MapBounds.lua row (the Forever instance areas 2482, 2548, 2524).
-- QuestieDB's points for those givers sit on maps with no bounds or are a
-- fallback guess on an unrelated outdoor map. A quest with no stored zone
-- (0) counts: the giver's spawn is what places it.
dofile(OUT .. "/MapBounds.lua")
local bounds = TrueLevel._QD.B or {}
local function routable(q)
  local zone = tonumber(q[6]) or 0
  return (tonumber(q[7]) or 0) % 2 == 0 and (zone == 0 or bounds[zone] ~= nil)
end
local giverN, giverO = {}, {}
for id, q in pairs(Q) do
  if id >= FOREVER and routable(q) then
    for _, f in ipairs({ 9, 12 }) do
      for _, x in ipairs(q[f] or {}) do
        if not foreverN[x] then giverN[x] = true end
      end
    end
    for _, f in ipairs({ 10, 13 }) do
      for _, x in ipairs(q[f] or {}) do
        if not foreverO[x] then giverO[x] = true end
      end
    end
  end
end
stats.gnAdded, stats.gnFilled, stats.gnKept = 0, 0, 0
stats.goAdded, stats.goFilled, stats.goKept = 0, 0, 0
local giverChanged = {}
local giverSets = {
  { giverN, N, classicN, questie_npc, "gn", "N" },
  { giverO, O, classicO, questie_obj, "go", "O" },
}
for _, set in ipairs(giverSets) do
  local ids = {}
  for id in pairs(set[1]) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local was = set[2][id]
    local fresh = set[4](id)
    -- A QuestieDB entity named "UNUSED ..." is a retired placeholder.
    if not (fresh and fresh[1]:sub(1, 6) == "UNUSED") then
      refresh_entity(set[2], id, set[3], set[4], set[5])
    end
    if set[2][id] ~= was then
      giverChanged[#giverChanged + 1] = { set[6], id }
    end
  end
end

-- Self-check: no row a classic quest references may differ from the snapshot.
-- Every Q id is compared field by field with the snapshot: ids below 80000
-- on all of fields 1..20, Forever ids on 1, 3..16 and 20 (2 is the quest
-- level and 17..19 the objective fields this tool writes). N/O/I rows a classic quest references
-- are compared by content key, not table identity.
local function selfcheck()
  local bad = 0
  for id, f in pairs(snapQAll) do
    local q = Q[id]
    for i = 1, 20 do
      if (id < FOREVER or (i ~= 2 and (i < 17 or i > 19))) and (not q or ser(q[i]) ~= f[i]) then
        bad = bad + 1
      end
    end
  end
  for _, T in ipairs({ { N, classicN }, { O, classicO }, { I, classicI } }) do
    for id in pairs(T[2]) do
      local row = T[1][id]
      if (row and row_key(T[1], row) or nil) ~= snapKey[T[1]][id] then
        bad = bad + 1
      end
    end
  end
  return bad
end
stats.classicTouched = selfcheck()

local after = census()
local gainedNone, gainedSome = 0, 0
for id in pairs(before.noneSet) do
  if not after.noneSet[id] then gainedNone = gainedNone + 1 end
end
for id in pairs(before.someSet) do
  if not after.someSet[id] and not after.noneSet[id] then gainedSome = gainedSome + 1 end
end

print(string.format("Forever quests in DB %d (QuestieDB-only, not added: %d; not questie provenance, skipped: %d)",
  before.forever, stats.qMissing, stats.qSkippedProv))
print(string.format("before: no objective located %d, some missing %d, item objectives with no I row %d",
  before.none, before.some, before.noI))
print(string.format("after:  no objective located %d, some missing %d, item objectives with no I row %d",
  after.none, after.some, after.noI))
print(string.format("gained: %d of the %d fully unlocated, %d of the %d partly located are now complete",
  gainedNone, before.none, gainedSome, before.some))
print(string.format("Q objective rows changed %d (rows whose name/levels also differ, not written: %d)",
  stats.qObjChanged, stats.qOtherDiffers))
table.sort(levelChanges)
print(string.format("Q quest levels set from the traces %d", stats.qLevelChanged))
for _, line in ipairs(levelChanges) do
  print("  " .. line)
end
print(string.format("N added %d filled %d kept-differs %d", stats.nAdded, stats.nFilled, stats.nKept))
print(string.format("O added %d filled %d kept-differs %d", stats.oAdded, stats.oFilled, stats.oKept))
print(string.format("I added %d filled %d kept-differs %d", stats.iAdded, stats.iFilled, stats.iKept))
print(string.format("giver/ender N added %d filled %d kept-differs %d", stats.gnAdded, stats.gnFilled, stats.gnKept))
print(string.format("giver/ender O added %d filled %d kept-differs %d", stats.goAdded, stats.goFilled, stats.goKept))
for _, c in ipairs(giverChanged) do
  local row = (c[1] == "N" and N or O)[c[2]]
  local maps = {}
  for _, p in ipairs(row[2] or {}) do maps[#maps + 1] = p[1] end
  print(string.format("  giver/ender %s[%d] %s maps %s", c[1], c[2], row[1], table.concat(maps, ",")))
end
print("classic rows touched " .. stats.classicTouched)
assert(stats.classicTouched == 0, "a row a classic quest references changed")

if SELFTEST then
  -- Edit one classic Q row after the snapshot; the check must now fire.
  local victim = math.huge
  for id in pairs(Q) do
    if id < FOREVER and id < victim then victim = id end
  end
  Q[victim][2] = (Q[victim][2] or 0) + 1
  if selfcheck() > 0 then
    print("selftest ok: edit of classic Q[" .. victim .. "] was caught")
    os.exit(0)
  end
  print("selftest FAILED: edit of classic Q[" .. victim .. "] was not caught")
  os.exit(1)
end

if DRY then
  print("dry run: nothing written")
  return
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
local function num(v)
  if not v or v == 0 then
    return "0"
  end
  if v > 1e14 then
    return string.format("%.0f", v)
  end
  return tostring(v)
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
  return #b > 0 and "{" .. table.concat(b, ",") .. "}" or "n"
end
local function sorted_ids(t)
  local ids = {}
  for id in pairs(t) do ids[#ids + 1] = id end
  table.sort(ids)
  return ids
end
local function write(path, body)
  local f = assert(io.open(path, "wb"))
  f:write(body)
  f:close()
end

local qb = { qHeader, "local Q={}\nns._QD.Q=Q\n" }
for _, id in ipairs(sorted_ids(Q)) do
  local q = Q[id]
  qb[#qb + 1] = string.format(
    "Q[%d]={\"%s\",%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s}\n",
    id, esc(q[1]), num(q[2]), num(q[3]), num(q[4]), num(q[5]), num(q[6]), num(q[7]), num(q[8]),
    enc_list(q[9]), enc_list(q[10]), enc_list(q[11]), enc_list(q[12]), enc_list(q[13]),
    enc_list(q[14]), enc_list(q[15]), enc_list(q[16]), enc_list(q[17]), enc_list(q[18]), enc_list(q[19]),
    num(q[20]))
end
write(OUT .. "/Quest.lua", table.concat(qb))

-- 0.17.47: a refreshed row must not bring back a copied spawn point.
dofile("tools/spawn_drops.lua").apply(N, O)
-- 0.17.63: re-file objective points onto the zone they stand in (tools/spawn_refile.lua).
dofile("tools/spawn_refile.lua").applyFromDir(N, O, I, Q, OUT)

local sb = { sHeader, "local N,O,I={},{},{}\nns._QD.N=N\nns._QD.O=O\nns._QD.I=I\n" }
for _, id in ipairs(sorted_ids(N)) do
  sb[#sb + 1] = string.format("N[%d]={\"%s\",%s}\n", id, esc(N[id][1]), enc_spawns(N[id][2]))
end
for _, id in ipairs(sorted_ids(O)) do
  sb[#sb + 1] = string.format("O[%d]={\"%s\",%s}\n", id, esc(O[id][1]), enc_spawns(O[id][2]))
end
for _, id in ipairs(sorted_ids(I)) do
  sb[#sb + 1] = string.format("I[%d]={%s,%s}\n", id, enc_list(I[id][1]), enc_list(I[id][2]))
end
write(OUT .. "/Spawns.lua", table.concat(sb))
print("wrote " .. OUT .. "/Quest.lua and " .. OUT .. "/Spawns.lua")
