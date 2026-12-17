local H = arg.harness
local ns = TrueLevel

-- 0.10.1: Max mob level above you, learned mob levels, click a step line
-- to show it on the map, and the resize grip that no longer jumps.

local DUST, BARRENS = 1445, 1413
local NIL = {}

local function withSettings(fn)
  local prevAccount, prevNs = TrueLevelAccountDB, ns.accountDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  ns.QuestDB.clearMobLevelCache()
  local ok, err = pcall(fn)
  TrueLevelAccountDB = prevAccount
  ns.accountDB = prevNs
  ns.QuestDB.clearMobLevelCache()
  if not ok then
    error(err, 0)
  end
end

-- Swap rows of the packed DB tables (Q, N, I, Lv, A) for one test.
local function withRows(rows, fn)
  local saved = {}
  for tbl, byId in pairs(rows) do
    saved[tbl] = {}
    for id, row in pairs(byId) do
      saved[tbl][id] = { v = ns._QD[tbl][id] }
      ns._QD[tbl][id] = (row ~= NIL) and row or nil
    end
  end
  ns.QuestDB.clearMobLevelCache()
  local ok, err = pcall(fn)
  for tbl, byId in pairs(saved) do
    for id, s in pairs(byId) do
      ns._QD[tbl][id] = s.v
    end
  end
  ns.QuestDB.clearMobLevelCache()
  if not ok then
    error(err, 0)
  end
end

local function withGlobals(overrides, fn)
  local saved = {}
  for k, v in pairs(overrides) do
    saved[k] = { v = _G[k] }
    _G[k] = (v ~= NIL) and v or nil
  end
  local ok, err = pcall(fn)
  for k, s in pairs(saved) do
    _G[k] = s.v
  end
  if not ok then
    error(err, 0)
  end
end

local function hungry()
  return { id = "hungry-complete", kind = "complete", quest = 1177, title = "Hungry!" }
end

-- Gregg's live report: Mirefin Murloc (4359, DB max 36) is not in the
-- Dustwallow camp; only the 37 to 38 Mirefins and Burgle Eye are.
local barrensMurloc = { N = { [4359] = { "Mirefin Murloc", { { BARRENS, { { 20.0, 20.0 } } } } } } }
-- Mirefin Puddlejumper (4358, DB max 36) had no spawn when this was
-- written; the recorder saw one in the camp (tools/apply_recorded_spawns.lua).
-- These cases pin the 4359 rule on the camp as reported, so they leave it out.
barrensMurloc.N[4358] = NIL

