-- 0.17.43: Protect the Frontier (52), kill objectives q[17] = { 118 Prowler,
-- 822 Young Forest Bear }. With "Prowler slain: 8/8" done and the bears at
-- 1/5, the Targets line still listed both, the arrow said "Prowler in view"
-- and aimed 129 yd at Prowlers. Targeting.openWant only knew "some kill is
-- open"; now want.mobs names the creatures still open, and every surface
-- that reads QuestDB.objectiveCreatures or the quest's spawn points drops
-- a finished kill objective's creature.
local H = arg.harness
local ns = TrueLevel
local root = _G.TrueLevelRoot or "."
local T = ns.Targeting

local ELWYNN = 1429
local PROWLER, BEAR = 118, 822

local function kill(text, have, need)
  return { type = "monster", text = text .. ": " .. have .. "/" .. need,
    numRequired = need, numFulfilled = have, finished = have >= need }
end

local function world(objs)
  return { level = 9, faction = "Alliance", mapID = ELWYNN, x = 70, y = 70,
    onQuest = { [52] = { objectives = objs } }, completed = {} }
end

-- Gregg's log: Prowler slain 8/8, Young Forest Bear slain 1/5.
local function gregg()
  return world({ kill("Prowler slain", 8, 8), kill("Young Forest Bear slain", 1, 5) })
end

local function both()
  return world({ kill("Prowler slain", 3, 8), kill("Young Forest Bear slain", 1, 5) })
end

local function ids(list)
  local set = {}
  for i = 1, #list do
    set[list[i]] = true
  end
  return set
end

local function names(cands)
  local set = {}
  for i = 1, #cands do
    set[cands[i].name] = true
  end
  return set
end

local function step52()
  return { id = "t-52-c", kind = "complete", quest = 52, where = { mapID = ELWYNN, x = 70, y = 70 } }
end

-- Every spawn the arrow could aim at for 52 in w: point ids by creature.
local function spotIds(w)
  local seen = {}
  local pts = ns.Areas.spawnPointsForQuest(52, w)
  for i = 1, #pts do
    if pts[i].id then
      seen[pts[i].id] = true
    end
  end
  return seen, #pts
end

