-- 0.17.7: the arrow hunts with the mobs, not only the spawn DB.
-- A thin spawn DB (Venture Co. Geologist: one spot in Stranglethorn) made
-- a kill-8 step a "rare/single spawn" and the out-of-area arrow ignored
-- a geologist in front of you. Learned spots (objective progress samples)
-- now widen the area, a count > 1 is never a single spawn, a visible
-- objective mob wins outside the area too, and inside the area the arrow
-- is quiet until NUDGE_SECONDS pass with no progress.
local H = arg.harness
local ns = TrueLevel
local root = _G.TrueLevelRoot or "."

local MAP = 1445 -- tests/wow_api.lua: linear, 4000 yd square (25 yd = 0.625 %)
local QUEST = 902

local function fakeDB(spots)
  -- Hostile Takeover's shape: an item objective dropped by one creature.
  local q = {}
  q[19] = { 4106 }
  return {
    Q = { [QUEST] = q },
    I = { [4106] = { { 201 } } },
    N = { [201] = { "Venture Co. Geologist", { { MAP, spots or { { 44.5, 20.4 } } } } } },
    Lv = { [201] = 34 },
  }
end

local function fakeText()
  local t = { text = "" }
  function t:SetText(s)
    self.text = s or ""
  end
  return t
end

local function fakeTex()
  local t = { alpha = 1 }
  function t:SetAlpha(a)
    self.alpha = a
  end
  function t:SetTexCoord() end
  function t:SetRotation(r)
    self.rot = r
  end
  return t
end

local function fakeFrame()
  local f = { shown = true }
  function f:IsShown()
    return self.shown
  end
  function f:Show()
    self.shown = true
  end
  function f:Hide()
    self.shown = false
  end
  return f
end

-- Fresh DB, account store and Arrow; everything restored afterwards.
local function with(db, fn)
  local saved = { QD = ns._QD, Arrow = ns.Arrow, player = _G.MockPlayer, accountDB = ns.accountDB, now = _G.MockNow }
  ns._QD = db or fakeDB()
  ns.accountDB = { settings = {} }
  _G.MockNow = 1000
  assert(loadfile(root .. "/UI/Arrow.lua"))()
  local A = ns.Arrow
  A.frame = fakeFrame()
  A.tex, A.dist, A.obj = fakeTex(), fakeText(), fakeText()
  A.useSheet = false
  local ok, err = pcall(fn, A)
  ns._QD = saved.QD
  ns.Arrow = saved.Arrow
  _G.MockPlayer = saved.player
  ns.accountDB = saved.accountDB
  _G.MockNow = saved.now
  if not ok then
    error(err, 0)
  end
end

local function standAt(x, y)
  _G.MockPlayer = {
    level = 34,
    class = "ROGUE",
    race = "Human",
    faction = "Alliance",
    mapID = MAP,
    bestMapID = MAP,
    facing = 0,
    mapPositions = { [MAP] = { x / 100, y / 100 } },
  }
end

local function logQuest(have, need)
  return {
    [QUEST] = {
      complete = false,
      objectives = {
        { type = "item", text = "Tumbled Crystal: " .. have .. "/" .. need, finished = false,
          numFulfilled = have, numRequired = need },
      },
    },
  }
end

local function world(onQuest)
  return { level = 34, mapID = MAP, x = 50, y = 50, onQuest = onQuest or {}, completed = {} }
end

local function killStep()
  return { id = "q902-c", kind = "complete", quest = QUEST, kill = true, where = { mapID = MAP, x = 44, y = 19 } }
end

local function areaStep()
  local s = killStep()
  s.area = { ns.Areas.packCluster(MAP, 50, 50, 30) }
  s.areaKind = "area"
  s.where = { mapID = MAP, x = 50, y = 50 }
  return s
end

local UNIT_GLOBALS = { "UnitExists", "UnitIsPlayer", "UnitIsDead", "UnitCanAttack",
  "UnitIsTapDenied", "UnitName", "C_NamePlate", "issecretvalue" }

local function withUnits(spec, fn)
  local saved = {}
  for i = 1, #UNIT_GLOBALS do
    saved[i] = _G[UNIT_GLOBALS[i]]
  end
  _G.UnitExists = function(u)
    return spec[u] ~= nil
  end
  _G.UnitIsPlayer = function()
    return false
  end
  _G.UnitIsDead = function()
    return false
  end
  _G.UnitCanAttack = function(_, u)
    return spec[u] ~= nil
  end
  _G.UnitIsTapDenied = function()
    return false
  end
  _G.UnitName = function(u)
    return spec[u] and spec[u].name or nil
  end
  _G.C_NamePlate = { GetNamePlates = function()
    return {}
  end }
  _G.issecretvalue = function()
    return false
  end
  local ok, err = pcall(fn)
  for i = 1, #UNIT_GLOBALS do
    _G[UNIT_GLOBALS[i]] = saved[i]
  end
  if not ok then
    error(err, 0)
  end
