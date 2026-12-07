local H = arg.harness
local ns = TrueLevel

local DUST = 1445

local function world(fields)
  return ns.Snapshot.fromTest(fields)
end

local function progress()
  return ns.Progress.newEmpty()
end

local function resolve(guide, w, p)
  return ns.Engine.resolve(guide, w, p or progress())
end

local function loc(x, y, npc)
  return { mapID = DUST, map = "Dustwallow Marsh", x = x, y = y, npc = npc }
end

local function guide(steps)
  return {
    id = "test-efficiency",
    title = "Efficiency",
    faction = "Alliance",
    minLevel = 1,
    maxLevel = 60,
    steps = steps,
  }
end

local function withSettings(fn)
  local prevAccount, prevNs = TrueLevelAccountDB, ns.accountDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  local ok, err = pcall(fn)
  TrueLevelAccountDB = prevAccount
  ns.accountDB = prevNs
  if not ok then
    error(err)
  end
end

local function theramoreInn(onQuest, extra)
  extra = extra or {}
  extra.level = extra.level or 34
  extra.class = extra.class or "ROGUE"
  extra.race = extra.race or "Human"
  extra.faction = extra.faction or "Alliance"
  extra.mapID = DUST
  extra.zone = extra.zone or "Dustwallow Marsh"
  extra.x = extra.x or 66.6
  extra.y = extra.y or 47.1
  extra.onQuest = onQuest or extra.onQuest
  return world(extra)
end

local function skipDustAccepts(g, p, keep)
  keep = keep or {}
  for i = 1, #g.steps do
    local s = g.steps[i]
    if s.kind == "accept" and s.where and s.where.mapID == DUST then
      if not keep[s.quest] then
        p.skipped[s.id] = true
        if s.quest then
          p.skippedQuests[s.quest] = true
        end
      end
    end
  end
end

H.describe("Theramore hub-first vs Lost Point (0.6.2 screenshot)", function()
  H.it("picks a nearby Theramore pickup before the ready Lost Point Deserters turn-in", function()
    local g = ns.Registry.get("alliance-30-45")
    local r = resolve(g, theramoreInn({
      [1286] = { complete = true, objectives = {} },
    }))
    H.notNil(r.current)
    H.eq(r.current.kind, "accept")
    H.isTrue(
      r.current.quest == 1204 or r.current.quest == 1282,
      "expected Mudrock or Smiling Jim, got " .. tostring(r.current.id) .. " q=" .. tostring(r.current.quest)
    )
    H.isTrue((r.current.where.x or 0) > 60, "expected a Theramore-isle pickup, x=" .. tostring(r.current.where.x))
    H.neq(r.current.where.npc, "Balos Jacken")
    local yards = ns.Planner.stepYards(r.current, theramoreInn({}))
    H.isTrue(yards <= ns.Planner.NEAR_YARDS, "pickup should be within hub radius, yards=" .. tostring(yards))
    H.notNil(r.whyPick)
    H.isTrue(
      r.whyPick:find("Town pickups") or r.whyPick:find("Nearby"),
      "tooltip should explain hub batching, got " .. tostring(r.whyPick)
    )
  end)

  H.it("sends the player to Lost Point once Theramore pickups are done", function()
    local g = ns.Registry.get("alliance-30-45")
    local p = progress()
    skipDustAccepts(g, p)
    local r = resolve(g, theramoreInn({
      [1286] = { complete = true, objectives = {} },
    }), p)
    H.notNil(r.current)
    H.eq(r.current.quest, 1286)
    H.eq(r.current.kind, "turnin")
    H.isTrue(
      math.abs((r.current.where.x or 0) - 36.1) < 0.2 and math.abs((r.current.where.y or 0) - 54.3) < 0.2,
      "turn-in must point at Balos 36.1, 54.3, got "
        .. tostring(r.current.where.x) .. "," .. tostring(r.current.where.y)
        .. " id=" .. tostring(r.current.id)
    )
  end)
end)

