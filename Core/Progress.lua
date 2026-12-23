--[[
  Per-character progress. World state (quest log / completed flags) is the
  source of truth. This table only stores user overrides: skips, mark-done,
  and a display pin for Previous on already-completed steps.
]]

local ns = TrueLevel
local Progress = {}
ns.Progress = Progress

local SCHEMA = 1

local function emptyGuide()
  return {
    skipped = {},
    skippedQuests = {},
    forceDone = {},
    pinnedStepId = nil,
    lastStepId = nil,
    -- 0.17.35: the town (inn or hub) whose stop was the last pick.
    lastTownAnchor = nil,
    -- 0.17.57: the town left behind for objective work (its key), and the
    -- kill/loot counts baseline taken outside its core ({ key, counts }).
    townBehind = nil,
    townCounts = nil,
    skipOrder = {},
  }
end

function Progress.defaultsAccount()
  return {
    schema = SCHEMA,
    settings = {
      locked = false,
      scale = 1,
      showNext = true,
      showArrow = true,
      showArrowObjective = true,
      hideInCombat = false,
      autoResync = true,
      hidden = false,
      -- Left of the minimap / just beside the objective tracker.
      point = { "TOPRIGHT", "TOPRIGHT", -280, -20 },
      fontScale = 1,
      backdropAlpha = 0.82,
      arrowSize = 64,
      showMinimap = true,
      minimapAngle = -140,
      recorder = true,
      efficiencyMode = "balanced",
      overLevel = 2,
      autoAccept = "route",
      autoTurnin = true,
      autoPickReward = false,
      showMapPins = true,
      showAreaHighlights = true,
      areaOpacity = 0.35,
      -- 0.9.0
      trainerReminders = true,
      coexistMuted = false,
      -- 0.10.0
      crowdAutoSwitch = false,
      -- 0.10.1
      overMobLevel = 2,
      -- Max quest level below you (Planner.underLevelLimit)
      underLevel = 4,
      -- 0.11.0
      autoSkipGrey = true,
      -- 0.12.0 leveling timer line in the window footer
      showTimer = true,
      -- 0.13.0 vendor stops (Core/Vendor.lua)
      autoSellJunk = true,
      autoRepair = true,
      repairReminder = true,
      repairThreshold = 30,
      restockReminders = true,
      ammoThreshold = 200,
      foodThreshold = 10,
      -- 0.14.0 class quests (Planner.includeClassQuests)
      includeClassQuests = true,
      -- 0.15.0 target button (Core/Targeting.lua)
      showTargetButton = true,
      -- 0.16.0 party sync (Core/Party.lua)
      partySync = true,
      partyRouting = true,
      -- 0.17.37 what's new note after an update (Core/News.lua)
      showNews = true,
      -- 0.17.5 mount savings line (Core/Mount.lua)
      showMount = true,
      -- 0.17.11 guide window: Info footer collapsed to one or two summary
      -- lines; [+] on the window expands it (docs/plans guide window S2).
      infoCollapsed = true,
      -- 0.17.13 guide window S4: objective rows under the current step
      -- (a Coexist feature, so it can be turned off beside another addon).
      showObjectives = true,
    },
    -- 0.10.1: lowest UnitLevel seen per objective npc id (bounded).
    mobLevels = {},
  }
end

function Progress.defaultsChar()
  return {
    schema = SCHEMA,
    currentGuideId = nil,
    guideLocked = false,
    guides = {},
    frameWidth = 300,
    frameHeight = 118,
    unavailable = {},
    confirmed = {},
    -- 0.8.0: flight nodes this character can fly to (Travel.key -> true).
    -- The learned bind (db.bind) has no default; old saves load without it.
    knownTaxi = {},
    -- Zones taken off the route (/tl skipzone): zone mapID -> true. Per
    -- character, so it holds whichever guide is active.
    skippedZones = {},
    -- 0.12.0 leveling timer (Core/Timer.lua): seconds per level, ding
    -- timestamps, partial marks, and the level clock that is running.
    timer = { levels = {}, dings = {}, partial = {} },
  }
end

-- Defaults first, then saved values overwrite. Nested tables merge so new
-- setting keys appear for existing users without wiping their choices.
local function applySaved(dst, src)
  if type(src) ~= "table" then
    return dst
  end
  for k, v in pairs(src) do
    if type(v) == "table" and type(dst[k]) == "table" then
      applySaved(dst[k], v)
    else
      dst[k] = v
    end
  end
  return dst
end