H.describe("0.10.1 Max mob level above you", function()
  H.it("Hungry! at 34, Mirefin Murloc out of the camp: easiest 37 means Later (35)", function()
    withSettings(function()
      withRows(barrensMurloc, function()
        local w = { level = 34 }
        local lv, npc = ns.Planner.mobFit(hungry(), w)
        H.eq(lv, 37)
        H.isTrue(npc == 4361 or npc == 4362, "easiest npc " .. tostring(npc))
        H.eq(ns.Planner.levelBand(hungry(), w), "red")
        H.isTrue(ns.Planner.isDeferred(hungry(), w))
        H.eq(ns.Planner.readyAtLevel(hungry(), w), 35)
      end)
    end)
  end)

  H.it("shipped DB: Hungry! at 34 reads easiest 36 (Mirefin Puddlejumper has a recorded spawn)", function()
    -- Mirefin Puddlejumper N4358 (DB/MobLevels.lua L[4358]=36) got a recorded
    -- spawn; the 0.10.1 live report said the camp holds only 37-38. If the mob
    -- proves 37+ in game, correct L[4358] and drop this case.
    withSettings(function()
      local lv = ns.Planner.mobFit(hungry(), { level = 34 })
      H.eq(lv, 36)
    end)
  end)

  H.it("the brief's numbers: easiest in-zone 38 at 34 is Later (36); at 36 it is on-level", function()
    withSettings(function()
      local rows = {
        N = { [4359] = barrensMurloc.N[4359], [4358] = NIL },
        Lv = { [4361] = 38, [4362] = 38 },
      }
      withRows(rows, function()
        local step = hungry()
        H.eq(ns.Planner.levelBand(step, { level = 34 }), "red")
        H.eq(ns.Planner.readyAtLevel(step, { level = 34 }), 36)
        local laterLines = ns.Planner.formatLater({ { title = "Hungry!", quest = 1177, kind = "complete", readyAt = ns.Planner.readyAtLevel(step, { level = 34 }) } })
        H.isTrue(table.concat(laterLines, "\n"):find("Later (36)", 1, true) ~= nil, table.concat(laterLines, "\n"))
        local why = ns.Planner.formatWhy(ns.Planner.buildWhyList({ { step = step, yards = 100, score = 1 } }, { level = 34 }))
        local text = table.concat(why, "\n")
        H.isTrue(text:find("easiest mob 38", 1, true) ~= nil, text)
        H.isFalse(ns.Planner.isDeferred(step, { level = 36 }))
        H.neq(ns.Planner.levelBand(step, { level = 36 }), "red")
      end)
    end)
  end)

  H.it("negative control: the mob slider at 4 lets Hungry! through at 34", function()
    withSettings(function()
      ns.Settings.set("overMobLevel", 4)
      withRows(barrensMurloc, function()
        H.isFalse(ns.Planner.isDeferred(hungry(), { level = 34 }))
      end)
    end)
  end)

  H.it("the slider clamps like Max quest level above you", function()
    withSettings(function()
      H.eq(ns.Planner.overMobLevelLimit(), 2)
      ns.Settings.set("overMobLevel", 99)
      H.eq(ns.Planner.overMobLevelLimit(), 10)
      ns.Settings.set("overMobLevel", -3)
      H.eq(ns.Planner.overMobLevelLimit(), 0)
      H.eq(ns.Progress.defaultsAccount().settings.overMobLevel, 2)
    end)
  end)

  H.it("one 40 source does not hide a quest whose 35 in-zone source fits", function()
    withSettings(function()
      local rows = {
        Q = { [990001] = { "Outlier Test", 35, 30, 255, 0, DUST, 0, 0, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, { 990101 }, 0 } },
        I = { [990101] = { { 990201, 990202 }, nil } },
        N = {
          [990201] = { "Easy Spider", { { DUST, { { 50.0, 50.0 } } } } },
          [990202] = { "Outlier Widow", { { DUST, { { 52.0, 50.0 } } } } },
        },
        Lv = { [990201] = 35, [990202] = 40 },
        A = { [990001] = { { DUST, 51.0, 50.0, 3.0 } } },
      }
      withRows(rows, function()
        local step = { kind = "complete", quest = 990001, title = "Outlier Test" }
        H.eq((ns.Planner.mobFit(step, { level = 34 })), 35)
        H.isFalse(ns.Planner.isDeferred(step, { level = 34 }))
        -- Negative control: drop the 35 and the 40 alone holds the quest.
        ns._QD.I[990101] = { { 990202 }, nil }
        ns.QuestDB.clearMobLevelCache()
        H.isTrue(ns.Planner.isDeferred(step, { level = 34 }))
        H.eq(ns.Planner.readyAtLevel(step, { level = 34 }), 38)
      end)
    end)
  end)

  H.it("an out-of-zone low source does not count when an in-zone source is placed", function()
    withSettings(function()
      local rows = {
        Q = { [990002] = { "Zone Test", 35, 25, 255, 0, DUST, 0, 0, nil, nil, nil, nil, nil, nil, nil, nil, { 990301, 990302 }, nil, nil, 0 } },
        N = {
          [990301] = { "Far Croc", { { BARRENS, { { 10.0, 10.0 } } } } },
          [990302] = { "Near Croc", { { DUST, { { 40.0, 40.0 } } } } },
        },
        Lv = { [990301] = 30, [990302] = 39 },
        A = { [990002] = NIL },
      }
      withRows(rows, function()
        local step = { kind = "complete", quest = 990002, title = "Zone Test", where = { mapID = DUST, x = 40, y = 40 } }
        H.eq((ns.Planner.mobFit(step, { level = 34 })), 39)
        H.isTrue(ns.Planner.isDeferred(step, { level = 34 }))
        -- Fallback: with nothing placed in the zone, every source counts.
        ns._QD.N[990302] = { "Near Croc", nil }
        ns.QuestDB.clearMobLevelCache()
        H.eq((ns.Planner.mobFit(step, { level = 34 })), 30)
      end)
    end)
  end)

  H.it("accept and turn-in steps are not held by the mob slider", function()
    withSettings(function()
      withRows(barrensMurloc, function()
        H.isFalse(ns.Planner.isDeferred({ kind = "accept", quest = 1177, title = "Hungry!" }, { level = 34 }))
        H.isFalse(ns.Planner.isDeferred({ kind = "turnin", quest = 1177, title = "Hungry!" }, { level = 34 }))
      end)
    end)
  end)
end)

