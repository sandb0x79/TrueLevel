local H = arg.harness
local ns = TrueLevel

local DUST = 1445

local function world(fields)
  return ns.Snapshot.fromTest(fields)
end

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

-- Screenshot: 34 Alliance Human Rogue at North Point Tower after Soothing Spices.
local function northPoint()
  return world({
    level = 34,
    class = "ROGUE",
    race = "Human",
    faction = "Alliance",
    mapID = DUST,
    zone = "Dustwallow Marsh",
    x = 46.5,
    y = 22.9,
    onQuest = {
      [1206] = {
        complete = false,
        objectives = { { text = "Unpopped Darkmist Eye: 0/40", numFulfilled = 0, numRequired = 40, finished = false } },
      },
      [1204] = {
        complete = false,
        objectives = { { text = "Forked Mudrock Tongue: 0/8", numFulfilled = 0, numRequired = 8, finished = false } },
      },
      [1286] = { complete = false, objectives = {} },
      [1133] = { complete = false, objectives = {} },
      [1135] = {
        complete = false,
        objectives = { { text = "Highperch Venom Sac: 0/10", numFulfilled = 0, numRequired = 10, finished = false } },
      },
      [565] = { complete = false, objectives = {} },
      [540] = { complete = false, objectives = {} },
    },
    completed = { [1218] = true },
  })
end

local function pickupQuest(r, quest)
  if r.current and r.current.quest == quest and r.current.kind == "accept" then
    return r.current
  end
  if r.pickups then
    for i = 1, #r.pickups do
      if r.pickups[i].quest == quest then
        return r.pickups[i]
      end
    end
  end
  if r.whyList then
    for i = 1, #r.whyList do
      local e = r.whyList[i]
      if e.quest == quest and e.kind == "accept" then
        return e
      end
    end
  end
  return nil
end

local function excludedReason(report, quest)
  if not report or not report.excluded then
    return nil
  end
  for i = 1, #report.excluded do
    if report.excluded[i].quest == quest then
      return report.excluded[i].reason
    end
  end
  return nil
end

H.describe("spawn remap: Barrens-leaked Dustwallow givers", function()
  H.it("Stinky Ignatz re-projects onto Dustwallow near North Point", function()
    local w = northPoint()
    local where = ns.QuestDB.starterWhere(1222, w)
    H.notNil(where)
    H.eq(where.mapID, DUST)
    H.isTrue(math.abs((where.x or 0) - 46.9) < 1.5, "x=" .. tostring(where.x))
    H.isTrue(math.abs((where.y or 0) - 17.5) < 1.5, "y=" .. tostring(where.y))
  end)

  H.it("Private Hendel re-projects onto Dustwallow at the tower", function()
    local ui, x, y = ns.QuestDB.remapPoint(1413, 58.9, 66.7, 1445)
    H.eq(ui, DUST)
    H.isTrue(math.abs((x or 0) - 45.2) < 1.5, "x=" .. tostring(x))
    H.isTrue(math.abs((y or 0) - 24.6) < 1.5, "y=" .. tostring(y))
  end)

  H.it("Swamp Eye Jarl re-projects onto Dustwallow at Swamplight", function()
    local w = northPoint()
    local where = ns.QuestDB.starterWhere(1218, w)
    H.notNil(where)
    H.eq(where.mapID, DUST)
    H.isTrue(math.abs((where.x or 0) - 55.4) < 1.5, "x=" .. tostring(where.x))
    H.isTrue(math.abs((where.y or 0) - 26.3) < 1.5, "y=" .. tostring(where.y))
  end)
end)

H.describe("0.7.5 North Point: in-range Dustwallow pickups", function()
  H.it("Stinky's Escape is offered in-zone, not blocked by the curated file", function()
    withSettings(function()
      ns.accountDB.settings.overLevel = 3
      local g = ns.Registry.get("alliance-30-45")
      local w = northPoint()
      local r = ns.Engine.resolve(g, w, progress())
      H.notNil(r.current)
      H.neq(r.current.quest, 1204, "Mudrock must not be current")
      local stinky = pickupQuest(r, 1222)
      H.notNil(stinky, "expected Stinky's Escape as current, pickup, or why-list accept")
      if stinky.where then
        H.eq(stinky.where.mapID, DUST)
      end
    end)
  end)

  H.it("Hungry! is offered as a same-zone DB accept", function()
    withSettings(function()
      ns.accountDB.settings.overLevel = 3
      local g = ns.Registry.get("alliance-30-45")
      local w = northPoint()
      local r = ns.Engine.resolve(g, w, progress())
      local hungry = pickupQuest(r, 1177)
      H.notNil(hungry, "expected Hungry! as a Dustwallow pickup")
    end)
  end)

  H.it("/tl avail names over-level, breadcrumb, and prereq exclusions", function()
    withSettings(function()
      ns.accountDB.settings.overLevel = 3
      local g = ns.Registry.get("alliance-30-45")
      local w = northPoint()
      local r = ns.Engine.resolve(g, w, progress())
      local report = ns.Planner.availReport(w, r)
      H.notNil(report)
      local paval = excludedReason(report, 1252)
      H.notNil(paval, "1252 Lieutenant Paval Reethe should be excluded")
      H.isTrue(paval:find("over-level", 1, true) ~= nil, paval)
      local morgan = excludedReason(report, 1260)
      H.notNil(morgan, "1260 Morgan Stern should be excluded")
      H.isTrue(morgan:find("breadcrumb", 1, true) ~= nil, morgan)
      local diplomat = excludedReason(report, 1324) or excludedReason(report, 1265) or excludedReason(report, 1266)
      H.notNil(diplomat, "The Missing Diplomat (Hendel/Samaul) should be excluded")
      H.isTrue(diplomat:find("prereq", 1, true) ~= nil, diplomat)
      local lines = ns.Planner.formatAvail(report)
      local joined = table.concat(lines, "\n")
      H.isTrue(joined:find("skipped:", 1, true) ~= nil, joined)
      H.isTrue(joined:find("Stinky", 1, true) ~= nil or joined:find("offered:", 1, true) ~= nil, joined)
    end)
  end)

  -- fix/skip-cascade: a skip no longer opens the gate; the reason names it.
  H.it("/tl avail with a skipped prereq still lists it as waiting, marked skipped", function()
    withSettings(function()
      ns.accountDB.settings.overLevel = 3
      local g = ns.Registry.get("alliance-30-45")
      local w = northPoint()
      local r = ns.Engine.resolve(g, w, progress())
      local base = ns.Planner.availReport(w, r)
      local id
      for _, q in ipairs({ 1324, 1265, 1266 }) do
        local reason = excludedReason(base, q)
        if reason and reason:find("prereq", 1, true) then
          id = q
          break
        end
      end
      H.notNil(id, "expected a prereq-excluded diplomat quest")
      local row = ns.QuestDB.row(id)
      local skipped = {}
      for _, f in ipairs({ 14, 15 }) do
        for _, p in ipairs(type(row[f]) == "table" and row[f] or {}) do
          skipped[p] = true
        end
      end
      local report = ns.Planner.availReport(w, r, { skippedQuests = skipped })
      local reason = excludedReason(report, id)
      H.isTrue(reason ~= nil and reason:find("^prereq") ~= nil, tostring(reason))
      H.isTrue(reason:find("(skipped)", 1, true) ~= nil, reason)
      H.isTrue((excludedReason(base, id) or ""):find("(skipped)", 1, true) == nil, "control: no skip, no mark")
    end)
  end)
end)
