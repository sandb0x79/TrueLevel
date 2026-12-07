local H = arg.harness
local ns = TrueLevel
local T = ns.Targeting

-- Swap globals (and account settings) for one test, always restored.
local NIL = {}
local function with(overrides, settings, fn)
  local saved = {}
  for k, v in pairs(overrides) do
    saved[k] = { v = _G[k] }
    if v == NIL then
      _G[k] = nil
    else
      _G[k] = v
    end
  end
  local prevDB = ns.accountDB
  ns.accountDB = { settings = settings or {} }
  local ok, err = pcall(fn)
  for k, s in pairs(saved) do
    _G[k] = s.v
  end
  ns.accountDB = prevDB
  if not ok then
    error(err, 0)
  end
end

local function c(name, level)
  return { name = name, level = level }
end

H.describe("0.15.0 targeting: name list", function()
  H.it("level filter matches the area-circle rule (cap, unknown fits)", function()
    local out = T.select({ { c("Easy", 10), c("Hard", 15), c("Unknown", nil) } }, 12, 4)
    local names = T.names(out)
    H.eq(#names, 2)
    H.eq(names[1], "Unknown", "unknown level sorts as 0, like a circle with no minL")
    H.eq(names[2], "Easy")
  end)

  H.it("none fit: only the easiest name, like the circles", function()
    local names = T.names(T.select({ { c("Hard", 15), c("Harder", 18) } }, 12, 4))
    H.eq(#names, 1)
    H.eq(names[1], "Hard")
  end)

  H.it("negative control: no level cap keeps everything", function()
    H.eq(#T.select({ { c("Hard", 15), c("Harder", 18) } }, nil, 4), 2)
  end)

  H.it("at most 4 names, lowest level first, one entry per name", function()
    local lists = {
      { c("F", 6), c("B", 2), c("E", 5), c("A", 1) },
      { c("C", 3), c("D", 4), c("B", 1) },
    }
    local out = T.select(lists, 60, 4)
    H.eq(#out, 4)
    H.eq(table.concat(T.names(out), ","), "B,A,C,D")
    H.eq(out[1].level, 1, "duplicate name keeps its lowest level")
  end)

  H.it("current kill step lists its DB creatures, filtered by player level", function()
    local step = { id = "q7-c", kind = "complete", quest = 7, where = { mapID = 1429 } }
    local world = ns.Snapshot.fromTest({ level = 2, mapID = 1429 })
    local list = T.list({ current = step }, world)
    H.eq(table.concat(T.names(list), ","), "Kobold Vermin")
    H.eq(T.line(list), "Targets: Kobold Vermin")
  end)

  H.it("Next joins only when it is a kill / loot step on the same map", function()
    local cur = { id = "q7-c", kind = "complete", quest = 7, where = { mapID = 1429 } }
    local world = ns.Snapshot.fromTest({ level = 8, mapID = 1429 })
    -- Quest 52 Protect the Frontier: Prowler (10), Young Forest Bear (9).
    local sameZone = { id = "x", kind = "complete", quest = 52, where = { mapID = 1429 } }
    local otherZone = { id = "y", kind = "complete", quest = 52, where = { mapID = 1436 } }
    local talk = { id = "z", kind = "turnin", quest = 52, where = { mapID = 1429 } }
    H.eq(table.concat(T.names(T.list({ current = cur, next = sameZone }, world)), ","),
      "Kobold Vermin,Young Forest Bear,Prowler", "level 8 + 2 = cap 10, lowest first")
    H.eq(#T.list({ current = cur, next = otherZone }, world), 1, "other zone adds nothing")
    H.eq(#T.list({ current = cur, next = talk }, world), 1, "a turn-in adds nothing")
    -- The cap applies to Next too: at level 7 (cap 9) Prowler drops out.
    local low = ns.Snapshot.fromTest({ level = 7, mapID = 1429 })
    H.eq(table.concat(T.names(T.list({ current = cur, next = sameZone }, low)), ","), "Kobold Vermin,Young Forest Bear")
  end)

  H.it("a non-kill current step has no targets", function()
    local step = { id = "a", kind = "accept", quest = 7, where = { mapID = 1429 } }
    H.eq(#T.list({ current = step }, ns.Snapshot.fromTest({ level = 2 })), 0)
    H.isNil(T.line({}))
  end)
end)

H.describe("0.15.0 targeting: macrotext", function()
  H.it("clears a dead target first; most wanted name runs last", function()
    local text = T.macrotext({ "Kobold Vermin", "Defias Thug" })
    H.eq(text, "/cleartarget [dead]\n/targetexact Defias Thug\n/targetexact Kobold Vermin")
  end)

  H.it("never exceeds 255 characters; drops low-priority names", function()
    local long = string.rep("x", 70)
    local names = { "A" .. long, "B" .. long, "C" .. long, "D" .. long }
    local text, kept = T.macrotext(names)
    H.isTrue(#text <= 255, "length " .. #text)
    H.eq(#kept, 2)
    H.eq(kept[1], names[1], "the most wanted name is kept")
    -- Negative control: a larger cap keeps all four.
    local _, all = T.macrotext(names, 1000)
    H.eq(#all, 4)
  end)

  H.it("no names is an empty macro; control characters are stripped", function()
    H.eq(T.macrotext({}), "")
    H.eq(T.macrotext({ "Bad\nName" }), "/cleartarget [dead]\n/targetexact BadName")
  end)
end)

H.describe("0.15.0 targeting: mark decision", function()
  local list = { { name = "Kobold Vermin", level = 2 } }
  local function api(fields)
    local calls = {}
    local g = {
      issecretvalue = function(v) return v == "SECRET" end,
      UnitExists = function() return true end,
      UnitName = function() return fields.name or "Kobold Vermin" end,
      UnitIsPlayer = function() return false end,
      UnitIsDead = function() return false end,
      UnitIsTapDenied = function() return fields.tapped or false end,
      GetRaidTargetIndex = function() return fields.icon end,
      IsInGroup = function() return fields.group or false end,
      UnitIsGroupLeader = function() return fields.lead or false end,
      UnitIsGroupAssistant = function() return fields.assist or false end,
      SetRaidTarget = function(unit, icon) calls[#calls + 1] = { unit = unit, icon = icon } end,
    }
    return g, calls
  end

  H.it("solo, listed, unmarked, untapped: marks with the configured icon", function()
    local g, calls = api({})
    with(g, { markTargets = true, markIcon = 8 }, function()
      H.isTrue(T.markUnit("target", list))
    end)
    H.eq(#calls, 1)
    H.eq(calls[1].icon, 8)
    local g2, calls2 = api({})
    with(g2, { markIcon = 2 }, function()
      T.markUnit("mouseover", list)
    end)
    H.eq(calls2[1].icon, 2)
  end)

  H.it("a secret name is never compared and never marked", function()
    local g, calls = api({ name = "SECRET" })
    with(g, { markTargets = true }, function()
      H.isFalse(T.markUnit("target", list))
    end)
    H.eq(#calls, 0)
    local ok, why = T.shouldMark({ name = nil, icon = 0, tapDenied = false, role = "solo" }, { x = true })
    H.isFalse(ok)
    H.eq(why, "no readable name")
  end)

  H.it("already marked, tapped by others, or unlisted: no mark", function()
    for _, f in ipairs({ { icon = 3 }, { tapped = true }, { name = "Defias Thug" } }) do
      local g, calls = api(f)
      with(g, { markTargets = true }, function()
        H.isFalse(T.markUnit("target", list))
      end)
      H.eq(#calls, 0)
    end
  end)

  H.it("group rule: plain member never marks; leader and assist do", function()
    local g, calls = api({ group = true })
    with(g, {}, function()
      H.isFalse(T.markUnit("target", list))
    end)
    H.eq(#calls, 0)
    for _, f in ipairs({ { group = true, lead = true }, { group = true, assist = true } }) do
      local g2, calls2 = api(f)
      with(g2, {}, function()
        H.isTrue(T.markUnit("target", list))
      end)
      H.eq(#calls2, 1)
    end
  end)

  H.it("setting off or unknown icon state: no mark", function()
    local g, calls = api({})
    with(g, { markTargets = false }, function()
      H.isFalse(T.markUnit("target", list))
    end)
    local g2, calls2 = api({})
    g2.GetRaidTargetIndex = NIL
    with(g2, {}, function()
      H.isFalse(T.markUnit("target", list))
    end)
    H.eq(#calls + #calls2, 0)
  end)

  H.it("a SetRaidTarget error is caught, not raised", function()
    local g = api({})
    g.SetRaidTarget = function() error("blocked") end
    with(g, {}, function()
      H.isFalse(T.markUnit("target", list))
    end)
  end)
end)

H.describe("0.15.0 targeting: combat queue and macro", function()
  H.it("a change in lockdown is queued and applied on regen", function()
    local q = T.newQueue()
    local first = T.request(q, { text = "a", show = true }, false)
    H.notNil(first)
    T.applied(q, first)
    H.isNil(T.request(q, { text = "a", show = true }, false), "unchanged is a no-op")
    H.isNil(T.request(q, { text = "b", show = true }, true), "in combat: queued")
    H.isNil(T.flush(q, true), "still in combat")
    local w = T.flush(q, false)
    H.eq(w and w.text, "b")
    H.isNil(T.flush(q, false), "flushed once")
  end)

  H.it("a combat change reverted before regen flushes nothing", function()
    local q = T.newQueue()
    T.applied(q, { text = "a", show = true })
    T.request(q, { text = "b", show = true }, true)
    T.request(q, { text = "a", show = true }, true)
    H.isNil(T.flush(q, false))
  end)

  H.it("macro plan: edit when present, create with a free slot, else full", function()
    H.eq(T.macroPlan(125, 30, 30), "edit")
    H.eq(T.macroPlan(nil, 3, 30), "create")
    H.eq(T.macroPlan(nil, 30, 30), "full")
    H.eq(T.macroPlan(nil, nil, nil), "full")
  end)

  H.it("writeMacro refuses in combat and never calls the macro API", function()
    local called = false
    local g = {
      InCombatLockdown = function() return true end,
      CreateMacro = function() called = true return 1 end,
      EditMacro = function() called = true end,
      GetMacroIndexByName = function() return 0 end,
      GetNumMacros = function() return 0, 0 end,
    }
    local list = { { name = "Kobold Vermin" } }
    with(g, {}, function()
      H.isFalse((T.writeMacro(list)))
    end)
    H.isFalse(called)
    -- Negative control: out of combat it creates a character macro.
    g.InCombatLockdown = function() return false end
    local args
    g.CreateMacro = function(...) args = { ... } return 121 end
    with(g, {}, function()
      H.isTrue((T.writeMacro(list)))
    end)
    H.eq(args[1], "TLTarget")
    H.eq(args[3], "/cleartarget [dead]\n/targetexact Kobold Vermin")
    H.isTrue(args[4])
  end)
end)
