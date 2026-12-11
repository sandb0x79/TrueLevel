--[[
  Read QuestieDB Forever into plain Questie-shaped tables, applying the
  static correction layers in upstream order (QuestieDB
  docs/forever-delta-base.md):

    raw base (data/Forever/forever*DB.lua)
      -> generated delta-base (src/corrections/Forever/generated/foreverBase*.lua)
      -> generated traces     (src/corrections/Forever/traces/forever*Traces.lua)
      -> authored fixes       (src/corrections/Forever/forever*Fixes.lua)

  Not applied: the inherited legacy classic*Fixes (they correct classic ids,
  which TrueLevel takes from cMaNGOS) and the Dynamic traces (per-faction
  runtime values).

    local QF = dofile("tools/questie_forever.lua")
    local db = QF.load("<dir holding the downloaded files, flat>")
    -- db.quests, db.npcs, db.objects, db.items: id -> Questie row
    -- db.log: one line per layer with its row count

  The downloaded files are data. Each is evaluated with loadstring inside an
  empty environment (setfenv) that holds only the loader stubs below: no io,
  os, require, loadstring or dofile, so a file can return tables and nothing
  else. A file that is missing or fails is logged and skipped.

  Used by tools/refresh_forever.lua and tools/build_triggers.lua.
  tools/build_questdb.lua, tools/build_moblevels.lua,
  tools/refresh_item_links.lua and tools/refresh_spawns.lua use the same
  sandbox through the pieces below, so no tool runs a fetched or generated
  data file with the host's globals (tests/sandbox_spec.lua guards it):

    QF.sandbox(text, name[, env])   -> ok, value-or-error
    QF.load_table(path[, log])      -> the table a "return {...}" file returns
    QF.load_blob(path, log)         -> id -> row, one "[id] = {...}," line at a time
    QF.context(dir)                 -> the QuestieDB / ZoneDB stubs a provider imports
    QF.load_provider(path, mod, ctx, log) -> what the module's :Load() returns
    QF.trace_level(current, traced) -> the quest level rule for the traces
]]

local M = {}

