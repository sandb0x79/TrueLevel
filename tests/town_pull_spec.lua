-- 0.17.57 fix/in-area-beats-town-pickup: Gregg's level 23 priest, solo,
-- stood at Duskwood 81.55, 52.15 among the Venom Web spiders, looting for
-- The Totem of Infliction (101). TrueLevel said "Pick up Seasoned Wolf
-- Kabobs" from Chef Grual (73.8, 43.5), 261 yd back in Darkshire: the
-- Darkshire innkeeper is 249 yd from that spot, so the 0.17.35 town rule
-- (radius 250, 300 with the exit pad) still called him "in town" and put
-- the required pickup first. Town stops now lead only until you are out
-- working: once you stand in an objective's area, or have made objective
-- progress since the town stops led, the town waits for the next pass.
local H = arg.harness
local ns = TrueLevel

local DUSKWOOD = 1431
local KABOBS = 90 -- Chef Grual, Darkshire
-- The Totem of Infliction (101) under an id the quest DB does not hold,
-- so the DB circles (none in east Duskwood at level 23) do not replace
-- the spider area under test.
local TOTEM = 9900101
local GRUAL = { 73.8, 43.5 }
local SPIDERS = { 81.55, 52.15 } -- Gregg's spot, 249 yd from the innkeeper
local PAD_SPOT = { 81.0, 55.5 } -- 278 yd: only the exit pad keeps the town
local EDGE_OF_TOWN = { 80.5, 49.5 } -- 200 yd from the inn, 211 from Grual, outside the area
-- Outside the town core (200 yd) and the spider area: 244 yd from the
-- inn, 251 from Grual.
local OUTER_TOWN = { 82.6, 48.0 }
local BY_THE_INN = { 74.5, 44.5 } -- 16 yd from Innkeeper Trelayne (73.9, 44.4)
-- Kharanos-style: a kill area centred out of town whose circle reaches
-- the inn (centre 274 yd from it, radius 10 map percent).
local INN_AREA = { ns.Areas.packCluster(DUSKWOOD, 84.0, 46.0, 10.0, 22, 24) }

-- The live client measures Duskwood at 2700 x 1800 yd; the offline
-- fallback (40 yd a percent) would put Gregg's spot outside the town.
local realDistance
local function useDuskwoodYards()
  realDistance = ns.Compat.worldDistance
  ns.Compat.worldDistance = function(a, ax, ay, b, bx, by)
    b = b or a
    if a == DUSKWOOD and b == DUSKWOOD and ax and bx then
      local dx, dy = (ax - bx) / 100 * 2700, (ay - by) / 100 * 1800
      return math.sqrt(dx * dx + dy * dy)
    end
    return realDistance(a, ax, ay, b, bx, by)
  end
end
local function restoreYards()
  ns.Compat.worldDistance = realDistance
end

local function resetChar()
  TrueLevelCharDB = { unavailable = {}, confirmed = {}, guides = {} }
  ns.charDB = TrueLevelCharDB
  ns.Availability.resetSession()
end

-- The spider area of the Totem, with Gregg's spot inside it.
local SPIDER_AREA = { ns.Areas.packCluster(DUSKWOOD, 82.0, 54.0, 3.0, 22, 24) }

local function guide(area)
  return {
    id = "test-town-pull",
    title = "Town pull",
    faction = "Alliance",
    steps = {
      { id = "kabobs-a", kind = "accept", quest = KABOBS, title = "Seasoned Wolf Kabobs", text = "Pick up Seasoned Wolf Kabobs.",
        where = { mapID = DUSKWOOD, x = GRUAL[1], y = GRUAL[2], npc = "Chef Grual" } },
      { id = "totem-c", kind = "complete", quest = TOTEM, title = "The Totem of Infliction", text = "Complete The Totem of Infliction.",
        where = { mapID = DUSKWOOD, x = 82.0, y = 54.0 }, area = area or SPIDER_AREA },
    },
  }
end

local function venom(n)
  return {
    [TOTEM] = {
      complete = false,
      objectives = {
        { text = "Ghoul Fang: 0/10", type = "item", finished = false, numFulfilled = 0, numRequired = 10 },
        { text = "Vial of Spider Venom: " .. n .. "/5", type = "item", finished = false, numFulfilled = n, numRequired = 5 },
        { text = "Skeleton Finger: 10/10", type = "item", finished = true, numFulfilled = 10, numRequired = 10 },
      },
    },
  }
end

local function at(pos, n, timers)
  return ns.Snapshot.fromTest({
    level = 23, class = "PRIEST", race = "Human", faction = "Alliance",
    mapID = DUSKWOOD, zone = "Duskwood", x = pos[1], y = pos[2],
    completed = {}, onQuest = venom(n or 3), questTimers = timers,
  })
end

local function describe(step)
  return step and (tostring(step.kind) .. " " .. tostring(step.quest)) or "nil"
end

local function isTownWhy(p)
  return (p.whyPick or ""):find("Town stops first", 1, true) ~= nil
    or (p.whyPick or ""):find("Town pickups first", 1, true) ~= nil
end

-- Runs fn with Duskwood yards, always restoring them.
local function inDuskwood(fn)
  return function()
    resetChar()
    useDuskwoodYards()
    local ok, err = pcall(fn)
    restoreYards()
    if not ok then
      error(err, 0)
    end
  end
end

