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

--[[
  Triage (2026-12-17). Every row of checks 2a-2d, the givers outside their
  quest zone and check 4 gets a class: the first expected kind that explains
  it (dungeon, event, class quest, capital, travel or delivery, chain,
  QuestieDB agrees, ...), else a hand-reviewed reason from
  tools/audit_reviewed.lua, else [suspicious] at the top of its list. The
  Status section at the top of the report also comes from that file. Fix a
  suspicious row through the pipeline (tools/spawn_refile_exceptions.lua for
  a misfiled spawn) or review it there; the goal is 0 unexplained rows.
]]

--[[
  No-spawn triage (the last section). Two optional inputs sharpen it:
    --sources tools/cache/nospawn_sources.lua   (tools/nospawn_sources.py,
        what the cMaNGOS dump knows: spawn rows per map, summon scripts)
    --questie <TrueLevel-data>/questiedb        (QuestieDB Forever, through
        the tools/questie_forever.lua sandbox: spawns and zone per entity)
  Without them the section still classifies from DB/ alone, less sharply.
]]
local OUT = "docs/audits/zone-audit.md"
local SOURCES, QUESTIE
for i = 1, #(arg or {}) do
  if arg[i] == "--out" then
    OUT = arg[i + 1] or OUT
  elseif arg[i] == "--sources" then
    SOURCES = arg[i + 1]
  elseif arg[i] == "--questie" then
    QUESTIE = arg[i + 1]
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
for _, f in ipairs({ "DB/Meta.lua", "DB/MapBounds.lua", "DB/Quest.lua", "DB/Spawns.lua", "DB/Events.lua", "DB/Escorts.lua" }) do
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

---------------------------------------------------------------- inputs
-- Mask helpers and the optional source inputs (--sources, --questie), read
-- before check 2 so its classifier and the no-spawn triage both use them.
local function hasBit(mask, b)
  mask = tonumber(mask) or 0
  return math.floor(mask / b) % 2 == 1
end
local function factionOf(races)
  races = tonumber(races) or 0
  -- Same bits as Core/QuestDB.lua factionOf, Forever's added races included.
  local a = hasBit(races, 1) or hasBit(races, 4) or hasBit(races, 8) or hasBit(races, 64) or hasBit(races, 4294967296)
  local h = hasBit(races, 2) or hasBit(races, 16) or hasBit(races, 32) or hasBit(races, 128) or hasBit(races, 8589934592)
  if a and not h then return "A" end
  if h and not a then return "H" end
  return "AH"
end

-- Optional inputs.
local SRC = { N = {}, O = {} }
if SOURCES then
  local chunk = assert(loadfile(SOURCES))
  setfenv(chunk, {})
  SRC = chunk()
end
local QZ, QDUNGEON, QDB = {}, {}, nil
-- Area ids tools/vendor/conversion.json can turn into a zone map.
local AREA_UI = {}
do
  local cf = assert(io.open("tools/vendor/conversion.json", "rb"))
  local text = cf:read("*a")
  cf:close()
  for ui, area in text:gmatch('"ui_map_id":%s*(%d+).-"area_id":%s*(%d+)') do
    AREA_UI[tonumber(area)] = tonumber(ui)
  end
end
if QUESTIE then
  -- Questie zone ids: names for all, and the "Classic dungeons and raids"
  -- block of zones.lua as the instance set.
  local zf = assert(io.open(QUESTIE .. "/zones.lua", "rb"))
  local inDungeons = false
  for line in zf:lines() do
    if line:match("^%s*%-%-") then
      inDungeons = (line:match("Classic dungeons and raids") or line:match("Forever: instance areas")) ~= nil
    end
    local nm, id = line:match("^%s*([%u%d_]+)%s*=%s*(%d+)")
    if nm then
      QZ[tonumber(id)] = nm
      if inDungeons then QDUNGEON[tonumber(id)] = true end
    end
  end
  zf:close()
  QDB = dofile("tools/questie_forever.lua").load(QUESTIE)
end

-- Questie's view of one entity: open-world points by zone, instance points,
-- its zone guess, and whether it only has a patrol path.
local function questieView(key)
  if not QDB then return nil end
  local kind, id = key:sub(1, 1), tonumber(key:sub(2))
  local row = (kind == "N" and QDB.npcs or QDB.objects)[id]
  if not row then return { missing = true } end
  local spawns = row[kind == "N" and 7 or 4]
  local v = { open = {}, nOpen = 0, nInst = 0, zone = row[kind == "N" and 9 or 5], name = row[1] }
  if type(spawns) == "table" then
    for z, list in pairs(spawns) do
      for _, p in ipairs(type(list) == "table" and list or {}) do
        if type(p) == "table" and tonumber(p[1]) and p[1] >= 0 then
          if QDUNGEON[z] then
            v.nInst = v.nInst + 1
          else
            v.open[z] = (v.open[z] or 0) + 1
            v.nOpen = v.nOpen + 1
          end
        elseif QDUNGEON[z] then
          v.nInst = v.nInst + 1
        end
      end
    end
  end
  v.waypoints = kind == "N" and type(row[8]) == "table" and next(row[8]) ~= nil
  return v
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
        c3giver[#c3giver + 1] = { id = qid, gpts = gpts, zones = zones, keys = giverKeys,
          line = string.format("Q%d %s: zone %s, giver %s stands in %s",
            qid, q[1], mapLabel(qz), table.concat(giverKeys, ","), table.concat(zl, ", ")) }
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
        row.d, row.pt, row.pts, row.gpts, row.keys, row.trueSet = d, a, pts, gpts, obj.keys, trues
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

