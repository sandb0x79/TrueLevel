local H = arg.harness
local ns = TrueLevel

local DUST = 1445

local function world(fields)
  return ns.Snapshot.fromTest(fields)
end

local function progress()
  return ns.Progress.newEmpty()
end

local function resolve(guide, w, p)
  return ns.Engine.resolve(guide, w, p or progress())
end

local function manorWorld(extra)
  extra = extra or {}
  extra.level = extra.level or 34
  extra.class = extra.class or "ROGUE"
  extra.race = extra.race or "Human"
  extra.faction = extra.faction or "Alliance"
  extra.mapID = DUST
  extra.zone = extra.zone or "Dustwallow Marsh"
  extra.x = extra.x or 55.5
  extra.y = extra.y or 26.0
  extra.onQuest = extra.onQuest or {
    [1218] = {
      complete = false,
      objectives = { { text = "Soothing Spices: 0/3", numFulfilled = 0, numRequired = 3, finished = false } },
    },
    [1219] = { complete = true, objectives = {} },
  }
  extra.itemCount = extra.itemCount or { [3713] = 0 }
  return world(extra)
end

local function isTheramore(step)
  return step and step.where and (step.where.x or 0) >= 62
end

H.describe("0.7.4 Swamplight Manor: buy spices in Theramore, then Jarl", function()
  H.it("0/3 empty bags goes to Theramore (buy or Aden), not Jarl", function()
    local g = ns.Registry.get("alliance-30-45")
    local w = manorWorld()
    local r = resolve(g, w)
    H.notNil(r.current)
    H.isTrue(isTheramore(r.current), "current should be in Theramore, got x="
      .. tostring(r.current.where and r.current.where.x) .. " kind=" .. tostring(r.current.kind)
      .. " quest=" .. tostring(r.current.quest))
    H.isTrue(
      (r.current.kind == "buy" and r.current.quest == 1218)
        or (r.current.kind == "turnin" and r.current.quest == 1219),
      "expected buy spices or Aden, got " .. tostring(r.current.kind) .. " " .. tostring(r.current.quest)
    )
    H.neq(r.current.kind, "complete")
    local hasBuy, hasAden
    if r.current.kind == "buy" then
      hasBuy = true
    end
    if r.current.quest == 1219 then
      hasAden = true
    end
    if r.next then
      if r.next.kind == "buy" and r.next.quest == 1218 then
        hasBuy = true
      end
      if r.next.quest == 1219 then
        hasAden = true
      end
    end
    if r.whyList then
      for i = 1, #r.whyList do
        if r.whyList[i].kind == "buy" and r.whyList[i].quest == 1218 then
          hasBuy = true
        end
        if r.whyList[i].quest == 1219 then
          hasAden = true
        end
      end
    end
    H.isTrue(hasBuy, "Theramore visit must include the spice buy")
    H.isTrue(hasAden, "Theramore visit must include The Orc Report")
  end)

  H.it("buy step names Helenia Olden in Theramore at ~66.4, 51.5", function()
    local w = manorWorld()
    local vend = ns.QuestDB.pickVendor(3713, w)
    H.notNil(vend)
    H.eq(vend.name, "Helenia Olden")
    H.eq(vend.where.mapID, DUST)
    H.isTrue(math.abs(vend.where.x - 66.4) < 0.6, "x=" .. tostring(vend.where.x))
    H.isTrue(math.abs(vend.where.y - 51.5) < 0.6, "y=" .. tostring(vend.where.y))
    H.eq(vend.hub, "Theramore")
    local step = ns.QuestDB.makeBuyStep(1218, w)
    H.notNil(step)
    H.eq(step.kind, "buy")
    H.eq(step.buyCount, 3)
    H.isTrue(step.text:find("Helenia Olden", 1, true) ~= nil, step.text)
    H.isTrue(step.text:find("Theramore", 1, true) ~= nil, step.text)
    H.isTrue(step.text:find("1s 60c", 1, true) ~= nil, step.text)
  end)

  H.it("skips the buy when GetItemCount already has 3 spices", function()
    local g = ns.Registry.get("alliance-30-45")
    local w = manorWorld({ itemCount = { [3713] = 3 } })
    H.isFalse(ns.QuestDB.vendorBuyNeeded(1218, w))
    local r = resolve(g, w)
    H.eq(r.current.quest, 1218)
    H.isTrue(r.current.kind == "complete" or r.current.kind == "turnin")
    H.isTrue((r.current.where.x or 0) < 62, "Jarl is not Theramore")
    local why = r.whyPick or ""
    H.isTrue(why:find("Held", 1, true) ~= nil, why)
    H.isTrue(why:find("Theramore", 1, true) ~= nil, why)
  end)

  H.it("does not stick on Jarl complete while the buy is still needed", function()
    local g = ns.Registry.get("alliance-30-45")
    local w = manorWorld()
    local p = progress()
    p.lastStepId = "a30-1218-c"
    local r = resolve(g, w, p)
    H.isTrue(isTheramore(r.current), "hysteresis must not keep Jarl over Theramore")
    H.neq(r.current.kind, "complete")
  end)

  H.it("The Orc Report is an item/object start whose turn-in is Lieutenant Aden in Theramore", function()
    -- 0.17.40: object-only givers are loot starts, not item starts.
    H.isTrue(ns.QuestDB.lootStart(1219))
    H.eq(ns.QuestDB.startObjectName(1219), "Loose Dirt")
    local ender = ns.QuestDB.enderWhere(1219, { mapID = DUST, x = 55.5, y = 26.0 })
    H.notNil(ender)
    H.eq(ender.mapID, DUST)
    H.isTrue(ender.x >= 64 and ender.x <= 70, "Aden x=" .. tostring(ender.x))
    H.isTrue(ender.y >= 46 and ender.y <= 52, "Aden y=" .. tostring(ender.y))
    local npc = ns.QuestDB.enderNpcName(1219)
    H.notNil(npc)
    H.isTrue(npc:find("Lieutenant", 1, true) ~= nil, "ender npc=" .. tostring(npc))
  end)

  H.it("Soothing Spices is a vendor reagent with no mob drop table", function()
    H.isTrue(ns.QuestDB.hasListedObjectives(1218))
    H.eq(ns._QD.I[3713], nil)
    H.notNil(ns.QuestDB.vendorRow(3713))
    H.eq(ns.QuestDB.vendorRow(3713)[1], "Soothing Spices")
    H.eq(ns.QuestDB.vendorRow(3713)[2], 160)
  end)

  H.it("turns Soothing Spices in at Jarl once 3/3, holding Aden", function()
    local g = ns.Registry.get("alliance-30-45")
    local w = manorWorld({
      onQuest = {
        [1218] = {
          complete = false,
          objectives = { { text = "Soothing Spices: 3/3", numFulfilled = 3, numRequired = 3, finished = true } },
        },
        [1219] = { complete = true, objectives = {} },
      },
      itemCount = { [3713] = 3 },
    })
    local r = resolve(g, w)
    H.eq(r.current.quest, 1218)
    H.eq(r.current.kind, "turnin")
    H.isTrue((r.current.where.x or 0) < 62, "Jarl is not Theramore, x=" .. tostring(r.current.where.x))
    H.isTrue((r.whyPick or ""):find("Held", 1, true) ~= nil, r.whyPick)
    H.eq(ns.Planner.hubLabel(r.current), "Swamplight Manor")
  end)

  H.it("batches Aden with other Theramore hand-ins on the spice buy run", function()
    local g = ns.Registry.get("alliance-30-45")
    local w = manorWorld({
      onQuest = {
        [1218] = {
          complete = false,
          objectives = { { text = "Soothing Spices: 0/3", numFulfilled = 0, numRequired = 3, finished = false } },
        },
        [1219] = { complete = true, objectives = {} },
        [1284] = { complete = true, objectives = {} },
        [1252] = { complete = true, objectives = {} },
      },
    })
    local r = resolve(g, w)
    H.isTrue(isTheramore(r.current), "should stay in Theramore for the batch")
    local theramore = 0
    if r.whyList then
      for i = 1, #r.whyList do
        local e = r.whyList[i]
        if e.quest == 1219 or e.quest == 1284 or e.quest == 1252 or e.kind == "buy" then
          theramore = theramore + 1
        end
      end
    end
    H.isTrue(theramore >= 2, "expected several Theramore stops in /tl why")
  end)
end)
