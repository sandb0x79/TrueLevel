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

-- Run the entering-world handler with its deferred block held back and a
-- stand-in cleanup panel (the real one loads later in the run); returns
-- the cleanup panel's flag. startFlag is the cleanup flag before the call.
local function enterWorld(startFlag)
  local savedTimer, savedCleanup = _G.C_Timer, ns.CleanupUI
  _G.C_Timer = { After = function() end }
  local cleanup = { fighting = startFlag }
  function cleanup:onCombat(f)
    self.fighting = f and true or false
  end
  ns.CleanupUI = cleanup
  local savedUIFlag = ns.UI and ns.UI.fighting
  local ok, err = pcall(ns.Events.handlers.PLAYER_ENTERING_WORLD)
  _G.C_Timer, ns.CleanupUI = savedTimer, savedCleanup
  if ns.UI then
    ns.UI.fighting = savedUIFlag
  end
  if not ok then
    error(err, 0)
  end
  return cleanup.fighting
end

-- 0.17.6 resync: PLAYER_REGEN_ENABLED lost to a loading screen or a
-- /reload mid-fight must not leave the flags stuck on.
H.describe("0.17.6 combat flags resync on entering world", function()
  H.it("a stuck flag clears and the hidden arrow shows again", function()
    with({ hideInCombat = true }, function(A)
      standAt(41, 41)
      A:update(areaStep(), world())
      A:onCombat(true)
      H.isTrue(not A.frame.shown, "negative control: the stuck flag hides it")
      local cleanup = enterWorld(true)
      H.isTrue(A.fighting == false, "arrow flag cleared")
      H.isTrue(cleanup == false, "cleanup flag cleared")
      H.isTrue(A.frame.shown, "the arrow shows again")
    end)
  end)

  H.it("still in combat on entering world keeps the flags on", function()
    with({ hideInCombat = true }, function(A)
      standAt(41, 41, true)
      local cleanup = enterWorld(false)
      H.isTrue(A.fighting == true)
      H.isTrue(cleanup == true, "cleanup flag set too")
      H.isTrue(not A.frame.shown)
    end)
  end)
end)