H.describe("0.17.57 in the objective area, a town pickup behind you waits", function()
  H.it("Gregg's spot is in Darkshire's town radius and inside the spider area", inDuskwood(function()
    local w = at(SPIDERS)
    local town = ns.Planner.currentTown(w, DUSKWOOD)
    H.eq(town and town.name, "Darkshire")
    H.isTrue(ns.Areas.inArea(SPIDER_AREA, w.x, w.y, DUSKWOOD), "in the spider area")
  end))

  H.it("among the spiders the Totem leads, not the Kabobs pickup in town", inDuskwood(function()
    local p = ns.Planner.plan(guide(), at(SPIDERS), ns.Progress.newEmpty())
    H.eq(p.current and p.current.quest, TOTEM, "current " .. describe(p.current))
    H.eq(p.current and p.current.kind, "complete")
    H.isFalse(isTownWhy(p), "whyPick " .. tostring(p.whyPick))
  end))

  H.it("the exit pad does not pull you back either (sticky Darkshire, 278 yd)", inDuskwood(function()
    local progress = ns.Progress.newEmpty()
    progress.lastTownAnchor = "inn:Darkshire"
    local w = at(PAD_SPOT)
    H.eq(ns.Planner.currentTown(w, DUSKWOOD, "inn:Darkshire").name, "Darkshire")
    local p = ns.Planner.plan(guide(), w, progress)
    H.eq(p.current and p.current.quest, TOTEM, "current " .. describe(p.current))
    H.isNil(progress.lastTownAnchor, "the town is no longer remembered")
  end))

  H.it("negative control: by the inn, the Kabobs pickup still leads", inDuskwood(function()
    local p = ns.Planner.plan(guide(), at({ 74.5, 44.5 }), ns.Progress.newEmpty())
    H.eq(p.current and p.current.quest, KABOBS, "current " .. describe(p.current))
    H.eq(p.current and p.current.kind, "accept")
  end))

  H.it("objective progress since the town stops led keeps the town behind you", inDuskwood(function()
    local progress = ns.Progress.newEmpty()
    -- Outside the area and the core, still in town: the pickup leads (control).
    local p1 = ns.Planner.plan(guide(), at(OUTER_TOWN, 3), progress)
    H.eq(p1.current and p1.current.quest, KABOBS, "first pick " .. describe(p1.current))
    -- Same spot, but a venom vial looted since: the Totem leads now.
    local p2 = ns.Planner.plan(guide(), at(OUTER_TOWN, 4), progress)
    H.eq(p2.current and p2.current.quest, TOTEM, "after progress " .. describe(p2.current))
    -- And it stays behind you while you remain in town with no new loot.
    local p3 = ns.Planner.plan(guide(), at(OUTER_TOWN, 4), progress)
    H.eq(p3.current and p3.current.quest, TOTEM, "still " .. describe(p3.current))
  end))

  H.it("the next town pass brings the town stops back", inDuskwood(function()
    local progress = ns.Progress.newEmpty()
    ns.Planner.plan(guide(), at(OUTER_TOWN, 3), progress)
    ns.Planner.plan(guide(), at(OUTER_TOWN, 4), progress)
    H.eq(progress.townBehind, "inn:Darkshire")
    -- Out of town (well past 300 yd), then back by the inn.
    ns.Planner.plan(guide(), at({ 82.0, 70.0 }, 4), progress)
    local p = ns.Planner.plan(guide(), at(EDGE_OF_TOWN, 4), progress)
    H.eq(p.current and p.current.quest, KABOBS, "back in town " .. describe(p.current))
  end))

  H.it("Kharanos-style: a kill area reaching the inn does not put the town behind you", inDuskwood(function()
    local w = at(BY_THE_INN)
    H.isTrue(ns.Areas.inArea(INN_AREA, w.x, w.y, DUSKWOOD), "by the inn, inside the kill area")
    local progress = ns.Progress.newEmpty()
    local p = ns.Planner.plan(guide(INN_AREA), w, progress)
    H.eq(p.current and p.current.quest, KABOBS, "current " .. describe(p.current))
    H.isNil(progress.townBehind)
  end))

  H.it("a count rising in the town core (bought or party-credited) keeps the town stops leading", inDuskwood(function()
    local progress = ns.Progress.newEmpty()
    ns.Planner.plan(guide(), at(BY_THE_INN, 3), progress)
    local p = ns.Planner.plan(guide(), at(BY_THE_INN, 4), progress)
    H.eq(p.current and p.current.quest, KABOBS, "after an in-town rise " .. describe(p.current))
    H.isNil(progress.townBehind)
    -- Walking out past the core takes the baseline there: no rise yet.
    local p2 = ns.Planner.plan(guide(), at(OUTER_TOWN, 4), progress)
    H.eq(p2.current and p2.current.quest, KABOBS, "past the core, no new loot " .. describe(p2.current))
  end))

  H.it("a missing or other-zone position keeps the town behind you; a known one past the pad clears it", function()
    local progress = { townBehind = "inn:Darkshire" }
    ns.Planner.townAfterWork(nil, {}, nil, progress, DUSKWOOD)
    H.eq(progress.townBehind, "inn:Darkshire", "no world")
    ns.Planner.townAfterWork(nil, {}, { mapID = DUSKWOOD }, progress, DUSKWOOD)
    H.eq(progress.townBehind, "inn:Darkshire", "no position (loading screen)")
    ns.Planner.townAfterWork(nil, {}, { mapID = 1429, x = 50, y = 50 }, progress, DUSKWOOD)
    H.eq(progress.townBehind, "inn:Darkshire", "another zone")
    ns.Planner.townAfterWork(nil, {}, { mapID = DUSKWOOD, x = 82.0, y = 70.0 }, progress, DUSKWOOD)
    H.isNil(progress.townBehind, "known position out of town")
  end)
end)
