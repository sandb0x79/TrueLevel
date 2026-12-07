local H = arg.harness
local ns = TrueLevel

local DUST = 1445
local DESOLACE = 1443

local function world(fields)
  return ns.Snapshot.fromTest(fields)
end

local function progress()
  return ns.Progress.newEmpty()
end

local function resolve(guide, w, p)
  return ns.Engine.resolve(guide, w, p or progress())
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

local function laterQuest(r, quest)
  if not r.later then
    return nil
  end
  for i = 1, #r.later do
    if r.later[i].quest == quest then
      return r.later[i]
    end
  end
  return nil
end

local function dustCompleted(keep)
  keep = keep or {}
  local completed = {}
  local ids = ns.QuestDB.zoneQuests(DUST)
  if ids then
    for i = 1, #ids do
      local q = ids[i]
      if not keep[q] then
        completed[q] = true
      end
    end
  end
  return completed
end

local function postVimesLog(extra)
  extra = extra or {}
  extra.level = extra.level or 34
  extra.class = extra.class or "ROGUE"
  extra.race = extra.race or "Human"
  extra.faction = extra.faction or "Alliance"
  extra.mapID = extra.mapID or DUST
  extra.zone = extra.zone or "Dustwallow Marsh"
  extra.x = extra.x or 67.7
  extra.y = extra.y or 47.3
  extra.onQuest = extra.onQuest or {
    [1218] = { complete = true, objectives = {} },
    [1204] = {
      complete = false,
      objectives = { { text = "Forked Mudrock Tongue: 0/8", numFulfilled = 0, numRequired = 8, finished = false } },
    },
    [1286] = { complete = false, objectives = {} },
    [1133] = { complete = false, objectives = {} },
    [1135] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 10 } } },
    [565] = { complete = false, objectives = {} },
    [540] = { complete = false, objectives = {} },
  }
  extra.completed = extra.completed or dustCompleted({
    [1218] = true,
    [1204] = true,
    [1286] = true,
    [1282] = true,
    [1135] = true,
    [1133] = true,
    [565] = true,
    [540] = true,
  })
  -- 3713 skips the Soothing Spices buy. Bartolo reagents keep 565 as a
  -- Hillsbrad leftover instead of a Theramore Fine Thread shopping stop.
  extra.itemCount = extra.itemCount or {
    [3713] = 3,
    [2321] = 1,
    [2997] = 1,
    [3719] = 1,
    [3720] = 1,
  }
  return world(extra)
end

