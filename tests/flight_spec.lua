-- 0.11.0 fly-then-run legs and "In flight to X" (Gregg's live session).
local H = arg.harness
local ns = TrueLevel

local DUST = 1445

local function withSettings(fn)
  local prevAccount, prevNs = TrueLevelAccountDB, ns.accountDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  local ok, err = pcall(fn)
  TrueLevelAccountDB = prevAccount
  ns.accountDB = prevNs
  if not ok then
    error(err, 0)
  end
end

-- Mock world: put Tanaris 6000 yd away from Dustwallow so a run is long.
local function withTanarisFar(fn)
  local saved = C_Map
  local base = saved.GetWorldPosFromMapPos
  local map = {}
  for k, v in pairs(saved) do
    map[k] = v
  end
  map.GetWorldPosFromMapPos = function(mapID, pos)
    local a, v = base(mapID, pos)
    if mapID == 1446 then
      return a, { x = v.x - 6000, y = v.y }
    end
    return a, v
  end
  C_Map = map
  local ok, err = pcall(fn)
  C_Map = saved
  if not ok then
    error(err, 0)
  end
end

local gadget = { id = "gz", kind = "goto", title = "Gadgetzan",
  where = { mapID = 1446, map = "Tanaris", x = 51.5, y = 28.0, npc = "Gadgetzan" } }

local function theramore(known)
  return ns.Snapshot.fromTest({ level = 40, faction = "Alliance", mapID = DUST, x = 67.0, y = 50.0, knownTaxi = known })
end

H.describe("0.11.0 A4 fly-then-run legs", function()
  H.it("Theramore to Gadgetzan with both nodes known flies: walk > fly > run with times", function()
    withSettings(function()
      withTanarisFar(function()
        local w = theramore({ theramore = true, gadgetzan = true })
        local plan = ns.Travel.flightPlan(w, gadget)
        H.notNil(plan, "flight beats running")
        H.eq(plan.origin, "Theramore")
        H.eq(plan.node, "Gadgetzan")
        local adv = ns.Planner.travelAdvice(w, gadget, {})
        H.isTrue(adv.caption:find("^Walk to flight master Theramore > Fly to Gadgetzan > Run to Gadgetzan %(about %d+ min vs %d+ min running%)$") ~= nil, adv.caption)
        local aim = ns.Travel.arrowStep({ current = gadget, travel = adv }, w)
        H.eq(aim.where.mapID, DUST, "arrow on the origin master")
      end)
    end)
  end)

  H.it("with Gadgetzan unknown it never names Gadgetzan: nearest known node or running", function()
    withSettings(function()
      withTanarisFar(function()
        H.isNil(ns.Travel.flightPlan(theramore({ theramore = true }), gadget), "one node: run")
        local plan = ns.Travel.flightPlan(theramore({ theramore = true, ratchet = true, feathermoon = true }), gadget)
        if plan then
          H.neq(plan.node, "Gadgetzan")
        end
      end)
    end)
  end)
end)

H.describe("0.11.0 A4 In flight", function()
  H.it("on a taxi the step is In flight to <node> with the next step under it, no legs", function()
    withSettings(function()
      local g = { id = "t-fly", title = "t", faction = "Alliance", minLevel = 1, maxLevel = 60, steps = { gadget } }
      local w = theramore({ theramore = true, gadgetzan = true })
      w.onTaxi = true
      w.taxiDest = "Gadgetzan"
      local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
      H.eq(r.current.title, "In flight to Gadgetzan")
      H.eq(r.next and r.next.id, "gz")
      H.isNil(r.travel, "no travel legs while flying")
      -- Negative control: landed, the step comes back.
      w.onTaxi = false
      r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
      H.eq(r.current.id, "gz")
    end)
  end)

  H.it("In flight names only the node the player took; none taken is plain In flight", function()
    withSettings(function()
      local g = { id = "t-fly", title = "t", faction = "Alliance", minLevel = 1, maxLevel = 60, steps = { gadget } }
      local prevNodes = ns.Compat.taxiNodes
      ns.Compat.taxiNodes = function()
        return { { name = "Theramore", known = true, slot = 1 }, { name = "Gadgetzan", known = true, slot = 2 } }
      end
      ns.Travel.flightDest = "Gadgetzan" -- advised, but not taken
      ns.Travel.takenNode = nil
      local w = theramore({ theramore = true, gadgetzan = true })
      w.onTaxi = true
      w.taxiDest = ns.Travel.takenNode
      H.eq(ns.Engine.resolve(g, w, ns.Progress.newEmpty()).current.title, "In flight")
      ns.Travel.onTakeTaxi(2)
      H.eq(ns.Travel.takenNode, "Gadgetzan")
      ns.Travel.landed()
      H.isNil(ns.Travel.takenNode)
      ns.Compat.taxiNodes = prevNodes
      ns.Travel.flightDest = nil
    end)
  end)

  H.it("PLAYER_CONTROL_GAINED looks again after a second and clears the taken node", function()
    local prevAfter, prevU = ns.Compat.after, _G.UnitOnTaxi
    local queued
    ns.Compat.after = function(s, fn) if s == 1 then queued = { s = s, fn = fn } end end
    _G.UnitOnTaxi = function() return false end
    ns.Travel.takenNode = "Gadgetzan"
    ns.Events.handlers.PLAYER_CONTROL_GAINED()
    H.notNil(queued, "a delayed re-resolve is scheduled")
    H.eq(queued.s, 1)
    queued.fn()
    H.isNil(ns.Travel.takenNode, "landed clears it")
    -- Negative control: still on a taxi keeps it.
    ns.Travel.takenNode = "Gadgetzan"
    _G.UnitOnTaxi = function() return true end
    queued.fn()
    H.eq(ns.Travel.takenNode, "Gadgetzan")
    ns.Travel.takenNode = nil
    ns.Compat.after, _G.UnitOnTaxi = prevAfter, prevU
  end)

  H.it("Compat.onTaxi reads UnitOnTaxi and treats a secret as not flying", function()
    local prevU, prevS = _G.UnitOnTaxi, _G.issecretvalue
    _G.UnitOnTaxi = function() return true end
    _G.issecretvalue = nil
    H.isTrue(ns.Compat.onTaxi())
    _G.issecretvalue = function() return true end
    H.isFalse(ns.Compat.onTaxi(), "secret is not a flight")
    _G.UnitOnTaxi, _G.issecretvalue = nil, prevS
    H.isFalse(ns.Compat.onTaxi(), "missing API")
    _G.UnitOnTaxi = prevU
  end)
end)

-- 0.17.28: flying Booty Bay to Stormwind read "In flight to Sentinel Hill".
-- TakeTaxiNode passes the taxi slot index; C_TaxiMap.GetAllTaxiNodes lists
-- nodes in its own order, so list position is not the slot.
H.describe("0.17.28 in-flight destination from the taxi slot", function()
  local names = { "TaxiNodeName", "NumTaxiNodes", "TaxiNodeGetType", "GetTaxiMapID", "C_TaxiMap", "Enum", "UnitOnTaxi" }
  -- Booty Bay map: Stormwind is list position 2 but slot 7; Sentinel Hill
  -- is list position 7 but slot 2.
  local function list(withSlots)
    local rows = {
      { name = "Booty Bay, Stranglethorn", slotIndex = 4, state = 0 },
      { name = "Stormwind, Elwynn", slotIndex = 7, state = 1 },
      { name = "Lakeshire, Redridge", slotIndex = 5, state = 1 },
      { name = "Darkshire, Duskwood", slotIndex = 1, state = 1 },
      { name = "Ironforge, Dun Morogh", slotIndex = 3, state = 1 },
      { name = "Menethil Harbor, Wetlands", slotIndex = 6, state = 1 },
      { name = "Sentinel Hill, Westfall", slotIndex = 2, state = 1 },
    }
    if not withSlots then
      for i = 1, #rows do
        rows[i].slotIndex = nil
      end
    end
    return rows
  end
  local function withTaxi(opts, fn)
    local saved = {}
    for i = 1, #names do
      saved[names[i]] = _G[names[i]]
    end
    local prevTaken = ns.Travel.takenNode
    local ok, err = pcall(function()
      _G.NumTaxiNodes, _G.TaxiNodeGetType = nil, nil
      _G.Enum = { FlightPathState = { Current = 0, Reachable = 1, Unreachable = 2 } }
      _G.GetTaxiMapID = function() return 1434 end
      _G.C_TaxiMap = { GetAllTaxiNodes = function() return list(opts.slots) end }
      _G.TaxiNodeName = opts.nodeName
      fn()
    end)
    for i = 1, #names do
      _G[names[i]] = saved[names[i]]
    end
    ns.Travel.takenNode = prevTaken
    if not ok then
      error(err, 0)
    end
  end

  H.it("C_TaxiMap nodes carry their slotIndex as slot", function()
    withTaxi({ slots = true }, function()
      local nodes = ns.Compat.taxiNodes()
      H.eq(nodes[2].name, "Stormwind, Elwynn")
      H.eq(nodes[2].slot, 7)
      H.eq(nodes[7].slot, 2)
    end)
  end)

  H.it("TakeTaxiNode(Stormwind's slot) names Stormwind, not list position 7 (Sentinel Hill)", function()
    withTaxi({ slots = true }, function()
      ns.Travel.takenNode = nil
      ns.Travel.onTakeTaxi(7)
      H.eq(ns.Travel.takenNode, "Stormwind, Elwynn")
    end)
  end)

  H.it("TaxiNodeName(index) wins when it reads a name; empty or secret falls to the slot", function()
    withTaxi({ slots = false, nodeName = function(i) return i == 7 and "Stormwind, Elwynn" or "Wrong" end }, function()
      ns.Travel.onTakeTaxi(7)
      H.eq(ns.Travel.takenNode, "Stormwind, Elwynn")
    end)
    withTaxi({ slots = true, nodeName = function() return "" end }, function()
      ns.Travel.onTakeTaxi(7)
      H.eq(ns.Travel.takenNode, "Stormwind, Elwynn", "empty name: slot match")
    end)
    local prevSecret = _G.issecretvalue
    _G.issecretvalue = function(v) return v == "SECRET" end
    local ok, err = pcall(withTaxi, { slots = true, nodeName = function() return "SECRET" end }, function()
      ns.Travel.onTakeTaxi(7)
      H.eq(ns.Travel.takenNode, "Stormwind, Elwynn", "secret name: slot match")
    end)
    _G.issecretvalue = prevSecret
    if not ok then
      error(err, 0)
    end
  end)

  H.it("neither TaxiNodeName nor slotIndex: no name, and a stale taken node is cleared", function()
    withTaxi({ slots = false }, function()
      ns.Travel.takenNode = "Sentinel Hill, Westfall" -- left from an earlier flight
      ns.Travel.onTakeTaxi(7)
      H.isNil(ns.Travel.takenNode, "no name beats a wrong name")
      -- No node API at all also clears it.
      _G.C_TaxiMap = nil
      ns.Travel.takenNode = "Sentinel Hill, Westfall"
      ns.Travel.onTakeTaxi(7)
      H.isNil(ns.Travel.takenNode)
    end)
  end)

  H.it("guard: no source treats a taxi list position as a slot", function()
    -- `.slot or <index>` and `nodes[index]` were the two sites (Travel,
    -- FlightMarker) that fell back to list position.
    local function offenders(src)
      local hits = {}
      for line in (src .. "\n"):gmatch("([^\n]*)\n") do
        if not line:match("^%s*%-%-") and (line:match("%.slot%s+or%s+[%w_]+") or line:match("nodes%[index%]")) then
          hits[#hits + 1] = line
        end
      end
      return hits
    end
    local root = _G.TrueLevelRoot or "."
    for _, path in ipairs({ "Core/Travel.lua", "Core/Compat.lua", "UI/FlightMarker.lua" }) do
      local f = assert(io.open(root .. "/" .. path, "rb"))
      local src = f:read("*a")
      f:close()
      local hits = offenders(src)
      H.eq(#hits, 0, path .. ": " .. table.concat(hits, " | "))
    end
    -- Negative controls: the old lines are caught.
    H.eq(#offenders("      local slot = nodes[i].slot or i"), 1)
    H.eq(#offenders("  Travel.takenNode = nodes[index] and nodes[index].name or nil"), 1)
  end)

  H.it("login or reload off a taxi clears the taken node; on a taxi keeps it", function()
    withTaxi({ slots = true }, function()
      local prevAfter = ns.Compat.after
      ns.Compat.after = function() end
      local ok, err = pcall(function()
        _G.UnitOnTaxi = function() return false end
        ns.Travel.takenNode = "Sentinel Hill, Westfall"
        ns.Events.handlers.PLAYER_ENTERING_WORLD()
        H.isNil(ns.Travel.takenNode, "off a taxi: cleared")
        -- Negative control: a loading screen mid-flight keeps it.
        _G.UnitOnTaxi = function() return true end
        ns.Travel.takenNode = "Stormwind, Elwynn"
        ns.Events.handlers.PLAYER_ENTERING_WORLD()
        H.eq(ns.Travel.takenNode, "Stormwind, Elwynn")
      end)
      ns.Compat.after = prevAfter
      if not ok then
        error(err, 0)
      end
    end)
  end)
end)
