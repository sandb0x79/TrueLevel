--[[
  Fill spawn gaps in the committed DB/Spawns.lua from what the player has
  already seen in game (tools/cache/recorded.lua, written by
  tools/ingest_recorded.lua from the owner's SavedVariables).

    luajit tools/ingest_recorded.lua --sv <copy of TrueLevel.lua> --out tools/cache/recorded.lua
    luajit tools/apply_recorded_spawns.lua --recorded tools/cache/recorded.lua --out DB [--dry-run]
    luajit tools/apply_spawn_refile.lua --out DB
    luajit tools/build_areas.lua --out DB

  Why a separate route: tools/build_questdb.lua does read recorded.lua, but
  its quest rows are skeletons that replace whole Q rows, and a full build
  is not a drop-in for DB/ (tools/SOURCES.md). This tool takes only the
  NPC spawn points from recorded.lua and leaves Q, O and I alone.

  Only N rows a quest uses are touched (giver q[9], ender q[12], kill q[17],
  or an NPC source of an item q[19] with at most BIG_DROP sources). The
  recorder stores no NPC names, so an id with no N row is only counted.
  A giver or ender that already has points is left alone: a sighting is
  where the player stood, so a walking giver (Stinky Ignatz's escort, John
  Turner's wander) would add its path, and the row's first point is where
  the arrow sends you to pick the quest up. A giver or ender with no points
  would be filled from player positions, like any other entity.

  A recorded point is where the PLAYER stood when targeting or mousing over
  the NPC (Core/Recorder.lua:586, Core/Events.lua:696/733), for every entity,
  so points are approximate: tens of yards, up to about 100 on mouseover.
  Fine for areas, rough for a single arrow point.

  A recorded point is dropped when:
    - its map has no DB/MapBounds.lua row (it cannot be placed in yards);
    - the entity already has points and none of them is on the point's
      continent (wrong continent);
    - the entity already has points and the nearest one is more than
      OUTLIER_YARDS away (outlier);
    - the entity has no points, at least three recorded points, and this
      point is more than OUTLIER_YARDS from every other one (lone stray).
  A point within SAME_YARDS of an existing one is already there (a second
  run, after the refile may have moved it to another map tag), and is
  skipped. A kept point is added only to a map the entity has no points on (a row
  already holding server or Questie points on that map is not diluted),
  at most MAX_PER_MAP per map, which is the build's cluster cap.

  Rewrites only the N lines that change; every other byte stays. A second
  run changes nothing. Run tools/apply_spawn_refile.lua afterwards: a
  recorded point carries the player's map, which can still be a
  neighbour's rectangle.
]]

local RECORDED, OUT, DRY = "tools/cache/recorded.lua", "DB", false
do
  local i = 1
  while i <= #arg do
    local a = arg[i]
    if a == "--recorded" then RECORDED = arg[i + 1]; i = i + 2
    elseif a == "--out" then OUT = arg[i + 1]; i = i + 2
    elseif a == "--dry-run" then DRY = true; i = i + 1
    else error("unknown argument " .. tostring(a)) end
  end
end

local OUTLIER_YARDS = 1000
local SAME_YARDS = 10 -- a recorded point this close to an existing one is already there
local MAX_PER_MAP = 4
local BIG_DROP = 25

local REFILE = dofile("tools/spawn_refile.lua")
local path = OUT .. "/Spawns.lua"
local B = REFILE.loadBounds(OUT .. "/MapBounds.lua")
local Q = REFILE.loadQuests(OUT .. "/Quest.lua")

TrueLevel = {}
dofile(path)
local N, I = TrueLevel._QD.N, TrueLevel._QD.I

local rec = assert(loadfile(RECORDED), "missing " .. RECORDED)()
local recNpcs = rec.npcs or {}

local function ids(v)
  if type(v) == "number" then return { v } end
  return type(v) == "table" and v or {}
end

-- NPC ids a quest uses; talker = gives or ends a quest.
local used, talker = {}, {}
for _, q in pairs(Q) do
  for _, f in ipairs({ 9, 12, 17 }) do
    for _, id in ipairs(ids(q[f])) do
      used[id] = true
      if f ~= 17 then talker[id] = true end
    end
  end
  for _, item in ipairs(ids(q[19])) do
    local row = I[item]
    local src = row and row[1]
    if type(src) == "table" and #src <= BIG_DROP then
      for _, id in ipairs(src) do used[id] = true end
    end
  end
end

local function dist(a, b)
  local dx, dy = a[1] - b[1], a[2] - b[2]
  return math.sqrt(dx * dx + dy * dy)
end

-- World points of an entity's existing spawns: { {wx, wy, cont}, ... }
local function worldPoints(packed)
  local out, maps = {}, {}
  for _, m in ipairs(packed or {}) do
    maps[m[1]] = true
    for _, p in ipairs(m[2]) do
      local wx, wy, cont = REFILE.toWorld(B, m[1], p[1], p[2])
      if wx then out[#out + 1] = { wx, wy, cont } end
    end
  end
  return out, maps
end

local touched, dropped = {}, {}
local stats = { recorded = 0, unused = 0, noRow = 0, talker = 0, gained = 0, gainedEmpty = 0, points = 0, sameMap = 0 }
local function drop(id, ui, p, why)
  dropped[#dropped + 1] = string.format("drop N%d %d %.1f,%.1f: %s", id, ui, p[1], p[2], why)
end

local rids = {}
for id in pairs(recNpcs) do rids[#rids + 1] = id end
table.sort(rids)

for _, id in ipairs(rids) do
  stats.recorded = stats.recorded + 1
  local row = N[id]
  if not used[id] then
    stats.unused = stats.unused + 1
  elseif not row then
    stats.noRow = stats.noRow + 1
    print(string.format("no N row for quest-used N%d (recorder keeps no name); skipped", id))
  elseif talker[id] and row[2] and #row[2] > 0 then
    -- A giver or ender that already has points keeps them: the recorder
    -- samples where the player was when it targeted the NPC, so a giver
    -- that walks (an escort like Stinky Ignatz, a wanderer like John
    -- Turner) leaves a path, and its first point is where the arrow sends
    -- you to pick the quest up.
    stats.talker = stats.talker + 1
  else
    local existing, hasMap = worldPoints(row[2])
    local conts = {}
    for _, e in ipairs(existing) do conts[e[3]] = true end

    -- Candidates that can be placed in yards.
    local cand = {}
    for _, m in ipairs(recNpcs[id].spawns or {}) do
      local ui = m[1]
      for _, p in ipairs(m[2]) do
        local wx, wy, cont = REFILE.toWorld(B, ui, p[1], p[2])
        if not wx then
          drop(id, ui, p, "map has no MapBounds row")
        else
          cand[#cand + 1] = { ui = ui, p = p, w = { wx, wy }, cont = cont }
        end
      end
    end

    local keep = {}
    for _, c in ipairs(cand) do
      if #existing > 0 then
        local best
        for _, e in ipairs(existing) do
          if e[3] == c.cont then
            local d = dist(c.w, e)
            if not best or d < best then best = d end
          end
        end
        if not conts[c.cont] then
          drop(id, c.ui, c.p, "wrong continent for its existing points")
        elseif best <= SAME_YARDS then
          -- Already in the row (an earlier run, maybe re-filed since).
          stats.sameMap = stats.sameMap + 1
        elseif best > OUTLIER_YARDS then
          drop(id, c.ui, c.p, string.format("outlier, %d yd from its nearest existing point", best))
        else
          keep[#keep + 1] = c
        end
      else
        local near = #cand < 3
        for _, o in ipairs(cand) do
          if o ~= c and o.cont == c.cont and dist(c.w, o.w) <= OUTLIER_YARDS then near = true end
        end
        if near then
          keep[#keep + 1] = c
        else
          drop(id, c.ui, c.p, "lone stray, far from its other recorded points")
        end
      end
    end

    -- Add to maps the entity has no points on, cluster cap per map.
    local add, order = {}, {}
    for _, c in ipairs(keep) do
      if hasMap[c.ui] then
        stats.sameMap = stats.sameMap + 1
      else
        if not add[c.ui] then add[c.ui] = {}; order[#order + 1] = c.ui end
        local dup = false
        for _, k in ipairs(add[c.ui]) do
          if dist(k.w, c.w) <= SAME_YARDS then dup = true end
        end
        if dup then
          stats.sameMap = stats.sameMap + 1
        elseif #add[c.ui] < MAX_PER_MAP then
          add[c.ui][#add[c.ui] + 1] = { c.p[1], c.p[2], w = c.w }
        end
      end
    end
    if #order > 0 then
      table.sort(order)
      row[2] = row[2] or {}
      local n = 0
      -- Existing maps keep their order; only the new maps are sorted, after them.
      for _, ui in ipairs(order) do
        row[2][#row[2] + 1] = { ui, add[ui] }
        n = n + #add[ui]
      end
      touched[id] = true
      stats.gained = stats.gained + 1
      stats.points = stats.points + n
      if #existing == 0 then stats.gainedEmpty = stats.gainedEmpty + 1 end
      local maps = {}
      for _, ui in ipairs(order) do maps[#maps + 1] = ui .. "x" .. #add[ui] end
      print(string.format("gain N%d %s%s: %s", id, row[1] or "?",
        #existing == 0 and " (had none)" or "", table.concat(maps, " ")))
    end
  end
end

for _, line in ipairs(dropped) do print(line) end

-- Same encoding as tools/build_questdb.lua and tools/apply_spawn_refile.lua.
local function enc_spawns(packed)
  local b = {}
  for i = 1, #(packed or {}) do
    local ui, pts = packed[i][1], packed[i][2]
    if type(ui) == "number" and type(pts) == "table" and #pts > 0 then
      local p = {}
      for j = 1, #pts do
        p[j] = string.format("{%.1f,%.1f}", pts[j][1], pts[j][2])
      end
      b[#b + 1] = "{" .. ui .. ",{" .. table.concat(p, ",") .. "}}"
    end
  end
  return #b > 0 and "{" .. table.concat(b, ",") .. "}" or "n"
end

local f = assert(io.open(path, "rb"))
local text = f:read("*a")
f:close()

local changed = 0
local out = text:gsub("N%[(%d+)%]=({\".-\",)([^\r\n]*)}(\r?\n)", function(id, head, old, eol)
  if not touched[tonumber(id)] then
    return nil
  end
  local spawns = enc_spawns(N[tonumber(id)][2])
  if spawns == old then
    return nil
  end
  changed = changed + 1
  return "N[" .. id .. "]=" .. head .. spawns .. "}" .. eol
end)

print(string.format(
  "recorded_spawns: %d recorded NPCs (%d no quest uses, %d quest-used with no N row, "
    .. "%d givers or enders that already have points); %d entities gained %d points (%d had none); %d points on a map already covered; "
    .. "%d dropped; rewrote %d rows%s",
  stats.recorded, stats.unused, stats.noRow, stats.talker, stats.gained, stats.points, stats.gainedEmpty,
  stats.sameMap, #dropped, changed, DRY and " (dry run)" or ""))
if not DRY and out ~= text then
  local w = assert(io.open(path, "wb"))
  w:write(out)
  w:close()
end
