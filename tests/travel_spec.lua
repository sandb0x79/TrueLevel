local H = arg.harness
local ns = TrueLevel

local WESTFALL, REDRIDGE, ELWYNN, DUST = 1436, 1433, 1429, 1445

-- Swap globals for one test and always restore them.
local function with(overrides, fn)
  local saved = {}
  for k, v in pairs(overrides) do
    saved[k] = { v = _G[k] }
    _G[k] = v
  end
  local prevChar, prevAcc = ns.charDB, ns.accountDB
  local ok, err = pcall(fn)
  for k, s in pairs(saved) do
    _G[k] = s.v
  end
  ns.charDB, ns.accountDB = prevChar, prevAcc
  if not ok then
    error(err, 0)
  end
end

-- Redridge sits 8000 yd north of Westfall in the mock world, so a run
-- there is long and a flight Sentinel Hill -> Lakeshire is clearly faster.
local function withRedridgeFar(fn)
  local base = C_Map.GetWorldPosFromMapPos
  local map = {}
  for k, v in pairs(C_Map) do
    map[k] = v
  end
  map.GetWorldPosFromMapPos = function(mapID, pos)
    local a, v = base(mapID, pos)
    if mapID == REDRIDGE then
      return a, { x = v.x + 8000, y = v.y }
    end
    return a, v
  end
  with({ C_Map = map }, fn)
end

local function guide(steps)
  return { id = "test-travel", title = "Travel", faction = "Alliance", minLevel = 1, maxLevel = 60, steps = steps }
end

local function redridgeStep(x, y)
  return {
    id = "t-rr",
    kind = "goto",
    title = "Lakeshire",
    qlevel = 20,
    where = { mapID = REDRIDGE, map = "Redridge Mountains", x = x or 30, y = y or 60, npc = "Lakeshire" },
  }
end

local function westfallWorld(extra)
  local f = {
    level = 20, class = "WARRIOR", race = "Human", faction = "Alliance",
    mapID = WESTFALL, zone = "Westfall", x = 56, y = 52,
    knownTaxi = { ["sentinel hill"] = true, ["lakeshire"] = true },
  }
  for k, v in pairs(extra or {}) do
    f[k] = v
  end
  return ns.Snapshot.fromTest(f)
end

H.describe("0.8.0 hearth: bind location resolves to a zone", function()
  H.it("static inn names resolve to the zone mapID", function()
    H.eq(ns.Travel.innMapID("Theramore Isle"), DUST)
    H.eq(ns.Travel.innMapID("Goldshire"), ELWYNN)
    H.eq(ns.Travel.innMapID("Booty Bay"), 1434)
  end)

  H.it("negative control: an unlisted, unlearned inn resolves to nil", function()
    with({ TrueLevelCharDB = {} }, function()
      ns.charDB = TrueLevelCharDB
      H.isNil(ns.Travel.innMapID("Nowhere Inn"))
    end)
  end)

  H.it("Snapshot fills world.bindMapID from GetBindLocation", function()
    with({ GetBindLocation = function() return "Theramore Isle" end }, function()
      local w = ns.Snapshot.captureIdentity()
      H.eq(w.bindZone, "Theramore Isle")
      H.eq(w.bindMapID, DUST)
    end)
  end)

  H.it("HEARTHSTONE_BOUND learns an unlisted inn with its coords", function()
    local prevPlayer = _G.MockPlayer
    _G.MockPlayer = { mapID = DUST, x = 0.5, y = 0.4, faction = "Alliance", level = 30 }
    with({ GetBindLocation = function() return "Nowhere Inn" end, TrueLevelCharDB = {} }, function()
      ns.charDB = TrueLevelCharDB
      local b = ns.Travel.onBound()
      H.notNil(b)
      local m, x, y = ns.Travel.innMapID("Nowhere Inn")
      H.eq(m, DUST)
      H.eq(math.floor(x + 0.5), 50)
      H.eq(math.floor(y + 0.5), 40)
    end)
    _G.MockPlayer = prevPlayer
  end)
end)

