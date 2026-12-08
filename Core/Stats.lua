--[[
  0.17.0 suggestion log: is the planner's top step what the player
  actually does? Pure logic, no UI types and no WoW API reads. The caller
  hands in the clock (time() seconds), the step and the leveling-timer
  session (Core/Timer.lua) so tests drive it with a fake clock.

  Saved per character in TrueLevelCharDB.stats and never sent anywhere
  (party sync does not read it):

    { session = n, lastAt = time(), open = record or nil,
      records = { record, ... } }  -- oldest first, at most Stats.CAP

  A record opens when the top suggested step changes and closes when it
  changes again:

    { id, quest, kind, map, level, session, shownAt, endedAt, outcome,
      xpGained, active }

  outcome, first match wins:
    "skipped"  /tl skip (or the Skip button) while it was top;
    "done"     its own quest progressed, was accepted or turned in while
               it was top, or on close the planner reads it as satisfied
               (accepted, objectives done, turned in, arrived, level ...);
    "other"    progress happened on a different quest (off-plan);
    "replaced" a re-plan swapped it with no progress;
    "logout"   the session ended while it was open (left out of the rates).

  xpGained and active (non-AFK seconds) are deltas of the timer session's
  gained / active counters, so no extra UnitXP read is made. Work happens
  only on a top-step change, a quest progress event and a skip.
  QUEST_WATCH_UPDATE only ever marks hit, never off: Classic may pass a
  quest-log index there, and a mismatch must not read as off-plan.
]]

local ns = TrueLevel
local Stats = {}
ns.Stats = Stats

Stats.CAP = 500
-- A reload or relog within this many seconds of the last logged activity
-- continues the session instead of starting a new one.
Stats.SESSION_GAP = 10 * 60

-- Engine.stepSatisfied reasons that mean the player did the step.
Stats.DONE_WHY = {
  accepted = true,
  bought = true,
  ["objectives-done"] = true,
  ["in-bags"] = true,
  ["turned-in"] = true,
  level = true,
  used = true,
  arrived = true,
  ["force-done"] = true,
}

-- The step table behind each saved open record, in memory only (it is
-- needed to ask the planner whether the step was satisfied on close).
local liveStep = setmetatable({}, { __mode = "k" })

local function isNumber(v)
  return type(v) == "number" and v == v
end

function Stats.db(charDB)
  charDB.stats = charDB.stats or {}
  local db = charDB.stats
  db.records = db.records or {}
  db.session = db.session or 0
  return db
end

-- The id that decides "the top step changed".
function Stats.stepId(step)
  if not step then
    return nil
  end
  return step.id or ((step.kind or "?") .. ":" .. tostring(step.quest))
end

function Stats.changed(db, step)
  return Stats.stepId(step) ~= (db.open and db.open.id)
end

