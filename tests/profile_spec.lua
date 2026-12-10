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
  H.it("round trips settings, skips from every guide and marks", function()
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
    H.isTrue(back.skips[33] and back.skips[98321] and back.skips[7] and true or false, "union of guide skips")
    H.eq(count(back.skips), 3)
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
    local data = P.decode(sign("q10;q11;q12;m20=not-offered,5,3,;m21=not-offered,6,4,;m22=not-offered,7,5,"))
    H.notNil(data)
    local skipped = { [10] = true, [99] = true }
    local marks = { [20] = { reason = "not-offered", npc = 1, level = 1 } }
    local confirmed = { [21] = true }
    local _, nSkips, nMarks = P.apply(data, {
      set = function() end,
      skippedQuests = skipped,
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

  H.it("drops quest ids that are not positive integers in range", function()
    local data = P.decode(sign("q0;q-5;q1.5;q99999999;q1000001;qabc;q42"))
    H.notNil(data)
    H.eq(data.ignored, 6)
    H.eq(count(data.skips), 1)
    H.isTrue(data.skips[42])
  end)

  H.it("imports into the live tables, prints counts and re-plans once", function()
    liveState()
    withApp(function(resolves)
      local acc, char = sourceTables()
      local s = P.encode(P.collect(acc, char))
      ns.Progress.forGuide("db-alliance").skippedQuests[33] = true
      local ok, msg = P.import(s)
      H.isTrue(ok, msg)
      H.eq(msg, "Imported " .. count(P.defaults()) .. " settings, 2 skipped quests, 1 not-offered marks.")
      H.eq(#resolves, 1)
      H.eq(resolves[1], "profile")
      H.eq(ns.accountDB.settings.scale, 1.15)
      H.eq(ns.accountDB.settings.efficiencyMode, "maxxp")
      local g = ns.Progress.forGuide("db-alliance")
      H.isTrue(g.skippedQuests[33] and g.skippedQuests[98321] and g.skippedQuests[7] and true or false)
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
end)
