--[[
  TrueLevel quest-DB generator.

  Reads QuestieDB Forever Lua (GPL-3.0) from --src and writes compact
  addon tables under DB/. Run from the repo root:

    lua5.1 tools/build_questdb.lua --src /path/to/qdb-src --out DB

  Expected --src files (see tools/fetch_questdb.sh):
    foreverQuestDB.lua foreverNpcDB.lua foreverObjectDB.lua foreverItemDB.lua
    foreverBaseQuest.lua foreverBaseNpc.lua foreverBaseObject.lua
    foreverQuestFixes.lua  (optional)
    conversion.json zones.lua expansions.lua
]]

local SRC, OUT = ".", "DB"
for i = 1, #arg do
  if arg[i] == "--src" then SRC = arg[i + 1] or SRC end
  if arg[i] == "--out" then OUT = arg[i + 1] or OUT end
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

local function load_blob(path)
  local text = assert(read(path), "missing " .. path)
  local s = text:find("[[return {", 1, true)
  assert(s, "no data blob in " .. path)
  local e = 0
  local last = 0
  while true do
    local n = text:find("]]", last + 1, true)
    if not n then
      break
    end
    e = n
    last = n
  end
  local blob = text:sub(s + 2, e - 1)
  local fn, err = loadstring(blob)
  assert(fn, err)
  return fn()
end

-- ---------------------------------------------------------------------------
-- QuestieLoader sandbox so we can evaluate Forever delta-base / fixes.
-- ---------------------------------------------------------------------------
local questKeys = {
  name = 1, startedBy = 2, finishedBy = 3, requiredLevel = 4, questLevel = 5,
  requiredRaces = 6, requiredClasses = 7, objectivesText = 8, triggerEnd = 9,
  objectives = 10, sourceItemId = 11, preQuestGroup = 12, preQuestSingle = 13,
  childQuests = 14, inGroupWith = 15, exclusiveTo = 16, zoneOrSort = 17,
  requiredSkill = 18, requiredMinRep = 19, requiredMaxRep = 20,
  requiredSourceItems = 21, nextQuestInChain = 22, questFlags = 23,
  specialFlags = 24, parentQuest = 25, reputationReward = 26,
  breadcrumbForQuestId = 27, breadcrumbs = 28, extraObjectives = 29,
  requiredSpell = 30, requiredSpecialization = 31, requiredMaxLevel = 32,
}
local npcKeys = {
  name = 1, minLevelHealth = 2, maxLevelHealth = 3, minLevel = 4, maxLevel = 5,
  rank = 6, spawns = 7, waypoints = 8, zoneID = 9, questStarts = 10,
  questEnds = 11, factionID = 12, friendlyToFaction = 13, subName = 14,
  npcFlags = 15,
}
local objectKeys = {
  name = 1, questStarts = 2, questEnds = 3, spawns = 4, zoneID = 5,
  factionID = 6, waypoints = 7,
}
local classKeys = {
  NONE = 0, WARRIOR = 1, PALADIN = 2, HUNTER = 4, ROGUE = 8, PRIEST = 16,
  DEATH_KNIGHT = 32, SHAMAN = 64, MAGE = 128, WARLOCK = 256, MONK = 512,
  DRUID = 1024, ALL_CLASSES = 1503,
}
local raceMaskById = {
  [1] = 1, [2] = 2, [3] = 4, [4] = 8, [5] = 16, [6] = 32, [7] = 64, [8] = 128,
  [95] = 4294967296, [96] = 8589934592,
}
local classicAlliance = 1 + 4 + 8 + 64
local classicHorde = 2 + 16 + 32 + 128
local raceKeys = {
  NONE = 0, HUMAN = 1, ORC = 2, DWARF = 4, NIGHT_ELF = 8, UNDEAD = 16,
  TAUREN = 32, GNOME = 64, TROLL = 128,
  SKYBORNE_ALLIANCE = 4294967296,
  SKYBORNE_HORDE = 8589934592,
  ALL_ALLIANCE = classicAlliance + 4294967296,
  ALL_HORDE = classicHorde + 8589934592,
}
local sortKeys = {
  SPECIALTEMP = -1000, CAMPING = -666, NIGHT_ELF = -676, INVASION = -368,
  LUNAR_FESTIVAL = -366, SEASONAL = -22, SPECIAL = -284, NIGHTMARE_INCURSIONS = -641,
  BLACKSMITHING = -121, LEATHERWORKING = -182, DRUID = -263, PRIEST = -262,
  HUNTER = -261, ROGUE = -162, MAGE = -161, PALADIN = -141, SHAMAN = -82,
  WARRIOR = -81, WARLOCK = -61,
}
local function string_fallback(t)
  return setmetatable(t, {
    __index = function(tbl, k)
      rawset(tbl, k, k)
      return k
    end,
  })
