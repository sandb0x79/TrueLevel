-- feat/skip-zone: Gregg's level 35 priest is done with Arathi Highlands and
-- wants the whole zone off the route until he puts it back (/tl skipzone,
-- the right-click menu, TrueLevelCharDB.skippedZones). Every place that
-- offers route work asks Planner.skippedZoneOf or Planner.zoneIsSkipped.
local H = arg.harness
local ns = TrueLevel
local P, E = ns.Planner, ns.Engine
local root = _G.TrueLevelRoot or "."

local HILLSBRAD, ARATHI, DESOLACE = 1424, 1417, 1443
local STONES = 651 -- Stones of Binding, Arathi
local PLAGUE = 659 -- picked up in Southshore, sends you to Arathi
local WORK, WORK2 = 999701, 999702 -- no DB row: objective unknown
local SUBZONE = 990417 -- a made-up map inside Arathi
local SOUTHSHORE = { mapID = HILLSBRAD, map = "Hillsbrad Foothills", x = 50.2, y = 58.7 }
local REFUGE = { mapID = ARATHI, map = "Arathi Highlands", x = 46, y = 47, npc = "Refuge giver" }

-- Fresh saved data and the real App and slash handler; `world` is what
-- App:capture returns. fn gets { printed, resolve, run }.
local function live(world, guide, fn)
  local saved = { acc = TrueLevelAccountDB, nsAcc = ns.accountDB, char = TrueLevelCharDB, nsChar = ns.charDB,
    last = ns.lastResult, lastWorld = ns.lastWorld, slash = ns.Slash, list = _G.SlashCmdList, app = ns.App,
    print = ns.print, parent = ns.Compat.mapParentID, best = ns.Compat.bestMapForPlayer, version = ns.version }
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  TrueLevelCharDB = ns.Progress.defaultsChar()
  ns.charDB = TrueLevelCharDB
  ns.Settings.set("efficiencyMode", "maxxp")
  ns.Settings.set("overLevel", 3)
  ns.lastResult, ns.lastWorld = nil, world
  ns.Compat.mapParentID = function(id)
    if id == SUBZONE then
      return ARATHI
    end
    return saved.parent(id)
  end
  ns.Compat.bestMapForPlayer = function()
    return world.mapID
  end
  local t = { printed = {} }
  local ok, err = pcall(function()
    ns.App = nil
    assert(loadfile(root .. "/TrueLevel.lua"))("TrueLevel", ns)
    ns.App.captureWorld = function()
      return world, guide
    end
    ns.App.capture = ns.App.captureWorld
    ns.App.activeGuide = function()
      return guide
    end
    ns.print = function(s)
      t.printed[#t.printed + 1] = s
    end
    _G.SlashCmdList = {}
    ns.Slash = nil
    assert(loadfile(root .. "/Slash.lua"))()
    t.run = function(cmd)
      t.printed = {}
      _G.SlashCmdList.TRUELEVEL(cmd)
      return table.concat(t.printed, "\n")
    end
    t.resolve = function()
      return E.resolve(guide, world, ns.Progress.forGuide(guide.id))
    end
    ns.App:resolve("test")
    fn(t)
  end)
  TrueLevelAccountDB, ns.accountDB = saved.acc, saved.nsAcc
  TrueLevelCharDB, ns.charDB = saved.char, saved.nsChar
  ns.lastResult, ns.lastWorld = saved.last, saved.lastWorld
  ns.Slash, _G.SlashCmdList, ns.App = saved.slash, saved.list, saved.app
  ns.print, ns.version = saved.print, saved.version
  ns.Compat.mapParentID, ns.Compat.bestMapForPlayer = saved.parent, saved.best
  if not ok then
    error(err, 0)
  end
end

local function priest(at, extra)
  local f = { level = 35, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = at.mapID, zone = at.map, x = at.x, y = at.y, completed = {}, onQuest = {} }
  for k, v in pairs(extra or {}) do
    f[k] = v
  end
  return ns.Snapshot.fromTest(f)
end

local function open()
  return { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 1 } } }
end

local function step(id, kind, quest, where, extra)
  local s = { id = id, kind = kind, quest = quest, title = id, qlevel = 35, where = where }
  for k, v in pairs(extra or {}) do
    s[k] = v
  end
  return s
