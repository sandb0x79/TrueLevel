local ns = TrueLevel
local Arrow = {}
ns.Arrow = Arrow

local INTERVAL = 0.08
local TEXTURE_3D = "Interface\\AddOns\\TrueLevel\\Textures\\Arrow3D"
local TEXTURE_FLAT = "Interface\\AddOns\\TrueLevel\\Textures\\Arrow"
-- 0.16.8: arrival sheet. Same 8x8 grid; the arrow points straight down and
-- the 64 cells are one full spin about the vertical axis.
local TEXTURE_DOWN = "Interface\\AddOns\\TrueLevel\\Textures\\ArrowDown"

local function size()
  return ns.Display.clampArrowSize(ns.Settings.get("arrowSize"))
end

function Arrow:captionEnabled()
  return ns.Settings.get("showArrowObjective") ~= false
end

function Arrow:applySize()
  if not self.frame then
    return
  end
  local s = size()
  local extra = 22
  if self:captionEnabled() then
    extra = 38
  end
  self.frame:SetSize(s, s + extra)
  if self.tex then
    self.tex:SetSize(s, s)
  end
end

function Arrow:create()
  if self.frame then
    return
  end
  local s = size()
  local extra = 22
  if ns.Settings.get("showArrowObjective") ~= false then
    extra = 38
  end
  local f = CreateFrame("Frame", "TrueLevelArrow", UIParent)
  f:SetSize(s, s + extra)
  f:SetPoint("TOP", UIParent, "CENTER", 0, -20)
  f:SetFrameStrata("HIGH")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(self)
    if not ns.Settings.get("locked") then
      self:StartMoving()
    end
  end)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
  end)

  -- Sprite-sheet gold 3D arrow (Arrow3D.tga, 8x8 of 64 yaws). Frame from
  -- bearing - facing via SetTexCoord; no SetRotation. Flat Arrow.tga is
  -- the fallback if the sheet is missing (then SetRotation is used).
  local tex = f:CreateTexture(nil, "ARTWORK")
  tex:SetPoint("TOP", 0, 0)
  tex:SetSize(s, s)
  tex:SetTexture(TEXTURE_3D)
  self.useSheet = true
  if tex.GetTexture and not tex:GetTexture() then
    tex:SetTexture(TEXTURE_FLAT)
    self.useSheet = false
  end
  if self.useSheet then
    local u0, u1, v0, v1 = ns.Util.arrowTexCoord(0)
    tex:SetTexCoord(u0, u1, v0, v1)
    if tex.SetRotation then
      tex:SetRotation(0)
    end
  else
    tex:SetTexCoord(0, 1, 0, 1)
  end
  tex:SetBlendMode("BLEND")
  tex:SetVertexColor(1, 1, 1, 1)
  tex:SetAlpha(1)
  self.tex = tex

  local dist = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  dist:SetPoint("TOP", tex, "BOTTOM", 0, -1)
  dist:SetTextColor(1, 0.82, 0)
  self.dist = dist

  -- Objective caption sits under the yards text so the two never overlap.
  local obj = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  obj:SetPoint("TOP", dist, "BOTTOM", 0, -1)
  obj:SetTextColor(0.92, 0.90, 0.84)
  obj:SetJustifyH("CENTER")
  self.obj = obj

  -- Road hint line under the caption (Arrow:setRoad).
  local road = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  road:SetPoint("TOP", obj, "BOTTOM", 0, -1)
  road:SetTextColor(0.7, 0.7, 0.66)
  road:SetJustifyH("CENTER")
  self.road = road

  local elapsed = 0
  f:SetScript("OnUpdate", function(_, dt)
    -- Arrival spin runs every frame but costs a SetTexCoord only when the
    -- cell changes; the distance work stays on the INTERVAL tick below.
    if self.arrived then
      self:advanceSpin(dt)
    end
    elapsed = elapsed + dt
    if elapsed < INTERVAL then
      return
    end
    elapsed = 0
    self:tick()
  end)

  self.frame = f
  self.target = nil
  self:applySize()
  self:applyVisibility()
end

-- 0.17.6: in combat is the event flag (onCombat) or the client's own
-- answer, so a show that lands mid-fight before or after the event agrees.
function Arrow:inCombat()
  return self.fighting == true or ns.Compat.inCombat()
end

-- 0.17.6: the one place that decides whether the arrow frame is shown.
-- Hidden when the arrow is off, or in combat with "hide in combat" on.
-- Every Show or Hide of the frame goes through applyVisibility.
function Arrow:shouldShow()
  if ns.Settings.get("showArrow") == false then
    return false
  end
  if ns.Settings.get("hideInCombat") and self:inCombat() then
    return false
  end
  return true
end

function Arrow:applyVisibility()
  if not self.frame then
    return
  end
  if self:shouldShow() then
    self.frame:Show()
  else
    self.frame:Hide()
  end
end

function Arrow:onCombat(inCombat)
  self.fighting = inCombat and true or false
  self:applyVisibility()
  -- Redraw now so "In combat" appears, or normal aim returns, without
  -- waiting for the next tick.
  if self.frame and self.tex then
    self:tick()
  end
end

-- Settings calls this when "showArrow" changes; the setting is already
-- saved, so the shared rule reads the new value.
function Arrow:setEnabled()
  self:applyVisibility()
end

