-- 0.17.44: tools/build_questdb.lua (and tools/refresh_forever.lua) take a
-- quest's level from QuestieDB's generated traces, in upstream order (after
-- the delta-base, before the authored fixes). Live bug: at 14, Delicate
-- Instruments 91723 was offered as a level 10 quest; the game has it at 8
-- (the traces say 8, and 420 XP at 14 matches a grey 8), so at 14 it is grey.
-- The follow-up 91724 is 10 in the traces too and must stay 10.
local H = arg.harness
local ns = TrueLevel

local function world(level, extra)
  local fields = extra or {}
  fields.level = level
  fields.class = fields.class or "WARRIOR"
  fields.race = fields.race or "Human"
  fields.faction = fields.faction or "Alliance"
  return ns.Snapshot.fromTest(fields)
end

local function band(id, w)
  return ns.Planner.levelBand({ kind = "accept", quest = id }, w)
end

H.describe("0.17.44 quest levels from the QuestieDB traces", function()
  H.it("ships Delicate Instruments 91723 at level 8 and its follow-up 91724 at 10", function()
    H.eq(ns.QuestDB.row(91723)[2], 8)
    H.eq(ns.QuestDB.row(91724)[2], 10)
  end)

  H.it("a level 14 player sees 91723 as grey and is not offered it", function()
    local w = world(14)
    H.eq(band(91723, w), "grey")
    H.eq(ns.QuestDB.explainAccept(91723, w), "grey (quest level 8)")
  end)

  H.it("negative control: 91724 at 10 is not grey for a level 14 player", function()
    local w = world(14, { completed = { [91723] = true } })
    H.neq(band(91724, w), "grey")
    local why = ns.QuestDB.explainAccept(91724, w)
    H.isTrue(why == nil or not why:find("grey", 1, true), tostring(why))
  end)

  H.it("a 0 level is left alone: it still scales to the player", function()
    -- The traces say 60 for these; 0 means "scales", so the build keeps it.
    H.eq(ns.QuestDB.row(96088)[2], 0)
    H.eq(ns.QuestDB.row(98918)[2], 0)
  end)

  H.it("an authored fix still wins over a trace (Applejack Still 91736 stays 1)", function()
    H.eq(ns.QuestDB.row(91736)[2], 1)
  end)
end)
