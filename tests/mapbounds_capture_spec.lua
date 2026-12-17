-- /tl mapbounds (Core/MapCapture.lua) asks the client for the world bounds
-- of Forever maps DB/MapBounds.lua has no row for; tools/ingest_mapbounds.lua
-- writes the saved capture into DB/MapBounds.lua. The round trip is pinned
-- on Duskwood (1431), which has a vendored row: a client that answers from
-- that row must give back exactly that row, in the axes QuestDB reads.
local H = arg.harness
local ns = TrueLevel
local INGEST = dofile((TrueLevelRoot or ".") .. "/tools/ingest_mapbounds.lua")

local DUSKWOOD = 1431

-- A C_Map whose GetWorldPosFromMapPos answers from bounds rows the way the
-- client does: (continent, vector{x = world X north, y = world Y west}).
local function clientFrom(rows)
  return {
    GetWorldPosFromMapPos = function(mapID, pos)
      local b = rows[mapID]
      if not b then
        return nil
      end
      local fx, fy
      if pos.GetXY then
        fx, fy = pos:GetXY()
      else
        fx, fy = pos.x, pos.y
      end
      local wx = b[4] - fy * (b[4] - b[5])
      local wy = b[2] - fx * (b[2] - b[3])
      return b[1], { x = wx, y = wy }
    end,
  }
end

local function withClient(cmap, fn)
  local oldMap, oldDB, oldNsDB, oldBuild = C_Map, TrueLevelAccountDB, ns.accountDB, GetBuildInfo
  C_Map = cmap
  TrueLevelAccountDB = {}
  ns.accountDB = TrueLevelAccountDB
  GetBuildInfo = function()
    return "1.60.1", "69893", "Dec 1 2026", 16001
  end
  local ok, err = pcall(fn)
  C_Map, TrueLevelAccountDB, ns.accountDB, GetBuildInfo = oldMap, oldDB, oldNsDB, oldBuild
  if not ok then
    error(err, 0)
  end
end

local function readFile(path)
  local f = assert(io.open(path, "rb"))
  local s = f:read("*a")
  f:close()
  return s
end

