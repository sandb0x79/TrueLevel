-- 0.17.60 fix/live-elite-tag: a solo level 24 priest in Windshear Mine
-- (Stonetalon 71.9, 60.0) was routed to "Accept Gerenzo's Orders" from
-- Piznik (1090, then 1092). The game tags it Elite ("[22+] ... (Elite)"
-- in a quest tooltip, read from the client's quest tag API, which answers
-- for quests not in the log), but DB/Elite.lua (cMaNGOS Type 1) holds
-- neither id, and Planner.isEliteStep only asked the client's tag for
-- quests already in the log. So the solo elite last-resort rule never
-- applied. Now isEliteStep also asks the live tag for a quest not in the
-- log (Compat.questIsElite), caching true for the session, false for
-- Planner.ELITE_FALSE_TTL seconds and nil only for one plan (the client may
-- not have the data yet).
local H = arg.harness
local ns = TrueLevel
local Q = ns.QuestDB

local STONETALON = 1442
local GERENZO, GERENZO_2 = 1090, 1092
local REAPER = 1093 -- Super Reaper 6000, an ordinary level 21 Stonetalon quest
local NIL = {}

-- Swap globals for one call and put them back, even on error.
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

local function resetCache()
  if ns.Planner.resetEliteTagCache then
    ns.Planner.resetEliteTagCache()
  end
end

-- A tag API stub. answers[id] is "Elite", "none" (answered, no tag) or
-- "unknown" (the call fails, so Compat answers nil). calls counts asks.
local function tagApi(answers, calls)
  local cq = {}
  for k, v in pairs(C_QuestLog or {}) do
    cq[k] = v
  end
  cq.GetQuestTagInfo = function(id)
    calls[id] = (calls[id] or 0) + 1
    local a = answers[id]
    if a == "unknown" then
      error("quest data not loaded")
    end
    if a == "Elite" then
      return { tagID = 1, tagName = "Elite" }
    end
    return nil
  end
  return { C_QuestLog = cq, GetQuestTagInfo = NIL }
end

local function withSettings(fn)
  local prevAccount, prevNs = TrueLevelAccountDB, ns.accountDB
  local prevChar, prevCharNs = TrueLevelCharDB, ns.charDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  TrueLevelCharDB = ns.Progress.defaultsChar()
  ns.charDB = TrueLevelCharDB
  resetCache()
  local ok, err = pcall(fn)
  resetCache()
  TrueLevelAccountDB, ns.accountDB = prevAccount, prevNs
  TrueLevelCharDB, ns.charDB = prevChar, prevCharNs
  if not ok then
    error(err, 0)
  end
end

-- The report: a level 24 priest at Piznik in Windshear Mine.
local function world(groupKind, completed)
  local w = ns.Snapshot.fromTest({
    level = 24, class = "PRIEST", race = "Undead", faction = "Horde",
    mapID = STONETALON, onQuest = {}, groupKind = groupKind or "solo",
    completed = completed or {},
  })
  w.x, w.y = 71.9, 60.0
  return w
end

-- Gerenzo's Orders at your feet, an ordinary pickup across the zone.
-- Nearest-first would pick the elite.
local function eliteVsFar(w, eliteID)
  local elite = Q.makeStep("accept", eliteID or GERENZO, w)
  local far = Q.makeStep("accept", REAPER, w)
  elite.where = { mapID = STONETALON, x = 71.9, y = 60.0 }
  far.where = { mapID = STONETALON, x = 40, y = 30 }
  elite.id, far.id = "elite", "far"
  return { id = "live-elite-test", title = "Live elite", faction = "Horde", minLevel = 1, maxLevel = 60,
    steps = { elite, far } }
end

local function resolve(g, w)
  return ns.Engine.resolve(g, w, ns.Progress.newEmpty())
end

H.describe("0.17.60 live Elite tag: the data", function()
  H.it("DB/Elite.lua lacks Gerenzo's Orders (the live tag is the only source)", function()
    H.isFalse(Q.isElite(GERENZO), "1090")
    H.isFalse(Q.isElite(GERENZO_2), "1092")
    H.isFalse(Q.isElite(REAPER), "1093")
  end)
end)

