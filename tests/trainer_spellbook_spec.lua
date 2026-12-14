-- 0.17.52: a spell already in the spellbook is never "due". Live
-- (2026-12-14): a level 20 dwarf priest trained everything at the class
-- trainer, yet the window kept "Train: 13 new spells: Desperate Prayer
-- (Rank 2), Dispel Magic (Rank 1), Power Word: Shield (Rank 3), Shadow
-- Word: Pain (Rank 3), +9 more". The stored list is a snapshot from the
-- trainer window; nothing checked it against what the player knows.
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
  local prevChar, prevAcc = ns.charDB, ns.accountDB
  ns.charDB = ns.Progress.defaultsChar()
  ns.accountDB = ns.Progress.defaultsAccount()
  ns.Trainer.forgetSpellbook()
  local ok, err = pcall(fn)
  for k, s in pairs(saved) do
    _G[k] = s.v
  end
  ns.charDB, ns.accountDB = prevChar, prevAcc
  ns.Trainer.forgetSpellbook()
  if not ok then
    error(err, 0)
  end
end

-- Forever trainer rows: name, serviceType, _, level, rank.
local PRIEST_20 = {
  { "Desperate Prayer", "available", 18, "Rank 2", 3000 },
  { "Dispel Magic", "available", 18, "Rank 1", 3000 },
  { "Power Word: Shield", "available", 18, "Rank 3", 3000 },
  { "Shadow Word: Pain", "available", 18, "Rank 3", 3000 },
  { "Smite", "available", 20, "Rank 4", 3000 },
  { "Holy Fire", "unavailable", 22, "Rank 1", 3000 },
}

local function trainer(rows)
  return {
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
end

-- The classic spellbook globals over `spells` ({ name, subtext }), one tab.
local function classicBook(spells)
  return {
    C_SpellBook = NIL,
    GetNumSpellTabs = function() return 1 end,
    GetSpellTabInfo = function() return "General", nil, 0, #spells end,
    GetSpellBookItemName = function(i, book)
      local s = spells[i]
      if s then
        return s[1], s[2]
      end
    end,
  }
end

-- The Mainline C_SpellBook API over the same shape.
local function modernBook(spells)
  return {
    C_SpellBook = {
      GetNumSpellBookSkillLines = function() return 1 end,
      GetSpellBookSkillLineInfo = function() return { itemIndexOffset = 0, numSpellBookItems = #spells } end,
      GetSpellBookItemName = function(i)
        local s = spells[i]
        if s then
          return s[1], s[2]
        end
      end,
    },
    GetNumSpellTabs = NIL,
    GetSpellTabInfo = NIL,
    GetSpellBookItemName = NIL,
  }
end

local function merge(a, b)
  local o = {}
  for k, v in pairs(a) do
    o[k] = v
  end
  for k, v in pairs(b) do
    o[k] = v
  end
  return o
end

local TRAINED = {
  { "Desperate Prayer", "Rank 2" },
  { "Desperate Prayer", "Rank 1" },
  { "Dispel Magic", "Rank 1" },
  { "Power Word: Shield", "Rank 3" },
  { "Shadow Word: Pain", "Rank 3" },
  { "Smite", "Rank 3" }, -- Rank 4 not trained yet
  { "Holy Fire", "" }, -- not trainable until 22: ignored
}

local function world(level)
  return ns.Trainer.fillWorld(ns.Snapshot.fromTest({ level = level }))
end

H.describe("0.17.52 trainer: known spells are never due", function()
  H.it("spells in the spellbook drop out of a stale trainer list", function()
    with(merge(trainer(PRIEST_20), classicBook(TRAINED)), function()
      ns.Trainer.capture(20)
      local r = ns.Trainer.reminder(world(20))
      H.notNil(r, "Smite Rank 4 is still due")
      H.eq(#r.spells, 1)
      H.eq(r.spells[1].name, "Smite")
      H.eq(r.spells[1].rank, "Rank 4")
    end)
  end)

  H.it("the Mainline C_SpellBook reader answers the same", function()
    with(merge(trainer(PRIEST_20), modernBook(TRAINED)), function()
      ns.Trainer.capture(20)
      local r = ns.Trainer.reminder(world(20))
      H.eq(#r.spells, 1)
      H.eq(r.spells[1].name, "Smite")
    end)
  end)

  H.it("everything trained: no reminder at all", function()
    local all = { { "Smite", "Rank 4" } }
    for i = 1, #TRAINED do
      all[#all + 1] = TRAINED[i]
    end
    with(merge(trainer(PRIEST_20), classicBook(all)), function()
      ns.Trainer.capture(20)
      H.isNil(ns.Trainer.reminder(world(20)))
    end)
  end)

  H.it("learning a spell re-reads the spellbook (SPELLS_CHANGED)", function()
    local book = {}
    with(merge(trainer(PRIEST_20), classicBook(book)), function()
      ns.Trainer.capture(20)
      book[1] = { "Smite", "Rank 4" }
      ns.Trainer.forgetSpellbook() -- empty book read as unknown before this
      H.eq(#ns.Trainer.reminder(world(20)).spells, 4)
      book[2] = { "Dispel Magic", "Rank 1" }
      ns.Events.handlers.SPELLS_CHANGED()
      H.eq(#ns.Trainer.reminder(world(20)).spells, 3)
    end)
  end)

  H.it("an unreadable spellbook keeps the stored list", function()
    local broken = {
      C_SpellBook = NIL,
      GetNumSpellTabs = function() error("no") end,
      GetSpellTabInfo = NIL,
      GetSpellBookItemName = NIL,
    }
    with(merge(trainer(PRIEST_20), broken), function()
      ns.Trainer.capture(20)
      H.eq(#ns.Trainer.reminder(world(20)).spells, 5)
    end)
    with(merge(trainer(PRIEST_20), classicBook({})), function()
      ns.Trainer.capture(20)
      H.eq(#ns.Trainer.reminder(world(20)).spells, 5, "an empty book is no signal")
    end)
  end)

  H.it("an empty book is read once until the spellbook changes", function()
    with(merge(trainer(PRIEST_20), classicBook({})), function()
      ns.Trainer.capture(20)
      local C = ns.Compat
      local orig, reads = C.knownSpellRanks, 0
      C.knownSpellRanks = function(...) reads = reads + 1 return orig(...) end
      local ok, err = pcall(function()
        for _ = 1, 5 do
          H.eq(#ns.Trainer.reminder(world(20)).spells, 5)
        end
        H.eq(reads, 1)
        ns.Trainer.forgetSpellbook()
        ns.Trainer.reminder(world(20))
        H.eq(reads, 2, "forget reads again")
      end)
      C.knownSpellRanks = orig
      if not ok then
        error(err, 0)
      end
    end)
  end)

  H.it("a secret spellbook name is skipped, not matched", function()
    local book = classicBook(TRAINED)
    book.GetSpellBookItemName = function(i)
      if i == 3 then
        return "SECRET", nil
      end
      local s = TRAINED[i]
      if s then
        return s[1], s[2]
      end
    end
    book.issecretvalue = function(v) return v == "SECRET" end
    with(merge(trainer(PRIEST_20), book), function()
      ns.Trainer.capture(20)
      local names = {}
      for _, s in ipairs(ns.Trainer.reminder(world(20)).spells) do
        names[s.name] = true
      end
      H.isTrue(names["Dispel Magic"], "row 3 unread, so Dispel Magic stays due")
    end)
  end)
end)