---------------------------------------------------------------- check 4
-- Check 4 (fix/note-quest): quests that share a name (usually one row per
-- faction) where every ender point is on another continent from both the
-- quest zone and every starter point. Swapped enders between the pair look
-- like this, but so does a real cross-faction trip: 79007 / 79008 "... and
-- that note you found" send each faction to the other's zone, and Questie's
-- base, fixes and in-game traces all agree. Confirm in the source before
-- changing a row; fix through tools/forever_overlay.lua, never DB/ by hand.
local function contsOf(keys)
  local set = {}
  for _, k in ipairs(keys) do
    for _, pt in ipairs(byEnt[k] or {}) do
      set[pt.cont] = true
    end
  end
  return set
end

local byName = {}
for _, qid in ipairs(sortedKeys(Q)) do
  local nm = Q[qid][1]
  if nm then
    byName[nm] = byName[nm] or {}
    local list = byName[nm]
    list[#list + 1] = qid
  end
end
local c4, c4mutual = {}, 0
for _, nm in ipairs(sortedKeys(byName)) do
  local ids = byName[nm]
  if #ids >= 2 then
    for _, qid in ipairs(ids) do
      local q = Q[qid]
      local enders = contsOf(idsTo(q[12], "N", idsTo(q[13], "O", {})))
      local starters = contsOf(idsTo(q[9], "N", idsTo(q[10], "O", {})))
      local _, _, zoneCont = toWorld(q[6] or 0, 50, 50)
      if zoneCont then
        starters[zoneCont] = true
      end
      local anyEnd, near = false, false
      for c in pairs(enders) do
        anyEnd = true
        if starters[c] then
          near = true
        end
      end
      if anyEnd and not near then
        -- Mutual: a namesake ends where this one starts and starts where
        -- this one ends, the shape a swap between the pair would leave.
        local others, mutual = {}, false
        for _, o in ipairs(ids) do
          if o ~= qid then
            others[#others + 1] = "Q" .. o
            local oq = Q[o]
            local oEnd = contsOf(idsTo(oq[12], "N", idsTo(oq[13], "O", {})))
            local oStart = contsOf(idsTo(oq[9], "N", idsTo(oq[10], "O", {})))
            for c in pairs(enders) do
              for s in pairs(starters) do
                if oStart[c] and oEnd[s] then
                  mutual = true
                end
              end
            end
          end
        end
        c4[#c4 + 1] = { id = qid, line = string.format("Q%d %s: zone %s, enders %s, same name as %s%s",
          qid, nm, mapLabel(q[6]), table.concat(idsTo(q[12], "N", idsTo(q[13], "O", {})), " "),
          table.concat(others, " "), mutual and " (mutual)" or "") }
        if mutual then
          c4mutual = c4mutual + 1
        end
      end
    end
  end
end
---------------------------------------------------------------- classifier
-- Every row of checks 2a, 2b, 2d, the givers outside their quest zone and
-- check 4 gets a class: the first expected kind that explains it, or a
-- reviewed reason from tools/audit_reviewed.lua, or "suspicious". The
-- report lists the suspicious rows first; the goal is none.
local REVIEWED_FILE = dofile("tools/audit_reviewed.lua")
local REVIEWED = REVIEWED_FILE.rows
local AM = dofile("tools/area_map.lua")
local QF_KEYS = dofile("tools/questie_forever.lua").questKeys

local CLASS_TEXT = {
  event = "holiday, War Effort or Questie-hidden quest",
  battleground = "battleground quest",
  dungeon = "dungeon quest: the objective is inside an instance",
  class = "class quest (one or two classes): class quests send you far",
  capital = "capital-city quest or giver: the city map sits inside its zone (an objective row only when its points stand in a city or the quest zone)",
  ender = "travel or delivery: the objective (or giver) is where the quest ends",
  chain = "in the zone of a quest in the same chain (a giver row only when QuestieDB sorts the quest there or files the giver on that map)",
  giverzone = "objective in the zone the giver stands in; the stored zone names another",
  near = "objective within the far limit of the giver: a camp across a border",
  objective = "quest zone is the zone of its objectives, not of its giver",
  rect = "quest zone's map rectangle holds the giver: a border the vote decides the other way (only when QuestieDB sorts the quest there or files the giver on that map)",
  weak = "only a giver `chain` or `rect` match, with no QuestieDB sort or point agreeing: listed under Weak matches, counted as unexplained until fixed or reviewed",
  sorted = "QuestieDB sorts the quest to the same zone and puts the giver at the same place: the zone names where the quest is about",
  source = "QuestieDB Forever puts it at the same place: the sources agree",
  reviewed = "reviewed by hand, reason given",
  suspicious = "no reason found: check it",
}
local CLASS_ORDER = { "event", "battleground", "dungeon", "class", "capital", "ender", "chain",
  "giverzone", "near", "objective", "rect", "sorted", "source", "reviewed", "weak", "suspicious" }
local BG_MAPS = { [1459] = true, [1460] = true, [1461] = true, [2524] = true }

-- One or two class bits, as Core/QuestDB.lua isClassMask.
local function classQuest(q)
  local mask, n, b = tonumber(q[5]) or 0, 0, 1
  for _ = 1, 12 do
    if hasBit(mask, b) then n = n + 1 end
    b = b * 2
  end
  return n >= 1 and n <= 2
end

-- Chain neighbours: q[8] next, q[14] and q[15] prerequisites, and every
-- quest that names this one in those fields.
local chainOf = {}
local function link(a, b)
  if a and b and a ~= 0 and b ~= 0 and Q[a] and Q[b] then
    chainOf[a] = chainOf[a] or {}
    chainOf[b] = chainOf[b] or {}
    chainOf[a][b], chainOf[b][a] = true, true
  end
end
for qid, q in pairs(Q) do
  link(qid, tonumber(q[8]))
  for _, f in ipairs({ 14, 15 }) do
    if type(q[f]) == "table" then
      for _, p in ipairs(q[f]) do link(qid, p) end
    elseif tonumber(q[f]) then
      link(qid, tonumber(q[f]))
    end
  end
end

-- Zones a set of entity keys stands in (true zone of each point).
local function zonesOf(keys)
  local set = {}
  for _, pt in ipairs(entPoints(keys)) do set[trueZone(pt)] = true end
  return set
end
local function enderKeys(q) return idsTo(q[12], "N", idsTo(q[13], "O", {})) end
local function giverKeysOf(q) return idsTo(q[9], "N", idsTo(q[10], "O", {})) end
local function chainZones(qid)
  local set = {}
  for o in pairs(chainOf[qid] or {}) do
    if Q[o][6] then set[Q[o][6]] = true end
    for z in pairs(zonesOf(giverKeysOf(Q[o]))) do set[z] = true end
  end
  return set
end
local function anyIn(a, b)
  for k in pairs(a) do
    if b[k] then return true end
  end
  return false
end

-- QuestieDB points of one entity in world yards, via the area to map
-- table (tools/vendor/conversion.json).
local qPts = {}
local function questiePoints(key)
  if qPts[key] then return qPts[key] end
  local out = {}
  if QDB then
    local kind, id = key:sub(1, 1), tonumber(key:sub(2))
    local row = (kind == "N" and QDB.npcs or QDB.objects)[id]
    local spawns = row and row[kind == "N" and 7 or 4]
    for area, list in pairs(type(spawns) == "table" and spawns or {}) do
      local ui = AM.toUi(area) or AREA_UI[area]
      if ui and B[ui] then
        for _, p in ipairs(type(list) == "table" and list or {}) do
          if type(p) == "table" and tonumber(p[1]) and tonumber(p[2]) and p[1] >= 0 then
            local wx, wy, cont = toWorld(ui, p[1], p[2])
            out[#out + 1] = { wx = wx, wy = wy, cont = cont, ui = ui }
          end
        end
      end
    end
  end
  qPts[key] = out
  return out
end
-- True when QuestieDB has a point of the same entity within 75 yd.
local function sourceAgrees(pt)
  for _, q in ipairs(questiePoints(pt.ent)) do
    if q.cont == pt.cont and dist(q, pt) <= 75 then return true end
  end
  return false
end
local function instanceOnly(keys)
  if not QDB then return false end
  for _, k in ipairs(keys) do
    local v = questieView(k)
    if v and v.nInst > 0 then return true end
  end
  return false
end

local function common(qid)
  local q = Q[qid]
  if (QD.EV or {})[qid] or (QD.WE or {})[qid] or (QD.HID or {})[qid] then return "event" end
  if BG_MAPS[q[6]] then return "battleground" end
  if hasBit(q[7], 1) then return "dungeon" end
  if classQuest(q) then return "class" end
  if CITIES[q[6]] then return "capital" end
  return nil
end

-- A true zone of the row's points that is neither a city nor the quest
-- zone: a capital-city giver or quest zone does not explain that point.
local function strayZone(r, q)
  for z in pairs(r.trueSet or {}) do
    if not CITIES[z] and z ~= q[6] then return true end
  end
  return false
end

-- Check 2 row (2a, 2b, 2d).
local function classifyObjective(r)
  local q = Q[r.id]
  local stray = strayZone(r, q)
  local c = common(r.id)
  if c and not (c == "capital" and stray) then return c end
  if instanceOnly(r.keys) then return "dungeon" end
  -- 2c: the point does stand in the quest zone; only its tag is off. No
  -- geography class explains a wrong tag, so the row is fixed or reviewed.
  if r.list == "tag" then return nil end
  local gz = zonesOf(giverKeysOf(q))
  for z in pairs(gz) do
    if CITIES[z] and not stray then return "capital" end
  end
  local list = r.list
  local ez = zonesOf(enderKeys(q))
  if list ~= "far" then
    if anyIn(r.trueSet, ez) and not ez[q[6]] then return "ender" end
    if anyIn(r.trueSet, chainZones(r.id)) then return "chain" end
    if anyIn(r.trueSet, gz) then return "giverzone" end
    if list == "zone" and r.d and r.d <= FAR_YARDS then return "near" end
  else
    -- In zone but far from the giver: the quest ends near the work.
    local epts = entPoints(enderKeys(q))
    if r.pt and #epts > 0 and (nearestPair({ r.pt }, epts) or math.huge) <= FAR_YARDS then return "ender" end
  end
  -- The reported point, or (no giver on that continent, so no nearest
  -- pair) any objective point, confirmed by QuestieDB.
  if r.pt then
    if sourceAgrees(r.pt) then return "source" end
  else
    for _, pt in ipairs(r.pts) do
      if sourceAgrees(pt) then return "source" end
    end
  end
  return nil
end

-- QuestieDB sorts the quest to zone qz (a zone, not a dungeon sort that
-- happens to share a map id).
local function sortAgrees(qid, qz)
  local qq = QDB and QDB.quests[qid]
  local qzs = qq and qq[QF_KEYS.zoneOrSort]
  return qzs ~= nil and not QDUNGEON[qzs] and AM.toUi(qzs) == qz
end

-- Giver standing outside its quest zone. `chain` and `rect` are weak on
-- their own: they count only when QuestieDB sorts the quest to its zone or
-- files a point of the giver on that zone's map;
-- otherwise the row is marked g.weak and falls through to the later classes.
local function classifyGiver(g)
  local q = Q[g.id]
  local c = common(g.id)
  if c then return c end
  for z in pairs(g.zones) do
    if CITIES[z] then return "capital" end
  end
  local qz = q[6]
  local function backed()
    if sortAgrees(g.id, qz) then return true end
    for _, pt in ipairs(g.gpts) do
      for _, sp in ipairs(questiePoints(pt.ent)) do
        if sp.ui == qz then return true end
      end
    end
    return false
  end
  if zonesOf(enderKeys(q))[qz] then return "ender" end
  if chainZones(g.id)[qz] then
    if backed() then return "chain" end
    g.weak = g.weak or "chain"
  end
  local saved = extras.itemNoI -- objectives() counts items with no drop row
  local objs = objectives(q, {}, g.id)
  extras.itemNoI = saved
  for _, obj in ipairs(objs) do
    if zonesOf(obj.keys)[qz] then return "objective" end
  end
  for _, pt in ipairs(g.gpts) do
    if holders(pt.cont, pt.wx, pt.wy)[qz] then
      if backed() then return "rect" end
      g.weak = g.weak or "rect"
      break
    end
  end
  for _, pt in ipairs(g.gpts) do
    for _, sp in ipairs(questiePoints(pt.ent)) do
      if sp.ui == qz then return "source" end
    end
  end
  -- QuestieDB sorts the quest to the same zone (a zone, not a dungeon sort
  -- that happens to share a map id) and puts the giver where the DB does.
  if sortAgrees(g.id, qz) then
    for _, pt in ipairs(g.gpts) do
      if sourceAgrees(pt) then return "sorted" end
    end
  end
  return nil
end

-- Check 4 row: Questie's enders for the quest are the DB's.
local function classifyNamesake(r)
  local c = common(r.id)
  if c then return c end
  local qq = QDB and QDB.quests[r.id]
  local fin = qq and qq[3]
  if type(fin) == "table" then
    -- finishedBy = { npcIds, objectIds }; the DB's q[12] NPCs, q[13] objects.
    for _, pair in ipairs({ { 1, 12 }, { 2, 13 } }) do
      local mine = {}
      for _, id in ipairs(type(Q[r.id][pair[2]]) == "table" and Q[r.id][pair[2]] or {}) do mine[id] = true end
      for _, id in ipairs(type(fin[pair[1]]) == "table" and fin[pair[1]] or {}) do
        if mine[id] then return "source" end
      end
    end
  end
  return nil
end

-- Classify a list: r.class and r.why on each row, counts per class.
-- reviewedSeen: reviewed keys whose row still appears unexplained; any
-- other key in tools/audit_reviewed.lua is stale.
local reviewedSeen = {}
local weakRows = {}
local function classifyList(rows, listName, fn, keyOf)
  local counts = {}
  for _, r in ipairs(rows) do
    r.list = listName
    local c = fn(r)
    local key = keyOf(r)
    if not c and REVIEWED[key] then
      reviewedSeen[key] = true
      c, r.why = "reviewed", REVIEWED[key]
    end
    if not c and r.weak then
      c = "weak"
      weakRows[#weakRows + 1] = r
    end
    r.class = c or "suspicious"
    r.key = key
    counts[r.class] = (counts[r.class] or 0) + 1
  end
  return counts
end
local function objKey(list)
  return function(r) return list .. " Q" .. r.id .. " " .. r.obj:match("^(%S+)") end
end
local triageCounts = {
  ["2a"] = classifyList(c2.continent, "continent", classifyObjective, objKey("2a")),
  ["2b"] = classifyList(c2.zone, "zone", classifyObjective, objKey("2b")),
  ["2c"] = classifyList(c2.tag, "tag", classifyObjective, objKey("2c")),
  ["2d"] = classifyList(c2.far, "far", classifyObjective, objKey("2d")),
  giver = classifyList(c3giver, "giver", classifyGiver, function(r) return "giver Q" .. r.id end),
  ["4"] = classifyList(c4, "namesake", classifyNamesake, function(r) return "4 Q" .. r.id end),
}

local function countLine(counts)
  local out = {}
  for _, c in ipairs(CLASS_ORDER) do
    if counts[c] then out[#out + 1] = c .. " " .. counts[c] end
  end
  return table.concat(out, ", ")
end
local function total(counts)
  local n = 0
  for _, v in pairs(counts) do n = n + v end
  return n
end

-- Suspicious rows first, then by class order (stable within a class).
local RANK = {}
for i, c in ipairs(CLASS_ORDER) do RANK[c] = i end
local function byClass(rows)
  local out = {}
  for i, r in ipairs(rows) do out[i] = { r = r, i = i } end
  table.sort(out, function(a, b)
    local ra = (a.r.class == "suspicious" or a.r.class == "weak") and 0 or RANK[a.r.class]
    local rb = (b.r.class == "suspicious" or b.r.class == "weak") and 0 or RANK[b.r.class]
    if ra ~= rb then return ra < rb end
    return a.i < b.i
  end)
  for i, e in ipairs(out) do out[i] = e.r end
  return out
end
local function tagOf(r)
  if r.class == "reviewed" then return "[reviewed: " .. r.why .. "] " end
  return "[" .. r.class .. "] "
end

---------------------------------------------------------------- report
local L = {}
local function w(s) L[#L + 1] = s or "" end

w("# Zone audit")
w()
w("Generated by `tools/audit_zones.lua` from DB/Quest.lua, DB/Spawns.lua and DB/MapBounds.lua. Read-only; regenerate after a DB rebuild.")
w()
w("## Status")
w()
for _, s in ipairs(REVIEWED_FILE.status or {}) do w("- " .. s) end
w()
w("Triage of the review lists. Each row gets the first class that explains it (tags in the lists below); a row no class explains is either reviewed by hand in `tools/audit_reviewed.lua`, with its reason, or shown as `[suspicious]` at the top of its list.")
w()
local unexplained = 0
for _, e in ipairs({ { "2a", "2a different continent" }, { "2b", "2b different zone" },
  { "2c", "2c misleading map tag" }, { "2d", "2d far from the giver" },
  { "giver", "givers outside their quest zone" }, { "4", "check 4 same-name pairs" } }) do
  local counts = triageCounts[e[1]]
  unexplained = unexplained + (counts.suspicious or 0) + (counts.weak or 0)
  w(string.format("- %s: %d (%s)", e[2], total(counts), countLine(counts)))
end
local stale = {}
for _, k in ipairs(sortedKeys(REVIEWED)) do
  if not reviewedSeen[k] then stale[#stale + 1] = k end
end
w(string.format("- Unexplained rows: %d. Stale reviewed keys (row gone, remove the line): %s", unexplained,
  #stale > 0 and table.concat(stale, ", ") or "none"))
w()
w(string.format("Weak matches (%d): rows only a giver `chain` or `rect` match explains, with no QuestieDB sort or point agreeing. Fix each through `tools/spawn_refile_exceptions.lua` or review it in `tools/audit_reviewed.lua`.", #weakRows))
w()
for _, r in ipairs(weakRows) do
  w(string.format("- `%s` (%s): %s", r.key, r.weak, Q[r.id][1] or ""))
end
if #weakRows > 0 then w() end
w("Classes:")
w()
for _, c in ipairs(CLASS_ORDER) do w(string.format("- `%s`: %s", c, CLASS_TEXT[c])) end
w()
w("The no-spawn triage at the end also reads the cMaNGOS dump and QuestieDB Forever when given:")
w()
w("```bash")
w("python3 tools/nospawn_sources.py --sql <TrueLevel-data>/serverdb/ClassicDB_1_12_1_z2815.sql.gz --out tools/cache/nospawn_sources.lua")
w("luajit tools/audit_zones.lua --sources tools/cache/nospawn_sources.lua --questie <TrueLevel-data>/questiedb")
w("```")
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
  return string.format("- %sQ%d %s [zone %s]: %s; filed %s; stands in %s; nearest %s%s",
    r.class and tagOf(r) or "", r.id, r.name, mapLabel(r.qz), r.obj, r.tags, r.trues, r.at or "?",
    r.d and string.format(", %d yd from giver", math.floor(r.d + 0.5)) or ", no giver point")
end

w("## Check 2: quest objectives away from the quest's zone")
w()
w("### 2a. Different continent")
w()
for _, r in ipairs(byClass(c2.continent)) do w(c2line(r)) end
w()
w("### 2b. Different zone (no objective point stands in the quest zone)")
w()
for _, r in ipairs(byClass(c2.zone)) do w(c2line(r)) end
w()
w("### 2c. In zone only through a point filed on another map (misleading map tag)")
w()
for _, r in ipairs(byClass(c2.tag)) do w(c2line(r)) end
w()
w(string.format("### 2d. Same zone but more than %d yd from the giver (farthest first)", FAR_YARDS))
w()
for _, r in ipairs(byClass(c2.far)) do w(c2line(r)) end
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
for _, r in ipairs(byClass(c3giver)) do w("- " .. tagOf(r) .. r.line) end
w()
w("### Givers not in Spawns")
w()
for _, s in ipairs(missingRefs) do w("- " .. s) end
w()
---------------------------------------------------------------- no-spawn triage
-- Every entity with no points that a quest uses, the quests and how, and
-- one class: (c) unavailable, (a) instance-only, (b) summoned / event /
-- escort, (d) open-world spawn missing. First match in that order wins.
-- Quest uses of each no-point entity.
local uses, noPointSet = {}, {}
for _, e in ipairs(extras.noPoints) do noPointSet[e.key] = true end
local function use(key, qid, how)
  if noPointSet[key] then
    uses[key] = uses[key] or {}
    table.insert(uses[key], { qid = qid, how = how })
  end
end
for _, qid in ipairs(sortedKeys(Q)) do
  local q = Q[qid]
  for _, k in ipairs(idsTo(q[9], "N", idsTo(q[10], "O", {}))) do use(k, qid, "giver") end
  for _, k in ipairs(idsTo(q[12], "N", idsTo(q[13], "O", {}))) do use(k, qid, "ender") end
  for _, k in ipairs(idsTo(q[17], "N", {})) do use(k, qid, "kill") end
  for _, k in ipairs(idsTo(q[18], "O", {})) do use(k, qid, "object") end
  if type(q[19]) == "table" then
    for _, item in ipairs(q[19]) do
      local drop = I[item]
      if drop then
        local keys = idsTo(drop[2], "O", idsTo(drop[1], "N", {}))
        if #keys <= BIG_DROP then
          for _, k in ipairs(keys) do use(k, qid, "drop I" .. item) end
        end
      end
    end
  end
end

local HID, WE, EV, ESC = QD.HID or {}, QD.WE or {}, QD.EV or {}, TrueLevel.Escorts or {}
local BG_MAP = { [1459] = true, [1460] = true, [1461] = true }
local function questUnavailable(qid)
  if HID[qid] then return "Questie hides it on Forever" end
  if WE[qid] then return "War Effort" end
  if BG_MAP[Q[qid][6]] then return "battleground" end
  return nil
end
local function questInstance(qid)
  local q = Q[qid]
  if hasBit(q[7], 1) then return "dungeon flag" end
  if q[6] and q[6] ~= 0 and not B[q[6]] then return "zone " .. q[6] .. " has no map" end
  return nil
end
local function every(list, f)
  local why
  for _, u in ipairs(list) do
    local r = f(u.qid)
    if not r then return nil end
    why = why or r
  end
  return why
end

local triage = { c = {}, a = {}, b = {}, d = {} }
for _, key in ipairs(sortedKeys(uses)) do
  local name = entName(key)
  local kind, id = key:sub(1, 1), tonumber(key:sub(2))
  local src = SRC[kind] and SRC[kind][id] or {}
  local qv = questieView(key)
  local e = { key = key, name = name, uses = uses[key], src = src, qv = qv }
  -- Server spawn rows: open world (maps 0, 1) and instanced.
  local srvOpen, srvInst = 0, 0
  for m, n in pairs(src.maps or {}) do
    if m == 0 or m == 1 then srvOpen = srvOpen + n else srvInst = srvInst + n end
  end
  local why = nil
  local up = name:upper()
  if up:find("UNUSED") or up:find("ZZOLD") or up:find("DEPRECATED") or up:find("%[PH%]") then
    e.class, why = "c", "name marks it unused"
  else
    local r = every(uses[key], questUnavailable)
    if r then e.class, why = "c", "every quest using it: " .. r end
  end
  if not e.class then
    if srvInst > 0 and srvOpen == 0 then
      local ml = {}
      for _, m in ipairs(sortedKeys(src.maps)) do ml[#ml + 1] = "map " .. m end
      e.class, why = "a", "server spawns only in " .. table.concat(ml, ", ")
    elseif qv and qv.nInst > 0 and qv.nOpen == 0 then
      e.class, why = "a", "Questie spawns only in instance zones"
    elseif qv and qv.zone and QDUNGEON[qv.zone] and (qv.nOpen or 0) == 0 then
      e.class, why = "a", "Questie zone " .. tostring(QZ[qv.zone])
    else
      local r = every(uses[key], questInstance)
      if r then e.class, why = "a", "every quest using it: " .. r end
    end
  end
  if not e.class then
    if src.summon then
      e.class, why = "b", "server summons it (" .. src.summon .. ")"
    elseif src.escort then
      e.class, why = "b", "server escort path (script_waypoint)"
    elseif src.event then
      e.class, why = "b", "game_event spawn"
    else
      for _, u in ipairs(uses[key]) do
        if ESC[u.qid] then why = "escort quest Q" .. u.qid break end
        if EV[u.qid] then why = "event quest Q" .. u.qid .. " (" .. EV[u.qid][1] .. ")" break end
      end
      if why then
        e.class = "b"
      elseif qv and qv.waypoints and qv.nOpen == 0 then
        e.class, why = "b", "Questie has a path but no spawn"
      end
    end
  end
  if not e.class then
    e.class = "d"
    local fill = {}
    if (src.pts or 0) > 0 then
      fill[#fill + 1] = string.format("cMaNGOS dump %d pts (%s %s,%s)", src.pts, mapLabel(src.sample[1]),
        fmt1(src.sample[2]), fmt1(src.sample[3]))
    end
    if qv and qv.nOpen > 0 then
      -- A Questie zone converts to a zone map only when conversion.json has
      -- a transform for that area id; otherwise no pipeline can place it.
      local zl, conv = {}, false
      for _, z in ipairs(sortedKeys(qv.open)) do
        zl[#zl + 1] = (QZ[z] or tostring(z)) .. " " .. qv.open[z] .. (AREA_UI[z] and "" or " (no map transform)")
        conv = conv or AREA_UI[z] ~= nil
      end
      fill[#fill + 1] = "Questie Forever " .. table.concat(zl, ", ")
      if conv then
        -- refresh_forever.lua fills only rows a Forever quest (>= 80000)
        -- reaches through its objectives, and never a row a classic quest uses.
        local forever, objective = true, false
        for _, u in ipairs(uses[key]) do
          if u.qid < 80000 then forever = false end
          if u.how ~= "giver" and u.how ~= "ender" then objective = true end
        end
        if forever and objective then
          e.tool = "refresh_forever.lua"
        elseif forever then
          e.tool = "nothing yet: refresh_forever.lua fills objective rows only, this is a giver or ender"
        else
          e.tool = "nothing yet: a classic quest uses it; only a full build_questdb.lua Questie gap-fill adds it"
        end
      end
    end
    if (src.pts or 0) > 0 then e.tool = "refresh_spawns.lua (dump)" end
    e.fill = #fill > 0 and table.concat(fill, "; ") or nil
    why = e.fill and "open-world source exists" or ("no source has a spawn" ..
      (qv and (qv.missing and " (no Questie row)" or " (Questie row has no points)") or ""))
  end
  e.why = why
  -- Rank by the most relevant quest: Alliance or both first, then level.
  local best
  for _, u in ipairs(uses[key]) do
    local q = Q[u.qid]
    local lvl = (q[2] or 0) > 0 and q[2] or (q[3] or 0)
    local fac = factionOf(q[4])
    local rk = (fac == "H" and 1 or 0) * 1000 + ((lvl >= 1 and lvl <= 40) and 0 or 100) + lvl
    if not best or rk < best.rk then best = { rk = rk, lvl = lvl, fac = fac } end
  end
  e.rk, e.lvl, e.fac = best.rk, best.lvl, best.fac
  table.insert(triage[e.class], e)
end
for _, list in pairs(triage) do
  table.sort(list, function(x, y)
    if x.rk ~= y.rk then return x.rk < y.rk end
    return x.key < y.key
  end)
end

local function usesText(e)
  local out = {}
  for i, u in ipairs(e.uses) do
    if i > 4 then out[#out + 1] = "+" .. (#e.uses - 4) .. " more" break end
    local q = Q[u.qid]
    out[#out + 1] = string.format("Q%d %s (%s %d, %s)", u.qid, q[1], factionOf(q[4]), q[2] or 0, u.how)
  end
  return table.concat(out, "; ")
end

local nDropOnly = 0
for _, key in ipairs(sortedKeys(uses)) do
  if not referenced[key] then nDropOnly = nDropOnly + 1 end
end
local nFill, nTool = 0, 0
for _, e in ipairs(triage.d) do
  if e.fill then nFill = nFill + 1 end
  if e.tool then nTool = nTool + 1 end
end

w("### Entities with no spawn points that a quest uses, classified")
w()
w(string.format("%d entities (%d as giver, ender, kill or object target; %d more only as an item-drop source, drop lists of at most %d sources). Inputs: DB/%s%s.",
  #sortedKeys(uses), #sortedKeys(uses) - nDropOnly, nDropOnly, BIG_DROP,
  SOURCES and (", " .. SOURCES .. " (tools/nospawn_sources.py, cMaNGOS dump)") or ", no --sources",
  QUESTIE and ", QuestieDB Forever (--questie)" or ", no --questie"))
w()
w("Classes, first match wins, in this order:")
w()
w("- (c) unavailable: the name says UNUSED / ZZOLD / DEPRECATED / [PH], or every quest using it is hidden on Forever (DB/Events.lua HID, the Questie blacklist), War Effort (WE) or a battleground quest.")
w("- (a) instance-only: the cMaNGOS dump spawns it only on instance maps (map id other than 0 and 1), or Questie spawns it only in a classic dungeon or raid zone (zones.lua block), or Questie's zone guess is one, or every quest using it carries the dungeon flag or a zone with no map.")
w("- (b) summoned / event / escort: the dump summons it (a dbscript TEMP_SUMMON, an EventAI summon, or a spell summon effect), gives it an escort path (script_waypoint) or a game_event spawn, or a quest using it is in DB/Escorts.lua or DB/Events.lua EV, or Questie has a patrol path but no spawn.")
w("- (d) open-world spawn missing: none of the above. \"fill\" names a source that has open-world points the DB never received.")
w()
w(string.format("Counts: (c) %d, (a) %d, (b) %d, (d) %d. Of (d), %d have an open-world point in some source and %d of those convert to a zone map, so a pipeline run (the tool after \"via\") can fill them; the rest sit in a zone conversion.json has no transform for.",
  #triage.c, #triage.a, #triage.b, #triage.d, nFill, nTool))
w()
local function triageLine(e)
  return string.format("- %s %s [%s %d]: %s. Used by %s%s%s", e.key, tostring(e.name), e.fac, e.lvl, e.why,
    usesText(e), e.fill and (". Fill: " .. e.fill) or "", e.tool and (" via " .. e.tool) or "")
end
w("#### (d) Open-world spawn missing (Alliance or both first, levels 1-40 first, then by level; Horde-only last)")
w()
for _, e in ipairs(triage.d) do w(triageLine(e)) end
w()
w("#### (b) Summoned, event or escort")
w()
for _, e in ipairs(triage.b) do w(triageLine(e)) end
w()
w("#### (a) Instance-only")
w()
for _, e in ipairs(triage.a) do w(triageLine(e)) end
w()
w("#### (c) Unused or not available on Forever")
w()
for _, e in ipairs(triage.c) do w(triageLine(e)) end
w()
print(string.format("no-spawn triage: c %d, a %d, b %d, d %d (fill %d)", #triage.c, #triage.a, #triage.b, #triage.d, nFill) .. string.format(", convertible %d", nTool))

w("## Check 4: same-name quest whose enders are all on another continent")
w()
w("From both the quest zone and every starter. (mutual): a namesake ends where this one starts and starts where this one ends, the shape a swap would leave; a real cross-faction trip looks the same. Confirm in the source first.")
w()
for _, r in ipairs(byClass(c4)) do w("- " .. tagOf(r) .. r.line) end
w()
print(string.format("check 4: %d same-name quests with every ender on another continent, %d mutual", #c4, c4mutual))

local f = assert(io.open(OUT, "w"))
f:write(table.concat(L, "\n"))
f:close()
print(string.format("zone audit: wrote %s (check1 %d+%d city, 2a %d, 2b %d, 2c %d, 2d %d, givers-out %d)",
  OUT, #c1zone, #c1city, #c2.continent, #c2.zone, #c2.tag, #c2.far, #c3giver))
