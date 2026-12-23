--[[
  Kill / loot / object spawn clustering and map overlay state.

  Build time (tools/build_areas.lua) walks creature and gameobject spawn
  coords already packed in DB/Spawns.lua (cMaNGOS primary, Questie gap-fill,
  recorded when present) and stores 1–3 compact circles per zone:

    A[questId] = { {uiMapID, x, y, r, minL, maxL}, ... }   -- x,y,r map %

  0.14.1: each circle carries the min and max level of the creatures it
  was built from (DB/MobLevels.lua), creatures more than LEVEL_BAND levels
  apart never share a circle, and a circle past MAX_R with no spawn near
  its middle (a hollow ring around two camps) splits instead.
  Old 4-field rows still load; their circles simply carry no level.
  At runtime Areas.fitClusters keeps only circles the player can fight
  (the "Max mob level above you" setting).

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
Areas.MAX_R = 8 -- 0.14.1: past this radius a circle needs a spawn near its middle
Areas.CORE = 0.4 -- 0.14.1: "near its middle" = within CORE * r of the center
Areas.LEVEL_BAND = 3 -- 0.14.1: creatures further apart in level get separate circles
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

function Areas.packCluster(ui, x, y, r, minL, maxL)
  return {
    mapID = ui,
    x = round1(x),
    y = round1(y),
    r = round1(r),
    minL = tonumber(minL),
    maxL = tonumber(maxL),
  }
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

-- Lowest and highest creature level among a group of points (nil when
-- none of them carry a level, e.g. gameobjects).
local function groupLevels(group)
  local lo, hi
  for i = 1, #group do
    local lv = group[i].lv
    if lv then
      if not lo or lv < lo then
        lo = lv
      end
      if not hi or lv > hi then
        hi = lv
      end
    end
  end
  return lo, hi
end

local function asCluster(group, ui)
  local cx, cy = centroid(group)
  local r = groupRadius(group, cx, cy)
  if r < Areas.PAD then
    r = Areas.PAD
  end
  local lo, hi = groupLevels(group)
  local c = Areas.packCluster(ui, cx, cy, r, lo, hi)
  c._n = #group
  c._pts = group
  return c
end

-- 0.14.1: a big circle with no spawn near its center is a centroid ring
-- drawn around separate camps; the player standing in its middle sees
-- "In area" with nothing to kill. Such a circle splits instead.
function Areas.isHollow(c)
  if not c or not c._pts or (c.r or 0) <= Areas.MAX_R then
    return false
  end
  local core = c.r * Areas.CORE
  for i = 1, #c._pts do
    local x, y = ptXY(c._pts[i])
    if hypot(x - c.x, y - c.y) <= core then
      return false
    end
  end
  return true
end

local function concat(a, b)
  local out = {}
  for i = 1, #a do
    out[#out + 1] = a[i]
  end
  for i = 1, #b do
    out[#out + 1] = b[i]
  end
  return out
end

local function dist2(a, b)
  local ax, ay = ptXY(a)
  local bx, by = ptXY(b)
  local dx, dy = ax - bx, ay - by
  return dx * dx + dy * dy
end

-- Deterministic k-means. Points are sorted first so the same spawn set
-- always yields the same 1–3 circles.
function Areas.clusterPoints(pts, maxK, ui, depth)
  maxK = maxK or Areas.MAX_CLUSTERS
  if type(pts) ~= "table" or #pts == 0 then
    return {}
  end
  local list = {}
  for i = 1, #pts do
    local x, y = ptXY(pts[i])
    if x and y then
      list[#list + 1] = { x = x, y = y, lv = pts[i].lv }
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
          local union = (d < Areas.MERGE_DIST or d < overlap)
            and asCluster(concat(clusters[i]._pts, clusters[j]._pts), ui)
          -- 0.14.1: never merge into a giant circle whose middle has no
          -- spawns; two honest circles beat one that swallows a road.
          if union and not Areas.isHollow(union) then
            clusters[i] = union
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

  local function pick()
    local one = kmeans(1)
    if n == 1 or (one[1] and one[1].r <= Areas.ONE_CLUSTER_R) then
      return one
    end
    local two = kmeans(2)
    if #two <= 1 then
      return one
    end
    local split = hypot(two[1].x - two[2].x, two[1].y - two[2].y)
    if split < 10 and not Areas.isHollow(one[1]) then
      return one
    end
    if n <= 4 or (one[1] and one[1].r <= 12) then
      return two
    end
    return kmeans(3)
  end

  -- 0.14.1: a hollow circle is re-clustered on its own points
  -- (depth-limited) instead of drawing one giant centroid ring.
  local out = {}
  local result = pick()
  depth = depth or 0
  for i = 1, #result do
    local c = result[i]
    if Areas.isHollow(c) and #c._pts >= 2 and #c._pts < n and depth < 3 then
      local parts = Areas.clusterPoints(c._pts, maxK, ui, depth + 1)
      for j = 1, #parts do
        out[#out + 1] = parts[j]
      end
    else
      out[#out + 1] = c
    end
  end
  return out
end

-- 0.14.1: split a spawn set into level bands (creatures within LEVEL_BAND
-- levels of the band's lowest share a band; points without a level form
-- their own band), then cluster each band on its own so a circle never
-- mixes a level 35 camp with a level 44 one.
function Areas.levelBands(pts)
  local byLevel, noLevel, levels = {}, {}, {}
  for i = 1, #pts do
    local lv = pts[i].lv
    if lv then
      if not byLevel[lv] then
        byLevel[lv] = {}
        levels[#levels + 1] = lv
      end
      local b = byLevel[lv]
      b[#b + 1] = pts[i]
    else
      noLevel[#noLevel + 1] = pts[i]
    end
  end
  table.sort(levels)
  local bands, cur, floorLv = {}, nil, nil
  for i = 1, #levels do
    local lv = levels[i]
    if not cur or lv - floorLv > Areas.LEVEL_BAND then
      cur = {}
      bands[#bands + 1] = cur
      floorLv = lv
    end
    for j = 1, #byLevel[lv] do
      cur[#cur + 1] = byLevel[lv][j]
    end
  end
  if #noLevel > 0 then
    bands[#bands + 1] = noLevel
  end
  return bands
end

function Areas.clusterByLevel(pts, ui)
  local out = {}
  local bands = Areas.levelBands(pts)
  for b = 1, #bands do
    local cs = Areas.clusterPoints(bands[b], Areas.MAX_CLUSTERS, ui)
    for i = 1, #cs do
      out[#out + 1] = cs[i]
    end
  end
  return out
end

-- 0.14.1 level fit. Highest mob level the player should take on: player
-- level plus the "Max mob level above you" setting. Nil without a level.
function Areas.levelCap(world)
  local level = world and tonumber(world.level)
  if not level then
    return nil
  end
  local over = 2
  if ns.Planner and ns.Planner.overMobLevelLimit then
    over = ns.Planner.overMobLevelLimit()
  end
  return level + over
end

-- A spawn's level: the learned (seen in game) level when higher than the
-- baked DB level. Nil when neither is known.
local function pointLevel(p)
  local lv = p.lv
  local learned = p.id and ns.QuestDB and ns.QuestDB.learnedMobLevel and ns.QuestDB.learnedMobLevel(p.id)
  if learned and (not lv or learned > lv) then
    lv = learned
  end
  return lv
end

-- Circles do not record creature ids, so learned levels are applied by
-- re-reading the objective's spawn points: a circle's minL becomes the
-- lowest effective level of the points inside it when that is higher than
-- the baked minL. A point with no known level keeps the baked value.
-- Returns copies; the stored rows are never touched.
function Areas.applyLearnedLevels(clusters, questId)
  if not questId or not (ns.QuestDB and ns.QuestDB.learnedMobLevel) then
    return clusters
  end
  local byMap = Areas.pointsByMapForQuest(questId)
  local out = {}
  for i = 1, #clusters do
    local c = clusters[i]
    local ui, cx, cy, r = clusterFields(c)
    local pts = byMap[ui]
    local newMin
    if pts and c.minL and cx then
      r = r or Areas.PAD
      for j = 1, #pts do
        local p = pts[j]
        if hypot(p.x - cx, p.y - cy) <= r + 0.01 then
          local lv = pointLevel(p) or 0
          if not newMin or lv < newMin then
            newMin = lv
          end
        end
      end
    end
    if newMin and newMin > c.minL then
      local n = {}
      for k, v in pairs(c) do
        n[k] = v
      end
      n.minL = newMin
      if n.maxL and n.maxL < newMin then
        n.maxL = newMin
      end
      c = n
    end
    out[#out + 1] = c
  end
  return out
end

-- The one place that decides which of an objective's circles count.
-- Keeps circles whose lowest mob fits (minL <= cap; a circle with no level
-- always fits), lowest level first so a tie or an off-map pick lands on
-- the easiest camp. When none fit: only the lowest-level circle, plus a
-- note "(mobs level N+)". Returns clusters, note.
function Areas.fitClusters(clusters, world, questId)
  if type(clusters) ~= "table" or #clusters == 0 then
    return clusters, nil
  end
  local cap = Areas.levelCap(world)
  if not cap then
    return clusters, nil
  end
  clusters = Areas.applyLearnedLevels(clusters, questId)
  local fit = {}
  for i = 1, #clusters do
    local m = clusters[i].minL
    if not m or m <= cap then
      fit[#fit + 1] = clusters[i]
    end
  end
  local function lower(a, b)
    return (a.minL or 0) < (b.minL or 0)
  end
  if #fit > 0 then
    -- Stable lowest-first: insertion sort keeps the stored order on ties.
    for i = 2, #fit do
      local v, j = fit[i], i - 1
      while j >= 1 and lower(v, fit[j]) do
        fit[j + 1] = fit[j]
        j = j - 1
      end
      fit[j + 1] = v
    end
    return fit, nil
  end
  local low = clusters[1]
  for i = 2, #clusters do
    if lower(clusters[i], low) then
      low = clusters[i]
    end
  end
  local fmt = (ns.L and ns.L["MOBS_LEVEL_UP"]) or "(mobs level %d+)"
  return { low }, string.format(fmt, low.minL)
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

local function addPacked(packed, byMap, lv, npcId)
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
          bucket[#bucket + 1] = { x = x, y = y, lv = lv, id = npcId }
        end
      end
    end
  end
end

-- levels: DB/MobLevels.lua (Lv[npcId]=level) for creatures, nil for objects.
local function addEntities(ids, lookup, byMap, levels)
  if type(ids) ~= "table" or not lookup then
    return
  end
  for i = 1, #ids do
    local row = lookup[ids[i]]
    if row and row[2] then -- spawn-read: kill-area circles of objective mobs
      local lv = levels and tonumber(levels[ids[i]]) or nil
      addPacked(row[2], byMap, lv, levels and ids[i] or nil) -- spawn-read: kill-area circles
    end
  end
end

function Areas.pointsByMapForQuest(id, Q, N, O, I, Lv)
  Q = Q or (ns._QD and ns._QD.Q)
  N = N or (ns._QD and ns._QD.N)
  O = O or (ns._QD and ns._QD.O)
  I = I or (ns._QD and ns._QD.I)
  Lv = Lv or (ns._QD and ns._QD.Lv)
  if not Q or not id then
    return {}
  end
  local q = Q[id]
  if not q then
    return {}
  end
  -- 0.16.2: one re-plan built the same quest's point list about four times
  -- over (88 builds, 24 quests). Inside a resolve the default-DB answer is
  -- kept per quest id. Callers only read the lists (they copy before
  -- changing anything), so sharing one table is safe.
  local QD = ns._QD
  local memo = QD and Q == QD.Q and N == QD.N and O == QD.O and I == QD.I and Lv == QD.Lv
    and ns.Util.memo("pointsByMap") or nil
  if memo and memo[id] then
    return memo[id]
  end
  local byMap = {}
  addEntities(q[17], N, byMap, Lv)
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
    addEntities(npcIds, N, byMap, Lv)
    addEntities(objIds, O, byMap)
  end
  if memo then
    memo[id] = byMap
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

-- Is this spawn set spread at all? Decided level-blind (as before 0.14.1)
-- so a tight camp of mixed levels stays a precise pin, not an area.
local function mapClusters(pts, ui)
  if not Areas.isSpread(Areas.clusterPoints(pts, Areas.MAX_CLUSTERS, ui)) then
    return nil
  end
  return Areas.clusterByLevel(pts, ui)
end

function Areas.computeAreas(Q, N, O, I, Lv)
  Q = Q or (ns._QD and ns._QD.Q)
  local A = {}
  if type(Q) ~= "table" then
    return A
  end
  for id, q in pairs(Q) do
    local byMap = pickMaps(Areas.pointsByMapForQuest(id, Q, N, O, I, Lv), q and q[6])
    local row
    for ui, pts in pairs(byMap) do
      local clusters = mapClusters(pts, ui)
      if clusters then
        row = row or {}
        for i = 1, #clusters do
          local c = clusters[i]
          row[#row + 1] = { c.mapID, c.x, c.y, c.r, c.minL, c.maxL }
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
      -- 0.14.1 rows add minL, maxL; old 4-field rows load with no level.
      out[#out + 1] = Areas.packCluster(c[1] or c.mapID, c[2] or c.x, c[3] or c.y, c[4] or c.r,
        c[5] or c.minL, c[6] or c.maxL)
    end
  end
  return out
end

-- 0.17.14: the item table (DB I) with the quest's finished item
-- objectives left out, from the live log (Targeting.openWant want.items).
-- Nil when every item still counts or the log cannot say which is which.
-- Kurzen's Mystery: with three tablets read, only the fourth's object is
-- left, so the arrow heads there instead of the ruins already done.
-- want (optional) is Targeting.openWant(world, id), passed in when the
-- caller already has it.
function Areas.openItemTable(id, world, want)
  local T = ns.Targeting
  local QD = ns._QD
  if want == nil then
    want = T and T.openWant and T.openWant(world, id)
  end
  if not want or type(want.items) ~= "table" or not QD or not QD.I or not QD.Q then
    return nil
  end
  local q = QD.Q[id]
  if not q or type(q[19]) ~= "table" then
    return nil
  end
  local I, cut = {}, false
  for i = 1, #q[19] do
    local itemId = q[19][i]
    if want.items[itemId] then
      I[itemId] = QD.I[itemId]
    elseif QD.I[itemId] then
      cut = true
    end
  end
  return cut and I or nil
end

-- 0.17.43: the creature table (DB N) with the quest's finished kill
-- creatures reading as nil, from the live log (Targeting.openWant
-- want.mobs). A creature that also drops an open item stays. Nil when
-- nothing is cut. Protect the Frontier: with Prowler 8/8 done, the arrow
-- heads for the Young Forest Bears instead of the nearest Prowler.
function Areas.openNpcTable(id, world, want)
  local T = ns.Targeting
  local QD = ns._QD
  if want == nil then
    want = T and T.openWant and T.openWant(world, id)
  end
  if not want or type(want.mobs) ~= "table" or not QD or not QD.N or not QD.Q then
    return nil
  end
  local q = QD.Q[id]
  if not q or type(q[17]) ~= "table" or not ns.QuestDB then
    return nil
  end
  local keep = {}
  local open = ns.QuestDB.objectiveCreatures(id, want)
  for i = 1, #open do
    keep[open[i]] = true
  end
  local cut
  for i = 1, #q[17] do
    local npcId = q[17][i]
    if not keep[npcId] and QD.N[npcId] then
      cut = cut or {}
      cut[npcId] = false
    end
  end
  if not cut then
    return nil
  end
  -- Reads fall through to the real table; a cut id reads false (no row).
  return setmetatable(cut, { __index = QD.N })
end

-- A set's keys as one sorted string, or "-" for no set.
local function setSig(set)
  if type(set) ~= "table" then
    return "-"
  end
  local keys = {}
  for k, v in pairs(set) do
    if v then
      keys[#keys + 1] = tostring(k)
    end
  end
  table.sort(keys)
  return table.concat(keys, ",")
end

-- What the open tables depend on from the live log, as a string: two
-- calls with the same signature cut the same creatures and items.
function Areas.wantSignature(want)
  if not want then
    return "all"
  end
  return (want.kill and "k" or "") .. (want.drop and "d" or "")
    .. "|" .. setSig(want.mobs) .. "|" .. setSig(want.items)
end

-- 0.17.43: openTables answers, kept per quest id with the want signature
-- and the DB tables they were built from, so Crowd.inside (every 2 s
-- tick), Areas.isAreaObjective and the map pins do not rebuild the cut
-- tables and the circles on each call. A new log state (signature) or a
-- swapped DB builds fresh. Entry: { sig, Q, N, I, O, Lv, openN, openI,
-- cut, clusters (allClustersForQuest, built on first use) }.
local openCache = {}

function Areas.resetOpenCache()
  openCache = {}
end

local function openEntry(id, world)
  local T = ns.Targeting
  local QD = ns._QD
  local want = T and T.openWant and T.openWant(world, id)
  local sig = Areas.wantSignature(want)
  local e = id and openCache[id]
  if e and e.sig == sig and QD and e.Q == QD.Q and e.N == QD.N and e.I == QD.I
    and e.O == QD.O and e.Lv == QD.Lv then
    return e
  end
  -- The want is computed once here and handed to both builders.
  local openN = want and Areas.openNpcTable(id, world, want) or nil
  local openI = want and Areas.openItemTable(id, world, want) or nil
  e = {
    sig = sig,
    Q = QD and QD.Q, N = QD and QD.N, I = QD and QD.I, O = QD and QD.O, Lv = QD and QD.Lv,
    openN = openN, openI = openI, cut = (openN or openI) ~= nil,
  }
  if id then
    openCache[id] = e
  end
  return e
end

-- N and I for the quest's still-open objectives, and whether either cut
-- anything (Areas.openNpcTable, Areas.openItemTable).
function Areas.openTables(id, world)
  local QD = ns._QD
  local e = openEntry(id, world)
  return e.openN or (QD and QD.N), e.openI or (QD and QD.I), e.cut
end

function Areas.spawnPointsForQuest(id, world)
  local N, I, cut = Areas.openTables(id, world)
  local byMap
  if cut then
    local QD = ns._QD
    byMap = Areas.pointsByMapForQuest(id, QD.Q, N, QD.O, I, QD.Lv)
  else
    byMap = Areas.pointsByMapForQuest(id)
  end
  local list = {}
  local prefer = world and world.mapID
  if prefer and byMap[prefer] then
    for i = 1, #byMap[prefer] do
      local p = byMap[prefer][i]
      list[#list + 1] = { mapID = prefer, x = p.x, y = p.y, lv = p.lv, id = p.id }
    end
    return list
  end
  for ui, pts in pairs(byMap) do
    for i = 1, #pts do
      list[#list + 1] = { mapID = ui, x = pts[i].x, y = pts[i].y, lv = pts[i].lv, id = pts[i].id }
    end
  end
  return list
end

-- Every circle of the objective (on the player's map when it has any),
-- before the level fit. Only for "is this objective spread at all".
function Areas.allClustersForQuest(id, world)
  if not id then
    return {}
  end
  if ns.QuestDB and ns.QuestDB.ensureAreas then
    ns.QuestDB.ensureAreas()
  end
  local A = ns._QD and ns._QD.A
  -- 0.17.43: with a finished kill or item objective in the log, the baked
  -- row still holds its spawns; build the circles from the open ones.
  local e = openEntry(id, world)
  local QD = ns._QD
  local N, I, cut = e.openN or (QD and QD.N), e.openI or (QD and QD.I), e.cut
  local clusters
  if A and A[id] and not cut then
    clusters = Areas.decodeRow(A[id])
  elseif cut and e.clusters then
    -- Same log state as last time: reuse the circles built from the open
    -- points (a fresh list; callers copy circles before changing one).
    clusters = {}
    for i = 1, #e.clusters do
      clusters[i] = e.clusters[i]
    end
  else
    -- No baked row: build circles now, with creature levels so they carry minL.
    local byMap = Areas.pointsByMapForQuest(id, QD and QD.Q, N, QD and QD.O, I, QD and QD.Lv)
    clusters = {}
    for ui, pts in pairs(byMap) do
      local cs = mapClusters(pts, ui) or Areas.clusterPoints(pts, Areas.MAX_CLUSTERS, ui)
      for i = 1, #cs do
        clusters[#clusters + 1] = cs[i]
      end
    end
    if cut then
      e.clusters = {}
      for i = 1, #clusters do
        e.clusters[i] = clusters[i]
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

-- 0.17.7: map IDs of learned spots compare as zones: a city or subzone
-- ID is its zone (Planner.zoneMapID), the map the spawn DB uses.
local function zoneOf(m)
  local P = ns.Planner
  return m and (P and P.zoneMapID and P.zoneMapID(m) or m)
end

-- 0.17.7: the first open objective's name from the quest log snapshot
-- ("Tumbled Crystal" of "Tumbled Crystal: 3/8"), else "Objective".
function Areas.openObjectiveName(questID, world)
  local q = questID and world and type(world.onQuest) == "table" and world.onQuest[questID]
  local objs = type(q) == "table" and q.objectives
  if type(objs) == "table" then
    for i = 1, #objs do
      local o = objs[i]
      if not o.finished and type(o.text) == "string" then
        local name = ns.Display and ns.Display.stripObjectiveCount and ns.Display.stripObjectiveCount(o.text) or o.text
        if name ~= "" then
          return name
        end
      end
    end
  end
  return "Objective"
end

-- 0.16.4: what the arrow points at while you stand in the objective area.
-- Every known spawn of the step's still-open objectives on mapID, as
-- { x =, y =, name =, npc = } map percents (npc is the creature id; objects
-- have none and are never kill-marked). Creatures come from the Targets: line
-- (Targeting.candidatesForQuest: open objectives only, named) after the
-- area circles' mob-level rule (Targeting.fitCandidates + levelCap).
-- Objects have no level: direct object objectives (q[18]) count while an
-- objective of no monster / item type may be open, drop objects (q[19])
-- while an item objective is open. Past cap points, the ones nearest
-- (px, py) in map percent are kept. DB reads only, no client calls.
function Areas.inAreaPoints(step, world, mapID, px, py, cap)
  local out = {}
  local quest = step and step.quest
  local QD = ns._QD
  if not quest or not mapID or not QD or not QD.Q or not QD.Q[quest] then
    return out
  end
  local function addEntity(row, name, npc)
    local packed = row and row[2]
    if type(packed) ~= "table" or type(name) ~= "string" or name == "" then
      return
    end
    for i = 1, #packed do
      local ui, pts = packed[i][1], packed[i][2]
      if ui == mapID and type(pts) == "table" then
        for j = 1, #pts do
          local x, y = pts[j][1], pts[j][2]
          if x and y then
            out[#out + 1] = { x = x, y = y, name = name, npc = npc }
          end
        end
      end
    end
  end

  local T = ns.Targeting
  local fitted
  if T and T.candidatesForQuest and T.fitCandidates and QD.N then
    local fit = T.fitCandidates(T.candidatesForQuest(quest, world), Areas.levelCap(world))
    fitted = fit
    for i = 1, #fit do
      addEntity(QD.N[fit[i].npc], fit[i].name, fit[i].npc)
    end
  end
  -- 0.17.7: spots learned in game, named for the first open creature, else
  -- for the first open objective (learned spots alone still give targets).
  local spots = Areas.openLearnedSpots(quest, world)
  if #spots > 0 then
    local fit1 = fitted and fitted[1]
    local name = fit1 and fit1.name or Areas.openObjectiveName(quest, world)
    local zone = zoneOf(mapID)
    for i = 1, #spots do
      if zoneOf(spots[i].mapID) == zone then
        out[#out + 1] = { x = spots[i].x, y = spots[i].y, name = name, npc = fit1 and fit1.npc or nil }
      end
    end
  end

  local q = QD.Q[quest]
  local O = QD.O
  local want = T and T.openWant and T.openWant(world, quest) or nil
  local function addObjects(ids)
    if type(ids) ~= "table" or not O then
      return
    end
    for i = 1, #ids do
      local row = O[ids[i]]
      addEntity(row, row and row[1])
    end
  end
  -- openWant marks both groups open only for an untyped / object objective
  -- (or a monster and an item objective both open).
  if not want or (want.kill and want.drop) then
    addObjects(q[18])
  end
  if (not want or want.drop) and type(q[19]) == "table" and QD.I then
    for i = 1, #q[19] do
      -- 0.17.14: a finished item objective's objects are done (a read tablet).
      if not (T and T.itemOpen) or T.itemOpen(want, q[19][i]) then
        local drop = QD.I[q[19][i]]
        addObjects(drop and drop[2])
      end
    end
  end

  cap = cap or #out
  if #out <= cap then
    return out
  end
  if px and py then
    for i = 1, #out do
      local dx, dy = out[i].x - px, out[i].y - py
      out[i].d2 = dx * dx + dy * dy
    end
    table.sort(out, function(a, b)
      return a.d2 < b.d2
    end)
  end
  local kept = {}
  for i = 1, cap do
    kept[i] = out[i]
  end
  return kept
end

-- The circles every surface uses (arrow, "In area", map highlight, crowd
-- check, map click): the level-fit subset. Returns clusters, note.
function Areas.clustersForQuest(id, world)
  return Areas.fitClusters(Areas.allClustersForQuest(id, world), world, id)
end

function Areas.isAreaObjective(step, world)
  if not step then
    return false
  end
  -- applyToStep already judged the full set spread; the fit subset may be
  -- a single small circle and still is an area.
  if step.areaKind == "area" and type(step.area) == "table" and #step.area > 0 then
    return true
  end
  local kind = step.kind
  if kind ~= "complete" and kind ~= "use" then
    return false
  end
  -- applyToStep aimed it at one spawn (a last open tablet): a pin, not an area.
  if step.singleSpawn or step.trigger then
    return false
  end
  if step.quest and ns.QuestDB and ns.QuestDB.talkToOtherNpc and ns.QuestDB.talkToOtherNpc(step.quest) then
    return false
  end
  local clusters = step.area or (step.quest and Areas.allClustersForQuest(step.quest, world))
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
  -- 0.17.52: a copy here sets its own aim (trigger, no data, area edge,
  -- cave mouth), so the nearest-spot re-aim (QuestDB.aimNearestSpot) skips it.
  where.reaim, where.reaimCache = nil, nil
  return where
end

-- 0.17.61: the zone label of a where whose point was just set. The label
-- names the zone that holds the point: the quest's stored zone (q[6]) when
-- its rectangle holds it, else the smallest rectangle (remapPointRect, no
-- client ask while planning). The smallest rectangle alone picks the wrong
-- zone where rectangles overlap (Elaine Carevin, Duskwood vs Deadwind
-- Pass); the quest zone settles that, the same rule QuestDB.indexPoint
-- follows. Keeping the old label paired the giver's "Duskwood" with a
-- kill area stored on the Westfall map (Proving Your Worth, 323). The
-- header (Display.whereLabel) reads this label and labelMapID, so the two
-- always agree; labelSrc is the mapID the label was made for. Every
-- `where.mapID =` in this file is followed by this call
-- (tests/kill_header_spec.lua checks it).
local function labelWhere(where, quest)
  local QuestDB = ns.QuestDB
  if not where or not where.mapID or not QuestDB or not QuestDB.mapName then
    return
  end
  local q = quest and QuestDB.row and QuestDB.row(quest)
  local prefer = q and q[6]
  local ui = where.mapID
  if where.x and where.y and prefer ~= ui and QuestDB.remapPointRect then
    local px, py = ns.Util.toPercent(where.x, where.y)
    -- the quest zone counts only on the point's own continent: continents
    -- share world coordinates (pointOnMap is nil across them)
    if prefer and not (QuestDB.pointOnMap and QuestDB.pointOnMap(where.mapID, px, py, prefer)) then
      prefer = nil
    end
    ui = QuestDB.remapPointRect(where.mapID, px, py, prefer) or ui
  end
  local name = QuestDB.mapName(ui)
  if not name then
    ui = where.mapID
    name = QuestDB.mapName(ui)
  end
  if name then
    where.map = name
    where.labelMapID = ui
    where.labelSrc = where.mapID
  end
end
Areas.labelWhere = labelWhere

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

-- The same level rule as fitClusters, for raw spawn points (the single-spawn
-- and tight-centroid arrows). Points with no known level always fit. None
-- fit: the lowest-level points plus the "(mobs level N+)" note.
function Areas.fitPoints(pts, world)
  local cap = Areas.levelCap(world)
  if not cap or #pts == 0 then
    return pts, nil
  end
  local fit, low, lowPts = {}, nil, {}
  for i = 1, #pts do
    local lv = pointLevel(pts[i])
    if not lv or lv <= cap then
      fit[#fit + 1] = pts[i]
    end
    local l = lv or 0
    if not low or l < low then
      low, lowPts = l, {}
    end
    if l == low then
      lowPts[#lowPts + 1] = pts[i]
    end
  end
  if #fit > 0 then
    return fit, nil
  end
  local fmt = (ns.L and ns.L["MOBS_LEVEL_UP"]) or "(mobs level %d+)"
  return lowPts, string.format(fmt, low)
end

-- Attach area circles and aim `where` at the nearest spawn / cluster edge.
-- Hand-entered complete pins are replaced with cMaNGOS creature/object
-- spawns when those exist. No-spawn completes are marked unverified so
-- they cannot drive a precise 0-yd arrow.
-- 0.17.7: the most any objective of questID needs (the "8" of 0/8), from
-- the quest log snapshot. Nil when the quest is not in the log.
function Areas.requiredCount(questID, world)
  local q = questID and world and type(world.onQuest) == "table" and world.onQuest[questID]
  local objs = type(q) == "table" and q.objectives
  if type(objs) ~= "table" then
    return nil
  end
  local most
  for i = 1, #objs do
    local n = tonumber(objs[i].numRequired)
    if n and (not most or n > most) then
      most = n
    end
  end
  return most
end

-- 0.17.73: the quest's learned spots whose objective is still open. A spot
-- serves only the objective it was learned for (spot.obj, its quest-log
-- index), so a finished objective's spots never aim at the ones left (A
-- Noble Brew, 335: the Tear of Tilloa's Duskwood spot is no Musquash Root).
-- The rule, from the log in world.onQuest:
--   * log unreadable (quest not in it, or no objectives): every spot, as
--     before 0.17.73, except a spot with no objective on a quest whose
--     DB clearly gives two or more objectives (QuestDB.clearlyMultiObjective);
--   * spot with an objective: kept while that objective is open;
--   * spot saved before 0.17.73 (no objective): kept only when the quest
--     has exactly one objective and it is open; with two or more nobody
--     can say whose it was, so it is dropped.
-- Every Areas reader of learned spots goes through here.
function Areas.openLearnedSpots(questID, world)
  local R = ns.Recorder
  local spots = R and R.learnedSpots and R.learnedSpots(questID) or {}
  local q = world and world.onQuest and world.onQuest[questID]
  local objs = q and q.objectives
  if #spots == 0 then
    return spots
  end
  if type(objs) ~= "table" or #objs == 0 then
    -- Log unreadable: a spot with no objective still never serves a
    -- quest the DB clearly gives two or more objectives (A Noble Brew,
    -- 335). Unsure (a kill quest listing several creature ids): kept.
    local QDB = ns.QuestDB
    if not (QDB and QDB.clearlyMultiObjective and QDB.clearlyMultiObjective(questID)) then
      return spots
    end
    local out = {}
    for i = 1, #spots do
      if spots[i].obj then
        out[#out + 1] = spots[i]
      end
    end
    return out
  end
  local function open(i)
    local o = objs[i]
    if not o or q.complete then
      return false
    end
    -- Open by the rule Targeting.openWant uses.
    if not o.finished then
      return true
    end
    return o.numRequired ~= nil and o.numFulfilled ~= nil and o.numFulfilled < o.numRequired
  end
  local out = {}
  for i = 1, #spots do
    local idx = spots[i].obj or (#objs == 1 and 1 or nil)
    if idx and open(idx) then
      out[#out + 1] = spots[i]
    end
  end
  return out
end

-- 0.17.7: merge the quest's learned spots (Recorder.learnedSpots) into the
-- DB spawn points. Spots on the player's map win: with any there, DB
-- points on other maps drop out, as in spawnPointsForQuest. Learned points
-- carry no level, so the level fit keeps them. Returns points, learned.
function Areas.mergeLearned(pts, questID, world)
  local spots = Areas.openLearnedSpots(questID, world)
  if #spots == 0 then
    return pts, false
  end
  local here = zoneOf(world and world.mapID)
  local hereSpots = {}
  for i = 1, #spots do
    if here and zoneOf(spots[i].mapID) == here then
      hereSpots[#hereSpots + 1] = spots[i]
    end
  end
  local out = {}
  for i = 1, #pts do
    if #hereSpots == 0 or zoneOf(pts[i].mapID) == here then
      out[#out + 1] = pts[i]
    end
  end
  if #hereSpots > 0 then
    spots = hereSpots
  end
  for i = 1, #spots do
    out[#out + 1] = { mapID = spots[i].mapID, x = spots[i].x, y = spots[i].y, learned = true }
  end
  return out, true
end

-- Circles for a merged point list, by the rule allClustersForQuest uses
-- for DB points, kept to the player's map when it has any.
function Areas.clustersForPoints(pts, world)
  local byMap = {}
  for i = 1, #pts do
    local ui = pts[i].mapID
    if ui then
      byMap[ui] = byMap[ui] or {}
      byMap[ui][#byMap[ui] + 1] = pts[i]
    end
  end
  local here = zoneOf(world and world.mapID)
  if here and byMap[here] then
    byMap = { [here] = byMap[here] }
  end
  local clusters = {}
  for ui, list in pairs(byMap) do
    local cs = mapClusters(list, ui) or Areas.clusterPoints(list, Areas.MAX_CLUSTERS, ui)
    for i = 1, #cs do
      clusters[#clusters + 1] = cs[i]
    end
  end
  return clusters
end

-- Copies of the circles with the radius raised to at least MIN_AREA_R.
function Areas.widen(clusters)
  local out = {}
  for i = 1, #clusters do
    local c = clusters[i]
    out[i] = Areas.packCluster(c.mapID, c.x, c.y, math.max(c.r or 0, Areas.MIN_AREA_R), c.minL, c.maxL)
  end
  return out
end

-- The first unfinished item objective's name from the live log ("0/4 Drum
-- of Crude Oil" or "Drum of Crude Oil: 0/4" give "Drum of Crude Oil"), or
-- nil when the log is unknown or the open objective is a kill. Uses the
-- log's objective type: Forever puts the count first and kills carry counts
-- too. Exploration ("event") objectives name themselves the same way
-- ("Locate the haunted island"). Separate from Areas.openObjectiveName
-- (0.17.7), which the in-area aim relies on to return "Objective" rather
-- than nil.
function Areas.noDataObjectiveName(questID, world)
  local q = world and world.onQuest and world.onQuest[questID]
  local objs = q and q.objectives
  if type(objs) ~= "table" then
    return nil
  end
  -- An item objective the client does not type "item" (A Noble Brew)
  -- still counts: Targeting.itemObjectives pairs it by name first.
  local pair
  local function paired(i)
    if not pair then
      local QDB, T = ns.QuestDB, ns.Targeting
      local row = QDB and QDB.row and QDB.row(questID)
      pair = T and T.itemObjectives and T.itemObjectives(objs, row) or {}
    end
    return pair[i] ~= nil
  end
  for i = 1, #objs do
    local o = objs[i]
    if not o.finished and (o.type == "item" or o.type == "event" or paired(i)) and type(o.text) == "string" then
      local name = ns.Display.stripObjectiveCount(o.text)
      if name ~= "" then
        return name
      end
    end
  end
  return nil
end

-- The open "event" objective when it is the only open work in the live
-- log, or nil: the log is unknown, every objective is finished, a kill,
-- item or object objective is still open, or the quest is an escort
-- (DB/Escorts.lua; the planner pins those and follows the player).
function Areas.openEventOnly(questID, world)
  local q = world and world.onQuest and world.onQuest[questID]
  local objs = q and q.objectives
  if type(objs) ~= "table" or (ns.Escorts and ns.Escorts[questID]) then
    return nil
  end
  local event
  for i = 1, #objs do
    local o = objs[i]
    if type(o) == "table" and not o.finished then
      if o.type ~= "event" then
        return nil
      end
      event = event or o
    end
  end
  return event
end

-- The step aimed at the quest's exploration trigger (QuestDB.trigger): the
-- point on the player's map nearest the player, else the first point. A
-- pin, not an area, and never the giver's name.
function Areas.pinTrigger(step, world, trig)
  local best, bestD
  for i = 1, #trig.points do
    local p = trig.points[i]
    if world and p.mapID == world.mapID and world.x and world.y then
      local d = hypot(p.x - world.x, p.y - world.y)
      if not bestD or d < bestD then
        best, bestD = p, d
      end
    end
  end
  best = best or trig.points[1]
  local copy = copyStep(step)
  local where = cloneWhere(copy.where)
  where.mapID = best.mapID
  where.x = best.x
  where.y = best.y
  labelWhere(where, step.quest)
  where.npc = nil
  where.npcId = nil
  where.coordsVerified = true
  copy.where = where
  copy.trigger = true
  copy.locationUnverified = false
  copy.preciseArrow = true
  copy.area = nil
  copy.areaKind = nil
  return copy
end

-- A copy of step with no coords and the "location unknown" flags
-- (0.17.20). dropNpc also drops the pin's NPC name (the giver). 0.17.62:
-- unlocated (QuestDB.objectiveUnlocated) also moves the where onto the
-- quest's zone (QuestDB.unlocatedWhere), never the giver's or ender's map.
local function noDataStep(step, world, dropNpc, unlocated)
  local copy = copyStep(step)
  copy.unlocated = unlocated or nil
  copy.locationUnverified = true
  copy.preciseArrow = false
  copy.area = nil
  copy.areaKind = nil
  copy.noData = true
  copy.noDataName = Areas.noDataObjectiveName(step.quest, world)
  local where = cloneWhere(copy.where)
  -- Keep the zone name; drop a fake kill pin so the arrow cannot sit at 0 yd.
  where.x = nil
  where.y = nil
  if dropNpc or where.coordsVerified ~= true then
    where.npc = nil
    where.npcId = nil
  end
  if unlocated and ns.QuestDB and ns.QuestDB.unlocatedWhere then
    local zone = ns.QuestDB.unlocatedWhere(step.quest, world)
    if zone then
      where.mapID = zone.mapID
      labelWhere(where, step.quest)
    end
  end
  copy.where = where
  return copy
end

-- 0.17.70: the step aimed at a quest's hand-placed objective area
-- (QuestDB.objectiveArea, DB/ObjectiveAreas.lua): one circle, the arrow on
-- its nearest edge (Areas.aimStep keeps it there), and the note "somewhere
-- in <area>" since the objectives' own spots are not in the data.
function Areas.objectiveAreaStep(step, world, a, headingWhere)
  local copy = copyStep(step)
  copy.area = { Areas.packCluster(a.mapID, a.x, a.y, a.r) }
  copy.areaKind = "area"
  local fmt = (ns.L and ns.L["OBJECTIVE_AREA"]) or "somewhere in %s"
  copy.areaNote = string.format(fmt, a.name)
  copy.locationUnverified = false
  copy.preciseArrow = false
  local aim = { mapID = a.mapID, x = a.x, y = a.y }
  local edge = Areas.nearestEdge(copy.area, world and world.x, world and world.y, world and world.mapID, headingWhere)
  if edge then
    aim = { mapID = edge.mapID or a.mapID, x = edge.x, y = edge.y }
    copy.inArea = edge.inside and true or false
  end
  local where = cloneWhere(copy.where)
  where.npc = nil
  where.npcId = nil
  where.x = aim.x
  where.y = aim.y
  where.coordsVerified = true
  where.mapID = aim.mapID
  labelWhere(where, step.quest)
  copy.where = where
  return copy
end

function Areas.applyToStep(step, world, headingWhere)
  if not step then
    return step
  end
  if step.kind ~= "complete" and step.kind ~= "use" then
    return step
  end
  -- Exploration objective: when an unfinished "event" is all that is left,
  -- aim at the quest's trigger point. With no trigger in the data a DB
  -- step takes the no-data path, never the giver's spot (it read "0 yd
  -- Locate the haunted island" in Booty Bay); a guide step keeps its loc.
  if step.quest and Areas.openEventOnly(step.quest, world) then
    local trig = ns.QuestDB and ns.QuestDB.trigger and ns.QuestDB.trigger(step.quest)
    if trig then
      return Areas.pinTrigger(step, world, trig)
    end
    -- 0.17.70: a hand-placed objective area (QuestDB.objectiveArea) wins
    -- over the no-data path; the area branch below aims at it.
    local hasObjArea = ns.QuestDB and ns.QuestDB.objectiveArea and ns.QuestDB.objectiveArea(step.quest)
    if step.fromDB and not hasObjArea then
      return noDataStep(step, world, true)
    end
  end
  -- 0.17.62: listed objectives with no spawn anywhere. A DB step neither
  -- keeps the ender's spot (talk-to-other below) nor the giver's. 0.17.70:
  -- also open log objectives the DB does not list (QuestDB.isUnlocated).
  local unlocated = step.fromDB and step.quest and ns.QuestDB and ns.QuestDB.isUnlocated
    and ns.QuestDB.isUnlocated(step.quest, world) or false
  local hasArea = step.quest and ns.QuestDB and ns.QuestDB.objectiveArea
    and ns.QuestDB.objectiveArea(step.quest) ~= nil
  if not unlocated and not hasArea and step.quest and ns.QuestDB and ns.QuestDB.talkToOtherNpc
    and ns.QuestDB.talkToOtherNpc(step.quest) then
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
      where.npcId = nil
      copy.where = where
      copy.locationUnverified = true
    end
    copy.area = nil
    copy.areaKind = nil
    return copy
  end

  local pts = Areas.spawnPointsForQuest(step.quest, world)
  local pointNote
  pts, pointNote = Areas.fitPoints(pts, world)
  -- 0.17.7: spots learned in game (Recorder.learnedSpots) join the DB
  -- points; with any, the circles are built from the merged set.
  local learned
  pts, learned = Areas.mergeLearned(pts, step.quest, world)
  local allClusters, clusters, levelNote
  -- 0.17.14: with finished item objectives left out of pts, the circles
  -- come from pts too, or the done ruins would still draw the area.
  -- 0.17.43: finished kill objectives too (the Prowlers of 52).
  local _, _, objectivesCut = Areas.openTables(step.quest, world)
  if learned or objectivesCut then
    allClusters = Areas.clustersForPoints(pts, world)
    clusters, levelNote = Areas.fitClusters(allClusters, world, step.quest)
  else
    allClusters = Areas.allClustersForQuest(step.quest, world)
    clusters, levelNote = Areas.clustersForQuest(step.quest, world)
  end
  -- A kill-8 objective is not a lone rare: one known point becomes an area
  -- of MIN_AREA_R around it, and a tight learned set is widened to one.
  local hunt = learned or (Areas.requiredCount(step.quest, world) or 0) > 1

  -- 0.17.70: no spawn for the objectives, but a hand-placed area
  -- (QuestDB.objectiveArea): aim at it, with a note that the exact spots
  -- are not in the data.
  local objArea = #pts == 0 and step.quest and ns.QuestDB and ns.QuestDB.objectiveArea
    and ns.QuestDB.objectiveArea(step.quest)
  if objArea then
    return Areas.objectiveAreaStep(step, world, objArea, headingWhere)
  end

  if #pts == 0 then
    local kill = step.kill
      or (ns.QuestDB and ns.QuestDB.isKillLootObjective
        and ns.QuestDB.isKillLootObjective(step.quest))
    -- A DB step whose items have no known place (no I[] row) used to keep
    -- the giver's spot from QuestDB.makeStep, so the arrow aimed at Gnaz
    -- for the Drums of Crude Oil. A guide step keeps its own loc.
    local noData = not kill and step.fromDB and ns.QuestDB and ns.QuestDB.objectiveNoData
      and ns.QuestDB.objectiveNoData(step.quest)
    if not kill and not noData and not unlocated then
      -- Vendor / talk / hand-in-at-giver completes keep the curated pin.
      return step
    end
    return noDataStep(step, world, noData or unlocated, unlocated)
  end

  if #pts == 1 and hunt then
    local p = pts[1]
    local lv = pointLevel(p)
    allClusters = { Areas.packCluster(p.mapID, p.x, p.y, Areas.MIN_AREA_R, lv, lv) }
    clusters, levelNote = allClusters, pointNote
  elseif #pts == 1 then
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
    labelWhere(where, step.quest)
    copy.where = where
    copy.singleSpawn = true
    copy.areaNote = pointNote
    copy.locationUnverified = false
    copy.preciseArrow = true
    copy.area = nil
    copy.areaKind = nil
    return copy
  end

  if learned and #pts > 1 and not Areas.isSpread(allClusters) then
    clusters = Areas.widen(clusters)
  elseif #pts > 1 and not Areas.isSpread(allClusters) then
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
    labelWhere(where, step.quest)
    copy.where = where
    copy.areaNote = pointNote
    copy.locationUnverified = false
    copy.preciseArrow = true
    return copy
  end

  local copy = copyStep(step)
  copy.area = clusters
  copy.areaKind = "area"
  copy.areaNote = levelNote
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
    labelWhere(where, step.quest)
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
  -- 0.17.61 (review): this runs on every arrow tick, and inside the area
  -- the edge is the player's own position, a new point each tick. Relabel
  -- only when the map changes; on the same map keep the label
  -- Areas.applyToStep set from the stable cluster point.
  step.where.mapID = edge.mapID or step.where.mapID
  step.where.x = edge.x
  step.where.y = edge.y
  if step.where.labelSrc ~= step.where.mapID then
    labelWhere(step.where, step.quest)
  end
  step.inArea = edge.inside and true or false
  return step
end

local function inBox(b, x, y)
  return x >= b.x1 and x <= b.x2 and y >= b.y1 and y <= b.y2
end

-- 0.17.31 caves (DB/Caves.lua). The cave whose box holds (mapID, x, y),
-- or nil. Coordinates are map percents.
function Areas.caveAt(mapID, x, y)
  if not ns.Caves or not mapID or not x or not y then
    return nil
  end
  for i = 1, #ns.Caves do
    local c = ns.Caves[i]
    if c.mapID == mapID then
      -- One box, or a list for a way in with parts (tunnel, then cove).
      if c.box and inBox(c.box, x, y) then
        return c
      end
      for j = 1, c.boxes and #c.boxes or 0 do
        if inBox(c.boxes[j], x, y) then
          return c
        end
      end
    end
  end
  return nil
end

-- The cave a step's target sits in, or nil.
function Areas.caveFor(step)
  local w = step and step.where
  return w and Areas.caveAt(w.mapID, w.x, w.y) or nil
end

-- True when the player is in the cave or at its entrance (past the point
-- where the arrow should stop aiming at the mouth).
function Areas.atOrInCave(cave, mapID, x, y)
  if not cave or mapID ~= cave.mapID or not x or not y then
    return false
  end
  if Areas.caveAt(mapID, x, y) == cave then
    return true
  end
  local d = ns.Util.distance(x, y, cave.entrance.x, cave.entrance.y)
  return d ~= nil and d <= (cave.reach or 0.5)
end

-- A copy of `step` aimed at its cave's entrance while the player (mapID,
-- x, y) is outside that cave, else nil. The copy drops the in-area aim so
-- the arrow shows a plain heading and distance to the mouth.
function Areas.caveEntranceStep(step, mapID, x, y)
  local cave = Areas.caveFor(step)
  if not cave or Areas.atOrInCave(cave, mapID, x, y) then
    return nil
  end
  local copy = copyStep(step)
  local where = cloneWhere(step.where) or {}
  where.mapID = cave.mapID
  where.x = cave.entrance.x
  where.y = cave.entrance.y
  labelWhere(where, step.quest)
  copy.where = where
  copy.area = nil
  copy.inArea = false
  copy.caveEntrance = cave
  return copy
end
