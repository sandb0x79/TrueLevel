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
  H.it("Proving Your Worth aims at Raven Hill, stored on the Westfall map", function()
    Q.resetZoneLabels()
    local step = Q.makeStep("complete", PROVING, world())
    H.eq(step.where.mapID, WESTFALL, "the kill area is stored on Westfall")
    H.isTrue(step.where.x > 60, "east edge of the Westfall map")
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

-- Guard: every `where.mapID =` in Core/Areas.lua is followed within five
-- lines by labelWhere(, so a new aim site cannot keep a stale zone name.
local function unlabelled(text)
  local lines = {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    lines[#lines + 1] = line
  end
  local bad = {}
  for i = 1, #lines do
    if lines[i]:find("where%.mapID%s*=[^=]") and not lines[i]:find("^%s*%-%-") then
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
  H.it("every where.mapID assignment in Areas is relabelled", function()
    local root = TrueLevelRoot or "."
    local f = assert(io.open(root .. "/Core/Areas.lua", "rb"))
    local text = f:read("*a"):gsub("\r", "")
    f:close()
    local bad = unlabelled(text)
    H.eq(#bad, 0, "unlabelled where.mapID at Core/Areas.lua lines " .. table.concat(bad, ","))
  end)

  H.it("negative control: a site without labelWhere fails", function()
    local text = "  where.mapID = cave.mapID\n  where.x = 1\n  where.y = 2\n  copy.where = where\n\n\n\n"
    H.eq(#unlabelled(text), 1)
    H.eq(#unlabelled(text .. "  labelWhere(where)\n"), 1, "too far below still fails")
    H.eq(#unlabelled("  where.mapID = 1\n  labelWhere(where)\n"), 0)
  end)
end)
