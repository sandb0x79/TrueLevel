local H = arg.harness
local ns = TrueLevel
local root = TrueLevelRoot or "."

local WESTFALL, REDRIDGE, DUST, IRONFORGE = 1436, 1433, 1445, 1455

-- Swap globals for one test and always restore them. NIL removes one.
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
  local prevChar, prevAcc, prevResult = ns.charDB, ns.accountDB, ns.lastResult
  local ok, err = pcall(fn)
  for k, s in pairs(saved) do
    _G[k] = s.v
  end
  ns.charDB, ns.accountDB, ns.lastResult = prevChar, prevAcc, prevResult
  if not ok then
    error(err, 0)
  end
end

local function freshDBs()
  ns.charDB = ns.Progress.defaultsChar()
  ns.accountDB = ns.Progress.defaultsAccount()
end

local function loadInto(rel)
  local chunk = assert(loadfile(root .. "/" .. rel))
  return chunk()
end

local function guide(steps)
  return { id = "test-090", title = "0.9.0", faction = "Alliance", minLevel = 1, maxLevel = 60, steps = steps }
end

-- Fake frames for the UI modules: every unknown method is a no-op.
local created = {}
local function fakeFrame(kind, name, parent, template)
  local f = { kind = kind, name = name, template = template, attrs = {}, shown = true }
  f.SetAttribute = function(self, k, v) self.attrs[k] = v end
  f.Show = function(self) self.shown = true end
  f.Hide = function(self) self.shown = false end
  f.IsShown = function(self) return self.shown end
  f.SetCooldown = function(self, s, d) self.cd = { s, d } end
  f.GetWidth = function() return 16 end
  f.GetFrameLevel = function() return 1 end
  f.CreateTexture = function()
    return setmetatable({}, { __index = function() return function() end end })
  end
  created[#created + 1] = f
  return setmetatable(f, { __index = function() return function() end end })
end

-- Travel legs ----------------------------------------------------------

local function withRedridgeFar(fn)
  local base = C_Map.GetWorldPosFromMapPos
  local map = {}
  for k, v in pairs(C_Map) do
    map[k] = v
  end
  map.GetWorldPosFromMapPos = function(mapID, pos)
    local a, v = base(mapID, pos)
    if mapID == REDRIDGE then
      return a, { x = v.x + 8000, y = v.y }
    end
    return a, v
  end
  with({ C_Map = map }, fn)
end

local function redridgeStep()
  return {
    id = "t-rr", kind = "goto", title = "Lakeshire", qlevel = 20,
    where = { mapID = REDRIDGE, map = "Redridge Mountains", x = 30, y = 60, npc = "Lakeshire" },
  }
end

local function westfallWorld(extra)
  local f = {
    level = 20, class = "WARRIOR", race = "Human", faction = "Alliance",
    mapID = WESTFALL, zone = "Westfall", x = 56, y = 52,
    knownTaxi = { ["sentinel hill"] = true, ["lakeshire"] = true },
  }
  for k, v in pairs(extra or {}) do
    f[k] = v
  end
  return ns.Snapshot.fromTest(f)
end

H.describe("0.9.0 travel legs: fly", function()
  H.it("a fly leg captions walk > fly > step and aims the arrow at the origin master", function()
    withRedridgeFar(function()
      local r = ns.Engine.resolve(guide({ redridgeStep() }), westfallWorld(), ns.Progress.newEmpty())
      H.notNil(r.travel)
      H.eq(r.travel.kind, "taxi")
      H.eq(#r.travel.legs, 3)
      H.eq(r.travel.caption, "Walk to flight master Sentinel Hill > Fly to Lakeshire > Run to Lakeshire (about 6 min vs 18 min running)")
      H.eq(ns.Display.travelLine(r), r.travel.caption)
      local aim = ns.Travel.arrowStep(r, westfallWorld())
      H.eq(aim.where.mapID, WESTFALL)
      H.eq(aim.where.x, 56.6)
      H.eq(aim.where.y, 52.6)
      H.isTrue(aim.travelCaption:find("Fly to Lakeshire", 1, true) ~= nil)
    end)
  end)

  H.it("negative control: no travel leg keeps the arrow on the step and no caption", function()
    local w = westfallWorld({ knownTaxi = {} })
    local r = ns.Engine.resolve(guide({ redridgeStep() }), w, ns.Progress.newEmpty())
    H.isNil(r.travel)
    H.isNil(ns.Display.travelLine(r))
    H.eq(ns.Travel.arrowStep(r, w), r.current)
  end)
end)

H.describe("0.9.0 flight map marks the destination node", function()
  H.it("classic TaxiFrame: the button in the destination's slot", function()
    loadInto("UI/FlightMarker.lua")
    local b2 = fakeFrame("Button", "TaxiButton2")
    with({
      FlightMapFrame = NIL,
      TaxiFrame = fakeFrame("Frame", "TaxiFrame"),
      TaxiButton1 = fakeFrame("Button", "TaxiButton1"),
      TaxiButton2 = b2,
      NumTaxiNodes = function() return 2 end,
      TaxiNodeName = function(i) return i == 1 and "Sentinel Hill, Westfall" or "Lakeshire, Redridge" end,
      TaxiNodeGetType = function(i) return i == 1 and "CURRENT" or "REACHABLE" end,
      C_TaxiMap = NIL,
    }, function()
      H.eq(ns.FlightMarker.findTarget("Lakeshire"), b2)
      H.isNil(ns.FlightMarker.findTarget("Darkshire"), "negative control: unknown node marks nothing")
    end)
  end)

  H.it("Mainline FlightMapFrame pins win over TaxiFrame", function()
    local pinA = { taxiNodeData = { name = "Sentinel Hill, Westfall", nodeID = 2 } }
    local pinB = { taxiNodeData = { name = "Lakeshire, Redridge", nodeID = 5 } }
    local fmap = fakeFrame("Frame", "FlightMapFrame")
    fmap.EnumeratePinsByTemplate = function(_, template)
      local list = template == "FlightMap_FlightPointPinTemplate" and { pinA, pinB } or {}
      local i = 0
      return function()
        i = i + 1
        return list[i]
      end
    end
    with({ FlightMapFrame = fmap, TaxiFrame = NIL }, function()
      local target, via = ns.FlightMarker.findTarget("Lakeshire")
      H.eq(target, pinB)
      H.eq(via, "flightmap")
      H.isNil(ns.FlightMarker.destination({ travel = { kind = "hearth" } }), "negative control: no fly leg, no node")
    end)
  end)
end)

-- Hearth: Gregg's Lost Point case ----------------------------------------

-- Level 34 at Lost Point (36.1, 54.2) after The Deserters; next is Morgan
-- Stern in Theramore. Bound at the Theramore Isle inn (learned coords).
local function lostPoint(extra)
  local f = {
    level = 34, class = "WARRIOR", race = "Human", faction = "Alliance",
    mapID = DUST, zone = "Dustwallow Marsh", x = 36.1, y = 54.2,
    bindZone = "Theramore Isle", bindMapID = DUST, bindX = 66.6, bindY = 45.2,
    hearthReady = true, hearthWait = 0,
  }
  for k, v in pairs(extra or {}) do
    f[k] = v
  end
  return ns.Snapshot.fromTest(f)
end

local function sternStep()
  return {
    id = "t-stern", kind = "goto", title = "Talk to Morgan Stern", qlevel = 34,
    where = { mapID = DUST, map = "Dustwallow Marsh", x = 67.9, y = 48.0, npc = "Morgan Stern" },
  }
end

H.describe("0.9.0 hearth leg: Lost Point -> Theramore (same zone)", function()
  H.it("bound in Theramore and ready: Hearth leg, arrow caption and button", function()
    local w = lostPoint()
    local r = ns.Engine.resolve(guide({ sternStep() }), w, ns.Progress.newEmpty())
    H.notNil(r.travel, "no travel advice, why=" .. tostring(r.whyPick))
    H.eq(r.travel.kind, "hearth")
    H.eq(r.travel.caption, "Hearth to Theramore Isle > Go to Talk to Morgan Stern")
    local aim = ns.Travel.arrowStep(r, w)
    H.isTrue(aim.travelCaption:match("^Hearth to Theramore Isle %(%d+ yd run%)$") ~= nil, aim.travelCaption)
    H.eq(aim.where.x, 67.9, "a hearth leg keeps the arrow on the destination")
    loadInto("UI/HearthButton.lua")
    H.isTrue(ns.HearthButton.wanted(r))
  end)

  H.it("negative control: 46 min of cooldown runs, with no hint", function()
    local w = lostPoint({ hearthReady = false, hearthWait = 46 * 60 })
    local r = ns.Engine.resolve(guide({ sternStep() }), w, ns.Progress.newEmpty())
    H.isTrue(not r.travel, "travel=" .. tostring(r.travel and r.travel.kind))
    H.isFalse(ns.HearthButton.wanted(r))
  end)

  H.it("ready in 60 s: a wait hint, no hearth leg", function()
    local w = lostPoint({ hearthReady = false, hearthWait = 60 })
    local r = ns.Engine.resolve(guide({ sternStep() }), w, ns.Progress.newEmpty())
    H.notNil(r.travel)
    H.eq(r.travel.kind, "hearthwait")
    H.eq(r.travel.text, "Hearth ready in 60s")
    H.eq(ns.Travel.arrowStep(r, w).travelCaption, "Hearth ready in 60s")
    H.isFalse(ns.HearthButton.wanted(r))
  end)

  -- Root cause: on Mainline, C_Spell.GetSpellCooldown(8690) answers nil
  -- for a spell that is not in the spellbook and the classic global is
  -- gone, so the 0.8.0 read was "unknown" and the hearth never fired.
  -- 0.9.0 reads the item cooldown (6948) first.
  H.it("Snapshot reads the stone's item cooldown when the spell read is empty", function()
    with({
      C_Spell = { GetSpellCooldown = function() return nil end },
      GetSpellCooldown = NIL,
      C_Container = { GetItemCooldown = function(id) if id == 6948 then return 0, 0, 1 end end },
      C_Item = NIL, GetItemCount = function() return 1 end,
    }, function()
      H.eq(ns.Compat.hearthCooldownLeft(), 0)
      H.isTrue(ns.Snapshot.captureIdentity().hearthReady)
    end)
  end)

  H.it("negative control: the spell read alone (0.8.0 path) is unknown, not ready", function()
    with({
      C_Spell = { GetSpellCooldown = function() return nil end },
      GetSpellCooldown = NIL, C_Container = NIL, C_Item = NIL, GetItemCooldown = NIL,
      GetItemCount = function() return 1 end,
    }, function()
      H.isNil(ns.Compat.hearthCooldownLeft())
      H.isFalse(ns.Snapshot.captureIdentity().hearthReady)
    end)
  end)
end)

H.describe("0.9.0 hearth button is secure and waits for combat to end", function()
  local hearthResult = { current = sternStep(), travel = { kind = "hearth", text = "Hearth to Theramore Isle" } }

  H.it("in combat nothing is created or changed; PLAYER_REGEN_ENABLED applies it", function()
    created = {}
    local inCombat = true
    with({
      CreateFrame = fakeFrame,
      UIParent = fakeFrame("Frame", "UIParent"),
      InCombatLockdown = function() return inCombat end,
      C_Container = { GetItemCooldown = function() return 100, 3600, 1 end },
      C_Item = NIL, GetItemCount = function() return 1 end,
    }, function()
      created = {}
      loadInto("UI/HearthButton.lua")
      H.isFalse(ns.HearthButton:update(hearthResult))
      H.eq(#created, 0, "a secure frame was created in combat")
      inCombat = false
      H.isTrue(ns.HearthButton:flush())
      local b = ns.HearthButton.button
      H.notNil(b)
      H.eq(b.template, "SecureActionButtonTemplate")
      H.eq(b.attrs.type, "item")
      H.eq(b.attrs.item, "item:6948")
      H.isTrue(b.shown)
      H.eq(b.cooldown.cd[1], 100)
      H.eq(b.cooldown.cd[2], 3600)
      -- Combat again: hiding is queued, the button stays as it was.
      inCombat = true
      H.isFalse(ns.HearthButton:update({ current = sternStep() }))
      H.isTrue(b.shown)
      inCombat = false
      ns.HearthButton:flush()
      H.isFalse(b.shown)
    end)
  end)

  H.it("negative control: out of combat it applies at once, hidden without a hearth leg", function()
    with({
      CreateFrame = fakeFrame,
      UIParent = fakeFrame("Frame", "UIParent"),
      InCombatLockdown = function() return false end,
    }, function()
      loadInto("UI/HearthButton.lua")
      H.isTrue(ns.HearthButton:update({ current = sternStep() }))
      H.isFalse(ns.HearthButton.button.shown)
      H.isTrue(ns.HearthButton:update(hearthResult))
      H.isTrue(ns.HearthButton.button.shown)
      H.isFalse(ns.HearthButton:flush(), "nothing pending")
    end)
  end)
end)

-- Trainer -----------------------------------------------------------------

local SERVICES = {
  { "General", nil, "header", 0, 0 },
  { "Battle Shout", "Rank 2", "unavailable", 12, 1000 },
  { "Rend", "Rank 2", "unavailable", 12, 200 },
  { "Overpower", "Rank 1", "used", 12, 0 },
  { "Shield Bash", "Rank 1", "unavailable", 14, 1500 },
}

local function classicTrainer(extra)
  local o = {
    C_Trainer = NIL,
    GetNumTrainerServices = function() return #SERVICES end,
    GetTrainerServiceInfo = function(i) return SERVICES[i][1], SERVICES[i][2], SERVICES[i][3] end,
    GetTrainerServiceLevelReq = function(i) return SERVICES[i][4] end,
    GetTrainerServiceCost = function(i) return SERVICES[i][5] end,
    IsTradeskillTrainer = function() return false end,
  }
  for k, v in pairs(extra or {}) do
    o[k] = v
  end
  return o
end

H.describe("0.9.0 trainer: services recorded from the trainer window", function()
  H.it("classic GetTrainerService* globals: names, levels, costs, states, spot", function()
    with(classicTrainer(), function()
      freshDBs()
      local rec = ns.Trainer.capture(10)
      H.notNil(rec)
      H.eq(#rec.services, 4, "header dropped")
      H.eq(rec.services[1].name, "Battle Shout")
      H.eq(rec.services[1].level, 12)
      H.eq(rec.services[1].cost, 1000)
      H.eq(rec.services[1].state, "unavailable")
      H.eq(rec.services[3].state, "used")
      H.eq(ns.charDB.trainer, rec)
      local n = 0
      for _ in pairs(rec.spots) do
        n = n + 1
      end
      H.eq(n, 1, "one trainer spot")
    end)
  end)

  H.it("C_Trainer (table rows) wins over the classic globals", function()
    with(classicTrainer({
      C_Trainer = {
        GetNumTrainerServices = function() return 1 end,
        GetTrainerServiceInfo = function() return { name = "Charge", subText = "Rank 2", serviceType = "available", reqLevel = 12, cost = 600 } end,
        IsTradeskillTrainer = function() return false end,
      },
    }), function()
      freshDBs()
      local rec = ns.Trainer.capture(12)
      H.eq(#rec.services, 1)
      H.eq(rec.services[1].name, "Charge")
      H.eq(rec.services[1].cost, 600)
    end)
  end)

  H.it("negative control: a profession trainer records nothing", function()
    with(classicTrainer({ IsTradeskillTrainer = function() return true end }), function()
      freshDBs()
      H.isNil(ns.Trainer.capture(10))
      H.isNil(ns.charDB.trainer)
    end)
  end)
end)

local function trainerRecord(mapID)
  return {
    level = 10,
    services = {
      { name = "Battle Shout", rank = "Rank 2", level = 12, cost = 1000, state = "unavailable" },
      { name = "Rend", rank = "Rank 2", level = 12, cost = 200, state = "unavailable" },
      { name = "Overpower", rank = "Rank 1", level = 12, cost = 0, state = "used" },
      { name = "Shield Bash", rank = "Rank 1", level = 14, cost = 1500, state = "unavailable" },
    },
    spots = { [mapID or IRONFORGE] = { mapID = mapID or IRONFORGE, x = 66, y = 88, map = "Ironforge", npc = "Bilban Tosslespanner" } },
  }
end

H.describe("0.9.0 trainer: reminders", function()
  H.it("before any visit: the generic reminder only, on even levels at level-up", function()
    freshDBs()
    local w = ns.Snapshot.fromTest({ level = 12 })
    H.eq(ns.Trainer.reminder(w).text, "New spells at your class trainer")
    H.isTrue(ns.Trainer.reminder(w).generic)
    H.eq(ns.Trainer.levelUpText(w, 12), "Level 12: New spells at your class trainer")
    H.isNil(ns.Trainer.levelUpText(w, 13), "odd level, no reminder")
  end)

  H.it("after a visit: exact new spells and total cost", function()
    freshDBs()
    local w = ns.Snapshot.fromTest({ level = 12, trainer = trainerRecord() })
    local r = ns.Trainer.reminder(w)
    H.isTrue(r.exact)
    H.eq(#r.spells, 2, "used spell and level-14 spell excluded")
    H.eq(r.cost, 1200)
    H.eq(r.text, "2 new spells: Battle Shout (Rank 2), Rend (Rank 2) (12s)")
    local up = ns.Trainer.levelUpText(w, 12)
    H.isTrue(up:find("Battle Shout", 1, true) ~= nil, up)
    H.isTrue(up:find("12s total", 1, true) ~= nil, up)
    H.isNil(ns.Trainer.levelUpText(ns.Snapshot.fromTest({ level = 13, trainer = trainerRecord() }), 13),
      "negative control: nothing unlocks at 13")
  end)

  H.it("riding at 40, and the setting turns every reminder off", function()
    freshDBs()
    local w = ns.Snapshot.fromTest({ level = 40 })
    H.isTrue(ns.Trainer.levelUpText(w, 40):find("Riding", 1, true) ~= nil)
    ns.Settings.set("trainerReminders", false)
    H.isNil(ns.Trainer.levelUpText(w, 40))
    H.isNil(ns.Trainer.reminder(w))
    H.isNil(ns.Trainer.planStep(w, ns.Progress.newEmpty(), nil))
  end)

  H.it("Trainer.money formats copper", function()
    H.eq(ns.Trainer.money(12345), "1g 23s 45c")
    H.eq(ns.Trainer.money(1200), "12s")
    H.eq(ns.Trainer.money(0), "0c")
  end)
end)

local function ironforgeWorld(extra)
  local f = {
    level = 12, class = "WARRIOR", race = "Dwarf", faction = "Alliance",
    mapID = IRONFORGE, zone = "Ironforge", x = 60, y = 80, trainer = trainerRecord(),
  }
  for k, v in pairs(extra or {}) do
    f[k] = v
  end
  return ns.Snapshot.fromTest(f)
end

H.describe("0.9.0 trainer: Train at <city> planner step", function()
  H.it("in the trainer's city with no on-level quest work: Train is the step", function()
    freshDBs()
    local stroll = {
      id = "t-if-g", kind = "goto", title = "Stroll", qlevel = 12,
      where = { mapID = IRONFORGE, map = "Ironforge", x = 40, y = 40, npc = "Nobody" },
    }
    local r = ns.Engine.resolve(guide({ stroll }), ironforgeWorld(), ns.Progress.newEmpty())
    H.notNil(r.current, "why=" .. tostring(r.whyPick))
    H.eq(r.current.id, "tl-train-12")
    H.eq(r.current.title, "Train at Ironforge")
    H.isTrue(r.current.optional)
    H.isNil(ns.Display.trainLine(r), "no duplicate line when Train is the step")
  end)

  H.it("negative control: on-level quest work here stays first; Train is a line", function()
    freshDBs()
    local here = {
      id = "t-if-a", kind = "accept", quest = 999301, title = "Local work", qlevel = 12,
      where = { mapID = IRONFORGE, map = "Ironforge", x = 61, y = 80, npc = "Someone" },
    }
    local r = ns.Engine.resolve(guide({ here }), ironforgeWorld(), ns.Progress.newEmpty())
    H.isTrue(r.current and r.current.id ~= "tl-train-12", "Train outranked quest work")
    H.isTrue((ns.Display.trainLine(r) or ""):find("Train at Ironforge: 2 new spells", 1, true) ~= nil,
      tostring(ns.Display.trainLine(r)))
  end)

  H.it("negative control: skipped at this level, no step and no line", function()
    freshDBs()
    local p = ns.Progress.newEmpty()
    p.skipped["tl-train-12"] = true
    local r = ns.Engine.resolve(guide({}), ironforgeWorld(), p)
    H.isTrue(not r.current or r.current.id ~= "tl-train-12")
    H.isNil(ns.Display.trainLine(r))
  end)

  H.it("negative control: away from the recorded trainer, a line but no step", function()
    freshDBs()
    local w = westfallWorld({ trainer = trainerRecord(), knownTaxi = {}, level = 12 })
    local out = ns.Trainer.planStep(w, ns.Progress.newEmpty(), redridgeStep())
    H.notNil(out)
    H.isNil(out.step)
  end)
end)

-- Set-hearth reminder -----------------------------------------------------

local function theramoreWork()
  local steps = {}
  local spots = { { 67.0, 47.0 }, { 67.9, 48.0 }, { 66.0, 46.0 } }
  for i = 1, #spots do
    steps[i] = {
      id = "t-th-" .. i, kind = "accept", quest = 999400 + i, title = "Theramore work " .. i, qlevel = 34,
      where = { mapID = DUST, map = "Dustwallow Marsh", x = spots[i][1], y = spots[i][2], npc = "Someone" },
    }
  end
  return steps
end

local function atTheramoreInn(extra)
  local f = {
    level = 34, class = "WARRIOR", race = "Human", faction = "Alliance",
    mapID = DUST, zone = "Dustwallow Marsh", x = 66.4, y = 45.6,
    bindZone = "Goldshire", bindMapID = 1429, hearthReady = false,
  }
  for k, v in pairs(extra or {}) do
    f[k] = v
  end
  return ns.Snapshot.fromTest(f)
end

H.describe("0.9.0 set-hearth reminder at a hub inn", function()
  H.it("at Theramore with the work there and bound in Goldshire: a set-hearth line", function()
    freshDBs()
    local r = ns.Engine.resolve(guide(theramoreWork()), atTheramoreInn(), ns.Progress.newEmpty())
    H.notNil(r.bindHint, "no bind hint, why=" .. tostring(r.whyPick))
    H.eq(r.bindHint.step.text, "Set hearth at Theramore Isle (talk to Innkeeper Janene)")
    H.eq(r.bindHint.step.where.npc, "Innkeeper Janene")
    H.isTrue(r.current and r.current.id ~= r.bindHint.step.id, "set-hearth outranked quest work")
    H.isTrue((ns.Display.reminderLines(r) or ""):find("Set hearth at Theramore Isle", 1, true) ~= nil)
  end)

  H.it("negative control: already bound in Theramore, no reminder", function()
    freshDBs()
    local w = atTheramoreInn({ bindZone = "Theramore Isle", bindMapID = DUST })
    local r = ns.Engine.resolve(guide(theramoreWork()), w, ns.Progress.newEmpty())
    H.isNil(r.bindHint)
  end)

  H.it("negative control: far from the inn (Lost Point), skipped, or settled by a bind", function()
    freshDBs()
    local far = ns.Engine.resolve(guide(theramoreWork()), atTheramoreInn({ x = 36.1, y = 54.2 }), ns.Progress.newEmpty())
    H.isNil(far.bindHint)
    local p = ns.Progress.newEmpty()
    p.skipped["tl-bind-theramore isle"] = true
    H.isNil(ns.Engine.resolve(guide(theramoreWork()), atTheramoreInn(), p).bindHint)
    -- HEARTHSTONE_BOUND while the hint shows settles it for that inn.
    local r = ns.Engine.resolve(guide(theramoreWork()), atTheramoreInn(), ns.Progress.newEmpty())
    with({ GetBindLocation = function() return "Lost Point" end }, function()
      ns.lastResult = r
      ns.Travel.onBound()
      H.isTrue(ns.charDB.bindHandled["theramore isle"])
      H.isNil(ns.Engine.resolve(guide(theramoreWork()), atTheramoreInn(), ns.Progress.newEmpty()).bindHint)
    end)
  end)
end)

-- Other addons ------------------------------------------------------------

local function loaded(set)
  return { IsAddOnLoaded = function(name) return set[name] and true or false end }
end

H.describe("0.9.0 other addons: detection by name, suggestions only", function()
  H.it("C_AddOns finds TomTom and Questie and names the overlapping features", function()
    with({ C_AddOns = loaded({ TomTom = true, Questie = true }), IsAddOnLoaded = NIL }, function()
      freshDBs()
      local d = ns.Coexist.detect()
      H.eq(#d, 2)
      local line = ns.Coexist.loginLine(d)
      H.isTrue(line:find("waypoint arrow (TomTom)", 1, true) ~= nil, line)
      H.isTrue(line:find("auto accept / turn-in (Questie)", 1, true) ~= nil, line)
      H.isTrue(line:find("map pins and objective areas (Questie)", 1, true) ~= nil, line)
      H.isTrue(table.concat(ns.Coexist.report(d), "\n"):find("/tl addons off arrow", 1, true) ~= nil)
      H.eq(ns.Settings.get("showArrow"), true, "detection never changes a setting")
    end)
  end)

  H.it("the toggle turns the TrueLevel side off and back on", function()
    with({ C_AddOns = loaded({ TomTom = true }) }, function()
      freshDBs()
      H.isTrue(ns.Coexist.featureOn("arrow"))
      ns.Coexist.setFeature("arrow", false)
      H.eq(ns.Settings.get("showArrow"), false)
      H.isFalse(ns.Coexist.featureOn("arrow"))
      H.isNil(ns.Coexist.loginLine(), "nothing left to suggest")
      ns.Coexist.setFeature("autoquest", false)
      H.eq(ns.Settings.get("autoAccept"), "off")
      H.eq(ns.Settings.get("autoTurnin"), false)
      ns.Coexist.setFeature("arrow", true)
      H.eq(ns.Settings.get("showArrow"), true)
    end)
  end)

  H.it("classic IsAddOnLoaded is the fallback", function()
    with({ C_AddOns = NIL, IsAddOnLoaded = function(n) return n == "Guidelime" end }, function()
      freshDBs()
      local d = ns.Coexist.detect()
      H.eq(#d, 1)
      H.eq(d[1].name, "Guidelime")
    end)
  end)

  H.it("negative control: nothing overlapping loaded, or muted, means no message", function()
    with({ C_AddOns = loaded({ SomethingElse = true }) }, function()
      freshDBs()
      H.eq(#ns.Coexist.detect(), 0)
      H.isNil(ns.Coexist.loginLine())
    end)
    with({ C_AddOns = loaded({ TomTom = true }) }, function()
      freshDBs()
      ns.Settings.set("coexistMuted", true)
      H.isNil(ns.Coexist.loginLine())
    end)
  end)

  -- 0.17.13 guide window slice S4 (ruling 6): objective counts.
  H.it("objectives: default on, listed on the Questie row, toggled by showObjectives", function()
    with({ C_AddOns = loaded({ Questie = true }), IsAddOnLoaded = NIL }, function()
      freshDBs()
      H.eq(ns.Settings.get("showObjectives"), true, "default true")
      H.isTrue(ns.Coexist.featureOn("objectives"))
      local rows = ns.Coexist.byFeature(ns.Coexist.detect())
      local row
      for i = 1, #rows do
        if rows[i].feature == "objectives" then
          row = rows[i]
        end
      end
      H.isTrue(row ~= nil, "objectives listed for Questie")
      H.eq(table.concat(row.addons, ","), "Questie")
      H.isTrue(row.on)
      H.isTrue(table.concat(ns.Coexist.report(), "\n"):find("/tl addons off objectives", 1, true) ~= nil)
      H.isTrue(ns.Coexist.setFeature("objectives", false))
      H.eq(ns.Settings.get("showObjectives"), false)
      H.isFalse(ns.Coexist.featureOn("objectives"))
      ns.Coexist.setFeature("objectives", true)
      H.eq(ns.Settings.get("showObjectives"), true)
      H.isTrue(ns.Coexist.featureOn("objectives"))
    end)
    -- Negative control: an addon that does not overlap it lists no row.
    with({ C_AddOns = loaded({ TomTom = true }), IsAddOnLoaded = NIL }, function()
      freshDBs()
      local rows = ns.Coexist.byFeature(ns.Coexist.detect())
      for i = 1, #rows do
        H.isFalse(rows[i].feature == "objectives", "TomTom does not overlap objectives")
      end
    end)
  end)
end)

-- Minimap rim -----------------------------------------------------------

H.describe("0.9.0 minimap button sits on the rim (LibDBIcon geometry)", function()
  H.it("a 198-wide round minimap puts the button 104 from centre at any angle", function()
    for _, a in ipairs({ -140, 0, 45, 90, 200 }) do
      local x, y = ns.Display.minimapRimOffset(a, 198, 198, "ROUND")
      H.isTrue(math.abs(math.sqrt(x * x + y * y) - 104) < 1e-6, "angle " .. a)
    end
  end)

  H.it("square shape: the diagonal pushes toward the corner and clamps to the edge", function()
    local x, y = ns.Display.minimapRimOffset(45, 198, 198, "SQUARE")
    local diag = math.sqrt(2 * 104 * 104) - 10
    H.isTrue(math.abs(x - diag * math.cos(math.rad(45))) < 1e-6 and math.abs(x - y) < 1e-6, x .. "," .. y)
    H.isTrue(math.sqrt(x * x + y * y) > 104 + 20, "not pushed into the corner")
    local cx = ns.Display.minimapRimOffset(20, 198, 198, "SQUARE")
    H.eq(cx, 104, "x clamps to the square edge")
  end)

  H.it("negative control: the round quadrant of a corner shape stays on the circle", function()
    -- CORNER-TOPRIGHT: only quadrant 3 (+x,+y) is round.
    local x, y = ns.Display.minimapRimOffset(45, 198, 198, "CORNER-TOPRIGHT")
    H.isTrue(math.abs(math.sqrt(x * x + y * y) - 104) < 1e-6)
    local sx, sy = ns.Display.minimapRimOffset(-45, 198, 198, "CORNER-TOPRIGHT")
    H.isTrue(math.sqrt(sx * sx + sy * sy) > 104 + 20)
  end)

  H.it("Compat.minimapShape defaults to ROUND and reads GetMinimapShape", function()
    with({ GetMinimapShape = NIL }, function()
      H.eq(ns.Compat.minimapShape(), "ROUND")
    end)
    with({ GetMinimapShape = function() return "SQUARE" end }, function()
      H.eq(ns.Compat.minimapShape(), "SQUARE")
    end)
  end)

  H.it("TOC declares the addon compartment functions and Minimap.lua defines them", function()
    local f = assert(io.open(root .. "/TrueLevel.toc", "rb"))
    local toc = f:read("*a")
    f:close()
    local src = assert(io.open(root .. "/UI/Minimap.lua", "rb"))
    local lua = src:read("*a")
    src:close()
    for _, key in ipairs({ "AddonCompartmentFunc", "AddonCompartmentFuncOnEnter", "AddonCompartmentFuncOnLeave" }) do
      local fn = toc:match("## " .. key .. ": ([%w_]+)")
      H.notNil(fn, key)
      H.isTrue(lua:find("function " .. fn .. "(", 1, true) ~= nil, fn .. " not defined")
    end
  end)
end)

H.describe("0.9.0 reminders never hide another zone's pick and its travel leg", function()
  local function farStep()
    return {
      id = "t-far", kind = "goto", title = "Lakeshire", qlevel = 12,
      where = { mapID = REDRIDGE, map = "Redridge Mountains", x = 30, y = 60, npc = "Lakeshire" },
    }
  end
  local function inIronforge(extra)
    local w = ironforgeWorld(extra)
    w.knownTaxi = { ["ironforge"] = true, ["lakeshire"] = true }
    return w
  end

  H.it("Train does not replace a pick in another zone: pick, leg and line all stay", function()
    freshDBs()
    withRedridgeFar(function()
      local r = ns.Engine.resolve(guide({ farStep() }), inIronforge(), ns.Progress.newEmpty())
      H.eq(r.current.id, "t-far")
      H.notNil(r.travel, "the real pick lost its travel leg")
      H.isTrue(not r.train.isCurrent)
      H.isTrue((ns.Display.trainLine(r) or ""):find("Train at Ironforge", 1, true) ~= nil)
    end)
  end)

  H.it("negative control: the same Train replaces a goto in its own zone", function()
    freshDBs()
    local stay = {
      id = "t-if-g2", kind = "goto", title = "Stroll", qlevel = 12,
      where = { mapID = IRONFORGE, map = "Ironforge", x = 40, y = 40, npc = "Nobody" },
    }
    local r = ns.Engine.resolve(guide({ stay }), inIronforge(), ns.Progress.newEmpty())
    H.eq(r.current.id, "tl-train-12")
    H.isTrue(r.train.isCurrent)
  end)

  H.it("Set-hearth does not replace a pick in another zone", function()
    freshDBs()
    local w = westfallWorld({ bindZone = "Goldshire", hearthReady = true, hearthWait = 0 })
    local r = ns.Engine.resolve(guide({ redridgeStep() }), w, ns.Progress.newEmpty())
    H.eq(r.current.id, "t-rr")
    if r.bindHint then
      H.isTrue(not r.bindHint.isCurrent)
    end
  end)

  H.it("a buy in this zone counts as quest work for the reminder rule", function()
    local buy = { id = "t-buy", kind = "buy", title = "Buy", qlevel = 99,
      where = { mapID = IRONFORGE, x = 1, y = 1 } }
    local w = ironforgeWorld()
    local r = ns.Engine.resolve(guide({ buy }), w, ns.Progress.newEmpty())
    H.isTrue(not r.train or not r.train.isCurrent, "Train outranked a buy")
  end)
end)

-- Hearth button follows the window ---------------------------------------

H.describe("0.9.0 hearth button follows the window", function()
  local hearthResult = { current = sternStep(), travel = { kind = "hearth", text = "Hearth" } }

  local function env(inCombat)
    return {
      CreateFrame = fakeFrame,
      UIParent = fakeFrame("Frame", "UIParent"),
      InCombatLockdown = function() return inCombat.v end,
      C_Item = NIL, GetItemCount = function() return 1 end,
    }
  end

  H.it("toggle, close box and hide-in-combat hide and re-show the button; drag re-places it", function()
    local inCombat = { v = false }
    with(env(inCombat), function()
      loadInto("UI/HearthButton.lua")
      local win = fakeFrame("Frame", "TLWindow")
      local placed = 0
      win.GetRight = function() return 500 end
      win.GetTop = function() return 400 end
      freshDBs()
      local savedUI, savedApp = ns.UI, ns.App
      ns.App = { resolve = function() end }
      loadInto("UI/Frame.lua")
      local UI = ns.UI
      UI.frame = win
      ns.HearthButton:update(hearthResult)
      local b = ns.HearthButton.button
      H.isTrue(b.shown)
      b.SetPoint = function() placed = placed + 1 end
      UI:toggle() -- hides the window
      H.isFalse(b.shown, "button stayed after toggle hid the window")
      UI:toggle() -- shows it again
      H.isTrue(b.shown, "button not restored by toggle")
      UI:syncHearth()
      H.isTrue(placed > 0, "button never re-placed")
      ns.Settings.set("hideInCombat", true)
      inCombat.v = true
      UI:onCombat(true)
      H.isTrue(b.shown, "in combat the button change is only queued")
      inCombat.v = false
      win:Hide()
      ns.HearthButton:flush()
      H.isFalse(b.shown, "flush after combat did not hide the button")
      ns.UI, ns.App = savedUI, savedApp
    end)
  end)

  H.it("negative control: without syncHearth the button would stay (hook is what hides it)", function()
    local inCombat = { v = false }
    with(env(inCombat), function()
      loadInto("UI/HearthButton.lua")
      local win = fakeFrame("Frame", "TLWindow2")
      local savedUI = ns.UI
      ns.UI = { frame = win }
      ns.HearthButton:update(hearthResult)
      win:Hide()
      H.isTrue(ns.HearthButton.button.shown, "bare window hide must not move the button by itself")
      ns.HearthButton:sync()
      H.isFalse(ns.HearthButton.button.shown)
      ns.UI = savedUI
    end)
  end)
end)

-- Hearthstone in the bags ----------------------------------------------------

H.describe("0.9.0 no Hearthstone in the bags is never ready", function()
  H.it("itemCooldown, hearthCooldownLeft and the snapshot treat a missing stone as not ready", function()
    with({
      C_Item = NIL,
      GetItemCount = function() return 0 end,
      C_Container = { GetItemCooldown = function() return 0, 0, 1 end },
    }, function()
      H.isNil(ns.Compat.itemCooldown(6948))
      H.isTrue(ns.Compat.hearthCooldownLeft() > 3600)
      H.isFalse(ns.Snapshot.captureIdentity().hearthReady)
    end)
  end)

  H.it("negative control: with the stone in the bags the same read is ready", function()
    with({
      C_Item = NIL,
      GetItemCount = function() return 1 end,
      C_Container = { GetItemCooldown = function() return 0, 0, 1 end },
    }, function()
      H.eq(ns.Compat.hearthCooldownLeft(), 0)
      H.isTrue(ns.Snapshot.captureIdentity().hearthReady)
    end)
  end)

  H.it("Snapshot keeps an unknown hearth read as nil, not false", function()
    with({
      C_Item = NIL, GetItemCount = NIL,
      C_Spell = { GetSpellCooldown = function() return nil end },
      GetSpellCooldown = NIL, C_Container = NIL, GetItemCooldown = NIL,
    }, function()
      H.isNil(ns.Snapshot.captureIdentity().hearthReady)
    end)
  end)
end)

-- Flight marker retries ------------------------------------------------------

H.describe("0.9.0 flight marker retries until the pins exist", function()
  local function pinsFrame(ready)
    local pin = { taxiNodeData = { name = "Lakeshire, Redridge", nodeID = 5 } }
    local fmap = fakeFrame("Frame", "FlightMapFrame")
    fmap.EnumeratePinsByTemplate = function()
      local list = ready.v and { pin } or {}
      local i = 0
      return function() i = i + 1; return list[i] end
    end
    return fmap
  end

  H.it("onOpened keeps trying (5 times, 0.1 s apart) and marks once the pins appear", function()
    loadInto("UI/FlightMarker.lua")
    local ready = { v = false }
    local delays = {}
    local queue = {}
    local savedAfter = ns.Compat.after
    ns.Compat.after = function(d, fn) delays[#delays + 1] = d; queue[#queue + 1] = fn end
    local res = { travel = { kind = "taxi", node = "Lakeshire" } }
    with({ FlightMapFrame = pinsFrame(ready), TaxiFrame = NIL, CreateFrame = fakeFrame, UIParent = fakeFrame("Frame", "UIParent") }, function()
      ns.lastResult = res
      ns.FlightMarker:onOpened()
      queue[1](); queue[2](); queue[3]()
      H.isNil(ns.FlightMarker.target, "marked before the pins existed")
      ready.v = true
      queue[4]()
      H.notNil(ns.FlightMarker.target, "retry never marked")
      H.eq(delays[2], 0.1)
    end)
    ns.Compat.after = savedAfter
  end)

  H.it("negative control: gives up after 5 tries when there are never any pins", function()
    loadInto("UI/FlightMarker.lua")
    local ready = { v = false }
    local n, queue = 0, {}
    local savedAfter = ns.Compat.after
    ns.Compat.after = function(_, fn) n = n + 1; queue[#queue + 1] = fn end
    with({ FlightMapFrame = pinsFrame(ready), TaxiFrame = NIL }, function()
      ns.lastResult = { travel = { kind = "taxi", node = "Lakeshire" } }
      ns.FlightMarker:onOpened()
      local i = 1
      while queue[i] do queue[i](); i = i + 1; if i > 20 then break end end
      H.eq(n, 5, "scheduled calls: first + 4 retries")
    end)
    ns.Compat.after = savedAfter
  end)
end)
