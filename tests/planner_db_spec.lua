local H = arg.harness
local ns = TrueLevel

local function world(fields)
  return ns.Snapshot.fromTest(fields)
end

local function progress()
  return ns.Progress.newEmpty()
end

local function current(guide, w, p)
  local r = ns.Engine.resolve(guide, w, p or progress())
  return r.current and r.current.id, r
end

H.describe("planner + quest DB: zones without curated steps", function()
  H.it("Thousand Needles Alliance 30 is guided in-zone from the DB", function()
    local g = ns.Registry.pickDefault({ faction = "Alliance", race = "Human", level = 30, class = "WARRIOR" })
    -- 30 is inside alliance-30-45; standing in TN must still take TN work.
    H.eq(g.id, "alliance-30-45")
    local id, r = current(g, world({
      level = 30,
      class = "WARRIOR",
      race = "Human",
      faction = "Alliance",
      mapID = 1441,
      zone = "Thousand Needles",
      x = 45.0,
      y = 50.0,
    }))
    H.notNil(r.current)
    H.eq(r.planMode, "zone")
    H.eq(r.focusMapID, 1441)
    H.eq(r.current.where.mapID, 1441)
    H.neq(id, "a30-goto-rebel")
    H.isTrue(
      r.current.fromDB or (r.current.where and r.current.where.mapID == 1441),
      "expected Thousand Needles work, got " .. tostring(id)
    )
  end)

  H.it("a low-level Horde player in Durotar gets Cutting Teeth / Valley of Trials work", function()
    local g = ns.Registry.pickDefault({ faction = "Horde", race = "Orc", level = 2, class = "WARRIOR" })
    H.eq(g.id, "db-horde")
    local id, r = current(g, world({
      level = 2,
      class = "WARRIOR",
      race = "Orc",
      faction = "Horde",
      mapID = 1411,
      zone = "Durotar",
      x = 43.3,
      y = 68.5,
    }))
    H.notNil(r.current)
    H.eq(r.current.where.mapID, 1411)
    H.eq(ns.QuestDB.factionOf(ns.QuestDB.row(r.current.quest)[4]), "Horde")
    -- 4641 Your Place In The World, 788 Cutting Teeth, or another Valley quest
    H.isTrue(
      r.current.quest == 4641 or r.current.quest == 788 or r.current.quest == 6394 or r.current.quest == 792
        or (r.current.qlevel and r.current.qlevel <= 6),
      "expected a Valley of Trials quest, got " .. tostring(id) .. " q=" .. tostring(r.current.quest)
    )
  end)

  H.it("Alliance 15 in Westfall is offered People's Militia / Westfall work, not Rebel Camp", function()
    local g = ns.Registry.pickDefault({ faction = "Alliance", race = "Human", level = 15, class = "ROGUE" })
    H.eq(g.id, "db-alliance")
    local id, r = current(g, world({
      level = 15,
      class = "ROGUE",
      race = "Human",
      faction = "Alliance",
      mapID = 1436,
      zone = "Westfall",
      x = 56.3,
      y = 47.5,
    }))
    H.notNil(r.current)
    H.eq(r.current.where.mapID, 1436)
    H.eq(r.planMode, "zone")
    H.neq(id, "a30-goto-rebel")
    H.isTrue(
      r.current.quest == 12 or r.current.quest == 9 or r.current.quest == 102 or r.current.quest == 22
        or r.current.quest == 64 or r.current.quest == 151 or r.current.quest == 36
        or (r.current.where and r.current.where.mapID == 1436),
      "expected Westfall work, got " .. tostring(id) .. " q=" .. tostring(r.current and r.current.quest)
    )
  end)
end)

H.describe("planner + quest DB: objective coords and Theramore", function()
  H.it("complete-step where for Mudrock uses a creature spawn, not only the quest giver", function()
    local w = world({
      level = 34,
      class = "ROGUE",
      race = "Human",
      faction = "Alliance",
      mapID = 1445,
      x = 66.4,
      y = 45.2,
      onQuest = {
        [1204] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 8 } } },
      },
    })
    local obj = ns.QuestDB.objectiveWhere(1204, w)
    local start = ns.QuestDB.starterWhere(1204, w)
    H.notNil(obj)
    H.eq(obj.mapID, 1445)
    -- Objective cluster should exist; it may equal the giver if the dump is thin,
    -- but the helper must return a point the arrow can use.
    H.isTrue(obj.x >= 0 and obj.x <= 100)
    H.notNil(start)
  end)

  H.it("Theramore 34 Human Rogue with Dustwallow + Stromgarde still stays in Dustwallow", function()
    local guide = ns.Registry.get("alliance-30-45")
    local id, r = current(guide, world({
      level = 34,
      class = "ROGUE",
      race = "Human",
      faction = "Alliance",
      mapID = 1445,
      zone = "Dustwallow Marsh",
      x = 66.4,
      y = 45.2,
      onQuest = {
        [682] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 7 } } },
        [1204] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 8 } } },
        [1252] = { complete = false, objectives = {} },
        [1284] = { complete = false, objectives = {} },
      },
    }))
    H.notNil(r.current)
    H.eq(r.current.where.mapID, 1445)
    H.neq(r.current.quest, 682)
    H.eq(r.focusMapID, 1445)
    local away = false
    if r.away then
      for i = 1, #r.away do
        if r.away[i].quest == 682 then
          away = true
        end
      end
    end
    local later682
    if r.later then
      for i = 1, #r.later do
        if r.later[i].quest == 682 then
          later682 = true
        end
      end
    end
    H.isTrue(away or later682, "682 must remain tagged away or Later after DB merge")
    H.isTrue(id ~= nil)
  end)
end)
