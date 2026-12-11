-- Max quest level below you (Settings "underLevel", default 4): pickups
-- more than that many levels under the player leave the route, auto-accept
-- in route mode refuses them, and /tl why names them. Quests in the log,
-- level 0 quests and chain openers whose chain ends in range stay.
local H = arg.harness
local ns = TrueLevel

local DUST = 1445
-- Synthetic quest ids: no QuestDB row, so the step's qlevel is the level.
local LOW, EDGE, OPENER, INLOG, SCALES = 991101, 991102, 991103, 991104, 991105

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

local function world15(onQuest)
  return ns.Snapshot.fromTest({
    level = 15, faction = "Alliance", mapID = DUST, x = 66, y = 46,
    onQuest = onQuest or {},
  })
end

local function accept(id, qlevel, extra)
  local st = { id = "lc-" .. id, kind = "accept", quest = id, qlevel = qlevel, title = "Quest " .. id,
    where = { mapID = DUST, map = "Dustwallow Marsh", x = 66, y = 46 } }
  for k, v in pairs(extra or {}) do
    st[k] = v
  end
  return st
end

-- Runs Planner.dropSkipped over the given steps; returns the kept quest
-- set and the cut list.
local function filter(steps, world)
  local cands = {}
  for i = 1, #steps do
    cands[i] = { step = steps[i] }
  end
  local cut = ns.Planner.dropSkipped(cands, world, ns.Progress.newEmpty())
  local kept = {}
  for i = 1, #cands do
    kept[cands[i].step.quest] = true
  end
  return kept, cut
end

