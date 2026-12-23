-- fix/far-turnin: Gregg's level 35 priest in Southshore (Hillsbrad 50.2,
-- 58.7), mode Max XP, was sent to Loch Modan for one turn-in (Ironband
-- Wants You!, 707), and offline to Desolace for another (Reclaimers'
-- Business in Desolace, 1453), while Stranglethorn had a turn-in and work.
-- A lone far turn-in is held (Planner.loneTurnins), and a zone on another
-- continent whose only log claim is a turn-in does not beat a zone here
-- with a log quest and work (Planner.pickFocus).
local H = arg.harness
local ns = TrueLevel
local P, Q = ns.Planner, ns.QuestDB

local HILLSBRAD, LOCH, STV, DESOLACE, WETLANDS, DUN_MOROGH = 1424, 1432, 1434, 1443, 1437, 1426
local IRONBAND, AGMOND, HEMET, RECLAIMERS = 707, 738, 5762, 1453
-- No DB row, so the step's own level counts.
local WORK, WORK2, SECOND, DONE = 999711, 999712, 999713, 999714

local SOUTHSHORE = { mapID = HILLSBRAD, x = 50.2, y = 58.7 }
local PROSPECTOR = { mapID = LOCH, map = "Loch Modan", x = 65.9, y = 65.6 }
local LOCH_WEST = { mapID = LOCH, map = "Loch Modan", x = 30, y = 60 }
local HEMET_CAMP = { mapID = STV, map = "Stranglethorn Vale", x = 35.7, y = 10.8 }
local REBEL_CAMP = { mapID = STV, map = "Stranglethorn Vale", x = 38, y = 3.3 }
local NIJEL = { mapID = DESOLACE, map = "Desolace", x = 66.2, y = 9.7 }

-- Real geometry and fresh settings, as in tests/far_errand_spec.lua.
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

-- Replaces t[name] while fn runs.
local function with(t, name, value, fn)
  local saved = t[name]
  t[name] = value
  local ok, err = pcall(fn)
  t[name] = saved
  if not ok then
    error(err, 0)
  end
end

-- `ready` lists the complete quests in the log.
local function priest(at, ready, extra)
  local f = { level = 35, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = at.mapID, x = at.x, y = at.y, completed = { [DONE] = true }, onQuest = {} }
  for i = 1, #(ready or {}) do
    f.onQuest[ready[i]] = { complete = true, objectives = {} }
  end
  for k, v in pairs(extra or {}) do
    f[k] = v
  end
  return ns.Snapshot.fromTest(f)
end

local function step(kind, quest, title, where, qlevel)
  return { id = "ft-" .. quest .. "-" .. kind, kind = kind, quest = quest, title = title,
    qlevel = qlevel or 35, where = where }
end

local function ironband()
  return step("turnin", IRONBAND, "Ironband Wants You!", PROSPECTOR, 37)
end

local function hemet()
  return step("turnin", HEMET, "Hemet Nesingwary", HEMET_CAMP, 31)
end

local function reclaimers()
  return step("turnin", RECLAIMERS, "Reclaimers' Business in Desolace", NIJEL, 33)
end

local function stvWork()
  return step("accept", WORK, "Jungle work", REBEL_CAMP)
end

local function desolaceWork()
  return step("accept", WORK2, "Desolace work", NIJEL)
end

-- Puts a zone on the guide's backbone with nothing left to do in it.
local function passed(mapID)
  return step("accept", DONE, "Done", { mapID = mapID, map = "Passed", x = 50, y = 50 })
end

local function guideOf(steps)
  return { id = "far-turnin", title = "Far turn-in", faction = "Alliance", minLevel = 1, maxLevel = 60, steps = steps }
end

-- Every case runs through the planner and through the engine; both must
-- agree on the current quest.
local function planFor(steps, world, progress)
  local plan = P.plan(guideOf(steps), world, progress or ns.Progress.newEmpty())
  local own = ns.Progress.newEmpty()
  own.lastStepId = progress and progress.lastStepId or nil
  local r = ns.Engine.resolve(guideOf(steps), world, own)
  H.eq(r.current and r.current.id, plan.current and plan.current.id, "engine and planner agree")
  return plan
