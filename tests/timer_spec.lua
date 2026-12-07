-- 0.12.0 leveling timer (Core/Timer.lua) driven with a fake clock.
local H = arg.harness
local ns = TrueLevel
local T = ns.Timer

local function fresh()
  return T.newSession(), T.db({})
end

-- One reading at fake time `now` (seconds).
local function at(s, db, now, level, xp, max, afk)
  return T.update(s, db, { now = now, epoch = 1000000 + now, afk = afk, level = level, xp = xp, max = max })
end

-- Swap globals for one test and always restore them; NIL removes one.
local NIL = {}
local function with(overrides, fn)
  local saved = {}
  for k, v in pairs(overrides) do
    saved[k] = { v = _G[k] }
    _G[k] = (v ~= NIL) and v or nil
  end
  local ok, err = pcall(fn)
  for k, sv in pairs(saved) do
    _G[k] = sv.v
  end
  if not ok then
    error(err, 0)
  end
end

local function secretIs(v)
  return v == "SECRET" or v == 777
end

H.describe("0.12.0 timer: XP and the ding rollover", function()
  H.it("counts XP within a level", function()
    local s, db = fresh()
    H.eq(at(s, db, 0, 10, 100, 1000), 0, "first reading is the baseline")
    H.eq(at(s, db, 5, 10, 300, 1000), 200)
    H.eq(s.gained, 200)
  end)

  H.it("XP wraps before UnitLevel moves: rest of the old bar plus the new bar", function()
    local s, db = fresh()
    at(s, db, 0, 10, 900, 1000)
    H.eq(at(s, db, 10, 10, 50, 1200), 150)
    H.eq(db.current.level, 11, "the wrap is a ding for the clock")
    H.notNil(db.levels[10])
    -- PLAYER_LEVEL_UP then arrives with the same XP: no second ding, no XP.
    H.eq(at(s, db, 11, 11, 50, 1200), 0)
    H.eq(db.current.level, 11)
    H.eq(s.gained, 150)
  end)

  H.it("PLAYER_LEVEL_UP before UnitXP moves waits for the wrapped reading", function()
    local s, db = fresh()
    at(s, db, 0, 10, 900, 1000)
    H.eq(at(s, db, 10, 11, 900, 1000), 0, "stale XP at the new level is ignored")
    H.eq(db.current.level, 11, "the level clock still dings")
    H.eq(at(s, db, 11, 11, 50, 1200), 150)
    H.eq(at(s, db, 12, 11, 80, 1200), 30)
    H.eq(s.gained, 180)
  end)

  H.it("a quest turn-in that dings past the old XP still counts once", function()
    local s, db = fresh()
    at(s, db, 0, 10, 600, 1000)
    -- 1100 XP: 400 finishes level 10, 700 into level 11 (above the old 600).
    H.eq(at(s, db, 5, 10, 700, 1200), 1100)
    H.eq(db.current.level, 11)
  end)
end)

H.describe("0.12.0 timer: time per level", function()
  H.it("ding closes the level; the level seen mid-way is partial", function()
    local s, db = fresh()
    at(s, db, 0, 10, 0, 1000)
    H.isTrue(db.current.partial, "first seen mid-level")
    at(s, db, 600, 11, 10, 1200)
    H.eq(db.levels[10], 600)
    H.isTrue(db.partial[10])
    H.eq(db.dings[11], 1000600)
    at(s, db, 900, 11, 20, 1200)
    H.eq(db.current.seconds, 300)
    at(s, db, 1500, 12, 5, 1400)
    H.eq(db.levels[11], 900)
    H.isNil(db.partial[11], "a level timed ding to ding is whole")
  end)

  H.it("a new session on the same level continues its clock", function()
    local s, db = fresh()
    at(s, db, 0, 20, 0, 1000)
    at(s, db, 300, 20, 10, 1000)
    local s2 = T.newSession()
    at(s2, db, 5000, 20, 10, 1000) -- logged out time is not counted
    at(s2, db, 5100, 20, 20, 1000)
    H.eq(db.current.seconds, 400)
  end)

  H.it("history is bounded to the level cap", function()
    local _, db = fresh()
    H.isTrue(T.ding(db, 59, 1))
    H.isTrue(T.ding(db, 60, 2))
    H.isFalse(T.ding(db, 61, 3), "past the cap")
    H.isFalse(T.ding(db, 60, 4), "same level again")
    H.isNil(db.levels[61])
    H.eq(db.current.level, 60)
  end)
end)

