local H = arg.harness
local ns = TrueLevel

-- 0.10.0 crowd-aware alternates. Signals go through Core/Compat.lua with
-- stubbed unit globals; the verdict and the alternate come out of the real
-- Engine.resolve -> Planner.plan path.

local ELWYNN = 1429
local MOB = 555
local CROWD_Q, QUIET_Q, RED_Q, GREY_Q = 990001, 990002, 990003, 990004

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
  local ok, err = pcall(fn)
  for k, s in pairs(saved) do
    _G[k] = s.v
  end
  if not ok then
    error(err, 0)
  end
end

local function secretIs(v)
  return v == "SECRET" or v == 777
end

local function areaStep(id, quest, title, qlevel, x, y)
  return {
    id = id, kind = "complete", quest = quest, title = title, text = "Kill " .. title .. ".",
    qlevel = qlevel, areaKind = "area",
    where = { mapID = ELWYNN, x = x, y = y },
    area = { { mapID = ELWYNN, x = x, y = y, r = 4 }, { mapID = ELWYNN, x = x + 5, y = y, r = 4 } },
  }
end

local function guide(level, extra)
  local steps = { areaStep("crowd-k", CROWD_Q, "Crowded Kill", level, 40, 40) }
  for i = 1, #(extra or {}) do
    steps[#steps + 1] = extra[i]
  end
  return { id = "crowd-test", title = "Crowd test", faction = "Alliance", steps = steps }
end

local function quietStep(level)
  return areaStep("quiet-k", QUIET_Q, "Quiet Kill", level, 60, 70)
end

local function objectives(n)
  return { { text = "Mob: " .. tostring(n) .. "/10", numFulfilled = n, numRequired = 10, finished = false } }
end

local function world(level, have, quests)
  local onQuest = {}
  for i = 1, #quests do
    onQuest[quests[i]] = { complete = false, objectives = objectives(have) }
  end
  return ns.Snapshot.fromTest({
    level = level, class = "ROGUE", race = "Human", faction = "Alliance",
    mapID = ELWYNN, zone = "Elwynn Forest", x = 41, y = 40, onQuest = onQuest,
  })
end

-- Units around the player: the target and three nameplates. opts picks
-- what each read returns.
local function units(opts)
  local guid = opts.guid or ("Creature-0-1-2-3-" .. MOB .. "-0001")
  local plates = { { namePlateUnitToken = "nameplate1" }, { namePlateUnitToken = "nameplate2" },
    { namePlateUnitToken = "nameplate3" } }
  return {
    issecretvalue = secretIs,
    UnitExists = function(u) return u == "target" or u:find("^nameplate") ~= nil end,
    UnitIsUnit = function(a, b) return a == b end,
    UnitIsPlayer = function(u)
      if u == "nameplate2" or u == "nameplate3" then
        return opts.player or false
      end
      return false
    end,
    UnitGUID = function(u) return guid end,
    UnitIsTapDenied = function(u) return opts.tap end,
    C_NamePlate = { GetNamePlates = function() return plates end },
  }
end

-- Sample `n` times, 2 s apart, with the quest's mob row present.
local clock = 1000
local function samples(step, w, n, globals, haveFn)
  local Q = ns._QD.Q
  local prev = Q[CROWD_Q]
  Q[CROWD_Q] = { [17] = { MOB } }
  local ok, err = pcall(with, globals, function()
    for i = 1, n do
      clock = clock + 2
      if haveFn then
        w.onQuest[CROWD_Q].objectives = objectives(haveFn(i))
      end
      ns.Crowd.sample(step, w, clock)
    end
  end)
  Q[CROWD_Q] = prev
  if not ok then
    error(err, 0)
  end
end

local function scenario(fn)
  local prevNow = ns.Crowd.now
  local prevAccount, prevNs = TrueLevelAccountDB, ns.accountDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  ns.Crowd.reset()
  ns.Crowd.now = function() return clock end
  local ok, err = pcall(fn)
  ns.Crowd.now = prevNow
  ns.Crowd.reset()
  TrueLevelAccountDB = prevAccount
  ns.accountDB = prevNs
  if not ok then
    error(err, 0)
  end
end

local function resolve(g, w)
  return ns.Engine.resolve(g, w, ns.Progress.newEmpty())
end

-- Resolve once to get the aimed current step, then sample it.
local function crowdedRun(g, w, globals, n, haveFn)
  local r = resolve(g, w)
  H.eq(r.current and r.current.id, "crowd-k", "setup: the crowded kill is current")
  samples(r.current, w, n or 95, globals, haveFn)
  return resolve(g, w)
end

H.describe("0.10.0 crowd: tapped quest mobs plus no progress", function()
  H.it("tapped by others and 3 min without progress shows the alternate", function()
    scenario(function()
      local g = guide(34, { quietStep(34) })
      local w = world(34, 2, { CROWD_Q, QUIET_Q })
      local r = crowdedRun(g, w, units({ tap = true }))
      H.notNil(r.crowd, "expected a crowd hint")
      H.isTrue(r.crowd.text:find("^Crowded here: try Quiet Kill %(%d+ yd%)$") ~= nil, tostring(r.crowd.text))
      H.eq(r.current.id, "crowd-k", "auto-switch is off: keep the current step")
      H.isTrue((r.whyPick or ""):find("Crowded: quest mobs tapped by others", 1, true) ~= nil, tostring(r.whyPick))
      H.isTrue((ns.Display.reminderLines(r) or ""):find("Crowded here", 1, true) ~= nil)
      local lines = table.concat(ns.Crowd.report(r, w), "\n")
      H.isTrue(lines:find("quest mobs tapped by others: 4", 1, true) ~= nil, lines)
    end)
  end)

  H.it("negative control: progress rising inside the area is not crowded", function()
    scenario(function()
      local g = guide(34, { quietStep(34) })
      local w = world(34, 0, { CROWD_Q, QUIET_Q })
      local r = crowdedRun(g, w, units({ tap = true }), 95, function(i) return math.floor(i / 30) end)
      H.isNil(r.crowd, "kills are landing; no hint")
    end)
  end)

  H.it("negative control: taps for under 3 min are not crowded yet", function()
    scenario(function()
      local g = guide(34, { quietStep(34) })
      local r = crowdedRun(g, world(34, 2, { CROWD_Q, QUIET_Q }), units({ tap = true }), 20)
      H.isNil(r.crowd)
    end)
  end)

  H.it("other players alone (3) plus no progress also count", function()
    scenario(function()
      local g = guide(34, { quietStep(34) })
      local r = crowdedRun(g, world(34, 2, { CROWD_Q, QUIET_Q }), units({ tap = false, player = true }))
      H.isNil(r.crowd, "only 2 other players on the plates: below CROWD_PLAYERS")
      ns.Crowd.CROWD_PLAYERS, ns.Crowd._saved = 2, ns.Crowd.CROWD_PLAYERS
      local ok, err = pcall(function()
        r = resolve(g, world(34, 2, { CROWD_Q, QUIET_Q }))
        H.notNil(r.crowd, "2 players meet a threshold of 2")
      end)
      ns.Crowd.CROWD_PLAYERS = ns.Crowd._saved
      if not ok then error(err, 0) end
    end)
  end)
end)

H.describe("0.10.0 crowd: secret or unknown unit data is no signal", function()
  H.it("a secret tap flag never triggers", function()
    scenario(function()
      local g = guide(34, { quietStep(34) })
      local r = crowdedRun(g, world(34, 2, { CROWD_Q, QUIET_Q }), units({ tap = "SECRET" }))
      H.isNil(r.crowd)
    end)
  end)

  H.it("a secret GUID hides the creature ID, so no quest mob is tapped", function()
    scenario(function()
      local g = guide(34, { quietStep(34) })
      local r = crowdedRun(g, world(34, 2, { CROWD_Q, QUIET_Q }), units({ tap = true, guid = "SECRET" }))
      H.isNil(r.crowd)
    end)
  end)

  H.it("a secret objective count stops the stall clock", function()
    scenario(function()
      local g = guide(34, { quietStep(34) })
      local w = world(34, 2, { CROWD_Q, QUIET_Q })
      local r = crowdedRun(g, w, units({ tap = true }), 95, function() return 777 end)
      H.isNil(r.crowd)
    end)
  end)

  H.it("secret player flags and missing APIs count nobody", function()
    scenario(function()
      local g = guide(34, { quietStep(34) })
      local w = world(34, 2, { CROWD_Q, QUIET_Q })
      local u = units({ tap = false, player = "SECRET" })
      local r = crowdedRun(g, w, u)
      H.isNil(r.crowd)
      ns.Crowd.reset()
      local bare = units({ tap = true })
      bare.UnitIsTapDenied, bare.UnitIsPlayer, bare.C_NamePlate = NIL, NIL, NIL
      r = crowdedRun(g, w, bare)
      H.isNil(r.crowd, "no tap API is unknown, not crowded")
    end)
  end)
end)

H.describe("0.10.0 crowd: auto-switch demotes for 10 minutes", function()
  H.it("switches to the alternate, keeps it for 10 min, then restores", function()
    scenario(function()
      ns.Settings.set("crowdAutoSwitch", true)
      local g = guide(34, { quietStep(34) })
      local w = world(34, 2, { CROWD_Q, QUIET_Q })
      local r = crowdedRun(g, w, units({ tap = true }))
      H.notNil(r.crowd)
      H.isTrue(r.crowd.switched)
      H.eq(r.current.id, "quiet-k", "planner picks the alternate")
      H.isTrue(r.crowd.text:find("switched to Quiet Kill for 10 min", 1, true) ~= nil, r.crowd.text)
      clock = clock + 300
      H.isFalse(ns.Crowd.expire(clock))
      r = resolve(g, w)
      H.eq(r.current.id, "quiet-k", "still demoted at 5 min")
      clock = clock + 301
      H.isTrue(ns.Crowd.expire(clock), "demotion expired")
      r = resolve(g, w)
      H.eq(r.current.id, "crowd-k", "restored after 10 min")
      H.isNil(r.crowd, "fresh samples start clean after a demotion")
    end)
  end)

  H.it("negative control: the setting defaults to off", function()
    scenario(function()
      H.isFalse(ns.Crowd.autoSwitch())
      H.eq(ns.Progress.defaultsAccount().settings.crowdAutoSwitch, false)
    end)
  end)
end)

H.describe("0.10.0 crowd: no alternate, no hint", function()
  H.it("red and grey work is never an alternate, and no hub fits level 62", function()
    scenario(function()
      ns.Settings.set("crowdAutoSwitch", true)
      local g = guide(62, {
        areaStep("red-k", RED_Q, "Red Kill", 66, 60, 70),
        areaStep("grey-k", GREY_Q, "Grey Kill", 50, 20, 70),
      })
      local w = world(62, 2, { CROWD_Q, RED_Q, GREY_Q })
      H.isNil(ns.Planner.zoneAdviceStep(w, g, ELWYNN), "setup: no zone hub fits level 62")
      local r = crowdedRun(g, w, units({ tap = true }))
      H.isNil(r.crowd, "crowded, but nothing worth switching to")
      H.eq(r.current.id, "crowd-k", "no demotion without an alternate")
      H.eq(#ns.Crowd.demotions(), 0)
    end)
  end)

  H.it("negative control: with no in-zone work a same-continent hub is the alternate", function()
    scenario(function()
      local g = guide(34)
      local w = world(34, 2, { CROWD_Q })
      local r = crowdedRun(g, w, units({ tap = true }))
      H.notNil(r.crowd, "a 30-45 hub on this continent fits level 34")
      H.isTrue(r.crowd.alternate.zoneAdvice == true)
    end)
  end)
end)

H.describe("0.10.0 crowd: Compat unit reads are tri-state", function()
  H.it("true, false, and nil for secret or missing", function()
    with({ issecretvalue = secretIs, UnitIsTapDenied = function(u) return u == "a" and true or (u == "s" and "SECRET" or false) end }, function()
      H.isTrue(ns.Compat.unitIsTapDenied("a"))
      H.isFalse(ns.Compat.unitIsTapDenied("b"))
      H.isNil(ns.Compat.unitIsTapDenied("s"))
    end)
    with({ UnitIsTapDenied = NIL }, function()
      H.isNil(ns.Compat.unitIsTapDenied("a"))
    end)
  end)
end)
