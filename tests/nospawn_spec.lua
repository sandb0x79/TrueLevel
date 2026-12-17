-- 0.17.62 fix/nospawn: quests whose objectives have no spawn anywhere, and
-- Forever givers whose spawn only QuestieDB held.
--
-- (1) Honest arrow. Curing the Sick (6124, Darkshore, druid) lists Sickly
-- Deer (N[12299]) to kill, and the DB has no spawn for them. Its giver
-- (Alanndarian Nightsong, Darkshore) and ender (Dendrite Starblaze,
-- Moonglade) differ, so QuestDB.objectiveWhere fell back to the ender and
-- Areas.applyToStep kept that spot (the talk-to-other early return): the
-- arrow sent a Darkshore druid to Moonglade to "Complete Curing the Sick".
-- Proving Allegiance (409, giver and ender both Mordo Morkchilles) already
-- dropped its coords but named the giver's map, Western Plaguelands, not
-- the quest's zone, Tirisfal Glades. Now both show the quest's zone and
-- "location unknown", with no point, no yards and no arrow heading, and
-- the planner neither picks them on a distance nor counts them as near.
--
-- (2) Giver fill. Gleaming Crescent Necklace (98027, Ashenvale) starts at
-- the object Gleaming Crescent Pendant (O[669176]); tools/refresh_forever.lua
-- reached only objective rows, so the object had no spawn and the quest
-- never became a pickup (QuestDB.candidates needs a where). The refresh now
-- fills givers and enders too.
local H = arg.harness
local ns = TrueLevel
local Q = ns.QuestDB

local DARKSHORE, MOONGLADE, ASHENVALE, TIRISFAL = 1439, 1450, 1440, 1420
local CURING, PROVING, NECKLACE = 6124, 409, 98027
local GIVER_X, GIVER_Y = 37.7, 40.7 -- N[3702] Alanndarian Nightsong
local ENDER_X, ENDER_Y = 56.2, 30.6 -- N[11802] Dendrite Starblaze

local function darkshoreWorld(onQuest)
  local w = ns.Snapshot.fromTest({ level = 14, class = "DRUID", race = "NightElf", faction = "Alliance",
    mapID = DARKSHORE, onQuest = onQuest or {
      [CURING] = { complete = false, objectives = {
        { type = "monster", text = "Sickly Deer cured: 0/6", numRequired = 6, numFulfilled = 0, finished = false },
      } },
    } })
  w.x, w.y = GIVER_X, GIVER_Y
  return w
end

local function atPoint(w, x, y)
  return w and w.x and math.abs(w.x - x) < 0.05 and math.abs(w.y - y) < 0.05
end

-- The arrow's texts for step, with the player on the giver. Same seam as
-- tests/nodata_arrow_spec.lua.
local function fakeText()
  local t = { text = "" }
  function t:SetText(s)
    self.text = s or ""
  end
  return t
end
local function arrowFor(step, w)
  local saved = { Arrow = ns.Arrow, player = _G.MockPlayer, accountDB = ns.accountDB }
  ns.accountDB = { settings = {} }
  _G.MockPlayer = { level = 14, class = "DRUID", race = "NightElf", faction = "Alliance",
    mapID = DARKSHORE, bestMapID = DARKSHORE, facing = 0,
    mapPositions = { [DARKSHORE] = { GIVER_X / 100, GIVER_Y / 100 } } }
  assert(loadfile((_G.TrueLevelRoot or ".") .. "/UI/Arrow.lua"))()
  local A = ns.Arrow
  A.frame = { IsShown = function() return true end }
  A.tex = { alpha = 1, SetAlpha = function(self, a) self.alpha = a end,
    SetTexCoord = function() end, SetRotation = function(self, r) self.rot = r end }
  A.dist, A.obj = fakeText(), fakeText()
  A.useSheet = false
  A.step, A.world = step, w
  local ok, err = pcall(A.tick, A)
  local out = { dist = A.dist.text, rot = A.tex.rot, aim = A.lastAim }
  ns.Arrow, _G.MockPlayer, ns.accountDB = saved.Arrow, saved.player, saved.accountDB
  if not ok then
    error(err, 0)
  end
  return out
end

