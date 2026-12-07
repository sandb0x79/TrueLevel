local H = arg.harness
local ns = TrueLevel
local PROV = dofile(TrueLevelRoot .. "/tools/provenance.lua")

H.describe("provenance precedence", function()
  H.it("ranks manual > recorded > server-db > questie", function()
    H.eq(PROV.label(0), "server-db")
    H.eq(PROV.label(1), "questie")
    H.eq(PROV.label(2), "recorded")
    H.eq(PROV.label(3), "manual")
    H.isTrue(PROV.rank(PROV.MANUAL) > PROV.rank(PROV.RECORDED))
    H.isTrue(PROV.rank(PROV.RECORDED) > PROV.rank(PROV.SERVER))
    H.isTrue(PROV.rank(PROV.SERVER) > PROV.rank(PROV.QUESTIE))
    H.isTrue(PROV.wins(PROV.RECORDED, PROV.SERVER))
    H.isTrue(PROV.wins(PROV.SERVER, PROV.QUESTIE))
    H.isFalse(PROV.wins(PROV.QUESTIE, PROV.SERVER))
    H.isFalse(PROV.wins(PROV.SERVER, PROV.MANUAL))
  end)

  H.it("marks shipped quests: classic rows are server-db, 9xxxx are questie fill", function()
    H.eq(ns.QuestDB.provenance(7), 0)
    H.eq(ns.QuestDB.provenance(12), 0)
    H.eq(ns.QuestDB.provenance(788), 0)
    -- Forever-only gap-fill still comes from Questie until we record it.
    local sawQuestie = false
    local nQuestie = 0
    for id, _ in pairs(ns._QD.Q) do
      if ns.QuestDB.provenance(id) == 1 then
        nQuestie = nQuestie + 1
        if id >= 90000 then
          sawQuestie = true
        end
      end
    end
    H.isTrue(nQuestie > 0, "expected some questie-provenance rows")
    H.isTrue(sawQuestie, "9xxxx should be questie gap-fill")
    H.eq(ns.QuestDB.provenance(99999999), nil)
  end)
end)
