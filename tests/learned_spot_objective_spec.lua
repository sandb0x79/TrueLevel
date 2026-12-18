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
      H.isTrue(not learned, "unreadable log: the DB lists two objectives, so it is dropped")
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

-- Review round: secret values, the cache lifecycle, baseline freshness,
-- one update raising two objectives, and a second event while one waits.
local function recording(fn)
  with(function(R)
    local QD, C = ns.QuestDB, ns.Compat
    local saved = { kl = QD.isKillLootObjective, ghost = C.isGhost, world = ns.lastWorld,
      app = ns.App, secret = _G.issecretvalue, update = R.onLogUpdate,
      events = ns.Events, frame = ns.eventFrame, create = _G.CreateFrame }
    QD.isKillLootObjective = function()
      return true
    end
    ns.lastWorld = nil
    -- The real event handlers, on a stub frame.
    _G.CreateFrame = function()
      return { RegisterEvent = function() end, SetScript = function() end }
    end
    local ok, err = pcall(function()
      assert(loadfile(_G.TrueLevelRoot .. "/Core/Events.lua"))()
      fn(R)
    end)
    QD.isKillLootObjective, C.isGhost, ns.lastWorld = saved.kl, saved.ghost, saved.world
    ns.App, _G.issecretvalue, R.onLogUpdate = saved.app, saved.secret, saved.update
    ns.Events, ns.eventFrame, _G.CreateFrame = saved.events, saved.frame, saved.create
    if not ok then
      error(err, 0)
    end
  end)
end

local function log(tear, root)
  api.accept(QUEST, { objectives = objectives(tear, root) })
end

-- ns.App with requestResolve counted, so a test sees the re-plan queued.
local function countReplans()
  local n, base = { replans = 0 }, ns.App
  ns.App = setmetatable({ requestResolve = function()
    n.replans = n.replans + 1
  end }, { __index = base })
  return n
end

