-- 0.16.8 arrival spin. Next to the NPC of a "go talk to them" step the
-- arrow switches to Textures/ArrowDown.tga (pointing straight down) and
-- spins. Entered at 10 yd, left past 13 yd; the frame comes from elapsed
-- time and SetTexCoord runs only when the cell changes.
local H = arg.harness
local ns = TrueLevel
local root = _G.TrueLevelRoot or "."
local D = ns.Display

local MAP = 1445 -- tests/wow_api.lua: linear, 4000 yd square, 1 map % = 40 yd

local function talkStep(kind, extra)
  local s = { id = "q1-" .. kind, kind = kind or "accept", quest = 1, where = { mapID = MAP, x = 50, y = 50, npc = "Morgan Stern" } }
  for k, v in pairs(extra or {}) do
    s[k] = v
  end
  return s
end

H.describe("0.16.8 arrival spin: pure logic", function()
  H.it("enters at 10 yd and leaves only past 13 yd", function()
    local s = talkStep("accept")
    H.eq(D.ARRIVE_YARDS, 10)
    H.eq(D.LEAVE_YARDS, 13)
    H.isTrue(D.arrivalState(s, 10, false), "10 yd enters")
    H.isTrue(D.arrivalState(s, 3, false), "3 yd enters")
    H.isTrue(not D.arrivalState(s, 10.5, false), "10.5 yd from outside does not enter")
    H.isTrue(not D.arrivalState(s, 12, false), "12 yd from outside does not enter")
    H.isTrue(D.arrivalState(s, 12, true), "12 yd stays arrived")
    H.isTrue(D.arrivalState(s, 13, true), "13 yd stays arrived")
    H.isTrue(not D.arrivalState(s, 13.1, true), "13.1 yd leaves")
    H.isTrue(not D.arrivalState(s, nil, true), "unknown yards leaves")
  end)

  H.it("talk-to-NPC kinds arrive; every other kind never does", function()
    for _, kind in ipairs({ "accept", "turnin", "buy", "vendor", "train", "bind" }) do
      H.isTrue(D.arrivalState(talkStep(kind), 0, false), kind .. " should arrive")
    end
    for _, kind in ipairs({ "complete", "use", "ding", "goto", "hearth", "taxi" }) do
      H.isTrue(not D.arrivalState(talkStep(kind), 0, false), kind .. " must not arrive")
      H.isTrue(not D.arrivalState(talkStep(kind), 0, true), kind .. " must not stay arrived")
    end
  end)

  H.it("in-area, follow, unverified, cross-continent and travel legs never arrive", function()
    local cases = {
      inArea = { inArea = true },
      area = { area = {} },
      follow = { follow = true },
      locationUnverified = { locationUnverified = true },
      preciseArrow = { preciseArrow = false },
      crossContinent = { crossContinent = "Kalimdor" },
      travelCaption = { travelCaption = "Hearth to Theramore" },
    }
    for name, extra in pairs(cases) do
      H.isTrue(not D.arrivalState(talkStep("turnin", extra), 0, true), name .. " must not arrive")
    end
    H.isTrue(not D.arrivalState({ kind = "accept" }, 0, false), "no where")
    H.isTrue(not D.arrivalState(nil, 0, false), "no step")
  end)

  H.it("spin frame follows elapsed time, one turn per 1.5 s, and wraps", function()
    local P = D.SPIN_PERIOD
    H.eq(P, 1.5)
    H.eq(D.spinFrame(0, 64), 0)
    H.eq(D.spinFrame(P / 64, 64), 1)
    H.eq(D.spinFrame(P / 2, 64), 32)
    H.eq(D.spinFrame(P * 0.999, 64), 63)
    H.eq(D.spinFrame(P, 64), 0)
    H.eq(D.spinFrame(P * 2.5, 64), 32)
    H.eq(D.spinFrame(nil, 64), 0)
    H.eq(D.spinFrame(-1, 64), 0)
  end)
end)

-- The real UI/Arrow.lua with recording widgets.
local function fakeText()
  local t = { text = "" }
  function t:SetText(s)
    self.text = s or ""
  end
  return t
end

local function fakeTex(missing)
  -- Arrow:create starts on the 3D sheet.
  local t = { alpha = 1, coords = 0, path = "Interface\\AddOns\\TrueLevel\\Textures\\Arrow3D" }
  function t:SetAlpha(a)
    self.alpha = a
  end
  function t:SetTexCoord(...)
    self.coords = self.coords + 1
    self.tc = { ... }
  end
  function t:SetRotation(r)
    self.rot = r
  end
  function t:SetTexture(p)
    self.path = p
  end
  function t:GetTexture()
    if missing and self.path and self.path:find(missing, 1, true) then
      return nil
    end
    return self.path
  end
  return t
end

local function isDown(tex)
  return tex.path ~= nil and tex.path:find("ArrowDown", 1, true) ~= nil
end

