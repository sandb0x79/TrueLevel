local ns = TrueLevel
local Arrow = {}
ns.Arrow = Arrow

local INTERVAL = 0.08
local TEXTURE_3D = "Interface\\AddOns\\TrueLevel\\Textures\\Arrow3D"
local TEXTURE_FLAT = "Interface\\AddOns\\TrueLevel\\Textures\\Arrow"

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

  local elapsed = 0
  f:SetScript("OnUpdate", function(_, dt)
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
  if ns.Settings.get("showArrow") ~= false then
    f:Show()
  else
    f:Hide()
  end
end

function Arrow:onCombat(inCombat)
  if not self.frame then
    return
  end
  if ns.Settings.get("hideInCombat") and inCombat then
    self.frame:Hide()
  elseif ns.Settings.get("showArrow") ~= false then
    self.frame:Show()
  end
end

function Arrow:setEnabled(enabled)
  if not self.frame then
    return
  end
  if enabled then
    self.frame:Show()
  else
    self.frame:Hide()
  end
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

-- { mapID, continent, points = { {wx, wy, name}, ... } }
function Arrow:buildInAreaTargets(step, px, py)
  local mapID = (step.where and step.where.mapID) or (self.world and self.world.mapID)
  local list = { mapID = mapID, points = {} }
  local raw = ns.Areas.inAreaPoints(step, self.world, mapID, px, py, Arrow.IN_AREA_MAX)
  local f = getFrame(mapID)
  if f then
    list.continent = f.continent
    for i = 1, #raw do
      local wx, wy = frameWorld(f, raw[i].x, raw[i].y)
      list.points[#list.points + 1] = { wx = wx, wy = wy, name = raw[i].name }
    end
  end
  return list
end

-- Nearest cached point to the player at map percent (x, y) on usedMap:
-- point, yards. Nil when nothing is known or the player cannot be placed.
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
  local best, bestD2
  for i = 1, #list.points do
    local p = list.points[i]
    local dx, dy = p.wx - pwx, p.wy - pwy
    local d2 = dx * dx + dy * dy
    if not bestD2 or d2 < bestD2 then
      best, bestD2 = p, d2
    end
  end
  return best, math.sqrt(bestD2), pwx, pwy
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

-- The in-area display: nearest open spawn, or one faded "In area" label.
function Arrow:showInArea(step, usedMap, x, y)
  local p, yards, pwx, pwy = self:nearestInArea(step, usedMap, x, y)
  local label = ns.L["IN_AREA"] or "In area"
  if not p then
    self.tex:SetAlpha(0.22)
    if self:captionEnabled() then
      self.dist:SetText("")
      self:setCaption(label)
    else
      self.dist:SetText(label)
      self:setCaption("")
    end
    return
  end
  local facing = ns.Compat.playerFacing()
  local rotation
  local bearing = ns.Util.worldBearing(pwx, pwy, p.wx, p.wy)
  if bearing ~= nil and facing ~= nil then
    rotation = bearing - facing + (ns.Util.ARROW_ART_OFFSET or 0)
  end
  self:pointAt(rotation)
  self.dist:SetText(ns.Display.formatYards(yards))
  self:setCaption(p.name)
end

function Arrow:update(step, world)
  self.step = step
  self.world = world
  -- A new resolve rebuilds the in-area targets on the next in-area tick.
  self.inAreaList = nil
  self.inAreaStep = nil
  -- Area objectives use clustered overlays, not a Blizzard pin. Drop a
  -- leftover waypoint TrueLevel placed so a previous pickup does not stick.
  -- clearWaypoint never touches a waypoint the player set themselves.
  if ns.Compat and ns.Compat.clearWaypoint then
    ns.Compat.clearWaypoint()
  end
  if step and step.area and ns.Areas and ns.Areas.aimStep then
    ns.Areas.aimStep(step, world)
  end
  if not self.frame then
    return
  end
  if ns.Settings.get("showArrow") == false then
    self.frame:Hide()
    return
  end
  self.frame:Show()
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

function Arrow:tick()
  if not self.frame or not self.frame:IsShown() then
    return
  end
  local step = self.step
  if not step or not step.where or not step.where.x then
    self.tex:SetAlpha(0.2)
    self.dist:SetText("")
    self:setCaption("")
    return
  end
  local targetMap = step.where.mapID
  local usedMap, x, y = ns.Compat.playerXYForStep(targetMap)
  x, y = ns.Util.toPercent(x, y)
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
  local caption = step.travelCaption or ns.Display.arrowObjective(step, self.world)
  if step.follow then
    -- Escort: the target walks with you, so there is nowhere to point.
    local who = step.where.npc and ("Follow " .. step.where.npc) or "Follow the escort"
    self.tex:SetAlpha(0.22)
    self.dist:SetText(who)
    self:setCaption(caption)
    return
  end
  if step.inArea then
    self:showInArea(step, usedMap, x, y)
    return
  end
  if not x then
    self.tex:SetAlpha(1)
    self.dist:SetText(step.crossContinent or step.where.map or ns.L["OTHER_ZONE"] or "other zone")
    self:setCaption(caption)
    return
  end
  local tx, ty = ns.Util.toPercent(step.where.x, step.where.y)
  local facing = ns.Compat.playerFacing()
  local aim = ns.Util.arrowAim(usedMap, x, y, targetMap or usedMap, tx, ty, facing)
  self.lastAim = aim
  self:pointAt(aim.rotation)
  local yards = ns.Compat.worldDistance(usedMap or targetMap, x, y, targetMap or usedMap, tx, ty)
  local sameMap = not targetMap or not usedMap or targetMap == usedMap
  if step.locationUnverified or step.preciseArrow == false then
    self.tex:SetAlpha(0.22)
    self.dist:SetText((ns.L and ns.L["LOCATION_UNVERIFIED"]) or "location unverified")
    self:setCaption(caption)
    return
  end
  if yards then
    local distText = ns.Display.arrowDistance(step, yards, self.world)
    self.dist:SetText(distText)
    if distText and distText:find("/tl skip", 1, true) then
      self.tex:SetAlpha(0.35)
    end
  elseif not sameMap then
    self.dist:SetText(step.where.map or ns.L["OTHER_ZONE"] or "other zone")
  else
    self.dist:SetText("")
  end
  self:setCaption(caption)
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
  return lines
end