H.describe("0.7.5 in-zone work beats cross-zone travel", function()
  H.it("ready turn-in in the current zone beats any other-zone step", function()
    withSettings(function()
      local g = {
        id = "test-inzone-turnin",
        title = "In-zone turn-in",
        faction = "Alliance",
        minLevel = 1,
        maxLevel = 60,
        steps = {
          {
            id = "jarl-t",
            kind = "turnin",
            quest = 1218,
            title = "Soothing Spices",
            qlevel = 35,
            where = { mapID = DUST, map = "Dustwallow Marsh", x = 55.4, y = 26.3, npc = "Jarl" },
          },
          {
            id = "byron-a",
            kind = "accept",
            quest = 1282,
            title = "They Call Him Smiling Jim",
            qlevel = 35,
            optional = true,
            verified = false,
            where = { mapID = DUST, map = "Dustwallow Marsh", x = 66.1, y = 46.1, npc = "Guard Byron" },
          },
          {
            id = "go-desolace",
            kind = "goto",
            title = "Desolace",
            where = { mapID = DESOLACE, map = "Desolace", x = 66.4, y = 11.8 },
          },
          {
            id = "taxi-nijel",
            kind = "taxi",
            title = "Nijel's Point",
            where = { mapID = DESOLACE, map = "Desolace", x = 64.7, y = 10.5 },
          },
        },
      }
      local w = world({
        level = 34,
        faction = "Alliance",
        mapID = DUST,
        zone = "Dustwallow Marsh",
        x = 67.7,
        y = 47.3,
        onQuest = { [1218] = { complete = true, objectives = {} } },
        itemCount = { [3713] = 3 },
      })
      local r = resolve(g, w)
      H.notNil(r.current)
      H.eq(r.current.quest, 1218)
      H.eq(r.current.kind, "turnin")
      H.isNil(r.current.zoneAdvice)
      H.neq(r.current.where and r.current.where.mapID, DESOLACE)
      local why = r.whyPick or ""
      H.isTrue(why:find("Desolace", 1, true) == nil, "why should not pick Desolace: " .. why)
    end)
  end)

  H.it("in-zone kill objective at a fitting level beats other-zone travel", function()
    withSettings(function()
      local g = {
        id = "test-inzone-kill",
        title = "In-zone kill",
        faction = "Alliance",
        minLevel = 1,
        maxLevel = 60,
        steps = {
          {
            id = "turtles-c",
            kind = "complete",
            quest = 91001,
            title = "Easy turtles",
            qlevel = 34,
            where = { mapID = DUST, map = "Dustwallow Marsh", x = 64.0, y = 42.0, npc = "turtles" },
          },
          {
            id = "go-desolace",
            kind = "goto",
            title = "Desolace",
            where = { mapID = DESOLACE, map = "Desolace", x = 66.4, y = 11.8 },
          },
        },
      }
      local w = world({
        level = 34,
        faction = "Alliance",
        mapID = DUST,
        zone = "Dustwallow Marsh",
        x = 67.7,
        y = 47.3,
        onQuest = {
          [91001] = {
            complete = false,
            objectives = { { text = "Turtle: 0/8", numFulfilled = 0, numRequired = 8, finished = false } },
          },
        },
      })
      H.isFalse(ns.Planner.isDeferred(g.steps[1], w))
      local r = resolve(g, w)
      H.notNil(r.current)
      H.eq(r.current.quest, 91001)
      H.eq(r.current.kind, "complete")
      H.isNil(r.current.zoneAdvice)
      H.neq(r.current.where and r.current.where.mapID, DESOLACE)
    end)
  end)

  H.it("post-Vimes Theramore with leftover Byron still turns in Soothing Spices, not Desolace", function()
    withSettings(function()
      local g = ns.Registry.get("alliance-30-45")
      local w = postVimesLog()
      local r = resolve(g, w)
      H.notNil(r.current)
      H.isNil(r.current.zoneAdvice, "must not inject zone advice, got "
        .. tostring(r.current.id) .. " " .. tostring(r.current.title))
      H.eq(r.current.quest, 1218)
      H.eq(r.current.kind, "turnin")
      H.eq(r.current.where and r.current.where.mapID, DUST)
      local why = (r.whyPick or "") .. " " .. (r.current.text or "") .. " " .. (r.current.title or "")
      H.isTrue(why:find("Desolace", 1, true) == nil, "why/title must not be Desolace: " .. why)
      local mud = laterQuest(r, 1204)
      H.notNil(mud, "Mudrock stays in Later")
    end)
  end)

  H.it("Witch Hill with Jarl ready still stays in Dustwallow", function()
    withSettings(function()
      local g = ns.Registry.get("alliance-30-45")
      local w = postVimesLog({ x = 58.5, y = 34.9 })
      local r = resolve(g, w)
      H.notNil(r.current)
      H.isNil(r.current.zoneAdvice, "must not inject zone advice, got "
        .. tostring(r.current.id) .. " " .. tostring(r.current.title))
      H.eq(r.current.quest, 1218)
      H.eq(r.current.kind, "turnin")
    end)
  end)

  H.it("Foothold Citadel child map still counts as Dustwallow stay-work", function()
    withSettings(function()
      H.eq(ns.Planner.zoneMapID(5000), DUST)
      H.eq(ns.Planner.zoneMapID(DUST), DUST)
      local g = ns.Registry.get("alliance-30-45")
      local w = postVimesLog({
        mapID = 5000,
        bestMapID = 5000,
        x = 50,
        y = 50,
      })
      local r = resolve(g, w)
      H.notNil(r.current)
      H.isNil(r.current.zoneAdvice)
      H.eq(r.current.quest, 1218)
      H.eq(r.current.kind, "turnin")
    end)
  end)
end)
