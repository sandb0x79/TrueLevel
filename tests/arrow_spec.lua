local H = arg.harness
local ns = TrueLevel

local function close(a, b, eps, msg)
  eps = eps or 0.01
  H.isTrue(a ~= nil, (msg or "value") .. " was nil")
  local d = ns.Util.normalizeAngle(a - b)
  H.isTrue(math.abs(d) < eps, (msg or "angle") .. " got " .. tostring(a) .. " want " .. tostring(b))
end

H.describe("arrow heading and world yards", function()
  H.it("world bearing is atan2(dWest, dNorth): 0 north, +pi/2 west, -pi/2 east", function()
    close(ns.Util.worldBearing(0, 0, 10, 0), 0, 0.01, "north")
    close(ns.Util.worldBearing(0, 0, 0, 10), math.pi / 2, 0.01, "west")
    close(ns.Util.worldBearing(0, 0, 0, -10), -math.pi / 2, 0.01, "east")
    close(ns.Util.worldBearing(0, 0, -10, 0), math.pi, 0.02, "south")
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
    local aim = ns.Util.arrowAim(5000, px, py, 1445, tx, ty, 0)
    H.eq(aim.used, "world")
    H.notNil(aim.wx1)
    H.notNil(aim.wx2)
    local yards = ns.Compat.worldDistance(5000, px, py, 1445, tx, ty)
    H.notNil(yards)
    H.isTrue(yards > 20, "sub-map to Vimes should not collapse to ~9 yd, got " .. tostring(yards))
    H.notNil(aim.rotation)
    H.isTrue(aim.rotation < 0, "SE of a north-facing player on the sub-map still turns right, got " .. tostring(aim.rotation))
  end)

  H.it("same-point world distance is zero", function()
    local d = ns.Compat.worldDistance(1445, 66.4, 45.2, 1445, 66.4, 45.2)
    H.notNil(d)
    H.isTrue(d < 0.5, "got " .. tostring(d))
  end)
end)

H.describe("arrow compass: bearing - facing, world X north Y west", function()
  -- Player at origin. +X = north, +Y = west. Facing 0 = north.
  local function rot(dN, dW, facing)
    return ns.Util.arrowRotationWorld(0, 0, dN, dW, facing)
  end

  H.it("eight compass targets while facing north", function()
    close(rot(10, 0, 0), 0, 0.01, "N")
    close(rot(10, 10, 0), math.pi / 4, 0.01, "NW")
    close(rot(0, 10, 0), math.pi / 2, 0.01, "W")
    close(rot(-10, 10, 0), 3 * math.pi / 4, 0.01, "SW")
    close(rot(-10, 0, 0), math.pi, 0.02, "S")
    close(rot(-10, -10, 0), -3 * math.pi / 4, 0.01, "SE")
    close(rot(0, -10, 0), -math.pi / 2, 0.01, "E")
    close(rot(10, -10, 0), -math.pi / 4, 0.01, "NE")
  end)

  H.it("facing north, target west: +pi/2 (arrow points left)", function()
    close(rot(0, 10, 0), math.pi / 2, 0.01, "west")
  end)

  H.it("facing north, target east: -pi/2 (arrow points right)", function()
    close(rot(0, -10, 0), -math.pi / 2, 0.01, "east")
  end)

  H.it("facing east (3pi/2), target north: arrow points left", function()
    local r = rot(10, 0, 3 * math.pi / 2)
    close(r, math.pi / 2, 0.01, "east-facing looking north")
  end)

  H.it("GetPlayerFacing nil does not invent a rotation", function()
    H.isNil(ns.Util.arrowRotationWorld(0, 0, 10, 0, nil))
    local aim = ns.Util.arrowAim(1445, 66.39, 46.03, 1445, 66.3, 45.5, nil)
    H.isNil(aim.rotation)
    H.notNil(aim.bearing)
  end)

  H.it("TGA art offset is 0 (frame 0 already points forward)", function()
    H.eq(ns.Util.ARROW_ART_OFFSET, 0)
  end)
end)

