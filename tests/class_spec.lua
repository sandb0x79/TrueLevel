-- 0.14.0 class quests: own-class quests are ordinary candidates, other
-- classes and races are never shown or auto-accepted, far class quests are
-- window lines, and an unknown class means no filter and no error.
local H = arg.harness
local ns = TrueLevel

local DUROTAR, BARRENS, ELWYNN = 1411, 1413, 1429
local TAMING = 6062 -- Taming the Beast, Orc/Troll hunter, Durotar, level 10
local RUGA = 1823 -- Speak with Ruga, Horde warrior, Orgrimmar, level 20

local function world(fields)
  return ns.Snapshot.fromTest(fields)
end

local function horde(level, class, mapID, x, y, extra)
  local f = {
    level = level, class = class, race = "Orc", faction = "Horde",
    mapID = mapID, x = x, y = y,
  }
  for k, v in pairs(extra or {}) do
    f[k] = v
  end
  return world(f)
end

local function hordeGuide(level, class)
  return ns.Registry.pickDefault({ faction = "Horde", race = "Orc", level = level, class = class })
end

local function withSetting(key, value, fn)
  _G.TrueLevelAccountDB = _G.TrueLevelAccountDB or {}
  local db = _G.TrueLevelAccountDB
  db.settings = db.settings or {}
  local old = db.settings[key]
  db.settings[key] = value
  local ok, err = pcall(fn)
  db.settings[key] = old
  if not ok then
    error(err, 0)
  end
end

