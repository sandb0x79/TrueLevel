--[[
  TrueLevel-owned spawn correction: re-file an objective spawn point onto the
  map of the zone it stands in, when the source filed it on a neighbour map.

  0.17.63: the spawn sources file a point under the smallest map rectangle
  that holds it, and rectangles overlap. Quest 323 Proving Your Worth
  (Duskwood) kills Skeletal Raiders filed on Westfall (1436) at 74.9,42.5,
  which is Raven Hill in Duskwood (16.2,37.5). The world point was right, so
  the arrow found it, but everything that groups work by step.where.mapID
  did not: Planner.score drops a step whose map is not the focus zone, the
  zone buckets put Hogger (Elwynn) under Westfall, and Areas.inAreaPoints
  (the in-area nearest-mob arrow) reads only points filed on the player's
  map. Re-filing at the source fixes every reader at once.

  The rule is the zone audit's "true zone" (tools/audit_zones.lua):
    1. Quest-zone vote: every quest given (q[9] NPC, q[10] object) within
       QUEST_RADIUS yards votes its stored zone (q[6]). A winner needs
       QUEST_MIN distinct quests and VOTE_SHARE of the votes.
    2. Otherwise a spawn-tag vote: every other NPC or object with a point
       within VOTE_RADIUS yards votes the map that point is filed on
       (VOTE_MIN entities, VOTE_SHARE).
  A point moves only when all hold:
    - its entity is an objective of a quest (kill q[17], object q[18], or a
      source of an item q[19] with at most BIG_DROP sources) whose stored
      zone is the true zone of the point;
    - the point is filed on another map of the SAME continent;
    - the true zone's rectangle (DB/MapBounds.lua) holds the point.
  The point keeps its world position: only the map tag and the percent
  change (rounded to 0.1, the precision DB/Spawns.lua stores). Votes are
  taken on the table as it stands; apply repeats until nothing moves, so a
  second run changes nothing.

  Exceptions: tools/spawn_refile_exceptions.lua lists entities the vote
  cannot move (a capital-city tag, a giver kept by another zone's quest, no
  clear vote) with the source evidence for each; M.apply moves those first,
  through the same onMap guard.

  Used by:
    tools/build_questdb.lua, tools/refresh_forever.lua,
      tools/refresh_spawns.lua and tools/refresh_item_links.lua, after
      tools/spawn_drops.lua and before they write DB/Spawns.lua (M.apply);
    tools/apply_spawn_refile.lua, the repair route for the committed DB/;
    tests/refile_spawns_spec.lua.
]]

local M = {}

-- Same tunables as tools/audit_zones.lua.
M.VOTE_RADIUS = 150
M.VOTE_MIN = 3
M.VOTE_SHARE = 0.6
M.QUEST_RADIUS = 300
M.QUEST_MIN = 2
M.BIG_DROP = 25
-- Capital cities: their rectangles sit inside a zone's (Stormwind City in
-- Elwynn), so a vote cannot tell the two apart. Never a source or target.
M.CITIES = { [1453] = true, [1454] = true, [1455] = true, [1456] = true, [1457] = true, [1458] = true }

-- Map percent to world yards and back; same formulas as Core/QuestDB.lua
-- pctToWorld / worldToPct. B[ui] = { continent, left, right, top, bottom
-- [, sx, ox, sy, oy] }.
function M.toWorld(B, ui, x, y)
  local b = B[ui]
  if not b then
    return nil
  end
  local rx, ry = x, y
  if b[6] and b[6] ~= 0 then rx = (x - (b[7] or 0)) / b[6] end
  if b[8] and b[8] ~= 0 then ry = (y - (b[9] or 0)) / b[8] end
  return b[4] - (ry / 100) * (b[4] - b[5]), b[2] - (rx / 100) * (b[2] - b[3]), b[1]
end

function M.toPct(B, ui, wx, wy)
  local b = B[ui]
  local x = 100 * (b[2] - wy) / (b[2] - b[3])
  local y = 100 * (b[4] - wx) / (b[4] - b[5])
  if b[6] then x = x * b[6] + (b[7] or 0) end
  if b[8] then y = y * b[8] + (b[9] or 0) end
  return x, y
end