end

local function heldCount(plan)
  return #(plan.loneTurnins or {})
end

local function isHeld(plan, quest)
  for i = 1, heldCount(plan) do
    if plan.loneTurnins[i].step.quest == quest then
      return true
    end
  end
  return false
end

local function inAway(plan, quest)
  for i = 1, #plan.away do
    if plan.away[i].quest == quest then
      return true
    end
  end
  return false
end

local function heldCase(steps, world, progress)
  local plan = planFor(steps, world, progress)
  H.isTrue(isHeld(plan, IRONBAND), "held")
  H.isTrue(plan.current.quest ~= IRONBAND, "not current")
  H.isTrue(plan.next == nil or plan.next.quest ~= IRONBAND, "not Next")
  H.isTrue(plan.focusMapID ~= LOCH, "Loch Modan is not the focus")
  return plan
end

H.describe("a lone far turn-in is held (Ironband Wants You! 707)", function()
  H.it("Southshore, 35, Max XP: Stranglethorn leads; 707 shows in Away and in why", function()
    setup("maxxp", function()
      local plan = heldCase({ ironband(), stvWork() }, priest(SOUTHSHORE, { IRONBAND }))
      H.eq(plan.current.quest, WORK)
      H.isTrue(inAway(plan, IRONBAND), "in Away")
      H.isTrue(plan.whyPick:find("Held: Ironband Wants You! (Loch Modan)", 1, true) ~= nil, plan.whyPick)
    end)
  end)

  H.it("a goto that only leads to it is not Next either", function()
    setup("maxxp", function()
      local go = { id = "ft-goto", kind = "goto", title = "Ironband's Compound", where = PROSPECTOR, arrive = true }
      local plan = heldCase({ stvWork(), go, ironband() }, priest(SOUTHSHORE, { IRONBAND }))
      H.isTrue(plan.next == nil or plan.next.id ~= "ft-goto", "goto is not Next")
    end)
  end)

  H.it("its follow-up Find Agmond (738) is Badlands work, so it does not count", function()
    setup("maxxp", function()
      local w = priest(SOUTHSHORE, { IRONBAND })
      H.eq(Q.starterWhere(AGMOND, w).mapID, LOCH, "given in Loch Modan")
      H.eq(Q.enderWhere(AGMOND, w).mapID, 1418, "turned in in the Badlands")
      -- Controls: turned in, or done, in Loch Modan it does count.
      local ender = Q.enderWhere
      with(Q, "enderWhere", function(id, world, ...)
        return id == AGMOND and PROSPECTOR or ender(id, world, ...)
      end, function()
        H.isFalse(isHeld(planFor({ ironband(), stvWork() }, w), IRONBAND), "follow-up turned in there")
      end)
      local area = Q.objectiveArea
      with(Q, "objectiveArea", function(id)
        if id == AGMOND then
          return { name = "Dig", mapID = LOCH, x = 66, y = 66, r = 5 }
        end
        return area(id)
      end, function()
        H.isFalse(isHeld(planFor({ ironband(), stvWork() }, w), IRONBAND), "follow-up done there")
      end)
    end)
  end)

  H.it("a known flight 900 yd off does not free it; one beside the NPC does", function()
    setup("maxxp", function()
      local w = priest(SOUTHSHORE, { IRONBAND }, { knownTaxi = { thelsamar = true, southshore = true } })
      heldCase({ ironband(), stvWork() }, w)
      with(ns.Travel, "knownNodes", function()
        return { { name = "Dig", mapID = LOCH, x = 62, y = 65.6 } }
      end, function()
        H.isFalse(isHeld(planFor({ ironband(), stvWork() }, w), IRONBAND), "lands beside him")
      end)
    end)
  end)
end)

