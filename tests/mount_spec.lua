-- 0.17.5 mount savings (Core/Mount.lua): target cost, gold rate, the
-- projection to level 40 and when the window line shows.
local H = arg.harness
local ns = TrueLevel
local M = ns.Mount

local G = 10000 -- copper per gold

-- Swap globals for one test and always restore them; NIL removes one.
local NIL = {}
local function with(overrides, fn)
  local saved = {}
  for k, v in pairs(overrides) do
    saved[k] = { v = _G[k] }
    _G[k] = (v ~= NIL) and v or nil
  end
  local ok, err = pcall(fn)
  for k, sv in pairs(saved) do
    _G[k] = sv.v
  end
  if not ok then
    error(err, 0)
  end
end

-- Level 35 at the start of a 60000 XP bar, 60000 XP/h: about 5.75 h to 40.
local function input(goldNow, goldPerHour, level, db)
  db = db or M.db({})
  db.earned = goldPerHour * G
  db.seconds = 3600
  return {
    level = level or 35,
    money = goldNow * G,
    db = db,
    session = M.newSession(),
    xp = 0,
    max = 60000,
    xpRate = 60000,
  }
end

H.describe("0.17.5 mount: target cost", function()
  H.it("sums the estimate when nothing was seen", function()
    local t, m, total, tl, ml = M.costs(M.db({}))
    H.eq(t, M.ESTIMATE.training)
    H.eq(m, M.ESTIMATE.mount)
    H.eq(total, M.ESTIMATE.training + M.ESTIMATE.mount)
    H.isFalse(tl)
    H.isFalse(ml)
  end)

  H.it("a riding price from the trainer window wins over the estimate", function()
    local db = M.db({})
    H.isTrue(M.learnTrainer(db, {
      { name = "Fireball", rank = "Rank 6", level = 36, cost = 9000, state = "available" },
      { name = "Apprentice Riding", level = 40, cost = 90 * G, state = "unavailable" },
    }, "Ultham Ironhorn"))
    local t, m, total, tl = M.costs(db)
    H.eq(t, 90 * G)
    H.eq(m, M.ESTIMATE.mount)
    H.eq(total, 90 * G + M.ESTIMATE.mount)
    H.isTrue(tl)
    H.eq(db.training.npc, "Ultham Ironhorn")
    H.isNil(db.learned)
  end)

  H.it("the cheapest usable mount from a vendor wins; unusable ones are skipped", function()
    local db = M.db({})
    H.isTrue(M.learnMerchant(db, {
      { itemID = 1, price = 5 * G, usable = false },
      { itemID = 2, price = 9 * G, usable = true },
      { itemID = 3, price = 12 * G, usable = true },
    }))
    local _, m, _, _, ml = M.costs(db)
    H.eq(m, 9 * G)
    H.isTrue(ml)
  end)

  H.it("a vendor that does not say who can use a mount gives its cheapest", function()
    local db = M.db({})
    M.learnMerchant(db, { { price = 11 * G }, { price = 8 * G } })
    H.eq(db.mount.cost, 8 * G)
  end)

  H.it("a second, dearer vendor does not raise the saved price", function()
    local db = M.db({})
    M.learnMerchant(db, { { price = 8 * G, usable = true } }, "A")
    M.learnMerchant(db, { { price = 12 * G, usable = true } }, "B")
    H.eq(db.mount.cost, 8 * G)
    M.learnMerchant(db, { { price = 5 * G, usable = true } }, "B")
    H.eq(db.mount.cost, 5 * G)
  end)

  H.it("the same vendor can raise its own price", function()
    local db = M.db({})
    M.learnMerchant(db, { { price = 8 * G, usable = true } }, "A")
    M.learnMerchant(db, { { price = 12 * G, usable = true } }, "A")
    H.eq(db.mount.cost, 12 * G)
  end)

  H.it("unusable-only mounts count before riding, not after", function()
    local db = M.db({})
    H.isTrue(M.learnMerchant(db, { { price = 9 * G, usable = false } }, "A"))
    local db2 = M.db({})
    db2.learned = true
    H.isFalse(M.learnMerchant(db2, { { price = 9 * G, usable = false } }, "A"))
  end)

  H.it("riding listed as used marks it learned", function()
    local db = M.db({})
    M.learnTrainer(db, { { name = "Apprentice Riding", level = 40, cost = 90 * G, state = "used" } })
    H.isTrue(db.learned)
  end)
end)