H.describe("planner clustering", function()
  H.it("does clustered Lost Point work in one pass and explains it", function()
    local g = guide({
      { id = "lp-t", kind = "turnin", quest = 90001, title = "The Deserters", qlevel = 35,
        where = loc(36.1, 54.3, "Lost Point") },
      { id = "lp-c", kind = "complete", quest = 90002, title = "Lost Point patrols", qlevel = 35,
        where = loc(36.5, 54.0, "Lost Point") },
      { id = "lp-a", kind = "accept", quest = 90003, title = "Papers at the tower", qlevel = 35,
        where = loc(37.0, 53.5, "Lost Point") },
      { id = "sr-a", kind = "accept", quest = 90004, title = "Shady Rest leftovers", qlevel = 35,
        where = loc(29.7, 47.6, "Shady Rest Inn") },
    })
    local w = theramoreInn({
      [90001] = { complete = true, objectives = {} },
      [90002] = { complete = false, objectives = { { finished = false } } },
    })
    local r = resolve(g, w)
    H.notNil(r.current)
    H.isTrue(
      r.current.quest == 90001 or r.current.quest == 90002 or r.current.quest == 90003,
      "expected a Lost Point cluster step, got " .. tostring(r.current.id)
    )
    H.neq(r.current.quest, 90004)
    H.notNil(r.whyPick)
    H.isTrue(
      r.whyPick:find("On the way") and r.whyPick:find("3 quests") and r.whyPick:find("Lost Point"),
      "tooltip should name the cluster, got " .. tostring(r.whyPick)
    )
  end)
end)

H.describe("hold far turn-ins", function()
  H.it("holds a ready far turn-in while hub pickups remain", function()
    local g = guide({
      { id = "inn-a", kind = "accept", quest = 90011, title = "Mudrock Soup and Bugs", qlevel = 35,
        where = loc(66.3, 45.5, "Morgan Stern") },
      { id = "far-t", kind = "turnin", quest = 90012, title = "The Deserters", qlevel = 35,
        where = loc(36.1, 54.3, "Balos Jacken") },
    })
    local w = theramoreInn({
      [90012] = { complete = true, objectives = {} },
    })
    H.isTrue(ns.Planner.holdFarTurnin(g.steps[2], w, true))
    H.isFalse(ns.Planner.holdFarTurnin(g.steps[2], w, false))
    local r = resolve(g, w)
    H.eq(r.current.id, "inn-a")
    H.eq(r.current.kind, "accept")
    H.isTrue(r.whyPick:find("Town pickups") or r.whyPick:find("Nearby"), tostring(r.whyPick))
  end)

  H.it("does not hold a far turn-in tagged as an upgrade", function()
    local step = {
      kind = "turnin", quest = 90012, upgrade = true,
      where = loc(36.1, 54.3, "Balos Jacken"),
    }
    local w = theramoreInn({})
    H.isFalse(ns.Planner.holdFarTurnin(step, w, true))
  end)

  H.it("turns the far quest in once the hub is clear", function()
    local g = guide({
      { id = "inn-a", kind = "accept", quest = 90011, title = "Mudrock Soup and Bugs", qlevel = 35,
        where = loc(66.3, 45.5, "Morgan Stern") },
      { id = "far-t", kind = "turnin", quest = 90012, title = "The Deserters", qlevel = 35,
        where = loc(36.1, 54.3, "Balos Jacken") },
    })
    local r = resolve(g, theramoreInn({
      [90011] = { complete = false, objectives = {} },
      [90012] = { complete = true, objectives = {} },
    }))
    H.eq(r.current.id, "far-t")
  end)
end)