H.describe("0.8.0 hearth: suggested only when bound there, far, and ready", function()
  local function hearthWorld(extra)
    local f = {
      level = 20, class = "WARRIOR", race = "Human", faction = "Alliance",
      mapID = ELWYNN, zone = "Elwynn Forest", x = 42, y = 65,
      bindZone = "Lakeshire", bindMapID = REDRIDGE, hearthReady = true,
    }
    for k, v in pairs(extra or {}) do
      f[k] = v
    end
    return ns.Snapshot.fromTest(f)
  end

  H.it("bound in the destination zone and far: Hearth", function()
    withRedridgeFar(function()
      local r = ns.Engine.resolve(guide({ redridgeStep() }), hearthWorld(), ns.Progress.newEmpty())
      H.notNil(r.travel, "expected a travel hint")
      H.eq(r.travel.kind, "hearth")
      H.isTrue((r.whyPick or ""):find("Hearth to", 1, true) ~= nil, tostring(r.whyPick))
    end)
  end)

  H.it("negative control: on cooldown, no hearth", function()
    withRedridgeFar(function()
      local r = ns.Engine.resolve(guide({ redridgeStep() }), hearthWorld({ hearthReady = false }), ns.Progress.newEmpty())
      H.isTrue(not r.travel or r.travel.kind ~= "hearth")
      H.isTrue((r.whyPick or ""):find("Hearth", 1, true) == nil, tostring(r.whyPick))
    end)
  end)

  H.it("negative control: destination close, no hearth", function()
    local w = hearthWorld({ mapID = REDRIDGE, zone = "Redridge Mountains", x = 31, y = 61 })
    H.isFalse(ns.Planner.hearthHelps(w, redridgeStep()))
  end)

  H.it("negative control: bound elsewhere, no hearth", function()
    withRedridgeFar(function()
      local w = hearthWorld({ bindZone = "Theramore Isle", bindMapID = DUST })
      H.isFalse(ns.Planner.hearthHelps(w, redridgeStep()))
    end)
  end)

  H.it("Compat reads the cooldown: a hearth with time left is not ready", function()
    with({
      GetSpellCooldown = function() return 100, 3600 end,
      GetTime = function() return 200 end,
    }, function()
      H.isFalse(ns.Compat.hearthReady())
    end)
    with({
      GetSpellCooldown = function() return 0, 0 end,
    }, function()
      H.isTrue(ns.Compat.hearthReady())
    end)
  end)
end)

H.describe("0.8.0 flight paths: known-node capture", function()
  local nodes = {
    { "Sentinel Hill, Westfall", "CURRENT" },
    { "Lakeshire, Redridge", "REACHABLE" },
    { "Darkshire, Duskwood", "DISTANT" },
  }
  local api = {
    NumTaxiNodes = function() return #nodes end,
    TaxiNodeName = function(i) return nodes[i][1] end,
    TaxiNodeGetType = function(i) return nodes[i][2] end,
  }

  H.it("TAXIMAP_OPENED stores REACHABLE and CURRENT nodes per character", function()
    api.TrueLevelCharDB = ns.Progress.defaultsChar()
    with(api, function()
      ns.charDB = TrueLevelCharDB
      H.eq(ns.Travel.captureTaxi(), 2)
      H.isTrue(TrueLevelCharDB.knownTaxi["sentinel hill"])
      H.isTrue(TrueLevelCharDB.knownTaxi["lakeshire"])
      H.isNil(TrueLevelCharDB.knownTaxi["darkshire"], "a DISTANT node is not known")
    end)
  end)

  H.it("negative control: without TaxiNodeGetType nothing is stored", function()
    with({
      NumTaxiNodes = api.NumTaxiNodes,
      TaxiNodeName = api.TaxiNodeName,
      TaxiNodeGetType = nil,
      TrueLevelCharDB = ns.Progress.defaultsChar(),
    }, function()
      ns.charDB = TrueLevelCharDB
      H.eq(ns.Travel.captureTaxi(), 0)
      H.isNil(next(TrueLevelCharDB.knownTaxi))
    end)
  end)

  H.it("old saves without knownTaxi or bind load and plan without error", function()
    with({
      TrueLevelCharDB = { currentGuideId = "alliance-30-45", guides = {} },
      TrueLevelAccountDB = { settings = { scale = 1.2 } },
      GetBindLocation = function() return "Theramore Isle" end,
    }, function()
      ns.Progress.load()
      H.eq(type(ns.charDB.knownTaxi), "table")
      H.isNil(ns.charDB.bind)
      H.eq(ns.charDB.currentGuideId, "alliance-30-45")
      local w = ns.Snapshot.captureIdentity()
      H.eq(w.bindMapID, DUST)
      H.isNil(ns.Travel.flightPlan(w, redridgeStep()))
    end)
  end)
end)

