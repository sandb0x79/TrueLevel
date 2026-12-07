local ns = TrueLevel
local Arrow = {}
ns.Arrow = Arrow

local INTERVAL = 0.08

function Arrow:create()
  if self.frame then
    return
  end
  local f = CreateFrame("Frame", "TrueLevelArrow", UIParent)
  f:SetSize(48, 48)
  f:SetPoint("TOP", UIParent, "CENTER", 0, -40)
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

  local tex = f:CreateTexture(nil, "ARTWORK")
  tex:SetAllPoints()
  -- Built-in texture; no custom art pack.
  tex:SetTexture("Interface\\Minimap\\MinimapArrow")
  self.tex = tex

  local dist = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  dist:SetPoint("TOP", f, "BOTTOM", 0, -2)
  dist:SetTextColor(0.85, 0.70, 0.32)
  self.dist = dist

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
  if ns.Settings.get("showArrow") then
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
  elseif ns.Settings.get("showArrow") then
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
  if step and step.where and step.where.x and ns.Settings.get("showArrow") then
    local mapID = step.where.mapID
    if mapID and world and world.mapID == mapID then
      ns.Compat.setWaypoint(mapID, step.where.x, step.where.y)
    end
  end
end

function Arrow:tick()
  if not self.frame or not self.frame:IsShown() then
    return
  end
  local step = self.step
  if not step or not step.where or not step.where.x then
    self.tex:SetAlpha(0.25)
    self.dist:SetText("")
    return
  end
  local mapID = ns.Compat.bestMapForPlayer()
  local x, y = ns.Compat.playerMapXY(mapID)
  if not x then
    self.tex:SetAlpha(0.25)
    self.dist:SetText("")
    return
  end
  x, y = ns.Util.toPercent(x, y)
  local tx, ty = ns.Util.toPercent(step.where.x, step.where.y)
  if step.where.mapID and mapID and step.where.mapID ~= mapID then
    self.tex:SetAlpha(0.35)
    self.dist:SetText(step.where.map or "other map")
    return
  end
  local facing = ns.Compat.playerFacing()
  local rot = ns.Util.arrowRotation(x, y, tx, ty, facing)
  if rot then
    self.tex:SetRotation(rot)
    self.tex:SetAlpha(1)
  else
    self.tex:SetAlpha(0.25)
  end
  local d = ns.Util.distance(x, y, tx, ty)
  if d then
    self.dist:SetText(string.format("%.0f yd", d * 4.5))
  else
    self.dist:SetText("")
  end
end
