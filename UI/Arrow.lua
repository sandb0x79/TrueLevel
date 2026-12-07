local ns = TrueLevel
local Arrow = {}
ns.Arrow = Arrow

local INTERVAL = 0.08
local TEXTURE = "Interface\\AddOns\\TrueLevel\\Textures\\Arrow"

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

  -- Shipped TGA (gold chevron, 64x64, 32-bit alpha). v0.3.0 drew
  -- Interface\Buttons\WHITE8X8 behind Rotating-MinimapArrow; on Forever
  -- that glow is an opaque black square and the minimap arrow atlas is
  -- missing or unclipped, which is the square labeled with the zone name.
  local tex = f:CreateTexture(nil, "ARTWORK")
  tex:SetPoint("TOP", 0, 0)
  tex:SetSize(s, s)
  tex:SetTexture(TEXTURE)
  tex:SetTexCoord(0, 1, 0, 1)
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

function Arrow:update(step, world)
  self.step = step
  self.world = world
  if not self.frame then
    return
  end
  if ns.Settings.get("showArrow") == false then
    self.frame:Hide()
    return
  end
  self.frame:Show()
  if step and step.where and step.where.x then
    local mapID = step.where.mapID
    if mapID and world and world.mapID == mapID then
      ns.Compat.setWaypoint(mapID, step.where.x, step.where.y)
    end
  end
end

function Arrow:setCaption(text)
  if not self.obj then
    return
  end
  if not self:captionEnabled() or not text or text == "" then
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
  local caption = ns.Display.arrowObjective(step, self.world)
  if not x then
    self.tex:SetAlpha(1)
    self.dist:SetText(step.where.map or ns.L["OTHER_ZONE"] or "other zone")
    self:setCaption(caption)
    return
  end
  x, y = ns.Util.toPercent(x, y)
  local tx, ty = ns.Util.toPercent(step.where.x, step.where.y)
  local sameMap = not targetMap or not usedMap or targetMap == usedMap
  if not sameMap then
    -- Different uiMapIDs: still aim and measure in world yards when we can.
    local _, wx1, wy1 = ns.Compat.worldPosFromMap(usedMap, x, y)
    local _, wx2, wy2 = ns.Compat.worldPosFromMap(targetMap, tx, ty)
    if wx1 and wx2 then
      local facing = ns.Compat.playerFacing()
      local rot = ns.Util.arrowRotationWorld(wx1, wy1, wx2, wy2, facing)
      if rot then
        self.tex:SetRotation(rot)
        self.tex:SetAlpha(1)
      else
        self.tex:SetAlpha(0.7)
      end
      local yards = ns.Compat.worldDistance(usedMap, x, y, targetMap, tx, ty)
      self.dist:SetText(yards and ns.Display.formatYards(yards) or (step.where.map or ""))
      self:setCaption(caption)
      return
    end
    -- Off-map with no world conversion: name the destination, no fake yards.
    self.tex:SetAlpha(1)
    self.tex:SetRotation(0)
    self.dist:SetText(step.where.map or ns.L["OTHER_ZONE"] or "other zone")
    self:setCaption(caption)
    return
  end
  local facing = ns.Compat.playerFacing()
  local rot = ns.Util.arrowRotation(x, y, tx, ty, facing)
  if rot then
    self.tex:SetRotation(rot)
    self.tex:SetAlpha(1)
  else
    self.tex:SetAlpha(0.7)
  end
  local yards = ns.Compat.worldDistance(usedMap or targetMap, x, y, targetMap or usedMap, tx, ty)
  if yards then
    self.dist:SetText(ns.Display.formatYards(yards))
  else
    self.dist:SetText("")
  end
  self:setCaption(caption)
end
