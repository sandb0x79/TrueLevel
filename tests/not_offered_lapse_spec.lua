-- 0.17.58 fix/not-offered-turnin-lapse: Chef Grual (272, Darkshire) does not
-- offer Seasoned Wolf Kabobs (Q[90], min level 18, no prerequisite in the
-- DB) to a level 23 player. The no-dialogue watch marked it "not-offered",
-- but since 0.17.55 that mark lapsed on every turn-in, so after each
-- turn-in in Darkshire the pickup came back and the player was sent to
-- Grual again. A turn-in can only open a quest that lists a prerequisite,
-- so only those marks lapse on a turn-in; a mark on a quest with no listed
-- prerequisite lapses on any level-up instead.
local H = arg.harness
local ns = TrueLevel

local DUSKWOOD = 1431
local GRUAL = 272
local KABOBS = 90
-- Ghost Hair Thread lists Supplies from Darkshire (148) as its prerequisite.
local THREAD, SUPPLIES = 149, 148

local function resetChar()
  TrueLevelCharDB = { unavailable = {}, confirmed = {}, guides = {} }
  ns.charDB = TrueLevelCharDB
  ns.Availability.resetSession()
end

local function darkshire(level, doneIds)
  local completed = {}
  for i = 1, #doneIds do
    completed[doneIds[i]] = true
  end
  return ns.Snapshot.fromTest({
    level = level, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = DUSKWOOD, zone = "Duskwood", x = 74.0, y = 48.0,
    completed = completed,
    targetNpcId = GRUAL, targetNpcName = "Chef Grual",
  })
end

-- The same mark the no-dialogue watch and onDialogue write.
local function markAt(questID, w)
  ns.Availability.mark(questID, "not-offered", {
    level = w.level,
    done = ns.Availability.doneCount(w),
    npc = GRUAL,
  })
end

H.describe("0.17.58 a quest with no listed prerequisite keeps its mark across turn-ins", function()
  H.it("Seasoned Wolf Kabobs stays not-offered after one more turn-in", function()
    resetChar()
    markAt(KABOBS, darkshire(23, { SUPPLIES }))
    H.eq(ns.Availability.pickupBlocked(KABOBS, darkshire(23, { SUPPLIES, 33 })), "not-offered",
      "mark lapsed on a turn-in")
    H.notNil(ns.Availability.getMark(KABOBS))
  end)

  H.it("a level-up lapses it, even above the quest's min level", function()
    resetChar()
    markAt(KABOBS, darkshire(23, { SUPPLIES }))
    H.isNil(ns.Availability.pickupBlocked(KABOBS, darkshire(24, { SUPPLIES })))
    H.isNil(ns.Availability.getMark(KABOBS))
  end)

  H.it("the same level and the same count keep it", function()
    resetChar()
    markAt(KABOBS, darkshire(23, { SUPPLIES }))
    H.eq(ns.Availability.pickupBlocked(KABOBS, darkshire(23, { SUPPLIES })), "not-offered")
  end)
end)

H.describe("0.17.58 a quest with a listed prerequisite keeps the 0.17.55 rules", function()
  H.it("one more turn-in lapses the mark", function()
    resetChar()
    markAt(THREAD, darkshire(23, { SUPPLIES }))
    H.isNil(ns.Availability.pickupBlocked(THREAD, darkshire(23, { SUPPLIES, 33 })))
    H.isNil(ns.Availability.getMark(THREAD))
  end)

  H.it("a level-up above min level keeps the mark", function()
    resetChar()
    markAt(THREAD, darkshire(23, { SUPPLIES }))
    H.eq(ns.Availability.pickupBlocked(THREAD, darkshire(24, { SUPPLIES })), "not-offered")
  end)
end)