end
questKeys = string_fallback(questKeys)
npcKeys = string_fallback(npcKeys)
objectKeys = string_fallback(objectKeys)

local npcRanks = { NORMAL = 0, ELITE = 1, RAREELITE = 2, WORLDBOSS = 3, RARE = 4 }
local questFlags = {
  NONE = 0, STAY_ALIVE = 1, PARTY_ACCEPT = 2, EXPLORATION = 4, SHARABLE = 8,
  EPIC = 32, RAID = 64, DAILY = 4096,
}
local specialFlags = { NONE = 0, REPEATABLE = 1 }
Questie = {
  ICON_TYPE_EVENT = 1, ICON_TYPE_SLAY = 2, ICON_TYPE_LOOT = 3,
  ICON_TYPE_OBJECT = 4, ICON_TYPE_TALK = 5, Debug = function() end,
}

local zoneIDs = {}
do
  local ztxt = read(SRC .. "/zones.lua") or read(SRC .. "/src/corrections/enum/zones.lua")
  if ztxt then
    for name, num in ztxt:gmatch("([A-Z][A-Z0-9_]*)%s*=%s*(%d+)") do
      zoneIDs[name] = tonumber(num)
    end
  end
end

local modules = {}
local function db_module()
  return {
    questKeys = questKeys, npcKeys = npcKeys, objectKeys = objectKeys,
    raceKeys = raceKeys, classKeys = classKeys, sortKeys = sortKeys,
    npcRanks = npcRanks, questFlags = questFlags, specialFlags = specialFlags,
    factionIDs = {},
  }
end
QuestieCorrections = {
  itemObjectiveFirst = {}, killCreditObjectiveFirst = {}, objectObjectiveFirst = {},
}
QuestieLoader = {}
function QuestieLoader.CreateModule(a, b)
  local name = b or a
  if type(name) ~= "string" then
    name = tostring(name)
  end
  modules[name] = modules[name] or {}
  return modules[name]
end
function QuestieLoader.ImportModule(a, b)
  local name = b or a
  if name == "QuestieDB" then
    return db_module()
  end
  if name == "ZoneDB" then
    return { zoneIDs = zoneIDs }
  end
  if name == "QuestieProfessions" then
    return {
      professionKeys = string_fallback({
        FIRST_AID = 129, BLACKSMITHING = 164, LEATHERWORKING = 165,
        ALCHEMY = 171, HERBALISM = 182, COOKING = 185, MINING = 186,
        TAILORING = 197, ENGINEERING = 202, ENCHANTING = 333, FISHING = 356,
        SKINNING = 393,
      }),
      specializationKeys = string_fallback({}),
      rankNames = string_fallback({}),
    }
  end
  if name == "QuestieCorrections" then
    return QuestieCorrections
  end
  if name == "l10n" then
    return setmetatable({}, { __call = function() return "" end })
  end
  return {}
end
QuestieLoader.CreateModule = QuestieLoader.CreateModule
QuestieDB = db_module()
ZoneDB = { zoneIDs = zoneIDs }

local function load_correction(path, modName)
  local text = read(path)
  if not text then
    return {}
  end
  local fn, err = loadstring(text, path)
  if not fn then
    io.stderr:write("skip " .. path .. ": " .. tostring(err) .. "\n")
    return {}
  end
  local ok, e = pcall(fn)
  if not ok then
    io.stderr:write("exec fail " .. path .. ": " .. tostring(e) .. "\n")
    return {}
  end
  local mod = modules[modName]
  if mod and type(mod.Load) == "function" then
    local ok2, data = pcall(mod.Load, mod)
    if ok2 and type(data) == "table" then
      return data
    end
    io.stderr:write("Load fail " .. path .. ": " .. tostring(data) .. "\n")
  end
  return {}
end

