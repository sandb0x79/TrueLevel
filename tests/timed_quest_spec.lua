-- 0.17.31 fix/timed-quests: a level 5 dwarf in Coldridge Valley had
-- "Scalding Mornbrew Delivery" (3364, objective done, 1:36 on its timer)
-- in the log, yet the step said "Complete The Stolen Journal" (218, a
-- rare kill nearby). A running quest timer now pins its quest's next
-- action ahead of everything but an escort in progress.
local H = arg.harness
local ns = TrueLevel

local DUN_MOROGH = 1426
local MORNBREW = 3364 -- timed delivery, ender 836 in Coldridge Valley
local JOURNAL = 218 -- The Stolen Journal, kill Grik'nir the Cold

-- NIL marks a global the test removes (a table cannot hold nil).
local NIL = {}
local function with(overrides, fn)
  local saved = {}
  for k, v in pairs(overrides) do
    saved[k] = { v = _G[k] }
    if v == NIL then
      _G[k] = nil
    else
      _G[k] = v
    end
  end
  local ok, err = pcall(fn)
  for k, s in pairs(saved) do
    _G[k] = s.v
  end
  if not ok then
    error(err, 0)
  end
end

H.describe("0.17.31 timed quests come first", function()
  -- Standing at the Grik'nir cave mouth, the journal objective close by.
  local function coldridge(fields)
    fields = fields or {}
    return ns.Snapshot.fromTest({
      level = 5, class = "WARRIOR", race = "Dwarf", faction = "Alliance",
      mapID = DUN_MOROGH, zone = "Dun Morogh", x = 30.5, y = 80.0,
      onQuest = {
        [MORNBREW] = { complete = fields.complete ~= false, failed = fields.failed, objectives = {} },
        [JOURNAL] = {
          complete = false,
          objectives = {
            { text = "Grik'nir's Journal: 0/1", type = "item", finished = false, numFulfilled = 0, numRequired = 1 },
          },
        },
      },
      questTimers = fields.timers,
    })
  end

  local function resolve(w)
    local g = ns.Registry.pickDefault({ faction = "Alliance", race = "Dwarf", level = 5, class = "WARRIOR" })
    return ns.Engine.resolve(g, w, ns.Progress.newEmpty())
  end

  H.it("a complete timed quest's turn-in beats the nearer untimed kill", function()
    local r = resolve(coldridge({ timers = { [MORNBREW] = 96 } }))
    H.notNil(r.current)
    H.eq(r.current.quest, MORNBREW, "current " .. tostring(r.current.quest) .. " " .. tostring(r.current.text))
    H.eq(r.current.kind, "turnin")
    H.isTrue(r.current.timed)
    H.isTrue((r.whyPick or ""):find("1:36", 1, true) ~= nil, "whyPick " .. tostring(r.whyPick))
  end)

  H.it("without timers the order is unchanged (negative control: Mornbrew is not first)", function()
    local none = resolve(coldridge())
    local empty = resolve(coldridge({ timers = {} }))
    H.notNil(none.current)
    H.eq(empty.current.id, none.current.id)
    H.isFalse(none.current.timed or false)
    H.isTrue(none.current.quest ~= MORNBREW or none.current.kind ~= "turnin",
      "the untimed pick must differ, or the timed test proves nothing")
  end)

  H.it("a failed timed quest is not pushed", function()
    local w = coldridge({ timers = { [MORNBREW] = 96 }, failed = true })
    H.isNil(ns.Planner.timedStep(ns.Planner.candidates(ns.Registry.pickDefault(w), w, ns.Progress.newEmpty()), w))
    local r = resolve(w)
    H.isFalse(r.current and r.current.timed or false)
  end)

  H.it("an expired timer (0 seconds) or a skipped quest does not pin", function()
    H.eq(#ns.Planner.timedQuestIds(coldridge({ timers = { [MORNBREW] = 0 } })), 0)
    local skip = ns.Progress.newEmpty()
    skip.skippedQuests = { [MORNBREW] = true }
    H.eq(#ns.Planner.timedQuestIds(coldridge({ timers = { [MORNBREW] = 96 } }), skip), 0)
  end)

  H.it("an incomplete timed quest pins its objective, not its turn-in", function()
    local r = resolve(coldridge({ timers = { [MORNBREW] = 600 }, complete = false }))
    H.isTrue(r.current and r.current.timed or false, "current " .. tostring(r.current and r.current.text))
    H.eq(r.current.quest, MORNBREW)
    H.eq(r.current.kind, "complete")
  end)

  H.it("formatTimeLeft renders m:ss", function()
    H.eq(ns.Planner.formatTimeLeft(96), "1:36")
    H.eq(ns.Planner.formatTimeLeft(725), "12:05")
    H.eq(ns.Planner.formatTimeLeft(-3), "0:00")
  end)

  H.it("Compat.questTimers maps GetQuestTimers to quest ids, prefers GetTimeAllowed, nil with no API", function()
    local log = { [3] = { questID = MORNBREW }, [5] = { questID = JOURNAL } }
    local cq = {}
    for k, v in pairs(C_QuestLog) do
      cq[k] = v
    end
    cq.GetInfo = function(i) return log[i] end
    cq.GetTimeAllowed = nil
    with({
      C_QuestLog = cq,
      GetQuestTimers = function() return 96, 40 end,
      GetQuestIndexForTimer = function(i) return i == 1 and 3 or 5 end,
    }, function()
      local t = ns.Compat.questTimers({ MORNBREW, JOURNAL })
      H.eq(t[MORNBREW], 96)
      H.eq(t[JOURNAL], 40)
    end)
    local cq2 = {}
    for k, v in pairs(cq) do
      cq2[k] = v
    end
    cq2.GetTimeAllowed = function(id)
      if id == MORNBREW then
        return 900, 300
      end
      return nil
    end
    with({ C_QuestLog = cq2, GetQuestTimers = NIL, GetQuestIndexForTimer = NIL }, function()
      local t = ns.Compat.questTimers({ MORNBREW, JOURNAL })
      H.eq(t[MORNBREW], 600)
      H.isNil(t[JOURNAL])
    end)
    with({ C_QuestLog = cq, GetQuestTimers = NIL, GetQuestIndexForTimer = NIL }, function()
      H.isNil(ns.Compat.questTimers({ MORNBREW }))
    end)
  end)

  H.it("QUEST_TIMERS_CHANGED has a handler", function()
    H.notNil(ns.Events.handlers.QUEST_TIMERS_CHANGED)
  end)
end)
