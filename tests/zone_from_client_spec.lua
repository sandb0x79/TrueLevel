-- 0.17.48: the zone shown for a DB point is the one the client names.
-- Map rectangles overlap, and the smallest one that holds a point labelled
-- Q79008's turn-in at the Barrens remains (O 415106, Barrens 46.3,73.9)
-- "Dustwallow Marsh 20.8,38.5". QuestDB.remapPoint now asks the client
-- through Compat.zoneAtMapPos when two or more rectangles hold a point.
-- The stub below answers from a small table of known points, the way the
-- Forever client answered GetMapInfoAtPosition in game; any other point
-- gets nil, so the smallest rectangle still decides there.
local H = arg.harness
local ns = TrueLevel
local QD = ns.QuestDB

local DUROTAR, BARRENS, DUSTWALLOW, WESTFALL, STORMWIND = 1411, 1413, 1445, 1436, 1453
local ALLIANCE_NOTE = 79008

-- Stored (map, x, y) -> the zone the client names there.
local ANSWERS = {
  { BARRENS, 46.3, 73.9, BARRENS },     -- Burned-Out Remains (O 415106)
  { BARRENS, 67.6, 33.3, DUROTAR },     -- Frang, Valley of Trials, filed on the Barrens
  { STORMWIND, 50.3, 45.4, STORMWIND }, -- Stormwind City, checked in game
}

local calls = {}
local function count(name)
  calls[name] = (calls[name] or 0) + 1
end

local function pctToWorld(ui, x, y)
  local b = ns._QD.B[ui]
  if not b then
    return nil
  end
  return b[1], b[4] + (b[5] - b[4]) * y / 100, b[2] + (b[3] - b[2]) * x / 100
end

-- The continent "map position" carries the world yards through, so the
-- last call can match them against ANSWERS without continent bounds.
local stub = {
  GetWorldPosFromMapPos = function(mapID, pos)
    count("GetWorldPosFromMapPos")
    local b = ns._QD.B[mapID]
    if not b then
      return nil, nil
    end
    return b[1], { x = b[4] + (b[5] - b[4]) * pos.y, y = b[2] + (b[3] - b[2]) * pos.x }
  end,
  GetMapPosFromWorldPos = function(cont, world, contMap)
    count("GetMapPosFromWorldPos")
    return contMap, { x = world.x, y = world.y }
  end,
  GetMapInfoAtPosition = function(contMap, wx, wy)
    count("GetMapInfoAtPosition")
    for _, a in ipairs(ANSWERS) do
      local _, ax, ay = pctToWorld(a[1], a[2], a[3])
      if math.abs(ax - wx) < 1 and math.abs(ay - wy) < 1 then
        return { mapID = a[4], name = "Zone" .. a[4], parentMapID = contMap }
      end
    end
    return nil
  end,
}

local saved
local function install()
  calls = {}
  saved = {}
  for k, f in pairs(stub) do
    saved[k] = C_Map[k] or false
    C_Map[k] = f
  end
  QD.resetZoneLabels()
end

local function restore()
  for k, f in pairs(saved) do
    C_Map[k] = f or nil
  end
  QD.resetZoneLabels()
end

local function near(ax, ay, bx, by, tol)
  return ax and bx and math.abs(ax - bx) <= tol and math.abs(ay - by) <= tol
end

local function asks()
  return calls.GetMapInfoAtPosition or 0
end

