-- Reduce, Reuse, Reconcile (97420, Forever-only). Its Drum of Crude Oil
-- (item 277986) has no I[] row, so QuestDB.makeStep fell back to the
-- giver Gnaz Blunderflame's spot (51.0, 35.2) and the arrow aimed there.
-- Now the step has no heading and the window says the place is unknown,
-- until the Recorder has learned spots for it.
--
-- Since the 2026-12-08 QuestieDB refresh the DB has I[277986] (creature
-- 1097 and object 665153, see tests/forever_objectives_spec.lua). Each
-- block below removes that row while it runs, so 97420 stays the
-- no-data case it was found as.
local H = arg.harness
local ns = TrueLevel
local root = _G.TrueLevelRoot or "."

local STV = 1434
local QUEST = 97420

local function log()
  return { [QUEST] = { complete = false, objectives = {
    { type = "item", text = "Drum of Crude Oil: 0/4", numRequired = 4, numFulfilled = 0, finished = false },
  } } }
end

local function stvWorld()
  return ns.Snapshot.fromTest({ level = 36, faction = "Alliance", mapID = STV, x = 51.1, y = 34.1,
    onQuest = log() })
end

local function fakeText()
  local t = { text = "" }
  function t:SetText(s)
    self.text = s or ""
  end
  return t
end

-- The arrow's texts for step, with the player at 51.1, 34.1.
local function arrowFor(step)
  local saved = { Arrow = ns.Arrow, player = _G.MockPlayer, accountDB = ns.accountDB }
  ns.accountDB = { settings = {} }
  _G.MockPlayer = { level = 36, class = "ROGUE", race = "Human", faction = "Alliance",
    mapID = STV, bestMapID = STV, facing = 0, mapPositions = { [STV] = { 0.511, 0.341 } } }
  assert(loadfile(root .. "/UI/Arrow.lua"))()
  local A = ns.Arrow
  A.frame = { IsShown = function() return true end }
  A.tex = { alpha = 1, SetAlpha = function(self, a) self.alpha = a end,
    SetTexCoord = function() end, SetRotation = function(self, r) self.rot = r end }
  A.dist, A.obj = fakeText(), fakeText()
  A.useSheet = false
  A.step, A.world = step, stvWorld()
  local ok, err = pcall(A.tick, A)
  local out = { dist = A.dist.text, rot = A.tex.rot, aim = A.lastAim }
  ns.Arrow, _G.MockPlayer, ns.accountDB = saved.Arrow, saved.player, saved.accountDB
  if not ok then
    error(err, 0)
  end
  return out
end

-- Learned spots for QUEST stand in for the Recorder's store.
local function withLearned(spots, fn)
  local saved = ns.Recorder.learnedSpots
  ns.Recorder.learnedSpots = function(q)
    return q == QUEST and spots or {}
  end
  local ok, err = pcall(fn)
  ns.Recorder.learnedSpots = saved
  if not ok then
    error(err, 0)
  end
end

