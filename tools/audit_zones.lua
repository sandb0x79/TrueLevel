--[[
  Offline zone audit. Read-only: loads DB/ and writes one markdown report.

    luajit tools/audit_zones.lua [--out docs/audits/zone-audit.md]

  Run from the addon root with the Lua the tests use (Lua 5.1 syntax only).

  Why: a spawn's map tag is the map the source database filed it under, not
  always the zone it stands in. Quest 323 Proving Your Worth (Duskwood) kills
  Skeletal Raiders and Healers filed on Westfall (1436) at 74.9,42.5, which is
  Raven Hill in Duskwood (16,38). The world point is right, the tag misleads.

  Method ("true zone" of a point). The real zone shapes live only in the
  client (Compat.zoneAtMapPos), so offline we have two signals:
    1. Rectangles: DB/MapBounds.lua turns a map percent into world yards, and
       gives every map that holds the point. Rectangles overlap a lot, so this
       alone cannot pick a zone.
    2. Quest-zone vote: every quest given within QUEST_RADIUS yards (by an
       NPC or object with a point there) votes for its stored zone, which
       comes from the quest's zone sort, not from the spawn tags. Raven Hill
       needs this: its givers and mobs are all filed on Westfall, so a vote
       of spawn tags alone says Westfall.
    3. Spawn-tag vote, when the quest vote is not clear: every OTHER NPC or
       object with a point within VOTE_RADIUS yards votes once for the map
       its nearest point there is filed under.
  A winner needs QUEST_MIN (or VOTE_MIN) votes, VOTE_SHARE of them, and a
  rectangle that holds the point. Otherwise the point keeps its tag.
  Limits: a lone spawn far from any quest giver or neighbour keeps its tag;
  a camp on a real border can split either way; a quest sorted to the zone
  it is about rather than where it is given pulls its giver that way.
]]

local OUT = "docs/audits/zone-audit.md"
for i = 1, #(arg or {}) do
  if arg[i] == "--out" then
    OUT = arg[i + 1] or OUT
  end
end

-- Tunables, stated in the report header.
local VOTE_RADIUS = 150   -- yards
local VOTE_MIN = 3        -- distinct neighbour entities for the winner
local VOTE_SHARE = 0.6    -- winner's share of all votes (both votes)
local QUEST_RADIUS = 300  -- yards: quests given this close vote their zone
local QUEST_MIN = 2       -- distinct quests for the quest-zone winner
local FAR_YARDS = 1200    -- objective this far from the giver is "far"
local BIG_DROP = 25       -- item drop lists longer than this are world drops
local CITIES = { [1453] = true, [1454] = true, [1455] = true, [1456] = true, [1457] = true, [1458] = true }

TrueLevel = { L = {} }
for _, f in ipairs({ "DB/Meta.lua", "DB/MapBounds.lua", "DB/Quest.lua", "DB/Spawns.lua" }) do
  local chunk, err = loadfile(f)
  if not chunk then
    error("load " .. f .. ": " .. tostring(err) .. " (run from the addon root)")
  end
  chunk()
end
local QD = TrueLevel._QD
local Q, N, O, I, B = QD.Q, QD.N, QD.O, QD.I, QD.B
local names = QD.mapName or {}

local function mapLabel(ui)
  return string.format("%s (%s)", names[ui] or "?", tostring(ui))
end

-- Same conversion as Core/QuestDB.lua pctToWorld / worldToPct.
local function toWorld(ui, x, y)
  local b = B[ui]
  if not b then
    return nil
  end
  local rx, ry = x, y
  if b[6] and b[6] ~= 0 then rx = (x - (b[7] or 0)) / b[6] end
  if b[8] and b[8] ~= 0 then ry = (y - (b[9] or 0)) / b[8] end
  return b[4] - (ry / 100) * (b[4] - b[5]), b[2] - (rx / 100) * (b[2] - b[3]), b[1]
end

local function toPct(ui, wx, wy)
  local b = B[ui]
  local x = 100 * (b[2] - wy) / (b[2] - b[3])
  local y = 100 * (b[4] - wx) / (b[4] - b[5])
  if b[6] then x = x * b[6] + (b[7] or 0) end
  if b[8] then y = y * b[8] + (b[9] or 0) end
  return x, y
