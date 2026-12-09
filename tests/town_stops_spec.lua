-- 0.17.35 fix/town-turnins: Gregg's level 6 dwarf priest in Kharanos had
-- "Beer Basted Boar Ribs" (384) ready for Ragnar Thunderbrew a few yards
-- off, and town pickups (Stocking Jetsteam, The Grizzled Den, Ammo for
-- Rumbleshot) around the airfield. He had just taken "Flintfire's
-- Shipment" (98321) from Tognus Flintfire; its yetis are in the Grizzled
-- Den, outside town. The main step became "Complete Flintfire's
-- Shipment": the aimed cave edge sat inside the 180 yd nearby band with
-- the turn-in, and won on distance. In a town, ready turn-ins and
-- required pickups there now come before objectives outside it.
local H = arg.harness
local ns = TrueLevel

local DUN_MOROGH = 1426
local RIBS = 384 -- ready, ender Ragnar Thunderbrew (46.8, 52.4)
local FLINTFIRE = 98321 -- 0/8, area 40.9, 47.9 (Grizzled Den)
local DAWN = 99158 -- ready, ender Father Gavin, far outside town
local HERBALISM = 96055 -- ready, trainer far off
local SKINNING = 96056
local TOWN_PICKUPS = { 317, 313, 5541 } -- Stocking Jetsteam, Grizzled Den, Ammo

local TOGNUS = { 45.3, 51.9 } -- where Flintfire's Shipment is accepted
local REPORTED = { 46.4, 52.3 } -- Gregg's reported spot, by Ragnar

local function resetChar()
  TrueLevelCharDB = { unavailable = {}, confirmed = {}, guides = {} }
  ns.charDB = TrueLevelCharDB
  ns.Availability.resetSession()
end

local function log(fields)
  fields = fields or {}
  return {
    [RIBS] = { complete = true, objectives = {} },
    [FLINTFIRE] = {
      complete = false,
      objectives = { { text = "Flintfire's Shipment: 0/8", type = "item", finished = false, numFulfilled = 0, numRequired = 8 } },
    },
    [DAWN] = { complete = true, objectives = {} },
    [HERBALISM] = { complete = true, objectives = {} },
    [SKINNING] = { complete = true, objectives = {} },
  }
end

local function at(pos, timers)
  return ns.Snapshot.fromTest({
    level = 6, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = DUN_MOROGH, zone = "Dun Morogh", x = pos[1], y = pos[2],
    -- 400 Tools for Steelgrill is not in Gregg's list: done.
    completed = { [95998] = true, [400] = true },
    onQuest = log(),
    skills = { herbalism = true, skinning = true },
    questTimers = timers,
  })
end

local function guide()
  return ns.Registry.pickDefault({ faction = "Alliance", race = "Dwarf", level = 6, class = "PRIEST" })
end

local function plan(w)
  return ns.Planner.plan(guide(), w, ns.Progress.newEmpty())
end

local function describe(step)
  return step and (tostring(step.kind) .. " " .. tostring(step.quest) .. " " .. tostring(step.title or step.text)) or "nil"
end

-- The full rank order, for the order checks (whyList is capped).
local function rankOrder(w)
  local saved = ns.Planner.WHY_LIMIT
  ns.Planner.WHY_LIMIT = 200
  local ok, p = pcall(plan, w)
  ns.Planner.WHY_LIMIT = saved
  if not ok then
    error(p, 0)
  end
  return p
end

local function indexOf(list, quest, kind)
  for i = 1, #list do
    if list[i].quest == quest and list[i].kind == kind then
      return i
    end
  end
  return nil
end

-- Runs fn with the Kharanos innkeeper row removed: Kharanos is no town.
local function withoutKharanosInn(fn)
  local keepers = ns.TravelDB.innkeepers
  local saved = keepers["Kharanos"]
  keepers["Kharanos"] = nil
  local ok, err = pcall(fn)
  keepers["Kharanos"] = saved
  if not ok then
    error(err, 0)
  end
end