-- The point on map `target`, or nil when target is on another continent or
-- its rectangle does not hold the point. The guard every move goes through.
function M.onMap(B, ui, x, y, target)
  local wx, wy, cont = M.toWorld(B, ui, x, y)
  local b = B[target]
  if not wx or not b or b[1] ~= cont then
    return nil
  end
  local tx, ty = M.toPct(B, target, wx, wy)
  if tx < 0 or tx > 100 or ty < 0 or ty > 100 then
    return nil
  end
  return tx, ty
end

local function round1(v)
  return math.floor(v * 10 + 0.5) / 10
end

local function ids(list)
  return type(list) == "table" and list or {}
end

-- objectiveZones[key] = { [zone] = true } for every N/O objective entity.
local function objectiveZones(Q, I, B)
  local out = {}
  local function add(key, zone)
    out[key] = out[key] or {}
    out[key][zone] = true
  end
  for _, q in pairs(Q) do
    local zone = q[6]
    if zone and B[zone] then
      for _, id in ipairs(ids(q[17])) do add("N" .. id, zone) end
      for _, id in ipairs(ids(q[18])) do add("O" .. id, zone) end
      for _, item in ipairs(ids(q[19])) do
        local drop = I and I[item]
        if drop and #ids(drop[1]) + #ids(drop[2]) <= M.BIG_DROP then
          for _, id in ipairs(ids(drop[1])) do add("N" .. id, zone) end
          for _, id in ipairs(ids(drop[2])) do add("O" .. id, zone) end
        end
      end
    end
  end
  return out
end

