-- 0.17.51 fix/signet-quests: Gregg's level 20 dwarf priest in the Ironforge
-- Military Ward (58.9, 84.8) was told "Accept Five Signets for War
-- Supplies" (8846, Field Marshal Snowfall N 15701), a Commendation Signet
-- turn-in of the Ahn'Qiraj War Effort. Forever does not run the war effort
-- NPCs, so these quests leave the route and auto-accept like battleground
-- quests, through QuestDB.isWarEffort (Questie's AQWarEffortQuests list in
-- DB/Events.lua, or an objective item is a Commendation Signet), shared by
-- the planner, Automate.shouldAccept and Cleanup. A ready one still turns in.
local H = arg.harness
local ns = TrueLevel
local Q = ns.QuestDB

local IRONFORGE = 1455
local WARD = { 58.9, 84.8 } -- Gregg's position, the Military Ward
local FIVE_SIGNETS = 8846 -- Five Signets for War Supplies, Alliance signet turn-in
local HORDE_SIGNETS = 8811 -- an Horde signet turn-in (item 21438)
local COPPER_BARS = 8492 -- The Alliance Needs Copper Bars!, a supply collection, no signet
local KOBOLD = 7 -- Kobold Camp Cleanup, an ordinary quest
local WSG_FIGHT = 8372 -- a battleground quest, not a war effort one

local function withSettings(fn)
  local prevAccount, prevNs = TrueLevelAccountDB, ns.accountDB
  local prevChar, prevCharNs = TrueLevelCharDB, ns.charDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  TrueLevelCharDB = ns.Progress.defaultsChar()
  ns.charDB = TrueLevelCharDB
  local ok, err = pcall(fn)
  TrueLevelAccountDB, ns.accountDB = prevAccount, prevNs
  TrueLevelCharDB, ns.charDB = prevChar, prevCharNs
  if not ok then
    error(err, 0)
  end
end

local function world(onQuest)
  return ns.Snapshot.fromTest({
    level = 20, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = IRONFORGE, x = WARD[1], y = WARD[2], onQuest = onQuest,
  })
end

local function guide()
  return ns.Registry.pickDefault({ faction = "Alliance", race = "Dwarf", level = 20, class = "PRIEST" })
end

-- Every quest the route offers: current, Next, and the pick-up lists.
local function routeSteps(r)
  local out = {}
  local function add(st)
    if st and st.quest then
      out[#out + 1] = st
    end
  end
  add(r.current)
  add(r.next)
  local lists = { r.pickups, r.whyList }
  for li = 1, #lists do
    for _, e in ipairs(lists[li] or {}) do
      add(e)
      add(e.step)
    end
  end
  return out
end

H.describe("0.17.51 Ahn'Qiraj War Effort quests leave the route", function()
  H.it("the predicate reads the war effort list and signet objectives", function()
    H.isTrue(Q.isWarEffort(FIVE_SIGNETS), "8846 objective 21436")
    H.isTrue(Q.isWarEffort(HORDE_SIGNETS), "8811 objective 21438")
    H.isTrue(Q.isWarEffort(COPPER_BARS), "8492 in AQWarEffortQuests")
    H.isFalse(Q.isWarEffort(KOBOLD), "ordinary quest")
    H.isFalse(Q.isWarEffort(WSG_FIGHT), "battleground quest is its own predicate")
    H.isFalse(Q.isWarEffort(nil), "nil id")
    H.isFalse(Q.isWarEffort(999999), "not in DB")
  end)

  H.it("every Commendation Signet row is caught (42 in DB/Quest.lua)", function()
    local n = 0
    for id, q in pairs(ns._QD.Q) do
      local items = q[19]
      if type(items) == "table" then
        for i = 1, #items do
          if items[i] == 21436 or items[i] == 21438 then
            n = n + 1
            H.isTrue(Q.isWarEffort(id), "signet row " .. id)
            break
          end
        end
      end
    end
    H.eq(n, 42)
  end)

  H.it("Gregg's world (Military Ward): no war effort quest on the route, ordinary pickups still are", function()
    withSettings(function()
      local w = world()
      local r = ns.Engine.resolve(guide(), w, ns.Progress.newEmpty())
      H.isFalse(ns.Automate.isRouteQuest(FIVE_SIGNETS, r), "8846 routed")
      local ordinary = 0
      for _, st in ipairs(routeSteps(r)) do
        H.isFalse(Q.isWarEffort(st.quest), "war effort quest routed: " .. tostring(st.quest))
        if st.kind == "accept" then
          ordinary = ordinary + 1
        end
      end
      H.isTrue(ordinary > 0, "an ordinary pickup is still routed")
      for _, st in ipairs(Q.candidates(w)) do
        H.isFalse(st.kind == "accept" and Q.isWarEffort(st.quest), "candidate pickup " .. tostring(st.quest))
      end
    end)
  end)

  H.it("/tl avail names the reason", function()
    H.eq(Q.explainAccept(FIVE_SIGNETS, world()), "war effort")
  end)

  H.it("auto-accept refuses with war effort in every mode, even on the route", function()
    withSettings(function()
      for _, mode in ipairs({ "route", "all" }) do
        local ok, why = ns.Automate.shouldAccept(FIVE_SIGNETS, { route = true, level = 20, qlevel = 19, mode = mode })
        H.isFalse(ok, mode)
        H.eq(why, "war effort", mode)
      end
      -- Negative control: the same ctx for an ordinary quest accepts.
      local ok, why = ns.Automate.shouldAccept(KOBOLD, { route = true, level = 3, qlevel = 2, mode = "route" })
      H.isTrue(ok)
      H.eq(why, "route")
    end)
  end)

  H.it("in the log: not led, and Cleanup names it", function()
    withSettings(function()
      local open = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 5 } } }
      local w = world({ [FIVE_SIGNETS] = open })
      local step = Q.makeStep("complete", FIVE_SIGNETS, w)
      H.isTrue(ns.Planner.shouldDeprioritize(step, w), "deprioritized")
      local r = ns.Engine.resolve(guide(), w, ns.Progress.newEmpty())
      H.isTrue(not (r.current and r.current.quest == FIVE_SIGNETS), "8846 leads")
      local reason, kind = ns.Cleanup.verdict(FIVE_SIGNETS, w, {}, nil)
      H.eq(reason, "War Effort quest (level 19): the plan skips it")
      H.eq(kind, "skipped")
    end)
  end)

  H.it("a ready war effort quest still turns in and Cleanup keeps it", function()
    withSettings(function()
      local w = world({ [FIVE_SIGNETS] = { complete = true, objectives = {} } })
      local step = Q.makeStep("turnin", FIVE_SIGNETS, w)
      H.isFalse(ns.Planner.shouldDeprioritize(step, w), "turn-in not deprioritized")
      H.isTrue(ns.Cleanup.verdict(FIVE_SIGNETS, w, {}, nil) == nil, "Cleanup does not list a ready quest")
    end)
  end)
end)