H.describe("0.17.73 learned spots: review round", function()
  H.it("a secret count is unreadable: no throw, no spot, and the re-plan still runs", function()
    recording(function(R)
      _G.issecretvalue = function(v)
        return v == 777
      end
      log(0, 0)
      R.seedProgress(QUEST)
      R.onObjective(QUEST) -- parks a sample: the log shows nothing yet
      local secretObjs = objectives(0, 0)
      secretObjs[1].numFulfilled = 777
      api.accept(QUEST, { objectives = secretObjs })
      R.onObjective(QUEST)
      R.onLogUpdate()
      H.eq(#R.learnedSpots(QUEST), 0, "a secret count credits nothing")
      local n = countReplans()
      ns.Events.handlers.QUEST_LOG_UPDATE()
      H.eq(n.replans, 1, "QUEST_LOG_UPDATE still queues the re-plan")
    end)
  end)

  H.it("a recorder that throws on QUEST_LOG_UPDATE does not stop the re-plan", function()
    recording(function(R)
      local savedUpdate = R.onLogUpdate
      R.onLogUpdate = function()
        error("boom")
      end
      local n = countReplans()
      local ok = pcall(ns.Events.handlers.QUEST_LOG_UPDATE)
      R.onLogUpdate = savedUpdate
      H.isTrue(ok, "the handler does not throw")
      H.eq(n.replans, 1, "the re-plan is queued")
    end)
  end)

  H.it("a throwing recorder prints once, counts every failure, shows in /tl blocked", function()
    recording(function(R)
      local saved, printed = { onLogUpdate = R.onLogUpdate, print = ns.print }, {}
      ns.print = function(text)
        printed[#printed + 1] = text
      end
      R.onLogUpdate = function()
        error("boom")
      end
      countReplans()
      ns.Events.handlers.QUEST_LOG_UPDATE()
      ns.Events.handlers.QUEST_LOG_UPDATE()
      R.onLogUpdate, ns.print = saved.onLogUpdate, saved.print
      H.eq(#printed, 1, "one chat line")
      H.isTrue(printed[1]:find("onLogUpdate", 1, true) and printed[1]:find("/tl blocked", 1, true), "names it")
      H.eq(ns.Events.recorderErrors.onLogUpdate.count, 2)
      local shown = table.concat(ns.Blocked.lines({}), "\n")
      H.isTrue(shown:find("onLogUpdate", 1, true) and shown:find("x2", 1, true), "in /tl blocked: " .. shown)
    end)
  end)

  H.it("a throw in the accept or turn-in recorder call still runs the re-plan", function()
    recording(function(R)
      local saved = { a = R.onQuestAccepted, t = R.onQuestTurnedIn }
      R.onQuestAccepted = function()
        error("boom")
      end
      R.onQuestTurnedIn = function()
        error("boom")
      end
      local n, base = { replans = 0 }, ns.App
      ns.App = setmetatable({ resolve = function()
        n.replans = n.replans + 1
      end }, { __index = base })
      local ok1 = pcall(ns.Events.handlers.QUEST_ACCEPTED, QUEST, QUEST)
      local after = n.replans
      local ok2 = pcall(ns.Events.handlers.QUEST_TURNED_IN, QUEST)
      R.onQuestAccepted, R.onQuestTurnedIn = saved.a, saved.t
      H.isTrue(ok1 and ok2, "the handlers do not throw")
      H.isTrue(after >= 1, "accept re-planned")
      H.isTrue(n.replans > after, "turn-in re-planned")
      H.eq(ns.Events.recorderErrors.onQuestAccepted.count, 1)
      H.eq(ns.Events.recorderErrors.onQuestTurnedIn.count, 1)
    end)
  end)

  H.it("abandon then re-accept: the first spot of the new attempt is recorded", function()
    recording(function(R)
      countReplans()
      log(0, 0)
      R.seedProgress(QUEST)
      log(1, 0)
      R.onObjective(QUEST)
      H.eq(#R.learnedSpots(QUEST, 1), 1, "first attempt's Tear")
      api.abandon(QUEST)
      ns.Events.handlers.QUEST_REMOVED(QUEST)
      -- Re-accepted; the planner snapshot shows it fresh. No accept seed
      -- here, so only QUEST_REMOVED can have dropped the stale (1, 0).
      ns.lastWorld = world(0, 0)
      standAt(20, 20)
      log(1, 0)
      R.onObjective(QUEST)
      H.eq(#R.learnedSpots(QUEST, 1), 2, "the re-accepted Tear is recorded")
    end)
  end)

  H.it("one update raising two objectives files a spot under each", function()
    recording(function(R)
      log(0, 0)
      R.seedProgress(QUEST)
      log(1, 1)
      R.onObjective(QUEST)
      H.eq(#R.learnedSpots(QUEST, 1), 1, "the Tear")
      H.eq(#R.learnedSpots(QUEST, 2), 1, "the Root")
    end)
  end)

  H.it("the first count after login has a baseline from the last snapshot", function()
    recording(function(R)
      ns.lastWorld = world(0, 0)
      log(1, 0)
      R.onObjective(QUEST)
      H.eq(#R.learnedSpots(QUEST, 1), 1)
    end)
  end)

  H.it("progress while dead moves the baseline and is not credited later", function()
    recording(function(R)
      log(0, 0)
      R.seedProgress(QUEST)
      ns.Compat.isGhost = function()
        return true
      end
      R.onObjective(QUEST) -- Classic: the log shows the Tear only afterwards
      log(1, 0)
      R.onLogUpdate()
      ns.Compat.isGhost = function()
        return false
      end
      standAt(20, 20)
      log(1, 1)
      R.onObjective(QUEST)
      H.eq(#R.learnedSpots(QUEST, 1), 0, "the Tear counted while dead: no spot")
      H.eq(#R.learnedSpots(QUEST, 2), 1, "the Root counted alive")
    end)
  end)

  H.it("a second event for the same quest does not replace the waiting sample", function()
    recording(function(R)
      log(0, 0)
      R.seedProgress(QUEST)
      R.onObjective(QUEST) -- waits at 78.3, 36.0
      standAt(20, 20)
      R.onObjective(QUEST)
      log(1, 0)
      R.onLogUpdate()
      local spots = R.learnedSpots(QUEST, 1)
      H.eq(#spots, 1)
      H.isTrue(math.abs(spots[1].x - HERE[1]) < 0.2, "the first event's spot")
    end)
  end)
end)

-- Live, 0.17.73 after /reload: at Darkshire 75.7, 47.5 with the Tear 1/1
-- and the Root 0/1, the window said "Duskwood 78.4, 36.0" and the arrow
-- "Musquash Root (0/1)". 78.4, 36.0 is the Tear's own object (O[321]),
-- not the saved spot (78.3, 36.0): the item cut matched log objectives to
-- the DB items only by type "item", so objectives typed otherwise left the
-- finished Tear's object in. The saved account row is the exact shape
-- from the player's SavedVariables (no objective index).
local DARKSHIRE = { 75.7, 47.5 }

local function liveWorld(kind, objs)
  objs = objs or objectives(1, 0)
  for i = 1, #objs do
    objs[i].type = kind
  end
  return { level = 28, mapID = DUSKWOOD, x = DARKSHIRE[1], y = DARKSHIRE[2], completed = {},
    onQuest = { [QUEST] = { complete = false, objectives = objs } } }
end

local function withSavedRow(fn)
  ns.Areas.resetOpenCache()
  local ok, err = pcall(with, function()
    local store = ns.Recorder.store()
    store.obj["335:p:0:1431:78.3:36.0"] = { q = 335, k = "p", e = 0, ui = 1431, x = 78.3, y = 36, t = 1797615165, n = 354 }
    ns.Recorder.invalidateSpots()
    fn()
  end)
  ns.Areas.resetOpenCache()
  if not ok then
    error(err, 0)
  end
end

H.describe("A Noble Brew live: Musquash Root aims at the Wetlands from Darkshire", function()
  for _, kind in ipairs({ "item", "object", "none", "monster" }) do
    H.it("objectives typed " .. kind .. ": the step aims at the Wetlands", function()
      withSavedRow(function()
        local w = liveWorld(kind ~= "none" and kind or nil)
        local s = ns.QuestDB.makeStep("complete", QUEST, w)
        H.eq(s.where and s.where.mapID, WETLANDS, "where is the Musquash Root")
        H.eq(#ns.Areas.openLearnedSpots(QUEST, w), 0, "the saved spot does not apply")
        H.eq(onMap(ns.Areas.spawnPointsForQuest(QUEST, w), DUSKWOOD), 0, "the finished Tear's object is cut")
      end)
    end)
  end

  H.it("negative control: with the Tear open its object is still a target", function()
    withSavedRow(function()
      local w = liveWorld("object", objectives(0, 0))
      H.isTrue(onMap(ns.Areas.spawnPointsForQuest(QUEST, w), DUSKWOOD) > 0, "the open Tear keeps Duskwood")
    end)
  end)

  H.it("the saved row with no objective is dropped while the log is unreadable", function()
    withSavedRow(function()
      H.eq(#ns.Areas.openLearnedSpots(QUEST, { onQuest = {} }), 0, "quest not in the log")
      local w = { onQuest = { [QUEST] = { complete = false, objectives = {} } }, mapID = DUSKWOOD }
      H.eq(#ns.Areas.openLearnedSpots(QUEST, w), 0, "no objectives read")
      local pts, learned = ns.Areas.mergeLearned({ { mapID = WETLANDS, x = 64.8, y = 75.3 } }, QUEST, w)
      H.isTrue(not learned)
      H.eq(onMap(pts, DUSKWOOD), 0)
    end)
  end)

  H.it("an old row on a one-objective DB quest is kept while the log is unreadable", function()
    local ONE = 99000335
    ns._QD.Q[ONE] = { "One Item", 30, 25, 77, 0, 1431, 0, nil, { 1435 }, nil, nil, { 1435 }, nil, nil, nil, nil, nil, nil, { 2779 }, 0 }
    local ok, err = pcall(withSavedRow, function()
      local store = ns.Recorder.store()
      store.obj["99000335:p:0:1431:78.3:36.0"] = { q = ONE, k = "p", e = 0, ui = 1431, x = 78.3, y = 36, t = 1, n = 1 }
      ns.Recorder.invalidateSpots()
      H.isTrue(not ns.QuestDB.clearlyMultiObjective(ONE))
      H.eq(#ns.Areas.openLearnedSpots(ONE, { onQuest = {} }), 1, "one listed objective: the spot is its")
    end)
    ns._QD.Q[ONE] = nil
    if not ok then
      error(err, 0)
    end
  end)

  H.it("a one-objective kill quest listing several creature ids keeps an old spot", function()
    local KILL = 99000336
    ns._QD.Q[KILL] = { "Gnolls", 30, 25, 77, 0, 1431, 0, nil, { 1435 }, nil, nil, { 1435 }, nil, nil, nil, nil, { 38, 475, 2779 }, nil, nil, 0 }
    local ok, err = pcall(withSavedRow, function()
      local store = ns.Recorder.store()
      store.obj["99000336:p:0:1431:78.3:36.0"] = { q = KILL, k = "p", e = 0, ui = 1431, x = 78.3, y = 36, t = 1, n = 1 }
      ns.Recorder.invalidateSpots()
      H.isTrue(not ns.QuestDB.clearlyMultiObjective(KILL), "three creature ids are one objective")
      H.eq(#ns.Areas.openLearnedSpots(KILL, { onQuest = {} }), 1, "unreadable log: kept")
      H.isTrue(ns.QuestDB.clearlyMultiObjective(QUEST), "negative control: two items are two objectives")
    end)
    ns._QD.Q[KILL] = nil
    if not ok then
      error(err, 0)
    end
  end)
end)

-- Review round: the item pairing goes by name first; order only for the
-- objectives no item name claims, and never for kill or exploration ones.
local function wantFor(row, objs)
  local ID = 99000337
  ns._QD.Q[ID] = row
  local w = { onQuest = { [ID] = { complete = false, objectives = objs } } }
  local ok, want = pcall(ns.Targeting.openWant, w, ID)
  local okPair, pair = pcall(ns.Targeting.itemObjectives, objs, row)
  ns._QD.Q[ID] = nil
  if not ok then
    error(want, 0)
  end
  if not okPair then
    error(pair, 0)
  end
  return want, pair
end

local function itemsRow(kills, items)
  return { "Probe", 30, 25, 77, 0, 1431, 0, nil, { 1435 }, nil, nil, { 1435 }, nil, nil, nil, nil, kills, nil, items, 0 }
end

local function obj(kind, text, done)
  return { type = kind, text = text, finished = done, numFulfilled = done and 1 or 0, numRequired = 1 }
end

H.describe("A Noble Brew review: item objectives pair by name first", function()
  for _, kind in ipairs({ "item", "object", "none", "monster" }) do
    local t = kind ~= "none" and kind or nil
    H.it("typed " .. kind .. ", log order reversed: the names decide", function()
      local want, pair = wantFor(itemsRow(nil, { 2779, 2784 }), {
        obj(t, "Musquash Root: 1/1", true), obj(t, "Tear of Tilloa: 0/1", false) })
      H.eq(pair[1], 2784)
      H.eq(pair[2], 2779)
      H.isTrue(ns.Targeting.itemOpen(want, 2779), "the open Tear is never cut")
      H.isTrue(not ns.Targeting.itemOpen(want, 2784), "the finished Root is cut")
    end)
  end

  H.it("Forever's count-first text names the item too", function()
    local _, pair = wantFor(itemsRow(nil, { 2779, 2784 }), {
      obj("monster", "1/1 Tear of Tilloa", true), obj("monster", "0/1 Musquash Root", false) })
    H.eq(pair[1], 2779)
    H.eq(pair[2], 2784)
  end)

  H.it("a finished kill typed monster never pairs to an item", function()
    local want, pair = wantFor(itemsRow(nil, { 2779, 2784 }), {
      obj("monster", "Bandit slain: 1/1", true), obj("object", "Strange thing: 0/1", false) })
    H.eq(pair[1], nil, "the kill is no item")
    H.eq(want.items, nil, "unsure: nothing is cut")
    H.isTrue(ns.Targeting.itemOpen(want, 2779) and ns.Targeting.itemOpen(want, 2784))
  end)

  H.it("a kill plus an item: the kill keeps its kill want, the item is the item", function()
    local want, pair = wantFor(itemsRow({ 38 }, { 2784 }), {
      obj("monster", "Defias Thug slain: 1/1", true), obj(nil, "Musquash Root: 0/1", false) })
    H.eq(pair[1], nil)
    H.eq(pair[2], 2784)
    H.isTrue(ns.Targeting.itemOpen(want, 2784))
    H.isTrue(not want.kill, "the finished kill wants nothing")
  end)

  H.it("reputation and exploration objectives never pair by order", function()
    local want, pair = wantFor(itemsRow(nil, { 2779 }), {
      { type = "reputation", text = "Stormwind: Friendly", finished = true }, obj("event", "Find the camp", true) })
    H.eq(next(pair), nil)
    H.eq(want.items, nil)
  end)

  H.it("an item plus a direct object typed object: only names pair", function()
    local row = itemsRow(nil, { 2784 })
    row[18] = { 321 }
    local want, pair = wantFor(row, { obj("object", "Altar used: 1/1", true), obj("object", "Musquash Root: 0/1", false) })
    H.eq(pair[1], nil, "the direct object is no item")
    H.eq(pair[2], 2784)
    H.isTrue(ns.Targeting.itemOpen(want, 2784))
    local _, unnamed = wantFor(row, { obj("object", "Altar used: 1/1", true), obj("object", "Something: 0/1", false) })
    H.eq(next(unnamed), nil, "negative control: no name, no order pairing beside a direct object")
  end)

  H.it("the client's item name pairs an item with no source object", function()
    local saved = ns.Compat.itemName
    ns.Compat.itemName = function(id)
      return ({ [99001] = "Fake Fang", [99002] = "Fake Claw" })[id]
    end
    local ok, err = pcall(function()
      local want, pair = wantFor(itemsRow(nil, { 99001, 99002 }), {
        obj(nil, "Fake Claw: 1/1", true), obj(nil, "Fake Fang: 0/1", false) })
      H.eq(pair[1], 99002)
      H.eq(pair[2], 99001)
      H.isTrue(ns.Targeting.itemOpen(want, 99001))
    end)
    ns.Compat.itemName = saved
    if not ok then
      error(err, 0)
    end
  end)

  H.it("the no-data name sees an untyped item", function()
    ns._QD.Q[99000338] = itemsRow(nil, { 2784 })
    local w = { onQuest = { [99000338] = { complete = false, objectives = { obj(nil, "Musquash Root: 0/1", false) } } } }
    local ok, name = pcall(ns.Areas.noDataObjectiveName, 99000338, w)
    ns._QD.Q[99000338] = nil
    H.isTrue(ok, tostring(name))
    H.eq(name, "Musquash Root")
  end)
end)