H.describe("0.12.0 timer: rolling XP/h window", function()
  H.it("no rate before a minute of active time", function()
    local s, db = fresh()
    at(s, db, 0, 10, 0, 100000)
    at(s, db, 30, 10, 5000, 100000)
    H.isNil(T.rate(s))
    H.isNil(T.footerLine(s, db):find("XP/h", 1, true))
  end)

  H.it("session shorter than the window uses the whole session", function()
    local s, db = fresh()
    at(s, db, 0, 10, 0, 100000)
    at(s, db, 300, 10, 1000, 100000)
    at(s, db, 600, 10, 1000, 100000)
    H.eq(T.rate(s), 6000)
  end)

  H.it("old XP leaves the window; the session average keeps it", function()
    local s, db = fresh()
    at(s, db, 0, 10, 0, 100000)
    at(s, db, 600, 10, 6000, 100000)
    at(s, db, 3000, 10, 6000, 100000)
    H.eq(T.rate(s), 0, "nothing gained in the last 30 min")
    H.eq(T.sessionRate(s), 7200)
    at(s, db, 3600, 10, 9000, 100000)
    -- window 1800..3600: 3000 XP in 30 min.
    H.eq(T.rate(s), 6000)
  end)

  H.it("estimates the next level and formats the footer", function()
    local s, db = fresh()
    at(s, db, 0, 34, 0, 20000)
    db.current.seconds = 0
    at(s, db, 1800, 34, 6150, 20000)
    db.current.seconds = 41 * 60
    -- 12.3k XP/h; 20000 - 6150 = 13850 left -> 67.5 min.
    H.eq(T.footerLine(s, db), "Lv 34: 41m  |  12.3k XP/h  |  next in 1h 07m")
    at(s, db, 1800, 34, 9340, 20000)
    -- 9340 in 30 min = 18.7k/h; 10660 left -> 34 min.
    H.eq(T.footerLine(s, db), "Lv 34: 41m  |  18.7k XP/h  |  next in 34m")
  end)
end)

H.describe("0.12.0 timer: AFK pauses the clock", function()
  H.it("time while AFK counts toward neither the level nor the rate", function()
    local s, db = fresh()
    at(s, db, 0, 10, 0, 100000, false)
    at(s, db, 100, 10, 1000, 100000, true) -- 100 s active, then AFK
    at(s, db, 1000, 10, 1000, 100000, false) -- 900 s AFK, not counted
    at(s, db, 1100, 10, 2000, 100000, false)
    H.eq(s.active, 200)
    H.eq(db.current.seconds, 200)
    H.eq(T.rate(s), 36000, "2000 XP in 200 active seconds")
    H.isTrue(T.footerLine(s, db):find("AFK", 1, true) == nil)
  end)

  H.it("the footer says paused while AFK", function()
    local s, db = fresh()
    at(s, db, 0, 10, 0, 1000, false)
    at(s, db, 10, 10, 0, 1000, true)
    H.isTrue(T.footerLine(s, db):find("AFK (paused)", 1, true) ~= nil)
  end)

  H.it("negative control: no AFK signal (nil) keeps the clock running", function()
    local s, db = fresh()
    at(s, db, 0, 10, 0, 1000, nil)
    at(s, db, 500, 10, 0, 1000, nil)
    H.eq(s.active, 500)
  end)
end)

