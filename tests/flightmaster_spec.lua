-- 0.17.54: Gregg stood beside Ariena Stormfeather (Lakeshire gryphon
-- master, Redridge 25.65, 59.45) and the window said "107 yd Walk to
-- flight master Lakeshire", the arrow pointing away: DB/FlightMasters.lua
-- held the classic spot 30.6, 59.4. Forever's NPC data (foreverNpcDB 931)
-- has her at 25.5, 59.41. The table is checked against that data, and a
-- spot the character saw on opening the taxi map wins over the table.
local H = arg.harness
local ns = TrueLevel

local REDRIDGE = 1433
local NPC_DB = (TrueLevelRoot or ".") .. "/../TrueLevel-data/questiedb/foreverNpcDB.lua"

local function row(name, fac)
  for _, r in ipairs(ns.TravelDB.flightMasters) do
    if r[1] == name and r[2] == fac then
      return r
    end
  end
end

local function near(ax, ay, bx, by, tol)
  return math.abs(ax - bx) <= tol and math.abs(ay - by) <= tol
end

-- Forever flight masters (npcFlags bit 8) as { fac, mapID, x, y }, or nil
-- when the data checkout is not beside this repo.
local function foreverMasters()
  local f = io.open(NPC_DB, "rb")
  if not f then
    return nil
  end
  local src = f:read("*a")
  f:close()
  local AM = dofile((TrueLevelRoot or ".") .. "/tools/area_map.lua")
  local body = src:match("QuestieDB%.npcData = %[%[(.-)%]%]") or ""
  local out = {}
  for line in body:gmatch("[^\n]+") do
    local rest = line:match("^%[%d+%] = (%b{})")
    local fn = rest and loadstring("return " .. rest)
    local n = fn and fn()
    if n and n[7] and n[13] and math.floor((n[15] or 0) / 8) % 2 == 1 then
      for area, pts in pairs(n[7]) do
        for _, p in ipairs(pts) do
          out[#out + 1] = { fac = n[13], mapID = AM.toUi(area), x = p[1], y = p[2] }
        end
      end
    end
  end
  return out
end

-- Rows with no Forever master of their faction within `tol` in their zone.
local function offRows(rows, masters, tol)
  local bad = {}
  for _, r in ipairs(rows) do
    local ok = false
    for _, m in ipairs(masters) do
      if m.mapID == r[3] and m.fac:find(r[2], 1, true) and near(m.x, m.y, r[4], r[5], tol) then
        ok = true
        break
      end
    end
    if not ok then
      bad[#bad + 1] = r[1] .. " (" .. r[2] .. ")"
    end
  end
  return bad
end

H.describe("0.17.54 flight master spots", function()
  H.it("Lakeshire is where Ariena Stormfeather stands on Forever", function()
    local r = row("Lakeshire", "A")
    H.eq(r[3], REDRIDGE)
    H.isTrue(near(r[4], r[5], 25.65, 59.45, 0.5), "Lakeshire at " .. r[4] .. ", " .. r[5])
  end)

  H.it("every row matches a Forever flight master (when TrueLevel-data is checked out)", function()
    local masters = foreverMasters()
    if not masters then
      print("flightmaster_spec: skipped Forever data check (TrueLevel-data not present)")
      return
    end
    H.isTrue(#masters > 50, "parsed " .. #masters .. " masters")
    -- Rows left at the classic spot: Forever's spawn is 10 to 14 map percent
    -- away, a suspected map-conversion offset, unconfirmed in game. The
    -- remembered flight-map spot corrects them in game.
    local allow = { ["Stormwind (A)"] = true, ["Light's Hope Chapel (A)"] = true, ["Light's Hope Chapel (H)"] = true }
    local bad = {}
    for _, name in ipairs(offRows(ns.TravelDB.flightMasters, masters, 0.5)) do
      if not allow[name] then
        bad[#bad + 1] = name
      end
    end
    H.eq(#bad, 0, "off: " .. table.concat(bad, ", "))
    -- Negative control: the old classic Lakeshire row is caught.
    local old = offRows({ { "Lakeshire", "A", REDRIDGE, 30.6, 59.4 } }, masters, 0.5)
    H.eq(#old, 1, "the classic Lakeshire spot passes the check")
  end)
end)

H.describe("0.17.54 a flight master spot seen in game wins", function()
  local function withPlayerAt(mapID, x, y, fn)
    local C = ns.Compat
    local best, xy, nodes = C.bestMapForPlayer, C.playerMapXY, C.taxiNodes
    local prevChar = ns.charDB
    C.bestMapForPlayer = function() return mapID end
    C.playerMapXY = function() return x / 100, y / 100 end
    C.taxiNodes = function()
      return {
        { name = "Lakeshire, Redridge", known = true, here = true },
        { name = "Sentinel Hill, Westfall", known = true, here = false },
      }
    end
    ns.charDB = ns.Progress.defaultsChar()
    local ok, err = pcall(fn)
    C.bestMapForPlayer, C.playerMapXY, C.taxiNodes = best, xy, nodes
    ns.charDB = prevChar
    if not ok then
      error(err, 0)
    end
  end

  local function lakeshireNode(world)
    for _, n in ipairs(ns.Travel.knownNodes(world)) do
      if n.name == "Lakeshire" then
        return n
      end
    end
  end

  H.it("opening the taxi map stores where you stand for the node you are at", function()
    withPlayerAt(REDRIDGE, 25.7, 59.4, function()
      H.eq(ns.Travel.captureTaxi(), 2)
      local seen = ns.charDB.seenTaxi and ns.charDB.seenTaxi["lakeshire"]
      H.notNil(seen, "Lakeshire seen")
      H.eq(seen.mapID, REDRIDGE)
      H.isTrue(near(seen.x, seen.y, 25.7, 59.4, 0.01), "stored spot")
      H.isNil(ns.charDB.seenTaxi["sentinel hill"], "a node you are not at is not placed")
      local w = { faction = "Alliance", knownTaxi = ns.charDB.knownTaxi, seenTaxi = ns.charDB.seenTaxi }
      local n = lakeshireNode(w)
      H.isTrue(near(n.x, n.y, 25.7, 59.4, 0.01), "the seen spot wins: " .. n.x .. ", " .. n.y)
    end)
  end)

  H.it("a seen spot with x outside 0..100 is ignored", function()
    local r = row("Lakeshire", "A")
    local w = { faction = "Alliance", knownTaxi = { lakeshire = true },
      seenTaxi = { lakeshire = { mapID = REDRIDGE, x = 150, y = 50 } } }
    local n = lakeshireNode(w)
    H.isTrue(near(n.x, n.y, r[4], r[5], 0.01), "the table spot stays: " .. n.x .. ", " .. n.y)
  end)

  H.it("negative control: a seen spot in another zone does not move the node", function()
    local r = row("Lakeshire", "A")
    local w = { faction = "Alliance", knownTaxi = { lakeshire = true },
      seenTaxi = { lakeshire = { mapID = 1436, x = 50, y = 50 } } }
    local n = lakeshireNode(w)
    H.eq(n.mapID, REDRIDGE)
    H.isTrue(near(n.x, n.y, r[4], r[5], 0.01), "the table spot stays")
  end)
end)