H.describe("0.17.60 live Elite tag: solo, a last resort", function()
  H.it("the report: solo at 24 at Piznik, Gerenzo's Orders does not lead while other work exists", function()
    withSettings(function()
      local calls = {}
      with(tagApi({ [GERENZO] = "Elite" }, calls), function()
        local w = world("solo")
        H.isTrue(ns.Planner.isEliteStep({ kind = "accept", quest = GERENZO }, w), "tagged Elite, not in the log")
        H.isFalse(ns.Planner.isEliteStep({ kind = "accept", quest = REAPER }, w), "negative control: untagged")
        local r = resolve(eliteVsFar(w), w)
        H.eq(r.current and r.current.quest, REAPER, "the far ordinary pickup leads")
        H.eq(ns.Planner.eliteNote(Q.makeStep("accept", GERENZO, w), w), "Elite: group suggested")
      end)
    end)
  end)

  H.it("with nothing else left, it is still offered (last resort)", function()
    withSettings(function()
      local calls = {}
      with(tagApi({ [GERENZO] = "Elite" }, calls), function()
        local w = world("solo")
        local g = eliteVsFar(w)
        g.steps = { g.steps[1] }
        local r = resolve(g, w)
        H.eq(r.current and r.current.quest, GERENZO, "offered when it is the only work")
      end)
    end)
  end)

  H.it("the follow-up 1092 is caught by its own tag", function()
    withSettings(function()
      local calls = {}
      with(tagApi({ [GERENZO] = "Elite", [GERENZO_2] = "Elite" }, calls), function()
        local w = world("solo", { [GERENZO] = true })
        H.isTrue(ns.Planner.isEliteStep({ kind = "accept", quest = GERENZO_2 }, w), "1092 tagged Elite")
        local r = resolve(eliteVsFar(w, GERENZO_2), w)
        H.eq(r.current and r.current.quest, REAPER, "1092 does not lead solo")
        H.isTrue((calls[GERENZO_2] or 0) >= 1, "1092 asked by its own id")
      end)
    end)
  end)

  H.it("an unknown answer is not cached: a later Elite answer still counts", function()
    withSettings(function()
      local calls = {}
      local answers = { [GERENZO] = "unknown" }
      with(tagApi(answers, calls), function()
        local w = world("solo")
        local r = resolve(eliteVsFar(w), w)
        H.eq(r.current and r.current.quest, GERENZO, "unknown: ordinary nearest work, as before")
        local first = calls[GERENZO] or 0
        H.isTrue(first >= 1, "asked during the first plan")
        H.eq(first, 1, "an unknown answer is asked once per plan, not per step check")
        answers[GERENZO] = "Elite"
        w = world("solo")
        r = resolve(eliteVsFar(w), w)
        H.eq(r.current and r.current.quest, REAPER, "the next plan asks again and sees Elite")
      end)
    end)
  end)

  H.it("an answered id is asked once per session, not once per plan", function()
    withSettings(function()
      local calls = {}
      with(tagApi({ [GERENZO] = "Elite", [REAPER] = "none" }, calls), function()
        local w = world("solo")
        resolve(eliteVsFar(w), w)
        H.eq(calls[GERENZO], 1, "Elite asked once")
        H.eq(calls[REAPER], 1, "no tag asked once")
        w = world("solo")
        local r = resolve(eliteVsFar(w), w)
        H.eq(calls[GERENZO], 1, "Elite answer cached across plans")
        H.eq(calls[REAPER], 1, "no-tag answer cached across plans")
        H.eq(r.current and r.current.quest, REAPER, "the cached Elite still applies")
      end)
    end)
  end)

  H.it("a no-tag answer is kept for ELITE_FALSE_TTL, then asked again", function()
    withSettings(function()
      local calls = {}
      local answers = { [GERENZO] = "none" }
      local clock = 1000
      local overrides = tagApi(answers, calls)
      overrides.GetTime = function() return clock end
      with(overrides, function()
        local ttl = ns.Planner.ELITE_FALSE_TTL
        H.eq(ttl, 120, "the TTL")
        local w = world("solo")
        local r = resolve(eliteVsFar(w), w)
        H.eq(r.current and r.current.quest, GERENZO, "no tag yet: nearest work leads")
        H.eq(calls[GERENZO], 1, "asked once")
        -- The client loads the data: it now answers Elite.
        answers[GERENZO] = "Elite"
        clock = clock + ttl - 1
        w = world("solo")
        r = resolve(eliteVsFar(w), w)
        H.eq(calls[GERENZO], 1, "within the TTL: no second API call")
        H.eq(r.current and r.current.quest, GERENZO, "within the TTL the false answer stands")
        clock = clock + 1
        w = world("solo")
        r = resolve(eliteVsFar(w), w)
        H.eq(calls[GERENZO], 2, "after the TTL: asked again")
        H.isTrue(ns.Planner.isEliteStep({ kind = "accept", quest = GERENZO }, w), "now elite")
        H.eq(r.current and r.current.quest, REAPER, "the far ordinary pickup leads")
        clock = clock + ttl * 10
        H.isTrue(ns.Planner.isEliteStep({ kind = "accept", quest = GERENZO }, world("solo")), "Elite kept")
        H.eq(calls[GERENZO], 2, "a true answer is kept for the session")
      end)
    end)
  end)

  H.it("a quest in the log keeps the snapshot's tag and is not asked again", function()
    withSettings(function()
      local calls = {}
      with(tagApi({ [GERENZO] = "Elite" }, calls), function()
        local w = world("solo")
        w.onQuest[GERENZO] = { complete = false, objectives = {} }
        H.isFalse(ns.Planner.isEliteStep({ kind = "complete", quest = GERENZO }, w), "log entry without eliteTag")
        H.isNil(calls[GERENZO], "no live ask for a log quest")
      end)
    end)
  end)
end)

H.describe("0.17.60 live Elite tag: in a party, ordinary work", function()
  H.it("a party is offered Gerenzo's Orders normally (nearest leads)", function()
    withSettings(function()
      local calls = {}
      with(tagApi({ [GERENZO] = "Elite" }, calls), function()
        local w = world("party")
        H.isTrue(ns.Planner.isEliteStep({ kind = "accept", quest = GERENZO }, w), "still elite")
        H.isFalse(ns.Planner.shouldDeprioritize(Q.makeStep("accept", GERENZO, w), w), "not a last resort")
        local r = resolve(eliteVsFar(w), w)
        H.eq(r.current and r.current.quest, GERENZO, "party: the elite leads")
        H.eq(ns.Planner.eliteNote(Q.makeStep("accept", GERENZO, w), w), "Elite")
      end)
    end)
  end)
end)