H.describe("0.12.0 timer: missing and secret values are no signal", function()
  H.it("nil XP, nil level and a bad max count nothing and never error", function()
    local s, db = fresh()
    H.eq(at(s, db, 0, nil, nil, nil), 0)
    H.isNil(db.current, "no level, no level clock")
    H.eq(at(s, db, 10, nil, 500, 1000), 0, "XP without any level waits")
    H.eq(at(s, db, 20, 10, 500, 0), 0, "max 0 is no signal")
    H.eq(at(s, db, 30, 10, 500, 1000), 0, "baseline")
    H.eq(at(s, db, 40, nil, 700, 1000), 200, "a later nil level keeps the last one")
    H.eq(at(s, db, 50, 10, nil, 1000), 0)
    H.eq(s.gained, 200)
    H.eq(s.active, 50, "the clock runs without XP")
  end)

  H.it("Compat reads: secret or missing APIs return nil", function()
    with({
      issecretvalue = secretIs,
      UnitXP = function() return 777 end,
      UnitXPMax = function() return 1000 end,
      UnitIsAFK = function() return "SECRET" end,
      UnitLevel = function() return 777 end,
    }, function()
      H.isNil(ns.Compat.playerXP())
      H.isNil(ns.Compat.unitIsAFK("player"))
      H.isNil(ns.Compat.playerLevelOrNil())
    end)
    with({ UnitXP = NIL, UnitXPMax = NIL, UnitIsAFK = NIL, UnitLevel = NIL, time = NIL }, function()
      H.isNil(ns.Compat.playerXP())
      H.isNil(ns.Compat.unitIsAFK("player"))
      H.isNil(ns.Compat.playerLevelOrNil())
      H.isNil(ns.Compat.epoch())
      H.isFalse(ns.Compat.hasAFKCheck())
    end)
    with({ UnitXP = function() error("boom") end, UnitXPMax = function() return 1000 end }, function()
      H.isNil(ns.Compat.playerXP(), "an erroring API is no signal")
    end)
  end)

  H.it("negative control: readable values come through", function()
    with({
      issecretvalue = secretIs,
      UnitXP = function() return 450 end,
      UnitXPMax = function() return 1000 end,
      UnitIsAFK = function() return true end,
      UnitLevel = function() return 12 end,
      time = function() return 1234 end,
    }, function()
      local xp, max = ns.Compat.playerXP()
      H.eq(xp, 450)
      H.eq(max, 1000)
      H.isTrue(ns.Compat.unitIsAFK("player"))
      H.eq(ns.Compat.playerLevelOrNil(), 12)
      H.eq(ns.Compat.epoch(), 1234)
    end)
  end)
end)

H.describe("0.12.0 timer: /tl timer reset", function()
  H.it("clears session XP and rate, keeps the level history", function()
    local s, db = fresh()
    at(s, db, 0, 10, 0, 1000)
    at(s, db, 600, 11, 100, 2000)
    at(s, db, 700, 11, 400, 2000)
    H.eq(s.gained, 1400)
    T.resetSession(s)
    H.eq(s.gained, 0)
    H.eq(s.active, 0)
    H.eq(#s.samples, 0)
    H.isNil(T.rate(s))
    H.eq(db.levels[10], 600, "history kept")
    H.eq(at(s, db, 800, 11, 500, 2000), 100, "counts from the last reading")
    H.eq(s.active, 100)
  end)

  H.it("the report lists levels, the current level and session stats", function()
    local s, db = fresh()
    at(s, db, 0, 10, 0, 1000)
    at(s, db, 600, 11, 100, 2000)
    local text = table.concat(T.report(s, db, true), "\n")
    H.isTrue(text:find("10  10m *", 1, true) ~= nil, text)
    H.isTrue(text:find("11  0m (current)", 1, true) ~= nil, text)
    H.isTrue(text:find("Session: 10m active, 1.1k XP, 6.6k XP/h", 1, true) ~= nil, text)
    H.isTrue(text:find("AFK pauses the clock.", 1, true) ~= nil, text)
    local noAfk = table.concat(T.report(s, db, false), "\n")
    H.isTrue(noAfk:find("does not pause", 1, true) ~= nil)
  end)
end)