H.describe("no-data objective: the giver's spot is not the objective", function()
  local savedDrum = ns._QD.I[277986]
  ns._QD.I[277986] = nil

  H.it("the DB has the giver but nothing for Drum of Crude Oil", function()
    H.isTrue(ns._QD.Q[QUEST] ~= nil, "Q[97420] is in the DB")
    H.isTrue(ns._QD.I[277986] == nil, "no I[] row for item 277986")
    H.isTrue(ns.QuestDB.objectiveNoData(QUEST), "objectiveNoData")
    H.isFalse(ns.QuestDB.isKillLootObjective(QUEST), "not a kill/loot objective")
  end)

  H.it("the complete step has no coords, and the window says the place is unknown", function()
    local w = stvWorld()
    local s = ns.QuestDB.makeStep("complete", QUEST, w)
    H.isTrue(s.noData == true, "noData")
    H.isTrue(s.where.x == nil and s.where.y == nil, "no giver coords")
    H.isTrue(s.where.npc == nil, "no giver name")
    local hint = ns.Display.whereHint(s, w, { mapID = STV, x = 51.1, y = 34.1 }, true)
    H.isTrue(hint:find("Drum of Crude Oil: location not in data", 1, true) ~= nil, hint)
    H.isFalse(hint:find("51.0", 1, true) ~= nil, "giver x not shown: " .. hint)
    H.isFalse(hint:find("35.2", 1, true) ~= nil, "giver y not shown: " .. hint)
    H.isFalse(hint:find("yd", 1, true) ~= nil, "no yards: " .. hint)
  end)

  H.it("the arrow shows no heading and the same words", function()
    local s = ns.QuestDB.makeStep("complete", QUEST, stvWorld())
    local a = arrowFor(s)
    H.eq(a.dist, "Drum of Crude Oil: location not in data")
    H.isTrue(a.rot == nil and a.aim == nil, "no heading")
  end)

  H.it("with learned spots the step aims at them as usual", function()
    withLearned({ { mapID = STV, x = 47.0, y = 30.0, learned = true } }, function()
      local s = ns.QuestDB.makeStep("complete", QUEST, stvWorld())
      H.isFalse(s.noData == true, "not noData once spots are learned")
      H.isTrue(s.where.x ~= nil, "has coords")
      H.isFalse(s.where.x == 51.0 and s.where.y == 35.2, "not the giver")
      local a = arrowFor(s)
      H.isTrue(a.rot ~= nil, "arrow has a heading")
    end)
  end)

  H.it("negative control: a guide step with its own loc keeps it", function()
    local guide = { id = "g-97420-c", kind = "complete", quest = QUEST,
      where = { mapID = STV, map = "Stranglethorn Vale", x = 48.5, y = 31.0 } }
    local s = ns.Areas.applyToStep(guide, stvWorld())
    H.eq(s.where.x, 48.5)
    H.eq(s.where.y, 31.0)
    H.isFalse(s.noData == true, "guide loc is not no-data")
    local hint = ns.Display.whereHint(s, stvWorld(), { mapID = STV, x = 51.1, y = 34.1 }, true)
    H.isTrue(hint:find("48.5, 31.0", 1, true) ~= nil, hint)
  end)

  H.it("negative control: an item with drops or a quest with no objectives is not no-data", function()
    -- 207 Kurzen's Mystery: tablets linked to objects.
    H.isFalse(ns.QuestDB.objectiveNoData(207), "linked items")
    local saved = ns._QD
    ns._QD = { Q = { [1] = { "Talk", 10, 5, 0, 0, STV, 0, 0, { 2687 }, nil, nil, { 2687 } } },
      I = {}, N = saved.N, O = saved.O }
    local ok, err = pcall(function()
      H.isFalse(ns.QuestDB.objectiveNoData(1), "no listed objectives")
    end)
    ns._QD = saved
    if not ok then
      error(err, 0)
    end
  end)

  ns._QD.I[277986] = savedDrum
end)

-- Recorder seam: a no-data quest is sampled, but not from a service window.
local function withSampling(frames, fn)
  local R = ns.Recorder
  local saved = { enabled = R.enabled, playerPos = R.playerPos, zoneOf = R.zoneOf,
    unitNpcId = R.unitNpcId, logObjective = R.logObjective }
  local saveFrames = {}
  for _, name in ipairs({ "MailFrame", "BankFrame", "AuctionFrame", "MerchantFrame", "TradeFrame" }) do
    saveFrames[name] = _G[name]
    _G[name] = frames[name]
  end
  local logged = 0
  R.enabled = function() return true end
  R.playerPos = function() return STV, 51.1, 34.1 end
  R.zoneOf = function(ui) return ui end
  R.unitNpcId = function() return nil end
  R.logObjective = function() logged = logged + 1 end
  local ok, err = pcall(fn, R, function() return logged end)
  R.enabled, R.playerPos, R.zoneOf = saved.enabled, saved.playerPos, saved.zoneOf
  R.unitNpcId, R.logObjective = saved.unitNpcId, saved.logObjective
  for name in pairs(frames) do
    _G[name] = nil
  end
  for name, v in pairs(saveFrames) do
    _G[name] = v
  end
  if not ok then
    error(err, 0)
  end
end

local function shown()
  return { IsShown = function() return true end }
end

H.describe("no-data objective: service windows are not spots", function()
  local savedDrum = ns._QD.I[277986]
  ns._QD.I[277986] = nil

  H.it("with no service window open the progress records a spot", function()
    withSampling({}, function(R, count)
      R.onObjective(QUEST)
      H.eq(count(), 1)
    end)
  end)

  H.it("with the merchant window shown the progress records nothing", function()
    withSampling({ MerchantFrame = shown() }, function(R, count)
      R.onObjective(QUEST)
      H.eq(count(), 0)
    end)
  end)

  ns._QD.I[277986] = savedDrum
end)
