local H = arg.harness
local ns = TrueLevel

local function resetChar()
  TrueLevelCharDB = { unavailable = {}, confirmed = {}, guides = {} }
  ns.charDB = TrueLevelCharDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  TrueLevelAccountDB.recorder = ns.Recorder.defaults()
  ns.accountDB = TrueLevelAccountDB
  ns.Availability.resetSession()
end

H.describe("pickup availability", function()
  H.it("blocks a completed, under-level, exclusive, or char-marked pickup", function()
    resetChar()
    local world = { level = 20, completed = { [1204] = true }, onQuest = {} }
    H.eq(ns.Availability.pickupBlocked(1204, world), nil)
    world.completed[1204] = nil
    H.eq(ns.Availability.pickupBlocked(1204, { level = 10, completed = {}, onQuest = {} }), "level")
    H.eq(ns.Availability.pickupBlocked(1282, { level = 34, completed = { [1302] = true }, onQuest = {} }), "exclusive")
    ns.Availability.mark(1282, "not-offered", { level = 34, npc = 4921 })
    H.eq(ns.Availability.pickupBlocked(1282, { level = 34, completed = {}, onQuest = {} }), "not-offered")
    ns.Availability.unmark(1282)
    H.eq(ns.Availability.pickupBlocked(1282, { level = 34, completed = {}, onQuest = {} }), nil)
  end)

  H.it("treats Morgan Stern 1260 as a breadcrumb that vanishes once 1204 is taken", function()
    resetChar()
    H.isTrue(ns.QuestDB.isBreadcrumb(1260))
    H.isFalse(ns.QuestDB.isBreadcrumb(1204))
    H.isFalse(ns.QuestDB.breadcrumbGone(1260, { completed = {}, onQuest = {} }))
    H.isTrue(ns.QuestDB.breadcrumbGone(1260, { completed = {}, onQuest = { [1204] = { complete = false } } }))
    H.isTrue(ns.QuestDB.breadcrumbGone(1260, { completed = { [1204] = true }, onQuest = {} }))
    H.eq(ns.Availability.pickupBlocked(1260, { level = 34, completed = {}, onQuest = { [1204] = { complete = false } } }), "breadcrumb")
  end)

  H.it("matches gossip offers by quest ID or title", function()
    local list = { { questID = 1204, title = "Mudrock Soup and Bugs" } }
    H.isTrue(ns.Availability.gossipHasQuest(list, 1204, "Mudrock Soup and Bugs"))
    H.isTrue(ns.Availability.gossipHasQuest(list, nil, "mudrock soup and bugs"))
    H.isFalse(ns.Availability.gossipHasQuest(list, 1282, "They Call Him Smiling Jim"))
  end)

  H.it("marks a pending pickup unavailable when gossip does not offer it", function()
    resetChar()
    local guide = {
      id = "avail-test",
      steps = {
        { id = "jim-a", kind = "accept", quest = 1282, title = "They Call Him Smiling Jim",
          where = { npc = "Guard Byron" } },
      },
    }
    ns.App = ns.App or {}
    ns.App.activeGuide = function()
      return guide
    end
    local world = { level = 34, completed = {}, onQuest = {} }
    -- 0.7.9: only a full, non-empty offer list (gossip / greeting) marks.
    local offers = { { questID = 1260, title = "Morgan Stern" } }
    local marked = ns.Availability.onDialogue(world, offers, 4921, "Guard Byron", nil, true)
    H.isTrue(marked)
    H.eq(ns.Availability.getMark(1282).reason, "not-offered")
    H.notNil(ns.accountDB.recorder.notOffered[1282])
    H.eq(ns.accountDB.recorder.notOffered[1282].npc, 4921)
  end)

  H.it("confirms a quest that is actually on the gossip list", function()
    resetChar()
    local guide = {
      id = "avail-test",
      steps = {
        { id = "soup-a", kind = "accept", quest = 1204, title = "Mudrock Soup and Bugs",
          where = { npc = "Morgan Stern" } },
      },
    }
    ns.App = ns.App or {}
    ns.App.activeGuide = function()
      return guide
    end
    local world = { level = 34, completed = {}, onQuest = {} }
    ns.Availability.onDialogue(world, { { questID = 1204, title = "Mudrock Soup and Bugs" } }, 4794, "Morgan Stern", nil)
    H.isTrue(ns.Availability.isConfirmed(1204))
    H.eq(ns.Availability.getMark(1204), nil)
  end)

  H.it("Engine treats a marked pickup as satisfied so the planner can skip it", function()
    resetChar()
    ns.Availability.mark(1282, "not-offered", { level = 34 })
    local step = { id = "jim-a", kind = "accept", quest = 1282, title = "Jim" }
    local world = { level = 34, completed = {}, onQuest = {} }
    local ok, why = ns.Engine.stepSatisfied(step, world, ns.Progress.newEmpty())
    H.isTrue(ok)
    H.eq(why, "unavailable")
  end)

  H.it("unskip restores the last skipped step and clears an unavailable mark", function()
    resetChar()
    local p = ns.Progress.newEmpty()
    local step = { id = "jim-a", kind = "accept", quest = 1282 }
    ns.Availability.mark(1282, "not-offered", { level = 34 })
    ns.Engine.skip(p, step)
    H.isTrue(p.skipped["jim-a"])
    local rec = ns.Engine.unskip(p)
    H.eq(rec.id, "jim-a")
    H.isTrue(p.skipped["jim-a"] == nil)
    H.eq(ns.Availability.getMark(1282), nil)
  end)

  H.it("proximityMiss passes the active guide progress to pickupBlocked", function()
    resetChar()
    local savedApp, savedProg, savedBlocked = ns.App, ns.Progress.forGuide, ns.Availability.pickupBlocked
    local skips = { [5] = true }
    local got
    ns.App = { activeGuide = function() return { id = "g" } end }
    ns.Progress.forGuide = function() return { skippedQuests = skips } end
    ns.Availability.pickupBlocked = function(_, _, progress)
      got = progress
      return nil
    end
    local ok, err = pcall(ns.Availability.proximityMiss, { level = 30 }, { kind = "accept", quest = 1204 })
    ns.App, ns.Progress.forGuide, ns.Availability.pickupBlocked = savedApp, savedProg, savedBlocked
    if not ok then
      error(err, 0)
    end
    H.notNil(got)
    H.eq(got.skippedQuests, skips)
  end)
end)
