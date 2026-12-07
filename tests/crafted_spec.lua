local H = arg.harness
local ns = TrueLevel

local DUST = 1445

local function progress()
  return ns.Progress.newEmpty()
end

local function withSettings(fn)
  local prevAccount, prevNs = TrueLevelAccountDB, ns.accountDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  local ok, err = pcall(fn)
  TrueLevelAccountDB = prevAccount
  ns.accountDB = prevNs
  if not ok then
    error(err)
  end
end

-- Screenshot 0.7.7: 34 Alliance at Dreadmurk Shore 57.8, 18.8, Jarl Needs a
-- Blade 0/1 Moonsteel Broadsword, arrow sitting at 0 yd on a fake Razorspine.
local function dreadmurk(extra)
  local w = ns.Snapshot.fromTest({
    level = 34,
    class = "ROGUE",
    race = "Human",
    faction = "Alliance",
    mapID = DUST,
    zone = "Dustwallow Marsh",
    x = 57.8,
    y = 18.8,
    onQuest = {
      [1203] = {
        complete = false,
        objectives = {
          { text = "Moonsteel Broadsword: 0/1", numFulfilled = 0, numRequired = 1, finished = false },
        },
      },
    },
    completed = { [1206] = true, [1218] = true },
    itemCount = { [3853] = 0 },
  })
  if extra then
    for k, v in pairs(extra) do
      w[k] = v
    end
  end
  return w
end

local function findGuideStep(g, id)
  for i = 1, #g.steps do
    if g.steps[i].id == id then
      return g.steps[i]
    end
  end
  return nil
end

H.describe("0.7.8 Jarl Needs a Blade / Moonsteel Broadsword", function()
  H.it("quest 1203 is Moonsteel Broadsword, not a Razorspine kill", function()
    local q = ns.QuestDB.row(1203)
    H.notNil(q)
    H.eq(q[1], "Jarl Needs a Blade")
    H.isTrue(type(q[19]) == "table" and q[19][1] == 3853, "oi must be item 3853")
    H.isFalse(type(q[17]) == "table" and q[17][1] ~= nil, "no creature objectives")
    H.isFalse(ns.QuestDB.isKillLootObjective(1203))
    H.isTrue(ns.QuestDB.isCraftedObjective(1203))
    H.eq(ns.QuestDB.craftedObjectiveItem(1203), 3853)
    local row = ns.QuestDB.craftedRow(3853)
    H.notNil(row)
    H.eq(row[1], "Moonsteel Broadsword")
    H.eq(row[2], "Blacksmithing")
    H.eq(row[3], 3496)
    H.isFalse(ns.QuestDB.itemHasDrops(3853))
    H.isNil(ns.QuestDB.vendorRow(3853))
  end)

  H.it("guide complete text is crafted/AH, not Kill Razorspine", function()
    local g = ns.Registry.get("alliance-30-45")
    local step = findGuideStep(g, "a30-1203-c")
    H.notNil(step)
    H.isTrue(step.text:find("Auction House", 1, true) ~= nil, step.text)
    H.isTrue(step.text:find("Blacksmith", 1, true) ~= nil, step.text)
    H.isTrue(step.text:find("Razorspine", 1, true) == nil, step.text)
    H.isTrue(not step.where or step.where.npc ~= "Razorspine")
  end)

  H.it("Dreadmurk 57.8, 18.8 does not sit on Razorspine at 0 yd", function()
    withSettings(function()
      ns.accountDB.settings.overLevel = 3
      local g = ns.Registry.get("alliance-30-45")
      local w = dreadmurk()
      local r = ns.Engine.resolve(g, w, progress())
      H.notNil(r.current)
      if r.current.quest == 1203 then
        H.neq(r.current.kind, "complete", "crafted complete must never be the main step")
        H.neq(r.current.kind, "turnin", "unready turn-in must not be current")
      end
      if r.current.where then
        H.isFalse(r.current.where.npc == "Razorspine")
        if r.current.where.x and r.current.where.y then
          local same = math.abs(r.current.where.x - 57.8) < 0.15
            and math.abs(r.current.where.y - 18.8) < 0.15
          H.isFalse(same and r.current.kind == "complete", "must not pin the fake Razorspine coordinate")
        end
      end
      local hint = ns.Display.whereHint(r.current, w)
      H.isTrue(hint:find("0 yd", 1, true) == nil or r.current.kind ~= "complete", hint)
    end)
  end)

  H.it("crafted complete is away as Needs crafted item until the sword is in bags", function()
    withSettings(function()
      ns.accountDB.settings.overLevel = 3
      local g = ns.Registry.get("alliance-30-45")
      local w = dreadmurk()
      local r = ns.Engine.resolve(g, w, progress())
      H.notNil(r.away)
      local hint = ns.Display.awayHint(r.away)
      H.isTrue(hint:find("Needs crafted item", 1, true) ~= nil, hint)
      H.isTrue(hint:find("Jarl Needs a Blade", 1, true) ~= nil, hint)
      H.isTrue(ns.Planner.isCraftedHold({ kind = "complete", quest = 1203 }, w))
    end)
  end)

  H.it("Moonsteel in bags makes the Jarl turn-in a normal step", function()
    withSettings(function()
      ns.accountDB.settings.overLevel = 3
      local g = ns.Registry.get("alliance-30-45")
      local w = dreadmurk({
        itemCount = { [3853] = 1 },
        onQuest = {
          [1203] = {
            complete = true,
            objectives = {
              { text = "Moonsteel Broadsword: 1/1", numFulfilled = 1, numRequired = 1, finished = true },
            },
          },
        },
      })
      H.isTrue(ns.Engine.questReady(w, 1203))
      H.isFalse(ns.Planner.isCraftedHold({ kind = "complete", quest = 1203 }, w))
      local r = ns.Engine.resolve(g, w, progress())
      H.notNil(r.current)
      H.eq(r.current.quest, 1203)
      H.eq(r.current.kind, "turnin")
    end)
  end)

  H.it("points a crafted complete at a named Auctioneer, not Jarl's shore", function()
    local w = dreadmurk()
    local step = {
      id = "a30-1203-c",
      kind = "complete",
      quest = 1203,
      title = "Jarl Needs a Blade",
      text = "Kill Razorspine north of Jarl for the razor-sharp sword.",
      where = { mapID = DUST, map = "Dustwallow Marsh", x = 57.8, y = 18.8, npc = "Razorspine" },
      optional = true,
    }
    local aimed = ns.Areas.applyToStep(step, w)
    H.isTrue(aimed.crafted)
    H.isTrue(aimed.optional)
    H.isTrue(aimed.text:find("Auction House", 1, true) ~= nil, aimed.text)
    H.isTrue(aimed.where and aimed.where.npc and aimed.where.npc:find("Auctioneer", 1, true),
      tostring(aimed.where and aimed.where.npc))
    H.neq(aimed.where.npc, "Razorspine")
    H.isFalse(aimed.where.x == 57.8 and aimed.where.y == 18.8)
  end)
end)

