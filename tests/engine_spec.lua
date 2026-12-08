local H = arg.harness
local F = arg.fixture
local ns = TrueLevel

H.describe("step engine tracking", function()
  H.it("starts on the first accept for a fresh character", function()
    local id = F.currentId(F.guide(), F.world({ level = 1 }), F.progress())
    H.eq(id, "q1-a")
  end)

  H.it("advances to complete when the quest is in the log", function()
    local w = F.world({
      onQuest = { [1] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 10 } } } },
    })
    H.eq(F.currentId(F.guide(), w, F.progress()), "q1-c")
  end)

  H.it("keeps a speak-with quest on complete until ReadyForTurnIn", function()
    local w = F.world({
      onQuest = { [1] = { complete = false, objectives = {} } },
    })
    H.eq(F.currentId(F.guide(), w, F.progress()), "q1-c")
  end)

  H.it("turns in a no-objective quest once the live complete flag is set", function()
    local w = F.world({
      onQuest = { [1] = { complete = true, objectives = {} } },
    })
    H.eq(F.currentId(F.guide(), w, F.progress()), "q1-t")
  end)

  H.it("advances to turnin when objectives are finished", function()
    local w = F.world({
      onQuest = { [1] = { complete = true, objectives = { { finished = true } } } },
    })
    H.eq(F.currentId(F.guide(), w, F.progress()), "q1-t")
  end)

  H.it("leaves complete/turnin behind once the quest is flagged completed", function()
    local w = F.world({ completed = { [1] = true } })
    H.eq(F.currentId(F.guide(), w, F.progress()), "goto-camp")
  end)

  H.it("returns to accept after abandon (removed, not flagged completed)", function()
    local w = F.world({ completed = {}, onQuest = {} })
    H.eq(F.currentId(F.guide(), w, F.progress()), "q1-a")
  end)

  H.it("does not skip an earlier unfinished quest because a later one is done", function()
    local w = F.world({ completed = { [3] = true } })
    H.eq(F.currentId(F.guide(), w, F.progress()), "q1-a")
  end)

  H.it("jumps to the first unfinished step after a reload with mixed log + completed", function()
    local w = F.world({
      completed = { [1] = true },
      onQuest = { [2] = { complete = false, objectives = {} } },
    })
    -- goto is travel: later quest 2 is in the log, so goto is passed
    H.eq(F.currentId(F.guide(), w, F.progress()), "q2-t")
  end)

  H.it("passes a travel step when a later quest is already in the log", function()
    local w = F.world({
      completed = { [1] = true },
      onQuest = { [2] = { complete = false, objectives = {} } },
    })
    local g, p = F.guide(), F.progress()
    local ok, why = ns.Engine.stepSatisfied(g.steps[4], w, p, g)
    H.isTrue(ok)
    H.eq(why, "passed")
  end)

  H.it("shared quests (in log without an accept event) still satisfy accept", function()
    local w = F.world({
      onQuest = { [1] = { complete = false, objectives = { { finished = false } } } },
    })
    H.eq(F.currentId(F.guide(), w, F.progress()), "q1-c")
  end)

  H.it("mark-done advances a travel step without a quest event", function()
    local g, p = F.guide(), F.progress()
    local w = F.world({ completed = { [1] = true } })
    H.eq(F.currentId(g, w, p), "goto-camp")
    ns.Engine.markDone(p, g.steps[4])
    H.eq(F.currentId(g, w, p), "q2-a")
  end)

  H.it("ding waits for the player level", function()
    local g, p = F.guide(), F.progress()
    local w = F.world({
      completed = { [1] = true, [2] = true, [9] = true, [3] = true },
      level = 7,
      class = "MAGE",
    })
    H.eq(F.currentId(g, w, p), "ding8")
    w.level = 8
    -- warrior-only train is not applicable
    H.eq(F.currentId(g, w, p), "q4-a")
  end)

  H.it("class-filtered steps are skipped for other classes", function()
    local g = F.guide()
    local w = F.world({ class = "MAGE", level = 8, completed = { [1] = true, [2] = true, [9] = true, [3] = true } })
    local ok, why = ns.Engine.stepSatisfied(g.steps[11], w, F.progress(), g)
    H.isTrue(ok)
    H.eq(why, "not-applicable")
  end)
end)

