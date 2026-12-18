-- feat/learn-flightpath: Gregg's level 28 Alliance priest stood at Refuge
-- Pointe (Arathi Highlands 45.7, 46.2) beside the gryphon master, a node
-- he had not learned. The step was the Cleansing the Eye turn-in at
-- Archbishop Benedictus in Stormwind, and the route said "Walk to flight
-- master Menethil Harbor > Fly to Stormwind", 3080 yd away, because only
-- nodes captured on TAXIMAP_OPENED counted. Talking to an own-faction
-- master learns its node for free, so an unlearned master within
-- Travel.LEARN_RADIUS may start the flight; it is never a landing node.
local H = arg.harness
local ns = TrueLevel
local T = ns.Travel

local ARATHI, STORMWIND, WETLANDS = 1417, 1453, 1437
local REFUGE = { 45.7, 46.2 }

-- Real geometry: map percent to world yards from DB/MapBounds.lua (the
-- test mock's C_Map puts every map on one square). Same formula as
-- tests/route_legs_spec.lua and QuestDB pctToWorld.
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

local function priestTaxi()
  return {
    ["sentinel hill"] = true, stormwind = true, ["menethil harbor"] = true, thelsamar = true,
    ironforge = true, astranaar = true, darkshire = true, lakeshire = true,
  }
end

local function priest(x, y, extra)
  local f = {
    level = 28, class = "PRIEST", race = "Human", faction = "Alliance",
    mapID = ARATHI, x = x or REFUGE[1], y = y or REFUGE[2], knownTaxi = priestTaxi(),
  }
  for k, v in pairs(extra or {}) do
    f[k] = v
  end
  return ns.Snapshot.fromTest(f)
end

local cleansing = { id = "cleansing-t", kind = "turnin", title = "Cleansing the Eye",
  where = { mapID = STORMWIND, map = "Stormwind City", x = 50.3, y = 45.4, npc = "Archbishop Benedictus" } }

local LEARN_CAPTION = "Talk to the flight master (learn Refuge Pointe) > Fly to Stormwind > Turn in Cleansing the Eye"

-- The window's caption and the arrow's caption for a plan.
local function captions(w, plan)
  local adv = { kind = "taxi", node = plan.node, origin = plan.origin, learn = plan.learn,
    originWhere = plan.originWhere, nodeWhere = plan.nodeWhere }
  local legs = T.legCaption(T.legs(adv, cleansing))
  local aim = T.arrowStep({ current = cleansing, travel = adv }, w)
  return legs, aim
end

H.describe("learn flight path: an unlearned master beside you starts the flight", function()
  H.it("Refuge Pointe: origin Refuge Pointe, node Stormwind, learn caption", function()
    withRealMaps(function()
      local w = priest()
      local plan = T.flightPlan(w, cleansing)
      H.notNil(plan, "flying beats the run")
      H.eq(plan.origin, "Refuge Pointe")
      H.eq(plan.node, "Stormwind")
      H.isTrue(plan.learn, "origin is to be learned")
      local legs, aim = captions(w, plan)
      H.eq(legs, "Talk to the flight master (learn Refuge Pointe) > Fly to Stormwind > Run to Archbishop Benedictus")
      H.eq(aim.travelCaption, LEARN_CAPTION)
      H.eq(aim.where.mapID, ARATHI)
      H.isTrue(math.abs(aim.where.x - 45.8) < 0.01 and math.abs(aim.where.y - 46.1) < 0.01, "arrow at the master")
    end)
  end)

  H.it("the planner's advice carries the learn caption to the window", function()
    withRealMaps(function()
      local w = priest()
      local adv = ns.Planner.travelAdvice(w, cleansing, {})
      H.notNil(adv, "advice")
      H.eq(adv.kind, "taxi")
      H.isTrue(adv.learn, "learn flag reaches the advice")
      H.isTrue(adv.caption:find("^Talk to the flight master %(learn Refuge Pointe%) > Fly to Stormwind > ", 1) ~= nil, adv.caption)
    end)
  end)

  H.it("negative control: with the radius at 0 the old Menethil route comes back", function()
    withRealMaps(function()
      local saved = T.LEARN_RADIUS
      T.LEARN_RADIUS = 0
      local ok, plan = pcall(T.flightPlan, priest(), cleansing)
      T.LEARN_RADIUS = saved
      H.isTrue(ok, tostring(plan))
      H.notNil(plan, "a known-node flight still applies")
      H.neq(plan.origin, "Refuge Pointe")
      H.isNil(plan.learn)
    end)
  end)

  H.it("1000 yd from the unlearned master it is not offered", function()
    withRealMaps(function()
      -- 1000 yd due east of the master along the map's x axis.
      local b = ns._QD.B[ARATHI]
      local width = math.abs(b[3] - b[2])
      local x = 45.8 + 1000 / width * 100
      local w = priest(x, 46.1)
      local d = T.distance(ARATHI, x, 46.1, ARATHI, 45.8, 46.1)
      H.isTrue(math.abs(d - 1000) < 1, "test spot is 1000 yd away: " .. tostring(d))
      H.isNil(T.learnableNode(w))
      local plan = T.flightPlan(w, cleansing)
      H.isTrue(not plan or (plan.origin ~= "Refuge Pointe" and not plan.learn), plan and plan.origin or "run")
    end)
  end)

  H.it("an unlearned node is never a landing node", function()
    withRealMaps(function()
      -- Stormwind unknown: the landing must be another known node, never
      -- Stormwind and never Refuge Pointe.
      local taxi = priestTaxi()
      taxi.stormwind = nil
      local plan = T.flightPlan(priest(nil, nil, { knownTaxi = taxi }), cleansing)
      H.isTrue(not plan or (plan.node ~= "Stormwind" and plan.node ~= "Refuge Pointe"), plan and plan.node or "run")
      -- Standing at Menethil (known) beside nothing unlearned, a step at
      -- Refuge Pointe never lands on Refuge Pointe.
      local atRefuge = { id = "rp", kind = "goto", title = "Refuge Pointe",
        where = { mapID = ARATHI, x = 45.8, y = 46.1 } }
      local from = priest(nil, nil, { mapID = STORMWIND, x = 66.3, y = 62.1 })
      local p2 = T.flightPlan(from, atRefuge)
      H.isTrue(not p2 or p2.node ~= "Refuge Pointe", p2 and p2.node or "run")
    end)
  end)

  H.it("a learned-only list cannot fly with a single known node beside an unlearned one", function()
    withRealMaps(function()
      -- One known node (Stormwind) plus Refuge Pointe to learn: Refuge
      -- Pointe to Stormwind is a valid flight.
      local plan = T.flightPlan(priest(nil, nil, { knownTaxi = { stormwind = true } }), cleansing)
      H.notNil(plan, "learn + one known node is enough")
      H.eq(plan.origin, "Refuge Pointe")
      H.eq(plan.node, "Stormwind")
      -- Negative control: nothing known means nowhere to land.
      H.isNil(T.flightPlan(priest(nil, nil, { knownTaxi = {} }), cleansing))
    end)
  end)

  H.it("once TAXIMAP_OPENED captures Refuge Pointe the caption is the normal one", function()
    withRealMaps(function()
      local C = ns.Compat
      local savedNodes, savedDB = C.taxiNodes, ns.charDB
      ns.charDB = { knownTaxi = priestTaxi() }
      C.taxiNodes = function()
        return {
          { name = "Refuge Pointe, Arathi", known = true },
          { name = "Stormwind, Elwynn", known = true },
        }
      end
      local ok, err = pcall(function()
        -- The snapshot shares the saved table, as Travel.fillWorld does.
        local w = priest(nil, nil, { knownTaxi = ns.charDB.knownTaxi })
        H.isTrue(T.flightPlan(w, cleansing).learn, "before: learn")
        H.isTrue(T.captureTaxi() >= 1, "captured")
        H.isTrue(ns.charDB.knownTaxi["refuge pointe"], "Refuge Pointe known")
        -- Same world table (cached scan) and a fresh one both drop learn.
        for _, ww in ipairs({ w, priest(nil, nil, { knownTaxi = ns.charDB.knownTaxi }) }) do
          H.isNil(T.learnableNode(ww))
          local plan = T.flightPlan(ww, cleansing)
          H.eq(plan.origin, "Refuge Pointe")
          H.isNil(plan.learn)
          local _, aim = captions(ww, plan)
          H.eq(aim.travelCaption, "Walk to flight master Refuge Pointe > Fly to Stormwind > Turn in Cleansing the Eye")
        end
      end)
      C.taxiNodes, ns.charDB = savedNodes, savedDB
      if not ok then
        error(err, 0)
      end
    end)
  end)

  H.it("a Horde master is never used for an Alliance character", function()
    withRealMaps(function()
      -- Standing on Hammerfall's master (Horde, Arathi 73.1, 32.7).
      local w = priest(73.1, 32.7)
      H.isNil(T.learnableNode(w))
      local plan = T.flightPlan(w, cleansing)
      H.isTrue(not plan or (plan.origin ~= "Hammerfall" and not plan.learn), plan and plan.origin or "run")
      -- Negative control: a Horde character there does get Hammerfall.
      local horde = priest(73.1, 32.7, { faction = "Horde", race = "Orc", knownTaxi = {} })
      local n = T.learnableNode(horde)
      H.eq(n and n.name, "Hammerfall")
    end)
  end)

  H.it("no two listed masters of one faction are within the radius of each other", function()
    withRealMaps(function()
      local rows = ns.TravelDB.flightMasters
      for i = 1, #rows do
        for j = i + 1, #rows do
          local a, b = rows[i], rows[j]
          if a[2] == b[2] then
            local d = T.distance(a[3], a[4], a[5], b[3], b[4], b[5])
            H.isTrue(not d or d > T.LEARN_RADIUS, a[1] .. " / " .. b[1] .. " " .. tostring(d))
          end
        end
      end
    end)
  end)
end)