H.describe("0.17.5 mount: gold rate", function()
  H.it("counts income, ignores spending", function()
    local s, db = M.newSession(), M.db({})
    H.eq(M.noteMoney(s, db, 23 * G), 0, "first reading is the baseline")
    H.eq(M.noteMoney(s, db, 33 * G), 10 * G)
    H.eq(M.noteMoney(s, db, 28 * G), 0, "spending is not income")
    H.eq(M.noteMoney(s, db, 31 * G), 3 * G)
    H.eq(s.earned, 13 * G)
    H.eq(db.earned, 13 * G)
  end)

  H.it("gold per hour over the timer's active seconds, all sessions and this one", function()
    local cdb = {}
    local s, db = M.newSession(), M.db(cdb)
    M.tick(s, db, 0)
    M.noteMoney(s, db, 0)
    M.tick(s, db, 300)
    H.isNil((M.rates(s, db)), "no rate before MIN_RATE_SECONDS")
    M.noteMoney(s, db, 13 * G)
    M.tick(s, db, 3600)
    local all, now = M.rates(s, db)
    H.isTrue(math.abs(all - 13 * G) < 0.001, tostring(all))
    H.isTrue(math.abs(now - 13 * G) < 0.001, tostring(now))
    -- Next session: the saved sums carry on, the session starts at zero.
    local s2 = M.newSession()
    M.tick(s2, db, 0)
    M.noteMoney(s2, db, 13 * G)
    M.tick(s2, db, 3600)
    M.noteMoney(s2, db, 20 * G)
    all, now = M.rates(s2, M.db(cdb))
    H.isTrue(math.abs(all - 20 * G / 2) < 0.001, "20g over 2 h: " .. tostring(all))
    H.isTrue(math.abs(now - 7 * G) < 0.001, tostring(now))
  end)

  H.it("a timer reset only re-bases the clock", function()
    local s, db = M.newSession(), M.db({})
    M.tick(s, db, 1000)
    M.tick(s, db, 1600)
    M.tick(s, db, 0)
    M.tick(s, db, 60)
    H.eq(db.seconds, 660)
  end)
end)

H.describe("0.17.5 mount: projection and wording", function()
  H.it("time to 40 grows each later bar", function()
    local secs = M.secondsTo(40, 35, 0, 60000, 60000)
    local bars = 1 + 1.07 + 1.07 ^ 2 + 1.07 ^ 3 + 1.07 ^ 4
    H.isTrue(math.abs(secs - bars * 3600) < 0.01, tostring(secs))
    H.eq(M.secondsTo(40, 40, 0, 1, 1), 0)
    H.isNil(M.secondsTo(40, 35, 0, 60000, nil), "no XP/h, no projection")
  end)

  H.it("on track", function()
    local st = M.state(input(23, 20))
    H.isTrue(st.show)
    H.isTrue(st.onTrack)
    H.eq(M.line(st), "Mount: 23g / 120g, on track for 40")
  end)

  H.it("short, rounded up to whole gold", function()
    local st = M.state(input(23, 10))
    H.isFalse(st.onTrack)
    -- 23g + 10g/h * 5.75 h = 80.5g, 39.5g short of 120g.
    H.eq(M.line(st), "Mount: 23g / 120g, about 40g short at 40")
  end)

  H.it("no rate yet: gold and target only", function()
    local inp = input(23, 0)
    inp.db.seconds = 0
    H.eq(M.line(M.state(inp)), "Mount: 23g / 120g")
  end)

  H.it("at 40 or later: gold to go; enough saved at any level", function()
    H.eq(M.line(M.state(input(23, 10, 41))), "Mount: 23g / 120g, 97g to go")
    H.eq(M.line(M.state(input(125, 10, 36))), "Mount: 125g / 120g, enough saved")
  end)

  H.it("a learned price changes the target in the line", function()
    local db = M.db({})
    M.learnTrainer(db, { { name = "Apprentice Riding", cost = 80 * G, state = "unavailable" } })
    M.learnMerchant(db, { { price = 10 * G, usable = true } })
    H.eq(M.line(M.state(input(23, 20, 35, db))), "Mount: 23g / 90g, on track for 40")
  end)
end)

