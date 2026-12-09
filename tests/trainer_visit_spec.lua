-- 0.17.29: a class trainer visit clears the "New spells at your class
-- trainer" line (Gregg, level 36 rogue, Stormwind: the line stayed after
-- training and his SavedVariables had no trainer record at all).
--
-- Forever API shape, from QuestieTrace's trainer tracker on the same
-- client (Modules/Trackers/TrainerServices.lua): C_Trainer.GetTrainerType()
-- answers 0 general, 2 tradeskills, 3 pet, and GetTrainerServiceInfo(i)
-- answers name, serviceType, <unused>, level, rank (level 0 for a known
-- service), not the classic name, rank, serviceType.
local H = arg.harness
local ns = TrueLevel

local NIL = {}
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
  local prevChar, prevAcc, prevOpen = ns.charDB, ns.accountDB, ns.Trainer.windowOpen
  ns.charDB = ns.Progress.defaultsChar()
  ns.accountDB = ns.Progress.defaultsAccount()
  local ok, err = pcall(fn)
  for k, s in pairs(saved) do
    _G[k] = s.v
  end
  ns.charDB, ns.accountDB, ns.Trainer.windowOpen = prevChar, prevAcc, prevOpen
  if not ok then
    error(err, 0)
  end
end

-- Rows as { name, serviceType, level, rank, cost }.
local ROGUE_36 = {
  { "Sinister Strike", "used", 0, "Rank 5", 0 },
  { "Eviscerate", "used", 0, "Rank 5", 0 },
  { "Backstab", "unavailable", 38, "Rank 5", 14000 },
  { "Kick", "unavailable", 44, "Rank 4", 25000 },
}

-- The Forever client: C_Trainer has GetTrainerType only, the list comes
-- from the classic globals in Forever's order.
local function foreverTrainer(rows, extra)
  local o = {
    C_Trainer = { GetTrainerType = function() return 0 end },
    IsTradeskillTrainer = NIL,
    GetNumTrainerServices = function() return #rows end,
    GetTrainerServiceInfo = function(i)
      local r = rows[i]
      return r[1], r[2], nil, r[3], r[4]
    end,
    GetTrainerServiceLevelReq = function(i) return rows[i][3] end,
    GetTrainerServiceCost = function(i) return rows[i][5] end,
  }
  for k, v in pairs(extra or {}) do
    o[k] = v
  end
  return o
end

local function world(level)
  return ns.Trainer.fillWorld(ns.Snapshot.fromTest({ level = level }))
end