H.describe("skip grey and elite quests", function()
  H.it("deprioritizes grey and elite accepts in Balanced, keeps them in Complete everything", function()
    local w = theramoreInn({})
    local grey = { kind = "accept", quest = 1, qlevel = 10, grey = true, where = loc(66.4, 45.2, "Inn") }
    local elite = { kind = "accept", quest = 2, qlevel = 35, elite = true, where = loc(66.1, 46.1, "Byron") }
    local over = { kind = "accept", quest = 3, qlevel = 40, where = loc(66.0, 46.0, "Keep") }
    withSettings(function()
      ns.Settings.set("efficiencyMode", "balanced")
      H.isTrue(ns.Planner.shouldDeprioritize(grey, w))
      H.isTrue(ns.Planner.shouldDeprioritize(elite, w))
      H.isTrue(ns.Planner.shouldDeprioritize(over, w))
      ns.Settings.set("efficiencyMode", "complete")
      H.isFalse(ns.Planner.shouldDeprioritize(grey, w))
      H.isFalse(ns.Planner.shouldDeprioritize(elite, w))
      H.isFalse(ns.Planner.shouldDeprioritize(over, w))
    end)
  end)

  H.it("skips a nearby grey errand in favor of real XP work", function()
    local g = guide({
      { id = "grey-a", kind = "accept", quest = 90021, title = "Old bread run", qlevel = 10, grey = true,
        where = loc(66.4, 45.2, "Innkeeper") },
      { id = "real-c", kind = "complete", quest = 90022, title = "Lost Point patrols", qlevel = 35,
        where = loc(36.1, 54.3, "Balos Jacken") },
    })
    local r = resolve(g, theramoreInn({
      [90022] = { complete = false, objectives = { { finished = false } } },
    }))
    H.eq(r.current.id, "real-c")
  end)

  H.it("skips a nearby elite pickup for a solo player", function()
    local g = guide({
      { id = "elite-a", kind = "accept", quest = 90023, title = "Elite ogre", qlevel = 35, elite = true,
        where = loc(66.1, 46.1, "Guard Byron") },
      { id = "solo-a", kind = "accept", quest = 90024, title = "Mudrock Soup and Bugs", qlevel = 35,
        where = loc(62.0, 22.0, "Mudrock turtles") },
    })
    local r = resolve(g, theramoreInn({}))
    H.eq(r.current.id, "solo-a")
    H.neq(r.current.id, "elite-a")
  end)

  H.it("Complete everything still offers the nearby elite", function()
    local g = guide({
      { id = "elite-a", kind = "accept", quest = 90023, title = "Elite ogre", qlevel = 35, elite = true,
        where = loc(66.1, 46.1, "Guard Byron") },
      { id = "solo-a", kind = "accept", quest = 90024, title = "Mudrock Soup and Bugs", qlevel = 35,
        where = loc(62.0, 22.0, "Mudrock turtles") },
    })
    withSettings(function()
      ns.Settings.set("efficiencyMode", "complete")
      local r = resolve(g, theramoreInn({}))
      H.eq(r.current.id, "elite-a")
    end)
  end)
end)

H.describe("hearth and efficiency helpers", function()
  H.it("suggests hearth when the bind matches remaining work and running is slow", function()
    local g = guide({
      { id = "inn-a", kind = "accept", quest = 90031, title = "Mudrock Soup and Bugs", qlevel = 35,
        where = loc(66.3, 45.5, "Morgan Stern") },
    })
    local w = theramoreInn({}, { x = 36.1, y = 54.3, hearthReady = true, bindMapID = DUST, bindZone = "Dustwallow Marsh" })
    H.isTrue(ns.Planner.hearthHelps(w, g.steps[1]))
    local r = resolve(g, w)
    H.eq(r.current.id, "inn-a")
    H.isTrue(r.whyPick:find("Hearth"), "expected a hearth tooltip, got " .. tostring(r.whyPick))
  end)

  H.it("uses a known flight hop when it is faster than running", function()
    local step = {
      kind = "accept", quest = 1, qlevel = 35, id = "fly-a",
      where = loc(36.1, 54.3, "Balos Jacken"),
      flightSeconds = 20,
    }
    local w = theramoreInn({})
    local runT = ns.Planner.stepYards(step, w) / ns.Planner.RUN_SPEED
    H.isTrue(runT > 20, "fixture should be a long run, runT=" .. tostring(runT))
    H.eq(ns.Planner.flightSeconds(w, step), 20)
  end)
end)
