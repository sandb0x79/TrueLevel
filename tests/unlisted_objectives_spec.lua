-- 0.17.70 fix/no-objective-data: objectives the quest log shows but the DB
-- row does not list.
--
-- A level 26 Alliance priest took From the Ashes (98221, Forever-only) from
-- Captain Stoutfist (N[2104], Menethil Keep, Wetlands 9.9, 57.5). The log
-- shows four objectives, "Attack Plan: Menethil Harbor destroyed" and three
-- more, but DB/Quest.lua lists no kill, object or item for the quest (the
-- source data has none either). QuestDB.objectiveUnlocated (0.17.62) only
-- judged quests that LIST objectives, so this one fell back to the giver and
-- the window and arrow read "1 yd  Attack Plan: Menethil Harbor destroyed"
-- while he stood on Stoutfist.
--
-- (1) The class: a quest whose log shows an unfinished objective (not a
-- skill raise, not an exploration event, not an escort) and whose DB row
-- lists none takes the 0.17.62 path: the quest's zone and "location
-- unknown", no point, faded arrow, low confidence, scored far.
-- (2) The data: 98221 aims at the Angerfang Encampment (DB/ObjectiveAreas.lua,
-- from tools/forever_overlay.lua objectiveAreas: the centroid of the
-- Dragonmaw spawns there in DB/Spawns.lua).
local H = arg.harness
local ns = TrueLevel
local Q = ns.QuestDB

local WETLANDS, SILVERPINE = 1437, 1421
local ASHES, FRIGHTENED, DESERTERS = 98221, 92401, 1286
local STOUT_X, STOUT_Y = 9.9, 57.5 -- N[2104] Captain Stoutfist
local TABITHA_X, TABITHA_Y = 44.4, 43.0 -- N[250686] Tabitha Heartweaver
-- The Dragonmaw of the Angerfang Encampment (DB/Spawns.lua, Wetlands).
local ANGERFANG_NPCS = { 1034, 1035, 1036, 1037, 1038, 1057 }

local function ashesLog(finished)
  local objs = {}
  for _, town in ipairs({ "Menethil Harbor", "Thelsamar", "Southshore", "Ironforge" }) do
    objs[#objs + 1] = { type = "object", text = "Attack Plan: " .. town .. " destroyed: 0/1",
      numRequired = 1, numFulfilled = finished and 1 or 0, finished = finished or false }
  end
  return objs
end

local function wetlandsWorld(objectives)
  local w = ns.Snapshot.fromTest({ level = 26, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = WETLANDS, onQuest = { [ASHES] = { complete = false, objectives = objectives or ashesLog() } } })
  w.x, w.y = STOUT_X, STOUT_Y
  return w
end

local function silverpineWorld(objectives)
  local w = ns.Snapshot.fromTest({ level = 22, class = "WARRIOR", race = "Undead", faction = "Horde",
    mapID = SILVERPINE, onQuest = { [FRIGHTENED] = { complete = false, objectives = objectives } } })
  w.x, w.y = TABITHA_X, TABITHA_Y
  return w
end

local function near(where, x, y, tol)
  return where and where.x and math.abs(where.x - x) <= tol and math.abs(where.y - y) <= tol
end

local function unlocated(id, w)
  return Q.isUnlocated and Q.isUnlocated(id, w) or false
end

H.describe("0.17.70 log objectives the DB does not list: the data", function()
  H.it("From the Ashes lists no objectives and has one desk, Captain Stoutfist", function()
    local q = Q.row(ASHES)
    H.isTrue(q ~= nil, "row")
    H.isTrue(not (q[17] or q[18] or q[19]), "no N, O or I objectives")
    H.eq(Q.starterNpcId(ASHES), 2104)
    H.eq(Q.enderNpcId(ASHES), 2104)
    H.isFalse(Q.objectiveUnlocated(ASHES), "the 0.17.62 rule never judged it")
  end)

  H.it("A Frightened Request: no objectives listed, one desk, a giver spawn (the class case)", function()
    local q = Q.row(FRIGHTENED)
    H.isTrue(not (q[17] or q[18] or q[19]), "no N, O or I objectives")
    H.eq(Q.starterNpcId(FRIGHTENED), Q.enderNpcId(FRIGHTENED))
    H.isTrue(Q.trigger(FRIGHTENED) == nil, "no exploration trigger")
  end)
end)