H.describe("what keeps a far turn-in on the route", function()
  H.it("a second ready turn-in in the zone keeps both", function()
    setup("maxxp", function()
      local second = step("turnin", SECOND, "Loch work", LOCH_WEST)
      local plan = planFor({ ironband(), second, stvWork() }, priest(SOUTHSHORE, { IRONBAND, SECOND }))
      H.eq(heldCount(plan), 0)
      H.eq(plan.focusMapID, LOCH)
    end)
  end)

  H.it("fit work anywhere in the zone keeps it; over-level work does not", function()
    setup("maxxp", function()
      local w = priest(SOUTHSHORE, { IRONBAND })
      local work = step("accept", WORK2, "Loch work", LOCH_WEST)
      H.isFalse(isHeld(planFor({ ironband(), work, stvWork() }, w), IRONBAND), "fit work")
      work.qlevel = 45
      heldCase({ ironband(), work, stvWork() }, w)
    end)
  end)

  H.it("DB pickups the guide does not list count (Hemet in Stranglethorn)", function()
    setup("maxxp", function()
      local wet = step("accept", WORK2, "Wetlands work", { mapID = WETLANDS, map = "Wetlands", x = 50, y = 50 })
      local plan = planFor({ hemet(), wet }, priest(SOUTHSHORE, { HEMET }))
      H.eq(heldCount(plan), 0)
      H.eq(plan.current.quest, HEMET)
    end)
  end)

  H.it("standing in the zone it is ordinary again", function()
    setup("maxxp", function()
      local plan = planFor({ ironband(), stvWork() }, priest(LOCH_WEST, { IRONBAND }))
      H.eq(heldCount(plan), 0)
      H.eq(plan.current.quest, IRONBAND)
    end)
  end)

  H.it("last resort: with no other fit work on this continent it leads", function()
    setup("maxxp", function()
      local tooHigh = stvWork()
      tooHigh.qlevel = 45
      -- Work on the other continent is not work here.
      local plan = planFor({ ironband(), tooHigh, desolaceWork() }, priest(SOUTHSHORE, { IRONBAND }))
      H.eq(heldCount(plan), 0)
      H.eq(plan.current.quest, IRONBAND)
    end)
  end)

  H.it("Complete everything, the live NPC, a timer, an escort and a class quest are unchanged", function()
    local steps = { ironband(), stvWork() }
    setup("complete", function()
      H.eq(heldCount(planFor(steps, priest(SOUTHSHORE, { IRONBAND }))), 0, "complete")
    end)
    setup("maxxp", function()
      local w = priest(SOUTHSHORE, { IRONBAND }, { dialogQuestID = IRONBAND })
      H.eq(heldCount(planFor(steps, w)), 0, "live")
      w = priest(SOUTHSHORE, { IRONBAND }, { questTimers = { [IRONBAND] = 90 } })
      local plan = planFor(steps, w)
      H.eq(heldCount(plan), 0, "timer")
      H.eq(plan.current.quest, IRONBAND, "timer pins it")
      w = priest(SOUTHSHORE, { IRONBAND })
      w.onQuest[IRONBAND].escortTag = true
      plan = planFor(steps, w)
      H.eq(heldCount(plan), 0, "escort")
      H.eq(plan.current.quest, IRONBAND, "escort turn-in pins it")
      local class = P.isClassStep
      with(P, "isClassStep", function(st)
        return st.quest == IRONBAND or class(st)
      end, function()
        H.eq(heldCount(planFor(steps, priest(SOUTHSHORE, { IRONBAND }))), 0, "class")
      end)
    end)
  end)

  H.it("a focus that goes there for another reason takes it along", function()
    setup("maxxp", function()
      with(P, "pickFocus", function()
        return LOCH, "backbone"
      end, function()
        local plan = planFor({ ironband(), stvWork() }, priest(SOUTHSHORE, { IRONBAND }))
        H.eq(heldCount(plan), 0)
        H.eq(plan.current.quest, IRONBAND)
      end)
    end)
  end)
end)

