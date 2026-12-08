-- 0.17.14: Kurzen's Mystery (207). DB/Spawns.lua linked the four tablet
-- items to Silverpine signposts, and the guide pinned all four tablets to
-- Zul'Kunda, so with three read the arrow still sat on the done ruins.
-- Now each tablet is its own object, the arrow follows the next tablet
-- still open in the log, and a guard fails on a new mismatched I[] row.
-- Also: a mob in view is a notice alongside the arrow, never instead of it,
-- and only an open objective's mob is named.
local H = arg.harness
local ns = TrueLevel
local root = _G.TrueLevelRoot or "."
local guard = dofile(root .. "/tests/item_objects_guard.lua")

local STV = 1434

-- The live log for 207: one item objective per tablet, in q[19] order.
local function tabletLog(done)
  local objs = {}
  local names = { "The First Troll Legend", "The Second Troll Legend", "The Third Troll Legend", "The Fourth Troll Legend" }
  for i = 1, 4 do
    local n = done[i] and 1 or 0
    objs[i] = { type = "item", text = names[i] .. ": " .. n .. "/1", numRequired = 1, numFulfilled = n, finished = done[i] or false }
  end
  return { objectives = objs }
end

local function stvWorld(done)
  return ns.Snapshot.fromTest({ level = 34, faction = "Alliance", mapID = STV, x = 25.4, y = 10.6,
    onQuest = { [207] = tabletLog(done) } })
end

local function tabletStep()
  return { id = "a30-207-c", kind = "complete", quest = 207,
    where = { mapID = STV, map = "Stranglethorn Vale", x = 29.5, y = 19.1 } }
end

H.describe("0.17.14 Kurzen's Mystery tablets", function()
  H.it("the four items link to the tablet objects, matched by name", function()
    local O, I = ns._QD.O, ns._QD.I
    local want = { [2005] = "Moon Over the Vale", [2006] = "Gri'lek the Wanderer",
      [2007] = "Fall of Gurubashi", [2008] = "The Emperor's Tomb" }
    for itemId, name in pairs(want) do
      local oid = I[itemId][2][1]
      H.eq(O[oid][1], name, "item " .. itemId)
      H.eq(O[oid][2][1][1], STV, name .. " is in Stranglethorn")
    end
  end)

  H.it("with 3 of 4 tablets read, the step aims at O[58] at 24.8, 23.0", function()
    local s = ns.Areas.applyToStep(tabletStep(), stvWorld({ true, false, true, true }))
    H.eq(s.where.mapID, STV)
    H.eq(s.where.x, 24.8)
    H.eq(s.where.y, 23.0)
    H.isTrue(s.singleSpawn == true, "one pin, not an area")
    H.isFalse(ns.Areas.isAreaObjective(s, stvWorld({ true, false, true, true })), "no area overlay of the done ruins")
  end)

  H.it("negative control: with no tablet read the step does not sit on O[58] alone", function()
    local s = ns.Areas.applyToStep(tabletStep(), stvWorld({ false, false, false, false }))
    H.isTrue(not s.singleSpawn, "four open tablets are not one spawn")
    local s2 = ns.Areas.applyToStep(tabletStep(), stvWorld({ true, true, true, false }))
    H.eq(s2.where.x, 24.7, "only The Emperor's Tomb open")
    H.eq(s2.where.y, 8.9)
  end)
end)

-- Item rows still mismatched on 2026-12-08 whose true object cannot be
-- proven from object names (listed in the 0.17.14 report). Shrink only.
local KNOWN_UNPROVEN = {
  738, 739, 740, 743, 841, 910, 921, 1349, 2634, 2640, 2658, 2659, 2660, 2661,
  2779, 2784, 2798, 2846, 2998, 3418, 3502, 3517, 3564, 3657, 3900, 3906, 3907,
  3920, 3921, 4094, 4278, 4470, 4471, 4483, 4485, 4487, 4488, 4489, 4490, 4492,
  4521, 4530, 4531, 4532, 5167, 5169, 5464, 5519, 5690, 5798, 5833, 5836, 5862,
  7249, 8684, 12383, 12411, 12732, 13422, 19803, 19805, 19806, 19807, 19813,
  19814, 19815, 19816, 19817, 19818, 19819, 19820, 19821,
}

