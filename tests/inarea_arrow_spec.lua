-- 0.16.4: in the objective area the arrow points at the nearest known spawn
-- of a still-open objective (yards over the target name) instead of a faded
-- "In area / In area". The candidate list is built once per resolve; a tick
-- only scans it, so it makes no Compat.worldPosFromMap call.
local H = arg.harness
local ns = TrueLevel
local root = _G.TrueLevelRoot or "."

local MAP = 1445 -- tests/wow_api.lua: linear, 4000 yd square
local QUEST = 900

-- One kill quest: Warrior (35) and Mystic (50, over the level cap), an
-- object objective (Troll Idol) and an item dropped by a Scavenger.
local function fakeDB(extraWarriorPts)
  local warrior = { { 40, 40 }, { 60, 60 } }
  for i = 1, #(extraWarriorPts or {}) do
    warrior[#warrior + 1] = extraWarriorPts[i]
  end
  local q = {}
  q[17] = { 101, 102 }
  q[18] = { 301 }
  q[19] = { 401 }
  return {
    Q = { [QUEST] = q },
    N = {
      [101] = { "Bloodscalp Warrior", { { MAP, warrior } } },
      [102] = { "Bloodscalp Mystic", { { MAP, { { 50, 70 } } } } },
      [103] = { "Bloodscalp Scavenger", { { MAP, { { 30, 70 } } } } },
    },
    O = { [301] = { "Troll Idol", { { MAP, { { 45, 50 } } } } } },
    I = { [401] = { { 103 } } },
    Lv = { [101] = 35, [102] = 50, [103] = 34 },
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

-- A fresh Arrow with recording widgets, a fake DB and a counted
-- worldPosFromMap. Everything is restored, also when fn errors.
local function with(db, fn, settings)
  local saved = {
    QD = ns._QD,
    Arrow = ns.Arrow,
    player = _G.MockPlayer,
    wpm = ns.Compat.worldPosFromMap,
    accountDB = ns.accountDB,
  }
  ns._QD = db
  ns.accountDB = { settings = settings or {} }
  local chunk = assert(loadfile(root .. "/UI/Arrow.lua"))
  chunk()
  local A = ns.Arrow
  A.frame = {
    IsShown = function()
      return true
    end,
    Show = function() end,
    Hide = function() end,
  }
  A.tex, A.dist, A.obj = fakeTex(), fakeText(), fakeText()
  A.useSheet = false
  local calls = { n = 0 }
  local real = saved.wpm
  ns.Compat.worldPosFromMap = function(...)
    calls.n = calls.n + 1
    return real(...)
  end
  local ok, err = pcall(fn, A, calls)
  ns._QD = saved.QD
  ns.Arrow = saved.Arrow
  _G.MockPlayer = saved.player
  ns.Compat.worldPosFromMap = saved.wpm
  ns.accountDB = saved.accountDB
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

local function world(onQuest)
  return { level = 34, mapID = MAP, x = 50, y = 50, onQuest = onQuest or {}, completed = {} }
end

-- A spread area step whose one circle covers the whole test camp.
local function areaStep()
  return {
    id = "q900-c",
    kind = "complete",
    quest = QUEST,
    area = { ns.Areas.packCluster(MAP, 50, 50, 30) },
    areaKind = "area",
    where = { mapID = MAP, x = 50, y = 50 },
  }
end

local function close(a, b, msg)
  H.isTrue(a ~= nil, (msg or "angle") .. " was nil")
  local d = ns.Util.normalizeAngle(a - b)
  H.isTrue(math.abs(d) < 0.01, (msg or "angle") .. " got " .. tostring(a) .. " want " .. tostring(b))
end

local OFFSET = ns.Util.ARROW_ART_OFFSET or 0

H.describe("0.16.4 in-area arrow points at the nearest open spawn", function()
  H.it("aims at the nearest spawn with yards over its name, and re-aims as you move", function()
    with(fakeDB(), function(A)
      local step = areaStep()
      standAt(41, 41)
      A:update(step, world())
      A:tick()
      H.isTrue(step.inArea, "the player stands inside the circle")
      H.eq(A.obj.text, "Bloodscalp Warrior")
      -- 1 map % = 40 yd on both axes: (40, 40) is sqrt(2) * 40 = 57 yd away.
      H.eq(A.dist.text, "57 yd")
      H.eq(A.tex.alpha, 1, "full alpha while a spawn is known")
      -- North-west of the player: bearing pi/4, facing 0.
      close(A.tex.rot, math.pi / 4 + OFFSET, "north-west")

      standAt(59, 59)
      A:tick()
      H.eq(A.obj.text, "Bloodscalp Warrior")
      H.eq(A.dist.text, "57 yd")
      close(A.tex.rot, -3 * math.pi / 4 + OFFSET, "south-east after moving")

      standAt(46, 50)
      A:tick()
      H.eq(A.obj.text, "Troll Idol", "objects count as targets")
      H.eq(A.dist.text, "40 yd")
    end)
  end)

  H.it("skips mobs over the level cap, like the circles and the Targets: line", function()
    with(fakeDB(), function(A)
      local step = areaStep()
      standAt(50, 69) -- one map % from the level 50 Mystic
      A:update(step, world())
      A:tick()
      H.neq(A.obj.text, "Bloodscalp Mystic")
      H.eq(A.obj.text, "Bloodscalp Warrior")
    end)
  end)

  H.it("only still-open objectives: a finished kill leaves the drop source", function()
    with(fakeDB(), function(A)
      local step = areaStep()
      standAt(41, 41)
      local w = world({
        [QUEST] = {
          complete = false,
          objectives = {
            { type = "monster", finished = true, numFulfilled = 8, numRequired = 8 },
            { type = "item", finished = false, numFulfilled = 1, numRequired = 5 },
          },
        },
      })
      A:update(step, w)
      A:tick()
      H.eq(A.obj.text, "Bloodscalp Scavenger")
      -- Negative control: with the log unknown the Warrior at (40, 40) wins.
      A:update(step, world())
      A:tick()
      H.eq(A.obj.text, "Bloodscalp Warrior")
    end)
  end)

  H.it("caps the list at IN_AREA_MAX, keeping the spawns nearest the player", function()
    local extra = {}
    for i = 1, 500 do
      extra[#extra + 1] = { 20 + (i % 50) * 0.5, 75 + math.floor(i / 50) * 0.5 }
    end
    with(fakeDB(extra), function(A, calls)
      H.eq(A.IN_AREA_MAX, 200)
      local step = areaStep()
      standAt(41, 41)
      A:update(step, world())
      A:tick()
      H.eq(#A.inAreaList.points, 200)
      H.eq(calls.n, 3, "the build makes exactly three client conversions, not one per point")
      -- Negative control: a per-candidate conversion would make more than 3.
      local before = calls.n
      for i = 1, #A.inAreaList.points do
        ns.Compat.worldPosFromMap(MAP, 50, 50)
      end
      H.isTrue(calls.n - before > 3, "negative control: per-candidate conversion counts " .. (calls.n - before))
      -- A second resolve on the same map reuses the session frame: 0 conversions.
      calls.n = 0
      A:update(step, world())
      A:tick()
      H.eq(calls.n, 0, "second resolve on the same map converts nothing")
      H.eq(#A.inAreaList.points, 200)
      H.eq(A.obj.text, "Bloodscalp Warrior", "the near spawn survives the cap")
      H.eq(A.dist.text, "57 yd")
    end)
    -- The data function on its own, nearest first.
    with(fakeDB(extra), function()
      local pts = ns.Areas.inAreaPoints(areaStep(), world(), MAP, 41, 41, 200)
      H.eq(#pts, 200)
      H.eq(pts[1].x, 40, "nearest point first")
      local all = ns.Areas.inAreaPoints(areaStep(), world(), MAP, 41, 41, nil)
      H.isTrue(#all > 500, "negative control: no cap keeps every point, got " .. #all)
    end)
  end)

  H.it("no known spawn: one faded In area label, not two", function()
    local db = fakeDB()
    db.N[101][2] = { { 1429, { { 40, 40 } } } } -- other map only
    db.N[102] = nil
    db.N[103] = nil
    db.O = {}
    with(db, function(A)
      local step = areaStep()
      standAt(41, 41)
      A:update(step, world())
      A:tick()
      H.isTrue(step.inArea)
      H.eq(A.tex.alpha, 0.22)
      H.eq(A.dist.text, "")
      H.eq(A.obj.text, "In area")
    end)
    with(db, function(A)
      local step = areaStep()
      standAt(41, 41)
      A:update(step, world())
      A:tick()
      H.eq(A.dist.text, "In area", "captions off: the label moves to the yards line")
      H.eq(A.obj.text, "")
    end, { showArrowObjective = false })
  end)

  H.it("a degenerate frame falls back to the faded In area label", function()
    with(fakeDB(), function(A)
      -- Collinear stub: world x and y both follow map x only, determinant 0.
      ns.Compat.worldPosFromMap = function(_, x)
        return 1, x * 10, x * 10
      end
      local step = areaStep()
      standAt(41, 41)
      A:update(step, world())
      A:tick()
      H.isTrue(step.inArea)
      H.eq(A.tex.alpha, 0.22)
      H.eq(A.obj.text, "In area")
    end)
  end)

  H.it("ticks make no worldPosFromMap call; the build and the travel arrow do", function()
    with(fakeDB(), function(A, calls)
      local step = areaStep()
      standAt(41, 41)
      A:update(step, world())
      calls.n = 0
      A:tick()
      H.isTrue(calls.n > 0, "negative control: the first in-area tick builds the list")
      for i = 1, 20 do
        standAt(41 + i * 0.5, 41 + i * 0.25)
        calls.n = 0
        A:tick()
        H.eq(calls.n, 0, "tick " .. i .. " called worldPosFromMap")
      end
      H.eq(A.obj.text, "Troll Idol", "re-aimed at a different spawn on the way")
      -- Negative control: outside the circle the travel arrow converts per tick.
      standAt(95, 95)
      calls.n = 0
      A:tick()
      H.isFalse(step.inArea and true or false)
      H.isTrue(calls.n > 0, "travel tick should use worldPosFromMap")
      -- A new resolve rebuilds once, then ticks are free again.
      standAt(41, 41)
      A:update(step, world())
      calls.n = 0
      A:tick()
      H.eq(calls.n, 0, "rebuilt from the session frame after update")
      calls.n = 0
      A:tick()
      H.eq(calls.n, 0)
    end)
  end)
end)
