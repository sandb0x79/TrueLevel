-- fix/vague-pointer. A player in Southshore (Hillsbrad 1424, 50.2, 58.7)
-- with Land Ho! (663) to accept from Lolo the Lookout, Arathi 1417 at
-- 31.8, 82.7 (Faldir's Cove). The arrow said only "1941 yd / Talk to Lolo
-- the Lookout": no zone, no route, pointing through cliffs. Now the arrow
-- names the place, a road hint says which road, and the cove is reached
-- through its tunnel (DB/Caves.lua, optional `boxes`).
local H = arg.harness
local ns = TrueLevel
local root = _G.TrueLevelRoot or "."

local HILLSBRAD, ARATHI, ALTERAC = 1424, 1417, 1416
local ROAD = "Take the road through Thoradin's Wall"

local function fakeText()
  local t = { text = "" }
  function t:SetText(s)
    self.text = s or ""
  end
  return t
end

local function landHo(mapID, map, x, y)
  return { id = "vague-663-a", kind = "accept", quest = 663, title = "Land Ho!",
    text = "Accept Land Ho! from Lolo the Lookout.",
    where = { mapID = mapID or ARATHI, map = map or "Arathi Highlands", x = x or 31.8, y = y or 82.7,
      npc = "Lolo the Lookout" } }
end

-- The arrow's texts for the player on `map` at (px, py). opts.settings are
-- extra settings, opts.travel an advice run through Travel.arrowStep.
local function arrowFor(step, map, px, py, opts)
  opts = opts or {}
  local saved = { Arrow = ns.Arrow, player = _G.MockPlayer, accountDB = ns.accountDB }
  ns.accountDB = { settings = opts.settings or {} }
  _G.MockPlayer = { level = 31, class = "WARRIOR", race = "Human", faction = "Alliance",
    mapID = map, bestMapID = map, facing = 0, mapPositions = { [map] = { px / 100, py / 100 } } }
  assert(loadfile(root .. "/UI/Arrow.lua"))()
  local A = ns.Arrow
  A.frame = { IsShown = function() return true end }
  A.tex = { alpha = 1, SetAlpha = function(self, a) self.alpha = a end,
    SetTexCoord = function() end, SetRotation = function(self, r) self.rot = r end }
  A.dist, A.obj, A.road = fakeText(), fakeText(), fakeText()
  A.useSheet = false
  local w = ns.Snapshot.fromTest({ level = 31, faction = "Alliance", mapID = map, x = px, y = py })
  w.onTaxi = opts.onTaxi
  A.step, A.world = step, w
  if opts.travel then
    A.step = ns.Travel.arrowStep({ current = step, travel = opts.travel }, w)
  end
  local ok, err = pcall(A.tick, A)
  local out = { dist = A.dist.text, obj = A.obj.text, road = A.road.text }
  ns.Arrow, _G.MockPlayer, ns.accountDB = saved.Arrow, saved.player, saved.accountDB
  if not ok then
    error(err, 0)
  end
  return out
end

local function windowFor(step, map, px, py, travel)
  local w = ns.Snapshot.fromTest({ level = 31, faction = "Alliance", mapID = map, x = px, y = py })
  local rows = ns.Display.windowModel({ current = step, travel = travel }, w,
    { live = { mapID = map, x = px, y = py } })
  local byKey = {}
  for _, r in ipairs(rows) do
    byKey[r.key] = r.text
  end
  return byKey
end

local function has(s, needle)
  return s ~= nil and s:find(needle, 1, true) ~= nil
end

H.describe("fix/vague-pointer: the arrow names the place", function()
  H.it("arrowPlace names another zone, not the same zone or a subzone of it", function()
    local step = landHo(ARATHI, "Arathi Highlands", 21.0, 75.0)
    H.eq(ns.Display.arrowPlace(step, HILLSBRAD), "Arathi Highlands 21.0, 75.0")
    H.isNil(ns.Display.arrowPlace(step, ARATHI), "same zone")
    H.isNil(ns.Display.arrowPlace(step, nil), "no player map")
    H.isNil(ns.Display.arrowPlace({ where = { mapID = ARATHI } }, HILLSBRAD), "no coords")
  end)

  H.it("outside: yards, then the place; the caption and the road line", function()
    local a = arrowFor(landHo(), HILLSBRAD, 50.2, 58.7)
    H.isTrue(a.dist:match("^%d+ yd  ·  Arathi Highlands 21%.0, 75%.0$") ~= nil, a.dist)
    H.eq(a.obj, "Tunnel to Faldir's Cove: Talk to Lolo the Lookout")
    H.eq(a.road, ROAD)
  end)

  H.it("in the tunnel the arrow aims at Lolo again, with no place and no road", function()
    local a = arrowFor(landHo(), ARATHI, 21.5, 77.5)
    H.isFalse(has(a.dist, "Arathi"), a.dist)
    H.isFalse(has(a.dist, "·"), a.dist)
    H.eq(a.obj, "Talk to Lolo the Lookout")
    H.eq(a.road, "")
  end)

  H.it("in the cove the same", function()
    local a = arrowFor(landHo(), ARATHI, 30.0, 85.0)
    H.eq(a.obj, "Talk to Lolo the Lookout")
    H.eq(a.road, "")
    H.isFalse(has(a.dist, "Arathi"), a.dist)
  end)

  H.it("a same-zone target shows no place and no road", function()
    local step = landHo(HILLSBRAD, "Hillsbrad Foothills", 60.0, 60.0)
    local a = arrowFor(step, HILLSBRAD, 50.2, 58.7)
    H.isFalse(has(a.dist, "·"), a.dist)
    H.isFalse(has(a.dist, "Hillsbrad"), a.dist)
    H.eq(a.road, "")
  end)

  H.it("travel advice on the step: no road hint", function()
    local a = arrowFor(landHo(), HILLSBRAD, 50.2, 58.7,
      { travel = { kind = "hearthwait", text = "Hearth ready in 60s" } })
    H.eq(a.road, "")
    H.isTrue(has(a.obj, "Hearth ready in 60s"), a.obj)
  end)

  H.it("in flight: no road hint", function()
    H.eq(arrowFor(landHo(), HILLSBRAD, 50.2, 58.7, { onTaxi = true }).road, "")
  end)

  H.it("the caption setting off hides the road line", function()
    local a = arrowFor(landHo(), HILLSBRAD, 50.2, 58.7, { settings = { showArrowObjective = false } })
    H.eq(a.road, "")
    H.eq(a.obj, "")
    H.isTrue(has(a.dist, "Arathi Highlands 21.0, 75.0"), a.dist)
  end)

  H.it("the road hint runs both ways, from a subzone map, Alterac too", function()
    H.eq(ns.Travel.roadHint(ARATHI, HILLSBRAD), ROAD)
    H.eq(ns.Travel.roadHint(HILLSBRAD, ARATHI), ROAD)
    H.eq(ns.Travel.roadHint(ALTERAC, ARATHI), ROAD)
    H.isNil(ns.Travel.roadHint(HILLSBRAD, ALTERAC))
    H.isNil(ns.Travel.roadHint(ARATHI, ARATHI))
    H.isNil(ns.Travel.roadHint(HILLSBRAD, 1429))
    H.isNil(ns.Travel.roadHint(nil, ARATHI))
  end)
end)

H.describe("fix/vague-pointer: the window travel row", function()
  H.it("outside: the road hint in the travel row", function()
    H.eq(windowFor(landHo(), HILLSBRAD, 50.2, 58.7).travel, ROAD)
  end)

  H.it("in the target zone: gone", function()
    H.isNil(windowFor(landHo(), ARATHI, 21.5, 77.5).travel)
  end)

  H.it("taxi advice wins over the road hint", function()
    local adv = { kind = "taxi", text = "Fly to Refuge Pointe", caption = "Walk to flight master Southshore > Fly to Refuge Pointe" }
    local row = windowFor(landHo(), HILLSBRAD, 50.2, 58.7, adv).travel
    H.eq(row, adv.caption)
  end)
end)

H.describe("fix/vague-pointer: Faldir's Cove caves", function()
  H.it("the note and the cove and tunnel boxes", function()
    local note = ns.Display.stepNote(landHo()) or ""
    H.isTrue(has(note, "reach Faldir's Cove by the tunnel south of Stromgarde Keep, entrance at 21.0, 75.0"), note)
    H.isFalse(has(note, "in cave"), note)
    H.notNil(ns.Areas.caveAt(ARATHI, 21.5, 77.5), "tunnel")
    H.notNil(ns.Areas.caveAt(ARATHI, 25.0, 90.0), "cove")
    H.isNil(ns.Areas.caveAt(ARATHI, 21.5, 72.6), "the plateau buzzard")
    H.isNil(ns.Areas.caveAt(ARATHI, 21.0, 70.0), "plateau")
  end)

  H.it("every 1417 spawn in the cove box is a cave target, the plateau is not", function()
    local QD = ns._QD
    local inCove, plateau = 0, 0
    for _, tbl in ipairs({ QD.N, QD.O }) do
      for _, row in pairs(tbl) do
        local maps = type(row) == "table" and type(row[2]) == "table" and row[2] or {}
        for _, m in ipairs(maps) do
          if m[1] == ARATHI then
            for _, p in ipairs(m[2]) do
              local inBox = p[1] >= 16 and p[1] <= 37 and p[2] >= 79.5 and p[2] <= 99
              if inBox then
                inCove = inCove + 1
                H.notNil(ns.Areas.caveAt(ARATHI, p[1], p[2]), "cove spawn " .. p[1] .. ", " .. p[2])
              elseif p[2] < 75 then
                plateau = plateau + 1
                H.isNil(ns.Areas.caveAt(ARATHI, p[1], p[2]), "plateau spawn " .. p[1] .. ", " .. p[2])
              end
            end
          end
        end
      end
    end
    H.isTrue(inCove > 10 and plateau > 10, inCove .. " cove, " .. plateau .. " plateau")
  end)

  H.it("walking the tunnel never flips the arrow back to the entrance", function()
    local step = landHo()
    H.notNil(ns.Areas.caveEntranceStep(step, HILLSBRAD, 50.2, 58.7))
    for _, p in ipairs({ { 21.0, 75.0 }, { 21.2, 75.6 }, { 21.5, 77.5 }, { 22.0, 80.0 }, { 25.0, 85.0 } }) do
      H.isNil(ns.Areas.caveEntranceStep(step, ARATHI, p[1], p[2]), p[1] .. ", " .. p[2])
    end
  end)

  H.it("the Coldridge texts are unchanged", function()
    local step = { kind = "complete", quest = 218, text = "x",
      where = { mapID = 1426, map = "Dun Morogh", x = 30.5, y = 80.2 } }
    H.isTrue(has(ns.Display.stepNote(step) or "", "in cave, entrance at 26.6, 79.6"))
  end)

  H.it("the guide's goto step arrives in the cove and its text agrees", function()
    local guide = ns.Registry.get("alliance-30-45")
    local found
    for _, s in ipairs(guide.steps) do
      if s.id == "a30-goto-faldir" then
        found = s
      end
    end
    H.notNil(found, "a30-goto-faldir")
    H.isTrue(has(found.text, "south of Stromgarde Keep"), found.text)
    H.isFalse(has(found.text, "west of Stromgarde"), found.text)
    local function at(x, y)
      return ns.Engine.stepSatisfied(found,
        ns.Snapshot.fromTest({ level = 31, faction = "Alliance", mapID = ARATHI, x = x, y = y }),
        ns.Progress.newEmpty(), guide)
    end
    H.isTrue(at(31.0, 82.0), "arrives in the cove")
    H.isFalse(at(21.5, 77.5), "not yet in the tunnel")
  end)
end)