H.describe("0.17.43 a finished kill objective drops from targets and the arrow", function()
  H.it("DB row: 52 kills Prowler then Young Forest Bear", function()
    local q = ns.QuestDB.row(52)
    H.eq(q[17][1], PROWLER)
    H.eq(q[17][2], BEAR)
  end)

  H.it("Prowler 8/8, bear 1/5: only the bear is open (openWant and objectiveCreatures)", function()
    local want = T.openWant(gregg(), 52)
    H.isTrue(want.kill == true, "a kill is still open")
    H.isTrue(type(want.mobs) == "table", "per-creature set built")
    H.isTrue(want.mobs[BEAR] == true)
    H.isTrue(want.mobs[PROWLER] == nil, "the Prowler is done")
    local list = ns.QuestDB.objectiveCreatures(52, want)
    H.eq(#list, 1)
    H.eq(list[1], BEAR)
  end)

  H.it("the Targets line names only the Young Forest Bear", function()
    local n = names(T.candidatesForQuest(52, gregg()))
    H.isTrue(n["Young Forest Bear"] == true)
    H.isTrue(n["Prowler"] == nil, "no Prowler in the Targets row")
  end)

  H.it("the arrow's spots and circles hold no Prowler", function()
    local seen, count = spotIds(gregg())
    H.isTrue(count > 0, "bear spawns remain")
    H.isTrue(seen[BEAR] == true)
    H.isTrue(seen[PROWLER] == nil, "no Prowler spawn to aim at")
    local _, _, cut = ns.Areas.openTables(52, gregg())
    H.isTrue(cut == true, "applyToStep builds the circles from the open spawns")
    local s = ns.Areas.applyToStep(step52(), gregg())
    H.isTrue(s ~= nil and s.where ~= nil)
  end)

  H.it("the in-view name set drops the Prowler and rebuilds on progress", function()
    local saved = ns.Arrow
    local ok, err = pcall(function()
      assert(loadfile(root .. "/UI/Arrow.lua"))()
      local A = ns.Arrow
      local step = step52()
      A.world = both()
      H.isTrue(A:objectiveMobNames(step)["Prowler"] == true, "both open: the Prowler counts")
      -- The 8th Prowler dies: QUEST_LOG_UPDATE re-plans, Arrow:update drops the cache.
      A.mobNames, A.mobNamesStep, A.world = nil, nil, gregg()
      local set = A:objectiveMobNames(step)
      H.isTrue(set["Prowler"] == nil, "no \"Prowler in view\"")
      H.isTrue(set["Young Forest Bear"] == true)
    end)
    ns.Arrow = saved
    if not ok then
      error(err, 0)
    end
  end)

  H.it("by order when the text names no creature and the counts agree", function()
    local w = world({ kill("Beasts culled", 8, 8), kill("Others culled", 1, 5) })
    local want = T.openWant(w, 52)
    H.isTrue(type(want.mobs) == "table")
    local set = ids(ns.QuestDB.objectiveCreatures(52, want))
    H.isTrue(set[BEAR] == true and set[PROWLER] == nil)
  end)

  H.it("fallback: unnamed text and a count mismatch keep every creature", function()
    local w = world({ kill("Frontier beasts slain", 8, 8), kill("Anything else", 0, 1), kill("More", 0, 1) })
    local want = T.openWant(w, 52)
    H.isNil(want.mobs, "the log cannot say which creature is which")
    local set = ids(ns.QuestDB.objectiveCreatures(52, want))
    H.isTrue(set[BEAR] == true and set[PROWLER] == true)
  end)

  H.it("name match beats order: the longest name wins", function()
    local q = ns.QuestDB.row(52)
    -- Log order reversed from q[17]: names still map each objective right.
    local w = world({ kill("Young Forest Bear slain", 5, 5), kill("Prowler slain", 2, 8) })
    local set = ids(ns.QuestDB.objectiveCreatures(52, T.openWant(w, 52)))
    H.isTrue(set[PROWLER] == true and set[BEAR] == nil)
    H.eq(#q[17], 2)
  end)

  H.it("negative control: both kills open keep both, everywhere", function()
    local want = T.openWant(both(), 52)
    local set = ids(ns.QuestDB.objectiveCreatures(52, want))
    H.isTrue(set[BEAR] == true and set[PROWLER] == true)
    local seen = spotIds(both())
    H.isTrue(seen[PROWLER] == true, "the check can see Prowler spawns")
    local _, _, cut = ns.Areas.openTables(52, both())
    H.isTrue(cut == false, "nothing cut, the baked circles stand")
    local n = names(T.candidatesForQuest(52, both()))
    H.isTrue(n["Prowler"] == true)
  end)

  -- Review fix 1: the crowd scan counted taps on finished Prowlers.
  H.it("crowd scan: a finished Prowler is no quest mob; no world keeps every creature", function()
    local set, any = ns.Crowd.mobIds(52, gregg())
    H.isTrue(any == true)
    H.isTrue(set[BEAR] == true)
    H.isTrue(set[PROWLER] == nil, "a tapped Prowler no longer counts")
    local all = ns.Crowd.mobIds(52)
    H.isTrue(all[BEAR] == true and all[PROWLER] == true, "unknown world: old behaviour")
    local open = ns.Crowd.mobIds(52, both())
    H.isTrue(open[BEAR] == true and open[PROWLER] == true, "both open: both count")
  end)

  -- Review fix 2: an open event / untyped objective can be about any kill
  -- creature, so it keeps them all even when every monster line is done.
  H.it("an open non-monster objective keeps every kill creature", function()
    local types = { "event", "object", nil }
    for t = 1, 3 do
      local objs = { kill("Prowler slain", 8, 8), kill("Young Forest Bear slain", 5, 5),
        { type = types[t], text = "Scout the frontier", finished = false } }
      local want = T.openWant(world(objs), 52)
      H.isNil(want.mobs, "no per-creature cut while a non-monster objective is open")
      local set = ids(ns.QuestDB.objectiveCreatures(52, want))
      H.isTrue(set[BEAR] == true and set[PROWLER] == true, tostring(types[t]) .. " keeps both")
    end
    -- Negative control: once that objective is done too, the cut is back.
    local done = { kill("Prowler slain", 8, 8), kill("Young Forest Bear slain", 1, 5),
      { type = "event", text = "Scout the frontier", finished = true } }
    local want = T.openWant(world(done), 52)
    H.isTrue(type(want.mobs) == "table" and want.mobs[PROWLER] == nil and want.mobs[BEAR] == true)
  end)

  -- Review fix 3: the cut tables and rebuilt circles are kept per log state.
  H.it("allClustersForQuest reuses the cut circles for the same log state, rebuilds on a new one", function()
    local A = ns.Areas
    local realPoints, realWant = A.pointsByMapForQuest, T.openWant
    local builds, wants = 0, 0
    A.pointsByMapForQuest = function(...)
      builds = builds + 1
      return realPoints(...)
    end
    T.openWant = function(...)
      wants = wants + 1
      return realWant(...)
    end
    local ok, err = pcall(function()
      A.resetOpenCache()
      local first = A.allClustersForQuest(52, gregg())
      H.eq(builds, 1, "first call builds the circles")
      H.eq(wants, 1, "the want is computed once per call")
      local second = A.allClustersForQuest(52, gregg())
      H.eq(builds, 1, "same log state: no rebuild")
      H.eq(#second, #first)
      H.isTrue(second ~= first, "a fresh list each call")
      H.eq(second[1], first[1])
      -- Bears done, Prowlers open: a new signature builds again.
      local flipped = world({ kill("Prowler slain", 2, 8), kill("Young Forest Bear slain", 5, 5) })
      A.allClustersForQuest(52, flipped)
      H.eq(builds, 2, "changed log state: rebuilt")
      A.allClustersForQuest(52, flipped)
      H.eq(builds, 2)
    end)
    A.pointsByMapForQuest, T.openWant = realPoints, realWant
    A.resetOpenCache()
    if not ok then
      error(err, 0)
    end
  end)
end)