H.describe("0.8.0 flight paths: suggest a known node only when faster", function()
  H.it("Westfall -> Redridge with both nodes known: Fly to Lakeshire", function()
    withRedridgeFar(function()
      local r = ns.Engine.resolve(guide({ redridgeStep() }), westfallWorld(), ns.Progress.newEmpty())
      H.notNil(r.travel, "expected a travel hint, why=" .. tostring(r.whyPick))
      H.eq(r.travel.kind, "taxi")
      H.eq(r.travel.node, "Lakeshire")
      H.eq(r.travel.origin, "Sentinel Hill")
      H.isTrue(r.travel.seconds < r.travel.runSeconds * 0.75)
      H.isTrue((r.whyPick or ""):find("Fly to Lakeshire", 1, true) ~= nil, tostring(r.whyPick))
    end)
  end)

  H.it("negative control: destination node unknown, no flight", function()
    withRedridgeFar(function()
      local w = westfallWorld({ knownTaxi = { ["sentinel hill"] = true, ["darkshire"] = true } })
      local plan = ns.Travel.flightPlan(w, redridgeStep())
      H.isTrue(not plan or plan.node ~= "Lakeshire", "Lakeshire is not known")
      local w2 = westfallWorld({ knownTaxi = { ["sentinel hill"] = true } })
      H.isNil(ns.Travel.flightPlan(w2, redridgeStep()))
    end)
  end)

  H.it("negative control: an unlisted known node is never used", function()
    withRedridgeFar(function()
      local w = westfallWorld({ knownTaxi = { ["sentinel hill"] = true, ["made up landing"] = true } })
      H.isNil(ns.Travel.flightPlan(w, redridgeStep()))
    end)
  end)

  H.it("negative control: a short cross-border run is faster than flying", function()
    -- No offset: this Redridge point is ~270 yd away, Lakeshire is not.
    local w = westfallWorld()
    H.isNil(ns.Travel.flightPlan(w, redridgeStep(50, 55)))
  end)

  H.it("negative control: same-zone destination never flies", function()
    withRedridgeFar(function()
      local step = { id = "t-wf", kind = "goto", where = { mapID = WESTFALL, x = 10, y = 90 } }
      H.isNil(ns.Travel.flightPlan(westfallWorld(), step))
    end)
  end)

  H.it("negative control: on-level work left in this zone, no fly hint", function()
    withRedridgeFar(function()
      local here = {
        id = "t-wf-a", kind = "accept", quest = 999101, title = "Local work", qlevel = 20,
        where = { mapID = WESTFALL, map = "Westfall", x = 56.5, y = 52.5, npc = "Someone" },
      }
      local r = ns.Engine.resolve(guide({ here, redridgeStep() }), westfallWorld(), ns.Progress.newEmpty())
      H.isTrue(not r.travel or r.travel.kind ~= "taxi", "flight hint while Westfall has work")
      H.isTrue((r.whyPick or ""):find("Fly to", 1, true) == nil, tostring(r.whyPick))
      -- And travelAdvice itself refuses with Westfall work in byMap.
      local byMap = { [WESTFALL] = { { step = here } } }
      H.isNil(ns.Planner.travelAdvice(westfallWorld(), redridgeStep(), byMap))
    end)
  end)
end)