-- 0.16.4: in-area targets. While you stand in a kill / loot / object area
-- the arrow points at the nearest known spawn of a still-open objective.
-- The list is built once per resolve (on the first in-area tick after
-- Arrow:update), at most IN_AREA_MAX points on the step's map, each
-- converted to world yards once. A tick only scans that list.
Arrow.IN_AREA_MAX = 200

-- A map's percent -> world yards transform from three conversions. World
-- position is linear in map percent on one uiMap, so the player's world
-- position each tick costs no client map call.
local function mapFrame(mapID)
  local c, ox, oy = ns.Compat.worldPosFromMap(mapID, 0, 0)
  local _, ex, ey = ns.Compat.worldPosFromMap(mapID, 100, 0)
  local _, sx, sy = ns.Compat.worldPosFromMap(mapID, 0, 100)
  if not (ox and oy and ex and ey and sx and sy) then
    return nil
  end
  local fr = {
    continent = c,
    ox = ox,
    oy = oy,
    xX = (ex - ox) / 100,
    xY = (ey - oy) / 100,
    yX = (sx - ox) / 100,
    yY = (sy - oy) / 100,
  }
  if fr.xX * fr.yY - fr.xY * fr.yX == 0 then
    return nil -- degenerate (collinear) transform
  end
  return fr
end

-- Session cache: mapID -> frame. A success is kept for the session; a
-- failure (map not ready) is retried after FRAME_RETRY seconds.
local FRAMES = {}
local FRAME_FAILED = {}
local FRAME_RETRY = 5
local function getFrame(mapID)
  if not mapID then
    return nil
  end
  local hit = FRAMES[mapID]
  if hit then
    return hit
  end
  local now = GetTime and GetTime() or 0
  local failedAt = FRAME_FAILED[mapID]
  if failedAt and now - failedAt < FRAME_RETRY then
    return nil
  end
  local fr = mapFrame(mapID)
  if fr then
    FRAMES[mapID] = fr
    FRAME_FAILED[mapID] = nil
  else
    FRAME_FAILED[mapID] = now
  end
  return fr
end

local function frameWorld(f, x, y)
  return f.ox + x * f.xX + y * f.yX, f.oy + x * f.xY + y * f.yY
end

-- 0.16.8: spots you already checked. The DB only knows where a mob can
-- spawn, not whether one is alive there now, so a spot you walked within
-- VISIT_YARDS of (or killed its mob near) is skipped for RESPAWN_SECONDS
-- and the arrow picks the next nearest unchecked spot. The table is keyed
-- by spot (map, coords rounded to 0.1 %, name) and lives for the session
-- outside inAreaList, so a re-plan that rebuilds the list keeps it.
-- Value: GetTime() when the cooldown ends. No SavedVariables.
Arrow.VISIT_YARDS = 25
Arrow.RESPAWN_SECONDS = 300
-- Quest progress marks spots a little wider than a walk-by: a pulled or
-- ranged mob died some yards from where it stood.
Arrow.KILL_YARDS = 40
-- Every spot checked: the arrow points at the one whose cooldown ends
-- soonest, at this alpha, so there is still a direction.
Arrow.ALL_CHECKED_ALPHA = 0.35
local VISITED = {}
Arrow.visited = VISITED

local function now()
  return GetTime and GetTime() or 0
end

local function spotKey(mapID, x, y, name)
  return string.format("%s:%d:%d:%s", tostring(mapID), math.floor(x * 10 + 0.5), math.floor(y * 10 + 0.5), name)
end

local function markChecked(key, t)
  VISITED[key] = t + Arrow.RESPAWN_SECONDS
end

-- True while the spot's cooldown runs; an expired entry is dropped.
local function isChecked(key, t)
  local untilT = VISITED[key]
  if not untilT then
    return false
  end
  if untilT > t then
    return true
  end
  VISITED[key] = nil
  return false
end

-- { mapID, continent, points = { {wx, wy, name, npc, key}, ... } }
function Arrow:buildInAreaTargets(step, px, py)
  local mapID = (step.where and step.where.mapID) or (self.world and self.world.mapID)
  local list = { mapID = mapID, points = {} }
  local raw = ns.Areas.inAreaPoints(step, self.world, mapID, px, py, Arrow.IN_AREA_MAX)
  local f = getFrame(mapID)
  if f then
    list.continent = f.continent
    for i = 1, #raw do
      local wx, wy = frameWorld(f, raw[i].x, raw[i].y)
      list.points[#list.points + 1] = {
        wx = wx,
        wy = wy,
        name = raw[i].name,
        npc = raw[i].npc,
        key = spotKey(mapID, raw[i].x, raw[i].y, raw[i].name),
      }
    end
  end
  return list
end

