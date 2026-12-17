-- 0.17.50 fix/battleground-quests: Gregg's level 20 dwarf priest in
-- Ironforge was routed to "Talk to Alliance Brigadier General" (N 15351,
-- Dun Morogh by the Ironforge gates) for Fight for Warsong Gulch (8372)
-- and Claiming Arathi Basin (8374). Those need battleground marks, so they
-- leave the route and auto-accept like dungeon quests. One predicate,
-- QuestDB.isBattleground (zone is a battleground map, or an objective item
-- is a battleground mark), is shared by the planner, Automate.shouldAccept
-- and Cleanup so they cannot disagree.
local H = arg.harness
local ns = TrueLevel
local Q = ns.QuestDB

local IRONFORGE, DUN_MOROGH = 1455, 1426
local WSG_FIGHT, AB_CLAIM = 8372, 8374 -- the Brigadier General's two offers
local CONCERTED = 8371 -- Concerted Efforts, Ironforge, needs marks of all three
local KOBOLD = 7 -- Kobold Camp Cleanup, Elwynn, an ordinary quest
local LETTER = 514 -- Letter to Stormpike, Alterac Mountains (PvE, not a battleground)
local GATES = { 62.3, 35.5 } -- the Brigadier General, Dun Morogh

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

local function open()
  return { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 3 } } }
end

local function world(mapID, onQuest)
  return ns.Snapshot.fromTest({
    level = 20, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = mapID or DUN_MOROGH, x = GATES[1], y = GATES[2], onQuest = onQuest,
  })
end

local function guide()
  return ns.Registry.pickDefault({ faction = "Alliance", race = "Dwarf", level = 20, class = "PRIEST" })
end

-- Every quest the route offers, in the lists Automate.isRouteQuest reads.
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

H.describe("0.17.50 battleground quests leave the route", function()
  H.it("the predicate reads battleground maps and mark objectives, not titles", function()
    H.isTrue(Q.isBattleground(WSG_FIGHT), "8372 zone 1460")
    H.isTrue(Q.isBattleground(AB_CLAIM), "8374 zone 1461")
    H.isTrue(Q.isBattleground(5892), "5892 Irondeep Supplies, zone 1459")
    H.isTrue(Q.isBattleground(CONCERTED), "8371 Ironforge, mark objectives")
    H.isFalse(Q.isBattleground(KOBOLD), "ordinary quest")
    H.isFalse(Q.isBattleground(LETTER), "Alterac Mountains is not a battleground")
    H.isFalse(Q.isBattleground(nil), "nil id")
    H.isFalse(Q.isBattleground(999999), "not in DB")
  end)

  H.it("Darkspear Islands (2524, Forever's PvP island) quests are battleground quests", function()
    withSettings(function()
      local w = world()
      local r = ns.Engine.resolve(guide(), w, ns.Progress.newEmpty())
      for _, id in ipairs({ 98895, 98903 }) do
        H.isTrue(Q.isBattleground(id), "isBattleground " .. id)
        H.isFalse(ns.Automate.isRouteQuest(id, r), "routed " .. id)
        for _, st in ipairs(Q.candidates(w)) do
          H.isFalse(st.kind == "accept" and st.quest == id, "candidate pickup " .. id)
        end
        local ok, why = ns.Automate.shouldAccept(id, { route = true, level = 20, qlevel = 19, mode = "all" })
        H.isFalse(ok, "accepted " .. id)
        H.eq(why, "battleground", tostring(id))
      end
    end)
  end)

  for _, where in ipairs({ { "Dun Morogh gates", DUN_MOROGH }, { "Ironforge", IRONFORGE } }) do
    H.it("Gregg's world (" .. where[1] .. "): no battleground quest on the route, ordinary pickups still are", function()
      withSettings(function()
        local w = world(where[2])
        local r = ns.Engine.resolve(guide(), w, ns.Progress.newEmpty())
        H.isFalse(ns.Automate.isRouteQuest(WSG_FIGHT, r), "8372 routed")
        H.isFalse(ns.Automate.isRouteQuest(AB_CLAIM, r), "8374 routed")
        local ordinary = 0
        for _, st in ipairs(routeSteps(r)) do
          H.isFalse(Q.isBattleground(st.quest), "battleground quest routed: " .. tostring(st.quest))
          if st.kind == "accept" then
            ordinary = ordinary + 1
          end
        end
        H.isTrue(ordinary > 0, "an ordinary pickup is still routed")
        for _, st in ipairs(Q.candidates(w)) do
          H.isFalse(st.kind == "accept" and Q.isBattleground(st.quest), "candidate pickup " .. tostring(st.quest))
        end
      end)
    end)
  end

  H.it("/tl avail names the reason", function()
    H.eq(Q.explainAccept(WSG_FIGHT, world()), "battleground")
  end)

  H.it("auto-accept refuses with battleground in every mode, even on the route", function()
    withSettings(function()
      for _, mode in ipairs({ "route", "all" }) do
        local ok, why = ns.Automate.shouldAccept(WSG_FIGHT, { route = true, level = 20, qlevel = 19, mode = mode })
        H.isFalse(ok, mode)
        H.eq(why, "battleground", mode)
      end
      -- Negative control: the same ctx for an ordinary quest accepts.
      local ok, why = ns.Automate.shouldAccept(KOBOLD, { route = true, level = 3, qlevel = 2, mode = "route" })
      H.isTrue(ok)
      H.eq(why, "route")
    end)
  end)

  H.it("in the log: not led, and Cleanup names it in every mode", function()
    withSettings(function()
      local w = world(DUN_MOROGH, { [WSG_FIGHT] = open() })
      local step = Q.makeStep("complete", WSG_FIGHT, w)
      H.isTrue(ns.Planner.shouldDeprioritize(step, w), "deprioritized")
      local r = ns.Engine.resolve(guide(), w, ns.Progress.newEmpty())
      H.isTrue(not (r.current and r.current.quest == WSG_FIGHT), "8372 leads")
      local reason, kind = ns.Cleanup.verdict(WSG_FIGHT, w, {}, nil)
      H.eq(reason, "Battleground quest (level 19): the plan skips it")
      H.eq(kind, "skipped")
      ns.Settings.set("efficiencyMode", "complete")
      local w2 = world(DUN_MOROGH, { [WSG_FIGHT] = open() })
      H.eq(ns.Cleanup.verdict(WSG_FIGHT, w2, {}, nil), "Battleground quest (level 19): the plan skips it")
    end)
  end)

  H.it("a complete battleground quest still turns in and Cleanup keeps it", function()
    withSettings(function()
      local w = world(DUN_MOROGH, { [WSG_FIGHT] = { complete = true, objectives = {} } })
      local step = Q.makeStep("turnin", WSG_FIGHT, w)
      H.isFalse(ns.Planner.shouldDeprioritize(step, w), "turn-in not deprioritized")
      local reason = ns.Cleanup.verdict(WSG_FIGHT, w, {}, nil)
      H.isTrue(reason == nil, "Cleanup does not list a ready quest")
    end)
  end)
end)