H.describe("0.17.48 zone labels from the client", function()
  H.it("Q79008's turn-in reads the Barrens near 46.3,73.9", function()
    install()
    local step = QD.makeStep("turnin", ALLIANCE_NOTE, ns.Snapshot.fromTest({
      level = 18, mapID = WESTFALL, x = 37, y = 50, faction = "Alliance", race = "Human", class = "WARRIOR",
    }))
    local w = step and step.where
    restore()
    H.notNil(w, "turn-in point")
    H.eq(w.mapID, BARRENS, "turn-in map")
    H.isTrue(near(w.x, w.y, 46.3, 73.9, 0.3), string.format("Barrens point %s,%s", tostring(w.x), tostring(w.y)))
  end)

  H.it("a Stormwind point stays on Stormwind City", function()
    install()
    local ui, x, y = QD.remapPoint(STORMWIND, 50.3, 45.4)
    restore()
    H.eq(ui, STORMWIND)
    H.isTrue(near(x, y, 50.3, 45.4, 0.15), string.format("%s,%s", tostring(x), tostring(y)))
  end)

  H.it("a Valley of Trials NPC filed on the Barrens reads Durotar", function()
    install()
    local ui, x, y = QD.remapPoint(BARRENS, 67.6, 33.3)
    restore()
    H.eq(ui, DUROTAR)
    H.isTrue(near(x, y, 42.8, 69.4, 0.3), string.format("%s,%s", tostring(x), tostring(y)))
  end)

  H.it("the quest's own map still wins when it holds the point", function()
    install()
    -- The client names the Barrens here, but a Dustwallow quest keeps it.
    local ui = QD.remapPoint(BARRENS, 46.3, 73.9, DUSTWALLOW)
    local before = asks()
    restore()
    H.eq(ui, DUSTWALLOW)
    H.eq(before, 0, "no client ask when preferMap holds the point")
  end)

  H.it("with the API absent the smallest rectangle decides, as before", function()
    QD.resetZoneLabels()
    local n = QD.clientZoneAsks
    local ui, x, y = QD.remapPoint(BARRENS, 46.3, 73.9)
    H.eq(ui, DUSTWALLOW)
    H.isTrue(near(x, y, 20.8, 38.5, 0.15), string.format("%s,%s", tostring(x), tostring(y)))
    H.eq(QD.clientZoneAsks, n, "no ask without the API")
  end)

  H.it("an unanswered point falls back to the smallest rectangle", function()
    install()
    local ui = QD.remapPoint(BARRENS, 46.0, 74.5)
    local n = asks()
    restore()
    H.eq(ui, DUSTWALLOW)
    H.eq(n, 1, "asked once")
  end)

  H.it("a cached answer issues no second client call", function()
    install()
    QD.remapPoint(BARRENS, 46.3, 73.9)
    local first = asks()
    -- Another preferMap misses the remap memo; the zone answer is reused.
    local ui = QD.remapPoint(BARRENS, 46.3, 73.9, WESTFALL)
    local second = asks()
    local world = calls.GetWorldPosFromMapPos or 0
    restore()
    H.eq(first, 1, "first read asks once")
    H.eq(second, 1, "second read reuses the answer")
    H.eq(world, 1, "one world conversion in all")
    H.eq(ui, BARRENS)
  end)

  H.it("a compared point the client puts in the player's zone can win", function()
    -- The remains get a second, earlier spawn in the central Barrens. A
    -- player beside the remains must be sent to them, which needs their
    -- "Dustwallow" rectangle label corrected before the same-zone compare.
    install()
    local O = ns._QD.O
    local row = O[415106]
    O[415106] = { row[1], { { BARRENS, { { 52.0, 30.0 } } }, { BARRENS, { { 46.3, 73.9 } } } } }
    local step = QD.makeStep("turnin", ALLIANCE_NOTE, ns.Snapshot.fromTest({
      level = 18, mapID = BARRENS, x = 46.5, y = 73.5, faction = "Alliance", race = "Human", class = "WARRIOR",
    }))
    O[415106] = row
    restore()
    local w = step and step.where
    H.notNil(w, "turn-in point")
    H.eq(w.mapID, BARRENS)
    H.isTrue(near(w.x, w.y, 46.3, 73.9, 0.3), string.format("nearest point %s,%s", tostring(w.x), tostring(w.y)))
  end)

  H.it("the whole-DB starter index asks the client nothing", function()
    install()
    local ids = QD.questsStartingOn(BARRENS)
    local n = asks()
    restore()
    H.isTrue(ids and #ids > 0, "Barrens starters indexed")
    H.eq(n, 0, "no ask while indexing")
  end)

  H.it("a point one rectangle holds issues no client call", function()
    install()
    local ui = QD.remapPoint(WESTFALL, 50, 50)
    local n = asks()
    restore()
    H.eq(ui, WESTFALL)
    H.eq(n, 0, "no ask")
  end)
end)
