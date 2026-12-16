-- 0.17.59 fix/questie-hidden-quests: a level 24 Alliance priest in
-- Ashenvale was told "Accept Dragonslayer's Helm" (78132) from Alonso
-- (N 210995, 43.0, 70.1), and nobody stands there on Forever. 78132 to
-- 78134 are Season of Discovery quests; Questie's own blacklist
-- (QuestieQuestBlacklist:Load(), [78132] = not Questie.IsSoD) hides them
-- off SoD. tools/build_events.lua now evaluates every Load() entry as the
-- Forever client would and writes the hidden set to ns._QD.HID in
-- DB/Events.lua; QuestDB.isQuestieHidden reads it and every site that
-- keeps War Effort quests out keeps these out too. A hidden quest already
-- in the log still guides and turns in.
local H = arg.harness
local ns = TrueLevel
local Q = ns.QuestDB

local ASHENVALE = 1440
local ALONSO = { 43.0, 70.1 } -- where the route sent the priest
local HELM = 78132 -- Dragonslayer's Helm, [78132] = not Questie.IsSoD
local SOD_SET = { 78132, 78133, 78134 } -- Helm, Shield, Lance
local KOBOLD = 7 -- Kobold Camp Cleanup, an ordinary quest
local CLUCK = 3861 -- CLUCK!, [3861] = HIDE_ON_MAP: only the map icon is hidden

-- Load() entries in DB/Quest.lua that evaluate to HIDE_ON_MAP on Forever
-- (HIDE_ON_MAP, or "Expansions.Current >= Expansions.Cata or HIDE_ON_MAP").
-- None of them may land in the hidden set.
local HIDE_ON_MAP_IDS = {
  3861, 97583, 8193, 8194, 8221, 8224, 8225, 8228, 8229, 97066, 97067, 996, 998,
  1514, 2523, 2878, 3363, 4113, 4114, 4115, 4116, 4117, 4118, 4119, 4221, 4222,
  4343, 4401, 4403, 4443, 4444, 4445, 4446, 4447, 4448, 4461, 4462, 4464, 4465,
  4466, 4467, 78124, 78127, 78142, 78143, 78145, 78146, 78147, 78148, 78149,
  78150, 79091, 79092, 79093, 79094, 79095, 79096, 79097, 79535, 79536, 79947,
  79948, 79949, 79950, 79951, 79952, 79953, 81947, 81949, 81951, 81952, 81953,
  81954, 81955, 81956, 82208, 84395, 84396, 84397, 84398, 84399, 84400, 84401,
  84402, 91899, 91900, 91904, 91905, 91907, 93862, 96339, 96383,
}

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
    level = 24, class = "PRIEST", race = "NightElf", faction = "Alliance",
    mapID = ASHENVALE, x = ALONSO[1], y = ALONSO[2], onQuest = onQuest,
  })
end

local function guide()
  return ns.Registry.pickDefault({ faction = "Alliance", race = "NightElf", level = 24, class = "PRIEST" })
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

local function isSod(id)
  for _, s in ipairs(SOD_SET) do
    if s == id then
      return true
    end
  end
  return false
end

H.describe("0.17.59 quests Questie hides on Forever leave the route", function()
  H.it("the generated set holds 78132 to 78134 and no HIDE_ON_MAP-only quest", function()
    local hid = ns._QD and ns._QD.HID
    H.isTrue(type(hid) == "table", "ns._QD.HID generated")
    hid = hid or {}
    for _, id in ipairs(SOD_SET) do
      H.isTrue(hid[id] == true, "HID[" .. id .. "]")
    end
    for _, id in ipairs(HIDE_ON_MAP_IDS) do
      H.isTrue(hid[id] == nil, "HIDE_ON_MAP quest in HID: " .. id)
    end
    local n = 0
    for id in pairs(hid) do
      n = n + 1
      H.isTrue(ns._QD.Q[id] ~= nil, "HID id not in Quest.lua: " .. id)
    end
    H.isTrue(n > 400, "about 500 hidden quests, got " .. n)
  end)

  H.it("the predicate: SoD quests hidden, ordinary and HIDE_ON_MAP quests not", function()
    H.isTrue(Q.isQuestieHidden ~= nil, "QuestDB.isQuestieHidden exists")
    local hidden = Q.isQuestieHidden or function()
      return false
    end
    H.isTrue(hidden(HELM), "78132")
    H.isFalse(hidden(KOBOLD), "ordinary quest")
    H.isFalse(hidden(CLUCK), "3861 is HIDE_ON_MAP only")
    H.isFalse(hidden(nil), "nil id")
    H.isFalse(hidden(999999), "not in DB")
  end)

  H.it("level 24 priest at Alonso: no Dragonslayer pickup, ordinary pickups still routed", function()
    withSettings(function()
      local w = world()
      for _, st in ipairs(Q.candidates(w)) do
        H.isFalse(st.kind == "accept" and isSod(st.quest), "candidate pickup " .. tostring(st.quest))
      end
      local r = ns.Engine.resolve(guide(), w, ns.Progress.newEmpty())
      H.isFalse(ns.Automate.isRouteQuest(HELM, r), "78132 routed")
      local ordinary = 0
      for _, st in ipairs(routeSteps(r)) do
        H.isFalse(st.kind == "accept" and isSod(st.quest), "route pickup " .. tostring(st.quest))
        if st.kind == "accept" then
          ordinary = ordinary + 1
        end
      end
      H.isTrue(ordinary > 0, "an ordinary pickup is still routed")
    end)
  end)

  H.it("/tl avail names the reason and auto-accept refuses in every mode", function()
    H.eq(Q.explainAccept(HELM, world()), "not on Forever")
    withSettings(function()
      for _, mode in ipairs({ "route", "all" }) do
        local ok, why = ns.Automate.shouldAccept(HELM, { route = true, level = 24, qlevel = 25, mode = mode })
        H.isFalse(ok, mode)
        H.eq(why, "not on Forever", mode)
      end
      -- Negative control: the same ctx for an ordinary quest accepts.
      local ok, why = ns.Automate.shouldAccept(KOBOLD, { route = true, level = 3, qlevel = 2, mode = "route" })
      H.isTrue(ok)
      H.eq(why, "route")
    end)
  end)

  H.it("an open hidden quest in the log is not led, and Cleanup names it", function()
    withSettings(function()
      local open = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 1 } } }
      local w = world({ [HELM] = open })
      local step = Q.makeStep("complete", HELM, w)
      H.isTrue(ns.Planner.shouldDeprioritize(step, w), "deprioritized")
      local reason, kind = ns.Cleanup.verdict(HELM, w, {}, nil)
      H.eq(reason, "Not a Forever quest (level 25): the plan skips it")
      H.eq(kind, "skipped")
    end)
  end)

  H.it("a ready hidden quest in the log still gets its turn-in", function()
    withSettings(function()
      local w = world({ [HELM] = { complete = true, objectives = {} } })
      local step = Q.makeStep("turnin", HELM, w)
      H.isFalse(ns.Planner.shouldDeprioritize(step, w), "turn-in not deprioritized")
      H.isTrue(ns.Cleanup.verdict(HELM, w, {}, nil) == nil, "Cleanup does not list a ready quest")
      local found = false
      for _, st in ipairs(Q.candidates(w)) do
        if st.quest == HELM and st.kind == "turnin" then
          found = true
        end
      end
      H.isTrue(found, "78132 turn-in offered")
    end)
  end)
end)