H.describe("Max quest level below you: the planner cutoff", function()
  H.it("Gregg's case: at 15, a level 10 pickup is cut and a level 11 pickup stays", function()
    withSettings(function()
      H.eq(ns.Settings.get("underLevel"), 4, "default 4")
      H.eq(ns.Planner.lowestQuestLevel({ level = 15 }), 11)
      local kept, cut = filter({ accept(LOW, 10), accept(EDGE, 11) }, world15())
      H.isNil(kept[LOW], "level 10 cut")
      H.isTrue(kept[EDGE], "level 11 kept")
      H.eq(#cut, 1)
      H.eq(cut[1].quest, LOW)
    end)
  end)

  H.it("a low chain opener whose chain ends at 14 stays; one ending at 10 is cut", function()
    withSettings(function()
      local opener = accept(OPENER, 10, { chainIndex = 1, chainLength = 3, chainRestXP = 900, chainLastQlevel = 14 })
      local kept = filter({ opener }, world15())
      H.isTrue(kept[OPENER], "chain ends in range")
      local dead = accept(OPENER, 10, { chainIndex = 1, chainLength = 3, chainRestXP = 900, chainLastQlevel = 10 })
      kept = filter({ dead }, world15())
      H.isNil(kept[OPENER], "negative control: chain ends below the cutoff")
      local last = accept(OPENER, 10, { chainIndex = 3, chainLength = 3, chainRestXP = 0, chainLastQlevel = 14 })
      kept = filter({ last }, world15())
      H.isNil(kept[OPENER], "the chain's last quest has nothing later")
    end)
  end)

  H.it("a level 10 quest already in the log is still completed and turned in", function()
    withSettings(function()
      local w = world15({ [INLOG] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 3 } } } })
      local c = { id = "lc-c", kind = "complete", quest = INLOG, qlevel = 10, title = "In log" }
      local t = { id = "lc-t", kind = "turnin", quest = INLOG, qlevel = 10, title = "In log" }
      local kept, cut = filter({ c, t }, w)
      H.isTrue(kept[INLOG])
      H.eq(#cut, 0)
    end)
  end)

  H.it("the setting is respected: 6 keeps the level 10, 2 cuts the level 11", function()
    withSettings(function()
      ns.Settings.set("underLevel", 6, true)
      local kept = filter({ accept(LOW, 10), accept(EDGE, 11) }, world15())
      H.isTrue(kept[LOW], "10 kept at 6 below")
      H.isTrue(kept[EDGE])
      ns.Settings.set("underLevel", 2, true)
      kept = filter({ accept(LOW, 10), accept(EDGE, 11) }, world15())
      H.isNil(kept[LOW])
      H.isNil(kept[EDGE], "11 cut at 2 below")
      -- The settings page clamps to 0..10; the planner clamps a raw value too.
      H.eq(ns.Display.clampUnderLevel(99), 10)
      H.eq(ns.Display.clampUnderLevel(nil), 4)
      ns.Settings.set("underLevel", 99, true)
      H.eq(ns.Planner.underLevelLimit(), 10, "planner clamps to 10")
    end)
  end)

  H.it("level 0 scales to the player and is never cut", function()
    withSettings(function()
      ns.Settings.set("underLevel", 0, true)
      local kept, cut = filter({ accept(SCALES, 0) }, world15())
      H.isTrue(kept[SCALES])
      H.eq(#cut, 0)
    end)
  end)

  H.it("grey stays with Auto-skip grey: turning it off brings a grey pickup back", function()
    withSettings(function()
      ns.Settings.set("autoSkipGrey", false, true)
      -- 9 is grey at 15 (Engine.greyLevel), so the cutoff leaves it alone.
      local kept, cut = filter({ accept(LOW, 9) }, world15())
      H.isTrue(kept[LOW])
      H.eq(#cut, 0)
    end)
  end)

  H.it("/tl why names the quest the cutoff took off the route", function()
    withSettings(function()
      local g = { id = "t-low", title = "t", faction = "Alliance", minLevel = 1, maxLevel = 60,
        steps = { accept(LOW, 10, { title = "Too Low" }), accept(EDGE, 11, { title = "Fine" }) } }
      local r = ns.Engine.resolve(g, world15(), ns.Progress.newEmpty())
      local why = r.whyPick or ""
      H.isTrue(why:find("Skipped Too Low (level 10, below 11)", 1, true) ~= nil, why)
      H.isFalse(why:find("Fine (level", 1, true) ~= nil, why)
    end)
  end)
end)

H.describe("Max quest level below you: auto-accept", function()
  H.it("route mode refuses a below-cutoff pickup and takes one in range", function()
    withSettings(function()
      local ok, why = ns.Automate.shouldAccept(LOW, { route = true, mode = "route", level = 15, qlevel = 10 })
      H.isFalse(ok)
      H.eq(why, "under-level")
      ok = ns.Automate.shouldAccept(EDGE, { route = true, mode = "route", level = 15, qlevel = 11 })
      H.isTrue(ok)
    end)
  end)

  H.it("negative control: all mode and level 0 are untouched", function()
    withSettings(function()
      local ok = ns.Automate.shouldAccept(LOW, { route = true, mode = "all", level = 15, qlevel = 10 })
      H.isTrue(ok, "all mode")
      ok = ns.Automate.shouldAccept(SCALES, { route = true, mode = "route", level = 15, qlevel = 0 })
      H.isTrue(ok, "level 0")
    end)
  end)
end)

-- fix2: one predicate (Planner.isBelowCutoff) for planner, auto-accept and
-- /tl avail; class quests exempt; route step facts reach auto-accept.
local TAMING = 6062 -- Taming the Beast, Orc/Troll hunter class quest, level 10
local ELWYNN = 1429

H.describe("Max quest level below you: one predicate everywhere", function()
  H.it("a level 10 class quest stays on the route and is auto-accepted at 15", function()
    withSettings(function()
      local hunter = ns.Snapshot.fromTest({ level = 15, class = "HUNTER", race = "Orc", faction = "Horde",
        mapID = DUST, x = 66, y = 46 })
      local kept = filter({ accept(TAMING, 10), accept(LOW, 10) }, hunter)
      H.isTrue(kept[TAMING], "class quest kept by the planner")
      H.isNil(kept[LOW], "negative control: the same level, not a class quest, is cut")
      local ok, why = ns.Automate.shouldAccept(TAMING, { route = true, mode = "route", level = 15, qlevel = 10,
        class = "HUNTER", race = "Orc" })
      H.isTrue(ok, tostring(why))
      local flagged = ns.Automate.shouldAccept(LOW, { route = true, mode = "route", level = 15, qlevel = 10,
        classQuest = true })
      H.isTrue(flagged, "a step flagged classQuest is exempt too")
    end)
  end)

  H.it("routeCtx carries the route step's guide-only level and chain facts", function()
    withSettings(function()
      local prevW, prevR = ns.lastWorld, ns.lastResult
      local ok, err = pcall(function()
        ns.lastWorld = world15()
        ns.lastResult = { current = accept(LOW, 10) }
        local ctx = ns.Automate.routeCtx(LOW)
        H.eq(ctx.qlevel, 10, "guide-only level reaches the ctx")
        local yes, why = ns.Automate.shouldAccept(LOW, ctx)
        H.isFalse(yes)
        H.eq(why, "under-level")
        -- Chain facts too: the planner keeps this opener, so auto-accept must.
        ns.lastResult = { pickups = { { step = accept(OPENER, 10,
          { chainIndex = 1, chainLength = 3, chainRestXP = 900, chainLastQlevel = 14 }) } } }
        ctx = ns.Automate.routeCtx(OPENER)
        H.eq(ctx.chainLastQlevel, 14)
        yes, why = ns.Automate.shouldAccept(OPENER, ctx)
        H.isTrue(yes, tostring(why))
      end)
      ns.lastWorld, ns.lastResult = prevW, prevR
      if not ok then
        error(err)
      end
    end)
  end)

  H.it("/tl why names only cut quests in the current or focus zone", function()
    withSettings(function()
      local far = accept(EDGE, 10, { title = "Far Away",
        where = { mapID = ELWYNN, map = "Elwynn Forest", x = 40, y = 60 } })
      local cut = { accept(LOW, 10, { title = "Too Low" }), far }
      local text = ns.Planner.belowCutoffWhy(cut, world15(), { [DUST] = true }) or ""
      H.isTrue(text:find("Too Low", 1, true) ~= nil, text)
      H.isFalse(text:find("Far Away", 1, true) ~= nil, text)
      H.isNil(ns.Planner.belowCutoffWhy({ far }, world15(), { [DUST] = true }), "only far-off cuts: no bit")
      -- Through the planner as well.
      local g = { id = "t-low2", title = "t", faction = "Alliance", minLevel = 1, maxLevel = 60,
        steps = { accept(LOW, 10, { title = "Too Low" }), far, accept(INLOG, 12, { title = "Fine" }) } }
      local r = ns.Engine.resolve(g, world15(), ns.Progress.newEmpty())
      H.isTrue((r.whyPick or ""):find("Too Low", 1, true) ~= nil, r.whyPick or "")
      H.isFalse((r.whyPick or ""):find("Far Away", 1, true) ~= nil, r.whyPick or "")
    end)
  end)

  H.it("/tl avail says below cutoff, not green, for a cut quest", function()
    withSettings(function()
      local id = 788 -- Cutting Teeth, Horde, no class
      local qL = ns.QuestDB.row(id)[2]
      ns.Settings.set("underLevel", 2, true)
      local w = ns.Snapshot.fromTest({ level = qL + 3, class = "WARRIOR", race = "Orc", faction = "Horde",
        mapID = 1411, x = 50, y = 50 })
      local text = ns.QuestDB.explainAccept(id, w) or ""
      H.eq(text, "below cutoff (level " .. qL .. ", lowest " .. (qL + 1) .. ")")
      ns.Settings.set("underLevel", 10, true)
      text = ns.QuestDB.explainAccept(id, w) or ""
      H.eq(text, "green (quest level " .. qL .. ")", "negative control: inside the cutoff it is green")
      -- A class quest at the same gap is never "below cutoff".
      ns.Settings.set("underLevel", 4, true)
      local hw = ns.Snapshot.fromTest({ level = 15, class = "HUNTER", race = "Orc", faction = "Horde",
        mapID = 1411, x = 50, y = 50 })
      text = ns.QuestDB.explainAccept(TAMING, hw) or ""
      H.isTrue(text:find("^below cutoff") == nil, text)
    end)
  end)
end)
