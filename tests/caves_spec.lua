-- 0.17.31 caves (DB/Caves.lua). The Stolen Journal (218) targets Grik'nir
-- the Cold inside the Coldridge Valley troll cave (30.5, 80.2); the step
-- showed the inner coords and the arrow pointed through the mountain.
-- A target inside a known cave now gets "in cave, entrance at x, y" and
-- the arrow aims at the mouth until the player is at or in the cave.
local H = arg.harness
local ns = TrueLevel
local root = _G.TrueLevelRoot or "."

local DUN_MOROGH = 1426
local JOURNAL = 218

local function journalStep(x, y)
  return { id = "cave-test-218", kind = "complete", quest = JOURNAL, text = "Complete The Stolen Journal.",
    where = { mapID = DUN_MOROGH, map = "Dun Morogh", x = x or 30.5, y = y or 80.2 } }
end

local function fakeText()
  local t = { text = "" }
  function t:SetText(s)
    self.text = s or ""
  end
  return t
end

-- The arrow's rotation and texts for step with the player at (px, py).
local function arrowFor(step, px, py)
  local saved = { Arrow = ns.Arrow, player = _G.MockPlayer, accountDB = ns.accountDB }
  ns.accountDB = { settings = {} }
  _G.MockPlayer = { level = 5, class = "WARRIOR", race = "Dwarf", faction = "Alliance",
    mapID = DUN_MOROGH, bestMapID = DUN_MOROGH, facing = 0,
    mapPositions = { [DUN_MOROGH] = { px / 100, py / 100 } } }
  assert(loadfile(root .. "/UI/Arrow.lua"))()
  local A = ns.Arrow
  A.frame = { IsShown = function() return true end }
  A.tex = { alpha = 1, SetAlpha = function(self, a) self.alpha = a end,
    SetTexCoord = function() end, SetRotation = function(self, r) self.rot = r end }
  A.dist, A.obj = fakeText(), fakeText()
  A.useSheet = false
  A.step = step
  A.world = ns.Snapshot.fromTest({ level = 5, faction = "Alliance", mapID = DUN_MOROGH, x = px, y = py })
  local ok, err = pcall(A.tick, A)
  local out = { dist = A.dist.text, obj = A.obj.text, rot = A.tex.rot, aim = A.lastAim }
  ns.Arrow, _G.MockPlayer, ns.accountDB = saved.Arrow, saved.player, saved.accountDB
  if not ok then
    error(err, 0)
  end
  return out
end

-- Run fn with no caves known (the "before" behaviour).
local function withoutCaves(fn)
  local saved = ns.Caves
  ns.Caves = {}
  local ok, err = pcall(fn)
  ns.Caves = saved
  if not ok then
    error(err, 0)
  end
end

local function near(a, b)
  return a ~= nil and b ~= nil and math.abs(a - b) < 1e-6
end

H.describe("0.17.31 caves: aim at the entrance first", function()
  H.it("the Coldridge cave holds Grik'nir and not the valley outside", function()
    H.notNil(ns.Areas.caveAt(DUN_MOROGH, 30.5, 80.2), "Grik'nir")
    H.isNil(ns.Areas.caveAt(DUN_MOROGH, 25.0, 79.0), "outside the mouth")
    H.isNil(ns.Areas.caveAt(1429, 30.5, 80.2), "same coords on Elwynn")
  end)

  H.it("a target inside the cave gets the entrance note", function()
    local note = ns.Display.stepNote(journalStep()) or ""
    H.isTrue(note:find("in cave, entrance at 26.6, 79.6", 1, true) ~= nil, note)
  end)

  H.it("outside the cave the arrow aims at the entrance, not through the mountain", function()
    local cave = arrowFor(journalStep(), 25.0, 79.0)
    local mouth = { kind = "goto", text = "x", where = { mapID = DUN_MOROGH, x = 26.6, y = 79.6 } }
    local direct
    withoutCaves(function()
      direct = arrowFor(journalStep(), 25.0, 79.0)
    end)
    local toMouth = arrowFor(mouth, 25.0, 79.0)
    H.isTrue(near(cave.rot, toMouth.rot), "rot " .. tostring(cave.rot) .. " vs mouth " .. tostring(toMouth.rot))
    H.isFalse(near(cave.rot, direct.rot), "must differ from the straight line to Grik'nir")
    H.isTrue(cave.obj:find("Cave entrance", 1, true) ~= nil, "caption " .. cave.obj)
  end)

  H.it("at the entrance or inside, the arrow aims at the target again", function()
    for _, p in ipairs({ { 26.78, 79.78 }, { 29.0, 80.0 } }) do
      local cave = arrowFor(journalStep(), p[1], p[2])
      local direct
      withoutCaves(function()
        direct = arrowFor(journalStep(), p[1], p[2])
      end)
      H.isTrue(near(cave.rot, direct.rot), "at " .. p[1] .. ", " .. p[2])
      H.isFalse(cave.obj:find("Cave entrance", 1, true) ~= nil)
    end
  end)

  H.it("negative control: a target outside any cave is unchanged", function()
    local open = journalStep(24.0, 75.0)
    H.isNil(ns.Areas.caveFor(open))
    H.isNil(ns.Areas.caveEntranceStep(open, DUN_MOROGH, 20.0, 70.0))
    local note = ns.Display.stepNote(open) or ""
    H.isFalse(note:find("in cave", 1, true) ~= nil, note)
    local a = arrowFor(open, 20.0, 70.0)
    local b
    withoutCaves(function()
      b = arrowFor(open, 20.0, 70.0)
    end)
    H.isTrue(near(a.rot, b.rot))
  end)

  H.it("the planner's Stolen Journal step carries the note", function()
    local w = ns.Snapshot.fromTest({
      level = 5, class = "WARRIOR", race = "Dwarf", faction = "Alliance",
      mapID = DUN_MOROGH, zone = "Dun Morogh", x = 30.5, y = 80.0,
      onQuest = { [JOURNAL] = { complete = false, objectives = {
        { text = "Grik'nir's Journal: 0/1", type = "item", finished = false, numFulfilled = 0, numRequired = 1 },
      } } },
    })
    local g = ns.Registry.pickDefault(w)
    local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
    H.notNil(r.current)
    H.eq(r.current.quest, JOURNAL, tostring(r.current.text))
    local note = ns.Display.stepNote(r.current) or ""
    H.isTrue(note:find("in cave", 1, true) ~= nil, "note " .. note .. " where "
      .. tostring(r.current.where and r.current.where.x) .. ", " .. tostring(r.current.where and r.current.where.y))
  end)
end)
