-- fix/far-errand: Gregg's level 35 priest in Southshore (Hillsbrad 50.2,
-- 58.7), mode Max XP, was sent 1941 yd into Faldir's Cove to accept Land
-- Ho! (663), a talk-to quest worth 700 XP, while everything else in the
-- cove is level 40. A pure errand that far off stays on the route only
-- when the trip buys something else too (Planner.isFarErrand).
local H = arg.harness
local ns = TrueLevel
local P, Q = ns.Planner, ns.QuestDB

local HILLSBRAD, ARATHI = 1424, 1417
local LAND_HO, SALVAGE = 663, 662
-- No DB row, so the step's own level counts and it is never an errand.
local REFUGE_WORK, COVE_WORK = 999701, 999702
-- Every level 40 quest of the cove: Deep Sea Salvage, Drowned Sorrows and
-- the Sunken Treasure chain.
local COVE_DONE = { [662] = true, [664] = true, [665] = true, [666] = true, [668] = true, [669] = true, [670] = true }

local SOUTHSHORE = { mapID = HILLSBRAD, x = 50.2, y = 58.7 }
local LOLO = { mapID = ARATHI, map = "Arathi Highlands", x = 31.8, y = 82.7, npc = "Lolo the Lookout" }
local SHAKES = { mapID = ARATHI, map = "Arathi Highlands", x = 32.3, y = 81.4, npc = "Shakes O'Breen" }
local REFUGE = { mapID = ARATHI, map = "Arathi Highlands", x = 46, y = 47, npc = "Refuge giver" }

