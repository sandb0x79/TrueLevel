-- 0.17.58 fix/not-offered-turnin-lapse: Chef Grual (272, Darkshire) does not
-- offer Seasoned Wolf Kabobs (Q[90], min level 18, no prerequisite in the
-- DB) to a level 23 player. The no-dialogue watch marked it "not-offered",
-- but since 0.17.55 that mark lapsed on every turn-in, so after each
-- turn-in in Darkshire the pickup came back and the player was sent to
-- Grual again. A turn-in can only open a quest that lists a prerequisite,
-- so only those marks lapse on a turn-in; a mark on a quest with no listed
-- prerequisite lapses on any level-up instead.
-- 0.17.60: that level lapse sent a level 24 player back to Grual, who still
-- did not offer it. Now every not-offered mark lapses on a level-up only
-- when it was taken below the quest's min level; above it the mark keeps
-- until a real offer from the giver confirms the quest (Availability.confirm).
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

  H.it("0.17.60: level 24 keeps it (marked at 23, above its min level 18)", function()
    resetChar()
    markAt(KABOBS, darkshire(23, { SUPPLIES }))
    H.eq(ns.Availability.pickupBlocked(KABOBS, darkshire(24, { SUPPLIES })), "not-offered",
      "mark lapsed on a level-up above min level")
    H.notNil(ns.Availability.getMark(KABOBS))
  end)

  H.it("0.17.60: marked below min level, a level-up past min lapses it", function()
    resetChar()
    markAt(KABOBS, darkshire(17, { SUPPLIES }))
    H.isNil(ns.Availability.pickupBlocked(KABOBS, darkshire(18, { SUPPLIES })))
    H.isNil(ns.Availability.getMark(KABOBS))
  end)

  H.it("0.17.60: a real offer from the giver clears the mark", function()
    resetChar()
    markAt(KABOBS, darkshire(23, { SUPPLIES }))
    ns.Availability.confirm(KABOBS)
    H.isNil(ns.Availability.getMark(KABOBS))
    H.isNil(ns.Availability.pickupBlocked(KABOBS, darkshire(24, { SUPPLIES })))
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
