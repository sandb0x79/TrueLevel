-- 0.17.42: tools/coords.py applied the Classic to Forever coefficients on
-- top of the Forever bounds, so every extracted spawn on the four maps the
-- conversion changed (Mulgore, Eastern Plaguelands, Redridge, Stormwind) was
-- converted twice, and DB/MapBounds.lua carried the same coefficients into
-- the runtime re-projection. Ground truth read on the Forever minimap:
--   (Same points as REFERENCE_POINTS in tools/coords.py; change both together.)
--   Archbishop Benedictus (N[1284]) Stormwind 50.3, 45.4 (DB had 58.6, 59.6)
--   Dungar Longdrink (N[352]), stored in the Elwynn frame at 30.1, 38.7,
--   stands at Stormwind 71.3, 72.2 (the runtime projected 74.6, 80.5).
-- Claim: a reference NPC's point, as the addon resolves it, lands within
-- TOLERANCE map percent of where the NPC stands in game.
local H = arg.harness
local ns = TrueLevel
local QD = ns.QuestDB

local STORMWIND = 1453
local TOLERANCE = 1.0

local REFERENCES = {
  { npc = 1284, name = "Archbishop Benedictus", ui = STORMWIND, x = 50.3, y = 45.4 },
  { npc = 352, name = "Dungar Longdrink", ui = STORMWIND, x = 71.3, y = 72.2 },
}

-- The point the addon would show on the reference's map: the first spawn,
-- re-projected onto that map the way firstPoint does.
local function resolved(ref)
  local entry = ns._QD.N[ref.npc][2][1]
  return QD.remapPoint(entry[1], entry[2][1][1], entry[2][1][2], ref.ui)
end

local function near(ref, ui, x, y)
  return ui == ref.ui and x ~= nil and y ~= nil
    and math.abs(x - ref.x) <= TOLERANCE and math.abs(y - ref.y) <= TOLERANCE
end

H.describe("0.17.42 reference NPCs stand where the game shows them", function()
  for _, ref in ipairs(REFERENCES) do
    H.it(ref.name .. " resolves within " .. TOLERANCE .. " of " .. ref.x .. ", " .. ref.y, function()
      H.eq(ns._QD.N[ref.npc][1], ref.name)
      local ui, x, y = resolved(ref)
      H.isTrue(near(ref, ui, x, y), string.format("%s at %s %s,%s", ref.name, tostring(ui), tostring(x), tostring(y)))
    end)
  end

  H.it("Dungar stays in the Elwynn frame, so the runtime re-projection is what is pinned", function()
    H.eq(ns._QD.N[352][2][1][1], 1429)
  end)

  H.it("negative control: the doubled conversion fails both checks", function()
    -- Benedictus's pre-fix row.
    H.isFalse(near(REFERENCES[1], STORMWIND, 58.6, 59.6))
    -- Dungar through a bounds table carrying the old Stormwind coefficients.
    local saved = ns._QD.B
    local copy = {}
    for k, v in pairs(saved) do
      copy[k] = v
    end
    local b = saved[STORMWIND]
    copy[STORMWIND] = { b[1], b[2], b[3], b[4], b[5], 0.7737, 19.6804, 0.7738, 24.4333 }
    ns._QD.B = copy
    local ui, x, y = resolved(REFERENCES[2])
    ns._QD.B = saved
    H.isFalse(near(REFERENCES[2], ui, x, y), string.format("doubled Dungar at %s,%s", tostring(x), tostring(y)))
  end)
end)
