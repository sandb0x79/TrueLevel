-- 0.17.61 fix/kill-header: a player in Ironforge on Proving Your Worth
-- (323, a Duskwood quest from Darkshire) saw the route "Walk to flight
-- master Ironforge > Fly to Sentinel Hill > Run to Proving Your Worth",
-- right for its Skeletal Raiders and Healers at Raven Hill Cemetery, under
-- the header "Duskwood  ·  70.7, ...", a spot near Darkshire. The DB stores
-- those spawns on the Westfall map (1436), whose rectangle reaches into
-- west Duskwood. Areas.applyToStep moved where onto that point but kept
-- the giver's zone name, so Westfall coords sat under "Duskwood". The
-- header now names the kill point in the zone that holds it
-- (Display.whereLabel), every place Areas moves a where relabels it
-- (labelWhere), and accept and turn-in headers are unchanged.
local H = arg.harness
local ns = TrueLevel
local Q = ns.QuestDB
local D = ns.Display

local PROVING = 323
local DUSKWOOD, WESTFALL, IRONFORGE = 1431, 1436, 1455

local function world()
  return {
    mapID = IRONFORGE, x = 0.5, y = 0.5, level = 25, faction = "Alliance",
    onQuest = { [PROVING] = { objectives = {} } }, completed = {},
  }
end

-- World yards (X north, Y west) of a map point, from DB/MapBounds.lua:
-- the build's own formula, so the check does not lean on the C_Map stub.
local function worldXY(ui, x, y)
  local b = ns._QD.B[ui]
  local left, right, top, bottom = b[2], b[3], b[4], b[5]
  return top - (y / 100) * (top - bottom), left - (x / 100) * (left - right)
end

local function yardsApart(a, b)
  local ax, ay = worldXY(a[1], a[2], a[3])
  local bx, by = worldXY(b[1], b[2], b[3])
  return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

local SEP = "  ·  "

