-- Gregg in game, Alliance priest at Duskwood 78.3, 36.0 (Manor Mistmantle):
-- A Noble Brew (335) wants Tear of Tilloa (2779, object 321 in Duskwood)
-- and Musquash Root (2784, object 2084 at Wetlands 64.8, 75.3). He loots
-- the Tear here (1/1) and the arrow says "Musquash Root 1 yd", aimed at
-- his own spot: the Tear's learned spot was merged into every objective.
-- Learned spots now belong to the objective they were learned for.
local H = arg.harness
local ns = TrueLevel
local api = arg.wowapi

local QUEST = 335
local DUSKWOOD, WETLANDS = 1431, 1437
local HERE = { 78.3, 36.0 }

local function standAt(x, y)
  _G.MockPlayer = {
    level = 30, class = "PRIEST", race = "Human", faction = "Alliance",
    mapID = DUSKWOOD, bestMapID = DUSKWOOD, facing = 0,
    mapPositions = { [DUSKWOOD] = { x / 100, y / 100 } },
  }
end

local function objectives(tear, root)
  return {
    { type = "item", text = "Tear of Tilloa: " .. tear .. "/1", finished = tear >= 1,
      numFulfilled = tear, numRequired = 1 },
    { type = "item", text = "Musquash Root: " .. root .. "/1", finished = root >= 1,
      numFulfilled = root, numRequired = 1 },
  }
end

local function world(tear, root)
  return { level = 30, mapID = DUSKWOOD, x = HERE[1], y = HERE[2], completed = {},
    onQuest = { [QUEST] = { complete = false, objectives = objectives(tear, root) } } }
end

-- A saved "p" row; o is the objective's log index (nil: saved before 0.17.73).
local function addSpot(o, x, y)
  local store = ns.Recorder.store()
  local key = string.format("%d:p:0:%d:%.1f:%.1f", QUEST, DUSKWOOD, x, y)
  store.obj[key] = { q = QUEST, k = "p", e = 0, ui = DUSKWOOD, x = x, y = y, o = o, t = 1, n = 1 }
  ns.Recorder.invalidateSpots()
end

local function with(fn)
  local saved = { player = _G.MockPlayer, accountDB = ns.accountDB }
  ns.accountDB = { settings = { recorder = true } }
  ns.Recorder.invalidateSpots()
  if ns.Recorder.resetProgress then ns.Recorder.resetProgress() end
  standAt(HERE[1], HERE[2])
  local ok, err = pcall(fn, ns.Recorder)
  _G.MockPlayer = saved.player
  ns.accountDB = saved.accountDB
  ns.Recorder.invalidateSpots()
  if ns.Recorder.resetProgress then ns.Recorder.resetProgress() end
  api.abandon(QUEST)
  if not ok then
    error(err, 0)
  end
end

local function onMap(pts, mapID)
  local n = 0
  for i = 1, #pts do
    if pts[i].mapID == mapID then
      n = n + 1
    end
  end
  return n
end

local function step(w)
  local s = { id = "t-335", kind = "complete", quest = QUEST, where = { mapID = DUSKWOOD, x = 78, y = 36 } }
  return ns.Areas.applyToStep(s, w)
end

H.describe("0.17.73 learned spots belong to their objective (A Noble Brew, real DB)", function()
  H.it("the DB places Musquash Root only in the Wetlands", function()
    H.eq(ns._QD.O[2084][2][1][1], WETLANDS)
  end)

  H.it("the Tear's spot is not merged into the Musquash Root objective", function()
    with(function()
      addSpot(1, HERE[1], HERE[2])
      local pts, learned = ns.Areas.mergeLearned({ { mapID = WETLANDS, x = 64.8, y = 75.3 } }, QUEST, world(1, 0))
      H.isTrue(not learned, "no learned spot for the open objective")
      H.eq(onMap(pts, DUSKWOOD), 0, "nothing aims at Duskwood")
      H.eq(onMap(pts, WETLANDS), 1, "Musquash Root still aims at the Wetlands")
      local s = step(world(1, 0))
      for i = 1, #(s.area or {}) do
        H.isTrue(s.area[i].mapID ~= DUSKWOOD, "no Duskwood circle")
      end
    end)
  end)

  H.it("a saved spot from before 0.17.73 (no objective) is dropped on a two-objective quest", function()
    with(function()
      addSpot(nil, HERE[1], HERE[2])
      local pts, learned = ns.Areas.mergeLearned({ { mapID = WETLANDS, x = 64.8, y = 75.3 } }, QUEST, world(1, 0))
      H.isTrue(not learned)
      H.eq(onMap(pts, DUSKWOOD), 0)
    end)
  end)

  H.it("a spot learned for an open objective still merges", function()
    with(function()
      addSpot(2, 70, 40)
      local pts, learned = ns.Areas.mergeLearned({ { mapID = WETLANDS, x = 64.8, y = 75.3 } }, QUEST, world(1, 0))
      H.isTrue(learned)
      H.eq(onMap(pts, DUSKWOOD), 1, "the open objective's spot joins")
    end)
  end)

  H.it("a spot of the open Tear merges while the Tear is open", function()
    with(function()
      addSpot(1, HERE[1], HERE[2])
      local _, learned = ns.Areas.mergeLearned({}, QUEST, world(0, 0))
      H.isTrue(learned)
    end)
  end)

  H.it("an old spot with no objective still merges into a one-objective quest", function()
    with(function()
      addSpot(nil, HERE[1], HERE[2])
      local w = world(0, 0)
      w.onQuest[QUEST].objectives = { objectives(0, 0)[1] }
      local _, learned = ns.Areas.mergeLearned({}, QUEST, w)
      H.isTrue(learned, "one objective: the spot is its")
      w.onQuest[QUEST].objectives = {}
      _, learned = ns.Areas.mergeLearned({}, QUEST, w)
      H.isTrue(learned, "unreadable log: kept, as before")
    end)
  end)

  H.it("the recorder files the loot under the objective that progressed", function()
    with(function(R)
      local QD = ns.QuestDB
      local savedKL = QD.isKillLootObjective
      QD.isKillLootObjective = function()
        return true
      end
      local ok, err = pcall(function()
        api.accept(QUEST, { objectives = objectives(0, 0) })
        R.onObjective(QUEST) -- a baseline read with nothing counted yet
        H.eq(#R.learnedSpots(QUEST), 0, "no progress, no spot")
        -- Classic: the watch event fires before the log shows the count.
        R.onObjective(QUEST)
        H.eq(#R.learnedSpots(QUEST), 0, "pending until the log shows it")
        api.accept(QUEST, { objectives = objectives(1, 0) })
        R.onLogUpdate()
        local spots = R.learnedSpots(QUEST)
        H.eq(#spots, 1)
        H.eq(spots[1].obj, 1, "filed under the Tear")
        H.eq(#R.learnedSpots(QUEST, 2), 0, "nothing for the Musquash Root")
        -- The log already shows the count when the event fires.
        standAt(20, 20)
        api.accept(QUEST, { objectives = objectives(1, 1) })
        R.onObjective(QUEST)
        H.eq(#R.learnedSpots(QUEST, 2), 1, "filed under the Root at once")
      end)
      QD.isKillLootObjective = savedKL
      if not ok then
        error(err, 0)
      end
    end)
  end)
end)