H.describe("0.10.1 learned mob levels", function()
  local function unitStub(id, level)
    return {
      UnitGUID = function() return "Creature-0-0-0-0-" .. tostring(id) .. "-0000000000" end,
      UnitLevel = function() return level end,
    }
  end

  H.it("a learned UnitLevel overrides the DB", function()
    withSettings(function()
      H.eq(ns.QuestDB.mobLevel(4361), 37)
      H.isTrue(ns.QuestDB.learnMobLevel(4361, 35))
      H.eq(ns.QuestDB.mobLevel(4361), 35)
      -- Only the lowest seen is kept.
      H.isFalse(ns.QuestDB.learnMobLevel(4361, 36))
      H.eq(ns.accountDB.mobLevels[4361], 35)
      withRows(barrensMurloc, function()
        H.eq((ns.Planner.mobFit(hungry(), { level = 34 })), 35)
        H.isFalse(ns.Planner.isDeferred(hungry(), { level = 34 }))
      end)
    end)
  end)

  H.it("target / mouseover learns through Compat for an objective creature", function()
    withSettings(function()
      withGlobals(unitStub(4363, 36), function()
        H.eq(ns.Compat.unitNpcId("target"), 4363)
        H.isTrue(ns.QuestDB.learnUnitLevel("target"))
      end)
      H.eq(ns.QuestDB.learnedMobLevel(4363), 36)
    end)
  end)

  H.it("secret and skull levels are ignored", function()
    withSettings(function()
      withGlobals(unitStub(4363, -1), function()
        H.isNil(ns.Compat.unitLevel("target"))
        H.isFalse(ns.QuestDB.learnUnitLevel("target"))
      end)
      withGlobals(unitStub(4363, "??"), function()
        H.isFalse(ns.QuestDB.learnUnitLevel("target"))
      end)
      local secret = unitStub(4363, "SECRET")
      secret.UnitLevel = function() return "SECRET" end
      secret.issecretvalue = function(v) return v == "SECRET" end
      withGlobals(secret, function()
        H.isNil(ns.Compat.unitLevel("target"))
        H.isFalse(ns.QuestDB.learnUnitLevel("target"))
      end)
      H.isNil(ns.QuestDB.learnedMobLevel(4363))
      -- Negative control: the same stub with a real level does learn.
      withGlobals(unitStub(4363, 37), function()
        H.isTrue(ns.QuestDB.learnUnitLevel("target"))
      end)
      H.eq(ns.QuestDB.learnedMobLevel(4363), 37)
    end)
  end)

  H.it("non-objective creatures are not stored and the table is bounded", function()
    withSettings(function()
      H.isFalse(ns.QuestDB.learnMobLevel(99999999, 20))
      local cap = ns.QuestDB.LEARNED_MOB_CAP
      ns.QuestDB.LEARNED_MOB_CAP = 1
      H.isTrue(ns.QuestDB.learnMobLevel(4361, 37))
      H.isFalse(ns.QuestDB.learnMobLevel(4362, 37), "new id past the cap")
      H.isTrue(ns.QuestDB.learnMobLevel(4361, 36), "known id still lowers")
      ns.QuestDB.LEARNED_MOB_CAP = cap
    end)
  end)
end)

