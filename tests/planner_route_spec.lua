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
    H.neq(r.current.quest, 1204, "Mudrock is +4 red; nearby must not override level-fit")
    H.neq(r.current.where.npc, "Balos Jacken")
    H.isTrue(
      r.current.quest == 1218 or r.current.quest == 1253 or r.current.quest == 1284
        or r.current.quest == 1282 or r.current.quest == 1222 or r.current.quest == 1177,
      "expected a level-appropriate Dustwallow pickup, got " .. tostring(r.current.quest)
    )
    H.eq(r.current.kind, "accept")
    H.notNil(r.whyPick)
  end)

  H.it("sends the player to Lost Point once Theramore pickups are done", function()
    local g = ns.Registry.get("alliance-30-45")
    local p = progress()
    skipDustAccepts(g, p, { [1286] = true })
    local w = theramoreInn({
      [1286] = { complete = true, objectives = {} },
    })
    w.completed = w.completed or {}
    w.completed[1135] = true
    w.completed[1177] = true
    w.completed[1222] = true
    local r = resolve(g, w, p)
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
  H.it("deprioritizes grey and elite accepts in Balanced; Complete everything keeps grey, and elites in a party", function()
    local w = theramoreInn({})
    local party = theramoreInn({}, { groupKind = "party" })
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
      -- 0.17.53: solo, an elite is a last resort in every mode.
      H.isTrue(ns.Planner.shouldDeprioritize(elite, w), "solo elite in Complete everything")
      H.isFalse(ns.Planner.shouldDeprioritize(elite, party), "party elite in Complete everything")
      -- Complete everything still respects Max quest level above you.
      H.isTrue(ns.Planner.shouldDeprioritize(over, w))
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

  -- 0.17.53: Complete everything still does elite quests, but solo they
  -- come last; in a party the nearby elite leads.
  H.it("Complete everything offers the nearby elite in a party, last when solo", function()
    local g = guide({
      { id = "elite-a", kind = "accept", quest = 90023, title = "Elite ogre", qlevel = 35, elite = true,
        where = loc(66.1, 46.1, "Guard Byron") },
      { id = "solo-a", kind = "accept", quest = 90024, title = "Mudrock Soup and Bugs", qlevel = 35,
        where = loc(62.0, 22.0, "Mudrock turtles") },
    })
    withSettings(function()
      ns.Settings.set("efficiencyMode", "complete")
      local r = resolve(g, theramoreInn({}, { groupKind = "party" }))
      H.eq(r.current.id, "elite-a", "party")
      r = resolve(g, theramoreInn({}))
      H.eq(r.current.id, "solo-a", "solo")
      g.steps = { g.steps[1] }
      r = resolve(g, theramoreInn({}))
      H.eq(r.current and r.current.id, "elite-a", "solo, nothing else left")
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

H.describe("0.6.4 inn: required Morgan Stern before optional Guard Byron", function()
  local function innWorld(extra)
    extra = extra or {}
    extra.x = extra.x or 66.31
    extra.y = extra.y or 45.38
    return theramoreInn(extra.onQuest, extra)
  end

  H.it("picks Morgan Stern at ~5 yd over optional Byron at 27 yd (0.6.3 screenshot)", function()
    local g = ns.Registry.get("alliance-30-45")
    local w = innWorld()
    local r = resolve(g, w)
    H.notNil(r.current)
    H.neq(r.current.quest, 1204, "red Mudrock must not be current at the inn")
    H.isFalse(r.current.optional and true or false)
    H.notNil(r.next)
    H.neq(r.next.quest, 1282, "unverified optional Byron must not be next unless confirmed")
    H.notNil(r.whyList)
    H.isTrue(#r.whyList >= 2, "why list should have several candidates")
    local jim
    for i = 1, #g.steps do
      if g.steps[i].quest == 1282 and g.steps[i].kind == "accept" then
        jim = g.steps[i]
        break
      end
    end
    H.notNil(jim)
    H.isTrue(ns.Planner.isLowConfidence(jim, w), "unverified optional Byron is low-confidence")
    for i = 1, #r.whyList do
      if r.whyList[i].quest == 1282 then
        H.isTrue(r.whyList[i].optional)
        H.isTrue(r.whyList[i].lowConfidence)
      end
    end
    local lines = ns.Planner.formatWhy(r.whyList)
    H.isTrue(#lines >= 1)
    H.isTrue(lines[1]:find("yd"), lines[1])
    H.isTrue(lines[1]:find("score"), lines[1])
  end)

  H.it("does not promote an unverified optional just because the NPC is targeted", function()
    local g = ns.Registry.get("alliance-30-45")
    local w = innWorld({ targetNpcId = 4921, targetNpcName = "Guard Byron" })
    local jim = {
      kind = "accept", quest = 1282, title = "They Call Him Smiling Jim",
      optional = true, verified = false, where = loc(66.1, 46.1, "Guard Byron"),
    }
    H.isFalse(ns.Planner.matchesLiveNpc(jim, w))
    H.isTrue(ns.Planner.isLowConfidence(jim, w))
    local r = resolve(g, w)
    H.neq(r.current.quest, 1282, "unverified optional Byron must not become current")
    H.neq(r.current.quest, 1204)
  end)

  H.it("promotes an unverified optional once gossip actually offers it", function()
    local g = ns.Registry.get("alliance-30-45")
    local w = innWorld({
      dialogQuestID = 1282,
      availableQuests = { { questID = 1282, title = "They Call Him Smiling Jim" } },
      targetNpcId = 4921,
      targetNpcName = "Guard Byron",
    })
    local r = resolve(g, w)
    H.eq(r.current.quest, 1282)
    H.eq(r.current.where.npc, "Guard Byron")
    H.isTrue(r.whyList[1].live)
  end)

  H.it("promotes Morgan Stern by dialog quest ID", function()
    local g = ns.Registry.get("alliance-30-45")
    local w = innWorld({ dialogQuestID = 1204, x = 66.1, y = 46.1 })
    local r = resolve(g, w)
    H.neq(r.current.quest, 1204)
  end)

  H.it("does not jitter from a yellow pickup to a slightly closer yellow when sticky", function()
    local g = guide({
      { id = "jarl-a", kind = "accept", quest = 1218, title = "Soothing Spices", qlevel = 35,
        where = loc(55.4, 26.3, "Swamp Eye Jarl") },
      { id = "shield-a", kind = "accept", quest = 1253, title = "The Black Shield", qlevel = 35,
        where = loc(55.5, 26.4, "Black Shield") },
    })
    local w = innWorld({ x = 55.4, y = 26.3 })
    local p = progress()
    p.lastStepId = "jarl-a"
    local r = resolve(g, w, p)
    H.eq(r.current.id, "jarl-a")
  end)

  H.it("does flip an optional sticky when a closer required hub step exists", function()
    local g = ns.Registry.get("alliance-30-45")
    local w = innWorld()
    local p = progress()
    p.lastStepId = "a30-1282-a"
    local r = resolve(g, w, p)
    H.neq(r.current.quest, 1282)
    H.neq(r.current.quest, 1204)
  end)
end)

H.describe("Theramore hub + Lost Point walk does not skip a nearby giver", function()
  local function availableGivers(g, w, p, radius)
    local r = resolve(g, w, p)
    local planned = ns.Planner.plan(g, w, p, r.reasons)
    -- Engine.resolve already planned; re-plan to inspect all focus candidates
    -- via pickups + current + next is not enough. Walk candidates instead.
    local cands = ns.Planner.candidates(g, w, p, r.reasons)
    local near = {}
    for i = 1, #cands do
      local st = cands[i].step
      if (st.kind == "accept" or st.kind == "turnin") and st.where and st.where.x then
        if not (ns.Planner.isLowConfidence and ns.Planner.isLowConfidence(st, w)) then
          local yards = ns.Planner.stepYards(st, w)
          if yards <= radius then
            near[#near + 1] = { step = st, yards = yards }
          end
        end
      end
    end
    return r, near
  end

  H.it("never points past an available giver within 20 yd", function()
    local g = ns.Registry.get("alliance-30-45")
    local p = progress()
    local onQuest = {}
    local completed = {}
    local stops = {
      { x = 66.31, y = 45.38, name = "inn-stern" },
      { x = 66.1, y = 46.1, name = "byron" },
      { x = 68.2, y = 48.6, name = "vimes" },
      { x = 65.1, y = 47.1, name = "aden" },
      { x = 36.1, y = 54.3, name = "lost-point" },
    }
    local sequence = {}
    for s = 1, #stops do
      local stop = stops[s]
      local w = theramoreInn(onQuest, { x = stop.x, y = stop.y, completed = completed })
      local r, near = availableGivers(g, w, p, 20)
      H.notNil(r.current, "no current at " .. stop.name)
      if #near > 0 then
        local curYards = ns.Planner.stepYards(r.current, w)
        local nearest = near[1]
        for i = 2, #near do
          if near[i].yards < nearest.yards then
            nearest = near[i]
          end
        end
        if not ns.Planner.isDeferred(nearest.step, w) then
          H.isTrue(
            curYards <= 20 or r.current.where.npc == nearest.step.where.npc,
            stop.name .. " sent the player past " .. tostring(nearest.step.where.npc)
              .. " (" .. string.format("%.1f", nearest.yards) .. " yd) to "
              .. tostring(r.current.where and r.current.where.npc) .. " ("
              .. string.format("%.1f", curYards) .. " yd) quest=" .. tostring(r.current.quest)
          )
        end
      end
      sequence[#sequence + 1] = {
        stop = stop.name,
        id = r.current.id,
        quest = r.current.quest,
        npc = r.current.where and r.current.where.npc,
        kind = r.current.kind,
      }
      -- Scripted player: take the current pickup/turn-in if they are standing on that NPC.
      local curYards = ns.Planner.stepYards(r.current, w)
      if curYards <= 20 and r.current.quest then
        if r.current.kind == "accept" then
          onQuest[r.current.quest] = { complete = false, objectives = {} }
        elseif r.current.kind == "turnin" then
          onQuest[r.current.quest] = nil
          completed[r.current.quest] = true
        end
      end
    end
    H.neq(sequence[1].quest, 1204, "first stop must not be red Mudrock")
    -- After taking 1204 at the inn, unverified optional Byron is not current.
    local w2 = theramoreInn(onQuest, { x = 66.1, y = 46.1, completed = completed })
    local r2 = resolve(g, w2, p)
    H.isTrue(r2.current and r2.current.quest ~= 1282,
      "unverified Smiling Jim must not be current at Byron, got "
        .. tostring(r2.current and r2.current.id))
  end)
end)
