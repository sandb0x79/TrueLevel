-- 0.17.56: an item start is a kill or loot step, never a talk step. Live
-- (2026-12-15): a level 23 priest in Duskwood at Tranquil Gardens Cemetery
-- (80.95, 64.54) saw "An Old History Book" (Q[337], started by item 2794,
-- dropped by 30-odd mobs) as "Loot the starting item from Flesh Eater" in
-- the window, while the arrow said "Talk to Skeletal Mage". makeStep named
-- the first level-fit dropper on the map (Flesh Eater, far west) but aimed
-- at another dropper's spawn beside the player; the re-aim then renamed
-- the arrow's mob without redrawing the window; and the arrow's caption and
-- arrival look treated every accept as a talk-to-NPC step.
local H = arg.harness
local ns = TrueLevel
local D = ns.Display

local DUSKWOOD = 1431
local BOOK = 337

local function world(x, y)
  return ns.Snapshot.fromTest({
    level = 23, class = "PRIEST", race = "Human", faction = "Alliance",
    mapID = DUSKWOOD, zone = "Duskwood", x = x, y = y,
  })
end

local function has(text, part)
  return text and part and text:find(part, 1, true) ~= nil
end

-- Every label that names the target names the same mob, and none says Talk.
local function assertOneMob(step, w)
  local mob = step.where and step.where.npc
  H.isTrue(mob and mob ~= "", "the step names its dropper")
  local caption = D.arrowObjective(step, w)
  H.isTrue(not has(caption, "Talk to"), "arrow caption: " .. tostring(caption))
  H.isTrue(has(caption, mob), "arrow names " .. tostring(mob) .. ": " .. tostring(caption))
  H.isTrue(has(step.text, mob), "window text names " .. tostring(mob) .. ": " .. tostring(step.text))
  H.isTrue(has(D.metaLine(step), mob), "window header names " .. tostring(mob))
  H.isTrue(not D.isTalkStep(step), "a drop start is not a talk step")
  H.isTrue(not D.arrivalState(step, 3, false), "no talk-step down-arrow beside the mob")
end

H.describe("0.17.56 an item start never says Talk to", function()
  H.it("An Old History Book at Tranquil Gardens names the mob the arrow aims at", function()
    local savedNow = _G.MockNow
    local ok, err = pcall(function()
      _G.MockNow = 0
      local w = world(80.95, 64.54)
      local step = ns.QuestDB.makeStep("accept", BOOK, w)
      H.isTrue(step and step.itemStart and step.dropMob, "a drop-mob item start")
      local built = step.where.npc
      assertOneMob(step, w)
      -- Walk off and back: the re-aim names each spot's owner, so standing
      -- where makeStep stood must give the name makeStep gave.
      ns.QuestDB.aimNearestSpot(step, { mapID = DUSKWOOD, x = 40, y = 75 })
      _G.MockNow = 5
      ns.QuestDB.aimNearestSpot(step, { mapID = DUSKWOOD, x = 80.95, y = 64.54 })
      H.eq(step.where.npc, built, "makeStep and the re-aim name the same dropper")
      assertOneMob(step, w)
    end)
    _G.MockNow = savedNow
    if not ok then
      error(err, 0)
    end
  end)

  H.it("an item dropped only by an object reads Loot <object>, not Talk to", function()
    local Q, O, I = 990811, 990821, 990831
    local QD = ns._QD
    QD.Q[Q] = { "Chest Test", 20, 15, 255, 0, DUSKWOOD, 0, 0, nil, nil, { I } }
    QD.O[O] = { "Battered Chest", { { DUSKWOOD, { { 50.0, 50.0 } } } } }
    QD.I[I] = { nil, { O } }
    local ok, err = pcall(function()
      local w = world(49, 49)
      local step = ns.QuestDB.makeStep("accept", Q, w)
      H.isTrue(step.itemStart, "item start")
      H.eq(step.where.npc, "Battered Chest")
      H.isTrue(has(step.text, "Battered Chest"), step.text)
      local caption = D.arrowObjective(step, w)
      H.eq(caption, "Loot Battered Chest")
      H.isTrue(not D.isTalkStep(step), "a loot start is not a talk step")
    end)
    QD.Q[Q], QD.O[O], QD.I[I] = nil, nil, nil
    if not ok then
      error(err, 0)
    end
  end)

  H.it("an object turn-in reads Click and gets no talk-step arrow; an NPC still does", function()
    local obj = {
      kind = "turnin", quest = 328, title = "The Hidden Key",
      where = { mapID = 1434, x = 43.7, y = 9.4, npc = "Bookie Herod's Records" },
    }
    H.eq(D.arrowObjective(obj, {}), "Click Bookie Herod's Records")
    H.isTrue(D.isTalkStep(obj), "an object giver or ender is still a talk step")
    H.isTrue(not D.isTalkStep({ kind = "accept", itemStart = true, where = { mapID = 1434, x = 43.7, y = 9.4, npc = "Flesh Eater" } }), "an item start is not a talk step")
    local npc = { kind = "accept", where = { mapID = 1434, x = 43.7, y = 9.4, npc = "Lieutenant Doren", object = false } }
    H.eq(D.arrowObjective(npc, {}), "Talk to Lieutenant Doren")
    H.isTrue(D.isTalkStep(npc), "negative control: an NPC giver is a talk step")
  end)
end)
