-- 0.17.66 fix/route-legs: Gregg's level 26 priest Bram in Darkshire
-- (Duskwood 75,46). His stats records show the step that led: after
-- Worgen in the Woods (173) the pick was db-98461-t, the Unrequited Love
-- turn-in at Tarrel Rockweaver in Menethil (Wetlands), for 32 s; the arrow
-- caption said "Walk to flight master Darkshire > Fly to Ironforge" and
-- nothing else. He flew; on landing the pick was db-69-t, The Legend of
-- Stalvan at Innkeeper Farley in Goldshire, so the route turned round:
-- "Walk to flight master Ironforge > Fly to Stormwind > Run to Farley".
--
-- Cause: Planner.pickFocus. From Duskwood (backbone 8) a log zone behind
-- (Elwynn, 1) is skipped, so Wetlands (9) led; Ironforge is not on the
-- backbone, so from there every log zone counted and Elwynn won. Two
-- fixes: a log quest's place on the route is also its quest zone (the
-- Stalvan chain is a Duskwood chain that ends in Goldshire), and a city
-- stands where its home zone does (Ironforge = Dun Morogh).
local H = arg.harness
local ns = TrueLevel
local P = ns.Planner

local DUSKWOOD, ELWYNN, WETLANDS, IRONFORGE, STORMWIND, LOCH = 1431, 1429, 1437, 1455, 1453, 1432
local STALVAN, UNREQUITED = 69, 98461
-- An on-level Elwynn quest with no DB row: a true leftover (its place is Elwynn).
local LEFTOVER = 999601

local DARKSHIRE = { 75.0, 46.0 }

