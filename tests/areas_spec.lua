local H = arg.harness
local ns = TrueLevel

local function world(extra)
  local w = {
    level = 34,
    class = "ROGUE",
    race = "Human",
    faction = "Alliance",
    mapID = 1445,
    zone = "Dustwallow Marsh",
    x = 65.85,
    y = 46.00,
    onQuest = {},
    completed = {},
  }
  if extra then
    for k, v in pairs(extra) do
      w[k] = v
    end
  end
  return w
end

H.describe("area clustering", function()
  H.it("keeps a tight group as one circle", function()
    local pts = {
      { x = 50.0, y = 50.0 },
      { x = 50.4, y = 50.2 },
      { x = 49.7, y = 49.8 },
    }
    local c = ns.Areas.clusterPoints(pts)
    H.eq(#c, 1)
    H.isTrue(c[1].r >= ns.Areas.PAD)
    H.isTrue(c[1].r < 5, "tight group should stay one small blob, r=" .. tostring(c[1].r))
  end)

  H.it("splits two far camps into at most 3 clusters", function()
    local pts = {}
    for i = 1, 6 do
      pts[#pts + 1] = { x = 12 + i * 0.2, y = 18 }
    end
    for i = 1, 6 do
      pts[#pts + 1] = { x = 78 + i * 0.2, y = 82 }
    end
    local c = ns.Areas.clusterPoints(pts)
    H.isTrue(#c >= 2 and #c <= 3, "got " .. #c)
    local sawSW, sawNE
    for i = 1, #c do
      if c[i].x < 25 and c[i].y < 30 then
        sawSW = true
      end
      if c[i].x > 70 and c[i].y > 70 then
        sawNE = true
      end
    end
    H.isTrue(sawSW, "expected south-west camp")
    H.isTrue(sawNE, "expected north-east camp")
  end)

  H.it("clusters Mudrock tongues on Dustwallow, not a single Theramore pin", function()
    local w = world()
    local clusters = ns.Areas.clustersForQuest(1204, w)
    H.isTrue(#clusters >= 1, "expected at least one Dustwallow cluster")
    H.isTrue(#clusters <= 3)
    -- The fit subset can be one small circle and still is an area (see
    -- Areas.isAreaObjective): since recorded spawns, a Mudrock Tortoise
    -- sighting at 61.3,20.9 is the easiest band at 34. The full set decides.
    local all = ns.Areas.allClustersForQuest(1204, w)
    H.isTrue(ns.Areas.isSpread(all), "Mudrock coast should be an area")
    local maxR = 0
    for i = 1, #all do
      maxR = math.max(maxR, all[i].r or 0)
    end
    H.isTrue(maxR >= ns.Areas.MIN_AREA_R, "largest cluster r=" .. tostring(maxR))
    for i = 1, #clusters do
      H.eq(clusters[i].mapID, 1445)
      -- Coast north of the island, not the inn (~66.3, 45.5).
      H.isTrue(clusters[i].y < 44, "cluster y=" .. tostring(clusters[i].y) .. " looks like Theramore town")
    end
  end)
end)

H.describe("nearest-edge arrow target", function()
  H.it("aims at the circle point closest to the player", function()
    local clusters = { ns.Areas.packCluster(1445, 50, 50, 10) }
    local e = ns.Areas.nearestEdge(clusters, 50, 80, 1445)
    H.notNil(e)
    H.isFalse(e.inside and true or false)
    H.isTrue(math.abs(e.x - 50) < 0.2, "x=" .. tostring(e.x))
    H.isTrue(math.abs(e.y - 60) < 0.2, "y=" .. tostring(e.y))
  end)

  H.it("marks In area and keeps the player as the target once inside", function()
    local clusters = { ns.Areas.packCluster(1445, 50, 50, 10) }
    local e = ns.Areas.nearestEdge(clusters, 50, 52, 1445)
    H.notNil(e)
    H.isTrue(e.inside)
    H.eq(e.x, 50)
    H.eq(e.y, 52)
    H.isTrue(ns.Areas.inArea(clusters, 50, 52, 1445))
  end)

  H.it("lets the planner prefer the cluster on the heading", function()
    local clusters = {
      ns.Areas.packCluster(1445, 20, 20, 4),
      ns.Areas.packCluster(1445, 80, 80, 4),
    }
    local near = ns.Areas.chooseCluster(clusters, 22, 30, 1445)
    H.eq(near.x, 20)
    local via = ns.Areas.chooseCluster(clusters, 50, 50, 1445, { x = 80, y = 80 })
    H.eq(via.x, 80)
  end)

  H.it("Mudrock from Theramore inn aims at the coast edge, not Morgan Stern", function()
    local w = world()
    local step = {
      id = "a30-1204-c",
      kind = "complete",
      quest = 1204,
      title = "Mudrock Soup and Bugs",
      where = { mapID = 1445, map = "Dustwallow Marsh", x = 66.3, y = 45.5, npc = "Morgan Stern" },
    }
    local aimed = ns.Areas.applyToStep(step, w)
    H.isTrue(aimed.areaKind == "area")
    H.isTrue(aimed.where.y < 45, "edge y=" .. tostring(aimed.where.y) .. " still at the inn")
    H.isFalse(aimed.inArea and true or false)
    H.neq(string.format("%.1f,%.1f", aimed.where.x, aimed.where.y), "66.3,45.5")
  end)
end)

H.describe("pin pool cleanup on step change", function()
  H.it("uses pins for pickups and areas for spread loot, then clears", function()
    ns.Areas.clearOverlay()
    local accept = {
      id = "a30-1204-a",
      kind = "accept",
      quest = 1204,
      where = { mapID = 1445, x = 66.3, y = 45.5, npc = "Morgan Stern" },
    }
    local complete = {
      id = "a30-1204-c",
      kind = "complete",
      quest = 1204,
      title = "Mudrock Soup and Bugs",
      where = { mapID = 1445, x = 62.0, y = 22.0 },
    }
    local w = world({
      onQuest = {
        [1204] = { complete = false, objectives = { { text = "Forked Mudrock Tongue: 0/8", numFulfilled = 0, numRequired = 8 } } },
      },
    })

    local p1 = ns.Areas.applyOverlay(accept, w)
    H.eq(p1.pinUsed, 1)
    H.eq(p1.areaUsed, 0)
    H.eq(p1.pins[1].x, 66.3)
    local cap = p1.pinCap
    local acceptKey = p1.key
    H.isTrue(cap >= 1)

    local p2 = ns.Areas.applyOverlay(complete, w)
    H.eq(p2.pinUsed, 0, "loot objective must not keep the inn pin")
    H.isTrue(p2.areaUsed >= 1, "expected area blobs")
    H.eq(p2.pinCap, cap, "pool must reuse, not grow after hide")
    H.neq(p2.key, acceptKey)

    local p3 = ns.Areas.applyOverlay(nil, w)
    H.eq(p3.pinUsed, 0)
    H.eq(p3.areaUsed, 0)
    H.eq(p3.key, "")
    H.eq(p3.pinCap, cap)

    -- Skip / turn-in / abandon all go through applyOverlay with the next
    -- step or nil. A talk-to complete is still a pin, not an area.
    local deserters = {
      id = "a30-1286-c",
      kind = "complete",
      quest = 1286,
      where = { mapID = 1445, x = 36.1, y = 54.3, npc = "Balos Jacken" },
    }
    local p4 = ns.Areas.applyOverlay(deserters, w)
    H.eq(p4.pinUsed, 1)
    H.eq(p4.areaUsed, 0)
  end)

  H.it("arrow caption is In area once the player is inside a cluster", function()
    local step = {
      kind = "complete",
      quest = 1204,
      title = "Mudrock Soup and Bugs",
      inArea = true,
      where = { mapID = 1445, x = 63.3, y = 37.1 },
    }
    H.eq(ns.Display.arrowObjective(step, world()), "In area")
    local hint = ns.Display.whereHint(step, world({ x = 63.3, y = 37.1 }))
    H.isTrue(hint:find("In area", 1, true) ~= nil, hint)
  end)

  H.it("fills map-pin and area-highlight settings for existing accounts", function()
    TrueLevelAccountDB = { schema = 1, settings = { locked = true } }
    TrueLevelCharDB = {}
    ns.Progress.load()
    H.isTrue(TrueLevelAccountDB.settings.showMapPins)
    H.isTrue(TrueLevelAccountDB.settings.showAreaHighlights)
    H.eq(TrueLevelAccountDB.settings.areaOpacity, 0.35)
  end)
end)

-- 0.14.1 area circles honour "Max mob level above you". Quest 605 Singing
-- Blue Shards: Crystal Spine (35) camps in the north, Cold Eye (40),
-- Thrashtail (42) and Ironjaw (44) further south. Seen live at level 34
-- standing at 33.5,54.3: "In area" on a giant 37,45 ring with no fitting mobs.
local function withMobCap(cap, fn)
  local prevAccount, prevNs = TrueLevelAccountDB, ns.accountDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  if cap then
    ns.Settings.set("overMobLevel", cap)
  end
  local ok, err = pcall(fn)
  TrueLevelAccountDB = prevAccount
  ns.accountDB = prevNs
  if not ok then
    error(err, 0)
  end
end

local function stv(level)
  return world({ level = level, mapID = 1434, zone = "Stranglethorn Vale", x = 33.5, y = 54.3 })
end

local function shards()
  return { id = "q605c", kind = "complete", quest = 605, kill = true, title = "Singing Blue Shards",
    where = { mapID = 1434, map = "Stranglethorn Vale" } }
end

H.describe("0.14.1 area circles fit the mob level cap", function()
  H.it("DB rows carry creature levels and no circle mixes 35 with 44", function()
    local all = ns.Areas.allClustersForQuest(605, stv(34))
    H.isTrue(#all >= 3, "circles=" .. #all)
    for i = 1, #all do
      local c = all[i]
      H.isTrue(c.minL ~= nil and c.maxL ~= nil, "untagged circle " .. i)
      H.isTrue(c.maxL - c.minL <= ns.Areas.LEVEL_BAND, tostring(c.minL) .. "-" .. tostring(c.maxL))
      H.isFalse(c.x == 37.2 and c.y == 44.9, "the giant 37,45 ring is gone")
    end
  end)

  H.it("level 34 aims at a Crystal Spine circle, not the southern basilisks", function()
    withMobCap(nil, function()
      local cs, note = ns.Areas.clustersForQuest(605, stv(34))
      H.isTrue(#cs >= 1)
      H.isNil(note)
      -- 0.17.63: tools/spawn_refile.lua moved the north Stone Maw camp
      -- (level 32, filed on Westfall) onto Stranglethorn, so a north camp
      -- may be 32 or 35; the southern 40+ basilisks still never fit.
      for i = 1, #cs do
        H.isTrue(cs[i].minL == 35 or cs[i].minL == 32, "minL=" .. tostring(cs[i].minL))
        H.isTrue(cs[i].y < 25, "a north camp, y=" .. tostring(cs[i].y))
      end
      local st = ns.Areas.applyToStep(shards(), stv(34))
      H.eq(st.areaKind, "area")
      H.isFalse(st.inArea, "33.5,54.3 is not in a level 35 camp")
      H.isTrue(st.where.y < 25, "arrow aims north at Crystal Spine, y=" .. tostring(st.where.y))
      local ov = ns.Areas.overlayFor(st, stv(34))
      H.isTrue(#ov.areas >= 1)
      for i = 1, #ov.areas do
        H.isTrue(ov.areas[i].minL <= 35, "overlay minL=" .. tostring(ov.areas[i].minL))
      end
      local dest = ns.Display.mapDestination(st, stv(34))
      H.isTrue(dest.y < 25, "map click goes north, y=" .. tostring(dest.y))
      H.isFalse(ns.Crowd.inside(st, stv(34)), "crowd check uses the fit circles too")
    end)
  end)

  H.it("with the cap raised to +10 the nearest circle wins", function()
    withMobCap(10, function()
      local w = stv(34)
      local cs = ns.Areas.clustersForQuest(605, w)
      H.eq(#cs, #ns.Areas.allClustersForQuest(605, w))
      local best, bestEdge
      for i = 1, #cs do
        local e = math.sqrt((w.x - cs[i].x) ^ 2 + (w.y - cs[i].y) ^ 2) - cs[i].r
        if not bestEdge or e < bestEdge then
          best, bestEdge = cs[i], e
        end
      end
      local chosen = ns.Areas.chooseCluster(cs, w.x, w.y, w.mapID)
      H.isTrue(chosen == best, "nearest circle")
      H.isTrue(chosen.minL > 35, "nearest is a southern camp, minL=" .. tostring(chosen.minL))
      local st = ns.Areas.applyToStep(shards(), w)
      H.isTrue(st.where.y > 40, "arrow aims at the near southern camp, y=" .. tostring(st.where.y))
    end)
  end)

  H.it("none fit: the lowest-level circle plus a (mobs level N+) note", function()
    withMobCap(nil, function()
      local cs, note = ns.Areas.clustersForQuest(605, stv(20))
      -- 0.17.63: the lowest circle is now the level 32 Stone Maw camp.
      H.eq(#cs, 1)
      H.eq(cs[1].minL, 32)
      H.eq(note, "(mobs level 32+)")
      local st = ns.Areas.applyToStep(shards(), stv(20))
      H.eq(st.areaNote, "(mobs level 32+)")
      local hint = ns.Display.whereHint(st, stv(20))
      H.isTrue(hint:find("(mobs level 32+)", 1, true) ~= nil, hint)
    end)
  end)

  H.it("old 4-field rows still load and always fit", function()
    local cs = ns.Areas.decodeRow({ { 1434, 30, 40, 5 }, { 1434, 60, 40, 5, 50, 52 } })
    H.eq(#cs, 2)
    H.isNil(cs[1].minL)
    H.eq(cs[2].minL, 50)
    withMobCap(nil, function()
      local fit, note = ns.Areas.fitClusters(cs, { level = 10 })
      H.eq(#fit, 1)
      H.eq(fit[1].x, 30)
      H.isNil(note)
    end)
  end)

  H.it("builder: close camps of different levels stay separate circles", function()
    local pts = {}
    for i = 1, 5 do
      pts[#pts + 1] = { x = 50 + i * 0.3, y = 50, lv = 35 }
      pts[#pts + 1] = { x = 52 + i * 0.3, y = 51, lv = 44 }
    end
    local cs = ns.Areas.clusterByLevel(pts, 1434)
    H.eq(#cs, 2)
    H.isTrue(cs[1].minL ~= cs[2].minL)
    -- negative control: level-blind clustering puts them in one circle
    H.eq(#ns.Areas.clusterPoints(pts, 3, 1434), 1)
  end)

  H.it("builder: a big circle with no spawn near its middle is hollow", function()
    local ring = { x = 35, y = 30, r = 9, _pts = { { x = 27, y = 30 }, { x = 43, y = 30 } } }
    H.isTrue(ns.Areas.isHollow(ring))
    -- negative controls: a spawn in the middle, or a small circle
    local filled = { x = 35, y = 30, r = 9, _pts = { { x = 27, y = 30 }, { x = 35.5, y = 30 } } }
    H.isFalse(ns.Areas.isHollow(filled))
    local small = { x = 35, y = 30, r = 7, _pts = { { x = 29, y = 30 }, { x = 41, y = 30 } } }
    H.isFalse(ns.Areas.isHollow(small))
  end)
end)

-- 0.14.1 fix round: raw spawn arrows, learned levels and the runtime fallback
-- follow the same level rule as the circles. Fake quest 999001 kills creature
-- 900001 and 900002 on map 1434.
local function withFakeQuest(lv1, lv2, spawns1, spawns2, fn)
  local QD = ns._QD
  ns.QuestDB.ensureAreas()
  local function camp(pts)
    local list = {}
    for i = 1, #pts do
      list[i] = { pts[i][1], pts[i][2] }
    end
    return { 0, { { 1434, list } } }
  end
  local saved = { Q = QD.Q[999001], N1 = QD.N[900001], N2 = QD.N[900002], L1 = QD.Lv[900001], L2 = QD.Lv[900002] }
  QD.Q[999001] = { [17] = { 900001, 900002 } }
  QD.N[900001] = camp(spawns1)
  QD.N[900002] = camp(spawns2)
  QD.Lv[900001] = lv1
  QD.Lv[900002] = lv2
  QD.A[999001] = nil -- no baked row: the runtime fallback builds the circles
  local ok, err = pcall(fn)
  QD.Q[999001], QD.N[900001], QD.N[900002] = saved.Q, saved.N1, saved.N2
  QD.Lv[900001], QD.Lv[900002] = saved.L1, saved.L2
  QD.A[999001] = nil
  ns.QuestDB.clearMobLevelCache()
  if not ok then
    error(err, 0)
  end
end

local function fakeStep()
  return { id = "q999001c", kind = "complete", quest = 999001, kill = true, title = "Fake",
    where = { mapID = 1434, map = "Stranglethorn Vale" } }
end

local function stv34()
  return world({ level = 34, mapID = 1434, zone = "Stranglethorn Vale", x = 50, y = 50 })
end

local camp20 = { { 20, 20 }, { 21, 21 }, { 20, 22 } }
local camp70 = { { 70, 70 }, { 71, 71 }, { 70, 72 } }

H.describe("0.14.1 fix round: level fit on every arrow path", function()
  H.it("a lone unfit spawn and a fit camp elsewhere: the arrow targets the fit camp", function()
    withMobCap(nil, function()
      withFakeQuest(40, 30, { { 20, 20 } }, { { 70, 70 } }, function()
        local st = ns.Areas.applyToStep(fakeStep(), stv34())
        H.isTrue(st.preciseArrow, "single spawn arrow")
        H.eq(st.where.x, 70)
        H.eq(st.where.y, 70)
        H.isNil(st.areaNote)
      end)
    end)
  end)

  H.it("tight unfit camp plus a lone fit spawn: the centroid is not used", function()
    withMobCap(nil, function()
      withFakeQuest(40, 30, { { 20, 20 }, { 20.5, 20 }, { 20, 20.5 } }, { { 70, 70 } }, function()
        local st = ns.Areas.applyToStep(fakeStep(), stv34())
        H.eq(st.where.x, 70)
      end)
    end)
  end)

  H.it("no spawn fits: the lowest-level spawn plus the note", function()
    withMobCap(nil, function()
      withFakeQuest(40, 44, { { 20, 20 } }, { { 70, 70 } }, function()
        local st = ns.Areas.applyToStep(fakeStep(), stv34())
        H.eq(st.where.x, 20)
        H.eq(st.areaNote, "(mobs level 40+)")
      end)
    end)
  end)

  H.it("runtime fallback circles carry minL and the level fit applies", function()
    withMobCap(nil, function()
      withFakeQuest(40, 30, camp20, camp70, function()
        local all = ns.Areas.allClustersForQuest(999001, stv34())
        H.eq(#all, 2)
        for i = 1, #all do
          H.isTrue(all[i].minL ~= nil, "circle " .. i .. " has no minL")
        end
        local fit = ns.Areas.clustersForQuest(999001, stv34())
        H.eq(#fit, 1)
        H.eq(fit[1].minL, 30)
      end)
    end)
  end)

  H.it("a learned level above the baked one drops that circle only", function()
    withMobCap(nil, function()
      withFakeQuest(30, 30, camp20, camp70, function()
        H.eq(#ns.Areas.clustersForQuest(999001, stv34()), 2, "both fit before learning")
        H.isTrue(ns.QuestDB.learnMobLevel(900001, 40))
        local fit = ns.Areas.clustersForQuest(999001, stv34())
        H.eq(#fit, 1)
        H.eq(fit[1].minL, 30)
        H.isTrue(fit[1].x > 60, "only the 70,70 camp remains")
      end)
    end)
  end)
end)
