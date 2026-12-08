-- A /tl skip'd quest does not satisfy prerequisites (fix/skip-cascade).
-- Gregg at Rebel Camp, level 36: skipping Jungle Secrets (215) made Bookie
-- Herod (200) current, skipping that made The Hidden Key (328) current, and
-- so on to Report to Doren (331), none of which the NPCs offered.
-- The DB chain: 215 > 200 > 328 > 329 > 330 > 331.
local H = arg.harness
local ns = TrueLevel
local api = arg.wowapi

local CHAIN = { 215, 200, 328, 329, 330, 331 }

local function rebelCamp(extra)
  local f = { level = 36, faction = "Alliance", race = "Human", class = "ROGUE",
    mapID = 1434, zone = "Stranglethorn Vale", x = 38.0, y = 3.5, completed = {} }
  for k, v in pairs(extra or {}) do f[k] = v end
  return ns.Snapshot.fromTest(f)
end

local function guide()
  return ns.Registry.get("alliance-30-45")
end

-- Skip the first `n` chain quests the way /tl skip records them: the
-- guide's step for the quest when it has one, else the generated db step.
local function skipFirst(n)
  local g = guide()
  local p = ns.Progress.newEmpty()
  for i = 1, n do
    local q = CHAIN[i]
    local step = { id = "db-" .. q .. "-a", kind = "accept", quest = q }
    for j = 1, #g.steps do
      if g.steps[j].quest == q and g.steps[j].kind == "accept" then
        step = g.steps[j]
        break
      end
    end
    ns.Engine.skip(p, step, g)
  end
  return p
end

local function acceptIn(cands, q)
  for i = 1, #cands do
    local st = cands[i].step or cands[i]
    if st.quest == q and st.kind == "accept" then return true end
  end
  return false
end

-- The real planner merge path: guide candidates plus DB pickups.
local function planned(w, p)
  local g = guide()
  local cands = ns.Planner.candidates(g, w, p)
  ns.Planner.mergeDB(cands, w, g, p)
  return cands
end