H.describe("0.17.61 kill header: the kill step names the point the route uses", function()
  -- 0.17.63: tools/spawn_refile.lua re-files Raven Hill onto Duskwood at
  -- build time, so the kill area is no longer stored on Westfall.
  H.it("Proving Your Worth aims at Raven Hill, stored on the Duskwood map", function()
    Q.resetZoneLabels()
    local step = Q.makeStep("complete", PROVING, world())
    H.eq(step.where.mapID, DUSKWOOD, "the kill area is stored on Duskwood")
    H.isTrue(step.where.x < 30, "west Duskwood (Raven Hill)")
  end)

  H.it("the header is Duskwood at the same point, not the giver's spot", function()
    Q.resetZoneLabels()
    local w = world()
    local step = Q.makeStep("complete", PROVING, w)
    local label, x, y = D.whereLabel(step)
    H.eq(label, "Duskwood")
    H.isTrue(x < 30, "west Duskwood (Raven Hill), not Darkshire: " .. tostring(x))
    local apart = yardsApart({ step.where.mapID, step.where.x, step.where.y }, { DUSKWOOD, x, y })
    H.isTrue(apart < 6, "header point is the route target, " .. string.format("%.1f", apart) .. " yd apart")
    local hint = D.whereHint(step, w)
    local head = "Duskwood" .. SEP .. string.format("%.1f, %.1f", x, y)
    H.eq(string.sub(hint, 1, #head), head, "header: " .. hint)
    local yards = D.stepYards(step, w.mapID, w.x, w.y)
    H.notNil(yards)
    H.eq(hint, head .. SEP .. D.arrowDistance(step, yards, w), "yards from the route target")
  end)

  H.it("Areas relabels the where it moves", function()
    Q.resetZoneLabels()
    local step = Q.makeStep("complete", PROVING, world())
    H.eq(step.where.map, "Duskwood")
    local moved = ns.Areas.aimStep(step, world())
    H.eq(moved.where.map, "Duskwood")
  end)

  -- Review (item 2): one rule for the zone label. The header reads the
  -- label Areas set, and Areas prefers the quest's stored zone (q[6]).
  H.it("the header label is where.map, made with the quest zone preferred", function()
    Q.resetZoneLabels()
    local step = Q.makeStep("complete", PROVING, world())
    H.eq(step.where.labelMapID, DUSKWOOD, "labelled on the quest zone")
    H.eq(step.where.labelSrc, step.where.mapID)
    local label = D.whereLabel(step)
    H.eq(label, step.where.map, "header and where.map agree")
  end)

  H.it("a point stored on the quest zone keeps that zone (no smaller rectangle wins)", function()
    -- Elaine Carevin's spot: Duskwood 75.3, 48.7, which Deadwind Pass's
    -- smaller rectangle also holds (QuestDB.indexPoint's rule).
    local where = { mapID = DUSKWOOD, x = 75.3, y = 48.7 }
    ns.Areas.labelWhere(where, PROVING)
    H.eq(where.map, "Duskwood")
    local bare = { mapID = DUSKWOOD, x = 75.3, y = 48.7 }
    ns.Areas.labelWhere(bare, nil)
    H.eq(bare.map, "Deadwind Pass", "control: without the quest zone the smallest rectangle wins")
  end)

  -- Review: continents share world coordinates, so the quest zone must not
  -- label a point on another continent.
  H.it("a point on another continent is not labelled with the quest zone", function()
    local TANARIS = 1446 -- Kalimdor; its world box overlaps Duskwood's
    local where = { mapID = TANARIS, x = 0.113, y = 0.897 }
    ns.Areas.labelWhere(where, PROVING)
    H.isTrue(where.map ~= "Duskwood", "Kalimdor point labelled " .. tostring(where.map))
  end)
end)

-- Review (item 1): Arrow:tick calls Areas.aimStep and the window and
-- minimap call whereHint with live coords; inside the area the aim is the
-- player's own position, a new float every tick. Neither may remap per
-- tick (QuestDB.remapComputed counts every remap memo miss, which is
-- also every memo entry added).
H.describe("0.17.61 kill header: no remap work per tick", function()
  -- 0.17.63: the DB now stores Raven Hill on Duskwood, so the step is put
  -- back on the Westfall map it was stored on before (same world points):
  -- the per-tick relabel path still serves every point filed on a
  -- neighbour map that tools/spawn_refile.lua leaves alone.
  local function insideStep()
    Q.resetZoneLabels()
    local step = Q.makeStep("complete", PROVING, world())
    for i = 1, #step.area do
      local c = step.area[i]
      H.eq(c.mapID, DUSKWOOD, "cluster stored on Duskwood")
      c.x, c.y = Q.pointOnMap(DUSKWOOD, c.x, c.y, WESTFALL)
      c.mapID = WESTFALL
    end
    step.where.x, step.where.y = Q.pointOnMap(DUSKWOOD, step.where.x, step.where.y, WESTFALL)
    step.where.mapID = WESTFALL
    ns.Areas.labelWhere(step.where, PROVING) -- once, as makeStep would
    local c = step.area[1]
    H.isTrue(c.x > 60, "east edge of the Westfall map")
    return step, c.x, c.y
  end

  H.it("repeated aimStep with a moving live position does no remap work", function()
    local step, x0, y0 = insideStep()
    local before, asks = Q.remapComputed, Q.clientZoneAsks
    for i = 1, 50 do
      local live = { mapID = WESTFALL, x = x0 + i * 0.0137, y = y0 - i * 0.0091 }
      ns.Areas.aimStep(step, live)
      H.isTrue(step.inArea, "the live aim is inside the area")
      H.eq(step.where.map, "Duskwood")
      D.whereHint(step, world(), live, true)
    end
    H.eq(Q.remapComputed - before, 0, "no remap memo growth")
    H.eq(Q.clientZoneAsks - asks, 0, "no client asks")
    local label, x = D.whereLabel(step)
    H.eq(label, "Duskwood")
    H.isTrue(x < 30, "still west Duskwood: " .. tostring(x))
  end)

  H.it("negative control: relabelling every tick does grow the memo", function()
    local step, x0, y0 = insideStep()
    local before = Q.remapComputed
    for i = 1, 5 do
      step.where.labelSrc = nil
      ns.Areas.aimStep(step, { mapID = WESTFALL, x = x0 + i * 0.0137, y = y0 - i * 0.0091 })
    end
    H.isTrue(Q.remapComputed - before > 0, "the counter sees per-tick relabels")
  end)
end)

-- Review (item 3): Planner.hearthWouldHelp compares where.map with the
-- bind zone. Kept: a relabelled kill point really is in that zone, so a
-- hearth bound there helps; the 45 s run floor and the bind-coords check
-- still guard it. A subzone bind name (Darkshire) does not match by name.
H.describe("0.17.61 kill header: hearth reads the relabelled zone", function()
  H.it("a Duskwood bind helps reach Raven Hill; another zone's does not", function()
    Q.resetZoneLabels()
    local step = Q.makeStep("complete", PROVING, world())
    H.eq(step.where.map, "Duskwood")
    local w = world()
    w.bindZone = "Duskwood"
    H.isTrue(ns.Planner.hearthWouldHelp(w, step), "bound in the labelled zone")
    w.bindZone = "Darkshire"
    H.isFalse(ns.Planner.hearthWouldHelp(w, step), "subzone name, no bind map")
    w.bindZone = "Elwynn Forest"
    H.isFalse(ns.Planner.hearthWouldHelp(w, step), "another zone")
  end)
end)

H.describe("0.17.61 kill header: accept and turn-in unchanged", function()
  for _, kind in ipairs({ "accept", "turnin" }) do
    H.it(kind .. " shows where as stored", function()
      Q.resetZoneLabels()
      local step = Q.makeStep(kind, PROVING, world())
      local w = step.where
      local label, x, y = D.whereLabel(step)
      H.eq(label, w.map)
      H.eq(x, w.x)
      H.eq(y, w.y)
      local head = w.map .. SEP .. string.format("%.1f, %.1f", w.x, w.y)
      local hint = D.whereHint(step, world())
      H.eq(string.sub(hint, 1, #head), head, "header: " .. hint)
    end)
  end
end)

-- Guard: every assignment to where.mapID (`where.mapID =` or a multiple
-- assignment `where.mapID, where.x, ... =`) in the files that aim a where
-- (Core/Areas.lua, Core/Availability.lua) is followed within five lines
-- by labelWhere(, so a new aim site cannot keep a stale zone name.
local GUARDED = { "Core/Areas.lua", "Core/Availability.lua" }

local function setsMapID(line)
  if line:find("^%s*%-%-") then
    return false
  end
  return line:find("where%.mapID%s*=[^=]") ~= nil
    or line:find("^%s*[%w_%.]*where%.mapID%s*,[^=]*=[^=]") ~= nil
end

local function unlabelled(text)
  local lines = {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    lines[#lines + 1] = line
  end
  local bad = {}
  for i = 1, #lines do
    if setsMapID(lines[i]) then
      local ok = false
      for j = i, math.min(#lines, i + 5) do
        if lines[j]:find("labelWhere%(") then
          ok = true
          break
        end
      end
      if not ok then
        bad[#bad + 1] = i
      end
    end
  end
  return bad
end

H.describe("0.17.61 kill header: guard", function()
  for _, file in ipairs(GUARDED) do
    H.it("every where.mapID assignment in " .. file .. " is relabelled", function()
      local root = TrueLevelRoot or "."
      local f = assert(io.open(root .. "/" .. file, "rb"))
      local text = f:read("*a"):gsub("\r", "")
      f:close()
      local bad = unlabelled(text)
      H.eq(#bad, 0, "unlabelled where.mapID at " .. file .. " lines " .. table.concat(bad, ","))
    end)
  end

  H.it("negative control: a site without labelWhere fails", function()
    local text = "  where.mapID = cave.mapID\n  where.x = 1\n  where.y = 2\n  copy.where = where\n\n\n\n"
    H.eq(#unlabelled(text), 1)
    H.eq(#unlabelled(text .. "  labelWhere(where)\n"), 1, "too far below still fails")
    H.eq(#unlabelled("  where.mapID = 1\n  labelWhere(where)\n"), 0)
    local multi = "  where.mapID, where.x, where.y = best.mapID, best.x, best.y\n"
      .. "  where.map = ns.QuestDB.mapName(best.mapID)\n"
    H.eq(#unlabelled(multi), 1, "the Availability multiple assignment is caught")
    H.eq(#unlabelled(multi .. "  ns.Areas.labelWhere(where, step.quest)\n"), 0)
    H.eq(#unlabelled("  local ui = f(where.mapID, x)\n  if where.mapID == 1 then\n"), 0, "reads are not sites")
  end)
end)
