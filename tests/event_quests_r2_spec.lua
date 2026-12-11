-- 0.17.39 round 2: the absent-giver mark is weak evidence, so it is held
-- to event pickups, lives only in session memory with a TTL, and never
-- reaches the recorder; the calendar read pins its month and caches per
-- day; holiday titles tolerate a typographic apostrophe; and every quest
-- with a profession requirement (DB/QuestSkills.lua) is gated on it. A
-- level 11 priest without Blacksmithing was sent to Tormus Deepforge for
-- Supplying the Front (Q1578, Blacksmithing 30).
local H = arg.harness
local ns = TrueLevel
local C = ns.Compat
local A = ns.Availability

local DUN_MOROGH = 1426
local SCOURGE_IF = 9261 -- Investigate the Scourge of Ironforge (Scourge Invasion)
local GRIZZLED_DEN = 313 -- an ordinary Dun Morogh pickup
local SUPPLYING_FRONT = 1578 -- Blacksmithing 30 in the Questie data
local CAMPING_BS = 96044 -- Camping 101: Blacksmithing, no data row (title fallback)

local function dwarf(fields)
  local f = {
    level = 11, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = DUN_MOROGH, x = 53.1, y = 35.1,
  }
  for k, v in pairs(fields or {}) do
    f[k] = v
  end
  return ns.Snapshot.fromTest(f)
end

local running = { ["Scourge Invasion"] = true }
local today = { month = 12, day = 10 }

local function stepFor(quest)
  return {
    id = "db-" .. quest .. "-a", kind = "accept", quest = quest, title = "quest " .. quest,
    where = { mapID = DUN_MOROGH, map = "Dun Morogh", x = 53.0, y = 35.0, npc = "Somebody" },
  }
end

-- Samples the absent watch every 2 s for `seconds` with nobody visible.
-- `stubs` overrides Compat functions for the run. Returns whether it marked.
local function run(step, w, seconds, stubs)
  local saved = {}
  local base = {
    unitExists = function() return false end,
    unitNpcId = function() return nil end,
    unitName = function() return nil end,
    nameplateUnits = function() return {} end,
    inCombat = function() return false end,
    unitIsDead = function() return false end,
    isGhost = function() return false end,
  }
  for k, v in pairs(stubs or {}) do
    base[k] = v
  end
  for k, v in pairs(base) do
    saved[k] = C[k]
    C[k] = v
  end
  TrueLevelCharDB = { unavailable = {}, confirmed = {}, guides = {} }
  ns.charDB = TrueLevelCharDB
  A.resetSession()
  local marked = false
  local ok, err = pcall(function()
    for t = 0, seconds, 2 do
      if A.absentTick(step, w, t) then
        marked = true
      end
    end
  end)
  for k, v in pairs(saved) do
    C[k] = v
  end
  if not ok then
    error(err, 0)
  end
  return marked
end

local function atClock(t, fn)
  local prev = _G.MockNow
  _G.MockNow = t
  local ok, err = pcall(fn)
  _G.MockNow = prev
  if not ok then
    error(err, 0)
  end
end

H.describe("0.17.39 round 2: absent-giver marks are session-only and short-lived", function()
  local step = stepFor(SCOURGE_IF)

  H.it("the mark is kept in session memory, not saved, and never sent to the recorder", function()
    local logged = 0
    local prevLog = ns.Recorder.logNotOffered
    ns.Recorder.logNotOffered = function() logged = logged + 1 end
    local w = dwarf({ events = running, today = today })
    local marked
    atClock(30, function()
      marked = run(step, w, A.ABSENT_SECONDS + 2)
      H.eq(A.pickupBlocked(SCOURGE_IF, w), "not-offered")
    end)
    ns.Recorder.logNotOffered = prevLog
    H.isTrue(marked)
    H.isNil(TrueLevelCharDB.unavailable[SCOURGE_IF])
    H.eq(logged, 0)
  end)

  H.it("the mark expires after ABSENT_TTL", function()
    local w = dwarf({ events = running, today = today })
    local at
    atClock(30, function()
      H.isTrue(run(step, w, A.ABSENT_SECONDS + 2))
      at = A.getMark(SCOURGE_IF).at
    end)
    atClock(at + A.ABSENT_TTL - 1, function()
      H.eq(A.pickupBlocked(SCOURGE_IF, w), "not-offered", "still inside the TTL")
    end)
    atClock(at + A.ABSENT_TTL + 1, function()
      H.isNil(A.getMark(SCOURGE_IF))
      H.isNil(A.pickupBlocked(SCOURGE_IF, w))
    end)
  end)

  H.it("a zone change and a level-up each clear the marks", function()
    local w = dwarf({ events = running, today = today })
    for _, event in ipairs({ "ZONE_CHANGED_NEW_AREA", "PLAYER_LEVEL_UP" }) do
      atClock(30, function()
        H.isTrue(run(step, w, A.ABSENT_SECONDS + 2))
        H.isTrue(A.getMark(SCOURGE_IF) ~= nil)
        ns.Events.handlers[event](12)
        H.isNil(A.getMark(SCOURGE_IF), event)
      end)
    end
  end)

  -- 0.17.46: ordinary NPC givers are watched too, on the longer dwell.
  H.it("a one-spot ordinary giver needs ABSENT_STATIC_SECONDS, not the event dwell", function()
    local w = dwarf({ level = 5, events = running, today = today })
    H.isFalse(run(stepFor(GRIZZLED_DEN), w, A.ABSENT_SECONDS + 10))
    H.isNil(A.getMark(GRIZZLED_DEN))
    H.isTrue(run(stepFor(GRIZZLED_DEN), w, A.ABSENT_STATIC_SECONDS + 2))
    H.eq(A.getMark(GRIZZLED_DEN).via, "absent")
  end)

  H.it("an event pickup the event gate already hides is not watched", function()
    local w = dwarf({ today = today })
    H.isFalse(run(step, w, 60))
    H.isNil(A.absentState())
  end)

  H.it("dead, a ghost, or no position: the dwell does not count", function()
    local w = dwarf({ events = running, today = today })
    H.isFalse(run(step, w, 60, { unitIsDead = function() return true end }))
    H.isFalse(run(step, w, 60, { isGhost = function() return true end }))
    local nowhere = dwarf({ events = running, today = today })
    nowhere.x, nowhere.y = nil, nil
    H.isFalse(run(step, nowhere, 60))
  end)
end)

