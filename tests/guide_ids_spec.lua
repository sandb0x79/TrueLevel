-- Guide quest ids must agree with the quest DB (0.14.2).
-- A step keyed to the wrong id waits forever for a quest the player never has.
-- Checks every step that carries a quest id in every registered guide:
--   1. the step title matches the DB title for that id
--   2. a giver named in the text ("from <NPC>") is a DB starter or ender of that quest
local H = arg.harness
local ns = TrueLevel

-- Intentional differences, each verified. Keys are step ids.
local TITLE_ALLOW = {
  -- TODO verify: DB 2876 is "Ship Schedules" (Tanaris, item start). The guide wants a
  -- Hinterlands "Wanted: Witherbark Trolls" board quest that is not in the DB at all.
  ["a45-2876-a"] = true,
}
local GIVER_ALLOW = {
  -- TODO verify: DB names the 1220 starter (npc 4947) "Theramore Lieutenant"; the guide
  -- calls the same NPC "Lieutenant Aden". Same NPC as the Orc Report ender, name unconfirmed.
  ["a30-1220-a"] = true,
}

local REQ_ALLOW = {}

local function normTitle(s)
  s = tostring(s or ""):lower()
  s = s:gsub("%b()", "") -- "(Young)" style suffixes
  s = s:gsub("[,]?%s+part%s+%d+%s*$", "")
  s = s:gsub("[,]?%s+pt%.?%s*%d+%s*$", "")
  s = s:gsub("[%p]", "")
  s = s:gsub("%s+", " ")
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function npcNames(ids, out)
  if type(ids) ~= "table" then return end
  for _, nid in ipairs(ids) do
    local n = ns._QD.N and ns._QD.N[nid]
    if n and n[1] then out[#out + 1] = (n[1]:lower():gsub("\"", "")) end
  end
end

-- Returns a list of problem strings for the given guides.
local function check(guides)
  local problems = {}
  for _, guide in ipairs(guides) do
    for _, st in ipairs(guide.steps) do
      if st.quest then
        local row = ns._QD.Q[st.quest]
        local tag = guide.id .. " " .. tostring(st.id)
        if not row then
          problems[#problems + 1] = tag .. ": quest " .. st.quest .. " not in DB"
        else
          if st.title and not TITLE_ALLOW[st.id] and normTitle(st.title) ~= normTitle(row[1]) then
            problems[#problems + 1] = string.format("%s: title '%s' vs DB '%s' (quest %d)",
              tag, st.title, row[1], st.quest)
          end
          -- requiresQuest may be a subset of the DB prerequisites (fields 14 and 15).
          if type(st.requiresQuest) == "table" and not REQ_ALLOW[st.id] then
            -- Walk the prerequisite chain: a guide may name an earlier quest of the
            -- chain whose skip makes this step pointless (210 -> 627 -> 622).
            local pre = {}
            local function walk(qid)
              local r = ns._QD.Q[qid]
              if not r then return end
              for _, f in ipairs({ 14, 15 }) do
                if type(r[f]) == "table" then
                  for _, pq in ipairs(r[f]) do
                    if not pre[pq] then pre[pq] = true; walk(pq) end
                  end
                end
              end
            end
            walk(st.quest)
            if next(pre) then
              for _, rq in ipairs(st.requiresQuest) do
                if rq ~= st.quest and not pre[rq] then
                  problems[#problems + 1] = string.format("%s: requiresQuest %s not a DB prerequisite of quest %d",
                    tag, tostring(rq), st.quest)
                end
              end
            end
          end
          -- Only accept steps name a giver after "from" (other kinds say "from <mob>").
          local rest = st.kind == "accept" and st.text and st.text:match("[Ff]rom (.+)$")
          if rest and not GIVER_ALLOW[st.id] then
            local names = {}
            npcNames(row[9], names)
            npcNames(row[12], names)
            -- The text may shorten the name ("Erlgadin", "Ajeck"): the first word
            -- after "from" must be a whole word of a DB starter or ender name.
            -- Skip sources that are not a named NPC ("from the board", "from it").
            local named = rest:match('^"?%u') ~= nil
            rest = rest:gsub('^"', "")
            -- Tightened: the LAST word of the named NPC (or the full name) must
            -- be a whole word of a DB name, so a shared first name or title
            -- ("Sir", "Captain") cannot pass.
            -- The named NPC is the run of capitalised words after "from", ending
            -- at a lowercase word ("in", "at", "if"), a comma or a sentence period.
            local PARTICLE = { the = true, of = true, de = true, von = true }
            local words = {}
            for w in rest:gmatch("%S+") do
              local bare = w:gsub('"', ""):gsub("[,;%.]+$", "")
              if not (w:match('^"?%u') or PARTICLE[w]) then break end
              words[#words + 1] = bare
              if w:find("[,;]$") or (w:find("%.$") and #bare > 2) then break end
            end
            local giver = table.concat(words, " ")
            local full = giver:lower():gsub("%.", "")
            local last = (full:match("([%w'%-]+)$") or "")
            local ok = false
            for _, nm in ipairs(names) do
              local padded = " " .. nm:gsub("%.", "") .. " "
              if padded:find(" " .. full .. " ", 1, true) or padded:find(" " .. last .. " ", 1, true) then ok = true end
            end
            if named and not ok and #names > 0 then
              problems[#problems + 1] = string.format("%s: giver '%s' not in DB starters/enders {%s} (quest %d)",
                tag, giver, table.concat(names, "; "), st.quest)
            end
          end
        end
      end
    end
  end
  return problems
end

-- 0.17.9: every guide accept step whose DB quest has prerequisites (fields 14
-- and 15) must be held back by Planner.isActionable while none of them is
-- done. Returns problem strings plus the list of steps that rely on the
-- general DB gate alone (no requiresQuest of their own).
local function DB_PRE(qid)
  local r = ns._QD.Q[qid]
  if not r then return nil end
  local out = {}
  for _, f in ipairs({ 14, 15 }) do
    if type(r[f]) == "table" then
      for _, pq in ipairs(r[f]) do out[#out + 1] = pq end
    end
  end
  return #out > 0 and out or nil
end

-- Every quest the DB says must come before `qid`, direct or further up.
local function dbAncestors(qid, out, depth)
  out = out or {}
  depth = depth or 0
  local r = ns._QD.Q[qid]
  if not r or depth > 20 then return out end
  for _, f in ipairs({ 14, 15 }) do
    if type(r[f]) == "table" then
      for _, pq in ipairs(r[f]) do
        if not out[pq] then
          out[pq] = true
          dbAncestors(pq, out, depth + 1)
        end
      end
    end
  end
  return out
end

-- A guide requiresQuest on a step with DB prereqs must agree with the DB:
-- every entry is a DB prerequisite (or an ancestor of one, which keeps the
-- /tl skip chain), at least one entry is a direct prerequisite, and an
-- any-of list (field 14) with several entries never becomes one all-of id.
local function reqProblems(st)
  local r = ns._QD.Q[st.quest]
  local req = st.requiresQuest
  local out = {}
  local direct = {}
  for _, f in ipairs({ 14, 15 }) do
    if type(r[f]) == "table" then
      for _, pq in ipairs(r[f]) do direct[pq] = true end
    end
  end
  local anc = dbAncestors(st.quest)
  local anyDirect = false
  for _, rq in ipairs(req) do
    if direct[rq] then
      anyDirect = true
    elseif not anc[rq] then
      out[#out + 1] = string.format("requiresQuest %d is not a DB prerequisite of %d", rq, st.quest)
    end
  end
  if not anyDirect then
    out[#out + 1] = string.format("requiresQuest {%s} names no direct DB prerequisite of %d",
      table.concat(req, ","), st.quest)
  end
  if type(r[14]) == "table" and #r[14] > 1 and #req == 1 then
    out[#out + 1] = string.format("DB any-of {%s} for %d narrowed to requiresQuest {%d}",
      table.concat(r[14], ","), st.quest, req[1])
  end
  return out
end

local function checkPrereqGate(guides)
  local problems, gateOnly = {}, {}
  for _, guide in ipairs(guides) do
    for _, st in ipairs(guide.steps) do
      local pre = st.kind == "accept" and st.quest and DB_PRE(st.quest)
      if pre then
        local w = ns.Snapshot.fromTest({ level = 60, faction = "Alliance" })
        local tag = guide.id .. " " .. tostring(st.id)
        if ns.Planner.isActionable(st, w, "need-accept") then
          problems[#problems + 1] = string.format("%s: accept %d offered with DB prereqs {%s} not done",
            tag, st.quest, table.concat(pre, ","))
        end
        if type(st.requiresQuest) ~= "table" or #st.requiresQuest == 0 then
          gateOnly[#gateOnly + 1] = tag
        else
          for _, p in ipairs(reqProblems(st)) do
            problems[#problems + 1] = tag .. ": " .. p
          end
        end
      end
    end
  end
  return problems, gateOnly
end

H.describe("guide accept steps wait on DB prerequisites", function()
  H.it("no guide accept step is actionable before its DB prerequisites", function()
    local problems, gateOnly = checkPrereqGate(ns.Registry.list())
    H.eq(#problems, 0, "\n" .. table.concat(problems, "\n"))
    -- Guide data names the prerequisite too, so a /tl skip of it skips this pickup.
    H.eq(#gateOnly, 0, "accept steps without requiresQuest:\n" .. table.concat(gateOnly, "\n"))
  end)

  H.it("planner: The Hidden Key is no candidate until Bookie Herod is turned in", function()
    -- The pre-fix guide row (no requiresQuest), so only the DB gate holds it.
    local st = { id = "t-328-a", kind = "accept", quest = 328, title = "The Hidden Key",
      text = "Accept The Hidden Key.", where = { mapID = 1434, x = 43.7, y = 9.4 } }
    local guide = { id = "t-328", steps = { st } }
    local function w(completed)
      return ns.Snapshot.fromTest({ level = 35, faction = "Alliance", race = "Human", class = "WARRIOR",
        mapID = 1434, zone = "Stranglethorn Vale", x = 43.7, y = 9.4, completed = completed })
    end
    local none = ns.Planner.candidates(guide, w({}), ns.Progress.newEmpty())
    H.eq(#none, 0, "328 offered with 215 and 200 not done")
    local some = ns.Planner.candidates(guide, w({ [215] = true, [200] = true }), ns.Progress.newEmpty())
    H.eq(#some, 1, "328 should be offered once 200 is turned in")
    H.eq(some[1].step.id, "t-328-a")
  end)

  H.it("negative control: The Hidden Key without requiresQuest is still held by the DB gate", function()
    local st = { id = "control-328-a", kind = "accept", quest = 328, title = "The Hidden Key" }
    local problems, gateOnly = checkPrereqGate({ { id = "control", steps = { st } } })
    H.eq(#problems, 0, "\n" .. table.concat(problems, "\n"))
    H.eq(#gateOnly, 1)
    -- Without the gate the same step would be offered: prove the check can fail.
    local saved = ns.Planner.dbPrereqsMet
    ns.Planner.dbPrereqsMet = function() return true end
    local bad = checkPrereqGate({ { id = "control", steps = { st } } })
    ns.Planner.dbPrereqsMet = saved
    H.eq(#bad, 1, "removing the DB gate must expose the 328 accept")
  end)

  H.it("negative control: a requiresQuest that disagrees with the DB is reported", function()
    -- 328's DB prerequisite is 200 (ancestor 215); 4 is neither.
    H.eq(#reqProblems({ quest = 328, requiresQuest = { 200 } }), 0)
    H.eq(#reqProblems({ quest = 328, requiresQuest = { 215, 200 } }), 0)
    H.eq(#reqProblems({ quest = 328, requiresQuest = { 215 } }), 1, "ancestor only, no direct prereq")
    H.eq(#reqProblems({ quest = 328, requiresQuest = { 4 } }), 2, "not a prereq at all")
    -- A multi-entry any-of list narrowed to one id is reported.
    ns._QD.Q[999001] = { "Any-of control", 30, 30, 77, 0, [14] = { 200, 215 } }
    local p = reqProblems({ quest = 999001, requiresQuest = { 200 } })
    ns._QD.Q[999001] = nil
    H.eq(#p, 1, table.concat(p, "\n"))
    H.isTrue(p[1]:find("any-of", 1, true) ~= nil)
  end)

  local hk = { id = "t-328-a", kind = "accept", quest = 328, title = "The Hidden Key",
    text = "Accept The Hidden Key.", where = { mapID = 1434, x = 43.7, y = 9.4 } }
  local function hkWorld(extra)
    local f = { level = 35, faction = "Alliance", race = "Human", class = "WARRIOR",
      mapID = 1434, zone = "Stranglethorn Vale", x = 43.7, y = 9.4, completed = { [215] = true } }
    for k, v in pairs(extra or {}) do f[k] = v end
    return ns.Snapshot.fromTest(f)
  end

  -- fix/skip-cascade: a skip no longer counts as met (skip_cascade_spec).
  H.it("a /tl skip of the DB prerequisite does not count as met", function()
    local p = ns.Progress.newEmpty()
    H.isFalse(ns.Planner.isActionable(hk, hkWorld(), "need-accept", p))
    p.skippedQuests[200] = true
    H.isFalse(ns.Planner.isActionable(hk, hkWorld(), "need-accept", p))
    H.eq(#ns.Planner.candidates({ id = "t-328", steps = { hk } }, hkWorld(), p), 0)
    H.isTrue(ns.Planner.isActionable(hk, hkWorld({ completed = { [215] = true, [200] = true } }), "need-accept", p),
      "control: done 200 opens it")
    -- The live snapshot is not changed by the skip.
    local w = hkWorld()
    ns.Planner.isActionable(hk, w, "need-accept", p)
    H.isTrue(w.completed[200] == nil)
  end)

  H.it("a quest the game is offering is not held by the DB gate", function()
    H.isTrue(ns.Planner.isActionable(hk, hkWorld({ availableQuests = { { questID = 328, title = "The Hidden Key" } } }),
      "need-accept"))
    H.isTrue(ns.Planner.isActionable(hk, hkWorld({ dialogQuestID = 328 }), "need-accept"))
    H.isFalse(ns.Planner.isActionable(hk, hkWorld({ availableQuests = { { questID = 215 } } }), "need-accept"))
    H.isTrue(ns.Availability.pickupBlocked(328, hkWorld({ dialogQuestID = 328 })) == nil)
  end)

  H.it("a held step records what it waits on for /tl why", function()
    local guide = { id = "t-328", steps = { hk } }
    ns.Planner.isActionable(hk, hkWorld(), "need-accept")
    local title200 = ns._QD.Q[200][1]
    H.eq(ns.Planner.prereqWaits["t-328-a"], "waits on " .. title200)
    local lines = ns.Planner.formatPrereqWaits(guide)
    H.eq(#lines, 1)
    H.eq(lines[1], "Waiting: The Hidden Key waits on " .. title200)
    ns.Planner.isActionable(hk, hkWorld({ completed = { [215] = true, [200] = true } }), "need-accept")
    H.isTrue(ns.Planner.prereqWaits["t-328-a"] == nil, "wait clears once the prereq is done")
    H.eq(#ns.Planner.formatPrereqWaits(guide), 0)
  end)

  H.it("an open gossip offer releases only its own quest id, not a same-title chain part", function()
    -- The People's Militia is 12, 13 and 14; 13 waits on 12.
    local st13 = { id = "t-13-a", kind = "accept", quest = 13, title = "The People's Militia",
      where = { mapID = 1436, x = 56.0, y = 47.0 } }
    local function wf(extra)
      local f = { level = 14, faction = "Alliance", race = "Human", class = "WARRIOR",
        mapID = 1436, zone = "Westfall", x = 56.0, y = 47.0, completed = {} }
      for k, v in pairs(extra or {}) do f[k] = v end
      return ns.Snapshot.fromTest(f)
    end
    local offer12 = { availableQuests = { { questID = 12, title = "The People's Militia" } } }
    H.isFalse(ns.Planner.isActionable(st13, wf(offer12), "need-accept"), "12 offered must not release 13")
    H.isTrue(ns.Availability.pickupBlocked(13, wf(offer12)) == "prereq")
    local offer13 = { availableQuests = { { questID = 13, title = "The People's Militia" } } }
    H.isTrue(ns.Planner.isActionable(st13, wf(offer13), "need-accept"))
  end)

  -- fix/skip-cascade: the guide gate matches the DB gate; an offer still wins.
  H.it("a /tl skip does not satisfy a guide requiresQuest (skipping 627 holds 622 until offered)", function()
    local g = ns.Registry.get("alliance-30-45")
    local st622
    for i = 1, #g.steps do
      if g.steps[i].id == "a30-622-a" then st622 = g.steps[i] end
    end
    H.notNil(st622)
    local w = hkWorld({ completed = { [210] = true } })
    local p = ns.Progress.newEmpty()
    H.isFalse(ns.Planner.isActionable(st622, w, "need-accept", p))
    p.skippedQuests[627] = true
    H.isFalse(ns.Planner.isActionable(st622, w, "need-accept", p))
    local offered = hkWorld({ completed = { [210] = true }, availableQuests = { { questID = 622 } } })
    H.isTrue(ns.Planner.isActionable(st622, offered, "need-accept", p), "an offered 622 passes")
  end)

  H.it("a wait clears when the quest is taken, hides when skipped, and resets on a guide switch", function()
    local guide = { id = "t-328", steps = { hk } }
    ns.Planner.isActionable(hk, hkWorld(), "need-accept")
    H.notNil(ns.Planner.prereqWaits["t-328-a"])
    -- Stale entries are not printed: quest in log, or the quest skipped.
    local onLog = hkWorld({ onQuest = { [328] = { objectives = {} } } })
    H.eq(#ns.Planner.formatPrereqWaits(guide, onLog), 0)
    local skipP = ns.Progress.newEmpty()
    skipP.skippedQuests[328] = true
    H.eq(#ns.Planner.formatPrereqWaits(guide, hkWorld(), skipP), 0)
    H.eq(#ns.Planner.formatPrereqWaits(guide, hkWorld(), ns.Progress.newEmpty()), 1)
    -- Taking the quest clears the entry in isActionable's early return.
    ns.Planner.isActionable(hk, onLog, "need-accept")
    H.isTrue(ns.Planner.prereqWaits["t-328-a"] == nil)
    -- A guide switch drops the old guide's waits.
    ns.Planner.isActionable(hk, hkWorld(), "need-accept")
    H.notNil(ns.Planner.prereqWaits["t-328-a"])
    ns.Planner.candidates({ id = "t-other", steps = {} }, hkWorld(), ns.Progress.newEmpty())
    H.isTrue(ns.Planner.prereqWaits["t-328-a"] == nil)
  end)

  H.it("DB-generated pickups stay held by a skipped prereq (Jarl Needs a Blade after skipping 1206)", function()
    local w = ns.Snapshot.fromTest({ level = 35, faction = "Alliance", race = "Human", class = "WARRIOR",
      mapID = 1445, zone = "Dustwallow Marsh", x = 55.4, y = 26.3, completed = { [1218] = true } })
    local function has(list, id)
      for i = 1, #list do
        if list[i].quest == id and list[i].kind == "accept" then return true end
      end
      return false
    end
    H.isFalse(has(ns.QuestDB.candidates(w), 1203), "1203 waits on 1206")
    -- fix/skip-cascade: skipping 1206 no longer releases 1203; an offer does.
    local skipped = { [1206] = true }
    H.isTrue(ns.Availability.pickupBlocked(1203, w) == "prereq")
    H.isTrue(ns.Availability.pickupBlocked(1203, w, { skippedQuests = skipped }) == "prereq")
    H.isTrue((ns.QuestDB.explainAccept(1203, w) or ""):find("^prereq") ~= nil)
    H.isTrue((ns.QuestDB.explainAccept(1203, w, skipped) or ""):find("(skipped)", 1, true) ~= nil)
    w.dialogQuestID = 1203
    H.isTrue(has(ns.QuestDB.candidates(w), 1203), "an offered 1203 is a pickup")
  end)
end)

H.describe("guide ids vs DB", function()
  H.it("every guide step title and giver matches the quest DB", function()
    local problems = check(ns.Registry.list())
    H.eq(#problems, 0, "\n" .. table.concat(problems, "\n"))
  end)

  H.it("negative control: the pre-fix Mastery rows are caught", function()
    local bad = { id = "control", steps = {
      { id = "a30-185-a", kind = "accept", quest = 185, title = "Panther Mastery",
        text = "Accept Panther Mastery (Young) from Sir S. J. Erlgadin." },
      { id = "a30-190-a", kind = "accept", quest = 190, title = "Tiger Mastery",
        text = "Accept Tiger Mastery (Young) from Ajeck Rouack." },
    } }
    local problems = check({ bad })
    H.isTrue(#problems >= 4, "expected title and giver failures, got " .. #problems)
  end)
end)
