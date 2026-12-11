-- 0.11.0 skip with undo, a skipped list, and auto-skip grey quests.
local H = arg.harness
local ns = TrueLevel

local DUST = 1445
local root = TrueLevelRoot or "."

local function withSettings(fn)
  local prevAccount, prevNs = TrueLevelAccountDB, ns.accountDB
  local prevChar, prevCharNs = TrueLevelCharDB, ns.charDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  TrueLevelCharDB = ns.Progress.defaultsChar()
  ns.charDB = TrueLevelCharDB
  local ok, err = pcall(fn)
  TrueLevelAccountDB, ns.accountDB = prevAccount, prevNs
  TrueLevelCharDB, ns.charDB = prevChar, prevCharNs
  if not ok then
    error(err)
  end
end

-- Theramore at 34 with Bartolo's Yeti Fur Cloak (565) in the log and no
-- Fine Thread: the planner picks the QuestDB buy step db-565-b.
local function bartoloWorld()
  local completed = {}
  local ids = ns.QuestDB.zoneQuests(DUST)
  for i = 1, #ids do
    completed[ids[i]] = true
  end
  return ns.Snapshot.fromTest({
    level = 34, class = "ROGUE", race = "Human", faction = "Alliance",
    mapID = DUST, zone = "Dustwallow Marsh", x = 67.7, y = 47.3,
    onQuest = { [565] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 1 } } } },
    completed = completed,
  })
end

local function shows(r, quest)
  return (r.current and r.current.quest == quest) or (r.next and r.next.quest == quest) or false
end

local function loadApp()
  local chunk = assert(loadfile(root .. "/TrueLevel.lua"))
  chunk("TrueLevel", TrueLevel)
end