local function push(db, r)
  local list = db.records
  list[#list + 1] = r
  while #list > Stats.CAP do
    table.remove(list, 1)
  end
end

-- Outcome of a record being closed. prevWhy is the planner's reason when
-- it reads the step as satisfied at close (nil when unknown).
function Stats.outcome(r, prevWhy)
  if r.skip then
    return "skipped"
  end
  if r.hit or (prevWhy and Stats.DONE_WHY[prevWhy]) then
    return "done"
  end
  if r.off then
    return "other"
  end
  return "replaced"
end

local function delta(now, before)
  if isNumber(now) and isNumber(before) and now >= before then
    return now - before
  end
  return nil
end

-- Close the open record (if any). timer is the Timer session or nil.
function Stats.close(db, now, timer, outcome)
  local r = db.open
  if not r then
    return nil
  end
  db.open = nil
  liveStep[db] = nil
  r.endedAt = now
  r.outcome = outcome
  r.xpGained = delta(timer and timer.gained, r.xp0)
  r.active = delta(timer and timer.active, r.act0)
  r.xp0, r.act0, r.hit, r.off, r.skip = nil, nil, nil, nil, nil
  push(db, r)
  db.lastAt = now
  return r
end

-- The top step is now `step` (nil when the guide is done). Closes the
-- open record and opens one for step. ctx = { map, level, prevWhy }.
-- Returns the closed record, or nil when nothing changed.
function Stats.setTop(db, step, ctx, now, timer)
  if not Stats.changed(db, step) then
    return nil
  end
  ctx = ctx or {}
  local closed = nil
  if db.open then
    closed = Stats.close(db, now, timer, Stats.outcome(db.open, ctx.prevWhy))
  end
  if step then
    db.open = {
      id = Stats.stepId(step),
      quest = step.quest,
      kind = step.kind,
      map = ctx.map,
      level = ctx.level,
      session = db.session,
      shownAt = now,
      xp0 = timer and timer.gained,
      act0 = timer and timer.active,
    }
    liveStep[db] = step
  end
  db.lastAt = now
  return closed
end

-- App:apply's hook: on a top-step change, ask the planner whether the
-- outgoing step was satisfied, then move the log on.
function Stats.observe(db, result, world, progress, guide, timer, now)
  local step = result and not result.done and result.current or nil
  if not Stats.changed(db, step) then
    return nil
  end
  local prevWhy = nil
  local prev = liveStep[db]
  local E = ns.Engine
  if prev and world and progress and E and E.stepSatisfied then
    local ok, sat, why = pcall(E.stepSatisfied, prev, world, progress, guide)
    if ok and sat then
      prevWhy = why
    end
  end
  local where = step and step.where
  local ctx = {
    map = (where and where.mapID) or (world and world.mapID),
    level = world and world.level,
    prevWhy = prevWhy,
  }
  return Stats.setTop(db, step, ctx, now, timer)
end

-- A quest progress signal (accept, turn-in, objective update). hitOnly
-- (QUEST_WATCH_UPDATE: its argument may be a quest-log index on Classic)
-- can set hit on a match but never off.
function Stats.onProgress(db, questId, now, hitOnly)
  local r = db.open
  if not r or not isNumber(questId) then
    return
  end
  if r.quest and r.quest == questId then
    r.hit = true
  elseif not hitOnly then
    r.off = true
  end
  db.lastAt = now
end

function Stats.onSkip(db, now)
  if db.open then
    db.open.skip = true
    db.lastAt = now
  end
end

-- Login or reload. A gap of at most SESSION_GAP since the last activity
-- keeps the session id; either way a record left open is closed as
-- "logout" (the timer session it was measured against is gone).
function Stats.startSession(db, now)
  if db.open then
    Stats.close(db, db.lastAt or db.open.shownAt, nil, "logout")
  end
  local last = db.lastAt
  if db.session == 0 or not isNumber(now) or not isNumber(last) or now - last > Stats.SESSION_GAP then
    db.session = db.session + 1
  end
  db.lastAt = now
  return db.session
end

-- /tl stats reset: clear the log, keep the session id.
function Stats.reset(db)
  db.records = {}
  db.open = nil
  liveStep[db] = nil
end

function Stats.median(list)
  local n = #list
  if n == 0 then
    return nil
  end
  local s = {}
  for i = 1, n do
    s[i] = list[i]
  end
  table.sort(s)
  if n % 2 == 1 then
    return s[(n + 1) / 2]
  end
  return (s[n / 2] + s[n / 2 + 1]) / 2
end

local COUNTED = { done = true, other = true, skipped = true, replaced = true }

-- Summary of the records `keep` accepts (all when nil):
-- { n, done, other, skipped, replaced, follow, skipRate,
--   median = { [kind] = minutes }, xpPerHour, sessions }
-- follow, skipRate and xpPerHour are nil when there is nothing to divide.
function Stats.summarize(records, keep)
  local s = { n = 0, done = 0, other = 0, skipped = 0, replaced = 0, median = {}, sessions = 0 }
  local minutes, xp, secs, seen = {}, 0, 0, {}
  for i = 1, #(records or {}) do
    local r = records[i]
    if COUNTED[r.outcome] and (not keep or keep(r)) then
      s.n = s.n + 1
      s[r.outcome] = s[r.outcome] + 1
      if r.session and not seen[r.session] then
        seen[r.session] = true
        s.sessions = s.sessions + 1
      end
      local wall = delta(r.endedAt, r.shownAt)
      if r.outcome == "done" and wall then
        local kind = r.kind or "?"
        minutes[kind] = minutes[kind] or {}
        local m = minutes[kind]
        m[#m + 1] = wall / 60
      end
      if isNumber(r.xpGained) then
        xp = xp + r.xpGained
        secs = secs + (r.active or wall or 0)
      end
    end
  end
  for kind, list in pairs(minutes) do
    s.median[kind] = Stats.median(list)
  end
  if s.done + s.other > 0 then
    s.follow = s.done / (s.done + s.other)
  end
  if s.n > 0 then
    s.skipRate = s.skipped / s.n
  end
  if secs > 0 then
    s.xpPerHour = xp * 3600 / secs
  end
  return s
end

local function pct(x)
  return string.format("%d%%", math.floor(x * 100 + 0.5))
end

local function xpText(v)
  if ns.Timer and ns.Timer.formatXP then
    return ns.Timer.formatXP(v)
  end
  return tostring(math.floor(v + 0.5))
end

-- One summary as at most two lines.
local function block(label, s)
  if s.n == 0 then
    return { label .. ": no finished steps yet." }
  end
  local parts = { string.format("%s: %d steps", label, s.n) }
  if s.follow then
    parts[#parts + 1] = string.format("follow %s (%d of %d)", pct(s.follow), s.done, s.done + s.other)
  end
  parts[#parts + 1] = "skip " .. pct(s.skipRate)
  if s.xpPerHour then
    parts[#parts + 1] = xpText(s.xpPerHour) .. " XP/h"
  end
  local lines = { table.concat(parts, ", ") }
  local kinds = {}
  for kind in pairs(s.median) do
    kinds[#kinds + 1] = kind
  end
  table.sort(kinds)
  if #kinds > 0 then
    local m = {}
    for i = 1, #kinds do
      m[i] = string.format("%s %.1f", kinds[i], s.median[kinds[i]])
    end
    lines[2] = "  median min per done step: " .. table.concat(m, ", ")
  end
  return lines
end

-- /tl stats: at most five lines.
function Stats.lines(db)
  local cur = db.session
  local now = Stats.summarize(db.records, function(r)
    return r.session == cur
  end)
  local before = Stats.summarize(db.records, function(r)
    return r.session ~= cur
  end)
  local out = { string.format("Suggestion log: %d of %d records, session %d (follow = done / (done + other)).", #db.records, Stats.CAP, cur) }
  local a = block("This session", now)
  local b = block(string.format("Earlier sessions (%d)", before.sessions), before)
  for i = 1, #a do
    out[#out + 1] = a[i]
  end
  for i = 1, #b do
    out[#out + 1] = b[i]
  end
  return out
end