H.describe("skip cascade", function()
  H.it("skipping the chain one quest at a time never offers the next one", function()
    for n = 1, #CHAIN - 1 do
      local p = skipFirst(n)
      local w = rebelCamp()
      local follower = CHAIN[n + 1]
      H.isFalse(acceptIn(planned(w, p), follower),
        "follower " .. follower .. " is a pickup after skipping " .. CHAIN[n])
      local r = ns.Engine.resolve(guide(), rebelCamp(), p)
      local cur = r.current and r.current.quest
      for i = 1, #CHAIN do
        H.isFalse(cur == CHAIN[i], "current is chain quest " .. tostring(cur))
      end
    end
  end)

  H.it("the DB gate holds every follower of a skipped quest", function()
    local w = rebelCamp()
    for n = 1, #CHAIN - 1 do
      local p = skipFirst(n)
      local follower = CHAIN[n + 1]
      local open, missing = ns.QuestDB.prereqsOpen(follower, w)
      H.isFalse(open, "follower " .. follower .. " passed with " .. CHAIN[n] .. " skipped")
      H.eq(missing, CHAIN[n])
      H.isFalse(acceptIn(ns.QuestDB.candidates(w), follower))
      H.eq(ns.Availability.pickupBlocked(follower, w, p), "prereq")
      H.isTrue((ns.QuestDB.explainAccept(follower, w, p.skippedQuests) or ""):find("^prereq") ~= nil)
    end
  end)

  H.it("an offered follower still passes with its prerequisite skipped", function()
    local p = skipFirst(1)
    local offered = rebelCamp({ availableQuests = { { questID = 200, title = "Bookie Herod" } } })
    H.isTrue(ns.QuestDB.prereqsOpen(200, offered))
    H.isTrue(acceptIn(ns.QuestDB.candidates(offered), 200))
    H.isTrue(acceptIn(planned(offered, p), 200), "offered 200 is a planner pickup")
    H.isTrue(ns.QuestDB.prereqsOpen(200, rebelCamp({ dialogQuestID = 200 })))
    -- The guide's own requiresQuest gate yields to the offer too.
    local st = { id = "t-200-a", kind = "accept", quest = 200, title = "Bookie Herod",
      requiresQuest = { 215 }, where = { mapID = 1434, x = 38.0, y = 3.5 } }
    H.isFalse(ns.Planner.isActionable(st, rebelCamp(), "need-accept", p))
    H.isTrue(ns.Planner.isActionable(st, offered, "need-accept", p))
    ns.Planner.resetPrereqWaits(nil)
  end)

  H.it("/tl why and /tl avail name the skipped prerequisite", function()
    local p = skipFirst(1)
    -- A DB-gated accept records the wait when the planner meets it.
    local st = { id = "t-200-a", kind = "accept", quest = 200, title = "Bookie Herod",
      where = { mapID = 1434, x = 38.0, y = 3.5 } }
    H.isFalse(ns.Planner.isActionable(st, rebelCamp(), "need-accept", p))
    H.eq(ns.Planner.prereqWaits["t-200-a"], "waits on Jungle Secrets (skipped)")
    ns.Planner.resetPrereqWaits(nil)
    -- The guide's a30-200-a waits (it is not hidden), so resolving the guide
    -- records the wait through the planner's requiresQuest gate.
    ns.Engine.resolve(guide(), rebelCamp(), p)
    local lines = ns.Planner.formatPrereqWaits(guide(), rebelCamp(), p)
    ns.Planner.resetPrereqWaits(nil)
    local found = false
    for i = 1, #lines do
      if lines[i] == "Waiting: Bookie Herod waits on Jungle Secrets (skipped)" then found = true end
    end
    H.isTrue(found, table.concat(lines, " | "))
    H.eq(ns.QuestDB.explainAccept(200, rebelCamp(), p.skippedQuests), "prereq (Jungle Secrets (skipped))")
    H.eq(ns.QuestDB.explainAccept(200, rebelCamp()), "prereq (Jungle Secrets)")
  end)
end)

-- The whole guide through Engine.resolve and the planner, not a helper:
-- the Engine once marked a guide accept whose requiresQuest named a skipped
-- quest as satisfied ("prereq-skipped"), hiding it and counting it as done.
local FOLLOWERS = { 200, 328, 329, 330, 331 }

