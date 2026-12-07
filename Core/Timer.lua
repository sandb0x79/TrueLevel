--[[
  0.12.0 leveling timer: time per level, session XP, XP per hour and the
  estimated time to the next level.

  Pure logic. Nothing here calls the WoW API or touches a frame; the
  caller (Core/Events.lua) reads the clock, level, XP and AFK flag through
  Core/Compat.lua and hands them in as one input table:

    { now = GetTime seconds, epoch = time() seconds or nil,
      afk = true/false/nil, level = number or nil,
      xp = number or nil, max = number or nil }

  A missing or secret value arrives as nil and means "no signal": the
  clock may still run, but no XP is counted from that reading.

  Two clocks:
  - the level clock (saved per character in TrueLevelCharDB.timer) counts
    logged-in, non-AFK seconds on the current level, ding to ding;
  - the session clock (in memory) counts logged-in, non-AFK seconds since
    login or /tl timer reset, and feeds the XP rates.
  AFK time stops both clocks, so a break at the inn does not crater the
  rate. Time logged out is never counted: /played is not read (it is not
  verified on Forever), so a level that was started before TrueLevel saw
  it is marked partial.
]]

local ns = TrueLevel
local Timer = {}
ns.Timer = Timer

-- The XP/h rate looks at the last WINDOW active seconds, or the whole
-- session when it is shorter.
Timer.WINDOW = 30 * 60
-- No rate is shown until the session has this many active seconds, so
-- one early kill does not read as 400k XP/h.
Timer.MIN_RATE_SECONDS = 60
-- Fallback level cap when Compat cannot report the live one, and the loose
-- sanity bound on any level reading (a higher cap must never freeze us).
Timer.DEFAULT_MAX_LEVEL = 60
Timer.SANITY_MAX_LEVEL = 200
-- A nil AFK reading this many polls in a row clears a stuck AFK state.
Timer.AFK_NIL_RESET = 3
-- Hard cap on rate samples kept (the window prunes far earlier).
Timer.MAX_SAMPLES = 600

local function isNumber(v)
  return type(v) == "number" and v == v
end

local function validLevel(level)
  return isNumber(level) and level >= 1 and level <= Timer.SANITY_MAX_LEVEL and math.floor(level) == level
end

-- The saved per-character table, created on first use.
function Timer.db(charDB)
  charDB.timer = charDB.timer or {}
  local db = charDB.timer
  db.levels = db.levels or {}
  db.dings = db.dings or {}
  db.partial = db.partial or {}
  return db
end

-- A fresh in-memory session. Nothing is read until the first update.
function Timer.newSession()
  return {
    active = 0, -- non-AFK seconds this session
    gained = 0, -- XP gained this session
    samples = {}, -- { t = active, xp = gained } after each gain
    lastNow = nil,
    afk = false,
    xp = nil, -- last XP reading
    max = nil,
    xpLevel = nil, -- level the last XP reading belongs to
    nilAfk = 0, -- consecutive polls with no AFK reading
    cap = nil, -- live max level from Compat
    atMax = nil, -- Compat says the player is at the level cap
  }
end

-- /tl timer reset: clear session stats, keep the XP baseline and clock so
-- the next reading counts from here. Level history is untouched.
function Timer.resetSession(s)
  s.active = 0
  s.gained = 0
  s.samples = {}
end

-- Move both clocks forward to `now`. The interval since the last update
-- belongs to the AFK state seen at that update, then `afk` is recorded
-- for the next one. A nil afk (no API, secret) keeps the previous state.
function Timer.tick(s, db, now, afk)
  if not isNumber(now) then
    return
  end
  if s.lastNow then
    local delta = now - s.lastNow
    if delta > 0 and not s.afk then
      s.active = s.active + delta
      if db.current then
        db.current.seconds = (db.current.seconds or 0) + delta
      end
    end
  end
  s.lastNow = now
  if afk ~= nil then
    s.afk = afk and true or false
    s.nilAfk = 0
  else
    -- No reading: keep the last state, but not forever (a stuck AFK would
    -- freeze both clocks).
    s.nilAfk = (s.nilAfk or 0) + 1
    if s.nilAfk >= Timer.AFK_NIL_RESET then
      s.afk = false
    end
  end
end

