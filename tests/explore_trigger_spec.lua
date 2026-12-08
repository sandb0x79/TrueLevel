-- Exploration (area-trigger) objectives. The Stone of the Tides (578, Baron
-- Revilgaz, Booty Bay) asks to "Locate the haunted island". The DB lists no
-- kill, object or item for it, so the complete step kept the giver's spot
-- and the arrow read "0 yd Locate the haunted island" in Booty Bay.
--
-- DB/Triggers.lua (tools/build_triggers.lua, from QuestieDB triggerEnd) now
-- holds the trigger point; an unfinished "event" objective aims there. An
-- event objective with no trigger takes the 0.17.20 no-data path.
local H = arg.harness
local ns = TrueLevel
local root = _G.TrueLevelRoot or "."

local STV = 1434
local QUEST = 578
-- Booty Bay, where Baron Revilgaz stands.
local BB_X, BB_Y = 27.0, 77.0

local function log(objs)
  return { [QUEST] = { complete = false, objectives = objs or {
    { type = "event", text = "Locate the haunted island", numRequired = 1, numFulfilled = 0, finished = false },
  } } }
end

local function bbWorld(objs)
  return ns.Snapshot.fromTest({ level = 34, faction = "Alliance", mapID = STV, x = BB_X, y = BB_Y,
    onQuest = log(objs) })
end

-- Runs fn with T[QUEST] removed, so 578 stands in for an event objective
-- the data has no trigger for.
local function withoutTrigger(fn)
  local T = ns._QD.T or {}
  local saved = T[QUEST]
  T[QUEST] = nil
  local ok, err = pcall(fn)
  T[QUEST] = saved
  if not ok then
    error(err, 0)
  end
end

local function fakeText()
  local t = { text = "" }
  function t:SetText(s)
    self.text = s or ""
  end
  return t
end

local function arrowFor(step, world)
  local saved = { Arrow = ns.Arrow, player = _G.MockPlayer, accountDB = ns.accountDB }
  ns.accountDB = { settings = {} }
  _G.MockPlayer = { level = 34, class = "ROGUE", race = "Human", faction = "Alliance",
    mapID = STV, bestMapID = STV, facing = 0, mapPositions = { [STV] = { BB_X / 100, BB_Y / 100 } } }
  assert(loadfile(root .. "/UI/Arrow.lua"))()
  local A = ns.Arrow
  A.frame = { IsShown = function() return true end }
  A.tex = { alpha = 1, SetAlpha = function(self, a) self.alpha = a end,
    SetTexCoord = function() end, SetRotation = function(self, r) self.rot = r end }
  A.dist, A.obj = fakeText(), fakeText()
  A.useSheet = false
  A.step, A.world = step, world
  local ok, err = pcall(A.tick, A)
  local out = { dist = A.dist.text, rot = A.tex.rot }
  ns.Arrow, _G.MockPlayer, ns.accountDB = saved.Arrow, saved.player, saved.accountDB
  if not ok then
    error(err, 0)
  end
  return out
end

H.describe("exploration objective: the trigger point is the objective", function()
  H.it("DB/Triggers.lua holds 578's haunted island in Stranglethorn", function()
    local t = ns.QuestDB.trigger(QUEST)
    H.isTrue(t ~= nil, "578 has a trigger")
    H.eq(t.text, "Locate the haunted island")
    local p = t.points[1]
    H.eq(p.mapID, STV)
    H.isTrue(math.abs(p.x - 20.8) < 0.2 and math.abs(p.y - 23.2) < 0.2,
      string.format("island point %.1f, %.1f", p.x, p.y))
  end)

  H.it("the complete step aims at the island, not Booty Bay", function()
    local w = bbWorld()
    local s = ns.QuestDB.makeStep("complete", QUEST, w)
    H.isFalse(s.noData == true, "not noData")
    H.isTrue(s.trigger == true, "trigger step")
    H.eq(s.where.mapID, STV)
    H.isTrue(math.abs(s.where.x - 20.8) < 0.2 and math.abs(s.where.y - 23.2) < 0.2,
      string.format("aims at %s, %s", tostring(s.where.x), tostring(s.where.y)))
    H.isTrue(s.where.npc == nil, "no giver name")
    H.isFalse(ns.Areas.isAreaObjective(s, w), "a pin, not an area")
    local hint = ns.Display.whereHint(s, w, { mapID = STV, x = BB_X, y = BB_Y }, true)
    H.isTrue(hint:find("20.8, 23.2", 1, true) ~= nil, hint)
    H.isFalse(hint:find(" 0 yd", 1, true) ~= nil, "not 0 yd: " .. hint)
    local a = arrowFor(s, w)
    H.isTrue(a.rot ~= nil, "arrow has a heading")
    H.isFalse(a.dist:find("^0 yd") ~= nil, "arrow not 0 yd: " .. a.dist)
  end)

  H.it("negative control: a finished event objective does not aim at the island", function()
    local w = bbWorld({
      { type = "event", text = "Locate the haunted island", numRequired = 1, numFulfilled = 1, finished = true },
    })
    local s = ns.Areas.applyToStep({ id = "c-578", kind = "complete", quest = QUEST, fromDB = true,
      where = { mapID = STV, x = BB_X, y = BB_Y, npc = "Baron Revilgaz" } }, w)
    H.isFalse(s.trigger == true, "no trigger once found")
    H.eq(s.where.x, BB_X)
  end)

  H.it("negative control: a guide step for a quest with no trigger keeps its own loc", function()
    withoutTrigger(function()
      local guide = { id = "g-578-c", kind = "complete", quest = QUEST,
        where = { mapID = STV, map = "Stranglethorn Vale", x = 21.0, y = 22.0 } }
      local s = ns.Areas.applyToStep(guide, bbWorld())
      H.eq(s.where.x, 21.0)
      H.isFalse(s.noData == true, "guide loc is not no-data")
    end)
  end)
end)

