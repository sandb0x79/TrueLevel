-- 0.16.9: while you are a released ghost the arrow points at your corpse
-- ("Your corpse", yards, full alpha). The corpse is looked up once per
-- death; unknown or on another map it is faded with "other zone".
local H = arg.harness
local ns = TrueLevel
local root = _G.TrueLevelRoot or "."

local MAP = 1445 -- tests/wow_api.lua: linear, 4000 yd square (1 % = 40 yd)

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

-- state.ghost, state.corpse = { x, y } (fractions) or nil, state.lookups.
-- A fresh Arrow with recording widgets; every global is put back, also
-- when fn errors.
local function with(fn, settings)
  local saved = {
    Arrow = ns.Arrow,
    Events = ns.Events,
    eventFrame = ns.eventFrame,
    player = _G.MockPlayer,
    now = _G.MockNow,
    ghost = _G.UnitIsGhost,
    death = _G.C_DeathInfo,
    create = _G.CreateFrame,
    wpm = ns.Compat.worldPosFromMap,
    accountDB = ns.accountDB,
  }
  local state = { ghost = false, corpse = nil, lookups = 0 }
  _G.UnitIsGhost = function(unit)
    return unit == "player" and state.ghost or false
  end
  _G.C_DeathInfo = {
    GetCorpseMapPosition = function(mapID)
      state.lookups = state.lookups + 1
      if mapID == MAP and state.corpse then
        return { x = state.corpse[1], y = state.corpse[2] }
      end
      return nil
    end,
  }
  ns.accountDB = { settings = settings or {} }
  _G.MockNow = 0
  local ok, err = pcall(function()
    assert(loadfile(root .. "/UI/Arrow.lua"))()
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
    -- The real event handlers, on a stub frame.
    _G.CreateFrame = function()
      return { RegisterEvent = function() end, SetScript = function() end }
    end
    assert(loadfile(root .. "/Core/Events.lua"))()
    local handlers = ns.Events.handlers
    local calls = { n = 0 }
    local real = saved.wpm
    ns.Compat.worldPosFromMap = function(...)
      calls.n = calls.n + 1
      return real(...)
    end
    fn(A, state, handlers, calls)
  end)
  ns.Arrow = saved.Arrow
  ns.Events = saved.Events
  ns.eventFrame = saved.eventFrame
  _G.MockPlayer = saved.player
  _G.MockNow = saved.now
  _G.UnitIsGhost = saved.ghost
  _G.C_DeathInfo = saved.death
  _G.CreateFrame = saved.create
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

local function world()
  return { level = 34, mapID = MAP, x = 41, y = 41, onQuest = {}, completed = {} }
end

-- A plain travel step at (50, 50), 509 yd from (41, 41).
local function travelStep()
  return { id = "s1", kind = "goto", title = "Go somewhere", where = { mapID = MAP, x = 50, y = 50 } }
end

local function close(a, b, msg)
  H.isTrue(a ~= nil, (msg or "angle") .. " was nil")
  local d = ns.Util.normalizeAngle(a - b)
  H.isTrue(math.abs(d) < 0.01, (msg or "angle") .. " got " .. tostring(a) .. " want " .. tostring(b))
end

local OFFSET = ns.Util.ARROW_ART_OFFSET or 0

H.describe("0.16.9 arrow points at your corpse while you are a ghost", function()
  H.it("a ghost gets the corpse: caption, yards, full alpha, direction", function()
    with(function(A, state)
      standAt(41, 41)
      A:update(travelStep(), world())
      state.ghost = true
      state.corpse = { 0.40, 0.40 }
      A:tick()
      H.eq(A.obj.text, "Your corpse")
      H.eq(A.dist.text, "57 yd")
      H.eq(A.tex.alpha, 1)
      close(A.tex.rot, math.pi / 4 + OFFSET, "north-west, toward the corpse")
    end)
  end)

  H.it("negative control: not a ghost (alive, or dead and not released) keeps the step", function()
    with(function(A, state)
      standAt(41, 41)
      A:update(travelStep(), world())
      state.ghost = false
      state.corpse = { 0.40, 0.40 }
      A:tick()
      H.neq(A.obj.text, "Your corpse")
      H.neq(A.dist.text, "57 yd", "yards are to the step, not the corpse")
      H.eq(state.lookups, 0, "no corpse lookup while not a ghost")
      close(A.tex.rot, -3 * math.pi / 4 + OFFSET, "south-east, toward the step")
    end)
  end)

  H.it("corpse unknown: faded, other zone, retried after CORPSE_RETRY", function()
    with(function(A, state)
      standAt(41, 41)
      A:update(travelStep(), world())
      state.ghost = true
      state.corpse = nil
      A:tick()
      H.eq(A.obj.text, "Your corpse")
      H.eq(A.dist.text, "other zone")
      H.eq(A.tex.alpha, 0.22)
      local n = state.lookups
      H.isTrue(n > 0, "looked up")
      -- The corpse appears; inside the retry window nothing is re-read.
      state.corpse = { 0.40, 0.40 }
      _G.MockNow = 2
      A:tick()
      H.eq(state.lookups, n, "no lookup per tick inside the retry window")
      H.eq(A.dist.text, "other zone")
      _G.MockNow = 6
      A:tick()
      H.eq(A.dist.text, "57 yd", "found after the retry window")
      H.eq(A.tex.alpha, 1)
    end)
    -- Captions off: the label moves to the yards line.
    with(function(A, state)
      standAt(41, 41)
      A:update(travelStep(), world())
      state.ghost = true
      A:tick()
      H.eq(A.dist.text, "Your corpse: other zone")
      H.eq(A.obj.text, "")
    end, { showArrowObjective = false })
  end)

  H.it("one lookup per death; a tick costs what the step arrow costs", function()
    with(function(A, state, _, calls)
      standAt(41, 41)
      A:update(travelStep(), world())
      calls.n = 0
      A:tick()
      local stepCost = calls.n
      state.ghost = true
      state.corpse = { 0.40, 0.40 }
      for i = 1, 10 do
        standAt(41 + i * 0.1, 41)
        calls.n = 0
        A:tick()
        H.isTrue(calls.n <= stepCost, "ghost tick " .. i .. " made " .. calls.n .. " conversions, step tick " .. stepCost)
      end
      H.eq(state.lookups, 1, "the corpse is read once per death")
    end)
  end)

  H.it("PLAYER_UNGHOST restores the step and drops the cached corpse", function()
    with(function(A, state, handlers)
      standAt(41, 41)
      A:update(travelStep(), world())
      state.ghost = true
      state.corpse = { 0.40, 0.40 }
      A:tick()
      H.eq(A.obj.text, "Your corpse")
      H.notNil(A.corpse)
      state.ghost = false
      handlers.PLAYER_UNGHOST()
      H.isNil(A.corpse, "unghost drops the cache")
      A:tick()
      H.neq(A.obj.text, "Your corpse")
      close(A.tex.rot, -3 * math.pi / 4 + OFFSET, "back on the step")
      -- The next death reads the new corpse, not the old one.
      handlers.PLAYER_DEAD()
      state.ghost = true
      state.corpse = { 0.42, 0.41 } -- 1 % east of (41, 41): 40 yd
      A:tick()
      H.eq(A.dist.text, "40 yd")
      H.isTrue(type(handlers.PLAYER_ALIVE) == "function", "PLAYER_ALIVE is handled too")
    end)
  end)
end)
