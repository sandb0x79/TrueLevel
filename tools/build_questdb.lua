--[[
  TrueLevel quest-DB generator.

  Primary baseline: cMaNGOS classic world SQL via tools/cache/server.lua
  (GPL-3.0). QuestieDB Forever is an optional gap-fill / cross-check.
  Recorded ingest and tools/forever_overlay.lua overlay on top.

    luajit tools/build_questdb.lua \
      --src /tmp/qdb-src \
      --server tools/cache/server.lua \
      --recorded tools/cache/recorded.lua \
      --out DB

    luajit tools/build_questdb.lua --no-questie --server tools/cache/server.lua --out DB

  Run from the addon root. --src holds the QuestieDB Forever files flat
  (tools/SOURCES.md). Every input file is data: it runs in the empty
  sandbox of tools/questie_forever.lua, the raw blobs one row at a time
  (LuaJIT caps one chunk at 65536 constants). tools/cache/ is not in git;
  tools/SOURCES.md says how to regenerate server.lua and recorded.lua.
]]

local SRC, OUT = ".", "DB"
local SERVER = "tools/cache/server.lua"
local RECORDED = "tools/cache/recorded.lua"
local NO_QUESTIE = false
local DIFF_OUT = "tools/cache/diff-server-questie.txt"
for i = 1, #arg do
  if arg[i] == "--src" then SRC = arg[i + 1] or SRC end
  if arg[i] == "--out" then OUT = arg[i + 1] or OUT end
  if arg[i] == "--server" then SERVER = arg[i + 1] or SERVER end
  if arg[i] == "--recorded" then RECORDED = arg[i + 1] or RECORDED end
  if arg[i] == "--no-questie" then NO_QUESTIE = true end
  if arg[i] == "--diff" then DIFF_OUT = arg[i + 1] or DIFF_OUT end
end

local PROV = dofile("tools/provenance.lua")
local QF = dofile("tools/questie_forever.lua")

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

-- ---------------------------------------------------------------------------
-- QuestieDB Forever input. Every fetched file (raw blobs, delta-base,
-- traces, fixes) and every generated cache (server.lua, recorded.lua) is
-- run through tools/questie_forever.lua's sandbox: an empty environment
-- holding only the QuestieLoader / QuestieDB / ZoneDB stubs a provider
-- imports, so a data file cannot reach io, os, require or loadstring.
-- The merge below (apply_patch, merge_entity) is this build's own.
-- ---------------------------------------------------------------------------
local questKeys, npcKeys, objectKeys = QF.questKeys, QF.npcKeys, QF.objectKeys

local function flush(log)
  for _, l in ipairs(log) do
    io.stderr:write(l .. "\n")
  end
end

local function load_blob(path)
  local log = {}
  local data = QF.load_blob(path, log)
  flush(log)
  return data
end

local qfContext
local function load_correction(path, modName)
  qfContext = qfContext or QF.context(SRC)
  local log = {}
  local data = QF.load_provider(path, modName, qfContext, log)
  flush(log)
  return data
end

local quests, npcs, objects, items = {}, {}, {}, {}
local haveQuestie = false
if not NO_QUESTIE then
  local probe = read(SRC .. "/foreverQuestDB.lua")
  if probe then
    haveQuestie = true
    print("Loading QuestieDB Forever blobs from " .. SRC)
    quests = load_blob(SRC .. "/foreverQuestDB.lua")
    npcs = load_blob(SRC .. "/foreverNpcDB.lua")
    objects = load_blob(SRC .. "/foreverObjectDB.lua")
    items = load_blob(SRC .. "/foreverItemDB.lua")
    print(string.format("  base quests=%d npcs=%d objects=%d items=%d",
      (function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end)(quests),
      (function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end)(npcs),
      (function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end)(objects),
      (function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end)(items)))
  else
    print("Questie src missing at " .. SRC .. "; continuing without it")
  end
else
  print("Questie gap-fill disabled (--no-questie)")
end

-- Instance areas from QuestieDB zones.lua (tools/quest_zone.lua). A quest
-- QuestieDB sorts into one gets the dungeon bit in both paths below, server
-- rows included, so the planner does not offer it as an open-world pickup;
-- QZONE.INSTANCE_SORT_EXCEPTIONS lists the talk-only steps left out.
local QZONE = dofile("tools/quest_zone.lua")
local INSTANCE_AREAS = select(2, QZONE.readZones(SRC .. "/zones.lua"))
if not INSTANCE_AREAS then
  INSTANCE_AREAS = {}
  print("No zones.lua at " .. SRC .. "; instance-area dungeon bits not set")
end
local function questieSort(id)
  local row = quests[id]
  return row and tonumber(row[questKeys.zoneOrSort]) or nil
end

local function empty_row()
  local r = {}
  for i = 1, 32 do
    r[i] = nil
  end
  return r
end

