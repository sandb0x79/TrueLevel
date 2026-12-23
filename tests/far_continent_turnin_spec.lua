-- 0.17.49 fix/far-continent-turnin: Gregg's level 17 dwarf priest stood in
-- Lakeshire (Redridge 18.2,45.4) with every quest in the log complete:
-- ... and that note you found (79008, turn-in at the Barrens remains),
-- The Price of Shoes (118, Smith Argus in Elwynn), a Defias Brotherhood
-- step (132, Westfall), Stormpike's Delivery (353, Loch Modan) and
-- Business in Auberdine (97894, Darkshore). The main step was the 79008
-- turn-in, 5540 yd away by the Menethil boat. Cause: pickFocus's log-zone
-- pass only takes zones at or after Redridge on the backbone, so Elwynn,
-- Westfall, Loch Modan and Darkshore were passed over and the one log zone
-- left was the Kalimdor turn-in. A turn-in-only zone on another continent
-- now waits while this continent has work.
local H = arg.harness
local ns = TrueLevel
local P = ns.Planner

local REDRIDGE, ELWYNN, WESTFALL, LOCH_MODAN, DARKSHORE, BARRENS = 1433, 1429, 1436, 1432, 1439, 1413
local NOTE, SHOES, DEFIAS, STORMPIKE, AUBERDINE = 79008, 118, 132, 353, 97894
local DEEP_OCEAN = 982 -- a Darkshore pickup (level 17)
local LAKESHIRE = { 18.2, 45.4 }

local function logOf(ids)
  local log = {}
  for _, q in ipairs(ids) do
    log[q] = { complete = true, objectives = {} }
  end
  return log
end

-- Gregg's world: every Redridge quest done (no work in the zone he stands in).
local function world(ids, level, mapID)
  local log = logOf(ids)
  local done = {}
  for id, row in pairs(ns._QD.Q) do
    if row[6] == REDRIDGE and not log[id] then
      done[id] = true
    end
  end
  return ns.Snapshot.fromTest({
    level = level or 17, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = mapID or REDRIDGE, zone = "Redridge Mountains", x = LAKESHIRE[1], y = LAKESHIRE[2],
    onQuest = log, completed = done,
  })
end

local function guide()
  return ns.Registry.pickDefault({ faction = "Alliance", race = "Dwarf", level = 17, class = "PRIEST" })
end

local function describe(step)
  return step and (tostring(step.kind) .. " " .. tostring(step.quest) .. " map " .. tostring(step.where and step.where.mapID)) or "nil"
end

-- A synthetic byMap for pickFocus: { [mapID] = { {kind, quest}, ... } }.
local function byMapOf(zones)
  local byMap = {}
  for mapID, list in pairs(zones) do
    byMap[mapID] = {}
    for i, s in ipairs(list) do
      byMap[mapID][i] = { step = { kind = s[1], quest = s[2], grey = s[3], where = { mapID = mapID, x = 50, y = 50 } }, index = i }
    end
  end
  return byMap
end

local function focusOf(zones, logIds)
  local w = world(logIds)
  local bb = ns.QuestDB.backbone("Alliance")
  return P.pickFocus(w, byMapOf(zones), bb)
end