-- Shrink-only: guide-visited quests that look like event objectives and
-- have no trigger. "Looks like an event": the DB lists no kill, object or
-- item, the giver is also the ender (a talk-to-another-NPC delivery is
-- not), it is not an escort (DB/Escorts.lua) and not crafted. Each entry is
-- a known gap: remove it once DB/Triggers.lua (or a curated pin) covers it.
-- A quest missing from this list must have a trigger. The test is a
-- heuristic: some entries interact with an object or NPC rather than an
-- area trigger. Ceiling set 2026-12-08 at 18.
local KNOWN_GAPS = {
  [37] = true, -- Find the Lost Guards
  [200] = true, -- Bookie Herod
  [595] = true, -- The Bloodsail Buccaneers
  [1437] = true, -- Vahlarriel's Search
  [1454] = true, -- The Karnitol Shipwreck
  [2866] = true, -- The Ruins of Solarsal
  [3441] = true, -- Divine Retribution
  [3453] = true, -- The Torch of Retribution
  [3454] = true, -- The Torch of Retribution
  [4125] = true, -- The Missing Courier
  [4131] = true, -- The Woodpaw Gnolls
  [4285] = true, -- The Northern Pylon
  [4287] = true, -- The Eastern Pylon
  [4288] = true, -- The Western Pylon
  [4321] = true, -- Making Sense of It
  [5021] = true, -- Better Late Than Never
  [5084] = true, -- Falling to Corruption
  [5742] = true, -- Redemption
}
local GAP_CEILING = 18

local function eventLikeGuideQuests()
  local seen, out = {}, {}
  for _, guide in ipairs(ns.Registry.list()) do
    for _, st in ipairs(guide.steps) do
      local id = st.quest
      local q = id and ns._QD.Q[id]
      if q and not seen[id] then
        seen[id] = true
        local listed = (q[17] and #q[17] > 0) or (q[18] and #q[18] > 0) or (q[19] and #q[19] > 0)
        if not listed and not ns.QuestDB.talkToOtherNpc(id) and not (ns.Escorts and ns.Escorts[id])
          and not ns.QuestDB.isCraftedObjective(id) and ns.QuestDB.starterNpcId(id) ~= nil then
          out[#out + 1] = id
        end
      end
    end
  end
  table.sort(out)
  return out
end

-- Event-like guide quests with no trigger that KNOWN_GAPS does not list.
local function unlistedGaps()
  local missing = {}
  for _, id in ipairs(eventLikeGuideQuests()) do
    if not ns.QuestDB.trigger(id) and not KNOWN_GAPS[id] then
      missing[#missing + 1] = id .. " " .. tostring(ns._QD.Q[id][1])
    end
  end
  return missing
end

H.describe("guide quests with event objectives have a trigger (shrink-only)", function()
  H.it("every event-like guide quest has a trigger or is a listed gap", function()
    H.eq(table.concat(unlistedGaps(), "; "), "", "event-like guide quests with no trigger")
    local n, stale = 0, {}
    for id in pairs(KNOWN_GAPS) do
      n = n + 1
      if ns.QuestDB.trigger(id) then
        stale[#stale + 1] = tostring(id)
      end
    end
    H.eq(table.concat(stale, " "), "", "gaps now covered: remove them from KNOWN_GAPS")
    H.isTrue(n <= GAP_CEILING, "KNOWN_GAPS only shrinks: " .. n)
  end)

  H.it("negative control: dropping a guide quest's trigger fails the check", function()
    local T, victim = ns._QD.T, nil
    for _, id in ipairs(eventLikeGuideQuests()) do
      if T[id] then
        victim = id
        break
      end
    end
    H.isTrue(victim ~= nil, "a guide quest with a trigger exists")
    local saved = T[victim]
    T[victim] = nil
    local missing = unlistedGaps()
    T[victim] = saved
    H.eq(#missing, 1, "the dropped trigger is reported")
  end)
end)

H.describe("exploration objective with no trigger: no-data, never 0 yd", function()
  H.it("the DB step has no giver coords and says the place is unknown", function()
    withoutTrigger(function()
      local w = bbWorld()
      local s = ns.QuestDB.makeStep("complete", QUEST, w)
      H.isTrue(s.noData == true, "noData")
      H.isTrue(s.where.x == nil and s.where.y == nil, "no giver coords")
      H.isTrue(s.where.npc == nil, "no giver name")
      local hint = ns.Display.whereHint(s, w, { mapID = STV, x = BB_X, y = BB_Y }, true)
      H.isTrue(hint:find("Locate the haunted island: location not in data", 1, true) ~= nil, hint)
      H.isFalse(hint:find("yd", 1, true) ~= nil, "no yards: " .. hint)
      local a = arrowFor(s, w)
      H.eq(a.dist, "Locate the haunted island: location not in data")
      H.isTrue(a.rot == nil, "no heading")
    end)
  end)

  H.it("negative control: with the log unknown the step keeps the giver (no evidence of an event)", function()
    withoutTrigger(function()
      local w = ns.Snapshot.fromTest({ level = 34, faction = "Alliance", mapID = STV, x = BB_X, y = BB_Y,
        onQuest = { [QUEST] = { complete = false } } })
      local s = ns.Areas.applyToStep({ id = "c-578", kind = "complete", quest = QUEST, fromDB = true,
        where = { mapID = STV, x = BB_X, y = BB_Y, npc = "Baron Revilgaz" } }, w)
      H.isFalse(s.noData == true, "not noData without a log")
    end)
  end)
end)