H.describe("0.17.70 log objectives the DB does not list: the class", function()
  local open = { { type = "object", text = "Lost locket found: 0/1", numRequired = 1, numFulfilled = 0, finished = false } }

  H.it("an open log objective with no DB objective is unlocated", function()
    H.isTrue(unlocated(FRIGHTENED, silverpineWorld(open)), "isUnlocated(92401)")
  end)

  H.it("the step shows the quest's zone and location unknown, not the giver", function()
    local w = silverpineWorld(open)
    local s = Q.makeStep("complete", FRIGHTENED, w)
    H.isTrue(s.noData == true and s.unlocated == true, "noData and unlocated")
    H.isTrue(s.where ~= nil and s.where.x == nil and s.where.y == nil, "no point")
    H.eq(s.where.mapID, SILVERPINE)
    H.isTrue(s.where.npc == nil, "no NPC name")
    local hint = ns.Display.whereHint(s, w, { mapID = SILVERPINE, x = TABITHA_X, y = TABITHA_Y }, true)
    H.isTrue(hint:find("location unknown", 1, true) ~= nil, hint)
    H.isFalse(hint:find("yd", 1, true) ~= nil, "no yards: " .. hint)
  end)

  H.it("the planner scores it far and low confidence", function()
    local w = silverpineWorld(open)
    local s = Q.makeStep("complete", FRIGHTENED, w)
    H.eq(ns.Planner.stepYards(s, w), 4000)
    H.isTrue(ns.Planner.isLowConfidence(s, w), "low confidence")
    local o = Q.objectiveWhere(FRIGHTENED, w)
    H.isTrue(o == nil or o.x == nil, "objectiveWhere has no point")
  end)

  H.it("negative control: no open log objective keeps the giver (hand-in at the giver)", function()
    for _, objs in ipairs({ {}, { { type = "object", text = "Lost locket found: 1/1", finished = true } } }) do
      local w = silverpineWorld(objs)
      H.isFalse(unlocated(FRIGHTENED, w), "not unlocated")
      local s = Q.makeStep("complete", FRIGHTENED, w)
      H.isTrue(near(s.where, TABITHA_X, TABITHA_Y, 0.5), "at the giver")
    end
  end)

  H.it("negative control: a skill raise or an exploration event is not judged here", function()
    H.isFalse(unlocated(FRIGHTENED, silverpineWorld({
      { type = "event", text = "Explore the keep", finished = false } })), "event")
    H.isFalse(unlocated(FRIGHTENED, silverpineWorld({
      { type = "log", text = "Raise your Alchemy skill to 75", finished = false } })), "skill")
  end)

  H.it("negative control: a delivery with no log objective still aims at its ender", function()
    local w = ns.Snapshot.fromTest({ level = 34, class = "WARRIOR", race = "Human", faction = "Alliance",
      mapID = 1445, onQuest = { [DESERTERS] = { complete = false, objectives = {} } } })
    H.isFalse(unlocated(DESERTERS, w), "not unlocated")
    local s = Q.makeStep("complete", DESERTERS, w)
    H.isTrue(s.where and s.where.x ~= nil, "a point")
    H.isFalse(s.unlocated == true, "not unlocated")
  end)

  H.it("a delivery with an open item objective (a letter) still routes to its ender", function()
    local w = ns.Snapshot.fromTest({ level = 34, class = "WARRIOR", race = "Human", faction = "Alliance",
      mapID = 1445, onQuest = { [DESERTERS] = { complete = false, objectives = {
        { type = "item", text = "Letter: 0/1", numRequired = 1, numFulfilled = 0, finished = false } } } } })
    H.isFalse(unlocated(DESERTERS, w), "not unlocated")
    local s = Q.makeStep("complete", DESERTERS, w)
    H.isFalse(s.unlocated == true, "not unlocated")
    local w0 = ns.Snapshot.fromTest({ level = 34, class = "WARRIOR", race = "Human", faction = "Alliance",
      mapID = 1445, onQuest = { [DESERTERS] = { complete = false, objectives = {} } } })
    local e = Q.makeStep("complete", DESERTERS, w0).where
    H.isTrue(s.where and s.where.x ~= nil, "a point")
    H.isTrue(s.where.mapID == e.mapID and near(s.where, e.x, e.y, 0.05), "the same ender spot as with no log objective")
  end)
end)