-- Nearest unchecked cached point to the player at map percent (x, y) on
-- usedMap: point, yards, player world x, y, allChecked. Points within
-- VISIT_YARDS are marked checked first. When every point is checked, the
-- one whose cooldown ends soonest comes back with allChecked = true. Nil
-- when nothing is known or the player cannot be placed.
function Arrow:nearestInArea(step, usedMap, x, y)
  if self.inAreaStep ~= step or not self.inAreaList then
    -- The player's map percent only ranks points for the cap when both
    -- sit on the same map.
    local stepMap = step.where and step.where.mapID
    local px, py
    if not stepMap or stepMap == usedMap then
      px, py = x, y
    end
    self.inAreaStep = step
    self.inAreaList = self:buildInAreaTargets(step, px, py)
  end
  local list = self.inAreaList
  if #list.points == 0 or not x or not y then
    return nil
  end
  usedMap = usedMap or list.mapID
  local frame = getFrame(usedMap)
  if not frame or (frame.continent and list.continent and frame.continent ~= list.continent) then
    return nil
  end
  local pwx, pwy = frameWorld(frame, x, y)
  local t = now()
  local visit2 = Arrow.VISIT_YARDS * Arrow.VISIT_YARDS
  local best, bestD2
  local soonest, soonestD2
  for i = 1, #list.points do
    local p = list.points[i]
    local dx, dy = p.wx - pwx, p.wy - pwy
    local d2 = dx * dx + dy * dy
    if d2 <= visit2 then
      markChecked(p.key, t)
    end
    if isChecked(p.key, t) then
      if not soonest or VISITED[p.key] < VISITED[soonest.key] then
        soonest, soonestD2 = p, d2
      end
    elseif not bestD2 or d2 < bestD2 then
      best, bestD2 = p, d2
    end
  end
  if best then
    return best, math.sqrt(bestD2), pwx, pwy, false
  end
  return soonest, math.sqrt(soonestD2), pwx, pwy, true
end

-- Quest objective progress arrived (Core/Events.lua, 0.17.2; the combat log is
-- blocked for addons). Marks every cached spot within KILL_YARDS of the
-- player checked, whatever the mob. This also runs
-- while the arrow is hidden in combat, when no tick marks walk-bys. It
-- uses the session map frame, so once cached it makes no client map
-- conversion. Returns how many spots it marked.
function Arrow:markProgress()
  local list = self.inAreaList
  if not list or #list.points == 0 then
    return 0
  end
  local usedMap, x, y = ns.Compat.playerXYForStep(list.mapID)
  x, y = ns.Util.toPercent(x, y)
  if not x or not y then
    return 0
  end
  local frame = getFrame(usedMap or list.mapID)
  if not frame or (frame.continent and list.continent and frame.continent ~= list.continent) then
    return 0
  end
  local pwx, pwy = frameWorld(frame, x, y)
  local t = now()
  local kill2 = Arrow.KILL_YARDS * Arrow.KILL_YARDS
  local n = 0
  for i = 1, #list.points do
    local p = list.points[i]
    local dx, dy = p.wx - pwx, p.wy - pwy
    if dx * dx + dy * dy <= kill2 then
      markChecked(p.key, t)
      n = n + 1
    end
  end
  return n
end

-- Turn the arrow art to a rotation (nil: facing unknown, dim it).
function Arrow:pointAt(rotation)
  if rotation == nil then
    -- Indoors / loading: GetPlayerFacing can be nil. Do not guess a sign.
    self.tex:SetAlpha(0.7)
    return
  end
  if self.useSheet then
    local frame = ns.Util.arrowFrame(rotation)
    local u0, u1, v0, v1 = ns.Util.arrowTexCoord(frame)
    self.tex:SetTexCoord(u0, u1, v0, v1)
  else
    self.tex:SetRotation(rotation)
  end
  self.tex:SetAlpha(1)
end

-- 0.17.3 arrival spin. The normal arrow texture: the 3D sheet at cell 0,
-- or the flat fallback. The next pointAt picks the real heading.
function Arrow:restoreBaseTexture()
  local tex = self.tex
  if self.useSheet then
    tex:SetTexture(TEXTURE_3D)
    local u0, u1, v0, v1 = ns.Util.arrowTexCoord(0)
    tex:SetTexCoord(u0, u1, v0, v1)
  else
    tex:SetTexture(TEXTURE_FLAT)
    tex:SetTexCoord(0, 1, 0, 1)
  end
end

-- Switch the arrival look on or off. Does nothing when the state is
-- unchanged. If ArrowDown.tga does not load, the normal arrow stays and
-- arrival is not tried again this session.
function Arrow:setArrival(on)
  on = (on and not self.downMissing) and true or false
  if on == (self.arrived == true) or not self.tex then
    return
  end
  local tex = self.tex
  if not on then
    self.arrived = false
    self:restoreBaseTexture()
    return
  end
  tex:SetTexture(TEXTURE_DOWN)
  if tex.GetTexture and not tex:GetTexture() then
    self.downMissing = true
    self:restoreBaseTexture()
    return
  end
  if tex.SetRotation then
    tex:SetRotation(0)
  end
  tex:SetAlpha(1)
  self.arrived = true
  self.arrivedStepId = self.step and self.step.id
  self.arrivedStep = self.step
  self.spinClock = 0
  self.spinCell = nil
  self:advanceSpin(0)
end

-- Move the spin clock by dt seconds; SetTexCoord only on a new cell.
function Arrow:advanceSpin(dt)
  local period = ns.Display.SPIN_PERIOD
  local clock = (self.spinClock or 0) + (dt or 0)
  if clock >= period then
    clock = clock % period
  end
  self.spinClock = clock
  local cell = ns.Display.spinFrame(clock, ns.Util.ARROW_FRAMES)
  if cell ~= self.spinCell then
    self.spinCell = cell
    local u0, u1, v0, v1 = ns.Util.arrowTexCoord(cell)
    self.tex:SetTexCoord(u0, u1, v0, v1)
  end
end