local function read(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local t = f:read("*a")
  f:close()
  return t
end

-- Questie key enums. Unknown names fall back to the name itself, so a row
-- field TrueLevel does not use lands on a string key and is ignored.
local function fallback(t)
  return setmetatable(t, { __index = function(tbl, k) rawset(tbl, k, k) return k end })
end

-- Copy of a host library table, minus the named keys, so a data file cannot
-- reach or edit the host's own tables (string.dump is the one to drop).
local function shallow(t, drop)
  local o = {}
  for k, v in pairs(t) do
    if k ~= drop then o[k] = v end
  end
  return o
end

-- Run text as Lua inside env (default: a new empty table). A precompiled
-- (binary) chunk is refused. Returns true and the chunk's first value, or
-- false and an error string. The chunk never sees the host globals, so it
-- cannot reach io, os, require, loadstring, dofile, load or setfenv unless
-- env hands them over, and no caller here does.
function M.sandbox(text, name, env)
  if type(text) ~= "string" then
    return false, "no text " .. tostring(name)
  end
  if text:byte(1) == 27 then
    return false, "binary chunk rejected " .. tostring(name)
  end
  local fn, err = loadstring(text, name)
  if not fn then
    return false, "parse fail " .. tostring(name) .. ": " .. tostring(err)
  end
  setfenv(fn, env or {})
  local ok, v = pcall(fn)
  if not ok then
    return false, "exec fail " .. tostring(name) .. ": " .. tostring(v)
  end
  return true, v
end

-- A data file that is one "return {...}" (tools/cache/server.lua and
-- recorded.lua, tools/forever_overlay.lua). nil when it is missing or fails;
-- the reason goes to log when one is given.
function M.load_table(path, log)
  local text = read(path)
  if not text then
    if log then log[#log + 1] = "missing " .. path end
    return nil
  end
  local ok, v = M.sandbox(text, path)
  if not ok or type(v) ~= "table" then
    if log then log[#log + 1] = ok and ("no table in " .. path) or v end
    return nil
  end
  return v
end

local questKeys = fallback({
  name = 1, startedBy = 2, finishedBy = 3, requiredLevel = 4, questLevel = 5,
  requiredRaces = 6, requiredClasses = 7, objectivesText = 8, triggerEnd = 9,
  objectives = 10, sourceItemId = 11, preQuestGroup = 12, preQuestSingle = 13,
  childQuests = 14, inGroupWith = 15, exclusiveTo = 16, zoneOrSort = 17,
  requiredSkill = 18, requiredMinRep = 19, requiredMaxRep = 20,
  requiredSourceItems = 21, nextQuestInChain = 22, questFlags = 23,
  specialFlags = 24, parentQuest = 25, reputationReward = 26,
  breadcrumbForQuestId = 27, breadcrumbs = 28, extraObjectives = 29,
  requiredSpell = 30, requiredSpecialization = 31, requiredMaxLevel = 32,
})
local npcKeys = fallback({
  name = 1, minLevelHealth = 2, maxLevelHealth = 3, minLevel = 4, maxLevel = 5,
  rank = 6, spawns = 7, waypoints = 8, zoneID = 9, questStarts = 10,
  questEnds = 11, factionID = 12, friendlyToFaction = 13, subName = 14,
  npcFlags = 15,
})
local objectKeys = fallback({
  name = 1, questStarts = 2, questEnds = 3, spawns = 4, zoneID = 5,
  factionID = 6, waypoints = 7,
})
-- Fallback only; the real order is read from foreverItemDB.lua's header.
local itemKeys = fallback({
  name = 1, npcDrops = 2, objectDrops = 3, itemDrops = 4, startQuest = 5,
  questRewards = 6, flags = 7, foodType = 8, itemLevel = 9, requiredLevel = 10,
  ammoType = 11, class = 12, subClass = 13, vendors = 14, relatedQuests = 15,
})

local classic = { HUMAN = 1, ORC = 2, DWARF = 4, NIGHT_ELF = 8, UNDEAD = 16, TAUREN = 32, GNOME = 64, TROLL = 128 }
local raceKeys = {
  NONE = 0, SKYBORNE_ALLIANCE = 4294967296, SKYBORNE_HORDE = 8589934592,
  ALL_ALLIANCE = 1 + 4 + 8 + 64 + 4294967296, ALL_HORDE = 2 + 16 + 32 + 128 + 8589934592,
}
for k, v in pairs(classic) do
  raceKeys[k] = v
end
local classKeys = {
  NONE = 0, WARRIOR = 1, PALADIN = 2, HUNTER = 4, ROGUE = 8, PRIEST = 16,
  DEATH_KNIGHT = 32, SHAMAN = 64, MAGE = 128, WARLOCK = 256, MONK = 512,
  DRUID = 1024, ALL_CLASSES = 1503,
}
local sortKeys = {
  SPECIALTEMP = -1000, CAMPING = -666, NIGHT_ELF = -676, INVASION = -368,
  LUNAR_FESTIVAL = -366, SEASONAL = -22, SPECIAL = -284, NIGHTMARE_INCURSIONS = -641,
  BLACKSMITHING = -121, LEATHERWORKING = -182, DRUID = -263, PRIEST = -262,
  HUNTER = -261, ROGUE = -162, MAGE = -161, PALADIN = -141, SHAMAN = -82,
  WARRIOR = -81, WARLOCK = -61,
}

-- Parse "NAME = 123" pairs from a text file without running it.
local function parse_enum(text, block)
  local out = {}
  if not text then
    return out
  end
  local body = text
  if block then
    body = text:match(block .. "%s*=%s*(%b{})") or ""
  end
  for name, num in body:gmatch("%[?'?\"?([%a_][%w_]*)'?\"?%]?%s*=%s*(-?%d+)") do
    out[name] = tonumber(num)
  end
  return out
end

-- The "return {...}" literal inside a data/Forever/*DB.lua file.
function M.load_blob(path, log)
  local text = read(path)
  if not text then
    log[#log + 1] = "missing " .. path
    return {}
  end
  if text:byte(1) == 27 then
    log[#log + 1] = "binary chunk rejected " .. path
    return {}
  end
  -- One row per line, "[id] = {...},". Rows are read one at a time because
  -- the quest and NPC blobs as a whole hold more constants than one LuaJIT
  -- chunk may (65536).
  local data, bad = {}, 0
  for line in text:gmatch("[^\n]+") do
    local id, rhs = line:match("^%[(%d+)%]%s*=%s*(.-),?%s*\r?$")
    if id then
      local ok, row = M.sandbox("return " .. rhs, path)
      if ok and type(row) == "table" then
        data[tonumber(id)] = row
      else
        bad = bad + 1
      end
    end
  end
  if bad > 0 then
    log[#log + 1] = string.format("%s: %d rows failed to parse", path, bad)
  end
  return data
end

-- Evaluate a correction provider and return what its :Load() returns.
-- ctx comes from M.context(dir).
function M.load_provider(path, modName, ctx, log)
  local text = read(path)
  if not text then
    log[#log + 1] = "missing " .. path
    return {}
  end
  local modules = {}
  local loader = {}
  function loader.CreateModule(_, name)
    modules[name] = modules[name] or {}
    return modules[name]
  end
  function loader.ImportModule(_, name)
    if name == "QuestieDB" then
      return ctx.QuestieDB
    elseif name == "ZoneDB" then
      return ctx.ZoneDB
    elseif name == "QuestieProfessions" then
      return ctx.Professions
    elseif name == "QuestieCorrections" then
      -- Fixes files flag objective order here (itemObjectiveFirst[id] = true); unused.
      return setmetatable({}, { __index = function(t, k) local v = {} rawset(t, k, v) return v end })
    elseif name == "l10n" then
      return setmetatable({}, { __call = function(_, s) return s end })
    end
    return fallback({})
  end
  local env = {
    -- Questie.ICON_TYPE_* marks objective icons; any name resolves to itself.
    Questie = fallback({}),
    QuestieLoader = loader, pairs = pairs, ipairs = ipairs, next = next,
    type = type, tostring = tostring, tonumber = tonumber, select = select,
    unpack = unpack, math = shallow(math), string = shallow(string, "dump"),
    table = shallow(table),
    bit = { bor = function(a, b) return a + b end },
  }
  local ok, e = M.sandbox(text, path, env)
  if not ok then
    log[#log + 1] = e
    return {}
  end
  local mod = modules[modName]
  if not (mod and type(mod.Load) == "function") then
    log[#log + 1] = "no " .. modName .. ":Load in " .. path
    return {}
  end
  local ok2, data = pcall(mod.Load, mod, ctx.QuestieDB, ctx.ZoneDB)
  if not ok2 or type(data) ~= "table" then
    log[#log + 1] = "Load fail " .. path .. ": " .. tostring(data)
    return {}
  end
  return data
end

local function remove_ids(list, ids)
  if type(list) ~= "table" or type(ids) ~= "table" then
    return list
  end
  local drop = {}
  for _, v in ipairs(ids) do
    drop[v] = true
  end
  local out = {}
  for i = 1, #list do
    local v = list[i]
    local key = type(v) == "table" and v[1] or v
    if not drop[key] then
      out[#out + 1] = v
    end
  end
  return out
end

local function append_ids(list, ids)
  list = type(list) == "table" and list or {}
  local have = {}
  for i = 1, #list do
    have[list[i]] = true
  end
  -- A trace often re-adds an id the delta-base already set; keep one copy.
  for i = 1, #ids do
    if not have[ids[i]] then
      have[ids[i]] = true
      list[#list + 1] = ids[i]
    end
  end
  return list
end

-- A list field is either flat {id, id} or grouped {{creatures}, {objects}, {items}}
-- (startedBy, finishedBy). Grouped operands may hold nil holes: {nil, {42}}.
local function grouped(v)
  if type(v) ~= "table" then
    return false
  end
  for i = 1, 3 do
    if type(v[i]) == "table" then
      return true
    end
  end
  return false
end

-- Apply one Questie correction row: numeric keys set, NAME_add appends,
-- NAME_remove drops ids. keys maps NAME to its numeric index.
local function apply(row, patch, keys)
  row = row or {}
  for k, v in pairs(patch) do
    if type(k) == "number" then
      row[k] = v
    elseif type(k) == "string" then
      local base, op = k:match("^(.+)_(add)$")
      if not base then
        base, op = k:match("^(.+)_(remove)$")
      end
      local idx = base and rawget(keys, base)
      if idx and type(v) == "table" then
        if grouped(v) then
          local cur = type(row[idx]) == "table" and row[idx] or {}
          for i = 1, 3 do
            if type(v[i]) == "table" then
              cur[i] = op == "add" and append_ids(cur[i], v[i]) or remove_ids(cur[i], v[i])
            end
          end
          row[idx] = cur
        elseif op == "add" then
          row[idx] = append_ids(row[idx], v)
        else
          row[idx] = remove_ids(row[idx], v)
        end
      end
    end
  end
  return row
end

local function count(t)
  local n = 0
  for _ in pairs(t) do
    n = n + 1
  end
  return n
end

-- opts.legacyQuestFixes: path to QuestieDB
-- src/corrections/Forever/legacy/classicQuestFixes.lua. When given it runs
-- in its upstream place, after the raw base and before the delta-base.
-- Only tools/build_triggers.lua passes it (for triggerEnd); refresh_forever
-- keeps the legacy fixes out, see the header.
-- db.triggerFrom[id] names the last layer that set a quest's triggerEnd
-- (key 9): "raw" or a file name. db.levelFrom[id] does the same for
-- questLevel (key 5), so a caller can tell a level the traces set from one
-- the delta-base or the authored fixes set.
-- The stubs a correction provider imports through QuestieLoader, built from
-- the download in dir: item key order from foreverItemDB.lua's header, zone
-- ids from zones.lua. Both are parsed as text, neither is run.
function M.context(dir)
  local itemText = read(dir .. "/foreverItemDB.lua")
  local parsedItemKeys = parse_enum(itemText, "QuestieDB%.itemKeys")
  for k, v in pairs(parsedItemKeys) do
    rawset(itemKeys, k, v)
  end
  local zoneIDs = parse_enum(read(dir .. "/zones.lua"))
  local QuestieDB = {
    questKeys = questKeys, npcKeys = npcKeys, objectKeys = objectKeys, itemKeys = itemKeys,
    raceKeys = raceKeys, classKeys = classKeys, sortKeys = sortKeys,
    npcRanks = { NORMAL = 0, ELITE = 1, RAREELITE = 2, WORLDBOSS = 3, RARE = 4 },
    questFlags = fallback({ NONE = 0, STAY_ALIVE = 1, PARTY_ACCEPT = 2, EXPLORATION = 4,
      SHARABLE = 8, EPIC = 32, RAID = 64, DAILY = 4096 }),
    specialFlags = fallback({ NONE = 0, REPEATABLE = 1 }),
    itemClasses = fallback({}), factionIDs = fallback({}),
    -- NPC fixes add service flags (npcFlags.VENDOR + ...); TrueLevel ignores them.
    npcFlags = setmetatable({}, { __index = function() return 0 end }),
  }
  local ctx = {
    QuestieDB = QuestieDB,
    ZoneDB = { zoneIDs = zoneIDs },
    Professions = {
      professionKeys = fallback({ FIRST_AID = 129, BLACKSMITHING = 164, LEATHERWORKING = 165,
        ALCHEMY = 171, HERBALISM = 182, COOKING = 185, MINING = 186, TAILORING = 197,
        ENGINEERING = 202, ENCHANTING = 333, FISHING = 356, SKINNING = 393 }),
      specializationKeys = fallback({}), rankNames = fallback({}),
    },
  }
  return ctx
end

M.questKeys, M.npcKeys, M.objectKeys = questKeys, npcKeys, objectKeys

-- The trace layer's file name, as db.levelFrom records it.
M.TRACES = "foreverQuestTraces.lua"

-- The one rule for a quest level from foreverQuestTraces.lua: the traced
-- level wins when it and the level the earlier layers gave are both above
-- 0 and differ. A 0 is kept: the planner reads 0 as "scales to the
-- player", and a traced level there is only the level of whoever took it.
-- Returns the new level, or nil to keep current. Which quests it runs on is
-- the caller's scope (tools/build_questdb.lua, tools/refresh_forever.lua).
function M.trace_level(current, traced)
  current, traced = tonumber(current) or 0, tonumber(traced) or 0
  if traced > 0 and current > 0 and traced ~= current then
    return traced
  end
  return nil
end

function M.load(dir, opts)
  opts = opts or {}
  local log = {}
  local ctx = M.context(dir)
  local db = {
    quests = M.load_blob(dir .. "/foreverQuestDB.lua", log),
    npcs = M.load_blob(dir .. "/foreverNpcDB.lua", log),
    objects = M.load_blob(dir .. "/foreverObjectDB.lua", log),
    items = M.load_blob(dir .. "/foreverItemDB.lua", log),
  }
  for _, kind in ipairs({ "quests", "npcs", "objects", "items" }) do
    log[#log + 1] = string.format("raw %s %d", kind, count(db[kind]))
  end

  -- { table, keys, file, module } in upstream static order.
  local layers = {
    { "quests", questKeys, "foreverBaseQuest.lua", "ForeverBaseQuest" },
    { "npcs", npcKeys, "foreverBaseNpc.lua", "ForeverBaseNpc" },
    { "objects", objectKeys, "foreverBaseObject.lua", "ForeverBaseObject" },
    { "items", itemKeys, "foreverBaseItem.lua", "ForeverBaseItem" },
    { "quests", questKeys, "foreverQuestTraces.lua", "ForeverQuestTraces" },
    { "quests", questKeys, "foreverQuestRelationTraces.lua", "ForeverQuestRelationTraces" },
    { "npcs", npcKeys, "foreverNpcTraces.lua", "ForeverNpcTraces" },
    { "objects", objectKeys, "foreverObjectTraces.lua", "ForeverObjectTraces" },
    { "items", itemKeys, "foreverItemTraces.lua", "ForeverItemTraces" },
    { "quests", questKeys, "foreverQuestFixes.lua", "ForeverQuestFixes" },
    { "npcs", npcKeys, "foreverNPCFixes.lua", "ForeverNpcFixes" },
    { "objects", objectKeys, "foreverObjectFixes.lua", "ForeverObjectFixes" },
    { "items", itemKeys, "foreverItemFixes.lua", "ForeverItemFixes" },
  }
  if opts.legacyQuestFixes then
    -- The legacy fixes negate rank values (-rankKeys.ARTISAN); TrueLevel
    -- reads no rank field, so every rank resolves to 0.
    ctx.Professions.rankNames = setmetatable({}, { __index = function() return 0 end })
    table.insert(layers, 1, { "quests", questKeys, "classicQuestFixes.lua", "QuestieQuestFixes",
      opts.legacyQuestFixes })
  end
  db.triggerFrom = {}
  db.levelFrom = {}
  for id, row in pairs(db.quests) do
    if row[questKeys.triggerEnd] ~= nil then
      db.triggerFrom[id] = "raw"
    end
    if row[questKeys.questLevel] ~= nil then
      db.levelFrom[id] = "raw"
    end
  end
  for _, L in ipairs(layers) do
    local kind, keys, file, mod = L[1], L[2], L[3], L[4]
    local patches = M.load_provider(L[5] or (dir .. "/" .. file), mod, ctx, log)
    local n = 0
    for id, patch in pairs(patches) do
      if type(id) == "number" and type(patch) == "table" then
        db[kind][id] = apply(db[kind][id], patch, keys)
        n = n + 1
        if kind == "quests" and patch[questKeys.triggerEnd] ~= nil then
          db.triggerFrom[id] = file
        end
        if kind == "quests" and patch[questKeys.questLevel] ~= nil then
          db.levelFrom[id] = file
        end
      end
    end
    log[#log + 1] = string.format("%s %s rows %d", file, kind, n)
  end
  db.log = log
  return db
end

return M
