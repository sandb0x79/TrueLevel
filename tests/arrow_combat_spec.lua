-- 0.17.6: the arrow in combat. With "hide in combat" on, a new target set
-- mid-fight (a kill progress re-resolve) must not show the hidden arrow.
-- With it off, an in-area step shows a faded "In combat" instead of aiming
-- at another spawn spot, and normal aim returns when combat ends.
local H = arg.harness
local ns = TrueLevel
local root = _G.TrueLevelRoot or "."

local MAP = 1445 -- tests/wow_api.lua: linear, 4000 yd square
local QUEST = 900

local function fakeDB()
  local q = {}
  q[17] = { 101 }
  return {
    Q = { [QUEST] = q },
    N = { [101] = { "Snapjaw Crocolisk", { { MAP, { { 40, 40 }, { 60, 60 } } } } } },
    Lv = { [101] = 34 },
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

-- A frame that remembers whether it is shown.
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

local function with(settings, fn)
  local saved = { QD = ns._QD, Arrow = ns.Arrow, player = _G.MockPlayer, accountDB = ns.accountDB }
  ns._QD = fakeDB()
  ns.accountDB = { settings = settings }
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
  if not ok then
    error(err, 0)
  end
end

local function standAt(x, y, combat)
  _G.MockPlayer = {
    level = 34,
    class = "ROGUE",
    race = "Human",
    faction = "Alliance",
    mapID = MAP,
    bestMapID = MAP,
    facing = 0,
    combat = combat,
    mapPositions = { [MAP] = { x / 100, y / 100 } },
  }
end

local function world()
  return { level = 34, mapID = MAP, x = 50, y = 50, onQuest = {}, completed = {} }
end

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

H.describe("0.17.6 arrow in combat", function()
  H.it("hide in combat: a new target mid-fight does not show the arrow", function()
    with({ hideInCombat = true }, function(A)
      standAt(41, 41)
      A:update(areaStep(), world())
      H.isTrue(A.frame.shown, "out of combat the arrow shows")
      A:onCombat(true)
      H.isTrue(not A.frame.shown, "combat hides it")
      -- Kill progress re-resolves and sets the target again.
      A:update(areaStep(), world())
      H.isTrue(not A.frame.shown, "the re-resolve keeps it hidden")
      A:setEnabled(true)
      H.isTrue(not A.frame.shown, "turning the arrow on mid-fight keeps it hidden")
      A:onCombat(false)
      H.isTrue(A.frame.shown, "combat over shows it again")
    end)
  end)

  H.it("hide in combat: the client's combat state counts before the event", function()
    with({ hideInCombat = true }, function(A)
      standAt(41, 41, true)
      A:update(areaStep(), world())
      H.isTrue(not A.frame.shown, "UnitAffectingCombat alone keeps it hidden")
    end)
  end)

  H.it("the arrow setting off still wins out of combat", function()
    with({ showArrow = false }, function(A)
      standAt(41, 41)
      A:update(areaStep(), world())
      H.isTrue(not A.frame.shown)
    end)
  end)

  H.it("hide in combat off: an area step reads In combat, then aims again", function()
    with({ hideInCombat = false }, function(A)
      local step = areaStep()
      standAt(41, 41)
      A:update(step, world())
      A:tick()
      H.eq(A.obj.text, "Snapjaw Crocolisk", "negative control: aims before combat")
      A:onCombat(true)
      H.isTrue(A.frame.shown, "the arrow stays shown")
      H.eq(A.obj.text, "In combat")
      H.eq(A.dist.text, "")
      H.eq(A.tex.alpha, 0.22, "dimmed")
      A:update(step, world())
      A:tick()
      H.eq(A.obj.text, "In combat", "a re-resolve mid-fight does not aim at another spot")
      A:onCombat(false)
      H.eq(A.obj.text, "Snapjaw Crocolisk", "normal aim returns after combat")
      H.eq(A.tex.alpha, 1)
    end)
  end)

  H.it("hide in combat off: a travel step keeps pointing in combat", function()
    with({ hideInCombat = false }, function(A)
      standAt(10, 10)
      local step = { id = "t1", kind = "goto", where = { mapID = MAP, x = 50, y = 50 } }
      A:update(step, world())
      A:onCombat(true)
      H.neq(A.obj.text, "In combat")
      H.isTrue(A.dist.text ~= "", "distance still shown")
    end)
  end)
end)
