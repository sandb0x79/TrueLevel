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
    for i = 1, #clusters do
      H.eq(clusters[i].mapID, 1445)
      H.isTrue(clusters[i].r >= ns.Areas.MIN_AREA_R, "Mudrock coast should be an area, r=" .. tostring(clusters[i].r))
      -- Coast north of the island, not the inn (~66.3, 45.5).
      H.isTrue(clusters[i].y < 44, "cluster y=" .. tostring(clusters[i].y) .. " looks like Theramore town")
    end
    H.isTrue(ns.Areas.isSpread(clusters))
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