-- The in-area display: nearest unchecked open spawn; when every spot is
-- checked, the one that comes off cooldown soonest, faded; with no known
-- spawn, one faded "In area" label.
-- notice (optional, 0.17.14): a mob notice or the Hunting line, shown
-- alongside the arrow (setTexts); the arrow still aims at the spot.
function Arrow:showInArea(step, usedMap, x, y, notice)
  local p, yards, pwx, pwy, allChecked = self:nearestInArea(step, usedMap, x, y)
  local label = notice or ns.L["IN_AREA"] or "In area"
  if not p then
    self:showDimLabel(label)
    return
  end
  local facing = ns.Compat.playerFacing()
  local rotation
  local bearing = ns.Util.worldBearing(pwx, pwy, p.wx, p.wy)
  if bearing ~= nil and facing ~= nil then
    rotation = bearing - facing + (ns.Util.ARROW_ART_OFFSET or 0)
  end
  self:pointAt(rotation)
  if allChecked then
    self.tex:SetAlpha(Arrow.ALL_CHECKED_ALPHA)
  end
  self:setTexts(ns.Display.formatYards(yards), p.name, notice)
end

-- 0.17.14: the distance line and caption, with an optional notice ("<mob>
-- in view", "Hunting: ...") shown alongside the arrow, never instead of
-- it. Captions on: the notice takes the caption line. Captions off: it
-- follows the yards on the distance line.
function Arrow:setTexts(distText, caption, notice)
  if notice and notice ~= "" then
    if self:captionEnabled() then
      caption = notice
    else
      distText = (distText and distText ~= "") and (distText .. "  " .. notice) or notice
      caption = ""
    end
  end
  self.dist:SetText(distText or "")
  self:setCaption(caption)
end

-- 0.17.6: in-area step while in combat (hide in combat off): a faded
-- arrow and "In combat" instead of the next spawn.
function Arrow:showInCombat()
  local label = ns.L["IN_COMBAT"] or "In combat"
  self.tex:SetAlpha(0.22)
  if self:captionEnabled() then
    self.dist:SetText("")
    self:setCaption(label)
  else
    self.dist:SetText(label)
    self:setCaption("")
  end
end

-- 0.17.6: a live objective mob you can see. The game gives addons no
-- position for hostile mobs, so a spawn spot 400 yd off can win while the
-- mob is right in front of you. When your target, or a visible nameplate,
-- is a live, attackable, untapped mob named by any open kill objective
-- (the current step, or any log quest with spawns on this map, the same
-- source as the Targets line), the arrow names it. 0.17.14: the name is a
-- notice alongside the arrow, which keeps aiming at the open objective.
Arrow.PLATE_SECONDS = 0.5

-- Set of mob names, built once per resolve (a new step table).
function Arrow:objectiveMobNames(step)
  if self.mobNamesStep == step and self.mobNames then
    return self.mobNames
  end
  local set = {}
  local T = ns.Targeting
  local world = self.world
  -- 0.17.14: another log quest counts only with readable, open objectives
  -- (an unknown log used to count every creature of the quest), and only
  -- through kills and specific drops: a world drop such as cloth or the
  -- Green Hills pages names nearly every mob in the zone.
  local OTHER = { knownLog = true, specificDrops = true }
  local function add(questID, nearOnly)
    local cands = T.candidatesForQuest(questID, world, nearOnly and OTHER or nil)
    for i = 1, #cands do
      if not (nearOnly and cands[i].far) then
        set[cands[i].name] = true
      end
    end
  end
  if T and T.candidatesForQuest then
    if step and step.quest then
      add(step.quest, false)
    end
    if world and type(world.onQuest) == "table" then
      for questID in pairs(world.onQuest) do
        if questID ~= (step and step.quest) then
          add(questID, true)
        end
      end
    end
  end
  self.mobNamesStep, self.mobNames = step, set
  return set
end

-- unit's name when it is a live, attackable objective mob not tapped by
-- someone else; nil otherwise. Every read is tri-state: an unknown or
-- secret answer is no match.
function Arrow:liveObjectiveMob(unit, names)
  local C = ns.Compat
  if C.unitExists(unit) ~= true or C.unitIsPlayer(unit) == true then
    return nil
  end
  if C.unitIsDead(unit) ~= false or C.unitCanAttack("player", unit) ~= true then
    return nil
  end
  if C.unitIsTapDenied(unit) == true then
    return nil
  end
  local name = C.unitName(unit)
  if name and names[name] then
    return name
  end
  return nil
end

-- name, "target" or "plate"; nil when no objective mob is in sight. The
-- target is read every tick; nameplates at most every PLATE_SECONDS.
function Arrow:visibleObjective(step)
  local names = self:objectiveMobNames(step)
  if next(names) == nil then
    return nil
  end
  local name = self:liveObjectiveMob("target", names)
  if name then
    return name, "target"
  end
  local t = now()
  if self.plateAt and t - self.plateAt < Arrow.PLATE_SECONDS and self.plateStep == step then
    return self.plateName, self.plateName and "plate" or nil
  end
  self.plateAt, self.plateStep, self.plateName = t, step, nil
  local plates = ns.Compat.nameplateUnits()
  for i = 1, #plates do
    name = self:liveObjectiveMob(plates[i], names)
    if name then
      self.plateName = name
      return name, "plate"
    end
  end
  return nil
end

-- "<name>: targeted" or "<name> in view". 0.17.14: a notice shown
-- alongside the arrow (setTexts), which keeps aiming at the objective.
function Arrow:mobNotice(name, how)
  local fmt
  if how == "target" then
    fmt = ns.L["MOB_TARGETED"] or "%s: targeted"
  else
    fmt = ns.L["MOB_IN_VIEW"] or "%s in view"
  end
  return string.format(fmt, name)
end

-- A faded arrow with one label: in the caption when captions are on,
-- else in the distance line.
function Arrow:showDimLabel(label)
  self.tex:SetAlpha(0.22)
  if self:captionEnabled() then
    self.dist:SetText("")
    self:setCaption(label)
  else
    self.dist:SetText(label)
    self:setCaption("")
  end
end

-- 0.17.7 "quiet, then nudge". Inside the area of a kill / loot step the
-- arrow reads "Hunting: <objective> 3/8" (0.17.14: while still aiming). After
-- NUDGE_SECONDS with no objective progress it aims at the nearest
-- unchecked spot (showInArea) until the next progress quiets it again.
-- Leaving the area or a new step restarts the clock.
Arrow.NUDGE_SECONDS = 60

-- 0.17.22 the hunt hold (Gregg at Panther Mastery, Stranglethorn 38.7,
-- 38.8: the DB has four panther spawns, none where they live, and every
-- kill checked the spots around him, so "Hunting" pointed 124 yd away).
-- Objective progress is proof the mobs are where you stand, so the place
-- of the last progress is the hot spot. While the quiet clock runs (less
-- than NUDGE_SECONDS of hunting since that progress), the arrow holds you
-- there: within HOT_YARDS of the hot spot it is a faded "Hunting" line
-- with no far aim; farther out it points back at the hot spot. When the
-- quiet clock runs out (a minute of hunting with no kill: the camp is
-- exhausted) or you leave the area, the nudge moves you to the nearest
-- unchecked spot as before.
Arrow.HOT_YARDS = 60

-- A kill or mob-loot objective (the steps the arrow hunts for).
function Arrow:huntsStep(step)
  if not step or (step.kind ~= "complete" and step.kind ~= "use") then
    return false
  end
  if step.kill then
    return true
  end
  local QD = ns.QuestDB
  return step.quest and QD and QD.isKillLootObjective and QD.isKillLootObjective(step.quest) and true or false
end

-- "Hunting: <name> <have>/<need>" for the step's first open objective;
-- nil when the quest log has none (then the in-area aim runs as before).
function Arrow:huntCaption(step)
  local w = self.world
  local q = step and step.quest and w and type(w.onQuest) == "table" and w.onQuest[step.quest]
  local objs = type(q) == "table" and q.objectives
  if type(objs) ~= "table" then
    return nil
  end
  for i = 1, #objs do
    local o = objs[i]
    local need = tonumber(o.numRequired)
    local have = tonumber(o.numFulfilled) or 0
    if need and need > 0 and have < need and not o.finished then
      local name = ns.Display.stripObjectiveCount(o.text)
      if name == "" then
        name = "Objective"
      end
      local fmt = ns.L["HUNTING"] or "Hunting: %s %d/%d"
      return string.format(fmt, name, have, need)
    end
  end
  return nil
end

-- The quiet clock counts hunting time only: quietElapsed grows between
-- ticks, and quietAt (the last counted tick) is cleared while paused, in
-- combat or with an objective mob shown, so the pause is not counted.
-- True while the in-area step should stay quiet; starts the clock on entry.
function Arrow:quietNow(step)
  local t = now()
  if self.quietStepId ~= step.id or not self.quietElapsed then
    self.quietStepId, self.quietElapsed, self.quietAt = step.id, 0, t
  end
  if self.quietAt then
    self.quietElapsed = self.quietElapsed + (t - self.quietAt)
  end
  self.quietAt = t
  return self.quietElapsed < Arrow.NUDGE_SECONDS
end

-- Stop counting until the next quietNow (fighting, or a mob in sight).
function Arrow:pauseQuiet()
  self.quietAt = nil
end

-- Leaving the area: the next quietNow starts from zero.
function Arrow:resetQuiet()
  self.quietStepId, self.quietElapsed, self.quietAt = nil, nil, nil
  self.hot = nil
end

-- The player's world yards on the session map frame: frame, wx, wy; nil
-- when the player or the frame is unknown.
function Arrow:playerWorld(mapHint)
  local usedMap, x, y = ns.Compat.playerXYForStep(mapHint)
  x, y = ns.Util.toPercent(x, y)
  if not x or not y then
    return nil
  end
  local frame = getFrame(usedMap or mapHint)
  if not frame then
    return nil
  end
  local wx, wy = frameWorld(frame, x, y)
  return frame, wx, wy
end

-- Progress on the step's quest: remember where it happened (the hot spot).
function Arrow:markHot(step)
  local frame, wx, wy = self:playerWorld(step.where and step.where.mapID)
  if not frame then
    return
  end
  self.hot = { stepId = step.id, wx = wx, wy = wy, continent = frame.continent }
end

-- The hunt hold for the in-area quiet branch. True when it drew the arrow:
-- there is a hot spot for this step on the player's continent. Within
-- HOT_YARDS: a faded Hunting line, no far aim. Farther: aim back at it.
function Arrow:showHot(step, usedMap, x, y, notice)
  local hot = self.hot
  if not hot or hot.stepId ~= step.id or not x or not y then
    return false
  end
  local frame = getFrame(usedMap or (step.where and step.where.mapID))
  if not frame or (frame.continent and hot.continent and frame.continent ~= hot.continent) then
    return false
  end
  -- Walk-bys still mark spots checked while held, so the nudge that ends
  -- the hold does not send you back to a spot you just hunted.
  self:nearestInArea(step, usedMap, x, y)
  local pwx, pwy = frameWorld(frame, x, y)
  local dx, dy = hot.wx - pwx, hot.wy - pwy
  local yards = math.sqrt(dx * dx + dy * dy)
  if yards <= Arrow.HOT_YARDS then
    self:showDimLabel(notice)
    return true
  end
  local facing = ns.Compat.playerFacing()
  local rotation
  local bearing = ns.Util.worldBearing(pwx, pwy, hot.wx, hot.wy)
  if bearing ~= nil and facing ~= nil then
    rotation = bearing - facing + (ns.Util.ARROW_ART_OFFSET or 0)
  end
  self:pointAt(rotation)
  self:setTexts(ns.Display.formatYards(yards), "", notice)
  return true
end

-- Quest objective progress (Core/Events.lua) for questID: when it is the
-- current step's quest, back to quiet and mark the spots near you checked.
-- Progress on any other quest changes nothing here.
function Arrow:onProgress(questID)
  local step = self.step
  if not questID or not step or step.quest ~= questID then
    return 0
  end
  if self.quietElapsed then
    self.quietElapsed, self.quietAt = 0, now()
  end
  self:markHot(step)
  if self.inAreaList then
    return self:markProgress()
  end
  return 0
end

function Arrow:update(step, world)
  self.step = step
  self.world = world
  -- A new resolve rebuilds the in-area targets on the next in-area tick.
  self.inAreaList = nil
  self.inAreaStep = nil
  -- The objective mob names and the nameplate cache rebuild per resolve too.
  self.mobNames, self.mobNamesStep, self.plateAt, self.plateName = nil, nil, nil, nil
  -- 0.16.10: once per resolve, drop checked spots whose cooldown ended.
  local t = now()
  for key, untilT in pairs(VISITED) do
    if untilT <= t then
      VISITED[key] = nil
    end
  end
  -- A different step drops the arrival look; a re-plan that keeps the
  -- same step keeps it, so the hysteresis survives the re-plan.
  if self.arrived and step ~= self.arrivedStep
      and (not step or step.id == nil or step.id ~= self.arrivedStepId) then
    self:setArrival(false)
  end
  -- Area objectives use clustered overlays, not a Blizzard pin. Drop a
  -- leftover waypoint TrueLevel placed so a previous pickup does not stick.
  -- clearWaypoint never touches a waypoint the player set themselves.
  if ns.Compat and ns.Compat.clearWaypoint then
    ns.Compat.clearWaypoint()
  end
  if step and step.area and ns.Areas and ns.Areas.aimStep then
    ns.Areas.aimStep(step, world)
  end
  self:applyVisibility()
end

function Arrow:setCaption(text)
  if not self.obj then
    return
  end
  local forced = self.step and self.step.travelCaption and self.step.travelCaption == text
  if (not self:captionEnabled() and not forced) or not text or text == "" then
    self.obj:SetText("")
    return
  end
  self.obj:SetText(text)
end

-- 0.16.9: while you are a released ghost the arrow points at your corpse.
-- The corpse is looked up once per death on the map you stand on (then its
-- parent); a miss is retried when you change map or after CORPSE_RETRY
-- seconds. Events.lua drops the cache on PLAYER_DEAD, PLAYER_ALIVE and
-- PLAYER_UNGHOST. A tick then costs what the step arrow costs.
Arrow.CORPSE_RETRY = 5

function Arrow:clearCorpse()
  self.corpse = nil
  self.corpseMissMap = nil
  self.corpseMissAt = nil
end

-- { mapID, x, y } in map percent, or nil while unknown.
function Arrow:corpsePoint(playerMap)
  if self.corpse then
    return self.corpse
  end
  local t = now()
  if self.corpseMissAt and self.corpseMissMap == playerMap and t - self.corpseMissAt < Arrow.CORPSE_RETRY then
    return nil
  end
  local maps = { playerMap, playerMap and ns.Compat.mapParentID(playerMap) }
  for i = 1, 2 do
    local cx, cy = ns.Compat.corpseMapPosition(maps[i])
    if cx and cy then
      cx, cy = ns.Util.toPercent(cx, cy)
      self.corpse = { mapID = maps[i], x = cx, y = cy }
      return self.corpse
    end
  end
  self.corpseMissMap, self.corpseMissAt = playerMap, t
  return nil
end

function Arrow:showCorpse()
  local label = (ns.L and ns.L["YOUR_CORPSE"]) or "Your corpse"
  local usedMap = ns.Compat.bestMapForPlayer()
  local x, y = ns.Compat.playerMapXY(usedMap)
  x, y = ns.Util.toPercent(x, y)
  local c = self:corpsePoint(usedMap)
  local yards, aim
  if c and x and y then
    local facing = ns.Compat.playerFacing()
    aim = ns.Util.arrowAim(usedMap, x, y, c.mapID, c.x, c.y, facing)
    yards = ns.Compat.worldDistance(usedMap, x, y, c.mapID, c.x, c.y)
  end
  local distText
  if yards and aim and aim.rotation ~= nil then
    self:pointAt(aim.rotation)
    distText = ns.Display.formatYards(yards)
  else
    -- Corpse on another map, or not known yet: faded, no direction.
    self.tex:SetAlpha(0.22)
    distText = (ns.L and ns.L["OTHER_ZONE"]) or "other zone"
  end
  if self:captionEnabled() then
    self.dist:SetText(distText)
    self:setCaption(label)
  else
    self.dist:SetText(label .. ": " .. distText)
    self:setCaption("")
  end
end

function Arrow:tickBody()
  if not self.frame or not self.frame:IsShown() then
    return
  end
  if ns.Compat.isGhost() then
    -- The corpse arrow points with the normal sheet, never the spin.
    self:setArrival(false)
    self:showCorpse()
    return
  end
  local step = self.step
  if not step or not step.where or not step.where.x then
    self:setArrival(false)
    self.tex:SetAlpha(0.2)
    if step and step.noData then
      -- No heading: the DB has no place for the objective; say so.
      self:setTexts(ns.Display.noDataText(step), "")
      return
    end
    self.dist:SetText("")
    self:setCaption("")
    return
  end
  local targetMap = step.where.mapID
  local usedMap, x, y = ns.Compat.playerXYForStep(targetMap)
  x, y = ns.Util.toPercent(x, y)
  -- 0.17.52: a giver, object or ender with several spots follows you to
  -- the nearest one between re-plans (re-plans run on events, not moves).
  if x and y and ns.QuestDB and ns.QuestDB.aimNearestSpot then
    ns.QuestDB.aimNearestSpot(step, { mapID = usedMap or targetMap, x = x, y = y })
  end
  if step.area and ns.Areas and ns.Areas.aimStep then
    local live = { mapID = usedMap or targetMap, x = x, y = y }
    if (not live.x or not live.y) and self.world then
      live.x = self.world.x
      live.y = self.world.y
      live.mapID = self.world.mapID
    else
      live.x, live.y = x, y
    end
    ns.Areas.aimStep(step, live)
  end
  -- 0.17.31: a target inside a known cave is reached through its mouth.
  -- Until the player is at or in the cave, aim at the entrance instead
  -- of through the mountain (DB/Caves.lua).
  if not step.follow and ns.Areas and ns.Areas.caveEntranceStep then
    local mouth = ns.Areas.caveEntranceStep(step, usedMap or targetMap, x, y)
    if mouth then
      step = mouth
      targetMap = mouth.where.mapID
    end
  end
  local caption = step.travelCaption or ns.Display.arrowObjective(step, self.world)
  if step.caveEntrance then
    caption = (step.caveEntrance.arrowPrefix or "Cave entrance") .. ((caption and caption ~= "") and (": " .. caption) or "")
  end
  -- 0.16.8: escort, in-area and off-map never show the arrival spin.
  if step.follow or step.inArea or not x then
    self:setArrival(false)
  end
  if step.follow then
    -- Escort: the target walks with you, so there is nowhere to point.
    local who = step.where.npc and ("Follow " .. step.where.npc) or "Follow the escort"
    self.tex:SetAlpha(0.22)
    self.dist:SetText(who)
    self:setCaption(caption)
    return
  end
  -- 0.17.14: a visible objective mob or the Hunting line is a notice shown
  -- alongside the arrow. The arrow keeps its heading and yards to the open
  -- objective; nothing in sight replaces it (Gregg at Zul'Kunda, the last
  -- tablet underwater at Vile Reef).
  local notice
  if not step.inArea then
    -- Leaving the area restarts the quiet clock.
    self:resetQuiet()
    -- 0.17.7: the spawn DB can be thin (one spot where a camp lives), so
    -- a visible objective mob is named outside the estimated area too.
    if self:huntsStep(step) then
      local mob, how = self:visibleObjective(step)
      if mob then
        notice = self:mobNotice(mob, how)
      end
    end
  end
  if step.inArea then
    -- A visible objective mob is named, in combat too.
    local mob, how = self:visibleObjective(step)
    if mob then
      -- The nudge clock waits while you deal with the mob.
      self:pauseQuiet()
      self:showInArea(step, usedMap, x, y, self:mobNotice(mob, how))
      return
    end
    if self:inCombat() then
      -- Intentional: the arrow keeps aiming at the open objective while a
      -- mob is in view, and a nearby mob no longer replaces it. Hiding in
      -- combat is governed by hideInCombat alone.
      self:pauseQuiet()
      self:showInCombat()
      return
    end
    local hunting = self:huntsStep(step) and self:huntCaption(step)
    if hunting and self:quietNow(step) then
      -- 0.17.22: after progress here, the hunt hold keeps you at the hot spot.
      if self:showHot(step, usedMap, x, y, hunting) then
        return
      end
      -- Quiet before any progress: the Hunting line, with the arrow still
      -- on the nearest spot.
      self:showInArea(step, usedMap, x, y, hunting)
      return
    end
    self:showInArea(step, usedMap, x, y)
    return
  end
  if not x then
    self.tex:SetAlpha(1)
    self:setTexts(step.crossContinent or step.where.map or ns.L["OTHER_ZONE"] or "other zone", caption, notice)
    return
  end
  local tx, ty = ns.Util.toPercent(step.where.x, step.where.y)
  local facing = ns.Compat.playerFacing()
  local aim = ns.Util.arrowAim(usedMap, x, y, targetMap or usedMap, tx, ty, facing)
  self.lastAim = aim
  -- 0.17.9: the same formula as the window's Where row (Display.stepYards).
  local yards = ns.Display.stepYards(step, usedMap, x, y)
  local sameMap = not targetMap or not usedMap or targetMap == usedMap
  -- 0.16.8: next to the NPC the arrow points down and spins (OnUpdate
  -- turns it); unverified and non-talk steps always get false here.
  self:setArrival(ns.Display.arrivalState(step, yards, self.arrived))
  if not self.arrived then
    self:pointAt(aim.rotation)
  end
  if step.locationUnverified or step.preciseArrow == false then
    self.tex:SetAlpha(0.22)
    self:setTexts((ns.L and ns.L["LOCATION_UNVERIFIED"]) or "location unverified", caption, notice)
    return
  end
  local distText = ""
  -- The place a target in another zone is in ("Arathi Highlands 21.0, 75.0"),
  -- for the step actually aimed at (the cave mouth copy when that applies).
  local place = ns.Display.arrowPlace(step, usedMap)
  if yards then
    distText = ns.Display.arrowDistance(step, yards, self.world)
    if distText and distText:find("/tl skip", 1, true) then
      self.tex:SetAlpha(0.35)
    elseif place then
      distText = distText .. "  ·  " .. place
    end
  elseif not sameMap then
    distText = place or step.where.map or ns.L["OTHER_ZONE"] or "other zone"
  end
  -- A road hint under the caption, only with no travel advice on the step.
  self.roadNext = ns.Display.roadLine(step, usedMap, self.world)
  self:setTexts(distText, caption, notice)
end

-- The road hint line under the caption. Shown only with captions on, and
-- written only when the text changes (tick-cheap).
function Arrow:setRoad(text)
  if not self:captionEnabled() then
    text = nil
  end
  if text == self.roadShown then
    return
  end
  self.roadShown = text
  if self.road then
    self.road:SetText(text or "")
  end
end

-- One tick: the body below sets self.roadNext on the main path only, so
-- every other path (corpse, escort, in area, unverified) clears the line.
function Arrow:tick()
  self.roadNext = nil
  self:tickBody()
  self:setRoad(self.roadNext)
end

function Arrow:debugLines()
  local lines = {}
  local function add(s)
    lines[#lines + 1] = s
  end
  local step = self.step
  local world = self.world
  add("TrueLevel arrowdebug v" .. tostring(ns.version or "?"))
  local pMap = world and world.mapID or (ns.Compat.bestMapForPlayer and ns.Compat.bestMapForPlayer())
  local px, py = world and world.x, world and world.y
  if (not px or not py) and pMap then
    px, py = ns.Compat.playerMapXY(pMap)
  end
  px, py = ns.Util.toPercent(px, py)
  add(string.format("  player map %s  %.2f, %.2f", tostring(pMap), px or 0, py or 0))
  local tMap = step and step.where and step.where.mapID
  local tx = step and step.where and step.where.x
  local ty = step and step.where and step.where.y
  local npc = step and step.where and step.where.npc
  add(string.format("  target map %s  %s, %s  %s",
    tostring(tMap),
    tx and string.format("%.2f", tx) or "?",
    ty and string.format("%.2f", ty) or "?",
    npc or (step and step.title) or "(no step)"))
  local facing = ns.Compat.playerFacing and ns.Compat.playerFacing() or nil
  add(string.format("  facing %s  (0=N CCW, pi/2=W)%s",
    facing ~= nil and string.format("%.4f", facing) or "nil",
    facing == nil and "  GetPlayerFacing missing/indoors" or ""))
  local ua, ub, uz, ui
  if ns.Compat.unitPositionRaw then
    ua, ub, uz, ui = ns.Compat.unitPositionRaw()
  end
  if ua ~= nil then
    add(string.format("  UnitPosition raw  a=%.2f b=%.2f z=%s instance=%s  (order is build-dependent, not used for aiming)",
      ua, ub, tostring(uz), tostring(ui)))
  else
    add("  UnitPosition raw  nil")
  end
  if not px or not tx then
    add("  aim  skipped (need player and target map percents)")
    return lines
  end
  local aim = ns.Util.arrowAim(pMap, px, py, tMap or pMap, tx, ty, facing)
  add(string.format("  uiMapIDs player=%s target=%s  via %s",
    tostring(aim.mapA), tostring(aim.mapB), tostring(aim.used)))
  add(string.format("  player world  X(north)=%s  Y(west)=%s  continent=%s",
    aim.wx1 and string.format("%.2f", aim.wx1) or "nil",
    aim.wy1 and string.format("%.2f", aim.wy1) or "nil",
    tostring(aim.continent1)))
  add(string.format("  target world  X(north)=%s  Y(west)=%s  continent=%s",
    aim.wx2 and string.format("%.2f", aim.wx2) or "nil",
    aim.wy2 and string.format("%.2f", aim.wy2) or "nil",
    tostring(aim.continent2)))
  add(string.format("  dNorth=%s  dWest=%s",
    aim.dNorth and string.format("%.2f", aim.dNorth) or "nil",
    aim.dWest and string.format("%.2f", aim.dWest) or "nil"))
  add(string.format("  bearing %s  rotation %s  (bearing - facing, art offset %s)",
    aim.bearing and string.format("%.4f", aim.bearing) or "nil",
    aim.rotation and string.format("%.4f", aim.rotation) or "nil",
    tostring(ns.Util.ARROW_ART_OFFSET or 0)))
  if aim.rotation ~= nil then
    local frame = ns.Util.arrowFrame(aim.rotation)
    add(string.format("  sheet frame %d / %d  (SetTexCoord, no SetRotation)",
      frame, ns.Util.ARROW_FRAMES or 64))
  end
  if self.arrived then
    add(string.format("  arrival spin cell %s  (ArrowDown sheet, heading unused)",
      tostring(self.spinCell)))
  end
  return lines
end
