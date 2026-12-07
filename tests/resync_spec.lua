local H = arg.harness
local F = arg.fixture
local ns = TrueLevel

H.describe("resync and persistence", function()
  H.it("login snapshot of completed Northshire-style chain lands on the next travel", function()
    local g, p = F.guide(), F.progress()
    local w = F.world({ completed = { [1] = true, [2] = true } })
    H.eq(F.currentId(g, w, p), "side-a")
  end)

  H.it("looksInconsistent when lastStepId is already satisfied by the log", function()
    local g, p = F.guide(), F.progress()
    local w = F.world()
    F.currentId(g, w, p)
    H.eq(p.lastStepId, "q1-a")
    w = F.world({
      onQuest = { [1] = { complete = false, objectives = { { finished = false } } } },
    })
    local bad, why = ns.Engine.looksInconsistent(g, w, p)
    H.isTrue(bad)
    H.eq(why, "last-already-satisfied")
  end)

  H.it("resolve after that inconsistency moves to the real current step", function()
    local g, p = F.guide(), F.progress()
    local w = F.world()
    F.currentId(g, w, p)
    w = F.world({
      onQuest = { [1] = { complete = true, objectives = { { finished = true } } } },
    })
    ns.Engine.resync(p)
    H.eq(F.currentId(g, w, p), "q1-t")
  end)

  H.it("progress overrides survive a simulated reload", function()
    local g = F.guide()
    local p = F.progress()
    ns.Engine.skip(p, g.steps[1])
    -- serialize like SavedVariables
    local saved = {
      skipped = {},
      skippedQuests = {},
      forceDone = {},
      pinnedStepId = p.pinnedStepId,
      lastStepId = p.lastStepId,
    }
    for k, v in pairs(p.skipped) do
      saved.skipped[k] = v
    end
    for k, v in pairs(p.skippedQuests) do
      saved.skippedQuests[k] = v
    end
    local w = F.world()
    H.eq(F.currentId(g, w, saved), "goto-camp")
  end)

  H.it("already-completed whole guide reports done", function()
    local g, p = F.guide(), F.progress()
    local w = F.world({
      level = 10,
      class = "MAGE",
      completed = { [1] = true, [2] = true, [9] = true, [3] = true, [4] = true },
    })
    local _, r = F.currentId(g, w, p)
    H.isTrue(r.done)
    H.isNil(r.current)
  end)

  H.it("out-of-order: quest 2 completed while quest 1 is still in the log stays on quest 1", function()
    local w = F.world({
      completed = { [2] = true },
      onQuest = { [1] = { complete = false, objectives = { { finished = false } } } },
    })
    H.eq(F.currentId(F.guide(), w, F.progress()), "q1-c")
  end)

  H.it("arrive radius completes a goto when the player is standing on it", function()
    local g = F.guide()
    g.steps[4].arrive = true
    local w = F.world({
      completed = { [1] = true },
      mapID = 1429,
      x = 40.5,
      y = 40.2,
    })
    H.eq(F.currentId(g, w, F.progress()), "q2-a")
  end)
end)