H.describe("0.17.39 round 2: the calendar read", function()
  local calls
  local function withCalendar(cal, fn)
    local prevCal, prevDT, prevSecret = _G.C_Calendar, _G.C_DateAndTime, _G.issecretvalue
    _G.C_Calendar = cal
    _G.C_DateAndTime = { GetCurrentCalendarTime = function()
      return { year = 2026, month = 12, monthDay = 10 }
    end }
    C.calendarInvalidate()
    local ok, err = pcall(fn)
    _G.C_Calendar, _G.C_DateAndTime, _G.issecretvalue = prevCal, prevDT, prevSecret
    C.calendarInvalidate()
    if not ok then
      error(err, 0)
    end
  end

  -- A stub calendar with one holiday per entry: { dayEvent, holidayInfo }.
  local function stub(entries)
    calls = { num = 0, abs = {} }
    return {
      OpenCalendar = function() end,
      SetAbsMonth = function(m, y) calls.abs[#calls.abs + 1] = m .. "/" .. y end,
      GetNumDayEvents = function()
        calls.num = calls.num + 1
        return #entries
      end,
      GetDayEvent = function(_, _, i) return entries[i][1] end,
      GetHolidayInfo = function(_, _, i) return entries[i][2] end,
    }
  end

  H.it("no C_Calendar is no answer", function()
    withCalendar(nil, function()
      H.isNil(C.calendarHolidays())
      H.isNil(C.calendarHolidayTitles())
    end)
  end)

  H.it("pins today's month, then caches the day until the event list updates", function()
    withCalendar(stub({ { { title = "Feast of Winter Veil", calendarType = "HOLIDAY" } } }), function()
      local set = ns.QuestDB.eventsFromTitles(C.calendarHolidays())
      H.isTrue(set["Winter Veil"])
      H.eq(calls.abs[1], "12/2026")
      C.calendarHolidays()
      H.eq(calls.num, 1, "cached")
      ns.Events.handlers.CALENDAR_UPDATE_EVENT_LIST()
      C.calendarHolidays()
      H.eq(calls.num, 2, "re-read after CALENDAR_UPDATE_EVENT_LIST")
      H.eq(#calls.abs, 1, "no GetMonthInfo: pinned once for the month, not on every cache miss")
    end)
  end)

  H.it("SetAbsMonth firing the invalidate callback does not loop when the month already matches", function()
    local cal = stub({ { { title = "Feast of Winter Veil", calendarType = "HOLIDAY" } } })
    cal.GetMonthInfo = function() return { month = 12, year = 2026 } end
    withCalendar(cal, function()
      C.calendarHolidays()
      H.eq(#calls.abs, 0, "the shown month is today's: no SetAbsMonth")
      -- A shown month that differs is pinned, and the event it fires
      -- (invalidate) re-reads against a month that now matches.
      local shown = { month = 11, year = 2026 }
      cal.GetMonthInfo = function() return shown end
      cal.SetAbsMonth = function(m, y)
        calls.abs[#calls.abs + 1] = m .. "/" .. y
        shown = { month = m, year = y }
        ns.Events.handlers.CALENDAR_UPDATE_EVENT_LIST()
      end
      C.calendarInvalidate()
      C.calendarHolidays()
      C.calendarHolidays()
      H.eq(#calls.abs, 1, "pinned once")
      ns.Events.handlers.CALENDAR_UPDATE_EVENT_LIST()
      C.calendarHolidays()
      H.eq(#calls.abs, 1, "the re-plan after the event does not pin again")
    end)
  end)

  H.it("GetHolidayInfo names the holiday when the day event has no title", function()
    withCalendar(stub({ { {}, { name = "Hallow\226\128\153s End" } } }), function()
      local set = ns.QuestDB.eventsFromTitles(C.calendarHolidays())
      H.isTrue(set["Hallow's End"], "typographic apostrophe matches")
    end)
  end)

  H.it("secret values read as nothing, so the answer is unknown", function()
    withCalendar(stub({ { { title = "SECRET" }, { name = "SECRET" } } }), function()
      _G.issecretvalue = function(v) return v == "SECRET" end
      H.isNil(C.calendarHolidays())
    end)
    withCalendar(stub({}), function()
      _G.C_Calendar.GetNumDayEvents = function() return "SECRET" end
      _G.issecretvalue = function(v) return v == "SECRET" end
      H.isNil(C.calendarHolidays())
    end)
  end)

  H.it("a Darkmoon texture names the Faire in any language; player events are skipped", function()
    withCalendar(stub({
      { { title = "Dunkelmond-Jahrmarkt", calendarType = "HOLIDAY" }, { texture = 235447 } },
      { { title = "Midsummer run", calendarType = "PLAYER" }, nil },
    }), function()
      local list = C.calendarHolidays()
      H.eq(#list, 1)
      local set = ns.QuestDB.eventsFromTitles(list)
      H.isTrue(set["Darkmoon Faire"])
      H.isNil(set["Midsummer"])
    end)
  end)
end)

H.describe("0.17.39 round 2: profession pickups from DB/QuestSkills.lua", function()
  local function smith(skills)
    return dwarf({ level = 12, mapID = 1432, x = 37, y = 47, skills = skills })
  end

  H.it("Q1578 needs Blacksmithing from the data row", function()
    H.eq(ns.QuestDB.requiredSkill(SUPPLYING_FRONT), "blacksmithing")
    local without = smith({ herbalism = true })
    H.isFalse(ns.QuestDB.skillOk(SUPPLYING_FRONT, without))
    H.isFalse(ns.QuestDB.eligible(SUPPLYING_FRONT, without))
    H.eq(A.pickupBlocked(SUPPLYING_FRONT, without), "skill")
    H.eq(A.pickupGone(SUPPLYING_FRONT, without), "skill")
    H.isTrue(ns.QuestDB.explainAccept(SUPPLYING_FRONT, without):find("^skill") ~= nil)
    local with = smith({ blacksmithing = true })
    H.isTrue(ns.QuestDB.skillOk(SUPPLYING_FRONT, with))
    H.isTrue(ns.QuestDB.eligible(SUPPLYING_FRONT, with))
    H.isNil(A.pickupBlocked(SUPPLYING_FRONT, with))
  end)

  H.it("a dialog offering Q1578 is accepted although the skill read lacks Blacksmithing", function()
    local without = smith({ herbalism = true })
    local savedWorld, savedPlayer = ns.lastWorld, _G.MockPlayer
    ns.lastWorld = without
    local ok, err = pcall(function()
      _G.MockPlayer = { dialogQuestID = SUPPLYING_FRONT }
      H.isFalse(ns.Automate.routeCtx(SUPPLYING_FRONT).unavailable, "offered by the dialog")
      _G.MockPlayer = { dialogQuestID = nil }
      H.isTrue(ns.Automate.routeCtx(SUPPLYING_FRONT).unavailable, "negative control: no dialog")
    end)
    ns.lastWorld, _G.MockPlayer = savedWorld, savedPlayer
    if not ok then
      error(err, 0)
    end
  end)

  H.it("unknown professions gate nothing", function()
    H.isTrue(ns.QuestDB.skillOk(SUPPLYING_FRONT, smith(nil)))
  end)

  H.it("Camping 101 still gates through the title fallback", function()
    H.isNil(ns._QD.SK[CAMPING_BS])
    H.isFalse(ns.QuestDB.skillOk(CAMPING_BS, smith({ herbalism = true })))
    H.isTrue(ns.QuestDB.skillOk(CAMPING_BS, smith({ blacksmithing = true })))
  end)

  H.it("negative control: a quest with no row is unaffected", function()
    H.isNil(ns._QD.SK[GRIZZLED_DEN])
    H.isNil(ns.QuestDB.requiredSkill(GRIZZLED_DEN))
    H.isTrue(ns.QuestDB.skillOk(GRIZZLED_DEN, smith({})))
  end)

  H.it("a weapon or riding skill row never gates", function()
    local prev = ns._QD.SK[GRIZZLED_DEN]
    ns._QD.SK[GRIZZLED_DEN] = { 762, 75 } -- Riding
    local ok, err = pcall(function()
      H.isNil(ns.QuestDB.requiredSkill(GRIZZLED_DEN))
      H.isTrue(ns.QuestDB.skillOk(GRIZZLED_DEN, smith({})))
    end)
    ns._QD.SK[GRIZZLED_DEN] = prev
    if not ok then
      error(err, 0)
    end
  end)

  H.it("every data row names a known skill line, and the profession rows map", function()
    local mapped = 0
    for id, row in pairs(ns._QD.SK) do
      H.isTrue(type(row[1]) == "number" and type(row[2]) == "number", "row " .. id)
      if ns.QuestDB.requiredSkill(id) then
        mapped = mapped + 1
      end
    end
    H.isTrue(mapped >= 141, "mapped=" .. mapped)
  end)
end)
