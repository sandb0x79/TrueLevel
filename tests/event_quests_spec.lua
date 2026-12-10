-- 0.17.39 world-event quests and absent givers. A level 11 dwarf priest by
-- the Ironforge gate was sent to Lieutenant Nevell (Investigate the Scourge
-- of Ironforge, a Scourge Invasion quest) with no invasion running, then to
-- "Loot Festive Gift" (Winter Veil) before Winter Veil started.
local H = arg.harness
local ns = TrueLevel

local DUN_MOROGH = 1426
local SCOURGE_IF = 9261 -- Investigate the Scourge of Ironforge, N16484
local FESTIVE_GIFT = 8803 -- A Festive Gift, object 180793, Winter Veil 25/12 to 2/1
local GRIZZLED_DEN = 313 -- The Grizzled Den, an ordinary Dun Morogh pickup
local NEVELL = 16484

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

local function candidateIds(w)
  local set = {}
  local list = ns.QuestDB.candidates(w)
  for i = 1, #list do
    local q = type(list[i]) == "table" and list[i].quest or list[i]
    set[q] = true
  end
  return set
end

H.describe("0.17.39 world-event quests are pickups only while the event runs", function()
  H.it("the DB knows the event of both quests from the live report", function()
    H.eq(ns.QuestDB.eventOf(SCOURGE_IF), "Scourge Invasion")
    H.eq(ns.QuestDB.eventOf(FESTIVE_GIFT), "Winter Veil")
    H.isNil(ns.QuestDB.eventOf(GRIZZLED_DEN))
  end)

  H.it("calendar titles map to events; no titles is unknown", function()
    local set = ns.QuestDB.eventsFromTitles({ "Feast of Winter Veil", "Scourge Invasion" })
    H.isTrue(set["Winter Veil"])
    H.isTrue(set["Scourge Invasion"])
    H.isNil(set["Darkmoon Faire"])
    H.isNil(ns.QuestDB.eventsFromTitles(nil))
  end)

  H.it("Q9261 is excluded with no event known, or another event running", function()
    for _, events in ipairs({ false, { ["Winter Veil"] = true } }) do
      local w = dwarf({ events = events or nil, today = { month = 12, day = 10 } })
      H.isFalse(ns.QuestDB.eligible(SCOURGE_IF, w))
      H.isNil(candidateIds(w)[SCOURGE_IF])
      H.eq(ns.Availability.pickupBlocked(SCOURGE_IF, w), "event")
      H.eq(ns.Availability.pickupGone(SCOURGE_IF, w), "event")
      H.isTrue(ns.QuestDB.explainAccept(SCOURGE_IF, w):find("^event") ~= nil)
    end
  end)

  H.it("Q9261 is a pickup while the Scourge Invasion runs", function()
    local w = dwarf({ events = { ["Scourge Invasion"] = true }, today = { month = 12, day = 10 } })
    H.isTrue(ns.QuestDB.eligible(SCOURGE_IF, w))
    H.isTrue(candidateIds(w)[SCOURGE_IF])
    H.isNil(ns.Availability.pickupBlocked(SCOURGE_IF, w))
  end)

  H.it("the object-started Festive Gift needs Winter Veil and its own 25/12 to 2/1 window", function()
    local veil = { ["Winter Veil"] = true }
    H.isFalse(ns.QuestDB.eligible(FESTIVE_GIFT, dwarf({ today = { month = 12, day = 10 } })))
    H.isFalse(ns.QuestDB.eligible(FESTIVE_GIFT, dwarf({ events = veil, today = { month = 12, day = 20 } })))
    H.isTrue(ns.QuestDB.eligible(FESTIVE_GIFT, dwarf({ events = veil, today = { month = 12, day = 25 } })))
    H.isTrue(ns.QuestDB.eligible(FESTIVE_GIFT, dwarf({ events = veil, today = { month = 1, day = 2 } })))
    H.isFalse(ns.QuestDB.eligible(FESTIVE_GIFT, dwarf({ events = veil })), "no date: hidden")
  end)

  H.it("a held event quest stays in the route with no event running", function()
    local w = dwarf({ onQuest = { [SCOURGE_IF] = { objectives = {} } } })
    H.isTrue(ns.QuestDB.eligible(SCOURGE_IF, w))
    H.isTrue(candidateIds(w)[SCOURGE_IF])
    H.isNil(ns.Availability.pickupBlocked(SCOURGE_IF, w))
  end)

  H.it("negative control: an ordinary giver is unaffected by an unknown calendar", function()
    local w = dwarf({ level = 5 })
    H.isFalse(ns.QuestDB.eventHidden(GRIZZLED_DEN, w))
    H.isTrue(ns.QuestDB.eligible(GRIZZLED_DEN, w))
    H.isNil(ns.Availability.pickupBlocked(GRIZZLED_DEN, w))
  end)
end)

H.describe("0.17.39 a pickup giver who is not at the spot", function()
  local C = ns.Compat
  local step = {
    id = "db-9261-a", kind = "accept", quest = SCOURGE_IF, title = "Investigate the Scourge of Ironforge",
    where = { mapID = DUN_MOROGH, map = "Dun Morogh", x = 53.0, y = 35.0, npc = "Lieutenant Nevell" },
  }
  local seen -- unit token -> npc id the stub client shows

  local function run(w, seconds)
    local saved = {
      unitExists = C.unitExists, unitNpcId = C.unitNpcId, unitName = C.unitName,
      nameplateUnits = C.nameplateUnits, inCombat = C.inCombat,
    }
    C.unitExists = function(u) return seen[u] ~= nil end
    C.unitNpcId = function(u) return seen[u] end
    C.unitName = function() return nil end
    C.nameplateUnits = function() return { "nameplate1" } end
    C.inCombat = function() return false end
    TrueLevelCharDB = { unavailable = {}, confirmed = {}, guides = {} }
    ns.charDB = TrueLevelCharDB
    ns.Availability.resetSession()
    local marked = false
    local ok, err = pcall(function()
      for t = 0, seconds, 2 do
        if ns.Availability.absentTick(step, w, t) then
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

  local running = { ["Scourge Invasion"] = true }

  H.it("arriving at the giver's spot and waiting without seeing the NPC marks it not-offered", function()
    seen = {}
    local w = dwarf({ events = running, today = { month = 12, day = 10 } })
    H.isFalse(run(w, 10), "10 s is not enough")
    H.isTrue(run(w, ns.Availability.ABSENT_SECONDS + 2))
    local mark = ns.Availability.getMark(SCOURGE_IF)
    H.eq(mark and mark.via, "absent")
    H.eq(ns.Availability.pickupGone(SCOURGE_IF, w), "not-offered")
    H.isTrue(ns.Availability.formatNoDialogue()[1]:find("was not at the spot", 1, true) ~= nil)
  end)

  H.it("negative control: a giver on a nameplate is present and is never marked", function()
    seen = { nameplate1 = NEVELL }
    local w = dwarf({ events = running, today = { month = 12, day = 10 } })
    H.isFalse(run(w, 60))
    H.isNil(ns.Availability.getMark(SCOURGE_IF))
  end)

  H.it("negative control: waiting far from the spot marks nothing", function()
    seen = {}
    local w = dwarf({ events = running, today = { month = 12, day = 10 }, x = 60.0, y = 45.0 })
    H.isFalse(run(w, 60))
  end)

  H.it("the clock ends when the pickup is in the log", function()
    seen = {}
    local w = dwarf({ events = running, onQuest = { [SCOURGE_IF] = { objectives = {} } } })
    H.isFalse(run(w, 60))
    H.isNil(ns.Availability.absentState())
  end)
end)