local function apply_patch(row, patch)
  if type(patch) ~= "table" then
    return
  end
  for k, v in pairs(patch) do
    if type(k) == "number" then
      row[k] = v
    elseif type(k) == "string" then
      local add = k:match("^(.+)_add$")
      local rem = k:match("^(.+)_remove$")
      if add then
        local idx = questKeys[add] or npcKeys[add] or objectKeys[add]
        if idx then
          local cur = row[idx]
          if type(cur) ~= "table" then
            row[idx] = v
          elseif type(v) == "table" then
            -- startedBy-style {creatures, objects, items}
            if type(v[1]) == "table" or v[1] == nil then
              for i = 1, 3 do
                if type(v[i]) == "table" then
                  cur[i] = cur[i] or {}
                  for j = 1, #v[i] do
                    cur[i][#cur[i] + 1] = v[i][j]
                  end
                end
              end
            else
              for i = 1, #v do
                cur[#cur + 1] = v[i]
              end
            end
          end
        end
      elseif rem then
        -- drop listed ids from a list field; rare, ignore for compactness
      end
    end
  end
end

local function merge_entity(dest, patch, keyset)
  if type(patch) ~= "table" then
    return dest
  end
  dest = dest or empty_row()
  for k, v in pairs(patch) do
    if type(k) == "number" then
      dest[k] = v
    elseif type(k) == "string" then
      local add = k:match("^(.+)_add$")
      if add and keyset[add] then
        local idx = keyset[add]
        local cur = dest[idx]
        if type(v) == "table" and type(v[1]) ~= "table" and v[1] ~= nil then
          cur = cur or {}
          for i = 1, #v do
            cur[#cur + 1] = v[i]
          end
          dest[idx] = cur
        else
          apply_patch(dest, { [k] = v })
        end
      elseif keyset[k] then
        dest[keyset[k]] = v
      elseif type(k) == "number" then
        dest[k] = v
      end
    end
  end
  return dest
end

if haveQuestie then
  print("Applying Forever delta-base (quests/npcs/objects)...")
  local qDelta = load_correction(SRC .. "/foreverBaseQuest.lua", "ForeverBaseQuest")
  local nq = 0
  for id, patch in pairs(qDelta) do
    nq = nq + 1
    quests[id] = quests[id] or empty_row()
    apply_patch(quests[id], patch)
  end
  print("  quest patches", nq)

  local nDelta = load_correction(SRC .. "/foreverBaseNpc.lua", "ForeverBaseNpc")
  local nn = 0
  for id, patch in pairs(nDelta) do
    nn = nn + 1
    npcs[id] = merge_entity(npcs[id], patch, npcKeys)
  end
  print("  npc patches", nn)

  local oDelta = load_correction(SRC .. "/foreverBaseObject.lua", "ForeverBaseObject")
  local no = 0
  for id, patch in pairs(oDelta) do
    no = no + 1
    objects[id] = merge_entity(objects[id], patch, objectKeys)
  end
  print("  object patches", no)

  -- Generated traces sit between the delta-base and the authored fixes in
  -- QuestieDB's order (tools/questie_forever.lua header), so a fix still
  -- wins. Only questLevel is taken: it is what players saw in the quest log
  -- (Delicate Instruments 91723 is 8 in game, 10 in the delta-base). A level
  -- of 0 is kept: the planner reads 0 as "scales to the player", and a
  -- traced level there is just the level of whoever took it. The other
  -- trace fields are left out, see tools/SOURCES.md.
  -- Scope: every quest the traces name. The server dump overlaid below
  -- replaces every classic id, so in the written DB this reaches only the
  -- questie-provenance rows, the same set tools/refresh_forever.lua edits.
  -- The rule itself is QF.trace_level.
  local qTraces = load_correction(SRC .. "/" .. QF.TRACES, "ForeverQuestTraces")
  local nt = 0
  for id, patch in pairs(qTraces) do
    local row = quests[id]
    local traced = row and type(patch) == "table"
      and QF.trace_level(row[questKeys.questLevel], patch[questKeys.questLevel])
    if traced then
      row[questKeys.questLevel] = traced
      nt = nt + 1
    end
  end
  print("  quest levels changed by the traces", nt)

  local qFixes = load_correction(SRC .. "/foreverQuestFixes.lua", "ForeverQuestFixes")
  local nf = 0
  for id, patch in pairs(qFixes) do
    nf = nf + 1
    quests[id] = quests[id] or empty_row()
    apply_patch(quests[id], patch)
  end
  print("  authored quest fixes", nf)
end

-- AreaTable id -> Forever uiMapID (QuestieDB conversion.json + known vanilla map).
local areaToMap = {
  [1]=1426,[3]=1418,[4]=1419,[8]=1435,[9]=1429,[10]=1431,[11]=1437,[12]=1429,[14]=1411,
  [24]=1429,[34]=1429,[59]=1429,[132]=1426,[154]=1420,[155]=1420,[188]=1438,
  [220]=1412,[221]=1412,[256]=1438,[363]=1411,[364]=1411,[365]=1411,
  [15]=1445,[16]=1447,[17]=1413,[28]=1422,[33]=1434,[36]=1416,[38]=1432,[40]=1436,
  [41]=1430,[44]=1433,[45]=1417,[46]=1428,[47]=1425,[51]=1427,[85]=1420,[130]=1421,
  [139]=1423,[141]=1438,[148]=1439,[215]=1412,[267]=1424,[331]=1440,[357]=1444,
  [361]=1448,[400]=1441,[405]=1443,[406]=1442,[440]=1446,[490]=1449,[493]=1450,
  [618]=1452,[1377]=1451,[1497]=1458,[1519]=1453,[1537]=1455,[1637]=1454,[1638]=1456,
  [1657]=1457,[2257]=1453,[2597]=1459,[3277]=1460,[3358]=1461,[616]=2482,
  [16591]=2548,[16606]=2524,[16848]=2482,[392]=1413,[976]=1446,
}
local mapName = {}
-- Forever-only continents/islands (from QuestieDB conversion added_maps + zone enum).
areaToMap[616] = areaToMap[616] or 2482
mapName[2482] = mapName[2482] or "Mount Hyjal"
areaToMap[16591] = areaToMap[16591] or 2548
mapName[2548] = mapName[2548] or "Riverglades"
areaToMap[16606] = areaToMap[16606] or 2524
mapName[2524] = mapName[2524] or "Darkspear Islands"
areaToMap[16848] = areaToMap[16848] or 2482

-- Outdoor leveling maps we always name.
local NAMES = {
  [1411]="Durotar",[1412]="Mulgore",[1413]="The Barrens",[1416]="Alterac Mountains",
  [1417]="Arathi Highlands",[1418]="Badlands",[1419]="Blasted Lands",[1420]="Tirisfal Glades",
  [1421]="Silverpine Forest",[1422]="Western Plaguelands",[1423]="Eastern Plaguelands",
  [1424]="Hillsbrad Foothills",[1425]="The Hinterlands",[1426]="Dun Morogh",
  [1427]="Searing Gorge",[1428]="Burning Steppes",[1429]="Elwynn Forest",
  [1430]="Deadwind Pass",[1431]="Duskwood",[1432]="Loch Modan",[1433]="Redridge Mountains",
  [1434]="Stranglethorn Vale",[1435]="Swamp of Sorrows",[1436]="Westfall",[1437]="Wetlands",
  [1438]="Teldrassil",[1439]="Darkshore",[1440]="Ashenvale",[1441]="Thousand Needles",
  [1442]="Stonetalon Mountains",[1443]="Desolace",[1444]="Feralas",[1445]="Dustwallow Marsh",
  [1446]="Tanaris",[1447]="Azshara",[1448]="Felwood",[1449]="Un'Goro Crater",
  [1450]="Moonglade",[1451]="Silithus",[1452]="Winterspring",[1453]="Stormwind City",
  [1454]="Orgrimmar",[1455]="Ironforge",[1456]="Thunder Bluff",[1457]="Darnassus",
  [1458]="Undercity",
}
for id, n in pairs(NAMES) do
  mapName[id] = n
end

local DUNGEON = {
  [718]=1,[719]=1,[721]=1,[722]=1,[796]=1,[1337]=1,[1477]=1,[1581]=1,[1583]=1,
  [1584]=1,[2017]=1,[2057]=1,[2100]=1,[2437]=1,[2557]=1,[1176]=1,[491]=1,
  [209]=1,[1977]=1,[2159]=1,[2717]=1,[2677]=1,[3428]=1,[3429]=1,[3456]=1,
}

local function cluster(points, maxn)
  maxn = maxn or 4
  if not points or #points == 0 then
    return nil
  end
  if #points <= maxn then
    local out = {}
    for i = 1, #points do
      local x = tonumber(points[i][1])
      local y = tonumber(points[i][2])
      -- Questie uses -1,-1 as "unknown / zone-wide"; drop those.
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
      local gx, gy = math.floor(x / 8), math.floor(y / 8)
      local k = gx * 1000 + gy
      local c = cells[k]
      if not c then
        c = { n = 0, sx = 0, sy = 0 }
        cells[k] = c
      end
      c.n = c.n + 1
      c.sx = c.sx + x
      c.sy = c.sy + y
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
  if #out == 0 then
    return nil
  end
  return out
end

local AM = dofile("tools/area_map.lua")

local function toUi(area)
  if type(area) ~= "number" then
    return nil
  end
  if areaToMap[area] then
    return areaToMap[area]
  end
  -- Forever NPC/object patches sometimes key spawns by uiMapID already;
  -- never for an area id that only shares a uiMapID's number (1417).
  if AM.isUiMapId(area) then
    return area
  end
  return nil
end

local function pack_spawns(spawnTable, fallbackUi)
  if type(spawnTable) ~= "table" then
    return nil
  end
  local packed = {}
  local leftover = {}
  for area, pts in pairs(spawnTable) do
    if type(area) == "number" and type(pts) == "table" and type(pts[1]) == "table" then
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
  end
  if #leftover > 0 and fallbackUi then
    local c = cluster(leftover, 4)
    if c and #c > 0 then
      packed[#packed + 1] = { fallbackUi, c }
    end
  end
  if #packed == 0 then
    return nil
  end
  return packed
end

local neededNpc, neededObj, neededItem = {}, {}, {}
local function need_list(t, set)
  if not t then
    return
  end
  for i = 1, #t do
    set[t[i]] = true
  end
end

-- Overlay: TrueLevel-verified Forever notes (not Questie).
local overlayDisable = {
  [1132] = true, -- Fiora Longears breadcrumb; disputed on Forever
}
do
  local ov = QF.load_table("tools/forever_overlay.lua")
  if ov and type(ov.disable) == "table" then
    for id, _ in pairs(ov.disable) do
      overlayDisable[id] = true
    end
  end
end

local stats = {
  quests = 0, named = 0, foreverNew = 0, disabled = 0, dungeon = 0,
  repeatable = 0, alliance = 0, horde = 0, both = 0, withStart = 0,
  missingName = 0, coords = 0,
  provServer = 0, provQuestie = 0, provRecorded = 0, provManual = 0,
}

local Pout = {}
local Qout = {}
for id, row in pairs(quests) do
  if type(id) == "number" and type(row) == "table" and not overlayDisable[id] then
    local name = row[1]
    if type(name) == "string" and name ~= "" then
      local qlevel = tonumber(row[5]) or 0
      local minlevel = tonumber(row[4]) or 0
      local races = tonumber(row[6]) or 0
      local classes = tonumber(row[7]) or 0
      local zone = tonumber(row[17]) or 0
      local flags = tonumber(row[23]) or 0
      local special = tonumber(row[24]) or 0
      local nextQ = tonumber(row[22]) or 0
      local parent = tonumber(row[25]) or 0
      local started = row[2]
      local finished = row[3]
      local objectives = row[10]
      local preS = row[13]
      local preG = row[12]
      local excl = row[16]

      local sn, so, si = nil, nil, nil
      local en, eo = nil, nil
      if type(started) == "table" then
        sn = ids_of(started[1])
        so = ids_of(started[2])
        si = ids_of(started[3])
      end
      if type(finished) == "table" then
        en = ids_of(finished[1])
        eo = ids_of(finished[2])
      end
      local oc, oo, oi = nil, nil, nil
      if type(objectives) == "table" then
        oc = ids_of(objectives[1])
        oo = ids_of(objectives[2])
        oi = ids_of(objectives[3])
      end
      need_list(sn, neededNpc)
      need_list(en, neededNpc)
      need_list(oc, neededNpc)
      need_list(so, neededObj)
      need_list(eo, neededObj)
      need_list(oo, neededObj)
      need_list(si, neededItem)
      need_list(oi, neededItem)

      local ui = 0
      if zone > 0 then
        ui = areaToMap[zone] or 0
      end
      local packedFlags = 0
      if DUNGEON[zone] or (flags >= 64 and math.floor(flags / 64) % 2 == 1)
          or QZONE.instanceSort(id, zone, INSTANCE_AREAS) then
        packedFlags = packedFlags + 1 -- dungeon/raid
        stats.dungeon = stats.dungeon + 1
      end
      if special % 2 == 1 then
        packedFlags = packedFlags + 2 -- repeatable
        stats.repeatable = stats.repeatable + 1
      end
      if id >= 90000 then
        packedFlags = packedFlags + 4 -- Forever-only id range
        stats.foreverNew = stats.foreverNew + 1
      end

      -- faction bucket from classic bits (ignore skyborne high bits for grouping)
      local low = races % 4294967296
      if low == 0 then
        stats.both = stats.both + 1
      elseif math.floor(low / 1) % 2 == 1 or math.floor(low / 4) % 2 == 1 or math.floor(low / 8) % 2 == 1 or math.floor(low / 64) % 2 == 1 then
        stats.alliance = stats.alliance + 1
      else
        stats.horde = stats.horde + 1
      end
      if sn or so or si then
        stats.withStart = stats.withStart + 1
      end

      Qout[id] = {
        name, qlevel, minlevel, races, classes, ui, packedFlags, nextQ,
        sn, so, si, en, eo, ids_of(preS), ids_of(preG), ids_of(excl),
        oc, oo, oi, parent, zone,
      }
      Pout[id] = PROV.QUESTIE
      stats.quests = stats.quests + 1
      stats.named = stats.named + 1
    else
      stats.missingName = stats.missingName + 1
    end
  elseif overlayDisable[id] then
    stats.disabled = stats.disabled + 1
  end
end

-- Item drop sources for needed items only.
local Iout = {}
for id, _ in pairs(neededItem) do
  local row = items[id]
  if row then
    local npcD = ids_of(row[2])
    local objD = ids_of(row[3])
    need_list(npcD, neededNpc)
    need_list(objD, neededObj)
    if npcD or objD then
      Iout[id] = { npcD, objD }
    end
  end
end

local function pack_entity_spawns(src, needed)
  local out = {}
  for id, _ in pairs(needed) do
    local row = src[id]
    if row then
      local name = row[1]
      if type(name) ~= "string" then
        name = ""
      end
      local packed = pack_spawns(row[7] or row[4]) -- npc spawns=7, object spawns=4
      -- foreverBaseNpc uses npcKeys.spawns = 7; objects 4. If merge_entity used keys by name,
      -- spawns may sit at index 7 even for objects that were patched. Try both.
      if not packed then
        packed = pack_spawns(row[7]) or pack_spawns(row[4])
      end
      out[id] = { name, packed }
      if packed then
        stats.coords = stats.coords + 1
      end
    end
  end
  return out
end

-- Object rows use spawns at 4; NPC at 7. Split.
local Nout = {}
for id, _ in pairs(neededNpc) do
  local row = npcs[id]
  if row then
    local name = type(row[1]) == "string" and row[1] or ""
    local zid = tonumber(row[9])
    local fallback = zid and toUi(zid) or nil
    local packed = pack_spawns(row[7], fallback)
    Nout[id] = { name, packed }
    if packed then
      stats.coords = stats.coords + 1
    end
  end
end
local Oout = {}
for id, _ in pairs(neededObj) do
  local row = objects[id]
  if row then
    local name = type(row[1]) == "string" and row[1] or ""
    local zid = tonumber(row[5]) or tonumber(row[9])
    local fallback = zid and toUi(zid) or nil
    local packed = pack_spawns(row[4], fallback) or pack_spawns(row[7], fallback)
    Oout[id] = { name, packed }
    if packed then
      stats.coords = stats.coords + 1
    end
  end
end

local function list_or_nil(v)
  if type(v) ~= "table" or #v == 0 then
    return nil
  end
  return v
end

-- Quest zone sorts that are instance AreaTable ids inside the uiMapID
-- range 1411..1465 (QuestieDB zones.lua SUNKEN_TEMPLE = 1417); shared with
-- every other toUi in tools/area_map.lua.
local AREA_NOT_UI = AM.AREA_NOT_UI

local function server_quest_row(id, q)
  local zone = tonumber(q.zone) or 0
  local ui = 0
  if zone > 0 then
    ui = areaToMap[zone] or 0
  end
  -- A quest zone sort is an AreaTable id, and one of those, 1417 (Sunken
  -- Temple), shares its number with Arathi Highlands' uiMapID. The uiMapID
  -- fallback (Forever patches) must not read an area id: before this, the
  -- ten Sunken Temple quests were stored on Arathi, and Zapper Fuel (4146,
  -- no dungeon flag of its own) was routable there (zone audit 2026-12-17).
  if ui == 0 and AM.isUiMapId(zone) then
    ui = zone
  end
  local packedFlags = 0
  -- q.dungeon is the server's own quest flag, and Q167 and Q168 (zone 1581,
  -- the Deadmines) carry none, so the QuestieDB instance sort decides too.
  if q.dungeon or AREA_NOT_UI[zone] or QZONE.instanceSort(id, questieSort(id), INSTANCE_AREAS) then
    packedFlags = packedFlags + 1
  end
  if q.repeatable then
    packedFlags = packedFlags + 2
  end
  if id >= 90000 then
    packedFlags = packedFlags + 4
  end
  return {
    q.name or "",
    tonumber(q.qlevel) or 0,
    tonumber(q.minlevel) or 0,
    tonumber(q.races) or 0,
    tonumber(q.classes) or 0,
    ui,
    packedFlags,
    tonumber(q.next) or 0,
    list_or_nil(q.sn), list_or_nil(q.so), list_or_nil(q.si),
    list_or_nil(q.en), list_or_nil(q.eo),
    list_or_nil(q.preS), list_or_nil(q.preG), list_or_nil(q.excl),
    list_or_nil(q.oc), list_or_nil(q.oo), list_or_nil(q.oi),
    tonumber(q.parent) or 0,
    zone,
  }
end

local function overlay_entity(dest, id, name, packed)
  dest[id] = { name or "", packed }
end

local function first_point_of(packed)
  if type(packed) ~= "table" or not packed[1] or not packed[1][2] then
    return nil
  end
  local ui = packed[1][1]
  local pt = packed[1][2][1]
  if not pt then
    return nil
  end
  return ui, pt[1], pt[2]
end

local questieSnapshot = {}
for id, q in pairs(Qout) do
  questieSnapshot[id] = { name = q[1], sn = q[9] }
end

local function load_lua_table(path)
  local log = {}
  local data = QF.load_table(path, log)
  for _, l in ipairs(log) do
    if not l:find("^missing ") then
      io.stderr:write(l .. "\n")
    end
  end
  return data
end

local function apply_named_dump(dump, prov)
  if type(dump) ~= "table" then
    return 0
  end
  local nq = 0
  if type(dump.quests) == "table" then
    for id, q in pairs(dump.quests) do
      if type(id) == "number" and type(q) == "table" and type(q.name) == "string" and q.name ~= "" then
        if not overlayDisable[id] then
          Qout[id] = server_quest_row(id, q)
          if prov == PROV.SERVER then
            Pout[id] = nil
          else
            Pout[id] = prov
          end
          nq = nq + 1
        end
      end
    end
  end
  if type(dump.npcs) == "table" then
    for id, e in pairs(dump.npcs) do
      if type(id) == "number" and type(e) == "table" then
        overlay_entity(Nout, id, e.name, e.spawns)
      end
    end
  end
  if type(dump.objects) == "table" then
    for id, e in pairs(dump.objects) do
      if type(id) == "number" and type(e) == "table" then
        overlay_entity(Oout, id, e.name, e.spawns)
      end
    end
  end
  if type(dump.items) == "table" then
    for id, e in pairs(dump.items) do
      if type(id) == "number" and type(e) == "table" then
        Iout[id] = { list_or_nil(e.npcDrops or e[1]), list_or_nil(e.objDrops or e[2]) }
      end
    end
  end
  return nq
end

local serverDump = load_lua_table(SERVER)
if serverDump then
  local n = apply_named_dump(serverDump, PROV.SERVER)
  print("Overlaid server-db quests", n, "from", SERVER)
else
  print("No server dump at " .. SERVER .. " (run tools/extract_serverdb.py)")
end

local recordedDump = load_lua_table(RECORDED)
if recordedDump then
  local n = apply_named_dump(recordedDump, PROV.RECORDED)
  print("Overlaid recorded quests", n, "from", RECORDED)
end

-- Diff report: Questie vs server (before recorded), for gap-fill planning.
if serverDump and next(questieSnapshot) and DIFF_OUT then
  local onlyQ, onlyS, nameMis, startMis, coordMis = {}, {}, {}, {}, {}
  local sQuests = serverDump.quests or {}
  for id in pairs(questieSnapshot) do
    if not sQuests[id] then
      onlyQ[#onlyQ + 1] = id
    end
  end
  for id in pairs(sQuests) do
    if not questieSnapshot[id] then
      onlyS[#onlyS + 1] = id
    end
  end
  local function idset(list)
    local t = {}
    if type(list) == "table" then
      for i = 1, #list do
        t[list[i]] = true
      end
    end
    return t
  end
  local function same_ids(a, b)
    local A, B = idset(a), idset(b)
    for k in pairs(A) do
      if not B[k] then
        return false
      end
    end
    for k in pairs(B) do
      if not A[k] then
        return false
      end
    end
    return true
  end
  for id, snap in pairs(questieSnapshot) do
    local sq = sQuests[id]
    if sq then
      if sq.name and snap.name and sq.name ~= snap.name then
        nameMis[#nameMis + 1] = id
      end
      if not same_ids(snap.sn, sq.sn) then
        startMis[#startMis + 1] = id
      end
    end
  end
  if type(serverDump.npcs) == "table" then
    for id, e in pairs(serverDump.npcs) do
      local qe = Nout[id] -- already overlaid; compare via Questie original if present
      -- Use packed server vs leftover: skip if no Questie row originally.
    end
  end
  -- Coord disagreements: Questie Nout was overwritten. Re-pack a few known NPCs
  -- from leftover snapshot is gone; compare server vs Questie-named lookup in npcs.
  if type(npcs) == "table" then
    for id, e in pairs(serverDump.npcs or {}) do
      local qrow = npcs[id]
      if qrow then
        local qpacked = pack_spawns(qrow[7])
        local spacked = e.spawns
        local qui, qx, qy = first_point_of(qpacked)
        local sui, sx, sy = first_point_of(spacked)
        if qui and sui and qui == sui and qx and sx then
          local dx, dy = qx - sx, qy - sy
          local d = math.sqrt(dx * dx + dy * dy)
          if d > 5 then
            coordMis[#coordMis + 1] = { id, d, qui, qx, qy, sx, sy }
          end
        end
      end
    end
  end
  table.sort(onlyQ)
  table.sort(onlyS)
  table.sort(nameMis)
  table.sort(startMis)
  os.execute("mkdir -p tools/cache")
  local lines = {
    string.format("TrueLevel server vs Questie diff\nserver=%s\n", SERVER),
    string.format("only_questie %d\n", #onlyQ),
    string.format("only_server %d\n", #onlyS),
    string.format("name_mismatch %d\n", #nameMis),
    string.format("starter_npc_mismatch %d\n", #startMis),
    string.format("npc_coord_gt_5pct %d\n", #coordMis),
    "--- only_questie (first 40) ---\n",
  }
  for i = 1, math.min(40, #onlyQ) do
    local id = onlyQ[i]
    local snap = questieSnapshot[id]
    lines[#lines + 1] = string.format("%d\t%s\n", id, snap and snap.name or "")
  end
  lines[#lines + 1] = "--- only_server (first 40) ---\n"
  for i = 1, math.min(40, #onlyS) do
    local id = onlyS[i]
    local q = sQuests[id]
    lines[#lines + 1] = string.format("%d\t%s\n", id, q and q.name or "")
  end
  lines[#lines + 1] = "--- coord mismatches (first 20) ---\n"
  table.sort(coordMis, function(a, b) return a[2] > b[2] end)
  for i = 1, math.min(20, #coordMis) do
    local c = coordMis[i]
    lines[#lines + 1] = string.format("npc %d d=%.1f ui=%d questie=%.1f,%.1f server=%.1f,%.1f\n",
      c[1], c[2], c[3], c[4], c[5], c[6], c[7])
  end
  write(DIFF_OUT, table.concat(lines))
  print("Wrote", DIFF_OUT,
    "only_questie", #onlyQ, "only_server", #onlyS,
    "coord>5%", #coordMis)
  stats.onlyQuestie = #onlyQ
  stats.onlyServer = #onlyS
  stats.coordMismatch = #coordMis
end

-- 0.17.47: drop spawn points the upstream data copied from one entity onto
-- another (tools/spawn_drops.lua), before anything reads a spawn map.
print("spawn_drops: removed " .. tostring(dofile("tools/spawn_drops.lua").apply(Nout, Oout)) .. " points")

-- Zone fallback for a quest with no stored zone: the first spawn map of its
-- givers, then start objects, enders, kill targets (tools/quest_zone.lua,
-- shared with tools/apply_quest_zone_repair.lua).
-- The explicit re-files go first, so the fallback reads a giver's real map
-- (Warug, N5398, was filed on Mulgore and put Q92841 there; 2026-12-17).
-- M.apply below finds them done and moves nothing more for them.
local REFILE = dofile("tools/spawn_refile.lua")
REFILE.applyExceptions(Nout, Oout, REFILE.boundsFromDir(OUT), REFILE.exceptions())
for _, q in pairs(Qout) do
  if not q[6] or q[6] == 0 then
    q[6] = QZONE.fallbackUi(q, Nout, Oout)
  end
end

-- 0.17.63: re-file objective points onto the zone they stand in (tools/spawn_refile.lua).
-- After the zone fallback above: the rule reads each quest's stored zone.
REFILE.applyFromDir(Nout, Oout, Iout, Qout, OUT)

-- Zone index: uiMapID -> quest ids that start there.
local Zout = {}
for id, q in pairs(Qout) do
  local ui = q[6]
  if ui and ui > 0 then
    Zout[ui] = Zout[ui] or {}
    Zout[ui][#Zout[ui] + 1] = id
  end
end
for ui, list in pairs(Zout) do
  table.sort(list)
end

local function esc(s)
  s = tostring(s)
  s = s:gsub("\\", "\\\\"):gsub("\"", "\\\""):gsub("\n", " ")
  return s
end

local function enc_list(t)
  if not t or #t == 0 then
    return "n"
  end
  local b = { "{" }
  for i = 1, #t do
    if i > 1 then
      b[#b + 1] = ","
    end
    b[#b + 1] = tostring(t[i])
  end
  b[#b + 1] = "}"
  return table.concat(b)
end

local function enc_spawns(packed)
  if type(packed) ~= "table" or #packed == 0 then
    return "n"
  end
  local b = { "{" }
  local any = false
  for i = 1, #packed do
    local ui, pts = packed[i][1], packed[i][2]
    if type(ui) == "number" and type(pts) == "table" and #pts > 0 then
      if any then
        b[#b + 1] = ","
      end
      any = true
      b[#b + 1] = "{" .. ui .. ",{"
      for j = 1, #pts do
        if j > 1 then
          b[#b + 1] = ","
        end
        b[#b + 1] = string.format("{%.1f,%.1f}", pts[j][1], pts[j][2])
      end
      b[#b + 1] = "}}"
    end
  end
  if not any then
    return "n"
  end
  b[#b + 1] = "}"
  return table.concat(b)
end

local function num(v)
  if not v or v == 0 then
    return "0"
  end
  -- keep large race masks as integers
  if v > 1e14 then
    return string.format("%.0f", v)
  end
  return tostring(v)
end

-- Recompute stats after merge (Questie counts were intermediate).
stats.quests, stats.foreverNew, stats.dungeon, stats.repeatable = 0, 0, 0, 0
stats.alliance, stats.horde, stats.both, stats.withStart = 0, 0, 0, 0
stats.provServer, stats.provQuestie, stats.provRecorded, stats.provManual = 0, 0, 0, 0
stats.coords = 0
for id, q in pairs(Qout) do
  stats.quests = stats.quests + 1
  local flags = tonumber(q[7]) or 0
  if math.floor(flags / 1) % 2 == 1 then
    stats.dungeon = stats.dungeon + 1
  end
  if math.floor(flags / 2) % 2 == 1 then
    stats.repeatable = stats.repeatable + 1
  end
  if id >= 90000 or math.floor(flags / 4) % 2 == 1 then
    stats.foreverNew = stats.foreverNew + 1
  end
  local races = tonumber(q[4]) or 0
  local low = races % 4294967296
  if low == 0 then
    stats.both = stats.both + 1
  elseif math.floor(low / 1) % 2 == 1 or math.floor(low / 4) % 2 == 1 or math.floor(low / 8) % 2 == 1 or math.floor(low / 64) % 2 == 1 then
    stats.alliance = stats.alliance + 1
  else
    stats.horde = stats.horde + 1
  end
  if q[9] or q[10] or q[11] then
    stats.withStart = stats.withStart + 1
  end
  local p = Pout[id]
  if p == PROV.QUESTIE then
    stats.provQuestie = stats.provQuestie + 1
  elseif p == PROV.RECORDED then
    stats.provRecorded = stats.provRecorded + 1
  elseif p == PROV.MANUAL then
    stats.provManual = stats.provManual + 1
  else
    stats.provServer = stats.provServer + 1
  end
end
for _, row in pairs(Nout) do
  if row[2] then
    stats.coords = stats.coords + 1
  end
end
for _, row in pairs(Oout) do
  if row[2] then
    stats.coords = stats.coords + 1
  end
end

os.execute("mkdir -p " .. OUT)

local srcLabel = "cMaNGOS classic-db"
if haveQuestie then
  srcLabel = "cMaNGOS classic-db + QuestieDB Forever gap-fill"
end
if NO_QUESTIE then
  srcLabel = "cMaNGOS classic-db (Questie-free)"
end
local header = "-- Generated by tools/build_questdb.lua. Primary: cMaNGOS classic-db (GPL-3.0).\n-- Do not edit by hand. See tools/SOURCES.md.\nlocal ns=TrueLevel\nns._QD=ns._QD or {}\nlocal n=nil\n"

-- Meta
local meta = {
  header,
  string.format("ns._QD.meta={v=2,source=%q,license='GPL-3.0',questie=%s}\n",
    srcLabel, haveQuestie and "true" or "false"),
  "ns._QD.mapName={",
}
local maps = {}
for id, n in pairs(mapName) do
  maps[#maps + 1] = { id, n }
end
table.sort(maps, function(a, b) return a[1] < b[1] end)
for i = 1, #maps do
  meta[#meta + 1] = string.format("[%d]=\"%s\",", maps[i][1], esc(maps[i][2]))
end
meta[#meta + 1] = "}\n"
write(OUT .. "/Meta.lua", table.concat(meta))

-- Quests
local qb = { header, "local Q={}\nns._QD.Q=Q\n" }
local qids = {}
for id in pairs(Qout) do
  qids[#qids + 1] = id
end
table.sort(qids)
for i = 1, #qids do
  local id = qids[i]
  local q = Qout[id]
  qb[#qb + 1] = string.format(
    "Q[%d]={\"%s\",%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s}\n",
    id, esc(q[1]), num(q[2]), num(q[3]), num(q[4]), num(q[5]), num(q[6]), num(q[7]), num(q[8]),
    enc_list(q[9]), enc_list(q[10]), enc_list(q[11]), enc_list(q[12]), enc_list(q[13]),
    enc_list(q[14]), enc_list(q[15]), enc_list(q[16]), enc_list(q[17]), enc_list(q[18]), enc_list(q[19]),
    num(q[20])
  )
end
write(OUT .. "/Quest.lua", table.concat(qb))

-- Spawns
local sb = { header, "local N,O,I={},{},{}\nns._QD.N=N\nns._QD.O=O\nns._QD.I=I\n" }
local nids = {}
for id in pairs(Nout) do
  nids[#nids + 1] = id
end
table.sort(nids)
for i = 1, #nids do
  local id = nids[i]
  local e = Nout[id]
  sb[#sb + 1] = string.format("N[%d]={\"%s\",%s}\n", id, esc(e[1]), enc_spawns(e[2]))
end
local oids = {}
for id in pairs(Oout) do
  oids[#oids + 1] = id
end
table.sort(oids)
for i = 1, #oids do
  local id = oids[i]
  local e = Oout[id]
  sb[#sb + 1] = string.format("O[%d]={\"%s\",%s}\n", id, esc(e[1]), enc_spawns(e[2]))
end
local iids = {}
for id in pairs(Iout) do
  iids[#iids + 1] = id
end
table.sort(iids)
for i = 1, #iids do
  local id = iids[i]
  local e = Iout[id]
  sb[#sb + 1] = string.format("I[%d]={%s,%s}\n", id, enc_list(e[1]), enc_list(e[2]))
end
write(OUT .. "/Spawns.lua", table.concat(sb))

-- Index + backbone
local ib = { header, "local Z={}\nns._QD.Z=Z\n" }
local zids = {}
for ui in pairs(Zout) do
  zids[#zids + 1] = ui
end
table.sort(zids)
for i = 1, #zids do
  local ui = zids[i]
  ib[#ib + 1] = "Z[" .. ui .. "]=" .. enc_list(Zout[ui]) .. "\n"
end

-- Faction leveling backbone (curated zone order, not quest list).
ib[#ib + 1] = [[
ns._QD.backbone={
Alliance={1429,1426,1438,1436,1432,1439,1433,1431,1437,1440,1442,1441,1434,1424,1417,1443,1445,1435,1418,1446,1444,1425,1427,1447,1449,1448,1452,1428,1422,1423,1451,1419},
Horde={1411,1412,1420,1413,1421,1442,1440,1441,1424,1417,1443,1434,1445,1435,1418,1446,1444,1425,1449,1448,1452,1428,1422,1423,1451,1419},
}
]]
-- Sparse provenance: missing id means server-db (0).
ib[#ib + 1] = "local P={}\nns._QD.P=P\n"
local pids = {}
for id, p in pairs(Pout) do
  if p and p ~= 0 then
    pids[#pids + 1] = id
  end
end
table.sort(pids)
for i = 1, #pids do
  local id = pids[i]
  ib[#ib + 1] = string.format("P[%d]=%d\n", id, Pout[id])
end
write(OUT .. "/Index.lua", table.concat(ib))

local nNpc, nObj, nItem = 0, 0, 0
for _ in pairs(Nout) do nNpc = nNpc + 1 end
for _ in pairs(Oout) do nObj = nObj + 1 end
for _ in pairs(Iout) do nItem = nItem + 1 end

write(OUT .. "/stats.json", string.format([[{
  "quests": %d,
  "foreverNew": %d,
  "disabled": %d,
  "dungeonOrRaid": %d,
  "repeatable": %d,
  "alliance": %d,
  "horde": %d,
  "both": %d,
  "withStarter": %d,
  "npcs": %d,
  "objects": %d,
  "items": %d,
  "entitiesWithCoords": %d,
  "zonesIndexed": %d,
  "missingName": %d,
  "provServer": %d,
  "provQuestie": %d,
  "provRecorded": %d,
  "provManual": %d,
  "onlyQuestie": %d,
  "onlyServer": %d,
  "coordMismatch": %d,
  "questieEnabled": %s
}
]], stats.quests, stats.foreverNew, stats.disabled, stats.dungeon, stats.repeatable,
  stats.alliance, stats.horde, stats.both, stats.withStart,
  nNpc, nObj, nItem,
  stats.coords, #zids, stats.missingName,
  stats.provServer, stats.provQuestie, stats.provRecorded, stats.provManual,
  stats.onlyQuestie or 0, stats.onlyServer or 0, stats.coordMismatch or 0,
  haveQuestie and "true" or "false"))

print("Wrote " .. OUT .. " stats.quests=" .. stats.quests
  .. " server=" .. stats.provServer
  .. " questie=" .. stats.provQuestie
  .. " foreverNew=" .. stats.foreverNew)

-- Compact chain remainder table from NextQuestId / exclusive / breadcrumb.
TrueLevel = TrueLevel or {}
dofile("tools/build_chains.lua")
-- Outdoor uiMap bounds for runtime Barrens->Dustwallow-style remaps.
os.execute("python3 tools/build_mapbounds.py --maps tools/vendor/conversion.json --out " .. OUT .. "/MapBounds.lua")
-- Sparse objective-creature max levels (Questie Forever npcData when present).
do
  local npc = SRC .. "/foreverNpcDB.lua"
  if haveQuestie and read(npc) then
    local buildArg = arg
    arg = { "--out", OUT, "--npc", npc }
    TrueLevel = {} -- reload Quest and Spawns: item drops name creatures too
    dofile("tools/build_moblevels.lua")
    arg = buildArg
  end
end
-- Compact kill/loot/object area clusters (1-3 circles per zone). Last, and
-- from a fresh namespace, so it reads the Quest, Spawns, Index and
-- MobLevels files just written (build_chains loads only Quest.lua, and
-- circles split by mob level).
TrueLevel = {}
dofile("tools/build_areas.lua")