-- Every quest the plan can show: current, next, pickups, why list, lines.
local function shownQuests(r)
  local out = {}
  local function add(st)
    st = st and (st.step or st)
    if st and st.quest then
      out[#out + 1] = st.quest
    end
  end
  add(r.current)
  add(r.next)
  for _, list in ipairs({ r.pickups or {}, r.whyList or {} }) do
    for i = 1, #list do
      add(list[i])
    end
  end
  if r.classQuests then
    for i = 1, #r.classQuests.steps do
      add(r.classQuests.steps[i])
    end
  end
  return out
end

local function contains(list, v)
  for i = 1, #list do
    if list[i] == v then
      return true
    end
  end
  return false
end

H.describe("0.14.0 class quests: data", function()
  H.it("the DB carries RequiredClasses and RequiredRaces masks", function()
    H.eq(ns.QuestDB.row(TAMING)[5], 4, "hunter mask")
    H.eq(ns.QuestDB.row(TAMING)[4], 130, "Orc + Troll mask")
    H.eq(ns.QuestDB.row(RUGA)[5], 1, "warrior mask")
    H.eq(ns.QuestDB.row(2359)[5], 8, "rogue mask")
    H.isTrue(ns.QuestDB.isClassQuest(TAMING))
    H.isFalse(ns.QuestDB.isClassQuest(788), "Cutting Teeth is for everyone")
  end)
end)

H.describe("0.14.0 class quests: filtering", function()
  H.it("another class's quest is never a candidate (curated step without a class field)", function()
    local cands = { { step = { id = "x-a", kind = "accept", quest = TAMING }, index = 1 } }
    ns.Planner.dropOtherClass(cands, horde(10, "WARRIOR", DUROTAR, 52, 43))
    H.eq(#cands, 0)
  end)

  H.it("negative control: the same step stays for a hunter", function()
    local cands = { { step = { id = "x-a", kind = "accept", quest = TAMING }, index = 1 } }
    ns.Planner.dropOtherClass(cands, horde(10, "HUNTER", DUROTAR, 52, 43))
    H.eq(#cands, 1)
  end)

  H.it("another race's quest is dropped too (Tauren hunter, Orc/Troll quest)", function()
    local cands = { { step = { id = "x-a", kind = "accept", quest = TAMING }, index = 1 } }
    local w = horde(10, "HUNTER", DUROTAR, 52, 43, { race = "Tauren" })
    ns.Planner.dropOtherClass(cands, w)
    H.eq(#cands, 0)
  end)

  H.it("a warrior in Durotar is never shown a hunter, warlock, shaman or rogue quest", function()
    local w = horde(10, "WARRIOR", DUROTAR, 52.0, 43.0)
    local r = ns.Engine.resolve(hordeGuide(10, "WARRIOR"), w, ns.Progress.newEmpty())
    local shown = shownQuests(r)
    H.isTrue(#shown > 0, "plan shows something")
    for i = 1, #shown do
      H.isTrue(ns.QuestDB.classRaceOk(shown[i], w), "other-class quest shown: " .. tostring(shown[i]))
    end
    H.isFalse(contains(shown, TAMING))
  end)

  H.it("own-class quest is a candidate: an Orc hunter at 10 in Durotar sees Taming the Beast", function()
    local w = horde(10, "HUNTER", DUROTAR, 52.0, 43.0)
    local r = ns.Engine.resolve(hordeGuide(10, "HUNTER"), w, ns.Progress.newEmpty())
    H.isTrue(contains(shownQuests(r), TAMING), "Taming the Beast missing for a hunter")
  end)

  H.it("Include class quests off: own-class pickup is not a candidate and no line", function()
    withSetting("includeClassQuests", false, function()
      local w = horde(10, "HUNTER", DUROTAR, 52.0, 43.0)
      local r = ns.Engine.resolve(hordeGuide(10, "HUNTER"), w, ns.Progress.newEmpty())
      H.isFalse(contains(shownQuests(r), TAMING))
      H.isNil(r.classQuests)
    end)
  end)

  H.it("a skipped class quest is neither a candidate nor a line", function()
    local w = horde(10, "HUNTER", DUROTAR, 52.0, 43.0)
    local p = ns.Progress.newEmpty()
    p.skippedQuests = { [TAMING] = true }
    local r = ns.Engine.resolve(hordeGuide(10, "HUNTER"), w, p)
    H.isFalse(contains(shownQuests(r), TAMING))
  end)
end)

H.describe("0.14.0 class quests: unknown class or race", function()
  local function secretIs(v)
    return v == "SECRET"
  end

  local function withGlobals(g, fn)
    local saved = {}
    for k, v in pairs(g) do
      saved[k] = _G[k]
      _G[k] = v
    end
    local ok, err = pcall(fn)
    for k in pairs(g) do
      _G[k] = saved[k]
    end
    if not ok then
      error(err, 0)
    end
  end

  H.it("secret, missing or erroring UnitClass / UnitRace read as nil", function()
    withGlobals({
      issecretvalue = secretIs,
      UnitClass = function() return "SECRET", "SECRET" end,
      UnitRace = function() return "SECRET", "SECRET" end,
    }, function()
      H.isNil(ns.Compat.playerClass())
      H.isNil(ns.Compat.playerRace())
    end)
    withGlobals({ UnitClass = false, UnitRace = false }, function()
      H.isNil(ns.Compat.playerClass())
      H.isNil(ns.Compat.playerRace())
    end)
    withGlobals({ UnitClass = function() error("boom") end }, function()
      H.isNil(ns.Compat.playerClass())
    end)
  end)

  H.it("negative control: a readable class file comes through", function()
    withGlobals({ issecretvalue = secretIs, UnitClass = function() return "Hunter", "HUNTER" end }, function()
      H.eq(ns.Compat.playerClass(), "HUNTER")
    end)
  end)

  H.it("no class means no filter and no error, in the planner too", function()
    H.isTrue(ns.QuestDB.classRaceOk(TAMING, { class = nil, race = nil }))
    local cands = { { step = { id = "x-a", kind = "accept", quest = TAMING }, index = 1 } }
    ns.Planner.dropOtherClass(cands, horde(10, nil, DUROTAR, 52, 43, { race = false }))
    H.eq(#cands, 1)
    H.eq(#ns.QuestDB.classOffers(horde(10, nil, DUROTAR, 52, 43)), 0)
    local ok, r = pcall(ns.Engine.resolve, hordeGuide(10, nil), horde(10, nil, DUROTAR, 52, 43), ns.Progress.newEmpty())
    H.isTrue(ok, tostring(r))
    H.notNil(r.current)
  end)
end)

H.describe("0.14.0 class quests: far ones are lines", function()
  H.it("a warrior at 20 in the Barrens gets a line for Speak with Ruga, not the step", function()
    local w = horde(20, "WARRIOR", BARRENS, 52.0, 30.0)
    local r = ns.Engine.resolve(hordeGuide(20, "WARRIOR"), w, ns.Progress.newEmpty())
    H.notNil(r.current)
    H.neq(r.current.quest, RUGA)
    H.notNil(r.classQuests, "class info missing")
    H.isFalse(r.classQuests.isCurrent)
    local line = ns.Display.classLine(r) or ""
    H.isTrue(line:find("Class quest available: Speak with Ruga in Orgrimmar", 1, true) ~= nil, line)
    H.isTrue((ns.Display.reminderLines(r) or ""):find("Speak with Ruga", 1, true) ~= nil)
    -- Chain head first: Ruga's Trial (1824, next of 1823) waits for Ruga.
    H.isFalse(line:find("Trial at the Field of Giants", 1, true) ~= nil, line)
  end)

  H.it("negative control: with Speak with Ruga done, Ruga's Trial is offered", function()
    local w = horde(20, "WARRIOR", DUROTAR, 52.0, 43.0, { completed = { [RUGA] = true } })
    local ids = {}
    local offers = ns.QuestDB.classOffers(w)
    for i = 1, #offers do
      ids[#ids + 1] = offers[i].quest
    end
    H.isTrue(contains(ids, 1824))
    H.isFalse(contains(ids, RUGA))
  end)

  H.it("negative control: with the zone done, the far class quest becomes the step", function()
    -- Elwynn at 30 is all grey: zone done, so a class quest may pull.
    local w = world({
      level = 30, class = "WARRIOR", race = "Human", faction = "Alliance",
      mapID = ELWYNN, x = 42.0, y = 65.0,
    })
    local g = ns.Registry.pickDefault({ faction = "Alliance", race = "Human", level = 30, class = "WARRIOR" })
    local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
    H.notNil(r.current)
    H.isTrue(r.classQuests and r.classQuests.isCurrent, "zone done did not promote the class quest")
    H.isTrue(ns.QuestDB.isClassQuest(r.current.quest))
    H.isTrue((r.whyPick or ""):find("Class quest:", 1, true) ~= nil, r.whyPick)
  end)

  H.it("an own-class step that is current carries the Class quest reason", function()
    local function tiny(quest)
      return {
        id = "test-140", title = "0.14.0", faction = "Horde", minLevel = 1, maxLevel = 60,
        steps = { {
          id = "t-a", kind = "accept", quest = quest, title = "Pick up", qlevel = 10,
          where = { mapID = DUROTAR, map = "Durotar", x = 52.0, y = 43.5, npc = "Giver" },
        } },
      }
    end
    local w = horde(10, "HUNTER", DUROTAR, 52.0, 43.0)
    local r = ns.Engine.resolve(tiny(TAMING), w, ns.Progress.newEmpty())
    H.eq(r.current and r.current.quest, TAMING)
    H.isTrue((r.whyPick or ""):find("Class quest", 1, true) ~= nil, tostring(r.whyPick))
    -- Negative control: an everyone quest carries no such reason.
    r = ns.Engine.resolve(tiny(788), w, ns.Progress.newEmpty())
    H.eq(r.current and r.current.quest, 788)
    H.isFalse((r.whyPick or ""):find("Class quest", 1, true) ~= nil, tostring(r.whyPick))
  end)
end)

H.describe("0.14.0 class quests: auto-accept", function()
  H.it("refuses another class's quest in every mode", function()
    local ok, why = ns.Automate.shouldAccept(TAMING, { route = true, mode = "all", class = "WARRIOR", race = "Orc" })
    H.isFalse(ok)
    H.eq(why, "class")
    ok, why = ns.Automate.shouldAccept(TAMING, { route = true, mode = "route", class = "HUNTER", race = "Tauren" })
    H.isFalse(ok)
    H.eq(why, "class")
  end)

  H.it("negative control: accepts it for an Orc hunter, and with no class known", function()
    local ok = ns.Automate.shouldAccept(TAMING, { route = true, mode = "route", class = "HUNTER", race = "Orc" })
    H.isTrue(ok)
    ok = ns.Automate.shouldAccept(TAMING, { route = true, mode = "route" })
    H.isTrue(ok)
  end)
end)

H.describe("0.14.0 class quests: fix round", function()
  local ORG = 1454

  local function fakeOffer(mapID, level)
    return {
      id = "fake-class-a", kind = "accept", quest = 6999999, title = "Far Trial", qlevel = level or 30,
      classQuest = true,
      where = { mapID = mapID, map = "Far Zone", x = 50.0, y = 50.0, npc = "Far Giver" },
    }
  end

  local function withOffers(offers, fn)
    local old = ns.QuestDB.classOffers
    ns.QuestDB.classOffers = function() return offers end
    local ok, err = pcall(fn)
    ns.QuestDB.classOffers = old
    if not ok then
      error(err, 0)
    end
  end

  local function elwynnDone()
    local w = world({
      level = 30, class = "WARRIOR", race = "Human", faction = "Alliance",
      mapID = ELWYNN, x = 42.0, y = 65.0,
    })
    local g = ns.Registry.pickDefault({ faction = "Alliance", race = "Human", level = 30, class = "WARRIOR" })
    return g, w
  end

  H.it("zone done, class quest on another continent: travel advice stays current, class quest is next", function()
    local g, w = elwynnDone()
    withOffers({ fakeOffer(ORG) }, function()
      local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
      H.notNil(r.current)
      H.isTrue(r.current.zoneDone or r.current.zoneAdvice, "zone-done advice should stay current")
      H.isFalse(r.classQuests.isCurrent)
      H.isTrue(r.next ~= nil and r.next.quest == 6999999, "class quest should be next")
    end)
  end)

  H.it("negative control: the same offer in the advised leg (same continent) becomes current", function()
    local g, w = elwynnDone()
    withOffers({ fakeOffer(1436) }, function()
      local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
      H.eq(r.current and r.current.quest, 6999999)
      H.isTrue(r.classQuests.isCurrent)
    end)
  end)

  H.it("best class step: same continent first, then nearest, then highest level", function()
    local w = horde(30, "WARRIOR", DUROTAR, 52.0, 43.0)
    local across = fakeOffer(ELWYNN, 50)
    local same = fakeOffer(ORG, 20)
    H.eq((ns.Planner.bestClassStep({ across, same }, w)), same)
  end)

  H.it("a hub whose only work is other-class quests is not advised", function()
    local w = horde(10, "WARRIOR", ELWYNN, 42.0, 65.0)
    local g = hordeGuide(10, "WARRIOR")
    local old = ns.QuestDB.classRaceOk
    ns.QuestDB.classRaceOk = function() return true end
    local unfiltered = ns.Planner.recommendZones(w, g, nil)
    ns.QuestDB.classRaceOk = function() return false end
    local none = ns.Planner.recommendZones(w, g, nil)
    ns.QuestDB.classRaceOk = old
    H.isTrue(#unfiltered > 0, "control: hubs exist when nothing is filtered")
    H.eq(#none, 0)
  end)

  -- fix/skip-cascade: a skip no longer frees the chain; a live offer does.
  H.it("a skipped predecessor still holds its chain until the Trial is offered", function()
    local w = horde(20, "WARRIOR", DUROTAR, 52.0, 43.0)
    local function ids(offers)
      local t = {}
      for i = 1, #offers do
        t[#t + 1] = offers[i].quest
      end
      return t
    end
    H.isFalse(contains(ids(ns.QuestDB.classOffers(w)), 1824), "control: Trial waits for Ruga")
    H.isFalse(contains(ids(ns.QuestDB.classOffers(w, { [RUGA] = true })), 1824), "skipped Ruga still holds the Trial")
    w.availableQuests = { { questID = 1824 } }
    H.isTrue(contains(ids(ns.QuestDB.classOffers(w, { [RUGA] = true })), 1824), "an offered Trial is listed")
  end)

  H.it("resetCaches rebuilds the class id list", function()
    local w = horde(20, "WARRIOR", DUROTAR, 52.0, 43.0)
    local before = #ns.QuestDB.classOffers(w)
    ns.QuestDB.resetCaches()
    H.eq(#ns.QuestDB.classOffers(w), before)
  end)

  H.it("automate reads class and race directly before any resolve", function()
    local saved = ns.lastWorld
    local oc, orc = ns.Compat.playerClass, ns.Compat.playerRace
    ns.lastWorld = { onQuest = {}, completed = {} } -- no class resolved yet
    ns.Compat.playerClass = function() return "WARRIOR" end
    ns.Compat.playerRace = function() return "Orc" end
    local ok, err = pcall(function()
      local ctx = ns.Automate.routeCtx(TAMING)
      H.eq(ctx.class, "WARRIOR")
      H.eq(ctx.race, "Orc")
    end)
    ns.Compat.playerClass, ns.Compat.playerRace = oc, orc
    ns.lastWorld = saved
    if not ok then
      error(err, 0)
    end
  end)
end)

-- 0.17.30 fix/class-faction: a level 1 dwarf priest in Coldridge Valley
-- was told "Class quest available: A Gently Shaken Gift in Orgrimmar"
-- (Winter Veil 8788, class mask 1490, races 0, starts in Orgrimmar).
H.describe("0.17.30 class quest hints respect faction", function()
  local DUN_MOROGH, UNDERCITY, STV = 1426, 1458, 1434
  local GIFT = 8788
  local UC_PRIEST, STV_PRIEST = 990001, 990002

  local function dwarfPriest(level, mapID, x, y)
    return world({
      level = level, class = "PRIEST", race = "Dwarf", faction = "Alliance",
      mapID = mapID, x = x, y = y,
    })
  end

  local function undeadPriest(level, mapID, x, y)
    return world({
      level = level, class = "PRIEST", race = "Scourge", faction = "Horde",
      mapID = mapID, x = x, y = y,
    })
  end

  local function offerIds(w)
    local t = {}
    local offers = ns.QuestDB.classOffers(w)
    for i = 1, #offers do
      t[#t + 1] = offers[i].quest
    end
    return t
  end

  -- A races-0 priest quest in `zone`, given by a real npc spawned there
  -- so makeStep finds a giver position.
  local function priestRow(title, zone, npc, level)
    return { title, level or 10, 1, 0, 16, zone, 0, 0, { npc }, nil, nil, { npc }, nil, nil, nil, nil, nil, nil, nil, 0 }
  end

  local function withRows(rows, fn)
    local Q = ns._QD.Q
    for id, row in pairs(rows) do
      Q[id] = row
    end
    ns.QuestDB.resetCaches()
    local ok, err = pcall(fn)
    for id in pairs(rows) do
      Q[id] = nil
    end
    ns.QuestDB.resetCaches()
    if not ok then
      error(err, 0)
    end
  end

  H.it("a class mask of 1 or 2 classes is a class quest, 3 or more is not", function()
    H.isTrue(ns.QuestDB.isClassMask(16), "priest")
    H.isTrue(ns.QuestDB.isClassMask(384), "mage + warlock")
    H.isFalse(ns.QuestDB.isClassMask(13), "warrior + hunter + rogue")
    H.isFalse(ns.QuestDB.isClassMask(1490), "six classes")
    H.isFalse(ns.QuestDB.isClassMask(0), "no mask")
    H.isTrue(ns.QuestDB.isClassQuest(8381), "2-bit mask 384 still a class quest")
    H.isTrue(ns.QuestDB.isClassQuest(81919), "2-bit mask 1028 still a class quest")
    H.isFalse(ns.QuestDB.isClassQuest(GIFT), "Winter Veil gift is not a class quest")
    H.isFalse(ns.QuestDB.isClassQuest(8767))
  end)

  H.it("a 3+ class quest still obeys classOk", function()
    H.isTrue(ns.QuestDB.classRaceOk(GIFT, { class = "PRIEST", race = "Dwarf" }))
    H.isFalse(ns.QuestDB.classRaceOk(GIFT, { class = "WARRIOR", race = "Dwarf" }))
  end)

  H.it("a new dwarf priest in Coldridge Valley gets no Gently Shaken Gift line", function()
    local w = dwarfPriest(1, DUN_MOROGH, 29.0, 71.0)
    H.isFalse(contains(offerIds(w), GIFT), "not a class offer")
    local g = ns.Registry.pickDefault({ faction = "Alliance", race = "Dwarf", level = 1, class = "PRIEST" })
    local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
    local line = ns.Display.classLine(r) or ""
    H.isFalse(line:find("Gently Shaken Gift", 1, true) ~= nil, line)
    H.isFalse(contains(shownQuests(r), GIFT))
  end)

  H.it("a races-0 priest quest in Undercity is dropped for a dwarf, kept for an undead", function()
    withRows({ [UC_PRIEST] = priestRow("Spec Undercity Priest", UNDERCITY, 5204) }, function()
      H.isTrue(contains(offerIds(undeadPriest(10, UNDERCITY, 60.0, 50.0)), UC_PRIEST), "undead keeps it")
      H.isFalse(contains(offerIds(dwarfPriest(10, DUN_MOROGH, 47.0, 52.0)), UC_PRIEST), "dwarf drops it")
      local old = ns.QuestDB.pickupFactionOk
      ns.QuestDB.pickupFactionOk = function() return true end
      local ok, err = pcall(function()
        H.isTrue(contains(offerIds(dwarfPriest(10, DUN_MOROGH, 47.0, 52.0)), UC_PRIEST),
          "negative control: without the faction guard the dwarf is offered it")
      end)
      ns.QuestDB.pickupFactionOk = old
      if not ok then
        error(err, 0)
      end
    end)
  end)

  H.it("negative control: with both guards off the dwarf priest is offered the gift", function()
    local oldMask, oldFac = ns.QuestDB.isClassMask, ns.QuestDB.pickupFactionOk
    -- 0.17.59: the gift (8788) is also on Questie's blacklist (ns._QD.HID),
    -- so that exclusion is turned off here too.
    local oldHidden = ns.QuestDB.isQuestieHidden
    ns.QuestDB.isClassMask = function(mask) return (tonumber(mask) or 0) ~= 0 end
    ns.QuestDB.pickupFactionOk = function() return true end
    ns.QuestDB.isQuestieHidden = function() return false end
    ns.QuestDB.resetCaches()
    local ok, err = pcall(function()
      -- 0.17.39: the gift is a Winter Veil quest, so Christmas Day with the
      -- holiday on the calendar, or the event gate would hide it first.
      local w = dwarfPriest(1, DUN_MOROGH, 29.0, 71.0)
      w.events, w.today = { ["Winter Veil"] = true }, { month = 12, day = 25 }
      H.isTrue(contains(offerIds(w), GIFT))
    end)
    ns.QuestDB.isClassMask, ns.QuestDB.pickupFactionOk = oldMask, oldFac
    ns.QuestDB.isQuestieHidden = oldHidden
    ns.QuestDB.resetCaches()
    if not ok then
      error(err, 0)
    end
  end)

  H.it("a races-0 priest quest in Stranglethorn is kept for both", function()
    withRows({ [STV_PRIEST] = priestRow("Spec Stranglethorn Priest", STV, 2496, 32) }, function()
      H.isTrue(contains(offerIds(undeadPriest(32, UNDERCITY, 60.0, 50.0)), STV_PRIEST), "undead keeps it")
      H.isTrue(contains(offerIds(dwarfPriest(32, DUN_MOROGH, 47.0, 52.0)), STV_PRIEST), "dwarf keeps it")
    end)
  end)

  H.it("the quest row's own zone wins over the placed giver's zone", function()
    local ROW_STV, ROW_NOZONE = 990003, 990004
    local function row(zone)
      return { "Spec Zone Priest", 30, 1, 255, 16, zone, 0, 0, { 1 }, nil, nil, { 1 }, nil, nil, nil, nil, nil, nil, nil, 0 }
    end
    local westfall = { where = { mapID = 1436 } }
    local horde = { faction = "Horde" }
    withRows({ [ROW_STV] = row(STV), [ROW_NOZONE] = row(0) }, function()
      H.isTrue(ns.QuestDB.pickupFactionOk(ROW_STV, westfall, horde), "row zone Stranglethorn, giver in Westfall: kept")
      H.isFalse(ns.QuestDB.pickupFactionOk(ROW_NOZONE, westfall, horde), "no row zone falls back to Westfall: dropped")
    end)
  end)

  H.it("home zones: capitals and starting zones only, contested infers nothing", function()
    H.eq(ns.QuestDB.homeFaction(1454), "Horde", "Orgrimmar")
    H.eq(ns.QuestDB.homeFaction(1426), "Alliance", "Dun Morogh")
    H.eq(ns.QuestDB.homeFaction(STV), nil, "Stranglethorn")
    H.eq(ns.QuestDB.homeFaction(nil), nil)
  end)
end)
