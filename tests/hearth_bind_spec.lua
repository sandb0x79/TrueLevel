-- Set-hearth reminder on real data: the generated innkeepers
-- (DB/InnkeepersGen.lua), the quest-giver hub rule and the inn's side
-- (Core/Travel.lua Travel.bindSuggestion, Travel.innSideOk).

local H = arg.harness
local ns = TrueLevel

local STV = 1434

local function freshDBs()
  ns.charDB = ns.Progress.defaultsChar()
  ns.accountDB = ns.Progress.defaultsAccount()
end

-- A level 36 Alliance rogue in Booty Bay, bound in Darkshire.
local function atBootyBay(extra)
  local f = {
    level = 36, class = "ROGUE", race = "Human", faction = "Alliance",
    mapID = STV, zone = "Stranglethorn Vale", x = 27.1, y = 76.9,
    bindZone = "Darkshire", bindMapID = 1431, hearthReady = false,
  }
  for k, v in pairs(extra or {}) do
    f[k] = v
  end
  return ns.Snapshot.fromTest(f)
end

-- The shipped Alliance 30-45 guide (Guides/Alliance_30_45.lua), as the
-- player runs it; `extra` steps go on a copy, never on the registry's.
local function stvGuide(extra)
  local g = ns.Registry.get("alliance-30-45")
  if not extra then
    return g
  end
  local copy = {}
  for k, v in pairs(g) do
    copy[k] = v
  end
  copy.steps = {}
  for i = 1, #g.steps do
    copy.steps[i] = g.steps[i]
  end
  for i = 1, #extra do
    copy.steps[#copy.steps + 1] = extra[i]
  end
  return copy
end

local function synthetic(prefix, n, mapID, x, y)
  local out = {}
  for i = 1, n do
    out[i] = {
      id = prefix .. i, kind = "accept", quest = 999500 + i + (#prefix * 10), title = prefix .. i, qlevel = 36,
      where = { mapID = mapID, map = "Stranglethorn Vale", x = x + i * 0.1, y = y, npc = "Someone" },
    }
  end
  return out
end

H.describe("0.17.25 set-hearth reminder on real Stranglethorn data", function()
  H.it("generated innkeepers: Booty Bay is neutral; hand rows still win", function()
    local K = ns.TravelDB.innkeepers
    H.eq(K["Booty Bay"][1], "Innkeeper Skindle")
    H.eq(K["Booty Bay"][4], "N")
    H.eq(K["Grom'gol Base Camp"][4], "H")
    H.eq(K["Theramore Isle"][1], "Innkeeper Janene")
    H.eq(K["Theramore Isle"][4], "A")
    for name, row in pairs(K) do
      H.notNil(ns.TravelDB.inns[name], "innkeeper row with no inn zone: " .. name)
      H.isTrue(row[4] == "A" or row[4] == "H" or row[4] == "N", "no side on " .. name)
    end
  end)

  H.it("Booty Bay with the Rebel Camp still ahead: set hearth there, as a line", function()
    freshDBs()
    local r = ns.Engine.resolve(stvGuide(), atBootyBay(), ns.Progress.newEmpty())
    H.notNil(r.bindHint, "no bind hint, why=" .. tostring(r.whyPick))
    H.eq(r.bindHint.step.text, "Set hearth at Booty Bay (talk to Innkeeper Skindle)")
    H.isTrue(r.current and r.current.id ~= r.bindHint.step.id, "set-hearth outranked quest work")
    H.eq(ns.Display.bindLine(r), "Set hearth at Booty Bay (talk to Innkeeper Skindle)")
  end)

  H.it("Booty Bay mid-zone (camps done, hunts in the log): still suggested", function()
    freshDBs()
    local done, log = {}, {}
    for _, q in ipairs({ 2359, 2360, 215, 583, 190, 185, 194, 191, 186, 195, 203, 204, 328, 329, 330, 331, 207, 574 }) do
      done[q] = true
    end
    for _, q in ipairs({ 210, 200, 338, 192, 187, 196, 205, 202 }) do
      log[q] = { complete = (q == 210), objectives = {} }
    end
    local r = ns.Engine.resolve(stvGuide(), atBootyBay({ completed = done, onQuest = log }), ns.Progress.newEmpty())
    H.notNil(r.bindHint, "no bind hint, why=" .. tostring(r.whyPick))
    H.eq(r.bindHint.inn, "Booty Bay")
  end)

  H.it("negative control: bound in Booty Bay, no reminder", function()
    freshDBs()
    local w = atBootyBay({ bindZone = "Booty Bay", bindMapID = STV })
    H.isNil(ns.Engine.resolve(stvGuide(), w, ns.Progress.newEmpty()).bindHint)
  end)

  H.it("negative control: a busier camp elsewhere in the zone, no reminder", function()
    freshDBs()
    -- Ten more pickups at the Rebel Camp outweigh Booty Bay's givers.
    local camp = synthetic("t-rebel-", 10, STV, 37.5, 3.5)
    local r = ns.Engine.resolve(stvGuide(camp), atBootyBay(), ns.Progress.newEmpty())
    H.isNil(r.bindHint)
  end)

  H.it("a Horde inn is never suggested to the Alliance; the Horde gets it", function()
    freshDBs()
    local gromgol = synthetic("t-gg-", 4, STV, 31.0, 29.8)
    local g = { id = "test-gg", title = "GG", minLevel = 30, maxLevel = 45, steps = gromgol }
    local alliance = atBootyBay({ x = 31.5, y = 29.8 })
    H.isNil(ns.Engine.resolve(g, alliance, ns.Progress.newEmpty()).bindHint)
    freshDBs()
    local horde = atBootyBay({ x = 31.5, y = 29.8, faction = "Horde", race = "Orc", bindZone = "Orgrimmar", bindMapID = 1454 })
    local r = ns.Engine.resolve(g, horde, ns.Progress.newEmpty())
    H.notNil(r.bindHint, "the side rule hid the Horde inn from the Horde too")
    H.eq(r.bindHint.inn, "Grom'gol Base Camp")
  end)

  H.it("innSideOk: sides, neutral rows and an unreadable faction", function()
    local T = ns.Travel
    H.isTrue(T.innSideOk({ "x", 1, 1, "A" }, "Alliance"))
    H.isTrue(not T.innSideOk({ "x", 1, 1, "A" }, "Horde"))
    H.isTrue(not T.innSideOk({ "x", 1, 1, "H" }, "Alliance"))
    H.isTrue(T.innSideOk({ "x", 1, 1, "N" }, "Horde"))
    H.isTrue(T.innSideOk({ "x", 1, 1, "H" }, nil))
  end)

  H.it("vendor food stops follow the same side rule", function()
    local spots = ns.Vendor.spotsIn("food", STV, atBootyBay())
    local names = {}
    for i = 1, #spots do
      names[spots[i].npc] = true
    end
    H.isTrue(names["Innkeeper Skindle"], "neutral Booty Bay innkeeper missing")
    H.isNil(names["Innkeeper Thulbek"], "Horde Grom'gol innkeeper offered to the Alliance")
  end)
end)
