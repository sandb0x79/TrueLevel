-- 0.17.4 quest log cleanup: Core/Cleanup.lua verdicts, the log-full hint,
-- Compat.abandonQuest and the UI/Cleanup.lua confirm-then-abandon flow.
local H = arg.harness
local ns = TrueLevel
local root = TrueLevelRoot or "."
local C = ns.Cleanup

local ELWYNN, WESTFALL, WETLANDS, ARATHI, FERALAS = 1429, 1436, 1437, 1417, 1444
local GARRICK = 6 -- Bounty on Garrick Padfoot, Elwynn, level 5, item objective
local ECHO = 15 -- Investigate Echo Ridge, Elwynn, level 3, leads to 21
local SKIRMISH = 21 -- Skirmish at Echo Ridge, the follow-up
local REPORT = 54 -- Report to Goldshire, Marshal McBride hands you a letter
local DEED = 184 -- Furlbrow's Deed, Westfall, level 9, started by a dropped item
local TOME = 1598 -- The Stolen Tome, warlock class quest
local FURY = 378 -- The Fury Runs Deep, Wetlands dungeon quest, level 27
local MARK = 2821 -- The Mark of Quality, Feralas, level 46
local SUPPLIES = 976 -- Supplies to Auberdine, Ashenvale, level 24
local NODATA = 999999

local function withSettings(fn)
  local prevAccount, prevNs = TrueLevelAccountDB, ns.accountDB
  local prevChar, prevCharNs = TrueLevelCharDB, ns.charDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  TrueLevelCharDB = ns.Progress.defaultsChar()
  ns.charDB = TrueLevelCharDB
  local ok, err = pcall(fn)
  TrueLevelAccountDB, ns.accountDB = prevAccount, prevNs
  TrueLevelCharDB, ns.charDB = prevChar, prevCharNs
  if not ok then
    error(err, 0)
  end
end

local function open(have)
  return { complete = false, objectives = { { finished = false, numFulfilled = have or 0, numRequired = 1 } } }
end

local function world(level, mapID, onQuest)
  return ns.Snapshot.fromTest({
    level = level, faction = "Alliance", race = "Human", class = "WARRIOR",
    mapID = mapID, onQuest = onQuest,
  })
end

local function verdict(id, w, result, guide)
  return C.verdict(id, w, result or {}, guide)
end

H.describe("0.17.4 cleanup: reasons in plain words with numbers", function()
  H.it("a gray quest names its XP", function()
    withSettings(function()
      local w = world(20, WESTFALL, { [GARRICK] = open() })
      local r, kind = verdict(GARRICK, w)
      local step = ns.QuestDB.makeStep("complete", GARRICK, w)
      local xp = math.floor(ns.Planner.estimatedXP(step, w) + 0.5)
      H.eq(r, "Gray: " .. xp .. " XP")
      H.eq(r, "Gray: 8 XP")
      H.eq(kind, "gray")
    end)
  end)

  H.it("a dungeon quest the plan skips names its level", function()
    withSettings(function()
      local r = verdict(FURY, world(25, WETLANDS, { [FURY] = open() }))
      H.eq(r, "Dungeon quest (level 27): the plan skips it")
    end)
  end)

  H.it("negative control: Complete everything uses dungeon quests, so none is flagged", function()
    withSettings(function()
      ns.Settings.set("efficiencyMode", "complete")
      H.isNil(verdict(FURY, world(25, WETLANDS, { [FURY] = open() })))
    end)
  end)

  H.it("another continent later on the route names the level", function()
    withSettings(function()
      local r, kind = verdict(MARK, world(30, ARATHI, { [MARK] = open() }))
      H.eq(r, "Kalimdor: not on route until level 40")
      H.eq(kind, "continent")
    end)
  end)

  H.it("another continent behind you on the route is not on route", function()
    withSettings(function()
      H.eq(verdict(SUPPLIES, world(30, ARATHI, { [SUPPLIES] = open() })), "Kalimdor: not on route")
    end)
  end)

  H.it("negative control: a zone the route reaches within 3 levels is kept", function()
    withSettings(function()
      H.isNil(verdict(MARK, world(38, ARATHI, { [MARK] = open() })))
    end)
  end)

  H.it("negative control: the plan heading to that continent keeps the quest", function()
    withSettings(function()
      local res = { current = { kind = "goto", where = { mapID = FERALAS } } }
      H.isNil(verdict(SUPPLIES, world(30, ARATHI, { [SUPPLIES] = open() }), res))
    end)
  end)

  H.it("a quest with no DB row and no guide step says no data", function()
    withSettings(function()
      H.eq(verdict(NODATA, world(20, WESTFALL, { [NODATA] = open() })), "No TrueLevel data, check it yourself")
    end)
  end)
end)