end

local GEO = { target = { name = "Venture Co. Geologist" } }

H.describe("0.17.7 arrow: objective mob in sight outside the area", function()
  H.it("a targeted objective mob wins outside the estimated area", function()
    with(nil, function(A)
      withUnits(GEO, function()
        standAt(80, 80)
        A:update(killStep(), world())
        A:tick()
        H.eq(A.obj.text, "Venture Co. Geologist: targeted")
        -- 0.17.14: the notice rides alongside; the arrow keeps aiming.
        H.eq(A.tex.alpha, 1, "not dimmed")
        H.isTrue(A.dist.text:find("yd", 1, true) ~= nil, "yards to the objective kept")
      end)
    end)
  end)

  H.it("negative controls: no target aims; a travel step ignores the target", function()
    with(nil, function(A)
      withUnits({}, function()
        standAt(80, 80)
        A:update(killStep(), world())
        A:tick()
        H.isTrue(A.dist.text:find("yd", 1, true) ~= nil, "aims with yards")
      end)
      withUnits(GEO, function()
        standAt(80, 80)
        A:update({ id = "t1", kind = "goto", quest = QUEST, where = { mapID = MAP, x = 44, y = 19 } }, world())
        A:tick()
        H.neq(A.obj.text, "Venture Co. Geologist: targeted")
      end)
    end)
  end)
end)

H.describe("0.17.7 arrow: quiet, then nudge, in the area", function()
  H.it("quiet caption on entry, nudge after NUDGE_SECONDS, progress quiets it", function()
    with(fakeDB({ { 40, 40 }, { 60, 60 } }), function(A)
      withUnits({}, function()
        standAt(50, 30)
        local w = world(logQuest(3, 8))
        A:update(areaStep(), w)
        A:tick()
        H.eq(A.obj.text, "Hunting: Tumbled Crystal 3/8")
        -- 0.17.14: quiet is a caption only; the arrow still aims with yards.
        H.isTrue(A.dist.text:find("yd", 1, true) ~= nil, "yards kept while quiet")
        H.eq(A.tex.alpha, 1, "not dimmed")
        _G.MockNow = 1000 + A.NUDGE_SECONDS - 1
        A:update(areaStep(), w) -- a re-resolve alone keeps the clock
        A:tick()
        H.eq(A.obj.text, "Hunting: Tumbled Crystal 3/8", "still quiet just before the nudge")
        _G.MockNow = 1000 + A.NUDGE_SECONDS + 1
        A:tick()
        H.eq(A.obj.text, "Venture Co. Geologist", "nudge aims at the nearest spot")
        H.eq(A.tex.alpha, 1)
        H.isTrue(A.dist.text:find("yd", 1, true) ~= nil, "normal distance")
        A:onProgress(QUEST + 1)
        A:tick()
        H.eq(A.obj.text, "Venture Co. Geologist", "another quest's progress keeps the nudge")
        A:onProgress(QUEST)
        A:tick()
        H.eq(A.obj.text, "Hunting: Tumbled Crystal 3/8", "progress returns to quiet")
      end)
    end)
  end)

  H.it("the clock pauses in combat and while an objective mob is shown", function()
    with(fakeDB({ { 40, 40 }, { 60, 60 } }), function(A)
      local w = world(logQuest(3, 8))
      withUnits({}, function()
        standAt(50, 30)
        A:update(areaStep(), w)
        A:tick() -- quiet clock starts at 1000
        _G.MockNow = 1000 + A.NUDGE_SECONDS - 10
        A:tick() -- 50 s counted
        A.fighting = true
        _G.MockNow = 1000 + A.NUDGE_SECONDS + 100
        A:tick()
        H.eq(A.obj.text, ns.L["IN_COMBAT"] or "In combat", "combat shows")
        A.fighting = false
        A:tick()
        H.eq(A.obj.text, "Hunting: Tumbled Crystal 3/8", "the fight did not count")
      end)
      withUnits(GEO, function()
        _G.MockNow = _G.MockNow + 100
        A:tick()
        H.eq(A.obj.text, "Venture Co. Geologist: targeted")
      end)
      withUnits({}, function()
        _G.MockNow = _G.MockNow + 5
        A:tick()
        H.eq(A.obj.text, "Hunting: Tumbled Crystal 3/8", "the mob time did not count")
        _G.MockNow = _G.MockNow + 11 -- 50 s before the fight + 11 s now
        A:tick()
        H.eq(A.obj.text, "Venture Co. Geologist", "negative control: hunting time still nudges")
      end)
    end)
  end)

  H.it("leaving the area restarts the clock", function()
    with(fakeDB({ { 40, 40 }, { 60, 60 } }), function(A)
      withUnits({}, function()
        local w = world(logQuest(3, 8))
        standAt(50, 30)
        A:update(areaStep(), w)
        A:tick()
        _G.MockNow = 1000 + A.NUDGE_SECONDS + 1
        standAt(95, 95)
        A:tick()
        standAt(50, 30)
        A:tick()
        H.eq(A.obj.text, "Hunting: Tumbled Crystal 3/8")
      end)
    end)
  end)

  H.it("a targeted objective mob beats both quiet and nudge", function()
    with(fakeDB({ { 40, 40 }, { 60, 60 } }), function(A)
      withUnits(GEO, function()
        standAt(50, 30)
        local w = world(logQuest(3, 8))
        A:update(areaStep(), w)
        A:tick()
        H.eq(A.obj.text, "Venture Co. Geologist: targeted", "beats quiet")
        _G.MockNow = 1000 + A.NUDGE_SECONDS + 1
        A:tick()
        H.eq(A.obj.text, "Venture Co. Geologist: targeted", "beats the nudge")
      end)
    end)
  end)
end)

