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
      hideInCombat = false,
      autoResync = true,
      hidden = false,
      point = { "CENTER", "CENTER", 0, 180 },
    },
  }
end

function Progress.defaultsChar()
  return {
    schema = SCHEMA,
    currentGuideId = nil,
    guideLocked = false,
    guides = {},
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
  TrueLevelAccountDB = applySaved(Progress.defaultsAccount(), TrueLevelAccountDB)
  TrueLevelCharDB = applySaved(Progress.defaultsChar(), TrueLevelCharDB)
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

function Progress.resetGuide(guideId)
  local db = ns.charDB or TrueLevelCharDB
  if not db then
    return
  end
  db.guides = db.guides or {}
  db.guides[guideId] = emptyGuide()
end

function Progress.newEmpty()
  return emptyGuide()
end