H.describe("skip and previous", function()
  H.it("skipping an accept does not trap later steps of the same quest", function()
    local g, p = F.guide(), F.progress()
    local w = F.world()
    ns.Engine.skip(p, g.steps[1]) -- q1-a
    -- q1 complete/turnin cascade; goto has no later quest evidence, so it is current
    H.eq(F.currentId(g, w, p), "goto-camp")
  end)

  H.it("a follower of a skipped required quest waits: not current, not done", function()
    local g, p = F.guide(), F.progress()
    local w = F.world()
    ns.Engine.skip(p, g.steps[1]) -- skip quest 1
    ns.Engine.markDone(p, g.steps[4]) -- pass goto
    -- q2 requires 1, which was skipped and is not in the log: q2 waits
    -- (fix/skip-cascade), so it is passed over but never counted as done.
    H.eq(F.currentId(g, w, p), "side-a")
    local q2a = ns.Engine.findStep(g, "q2-a")
    H.isFalse((ns.Engine.stepSatisfied(q2a, w, p, g)))
    H.eq(ns.Engine.waitsOnSkipped(q2a, w, p), 1)
  end)

  H.it("skipping a side quest does not skip a later unrelated quest", function()
    local g, p = F.guide(), F.progress()
    local w = F.world({ completed = { [1] = true, [2] = true } })
    H.eq(F.currentId(g, w, p), "side-a")
    ns.Engine.skip(p, g.steps[7])
    H.eq(F.currentId(g, w, p), "q3-a")
  end)

  H.it("skipping a quest hides complete and turn-in even if it stays in the log", function()
    local g, p = F.guide(), F.progress()
    local w = F.world({
      onQuest = { [1] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 10 } } } },
    })
    H.eq(F.currentId(g, w, p), "q1-c")
    ns.Engine.skip(p, g.steps[2], g) -- complete of quest 1
    local id = F.currentId(g, w, p)
    H.neq(id, "q1-c")
    H.neq(id, "q1-t")
    H.isTrue(p.skippedQuests[1], "skip must survive resolve while the quest is still in the log")
    ns.Engine.unskip(p, g)
    H.eq(F.currentId(g, w, p), "q1-c")
  end)

  H.it("skipstep hides only that step and still refuses an unready turn-in", function()
    local g, p = F.guide(), F.progress()
    local w = F.world({
      onQuest = { [1] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 10 } } } },
    })
    ns.Engine.skipStep(p, g.steps[2]) -- complete only
    H.isTrue(p.skipped["q1-c"])
    H.isTrue(not p.skippedQuests[1])
    local id, r = F.currentId(g, w, p)
    H.neq(id, "q1-t", "unready turn-in must not become current")
    if r.current then
      H.neq(r.current.kind, "turnin")
    end
    local ok, why = ns.Engine.stepSatisfied(g.steps[3], w, p, g)
    H.isTrue(ok)
    H.eq(why, "objectives-open")
  end)

  H.it("an unready turn-in is never current even if every other step is force-done", function()
    local g, p = F.guide(), F.progress()
    local w = F.world({
      onQuest = { [1] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 10 } } } },
    })
    for i = 1, #g.steps do
      if g.steps[i].id ~= "q1-t" then
        p.forceDone[g.steps[i].id] = true
      end
    end
    local id, r = F.currentId(g, w, p)
    H.neq(id, "q1-t")
    if r.current then
      H.neq(r.current.kind, "turnin")
    end
    H.isFalse(ns.Engine.questReady(w, 1))
    H.isFalse(ns.Planner.isActionable(g.steps[3], w, "need-turnin"))
  end)

  H.it("previous undoes a skip", function()
    local g, p = F.guide(), F.progress()
    local w = F.world()
    ns.Engine.skip(p, g.steps[1])
    H.eq(F.currentId(g, w, p), "goto-camp")
    ns.Engine.previous(g, w, p)
    H.eq(F.currentId(g, w, p), "q1-a")
  end)

  H.it("previous on a world-completed step pins display without rewriting the log", function()
    local g, p = F.guide(), F.progress()
    local w = F.world({
      onQuest = { [1] = { complete = false, objectives = { { finished = false } } } },
    })
    H.eq(F.currentId(g, w, p), "q1-c")
    ns.Engine.previous(g, w, p)
    local id, r = F.currentId(g, w, p)
    H.eq(id, "q1-a")
    H.eq(r.computed.id, "q1-c")
    H.eq(p.pinnedStepId, "q1-a")
  end)

  H.it("resync clears a display pin and returns to the computed step", function()
    local g, p = F.guide(), F.progress()
    local w = F.world({
      onQuest = { [1] = { complete = false, objectives = { { finished = false } } } },
    })
    ns.Engine.previous(g, w, p)
    ns.Engine.resync(p)
    H.eq(F.currentId(g, w, p), "q1-c")
  end)
end)