H.describe("0.17.62 no-spawn objective: the data", function()
  H.it("Curing the Sick lists a kill with no spawn, and giver and ender differ", function()
    H.isTrue(Q.objectiveUnlocated(CURING), "objectiveUnlocated(6124)")
    H.isTrue(Q.talkToOtherNpc(CURING), "giver and ender differ")
    H.isTrue(Q.objectiveUnlocated(PROVING), "objectiveUnlocated(409)")
  end)

  H.it("negative control: a quest with a located objective or no objective list is not unlocated", function()
    H.isFalse(Q.objectiveUnlocated(207), "207 Kurzen's Mystery, tablets linked to objects")
    H.isFalse(Q.objectiveUnlocated(1286), "1286 The Deserters, no objective list")
  end)
end)

H.describe("0.17.62 no-spawn objective: no arrow target, an honest note", function()
  H.it("Curing the Sick: the quest's zone, no point, not the ender or the giver", function()
    local w = darkshoreWorld()
    local s = Q.makeStep("complete", CURING, w)
    H.isTrue(s.noData == true and s.unlocated == true, "noData and unlocated")
    H.isTrue(s.where ~= nil, "a where for the zone name")
    H.isTrue(s.where.x == nil and s.where.y == nil, "no point")
    H.eq(s.where.mapID, DARKSHORE)
    H.eq(s.where.map, "Darkshore")
    H.isTrue(s.where.npc == nil, "no NPC name")
  end)

  H.it("the window header reads the zone and location unknown, no yards", function()
    local w = darkshoreWorld()
    local s = Q.makeStep("complete", CURING, w)
    local hint = ns.Display.whereHint(s, w, { mapID = DARKSHORE, x = GIVER_X, y = GIVER_Y }, true)
    H.isTrue(hint:find("Darkshore", 1, true) ~= nil, hint)
    H.isTrue(hint:find("location unknown", 1, true) ~= nil, hint)
    H.isFalse(hint:find("yd", 1, true) ~= nil, "no yards: " .. hint)
    H.isFalse(hint:find("56.2", 1, true) ~= nil, "no ender coords: " .. hint)
    H.isFalse(hint:find("Moonglade", 1, true) ~= nil, "not the ender's zone: " .. hint)
  end)

  H.it("the arrow has no heading and says location unknown", function()
    local w = darkshoreWorld()
    local a = arrowFor(Q.makeStep("complete", CURING, w), w)
    H.eq(a.dist, "location unknown")
    H.isTrue(a.rot == nil and a.aim == nil, "no heading")
  end)

  H.it("no map pin or area for it", function()
    local w = darkshoreWorld()
    local ov = ns.Areas.overlayFor(Q.makeStep("complete", CURING, w), w)
    do
      H.eq(#ov.pins, 0)
      H.eq(#ov.areas, 0)
    end
  end)

  H.it("Proving Allegiance names its own zone, Tirisfal Glades", function()
    local w = ns.Snapshot.fromTest({ level = 12, class = "WARRIOR", race = "Undead", faction = "Horde",
      mapID = TIRISFAL, onQuest = { [PROVING] = { complete = false, objectives = {} } } })
    local s = Q.makeStep("complete", PROVING, w)
    H.isTrue(s.where.x == nil, "no point")
    H.eq(s.where.mapID, TIRISFAL)
    H.eq(s.where.map, "Tirisfal Glades")
  end)
end)

H.describe("0.17.62 no-spawn objective: the planner does not route to the giver", function()
  H.it("no fake distance: yards are the no-point default, and the step is low confidence", function()
    local w = darkshoreWorld()
    local s = Q.makeStep("complete", CURING, w)
    H.eq(ns.Planner.stepYards(s, w), 4000)
    H.isTrue(ns.Planner.isLowConfidence(s, w), "low confidence")
  end)

  H.it("the objective spot a pickup is scored against has no point", function()
    local o = Q.objectiveWhere(CURING, darkshoreWorld())
    H.isTrue(o == nil or o.x == nil, "objectiveWhere has no point")
  end)

  H.it("standing on the giver, a located Darkshore quest leads, and nothing aims at giver or ender", function()
    local w = darkshoreWorld()
    -- A located Darkshore kill quest the druid can do, from the DB.
    local other
    for _, id in ipairs(Q.zoneQuests(DARKSHORE) or {}) do
      local q = Q.row(id)
      if q and q[17] and #q[17] > 0 and q[2] >= 10 and q[2] <= 16 and not Q.objectiveUnlocated(id)
        and not Q.isDungeon(id) and Q.eligible(id, w) then
        local st = Q.makeStep("complete", id, w)
        if st and st.where and st.where.x and st.where.mapID == DARKSHORE then
          other = id
          break
        end
      end
    end
    H.isTrue(other ~= nil, "found a located Darkshore quest")
    w.onQuest[other] = { complete = false, objectives = {
      { type = "monster", text = "Foe slain: 0/8", numRequired = 8, numFulfilled = 0, finished = false } } }
    local g = { id = "nospawn-test", title = "No spawn", faction = "Alliance", minLevel = 1, maxLevel = 60,
      steps = { Q.makeStep("complete", CURING, w), Q.makeStep("complete", other, w) } }
    g.steps[1].id, g.steps[2].id = "unlocated", "located"
    local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
    H.isTrue(r.current ~= nil, "a current step")
    H.neq(r.current.quest, CURING)
    local cw = r.current.where
    H.isFalse(atPoint(cw, GIVER_X, GIVER_Y), "current does not aim at the giver")
    H.isFalse(cw and cw.mapID == MOONGLADE, "current does not aim at Moonglade")
  end)
end)

H.describe("0.17.62 giver fill: a Forever giver QuestieDB placed is a pickup", function()
  local function ashenvaleWorld()
    local w = ns.Snapshot.fromTest({ level = 26, class = "WARRIOR", race = "Human", faction = "Alliance",
      mapID = ASHENVALE, onQuest = {} })
    w.x, w.y = 60.0, 70.0
    return w
  end
  local function hasPickup(w)
    for _, st in ipairs(Q.candidates(w)) do
      if st.quest == NECKLACE and st.kind == "accept" then
        return st
      end
    end
    return nil
  end

  H.it("O[669176] Gleaming Crescent Pendant has its Ashenvale spawn", function()
    local row = ns._QD.O[669176]
    H.isTrue(row ~= nil and type(row[2]) == "table" and #row[2] > 0, "spawned")
    H.eq(row[2][1][1], ASHENVALE)
  end)

  H.it("Gleaming Crescent Necklace is a pickup at the pendant", function()
    local st = hasPickup(ashenvaleWorld())
    H.isTrue(st ~= nil, "accept step in candidates")
    H.isTrue(st.where and st.where.x ~= nil, "with a point")
    H.eq(st.where.mapID, ASHENVALE)
  end)

  H.it("negative control: with the spawn removed it drops out, as before the fill", function()
    local saved = ns._QD.O[669176]
    ns._QD.O[669176] = { saved[1] }
    local ok, err = pcall(function()
      H.isTrue(hasPickup(ashenvaleWorld()) == nil, "no pickup without a giver spawn")
    end)
    ns._QD.O[669176] = saved
    if not ok then
      error(err, 0)
    end
  end)
end)

H.describe("0.17.62 giver fill: a level 60 quest with min level 1 is not offered at 26", function()
  H.it("A Sealed Crate (91899, Marcy Baker, Redridge) is not a pickup candidate", function()
    local w = ns.Snapshot.fromTest({ level = 26, class = "WARRIOR", race = "Human", faction = "Alliance",
      mapID = 1433, onQuest = {} })
    w.x, w.y = 9.7, 70.9
    for _, st in ipairs(Q.candidates(w)) do
      H.isFalse(st.quest == 91899, "91899 offered as " .. tostring(st.kind))
    end
  end)
end)

H.describe("0.17.62 unchanged for quests with spawns or no objective list", function()
  H.it("a located kill quest keeps its point", function()
    local w = darkshoreWorld()
    for _, id in ipairs(Q.zoneQuests(DARKSHORE) or {}) do
      local q = Q.row(id)
      if q and q[17] and #q[17] > 0 and not Q.objectiveUnlocated(id) then
        local s = Q.makeStep("complete", id, w)
        H.isFalse(s.unlocated == true, "not unlocated: " .. id)
        H.isTrue(s.where and s.where.x ~= nil, "has a point: " .. id)
        return
      end
    end
    error("no located Darkshore kill quest")
  end)

  H.it("The Deserters (no objective list) still aims at the ender", function()
    local w = ns.Snapshot.fromTest({ level = 34, faction = "Alliance", mapID = 1445,
      onQuest = { [1286] = { complete = false, objectives = {} } } })
    local o = Q.objectiveWhere(1286, w)
    H.isTrue(o ~= nil and o.x ~= nil, "ender point")
    H.isFalse(o.unlocated == true, "not unlocated")
  end)
end)