-- Close the current level and start `level`. Idempotent: a ding to the
-- level already running (or lower) does nothing.
function Timer.ding(db, level, epoch, cap)
  if not validLevel(level) or level > (cap or Timer.DEFAULT_MAX_LEVEL) then
    return false
  end
  local cur = db.current
  if cur and level <= cur.level then
    return false
  end
  if cur and validLevel(cur.level) then
    db.levels[cur.level] = math.floor((cur.seconds or 0) + 0.5)
    if cur.partial then
      db.partial[cur.level] = true
    else
      db.partial[cur.level] = nil
    end
  end
  db.current = { level = level, seconds = 0 }
  db.partial[level] = nil
  if isNumber(epoch) then
    db.dings[level] = epoch
  end
  return true
end

-- First level reading of a session: continue the saved level clock when
-- the level matches, otherwise start a partial one (levels gained with
-- TrueLevel off, or a first install mid-level).
local function startLevel(db, level)
  local cur = db.current
  if cur and cur.level == level then
    return
  end
  db.current = { level = level, seconds = 0, partial = true }
end

-- XP gained between the last reading and this one, handling the ding
-- rollover. Returns the gain (0 or more) and updates the baseline, or nil
-- when the reading is stale and must be ignored.
local function xpGain(s, level, xp, max, hint)
  if s.xp == nil then
    s.xp, s.max, s.xpLevel = xp, max, level or s.xpLevel
    return 0
  end
  local lvl = level or s.xpLevel
  -- UnitLevel can lag a ding we already counted; never step back.
  if lvl < s.xpLevel then
    lvl = s.xpLevel
  end
  local gain
  -- A level rise is a genuine ding when the bar wrapped (xp fell), the bar
  -- size changed, or PLAYER_LEVEL_UP told us about that level. Otherwise a
  -- lagging level reading over old XP is stale: wait for the wrapped one.
  local hinted = isNumber(hint) and hint >= lvl
  if lvl > s.xpLevel and max == s.max and xp >= s.xp and not hinted then
    return nil
  elseif lvl > s.xpLevel or xp < s.xp or max ~= s.max then
    -- Ding: the rest of the old bar, then the new bar so far. A wrap seen
    -- before UnitLevel moved counts as one level up.
    gain = (s.max - s.xp) + xp
    if lvl == s.xpLevel then
      lvl = s.xpLevel + 1
    end
  else
    gain = xp - s.xp
  end
  s.xp, s.max, s.xpLevel = xp, max, lvl
  if gain < 0 then
    gain = 0
  end
  return gain
end