-- 0.17.6: a live objective mob in sight beats a far spawn spot (the game
-- gives no position for hostile mobs). Unit reads are swapped per test;
-- spec maps a unit token to { name, dead, tapped, friendly }.
local RAPTOR_QUEST = 901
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
  _G.UnitIsDead = function(u)
    return spec[u] ~= nil and spec[u].dead or false
  end
  _G.UnitCanAttack = function(_, u)
    return spec[u] ~= nil and not spec[u].friendly
  end
  _G.UnitIsTapDenied = function(u)
    return spec[u] ~= nil and spec[u].tapped or false
  end
  _G.UnitName = function(u)
    return spec[u] and spec[u].name or nil
  end
  _G.C_NamePlate = {
    GetNamePlates = function()
      local out = {}
      for u in pairs(spec) do
        if u:find("^nameplate") then
          out[#out + 1] = { namePlateUnitToken = u }
        end
      end
      return out
    end,
  }
  _G.issecretvalue = function(v)
    return v == "SECRET"
  end
  local ok, err = pcall(fn)
  for i = 1, #UNIT_GLOBALS do
    _G[UNIT_GLOBALS[i]] = saved[i]
  end
  if not ok then
    error(err, 0)
  end
end

-- Inside the area but far from both Snapjaw spots (40,40 and 60,60).
local function aimOnce(A, w)
  standAt(50, 30)
  A:update(areaStep(), w or world())
  A:tick()
end

H.describe("0.17.6 arrow: a live objective mob in sight", function()
  H.it("negative control: no target aims at a far spawn spot", function()
    with({}, function(A)
      withUnits({}, function()
        aimOnce(A)
        H.eq(A.obj.text, "Snapjaw Crocolisk")
        H.isTrue(A.dist.text:find("yd", 1, true) ~= nil, "yards shown")
      end)
    end)
  end)

  H.it("a live hostile objective target beats the far spot", function()
    with({}, function(A)
      withUnits({ target = { name = "Snapjaw Crocolisk" } }, function()
        aimOnce(A)
        H.eq(A.obj.text, "Snapjaw Crocolisk: targeted")
        -- 0.17.14: the notice rides alongside; heading and yards stay.
        H.isTrue(A.dist.text:find("yd", 1, true) ~= nil, "yards kept")
        H.eq(A.tex.alpha, 1, "not dimmed")
      end)
    end)
  end)

  H.it("a dead, tapped, friendly or other-named target falls back to aim", function()
    local cases = {
      { name = "Snapjaw Crocolisk", dead = true },
      { name = "Snapjaw Crocolisk", tapped = true },
      { name = "Snapjaw Crocolisk", friendly = true },
      { name = "Murloc Forager" },
    }
    for i = 1, #cases do
      with({}, function(A)
        withUnits({ target = cases[i] }, function()
          aimOnce(A)
          H.eq(A.obj.text, "Snapjaw Crocolisk", "case " .. i .. " aims at the spot")
          H.isTrue(A.dist.text:find("yd", 1, true) ~= nil, "case " .. i .. " shows yards")
        end)
      end)
    end
  end)

  H.it("a secret name is no match", function()
    with({}, function(A)
      withUnits({ target = { name = "SECRET" } }, function()
        aimOnce(A)
        H.eq(A.obj.text, "Snapjaw Crocolisk")
      end)
    end)
  end)

  H.it("an objective mob on a nameplate reads in view", function()
    with({}, function(A)
      withUnits({ nameplate3 = { name = "Snapjaw Crocolisk" }, nameplate4 = { name = "Murloc Forager" } }, function()
        aimOnce(A)
        H.eq(A.obj.text, "Snapjaw Crocolisk in view")
      end)
    end)
  end)

  H.it("an objective mob of another log quest counts (Raptor Mastery on a Snapjaw step)", function()
    with({}, function(A)
      ns._QD.Q[RAPTOR_QUEST] = { [17] = { 102 } }
      ns._QD.N[102] = { "Lashtail Raptor", { { MAP, { { 45, 30 } } } } }
      withUnits({ target = { name = "Lashtail Raptor" } }, function()
        local w = world()
        w.onQuest[RAPTOR_QUEST] = {
          objectives = { { type = "monster", text = "Lashtail Raptor slain: 0/10", numRequired = 10, numFulfilled = 0 } },
        }
        aimOnce(A, w)
        H.eq(A.obj.text, "Lashtail Raptor: targeted")
        -- 0.17.14: another log quest whose objectives cannot be read names
        -- nothing (it used to count every creature of that quest).
        w = world()
        w.onQuest[RAPTOR_QUEST] = {}
        aimOnce(A, w)
        H.eq(A.obj.text, "Snapjaw Crocolisk", "unknown objectives of another quest do not count")
        aimOnce(A, world())
        H.eq(A.obj.text, "Snapjaw Crocolisk", "negative control: a quest not in the log does not count")
      end)
    end)
  end)
end)

-- Review fixes (0.17.6).
local function withUI(fn)
  local saved = ns.UI
  assert(loadfile(root .. "/UI/Frame.lua"))()
  local UI = ns.UI
  UI.frame = fakeFrame()
  UI.syncHearth = function() end
  local ok, err = pcall(fn, UI)
  ns.UI = saved
  if not ok then
    error(err, 0)
  end
end

H.describe("0.17.6 review fixes", function()
  H.it("hideInCombat toggled mid-combat hides and shows arrow and window at once", function()
    with({ hideInCombat = false }, function(A)
      withUI(function(UI)
        standAt(41, 41)
        A:update(areaStep(), world())
        A:onCombat(true)
        UI:onCombat(true)
        H.isTrue(A.frame.shown and UI.frame.shown, "negative control: both shown with the setting off")
        -- The loader stubs Settings; the real one carries the apply hooks.
        local savedSettings, savedSettingsUI = ns.Settings, ns.SettingsUI
        assert(loadfile(root .. "/UI/Settings.lua"))()
        local ok, err = pcall(function()
          ns.Settings.set("hideInCombat", true)
          H.isTrue(not A.frame.shown, "arrow hidden at once")
          H.isTrue(not UI.frame.shown, "window hidden at once")
          ns.Settings.set("hideInCombat", false)
          H.isTrue(A.frame.shown, "arrow shown at once")
          H.isTrue(UI.frame.shown, "window shown at once")
        end)
        ns.Settings, ns.SettingsUI = savedSettings, savedSettingsUI
        if not ok then
          error(err, 0)
        end
      end)
    end)
  end)

  H.it("UI:applyVisibility truth table", function()
    for _, hidden in ipairs({ false, true }) do
      for _, hide in ipairs({ false, true }) do
        for _, fighting in ipairs({ false, true }) do
          with({ hidden = hidden, hideInCombat = hide }, function()
            withUI(function(UI)
              standAt(41, 41)
              UI.fighting = fighting
              UI.frame.shown = not hidden
              UI:applyVisibility()
              local want = not hidden and not (hide and fighting)
              H.eq(UI.frame.shown, want,
                "hidden=" .. tostring(hidden) .. " hide=" .. tostring(hide) .. " fighting=" .. tostring(fighting))
            end)
          end)
        end
      end
    end
  end)

  H.it("UnitCanAttack returning nil is no match", function()
    with({}, function(A)
      withUnits({ target = { name = "Snapjaw Crocolisk" } }, function()
        _G.UnitCanAttack = function()
          return nil
        end
        aimOnce(A)
        H.eq(A.obj.text, "Snapjaw Crocolisk")
        H.isTrue(A.dist.text:find("yd", 1, true) ~= nil, "normal aim")
      end)
    end)
  end)

  H.it("two ticks within the plate window call GetNamePlates once", function()
    with({}, function(A)
      withUnits({ nameplate1 = { name = "Murloc Forager" } }, function()
        local calls = 0
        local inner = _G.C_NamePlate.GetNamePlates
        _G.C_NamePlate.GetNamePlates = function()
          calls = calls + 1
          return inner()
        end
        aimOnce(A)
        A:tick()
        H.eq(calls, 1)
      end)
    end)
  end)

  H.it("a re-resolve with the same step table and a completed objective drops the old mob name", function()
    with({}, function(A)
      withUnits({ target = { name = "Snapjaw Crocolisk" } }, function()
        local step = areaStep()
        standAt(50, 30)
        local w = world()
        w.onQuest[QUEST] = {}
        A:update(step, w)
        A:tick()
        H.eq(A.obj.text, "Snapjaw Crocolisk: targeted", "negative control: open objective matches")
        local w2 = world()
        w2.onQuest[QUEST] = { complete = true }
        A:update(step, w2)
        A:tick()
        H.neq(A.obj.text, "Snapjaw Crocolisk: targeted", "completed objective no longer matches")
      end)
    end)
  end)

  H.it("hide in combat off: a matching target in combat reads targeted, not In combat", function()
    with({ hideInCombat = false }, function(A)
      withUnits({ target = { name = "Snapjaw Crocolisk" } }, function()
        standAt(50, 30)
        A:update(areaStep(), world())
        A:onCombat(true)
        A:tick()
        H.eq(A.obj.text, "Snapjaw Crocolisk: targeted")
      end)
    end)
  end)
end)