H.describe("0.17.49 a far-continent turn-in waits for this continent", function()
  H.it("Gregg's world: the main step is a same-continent turn-in, not the Kalimdor one", function()
    local r = ns.Engine.resolve(guide(), world({ NOTE, SHOES, DEFIAS, STORMPIKE, AUBERDINE }), ns.Progress.newEmpty())
    local c = r.current
    H.notNil(c and c.where, "current " .. describe(c))
    H.isTrue(c.quest ~= NOTE, "current " .. describe(c))
    H.isTrue(c.kind == "turnin", "current " .. describe(c))
    H.isFalse(ns.Util.crossContinent(REDRIDGE, c.where.mapID), "current " .. describe(c))
    -- fix/far-turnin: this was Price of Shoes (118). Its Elwynn turn-in has
    -- no other work for level 17 in the zone, so it is held; Westfall has
    -- quests, so the Defias Brotherhood turn-in there leads.
    H.eq(c.quest, DEFIAS, "current " .. describe(c))
  end)

  H.it("Business in Auberdine (Darkshore) does not lead either", function()
    local r = ns.Engine.resolve(guide(), world({ AUBERDINE, SHOES, STORMPIKE }), ns.Progress.newEmpty())
    local c = r.current
    H.notNil(c and c.where, "current " .. describe(c))
    H.isFalse(ns.Util.crossContinent(REDRIDGE, c.where.mapID), "current " .. describe(c))
  end)

  H.it("pickFocus: the Kalimdor turn-in zone is passed over for a log zone here", function()
    local zones = {
      [BARRENS] = { { "turnin", NOTE } },
      [ELWYNN] = { { "turnin", SHOES } },
      [WESTFALL] = { { "turnin", DEFIAS } },
    }
    local focus, why = focusOf(zones, { NOTE, SHOES, DEFIAS })
    H.eq(focus, ELWYNN, "focus " .. tostring(focus) .. " " .. tostring(why))
    H.eq(why, "log-zone")
  end)

  H.it("negative control: with nothing left on this continent the Kalimdor turn-in leads", function()
    local focus, why = focusOf({ [BARRENS] = { { "turnin", NOTE } } }, { NOTE })
    H.eq(focus, BARRENS, "focus " .. tostring(focus) .. " " .. tostring(why))
    H.eq(why, "log-zone")
  end)

  H.it("a far zone with a pickup is a real leg and is not held", function()
    local zones = {
      [DARKSHORE] = { { "turnin", AUBERDINE }, { "accept", DEEP_OCEAN } },
      [ELWYNN] = { { "turnin", SHOES } },
    }
    local w = world({ AUBERDINE, SHOES })
    local darkshore = byMapOf(zones)[DARKSHORE]
    H.isFalse(P.holdFarContinent(w, DARKSHORE, darkshore, true), "turn-in plus pickup is a leg")
    H.isTrue(P.holdFarContinent(w, DARKSHORE, { darkshore[1] }, true), "turn-in only is held")
    H.isFalse(P.holdFarContinent(w, DARKSHORE, { darkshore[1] }, false), "nothing here: not held")
    -- A Kalimdor log zone ahead on the backbone with a pickup still takes
    -- the focus over a Loch Modan turn-in behind, as before 0.17.49.
    local DUSTWALLOW = 1445
    local leg = { [DUSTWALLOW] = { { "turnin", NOTE }, { "accept", DEEP_OCEAN } }, [LOCH_MODAN] = { { "turnin", STORMPIKE } } }
    local focus = focusOf(leg, { NOTE, STORMPIKE })
    H.eq(focus, DUSTWALLOW, "focus " .. tostring(focus))
  end)

  H.it("a same-continent far turn-in behaves as today (log zone ahead wins)", function()
    -- Loch Modan sits before Redridge on the backbone; a log zone ahead of
    -- Redridge on this continent (Duskwood) still wins, as before 0.17.49.
    local DUSKWOOD = 1431
    local zones = {
      [DUSKWOOD] = { { "turnin", SHOES } },
      [LOCH_MODAN] = { { "turnin", STORMPIKE } },
    }
    local focus, why = focusOf(zones, { SHOES, STORMPIKE })
    H.eq(focus, DUSKWOOD, "focus " .. tostring(focus))
    H.eq(why, "log-zone")
    H.isFalse(P.holdFarContinent(world({ SHOES }), DUSKWOOD, byMapOf(zones)[DUSKWOOD], true))
  end)

  H.it("a far zone with the turn-in plus a grey accept is still held", function()
    local zones = { [DARKSHORE] = { { "turnin", AUBERDINE }, { "accept", DEEP_OCEAN, true } } }
    local w = world({ AUBERDINE, SHOES })
    H.isTrue(P.holdFarContinent(w, DARKSHORE, byMapOf(zones)[DARKSHORE], true), "grey pickup does not make a leg")
  end)

  H.it("a held far zone and a log zone behind: pickup work ahead on this continent wins", function()
    local DUSKWOOD = 1431
    local zones = {
      [BARRENS] = { { "turnin", NOTE } },
      [LOCH_MODAN] = { { "turnin", STORMPIKE } },
      [DUSKWOOD] = { { "accept", DEEP_OCEAN } },
    }
    local focus, why = focusOf(zones, { NOTE, STORMPIKE })
    H.eq(focus, DUSKWOOD, "focus " .. tostring(focus) .. " " .. tostring(why))
    H.eq(why, "backbone")
  end)

  H.it("in a city the player's continent still holds the far turn-in", function()
    local STORMWIND = 1453
    local zones = { [BARRENS] = { { "turnin", NOTE } }, [ELWYNN] = { { "turnin", SHOES } } }
    local w = world({ NOTE, SHOES }, 17, STORMWIND)
    local bb = ns.QuestDB.backbone("Alliance")
    local byMap = byMapOf(zones)
    H.isTrue(P.continentHasWork(w, byMap), "continentHasWork from Stormwind")
    H.isTrue(P.holdFarContinent(w, BARRENS, byMap[BARRENS], true), "far turn-in held from Stormwind")
    local focus = P.pickFocus(w, byMap, bb)
    H.eq(focus, ELWYNN, "focus " .. tostring(focus))
  end)
end)
