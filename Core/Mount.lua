--[[
  0.17.5 mount savings: how much gold the level 40 mount costs, how fast
  this character earns gold, and whether it will have enough at 40.

  Pure logic, like Core/Timer.lua. Nothing here calls the WoW API; the
  glue at the bottom (Mount.refresh, Mount.onMoney, Mount.onTrainer,
  Mount.onMerchant) reads the client through Core/Compat.lua once per
  re-plan, per PLAYER_MONEY, or when a trainer / merchant window opens.
  Never per frame.

  Target cost = riding training + the cheapest mount. Until the player
  opens the riding trainer or a mount vendor, the estimate below is used.
  A price seen in that window is saved per character and wins. Window
  prices already include any reputation discount the client applies; no
  discount is ever guessed on top of the estimate.

  Gold rate: every PLAYER_MONEY rise is income, every fall is spending and
  is ignored. Time is the leveling timer's non-AFK session clock
  (ns.timerSession.active), so AFK does not dilute the rate. Earned gold
  and seconds are also summed per character across sessions.

  Projection: XP/h and the current XP bar from the leveling timer give the
  time to level 40; gold now + gold/h times that time is the gold at 40.
]]

local ns = TrueLevel
local Mount = {}
ns.Mount = Mount

Mount.LEVEL = 40 -- riding is trained at 40 (Trainer.RIDING_LEVEL)
Mount.SHOW_FROM = 30 -- the window line starts at this level
-- Classic era estimate, in copper, used only until a real price is seen.
-- WoW: Forever guides (beta data, checked 2026-12-08) agree on 100g for
-- Apprentice Riding at 40; they disagree on the mount: method.gg and
-- conquestcapped.com say the first mount comes with the training,
-- warcrafttavern.com/forever/guides/riding lists 20g for the mount. The
-- higher figure is used so an estimate never leaves you short at 40.
Mount.ESTIMATE = {
  training = 100 * 10000,
  mount = 20 * 10000,
}
-- No gold/h is shown before this many active seconds (one early loot sale
-- must not read as 300g/h).
Mount.MIN_RATE_SECONDS = 10 * 60
-- Each XP bar in the 30s is about 7% longer than the one before it
-- (classic XP table), so the levels after the current one take longer.
Mount.BAR_GROWTH = 1.07

local function isNumber(v)
  return type(v) == "number" and v == v
end

-- The saved per-character table, created on first use:
--   training / mount = { cost = copper, from = "trainer"|"vendor", npc }
--   learned = true once riding is known, earned / seconds = gold rate sums.
function Mount.db(charDB)
  charDB.mount = charDB.mount or {}
  local db = charDB.mount
  db.earned = db.earned or 0
  db.seconds = db.seconds or 0
  return db
end

-- A fresh in-memory session (not saved).
function Mount.newSession()
  return { earned = 0, seconds = 0, money = nil, active = nil }
end

-- Training and mount cost in copper, learned price first, then the
-- estimate. Returns training, mount, total, trainingLearned, mountLearned.
function Mount.costs(db)
  local t = db and db.training and db.training.cost
  local m = db and db.mount and db.mount.cost
  local tl, ml = isNumber(t), isNumber(m)
  t = tl and t or Mount.ESTIMATE.training
  m = ml and m or Mount.ESTIMATE.mount
  return t, m, t + m, tl, ml
end

-- Riding services in a trainer window list (Trainer.capture shape:
-- { name, cost, level, state }). Saves the cheapest riding cost, and marks
-- riding learned when the trainer lists it as used. Returns true when
-- a riding service was found.
function Mount.learnTrainer(db, services, npc)
  if type(services) ~= "table" then
    return false
  end
  local best
  for i = 1, #services do
    local s = services[i]
    local name = type(s.name) == "string" and string.lower(s.name) or ""
    if name:find("riding", 1, true) then
      if s.state == "used" then
        db.learned = true
      elseif isNumber(s.cost) and s.cost > 0 and (not best or s.cost < best) then
        best = s.cost
      end
    end
  end
  if best then
    db.training = { cost = best, from = "trainer", npc = npc }
  end
  return best ~= nil or db.learned == true
end

-- Mount items in a merchant window ({ price, usable } rows). Saves the
-- cheapest one this character can use (the cheapest of all when riding is
-- not learned yet), keeping the lowest price seen across vendors. Returns true when one was saved.
function Mount.learnMerchant(db, mounts, npc)
  if type(mounts) ~= "table" then
    return false
  end
  local best, cheapest
  for i = 1, #mounts do
    local p = mounts[i].price
    if isNumber(p) and p > 0 then
      if mounts[i].usable ~= false and (not best or p < best) then
        best = p
      end
      if not cheapest or p < cheapest then
        cheapest = p
      end
    end
  end
  -- The client marks every mount red before riding is learned, so only
  -- then does the cheapest row count when none is flagged usable.
  if not best and not db.learned then
    best = cheapest
  end
  if best then
    -- Keep the minimum across vendors; one vendor may refresh its own price.
    local saved = db.mount
    if not (type(saved) == "table" and isNumber(saved.cost))
      or best < saved.cost
      or (npc ~= nil and saved.npc == npc) then
      db.mount = { cost = best, from = "vendor", npc = npc }
    end
  end
  return best ~= nil