local function newMismatches(QD)
  local known = {}
  for i = 1, #KNOWN_UNPROVEN do
    known[KNOWN_UNPROVEN[i]] = true
  end
  local out = {}
  local bad = guard(QD.Q, QD.N, QD.O, QD.I)
  for i = 1, #bad do
    if not known[bad[i]] then
      out[#out + 1] = bad[i]
    end
  end
  return out
end

H.describe("0.17.14 guard: item-to-object links lie on a quest map", function()
  H.it("no I[] row outside the known list links objects off every quest map", function()
    local fresh = newMismatches(ns._QD)
    H.eq(#fresh, 0, "new mismatched I[] rows: " .. table.concat(fresh, ", "))
  end)

  H.it("negative control: re-breaking I[2006] to the Pyrewood signpost fails", function()
    local I = ns._QD.I
    local saved = I[2006]
    I[2006] = { nil, { 1690 } }
    local ok, fresh = pcall(newMismatches, ns._QD)
    I[2006] = saved
    H.isTrue(ok, tostring(fresh))
    H.eq(#fresh, 1)
    H.eq(fresh[1], 2006)
  end)

  H.it("KNOWN_UNPROVEN only shrinks", function()
    local LIMIT = 72 -- may only shrink: lower this when you remove ids
    H.isTrue(#KNOWN_UNPROVEN <= LIMIT, "KNOWN_UNPROVEN has " .. #KNOWN_UNPROVEN .. " ids, limit is " .. LIMIT)
  end)

  H.it("every KNOWN_UNPROVEN id is still flagged by the guard", function()
    local flagged = {}
    local bad = guard(ns._QD.Q, ns._QD.N, ns._QD.O, ns._QD.I)
    for i = 1, #bad do
      flagged[bad[i]] = true
    end
    for i = 1, #KNOWN_UNPROVEN do
      local id = KNOWN_UNPROVEN[i]
      H.isTrue(flagged[id], "remove id " .. id .. " from KNOWN_UNPROVEN")
    end
  end)
end)

-- Arrow: an open object objective (a tablet) and a mob nameplate.
local MAP = 1445 -- tests/wow_api.lua: linear, 4000 yd square
local TABLET_Q, OTHER_Q = 950, 951

local function arrowDB(otherDrop)
  return {
    Q = {
      [TABLET_Q] = { [6] = MAP, [19] = { 7001, 7002 } },
      [OTHER_Q] = { [6] = MAP, [17] = { 102 }, [19] = { 7003 } },
    },
    N = {
      [101] = { "Kurzen Commando", { { MAP, { { 52, 32 } } } } },
      [102] = { "Kurzen Headshrinker", { { MAP, { { 53, 33 } } } } },
      [103] = { "Bloodscalp Mystic", { { MAP, { { 51, 31 } } } } },
    },
    O = {
      [801] = { "Fall of Gurubashi", { { MAP, { { 50, 30 } } } } },
      [802] = { "Gri'lek the Wanderer", { { MAP, { { 50, 70 } } } } },
    },
    -- 7003: a world drop of the other quest (otherDrop sources incl. the Mystic).
    I = { [7001] = { nil, { 801 } }, [7002] = { nil, { 802 } }, [7003] = { otherDrop } },
    Lv = { [101] = 38, [102] = 38, [103] = 38 },
  }
end

local function fakeText()
  local t = { text = "" }
  function t:SetText(s)
    self.text = s or ""
  end
  return t
end

local function fakeTex()
  local t = { alpha = 1 }
  function t:SetAlpha(a)
    self.alpha = a
  end
  function t:SetTexCoord() end
  function t:SetRotation(r)
    self.rot = r
  end
  return t
end

local UNITS = { "UnitExists", "UnitIsPlayer", "UnitIsDead", "UnitCanAttack", "UnitIsTapDenied", "UnitName", "C_NamePlate" }

-- plate: the one nameplate's mob name. Restores everything, also on error.
local function withArrow(db, plate, fn)
  local saved = { QD = ns._QD, Arrow = ns.Arrow, player = _G.MockPlayer, accountDB = ns.accountDB }
  local savedUnits = {}
  for i = 1, #UNITS do
    savedUnits[i] = _G[UNITS[i]]
  end
  ns._QD = db
  ns.accountDB = { settings = {} }
  _G.MockPlayer = { level = 34, class = "ROGUE", race = "Human", faction = "Alliance",
    mapID = MAP, bestMapID = MAP, facing = 0, mapPositions = { [MAP] = { 0.52, 0.31 } } }
  _G.UnitExists = function(u)
    return u == "nameplate1" and plate ~= nil
  end
  _G.UnitIsPlayer = function()
    return false
  end
  _G.UnitIsDead = function()
    return false
  end
  _G.UnitCanAttack = function(_, u)
    return u == "nameplate1" and plate ~= nil
  end
  _G.UnitIsTapDenied = function()
    return false
  end
  _G.UnitName = function(u)
    return u == "nameplate1" and plate or nil
  end
  _G.C_NamePlate = {
    GetNamePlates = function()
      return plate and { { namePlateUnitToken = "nameplate1" } } or {}
    end,
  }
  assert(loadfile(root .. "/UI/Arrow.lua"))()
  local A = ns.Arrow
  A.frame = { IsShown = function() return true end, Show = function() end, Hide = function() end }
  A.tex, A.dist, A.obj = fakeTex(), fakeText(), fakeText()
  A.useSheet = false
  local ok, err = pcall(fn, A)
  ns._QD, ns.Arrow, _G.MockPlayer, ns.accountDB = saved.QD, saved.Arrow, saved.player, saved.accountDB
  for i = 1, #UNITS do
    _G[UNITS[i]] = savedUnits[i]
  end
  if not ok then
    error(err, 0)
  end
end

-- Tablet 1 read, tablet 2 (O[802] at 50, 70) open. otherObjs: the other
-- log quest's objectives (nil leaves it out of the log).
local function arrowWorld(otherObjs)
  local onQuest = {
    [TABLET_Q] = { objectives = {
      { type = "item", text = "Tablet One: 1/1", numRequired = 1, numFulfilled = 1, finished = true },
      { type = "item", text = "Tablet Two: 0/1", numRequired = 1, numFulfilled = 0, finished = false },
    } },
  }
  if otherObjs then
    onQuest[OTHER_Q] = { objectives = otherObjs }
  end
  return { level = 34, mapID = MAP, x = 52, y = 31, onQuest = onQuest, completed = {} }
end

local function aim(A, w)
  local step = ns.Areas.applyToStep({ id = "t-c", kind = "complete", quest = TABLET_Q,
    where = { mapID = MAP, x = 50, y = 30 } }, w)
  A:update(step, w)
  A:tick()
  return step
end

local function worldDrop()
  local list = { 103 }
  for i = 1, ns.QuestDB.GENERIC_DROP_SOURCES do
    list[#list + 1] = 2000 + i
  end
  return list
end

H.describe("0.17.14 arrow: object objective with a mob nameplate", function()
  H.it("an unrelated mob in view: the arrow points at the open tablet, no notice", function()
    withArrow(arrowDB(worldDrop()), "Bloodscalp Mystic", function(A)
      -- The other quest is open only through a world drop the Mystic shares.
      local step = aim(A, arrowWorld({
        { type = "item", text = "Silk Cloth: 0/10", numRequired = 10, numFulfilled = 0 },
      }))
      H.eq(step.where.x, 50, "the open tablet, not the read one")
      H.eq(step.where.y, 70)
      H.isTrue(A.lastAim ~= nil and A.lastAim.rotation ~= nil, "the arrow has a heading")
      H.isTrue(A.dist.text:find("yd", 1, true) ~= nil, "yards to the tablet")
      H.eq(A.tex.alpha, 1, "not dimmed")
      H.isTrue(not A.obj.text:find("Bloodscalp Mystic", 1, true), "no notice names the unrelated mob")
      H.isTrue(not A.dist.text:find("Bloodscalp Mystic", 1, true))
      H.isTrue(A:objectiveMobNames(step)["Bloodscalp Mystic"] == nil,
        "a world drop of another quest does not make the Mystic an objective mob")
    end)
  end)

  H.it("a mob of a quest whose objectives are all done is not named either", function()
    withArrow(arrowDB({ 103 }), "Bloodscalp Mystic", function(A)
      aim(A, arrowWorld({
        { type = "item", text = "Bloodscalp Ear: 10/10", numRequired = 10, numFulfilled = 10, finished = true },
      }))
      H.isTrue(not A.obj.text:find("Bloodscalp Mystic", 1, true))
    end)
  end)

  H.it("negative control: an open objective's mob is named, and the arrow still aims", function()
    withArrow(arrowDB({ 103 }), "Bloodscalp Mystic", function(A)
      -- 7003 now drops from the Mystic alone: a specific drop, still open.
      local step = aim(A, arrowWorld({
        { type = "item", text = "Bloodscalp Ear: 0/10", numRequired = 10, numFulfilled = 0 },
      }))
      -- An object step does not hunt, so the notice shows only in the area;
      -- the name set itself is what decides the match.
      local names = A:objectiveMobNames(step)
      H.isTrue(names["Bloodscalp Mystic"] == true, "the check can match")
      H.eq(step.where.y, 70, "still the open tablet")
      H.isTrue(A.dist.text:find("yd", 1, true) ~= nil, "yards kept")
    end)
  end)

  H.it("negative control: in the area a named mob rides alongside the arrow", function()
    withArrow(arrowDB({ 103 }), "Bloodscalp Mystic", function(A)
      local w = arrowWorld({
        { type = "item", text = "Bloodscalp Ear: 0/10", numRequired = 10, numFulfilled = 0 },
      })
      local step = { id = "t-c", kind = "complete", quest = TABLET_Q, inArea = true,
        area = { ns.Areas.packCluster(MAP, 50, 50, 30) }, areaKind = "area",
        where = { mapID = MAP, x = 50, y = 70 } }
      A:update(step, w)
      A:tick()
      H.eq(A.obj.text, "Bloodscalp Mystic in view")
      H.isTrue(A.dist.text:find("yd", 1, true) ~= nil, "yards to the tablet kept")
      H.eq(A.tex.alpha, 1, "the arrow still points")
    end)
  end)
end)
