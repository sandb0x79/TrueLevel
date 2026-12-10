-- 0.17.36 profile export and import (Core/Profile.lua): drives the real
-- collect / encode / decode / apply / import functions.
local H = arg.harness
local ns = TrueLevel
local P = ns.Profile

local function sign(body)
  return P.PREFIX .. body .. "*" .. P.checksum(body)
end

local function count(t)
  local n = 0
  for _ in pairs(t or {}) do
    n = n + 1
  end
  return n
end

local function copy(t)
  local out = {}
  for k, v in pairs(t) do
    out[k] = type(v) == "table" and copy(v) or v
  end
  return out
end

local function sameTable(a, b, path)
  path = path or "t"
  for k, v in pairs(a) do
    if type(v) == "table" and type(b[k]) == "table" then
      local ok, where = sameTable(v, b[k], path .. "." .. tostring(k))
      if not ok then
        return false, where
      end
    elseif b[k] ~= v then
      return false, path .. "." .. tostring(k)
    end
  end
  for k in pairs(b) do
    if a[k] == nil then
      return false, path .. "." .. tostring(k)
    end
  end
  return true
end

local function liveState()
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  TrueLevelCharDB = ns.Progress.defaultsChar()
  ns.accountDB = TrueLevelAccountDB
  ns.charDB = TrueLevelCharDB
end

-- A source PC with changed settings, skips in two guides and one mark.
local function sourceTables()
  local acc = ns.Progress.defaultsAccount()
  acc.settings.scale = 1.15
  acc.settings.showArrow = false
  acc.settings.efficiencyMode = "maxxp"
  acc.settings.overLevel = 4
  acc.settings.point = { "CENTER", "CENTER", 12, 34 }
  local char = ns.Progress.defaultsChar()
  char.guides = {
    ["db-alliance"] = { skippedQuests = { [33] = true, [98321] = true } },
    ["alliance-human-1-10"] = { skippedQuests = { [7] = true } },
  }
  char.unavailable = {
    [5541] = { reason = "not-offered", npc = 1265, level = 6, via = "no-dialogue", npcName = "Rudra", at = 99 },
  }
  return acc, char
end