print("Loading QuestieDB Forever blobs from " .. SRC)
local quests = load_blob(SRC .. "/foreverQuestDB.lua")
local npcs = load_blob(SRC .. "/foreverNpcDB.lua")
local objects = load_blob(SRC .. "/foreverObjectDB.lua")
local items = load_blob(SRC .. "/foreverItemDB.lua")
print(string.format("  base quests=%d npcs=%d objects=%d items=%d",
  (function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end)(quests),
  (function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end)(npcs),
  (function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end)(objects),
  (function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end)(items)))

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

local qFixes = load_correction(SRC .. "/foreverQuestFixes.lua", "ForeverQuestFixes")
local nf = 0
for id, patch in pairs(qFixes) do
  nf = nf + 1
  quests[id] = quests[id] or empty_row()
  apply_patch(quests[id], patch)
end
print("  authored quest fixes", nf)

-- AreaTable id -> Forever uiMapID (QuestieDB conversion.json + known vanilla map).
local areaToMap = {
  [1]=1426,[3]=1418,[4]=1419,[8]=1435,[10]=1431,[11]=1437,[12]=1429,[14]=1411,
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

local function toUi(area)
  if type(area) ~= "number" then
    return nil
  end
  if areaToMap[area] then
    return areaToMap[area]
  end
  -- Forever NPC/object patches sometimes key spawns by uiMapID already.
  if (area >= 1411 and area <= 1465) or area == 2482 or area == 2524 or area == 2548 then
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
  local ovtxt = read("tools/forever_overlay.lua")
  if ovtxt then
    local fn = loadstring(ovtxt)
    if fn then
      local ov = fn()
      if type(ov) == "table" and type(ov.disable) == "table" then
        for id, _ in pairs(ov.disable) do
          overlayDisable[id] = true
        end
      end
    end
  end
end

local stats = {
  quests = 0, named = 0, foreverNew = 0, disabled = 0, dungeon = 0,
  repeatable = 0, alliance = 0, horde = 0, both = 0, withStart = 0,
  missingName = 0, coords = 0,
}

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
      if DUNGEON[zone] or (flags >= 64 and math.floor(flags / 64) % 2 == 1) then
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

local function first_spawn_ui(list, lookup)
  if type(list) ~= "table" then
    return 0
  end
  for i = 1, #list do
    local row = lookup[list[i]]
    if row and row[2] and row[2][1] then
      return row[2][1][1]
    end
  end
  return 0
end

for _, q in pairs(Qout) do
  if not q[6] or q[6] == 0 then
    local ui = first_spawn_ui(q[9], Nout)
    if ui == 0 then
      ui = first_spawn_ui(q[10], Oout)
    end
    if ui == 0 then
      ui = first_spawn_ui(q[12], Nout)
    end
    if ui == 0 then
      ui = first_spawn_ui(q[17], Nout)
    end
    q[6] = ui
  end
end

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
  if not packed then
    return "n"
  end
  local b = { "{" }
  for i = 1, #packed do
    if i > 1 then
      b[#b + 1] = ","
    end
    local ui, pts = packed[i][1], packed[i][2]
    b[#b + 1] = "{" .. ui .. ",{"
    for j = 1, #pts do
      if j > 1 then
        b[#b + 1] = ","
      end
      b[#b + 1] = string.format("{%.1f,%.1f}", pts[j][1], pts[j][2])
    end
    b[#b + 1] = "}}"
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

os.execute("mkdir -p " .. OUT)

local header = "-- Generated by tools/build_questdb.lua from QuestieDB Forever data (GPL-3.0).\n-- Do not edit by hand. See tools/SOURCES.md.\nlocal ns=TrueLevel\nns._QD=ns._QD or {}\nlocal n=nil\n"

-- Meta
local meta = {
  header,
  "ns._QD.meta={v=1,source='QuestieDB Forever',license='GPL-3.0'}\n",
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
write(OUT .. "/Index.lua", table.concat(ib))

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
  "missingName": %d
}
]], stats.quests, stats.foreverNew, stats.disabled, stats.dungeon, stats.repeatable,
  stats.alliance, stats.horde, stats.both, stats.withStart,
  (function() local n=0 for _ in pairs(Nout) do n=n+1 end return n end)(),
  (function() local n=0 for _ in pairs(Oout) do n=n+1 end return n end)(),
  (function() local n=0 for _ in pairs(Iout) do n=n+1 end return n end)(),
  stats.coords, #zids, stats.missingName))

print("Wrote " .. OUT .. " stats.quests=" .. stats.quests .. " foreverNew=" .. stats.foreverNew)