H.describe("0.7.8 spawn-derived kill/loot coordinates", function()
  H.it("retargets spread completes from cMaNGOS clusters, not the inn pin", function()
    local w = ns.Snapshot.fromTest({
      level = 34, faction = "Alliance", mapID = DUST, x = 65.85, y = 46.00,
    })
    local step = {
      id = "a30-1204-c",
      kind = "complete",
      quest = 1204,
      where = { mapID = DUST, map = "Dustwallow Marsh", x = 66.3, y = 45.5, npc = "Morgan Stern" },
    }
    local aimed = ns.Areas.applyToStep(step, w)
    H.isTrue(aimed.areaKind == "area")
    H.isTrue(aimed.where.coordsVerified)
    H.isTrue(aimed.where.y < 45, "edge y=" .. tostring(aimed.where.y))
    H.isFalse(aimed.locationUnverified and true or false)
  end)

  H.it("marks a kill/loot complete with no spawn data as location unverified, no precise pin", function()
    local w = ns.Snapshot.fromTest({
      level = 34, faction = "Alliance", mapID = DUST, x = 57.8, y = 18.8,
    })
    local step = {
      kind = "complete",
      quest = 99991,
      kill = true,
      where = { mapID = DUST, map = "Dustwallow Marsh", x = 57.8, y = 18.8, npc = "Invented" },
    }
    local aimed = ns.Areas.applyToStep(step, w)
    H.isTrue(aimed.locationUnverified)
    H.isNil(aimed.where.x)
    H.isFalse(aimed.preciseArrow ~= false)
  end)

  H.it("labels a single-spawn complete as rare/single spawn", function()
    local Q, N = ns._QD.Q, ns._QD.N
    local found, spawn
    for id, q in pairs(Q) do
      if type(q[17]) == "table" and q[17][1] and not q[17][2] then
        local npc = N[q[17][1]]
        local packed = npc and npc[2]
        local n, last = 0, nil
        if type(packed) == "table" then
          for i = 1, #packed do
            local pts = packed[i][2]
            if type(pts) == "table" then
              for j = 1, #pts do
                n = n + 1
                last = { mapID = packed[i][1], x = pts[j][1], y = pts[j][2] }
              end
            end
          end
        end
        if n == 1 and last then
          found = id
          spawn = last
          break
        end
      end
    end
    H.notNil(found, "expected at least one single-spawn kill quest in the DB")
    local w = ns.Snapshot.fromTest({
      level = 40, faction = "Alliance", mapID = spawn.mapID, x = spawn.x, y = spawn.y,
    })
    local step = {
      kind = "complete",
      quest = found,
      title = "Rare",
      qlevel = 35,
      where = { mapID = spawn.mapID, x = 1, y = 1 },
    }
    local aimed = ns.Areas.applyToStep(step, w)
    H.isTrue(aimed.singleSpawn, "quest " .. tostring(found) .. " should be singleSpawn")
    local label = ns.Display.kindLabel(aimed)
    H.isTrue(label:find("rare/single spawn", 1, true) ~= nil, label)
    local base = ns.Planner.objectiveSeconds({
      kind = "complete", quest = found, qlevel = 35, title = "Rare",
    }, { level = 34 })
    local rare = ns.Planner.objectiveSeconds(aimed, { level = 34 })
    H.isTrue(rare >= base * 4, "rare wait must tank XP/min, base=" .. base .. " rare=" .. rare)
  end)

  H.it("audit: curated Kill completes either have spawn drops or are not invented Razorspine-style pins", function()
    local invented = {}
    local guides = ns.Registry.list()
    for g = 1, #guides do
      local guide = guides[g]
      for i = 1, #guide.steps do
        local s = guide.steps[i]
        if s.kind == "complete" and s.quest and s.text and s.text:find("Kill", 1, true) then
          if ns.QuestDB.isCraftedObjective(s.quest) then
            invented[#invented + 1] = s.id .. " q" .. tostring(s.quest)
          elseif not ns.QuestDB.isKillLootObjective(s.quest)
            and not ns.QuestDB.talkToOtherNpc(s.quest) then
            invented[#invented + 1] = s.id .. " q" .. tostring(s.quest)
          end
        end
      end
    end
    H.eq(#invented, 0, "invented kill/loot pins: " .. table.concat(invented, ", "))
  end)
end)

H.describe("0.7.8 unverified location and 30-yd skip hint", function()
  H.it("shows Not here? /tl skip within 30 yd of an unfinished kill", function()
    local step = {
      kind = "complete",
      quest = 1204,
      title = "Mudrock Soup and Bugs",
      where = { mapID = DUST, map = "Dustwallow Marsh", x = 57.8, y = 18.8 },
    }
    local world = {
      mapID = DUST,
      x = 57.8,
      y = 18.8,
      onQuest = {
        [1204] = {
          complete = false,
          objectives = { { text = "Forked Mudrock Tongue: 0/8", numFulfilled = 0, numRequired = 8, finished = false } },
        },
      },
    }
    H.isTrue(ns.Planner.isKillObjective(step))
    H.eq(ns.Display.arrowDistance(step, 0, world), "Not here? /tl skip")
    H.eq(ns.Display.arrowDistance(step, 29, world), "Not here? /tl skip")
    H.eq(ns.Display.arrowDistance(step, 31, world), "31 yd")
    local hint = ns.Display.whereHint(step, world)
    H.isTrue(hint:find("Not here? /tl skip", 1, true) ~= nil, hint)
  end)

  H.it("unverified complete is low-confidence and not stay-work", function()
    local step = { kind = "complete", quest = 99991, locationUnverified = true, optional = true }
    H.isTrue(ns.Planner.isLowConfidence(step, { level = 34 }))
  end)
end)

H.describe("0.7.8 /tl skip skips the whole quest", function()
  H.it("skipping Jarl Needs a Blade while 0/1 does not offer a Jarl turn-in", function()
    withSettings(function()
      ns.accountDB.settings.overLevel = 3
      local g = ns.Registry.get("alliance-30-45")
      local w = dreadmurk()
      local p = progress()
      local step = findGuideStep(g, "a30-1203-c")
      H.notNil(step)
      ns.Engine.skip(p, step, g)
      H.isTrue(p.skippedQuests[1203])
      H.isTrue(p.skipped["a30-1203-c"])
      H.isTrue(p.skipped["a30-1203-t"])
      local r = ns.Engine.resolve(g, w, p)
      H.isTrue(p.skippedQuests[1203], "skip must persist while 0/1 Moonsteel is still in the log")
      if r.current then
        H.neq(r.current.quest, 1203)
        H.neq(r.current.kind, "turnin")
      end
      local turnin = findGuideStep(g, "a30-1203-t")
      H.isFalse(ns.Planner.isActionable(turnin, w, "need-turnin"))
      H.isFalse(ns.Engine.questReady(w, 1203))
      local rec = ns.Engine.unskip(p, g)
      H.notNil(rec)
      H.isTrue(p.skippedQuests[1203] == nil)
      H.isTrue(p.skipped["a30-1203-t"] == nil)
    end)
  end)

  H.it("skipstep on the complete still refuses a turn-in that is not IsComplete", function()
    withSettings(function()
      ns.accountDB.settings.overLevel = 3
      local g = ns.Registry.get("alliance-30-45")
      local w = dreadmurk()
      local p = progress()
      local step = findGuideStep(g, "a30-1203-c")
      ns.Engine.skipStep(p, step)
      H.isTrue(p.skipped["a30-1203-c"])
      H.isTrue(not p.skippedQuests[1203])
      local r = ns.Engine.resolve(g, w, p)
      if r.current then
        H.isFalse(r.current.quest == 1203 and r.current.kind == "turnin",
          "unready turn-in leaked after skipstep")
      end
      local ok, why = ns.Engine.stepSatisfied(findGuideStep(g, "a30-1203-t"), w, p, g)
      H.isTrue(ok)
      H.eq(why, "objectives-open")
    end)
  end)
end)