function Progress.load()
  -- 0.17.37: no schema means no DB or an early stub (recorder, blocked log); News stays silent for it.
  ns.freshAccountDB = type(TrueLevelAccountDB) ~= "table" or TrueLevelAccountDB.schema == nil
  TrueLevelAccountDB = applySaved(Progress.defaultsAccount(), TrueLevelAccountDB)
  TrueLevelCharDB = applySaved(Progress.defaultsChar(), TrueLevelCharDB)
  -- v0.2.0 floated at screen center; move that default next to the minimap.
  local point = TrueLevelAccountDB.settings and TrueLevelAccountDB.settings.point
  if type(point) == "table" and point[1] == "CENTER" and point[2] == "CENTER" and (point[3] or 0) == 0 and (point[4] or 0) == 180 then
    TrueLevelAccountDB.settings.point = { "TOPRIGHT", "TOPRIGHT", -280, -20 }
  end
  ns.accountDB = TrueLevelAccountDB
  ns.charDB = TrueLevelCharDB
end

function Progress.getGuideId()
  local db = ns.charDB or TrueLevelCharDB
  return db and db.currentGuideId
end

function Progress.setGuideId(id, locked)
  local db = ns.charDB or TrueLevelCharDB
  if not db then
    return
  end
  db.currentGuideId = id
  if locked ~= nil then
    db.guideLocked = locked and true or false
  end
end

function Progress.isGuideLocked()
  local db = ns.charDB or TrueLevelCharDB
  return db and db.guideLocked and true or false
end

function Progress.forGuide(guideId)
  local db = ns.charDB or TrueLevelCharDB
  if not db then
    return emptyGuide()
  end
  db.guides = db.guides or {}
  if not db.guides[guideId] then
    db.guides[guideId] = emptyGuide()
  end
  local g = db.guides[guideId]
  g.skipped = g.skipped or {}
  g.skippedQuests = g.skippedQuests or {}
  g.forceDone = g.forceDone or {}
  g.skipOrder = g.skipOrder or {}
  return g
end

function Progress.saveGuide(guideId, progress)
  local db = ns.charDB or TrueLevelCharDB
  if not db then
    return
  end
  db.guides = db.guides or {}
  db.guides[guideId] = progress
  db.currentGuideId = guideId
end

-- The zones this character skips, { [zone mapID] = true }. Read only.
local NO_ZONES = {}

function Progress.skippedZones()
  local db = ns.charDB or TrueLevelCharDB
  local zones = db and db.skippedZones
  return type(zones) == "table" and zones or NO_ZONES
end

-- Skip or restore one zone. A restored zone also leaves every guide's undo
-- stack, so /tl undo never spends a press on it.
function Progress.setZoneSkipped(zone, on)
  local db = ns.charDB or TrueLevelCharDB
  if not db or not zone then
    return
  end
  if type(db.skippedZones) ~= "table" then
    db.skippedZones = {}
  end
  db.skippedZones[zone] = on and true or nil
  if on then
    return
  end
  for _, g in pairs(db.guides or {}) do
    local order = g.skipOrder or {}
    for i = #order, 1, -1 do
      if order[i].scope == "zone" and order[i].zone == zone then
        table.remove(order, i)
      end
    end
  end
end

-- /tl reset: the guide's skips and marks, and the skipped zones with them.
function Progress.resetGuide(guideId)
  local db = ns.charDB or TrueLevelCharDB
  if not db then
    return
  end
  local zones = {}
  for zone in pairs(Progress.skippedZones()) do
    zones[#zones + 1] = zone
  end
  for i = 1, #zones do
    Progress.setZoneSkipped(zones[i], false)
  end
  db.guides = db.guides or {}
  db.guides[guideId] = emptyGuide()
end

function Progress.newEmpty()
  return emptyGuide()
end

function Progress.getFrameSize()
  local db = ns.charDB or TrueLevelCharDB
  local w = db and db.frameWidth or 300
  local h = db and db.frameHeight or 118
  return ns.Display.clampFrameSize(w, h)
end

function Progress.setFrameSize(w, h)
  local db = ns.charDB or TrueLevelCharDB
  if not db then
    return
  end
  w, h = ns.Display.clampFrameSize(w, h)
  db.frameWidth = w
  db.frameHeight = h
end

function Progress.resetWindowLayout()
  local acc = ns.accountDB or TrueLevelAccountDB
  if acc and acc.settings then
    acc.settings.point = { "TOPRIGHT", "TOPRIGHT", -280, -20 }
  end
  local db = ns.charDB or TrueLevelCharDB
  if db then
    db.frameWidth = 300
    db.frameHeight = 118
  end
end