H.describe("0.7.7 sprite-sheet angle-to-frame mapping", function()
  H.it("maps 0, pi/2, pi, -pi/2 and wraparound onto 64 frames", function()
    local F = ns.Util.arrowFrame
    H.eq(ns.Util.ARROW_FRAMES, 64)
    H.eq(ns.Util.ARROW_COLS, 8)
    H.eq(ns.Util.ARROW_ROWS, 8)
    H.eq(F(0), 0)
    H.eq(F(math.pi / 2), 16)
    H.eq(F(math.pi), 32)
    H.eq(F(-math.pi / 2), 48)
    H.eq(F(-math.pi), 32)
    H.eq(F(math.pi * 2), 0)
    H.eq(F(-math.pi * 2), 0)
    H.eq(F(3 * math.pi / 2), 48)
    -- Heading math is unchanged: west is +pi/2 → frame 16, east is -pi/2 → 48.
    H.eq(F(ns.Util.arrowRotationWorld(0, 0, 0, 10, 0)), 16)
    H.eq(F(ns.Util.arrowRotationWorld(0, 0, 0, -10, 0)), 48)
    H.eq(F(ns.Util.arrowRotationWorld(0, 0, 10, 0, 0)), 0)
    -- Wraparound: one frame before 0 is the last cell, not a negative index.
    H.eq(F(-math.pi / 32), 63)
    H.eq(F(math.pi * 2 - math.pi / 32), 63)
    H.eq(F(-1e-6), 0)
  end)

  H.it("SetTexCoord cells cover the 8x8 grid without SetRotation", function()
    local u0, u1, v0, v1 = ns.Util.arrowTexCoord(0)
    H.eq(u0, 0)
    H.eq(v0, 0)
    H.eq(u1, 1 / 8)
    H.eq(v1, 1 / 8)
    local a, b, c, d = ns.Util.arrowTexCoord(8)
    H.eq(a, 0)
    H.eq(c, 1 / 8)
    H.eq(b, 1 / 8)
    H.eq(d, 2 / 8)
    local e, f, g, h = ns.Util.arrowTexCoord(63)
    H.eq(e, 7 / 8)
    H.eq(g, 7 / 8)
    H.eq(f, 1)
    H.eq(h, 1)
  end)

  -- 0.16.8: the arrival sheet ArrowDown.tga uses the same 8x8 grid,
  -- size and transparent margins as the ground arrow.
  for _, sheet in ipairs({ "Arrow3D", "ArrowDown" }) do
    H.it(sheet .. ".tga: each sheet cell has a fully transparent 10% margin and transparent corners", function()
      local root = TrueLevelRoot or "."
      local path = root .. "/Textures/" .. sheet .. ".tga"
      local f = assert(io.open(path, "rb"))
      local hdr = f:read(18)
      local pixels = f:read("*a")
      f:close()
      H.notNil(hdr)
      H.eq(#hdr, 18)
      local w = hdr:byte(13) + hdr:byte(14) * 256
      local h = hdr:byte(15) + hdr:byte(16) * 256
      local bpp = hdr:byte(17)
      H.eq(w, 1024)
      H.eq(h, 1024)
      H.eq(bpp, 32)
      H.eq(#pixels, w * h * 4)
      local cols = ns.Util.ARROW_COLS
      local n = ns.Util.ARROW_FRAMES
      local cell = w / cols
      H.eq(cell, 128)
      local margin = math.ceil(cell * 0.10)
      -- TGA is bottom-left origin, BGRA. Visual (0,0) is top-left.
      local function alpha(vx, vy)
        local row = (h - 1 - vy)
        local i = row * w + vx
        return pixels:byte(i * 4 + 4)
      end
      for frame = 0, n - 1 do
        local col = frame % cols
        local row = math.floor(frame / cols)
        local x0 = col * cell
        local y0 = row * cell
        local hit
        if alpha(x0, y0) ~= 0 then
          hit = "top-left corner"
        elseif alpha(x0 + cell - 1, y0) ~= 0 then
          hit = "top-right corner"
        elseif alpha(x0, y0 + cell - 1) ~= 0 then
          hit = "bottom-left corner"
        elseif alpha(x0 + cell - 1, y0 + cell - 1) ~= 0 then
          hit = "bottom-right corner"
        else
          for d = 0, margin - 1 do
            for k = 0, cell - 1 do
              if alpha(x0 + k, y0 + d) ~= 0 then
                hit = "top margin y=" .. d
                break
              elseif alpha(x0 + k, y0 + cell - 1 - d) ~= 0 then
                hit = "bottom margin y=" .. d
                break
              elseif alpha(x0 + d, y0 + k) ~= 0 then
                hit = "left margin x=" .. d
                break
              elseif alpha(x0 + cell - 1 - d, y0 + k) ~= 0 then
                hit = "right margin x=" .. d
                break
              end
            end
            if hit then
              break
            end
          end
        end
        H.isTrue(hit == nil, "frame " .. frame .. " opaque in " .. tostring(hit))
        local cx = x0 + math.floor(cell / 2)
        local cy = y0 + math.floor(cell / 2)
        H.isTrue(alpha(cx, cy) > 0, "frame " .. frame .. " center should be opaque")
      end
    end)
  end
end)

H.describe("arrow screenshot: Theramore 66.39, 46.03 to Morgan Stern 66.3, 45.5", function()
  H.it("is almost due north, slightly west, not a 90-degree left", function()
    local aim = ns.Util.arrowAim(1445, 66.39, 46.03, 1445, 66.3, 45.5, 0)
    H.eq(aim.used, "world")
    H.notNil(aim.dNorth)
    H.notNil(aim.dWest)
    H.isTrue(aim.dNorth > 0, "Stern is north of the player, dNorth=" .. tostring(aim.dNorth))
    H.isTrue(aim.dWest > 0, "Stern is slightly west, dWest=" .. tostring(aim.dWest))
    H.isTrue(aim.dNorth > aim.dWest * 2, "north component should dominate, dN=" .. tostring(aim.dNorth) .. " dW=" .. tostring(aim.dWest))
    -- Facing north: rotation equals bearing, a small CCW (left) angle, nowhere near pi/2.
    H.notNil(aim.rotation)
    close(aim.rotation, aim.bearing, 0.001, "facing 0")
    H.isTrue(aim.rotation > 0, "slight left of north, got " .. tostring(aim.rotation))
    H.isTrue(math.abs(aim.rotation) < math.pi / 8, "must not be a 90-degree left, got " .. tostring(aim.rotation))
    H.isTrue(math.abs(math.abs(aim.rotation) - math.pi / 2) > 0.5, "must not sit on ±pi/2, got " .. tostring(aim.rotation))
  end)

  H.it("does not use square map-% when the zone's yard axes differ", function()
    local saved = C_Map.GetWorldPosFromMapPos
    local savedSize = C_Map.GetMapWorldSize
    -- 1% east-west is 100 yd, 1% north-south is 10 yd. A 1% west / 10% north
    -- map-% step is 45 degrees in yards, but almost due north in percents.
    C_Map.GetMapWorldSize = function()
      return 10000, 1000
    end
    C_Map.GetWorldPosFromMapPos = function(_, pos)
      local fx, fy = pos.x, pos.y
      if pos.GetXY then
        fx, fy = pos:GetXY()
      end
      return 1, { x = (1 - fy) * 1000, y = (1 - fx) * 10000 }
    end
    local aim = ns.Util.arrowAim(1445, 50, 50, 1445, 49, 40, 0)
    C_Map.GetWorldPosFromMapPos = saved
    C_Map.GetMapWorldSize = savedSize
    close(aim.rotation, math.pi / 4, 0.05, "anisotropic world heading")
    local isotropic = ns.Util.mapHeading(50, 50, 49, 40)
    H.isTrue(math.abs(isotropic) < 0.2, "square map-% would look almost north, got " .. tostring(isotropic))
    H.isTrue(math.abs(aim.rotation - isotropic) > 0.4, "world heading must disagree with square map-%")
  end)
end)
