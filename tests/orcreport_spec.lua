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
  return world(extra)
end

H.describe("0.7.3 Swamplight Manor: Soothing Spices before The Orc Report", function()
  H.it("Soothing Spices 0/3 stays current; Orc Report to Aden is held", function()
    local g = ns.Registry.get("alliance-30-45")
    local w = manorWorld()
    local r = resolve(g, w)
    H.notNil(r.current)
    H.eq(r.current.quest, 1218)
    H.eq(r.current.kind, "complete")
    H.neq(r.current.quest, 1219)
    H.neq(r.current.where and r.current.where.npc, "Lieutenant Aden")
    local yards = ns.Planner.stepYards(r.current, w)
    H.isTrue(yards <= ns.Planner.HOLD_YARDS, "spices objective must stay on this leg, yards=" .. tostring(yards))
    local why = r.whyPick or ""
    H.isTrue(why:find("Held", 1, true) ~= nil, "why should mention Held, got " .. why)
    H.isTrue(why:find("Theramore", 1, true) ~= nil, "why should name Theramore, got " .. why)
    local found
    if r.whyList then
      for i = 1, #r.whyList do
        if r.whyList[i].quest == 1219 then
          found = r.whyList[i]
        end
      end
    end
    H.notNil(found, "Orc Report should still be a candidate")
    H.isTrue(found.held, "Orc Report must be held")
  end)

  H.it("does not stick on Aden after a just-accepted Orc Report", function()
    local g = ns.Registry.get("alliance-30-45")
    local w = manorWorld()
    local p = progress()
    p.lastStepId = "a30-1219-t"
    local r = resolve(g, w, p)
    H.eq(r.current.quest, 1218)
    H.eq(r.current.kind, "complete")
  end)

  H.it("The Orc Report is an item/object start whose turn-in is Lieutenant Aden in Theramore", function()
    H.isTrue(ns.QuestDB.isItemStart(1219))
    H.eq(ns.QuestDB.startObjectName(1219), "Loose Dirt")
    local ender = ns.QuestDB.enderWhere(1219, { mapID = DUST, x = 55.5, y = 26.0 })
    H.notNil(ender)
    H.eq(ender.mapID, DUST)
    H.isTrue(ender.x >= 64 and ender.x <= 70, "Aden x=" .. tostring(ender.x))
    H.isTrue(ender.y >= 46 and ender.y <= 52, "Aden y=" .. tostring(ender.y))
    local npc = ns.QuestDB.enderNpcName(1219)
    H.notNil(npc)
    H.isTrue(npc:find("Lieutenant", 1, true) ~= nil, "ender npc=" .. tostring(npc))
    local step = ns.QuestDB.makeStep("accept", 1219, { mapID = DUST, x = 55.5, y = 26.0, level = 34, faction = "Alliance" })
    H.notNil(step)
    H.isTrue(step.itemStart)
    H.isTrue(step.text:find("Loose Dirt", 1, true) ~= nil, step.text)
  end)

  H.it("Soothing Spices has no mob drop table; complete stays at Jarl", function()
    H.isFalse(ns.QuestDB.hasListedObjectives(1218) and ns._QD.I[3713] ~= nil)
    H.isTrue(ns.QuestDB.hasListedObjectives(1218), "obj item 3713 is listed")
    H.eq(ns._QD.I[3713], nil, "3713 is a vendor reagent, not a creature drop")
    local obj = ns.QuestDB.objectiveWhere(1218, { mapID = DUST, x = 55.5, y = 26.0 })
    -- Dump places Jarl on Barrens; the guide complete step is the live arrow.
    local g = ns.Registry.get("alliance-30-45")
    local w = manorWorld()
    local r = resolve(g, w)
    H.eq(r.current.where.mapID, DUST)
    H.isTrue(
      math.abs((r.current.where.x or 0) - 55.4) < 1.0,
      "complete should sit at Jarl 55.4, 26.3, got "
        .. tostring(r.current.where.x) .. "," .. tostring(r.current.where.y)
    )
  end)

  H.it("isDelivery covers complete-on-accept talk-tos, not unfinished kills", function()
    local w = manorWorld()
    H.isTrue(ns.Planner.isDelivery({ kind = "turnin", quest = 1219 }, w))
    H.isTrue(ns.Planner.isDelivery({ kind = "complete", quest = 1219 }, w))
    H.isFalse(ns.Planner.isDelivery({ kind = "complete", quest = 1218 }, w))
  end)

  H.it("turns Soothing Spices in at Jarl before running to Aden", function()
    local g = ns.Registry.get("alliance-30-45")
    local w = manorWorld({
      onQuest = {
        [1218] = {
          complete = false,
          objectives = { { text = "Soothing Spices: 3/3", numFulfilled = 3, numRequired = 3, finished = true } },
        },
        [1219] = { complete = true, objectives = {} },
      },
    })
    local r = resolve(g, w)
    H.eq(r.current.quest, 1218)
    H.eq(r.current.kind, "turnin")
    H.isTrue((r.current.where.x or 0) < 62, "Jarl is not Theramore, x=" .. tostring(r.current.where.x))
    H.isTrue((r.whyPick or ""):find("Held", 1, true) ~= nil, r.whyPick)
    H.eq(ns.Planner.hubLabel(r.current), "Swamplight Manor")
  end)

  H.it("batches The Orc Report with other Theramore hand-ins in /tl why", function()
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
    H.eq(r.current.quest, 1218)
    H.eq(r.current.kind, "complete")
    local why = r.whyPick or ""
    H.isTrue(why:find("Held: deliver when you return to Theramore with 2 other turn-ins", 1, true) ~= nil, why)
    local heldAden
    for i = 1, #(r.whyList or {}) do
      if r.whyList[i].quest == 1219 then
        heldAden = r.whyList[i]
      end
    end
    H.notNil(heldAden)
    H.isTrue(heldAden.held)
  end)
end)
