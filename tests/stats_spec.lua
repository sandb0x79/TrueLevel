-- 0.17.0 suggestion log (Core/Stats.lua) driven with a fake clock.
local H = arg.harness
local ns = TrueLevel
local S = ns.Stats

local function step(id, kind, quest, mapID)
  return { id = id, kind = kind, quest = quest, where = mapID and { mapID = mapID } or nil }
end

local function fresh()
  local db = S.db({})
  S.startSession(db, 1000)
  return db
end

-- A fake timer session: only the two counters Stats reads.
local function timer(gained, active)
  return { gained = gained, active = active }
end

local function top(db, s, now, t, prevWhy)
  return S.setTop(db, s, { map = s and s.where and s.where.mapID, level = 30, prevWhy = prevWhy }, now, t)
end

H.describe("0.17.0 stats: records open and close on top-step change", function()
  H.it("a record opens on the first top step and closes when it changes", function()
    local db = fresh()
    H.isNil(top(db, step("q1-c", "complete", 1, 1434), 1000, timer(0, 0)))
    H.eq(db.open.id, "q1-c")
    H.eq(db.open.map, 1434)
    H.eq(#db.records, 0)
    -- Same id again (a re-plan that keeps the step): nothing closes.
    H.isNil(top(db, step("q1-c", "complete", 1, 1434), 1100, timer(50, 100)))
    H.eq(#db.records, 0)
    local r = top(db, step("q2-a", "accept", 2), 1600, timer(400, 550))
    H.notNil(r)
    H.eq(r.id, "q1-c")
    H.eq(r.kind, "complete")
    H.eq(r.quest, 1)
    H.eq(r.shownAt, 1000)
    H.eq(r.endedAt, 1600)
    H.eq(r.xpGained, 400)
    H.eq(r.active, 550)
    H.eq(r.level, 30)
    H.eq(r.session, 1)
    H.isNil(r.xp0, "working marks are not saved")
    H.eq(#db.records, 1)
    H.eq(db.open.id, "q2-a")
  end)

  H.it("guide done (no top step) closes the open record and opens none", function()
    local db = fresh()
    top(db, step("q1-t", "turnin", 1), 1000)
    top(db, nil, 1060)
    H.isNil(db.open)
    H.eq(#db.records, 1)
  end)

  H.it("observe asks the planner whether the outgoing step was satisfied", function()
    local db = fresh()
    local E = ns.Engine
    local saved = E.stepSatisfied
    local asked = 0
    E.stepSatisfied = function(s)
      asked = asked + 1
      if s.id == "travel" then
        return true, "arrived"
      end
      return false, "need-travel"
    end
    local ok, err = pcall(function()
      local world = { mapID = 1434, level = 33 }
      S.observe(db, { current = step("travel", "goto", nil, 1434) }, world, {}, nil, timer(0, 0), 1000)
      H.eq(asked, 0, "nothing to ask about on the first step")
      S.observe(db, { current = step("travel", "goto", nil, 1434) }, world, {}, nil, timer(0, 0), 1010)
      H.eq(asked, 0, "no change, no planner call")
      local r = S.observe(db, { current = step("q5-c", "complete", 5, 1434) }, world, {}, nil, timer(0, 0), 1100)
      H.eq(asked, 1)
      H.eq(r.outcome, "done", "arrived counts as done")
      r = S.observe(db, { current = step("q6-c", "complete", 6, 1434) }, world, {}, nil, timer(0, 0), 1200)
      H.eq(r.outcome, "replaced", "negative control: not satisfied, no progress")
    end)
    E.stepSatisfied = saved
    if not ok then
      error(err, 0)
    end
  end)
end)

H.describe("0.17.0 stats: outcomes", function()
  H.it("done: the top quest itself progressed", function()
    local db = fresh()
    top(db, step("q1-c", "complete", 1), 1000)
    S.onProgress(db, 1, 1030)
    H.eq(top(db, step("q1-t", "turnin", 1), 1100).outcome, "done")
  end)

  H.it("other: progress on a different quest while this one was top", function()
    local db = fresh()
    top(db, step("q1-c", "complete", 1), 1000)
    S.onProgress(db, 9, 1030)
    H.eq(top(db, step("q2-a", "accept", 2), 1100).outcome, "other")
  end)

  H.it("done wins over other when both happened", function()
    local db = fresh()
    top(db, step("q1-c", "complete", 1), 1000)
    S.onProgress(db, 9, 1010)
    S.onProgress(db, 1, 1020)
    H.eq(top(db, step("q2-a", "accept", 2), 1100).outcome, "done")
  end)

  H.it("watch update (hitOnly): a mismatching number is neither hit nor off", function()
    local db = fresh()
    top(db, step("q1-c", "complete", 1), 1000)
    S.onProgress(db, 3, 1030, true)
    H.eq(top(db, step("q2-a", "accept", 2), 1100).outcome, "replaced")
  end)

  H.it("watch update (hitOnly): the matching quest id sets hit", function()
    local db = fresh()
    top(db, step("q1-c", "complete", 1), 1000)
    S.onProgress(db, 1, 1030, true)
    H.eq(top(db, step("q2-a", "accept", 2), 1100).outcome, "done")
  end)

  H.it("skipped: /tl skip while it was top, even after progress", function()
    local db = fresh()
    top(db, step("q1-c", "complete", 1), 1000)
    S.onProgress(db, 1, 1010)
    S.onSkip(db, 1020)
    H.eq(top(db, step("q2-a", "accept", 2), 1030, nil, "skipped").outcome, "skipped")
  end)

  H.it("replaced: a re-plan swapped it with no progress", function()
    local db = fresh()
    top(db, step("q1-c", "complete", 1), 1000)
    H.eq(top(db, step("q2-a", "accept", 2), 1100).outcome, "replaced")
  end)

  H.it("a planner reason that is not done (skipped, passed) is not done", function()
    local db = fresh()
    top(db, step("q1-c", "complete", 1), 1000)
    H.eq(top(db, step("q2-a", "accept", 2), 1100, nil, "passed").outcome, "replaced")
    H.eq(top(db, step("q3-a", "accept", 3), 1200, nil, "turned-in").outcome, "done")
  end)

  H.it("progress with no open record or a bad quest id is ignored", function()
    local db = fresh()
    S.onProgress(db, 1, 1000)
    S.onSkip(db, 1000)
    top(db, step("q1-c", "complete", 1), 1000)
    S.onProgress(db, nil, 1010)
    S.onProgress(db, "1", 1010)
    H.eq(top(db, step("q2-a", "accept", 2), 1100).outcome, "replaced")
  end)
end)

H.describe("0.17.0 stats: ring and sessions", function()
  H.it("the log keeps the last 500 records, oldest dropped", function()
    local db = fresh()
    for i = 1, 503 do
      top(db, step("s" .. i, "goto"), 1000 + i)
    end
    H.eq(#db.records, 500)
    H.eq(db.records[1].id, "s3", "s1 and s2 dropped (s503 is still open)")
    H.eq(db.records[500].id, "s502")
  end)

  H.it("a new login after the gap starts a session; a quick reload keeps it", function()
    local db = S.db({})
    H.eq(S.startSession(db, 1000), 1)
    top(db, step("q1-c", "complete", 1), 1000)
    -- Reload two minutes later: same session, the open record closes as logout.
    H.eq(S.startSession(db, 1120), 1)
    H.isNil(db.open)
    H.eq(db.records[1].outcome, "logout")
    H.eq(db.records[1].endedAt, 1000, "closed at the last activity")
    -- Back the next day: a new session.
    H.eq(S.startSession(db, 1000 + 86400), 2)
  end)

  H.it("reset clears the log and keeps the session id", function()
    local db = fresh()
    top(db, step("a", "goto"), 1000)
    top(db, step("b", "goto"), 1100)
    S.reset(db)
    H.eq(#db.records, 0)
    H.isNil(db.open)
    H.eq(db.session, 1)
  end)
end)

H.describe("0.17.0 stats: summary math", function()
  local function rec(session, kind, outcome, minutes, xp, active)
    return { session = session, kind = kind, outcome = outcome, shownAt = 0, endedAt = minutes * 60, xpGained = xp, active = active }
  end

  H.it("empty log: no rates, nothing divided by zero", function()
    local s = S.summarize({})
    H.eq(s.n, 0)
    H.isNil(s.follow)
    H.isNil(s.skipRate)
    H.isNil(s.xpPerHour)
    local lines = S.lines(S.db({}))
    H.isTrue(#lines <= 8)
    H.eq(lines[2], "This session: no finished steps yet.")
  end)

  H.it("a single record", function()
    local s = S.summarize({ rec(1, "complete", "done", 6, 1200, 360) })
    H.eq(s.n, 1)
    H.eq(s.follow, 1)
    H.eq(s.skipRate, 0)
    H.eq(s.median.complete, 6)
    H.eq(s.xpPerHour, 12000)
  end)

  H.it("follow rate, skip rate, median per kind, XP/h", function()
    local list = {
      rec(1, "complete", "done", 4, 100, 60),
      rec(1, "complete", "done", 10, 100, 60),
      rec(1, "complete", "done", 6, 100, 60),
      rec(1, "accept", "done", 1, 0, 60),
      rec(1, "accept", "done", 3, 0, 60),
      rec(1, "complete", "other", 5, 100, 60),
      rec(1, "goto", "skipped", 2, nil, nil),
      rec(1, "goto", "replaced", 2, 0, 60),
      { session = 1, kind = "goto", outcome = "logout", shownAt = 0, endedAt = 60, xpGained = 9999 },
    }
    local s = S.summarize(list)
    H.eq(s.n, 8, "logout records are left out")
    H.eq(s.follow, 5 / 6)
    H.eq(s.skipRate, 1 / 8)
    H.eq(s.median.complete, 6, "odd count: middle value")
    H.eq(s.median.accept, 2, "even count: mean of the two middle values")
    H.isNil(s.median.goto, "only done steps have a median")
    H.eq(s.xpPerHour, 400 * 3600 / 420, "XP over active seconds of records with XP")
  end)

  H.it("this session and earlier sessions are split by session id", function()
    local db = S.db({})
    db.session = 3
    db.records = {
      rec(1, "complete", "done", 4, 0, 60),
      rec(2, "complete", "other", 4, 0, 60),
      rec(3, "complete", "done", 2, 0, 60),
      rec(3, "accept", "skipped", 1, 0, 60),
    }
    local lines = S.lines(db)
    H.isTrue(#lines <= 8, "at most 8 lines, got " .. #lines)
    H.eq(lines[2], "This session: 2 steps, follow 100% (1 of 1), skip 50%, 0 XP/h")
    H.eq(lines[3], "  median min per done step: complete 2.0")
    H.eq(lines[4], "Earlier sessions (2): 2 steps, follow 50% (1 of 2), skip 0%, 0 XP/h")
    -- Negative control: with every record in one session there is no split.
    db.session = 1
    for _, r in ipairs(db.records) do
      r.session = 1
    end
    H.eq(S.lines(db)[2], "This session: 4 steps, follow 67% (2 of 3), skip 25%, 0 XP/h")
  end)
end)