H.describe("0.17.70 From the Ashes aims at the Angerfang Encampment", function()
  H.it("the objective area is the centroid of the Dragonmaw spawns there", function()
    local a = Q.objectiveArea and Q.objectiveArea(ASHES)
    H.isTrue(a ~= nil, "objectiveArea(98221)")
    local sx, sy, n = 0, 0, 0
    for _, nid in ipairs(ANGERFANG_NPCS) do
      for _, m in ipairs(ns._QD.N[nid][2]) do
        if m[1] == WETLANDS then
          for _, p in ipairs(m[2]) do
            sx, sy, n = sx + p[1], sy + p[2], n + 1
          end
        end
      end
    end
    H.eq(a.mapID, WETLANDS)
    H.isTrue(math.abs(a.x - sx / n) <= 0.05 and math.abs(a.y - sy / n) <= 0.05,
      string.format("centroid %.2f, %.2f vs %s, %s", sx / n, sy / n, tostring(a.x), tostring(a.y)))
    H.isTrue(a.r and a.r > 0, "a radius")
  end)

  H.it("standing on the giver, the step aims at the encampment, not at Stoutfist", function()
    local w = wetlandsWorld()
    H.isFalse(unlocated(ASHES, w), "an objective area is a location")
    local s = Q.makeStep("complete", ASHES, w)
    local a = Q.objectiveArea and Q.objectiveArea(ASHES) or { x = 49.0, y = 48.3, r = 5 }
    H.isTrue(s.where ~= nil and s.where.x ~= nil, "a point")
    H.eq(s.where.mapID, WETLANDS)
    H.isFalse(near(s.where, STOUT_X, STOUT_Y, 5), "not the giver")
    H.isTrue(near(s.where, a.x, a.y, a.r + 0.2), "on the encampment's edge or inside")
    H.isTrue(ns.Planner.stepYards(s, w) > 1000, "far from Menethil Keep")
    H.isTrue(s.where.npc == nil, "not named after the giver")
    H.isTrue(s.areaNote ~= nil and s.areaNote:find("Angerfang Encampment", 1, true) ~= nil,
      "an honest note: " .. tostring(s.areaNote))
  end)

  H.it("the map shows the encampment as an area", function()
    local w = wetlandsWorld()
    local s = Q.makeStep("complete", ASHES, w)
    local ov = ns.Areas.overlayFor(s, w)
    H.eq(#ov.areas, 1)
  end)

  H.it("event-type Attack Plan objectives land on the encampment too", function()
    local objs = ashesLog()
    for _, o in ipairs(objs) do
      o.type = "event"
    end
    local w = wetlandsWorld(objs)
    local s = Q.makeStep("complete", ASHES, w)
    local a = Q.objectiveArea and Q.objectiveArea(ASHES) or { x = 49.0, y = 48.3, r = 5 }
    H.isFalse(s.noData == true, "not the no-data path")
    H.eq(s.areaKind, "area")
    H.isTrue(near(s.where, a.x, a.y, a.r + 0.2), "on the encampment's edge or inside")
  end)
end)

-- Every reader that decides "unlocated" goes through QuestDB.isUnlocated,
-- which adds the log rule above to the 0.17.62 DB rule. A direct call to
-- the DB-only QuestDB.objectiveUnlocated outside isUnlocated misses the
-- class again.
local function directCalls(text)
  local n = 0
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    local code = line:gsub("%-%-.*$", "")
    for _ in code:gmatch("objectiveUnlocated%(") do
      n = n + 1
    end
  end
  return n
end

H.describe("0.17.70 guard: unlocated is decided in one place", function()
  H.it("negative control: the scanner counts a direct call", function()
    H.eq(directCalls("  if ns.QuestDB.objectiveUnlocated(step.quest) then\r\n  -- objectiveUnlocated(x)\r\n"), 1)
  end)

  H.it("every file the toc loads calls objectiveUnlocated only inside QuestDB.isUnlocated", function()
    local root = _G.TrueLevelRoot or "."
    local toc = assert(io.open(root .. "/TrueLevel.toc", "rb"))
    local scanned = 0
    for line in toc:read("*a"):gmatch("[^\r\n]+") do
      if line:match("%.lua$") and not line:match("^#") then
        local rel = line:gsub("\\", "/")
        local f = assert(io.open(root .. "/" .. rel, "rb"), rel)
        local text = f:read("*a")
        f:close()
        scanned = scanned + 1
        local allowed = rel == "Core/QuestDB.lua" and 1 or 0
        H.eq(directCalls(text), allowed, rel .. " direct objectiveUnlocated( calls")
      end
    end
    toc:close()
    H.isTrue(scanned > 20, "scanned the toc files")
  end)
end)