local function withApp(fn)
  local prev = ns.App
  local resolves = {}
  ns.App = {
    activeGuide = function()
      return { id = "db-alliance" }
    end,
    resolve = function(_, reason)
      resolves[#resolves + 1] = reason
    end,
  }
  local ok, err = pcall(fn, resolves)
  ns.App = prev
  if not ok then
    error(err, 0)
  end
end

H.describe("0.17.36 profile export and import", function()
  H.it("round trips settings, each guide's skips and marks", function()
    local acc, char = sourceTables()
    local data = P.collect(acc, char)
    local s = P.encode(data)
    H.eq(s:sub(1, 6), "TLP1|s", "prefix, then a settings record")
    local back, err = P.decode(s)
    H.notNil(back, err)
    H.eq(back.ignored, 0)
    local ok, where = sameTable(data.settings, back.settings)
    H.isTrue(ok, "settings differ at " .. tostring(where))
    H.eq(back.settings.scale, 1.15)
    H.eq(back.settings.showArrow, false)
    H.eq(back.settings.efficiencyMode, "maxxp")
    H.eq(count(back.settings), count(P.defaults()))
    H.isTrue(back.skips["db-alliance"][33] and back.skips["db-alliance"][98321] and true or false, "db guide skips")
    H.isTrue(back.skips["alliance-human-1-10"][7], "human guide skip")
    H.isNil(back.skips["db-alliance"][7], "skips stay with their own guide")
    H.eq(count(back.skips), 2)
    H.eq(back.marks[5541].npc, 1265)
    H.eq(back.marks[5541].level, 6)
    H.eq(back.marks[5541].via, "no-dialogue")
    H.eq(back.marks[5541].reason, "not-offered")
  end)

  H.it("leaves the window point out of the string and out of an import", function()
    local acc, char = sourceTables()
    local s = P.encode(P.collect(acc, char))
    H.isNil(s:find("point", 1, true), "point in export")
    local data = P.decode(sign("spoint=tCENTER;sscale=n1.2"))
    H.notNil(data)
    H.isNil(data.settings.point)
    H.eq(data.ignored, 1)
    liveState()
    local before = copy(ns.accountDB.settings.point)
    P.apply(data, { set = ns.Settings.set })
    H.isTrue(sameTable(before, ns.accountDB.settings.point), "point unchanged")
    H.eq(ns.accountDB.settings.scale, 1.2)
  end)

  H.it("rejects a truncated, edited or foreign string", function()
    local acc, char = sourceTables()
    local s = P.encode(P.collect(acc, char))
    local data, err = P.decode(s:sub(1, #s - 3))
    H.isNil(data, "short checksum")
    H.notNil(err)
    H.isNil(P.decode(s:sub(1, math.floor(#s / 2))), "cut in half")
    local body = s:match("^TLP1|(.*)%*%x+$")
    H.isNil(P.decode(P.PREFIX .. body:sub(1, #body - 4) .. "*" .. P.checksum(body)), "body cut, old checksum")
    H.isNil(P.decode(s:gsub("sscale=n1%.15", "sscale=n1.95")), "edited value")
    H.isNil(P.decode("TL6|1|a7:197:0:1429:48.8:41.6"), "recorder string")
    H.isNil(P.decode(""), "empty")
    H.isNil(P.decode(nil), "nil")
  end)

  H.it("accepts the string with pasted line breaks, spaces or doubled pipes", function()
    local acc, char = sourceTables()
    local s = P.encode(P.collect(acc, char))
    local messy = "  " .. s:sub(1, 4) .. "||" .. s:sub(6, 40) .. "\n" .. s:sub(41) .. " \r\n"
    local data, err = P.decode(messy)
    H.notNil(data, err)
    H.eq(data.settings.scale, 1.15)
  end)

  H.it("drops values whose type differs from the default", function()
    local data = P.decode(sign("sshowArrow=n5;sscale=b1;sefficiencyMode=b0;soverLevel=tten;sshowNext=b0"))
    H.notNil(data)
    H.eq(data.ignored, 4)
    H.eq(count(data.settings), 1)
    H.eq(data.settings.showNext, false)
  end)

  H.it("drops unknown keys, and fails the whole string on an unreadable record", function()
    local data = P.decode(sign("snotARealSetting=b1;smobLevels=n3;sshowTimer=b0"))
    H.notNil(data)
    H.eq(data.ignored, 2)
    H.eq(count(data.settings), 1)
    H.isNil(P.decode(sign("sshowTimer=b0;z1")), "unknown record tag")
    H.isNil(P.decode(sign("sshowTimer=b2")), "bad boolean")
    H.isNil(P.decode(sign("sscale=nabc")), "bad number")
    H.isNil(P.decode(sign("sscale=n1e999")), "infinite number")
    H.isNil(P.decode(sign("sefficiencyMode=t%ZZ")), "bad escape")
  end)

  H.it("sends every setting through Settings.set, so clamps apply", function()
    liveState()
    local data = P.decode(sign("soverLevel=n99;sareaOpacity=n5"))
    local seen = {}
    local n = P.apply(data, {
      set = function(k, v)
        seen[#seen + 1] = k
        ns.Settings.set(k, v)
      end,
    })
    H.eq(n, 2)
    H.eq(#seen, 2)
    H.eq(ns.accountDB.settings.overLevel, ns.Display.clampOverLevel(99))
    H.isTrue(ns.accountDB.settings.overLevel < 99, "overLevel clamped")
    H.eq(ns.accountDB.settings.areaOpacity, ns.Display.clampAreaOpacity(5))
    H.isTrue(ns.accountDB.settings.areaOpacity < 5, "areaOpacity clamped")
  end)

  H.it("merges skips and marks, never clears or overwrites them", function()
    local data = P.decode(sign("qdb-alliance=10,11,12;m20=not-offered,5,3,;m21=not-offered,6,4,;m22=not-offered,7,5,"))
    H.notNil(data)
    local skipped = { [10] = true, [99] = true }
    local marks = { [20] = { reason = "not-offered", npc = 1, level = 1 } }
    local confirmed = { [21] = true }
    local _, nSkips, nMarks = P.apply(data, {
      set = function() end,
      progressFor = function(id)
        return id == "db-alliance" and { skippedQuests = skipped } or nil
      end,
      unavailable = marks,
      confirmed = confirmed,
    })
    H.eq(nSkips, 2)
    H.eq(count(skipped), 4)
    H.isTrue(skipped[10] and skipped[99] and skipped[11] and skipped[12] and true or false)
    H.eq(nMarks, 1)
    H.eq(marks[20].npc, 1, "existing mark kept")
    H.isNil(marks[21], "confirmed quest not marked")
    H.eq(marks[22].npc, 7)
  end)

  H.it("drops quest ids out of range or missing from the quest DB", function()
    H.isNil(ns.QuestDB.row(42), "fixture: 42 is not in the quest DB")
    H.notNil(ns.QuestDB.row(33), "fixture: 33 is in the quest DB")
    local data = P.decode(sign("qdb-alliance=0,99999999,1000001,42,33;m42=not-offered,1,1,;m5541=not-offered,1,1,"))
    H.notNil(data)
    H.eq(data.ignored, 5)
    H.eq(count(data.skips["db-alliance"]), 1)
    H.isTrue(data.skips["db-alliance"][33])
    H.isNil(data.marks[42], "mark for a quest not in the DB")
    H.notNil(data.marks[5541])
    H.isNil(P.decode(sign("qdb-alliance=1.5")), "not an integer list")
    H.isNil(P.decode(sign("qdb-alliance=-5")), "negative")
    H.isNil(P.decode(sign("q42")), "skip with no guide")
  end)

  H.it("imports into the live tables, prints counts and re-plans once", function()
    liveState()
    withApp(function(resolves)
      local acc, char = sourceTables()
      local s = P.encode(P.collect(acc, char))
      ns.Progress.forGuide("db-alliance").skippedQuests[33] = true
      local ok, msg = P.import(s)
      H.isTrue(ok, msg)
      H.eq(msg, "Imported 4 changed settings, 2 skipped quests, 1 not-offered marks.")
      H.eq(#resolves, 1)
      H.eq(resolves[1], "profile")
      H.eq(ns.accountDB.settings.scale, 1.15)
      H.eq(ns.accountDB.settings.efficiencyMode, "maxxp")
      local g = ns.Progress.forGuide("db-alliance")
      H.isTrue(g.skippedQuests[33] and g.skippedQuests[98321] and true or false)
      H.isNil(g.skippedQuests[7], "a human-guide skip stays out of the db guide")
      H.isTrue(ns.Progress.forGuide("alliance-human-1-10").skippedQuests[7])
      H.isNil(ns.charDB.currentGuideId, "import does not switch guide")
      H.eq(ns.charDB.unavailable[5541].npc, 1265)
    end)
  end)

  H.it("changes nothing on a bad string", function()
    liveState()
    ns.accountDB.settings.scale = 0.9
    ns.Progress.forGuide("db-alliance").skippedQuests[5] = true
    local beforeAcc = copy(ns.accountDB)
    local beforeChar = copy(ns.charDB)
    withApp(function(resolves)
      local acc, char = sourceTables()
      local s = P.encode(P.collect(acc, char))
      local ok, msg = P.import(s:sub(1, #s - 1))
      H.isFalse(ok)
      H.isTrue(type(msg) == "string" and msg ~= "", "one plain error")
      H.eq(#resolves, 0)
    end)
    local okA, whereA = sameTable(beforeAcc, ns.accountDB)
    H.isTrue(okA, "account changed at " .. tostring(whereA))
    local okC, whereC = sameTable(beforeChar, ns.charDB)
    H.isTrue(okC, "character changed at " .. tostring(whereC))
  end)

  -- Review fixes (0.17.36).

  H.it("counts a guide id TrueLevel does not know as ignored", function()
    local data = P.decode(sign("qno-such-guide=33,7,5541;qdb-horde=33"))
    H.notNil(data)
    H.eq(data.ignored, 1, "the unknown guide counts once")
    H.isNil(data.skips["no-such-guide"])
    H.isTrue(data.skips["db-horde"][33])
  end)

  H.it("refuses the whole string over 2000 skips or 2000 marks", function()
    local ids = {}
    for i = 1, P.MAX_SKIPS do
      ids[i] = "33"
    end
    H.notNil(P.decode(sign("qdb-alliance=" .. table.concat(ids, ","))), "exactly at the cap")
    local data, err = P.decode(sign("qdb-alliance=" .. table.concat(ids, ",") .. ";qdb-horde=33"))
    H.isNil(data, "one skip over, split across guides")
    H.isTrue(type(err) == "string" and err:find("too many skipped quests", 1, true) ~= nil, tostring(err))
    local marks = {}
    for i = 1, P.MAX_MARKS + 1 do
      marks[i] = "m33=not-offered,1,1,"
    end
    data, err = P.decode(sign(table.concat(marks, ";")))
    H.isNil(data, "one mark over")
    H.isTrue(type(err) == "string" and err:find("too many not-offered marks", 1, true) ~= nil, tostring(err))
  end)

  H.it("says so when the character's tables cannot be reached, and counts only changed settings", function()
    liveState()
    withApp(function()
      local acc, char = sourceTables()
      local s = P.encode(P.collect(acc, char))
      ns.charDB = nil
      TrueLevelCharDB = nil
      local ok, msg = P.import(s)
      H.isTrue(ok, msg)
      H.isTrue(msg:find("skipped quests of 2 guides were NOT imported", 1, true) ~= nil, msg)
      H.isTrue(msg:find("not-offered marks were NOT imported", 1, true) ~= nil, msg)
      H.isNil(msg:find("0 skipped quests", 1, true), msg)
      H.isTrue(msg:find("Imported 4 changed settings", 1, true) ~= nil, msg)
      ok, msg = P.import(s)
      H.isTrue(msg:find("Imported 0 changed settings", 1, true) ~= nil, "second import changes nothing: " .. msg)
    end)
  end)

  H.it("names every automation setting an import changes, with from and to", function()
    liveState()
    withApp(function()
      local ok, msg, lines = P.import(sign("sautoTurnin=b0;spartySync=b0;srecorder=b1;sscale=n1.1;sautoRepair=b0"))
      H.isTrue(ok, msg)
      H.eq(#lines, 3, "recorder is unchanged, scale is not automation")
      local all = table.concat(lines, "\n")
      H.isTrue(all:find("autoTurnin from on to off", 1, true) ~= nil, all)
      H.isTrue(all:find("partySync from on to off", 1, true) ~= nil, all)
      H.isTrue(all:find("autoRepair from on to off", 1, true) ~= nil, all)
      H.isNil(all:find("recorder", 1, true), "unchanged setting not named")
      H.isTrue(P.isAutomation("autoAccept") and P.isAutomation("autoSellJunk") and P.isAutomation("partyRouting") and true or false)
      H.isFalse(P.isAutomation("scale"))
    end)
  end)

  H.it("leaves hidden out of the string and out of an import", function()
    local acc, char = sourceTables()
    acc.settings.hidden = true
    H.isNil(P.encode(P.collect(acc, char)):find("shidden", 1, true), "hidden in export")
    local data = P.decode(sign("shidden=b1"))
    H.eq(data.ignored, 1)
    H.isNil(data.settings.hidden)
  end)

  H.it("exports a NaN, infinite or unsafe saved value as its default", function()
    local acc, char = sourceTables()
    acc.settings.scale = 0 / 0
    acc.settings.fontScale = math.huge
    acc.settings.arrowSize = -math.huge
    acc.settings.efficiencyMode = "max|cFFxp"
    local defaults = P.defaults()
    local data, err = P.decode(P.encode(P.collect(acc, char)))
    H.notNil(data, err)
    H.eq(data.settings.scale, defaults.scale)
    H.eq(data.settings.fontScale, defaults.fontScale)
    H.eq(data.settings.arrowSize, defaults.arrowSize)
    H.eq(data.settings.efficiencyMode, defaults.efficiencyMode)
  end)

  H.it("rejects a text value with a pipe or a control byte", function()
    H.isNil(P.decode(sign("sefficiencyMode=tmax%7Cxp")), "pipe")
    H.isNil(P.decode(sign("sefficiencyMode=tmax%0Axp")), "line feed")
    H.isNil(P.decode(sign("sefficiencyMode=t%00")), "nul")
    H.isNil(P.decode(sign("sefficiencyMode=t%1F")), "unit separator")
    H.notNil(P.decode(sign("sefficiencyMode=tmax%20xp")), "a space is fine")
  end)

  H.it("refuses to import during combat and changes nothing", function()
    liveState()
    local beforeAcc = copy(ns.accountDB)
    local saved = _G.InCombatLockdown
    _G.InCombatLockdown = function()
      return true
    end
    local ok, msg
    local okRun, runErr = pcall(withApp, function(resolves)
      ok, msg = P.import(sign("sscale=n1.2;sautoTurnin=b0"))
      H.eq(#resolves, 0)
    end)
    _G.InCombatLockdown = saved
    H.isTrue(okRun, tostring(runErr))
    H.isFalse(ok)
    H.isTrue(type(msg) == "string" and msg:find("combat", 1, true) ~= nil, tostring(msg))
    local same, where = sameTable(beforeAcc, ns.accountDB)
    H.isTrue(same, "account changed at " .. tostring(where))
  end)
end)