H.describe("0.10.1 click a step line to show it on the map", function()
  local function mapStubs(log, combat)
    return {
      OpenWorldMap = function(id) log.opened = id end,
      InCombatLockdown = function() return combat end,
      IsShiftKeyDown = function() return false end,
      UiMapPoint = { CreateFromCoordinates = function(id, x, y) return { uiMapID = id, position = { x = x, y = y } } end },
      C_Map = setmetatable({
        CanSetUserWaypointOnMap = function() return true end,
        SetUserWaypoint = function(p) log.waypoint = p end,
      }, { __index = C_Map }),
      C_SuperTrack = { SetSuperTrackedUserWaypoint = function(on) log.super = on end },
    }
  end

  local turnin = { kind = "turnin", quest = 1177, title = "Hungry!", where = { mapID = DUST, x = 55.2, y = 30.1 } }

  H.it("opens the step's map and sets an owned, super-tracked waypoint at its coords", function()
    local log = {}
    withGlobals(mapStubs(log, false), function()
      local r = ns.Display.onStepClick(turnin, { mapID = DUST, x = 50, y = 50 })
      H.eq(r, "opened")
      H.eq(log.opened, DUST)
      H.eq(log.waypoint.uiMapID, DUST)
      H.isTrue(math.abs(log.waypoint.position.x - 0.552) < 1e-6)
      H.isTrue(math.abs(log.waypoint.position.y - 0.301) < 1e-6)
      H.isTrue(log.super)
      H.isTrue(ns.Compat.ownsWaypoint())
    end)
  end)

  H.it("an area step aims at the nearest cluster", function()
    local log = {}
    local area = {
      kind = "complete", quest = 1177, title = "Hungry!", areaKind = "area",
      area = { { mapID = DUST, x = 20, y = 20, r = 5 }, { mapID = DUST, x = 70, y = 70, r = 5 } },
      where = { mapID = DUST, x = 20, y = 20 },
    }
    withGlobals(mapStubs(log, false), function()
      ns.Display.onStepClick(area, { mapID = DUST, x = 68, y = 66 })
      H.isTrue(math.abs(log.waypoint.position.x - 0.70) < 1e-6, tostring(log.waypoint.position.x))
    end)
  end)

  H.it("in combat it prints the destination and does not open the map", function()
    local log, printed = {}, nil
    local prevPrint = ns.print
    ns.print = function(s) printed = s end
    local ok, err = pcall(withGlobals, mapStubs(log, true), function()
      H.eq(ns.Display.onStepClick(turnin, {}), "printed")
    end)
    ns.print = prevPrint
    if not ok then
      error(err, 0)
    end
    H.isNil(log.opened)
    H.isNil(log.waypoint)
    H.isTrue(printed and printed:find("55.2", 1, true) ~= nil, tostring(printed))
  end)

  H.it("shift-click links the quest when a link API exists, else does nothing", function()
    local log, linked = {}, nil
    local g = mapStubs(log, false)
    g.IsShiftKeyDown = function() return true end
    g.GetQuestLink = function(id) return "|Hquest:" .. id .. "|h[Hungry!]|h" end
    g.ChatEdit_InsertLink = function(l) linked = l end
    withGlobals(g, function()
      H.eq(ns.Display.onStepClick(turnin, {}), "linked")
    end)
    H.isTrue(linked and linked:find("quest:1177", 1, true) ~= nil)
    H.isNil(log.opened, "shift-click must not open the map")
    g.GetQuestLink, g.ChatEdit_InsertLink, linked = NIL, NIL, nil
    g.C_QuestLog = setmetatable({ GetQuestLink = false }, { __index = C_QuestLog })
    withGlobals(g, function()
      H.eq(ns.Display.onStepClick(turnin, {}), "none")
    end)
    H.isNil(log.opened)
  end)
end)