local function chainStepsOf(g, q)
  local out = {}
  for i = 1, #g.steps do
    local st = g.steps[i]
    -- A turn-in of a quest not in the log reads "not-in-log" for every
    -- quest, skip or not, so only accept and complete steps are checked.
    if st.quest == q and (st.kind == "accept" or st.kind == "complete") then
      out[#out + 1] = st
    end
  end
  return out
end

H.describe("skip cascade through the whole guide", function()
  H.it("skipping 215 at level 36 in Rebel Camp: no follower is current or counted done", function()
    local g = guide()
    for n = 1, #CHAIN - 1 do
      local p = skipFirst(n)
      local w = rebelCamp()
      local r = ns.Engine.resolve(g, w, p)
      for k = n + 1, #CHAIN do
        local q = CHAIN[k]
        H.isFalse(r.current and r.current.quest == q, "current is follower " .. q .. " after skipping " .. n)
        H.isFalse(r.next and r.next.quest == q, "next is follower " .. q .. " after skipping " .. n)
        local steps = chainStepsOf(g, q)
        for i = 1, #steps do
          local ok, why = ns.Engine.stepSatisfied(steps[i], w, p, g)
          H.isFalse(ok, steps[i].id .. " counted done (" .. tostring(why) .. ") after skipping " .. n)
        end
      end
      ns.Planner.resetPrereqWaits(nil)
    end
  end)

  H.it("the plain guide walk never makes a waiting follower current", function()
    local g = guide()
    local p = skipFirst(1)
    local w = rebelCamp({ mapID = false })
    w.mapID = nil
    local r = ns.Engine.resolve(g, w, p)
    for i = 1, #FOLLOWERS do
      H.isFalse(r.current and r.current.quest == FOLLOWERS[i], "walk current is " .. FOLLOWERS[i])
    end
  end)

  H.it("with 200 offered live, its guide step becomes current", function()
    local g = guide()
    local p = skipFirst(1)
    local w = rebelCamp({ availableQuests = { { questID = 200, title = "Bookie Herod" } } })
    local r = ns.Engine.resolve(g, w, p)
    H.eq(r.current and r.current.id, "a30-200-a")
    ns.Planner.resetPrereqWaits(nil)
  end)
end)

H.describe("waiting follower complete step", function()
  H.it("a complete step of a waiting follower is neither current nor next", function()
    local g = { id = "t-wait", steps = {
      { id = "t-194-a", kind = "accept", quest = 194, title = "Follower", requiresQuest = { 583 } },
      { id = "t-194-c", kind = "complete", quest = 194, title = "Follower" },
      { id = "t-194-b", kind = "buy", quest = 194, title = "Follower" },
    } }
    local p = ns.Progress.newEmpty()
    p.skippedQuests[583] = true
    local w = rebelCamp({ mapID = false })
    w.mapID = nil
    local r = ns.Engine.resolve(g, w, p)
    local cur, nxt = r.current, r.next
    -- computed is the walk's own pick, before the not-in-log display audit.
    H.isFalse(r.computed and r.computed.quest == 194, "computed is " .. tostring(r.computed and r.computed.id))
    H.isFalse(cur and cur.quest == 194, "current is " .. tostring(cur and cur.id))
    H.isFalse(nxt and nxt.quest == 194, "next is " .. tostring(nxt and nxt.id))
    ns.Planner.resetPrereqWaits(nil)
  end)
end)

H.describe("completion capture", function()
  H.it("Snapshot.rearmBulk makes the bulk call be asked again", function()
    api.reset()
    local had = C_QuestLog.GetAllCompletedQuestIDs
    local calls = 0
    C_QuestLog.GetAllCompletedQuestIDs = function() calls = calls + 1; return {} end
    local ok, err = pcall(function()
      local g = { id = "t", steps = { { quest = 200 } } }
      ns.Snapshot.capture(g)
      ns.Snapshot.capture(g)
      H.eq(calls, 1)
      ns.Snapshot.rearmBulk()
      ns.Snapshot.capture(g)
      H.eq(calls, 2)
    end)
    C_QuestLog.GetAllCompletedQuestIDs = had
    api.reset()
    if not ok then
      error(err, 0)
    end
  end)

  H.it("an empty bulk completed list falls back to the per-id flag", function()
    api.reset()
    api.complete(215)
    local had = C_QuestLog.GetAllCompletedQuestIDs
    C_QuestLog.GetAllCompletedQuestIDs = function() return {} end
    local ok, err = pcall(function()
      local w = ns.Snapshot.capture({ id = "t", steps = { { quest = 200 } } })
      H.isTrue(w.completed[215] == true, "215 read done through IsQuestFlaggedCompleted")
      H.isFalse(acceptIn(ns.QuestDB.candidates(w), 215))
    end)
    C_QuestLog.GetAllCompletedQuestIDs = had
    api.reset()
    if not ok then
      error(err, 0)
    end
  end)

  H.it("a non-empty bulk list is still used as the whole answer", function()
    api.reset()
    local had = C_QuestLog.GetAllCompletedQuestIDs
    C_QuestLog.GetAllCompletedQuestIDs = function() return { 215 } end
    local ok, err = pcall(function()
      local w = ns.Snapshot.capture({ id = "t", steps = { { quest = 200 } } })
      H.isTrue(w.completed[215] == true)
    end)
    C_QuestLog.GetAllCompletedQuestIDs = had
    api.reset()
    if not ok then
      error(err, 0)
    end
  end)
end)