end

local function holders(cont, wx, wy)
  local out = {}
  for ui, b in pairs(B) do
    if b[1] == cont then
      local x, y = toPct(ui, wx, wy)
      if x >= 0 and x <= 100 and y >= 0 and y <= 100 then
        out[ui] = { x, y }
      end
    end
  end
  return out
end

local function sortedKeys(t)
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys)
  return keys
end

-- Every point, keyed by entity ("N787", "O31"). A point is
-- { ent, ui, x, y, wx, wy, cont }.
local points, byEnt = {}, {}
local extras = { outRange = {}, noBounds = {}, noPoints = {} }
local missingMaps = {}

local function addEntity(kind, id, row)
  local key = kind .. id
  byEnt[key] = {}
  local spawns = row[2]
  if type(spawns) ~= "table" or #spawns == 0 then
    extras.noPoints[#extras.noPoints + 1] = { key = key, name = row[1] }
    return
  end
  for _, grp in ipairs(spawns) do
    local ui, list = grp[1], grp[2]
    for _, p in ipairs(list or {}) do
      local x, y = p[1], p[2]
      if type(x) ~= "number" or type(y) ~= "number" or x < 0 or x > 100 or y < 0 or y > 100 then
        extras.outRange[#extras.outRange + 1] = { key = key, name = row[1], ui = ui, x = x, y = y }
      end
      if not B[ui] then
        missingMaps[ui] = (missingMaps[ui] or 0) + 1
        extras.noBounds[key] = { name = row[1], ui = ui }
      elseif type(x) == "number" and type(y) == "number" then
        local wx, wy, cont = toWorld(ui, x, y)
        local pt = { ent = key, ui = ui, x = x, y = y, wx = wx, wy = wy, cont = cont }
        points[#points + 1] = pt
        byEnt[key][#byEnt[key] + 1] = pt
      end
    end
  end
end

for _, id in ipairs(sortedKeys(N)) do addEntity("N", id, N[id]) end
for _, id in ipairs(sortedKeys(O)) do addEntity("O", id, O[id]) end

-- Spatial grid per continent for the neighbour vote.
local grid = {}
local function cellKey(cont, wx, wy)
  return cont .. ":" .. math.floor(wx / VOTE_RADIUS) .. ":" .. math.floor(wy / VOTE_RADIUS)
end
for _, pt in ipairs(points) do
  local k = cellKey(pt.cont, pt.wx, pt.wy)
  grid[k] = grid[k] or {}
  table.insert(grid[k], pt)
end

local function dist(a, b)
  local dx, dy = a.wx - b.wx, a.wy - b.wy
  return math.sqrt(dx * dx + dy * dy)
end

-- Quest-zone signal: every quest with a stored zone puts its zone on each
-- point of its givers (q[9] NPCs, q[10] objects). The stored zone comes from
-- quest_template's zone sort, a source independent of the spawn map tags.
local qgrid = {}
for qid, q in pairs(Q) do
  if q[6] and B[q[6]] then
    local keys = {}
    for _, id in ipairs(type(q[9]) == "table" and q[9] or {}) do keys[#keys + 1] = "N" .. id end
    for _, id in ipairs(type(q[10]) == "table" and q[10] or {}) do keys[#keys + 1] = "O" .. id end
    for _, k in ipairs(keys) do
      for _, pt in ipairs(byEnt[k] or {}) do
        local c = pt.cont .. ":" .. math.floor(pt.wx / QUEST_RADIUS) .. ":" .. math.floor(pt.wy / QUEST_RADIUS)
        qgrid[c] = qgrid[c] or {}
        table.insert(qgrid[c], { pt = pt, qid = qid, zone = q[6] })
      end
    end
  end
end

local function tally(votes)
  local win, wn, total = nil, 0, 0
  for ui, c in pairs(votes) do
    total = total + c
    if c > wn or (c == wn and win and ui < win) then
      win, wn = ui, c
    end
  end
  return win, wn, total
end

-- Quest-zone vote: distinct quests given within QUEST_RADIUS yd.
local function questVote(pt)
  local seen, votes = {}, {}
  local cx, cy = math.floor(pt.wx / QUEST_RADIUS), math.floor(pt.wy / QUEST_RADIUS)
  for dx = -1, 1 do
    for dy = -1, 1 do
      for _, e in ipairs(qgrid[pt.cont .. ":" .. (cx + dx) .. ":" .. (cy + dy)] or {}) do
        if not seen[e.qid] and dist(pt, e.pt) <= QUEST_RADIUS then
          seen[e.qid] = true
          votes[e.zone] = (votes[e.zone] or 0) + 1
        end
      end
    end
  end
  return tally(votes)
end

-- Spawn-tag vote: other entities within VOTE_RADIUS yd, one vote each.
local function tagVote(pt)
  local best = {}
  local cx, cy = math.floor(pt.wx / VOTE_RADIUS), math.floor(pt.wy / VOTE_RADIUS)
  for dx = -1, 1 do
    for dy = -1, 1 do
      for _, o in ipairs(grid[pt.cont .. ":" .. (cx + dx) .. ":" .. (cy + dy)] or {}) do
        if o.ent ~= pt.ent then
          local d = dist(pt, o)
          if d <= VOTE_RADIUS and (not best[o.ent] or d < best[o.ent].d) then
            best[o.ent] = { d = d, ui = o.ui }
          end
        end
      end
    end
  end
  local votes = {}
  for _, v in pairs(best) do
    votes[v.ui] = (votes[v.ui] or 0) + 1
  end
  return tally(votes)
end

-- Resolve a point's true zone (memoised on the point). A clear quest-zone
-- vote decides; otherwise a clear spawn-tag vote; otherwise the tag stands.
-- Either winner must be a map whose rectangle holds the point.
local function trueZone(pt)
  if pt.zone then
    return pt.zone
  end
  pt.zone = pt.ui
  local how = "quest"
  local win, wn, total = questVote(pt)
  if not (win and wn >= QUEST_MIN and wn / total >= VOTE_SHARE) then
    how = "spawn"
    win, wn, total = tagVote(pt)
    if not (win and wn >= VOTE_MIN and wn / total >= VOTE_SHARE) then
      win = nil
    end
  end
  if win and win ~= pt.ui then
    local h = holders(pt.cont, pt.wx, pt.wy)
    if h[win] then
      pt.zone = win
      pt.zx, pt.zy = h[win][1], h[win][2]
      pt.votes, pt.total, pt.how = wn, total, how
    end
  end
  return pt.zone
end

local function entName(key)
  local kind, id = key:sub(1, 1), tonumber(key:sub(2))
  local row = (kind == "N" and N or O)[id]
  return row and row[1] or "?"
end

local function fmt1(v)
  return type(v) == "number" and string.format("%.1f", v) or tostring(v)
end

---------------------------------------------------------------- check 1
-- One line per entity and (tag, true zone) pair, with a sample point.
local c1 = {}
for _, key in ipairs(sortedKeys(byEnt)) do
  local groups = {}
  for _, pt in ipairs(byEnt[key]) do
    local z = trueZone(pt)
    if z ~= pt.ui then
      local gk = pt.ui .. ">" .. z
      local g = groups[gk]
      if not g then
        g = { key = key, tag = pt.ui, zone = z, n = 0, sample = pt }
        groups[gk] = g
        c1[#c1 + 1] = g
      end
      g.n = g.n + 1
    end
  end
  for _, g in pairs(groups) do
    g.of = #byEnt[key]
  end
end
local c1zone, c1city = {}, {}
for _, g in ipairs(c1) do
  if CITIES[g.zone] or CITIES[g.tag] then
    c1city[#c1city + 1] = g
  else
    c1zone[#c1zone + 1] = g
  end
end

---------------------------------------------------------------- check 2
local function nearestPair(listA, listB)
  local best, a0, b0 = nil, nil, nil
  for _, a in ipairs(listA) do
    for _, b in ipairs(listB) do
      if a.cont == b.cont then
        local d = dist(a, b)
        if not best or d < best then
          best, a0, b0 = d, a, b
        end
      end
    end
  end
  return best, a0, b0
end

local function entPoints(keys)
  local out = {}
  for _, k in ipairs(keys) do
    for _, pt in ipairs(byEnt[k] or {}) do
      out[#out + 1] = pt
    end
  end
  return out
end

local function idsTo(list, kind, out)
  if type(list) == "table" then
    for _, id in ipairs(list) do
      out[#out + 1] = kind .. id
    end
  end
  return out
end

-- Objective targets of a quest row: q[17] kill NPCs, q[18] objects,
-- q[19] items (their drop sources I[item] = { npcIds, objectIds }).
local function objectives(q, missingRefs, qid)
  local objs = {}
  for _, k in ipairs(idsTo(q[17], "N", {})) do
    objs[#objs + 1] = { label = k .. " " .. entName(k), keys = { k } }
  end
  for _, k in ipairs(idsTo(q[18], "O", {})) do
    objs[#objs + 1] = { label = k .. " " .. entName(k), keys = { k } }
  end
  if type(q[19]) == "table" then
    for _, item in ipairs(q[19]) do
      local drop = I[item]
      if not drop then
        -- Usually a vendor, crafted or starting item: counted, not listed.
        extras.itemNoI = (extras.itemNoI or 0) + 1
      else
        local keys = idsTo(drop[2], "O", idsTo(drop[1], "N", {}))
        if #keys > 0 and #keys <= BIG_DROP then
          objs[#objs + 1] = { label = "I" .. item .. " (" .. #keys .. " sources)", keys = keys }
        end
      end
    end
  end
  return objs
end

local c2 = { continent = {}, zone = {}, tag = {}, far = {} }
local c3giver, missingRefs, noZone, referenced = {}, {}, {}, {}
local zoneZero = 0
for _, qid in ipairs(sortedKeys(Q)) do
  local q = Q[qid]
  local qz = q[6]
  local giverKeys = idsTo(q[10], "O", idsTo(q[9], "N", {}))
  for _, k in ipairs(idsTo(q[18], "O", idsTo(q[17], "N", idsTo(q[12], "N", { unpack(giverKeys) })))) do
    referenced[k] = true
  end
  for _, k in ipairs(giverKeys) do
    if not byEnt[k] then
      missingRefs[#missingRefs + 1] = string.format("Q%d giver %s not in Spawns", qid, k)
    end
  end
  if not qz or qz == 0 then
    zoneZero = zoneZero + 1
  elseif not B[qz] then
    noZone[#noZone + 1] = { id = qid, name = q[1], zone = qz }
  else
    local qcont = B[qz][1]
    local gpts = entPoints(giverKeys)
    -- Giver standing outside the stored quest zone. gIn holds the giver
    -- points inside it; check 2d measures only from those, so a quest given
    -- in a city is not "far" from its objectives (it is listed here instead).
    local gIn = {}
    if #gpts > 0 then
      local zones = {}
      for _, pt in ipairs(gpts) do
        local z = trueZone(pt)
        zones[z] = true
        if z == qz then gIn[#gIn + 1] = pt end
      end
      if #gIn == 0 then
        local zl = {}
        for _, z in ipairs(sortedKeys(zones)) do zl[#zl + 1] = mapLabel(z) end
        c3giver[#c3giver + 1] = string.format("Q%d %s: zone %s, giver %s stands in %s",
          qid, q[1], mapLabel(qz), table.concat(giverKeys, ","), table.concat(zl, ", "))
      end
    end
    for _, obj in ipairs(objectives(q, missingRefs, qid)) do
      local pts = entPoints(obj.keys)
      if #pts > 0 then
        local onCont, tagZone, inZone, tags, trues = false, false, {}, {}, {}
        for _, pt in ipairs(pts) do
          local z = trueZone(pt)
          tags[pt.ui] = true
          trues[z] = true
          if pt.cont == qcont then onCont = true end
          if pt.ui == qz then tagZone = true end
          if z == qz then inZone[#inZone + 1] = pt end
        end
        local function lbl(set)
          local out = {}
          for _, z in ipairs(sortedKeys(set)) do out[#out + 1] = mapLabel(z) end
          return table.concat(out, ", ")
        end
        local row = { id = qid, name = q[1], qz = qz, obj = obj.label, tags = lbl(tags), trues = lbl(trues) }
        local d, a = nearestPair(#inZone > 0 and inZone or pts, #gIn > 0 and gIn or gpts)
        row.d = d
        if a then
          row.at = string.format("%s %s,%s", mapLabel(a.ui), fmt1(a.x), fmt1(a.y))
          if a.zone ~= a.ui then
            row.at = row.at .. string.format(" = %s %s,%s", mapLabel(a.zone), fmt1(a.zx), fmt1(a.zy))
          end
        end
        if not onCont then
          c2.continent[#c2.continent + 1] = row
        elseif #inZone == 0 then
          c2.zone[#c2.zone + 1] = row
        elseif not tagZone then
          c2.tag[#c2.tag + 1] = row
        elseif #gIn > 0 and d and d > FAR_YARDS then
          c2.far[#c2.far + 1] = row
        end
      end
    end
  end
end
table.sort(c2.far, function(a, b) return a.d > b.d end)

---------------------------------------------------------------- report
local L = {}
local function w(s) L[#L + 1] = s or "" end

w("# Zone audit")
w()
w("Generated by `tools/audit_zones.lua` from DB/Quest.lua, DB/Spawns.lua and DB/MapBounds.lua. Read-only; regenerate after a DB rebuild.")
w()
w("## Method and limits")
w()
w(string.format("- A point's world position comes from DB/MapBounds.lua (the same math as Core/QuestDB.lua pctToWorld). %d NPCs and objects, %d points.", #sortedKeys(byEnt), #points))
w("- The repo has no zone shapes (those live in the client, `Compat.zoneAtMapPos`), only map rectangles, and they overlap. So the true zone of a point is decided by two votes. First the quest vote: every quest given within " .. QUEST_RADIUS .. " yd votes for its stored zone (the quest's zone sort, a source independent of the spawn tags). If that is not clear (at least " .. QUEST_MIN .. " quests and " .. math.floor(VOTE_SHARE * 100) .. "% of them), the spawn vote: every other NPC or object with a point within " .. VOTE_RADIUS .. " yd votes once for the map its nearest point there is filed under (at least " .. VOTE_MIN .. " votes and " .. math.floor(VOTE_SHARE * 100) .. "%). The winner must also be a map whose rectangle holds the point. The spawn vote alone fails at Raven Hill, where the givers and the mobs are all filed on Westfall; the quest vote is what catches it.")
w("- Limits: a lone spawn far from any giver or neighbour keeps its tag (false negatives). A camp on a real border can be pulled either way, and a quest sorted to the zone it is about rather than where it is given pulls its giver that way (false positives). Because the quest vote uses stored quest zones, the \"giver outside its quest zone\" list in check 3 only catches givers whose neighbourhood disagrees with them. Treat each line as a lead to confirm in game, not a verdict.")
w(string.format("- Check 2: objectives are q[17] kill NPCs, q[18] objects and q[19] items (via their I drop sources; items with more than %d sources are world drops and are skipped). Givers are q[9] NPCs and q[10] objects. \"Far\" means the nearest in-zone objective point is more than %d yd from the nearest giver point (a zone is about 2500 to 3500 yd across).", BIG_DROP, FAR_YARDS))
w()
w("## Totals")
w()
w(string.format("- Check 1, spawn filed on one map but standing in another zone: %d entity/zone pairs (+%d involving a capital city)", #c1zone, #c1city))
w(string.format("- Check 2a, objective on a different continent from the quest zone: %d", #c2.continent))
w(string.format("- Check 2b, objective not in the quest zone at all: %d", #c2.zone))
w(string.format("- Check 2c, objective in the quest zone only through a point filed on another map (the quest 323 class): %d", #c2.tag))
w(string.format("- Check 2d, objective in zone but more than %d yd from the giver: %d", FAR_YARDS, #c2.far))
local noPointsUsed = {}
for _, e in ipairs(extras.noPoints) do
  if referenced[e.key] then noPointsUsed[#noPointsUsed + 1] = e end
end
w(string.format("- Check 3: %d points outside 0..100; %d maps used but missing from MapBounds; %d quests on a zone with no MapBounds row (+%d with zone 0, not checked); %d givers standing outside their quest zone; %d givers not in Spawns; %d entities with no points (%d of them used by a quest); %d objective items with no drop row (vendor, crafted or start items, not listed)",
  #extras.outRange, #sortedKeys(missingMaps), #noZone, zoneZero, #c3giver, #missingRefs, #extras.noPoints, #noPointsUsed, extras.itemNoI or 0))
w()

local function c1line(g)
  local s = g.sample
  return string.format("- %s %s: filed %s %s,%s, stands in %s %s,%s (%d of %d points, %s vote %d/%d)",
    g.key, entName(g.key), mapLabel(g.tag), fmt1(s.x), fmt1(s.y), mapLabel(g.zone), fmt1(s.zx), fmt1(s.zy),
    g.n, g.of, s.how or "?", s.votes or 0, s.total or 0)
end

w("## Check 1: spawn filed on a map whose point is in another zone")
w()
w("Sorted by entity id. Coordinates are one sample point, first on the filed map, then on the zone it stands in.")
w()
for _, g in ipairs(c1zone) do w(c1line(g)) end
w()
w("### Involving a capital city (usually a city map inside its zone, lower priority)")
w()
for _, g in ipairs(c1city) do w(c1line(g)) end
w()

local function c2line(r)
  return string.format("- Q%d %s [zone %s]: %s; filed %s; stands in %s; nearest %s%s",
    r.id, r.name, mapLabel(r.qz), r.obj, r.tags, r.trues, r.at or "?",
    r.d and string.format(", %d yd from giver", math.floor(r.d + 0.5)) or ", no giver point")
end

w("## Check 2: quest objectives away from the quest's zone")
w()
w("### 2a. Different continent")
w()
for _, r in ipairs(c2.continent) do w(c2line(r)) end
w()
w("### 2b. Different zone (no objective point stands in the quest zone)")
w()
for _, r in ipairs(c2.zone) do w(c2line(r)) end
w()
w("### 2c. In zone only through a point filed on another map (misleading map tag)")
w()
for _, r in ipairs(c2.tag) do w(c2line(r)) end
w()
w(string.format("### 2d. Same zone but more than %d yd from the giver (farthest first)", FAR_YARDS))
w()
for _, r in ipairs(c2.far) do w(c2line(r)) end
w()

w("## Check 3: mechanical")
w()
w("### Maps used by spawns but missing from DB/MapBounds.lua")
w()
for _, ui in ipairs(sortedKeys(missingMaps)) do
  w(string.format("- %s: %d points", mapLabel(ui), missingMaps[ui]))
end
w()
w("### Points outside 0..100")
w()
for _, e in ipairs(extras.outRange) do
  w(string.format("- %s %s: %s %s,%s", e.key, e.name, mapLabel(e.ui), fmt1(e.x), fmt1(e.y)))
end
w()
w("### Quests on a zone with no MapBounds row (not checked above)")
w()
for _, e in ipairs(noZone) do
  w(string.format("- Q%d %s: zone %s", e.id, e.name, mapLabel(e.zone)))
end
w()
w("### Giver stands outside the stored quest zone")
w()
for _, s in ipairs(c3giver) do w("- " .. s) end
w()
w("### Givers not in Spawns")
w()
for _, s in ipairs(missingRefs) do w("- " .. s) end
w()
w("### Entities with no spawn points that a quest uses (giver, ender or objective)")
w()
for _, e in ipairs(noPointsUsed) do
  w(string.format("- %s %s", e.key, tostring(e.name)))
end
w()

local f = assert(io.open(OUT, "w"))
f:write(table.concat(L, "\n"))
f:close()
print(string.format("zone audit: wrote %s (check1 %d+%d city, 2a %d, 2b %d, 2c %d, 2d %d, givers-out %d)",
  OUT, #c1zone, #c1city, #c2.continent, #c2.zone, #c2.tag, #c2.far, #c3giver))
