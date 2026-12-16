-- 0.7.9 review fixes: dialogue marks, waypoint ownership, event churn,
-- engine indexes, minimap world positions, event registration, escorts.
local H = arg.harness
local wowapi = arg.wowapi
local ns = TrueLevel
local root = TrueLevelRoot or "."

local DUST = 1445

local function resetChar()
  TrueLevelCharDB = { unavailable = {}, confirmed = {}, guides = {} }
  ns.charDB = TrueLevelCharDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  TrueLevelAccountDB.recorder = ns.Recorder.defaults()
  ns.accountDB = TrueLevelAccountDB
  ns.Availability.resetSession()
end

local function byronGuide()
  local guide = {
    id = "avail-079",
    steps = {
      { id = "jim-a", kind = "accept", quest = 1282, title = "They Call Him Smiling Jim",
        where = { npc = "Guard Byron" } },
    },
  }
  ns.App = ns.App or {}
  ns.App.activeGuide = function()
    return guide
  end
  return guide
end

local function readFile(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local s = f:read("*a")
  f:close()
  return s
end

local function loadInto(rel, ...)
  local chunk, err = loadfile(root .. "/" .. rel)
  if not chunk then
    error("load " .. rel .. ": " .. tostring(err))
  end
  return chunk(...)
end

H.describe("0.7.9 dialogue marks only from a full offer list", function()
  H.it("QUEST_DETAIL for another quest does not mark the pending pickup", function()
    resetChar()
    byronGuide()
    local world = { level = 34, completed = {}, onQuest = {} }
    local detail = { { questID = 1260, title = "Morgan Stern" } }
    H.isFalse(ns.Availability.onDialogue(world, detail, 4921, "Guard Byron", 1260, false))
    H.isNil(ns.Availability.getMark(1282))
  end)

  H.it("an empty gossip list is not evidence", function()
    resetChar()
    byronGuide()
    local world = { level = 34, completed = {}, onQuest = {} }
    H.isFalse(ns.Availability.onDialogue(world, {}, 4921, "Guard Byron", nil, true))
    H.isNil(ns.Availability.getMark(1282))
  end)

  H.it("a not-offered mark lapses on level-up", function()
    resetChar()
    ns.Availability.mark(1282, "not-offered", { level = 29, npc = 4921 })
    H.isTrue(ns.Availability.getMark(1282) ~= nil)
    H.isNil(ns.Availability.pickupBlocked(1282, { level = 30, completed = {}, onQuest = {} }))
    H.isNil(ns.Availability.getMark(1282))
  end)

  -- 0.17.58: only a quest that lists a prerequisite keeps this rule (Tiger
  -- Mastery 186 lists 185); one with none lapses on any level-up
  -- (tests/not_offered_lapse_spec.lua).
  H.it("a not-offered mark survives level-ups past the quest's min level", function()
    resetChar()
    ns.Availability.mark(186, "not-offered", { level = 35, npc = 717 })
    H.eq(ns.Availability.pickupBlocked(186, { level = 36, completed = { [185] = true }, onQuest = {} }),
      "not-offered")
    H.isTrue(ns.Availability.getMark(186) ~= nil)
  end)

  H.it("a not-offered mark on a quest with no DB row lapses on level-up", function()
    resetChar()
    ns.Availability.mark(999999, "not-offered", { level = 10, npc = 1 })
    H.isNil(ns.Availability.pickupBlocked(999999, { level = 11, completed = {}, onQuest = {} }))
    H.isNil(ns.Availability.getMark(999999))
  end)

  H.it("a later offer of a marked quest confirms it and clears the mark", function()
    resetChar()
    byronGuide()
    local world = { level = 34, completed = {}, onQuest = {} }
    ns.Availability.mark(1282, "not-offered", { level = 34, npc = 4921 })
    local offers = { { questID = 1282, title = "They Call Him Smiling Jim" } }
    ns.Availability.onDialogue(world, offers, 4921, "Guard Byron", nil, true)
    H.isNil(ns.Availability.getMark(1282))
    H.isTrue(ns.Availability.isConfirmed(1282))
  end)
end)

H.describe("0.7.9 GetGossipAvailableQuests fallback parse", function()
  H.it("reads 2-value vanilla blocks", function()
    local out = ns.Compat.packGossipValues("Alpha", 30, "Beta", 32)
    H.eq(#out, 2)
    H.eq(out[2].title, "Beta")
    H.isNil(out[2].questID)
  end)

  H.it("does not stop at isTrivial = false and reads the 8th value as questID", function()
    local out = ns.Compat.packGossipValues(
      "Alpha", 30, false, 0, false, false, false, 1282,
      "Beta", 32, false, 0, false, false, false, 1204)
    H.eq(#out, 2)
    H.eq(out[1].questID, 1282)
    H.eq(out[2].questID, 1204)
    H.eq(out[2].index, 2)
  end)

  H.it("handles 7-value blocks with no questID", function()
    local out = ns.Compat.packGossipValues("Alpha", 30, false, 0, false, false, false, "Beta", 32, false, 0, false, false, false)
    H.eq(#out, 2)
    H.isNil(out[1].questID)
  end)
end)

H.describe("0.7.9 waypoint ownership", function()
  local saved = {}
  local userPoint
  local function stubMap()
    saved.C_Map = {}
    for k, v in pairs(C_Map) do
      saved.C_Map[k] = v
    end
    saved.UiMapPoint = UiMapPoint
    UiMapPoint = {
      CreateFromCoordinates = function(mapID, x, y)
        return { uiMapID = mapID, position = CreateVector2D(x, y) }
      end,
    }
    C_Map.CanSetUserWaypointOnMap = function()
      return true
    end
    C_Map.SetUserWaypoint = function(p)
      userPoint = p
    end
    C_Map.GetUserWaypoint = function()
      return userPoint
    end
    C_Map.ClearUserWaypoint = function()
      userPoint = nil
    end
  end
  local function restore()
    for k in pairs(C_Map) do
      C_Map[k] = saved.C_Map[k]
    end
    UiMapPoint = saved.UiMapPoint
    userPoint = nil
  end

  H.it("Arrow:update leaves a waypoint the player set", function()
    stubMap()
    loadInto("UI/Arrow.lua")
    ns.Compat.clearWaypoint()
    userPoint = { uiMapID = DUST, position = CreateVector2D(0.4, 0.4) }
    ns.Arrow:update({ id = "x", kind = "goto" }, {})
    local kept = userPoint
    restore()
    H.notNil(kept, "the player's waypoint was cleared")
  end)

  H.it("clears a waypoint TrueLevel set, but not one the player replaced it with", function()
    stubMap()
    H.isTrue(ns.Compat.setWaypoint(DUST, 66.3, 45.5))
    H.isTrue(ns.Compat.ownsWaypoint())
    H.isTrue(ns.Compat.clearWaypoint())
    H.isNil(userPoint)
    ns.Compat.setWaypoint(DUST, 66.3, 45.5)
    userPoint = { uiMapID = DUST, position = CreateVector2D(0.2, 0.2) }
    H.isFalse(ns.Compat.clearWaypoint())
    local kept = userPoint
    restore()
    H.notNil(kept)
  end)
end)

H.describe("0.7.9 minimap areas use Compat.worldPosFromMap", function()
  H.it("a cluster due north is straight up by world yards, not the percent guess", function()
    loadInto("UI/MapOverlay.lua")
    local scale = 0.5
    local ox, oy = ns.MapOverlay.minimapOffset(DUST, 50, 50, DUST, 50, 40, scale)
    H.isTrue(math.abs(ox) < 0.001, "ox=" .. tostring(ox))
    -- 10 map-% of a 4000-yd zone is 400 yd north.
    H.isTrue(math.abs(oy - 400 * scale) < 0.01, "oy=" .. tostring(oy))
  end)

  -- Mechanical guard for the class: every ns.Compat.<name> the addon calls
  -- must exist. Negative control: the scanner reports a made-up name.
  local function missingCompat(src)
    local missing = {}
    for name in string.gmatch(src, "ns%.Compat%.([%a_][%w_]*)") do
      if type(ns.Compat[name]) ~= "function" then
        missing[#missing + 1] = name
      end
    end
    return missing
  end

  H.it("the scanner catches a call to a Compat function that does not exist", function()
    local m = missingCompat("local a = ns.Compat.worldPosition(1, 2, 3)")
    H.eq(#m, 1)
    H.eq(m[1], "worldPosition")
  end)

  H.it("no addon file calls a missing ns.Compat function", function()
    local toc = readFile(root .. "/TrueLevel.toc") or ""
    local bad = {}
    for line in string.gmatch(toc, "[^\r\n]+") do
      local rel = line:match("^%s*([^#%s][^\r\n]-%.lua)%s*$")
      if rel then
        rel = rel:gsub("\\", "/")
        local src = readFile(root .. "/" .. rel)
        if src then
          local m = missingCompat(src)
          for i = 1, #m do
            bad[#bad + 1] = rel .. ":" .. m[i]
          end
        end
      end
    end
    H.eq(#bad, 0, "missing Compat functions: " .. table.concat(bad, ", "))
  end)
end)

H.describe("0.7.9 engine guide index", function()
  H.it("findStep uses a per-guide index and rebuilds when steps change", function()
    local g = { id = "idx", steps = {
      { id = "a", kind = "accept", quest = 1 },
      { id = "b", kind = "turnin", quest = 1 },
    } }
    local idx1 = ns.Engine.guideIndex(g)
    H.eq(ns.Engine.guideIndex(g), idx1, "index should be reused")
    local _, i = ns.Engine.findStep(g, "b")
    H.eq(i, 2)
    g.steps[3] = { id = "c", kind = "accept", quest = 2 }
    local _, j = ns.Engine.findStep(g, "c")
    H.eq(j, 3)
    H.neq(ns.Engine.guideIndex(g), idx1, "index should rebuild after a step is added")
    H.eq(ns.Engine.guideIndex(g).firstOfQuest[2], 3)
  end)
end)

H.describe("0.7.9 events: registration, churn, one capture per resolve", function()
  local savedCreate = CreateFrame
  local registered = {}
  local script
  CreateFrame = function()
    return {
      RegisterEvent = function(_, ev)
        if ev == "QUEST_AUTOCOMPLETE" then
          error("unknown event " .. ev)
        end
        registered[ev] = true
      end,
      SetScript = function(_, _, fn)
        script = fn
      end,
    }
  end
  loadInto("Core/Events.lua")
  CreateFrame = savedCreate

  local resolves = 0
  local savedResolve = ns.App.requestResolve
  local function fire(ev, ...)
    script(nil, ev, ...)
  end

  H.it("one unknown event does not abort registering the rest", function()
    H.isNil(registered.QUEST_AUTOCOMPLETE)
    H.isTrue(registered.QUEST_ACCEPTED)
    H.isTrue(registered.PLAYER_REGEN_ENABLED)
    H.isTrue(registered.BAG_UPDATE_DELAYED)
    H.isNil(ns.Events.handlers.BAG_UPDATE, "BAG_UPDATE is replaced by BAG_UPDATE_DELAYED")
  end)

  H.it("mouseover and target resolve only when the NPC changes", function()
    ns.App.requestResolve = function()
      resolves = resolves + 1
    end
    local savedOnUnit, savedNpc, savedProx = ns.Recorder.onUnit, ns.Compat.unitNpcId, ns.Availability.proximityMiss
    ns.Recorder.onUnit = function() end
    ns.Availability.proximityMiss = function()
      return false
    end
    local npc = 4880
    ns.Compat.unitNpcId = function()
      return npc
    end
    resolves = 0
    fire("UPDATE_MOUSEOVER_UNIT")
    fire("UPDATE_MOUSEOVER_UNIT")
    fire("UPDATE_MOUSEOVER_UNIT")
    H.eq(resolves, 1)
    npc = 4794
    fire("UPDATE_MOUSEOVER_UNIT")
    H.eq(resolves, 2)
    fire("PLAYER_TARGET_CHANGED")
    fire("PLAYER_TARGET_CHANGED")
    H.eq(resolves, 3)
    ns.Recorder.onUnit, ns.Compat.unitNpcId, ns.Availability.proximityMiss = savedOnUnit, savedNpc, savedProx
    ns.App.requestResolve = savedResolve
  end)

  H.it("BAG_UPDATE_DELAYED resolves only when a tracked item count moved", function()
    ns.App.requestResolve = function()
      resolves = resolves + 1
    end
    local savedWorld = ns.lastWorld
    _G.MockPlayer.itemCount = { [3713] = 0 }
    ns.lastWorld = ns.Snapshot.fromTest({ itemCount = { [3713] = 0 } })
    resolves = 0
    fire("BAG_UPDATE_DELAYED")
    H.eq(resolves, 0)
    _G.MockPlayer.itemCount = { [3713] = 3 }
    fire("BAG_UPDATE_DELAYED")
    H.eq(resolves, 1)
    ns.lastWorld = savedWorld
    ns.App.requestResolve = savedResolve
  end)

  H.it("players and other non-NPC units read as no change", function()
    ns.App.requestResolve = function()
      resolves = resolves + 1
    end
    local savedOnUnit, savedNpc, savedName = ns.Recorder.onUnit, ns.Compat.unitNpcId, ns.Compat.unitName
    local savedGUID, savedIsPlayer = _G.UnitGUID, _G.UnitIsPlayer
    ns.Recorder.onUnit = function() end
    ns.Compat.unitNpcId = function()
      return nil
    end
    local name = "Alice"
    ns.Compat.unitName = function()
      return name
    end
    _G.UnitGUID = function()
      return "Player-1-0000ABCD"
    end
    fire("UPDATE_MOUSEOVER_UNIT")
    resolves = 0
    for _, who in ipairs({ "Bob", "Carol", "Dave" }) do
      name = who
      fire("UPDATE_MOUSEOVER_UNIT")
    end
    H.eq(resolves, 0, "distinct players under the cursor must not resolve")
    -- Negative control: a client with no UnitGUID falls back to the name.
    _G.UnitGUID = nil
    _G.UnitIsPlayer = function()
      return false
    end
    name = "Stinky"
    fire("UPDATE_MOUSEOVER_UNIT")
    H.eq(resolves, 1, "name fallback should resolve when UnitGUID is missing")
    -- Even then a player is no change.
    _G.UnitIsPlayer = function()
      return true
    end
    name = "Erin"
    fire("UPDATE_MOUSEOVER_UNIT")
    name = "Frank"
    fire("UPDATE_MOUSEOVER_UNIT")
    H.eq(resolves, 2, "players read as no NPC without UnitGUID too")
    _G.UnitGUID, _G.UnitIsPlayer = savedGUID, savedIsPlayer
    ns.Recorder.onUnit, ns.Compat.unitNpcId, ns.Compat.unitName = savedOnUnit, savedNpc, savedName
    ns.App.requestResolve = savedResolve
  end)

  H.it("BAG_UPDATE_DELAYED failing to register falls back to a gated BAG_UPDATE", function()
    local handlers = ns.Events.handlers
    -- Negative control: a client that knows BAG_UPDATE_DELAYED gets no BAG_UPDATE.
    local okTarget = { RegisterEvent = function() end }
    ns.Events.registerAll(okTarget)
    H.isNil(handlers.BAG_UPDATE)
    local got = {}
    local target = {
      RegisterEvent = function(_, ev)
        if ev == "BAG_UPDATE_DELAYED" then
          error("unknown event " .. ev)
        end
        got[ev] = true
      end,
    }
    local failed = ns.Events.registerAll(target)
    H.isTrue(got.BAG_UPDATE, "BAG_UPDATE should be registered as the fallback")
    H.notNil(handlers.BAG_UPDATE)
    H.eq(failed[1], "BAG_UPDATE_DELAYED")
    ns.App.requestResolve = function()
      resolves = resolves + 1
    end
    local savedWorld = ns.lastWorld
    _G.MockPlayer.itemCount = { [3713] = 0 }
    ns.lastWorld = ns.Snapshot.fromTest({ itemCount = { [3713] = 0 } })
    resolves = 0
    fire("BAG_UPDATE")
    fire("BAG_UPDATE")
    H.eq(resolves, 0, "untracked bag churn must not resolve")
    _G.MockPlayer.itemCount = { [3713] = 3 }
    fire("BAG_UPDATE")
    H.eq(resolves, 1)
    handlers.BAG_UPDATE = nil
    ns.lastWorld = savedWorld
    ns.App.requestResolve = savedResolve
  end)

  H.it("App:capture does one full snapshot once a previous world exists", function()
    resetChar()
    wowapi.reset()
    _G.MockPlayer.level = 34
    _G.MockPlayer.mapID = DUST
    loadInto("TrueLevel.lua", "TrueLevel", TrueLevel)
    local full, ident = 0, 0
    local cap, idf = ns.Snapshot.capture, ns.Snapshot.captureIdentity
    ns.Snapshot.capture = function(...)
      full = full + 1
      return cap(...)
    end
    ns.Snapshot.captureIdentity = function(...)
      ident = ident + 1
      return idf(...)
    end
    ns.lastWorld = nil
    ns.App:capture()
    H.eq(full, 2, "first capture of a session may scan twice")
    full, ident = 0, 0
    ns.App:capture()
    ns.Snapshot.capture, ns.Snapshot.captureIdentity = cap, idf
    H.eq(full, 1)
    H.isTrue(ident >= 1)
  end)
end)

H.describe("0.7.9 escort quests stay current (Stinky's Escape 1222)", function()
  local function escortWorld(fields, questID)
    fields = fields or {}
    local w = {
      level = 34, class = "ROGUE", race = "Human", faction = "Alliance",
      mapID = DUST, zone = "Dustwallow Marsh", x = 46.9, y = 17.5,
      onQuest = {
        [questID or 1222] = {
          complete = fields.complete or false,
          failed = fields.failed,
          objectives = {
            { text = fields.text or "Help Stinky find Bogbean Leaves", type = fields.otype or "event",
              finished = fields.complete or false, numFulfilled = 0, numRequired = 1 },
          },
        },
      },
    }
    return ns.Snapshot.fromTest(w)
  end

  local function resolve(w)
    local g = ns.Registry.get("alliance-30-45")
    return ns.Engine.resolve(g, w, ns.Progress.newEmpty())
  end

  H.it("the allowlist holds both Stinky quests and only DB quests with no listed objectives", function()
    H.isTrue(ns.Escorts[1222])
    H.isTrue(ns.Escorts[1270])
    local n = 0
    for id, flag in pairs(ns.Escorts) do
      n = n + 1
      H.isTrue(flag == true, "entry " .. id .. " must be true")
      H.notNil(ns._QD.Q[id], "escort " .. id .. " missing from DB/Quest.lua")
      H.isFalse(ns.QuestDB.hasListedObjectives(id), "escort " .. id .. " lists kill/object/item objectives")
    end
    H.isTrue(n >= 2)
    -- Negative control: the same check does fail on a kill quest.
    H.isTrue(ns.QuestDB.hasListedObjectives(7), "Kobold Camp Cleanup should list kills")
  end)

  H.it("an allowlisted escort in progress is the current step and follows the player", function()
    resetChar()
    local w = escortWorld()
    local r = resolve(w)
    H.notNil(r.current)
    H.eq(r.current.quest, 1222, "current quest " .. tostring(r.current.quest) .. " " .. tostring(r.current.text))
    H.isTrue(r.current.escort)
    H.eq(r.current.where.x, w.x)
    H.eq(r.current.where.y, w.y)
    H.isFalse(ns.Planner.holdFarTurnin(r.current, w, true))
    H.isFalse(ns.Planner.isLowConfidence(r.current, w))
  end)

  H.it("the Horde Stinky's Escape (1270) pins too", function()
    resetChar()
    H.notNil(ns.Planner.escortStep(escortWorld(nil, 1270), ns.Progress.newEmpty()))
  end)

  H.it("an exploration quest with an event objective does not pin", function()
    resetChar()
    local explore = escortWorld({ text = "Scout through the Fargodeep Mine" }, 62)
    H.isNil(ns.Planner.escortStep(explore, ns.Progress.newEmpty()))
    local r = resolve(explore)
    H.isFalse(r.current and r.current.escort or false)
    -- Negative control: the identical objective on an allowlisted ID pins.
    H.notNil(ns.Planner.escortStep(escortWorld({ text = "Scout through the Fargodeep Mine" }), ns.Progress.newEmpty()))
  end)

  H.it("an untyped objective on an unlisted quest does not pin, even with its starter targeted", function()
    resetChar()
    local w = escortWorld({ otype = false }, 1448)
    w.onQuest[1448].objectives[1].type = nil
    w.targetNpcId = ns.QuestDB.starterNpcId(1448)
    w.mouseoverNpcId = w.targetNpcId
    H.isNil(ns.Planner.escortStep(w, ns.Progress.newEmpty()))
  end)

  H.it("complete, failed or abandoned releases the pin", function()
    resetChar()
    local p = ns.Progress.newEmpty()
    H.notNil(ns.Planner.escortStep(escortWorld(), p))
    H.isNil(ns.Planner.escortStep(escortWorld({ complete = true }), p))
    H.isNil(ns.Planner.escortStep(escortWorld({ failed = true }), p))
    local abandoned = escortWorld()
    abandoned.onQuest[1222] = nil
    H.isNil(ns.Planner.escortStep(abandoned, p))
    local r = resolve(escortWorld({ complete = true }))
    H.isFalse(r.current and r.current.escort or false)
  end)

  H.it("/tl skip on the quest still hides the escort", function()
    resetChar()
    local p = ns.Progress.newEmpty()
    p.skippedQuests[1222] = true
    H.isNil(ns.Planner.escortStep(escortWorld(), p))
  end)
end)