-- Real geometry: map percent to world yards from DB/MapBounds.lua (the
-- test mock's C_Map puts every map on one square).
local function withRealMaps(fn)
  local saved = C_Map
  local map = {}
  for k, v in pairs(saved) do
    map[k] = v
  end
  map.GetWorldPosFromMapPos = function(mapID, pos)
    local b = ns._QD.B[mapID]
    if not b then
      return saved.GetWorldPosFromMapPos(mapID, pos)
    end
    local fx, fy
    if pos.GetXY then
      fx, fy = pos:GetXY()
    else
      fx, fy = pos.x, pos.y
    end
    local left, right, top, bottom = b[2], b[3], b[4], b[5]
    return b[1], { x = top - fy * (top - bottom), y = left - fx * (left - right) }
  end
  C_Map = map
  local ok, err = pcall(fn)
  C_Map = saved
  if not ok then
    error(err, 0)
  end
end

local BRAM_TAXI = {
  ["sentinel hill"] = true, stormwind = true, thelsamar = true, ironforge = true,
  astranaar = true, darkshire = true, lakeshire = true,
}
local BRAM_SEEN = {
  ironforge = { mapID = IRONFORGE, x = 55.88598, y = 47.86513 },
  darkshire = { mapID = DUSKWOOD, x = 77.50368, y = 44.34711 },
}

local function bram(ids, mapID, x, y, extra)
  local log = {}
  for _, q in ipairs(ids or {}) do
    log[q] = { complete = true, objectives = {} }
  end
  local f = {
    level = 26, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = mapID or DUSKWOOD, x = x or DARKSHIRE[1], y = y or DARKSHIRE[2],
    onQuest = log, knownTaxi = BRAM_TAXI, seenTaxi = BRAM_SEEN,
  }
  for k, v in pairs(extra or {}) do
    f[k] = v
  end
  return ns.Snapshot.fromTest(f)
end

local function byMapOf(zones)
  local byMap = {}
  for mapID, list in pairs(zones) do
    byMap[mapID] = {}
    for i, s in ipairs(list) do
      byMap[mapID][i] = { step = { kind = s[1], quest = s[2], qlevel = 26, where = { mapID = mapID, x = 50, y = 50 } }, index = i }
    end
  end
  return byMap
end

local function focusFrom(mapID, zones, ids)
  return P.pickFocus(bram(ids, mapID), byMapOf(zones), ns.QuestDB.backbone("Alliance"))
end

local farley = { id = "db-69-t", kind = "turnin", quest = STALVAN, title = "The Legend of Stalvan",
  where = { mapID = ELWYNN, map = "Elwynn Forest", x = 43.8, y = 65.8, npc = "Innkeeper Farley" } }
local tarrel = { id = "db-98461-t", kind = "turnin", quest = UNREQUITED, title = "Unrequited Love",
  where = { mapID = WETLANDS, map = "Wetlands", x = 11.5, y = 52.2, npc = "Tarrel Rockweaver" } }

H.describe("0.17.66 route legs: the focus does not turn round in a city", function()
  local bramZones = { [ELWYNN] = { { "turnin", STALVAN } }, [WETLANDS] = { { "turnin", UNREQUITED } } }

  H.it("from Darkshire the Stalvan turn-in in Goldshire leads, not the Wetlands one", function()
    local focus, why = focusFrom(DUSKWOOD, bramZones, { STALVAN, UNREQUITED })
    H.eq(focus, ELWYNN, "focus " .. tostring(focus) .. " " .. tostring(why))
    H.eq(why, "log-zone")
  end)

  H.it("from Ironforge the same pick as from Darkshire", function()
    local focus = focusFrom(IRONFORGE, bramZones, { STALVAN, UNREQUITED })
    H.eq(focus, ELWYNN, "focus " .. tostring(focus))
  end)

  H.it("negative control: a true Elwynn leftover still does not pull Darkshire back", function()
    local zones = { [ELWYNN] = { { "turnin", LEFTOVER } }, [WETLANDS] = { { "turnin", UNREQUITED } } }
    local focus = focusFrom(DUSKWOOD, zones, { LEFTOVER, UNREQUITED })
    H.eq(focus, WETLANDS, "focus " .. tostring(focus))
  end)

  H.it("and landing in Ironforge on the way keeps that pick (Ironforge is Dun Morogh)", function()
    local zones = { [ELWYNN] = { { "turnin", LEFTOVER } }, [WETLANDS] = { { "turnin", UNREQUITED } } }
    local focus = focusFrom(IRONFORGE, zones, { LEFTOVER, UNREQUITED })
    H.eq(focus, WETLANDS, "focus " .. tostring(focus))
  end)

  H.it("Stormwind is Elwynn: an Elwynn leftover is not behind it", function()
    local zones = { [ELWYNN] = { { "turnin", LEFTOVER } }, [WETLANDS] = { { "turnin", UNREQUITED } } }
    H.eq(focusFrom(STORMWIND, zones, { LEFTOVER, UNREQUITED }), ELWYNN)
  end)
end)

H.describe("0.17.66 route legs: a fly caption says what it is for", function()
  H.it("the arrow's fly caption ends with the step it serves", function()
    local w = bram({ UNREQUITED })
    local advice = { kind = "taxi", origin = "Darkshire", node = "Thelsamar",
      originWhere = { mapID = DUSKWOOD, x = 77.5, y = 44.3 }, nodeWhere = { mapID = LOCH, x = 33.9, y = 50.9 } }
    local aim = ns.Travel.arrowStep({ current = tarrel, travel = advice }, w)
    H.eq(aim.travelCaption, "Walk to flight master Darkshire > Fly to Thelsamar > Turn in Unrequited Love")
  end)
end)

H.describe("0.17.66 route legs: runs go round the mountains", function()
  H.it("Darkshire to Tarrel Rockweaver flies to Thelsamar, not Ironforge", function()
    withRealMaps(function()
      local plan = ns.Travel.flightPlan(bram({ UNREQUITED }), tarrel)
      H.notNil(plan, "flying beats the run")
      H.eq(plan.origin, "Darkshire")
      H.eq(plan.node, "Thelsamar")
    end)
  end)

  H.it("a Dun Morogh / Loch Modan to Wetlands run goes through Dun Algaz", function()
    withRealMaps(function()
      local T = ns.Travel
      local straight = T.distance(IRONFORGE, 55.9, 47.9, WETLANDS, 11.5, 52.2)
      local run = T.runYards(IRONFORGE, 55.9, 47.9, WETLANDS, 11.5, 52.2)
      H.isTrue(run > straight + 1000, string.format("run %d straight %d", run, straight))
      -- Symmetric.
      local back = T.runYards(WETLANDS, 11.5, 52.2, IRONFORGE, 55.9, 47.9)
      H.isTrue(math.abs(back - run) < 1, "same both ways")
    end)
  end)

  H.it("negative control: other runs stay straight lines", function()
    withRealMaps(function()
      local T = ns.Travel
      local a = T.distance(DUSKWOOD, 75, 46, ELWYNN, 43.8, 65.8)
      H.eq(T.runYards(DUSKWOOD, 75, 46, ELWYNN, 43.8, 65.8), a)
      local w = T.distance(WETLANDS, 11.5, 52.2, WETLANDS, 50, 20)
      H.eq(T.runYards(WETLANDS, 11.5, 52.2, WETLANDS, 50, 20), w)
    end)
  end)

  H.it("negative control: without the pass the old Ironforge leg comes back", function()
    withRealMaps(function()
      local saved = ns.Travel.PASSES
      ns.Travel.PASSES = {}
      local ok, plan = pcall(ns.Travel.flightPlan, bram({ UNREQUITED }), tarrel)
      ns.Travel.PASSES = saved
      H.isTrue(ok, tostring(plan))
      H.eq(plan and plan.node, "Ironforge")
    end)
  end)

  H.it("with Thelsamar unknown, Ironforge is not advised: its walk to Menethil goes round", function()
    withRealMaps(function()
      local taxi = {}
      for k, v in pairs(BRAM_TAXI) do
        taxi[k] = v
      end
      taxi.thelsamar = nil
      local plan = ns.Travel.flightPlan(bram({ UNREQUITED }, nil, nil, nil, { knownTaxi = taxi }), tarrel)
      H.isTrue(not plan or plan.node ~= "Ironforge", plan and plan.node or "run")
    end)
  end)
end)

-- Bram's trainer record (spots as captured, a 7-spell list due at 26).
local function bramTrainer()
  local services = {}
  for i = 1, 7 do
    services[i] = { name = "Spell " .. i, rank = "Rank 2", level = 26, cost = 3600, state = "available" }
  end
  return {
    visit = 24, level = 24, services = services,
    spots = {
      [IRONFORGE] = { mapID = IRONFORGE, x = 26.89, y = 7.05, map = "Ironforge", npc = "High Priest Rohan" },
      [1426] = { mapID = 1426, x = 47.30, y = 52.15, map = "Dun Morogh", npc = "Maxan Anvol" },
      [STORMWIND] = { mapID = STORMWIND, x = 35.70, y = 63.41, map = "Stormwind City", npc = "Nara Meideros" },
    },
  }
end

local function trainerAt(mapID, x, y, current)
  local w = bram({ STALVAN }, mapID, x, y, { trainer = bramTrainer() })
  return ns.Trainer.planStep(w, ns.Progress.newEmpty(), current)
end

H.describe("0.17.66 route legs: the trainer that fits the route", function()
  H.it("in Ironforge with a Stormwind step beside the trainer: Train at Stormwind", function()
    withRealMaps(function()
      local cathedral = { id = "t-sw", kind = "turnin", quest = 999501, title = "Cathedral errand",
        where = { mapID = STORMWIND, map = "Stormwind City", x = 38.0, y = 62.0, npc = "Someone" } }
      local out = trainerAt(IRONFORGE, 55.9, 47.9, cathedral)
      H.notNil(out and out.step, "a step")
      H.eq(out.step.where.map, "Stormwind City")
      H.isFalse(out.inZone, "not the in-zone Ironforge trainer")
      H.isNil(out.offRoute, "on the route")
    end)
  end)

  H.it("Bram landed in Ironforge for Goldshire: the nearer detour is named, with its yards", function()
    withRealMaps(function()
      local out = trainerAt(IRONFORGE, 55.9, 47.9, farley)
      H.notNil(out and out.step, "a step")
      -- Rohan is 314 yd from the Ironforge master (628 there and back);
      -- Nara Meideros adds about 900 yd to the Stormwind leg.
      local T = ns.Travel
      local segs = T.walkSegments(bram({ STALVAN }, IRONFORGE, 55.9, 47.9), farley)
      H.eq(#segs, 2, "walk to the master, then from Stormwind")
      local rohan = T.detour(segs, { mapID = IRONFORGE, x = 26.89, y = 7.05 })
      local nara = T.detour(segs, { mapID = STORMWIND, x = 35.70, y = 63.41 })
      H.isTrue(rohan < nara, string.format("rohan %d nara %d", rohan, nara))
      H.eq(out.step.where.map, "Ironforge")
      H.notNil(out.offRoute, "off the route, so the line says so")
      local line = ns.Display.trainLine({ train = out })
      H.isTrue(line:find("^Train at Ironforge: 7 new spells") ~= nil, line)
      H.isTrue(line:find("%(%d+ yd off your route%)$") ~= nil, line)
    end)
  end)

  H.it("negative control: from Darkshire to Goldshire no recorded trainer is near: none is named", function()
    withRealMaps(function()
      local out = trainerAt(DUSKWOOD, DARKSHIRE[1], DARKSHIRE[2], farley)
      H.notNil(out)
      H.isNil(out.step)
      H.eq(ns.Display.trainLine({ train = out }), "Train: 7 new spells: Spell 1 (Rank 2), Spell 2 (Rank 2), Spell 3 (Rank 2), Spell 4 (Rank 2), +3 more (2g 52s)")
    end)
  end)

  H.it("negative control: in Ironforge with an Ironforge step the Ironforge trainer stays", function()
    withRealMaps(function()
      local forge = { id = "t-if", kind = "turnin", quest = 999502, title = "Forge errand",
        where = { mapID = IRONFORGE, map = "Ironforge", x = 30.0, y = 12.0, npc = "Someone" } }
      local out = trainerAt(IRONFORGE, 55.9, 47.9, forge)
      H.eq(out.step.where.map, "Ironforge")
      H.isTrue(out.inZone)
      H.isNil(out.offRoute)
    end)
  end)
end)

-- Review fix: Cleanup read the player's place with backboneIndex, which is
-- nil in a capital, so the "not on route" verdict vanished there.
H.describe("0.17.66 route legs: capitals stand where their home zone does", function()
  local MARK = 2821 -- The Mark of Quality, Feralas, level 46 (Kalimdor)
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
  local function verdictAt(id, level, mapID)
    local w = ns.Snapshot.fromTest({
      level = level, faction = "Alliance", race = "Human", class = "WARRIOR",
      mapID = mapID, onQuest = { [id] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 1 } } } },
    })
    return ns.Cleanup.verdict(id, w, {}, nil)
  end

  H.it("Cleanup gives the same answer from Ironforge as from Dun Morogh", function()
    withSettings(function()
      for _, case in ipairs({ { MARK, 30 } }) do
        local home = { verdictAt(case[1], case[2], 1426) }
        local city = { verdictAt(case[1], case[2], IRONFORGE) }
        H.notNil(home[1], "Dun Morogh gives a continent reason")
        H.eq(city[1], home[1])
        H.eq(city[2], home[2])
      end
    end)
  end)

  H.it("negative control: the raw backbone index of a capital is nil (what Cleanup used to read)", function()
    local bb = ns.QuestDB.backbone("Alliance")
    H.isNil(P.backboneIndex(bb, IRONFORGE))
    H.notNil(P.standIndex(bb, IRONFORGE))
    H.eq(P.standIndex(bb, IRONFORGE), P.backboneIndex(bb, 1426))
  end)

  H.it("every capital city in the map names has a CITY_ZONE entry", function()
    local capitals = {
      ["Stormwind City"] = true, ["Ironforge"] = true, ["Darnassus"] = true,
      ["Orgrimmar"] = true, ["Thunder Bluff"] = true, ["Undercity"] = true,
    }
    local seen = 0
    for id, name in pairs(ns._QD.mapName) do
      if capitals[name] then
        seen = seen + 1
        H.notNil(P.CITY_ZONE[id], name .. " (" .. id .. ") has no CITY_ZONE entry")
      end
    end
    H.eq(seen, 6)
    for id = 1453, 1458 do
      H.notNil(P.CITY_ZONE[id], "map " .. id)
    end
  end)
end)