H.describe("/tl mapbounds capture", function()
  H.it("saves a map the client answers and records one it cannot, without erroring", function()
    withClient(clientFrom({ [2482] = { 1, 100, -900, 5000, 4000 } }), function()
      local lines = ns.MapCapture.command("2482 2652")
      local cap = TrueLevelAccountDB.mapBoundsCapture
      H.notNil(cap, "capture saved")
      H.eq(cap.build, "1.60.1.69893")
      local row = cap.maps[2482]
      H.notNil(row, "2482 captured")
      H.eq(row[1], 1)
      H.eq(row[2], 100)
      H.eq(row[3], -900)
      H.eq(row[4], 5000)
      H.eq(row[5], 4000)
      H.isNil(cap.maps[2652], "nil map not captured")
      H.eq(cap.failed[2652], "no position")
      H.isTrue(lines[1]:find("captured 1, failed 1", 1, true) ~= nil, lines[1])
    end)
  end)

  H.it("a map that errors in the client is a failure, and a later answer clears it", function()
    local boom = { GetWorldPosFromMapPos = function() error("bad map") end }
    withClient(boom, function()
      ns.MapCapture.command("2548")
      H.eq(TrueLevelAccountDB.mapBoundsCapture.failed[2548], "error")
      C_Map = clientFrom({ [2548] = { 0, 10, -10, 20, -20 } })
      ns.MapCapture.command("2548")
      H.isNil(TrueLevelAccountDB.mapBoundsCapture.failed[2548], "failure cleared")
      H.notNil(TrueLevelAccountDB.mapBoundsCapture.maps[2548], "captured on retry")
    end)
  end)

  H.it("with no ids it asks for every listed map", function()
    withClient(clientFrom({}), function()
      local lines = ns.MapCapture.command("")
      H.isTrue(lines[1]:find("captured 0, failed " .. #ns.MapCapture.MAPS, 1, true) ~= nil, lines[1])
    end)
  end)
end)

H.describe("mapbounds ingest round trip", function()
  local root = TrueLevelRoot or "."
  local text = readFile(root .. "/DB/MapBounds.lua")
  local original = text:match("(B%[" .. DUSKWOOD .. "%]=[^\r\n]*)")

  H.it("a capture of Duskwood from its own row ingests back to that row", function()
    H.notNil(original, "Duskwood row present")
    local cap
    withClient(clientFrom({ [DUSKWOOD] = ns._QD.B[DUSKWOOD] }), function()
      ns.MapCapture.command(tostring(DUSKWOOD))
      cap = TrueLevelAccountDB.mapBoundsCapture
    end)
    -- The file without its Duskwood row, so the ingest adds it.
    local without = text:gsub("B%[" .. DUSKWOOD .. "%]=[^\r\n]*\r?\n", "")
    local merged, rep = INGEST.merge(without, cap)
    H.eq(#rep.added, 1)
    local line = merged:match("(B%[" .. DUSKWOOD .. "%]=[^\r\n]*)")
    H.eq(line, original .. " " .. INGEST.MARK .. ", build 1.60.1.69893")
    -- And the merged file is the original plus only that marker.
    H.eq(merged, (text:gsub("(B%[" .. DUSKWOOD .. "%]=[^\r\n]*)", "%1 " .. INGEST.MARK .. ", build 1.60.1.69893")))
  end)

  H.it("the ingested row places points where the vendored row does (QuestDB axes)", function()
    local cap = { build = "x", maps = {} }
    withClient(clientFrom({ [DUSKWOOD] = ns._QD.B[DUSKWOOD] }), function()
      cap.maps[DUSKWOOD] = ns.MapCapture.captureOne(DUSKWOOD)
    end)
    local B = ns._QD.B
    local saved = B[DUSKWOOD]
    B[9999] = cap.maps[DUSKWOOD]
    local ok, err = pcall(function()
      local ax, ay = ns.QuestDB.pointOnMap(DUSKWOOD, 22.5, 37.2, 9999)
      H.eq(ax, 22.5)
      H.eq(ay, 37.2)
    end)
    B[9999] = nil
    B[DUSKWOOD] = saved
    if not ok then
      error(err, 0)
    end
  end)

  H.it("never replaces a vendored row; replaces a row it captured before", function()
    local cap = { build = "b2", maps = { [DUSKWOOD] = { 0, 1, -1, 1, -1 }, [2482] = { 1, 5, -5, 5, -5 } } }
    local first = INGEST.merge(text, { build = "b1", maps = { [2482] = { 1, 9, -9, 9, -9 } } })
    local merged, rep = INGEST.merge(first, cap)
    H.eq(rep.skipped[1], DUSKWOOD)
    H.eq(rep.replaced[1], 2482)
    H.isTrue(merged:find(original, 1, true) ~= nil, "Duskwood row untouched")
    H.isTrue(merged:find("B[2482]={1,5,-5,5,-5} " .. INGEST.MARK .. ", build b2", 1, true) ~= nil, "2482 updated")
  end)

  H.it("a sandboxed SavedVariables file loads the capture", function()
    local path = os.tmpname()
    local f = assert(io.open(path, "wb"))
    f:write('TrueLevelAccountDB = {\n["mapBoundsCapture"] = {\n["build"] = "1.60.1.69893",\n["maps"] = {\n[2482] = {\n1, -- [1]\n100.5, -- [2]\n-900, -- [3]\n5000, -- [4]\n4000, -- [5]\n},\n},\n},\n}\n')
    f:close()
    local cap = INGEST.loadCapture(path)
    os.remove(path)
    H.notNil(cap, "loaded")
    H.eq(cap.maps[2482][2], 100.5)
  end)
end)
