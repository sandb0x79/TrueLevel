-- 0.17.41: a quest with several NPC givers or enders pools every spawn and
-- points at the nearest one, but the step named the first listed NPC.
-- Report to Gryan Stoutmantle (Q109) pointed at Marshal Dughan in Goldshire
-- and said "Talk to Farmer Saldean" (a Westfall farmer, giver 1 of 5).
-- Claim: the where of an accept or turn-in step names the NPC whose spawn
-- the point came from (where.npcId), and the absent watch records that NPC.
local H = arg.harness
local ns = TrueLevel
local QD = ns.QuestDB

local ELWYNN, WESTFALL, ALTERAC, ORGRIMMAR = 1429, 1436, 1416, 1454
local REPORT = 109 -- givers 233 Saldean, 237 Furlbrow (Westfall), 240 Dughan, 261, 963 (Elwynn)
local TREATS = 7042 -- Stolen Winter Veil Treats: enders 13602 Greench, 13636 Strange Snowman
local DELIVERY = 353 -- Stormpike's Delivery: one giver, Grimand Elmore
local LIGHTS_HOPE = 9154 -- Scourge Invasion: givers 16241 (Elwynn), 16255 (Orgrimmar)
local SALDEAN, FURLBROW, DUGHAN, SNOWMAN, ARGENT_SCOUT = 233, 237, 240, 13636, 16255

local function at(level, mapID, x, y, fields)
  local f = {
    level = level, mapID = mapID, x = x, y = y,
    faction = "Alliance", race = "Human", class = "WARRIOR",
  }
  for k, v in pairs(fields or {}) do
    f[k] = v
  end
  return ns.Snapshot.fromTest(f)
end

local function npcName(id)
  return ns._QD.N[id][1]
end

H.describe("0.17.41 a step names the giver or ender it points at", function()
  H.it("the data still lists a different NPC first (the cases this guards)", function()
    H.eq(QD.row(REPORT)[9][1], SALDEAN)
    H.eq(QD.row(TREATS)[12][1], 13602)
    H.eq(QD.row(LIGHTS_HOPE)[9][1], 16241)
  end)

  H.it("Q109 from Goldshire points at Marshal Dughan and names him", function()
    local step = QD.makeStep("accept", REPORT, at(10, ELWYNN, 42.5, 66.5))
    H.eq(step.where.mapID, ELWYNN)
    H.eq(step.where.x, 42.1)
    H.eq(step.where.y, 65.9)
    H.eq(step.where.npcId, DUGHAN)
    H.eq(step.where.npc, "Marshal Dughan")
  end)

  -- Q109 prefers Elwynn (row field 6), so the Westfall farmers' spawns are
  -- remapped onto the Elwynn map; whichever wins, name and point agree.
  H.it("Q109 from Westfall names the farmer whose spawn was chosen", function()
    local step = QD.makeStep("accept", REPORT, at(10, WESTFALL, 56.0, 31.0))
    local id = step.where.npcId
    H.isTrue(id == SALDEAN or id == FURLBROW, "a Westfall farmer")
    H.eq(step.where.npc, npcName(id))
    local spawn = ns._QD.N[id][2][1]
    local ui, x, y = QD.remapPoint(spawn[1], spawn[2][1][1], spawn[2][1][2], QD.row(REPORT)[6])
    H.eq(step.where.mapID, ui, "point is the named NPC's spawn")
    H.eq(step.where.x, x)
    H.eq(step.where.y, y)
  end)

  H.it("a turn-in with two enders names the one whose spawn was chosen", function()
    local step = QD.makeStep("turnin", TREATS, at(60, ALTERAC, 35.2, 72.6))
    H.eq(step.where.npcId, SNOWMAN)
    H.eq(step.where.npc, "Strange Snowman")
    H.eq(step.where.x, 35.4)
    H.eq(step.where.y, 72.5)
  end)

  H.it("negative control: a single-giver quest still names its one giver", function()
    local step = QD.makeStep("accept", DELIVERY, at(14, 1453, 60, 70))
    H.eq(step.where.npc, npcName(QD.row(DELIVERY)[9][1]))
    H.eq(step.where.npcId, QD.row(DELIVERY)[9][1])
  end)

  -- A zone-done goto copies its target's where, npc included; a goto never
  -- reads "Talk to X", and its arrow label is the leg caption.
  H.it("a goto with a leg caption labels the arrow with it, npc or not", function()
    local step = {
      id = "tl-zone-done-1453", kind = "goto", zoneDone = true,
      title = "Stormwind City done for your level",
      legCaption = "Go to Sentinel Hill",
      where = { mapID = WESTFALL, x = 56.3, y = 47.5, npc = "Gryan Stoutmantle", npcId = 234 },
    }
    H.eq(ns.Display.arrowObjective(step), "Go to Sentinel Hill")
    step.where.npc = nil
    H.eq(ns.Display.arrowObjective(step), "Go to Sentinel Hill")
    step.legCaption = nil
    H.eq(ns.Display.arrowObjective(step), ns.Display.truncateEllipsis("Go to " .. step.title, 40),
      "negative control: no leg caption keeps the title fallback")
  end)

  -- The absent watch runs for event pickups only; Light's Hope Chapel is one
  -- with two givers, and an orc in Orgrimmar is pointed at the second.
  H.it("the absent watch records the giver the step points at", function()
    local C = ns.Compat
    local saved = {
      unitExists = C.unitExists, unitNpcId = C.unitNpcId, unitName = C.unitName,
      nameplateUnits = C.nameplateUnits, inCombat = C.inCombat,
    }
    C.unitExists = function() return false end
    C.unitNpcId = function() return nil end
    C.unitName = function() return nil end
    C.nameplateUnits = function() return {} end
    C.inCombat = function() return false end
    TrueLevelCharDB = { unavailable = {}, confirmed = {}, guides = {} }
    ns.charDB = TrueLevelCharDB
    ns.Availability.resetSession()
    local w = at(20, ORGRIMMAR, 52.5, 73.7, {
      faction = "Horde", race = "Orc",
      events = { ["Scourge Invasion"] = true }, today = { month = 12, day = 10 },
    })
    local step = QD.makeStep("accept", LIGHTS_HOPE, w)
    local ok, err = pcall(function()
      H.eq(step.where.npc, "Argent Scout")
      for t = 0, ns.Availability.ABSENT_SECONDS + 4, 2 do
        ns.Availability.absentTick(step, w, t)
      end
    end)
    for k, v in pairs(saved) do
      C[k] = v
    end
    if not ok then
      error(err, 0)
    end
    local mark = ns.Availability.getMark(LIGHTS_HOPE)
    H.eq(mark and mark.via, "absent")
    H.eq(mark and mark.npc, ARGENT_SCOUT)
    H.eq(mark and mark.npcName, "Argent Scout")
    ns.Availability.resetSession()
  end)
end)