-- Real geometry: map percent to world yards from DB/MapBounds.lua (the
-- test mock's C_Map puts every map on one square), and fresh settings.
local function setup(mode, fn)
  local saved = { C_Map = C_Map, acc = TrueLevelAccountDB, nsAcc = ns.accountDB,
    char = TrueLevelCharDB, nsChar = ns.charDB }
  local map = {}
  for k, v in pairs(C_Map) do
    map[k] = v
  end
  map.GetWorldPosFromMapPos = function(mapID, pos)
    local b = ns._QD.B[mapID]
    if not b then
      return saved.C_Map.GetWorldPosFromMapPos(mapID, pos)
    end
    return b[1], { x = b[4] - pos.y * (b[4] - b[5]), y = b[2] - pos.x * (b[2] - b[3]) }
  end
  C_Map = map
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  TrueLevelCharDB = ns.Progress.defaultsChar()
  ns.charDB = TrueLevelCharDB
  ns.Settings.set("efficiencyMode", mode or "maxxp")
  ns.Settings.set("overLevel", 3)
  local ok, err = pcall(fn)
  C_Map = saved.C_Map
  TrueLevelAccountDB, ns.accountDB = saved.acc, saved.nsAcc
  TrueLevelCharDB, ns.charDB = saved.char, saved.nsChar
  if not ok then
    error(err, 0)
  end
end

local function priest(at, level, extra)
  local f = { level = level or 35, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = at.mapID, x = at.x, y = at.y, completed = {}, onQuest = {} }
  for k, v in pairs(extra or {}) do
    f[k] = v
  end
  return ns.Snapshot.fromTest(f)
end

local function accept(id, quest, title, where, qlevel)
  return { id = id, kind = "accept", quest = quest, title = title, qlevel = qlevel, where = where }
end

local function guideOf(steps)
  return { id = "far-errand", title = "Far errand", faction = "Alliance", minLevel = 1, maxLevel = 60, steps = steps }
end

local function gotoFaldir()
  return { id = "a30-goto-faldir", kind = "goto", title = "Faldir's Cove", where = LOLO, arrive = true, arriveRadius = 4 }
end

local function landHo()
  return accept("a30-663-a", LAND_HO, "Land Ho!", LOLO)
end

local function refugeWork()
  return accept("refuge", REFUGE_WORK, "Refuge work", REFUGE, 35)
end

-- Is `quest` anywhere the plan shows a pickup?
local function shown(plan, quest)
  if plan.current and plan.current.quest == quest then
    return true
  end
  if plan.next and plan.next.quest == quest then
    return true
  end
  for i = 1, #plan.pickups do
    if plan.pickups[i].quest == quest then
      return true
    end
  end
  return false
end

local function isDropped(plan, quest)
  for i = 1, #plan.farErrands do
    if plan.farErrands[i].step.quest == quest then
      return true
    end
  end
  return false
end

local function planFor(steps, world, progress)
  return P.plan(guideOf(steps), world, progress or ns.Progress.newEmpty())
end

-- A spot `yards` south of Lolo's (map bounds: percent of the map height).
local function southOfLolo(yards)
  local b = ns._QD.B[ARATHI]
  return { mapID = ARATHI, x = LOLO.x, y = LOLO.y - yards / (b[4] - b[5]) * 100 }
end

H.describe("a far errand is not worth the trip (Land Ho! 663)", function()
  H.it("Southshore, 35, Max XP: the other Arathi work leads and Land Ho! shows nowhere", function()
    setup("maxxp", function()
      local plan = planFor({ gotoFaldir(), landHo(), refugeWork() }, priest(SOUTHSHORE))
      H.eq(plan.current.quest, REFUGE_WORK)
      H.isTrue(isDropped(plan, LAND_HO), "dropped")
      H.isTrue(not shown(plan, LAND_HO), "not current, Next or Pick up")
      H.isTrue(plan.next == nil or plan.next.id ~= "a30-goto-faldir", "Next is not the cove")
    end)
  end)

  H.it("the real 30-45 guide: neither Land Ho! nor the cove is on the route at 35", function()
    setup("maxxp", function()
      local guide = ns.Registry.get("alliance-30-45")
      local plan = P.plan(guide, priest(SOUTHSHORE), ns.Progress.newEmpty())
      H.isTrue(isDropped(plan, LAND_HO), "dropped")
      H.isTrue(not shown(plan, LAND_HO), "not shown")
      H.isTrue(plan.current.id ~= "a30-goto-faldir", "current is not the cove")
      H.isTrue(plan.next == nil or plan.next.id ~= "a30-goto-faldir", "Next is not the cove")
    end)
  end)

  H.it("the goto alone never leads to the cove when its errand is dropped", function()
    setup("maxxp", function()
      -- The goto is the nearer step and would ride as Next.
      local at = southOfLolo(700)
      local work = refugeWork()
      local plan = planFor({ gotoFaldir(), landHo(), work }, priest(at))
      H.isTrue(isDropped(plan, LAND_HO), "dropped")
      H.eq(plan.current.quest, REFUGE_WORK)
      H.isNil(plan.next, "nothing else is left on the route")
    end)
  end)
end)

H.describe("the errand stays when the trip pays or costs nothing", function()
  H.it("fit work beside the giver keeps it, and keeps the goto", function()
    setup("maxxp", function()
      local cove = accept("cove", COVE_WORK, "Cove work", SHAKES, 35)
      local plan = planFor({ gotoFaldir(), landHo(), refugeWork(), cove }, priest(SOUTHSHORE))
      H.eq(#plan.farErrands, 0)
      H.isTrue(shown(plan, LAND_HO), "shown")
      -- Negative control: the same neighbour over the player's level.
      cove = accept("cove", COVE_WORK, "Cove work", SHAKES, 40)
      plan = planFor({ gotoFaldir(), landHo(), refugeWork(), cove }, priest(SOUTHSHORE))
      H.isTrue(isDropped(plan, LAND_HO), "a level 40 neighbour does not count")
    end)
  end)

  H.it("a ready turn-in beside the giver keeps it", function()
    setup("maxxp", function()
      local turnin = { id = "cove-t", kind = "turnin", quest = COVE_WORK, title = "Cove work", qlevel = 35, where = SHAKES }
      local w = priest(SOUTHSHORE, 35, { onQuest = { [COVE_WORK] = { complete = true, objectives = {} } } })
      local plan = planFor({ landHo(), refugeWork(), turnin }, w)
      H.eq(#plan.farErrands, 0)
    end)
  end)

  H.it("at 37 its follow-up Deep Sea Salvage (level 40) fits; at 36 it does not", function()
    setup("maxxp", function()
      local plan = planFor({ landHo(), refugeWork() }, priest(SOUTHSHORE, 37))
      H.eq(#plan.farErrands, 0)
      plan = planFor({ landHo(), refugeWork() }, priest(SOUTHSHORE, 36))
      H.isTrue(isDropped(plan, LAND_HO), "36: over by four")
      -- With it and the cove's other quests done there is no reason to go.
      plan = planFor({ landHo(), refugeWork() }, priest(SOUTHSHORE, 37, { completed = COVE_DONE }))
      H.isTrue(isDropped(plan, LAND_HO), "37 with the cove done")
    end)
  end)

  H.it("within 300 yd it stays; the current step is kept to 350 yd, so it does not flip", function()
    setup("maxxp", function()
      local steps = { landHo(), refugeWork() }
      H.eq(#planFor(steps, priest(southOfLolo(290))).farErrands, 0)
      H.isTrue(isDropped(planFor(steps, priest(southOfLolo(320))), LAND_HO), "320 yd, not current")
      local progress = ns.Progress.newEmpty()
      progress.lastStepId = "a30-663-a"
      H.eq(#planFor(steps, priest(southOfLolo(320)), progress).farErrands, 0)
      local plan = planFor(steps, priest(southOfLolo(360)), progress)
      H.isTrue(isDropped(plan, LAND_HO), "360 yd, current")
      H.eq(plan.current.quest, REFUGE_WORK, "a sticky id of a dropped step is harmless")
    end)
  end)

  H.it("Complete everything keeps it", function()
    setup("complete", function()
      local plan = planFor({ landHo(), refugeWork() }, priest(SOUTHSHORE))
      H.eq(#plan.farErrands, 0)
      H.isTrue(shown(plan, LAND_HO), "shown")
    end)
  end)

  H.it("last resort: with no other fit work on this continent it leads", function()
    setup("maxxp", function()
      local tooHigh = accept("refuge", REFUGE_WORK, "Refuge work", REFUGE, 45)
      local plan = planFor({ landHo(), tooHigh }, priest(SOUTHSHORE))
      H.eq(#plan.farErrands, 0)
      H.eq(plan.current.quest, LAND_HO)
      -- Fit work on the other continent is not work here.
      local dustwallow = accept("dust", COVE_WORK, "Theramore work",
        { mapID = 1445, map = "Dustwallow Marsh", x = 66, y = 46 }, 35)
      plan = planFor({ landHo(), tooHigh, dustwallow }, priest(SOUTHSHORE))
      H.eq(#plan.farErrands, 0)
    end)
  end)

  H.it("the giver offering it right now keeps it", function()
    setup("maxxp", function()
      local plan = planFor({ landHo(), refugeWork() }, priest(SOUTHSHORE, 35, { dialogQuestID = LAND_HO }))
      H.eq(#plan.farErrands, 0)
    end)
  end)

  H.it("a known flight that lands beside the giver keeps it", function()
    setup("maxxp", function()
      local saved = ns.Travel.flightPlan
      local ok, err = pcall(function()
        ns.Travel.flightPlan = function()
          return { seconds = 60, runSeconds = 300, node = "Cove", origin = "Southshore", nodeWhere = southOfLolo(200) }
        end
        H.eq(#planFor({ landHo(), refugeWork() }, priest(SOUTHSHORE)).farErrands, 0)
        ns.Travel.flightPlan = function()
          return { seconds = 60, runSeconds = 300, node = "Cove", origin = "Southshore", nodeWhere = southOfLolo(900) }
        end
        H.isTrue(isDropped(planFor({ landHo(), refugeWork() }, priest(SOUTHSHORE)), LAND_HO), "lands 900 yd off")
      end)
      ns.Travel.flightPlan = saved
      if not ok then
        error(err, 0)
      end
    end)
  end)
end)

H.describe("what counts as an errand (QuestDB.isErrand)", function()
  H.it("talk-to quests only: no objectives, exploration point, escort or same-giver quest", function()
    H.isTrue(Q.isErrand(LAND_HO), "Land Ho!")
    H.isTrue(not Q.isErrand(SALVAGE), "item objectives")
    H.isTrue(not Q.isErrand(665), "Sunken Treasure: escort")
    H.isTrue(not Q.isErrand(98221), "From the Ashes: objectives the data does not list")
    H.isTrue(not Q.isErrand(REFUGE_WORK), "a quest the DB does not know")
    local triggers = 0
    for id in pairs(ns._QD.T) do
      triggers = triggers + 1
      H.isTrue(not Q.isErrand(id), "exploration quest " .. id)
    end
    H.isTrue(triggers > 0, "the trigger table is loaded")
    for id in pairs(ns.Escorts) do
      H.isTrue(not Q.isErrand(id), "escort " .. id)
    end
  end)

  H.it("a breadcrumb whose hub has work for you stays (Morgan Stern 1260)", function()
    setup("maxxp", function()
      local stern = accept("stern", 1260, "Morgan Stern", { mapID = 1453, map = "Stormwind City", x = 40, y = 55 })
      H.isTrue(Q.isErrand(1260), "it is an errand")
      local plan = planFor({ stern, refugeWork() }, priest(SOUTHSHORE))
      H.isTrue(not isDropped(plan, 1260), "Theramore has quests at 35")
    end)
  end)
end)

H.describe("/tl why and /tl avail name the errand", function()
  H.it("why: Not worth the trip: Land Ho! (1941 yd)", function()
    setup("maxxp", function()
      local plan = planFor({ landHo(), refugeWork() }, priest(SOUTHSHORE))
      H.isTrue(plan.whyPick:find("Not worth the trip: Land Ho! (1941 yd)", 1, true) ~= nil, plan.whyPick)
    end)
  end)

  H.it("avail in Arathi excludes it for the same reason the route does", function()
    setup("maxxp", function()
      local w = priest(REFUGE)
      local plan = planFor({ landHo(), refugeWork() }, w)
      H.isTrue(isDropped(plan, LAND_HO), "dropped")
      local report = P.availReport(w, plan)
      for i = 1, #report.offered do
        H.isTrue(report.offered[i].quest ~= LAND_HO, "not offered")
      end
      local reason
      for i = 1, #report.excluded do
        if report.excluded[i].quest == LAND_HO then
          reason = report.excluded[i].reason
        end
      end
      H.isTrue(reason ~= nil and reason:find("not worth the trip", 1, true) == 1, tostring(reason))
    end)
  end)

  H.it("the engine result carries the list to /tl avail", function()
    setup("maxxp", function()
      local r = ns.Engine.resolve(guideOf({ landHo(), refugeWork() }), priest(SOUTHSHORE), ns.Progress.newEmpty())
      H.eq(#r.farErrands, 1)
    end)
  end)
end)

H.describe("fix/far-errand review: unknown distance and the engine fallback", function()
  H.it("no player position says nothing about the distance: kept", function()
    setup("maxxp", function()
      local w = priest(SOUTHSHORE)
      w.x, w.y = nil, nil
      local cands = { { step = landHo(), index = 1 }, { step = refugeWork(), index = 2 } }
      H.isFalse((P.isFarErrand(cands[1].step, w, cands)))
    end)
  end)

  H.it("an unmeasured distance in the giver's own zone: kept; in another zone: far", function()
    setup("maxxp", function()
      local saved = P.stepYards
      P.stepYards = function()
        return 4000
      end
      local ok, err = pcall(function()
        local cands = { { step = landHo(), index = 1 } }
        H.isFalse((P.isFarErrand(cands[1].step, priest(REFUGE), cands)), "same zone")
        H.isTrue((P.isFarErrand(cands[1].step, priest(SOUTHSHORE), cands)), "another zone")
      end)
      P.stepYards = saved
      if not ok then
        error(err, 0)
      end
    end)
  end)

  H.it("a plan with no pick does not fall back to the dropped errand", function()
    setup("maxxp", function()
      local saved = P.plan
      P.plan = function(...)
        local plan = saved(...)
        plan.current, plan.index, plan.next = nil, nil, nil
        return plan
      end
      local ok, r = pcall(ns.Engine.resolve, guideOf({ gotoFaldir(), landHo(), refugeWork() }),
        priest(SOUTHSHORE), ns.Progress.newEmpty())
      P.plan = saved
      H.isTrue(ok, tostring(r))
      H.eq(r.current and r.current.id, "refuge")
    end)
  end)
end)