-- Recorder "p" sample rows as Recorder.logObjective writes them.
local function addSample(store, x, y)
  local key = string.format("%d:p:0:%d:%.1f:%.1f", QUEST, MAP, x, y)
  store.obj[key] = { q = QUEST, k = "p", e = 0, ui = MAP, x = x, y = y }
end

H.describe("0.17.7 areas: learned spots and counts", function()
  H.it("negative control: one DB point, no log, no learned spots is a single spawn", function()
    with(nil, function()
      local s = ns.Areas.applyToStep(killStep(), world())
      H.isTrue(s.singleSpawn == true)
    end)
  end)

  H.it("a count over 1 is an area around the one known point, not a single spawn", function()
    with(nil, function()
      local s = ns.Areas.applyToStep(killStep(), world(logQuest(0, 8)))
      H.isTrue(not s.singleSpawn, "not singleSpawn")
      H.eq(s.areaKind, "area")
      H.eq(#s.area, 1)
      H.eq(s.area[1].r, ns.Areas.MIN_AREA_R)
      H.eq(s.area[1].x, 44.5)
    end)
  end)

  H.it("learned spots merge into a single-point step and make it an area", function()
    with(nil, function()
      local store = ns.Recorder.store()
      addSample(store, 30, 30)
      addSample(store, 60, 60)
      local s = ns.Areas.applyToStep(killStep(), world())
      H.isTrue(not s.singleSpawn, "not singleSpawn")
      H.eq(s.areaKind, "area")
      H.isTrue(#s.area >= 2, "the learned spots spread the area")
      standAt(60, 60)
      local inside = ns.Areas.applyToStep(killStep(), { level = 34, mapID = MAP, x = 60, y = 60, onQuest = {} })
      H.isTrue(inside.inArea == true, "standing on a learned spot is In area")
      local pts = ns.Areas.inAreaPoints(s, world(), MAP, 50, 50)
      H.eq(#pts, 3, "the arrow's in-area spots include the learned ones")
    end)
  end)

  H.it("dedupe within SPOT_YARDS and cap at SPOT_CAP per quest", function()
    with(nil, function()
      local R = ns.Recorder
      H.isTrue(R.logObjective(QUEST, "p", 0, MAP, 40.0, 40.0), "first spot kept")
      H.isTrue(not R.logObjective(QUEST, "p", 0, MAP, 40.5, 40.0), "20 yd away is a duplicate")
      H.isTrue(R.logObjective(QUEST, "p", 0, MAP, 41.0, 40.0), "40 yd away is a new spot")
      for i = 1, R.SPOT_CAP + 3 do
        R.logObjective(QUEST, "p", 0, MAP, 10 + i * 2, 70)
      end
      H.eq(#R.learnedSpots(QUEST), R.SPOT_CAP)
      -- Older saved data with near-duplicates is deduped on read.
      ns.accountDB = { settings = {} }
      local store = R.store()
      addSample(store, 20.0, 20.0)
      addSample(store, 20.2, 20.0)
      addSample(store, 25.0, 20.0)
      H.eq(#R.learnedSpots(QUEST), 2)
      H.eq(#R.learnedSpots(QUEST + 1), 0, "other quests are separate")
    end)
  end)
end)

-- Recorder seam: onObjective with the client reads stubbed.
local SUBZONE = 5000 -- tests/wow_api.lua: Foothold Citadel, parent 1445

local function withRecorder(opts, fn)
  local C, QDm = ns.Compat, ns.QuestDB
  local saved = { ghost = C.isGhost, taxi = C.onTaxi, kl = QDm.isKillLootObjective }
  C.isGhost = function()
    return opts.ghost == true
  end
  C.onTaxi = function()
    return opts.taxi == true
  end
  QDm.isKillLootObjective = function()
    return opts.notKill ~= true
  end
  local db = fakeDB()
  db.mapName = { [MAP] = "Dustwallow Marsh" }
  with(db, function()
    ns.accountDB = { settings = { recorder = true } }
    local ok, err = pcall(fn, ns.Recorder)
    C.isGhost, C.onTaxi, QDm.isKillLootObjective = saved.ghost, saved.taxi, saved.kl
    if not ok then
      error(err, 0)
    end
  end)
end

H.describe("0.17.7 recorder: only kill / loot progress becomes a spot", function()
  H.it("negative control: kill progress on the zone map records a spot", function()
    withRecorder({}, function(R)
      standAt(40, 40)
      R.onObjective(QUEST)
      H.eq(#R.learnedSpots(QUEST), 1)
    end)
  end)

  H.it("a ghost, a taxi ride or a non-kill quest records nothing", function()
    for _, opts in ipairs({ { ghost = true }, { taxi = true }, { notKill = true } }) do
      withRecorder(opts, function(R)
        standAt(40, 40)
        R.onObjective(QUEST)
        H.eq(#R.learnedSpots(QUEST), 0)
      end)
    end
  end)

  H.it("a subzone sample is filed on its zone and matches the zone in Areas", function()
    withRecorder({}, function(R)
      standAt(40, 40)
      _G.MockPlayer.bestMapID = SUBZONE
      _G.MockPlayer.mapPositions[SUBZONE] = { 0.5, 0.5 }
      R.onObjective(QUEST)
      local spots = R.learnedSpots(QUEST)
      H.eq(#spots, 1)
      H.eq(spots[1].mapID, MAP, "filed on the zone")
      H.eq(spots[1].x, 40, "position read on the zone map")
      local here = { level = 34, mapID = SUBZONE, x = 40, y = 40, onQuest = {} }
      local pts, learned = ns.Areas.mergeLearned({ { mapID = MAP, x = 44.5, y = 20.4 } }, QUEST, here)
      H.isTrue(learned)
      H.eq(#pts, 2, "the DB point is kept and the spot joins it")
      local near = ns.Areas.inAreaPoints({ quest = QUEST }, here, SUBZONE, 40, 40)
      local found = false
      for i = 1, #near do
        found = found or (near[i].x == 40 and near[i].y == 40)
      end
      H.isTrue(found, "the spot is an in-area target from the subzone")
    end)
  end)

  H.it("the ninth spot on a map evicts the oldest, not another map's", function()
    withRecorder({}, function(R)
      for i = 1, R.SPOT_CAP do
        H.isTrue(R.logObjective(QUEST, "p", 0, MAP, 10 + i * 5, 70))
      end
      H.isTrue(R.logObjective(QUEST, "p", 0, 1429, 50, 50), "another map still learns")
      H.isTrue(R.logObjective(QUEST, "p", 0, MAP, 90, 90), "a full map still learns")
      local onMap, oldest, newest = 0, false, false
      for _, s in ipairs(R.learnedSpots(QUEST)) do
        if s.mapID == MAP then
          onMap = onMap + 1
          oldest = oldest or s.x == 15
          newest = newest or s.x == 90
        end
      end
      H.eq(onMap, R.SPOT_CAP)
      H.isTrue(not oldest, "the oldest sample is gone")
      H.isTrue(newest, "the new sample is kept")
      H.eq(#R.learnedSpots(QUEST), R.SPOT_CAP + 1, "the other map's spot stays")
    end)
  end)
end)

H.describe("0.17.7 areas: learned spots alone give in-area targets", function()
  H.it("no DB candidate: learned spots are nudge targets named for the objective", function()
    local db = fakeDB()
    db.Q[QUEST] = {} -- no creature or object the DB knows for this quest
    with(db, function()
      local store = ns.Recorder.store()
      addSample(store, 30, 30)
      ns.Recorder.invalidateSpots()
      local w = world(logQuest(3, 8))
      local pts = ns.Areas.inAreaPoints({ quest = QUEST }, w, MAP, 50, 50)
      H.eq(#pts, 1)
      H.eq(pts[1].name, "Tumbled Crystal")
      ns.accountDB = { settings = {} }
      H.eq(#ns.Areas.inAreaPoints({ quest = QUEST }, w, MAP, 50, 50), 0, "negative control: no spots, no targets")
    end)
  end)
end)
