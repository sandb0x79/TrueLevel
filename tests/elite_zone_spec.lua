-- 0.17.54 fix/elite-zone-focus: Gregg's level 21 dwarf priest, solo, in
-- Redridge at 63.8, 50.8 (Stonewatch, inside Shadow Magic's area, fighting
-- Blackrock Sentries). Shadow Magic (115, elite) led, "Elite: group
-- suggested", while Eight-Legged Menaces (245, on-level, in the log, in
-- Duskwood) sat as Next. Solo, a deprioritized elite must not hold the
-- zone: the travel leg to Duskwood leads.
local H = arg.harness
local ns = TrueLevel
local Q = ns.QuestDB

local REDRIDGE = 1433
local SHADOW_MAGIC, MENACES = 115, 245

local function withSettings(fn)
  local prevAccount, prevNs = TrueLevelAccountDB, ns.accountDB
  local prevChar, prevCharNs = TrueLevelCharDB, ns.charDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  TrueLevelCharDB = ns.Progress.defaultsChar()
  ns.charDB = TrueLevelCharDB
  -- Gregg was offered Shadow Magic and its mobs, so his sliders allow them.
  ns.Settings.set("overLevel", 3)
  ns.Settings.set("overMobLevel", 10)
  local ok, err = pcall(fn)
  TrueLevelAccountDB, ns.accountDB = prevAccount, prevNs
  TrueLevelCharDB, ns.charDB = prevChar, prevCharNs
  if not ok then
    error(err, 0)
  end
end

local function open(n)
  return { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = n } } }
end

local function world(groupKind)
  local w = ns.Snapshot.fromTest({
    level = 21, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = REDRIDGE, groupKind = groupKind or "solo",
    completed = { [20] = true },
    onQuest = { [SHADOW_MAGIC] = open(3), [MENACES] = open(4) },
  })
  w.x, w.y = 63.8, 50.8
  return w
end

-- Nothing else in Redridge: the two quests in the log only.
local function twoQuests(w)
  local elite = Q.makeStep("complete", SHADOW_MAGIC, w)
  local menaces = Q.makeStep("complete", MENACES, w)
  elite.id, menaces.id = "elite", "menaces"
  return { id = "elite-zone", title = "Elite zone", faction = "Alliance", minLevel = 1, maxLevel = 60,
    steps = { elite, menaces } }
end

local function describe(r)
  local c = r and r.current
  return tostring(c and c.kind) .. " " .. tostring(c and c.quest) .. " " .. tostring(c and c.title)
    .. " (focus " .. tostring(r and r.focusMapID) .. " " .. tostring(r and r.focusWhy) .. ")"
end

H.describe("0.17.54 solo elite does not hold the zone", function()
  H.it("Gregg's Stonewatch case: solo, the elite in the log does not lead over Duskwood work", function()
    withSettings(function()
      local w = world("solo")
      local r = ns.Engine.resolve(twoQuests(w), w, ns.Progress.newEmpty())
      H.isTrue(r.current ~= nil, "a step leads")
      H.isTrue(r.current.quest ~= SHADOW_MAGIC, "Shadow Magic leads: " .. describe(r))
      -- The pick is the Duskwood leg, so the window names the travel.
      H.eq(r.current.quest, MENACES, "Eight-Legged Menaces leads: " .. describe(r))
      H.isTrue(r.focusMapID ~= REDRIDGE, "Redridge holds the focus")
      H.isFalse(ns.Planner.eliteLastResort(w, { [REDRIDGE] = { { step = Q.makeStep("complete", SHADOW_MAGIC, w) } },
        [1431] = { { step = Q.makeStep("complete", MENACES, w) } } }), "other work exists")
    end)
  end)

  H.it("travel cost does not matter: with flight paths known, Duskwood still leads", function()
    withSettings(function()
      local w = world("solo")
      w.knownTaxi = { lakeshire = true, darkshire = true, ["sentinel hill"] = true, stormwind = true }
      -- A Lakeshire master seen far across the zone makes the trip look long.
      w.seenTaxi = { lakeshire = { mapID = REDRIDGE, x = 5, y = 95 } }
      local r = ns.Engine.resolve(twoQuests(w), w, ns.Progress.newEmpty())
      H.eq(r.current and r.current.quest, MENACES, "Duskwood work leads: " .. describe(r))
    end)
  end)

  H.it("the elite was current last refresh: stickiness does not keep it", function()
    withSettings(function()
      local w = world("solo")
      local p = ns.Progress.newEmpty()
      p.lastStepId = "elite"
      local r = ns.Engine.resolve(twoQuests(w), w, p)
      H.eq(r.current and r.current.quest, MENACES, "sticky elite leads: " .. describe(r))
    end)
  end)

  H.it("with no other work anywhere, the elite in its area still leads (last resort)", function()
    withSettings(function()
      local w = world("solo")
      w.onQuest[MENACES] = nil
      local g = twoQuests(w)
      g.steps = { g.steps[1] }
      local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
      H.eq(r.current and r.current.quest, SHADOW_MAGIC, "last resort: " .. describe(r))
    end)
  end)

  H.it("a ready elite turn-in still holds the zone", function()
    withSettings(function()
      local w = world("solo")
      w.onQuest[SHADOW_MAGIC] = { complete = true, objectives = {} }
      local g = twoQuests(w)
      local turnin = Q.makeStep("turnin", SHADOW_MAGIC, w)
      turnin.id = "elite-turnin"
      g.steps[1] = turnin
      local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
      H.eq(r.focusMapID, REDRIDGE, "the turn-in zone keeps the focus: " .. describe(r))
      H.eq(r.current and r.current.kind, "turnin", "the elite turn-in leads: " .. describe(r))
    end)
  end)

  H.it("the same case with the default guide", function()
    withSettings(function()
      local w = world("solo")
      local g = ns.Registry.pickDefault({ faction = "Alliance", race = "Dwarf", level = 21, class = "PRIEST" })
      local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
      H.isTrue(r.current and r.current.quest ~= SHADOW_MAGIC, "Shadow Magic leads: " .. describe(r))
    end)
  end)

  H.it("in a party the elite in its area may lead", function()
    withSettings(function()
      local w = world("party")
      local r = ns.Engine.resolve(twoQuests(w), w, ns.Progress.newEmpty())
      H.eq(r.current and r.current.quest, SHADOW_MAGIC, "party: the elite leads: " .. describe(r))
    end)
  end)
end)
