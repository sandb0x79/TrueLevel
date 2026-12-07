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
end)
