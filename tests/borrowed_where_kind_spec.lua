-- 0.17.75 fix/borrowed-where-kind: Gregg (level 31) accepted Malin's
-- Request (690) from Archmage Malin in the Stormwind mage quarter. The
-- turn-in step's text said "to Skuerto at Refuge Pointe", but its NPC,
-- spot and arrow were Malin's, 198 yd away in Stormwind. Cause: the
-- wrong-dump-map repair in Planner (Jarl / Loose Dirt) lets a step whose
-- spot is off the player's map borrow the spot of a guide step for the
-- same quest on this map, and it took the accept step's. A step borrows
-- only from a guide step of its own kind.
local H = arg.harness
local ns = TrueLevel

local SW, ARATHI = 1453, 1417
local MALINS_REQUEST = 690

local function world()
  return ns.Snapshot.fromTest({
    level = 31, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = SW, zone = "Stormwind City", x = 50.5, y = 87.4,
    onQuest = { [MALINS_REQUEST] = { complete = true, objectives = {} } }, completed = {},
  })
end

local function guide()
  return ns.Registry.pickDefault({ faction = "Alliance", race = "Dwarf", level = 31, class = "PRIEST" })
end

H.describe("0.17.75 a step borrows a spot only from a guide step of its own kind", function()
  H.it("Malin's Request turn-in stays on Skuerto in Arathi while the player is in Stormwind", function()
    local r = ns.Engine.resolve(guide(), world(), ns.Progress.newEmpty())
    local found = {}
    local function consider(s)
      if s and s.quest == MALINS_REQUEST and s.kind == "turnin" then
        found[#found + 1] = s
      end
    end
    consider(r.current)
    consider(r.next)
    for _, list in ipairs({ r.later or {}, r.away or {} }) do
      for i = 1, #list do
        consider(list[i].step or list[i])
      end
    end
    H.isTrue(#found > 0, "the 690 turn-in is in the plan")
    for i = 1, #found do
      H.eq(found[i].where and found[i].where.npc, "Skuerto", "turn-in npc")
      H.eq(found[i].where and found[i].where.mapID, ARATHI, "turn-in map")
    end
  end)
end)
