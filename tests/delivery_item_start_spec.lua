-- 0.17.40: the cMaNGOS build fills row field 11 with the item an NPC hands
-- you on accept, not only with items that start a quest. Grimand Elmore
-- gives Stormpike's Delivery (Q353) and its package, so the guide said
-- "Loot the item that starts Stormpike's Delivery." as an optional step.
-- isItemStart is true only with no NPC giver, no object giver and a start
-- item; a quest only an object gives keeps its "Loot <object>" step.
local H = arg.harness
local ns = TrueLevel
local QD = ns.QuestDB

local STORMWIND, WESTFALL, ELWYNN, DUST = 1453, 1436, 1429, 1445
local DELIVERY = 353 -- Stormpike's Delivery: Grimand Elmore hands you the package
local REPORT = 54 -- Report to Goldshire: Marshal McBride hands you a letter
local STEW = 36 -- Westfall Stew: Salma Saldean hands you the stew
local DEED = 184 -- Furlbrow's Deed: only the dropped deed starts it
local ORC = 1219 -- The Orc Report: only the Loose Dirt object starts it

local function at(level, mapID, x, y, faction, race, class)
  return ns.Snapshot.fromTest({
    level = level, mapID = mapID, x = x, y = y,
    faction = faction or "Alliance", race = race or "Human", class = class or "WARRIOR",
  })
end

H.describe("0.17.40 item start needs no giver", function()
  H.it("the data still lists the handed item in field 11 (the case this guards)", function()
    H.notNil(QD.row(DELIVERY)[11], "Q353 field 11")
    H.notNil(QD.row(DELIVERY)[9], "Q353 NPC giver")
  end)

  H.it("a quest an NPC hands you with an item is not an item start", function()
    H.eq(QD.isItemStart(DELIVERY), false)
    H.eq(QD.isItemStart(REPORT), false)
    H.eq(QD.isItemStart(STEW), false)
    H.eq(QD.lootStart(DELIVERY), false)
  end)

  H.it("a quest only an object gives is not an item start but is still a loot start", function()
    H.eq(QD.isItemStart(ORC), false)
    H.eq(QD.lootStart(ORC), true)
  end)

  H.it("a quest only a dropped item starts is an item start", function()
    H.eq(QD.isItemStart(DEED), true)
    H.eq(QD.lootStart(DEED), true)
  end)

  H.it("Stormpike's Delivery is a plain pickup at Grimand Elmore", function()
    local step = QD.makeStep("accept", DELIVERY, at(14, STORMWIND, 60, 70))
    H.notNil(step)
    H.isNil(step.itemStart)
    H.eq(step.optional, false)
    H.eq(step.text, "Pick up Stormpike's Delivery.")
  end)

  H.it("Report to Goldshire and Westfall Stew are plain pickups", function()
    local report = QD.makeStep("accept", REPORT, at(4, ELWYNN, 48, 42))
    H.isNil(report.itemStart)
    H.eq(report.text, "Pick up Report to Goldshire.")
    local stew = QD.makeStep("accept", STEW, at(10, WESTFALL, 56, 31))
    H.isNil(stew.itemStart)
    H.eq(stew.text, "Pick up Westfall Stew.")
  end)

  H.it("Furlbrow's Deed keeps its optional loot step", function()
    local step = QD.makeStep("accept", DEED, at(9, WESTFALL, 50, 50))
    H.eq(step.itemStart, true)
    H.eq(step.optional, true)
    H.isTrue(step.text:find("^Loot ") ~= nil, "loot text: " .. tostring(step.text))
    H.isTrue(step.text:find("Furlbrow's Deed", 1, true) ~= nil, "names the quest: " .. tostring(step.text))
  end)

  H.it("The Orc Report keeps its Loose Dirt step", function()
    local step = QD.makeStep("accept", ORC, at(35, DUST, 55, 26))
    H.eq(step.itemStart, true)
    H.eq(step.optional, true)
    H.eq(step.text, "Loot Loose Dirt (starts The Orc Report).")
  end)
end)
