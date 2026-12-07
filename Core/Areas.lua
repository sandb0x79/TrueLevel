--[[
  Kill / loot / object spawn clustering and map overlay state.

  Build time (tools/build_areas.lua) walks creature and gameobject spawn
  coords already packed in DB/Spawns.lua (cMaNGOS primary, Questie gap-fill,
  recorded when present) and stores 1–3 compact circles per zone:

    A[questId] = { {uiMapID, x, y, r}, ... }   -- x,y,r are map percents

  Runtime: nearest-edge arrow target, in-area detection, and a pooled pin
  / area list that UI/MapOverlay.lua draws. Pins stay on single points
  (NPC pickup, turn-in, talk-to, lone object). Spread kill/loot objectives
  become filled areas, not a town pin.
]]

local ns = TrueLevel
local Areas = {}
ns.Areas = Areas

Areas.PAD = 1.8
Areas.MIN_AREA_R = 2.4
Areas.MAX_CLUSTERS = 3
Areas.MERGE_DIST = 8
Areas.ONE_CLUSTER_R = 7
Areas.DEFAULT_OPACITY = 0.35

local function round1(n)
  n = tonumber(n) or 0
  return math.floor(n * 10 + 0.5) / 10
end

local function hypot(dx, dy)
  return math.sqrt(dx * dx + dy * dy)
end

local function ptXY(p)
  if not p then
    return nil, nil
  end
  if p.x then
    return p.x, p.y
  end
  return p[1], p[2]
end

local function clusterFields(c)
  if not c then
    return nil
  end
  local ui = c.mapID or c.ui or c[1]
  local x = c.x or c[2]
  local y = c.y or c[3]
  local r = c.r or c[4]
  return ui, x, y, r
end

function Areas.packCluster(ui, x, y, r)
  return { mapID = ui, x = round1(x), y = round1(y), r = round1(r) }
end

function Areas.isSpread(clusters)
  if type(clusters) ~= "table" or #clusters == 0 then
    return false
  end
  if #clusters >= 2 then
    return true
  end
  local _, _, _, r = clusterFields(clusters[1])
  return (r or 0) >= Areas.MIN_AREA_R
end

local function centroid(group)
  local sx, sy = 0, 0
  for i = 1, #group do
    local x, y = ptXY(group[i])
    sx = sx + x
    sy = sy + y
  end
  return sx / #group, sy / #group
end

local function groupRadius(group, cx, cy)
  local r = 0
  for i = 1, #group do
    local x, y = ptXY(group[i])
    local d = hypot(x - cx, y - cy)
    if d > r then
      r = d
    end
  end
  return r + Areas.PAD
end

local function asCluster(group, ui)
  local cx, cy = centroid(group)
  local r = groupRadius(group, cx, cy)
  if r < Areas.PAD then
    r = Areas.PAD
  end
  local c = Areas.packCluster(ui, cx, cy, r)
  c._n = #group
  return c
end

local function dist2(a, b)
  local ax, ay = ptXY(a)
  local bx, by = ptXY(b)
  local dx, dy = ax - bx, ay - by
  return dx * dx + dy * dy
end

