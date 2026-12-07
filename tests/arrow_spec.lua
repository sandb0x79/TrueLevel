local H = arg.harness
local ns = TrueLevel

H.describe("arrow heading and world yards", function()
  H.it("map heading is 0 due north and +pi/2 due east", function()
    local north = ns.Util.mapHeading(50, 50, 50, 40)
    local east = ns.Util.mapHeading(50, 50, 60, 50)
    H.isTrue(math.abs(north) < 0.01, "north heading " .. tostring(north))
    H.isTrue(math.abs(east - math.pi / 2) < 0.01, "east heading " .. tostring(east))
  end)

  H.it("world heading matches GetPlayerFacing (0 north, CCW) for y-north coords", function()
    local north = ns.Util.worldHeading(0, 0, 0, 10)
    local east = ns.Util.worldHeading(0, 0, 10, 0)
    H.isTrue(math.abs(north) < 0.01, "world north " .. tostring(north))
    H.isTrue(math.abs(east - math.pi / 2) < 0.01, "world east " .. tostring(east))
  end)

  H.it("uses GetWorldPosFromMapPos so 1.5 map-% in Dustwallow is not 9 yards", function()
    local yards = ns.Compat.worldDistance(1445, 66.7, 47.2, 1445, 68.2, 48.6)
    H.notNil(yards)
    H.isTrue(yards > 40 and yards < 200, "got " .. tostring(yards))
    H.neq(ns.Display.formatYards(yards), "9 yd")
  end)

  H.it("falls back to GetMapWorldSize when world-pos is missing", function()
    local saved = C_Map.GetWorldPosFromMapPos
    C_Map.GetWorldPosFromMapPos = nil
    local yards = ns.Compat.worldDistance(1445, 66.7, 47.2, 1445, 68.2, 48.6)
    C_Map.GetWorldPosFromMapPos = saved
    H.notNil(yards)
    H.isTrue(yards > 40, "map world size should still beat the 4.5 guess, got " .. tostring(yards))
  end)

  H.it("playerXYForStep prefers the target's uiMapID over a Theramore sub-map", function()
    _G.MockPlayer = {
      level = 34,
      class = "ROGUE",
      race = "Human",
      faction = "Alliance",
      bestMapID = 5000,
      mapID = 5000,
      x = 0.5,
      y = 0.5,
      facing = 0,
      mapPositions = {
        [1445] = { 0.667, 0.472 },
        [5000] = { 0.5, 0.5 },
      },
    }
    local mapID, x, y = ns.Compat.playerXYForStep(1445)
    H.eq(mapID, 1445)
    H.isTrue(math.abs(x - 0.667) < 0.001, "x=" .. tostring(x))
    H.isTrue(math.abs(y - 0.472) < 0.001, "y=" .. tostring(y))
  end)

  H.it("world-pos still aims when the player is on the child map and the step is 1445", function()
    local px, py = 0.5, 0.5
    local tx, ty = 68.2, 48.6
    local _, wx1, wy1 = ns.Compat.worldPosFromMap(5000, px, py)
    local _, wx2, wy2 = ns.Compat.worldPosFromMap(1445, tx, ty)
    H.notNil(wx1)
    H.notNil(wx2)
    local yards = ns.Compat.worldDistance(5000, px, py, 1445, tx, ty)
    H.notNil(yards)
    H.isTrue(yards > 20, "sub-map to Vimes should not collapse to ~9 yd, got " .. tostring(yards))
    local rot = ns.Util.arrowRotationWorld(wx1, wy1, wx2, wy2, 0)
    H.notNil(rot)
    H.isTrue(rot < 0, "SE of a north-facing player on the sub-map still turns right, got " .. tostring(rot))
  end)

  H.it("same-point world distance is zero", function()
    local d = ns.Compat.worldDistance(1445, 66.4, 45.2, 1445, 66.4, 45.2)
    H.notNil(d)
    H.isTrue(d < 0.5, "got " .. tostring(d))
  end)
end)
