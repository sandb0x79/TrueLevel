--[[
  Build DB/Events.lua: which quests belong to a world event (0.17.39).

  Source: an installed Questie (Forever build), read as text, never run:
    Database/Corrections/Holidays/quests/*.lua   tinsert(eventQuests, {"Event", id, "d/m", "d/m", ...})
    Database/Corrections/QuestieQuestBlacklist.lua   QuestieQuestBlacklist.InvasionQuests = { [id] = true, ... }
  QuestieQuestBlacklist.AQWarEffortQuests = { ... }   (0.17.51, ns._QD.WE)
  QuestieQuestBlacklist:Load()'s questsToBlacklist = { ... }   (0.17.59, ns._QD.HID)
  The invasion list becomes the "Scourge Invasion" event. Only quest IDs
  that DB/Quest.lua holds are written. Questie's per-expansion hide flags
  are ignored on purpose: an event quest outside its event is hidden either
  way, so keeping every listed ID is the safe direction.

  Usage (from the addon root):
    luajit tools/build_events.lua --questie "<AddOns>/Questie" --out DB
]]

local args = {}
for i = 1, #arg, 2 do
  args[(arg[i] or ""):gsub("^%-%-", "")] = arg[i + 1]
end
local SRC = assert(args.questie, "--questie <Questie folder> required")
local OUT = args.out or "DB"

local function read(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local s = f:read("*a")
  f:close()
  return s
end

-- Quest IDs the addon's DB holds.
TrueLevel = {}
dofile(OUT .. "/Quest.lua")
local known = TrueLevel._QD.Q

local FILES = {
  "Brewfest", "ChildrensWeek", "DarkmoonFaire", "DayOfTheDead", "HallowsEnd",
  "HarvestFestival", "LoveIsInTheAir", "LunarFestival", "Midsummer",
  "Noblegarden", "PilgrimsBounty", "WinterVeil",
}

local rows, count, skipped = {}, 0, 0
local function add(id, event, from, to)
  if not known[id] then
    skipped = skipped + 1
    return
  end
  if not rows[id] then
    count = count + 1
  end
  rows[id] = { event, from, to }
end

for _, name in ipairs(FILES) do
  local text = assert(read(SRC .. "/Database/Corrections/Holidays/quests/" .. name .. ".lua"), name)
  for event, id, rest in text:gmatch('tinsert%(eventQuests,%s*{%s*"([^"]+)",%s*(%d+)(.-)}%)') do
    local from, to = rest:match('^%s*,%s*"(%d+/%d+)"%s*,%s*"(%d+/%d+)"')
    add(tonumber(id), event, from, to)
  end
end

local black = assert(read(SRC .. "/Database/Corrections/QuestieQuestBlacklist.lua"))
local block = assert(black:match("QuestieQuestBlacklist%.InvasionQuests%s*=%s*(%b{})"), "InvasionQuests")
for id in block:gmatch("%[(%d+)%]%s*=%s*true") do
  add(tonumber(id), "Scourge Invasion")
end

-- 0.17.51: the Ahn'Qiraj War Effort quests (supply collections and the
-- Commendation Signet turn-ins) are not a dated event, so they go in their
-- own set, ns._QD.WE, read by QuestDB.isWarEffort.
local warBlock = assert(black:match("QuestieQuestBlacklist%.AQWarEffortQuests%s*=%s*(%b{})"), "AQWarEffortQuests")
local war, warCount = {}, 0
for id in warBlock:gmatch("%[(%d+)%]%s*=%s*true") do
  id = tonumber(id)
  if known[id] and not war[id] then
    war[id] = true
    warCount = warCount + 1
  end
end
local warIds = {}
for id in pairs(war) do
  warIds[#warIds + 1] = id
end
table.sort(warIds)

-- 0.17.59: the quests Questie's own blacklist hides on Forever (Season of
-- Discovery rows such as Dragonslayer's Helm 78132, Cataclysm-era rows,
-- duplicates and "not in the game" rows) go in ns._QD.HID, read by
-- QuestDB.isQuestieHidden. Each value in QuestieQuestBlacklist:Load()'s
-- table is a Lua expression (true, not Questie.IsSoD, Expansions.Current >=
-- Expansions.Cata or Questie.IsForever, ...). The whole table constructor is
-- evaluated in a small sandbox that answers as the Forever client does; any
-- name the sandbox does not know raises an error, so a new kind of
-- expression stops the build instead of being guessed at. A value of
-- HIDE_ON_MAP (a string) only hides a map icon, so the quest stays visible.
-- Load()'s later steps (Forever content phases, invasions) are not read here.
local HIDE_ON_MAP = "HIDE_ON_MAP"
local function strict(name, t)
  return setmetatable(t, {
    __index = function(_, k)
      error(name .. "." .. tostring(k) .. " is not known to tools/build_events.lua; add it to the Forever sandbox", 0)
    end,
  })
end
-- Questie's Modules/Expansions.lua: Forever (WOW_PROJECT_CAMELOT) maps to Era.
local EXPANSIONS = strict("Expansions", { Era = 1, Tbc = 2, Wotlk = 3, Cata = 4, MoP = 5, Current = 1 })
-- Questie's Modules/VersionCheck.lua flags as the Forever client sets them.
-- IsClassic is WOW_PROJECT_ID == WOW_PROJECT_CLASSIC, so false on Forever.
-- IsChinaRegion is a realm-region check; TrueLevel plays non-China realms.
local QUESTIE = strict("Questie", {
  IsForever = true, IsClassic = false, IsEra = false, IsSoD = false, IsSoM = false,
  IsTBC = false, IsWotlk = false, IsCata = false, IsMoP = false, IsTitanReforged = false,
  IsAnniversaryEra = false, IsAnniversaryTBC = false, IsAnniversaryHardcore = false,
  IsChinaRegion = false,
})
local CONTENT_PHASES = strict("ContentPhases", {
  activePhases = strict("ContentPhases.activePhases", { SoM = 5, SoD = 7, Anniversary = 6, MoP = 5, TBC = 4, Forever = 2 }),
})
black = black:gsub("\r\n", "\n")
local loadFn = assert(black:match("function QuestieQuestBlacklist:Load%(%)(.-)\nend\n"), "QuestieQuestBlacklist:Load()")
local loadBlock = assert(loadFn:match("local questsToBlacklist%s*=%s*(%b{})"), "Load() questsToBlacklist table")
local chunk = assert(loadstring("return " .. loadBlock, "=QuestieQuestBlacklist:Load()"))
setfenv(chunk, strict("_G", {
  Expansions = EXPANSIONS, Questie = QUESTIE, ContentPhases = CONTENT_PHASES, HIDE_ON_MAP = HIDE_ON_MAP,
}))
local okLoad, loadTable = pcall(chunk)
if not okLoad then
  error("QuestieQuestBlacklist:Load() table: " .. tostring(loadTable), 0)
end
local hidden, hiddenCount, listed = {}, 0, 0
for id, value in pairs(loadTable) do
  listed = listed + 1
  assert(type(id) == "number", "Load() key is not a quest ID: " .. tostring(id))
  assert(type(value) == "boolean" or value == HIDE_ON_MAP,
    "Load() [" .. id .. "] evaluated to " .. tostring(value) .. ", not true, false or HIDE_ON_MAP")
  if value == true and known[id] then
    hidden[id] = true
    hiddenCount = hiddenCount + 1
  end
end
local hiddenIds = {}
for id in pairs(hidden) do
  hiddenIds[#hiddenIds + 1] = id
end
table.sort(hiddenIds)

local ids = {}
for id in pairs(rows) do
  ids[#ids + 1] = id
end
table.sort(ids)

local version = (read(SRC .. "/Questie_Forever.toc") or ""):match("## Version:%s*([%w%.]+)") or "?"
local out = {
  "-- Generated by tools/build_events.lua from Questie " .. version .. " (Forever)",
  "-- Holidays/quests/*.lua and QuestieQuestBlacklist.InvasionQuests. Do not edit by hand.",
  "-- [questID] = { event, fromDay/Month, toDay/Month }; the dates narrow a quest",
  "-- inside its event (Winter Veil gifts open on 25/12).",
  "local ns=TrueLevel",
  "ns._QD=ns._QD or {}",
  "local E={}",
  "ns._QD.EV=E",
}
for _, id in ipairs(ids) do
  local r = rows[id]
  local s = string.format('E[%d]={"%s"', id, r[1])
  if r[2] then
    s = s .. string.format(',"%s","%s"', r[2], r[3])
  end
  out[#out + 1] = s .. "}"
end
out[#out + 1] = "-- QuestieQuestBlacklist.AQWarEffortQuests: [questID] = true (QuestDB.isWarEffort)."
out[#out + 1] = "local W={}"
out[#out + 1] = "ns._QD.WE=W"
for _, id in ipairs(warIds) do
  out[#out + 1] = string.format("W[%d]=true", id)
end
out[#out + 1] = "-- QuestieQuestBlacklist:Load() entries that are true on Forever (QuestDB.isQuestieHidden)."
out[#out + 1] = "local HID={}"
out[#out + 1] = "ns._QD.HID=HID"
for _, id in ipairs(hiddenIds) do
  out[#out + 1] = string.format("HID[%d]=true", id)
end
local f = assert(io.open(OUT .. "/Events.lua", "wb"))
f:write(table.concat(out, "\n"), "\n")
f:close()
print(string.format("Events.lua: %d event quests (%d listed IDs not in Quest.lua), %d war effort quests", count, skipped, warCount))
print(string.format("Events.lua: %d Questie-hidden quests (of %d Load() entries)", hiddenCount, listed))
