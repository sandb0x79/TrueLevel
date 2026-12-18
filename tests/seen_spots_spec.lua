-- feat/seen-npc-spots: Gregg's Alliance priest stood in the Cathedral of
-- Light, Stormwind (1453) at 51.7, 48.2. The step was "Accept The Missing
-- Diplomat" (1274) from Thomas (N4982), whom DB/Spawns.lua puts at 49.7,
-- 44.4; on Forever he stands elsewhere, about 20 yd ahead while the arrow
-- said 56 yd. Talking to an NPC now stores where the player stands as that
-- NPC's seen spot (per account), and every where built from an NPC's spawn
-- prefers it when it is on the same map and within SeenSpots.RADIUS yards.
local H = arg.harness
local ns = TrueLevel
local root = _G.TrueLevelRoot or "."
local S = ns.SeenSpots
local QD = ns.QuestDB
local REAL_UNIT_NPC_ID = ns.Compat.unitNpcId

local STORMWIND = 1453
local THOMAS, DIPLOMAT = 4982, 1274
local DB_SPOT = { 49.7, 44.4 }
local SEEN = { 51.2, 46.9 }

local function near(ax, ay, bx, by)
  return ax and ay and math.abs(ax - bx) < 0.05 and math.abs(ay - by) < 0.05
end

local function world(x, y)
  return ns.Snapshot.fromTest({ level = 28, class = "PRIEST", race = "Human", faction = "Alliance",
    mapID = STORMWIND, zone = "Stormwind City", x = x, y = y })
end

-- A fresh account store, a mocked interaction (unit ids and position) and
-- the memo cleared; everything restored after.
local function withAccount(fn, unit, pos)
  local C = ns.Compat
  local saved = { db = ns.accountDB, npc = C.unitNpcId, best = C.bestMapForPlayer, xy = C.playerMapXY,
    radius = S.RADIUS, cap = S.CAP }
  ns.accountDB = { settings = {} }
  QD.resetSeenMemo()
  C.unitNpcId = function(u)
    return unit and unit[u] or nil
  end
  if pos then
    C.bestMapForPlayer = function() return pos[1] end
    C.playerMapXY = function() return pos[2] / 100, pos[3] / 100 end
  end
  local ok, err = pcall(fn)
  ns.accountDB = saved.db
  C.unitNpcId, C.bestMapForPlayer, C.playerMapXY = saved.npc, saved.best, saved.xy
  S.RADIUS, S.CAP = saved.radius, saved.cap
  QD.resetSeenMemo()
  if not ok then
    error(err, 0)
  end
end

local function acceptWhere()
  local step = QD.makeStep("accept", DIPLOMAT, world(51.7, 48.2))
  return step and step.where
end