H.describe("fix/far-turnin review: a hold never strands a turn-in", function()
  local IRONFORGE, REDRIDGE = 1455, 1433
  local KHARANOS = { mapID = DUN_MOROGH, map = "Dun Morogh", x = 46.8, y = 52.4 }

  H.it("a capital and its home zone are next door", function()
    setup("maxxp", function()
      local steps = { step("turnin", IRONBAND, "Ironband Wants You!", KHARANOS, 37), stvWork() }
      H.eq(heldCount(planFor(steps, priest({ mapID = IRONFORGE, x = 50, y = 50 }, { IRONBAND }))), 0, "from the city")
      H.eq(heldCount(planFor(steps, priest({ mapID = REDRIDGE, x = 30, y = 60 }, { IRONBAND }))), 1, "from afar")
    end)
  end)

  H.it("no player position: nothing is held", function()
    setup("maxxp", function()
      local w = priest(SOUTHSHORE, { IRONBAND })
      w.x, w.y = nil, nil
      local cands = { { step = ironband(), index = 1 }, { step = stvWork(), index = 2 } }
      H.eq(#P.loneTurnins(cands, w, ns.Progress.newEmpty()), 0)
    end)
  end)

  H.it("the plan finds no other step: the turn-in leads", function()
    setup("maxxp", function()
      local focus = P.pickFocus
      with(P, "pickFocus", function(world, byMap, ...)
        if not byMap[LOCH] then
          return nil, "none"
        end
        return focus(world, byMap, ...)
      end, function()
        local current = P.plan(guideOf({ ironband(), stvWork() }), priest(SOUTHSHORE, { IRONBAND }),
          ns.Progress.newEmpty()).current
        H.notNil(current, "a step")
      end)
    end)
  end)

  H.it("a released turn-in brings the goto that leads to it", function()
    setup("maxxp", function()
      local way = { id = "ft-goto", kind = "goto", title = "The dig", where = PROSPECTOR }
      local cands = { { step = ironband(), index = 1 }, { step = way, index = 2 }, { step = stvWork(), index = 3 } }
      local lone = P.loneTurnins(cands, priest(SOUTHSHORE, { IRONBAND }), ns.Progress.newEmpty())
      H.eq(#lone, 1)
      H.isTrue(lone.ids["ft-goto"] == true, "goto held")
      local byMap = {}
      P.releaseLoneTurnins(lone, LOCH, byMap)
      H.eq(#byMap[LOCH], 2)
      H.isNil(lone.ids["ft-goto"])
      H.eq(#lone, 0)
    end)
  end)
end)

H.describe("crossing the zone line does not flip the route", function()
  -- The same ground on both sides of the Dun Morogh / Loch Modan line: the
  -- two map rectangles overlap there.
  local LINE = { mapID = LOCH, map = "Loch Modan", x = 18, y = 70 }
  local function outside(yards)
    local b = ns._QD.B[LOCH]
    local x, y = Q.pointOnMap(LOCH, LINE.x - yards / (b[2] - b[3]) * 100, LINE.y, DUN_MOROGH)
    return { mapID = DUN_MOROGH, x = x, y = y }
  end

  H.it("an NPC just over the line stays the step on both sides", function()
    setup("maxxp", function()
      local steps = { step("turnin", IRONBAND, "Ironband Wants You!", LINE, 37), stvWork() }
      local progress = ns.Progress.newEmpty()
      local spots = { outside(290), LINE, outside(290), outside(340), LINE, outside(340) }
      for i = 1, #spots do
        local r = ns.Engine.resolve(guideOf(steps), priest(spots[i], { IRONBAND }), progress)
        H.eq(r.current.quest, IRONBAND, "spot " .. i)
      end
      H.isTrue(isHeld(planFor(steps, priest(outside(340), { IRONBAND })), IRONBAND), "340 yd, not current: held")
    end)
  end)

  H.it("a held turn-in stays held on every later re-plan from the same side", function()
    setup("maxxp", function()
      local steps = { ironband(), stvWork() }
      local progress = ns.Progress.newEmpty()
      progress.lastStepId = ironband().id -- what 0.17.78 left as the step
      for i = 1, 3 do
        local r = ns.Engine.resolve(guideOf(steps), priest(outside(100), { IRONBAND }), progress)
        H.eq(r.current.quest, WORK, "re-plan " .. i)
        H.eq(#r.loneTurnins, 1, "held on re-plan " .. i)
      end
    end)
  end)
end)

H.describe("a far continent's turn-in does not beat a leg here (1453 against 5762)", function()
  -- Stranglethorn sits before Hillsbrad on this backbone, Desolace after.
  local function route(extra)
    local steps = { stvWork(), hemet(), passed(HILLSBRAD), desolaceWork(), reclaimers() }
    steps[#steps + 1] = extra
    return steps
  end

  H.it("Stranglethorn leads although Desolace is ahead and has pickups", function()
    setup("maxxp", function()
      local plan = planFor(route(), priest(SOUTHSHORE, { HEMET, RECLAIMERS }))
      H.eq(plan.focusMapID, STV)
      H.isFalse(isHeld(plan, RECLAIMERS), "Desolace has work: not a lone turn-in")
      H.isTrue(inAway(plan, RECLAIMERS), "in Away")
    end)
  end)

  H.it("Gregg's log, 707 included: Stranglethorn, not Loch Modan or Desolace", function()
    setup("maxxp", function()
      local plan = planFor(route(ironband()), priest(SOUTHSHORE, { HEMET, RECLAIMERS, IRONBAND }))
      H.eq(plan.focusMapID, STV)
      H.isTrue(isHeld(plan, IRONBAND), "707 held")
      plan = planFor({ stvWork(), hemet(), passed(HILLSBRAD), desolaceWork(), ironband() },
        priest(SOUTHSHORE, { HEMET, IRONBAND }))
      H.eq(plan.focusMapID, STV, "without 1453 too")
    end)
  end)

  H.it("a log objective in Desolace keeps today's choice", function()
    setup("maxxp", function()
      local w = priest(SOUTHSHORE, { HEMET, RECLAIMERS })
      w.onQuest[SECOND] = { complete = false, objectives = {} }
      local plan = planFor(route(step("complete", SECOND, "Desolace kills", NIJEL)), w)
      H.eq(plan.focusMapID, DESOLACE)
    end)
  end)

  H.it("no log quest here, or Complete everything: Desolace leads as before", function()
    setup("maxxp", function()
      local plan = planFor({ stvWork(), passed(HILLSBRAD), desolaceWork(), reclaimers() },
        priest(SOUTHSHORE, { RECLAIMERS }))
      H.eq(plan.focusMapID, DESOLACE)
    end)
    setup("complete", function()
      H.eq(planFor(route(), priest(SOUTHSHORE, { HEMET, RECLAIMERS })).focusMapID, DESOLACE)
    end)
  end)
end)

H.describe("the engine's guide-order fallback obeys the hold", function()
  local function resolveWithoutPick(steps)
    local plan = P.plan
    local r
    with(P, "plan", function(...)
      local p = plan(...)
      p.current, p.index, p.next = nil, nil, nil
      return p
    end, function()
      r = ns.Engine.resolve(guideOf(steps), priest(SOUTHSHORE, { IRONBAND }), ns.Progress.newEmpty())
    end)
    return r
  end

  H.it("a held turn-in comes back neither as current nor as Next", function()
    setup("maxxp", function()
      local r = resolveWithoutPick({ ironband(), stvWork() })
      H.eq(r.current and r.current.quest, WORK)
      H.isTrue(r.next == nil or r.next.quest ~= IRONBAND, "not Next")
      H.eq(heldCount(r), 1)
      -- The plain walk passes pickups before a log quest, so nothing is
      -- open in guide order here: still not the held turn-in.
      r = resolveWithoutPick({ stvWork(), ironband() })
      H.isTrue(r.current == nil or r.current.quest ~= IRONBAND, "not current")
    end)
  end)

  H.it("a held turn-in behind another open step does not become Next", function()
    setup("maxxp", function()
      local second = step("turnin", SECOND, "Jungle work", REBEL_CAMP)
      local plan = P.plan
      with(P, "plan", function(...)
        local p = plan(...)
        p.current, p.index, p.next = nil, nil, nil
        return p
      end, function()
        local r = ns.Engine.resolve(guideOf({ second, ironband(), stvWork() }),
          priest(SOUTHSHORE, { SECOND, IRONBAND }), ns.Progress.newEmpty())
        H.eq(r.current and r.current.quest, SECOND)
        H.isTrue(r.next == nil or r.next.quest ~= IRONBAND, "not Next")
      end)
    end)
  end)
end)
