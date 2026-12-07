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

local function dreadmurkLog(extra)
  extra = extra or {}
  extra.level = extra.level or 34
  extra.class = extra.class or "ROGUE"
  extra.race = extra.race or "Human"
  extra.faction = extra.faction or "Alliance"
  extra.mapID = DUST
  extra.zone = extra.zone or "Dustwallow Marsh"
  extra.x = extra.x or 64.02
  extra.y = extra.y or 43.07
  extra.onQuest = extra.onQuest or {
    [1204] = {
      complete = false,
      objectives = { { text = "Forked Mudrock Tongue: 0/8", numFulfilled = 0, numRequired = 8, finished = false } },
    },
    [1135] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 10 } } },
    [1286] = { complete = false, objectives = {} },
    [565] = { complete = false, objectives = {} },
    [682] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 7 } } },
  }
  return world(extra)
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

H.describe("0.7.2 Dreadmurk Shore: Mudrock is Later, not current", function()
  H.it("a 34 at the turtles with Mudrock 38 in the log is not sent to kill them", function()
    withSettings(function()
      local g = ns.Registry.get("alliance-30-45")
      local w = dreadmurkLog()
      local r = resolve(g, w)
      H.notNil(r.current)
      H.neq(r.current.quest, 1204)
      H.neq(r.current.kind, "complete")
      local mud = laterQuest(r, 1204)
      H.notNil(mud, "Mudrock must sit in Later")
      H.eq(mud.readyAt, 36)
      local laterLines = ns.Planner.formatLater(r.later)
      local laterJoined = table.concat(laterLines, "\n")
      H.isTrue(laterJoined:find("Mudrock", 1, true) ~= nil, laterJoined)
      H.isTrue(laterJoined:find("Later (36)", 1, true) ~= nil, laterJoined)
      -- Level-fit Dustwallow work still in this zone: Soothing Spices / Shady Rest.
      H.isTrue(
        r.current.quest == 1218 or r.current.quest == 1253 or r.current.quest == 1284
          or (r.current.zoneAdvice and true or false),
        "expected Soothing Spices / Shady Rest / zone advice, got "
          .. tostring(r.current.quest) .. " " .. tostring(r.current.id)
      )
    end)
  end)

  H.it("uses DB quest level 38 even when the guide step says 35", function()
    withSettings(function()
      local step = {
        kind = "complete",
        quest = 1204,
        title = "Mudrock Soup and Bugs",
        qlevel = 35,
      }
      local w = { level = 34 }
      H.eq(ns.Planner.questLevel(step), 38)
      H.eq(ns.Planner.levelBand(step, w), "red")
      H.isTrue(ns.Planner.isDeferred(step, w))
      H.eq(ns.Planner.readyAtLevel(step, w), 36)
    end)
  end)

  H.it("keeps a ready over-level turn-in current", function()
    withSettings(function()
      local g = {
        id = "test-red-turnin",
        title = "Turn-in",
        faction = "Alliance",
        minLevel = 1,
        maxLevel = 60,
        steps = {
          {
            id = "mud-t",
            kind = "turnin",
            quest = 1204,
            title = "Mudrock Soup and Bugs",
            qlevel = 38,
            where = { mapID = DUST, map = "Dustwallow Marsh", x = 66.3, y = 45.5, npc = "Morgan Stern" },
          },
        },
      }
      local w = world({
        level = 34,
        faction = "Alliance",
        mapID = DUST,
        x = 66.3,
        y = 45.5,
        onQuest = { [1204] = { complete = true, objectives = {} } },
      })
      local r = resolve(g, w)
      H.eq(r.current.quest, 1204)
      H.eq(r.current.kind, "turnin")
      H.eq(laterQuest(r, 1204), nil)
    end)
  end)
end)

H.describe("mob-level kill-time penalties", function()
  H.it("a +3 kill takes much longer than an on-level kill, so XP/min drops", function()
    local onLevel = {
      kind = "complete", quest = 91001, title = "Easy turtles", qlevel = 34, mobLevel = 34,
    }
    local plus3 = {
      kind = "complete", quest = 91002, title = "Hard turtles", qlevel = 34, mobLevel = 37,
    }
    local w = { level = 34 }
    local easy = ns.Planner.objectiveSeconds(onLevel, w)
    local hard = ns.Planner.objectiveSeconds(plus3, w)
    H.isTrue(hard > easy * 1.4, "expected +3 kill time >> on-level, easy=" .. easy .. " hard=" .. hard)
    local xpEasy = ns.Planner.estimatedXP(onLevel, w) / easy
    local xpHard = ns.Planner.estimatedXP(plus3, w) / hard
    H.isTrue(xpHard < xpEasy * 0.75, "XP/min must drop, easy=" .. xpEasy .. " hard=" .. xpHard)
  end)

  H.it("reads Mudrock turtle max levels from the mob DB", function()
    H.isTrue(ns.QuestDB.npcMaxLevel(4397) >= 38, "Spikeshell max")
    local mob = ns.QuestDB.objectiveMobLevel(1204)
    H.notNil(mob)
    H.isTrue(mob >= 38, "Mudrock objective mobs are at least 38, got " .. tostring(mob))
    H.isTrue(ns.QuestDB.isKillLootObjective(1204))
    H.isFalse(ns.QuestDB.isKillLootObjective(1286), "Deserters is a talk-to")
  end)
end)