H.describe("0.17.5 mount: when the line shows", function()
  H.it("hidden below level 30, shown from 30", function()
    H.isNil(M.line(M.state(input(23, 10, 29))))
    H.notNil(M.line(M.state(input(23, 10, 30))))
  end)

  H.it("hidden once riding is learned or the client says riding is known", function()
    local db = M.db({})
    db.learned = true
    H.isNil(M.line(M.state(input(23, 10, 41, db))))
    local inp = input(23, 10, 41)
    inp.ridingKnown = true
    H.isNil(M.line(M.state(inp)))
  end)

  H.it("hidden when the setting is off", function()
    local inp = input(23, 10, 35)
    inp.enabled = false
    H.isNil(M.line(M.state(inp)))
  end)

  H.it("rides in the reminder lines of a result", function()
    local st = M.state(input(23, 20))
    H.eq(ns.Display.reminderLines({ mount = st }), "Mount: 23g / 120g, on track for 40")
    H.isNil(ns.Display.reminderLines({ mount = M.state(input(23, 20, 25)) }))
  end)

  H.it("/tl mount report lists training, mount, discount, gold now, gold/h, gold at 40", function()
    local text = table.concat(M.report(M.state(input(23, 20))), "\n")
    for _, want in ipairs({ "Training: 100g", "Mount: 20g", "Discount:", "Gold now: 23g", "Gold/h: 20g/h", "Projected gold at 40:" }) do
      H.isTrue(text:find(want, 1, true) ~= nil, "missing " .. want .. " in\n" .. text)
    end
  end)
end)

H.describe("0.17.5 mount: Compat reads", function()
  H.it("merchantMounts keeps only mount items, with price and usability", function()
    local items = { [1] = 101, [2] = 102, [3] = 103 }
    local class = { [101] = { 15, 5 }, [102] = { 0, 5 }, [103] = { 15, 5 } }
    local rows = { [1] = { 10 * G, true }, [2] = { 1, true }, [3] = { 12 * G, false } }
    with({
      C_Item = NIL,
      C_MerchantFrame = NIL,
      GetMerchantNumItems = function() return 3 end,
      GetMerchantItemID = function(i) return items[i] end,
      GetItemInfoInstant = function(id) return id, "", "", "", 0, class[id][1], class[id][2] end,
      GetMerchantItemInfo = function(i) return "x", 0, rows[i][1], 1, -1, true, rows[i][2] end,
    }, function()
      local list = ns.Compat.merchantMounts()
      H.eq(#list, 2)
      H.eq(list[1].itemID, 101)
      H.eq(list[1].price, 10 * G)
      H.isTrue(list[1].usable)
      H.eq(list[2].itemID, 103)
      H.isFalse(list[2].usable)
    end)
  end)

  H.it("ridingKnown: spell, then skill line, else false; nil without any API", function()
    with({ IsPlayerSpell = function(id) return id == 33388 end, GetNumSkillLines = NIL, GetSkillLineInfo = NIL, IsSpellKnown = NIL }, function()
      H.isTrue(ns.Compat.ridingKnown())
    end)
    with({
      IsPlayerSpell = function() return false end,
      IsSpellKnown = NIL,
      GetNumSkillLines = function() return 2 end,
      GetSkillLineInfo = function(i) return i == 1 and "Swords" or "Horse Riding" end,
    }, function()
      H.isTrue(ns.Compat.ridingKnown())
    end)
    with({ IsPlayerSpell = function() return false end, IsSpellKnown = NIL, GetNumSkillLines = NIL, GetSkillLineInfo = NIL }, function()
      H.isFalse(ns.Compat.ridingKnown())
    end)
    with({ IsPlayerSpell = NIL, IsSpellKnown = NIL, GetNumSkillLines = NIL, GetSkillLineInfo = NIL }, function()
      H.isNil(ns.Compat.ridingKnown())
    end)
  end)
end)

H.describe("0.17.5 mount: refresh reads the client sparingly", function()
  H.it("counts income across refreshes and asks about riding once per session", function()
    local savedChar, savedSession, savedTimer = ns.charDB, ns.mountSession, ns.timerSession
    local money, ridingCalls = 23 * G, 0
    local realRiding = ns.Compat.ridingKnown
    ns.charDB, ns.mountSession, ns.timerSession = {}, nil, nil
    ns.Compat.ridingKnown = function()
      ridingCalls = ridingCalls + 1
      return false
    end
    local ok, err = pcall(with, {
      GetMoney = function() return money end,
      UnitLevel = function() return 35 end,
    }, function()
      M.refresh()
      money = 30 * G
      M.refresh()
      money = 25 * G
      local st = M.refresh()
      H.eq(ns.charDB.mount.earned, 7 * G, "spending 5g is not income")
      H.eq(st.have, 25 * G)
      H.eq(ridingCalls, 1, "riding asked once per session")
      M.onTrainer({})
      M.refresh()
      H.eq(ridingCalls, 2, "and again after a trainer window")
    end)
    ns.Compat.ridingKnown = realRiding
    ns.charDB, ns.mountSession, ns.timerSession = savedChar, savedSession, savedTimer
    if not ok then
      error(err, 0)
    end
  end)
end)