end

-- Move the gold clock to the timer's `active` seconds. A smaller reading
-- (the timer session was reset) only re-bases.
function Mount.tick(s, db, active)
  if not isNumber(active) then
    return
  end
  if s.active and active > s.active then
    local d = active - s.active
    s.seconds = s.seconds + d
    db.seconds = db.seconds + d
  end
  s.active = active
end

-- One money reading in copper. A rise is income; a fall (spending) only
-- moves the baseline. Returns the copper counted as income.
function Mount.noteMoney(s, db, money)
  if not isNumber(money) then
    return 0
  end
  local gain = 0
  if s.money and money > s.money then
    gain = money - s.money
    s.earned = s.earned + gain
    db.earned = db.earned + gain
  end
  s.money = money
  return gain
end

-- Gold income per hour in copper: all sessions (the saved sums, which
-- include this one) and this session. Each is nil before MIN_RATE_SECONDS.
function Mount.rates(s, db)
  local all, now
  if db and db.seconds >= Mount.MIN_RATE_SECONDS then
    all = db.earned / db.seconds * 3600
  end
  if s and s.seconds >= Mount.MIN_RATE_SECONDS then
    now = s.earned / s.seconds * 3600
  end
  return all, now
end

-- Seconds of play to reach `target` level from `level` with `xp` of a
-- `max` bar at `xpRate` XP/h, or nil when unknown. Later bars grow by
-- BAR_GROWTH each.
function Mount.secondsTo(target, level, xp, max, xpRate)
  if not (isNumber(level) and isNumber(target)) then
    return nil
  end
  if level >= target then
    return 0
  end
  if not (isNumber(xp) and isNumber(max) and max > 0 and isNumber(xpRate) and xpRate > 0) then
    return nil
  end
  local need = math.max(max - xp, 0)
  local bar = max
  for _ = level + 1, target - 1 do
    bar = bar * Mount.BAR_GROWTH
    need = need + bar
  end
  return need / xpRate * 3600
end

-- The whole picture from plain inputs:
--   { level, money, db, session, xp, max, xpRate, ridingKnown, enabled }
-- Returns { show, have, training, mount, target, trainingLearned,
-- mountLearned, rate, sessionRate, seconds, projected, short, onTrack }.
function Mount.state(input)
  local db = input.db or {}
  local training, mount, target, tl, ml = Mount.costs(db)
  local out = {
    level = input.level,
    have = isNumber(input.money) and input.money or nil,
    training = training,
    mount = mount,
    target = target,
    trainingLearned = tl,
    mountLearned = ml,
    learned = (db.learned or input.ridingKnown) and true or false,
  }
  out.rate, out.sessionRate = Mount.rates(input.session, db)
  out.show = input.enabled ~= false and not out.learned and isNumber(input.level)
    and input.level >= Mount.SHOW_FROM and out.have ~= nil
  if out.have and isNumber(input.level) and input.level < Mount.LEVEL then
    out.seconds = Mount.secondsTo(Mount.LEVEL, input.level, input.xp, input.max, input.xpRate)
    local rate = out.rate or out.sessionRate
    if out.seconds and rate then
      out.projected = out.have + rate * out.seconds / 3600
      out.short = math.max(target - out.projected, 0)
      out.onTrack = out.short <= 0
    end
  end
  return out
end

-- Whole gold, rounded down ("23g"); `up` rounds up ("18g short").
function Mount.gold(copper, up)
  copper = isNumber(copper) and copper or 0
  local g = copper / 10000
  g = up and math.ceil(g - 1e-9) or math.floor(g)
  return g .. "g"
end

-- The window line, or nil when hidden:
--   "Mount: 23g / 120g, on track for 40"
--   "Mount: 23g / 120g, about 18g short at 40"
--   "Mount: 23g / 120g, 97g to go"   (at 40 or later)
--   "Mount: 130g / 120g, enough saved"
--   "Mount: 23g / 120g"               (no rate yet)
function Mount.line(st)
  if not st or not st.show then
    return nil
  end
  local head = "Mount: " .. Mount.gold(st.have) .. " / " .. Mount.gold(st.target, true)
  if st.have >= st.target then
    return head .. ", enough saved"
  end
  if st.level >= Mount.LEVEL then
    return head .. ", " .. Mount.gold(st.target - st.have, true) .. " to go"
  end
  if st.onTrack then
    return head .. ", on track for " .. Mount.LEVEL
  end
  if st.short then
    return head .. ", about " .. Mount.gold(st.short, true) .. " short at " .. Mount.LEVEL
  end
  return head
end

local function priceLine(label, cost, learned, rec)
  local src = "estimate"
  if learned then
    src = "seen at " .. (rec and rec.npc or (rec and rec.from == "vendor" and "the vendor" or "the trainer"))
  end
  return string.format("  %s: %s (%s)", label, Mount.gold(cost, true), src)