-- Guard: every Core file that keeps dungeon quests out (calls isDungeon)
-- also keeps battleground quests out, so a new exclusion site cannot
-- forget one of the two.
local root = TrueLevelRoot or "."
local CORE = { "Automate", "Availability", "Cleanup", "Planner", "QuestDB" }

-- 0.17.51: the war effort predicate is checked the same way.
-- 0.17.59: and the Questie-hidden predicate.
local KEPT_OUT = { "isBattleground", "isWarEffort", "isQuestieHidden" }

local function missingBattleground(sources)
  local out = {}
  for name, src in pairs(sources) do
    local dungeon = select(2, src:gsub("isDungeon%(", ""))
    for _, pred in ipairs(KEPT_OUT) do
      local n = select(2, src:gsub(pred .. "%(", ""))
      if dungeon > 0 and n == 0 then
        out[#out + 1] = name .. ":" .. pred
      end
    end
  end
  table.sort(out)
  return out
end

H.describe("0.17.50 guard: dungeon exclusion sites also exclude battlegrounds", function()
  H.it("every Core file that calls isDungeon also calls isBattleground, isWarEffort and isQuestieHidden", function()
    local sources = {}
    for _, name in ipairs(CORE) do
      local f = assert(io.open(root .. "/Core/" .. name .. ".lua", "rb"))
      sources[name] = f:read("*a")
      f:close()
    end
    H.eq(table.concat(missingBattleground(sources), ","), "")
  end)

  H.it("negative control: a file with only isDungeon fails the check", function()
    local bad = {
      Fake = "if QuestDB.isDungeon(id) then return end",
      Half = "isDungeon(a) isBattleground(a)",
      NoHidden = "isDungeon(a) isBattleground(a) isWarEffort(a)",
      Good = "isDungeon(a) isBattleground(a) isWarEffort(a) isQuestieHidden(a)",
    }
    H.eq(
      table.concat(missingBattleground(bad), ","),
      "Fake:isBattleground,Fake:isQuestieHidden,Fake:isWarEffort,Half:isQuestieHidden,Half:isWarEffort,NoHidden:isQuestieHidden"
    )
  end)
end)