H.describe("0.17.4 cleanup: never flagged", function()
  H.it("a class quest, even gray", function()
    withSettings(function()
      local r, why = verdict(TOME, world(20, WESTFALL, { [TOME] = open() }))
      H.isNil(r)
      H.eq(why, "class quest")
    end)
  end)

  H.it("a quest started by an item", function()
    withSettings(function()
      local r, why = verdict(DEED, world(20, WESTFALL, { [DEED] = open() }))
      H.isNil(r)
      H.eq(why, "started by an item")
    end)
  end)

  -- 0.17.40: the giver hands the letter again, so it does not keep the quest.
  H.it("not a quest whose giver hands you its item", function()
    withSettings(function()
      local _, why = verdict(REPORT, world(20, WESTFALL, { [REPORT] = open() }))
      H.neq(why, "started by an item")
    end)
  end)

  H.it("a quest whose objective items are already collecting", function()
    withSettings(function()
      local r, why = verdict(GARRICK, world(20, WESTFALL, { [GARRICK] = open(1) }))
      H.isNil(r)
      H.eq(why, "objective items collected")
    end)
  end)

  H.it("objective progress of any type counts, whatever the type field says", function()
    withSettings(function()
      local entry = { complete = false, objectives = { { type = "monster", numFulfilled = 2, numRequired = 5 } } }
      local r, why = verdict(GARRICK, world(20, WESTFALL, { [GARRICK] = entry }))
      H.isNil(r)
      H.eq(why, "objective items collected")
    end)
  end)

  H.it("no objectives from the client but the DB lists objective items: unsure, kept", function()
    withSettings(function()
      for _, objs in ipairs({ false, {} }) do
        local entry = { complete = false, objectives = objs or nil }
        local r, why = verdict(GARRICK, world(20, WESTFALL, { [GARRICK] = entry }))
        H.isNil(r)
        H.eq(why, "objective items collected")
      end
    end)
  end)

  H.it("a no-data quest with objective progress is not flagged", function()
    withSettings(function()
      local r = verdict(NODATA, world(20, WESTFALL, { [NODATA] = open(1) }))
      H.isNil(r)
    end)
  end)

  H.it("no-data rows sort after every other row", function()
    withSettings(function()
      local w = world(20, WESTFALL, { [NODATA] = open(), [GARRICK] = open() })
      local list = C.scan(w, {}, nil, { titleOf = function(id)
        return id == NODATA and "AAA no data" or "ZZZ gray"
      end })
      H.eq(#list, 2)
      H.eq(list[1].questID, GARRICK)
      H.eq(list[2].questID, NODATA)
      H.eq(list[2].kind, "nodata")
    end)
  end)

  H.it("an early chain step whose follow-up the guide uses", function()
    withSettings(function()
      local guide = { steps = { { id = "s21", kind = "accept", quest = SKIRMISH } } }
      local r, why = verdict(ECHO, world(20, WESTFALL, { [ECHO] = open() }), {}, guide)
      H.isNil(r)
      H.eq(why, "chain continues")
    end)
  end)

  H.it("negative control: the same chain step with no later use is flagged gray", function()
    withSettings(function()
      local guide = { steps = { { id = "other", kind = "accept", quest = GARRICK } } }
      local r = verdict(ECHO, world(20, WESTFALL, { [ECHO] = open() }), {}, guide)
      H.isTrue(r ~= nil and r:find("^Gray: %d+ XP$") ~= nil, tostring(r))
    end)
  end)

  H.it("a quest complete and ready to turn in", function()
    withSettings(function()
      local r, why = verdict(GARRICK, world(20, WESTFALL, { [GARRICK] = { complete = true, objectives = {} } }))
      H.isNil(r)
      H.eq(why, "ready to turn in")
    end)
  end)

  H.it("the quest the plan shows now", function()
    withSettings(function()
      local res = { current = { kind = "complete", quest = GARRICK } }
      local r, why = verdict(GARRICK, world(20, WESTFALL, { [GARRICK] = open() }), res)
      H.isNil(r)
      H.eq(why, "shown now")
    end)
  end)
end)

H.describe("0.17.4 cleanup: scan", function()
  H.it("lists flagged quests with titles, gray first", function()
    withSettings(function()
      local w = world(30, ARATHI, { [SUPPLIES] = open(), [GARRICK] = open(), [TOME] = open() })
      local list = C.scan(w, {}, nil, { titleOf = function(id)
        return id == GARRICK and "Live Garrick" or nil
      end })
      H.eq(#list, 2)
      H.eq(list[1].questID, GARRICK)
      H.eq(list[1].title, "Live Garrick")
      H.isTrue(list[1].reason:find("^Gray: %d+ XP$") ~= nil, list[1].reason)
      H.eq(list[2].questID, SUPPLIES)
      H.eq(list[2].title, "Supplies to Auberdine")
      H.eq(list[2].reason, "Kalimdor: not on route")
    end)
  end)

  H.it("is empty when the plan uses every quest in the log", function()
    withSettings(function()
      local w = world(20, WESTFALL, {
        [GARRICK] = { complete = true, objectives = {} },
        [TOME] = open(),
        [DEED] = open(),
      })
      H.eq(#C.scan(w, {}, nil), 0)
      H.eq(#C.scan(world(20, WESTFALL, {}), {}, nil), 0)
      H.eq(#C.scan(nil, nil, nil), 0)
    end)
  end)
end)

H.describe("0.17.4 cleanup: log-full hint", function()
  local function pickups(n)
    local list = {}
    for i = 1, n do
      list[i] = { kind = "accept", quest = 100 + i, id = "p" .. i }
    end
    return { pickups = list }
  end

  H.it("two or more free slots: no hint", function()
    H.isNil(C.logFullHint(18, 20, pickups(5)))
  end)

  H.it("one free slot: hint only when more than one pickup is planned", function()
    H.isNil(C.logFullHint(19, 20, pickups(1)))
    H.eq(C.logFullHint(19, 20, pickups(2)), "Quest log full: /tl cleanup")
  end)

  H.it("at the cap: hint when any pickup is planned, counting current and Next", function()
    H.eq(C.logFullHint(20, 20, pickups(1)), "Quest log full: /tl cleanup")
    H.eq(C.logFullHint(20, 20, { current = { kind = "accept", quest = 7 } }), "Quest log full: /tl cleanup")
    H.isNil(C.logFullHint(20, 20, { current = { kind = "complete", quest = 7 } }))
    H.isNil(C.logFullHint(20, 20, pickups(0)))
  end)

  H.it("the same quest in current and the pickup list counts once", function()
    local res = { current = { kind = "accept", quest = 101 }, pickups = { { kind = "accept", quest = 101 } } }
    H.isNil(C.logFullHint(19, 20, res))
  end)

  H.it("unknown count or cap: no hint", function()
    H.isNil(C.logFullHint(nil, 20, pickups(3)))
    H.isNil(C.logFullHint(20, nil, pickups(3)))
  end)

  H.it("the window shows the hint as one reminder line", function()
    local text = ns.Display.reminderLines({ logFull = "Quest log full: /tl cleanup" })
    H.eq(text, "Quest log full: /tl cleanup")
    H.isNil(ns.Display.reminderLines({}))
  end)
end)

-- Swap globals for one test and always restore them. NIL removes one.
local NIL = {}
local function with(overrides, fn)
  local saved = {}
  for k, v in pairs(overrides) do
    saved[k] = { v = _G[k] }
    if v == NIL then
      _G[k] = nil
    else
      _G[k] = v
    end
  end
  local ok, err = pcall(fn)
  for k, s in pairs(saved) do
    _G[k] = s.v
  end
  if not ok then
    error(err, 0)
  end
end

H.describe("0.17.4 Compat: log cap and abandon", function()
  H.it("the cap comes from C_QuestLog, then MAX_QUESTLOG_QUESTS", function()
    with({ C_QuestLog = { GetMaxNumQuestsCanAccept = function() return 25 end }, MAX_QUESTLOG_QUESTS = 20 }, function()
      H.eq(ns.Compat.questLogCap(), 25)
    end)
    with({ C_QuestLog = {}, MAX_QUESTLOG_QUESTS = 20 }, function()
      H.eq(ns.Compat.questLogCap(), 20)
    end)
    with({ C_QuestLog = NIL, MAX_QUESTLOG_QUESTS = NIL }, function()
      H.isNil(ns.Compat.questLogCap())
    end)
  end)

  H.it("Mainline path: select the quest, set abandon, abandon, in that order", function()
    local calls = {}
    local api = {
      IsOnQuest = function() return true end,
      SetSelectedQuest = function(id) calls[#calls + 1] = "select " .. id end,
      SetAbandonQuest = function() calls[#calls + 1] = "set" end,
      AbandonQuest = function() calls[#calls + 1] = "abandon" end,
    }
    with({ C_QuestLog = api }, function()
      H.isTrue(ns.Compat.abandonQuest(GARRICK))
    end)
    H.eq(table.concat(calls, ","), "select 6,set,abandon")
  end)

  H.it("classic path: the log index, then the classic globals", function()
    local calls = {}
    with({
      C_QuestLog = NIL,
      GetQuestLogIndexByID = function() return 4 end,
      SelectQuestLogEntry = function(i) calls[#calls + 1] = "select " .. i end,
      SetAbandonQuest = function() calls[#calls + 1] = "set" end,
      AbandonQuest = function() calls[#calls + 1] = "abandon" end,
    }, function()
      H.isTrue(ns.Compat.abandonQuest(GARRICK))
    end)
    H.eq(table.concat(calls, ","), "select 4,set,abandon")
  end)

  H.it("negative control: a quest no longer in the log is never abandoned", function()
    local calls = 0
    local api = {
      IsOnQuest = function() return false end,
      SetSelectedQuest = function() calls = calls + 1 end,
      SetAbandonQuest = function() calls = calls + 1 end,
      AbandonQuest = function() calls = calls + 1 end,
    }
    with({ C_QuestLog = api }, function()
      H.isFalse(ns.Compat.abandonQuest(GARRICK))
    end)
    H.eq(calls, 0)
  end)

  H.it("negative control: in combat lockdown nothing is abandoned", function()
    local calls = 0
    local api = {
      IsOnQuest = function() return true end,
      SetSelectedQuest = function() calls = calls + 1 end,
      SetAbandonQuest = function() calls = calls + 1 end,
      AbandonQuest = function() calls = calls + 1 end,
    }
    with({ C_QuestLog = api, InCombatLockdown = function() return true end }, function()
      H.isFalse(ns.Compat.abandonQuest(GARRICK))
    end)
    H.eq(calls, 0)
  end)

  H.it("no abandon call on the client: false, nothing called", function()
    with({ C_QuestLog = {}, SelectQuestLogEntry = NIL, SetAbandonQuest = NIL, AbandonQuest = NIL }, function()
      H.isFalse(ns.Compat.abandonQuest(GARRICK))
    end)
  end)
end)

H.describe("0.17.4 Log cleanup panel: confirm, then abandon", function()
  local function withPanel(fn)
    local savedUI, savedAbandon, savedPrint = ns.CleanupUI, ns.Compat.abandonQuest, ns.print
    local savedLockdown = ns.Compat.inCombatLockdown
    with({ CreateFrame = NIL }, function()
      assert(loadfile(root .. "/UI/Cleanup.lua"))()
      local calls = {}
      ns.Compat.abandonQuest = function(id)
        calls[#calls + 1] = id
        return true
      end
      ns.Compat.inCombatLockdown = function() return false end
      ns.print = function() end
      -- The live scan: Garrick is flagged unless a test empties this list.
      calls.live = { { questID = GARRICK, title = "Bounty on Garrick Padfoot" } }
      calls.realEntries = ns.CleanupUI.entries
      ns.CleanupUI.entries = function() return calls.live end
      local ok, err = pcall(fn, ns.CleanupUI, calls)
      ns.CleanupUI, ns.Compat.abandonQuest, ns.print = savedUI, savedAbandon, savedPrint
      ns.Compat.inCombatLockdown = savedLockdown
      if not ok then
        error(err, 0)
      end
    end)
  end

  local entry = { questID = GARRICK, title = "Bounty on Garrick Padfoot" }

  H.it("Abandon only asks; Yes abandons once", function()
    withPanel(function(UI, calls)
      H.isTrue(UI:requestAbandon(entry))
      H.eq(#calls, 0, "the Abandon click never abandons")
      H.isTrue(UI:confirmYes())
      H.eq(#calls, 1)
      H.eq(calls[1], GARRICK)
      H.isFalse(UI:confirmYes(), "a second Yes has nothing to abandon")
      H.eq(#calls, 1)
    end)
  end)

  H.it("negative control: Yes without an Abandon click abandons nothing", function()
    withPanel(function(UI, calls)
      H.isFalse(UI:confirmYes())
      H.eq(#calls, 0)
    end)
  end)

  H.it("No clears the request", function()
    withPanel(function(UI, calls)
      UI:requestAbandon(entry)
      UI:confirmNo()
      H.isFalse(UI:confirmYes())
      H.eq(#calls, 0)
    end)
  end)

  H.it("the confirm text names the quest and the loss", function()
    withPanel(function(UI)
      H.eq(UI.confirmText("Bounty on Garrick Padfoot"),
        "Abandon Bounty on Garrick Padfoot? Progress and quest items are lost.")
    end)
  end)

  H.it("in combat: Abandon does not ask and Yes does not abandon", function()
    withPanel(function(UI, calls)
      UI:requestAbandon(entry)
      UI:onCombat(true)
      H.isFalse(UI:confirmYes())
      H.eq(#calls, 0, "no abandon in combat")
      H.isFalse(UI:requestAbandon(entry))
      UI:onCombat(false)
      H.isTrue(UI:confirmYes(), "the request made before the fight still stands")
      H.eq(#calls, 1)
    end)
  end)

  local function fake()
    return setmetatable({}, { __index = function(_, k)
      return function()
        if k == "CreateFontString" then
          return fake()
        end
      end
    end })
  end

  H.it("negative control: the quest left the plan list between Abandon and Yes, Yes keeps it", function()
    withPanel(function(UI, calls)
      UI:requestAbandon(entry)
      calls.live = {}
      H.isFalse(UI:confirmYes())
      H.eq(#calls, 0, "no abandon of a quest that is no longer flagged")
      H.isNil(UI.pending)
    end)
  end)

  H.it("refresh drops a pending entry that left the list and hides the confirm", function()
    withPanel(function(UI, calls)
      with({ CreateFrame = function() return fake() end }, function()
        local savedResult = ns.lastResult
        UI:requestAbandon(entry)
        H.eq(UI.pending, entry)
        ns.lastResult = {}
        calls.live = {}
        UI:refresh()
        ns.lastResult = savedResult
        H.isNil(UI.pending)
        H.isFalse(UI:confirmYes())
        H.eq(#calls, 0)
      end)
    end)
  end)

  H.it("two refreshes with the same lastResult run the scan once", function()
    withPanel(function(UI, calls)
      with({ CreateFrame = function() return fake() end }, function()
        local savedResult, savedScan = ns.lastResult, ns.Cleanup.scan
        local scans = 0
        ns.Cleanup.scan = function()
          scans = scans + 1
          return {}
        end
        UI.entries = calls.realEntries
        ns.lastResult = {}
        UI:refresh()
        UI:refresh()
        H.eq(scans, 1)
        ns.lastResult = {}
        UI:refresh()
        ns.Cleanup.scan, ns.lastResult = savedScan, savedResult
        H.eq(scans, 2, "a new lastResult scans again")
      end)
    end)
  end)

  H.it("in combat lockdown without the event flag: still no abandon", function()
    withPanel(function(UI, calls)
      UI:requestAbandon(entry)
      ns.Compat.inCombatLockdown = function() return true end
      H.isFalse(UI:confirmYes())
      H.eq(#calls, 0)
    end)
  end)
end)

-- Close the class: abandoning stays behind the panel's own Yes, and no
-- file writes a popup table or a global.
local function readFile(rel)
  local f = assert(io.open(root .. "/" .. rel, "rb"))
  local s = f:read("*a")
  f:close()
  return s
end

local function stripComments(src)
  src = src:gsub("%-%-%[(=*)%[.-%]%1%]", "")
  src = src:gsub("%-%-[^\n]*", "")
  return src
end

local function abandonCallers(files)
  local out = {}
  for rel, src in pairs(files) do
    local text = stripComments(src)
    local _, n = text:gsub("abandonQuest%s*%(", "")
    if rel ~= "Core/Compat.lua" and n > 0 then
      out[#out + 1] = rel .. ":" .. n
    end
  end
  table.sort(out)
  return out
end

local function tocFiles()
  local list = {}
  for line in io.lines(root .. "/TrueLevel.toc") do
    line = line:gsub("\r", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if line ~= "" and not line:find("^#") then
      list[#list + 1] = (line:gsub("\\", "/"))
    end
  end
  return list
end

H.describe("0.17.4 guard: abandon only from the cleanup panel", function()
  H.it("Compat.abandonQuest is called from UI/Cleanup.lua only, once", function()
    local files = {}
    local list = tocFiles()
    for i = 1, #list do
      files[list[i]] = readFile(list[i])
    end
    H.eq(table.concat(abandonCallers(files), ";"), "UI/Cleanup.lua:1")
  end)

  H.it("negative control: the scanner sees a call in another file", function()
    local got = abandonCallers({
      ["UI/Cleanup.lua"] = "ns.Compat.abandonQuest(id)",
      ["Core/Automate.lua"] = "-- abandonQuest(x) in a comment\nns.Compat.abandonQuest(q)",
    })
    H.eq(table.concat(got, ";"), "Core/Automate.lua:1;UI/Cleanup.lua:1")
  end)

  H.it("UI/Cleanup.lua writes no popup table, no _G and no C_ table", function()
    local src = stripComments(readFile("UI/Cleanup.lua"))
    H.isNil(src:find("StaticPopup", 1, true))
    H.isNil(src:find("_G", 1, true))
    H.isNil(src:find("C_[%w_]+%.[%w_]+%s*=[^=]"))
    H.isNil(src:find("UISpecialFrames", 1, true))
  end)
end)
