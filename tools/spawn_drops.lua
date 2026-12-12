--[[
  TrueLevel-owned spawn corrections: points the upstream data copied from
  one entity onto another, dropped from the N/O rows we generate.

  0.17.47: Questie Forever (since our 0.5.0 build, 01610c2) gives object
  415106 Burned-Out Remains (Barrens) the Westfall points of object 415107,
  the Burned-Out Remains in Westfall. The two are the starter and ender of
  the mirrored quests Q79007 (Horde, start Barrens, end Westfall) and Q79008
  (Alliance, start Westfall, end Barrens). enderWhere prefers the quest's
  map, so Q79008's turn-in pointed at the Westfall copy, the very object the
  quest starts at, instead of the Barrens.

  One entry per dropped group: kind "N" or "O", the entity id, the map, the
  exact points (compared at 0.1, the precision DB/Spawns.lua stores), the
  entity the points belong to (copyOf) and why. Add a row here, never edit
  DB/Spawns.lua by hand.

  Used by:
    tools/build_questdb.lua and tools/refresh_forever.lua, before they write
      DB/Spawns.lua (M.apply);
    tools/apply_spawn_drops.lua, the repair route for the committed DB/;
    tests/copied_spawns_spec.lua, which fails if a dropped point is back
      (M.reappeared).
]]

local M = {}

M.DROPS = {
  {
    kind = "O", id = 415106, map = 1436,
    points = { { 37.4, 50.6 }, { 37.5, 50.7 } },
    copyOf = 415107,
    reason = "Barrens Burned-Out Remains (starts Q79007, ends Q79008) carries the Westfall "
      .. "points of 415107 (ends Q79007, starts Q79008); Q79008 turns in at the Barrens in game",
  },
}

local function same(a, b)
  return string.format("%.1f", a) == string.format("%.1f", b)
end

local function listed(drop, pt)
  for _, d in ipairs(drop.points) do
    if same(d[1], pt[1]) and same(d[2], pt[2]) then
      return true
    end
  end
  return false
end

-- The packed groups of a row: { name, { { uiMap, { {x,y}, ... } }, ... } }.
local function groups(row)
  return type(row) == "table" and type(row[2]) == "table" and row[2] or nil
end

-- Remove every dropped point from N and O in place; a map group left with
-- no points is removed. Returns the number of points removed.
function M.apply(N, O)
  local removed = 0
  for _, drop in ipairs(M.DROPS) do
    local rows = drop.kind == "N" and N or O
    local packed = groups(rows and rows[drop.id])
    if packed then
      for gi = #packed, 1, -1 do
        local g = packed[gi]
        if g[1] == drop.map and type(g[2]) == "table" then
          for pi = #g[2], 1, -1 do
            if listed(drop, g[2][pi]) then
              table.remove(g[2], pi)
              removed = removed + 1
            end
          end
          if #g[2] == 0 then
            table.remove(packed, gi)
          end
        end
      end
    end
  end
  return removed
end

-- Every dropped point still present in N or O, as "O[415106] 1436 37.4,50.6".
function M.reappeared(N, O)
  local found = {}
  for _, drop in ipairs(M.DROPS) do
    local rows = drop.kind == "N" and N or O
    for _, g in ipairs(groups(rows and rows[drop.id]) or {}) do
      if g[1] == drop.map then
        for _, pt in ipairs(g[2] or {}) do
          if listed(drop, pt) then
            found[#found + 1] = string.format("%s[%d] %d %.1f,%.1f", drop.kind, drop.id, drop.map, pt[1], pt[2])
          end
        end
      end
    end
  end
  return found
end

return M