end

-- Not a product guide, so the quest DB adds nothing to it.
local function tiny(steps)
  return { id = "skip-zone", title = "Skip zone", faction = "Alliance", minLevel = 1, maxLevel = 60, steps = steps }
end

local function real()
  return ns.Registry.get("alliance-30-45")
end

local function mapOf(st)
  return st and st.where and P.zoneMapID(st.where.mapID)
end

-- Every step a result offers anywhere in the window.
local function offered(r)
  local out = {}
  local function add(st, from)
    if st then
      out[#out + 1] = { step = st, from = from }
    end
  end
  add(r.current, "current")
  add(r.next, "next")
  add(r.crowd and r.crowd.alternate, "crowd")
  add(r.train and r.train.step, "train")
  add(r.bindHint and r.bindHint.step, "bind")
  for _, key in ipairs({ "pickups", "later", "away" }) do
    for i = 1, #(r[key] or {}) do
      add(r[key][i], key)
    end
  end
  for i = 1, #(r.classQuests and r.classQuests.steps or {}) do
    add(r.classQuests.steps[i], "class")
  end
  return out
end

local function countIn(r, zone)
  local n, where = 0, ""
  local all = offered(r)
  for i = 1, #all do
    if mapOf(all[i].step) == zone then
      n = n + 1
      where = where .. " " .. all[i].from .. ":" .. tostring(all[i].step.id)
    end
  end
  return n, where
end

local function has(r, id)
  local all = offered(r)
  for i = 1, #all do
    if all[i].step.id == id then
      return true
    end
  end
  return false
end

local function contains(text, want)
  H.isTrue(tostring(text):find(want, 1, true) ~= nil, "wanted '" .. want .. "' in: " .. tostring(text))
end

H.describe("feat/skip-zone: the real 30-45 guide with Arathi skipped", function()
  for _, at in ipairs({ SOUTHSHORE, REFUGE }) do
    H.it("standing in " .. at.map .. ": nothing in Arathi is offered; restoring brings it back", function()
      live(priest(at, { onQuest = { [STONES] = open() } }), real(), function(t)
        local before = t.resolve()
        H.isTrue(countIn(before, ARATHI) > 0, "control: Arathi work is offered")
        local id, nextId = before.current.id, before.next and before.next.id
        t.run("skipzone arathi highlands")
        local r = t.resolve()
        local n, where = countIn(r, ARATHI)
        H.eq(n, 0, "still offered:" .. where)
        H.notNil(r.current, "the route goes on elsewhere")
        H.neq(r.current.quest, STONES)
        H.isNil(ns.Progress.forGuide(real().id).skippedQuests[STONES], "the log quest itself is not skipped")
        H.isFalse(has(r, "a30-659-a"), "Hints of a New Plague? leads to Arathi")
        t.run("unskipzone arathi")
        r = t.resolve()
        H.eq(r.current.id, id)
        H.eq(r.next and r.next.id, nextId)
      end)
    end)
  end

  H.it("holds on another guide, and an old save without the table loads", function()
    live(priest(SOUTHSHORE), real(), function(t)
      t.run("skipzone arathi")
      local other = ns.Registry.get("alliance-45-60")
      local n, where = countIn(E.resolve(other, priest(REFUGE), ns.Progress.forGuide(other.id)), ARATHI)
      H.eq(n, 0, where)
      -- A reload keeps it.
      ns.Progress.load()
      H.isTrue(ns.charDB.skippedZones[ARATHI])
      -- An old save has no such table.
      TrueLevelCharDB = { schema = 1, guides = {} }
      ns.Progress.load()
      H.isNil(next(ns.charDB.skippedZones))
      ns.charDB.skippedZones = nil
      H.notNil(E.resolve(real(), priest(REFUGE), ns.Progress.newEmpty()).current)
      ns.Progress.setZoneSkipped(ARATHI, true)
      H.isTrue(ns.Progress.skippedZones()[ARATHI])
    end)
  end)
end)

H.describe("feat/skip-zone: which steps leave", function()
  H.it("every kind of step in the zone, and a subzone map counts as the zone", function()
    live(priest(SOUTHSHORE, { onQuest = { [WORK] = open() } }), tiny({}), function()
      ns.charDB.skippedZones[ARATHI] = true
      local sub = { mapID = SUBZONE, x = 10, y = 10 }
      for _, kind in ipairs({ "accept", "complete", "use", "turnin", "goto", "taxi", "bind", "train", "vendor", "buy" }) do
        for _, where in ipairs({ REFUGE, sub }) do
          local cands = { { step = step("in", kind, WORK, where) }, { step = step("out", kind, WORK, SOUTHSHORE) } }
          local list = P.dropSkippedZones(cands, priest(SOUTHSHORE, { onQuest = { [WORK] = open() } }))
          H.eq(#cands, 1, kind)
          H.eq(cands[1].step.id, "out")
          H.eq(list[1].mapID, ARATHI)
        end
      end
    end)
  end)

  H.it("a pickup elsewhere leaves when its objective is known to be there; unknown stays", function()
    live(priest(SOUTHSHORE), tiny({}), function()
      ns.charDB.skippedZones[ARATHI] = true
      local w = priest(SOUTHSHORE)
      H.eq(P.skippedZoneOf(step("a", "accept", PLAGUE, SOUTHSHORE), w), ARATHI)
      H.isNil(P.skippedZoneOf(step("a", "accept", WORK, SOUTHSHORE), w))
    end)
  end)

  H.it("exempt: a live NPC, a running timer and an escort in progress", function()
    local turnin = step("t", "turnin", STONES, REFUGE)
    local done = { complete = true, objectives = {} }
    live(priest(REFUGE), tiny({ turnin }), function()
      ns.charDB.skippedZones[ARATHI] = true
      local function current(extra)
        local r = E.resolve(tiny({ turnin }), priest(REFUGE, extra), ns.Progress.newEmpty())
        return r.current and r.current.id
      end
      H.isTrue(current({ onQuest = { [STONES] = done } }) ~= "t", "control: the turn-in is off")
      H.eq(current({ onQuest = { [STONES] = done }, dialogQuestID = STONES }), "t", "its NPC is talking to you")
      local w = priest(REFUGE, { onQuest = { [STONES] = done } })
      w.questTimers = { [STONES] = 90 }
      local r = E.resolve(tiny({ turnin }), w, ns.Progress.newEmpty())
      H.eq(r.current and r.current.id, "t", "its timer runs")
      H.isTrue(r.current.timed)
      local ESCORT = 660
      r = E.resolve(tiny({ turnin }), priest(REFUGE, { onQuest = { [ESCORT] = open() } }), ns.Progress.newEmpty())
      H.isTrue(r.current ~= nil and r.current.escort == true, "the escort keeps its step")
    end)
  end)
end)

H.describe("feat/skip-zone: everything that offers route work agrees", function()
  H.it("zone advice never names a skipped zone", function()
    live(priest(SOUTHSHORE), tiny({}), function()
      local w = priest(SOUTHSHORE)
      local first = P.recommendZones(w, real())[1].mapID
      ns.charDB.skippedZones[first] = true
      local recs = P.recommendZones(w, real())
      H.isTrue(#recs > 0)
      for i = 1, #recs do
        H.neq(recs[i].mapID, first)
      end
      H.neq(P.zoneAdviceStep(w, real()).where.mapID, first)
    end)
  end)

  H.it("standing in it, the zone reads skipped, not done", function()
    live(priest(REFUGE), tiny({}), function()
      ns.charDB.skippedZones[ARATHI] = true
      local r = E.resolve(tiny({ step("a", "accept", WORK, REFUGE) }), priest(REFUGE), ns.Progress.newEmpty())
      H.eq(r.current.title, "Arathi Highlands skipped")
      H.neq(mapOf(r.current), ARATHI)
    end)
  end)

  H.it("trainer, vendor, hearth bind and quest vendor", function()
    live(priest(REFUGE), tiny({}), function()
      local w = priest(REFUGE)
      local spots = { [ARATHI] = { mapID = ARATHI, x = 46, y = 46 } }
      H.notNil(ns.Trainer.pickSpot(w, spots, nil))
      H.notNil(ns.Vendor.nearestSpot("food", ARATHI, w))
      local cands = {}
      for i = 1, 6 do
        cands[i] = { step = step("c" .. i, "accept", WORK + i, { mapID = ARATHI, x = 46, y = 46.5 }) }
      end
      H.notNil(ns.Travel.bindSuggestion(w, ns.Progress.newEmpty(), cands, ARATHI), "control: bind")
      ns.charDB.skippedZones[ARATHI] = true
      H.isNil(ns.Trainer.pickSpot(w, spots, nil))
      H.isNil(ns.Vendor.nearestSpot("food", ARATHI, w))
      H.isNil(ns.Travel.bindSuggestion(w, ns.Progress.newEmpty(), cands, ARATHI))
      -- The same item sold in two zones: the vendor outside the skipped one.
      local item, zone
      for id, row in pairs(ns._QD.V) do
        local best = ns.QuestDB.pickVendor(id, w)
        for i = 1, #(best and row[3] or {}) do
          local v = row[3][i]
          if ns.QuestDB.vendorFactionOk(v[6], w.faction) and P.zoneMapID(v[3]) ~= P.zoneMapID(best.where.mapID) then
            item, zone = id, P.zoneMapID(best.where.mapID)
          end
        end
        if item then
          break
        end
      end
      H.notNil(item, "an item sold in two zones")
      ns.charDB.skippedZones = { [zone] = true }
      H.neq(P.zoneMapID(ns.QuestDB.pickVendor(item, w).where.mapID), zone)
    end)
  end)

  H.it("class offers in the zone are left out and counted", function()
    live(priest(SOUTHSHORE), real(), function()
      local saved = ns.QuestDB.classOffers
      ns.QuestDB.classOffers = function()
        return { step("cls", "accept", WORK, REFUGE), step("cls2", "accept", WORK2, SOUTHSHORE) }
      end
      ns.charDB.skippedZones[ARATHI] = true
      local list = {}
      local ok, out = pcall(P.classOffers, priest(SOUTHSHORE), ns.Progress.newEmpty(), {}, real(), list)
      ns.QuestDB.classOffers = saved
      H.isTrue(ok, tostring(out))
      H.eq(#out, 1)
      H.eq(out[1].id, "cls2")
      H.eq(list[1].quests, 1)
    end)
  end)

  H.it("the engine's guide-order fallback walks past it", function()
    local steps = { step("ara", "accept", WORK, REFUGE), step("ara2", "accept", WORK2, REFUGE),
      step("hills", "accept", WORK + 5, SOUTHSHORE), step("ara3", "accept", WORK + 6, REFUGE) }
    live(priest(SOUTHSHORE), tiny(steps), function()
      ns.charDB.skippedZones[ARATHI] = true
      local saved = P.plan
      P.plan = function(...)
        local plan = saved(...)
        plan.current, plan.index, plan.next = nil, nil, nil
        return plan
      end
      local ok, r = pcall(E.resolve, tiny(steps), priest(SOUTHSHORE), ns.Progress.newEmpty())
      P.plan = saved
      H.isTrue(ok, tostring(r))
      H.eq(r.current and r.current.id, "hills")
      H.isNil(r.next)
      -- No map yet (loading screen): no plan at all, the same rule.
      local w = priest(SOUTHSHORE)
      w.mapID = nil
      r = E.resolve(tiny(steps), w, ns.Progress.newEmpty())
      H.eq(r.current and r.current.id, "hills")
    end)
  end)

  H.it("Previous neither pins a step there nor keeps one pinned", function()
    local steps = { step("ara", "goto", nil, REFUGE), step("hills", "accept", WORK, SOUTHSHORE) }
    live(priest(SOUTHSHORE), tiny(steps), function()
      local p = ns.Progress.newEmpty()
      E.previous(tiny(steps), priest(SOUTHSHORE), p, steps[2])
      H.eq(p.pinnedStepId, "ara", "control")
      ns.charDB.skippedZones[ARATHI] = true
      H.eq(E.resolve(tiny(steps), priest(SOUTHSHORE), p).current.id, "hills")
      H.isNil(p.pinnedStepId)
      E.previous(tiny(steps), priest(SOUTHSHORE), p, steps[2])
      H.isNil(p.pinnedStepId)
    end)
  end)

  H.it("/tl avail says zone skipped, and auto-accept leaves the pickup alone", function()
    live(priest(REFUGE), real(), function(t)
      t.run("skipzone arathi")
      local out = t.run("avail")
      contains(out, "offered: (none)")
      contains(out, "(zone skipped)")
      ns.lastWorld = priest(REFUGE)
      H.isTrue(ns.Automate.routeCtx(STONES, {}).skipped, "like a skipped quest")
      t.run("unskipzone arathi")
      ns.lastWorld = priest(REFUGE)
      H.isTrue(not ns.Automate.routeCtx(STONES, {}).skipped, "control")
      H.isNil(t.run("avail"):find("zone skipped", 1, true))
    end)
  end)

  H.it("a flight through or into it is still advised", function()
    live(priest(SOUTHSHORE), tiny({}), function()
      local w = priest(REFUGE)
      local saved = ns.Travel.flightPlan
      ns.Travel.flightPlan = function()
        return { seconds = 60, runSeconds = 600, node = "Southshore", origin = "Refuge Pointe",
          originWhere = REFUGE, nodeWhere = SOUTHSHORE }
      end
      ns.charDB.skippedZones[ARATHI] = true
      local ok, adv = pcall(P.travelAdvice, w, step("a", "accept", WORK, SOUTHSHORE), {})
      ns.Travel.flightPlan = saved
      H.isTrue(ok, tostring(adv))
      H.eq(adv and adv.kind, "taxi")
      H.eq(adv.origin, "Refuge Pointe")
    end)
  end)
end)

H.describe("feat/skip-zone: an emptied route", function()
  H.it("says so in plain words, keeps the Skipped line and does not change bracket", function()
    local guide = tiny({ step("ara", "accept", WORK, REFUGE) })
    live(priest(SOUTHSHORE), guide, function(t)
      local advice, nextGuide = P.zoneAdviceStep, ns.Registry.nextGuide
      P.zoneAdviceStep = function()
        return nil, {}
      end
      local asked = false
      ns.Registry.nextGuide = function()
        asked = true
      end
      local ok, err = pcall(function()
        t.run("skipzone arathi")
        local r = ns.lastResult
        H.isTrue(r.done)
        H.isFalse(asked, "no bracket hand-off")
        local rows = ns.Display.windowModel(r, priest(SOUTHSHORE), { guide = guide, progress = ns.Progress.forGuide(guide.id) })
        local text = {}
        for i = 1, #rows do
          text[rows[i].key] = rows[i].text
        end
        H.eq(text.body, "Nothing left on your route. Skipped zones: Arathi Highlands")
        H.eq(text.skipped, "Skipped (1)")
        contains(t.run("why"), "Zone skipped: Arathi Highlands (1 quest)")
        -- Negative control: a finished guide with a skipped zone it never used.
        r = E.resolve(tiny({}), priest(SOUTHSHORE), ns.Progress.newEmpty())
        H.eq(ns.Display.windowModel(r, priest(SOUTHSHORE), { guide = guide })[2].text, "This guide is complete.")
      end)
      P.zoneAdviceStep, ns.Registry.nextGuide = advice, nextGuide
      if not ok then
        error(err, 0)
      end
    end)
  end)
end)

H.describe("feat/skip-zone: the commands", function()
  H.it("/tl skipzone alone takes the shown step's zone, else the player's", function()
    live(priest(SOUTHSHORE), tiny({ step("ara", "accept", WORK, REFUGE), step("hills", "accept", WORK2, SOUTHSHORE) }), function(t)
      ns.lastResult = { current = step("ara", "accept", WORK, REFUGE) }
      H.eq(t.run("skipzone"),
        "Skipping Arathi Highlands: its quests are off your route. /tl unskipzone Arathi Highlands brings it back.")
      H.isTrue(ns.charDB.skippedZones[ARATHI])
      H.eq(ns.lastResult.current.id, "hills", "re-planned at once")
      H.eq(t.run("skipzone ARATHI"),
        "Arathi Highlands is already skipped. /tl unskipzone Arathi Highlands brings it back.")
      ns.lastResult = {}
      t.run("skipzone")
      H.isTrue(ns.charDB.skippedZones[HILLSBRAD], "the player's zone")
      -- On a taxi: the zone of the step after landing.
      ns.lastResult = { current = { inFlight = true, where = REFUGE }, next = step("d", "accept", WORK, { mapID = DESOLACE }) }
      H.eq(ns.App:zoneToSkip(), DESOLACE)
    end)
  end)

  H.it("a unique prefix works; an ambiguous or unknown name changes nothing", function()
    live(priest(SOUTHSHORE), real(), function(t)
      H.eq(t.run("skipzone s"),
        '"s" fits several zones: Searing Gorge, Silithus, Silverpine Forest, Stonetalon Mountains, Stormwind City, '
        .. "Stranglethorn Vale, Swamp of Sorrows. Type more of the name.")
      H.eq(t.run("skipzone narnia"), 'No zone called "narnia".')
      H.isNil(next(ns.charDB.skippedZones))
      t.run("skipzone barrens")
      H.isTrue(ns.charDB.skippedZones[1413], "The Barrens")
      H.eq(t.run("unskipzone desolace"), '"desolace" is not a skipped zone. /tl unskipzone lists them.')
      H.eq(t.run("unskipzone"), "Skipped zones: The Barrens. /tl unskipzone <name> puts one back.")
      H.eq(t.run("unskipzone the b"), "The Barrens is back on your route. /tl skipzone The Barrens skips it again.")
      H.eq(t.run("unskipzone"), "No zones skipped.")
      local help = t.run("help")
      contains(help, "/tl skipzone")
      contains(help, "/tl unskipzone")
    end)
  end)

  H.it("the Skipped list shows zones first and restores one like a quest", function()
    live(priest(SOUTHSHORE), real(), function(t)
      ns.Progress.forGuide(real().id).skippedQuests[STONES] = true
      t.run("skipzone tanaris")
      H.eq(ns.Display.skippedLine(ns.Progress.forGuide(real().id), real(), nil), "Skipped (2)")
      contains(t.run("skipped"), "1. Tanaris (whole zone)")
      t.run("unskip 1")
      H.isNil(next(ns.charDB.skippedZones))
      H.isTrue(ns.Progress.forGuide(real().id).skippedQuests[STONES], "the quest skip stays")
    end)
  end)

  H.it("/tl undo takes back the zone when it is the last skip, and only then", function()
    live(priest(SOUTHSHORE), real(), function(t)
      local p = ns.Progress.forGuide(real().id)
      E.skip(p, { id = "x", kind = "accept", quest = STONES }, real())
      t.run("skipzone tanaris")
      H.isTrue(ns.App:undoVisible(), "the Undo button shows")
      H.eq(t.run("undo"), "Tanaris is back on your route. /tl skipzone Tanaris skips it again.")
      H.isNil(next(ns.charDB.skippedZones))
      H.isTrue(p.skippedQuests[STONES], "the older quest skip stays")
      -- Restored by name: its undo record goes too, so undo reaches the quest.
      t.run("skipzone tanaris")
      t.run("unskipzone tanaris")
      t.run("undo")
      H.isNil(p.skippedQuests[STONES])
    end)
  end)

  H.it("/tl why names the zone; /tl reset clears it like skipped quests", function()
    live(priest(REFUGE), real(), function(t)
      H.isNil(t.run("why"):find("Zone skipped", 1, true))
      t.run("skipzone arathi")
      H.isTrue(t.run("why"):find("Zone skipped: Arathi Highlands %(%d+ quests%)") ~= nil, "named")
      t.run("reset")
      H.isNil(next(ns.charDB.skippedZones))
    end)
  end)

  H.it("a profile string carries skipped zones", function()
    live(priest(SOUTHSHORE), real(), function(t)
      t.run("skipzone arathi")
      local s = ns.Profile.export()
      ns.charDB.skippedZones = {}
      local ok, msg = ns.Profile.import(s)
      H.isTrue(ok, msg)
      contains(msg, "1 skipped zone")
      H.isTrue(ns.charDB.skippedZones[ARATHI])
      local body = "z=1417,424242"
      local data = ns.Profile.decode(ns.Profile.PREFIX .. body .. "*" .. ns.Profile.checksum(body))
      H.eq(data.ignored, 1, "an unknown zone is dropped")
    end)
  end)
end)
