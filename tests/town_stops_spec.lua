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
end)
