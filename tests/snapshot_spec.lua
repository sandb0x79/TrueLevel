local H = arg.harness
local ns = TrueLevel
local api = arg.wowapi

H.describe("snapshot from mock Forever API", function()
  H.it("reads completed flags and log entries through C_QuestLog", function()
    api.reset()
    api.complete(783)
    api.accept(7, {
      complete = false,
      objectives = { { finished = false, numFulfilled = 2, numRequired = 10, text = "Kobold Vermin slain: 2/10" } },
    })
    local guide = ns.Registry.get("alliance-human-1-10")
    local world = ns.Snapshot.capture(guide)
    H.isTrue(world.completed[783])
    H.notNil(world.onQuest[7])
    H.eq(world.onQuest[7].objectives[1].numFulfilled, 2)
    H.eq(world.level, 1)
    H.eq(world.race, "Human")
    H.isTrue(world.x > 40)
  end)

  H.it("abandon removes the quest from the snapshot without marking it complete", function()
    api.reset()
    api.accept(7, { objectives = { { finished = false } } })
    api.abandon(7)
    local world = ns.Snapshot.capture(ns.Registry.get("alliance-human-1-10"))
    H.isNil(world.onQuest[7])
    H.isFalse(world.completed[7] == true)
  end)

  H.it("per-id fallback: a second capture asks only the ids not yet known done", function()
    api.reset()
    api.complete(783)
    api.complete(7)
    local guide = ns.Registry.get("alliance-human-1-10")
    local real = C_QuestLog.IsQuestFlaggedCompleted
    local asked = {}
    C_QuestLog.IsQuestFlaggedCompleted = function(id)
      asked[id] = (asked[id] or 0) + 1
      return real(id)
    end
    local first = ns.Snapshot.capture(guide)
    local firstAsked = asked
    asked = {}
    local second = ns.Snapshot.capture(guide)
    local secondAsked = asked
    C_QuestLog.IsQuestFlaggedCompleted = real
    H.isTrue(first.completed[783] and first.completed[7])
    H.isTrue(firstAsked[783] == 1 and firstAsked[7] == 1)
    -- Known-done ids are carried, never asked again; unknown ids still are.
    H.isTrue(second.completed[783] and second.completed[7])
    H.isNil(secondAsked[783])
    H.isNil(secondAsked[7])
    local n1, n2 = 0, 0
    for _ in pairs(firstAsked) do n1 = n1 + 1 end
    for _ in pairs(secondAsked) do n2 = n2 + 1 end
    H.eq(n2, n1 - 2)
  end)

  H.it("per-id fallback: a repeatable quest is re-queried on the next capture", function()
    api.reset()
    local rid
    for id = 1, 30000 do
      if ns.QuestDB.row(id) and ns.QuestDB.isRepeatable(id) then
        rid = id
        break
      end
    end
    H.notNil(rid, "need a repeatable quest in the DB")
    api.complete(rid)
    local guide = { id = "t", steps = { { quest = rid } } }
    ns.Snapshot.resetCompletedCache()
    local real = C_QuestLog.IsQuestFlaggedCompleted
    local asked = 0
    C_QuestLog.IsQuestFlaggedCompleted = function(id)
      if id == rid then
        asked = asked + 1
      end
      return real(id)
    end
    local ok, err = pcall(function()
      ns.Snapshot.capture(guide)
      ns.Snapshot.capture(guide)
    end)
    C_QuestLog.IsQuestFlaggedCompleted = real
    ns.Snapshot.resetCompletedCache()
    if not ok then
      error(err, 0)
    end
    H.eq(asked, 2)
  end)
end)