H.describe("0.10.1 resize grip keeps the window still", function()
  local function stubFrame(left, top)
    local f = { left = left, top = top, w = 300, h = 118, points = {} }
    function f:GetLeft() return self.left end
    function f:GetTop() return self.top end
    function f:GetWidth() return self.w end
    function f:GetHeight() return self.h end
    function f:SetSize(w, h) self.w, self.h = w, h end
    function f:ClearAllPoints() self.points = {} end
    function f:SetPoint(a, rel, b, x, y) self.points[#self.points + 1] = { a, rel, b, x, y } end
    function f:StartSizing(corner) self.sizing = corner end
    function f:StopMovingOrSizing() self.sizing = nil end
    return f
  end

  H.it("mousedown keeps left/top and mouseup saves a TOPLEFT point at the frame's left/top", function()
    withSettings(function()
      local savedUI = ns.UI
      local root = _G.TrueLevelRoot or "."
      assert(loadfile(root .. "/UI/Frame.lua"))()
      local UI = ns.UI
      UI.reflow = function() end
      UI.syncHearth = function() end
      local ok, err = pcall(function()
        local f = stubFrame(600, 700)
        UI:gripDown(f)
        H.eq(f:GetLeft(), 600)
        H.eq(f:GetTop(), 700)
        H.eq(f.sizing, "BOTTOMRIGHT")
        H.eq(f.points[1][1], "TOPLEFT")
        H.eq(f.points[1][4], 600)
        -- The user drags the corner: width grows, left/top stay put.
        f.w = 360
        UI:gripUp(f)
        local p = ns.Settings.get("point")
        H.eq(p[1], "TOPLEFT")
        H.eq(p[2], "BOTTOMLEFT")
        H.eq(p[3], 600)
        H.eq(p[4], 700)
        -- Negative control: a locked window does not start sizing.
        ns.Settings.set("locked", true)
        local g = stubFrame(10, 20)
        UI:gripDown(g)
        H.isNil(g.sizing)
      end)
      ns.UI = savedUI
      if not ok then
        error(err, 0)
      end
    end)
  end)
end)

H.describe("0.10.1 review fixes: bounded mob Later, learned override, scale, overlay", function()
  local function outlierRows(mobLv)
    return {
      Q = { [990003] = { "Bound Test", 30, 25, 255, 0, DUST, 0, 0, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, { 990401 }, 0 } },
      I = { [990401] = { { 990501 }, nil } },
      N = { [990501] = { "Lone Mob", { { DUST, { { 50.0, 50.0 } } } } } },
      Lv = { [990501] = mobLv },
      A = { [990003] = NIL },
    }
  end
  local function boundStep() return { kind = "complete", quest = 990003, title = "Bound Test" } end

  H.it("a mob more than 5 above the quest level is ignored", function()
    withSettings(function()
      withRows(outlierRows(36), function()
        H.isNil((ns.Planner.mobFit(boundStep(), { level = 20 })))
      end)
      -- Negative control: 35 is exactly quest + 5, so it counts.
      withRows(outlierRows(35), function()
        H.eq((ns.Planner.mobFit(boundStep(), { level = 20 })), 35)
      end)
    end)
  end)

  H.it("the mob-driven ready level is capped at quest level + 3", function()
    withSettings(function()
      ns.Settings.set("overMobLevel", 0)
      withRows(outlierRows(35), function()
        H.eq(ns.Planner.readyAtLevel(boundStep(), { level = 20 }), 33)
      end)
      -- Negative control: a lower mob is not capped.
      withRows(outlierRows(31), function()
        H.eq(ns.Planner.readyAtLevel(boundStep(), { level = 20 }), 31)
      end)
    end)
  end)

  H.it("mobFit gives no opinion without a player level", function()
    withSettings(function()
      withRows(outlierRows(33), function()
        H.isNil((ns.Planner.mobFit(boundStep(), {})))
        H.isNil((ns.Planner.mobFit(boundStep(), nil)))
        -- Negative control: with a level it does have one.
        H.eq((ns.Planner.mobFit(boundStep(), { level = 20 })), 33)
      end)
    end)
  end)

  H.it("a learned level above the DB wins, and a change queues a resolve", function()
    withSettings(function()
      withRows({ Lv = { [4359] = 36 } }, function()
        H.eq(ns.QuestDB.mobLevel(4359), 36)
        H.isTrue(ns.QuestDB.learnMobLevel(4359, 37))
        H.eq(ns.QuestDB.mobLevel(4359), 37)
      end)
      -- Negative control: the same id with no learning reads the DB.
      withRows({ Lv = { [4359] = 36 } }, function()
        ns.accountDB.mobLevels = {}
        ns.QuestDB.clearMobLevelCache()
        H.eq(ns.QuestDB.mobLevel(4359), 36)
      end)
    end)
    local src = io.open((_G.TrueLevelRoot or ".") .. "/Core/Events.lua", "rb"):read("*a")
    local _, n = src:gsub('if ns%.QuestDB%.learnUnitLevel%("%a+"%) then[^\n]*\n[^\n]*\n%s+queueResolve%("moblevel"%)', "")
    local _, m = src:gsub('if ns%.QuestDB%.learnUnitLevel%("%a+"%) then[^\n]*\n%s+queueResolve%("moblevel"%)', "")
    H.eq(n + m, 2, "target and mouseover handlers both queue a resolve")
  end)

  local function loadUI()
    local root = _G.TrueLevelRoot or "."
    assert(loadfile(root .. "/UI/Frame.lua"))()
    local UI = ns.UI
    UI.syncHearth = function() end
    return UI
  end

  H.it("SetScale keeps the on-screen top-left and saves the point", function()
    withSettings(function()
      local savedUI = ns.UI
      local UI = loadUI()
      local ok, err = pcall(function()
        local f = { left = 400, top = 800, scale = 1, points = {} }
        function f:GetLeft() return self.left end
        function f:GetTop() return self.top end
        function f:GetScale() return self.scale end
        function f:SetScale(s) self.scale = s end
        function f:ClearAllPoints() self.points = {} end
        function f:SetPoint(a, rel, b, x, y) self.points[#self.points + 1] = { a, rel, b, x, y } end
        UI.frame = f
        UI:setScale(2)
        H.eq(f.scale, 2)
        H.eq(f.points[1][4], 200)
        H.eq(f.points[1][5], 400)
        local p = ns.Settings.get("point")
        H.eq(p[3], 200)
        H.eq(p[4], 400)
        -- Negative control: a frame without a position is only rescaled.
        local g = { scale = 1, GetLeft = function() end, GetTop = function() end,
          GetScale = function() return 1 end, SetScale = function(self, s) self.scale = s end }
        UI.frame = g
        UI:setScale(1.5)
        H.eq(g.scale, 1.5)
      end)
      UI.frame = nil
      ns.UI = savedUI
      if not ok then error(err, 0) end
    end)
  end)

  H.it("overlay buttons forward drag and right-click", function()
    withSettings(function()
      local savedUI = ns.UI
      local UI = loadUI()
      local ok, err = pcall(function()
        local menu, stepped = 0, 0
        UI.toggleMenu = function() menu = menu + 1 end
        UI.onStepClick = function() stepped = stepped + 1 end
        H.eq(UI:overlayClick("RightButton", function() end), "menu")
        H.eq(menu, 1)
        H.eq(stepped, 0)
        -- Negative control: left-click still goes to the map.
        H.eq(UI:overlayClick("LeftButton", function() return {} end), "map")
        H.eq(stepped, 1)
        local f = { left = 5, top = 9, ClearAllPoints = function() end, SetPoint = function() end }
        function f:GetLeft() return self.left end
        function f:GetTop() return self.top end
        function f:StartMoving() self.moving = true end
        function f:StopMovingOrSizing() self.moving = false end
        H.isTrue(UI:overlayDragStart(f))
        H.isTrue(f.moving)
        UI:overlayDragStop(f)
        H.isFalse(f.moving)
        H.eq(ns.Settings.get("point")[3], 5)
        ns.Settings.set("locked", true)
        local g = { StartMoving = function(self) self.moving = true end }
        H.isFalse(UI:overlayDragStart(g))
        H.isNil(g.moving)
      end)
      ns.UI = savedUI
      if not ok then error(err, 0) end
    end)
  end)
end)
