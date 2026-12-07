local H = arg.harness
local ns = TrueLevel

local DUST = 1445

local function world(fields)
  return ns.Snapshot.fromTest(fields)
end

local function progress()
  return ns.Progress.newEmpty()
end

local function loc(x, y, npc)
  return { mapID = DUST, map = "Dustwallow Marsh", x = x, y = y, npc = npc }
end

local function guide(steps)
  return {
    id = "test-chain",
    title = "Chain scoring",
    faction = "Alliance",
    minLevel = 1,
    maxLevel = 60,
    steps = steps,
  }
end

H.describe("quest chain table", function()
  H.it("walks The People's Militia 12 → 13 → 14", function()
    ns.QuestDB.ensureChains()
    local c12 = ns.QuestDB.chainInfo(12)
    H.notNil(c12)
    H.eq(c12.index, 1)
    H.eq(c12.length, 3)
    H.isTrue(c12.restXP > 0, "remaining XP should be the later parts")
    local c13 = ns.QuestDB.chainInfo(13)
    H.eq(c13.index, 2)
    H.eq(c13.length, 3)
    H.isTrue(c13.restXP < c12.restXP)
    local c14 = ns.QuestDB.chainInfo(14)
    H.eq(c14.index, 3)
    H.eq(c14.restXP, 0)
  end)

  H.it("flags Morgan Stern 1260 as a breadcrumb into Mudrock 1204", function()
    local c = ns.QuestDB.chainInfo(1260)
    H.notNil(c)
    H.isTrue(c.breadcrumb)
    H.isTrue(c.length >= 2)
  end)
end)

H.describe("chain XP share scoring", function()
  H.it("a low-XP opener with a big payoff beats an equal-distance standalone", function()
    local opener = {
      id = "opener-a", kind = "accept", quest = 91001, title = "Short opener", qlevel = 12,
      chainRestXP = 9800, chainLength = 4, chainIndex = 1, chainNotable = true,
      where = loc(66.3, 45.5, "Gryan"),
    }
    local standalone = {
      id = "solo-a", kind = "accept", quest = 91002, title = "One-off", qlevel = 12,
      where = loc(66.3, 45.5, "Salma"),
    }
    local w = world({
      level = 12, class = "WARRIOR", race = "Human", faction = "Alliance",
      mapID = DUST, x = 66.3, y = 45.5, completed = {}, onQuest = {},
    })
    local share = ns.Planner.chainShare(opener, w)
    H.isTrue(share > 2000, "expected a fat remaining-chain share, got " .. tostring(share))
    H.eq(ns.Planner.chainShare(standalone, w), 0)
    local sOpen = ns.Planner.score(opener, w, DUST, 1, { from = w })
    local sSolo = ns.Planner.score(standalone, w, DUST, 2, { from = w })
    H.isTrue(sOpen > sSolo, string.format("opener score %.0f should beat standalone %.0f", sOpen, sSolo))
    local r = ns.Engine.resolve(guide({ opener, standalone }), w, progress())
    H.eq(r.current.id, "opener-a")
    H.isTrue(r.whyPick and r.whyPick:find("Chain 1/4"), "tooltip should show chain, got " .. tostring(r.whyPick))
    H.isTrue(r.whyPick:find("item reward"), tostring(r.whyPick))
    local lines = ns.Planner.formatWhy(r.whyList)
    H.isTrue(lines[1]:find("Chain 1/4"), lines[1])
  end)

  H.it("discounts a chain that leaves the zone or goes over-level", function()
    local base = {
      id = "base-a", kind = "accept", quest = 91011, title = "Opener", qlevel = 12,
      chainRestXP = 9800, chainLength = 4, chainIndex = 1, chainLastQlevel = 12,
      where = loc(66.3, 45.5, "Gryan"),
    }
    local leaves = {
      id = "leave-a", kind = "accept", quest = 91012, title = "Leaves zone", qlevel = 12,
      chainRestXP = 9800, chainLength = 4, chainIndex = 1, chainLastQlevel = 12,
      chainLeavesZone = true,
      where = loc(66.3, 45.5, "Gryan"),
    }
    local over = {
      id = "over-a", kind = "accept", quest = 91013, title = "Over level", qlevel = 12,
      chainRestXP = 9800, chainLength = 4, chainIndex = 1, chainLastQlevel = 30,
      where = loc(66.3, 45.5, "Gryan"),
    }
    local w = world({
      level = 12, class = "WARRIOR", race = "Human", faction = "Alliance",
      mapID = DUST, x = 66.3, y = 45.5, completed = {}, onQuest = {},
    })
    local full = ns.Planner.chainShare(base, w)
    local gone = ns.Planner.chainShare(leaves, w)
    local high = ns.Planner.chainShare(over, w)
    H.isTrue(full > 0)
    H.isTrue(gone < full * 0.5, string.format("zone leave %.0f should be << full %.0f", gone, full))
    H.isTrue(high < full * 0.4, string.format("over-level %.0f should be << full %.0f", high, full))
  end)

  H.it("does not let chain value override a nearby required step", function()
    local optionalChain = {
      id = "opt-a", kind = "accept", quest = 91021, title = "Optional chain", qlevel = 35,
      optional = true, chainRestXP = 50000, chainLength = 6, chainIndex = 1,
      where = loc(66.1, 46.1, "Guard Byron"),
    }
    local required = {
      id = "req-a", kind = "accept", quest = 91022, title = "Mudrock Soup and Bugs", qlevel = 35,
      where = loc(66.3, 45.5, "Morgan Stern"),
    }
    local w = world({
      level = 34, class = "ROGUE", race = "Human", faction = "Alliance",
      mapID = DUST, x = 66.31, y = 45.38, completed = {}, onQuest = {},
    })
    local r = ns.Engine.resolve(guide({ optionalChain, required }), w, progress())
    H.eq(r.current.id, "req-a")
  end)
end)