H.describe("zone recommendation when the zone is exhausted", function()
  H.it("names Stranglethorn or Desolace for a 34 Alliance with only red Dustwallow left", function()
    withSettings(function()
      local g = ns.Registry.get("alliance-30-45")
      local p = progress()
      for i = 1, #g.steps do
        local s = g.steps[i]
        if s.quest ~= 1204 then
          p.skipped[s.id] = true
          if s.quest then
            p.skippedQuests[s.quest] = true
          end
        end
      end
      local completed = {}
      local ids = ns.QuestDB.zoneQuests(DUST)
      if ids then
        for i = 1, #ids do
          if ids[i] ~= 1204 then
            completed[ids[i]] = true
          end
        end
      end
      local w = dreadmurkLog({
        completed = completed,
        onQuest = {
          [1204] = {
            complete = false,
            objectives = { { text = "Forked Mudrock Tongue: 0/8", numFulfilled = 0, numRequired = 8, finished = false } },
          },
        },
      })
      local recs = ns.Planner.recommendZones(w, g, DUST)
      H.isTrue(#recs >= 1, "expected at least one hub")
      local names = {}
      for i = 1, #recs do
        names[#names + 1] = recs[i].map
      end
      local joined = table.concat(names, " / ")
      H.isTrue(
        joined:find("Stranglethorn", 1, true) or joined:find("Desolace", 1, true),
        "expected STV or Desolace, got " .. joined
      )
      local r = resolve(g, w, p)
      H.notNil(r.current)
      H.neq(r.current.quest, 1204)
      local mud = laterQuest(r, 1204)
      H.notNil(mud)
      H.eq(mud.readyAt, 36)
      local text = (r.current.text or "") .. " " .. (r.whyPick or "")
      local mapID = r.current.where and r.current.where.mapID
      H.isTrue(
        r.current.zoneAdvice
          or mapID == 1434
          or mapID == 1443
          or text:find("Stranglethorn", 1, true)
          or text:find("Desolace", 1, true),
        "expected zone advice or a STV/Desolace step, got "
          .. tostring(r.current.id) .. " map=" .. tostring(mapID) .. " text=" .. text
      )
      if r.current.zoneAdvice then
        H.isTrue(text:find("Rebel Camp", 1, true) or text:find("Nijel's Point", 1, true), text)
      end
    end)
  end)
end)

H.describe("0.7.5 Swamplight Manor: in-log +4 loses to +1 Jarl Needs Eyes", function()
  H.it("slider 3 defers Mudrock 38 at 34 (in-log does not bypass level-fit)", function()
    withSettings(function()
      ns.accountDB.settings.overLevel = 3
      -- 0.10.1: the mob slider is separate; raise it too so Later stays quest - 3.
      ns.accountDB.settings.overMobLevel = 3
      local step = {
        kind = "complete",
        quest = 1204,
        title = "Mudrock Soup and Bugs",
        qlevel = 38,
      }
      local w = { level = 34 }
      H.eq(ns.Planner.overLevelLimit(), 3)
      H.eq(ns.Planner.questLevel(step), 38)
      H.eq(ns.Planner.levelBand(step, w), "red")
      H.isTrue(ns.Planner.isDeferred(step, w))
      H.eq(ns.Planner.readyAtLevel(step, w), 35)
      local eyes = {
        kind = "complete",
        quest = 1206,
        title = "Jarl Needs Eyes",
        qlevel = 35,
      }
      H.eq(ns.Planner.questLevel(eyes), 35)
      H.isFalse(ns.Planner.isDeferred(eyes, w))
    end)
  end)

  H.it("a 34 at Jarl with Eyes 0/40 and Mudrock 0/8 is sent to Darkmist, not turtles", function()
    withSettings(function()
      ns.accountDB.settings.overLevel = 3
      -- 0.10.1: the mob slider is separate; raise it too so Later stays quest - 3.
      ns.accountDB.settings.overMobLevel = 3
      local g = ns.Registry.get("alliance-30-45")
      local w = world({
        level = 34,
        class = "ROGUE",
        race = "Human",
        faction = "Alliance",
        mapID = DUST,
        zone = "Dustwallow Marsh",
        x = 55.4,
        y = 26.3,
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
        },
        completed = {
          [1218] = true,
          [1284] = true,
          [1253] = true,
          [1252] = true,
          [1285] = true,
          [1219] = true,
          [1220] = true,
          [1319] = true,
          [1320] = true,
          [1260] = true,
          [1203] = true,
        },
        itemCount = { [3713] = 3 },
      })
      local r = resolve(g, w)
      H.notNil(r.current)
      -- Nearby in-range pickups (Stinky's Escape) may beat Darkmist on XP/min;
      -- Mudrock 38 must still lose.
      H.isTrue(
        r.current.quest == 1206 or r.current.quest == 1222,
        "expected Eyes or Stinky, got " .. tostring(r.current.quest)
      )
      H.neq(r.current.quest, 1204)
      if r.current.quest == 1206 then
        H.eq(r.current.kind, "complete")
      end
      local mud = laterQuest(r, 1204)
      H.notNil(mud, "Mudrock must sit in Later")
      H.eq(mud.readyAt, 35)
      local why = r.whyPick or ""
      H.isTrue(why:find("over-level", 1, true) ~= nil, "whyPick should name the skip: " .. why)
      H.isTrue(why:find("Mudrock", 1, true) ~= nil, "whyPick should name Mudrock: " .. why)
      local whyLines = ns.Planner.formatWhy(r.whyList)
      local joined = table.concat(whyLines, "\n")
      H.isTrue(joined:find("over-level", 1, true) ~= nil, joined)
    end)
  end)

  H.it("in-log quest at +4 loses to a fresh +1 complete", function()
    withSettings(function()
      ns.accountDB.settings.overLevel = 3
      -- 0.10.1: the mob slider is separate; raise it too so Later stays quest - 3.
      ns.accountDB.settings.overMobLevel = 3
      local g = {
        id = "test-plus4-vs-plus1",
        title = "Level-fit in-log",
        faction = "Alliance",
        minLevel = 1,
        maxLevel = 60,
        steps = {
          {
            id = "plus4-c",
            kind = "complete",
            quest = 1204,
            title = "Mudrock Soup and Bugs",
            qlevel = 38,
            where = { mapID = DUST, map = "Dustwallow Marsh", x = 64.0, y = 42.0, npc = "Mudrock turtles" },
          },
          {
            id = "plus1-c",
            kind = "complete",
            quest = 1206,
            title = "Jarl Needs Eyes",
            qlevel = 35,
            where = { mapID = DUST, map = "Dustwallow Marsh", x = 35.0, y = 22.0, npc = "Darkmist spiders" },
          },
        },
      }
      local w = world({
        level = 34,
        faction = "Alliance",
        mapID = DUST,
        zone = "Dustwallow Marsh",
        x = 55.4,
        y = 26.3,
        onQuest = {
          [1204] = {
            complete = false,
            objectives = { { text = "Forked Mudrock Tongue: 0/8", numFulfilled = 0, numRequired = 8, finished = false } },
          },
          [1206] = {
            complete = false,
            objectives = { { text = "Unpopped Darkmist Eye: 0/40", numFulfilled = 0, numRequired = 40, finished = false } },
          },
        },
      })
      local r = resolve(g, w)
      H.eq(r.current.quest, 1206)
      H.eq(r.current.kind, "complete")
      H.notNil(laterQuest(r, 1204))
      H.isTrue((r.whyPick or ""):find("over-level", 1, true) ~= nil, r.whyPick or "")
    end)
  end)
end)

H.describe("red quests are not auto-accepted", function()
  H.it("refuses Mudrock at 34 even when it is a route quest", function()
    local ok, why = ns.Automate.shouldAccept(1204, { route = true, mode = "route", level = 34 })
    H.isFalse(ok)
    H.eq(why, "over-level")
    ok, why = ns.Automate.shouldAccept(1218, { route = true, mode = "route", level = 34 })
    H.isTrue(ok)
    H.eq(why, "route")
  end)

  H.it("still accepts a red quest once the player reaches ready-at", function()
    local ok, why = ns.Automate.shouldAccept(1204, { route = true, mode = "route", level = 36 })
    H.isTrue(ok)
    H.eq(why, "route")
  end)
end)
