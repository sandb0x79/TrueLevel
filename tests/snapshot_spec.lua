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

  H.it("per-id fallback: known done is carried, not done is reused for the TTL", function()
    api.reset()
    api.complete(783)
    api.complete(7)
    local guide = ns.Registry.get("alliance-human-1-10")
    local real = C_QuestLog.IsQuestFlaggedCompleted
    local hadNow = _G.MockNow
    _G.MockNow = 1000
    local asked = {}
    C_QuestLog.IsQuestFlaggedCompleted = function(id)
      asked[id] = (asked[id] or 0) + 1
      return real(id)
    end
    local function count(t)
      local n = 0
      for _ in pairs(t) do n = n + 1 end
      return n
    end
    local ok, err = pcall(function()
      local first = ns.Snapshot.capture(guide)
      local firstAsked = asked
      H.isTrue(first.completed[783] and first.completed[7])
      H.isTrue(firstAsked[783] == 1 and firstAsked[7] == 1)
      -- Inside the TTL: nothing is asked again.
      asked = {}
      _G.MockNow = 1000 + ns.Snapshot.NOT_DONE_TTL - 1
      local second = ns.Snapshot.capture(guide)
      H.isTrue(second.completed[783] and second.completed[7])
      H.eq(count(asked), 0)
      -- Past the TTL: only the not-done ids are asked again.
      asked = {}
      _G.MockNow = 1000 + ns.Snapshot.NOT_DONE_TTL + 1
      ns.Snapshot.capture(guide)
      H.isNil(asked[783])
      H.isNil(asked[7])
      H.eq(count(asked), count(firstAsked) - 2)
      -- A turn-in forgets the not-done answers at once and carries the
      -- turned-in quest as done even before the client flag catches up.
      asked = {}
      ns.Snapshot.forgetNotDone(15)
      local third = ns.Snapshot.capture(guide)
      H.isTrue(third.completed[15] == true)
      H.isNil(asked[15])
      H.eq(count(asked), count(firstAsked) - 3)
    end)
    C_QuestLog.IsQuestFlaggedCompleted = real
    _G.MockNow = hadNow
    ns.Snapshot.resetCompletedCache()
    if not ok then
      error(err, 0)
    end
  end)

  H.it("an empty bulk answer is remembered: the bulk call is not repeated", function()
    api.reset()
    local had = C_QuestLog.GetAllCompletedQuestIDs
    local calls = 0
    C_QuestLog.GetAllCompletedQuestIDs = function()
      calls = calls + 1
      return {}
    end
    local guide = ns.Registry.get("alliance-human-1-10")
    local ok, err = pcall(function()
      ns.Snapshot.capture(guide)
      ns.Snapshot.capture(guide)
      H.eq(calls, 1)
    end)
    C_QuestLog.GetAllCompletedQuestIDs = had
    ns.Snapshot.resetCompletedCache()
    if not ok then
      error(err, 0)
    end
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