-- Every point with its world position: { key, ui, x, y, wx, wy, cont, grp, j }.
local function collect(N, O, B)
  local points, byKey = {}, {}
  local function addRows(kind, rows)
    for id, row in pairs(rows) do
      local key = kind .. id
      local groups = type(row) == "table" and row[2]
      if type(groups) == "table" then
        for _, grp in ipairs(groups) do
          local ui = grp[1]
          for j, p in ipairs(type(grp[2]) == "table" and grp[2] or {}) do
            local wx, wy, cont = M.toWorld(B, ui, p[1], p[2])
            if wx then
              local pt = { key = key, kind = kind, id = id, ui = ui, x = p[1], y = p[2],
                wx = wx, wy = wy, cont = cont, grp = grp, j = j }
              points[#points + 1] = pt
              byKey[key] = byKey[key] or {}
              table.insert(byKey[key], pt)
            end
          end
        end
      end
    end
  end
  addRows("N", N)
  addRows("O", O)
  return points, byKey
end

local function cell(cont, wx, wy, r)
  return cont .. ":" .. math.floor(wx / r) .. ":" .. math.floor(wy / r)
end

local function near(gridT, pt, r, fn)
  local cx, cy = math.floor(pt.wx / r), math.floor(pt.wy / r)
  for dx = -1, 1 do
    for dy = -1, 1 do
      for _, e in ipairs(gridT[pt.cont .. ":" .. (cx + dx) .. ":" .. (cy + dy)] or {}) do
        local o = e.pt or e
        local ddx, ddy = pt.wx - o.wx, pt.wy - o.wy
        local d = math.sqrt(ddx * ddx + ddy * ddy)
        if d <= r then
          fn(e, d)
        end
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

-- The zone a point stands in by the audit's votes, or nil (keep the tag).
-- Neither vote reads a tag this transform can change: the quest vote reads
-- giver world positions and stored quest zones, and the spawn vote counts
-- only entities that are no quest's objective (those never move). So one
-- run decides everything and a second run moves nothing.
local function trueZone(pt, grid, qgrid, objZones)
  local seen, votes = {}, {}
  near(qgrid, pt, M.QUEST_RADIUS, function(e)
    if not seen[e.qid] then
      seen[e.qid] = true
      votes[e.zone] = (votes[e.zone] or 0) + 1
    end
  end)
  local win, wn, total = tally(votes)
  if win and wn >= M.QUEST_MIN and wn / total >= M.VOTE_SHARE then
    return win, "quest"
  end
  local best = {}
  near(grid, pt, M.VOTE_RADIUS, function(o, d)
    if not objZones[o.key] and (not best[o.key] or d < best[o.key].d) then
      best[o.key] = { d = d, ui = o.ui }
    end
  end)
  votes = {}
  for _, v in pairs(best) do
    votes[v.ui] = (votes[v.ui] or 0) + 1
  end
  win, wn, total = tally(votes)
  if win and wn >= M.VOTE_MIN and wn / total >= M.VOTE_SHARE then
    return win, "spawn"
  end
  return nil
end

-- One pass: decide every move on the table as it stands, then apply.
-- Returns the list of moves { kind, id, from, to, x, y, nx, ny, how }.
local function pass(N, O, I, Q, B)
  local objZones = objectiveZones(Q, I, B)
  local points, byKey = collect(N, O, B)
  local grid, qgrid = {}, {}
  for _, pt in ipairs(points) do
    local k = cell(pt.cont, pt.wx, pt.wy, M.VOTE_RADIUS)
    grid[k] = grid[k] or {}
    table.insert(grid[k], pt)
  end
  for qid, q in pairs(Q) do
    if q[6] and B[q[6]] then
      local keys = {}
      for _, id in ipairs(ids(q[9])) do keys[#keys + 1] = "N" .. id end
      for _, id in ipairs(ids(q[10])) do keys[#keys + 1] = "O" .. id end
      for _, k in ipairs(keys) do
        for _, pt in ipairs(byKey[k] or {}) do
          local c = cell(pt.cont, pt.wx, pt.wy, M.QUEST_RADIUS)
          qgrid[c] = qgrid[c] or {}
          table.insert(qgrid[c], { pt = pt, qid = qid, zone = q[6] })
        end
      end
    end
  end
  -- A giver or ender of a quest stored on a map keeps its points there: the
  -- giver indexes (QuestDB.indexPoint) file it by that map.
  local keeps = {}
  for _, q in pairs(Q) do
    local zone = q[6]
    if zone then
      for _, f in ipairs({ { 9, "N" }, { 10, "O" }, { 12, "N" }, { 13, "O" } }) do
        for _, id in ipairs(ids(q[f[1]])) do
          local k = f[2] .. id
          keeps[k] = keeps[k] or {}
          keeps[k][zone] = true
        end
      end
    end
  end
  local moves = {}
  for _, pt in ipairs(points) do
    local zones = objZones[pt.key]
    if zones and not M.CITIES[pt.ui] and not (keeps[pt.key] and keeps[pt.key][pt.ui]) then
      local zone, how = trueZone(pt, grid, qgrid, objZones)
      if zone and zone ~= pt.ui and zones[zone] and not M.CITIES[zone] then
        local nx, ny = M.onMap(B, pt.ui, pt.x, pt.y, zone)
        if nx then
          moves[#moves + 1] = { kind = pt.kind, id = pt.id, from = pt.ui, to = zone,
            x = pt.x, y = pt.y, nx = round1(nx), ny = round1(ny), how = how, pt = pt }
        end
      end
    end
  end
  table.sort(moves, function(a, b)
    if a.kind ~= b.kind then return a.kind < b.kind end
    if a.id ~= b.id then return a.id < b.id end
    if a.from ~= b.from then return a.from < b.from end
    if a.x ~= b.x then return a.x < b.x end
    return a.y < b.y
  end)
  -- Apply: mark moved points, rebuild each touched row's groups in order,
  -- appending to the target map's group (created after the existing ones).
  local touched = {}
  for _, mv in ipairs(moves) do
    mv.pt.grp[2][mv.pt.j] = false
    local rows = mv.kind == "N" and N or O
    local row = rows[mv.id]
    touched[row] = true
    local target
    for _, grp in ipairs(row[2]) do
      if grp[1] == mv.to then
        target = grp
      end
    end
    if not target then
      target = { mv.to, {} }
      table.insert(row[2], target)
    end
    table.insert(target[2], { mv.nx, mv.ny })
    mv.pt = nil
  end
  for row in pairs(touched) do
    local kept = {}
    for _, grp in ipairs(row[2]) do
      local pts = {}
      for _, p in ipairs(grp[2]) do
        if p then pts[#pts + 1] = p end
      end
      if #pts > 0 then
        kept[#kept + 1] = { grp[1], pts }
      end
    end
    row[2] = kept
  end
  return moves
end

-- Explicit re-files (tools/spawn_refile_exceptions.lua): every point of
-- the row's entity filed on `from` moves to `to` when onMap holds it there.
-- Returns the moves, in the same shape as a vote pass (how = "exception").
function M.applyExceptions(N, O, B, list)
  local moves = {}
  for _, ex in ipairs(list or {}) do
    local row = (ex.kind == "N" and N or O)[ex.id]
    local groups = type(row) == "table" and row[2]
    if type(groups) == "table" then
      local target
      for _, grp in ipairs(groups) do
        if grp[1] == ex.to then target = grp end
      end
      local kept = {}
      for _, grp in ipairs(groups) do
        if grp[1] == ex.from then
          local stay = {}
          for _, p in ipairs(grp[2]) do
            local nx, ny = M.onMap(B, ex.from, p[1], p[2], ex.to)
            if nx then
              if not target then
                target = { ex.to, {} }
              end
              nx, ny = round1(nx), round1(ny)
              -- The target group may already hold this point (QuestieDB
              -- listed it on both maps): keep one copy.
              local dup = false
              for _, q in ipairs(target[2]) do
                if math.abs(q[1] - nx) <= 0.1 and math.abs(q[2] - ny) <= 0.1 then
                  dup = true
                end
              end
              if not dup then
                table.insert(target[2], { nx, ny })
              end
              moves[#moves + 1] = { kind = ex.kind, id = ex.id, from = ex.from, to = ex.to,
                x = p[1], y = p[2], nx = nx, ny = ny, how = "exception" }
            else
              stay[#stay + 1] = p
            end
          end
          if #stay > 0 then
            kept[#kept + 1] = { grp[1], stay }
          end
        else
          kept[#kept + 1] = grp
        end
      end
      if target and target[2][1] then
        local present = false
        for _, grp in ipairs(kept) do
          if grp == target then present = true end
        end
        if not present then
          kept[#kept + 1] = target
        end
      end
      row[2] = kept
    end
  end
  return moves
end

M.EXCEPTIONS_PATH = "tools/spawn_refile_exceptions.lua"

-- The exception rows, read from EXCEPTIONS_PATH (relative to the addon
-- root, where every route runs).
function M.exceptions()
  local root = TrueLevelRoot or "."
  return dofile(root .. "/" .. M.EXCEPTIONS_PATH)
end

-- Re-file in place: first the explicit exceptions, then the vote until a
-- pass moves nothing (at most 5 passes). Returns every move made, in
-- order. `exceptions` defaults to M.exceptions(); pass {} for none.
function M.apply(N, O, I, Q, B, exceptions)
  local all = M.applyExceptions(N, O, B, exceptions or M.exceptions())
  for _ = 1, 5 do
    local moves = pass(N, O, I, Q, B)
    if #moves == 0 then
      break
    end
    for _, mv in ipairs(moves) do
      all[#all + 1] = mv
    end
  end
  return all
end

-- DB/MapBounds.lua's B table, read in a throwaway namespace.
function M.loadBounds(path)
  local saved = TrueLevel
  TrueLevel = { _QD = {} }
  dofile(path)
  local B = TrueLevel._QD.B
  TrueLevel = saved
  return B
end

-- DB/Quest.lua's Q table, read in a throwaway namespace (the repair
-- routes that rewrite only Spawns.lua).
function M.loadQuests(path)
  local saved = TrueLevel
  TrueLevel = { _QD = {} }
  dofile(path)
  local Q = TrueLevel._QD.Q
  TrueLevel = saved
  return Q
end

-- The pipeline call: bounds from <dir>/MapBounds.lua (DB/ when the build's
-- output dir has none yet), quests from <dir>/Quest.lua when Q is nil.
-- Prints one summary line and returns the moves.
-- Bounds from <dir>/MapBounds.lua, or DB/ when the output dir has none yet.
function M.boundsFromDir(dir)
  local bpath = dir .. "/MapBounds.lua"
  local f = io.open(bpath, "r")
  if f then
    f:close()
  else
    bpath = "DB/MapBounds.lua"
  end
  return M.loadBounds(bpath)
end

function M.applyFromDir(N, O, I, Q, dir)
  Q = Q or M.loadQuests(dir .. "/Quest.lua")
  local moves = M.apply(N, O, I, Q, M.boundsFromDir(dir))
  local ents = {}
  local n = 0
  for _, mv in ipairs(moves) do
    if not ents[mv.kind .. mv.id] then
      ents[mv.kind .. mv.id] = true
      n = n + 1
    end
  end
  print(string.format("spawn_refile: moved %d points on %d entities", #moves, n))
  return moves
end

return M