H.describe("0.17.29 trainer: Forever service rows (hypothesis c, confirmed)", function()
  H.it("name, serviceType, _, level, rank is read in that order", function()
    with(foreverTrainer(ROGUE_36), function()
      local rec = ns.Trainer.capture(36)
      H.notNil(rec, "a class trainer visit is recorded")
      H.eq(#rec.services, 4)
      H.eq(rec.services[1].name, "Sinister Strike")
      H.eq(rec.services[1].state, "used")
      H.eq(rec.services[1].rank, "Rank 5")
      H.isNil(rec.services[1].level, "Forever answers 0 for a known service")
      H.eq(rec.services[3].state, "unavailable")
      H.eq(rec.services[3].level, 38)
      H.eq(rec.services[3].cost, 14000)
    end)
  end)

  H.it("the reminder after that visit: nothing at 36, Backstab at 38", function()
    with(foreverTrainer(ROGUE_36), function()
      ns.Trainer.capture(36)
      H.isNil(ns.Trainer.reminder(world(36)))
      local r = ns.Trainer.reminder(world(38))
      H.isTrue(r and r.exact, "exact reminder at 38")
      H.eq(r.text, "1 new spell: Backstab (Rank 5) (1g 40s)")
    end)
  end)

  H.it("negative control: the classic order still reads as before", function()
    local rows = { { "Backstab", "Rank 5", "unavailable" } }
    with({
      C_Trainer = NIL,
      IsTradeskillTrainer = function() return false end,
      GetNumTrainerServices = function() return 1 end,
      GetTrainerServiceInfo = function(i) return rows[i][1], rows[i][2], rows[i][3] end,
      GetTrainerServiceLevelReq = function() return 38 end,
      GetTrainerServiceCost = function() return 14000 end,
    }, function()
      local rec = ns.Trainer.capture(36)
      H.eq(rec.services[1].rank, "Rank 5")
      H.eq(rec.services[1].state, "unavailable")
      H.eq(rec.services[1].level, 38)
    end)
  end)
end)

H.describe("0.17.29 trainer: which kind of trainer (hypothesis a)", function()
  H.it("C_Trainer.GetTrainerType wins over IsTradeskillTrainer", function()
    with(foreverTrainer(ROGUE_36, { IsTradeskillTrainer = function() return true end }), function()
      H.eq(ns.Compat.trainerKind(), "class")
      H.notNil(ns.Trainer.capture(36))
    end)
  end)

  H.it("a secret or unknown answer reads as a class trainer", function()
    with(foreverTrainer(ROGUE_36, {
      C_Trainer = { GetTrainerType = function() return "SECRET" end },
      issecretvalue = function(v) return v == "SECRET" end,
    }), function()
      H.eq(ns.Compat.trainerKind(), "class")
    end)
    with(foreverTrainer(ROGUE_36, {
      C_Trainer = NIL,
      IsTradeskillTrainer = function() return "SECRET" end,
      issecretvalue = function(v) return v == "SECRET" end,
    }), function()
      H.eq(ns.Compat.trainerKind(), "class", "a secret value is truthy but unknown")
      H.notNil(ns.Trainer.capture(36))
    end)
  end)

  H.it("negative control: profession and pet trainers record nothing", function()
    for kind, n in pairs({ tradeskill = 2, pet = 3 }) do
      with(foreverTrainer(ROGUE_36, { C_Trainer = { GetTrainerType = function() return n end } }), function()
        H.eq(ns.Compat.trainerKind(), kind)
        H.isNil(ns.Trainer.capture(36))
        H.isNil(ns.charDB.trainer)
      end)
    end
  end)
end)

H.describe("0.17.29 trainer: a visit hides the generic reminder", function()
  H.it("unreadable rows: visit at 36 hides it at 36, it returns at 38", function()
    with(foreverTrainer(ROGUE_36, {
      GetTrainerServiceInfo = function() return nil, nil, nil end,
    }), function()
      H.eq(ns.Trainer.reminder(world(36)).text, "New spells at your class trainer", "before the visit")
      local rec = ns.Trainer.capture(36)
      H.eq(rec.visit, 36)
      H.isNil(rec.services, "no list, no claim about what is due")
      H.isNil(ns.Trainer.reminder(world(36)))
      local r = ns.Trainer.reminder(world(38))
      H.isTrue(r and r.generic, "returns on a later level-up")
    end)
  end)

  H.it("an empty list after training (hypothesis b): no reminder at that level", function()
    with(foreverTrainer({}), function()
      local rec = ns.Trainer.capture(36)
      H.notNil(rec)
      H.eq(#rec.services, 0)
      H.eq(rec.visit, 36)
      H.isNil(ns.Trainer.reminder(world(36)))
      H.isNil(ns.Trainer.levelUpText(world(36), 37), "odd level")
      local r = ns.Trainer.reminder(world(38))
      H.isTrue(r and r.generic, "an empty list says nothing about later levels")
    end)
  end)

  H.it("unreadable rows drop an older list instead of trusting it", function()
    with(foreverTrainer(ROGUE_36), function()
      ns.Trainer.capture(30)
      _G.GetTrainerServiceInfo = function() return nil end
      local rec = ns.Trainer.capture(36)
      H.isNil(rec.services)
      H.isNil(ns.Trainer.reminder(world(36)))
    end)
  end)
end)

H.describe("0.17.29 trainer: review fixes", function()
  H.it("an empty list over a stored one keeps it, marking spells at or below the level used", function()
    local rows = {
      { "Riposte", "available", 36, "Rank 1", 10000 },
      { "Backstab", "unavailable", 38, "Rank 5", 14000 },
    }
    with(foreverTrainer(rows), function()
      ns.Trainer.capture(34)
      _G.GetNumTrainerServices = function() return 0 end
      local rec = ns.Trainer.capture(36)
      H.eq(#rec.services, 2, "the stored list is kept")
      H.eq(rec.services[1].state, "used")
      H.eq(rec.services[2].state, "unavailable")
      H.eq(rec.visit, 36)
      H.isNil(ns.Trainer.reminder(world(36)))
      local r = ns.Trainer.reminder(world(38))
      H.isTrue(r and r.exact, "exact reminder at 38")
      H.isTrue(r.text:find("Backstab", 1, true) ~= nil, r.text)
      H.isNil(r.text:find("Riposte", 1, true), r.text)
    end)
  end)

  H.it("a row whose second value is secret is dropped", function()
    with(foreverTrainer({ { "Backstab", "SECRET", 38, "Rank 5", 14000 } }, {
      issecretvalue = function(v) return v == "SECRET" end,
    }), function()
      local services = ns.Compat.trainerServices()
      H.eq(#services, 0)
    end)
  end)
end)

H.describe("0.17.29 /tl trainer diagnostic", function()
  H.it("window open: branch, raw kind answers, count and raw rows", function()
    with(foreverTrainer(ROGUE_36), function()
      ns.Trainer.windowOpen = true
      local text = table.concat(ns.Trainer.diagnose(), "\n")
      H.isTrue(text:find("globals", 1, true) ~= nil, text)
      H.isTrue(text:find("GetTrainerType 0", 1, true) ~= nil, text)
      H.isTrue(text:find("IsTradeskillTrainer absent", 1, true) ~= nil, text)
      H.isTrue(text:find("4 services", 1, true) ~= nil, text)
      H.isTrue(text:find("Backstab", 1, true) ~= nil, text)
      H.isTrue(text:find("14000", 1, true) ~= nil, text)
    end)
  end)

  H.it("window closed: the stored record and visit level", function()
    with(foreverTrainer(ROGUE_36), function()
      ns.Trainer.windowOpen = false
      H.isTrue(table.concat(ns.Trainer.diagnose(), "\n"):find("no visit recorded", 1, true) ~= nil)
      ns.Trainer.capture(36)
      local text = table.concat(ns.Trainer.diagnose(), "\n")
      H.isTrue(text:find("visit at level 36", 1, true) ~= nil, text)
      H.isTrue(text:find("4 services", 1, true) ~= nil, text)
    end)
  end)
end)