-- Deterministic k-means. Points are sorted first so the same spawn set
-- always yields the same 1–3 circles.
function Areas.clusterPoints(pts, maxK, ui)
  maxK = maxK or Areas.MAX_CLUSTERS
  if type(pts) ~= "table" or #pts == 0 then
    return {}
  end
  local list = {}
  for i = 1, #pts do
    local x, y = ptXY(pts[i])
    if x and y then
      list[#list + 1] = { x = x, y = y }
    end
  end
  if #list == 0 then
    return {}
  end
  table.sort(list, function(a, b)
    if a.x ~= b.x then
      return a.x < b.x
    end
    return a.y < b.y
  end)
  local n = #list

  local function kmeans(k)
    if k > n then
      k = n
    end
    local cents = { { x = list[1].x, y = list[1].y } }
    while #cents < k do
      local bestI, bestD = 1, -1
      for i = 1, n do
        local md = 1e18
        for c = 1, #cents do
          local d = dist2(list[i], cents[c])
          if d < md then
            md = d
          end
        end
        if md > bestD then
          bestD = md
          bestI = i
        end
      end
      cents[#cents + 1] = { x = list[bestI].x, y = list[bestI].y }
    end
    local groups
    for _ = 1, 10 do
      groups = {}
      for c = 1, k do
        groups[c] = {}
      end
      for i = 1, n do
        local bi, bd = 1, 1e18
        for c = 1, k do
          local d = dist2(list[i], cents[c])
          if d < bd then
            bd = d
            bi = c
          end
        end
        groups[bi][#groups[bi] + 1] = list[i]
      end
      for c = 1, k do
        if #groups[c] > 0 then
          local cx, cy = centroid(groups[c])
          cents[c].x = cx
          cents[c].y = cy
        end
      end
    end
    local clusters = {}
    for c = 1, k do
      if groups[c] and #groups[c] > 0 then
        clusters[#clusters + 1] = asCluster(groups[c], ui)
      end
    end
    -- Merge overlapping / nearby blobs so we stay at 1–3.
    local merged = true
    while merged do
      merged = false
      local i = 1
      while i <= #clusters do
        local j = i + 1
        while j <= #clusters do
          local d = hypot(clusters[i].x - clusters[j].x, clusters[i].y - clusters[j].y)
          local overlap = (clusters[i].r + clusters[j].r) * 0.5
          if d < Areas.MERGE_DIST or d < overlap then
            local ni = clusters[i]._n or 1
            local nj = clusters[j]._n or 1
            local wx = (clusters[i].x * ni + clusters[j].x * nj) / (ni + nj)
            local wy = (clusters[i].y * ni + clusters[j].y * nj) / (ni + nj)
            local r = math.max(clusters[i].r, clusters[j].r) + d * 0.5
            clusters[i] = Areas.packCluster(ui, wx, wy, r)
            clusters[i]._n = ni + nj
            table.remove(clusters, j)
            merged = true
          else
            j = j + 1
          end
        end
        i = i + 1
      end
    end
    while #clusters > Areas.MAX_CLUSTERS do
      table.remove(clusters)
    end
    return clusters
  end

  local one = kmeans(1)
  if n == 1 or (one[1] and one[1].r <= Areas.ONE_CLUSTER_R) then
    return one
  end
  local two = kmeans(2)
  if #two <= 1 then
    return one
  end
  local split = hypot(two[1].x - two[2].x, two[1].y - two[2].y)
  if split < 10 then
    return one
  end
  if n <= 4 or (one[1] and one[1].r <= 12) then
    return two
  end
  return kmeans(3)
end

-- Point on the circle closest to the player. Inside: the player, marked.
function Areas.nearestEdge(clusters, px, py, mapID, heading)
  if type(clusters) ~= "table" or #clusters == 0 then
    return nil
  end
  local chosen = Areas.chooseCluster(clusters, px, py, mapID, heading)
  if not chosen then
    return nil
  end
  local ui, cx, cy, r = clusterFields(chosen)
  r = r or Areas.PAD
  if not px or not py then
    return {
      mapID = ui,
      x = cx,
      y = cy,
      r = r,
      inside = false,
      cluster = chosen,
    }
  end
  local dx, dy = px - cx, py - cy
  local d = hypot(dx, dy)
  if d <= r then
    return {
      mapID = ui,
      x = px,
      y = py,
      r = r,
      inside = true,
      cluster = chosen,
    }
  end
  local t = r / d
  return {
    mapID = ui,
    x = round1(cx + dx * t),
    y = round1(cy + dy * t),
    r = r,
    inside = false,
    cluster = chosen,
  }
end

function Areas.inArea(clusters, px, py, mapID)
  local e = Areas.nearestEdge(clusters, px, py, mapID)
  return e and e.inside or false
end

function Areas.chooseCluster(clusters, px, py, mapID, heading)
  if type(clusters) ~= "table" or #clusters == 0 then
    return nil
  end
  local best, bestScore, bestInside
  for i = 1, #clusters do
    local ui, cx, cy, r = clusterFields(clusters[i])
    if not mapID or ui == mapID or not ui then
      r = r or Areas.PAD
      local d = 0
      if px and py and cx then
        d = hypot(px - cx, py - cy)
      end
      local inside = px and d <= r
      local edge = inside and 0 or math.max(0, d - r)
      local score = edge
      if heading and heading.x and cx then
        local hd = hypot((heading.x or 0) - cx, (heading.y or 0) - cy)
        score = score + 0.4 * hd
      end
      if inside then
        if not bestInside or score < (bestScore or 1e18) then
          bestInside = true
          bestScore = score
          best = clusters[i]
        end
      elseif not bestInside then
        if not bestScore or score < bestScore then
          bestScore = score
          best = clusters[i]
        end
      end
    end
  end
  if best then
    return best
  end
  -- Off-map: first cluster, planner still has a destination.
  return clusters[1]
end

local function addPacked(packed, byMap)
  if type(packed) ~= "table" then
    return
  end
  for i = 1, #packed do
    local ui = packed[i][1]
    local pts = packed[i][2]
    if ui and type(pts) == "table" then
      local bucket = byMap[ui]
      if not bucket then
        bucket = {}
        byMap[ui] = bucket
      end
      for j = 1, #pts do
        local x, y = pts[j][1], pts[j][2]
        if x and y then
          bucket[#bucket + 1] = { x = x, y = y }
        end
      end
    end
  end
end

local function addEntities(ids, lookup, byMap)
  if type(ids) ~= "table" or not lookup then
    return
  end
  for i = 1, #ids do
    local row = lookup[ids[i]]
    if row and row[2] then
      addPacked(row[2], byMap)
    end
  end
end

function Areas.pointsByMapForQuest(id, Q, N, O, I)
  Q = Q or (ns._QD and ns._QD.Q)
  N = N or (ns._QD and ns._QD.N)
  O = O or (ns._QD and ns._QD.O)
  I = I or (ns._QD and ns._QD.I)
  if not Q or not id then
    return {}
  end
  local q = Q[id]
  if not q then
    return {}
  end
  local byMap = {}
  addEntities(q[17], N, byMap)
  addEntities(q[18], O, byMap)
  if type(q[19]) == "table" and I then
    local npcIds, objIds = {}, {}
    for i = 1, #q[19] do
      local drop = I[q[19][i]]
      if drop then
        local npcs, objs = drop[1], drop[2]
        if type(npcs) == "table" then
          for j = 1, #npcs do
            npcIds[#npcIds + 1] = npcs[j]
          end
        end
        if type(objs) == "table" then
          for j = 1, #objs do
            objIds[#objIds + 1] = objs[j]
          end
        end
      end
    end
    addEntities(npcIds, N, byMap)
    addEntities(objIds, O, byMap)
  end
  return byMap
end

local function pickMaps(byMap, zone)
  local maps = {}
  for ui, pts in pairs(byMap) do
    maps[#maps + 1] = { ui = ui, n = #pts }
  end
  if #maps == 0 then
    return byMap
  end
  -- A globally-dropped item (spring water, vendor junk) lights up every
  -- zone. Keep the quest's own map, or the three busiest maps.
  if zone and zone ~= 0 and byMap[zone] then
    return { [zone] = byMap[zone] }
  end
  if #maps <= 3 then
    return byMap
  end
  table.sort(maps, function(a, b)
    if a.n ~= b.n then
      return a.n > b.n
    end
    return a.ui < b.ui
  end)
  local keep = {}
  for i = 1, 3 do
    keep[maps[i].ui] = byMap[maps[i].ui]
  end
  return keep
end

function Areas.computeAreas(Q, N, O, I)
  Q = Q or (ns._QD and ns._QD.Q)
  local A = {}
  if type(Q) ~= "table" then
    return A
  end
  for id, q in pairs(Q) do
    local byMap = pickMaps(Areas.pointsByMapForQuest(id, Q, N, O, I), q and q[6])
    local row
    for ui, pts in pairs(byMap) do
      local clusters = Areas.clusterPoints(pts, Areas.MAX_CLUSTERS, ui)
      if Areas.isSpread(clusters) then
        row = row or {}
        for i = 1, #clusters do
          local c = clusters[i]
          row[#row + 1] = { c.mapID, c.x, c.y, c.r }
        end
      end
    end
    if row then
      A[id] = row
    end
  end
  return A
end

function Areas.decodeRow(row)
  if type(row) ~= "table" then
    return {}
  end
  local out = {}
  for i = 1, #row do
    local c = row[i]
    if type(c) == "table" then
      out[#out + 1] = Areas.packCluster(c[1] or c.mapID, c[2] or c.x, c[3] or c.y, c[4] or c.r)
    end
  end
  return out
end

function Areas.spawnPointsForQuest(id, world)
  local byMap = Areas.pointsByMapForQuest(id)
  local list = {}
  local prefer = world and world.mapID
  if prefer and byMap[prefer] then
    for i = 1, #byMap[prefer] do
      local p = byMap[prefer][i]
      list[#list + 1] = { mapID = prefer, x = p.x, y = p.y }
    end
    return list
  end
  for ui, pts in pairs(byMap) do
    for i = 1, #pts do
      list[#list + 1] = { mapID = ui, x = pts[i].x, y = pts[i].y }
    end
  end
  return list
end

function Areas.clustersForQuest(id, world)
  if not id then
    return {}
  end
  if ns.QuestDB and ns.QuestDB.ensureAreas then
    ns.QuestDB.ensureAreas()
  end
  local A = ns._QD and ns._QD.A
  local clusters
  if A and A[id] then
    clusters = Areas.decodeRow(A[id])
  else
    local byMap = Areas.pointsByMapForQuest(id)
    clusters = {}
    for ui, pts in pairs(byMap) do
      local cs = Areas.clusterPoints(pts, Areas.MAX_CLUSTERS, ui)
      for i = 1, #cs do
        clusters[#clusters + 1] = cs[i]
      end
    end
  end
  if world and world.mapID then
    local same = {}
    for i = 1, #clusters do
      if clusters[i].mapID == world.mapID then
        same[#same + 1] = clusters[i]
      end
    end
    if #same > 0 then
      return same
    end
  end
  return clusters
end

function Areas.isAreaObjective(step, world)
  if not step then
    return false
  end
  if step.areaKind == "area" and step.area and Areas.isSpread(step.area) then
    return true
  end
  local kind = step.kind
  if kind ~= "complete" and kind ~= "use" then
    return false
  end
  if step.quest and ns.QuestDB and ns.QuestDB.talkToOtherNpc and ns.QuestDB.talkToOtherNpc(step.quest) then
    return false
  end
  local clusters = step.area or (step.quest and Areas.clustersForQuest(step.quest, world))
  return Areas.isSpread(clusters)
end

local function copyStep(st)
  local n = {}
  for k, v in pairs(st) do
    n[k] = v
  end
  return n
end

local function cloneWhere(src)
  local where = {}
  if src then
    for k, v in pairs(src) do
      where[k] = v
    end
  end
  return where
end

local function leakedMap(step, world, targetMap)
  local mapID = world and world.mapID
  local playerMap = mapID
  if ns.Planner and ns.Planner.zoneMapID then
    playerMap = ns.Planner.zoneMapID(mapID) or mapID
  end
  local curatedMap = step.where and step.where.mapID
  return targetMap and playerMap and targetMap ~= playerMap
    and curatedMap and curatedMap == playerMap
end

-- Attach area circles and aim `where` at the nearest spawn / cluster edge.
-- Hand-entered complete pins are replaced with cMaNGOS creature/object
-- spawns when those exist. No-spawn completes are marked unverified so
-- they cannot drive a precise 0-yd arrow.
function Areas.applyToStep(step, world, headingWhere)
  if not step then
    return step
  end
  if step.kind ~= "complete" and step.kind ~= "use" then
    return step
  end
  if step.quest and ns.QuestDB and ns.QuestDB.talkToOtherNpc and ns.QuestDB.talkToOtherNpc(step.quest) then
    return step
  end

  if step.quest and ns.QuestDB and ns.QuestDB.isCraftedObjective and ns.QuestDB.isCraftedObjective(step.quest) then
    local copy = copyStep(step)
    copy.crafted = true
    copy.optional = true
    copy.locationUnverified = false
    copy.preciseArrow = false
    local itemId = ns.QuestDB.craftedObjectiveItem(step.quest)
    copy.itemId = itemId or copy.itemId
    if itemId then
      copy.text = ns.QuestDB.craftText(itemId)
    end
    local ah = ns.QuestDB.pickAuctioneer and ns.QuestDB.pickAuctioneer(world)
    if ah and ah.where then
      copy.where = ah.where
    else
      local where = cloneWhere(copy.where)
      where.x = nil
      where.y = nil
      where.npc = nil
      copy.where = where
      copy.locationUnverified = true
    end
    copy.area = nil
    copy.areaKind = nil
    return copy
  end

  local pts = Areas.spawnPointsForQuest(step.quest, world)
  local clusters = Areas.clustersForQuest(step.quest, world)

  if #pts == 0 then
    local kill = step.kill
      or (ns.QuestDB and ns.QuestDB.isKillLootObjective
        and ns.QuestDB.isKillLootObjective(step.quest))
    if not kill then
      -- Vendor / talk / hand-in-at-giver completes keep the curated pin.
      return step
    end
    local copy = copyStep(step)
    copy.locationUnverified = true
    copy.preciseArrow = false
    copy.area = nil
    copy.areaKind = nil
    local where = cloneWhere(copy.where)
    -- Keep the zone name; drop a fake kill pin so the arrow cannot sit at 0 yd.
    where.x = nil
    where.y = nil
    if where.coordsVerified ~= true then
      where.npc = nil
    end
    copy.where = where
    return copy
  end

  if #pts == 1 then
    local p = pts[1]
    if leakedMap(step, world, p.mapID) then
      return step
    end
    local copy = copyStep(step)
    local where = cloneWhere(copy.where)
    where.mapID = p.mapID or where.mapID
    where.x = p.x
    where.y = p.y
    where.coordsVerified = true
    if (not where.map or where.map == "") and ns.QuestDB then
      where.map = ns.QuestDB.mapName(where.mapID)
    end
    copy.where = where
    copy.singleSpawn = true
    copy.locationUnverified = false
    copy.preciseArrow = true
    copy.area = nil
    copy.areaKind = nil
    return copy
  end

  if not Areas.isSpread(clusters) then
    -- Tight multi-spawn: centroid of the spawn set, not the guide pin.
    local p = pts[1]
    local sx, sy, n = 0, 0, 0
    local ui = p and p.mapID
    for i = 1, #pts do
      if pts[i].x then
        sx = sx + pts[i].x
        sy = sy + pts[i].y
        n = n + 1
        ui = pts[i].mapID or ui
      end
    end
    if n == 0 or leakedMap(step, world, ui) then
      return step
    end
    local copy = copyStep(step)
    local where = cloneWhere(copy.where)
    where.mapID = ui or where.mapID
    where.x = math.floor((sx / n) * 10 + 0.5) / 10
    where.y = math.floor((sy / n) * 10 + 0.5) / 10
    where.coordsVerified = true
    if (not where.map or where.map == "") and ns.QuestDB then
      where.map = ns.QuestDB.mapName(where.mapID)
    end
    copy.where = where
    copy.locationUnverified = false
    copy.preciseArrow = true
    return copy
  end

  local copy = copyStep(step)
  copy.area = clusters
  copy.areaKind = "area"
  copy.locationUnverified = false
  local px = world and world.x
  local py = world and world.y
  local mapID = world and world.mapID
  local edge = Areas.nearestEdge(clusters, px, py, mapID, headingWhere)
  if edge then
    if leakedMap(step, world, edge.mapID) then
      return step
    end
    local where = cloneWhere(copy.where)
    where.mapID = edge.mapID or where.mapID
    where.x = edge.x
    where.y = edge.y
    where.coordsVerified = true
    if (not where.map or where.map == "") and ns.QuestDB then
      where.map = ns.QuestDB.mapName(where.mapID)
    end
    copy.where = where
    copy.inArea = edge.inside and true or false
  end
  return copy
end

function Areas.overlayFor(step, world)
  local pins, areas = {}, {}
  if not step then
    return { pins = pins, areas = areas, key = "" }
  end
  local pinsOn = true
  local areasOn = true
  if ns.Settings and ns.Settings.get then
    pinsOn = ns.Settings.get("showMapPins") ~= false
    areasOn = ns.Settings.get("showAreaHighlights") ~= false
  end
  if Areas.isAreaObjective(step, world) then
    local clusters = step.area
    if not clusters or #clusters == 0 then
      clusters = Areas.clustersForQuest(step.quest, world)
    end
    if areasOn then
      for i = 1, #clusters do
        areas[#areas + 1] = clusters[i]
      end
    end
  else
    local w = step.where
    if pinsOn and w and w.x then
      pins[#pins + 1] = {
        mapID = w.mapID,
        x = w.x,
        y = w.y,
        kind = step.kind,
      }
    end
  end
  local key = tostring(step.id or "") .. ":" .. tostring(step.kind or "") .. ":" .. tostring(step.quest or "")
  return { pins = pins, areas = areas, key = key }
end

-- One pooled overlay state. Frames in MapOverlay reuse these slots.
Areas.pool = {
  pins = {},
  areas = {},
  pinUsed = 0,
  areaUsed = 0,
  pinCap = 0,
  areaCap = 0,
  key = "",
}

function Areas.applyOverlay(step, world)
  local ov = Areas.overlayFor(step, world)
  local p = Areas.pool
  for i = 1, #ov.pins do
    p.pins[i] = ov.pins[i]
  end
  for i = #ov.pins + 1, p.pinCap do
    p.pins[i] = nil
  end
  for i = 1, #ov.areas do
    p.areas[i] = ov.areas[i]
  end
  for i = #ov.areas + 1, p.areaCap do
    p.areas[i] = nil
  end
  p.pinUsed = #ov.pins
  p.areaUsed = #ov.areas
  if p.pinUsed > p.pinCap then
    p.pinCap = p.pinUsed
  end
  if p.areaUsed > p.areaCap then
    p.areaCap = p.areaUsed
  end
  p.key = ov.key
  p.activePins = ov.pins
  p.activeAreas = ov.areas
  return p
end

function Areas.clearOverlay()
  return Areas.applyOverlay(nil, nil)
end

function Areas.aimStep(step, world, headingWhere)
  if not step or not step.area then
    return step
  end
  local px = world and world.x
  local py = world and world.y
  local edge = Areas.nearestEdge(step.area, px, py, world and world.mapID, headingWhere)
  if not edge then
    return step
  end
  step.where = step.where or {}
  step.where.mapID = edge.mapID or step.where.mapID
  step.where.x = edge.x
  step.where.y = edge.y
  step.inArea = edge.inside and true or false
  return step
end