H.describe("feat/seen-npc-spots: an NPC seen in game stands where you saw it", function()
  H.it("the DB still puts Thomas at 49.7, 44.4 (the fixture this spec relies on)", function()
    withAccount(function()
      local w = acceptWhere()
      H.notNil(w, "accept where")
      H.eq(w.mapID, STORMWIND)
      H.isTrue(near(w.x, w.y, DB_SPOT[1], DB_SPOT[2]), "DB spot: " .. tostring(w.x) .. ", " .. tostring(w.y))
    end)
  end)

  H.it("talking to Thomas at a new spot makes the next accept step aim there", function()
    withAccount(function()
      local rec = S.onInteract()
      H.notNil(rec, "stored")
      H.eq(ns.accountDB.seenNpc[THOMAS].mapID, STORMWIND)
      H.notNil(ns.accountDB.seenNpc[THOMAS].at, "at")
      local w = acceptWhere()
      H.eq(w.npcId, THOMAS)
      H.isTrue(near(w.x, w.y, SEEN[1], SEEN[2]), "seen spot: " .. w.x .. ", " .. w.y)
      -- The live re-aim picks among the same spots, so it keeps the seen one.
      local step = { quest = DIPLOMAT, where = w }
      QD.aimNearestSpot(step, { mapID = STORMWIND, x = 51.7, y = 48.2 })
      H.isTrue(near(w.x, w.y, SEEN[1], SEEN[2]), "re-aim keeps it: " .. w.x .. ", " .. w.y)
    end, { questnpc = THOMAS }, { STORMWIND, SEEN[1], SEEN[2] })
  end)

  H.it("the plain npc unit counts too (gossip, merchant, trainer)", function()
    withAccount(function()
      H.notNil(S.onInteract(), "stored from npc")
    end, { npc = THOMAS }, { STORMWIND, SEEN[1], SEEN[2] })
  end)

  H.it("a seen spot 2000 yd away is ignored", function()
    withAccount(function()
      -- Stormwind is about 1700 yd across, so shrink the radius to make
      -- the same geometry: the seen spot sits ~50 yd from the DB point.
      S.note(THOMAS, STORMWIND, SEEN[1], SEEN[2])
      S.RADIUS = 20
      local w = acceptWhere()
      H.isTrue(near(w.x, w.y, DB_SPOT[1], DB_SPOT[2]), "DB spot kept: " .. w.x .. ", " .. w.y)
      -- Negative control: the default radius takes it.
      S.RADIUS = 300
      w = acceptWhere()
      H.isTrue(near(w.x, w.y, SEEN[1], SEEN[2]), "control, seen spot: " .. w.x .. ", " .. w.y)
    end)
  end)

  H.it("a far corner of the map, beyond 300 yd, is ignored", function()
    withAccount(function()
      S.note(THOMAS, STORMWIND, 95, 95)
      local w = acceptWhere()
      H.isTrue(near(w.x, w.y, DB_SPOT[1], DB_SPOT[2]), "DB spot kept: " .. w.x .. ", " .. w.y)
    end)
  end)

  H.it("a seen spot on another map is ignored", function()
    withAccount(function()
      S.note(THOMAS, 1429, SEEN[1], SEEN[2])
      local w = acceptWhere()
      H.eq(w.mapID, STORMWIND)
      H.isTrue(near(w.x, w.y, DB_SPOT[1], DB_SPOT[2]), "DB spot kept: " .. w.x .. ", " .. w.y)
    end)
  end)

  H.it("unknown NPC ids store nothing", function()
    withAccount(function()
      H.isNil(S.onInteract(), "unknown npc")
      H.isNil(ns.accountDB.seenNpc and ns.accountDB.seenNpc[99999999], "not stored")
      -- Negative control: a known id at the same spot is stored.
      H.notNil(S.note(THOMAS, STORMWIND, SEEN[1], SEEN[2]), "known id stored")
    end, { questnpc = 99999999 }, { STORMWIND, SEEN[1], SEEN[2] })
  end)

  H.it("a secret or missing unit read stores nothing", function()
    -- The real Compat path: UnitGUID returns a secret value.
    local C = ns.Compat
    local savedGUID, savedSecret = _G.UnitGUID, C.isSecret
    local secret = {}
    C.isSecret = function(v) return v == secret or (savedSecret and savedSecret(v)) end
    _G.UnitGUID = function() return secret end
    local ok, err = pcall(withAccount, function()
      C.unitNpcId = REAL_UNIT_NPC_ID
      H.isNil(S.onInteract(), "secret guid")
      H.isNil(ns.accountDB.seenNpc, "nothing stored")
    end, nil, { STORMWIND, SEEN[1], SEEN[2] })
    _G.UnitGUID, C.isSecret = savedGUID, savedSecret
    if not ok then
      error(err, 0)
    end
    -- No unit at all, and a nil position read.
    withAccount(function()
      H.isNil(S.onInteract(), "no unit")
    end, {}, { STORMWIND, SEEN[1], SEEN[2] })
    withAccount(function()
      ns.Compat.playerMapXY = function() return nil end
      H.isNil(S.onInteract(), "no position")
      H.isNil(ns.accountDB.seenNpc, "nothing stored")
    end, { questnpc = THOMAS }, { STORMWIND, SEEN[1], SEEN[2] })
  end)

  H.it("the table cap holds and drops the oldest", function()
    withAccount(function()
      S.CAP = 3
      local ids = {}
      for id, row in pairs(ns._QD.N) do
        if type(row[2]) == "table" and #ids < 5 then
          ids[#ids + 1] = id
        end
      end
      table.sort(ids)
      for i = 1, 5 do
        H.notNil(S.note(ids[i], STORMWIND, 50, 50, 100 + i), "stored " .. ids[i])
      end
      local n = 0
      for _ in pairs(ns.accountDB.seenNpc) do
        n = n + 1
      end
      H.eq(n, 3, "capped")
      H.isNil(ns.accountDB.seenNpc[ids[1]], "oldest dropped")
      H.isNil(ns.accountDB.seenNpc[ids[2]], "second oldest dropped")
      H.notNil(ns.accountDB.seenNpc[ids[5]], "newest kept")
      -- Negative control: updating a stored NPC does not evict anyone.
      S.note(ids[3], STORMWIND, 60, 60, 200)
      n = 0
      for _ in pairs(ns.accountDB.seenNpc) do
        n = n + 1
      end
      H.eq(n, 3, "update keeps the count")
    end)
  end)

  H.it("the substituted spawn list is reused while the seen spot holds", function()
    withAccount(function()
      S.note(THOMAS, STORMWIND, SEEN[1], SEEN[2])
      local a = QD.npcSpawns(THOMAS)
      H.isTrue(a ~= ns._QD.N[THOMAS][2], "substituted")
      H.isTrue(QD.npcSpawns(THOMAS) == a, "memoised")
      S.note(THOMAS, STORMWIND, SEEN[1] + 1, SEEN[2])
      H.isTrue(QD.npcSpawns(THOMAS) ~= a, "a move rebuilds")
    end)
  end)

  H.it("a quest-item vendor row reads its NPC's seen spot (QuestDB.npcPoint)", function()
    withAccount(function()
      local m, x, y = QD.npcPoint(THOMAS, STORMWIND, DB_SPOT[1], DB_SPOT[2])
      H.isTrue(near(x, y, DB_SPOT[1], DB_SPOT[2]), "no seen spot, DB point")
      S.note(THOMAS, STORMWIND, SEEN[1], SEEN[2])
      m, x, y = QD.npcPoint(THOMAS, STORMWIND, DB_SPOT[1], DB_SPOT[2])
      H.eq(m, STORMWIND)
      H.isTrue(near(x, y, SEEN[1], SEEN[2]), "seen spot")
    end)
  end)

  H.it("a 0,0 reading stores nothing and leaves an earlier good spot intact", function()
    withAccount(function()
      S.note(THOMAS, STORMWIND, SEEN[1], SEEN[2])
      H.isNil(S.note(THOMAS, STORMWIND, 0, 0), "0,0 refused")
      local rec = ns.accountDB.seenNpc[THOMAS]
      H.isTrue(near(rec.x, rec.y, SEEN[1], SEEN[2]), "earlier spot kept")
    end)
  end)

  H.it("an escort NPC stores nothing, a normal NPC still does", function()
    withAccount(function()
      local VOLCOR = 3692 -- starter of Escape Through Force (994)
      H.isTrue(ns.Escorts[994], "fixture: 994 is an escort")
      H.notNil(ns._QD.N[VOLCOR] and ns._QD.N[VOLCOR][2], "fixture: Volcor has spawns")
      H.isNil(S.note(VOLCOR, STORMWIND, 50, 50), "escort refused")
      H.isNil(ns.accountDB.seenNpc and ns.accountDB.seenNpc[VOLCOR], "nothing stored")
      H.notNil(S.note(THOMAS, STORMWIND, 50, 50), "normal NPC stored")
    end)
  end)
end)

H.describe("feat/seen-npc-spots guard: NPC spawn reads go through the accessor", function()
  local guard = dofile(root .. "/tests/seen_spots_guard.lua")
  local function read(path)
    local h = assert(io.open(root .. "/" .. path, "rb"))
    local s = h:read("*a")
    h:close()
    return s
  end

  H.it("no unmarked NPC spawn read in Core or UI", function()
    local files = {}
    for _, dir in ipairs({ "Core", "UI" }) do
      local toc = read("TrueLevel.toc")
      for f in toc:gmatch("(" .. dir .. "[\\/][%w_]+%.lua)") do
        files[#files + 1] = (f:gsub("\\", "/"))
      end
    end
    H.isTrue(#files > 20, "files from the toc: " .. #files)
    local hits = {}
    for i = 1, #files do
      for _, b in ipairs(guard(read(files[i]))) do
        hits[#hits + 1] = files[i] .. ":" .. b.line .. ": " .. b.text
      end
    end
    H.eq(#hits, 0, table.concat(hits, "\n"))
  end)

  H.it("negative control: a direct or row read is flagged, a marked one is not", function()
    H.eq(#guard("local p = N[npcId][2]\n"), 1, "direct")
    H.eq(#guard("local row = lookup[ids[i]]\nlocal packed = row and row[2]\n"), 1, "via row")
    H.eq(#guard("local row = ns._QD.N[id]\nif row[2] then end\n"), 1, "via .N")
    H.eq(#guard("local packed = row and row[2] -- spawn-read: zone test\n"), 0, "marked")
    H.eq(#guard("local packed = QuestDB.npcSpawns(id)\n"), 0, "accessor")
  end)
end)