H.describe("0.11.0 B skip acts on the step the window shows", function()
  H.it("skipping the db buy step hides every step for that quest; undo brings it back", function()
    withSettings(function()
      local g = ns.Registry.get("alliance-30-45")
      local w = bartoloWorld()
      local p = ns.Progress.newEmpty()
      local r = ns.Engine.resolve(g, w, p)
      H.eq(r.current and r.current.id, "db-565-b", "setup: the planner shows the buy step")
      ns.Engine.skip(p, r.current, g)
      r = ns.Engine.resolve(g, w, p)
      H.isFalse(shows(r, 565), "no 565 step after skip")
      H.isTrue(p.skippedQuests[565])
      local rec = ns.Engine.unskip(p, g)
      H.notNil(rec)
      r = ns.Engine.resolve(g, w, p)
      H.eq(r.current and r.current.id, "db-565-b", "undo restores it")
    end)
  end)

  H.it("skipstep on a db step hides that step only", function()
    withSettings(function()
      local g = ns.Registry.get("alliance-30-45")
      local w = bartoloWorld()
      local p = ns.Progress.newEmpty()
      local r = ns.Engine.resolve(g, w, p)
      ns.Engine.skipStep(p, r.current)
      r = ns.Engine.resolve(g, w, p)
      H.neq(r.current and r.current.id, "db-565-b")
      H.isNil(p.skippedQuests[565], "skipstep is not a quest skip")
    end)
  end)

  H.it("App:skip skips the displayed step (ns.lastResult), and App:undo reverts it", function()
    withSettings(function()
      loadApp()
      local g = ns.Registry.get("alliance-30-45")
      local w = bartoloWorld()
      local cap = ns.App.capture
      ns.App.capture = function()
        return w, g
      end
      -- 0.16.7: App:resolve captures through captureWorld (no publish).
      local capW = ns.App.captureWorld
      ns.App.captureWorld = ns.App.capture
      ns.Progress.setGuideId(g.id, true)
      local r = ns.App:resolve("test")
      H.eq(r.current and r.current.id, "db-565-b")
      -- The window shows something the fresh engine call would not pick:
      -- skip must act on what the player sees.
      ns.lastResult = { current = r.current, next = r.next, guideId = g.id }
      ns.App:skip()
      r = ns.App:resolve("test")
      H.isFalse(shows(r, 565), "skip button hid the shown quest")
      H.isTrue(ns.App:undoVisible(ns.App.lastSkipAt + 9), "Undo shows for 10 s")
      H.isFalse(ns.App:undoVisible(ns.App.lastSkipAt + 11), "and then hides")
      ns.App:undo()
      r = ns.App:resolve("test")
      H.eq(r.current and r.current.id, "db-565-b", "undo restored it")
      ns.App.capture = cap
      ns.App.captureWorld = capW
    end)
  end)

  H.it("skipping a generated zone-done or in-flight step records nothing", function()
    withSettings(function()
      loadApp()
      local g = ns.Registry.get("alliance-30-45")
      local w = bartoloWorld()
      local cap = ns.App.capture
      ns.App.capture = function() return w, g end
      local capW = ns.App.captureWorld
      ns.App.captureWorld = ns.App.capture
      ns.Progress.setGuideId(g.id, true)
      ns.App:resolve("test")
      local function p() return ns.Progress.forGuide(g.id) end
      local function generated()
        local n = 0
        for _, rec in ipairs(p().skipOrder) do
          if rec.id and tostring(rec.id):find("^tl%-") then n = n + 1 end
        end
        return n
      end
      -- No quest on the target: no-op, no undo record.
      ns.lastResult = { guideId = g.id, current = { id = "tl-zone-done-1445", zoneDone = true, target = { id = "x", kind = "goto" } } }
      ns.App:skip()
      ns.App:skipStep()
      H.eq(generated(), 0)
      H.isNil(p().skipped["tl-zone-done-1445"], "nothing hidden")
      -- In flight: no-op.
      ns.lastResult = { guideId = g.id, current = { id = "tl-inflight", inFlight = true } }
      ns.App:skip()
      H.eq(generated(), 0)
      H.isNil(p().skipped["tl-inflight"])
      -- Negative control: a target with a quest is skipped, under the quest id.
      ns.lastResult = { guideId = g.id, current = { id = "tl-zone-done-1445", zoneDone = true, target = { id = "db-565-b", kind = "goto", quest = 565 } } }
      ns.App:skip()
      H.isTrue(p().skippedQuests[565])
      H.isNil(p().skipped["tl-zone-done-1445"])
      H.eq(p().skipOrder[#p().skipOrder].quest, 565, "undo record is for the quest")
      ns.App.capture = cap
      ns.App.captureWorld = capW
    end)
  end)

  H.it("unskipEntry drops orphan undo records of any scope", function()
    local p = ns.Progress.newEmpty()
    local g = { id = "x", steps = { { id = "a", kind = "goto", quest = 7 } } }
    ns.Engine.skipStep(p, g.steps[1])
    H.eq(#p.skipOrder, 1)
    ns.Engine.unskipEntry(p, g, { key = "q7", quest = 7, title = "t" })
    H.eq(#p.skipOrder, 0, "step-scope record for quest 7 gone")
    ns.Engine.skipStep(p, { id = "b", kind = "goto" })
    ns.Engine.unskipEntry(p, g, { key = "sb", id = "b", title = "b" })
    H.eq(#p.skipOrder, 0)
    H.isNil(ns.Engine.unskip(p, g), "nothing left to undo")
  end)

  H.it("the undo stack is bounded at 20", function()
    local p = ns.Progress.newEmpty()
    for i = 1, 25 do
      ns.Engine.skipStep(p, { id = "s" .. i, kind = "goto" })
    end
    H.eq(#p.skipOrder, ns.Engine.UNDO_LIMIT)
    H.eq(ns.Engine.UNDO_LIMIT, 20)
    H.eq(p.skipOrder[1].id, "s6", "oldest dropped first")
    -- Negative control: the skips themselves stay.
    H.isTrue(p.skipped.s1)
  end)
end)

H.describe("0.11.0 B Skipped (N) list and unskip one", function()
  H.it("lists quest and step skips and unskips one without touching the rest", function()
    local g = {
      id = "t-skiplist", title = "t", faction = "Alliance", minLevel = 1, maxLevel = 60,
      steps = {
        { id = "a-a", kind = "accept", quest = 91001, title = "Alpha" },
        { id = "a-t", kind = "turnin", quest = 91001, title = "Alpha" },
        { id = "b-a", kind = "accept", quest = 91002, title = "Bravo" },
        { id = "go", kind = "goto", title = "Somewhere" },
      },
    }
    local p = ns.Progress.newEmpty()
    ns.Engine.skip(p, g.steps[1], g)
    ns.Engine.skip(p, g.steps[3], g)
    ns.Engine.skipStep(p, g.steps[4])
    local list = ns.Engine.skipList(p, g)
    H.eq(#list, 3)
    H.eq(ns.Display.skippedLine(p, g), "Skipped (3)")
    local bravo
    for i = 1, #list do
      if list[i].quest == 91002 then
        bravo = list[i]
      end
    end
    H.notNil(bravo)
    ns.Engine.unskipEntry(p, g, bravo)
    H.isNil(p.skippedQuests[91002])
    H.isNil(p.skipped["b-a"])
    H.isTrue(p.skippedQuests[91001], "Alpha stays skipped")
    H.isTrue(p.skipped["a-t"])
    H.eq(#ns.Engine.skipList(p, g), 2)
    -- Negative control: nothing skipped, no line.
    H.isNil(ns.Display.skippedLine(ns.Progress.newEmpty(), g))
  end)

  H.it("0.14.2 stale saved step ids are pruned, generated ids still show", function()
    local g = { id = "stale-test", steps = { { id = "go", kind = "goto", title = "Somewhere" } } }
    local p = ns.Progress.newEmpty()
    p.skipped["a30-185-a"] = true
    p.skipped["tl-vendor-repair-34"] = true
    p.skipOrder = { { id = "a30-185-a", scope = "step" } }
    local list = ns.Engine.skipList(p, g)
    H.eq(#list, 1)
    H.eq(list[1].title, "Repair stop (level 34)")
    H.isNil(p.skipped["a30-185-a"])
    H.eq(#p.skipOrder, 0)
    H.isTrue(p.skipped["tl-vendor-repair-34"])
  end)
end)

H.describe("0.11.0 B auto-skip grey quests", function()
  -- Level 50 in Dustwallow: 1204 (38) and 1218 (35) are grey, 1166 (43) is not.
  local function greyGuide()
    return {
      id = "t-grey", title = "t", faction = "Alliance", minLevel = 1, maxLevel = 60,
      steps = {
        { id = "g-a", kind = "accept", quest = 1204, title = "Grey pickup", qlevel = 30,
          where = { mapID = DUST, map = "Dustwallow Marsh", x = 66, y = 46 } },
        { id = "g-c", kind = "complete", quest = 1218, title = "Grey in log", qlevel = 30,
          where = { mapID = DUST, map = "Dustwallow Marsh", x = 60, y = 40 } },
        { id = "ok-a", kind = "accept", quest = 1166, title = "On level", qlevel = 45,
          where = { mapID = DUST, map = "Dustwallow Marsh", x = 68, y = 48 } },
      },
    }
  end
  local function greyWorld()
    return ns.Snapshot.fromTest({
      level = 50, faction = "Alliance", mapID = DUST, x = 66, y = 46,
      onQuest = { [1218] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 3 } } } },
    })
  end
  local function hasStep(r, id)
    if r.current and r.current.id == id or r.next and r.next.id == id then
      return true
    end
    for i = 1, #(r.pickups or {}) do
      if r.pickups[i].id == id then
        return true
      end
    end
    return false
  end

  H.it("default on: grey quests not in the log never become steps; grey in-log is never forced", function()
    withSettings(function()
      H.eq(ns.Settings.get("autoSkipGrey"), true, "default on")
      -- On level 1166 (43) at 50 sits under the default Max quest level
      -- below you (4); this test is about grey, so widen that cutoff.
      ns.Settings.set("underLevel", 10)
      local p = ns.Progress.newEmpty()
      local r = ns.Engine.resolve(greyGuide(), greyWorld(), p)
      H.isFalse(hasStep(r, "g-a"), "grey pickup hidden")
      H.neq(r.current and r.current.id, "g-c", "grey in-log is not forced")
      H.eq(r.current and r.current.id, "ok-a")
      local lines = ns.Engine.greyNotices(r, p)
      H.eq(#lines, 1)
      H.isTrue(lines[1]:find("^Grey: abandon or finish%? ") ~= nil, lines[1])
      H.eq(#ns.Engine.greyNotices(r, p), 0, "shown once")
    end)
  end)

  H.it("negative control: setting off offers the grey pickup again", function()
    withSettings(function()
      ns.Settings.set("autoSkipGrey", false)
      TrueLevelAccountDB.settings.efficiencyMode = "complete"
      local r = ns.Engine.resolve(greyGuide(), greyWorld(), ns.Progress.newEmpty())
      H.isTrue(hasStep(r, "g-a") or hasStep(r, "g-c"), "grey work visible with the setting off")
    end)
  end)
end)

H.describe("0.11.0 B Undo button follows the 10 s window", function()
  H.it("syncUndo shows the button after a skip and hides it after 10 s", function()
    withSettings(function()
      loadApp()
      local savedUI = ns.UI
      assert(loadfile(root .. "/UI/Frame.lua"))()
      local UI = ns.UI
      local btn = { shown = false }
      function btn:Show() self.shown = true end
      function btn:Hide() self.shown = false end
      UI.undoBtn = btn
      local clock = 100
      local prevGetTime = _G.GetTime
      _G.GetTime = function() return clock end
      local ok, err = pcall(function()
        ns.App.lastSkipAt = nil
        UI:syncUndo()
        H.isFalse(btn.shown, "no skip, no Undo")
        ns.App:afterSkip()
        UI:syncUndo()
        H.isTrue(btn.shown, "Undo right after a skip")
        clock = 111
        UI:syncUndo()
        H.isFalse(btn.shown, "gone after 10 s")
      end)
      _G.GetTime = prevGetTime
      ns.UI = savedUI
      if not ok then
        error(err, 0)
      end
    end)
  end)
end)