local function addSample(s, gain)
  if gain <= 0 then
    return
  end
  s.gained = s.gained + gain
  local samples = s.samples
  samples[#samples + 1] = { t = s.active, xp = s.gained }
  -- Keep one sample at or before the window start; drop older ones.
  local from = s.active - Timer.WINDOW
  while #samples > 1 and (samples[2].t < from or #samples > Timer.MAX_SAMPLES) do
    table.remove(samples, 1)
  end
end

-- One reading: advance the clocks, follow a ding, count XP. Returns the XP
-- counted from this reading (0 when there was no signal).
function Timer.update(s, db, input)
  input = input or {}
  local first = s.lastNow == nil
  Timer.tick(s, db, input.now, input.afk)
  if isNumber(input.maxLevel) and input.maxLevel >= 1 then
    s.cap = input.maxLevel
  end
  if input.atMax ~= nil then
    s.atMax = input.atMax and true or false
  end
  local level = validLevel(input.level) and input.level or nil
  if level then
    if first or not db.current then
      startLevel(db, level)
    elseif level > db.current.level then
      Timer.ding(db, level, input.epoch, s.cap)
    end
  end
  local xp, max = input.xp, input.max
  if not (isNumber(xp) and isNumber(max) and max > 0 and xp >= 0) then
    return 0
  end
  -- Without any level reading a rollover cannot be told apart; wait.
  if not level and not s.xpLevel then
    return 0
  end
  local gain = xpGain(s, level, xp, max, input.hint)
  if not gain then
    return 0
  end
  -- A wrap seen before UnitLevel moved is still a ding for the clock.
  if db.current and s.xpLevel > db.current.level then
    Timer.ding(db, s.xpLevel, input.epoch, s.cap)
  end
  addSample(s, gain)
  return gain
end

-- XP per hour over the rolling window (or the session when shorter), or
-- nil before MIN_RATE_SECONDS of active time.
function Timer.rate(s)
  local now = s.active
  if now < Timer.MIN_RATE_SECONDS then
    return nil
  end
  local from = now - Timer.WINDOW
  if from < 0 then
    from = 0
  end
  local base = 0
  for i = 1, #s.samples do
    if s.samples[i].t < from then
      base = s.samples[i].xp
    else
      break
    end
  end
  return (s.gained - base) / (now - from) * 3600
end

-- Session average XP per hour, or nil before MIN_RATE_SECONDS.
function Timer.sessionRate(s)
  if s.active < Timer.MIN_RATE_SECONDS then
    return nil
  end
  return s.gained / s.active * 3600
end

-- True at the level cap: Compat said so, else the level reached the cap.
function Timer.atMaxLevel(s, db)
  if s.atMax ~= nil then
    return s.atMax
  end
  local cur = db and db.current
  return cur ~= nil and cur.level >= (s.cap or Timer.DEFAULT_MAX_LEVEL)
end

-- Seconds to the next level at the window rate, or nil when unknown.
function Timer.eta(s, db)
  local r = Timer.rate(s)
  if not r or r <= 0 or not s.xp or not s.max or Timer.atMaxLevel(s, db) then
    return nil
  end
  -- The stored bar belongs to another level than the clock's: stale.
  local cur = db and db.current
  if cur and s.xpLevel ~= cur.level then
    return nil
  end
  local left = s.max - s.xp
  if left <= 0 then
    return nil
  end
  return left / r * 3600
end

-- "41m", "1h 05m", "0m".
function Timer.formatDuration(seconds)
  if not isNumber(seconds) or seconds < 0 then
    return "?"
  end
  local m = math.floor(seconds / 60)
  if m < 60 then
    return m .. "m"
  end
  return string.format("%dh %02dm", math.floor(m / 60), m % 60)
end

-- "950", "12.3k", "1.2M".
function Timer.formatXP(n)
  if not isNumber(n) then
    return "?"
  end
  if n >= 1000000 then
    return string.format("%.1fM", n / 1000000)
  elseif n >= 1000 then
    return string.format("%.1fk", n / 1000)
  end
  return tostring(math.floor(n + 0.5))
end

-- The window footer: "Lv 34: 41m  |  12.3k XP/h  |  next in 52m".
-- Parts without a value are left out; nil before the level is known.
function Timer.footerLine(s, db)
  local cur = db and db.current
  if not cur then
    return nil
  end
  if Timer.atMaxLevel(s, db) then
    return "Lv " .. cur.level .. ": max"
  end
  local parts = { "Lv " .. cur.level .. ": " .. Timer.formatDuration(cur.seconds or 0) }
  local r = Timer.rate(s)
  if r then
    parts[#parts + 1] = Timer.formatXP(r) .. " XP/h"
  end
  local eta = Timer.eta(s, db)
  if eta then
    parts[#parts + 1] = "next in " .. Timer.formatDuration(eta)
  end
  if s.afk then
    parts[#parts + 1] = "AFK (paused)"
  end
  return table.concat(parts, "  |  ")
end

-- /tl timer: the per-level table, then session stats. `afkKnown` says
-- whether the client can report AFK at all.
function Timer.report(s, db, afkKnown)
  local lines = { "Time per level (logged in, not AFK; * = partial):" }
  local any = false
  for level = 1, Timer.SANITY_MAX_LEVEL do
    local secs = db.levels[level]
    if secs then
      any = true
      lines[#lines + 1] = string.format("  %2d  %s%s", level, Timer.formatDuration(secs), db.partial[level] and " *" or "")
    end
  end
  local cur = db.current
  if cur then
    any = true
    lines[#lines + 1] = string.format("  %2d  %s%s (current)", cur.level, Timer.formatDuration(cur.seconds or 0), cur.partial and " *" or "")
  end
  if not any then
    lines[#lines + 1] = "  (no levels timed yet)"
  end
  local sr, wr, eta = Timer.sessionRate(s), Timer.rate(s), Timer.eta(s, db)
  lines[#lines + 1] = "Session: " .. Timer.formatDuration(s.active) .. " active, "
    .. Timer.formatXP(s.gained) .. " XP"
    .. (sr and (", " .. Timer.formatXP(sr) .. " XP/h") or "")
  lines[#lines + 1] = "Last " .. math.floor(Timer.WINDOW / 60) .. " min: "
    .. (wr and (Timer.formatXP(wr) .. " XP/h") or "not enough time yet")
    .. (eta and (", next level in " .. Timer.formatDuration(eta)) or "")
  lines[#lines + 1] = afkKnown and "AFK pauses the clock." or "AFK is not detected on this client; the clock does not pause."
  return lines
end