local function is3D(tex)
  return tex.path ~= nil and tex.path:find("Arrow3D", 1, true) ~= nil
end

local function with(fn, missing)
  local saved = { Arrow = ns.Arrow, player = _G.MockPlayer, accountDB = ns.accountDB }
  ns.accountDB = { settings = {} }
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
  A.tex, A.dist, A.obj = fakeTex(missing), fakeText(), fakeText()
  A.useSheet = true
  local ok, err = pcall(fn, A)
  ns.Arrow = saved.Arrow
  _G.MockPlayer = saved.player
  ns.accountDB = saved.accountDB
  if not ok then
    error(err, 0)
  end
end

-- Stand `yards` south of the NPC at (50, 50).
local function standYards(yards)
  local y = 50 + yards / 40
  _G.MockPlayer = {
    level = 34,
    class = "ROGUE",
    race = "Human",
    faction = "Alliance",
    mapID = MAP,
    bestMapID = MAP,
    facing = 0,
    mapPositions = { [MAP] = { 0.5, y / 100 } },
  }
end

local function world()
  return { level = 34, mapID = MAP, x = 50, y = 50, onQuest = {}, completed = {} }
end

H.describe("0.16.8 arrival spin: the arrow", function()
  H.it("switches to ArrowDown at 10 yd, keeps it to 13 yd, restores Arrow3D past it", function()
    with(function(A)
      local step = talkStep("turnin")
      A:update(step, world())
      standYards(20)
      A:tick()
      H.isTrue(not A.arrived, "20 yd is not arrived")
      H.isTrue(is3D(A.tex), "normal arrow at 20 yd")
      standYards(8)
      A:tick()
      H.isTrue(A.arrived, "8 yd arrives")
      H.isTrue(isDown(A.tex), "ArrowDown while arrived")
      H.eq(A.dist.text, "8 yd", "yards still shown")
      H.eq(A.tex.alpha, 1)
      standYards(12)
      A:tick()
      H.isTrue(A.arrived, "12 yd keeps arrival (hysteresis)")
      standYards(14)
      A:tick()
      H.isTrue(not A.arrived, "14 yd leaves")
      H.isTrue(is3D(A.tex), "Arrow3D restored")
    end)
  end)

  H.it("spins from elapsed time with a SetTexCoord only on a new cell", function()
    with(function(A)
      local step = talkStep("accept")
      A:update(step, world())
      standYards(5)
      A:tick()
      H.isTrue(A.arrived)
      local before = A.tex.coords
      -- 20 frames of 1 ms: 0.02 s is under one cell (1.5 / 64 = 0.0234 s).
      for _ = 1, 20 do
        A:advanceSpin(0.001)
      end
      H.eq(A.tex.coords, before, "no SetTexCoord inside one cell")
      A:advanceSpin(0.74)
      H.eq(A.spinCell, 32, "half a turn after 0.76 s")
      H.eq(A.tex.coords, before + 1)
      A:advanceSpin(0.75)
      H.eq(A.spinCell, 0, "wraps after a full turn")
      H.isTrue(A.spinClock < D.SPIN_PERIOD, "clock wraps too")
      -- A tick while arrived does not point the arrow by heading.
      local coords = A.tex.coords
      A:tick()
      H.eq(A.tex.coords, coords, "tick leaves the spin cell alone")
    end)
  end)

  H.it("a new step or a non-talk step restores the normal arrow", function()
    with(function(A)
      A:update(talkStep("accept"), world())
      standYards(5)
      A:tick()
      H.isTrue(A.arrived)
      -- Re-plan with the same step id keeps the look.
      A:update(talkStep("accept"), world())
      H.isTrue(A.arrived, "same step keeps arrival")
      A:update(talkStep("complete"), world())
      H.isTrue(not A.arrived, "new step drops arrival at once")
      H.isTrue(is3D(A.tex))
      A:tick()
      H.isTrue(not A.arrived, "kill step at 5 yd never arrives")
      local s = talkStep("accept")
      A:update(s, world())
      A:tick()
      H.isTrue(A.arrived)
      s.locationUnverified = true
      A:tick()
      H.isTrue(not A.arrived, "unverified leaves")
      s.locationUnverified = nil
      A:tick()
      H.isTrue(A.arrived)
      s.inArea = true
      A:tick()
      H.isTrue(not A.arrived, "in-area leaves")
      H.isTrue(is3D(A.tex))
    end)
  end)

  H.it("falls back to the normal arrow when ArrowDown.tga does not load", function()
    with(function(A)
      A:update(talkStep("turnin"), world())
      standYards(5)
      A:tick()
      H.isTrue(not A.arrived, "no arrival without the texture")
      H.isTrue(A.downMissing, "missing texture remembered")
      H.isTrue(is3D(A.tex), "Arrow3D kept")
      H.eq(A.dist.text, "5 yd")
      A:tick()
      H.isTrue(is3D(A.tex), "not retried every tick")
    end, "ArrowDown")
  end)
end)