end

-- /tl mount: the breakdown, one line each.
function Mount.report(st, db)
  db = db or {}
  local lines = { "Mount savings (riding at " .. Mount.LEVEL .. "):" }
  if st.learned then
    lines[#lines + 1] = "  Riding is learned. Nothing to save for."
    return lines
  end
  lines[#lines + 1] = priceLine("Training", st.training, st.trainingLearned, db.training)
  lines[#lines + 1] = priceLine("Mount", st.mount, st.mountLearned, db.mount)
  lines[#lines + 1] = "  Discount: none guessed (a price seen in the trainer or vendor window already includes yours)"
  lines[#lines + 1] = "  Total: " .. Mount.gold(st.target, true)
  lines[#lines + 1] = "  Gold now: " .. (st.have and Mount.gold(st.have) or "unknown")
  local function perHour(r)
    return r and (Mount.gold(r) .. "/h") or "not enough play yet"
  end
  lines[#lines + 1] = "  Gold/h: " .. perHour(st.rate) .. " overall, " .. perHour(st.sessionRate) .. " this session"
  if st.level and st.level >= Mount.LEVEL then
    lines[#lines + 1] = "  You are level " .. st.level .. ": train at the riding trainer"
  elseif st.projected then
    lines[#lines + 1] = string.format("  Projected gold at %d: %s (in about %s of play)", Mount.LEVEL,
      Mount.gold(st.projected), ns.Timer and ns.Timer.formatDuration(st.seconds) or "?")
  else
    lines[#lines + 1] = "  Projected gold at " .. Mount.LEVEL .. ": needs XP/h and gold/h from more play"
  end
  if not st.trainingLearned or not st.mountLearned then
    lines[#lines + 1] = "  Open the riding trainer or a mount vendor to replace the estimate with the real price."
  end
  return lines
end

--[[ Glue: reads the client through Compat. Called on re-plan, money and
     trainer / merchant windows only. ]]

function Mount.enabled()
  return not (ns.Settings and ns.Settings.get and ns.Settings.get("showMount") == false)
end

local function charDB()
  return ns.charDB or TrueLevelCharDB
end

function Mount.session()
  ns.mountSession = ns.mountSession or Mount.newSession()
  return ns.mountSession
end

-- Read level, money and the timer; returns the state (also kept in
-- Mount.current). Riding is only learned at a trainer, so the client is
-- asked once per session and again after a trainer window, while the
-- line could show.
function Mount.refresh()
  local C, T = ns.Compat, ns.Timer
  local cdb = charDB()
  if not C or not cdb then
    return nil
  end
  local db, s = Mount.db(cdb), Mount.session()
  local ts = ns.timerSession
  if ts then
    Mount.tick(s, db, ts.active)
  end
  local money = C.money and C.money()
  Mount.noteMoney(s, db, money)
  local level = C.playerLevelOrNil and C.playerLevelOrNil()
  local known
  if not db.learned and not s.ridingChecked and level and level >= Mount.SHOW_FROM and C.ridingKnown then
    s.ridingChecked = true
    known = C.ridingKnown()
    if known then
      db.learned = true
    end
  end
  Mount.current = Mount.state({
    level = level,
    money = money,
    db = db,
    session = s,
    xp = ts and ts.xp,
    max = ts and ts.max,
    xpRate = ts and T and T.rate(ts),
    ridingKnown = known,
    enabled = Mount.enabled(),
  })
  return Mount.current
end

-- PLAYER_MONEY: count the change and refresh the window line.
function Mount.onMoney()
  local st = Mount.refresh()
  if ns.lastResult then
    ns.lastResult.mount = st
  end
  if ns.UI and ns.UI.syncReminders then
    ns.UI:syncReminders()
  end
end

-- TRAINER_SHOW: `services` from Trainer.capture or Compat.trainerServices.
function Mount.onTrainer(services)
  local cdb = charDB()
  if not cdb then
    return
  end
  local C = ns.Compat
  local npc = C and C.unitName and C.safeString(C.unitName("npc")) or nil
  Mount.learnTrainer(Mount.db(cdb), services, npc)
  -- Riding may have just been trained: ask the client again next refresh.
  Mount.session().ridingChecked = nil
end

-- MERCHANT_SHOW: learn the cheapest mount this vendor sells, if any. Only
-- scanned from SHOW_FROM until riding is learned, so other merchant
-- visits cost nothing extra.
function Mount.onMerchant()
  local cdb, C = charDB(), ns.Compat
  if not cdb or not C or not C.merchantMounts then
    return
  end
  local db = Mount.db(cdb)
  local level = C.playerLevelOrNil and C.playerLevelOrNil()
  if db.learned or not level or level < Mount.SHOW_FROM then
    return
  end
  local mounts = C.merchantMounts()
  if mounts and #mounts > 0 then
    local npc = C.unitName and C.safeString(C.unitName("npc")) or nil
    Mount.learnMerchant(db, mounts, npc)
  end
end