H.describe("0.17.35 town turn-ins and pickups before objectives outside town", function()
  H.it("Kharanos is the town at both spots, and the Grizzled Den is outside it", function()
    resetChar()
    for _, pos in ipairs({ TOGNUS, REPORTED }) do
      local town = ns.Planner.currentTown(at(pos), DUN_MOROGH)
      H.eq(town and town.name, "Kharanos")
    end
  end)

  H.it("at Tognus: the Ribs turn-in first, then the town pickups, then Flintfire's Shipment", function()
    resetChar()
    for _, pos in ipairs({ TOGNUS, REPORTED }) do
      local p = rankOrder(at(pos))
      H.eq(p.current and p.current.quest, RIBS, "current " .. describe(p.current))
      H.eq(p.current and p.current.kind, "turnin")
      H.isTrue(p.next ~= nil and p.next.kind == "accept", "next " .. describe(p.next))
      local list = p.whyList
      local flint = indexOf(list, FLINTFIRE, "complete")
      H.notNil(flint, "Flintfire's Shipment is ranked")
      for _, q in ipairs(TOWN_PICKUPS) do
        local i = indexOf(list, q, "accept")
        H.notNil(i, "pickup " .. q .. " is ranked")
        H.isTrue(i < flint, "pickup " .. q .. " (" .. tostring(i) .. ") before Flintfire (" .. flint .. ")")
      end
      -- Every town stop is ahead of the objective, nearest first.
      local lastYards = -1
      for i = 1, flint - 1 do
        H.isTrue(list[i].kind == "turnin" or list[i].kind == "accept", "row " .. i .. " " .. tostring(list[i].title))
        if list[i].weight >= 1 then
          H.isTrue(list[i].yards >= lastYards, "nearest first at row " .. i)
          lastYards = list[i].yards
        end
      end
      H.isTrue((p.whyPick or ""):find("Town stops first", 1, true) ~= nil, "whyPick " .. tostring(p.whyPick))
    end
  end)

  H.it("a far turn-in is never a town stop (no pull across the zone)", function()
    resetChar()
    local w = at(TOGNUS)
    local town = ns.Planner.currentTown(w, DUN_MOROGH)
    local list = rankOrder(w).whyList
    local dawn = indexOf(list, DAWN, "turnin")
    local flint = indexOf(list, FLINTFIRE, "complete")
    H.notNil(dawn)
    H.isTrue(dawn > flint, "Dawn in the Mountains (" .. tostring(dawn) .. ") after Flintfire (" .. tostring(flint) .. ")")
    local step = { kind = "turnin", quest = DAWN, where = { mapID = DUN_MOROGH, x = 59.0, y = 50.0 } }
    H.isFalse(ns.Planner.isTownStop(step, w, town))
  end)

  H.it("a timed quest still beats the town turn-ins", function()
    resetChar()
    local p = plan(at(TOGNUS, { [FLINTFIRE] = 300 }))
    H.eq(p.current and p.current.quest, FLINTFIRE, "current " .. describe(p.current))
    H.isTrue(p.current and p.current.timed or false)
  end)

  H.it("negative control: with no town, the old order is unchanged (Flintfire leads)", function()
    resetChar()
    withoutKharanosInn(function()
      local w = at(TOGNUS)
      H.isNil(ns.Planner.currentTown(w, DUN_MOROGH))
      local p = plan(w)
      H.eq(p.current and p.current.quest, FLINTFIRE, "current " .. describe(p.current))
      H.isFalse((p.whyPick or ""):find("Town stops first", 1, true) ~= nil)
    end)
  end)

  H.it("negative control: out in the wilds no town is found and weights pass through", function()
    resetChar()
    local w = at({ 40.0, 48.0 }) -- in the Grizzled Den area
    H.isNil(ns.Planner.currentTown(w, DUN_MOROGH))
    local e = { step = { kind = "turnin", quest = RIBS, where = { mapID = DUN_MOROGH, x = 46.8, y = 52.4 } }, weight = 50, yards = 300 }
    H.eq(ns.Planner.townWeight(e, w, nil), 50)
  end)

  -- Gregg's request: hubs without an inn count as towns. At Anvilmar,
  -- Sten Stoutarm, Balir Frosthammer and Yori Crackhelm make a hub.
  -- From 31.0, 74.0 the boar edge (82 yd) is nearer than the two ready
  -- turn-ins (120 yd), so without the hub the boars lead.
  local OUTFITTERS, NEW_THREAT, BOARS = 179, 170, 183
  local function anvilmar()
    return ns.Snapshot.fromTest({
      level = 4, class = "WARRIOR", race = "Dwarf", faction = "Alliance",
      mapID = DUN_MOROGH, zone = "Dun Morogh", x = 31.0, y = 74.0, completed = {},
      onQuest = {
        [OUTFITTERS] = { complete = true, objectives = {} },
        [NEW_THREAT] = { complete = true, objectives = {} },
        [BOARS] = {
          complete = false,
          objectives = { { text = "Small Crag Boar slain: 0/12", type = "monster", finished = false, numFulfilled = 0, numRequired = 12 } },
        },
      },
    })
  end
  local function anvilmarPlan()
    local g = ns.Registry.pickDefault({ faction = "Alliance", race = "Dwarf", level = 4, class = "WARRIOR" })
    return ns.Planner.plan(g, anvilmar(), ns.Progress.newEmpty())
  end

  H.it("Anvilmar (no inn) is a hub town: its ready turn-ins come before the boars", function()
    resetChar()
    ns.Planner.resetTownCaches()
    local town = ns.Planner.currentTown(anvilmar(), DUN_MOROGH)
    H.notNil(town, "a hub town at Anvilmar")
    H.isTrue(town.key:find("^hub:") ~= nil, "key " .. tostring(town and town.key))
    H.eq(town.radius, ns.Planner.HUB_TOWN_YARDS)
    local p = anvilmarPlan()
    H.eq(p.current and p.current.kind, "turnin", "current " .. describe(p.current))
    H.isTrue(p.current.quest == OUTFITTERS or p.current.quest == NEW_THREAT, "current " .. describe(p.current))
    H.eq(p.next and p.next.kind, "turnin", "next " .. describe(p.next))
    H.isTrue((p.whyPick or ""):find("Town stops first (2 nearby)", 1, true) ~= nil, "whyPick " .. tostring(p.whyPick))
  end)

  H.it("negative control: with no hubs the nearer boar edge leads at Anvilmar", function()
    resetChar()
    local saved = ns.Planner.HUB_MIN_NPCS
    ns.Planner.HUB_MIN_NPCS = 99
    ns.Planner.resetTownCaches()
    local ok, err = pcall(function()
      H.isNil(ns.Planner.currentTown(anvilmar(), DUN_MOROGH))
      local p = anvilmarPlan()
      H.eq(p.current and p.current.quest, BOARS, "current " .. describe(p.current))
    end)
    ns.Planner.HUB_MIN_NPCS = saved
    ns.Planner.resetTownCaches()
    if not ok then
      error(err, 0)
    end
  end)

  -- A synthetic quest DB: NPCs 1..4 stand within a few yards of 60, 60
  -- on Dun Morogh, each giving one quest.
  local function withGivers(n, races, fn)
    local QD = ns._QD
    local Q, N = {}, {}
    for i = 1, n do
      Q[900000 + i] = { "Hub quest " .. i, 5, 1, races, 0, DUN_MOROGH, 0, 0, { 800000 + i }, nil, nil, { 800000 + i } }
      N[800000 + i] = { "Giver " .. i, { { DUN_MOROGH, { { 60 + i * 0.1, 60 } } } } }
    end
    ns._QD = setmetatable({ Q = Q, N = N, O = {}, I = {} }, { __index = QD })
    ns.Planner.resetTownCaches()
    local ok, err = pcall(fn)
    ns._QD = QD
    ns.Planner.resetTownCaches()
    if not ok then
      error(err, 0)
    end
  end
  local function hubsNear(x, y)
    local found = {}
    for _, hub in ipairs(ns.Planner.questHubs(DUN_MOROGH)) do
      if math.abs(hub.x - x) < 1 and math.abs(hub.y - y) < 1 then
        found[#found + 1] = hub
      end
    end
    return found
  end

  H.it("three quest NPCs make a hub; two alone do not (negative control)", function()
    withGivers(3, 0, function()
      local hubs = hubsNear(60.2, 60)
      H.eq(#hubs, 1)
      H.eq(#hubs[1].npcs, 3)
      H.isNil(hubs[1].side, "a both-sides hub")
    end)
    withGivers(2, 0, function()
      H.eq(#hubsNear(60.2, 60), 0)
    end)
  end)

  H.it("in combat with no hub cache there is no hub and no error; out of combat the hub appears", function()
    withGivers(3, 0, function()
      _G.MockPlayer = _G.MockPlayer or {}
      local saved = _G.MockPlayer.combat
      _G.MockPlayer.combat = true
      local ok, err = pcall(function()
        H.eq(#hubsNear(60.2, 60), 0, "no hub while in combat")
      end)
      _G.MockPlayer.combat = saved
      if not ok then
        error(err, 0)
      end
      H.eq(#hubsNear(60.2, 60), 1, "hub built on the next out-of-combat plan")
    end)
  end)

  H.it("a hub whose givers are all Horde-only is no town for an Alliance player", function()
    withGivers(3, 178, function()
      local hubs = hubsNear(60.2, 60)
      H.eq(#hubs, 1)
      H.eq(hubs[1].side, "Horde")
      local w = ns.Snapshot.fromTest({
        level = 10, class = "WARRIOR", race = "Dwarf", faction = "Alliance",
        mapID = DUN_MOROGH, zone = "Dun Morogh", x = 60.2, y = 60.0,
      })
      H.isNil(ns.Planner.currentTown(w, DUN_MOROGH))
    end)
  end)

  -- Review should-fix: the town only existed within TOWN_YARDS, so a step
  -- across the line flipped the weights and the arrow. Walk west from
  -- Tognus past the 250 yd line; the Ribs turn-in holds to 300 yd.
  H.it("walking across the town line does not flip the pick (exit pad)", function()
    resetChar()
    local progress = ns.Progress.newEmpty()
    local p = ns.Planner.plan(guide(), at(TOGNUS), progress)
    H.eq(p.current and p.current.quest, RIBS, "start " .. describe(p.current))
    H.eq(progress.lastTownAnchor, "inn:Kharanos")
    progress.lastStepId = p.current.id
    local belm = ns.Planner.currentTown(at(TOGNUS), DUN_MOROGH).where
    local crossed = false
    for x = 44.0, 38.0, -0.1 do
      local w = at({ x, 52.5 })
      local d = ns.Planner.stepYards({ where = belm }, w)
      if d > ns.Planner.TOWN_YARDS + 45 then -- a step short of the pad edge
        break
      end
      local step = ns.Planner.plan(guide(), w, progress)
      -- Nearest-first may hand over to another town stop on the west
      -- side; what must not happen is a drop out of the town rule.
      local where = string.format("at %.1f (%d yd): %s", x, d, describe(step.current))
      H.isTrue(step.current and (step.current.kind == "turnin" or step.current.kind == "accept"), where)
      H.eq(progress.lastTownAnchor, "inn:Kharanos", where)
      progress.lastStepId = step.current and step.current.id
      if d > ns.Planner.TOWN_YARDS then
        crossed = true
        -- Control: the same spot without the anchor is outside town.
        H.isNil(ns.Planner.currentTown(w, DUN_MOROGH), "no town without the anchor")
        H.eq(ns.Planner.currentTown(w, DUN_MOROGH, "inn:Kharanos").key, "inn:Kharanos")
      end
    end
    H.isTrue(crossed, "the walk crossed the 250 yd line")
    -- Past the pad the town ends even for its own anchor.
    local beyond = at({ 39.0, 52.5 })
    H.isTrue(ns.Planner.stepYards({ where = belm }, beyond) > ns.Planner.TOWN_YARDS + ns.Planner.TOWN_EXIT_PAD)
    H.isNil(ns.Planner.currentTown(beyond, DUN_MOROGH, "inn:Kharanos"))
  end)

  H.it("a town stop more than 300 yd from you is not a town stop", function()
    resetChar()
    local w = at(TOGNUS)
    local town = ns.Planner.currentTown(w, DUN_MOROGH)
    -- 240 yd east of Belm: inside town, but far from a player in the west.
    local farSide = { kind = "turnin", quest = RIBS, where = { mapID = DUN_MOROGH, x = 52.3, y = 52.5 } }
    H.isTrue(ns.Planner.stepYards({ where = farSide.where }, town.where) <= ns.Planner.TOWN_YARDS)
    local west = at({ 43.5, 52.5 })
    H.isTrue(ns.Planner.stepYards(farSide, west) > ns.Planner.TOWN_STOP_MAX_YARDS)
    H.isFalse(ns.Planner.isTownStop(farSide, west, town))
    H.isTrue(ns.Planner.isTownStop(farSide, at({ 50.0, 52.5 }), town))
  end)
end)
