local ns = TrueLevel
local MinimapButton = {}
ns.MinimapButton = MinimapButton

-- 0.9.0: the rim follows the minimap's real size (the Mainline minimap is
-- larger than classic's) and shape, recomputed on Minimap OnSizeChanged.
local function place(btn)
  if not btn or not Minimap then
    return
  end
  local angle = ns.Settings.get("minimapAngle") or -140
  local x, y = ns.Display.minimapRimOffset(angle, Minimap:GetWidth(), Minimap:GetHeight(), ns.Compat.minimapShape())
  btn:ClearAllPoints()
  btn:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

function MinimapButton:place()
  place(self.button)
end

function MinimapButton:create()
  if self.button or not Minimap then
    return
  end
  -- LibDBIcon-style construction: 31x31 button, 53x53 tracking border at
  -- TOPLEFT, 20x20 background, 17px icon inset into the circle. The old
  -- CENTER icon + border offset (-10, 10) sat the square artwork outside
  -- the circular rim.
  local btn = CreateFrame("Button", "TrueLevelMinimapButton", Minimap)
  btn:SetSize(31, 31)
  btn:SetFrameStrata((Minimap.GetFrameStrata and Minimap:GetFrameStrata()) or "MEDIUM")
  btn:SetFrameLevel((Minimap.GetFrameLevel and Minimap:GetFrameLevel() or 5) + 8)
  btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  btn:RegisterForDrag("LeftButton")

  local bg = btn:CreateTexture(nil, "BACKGROUND")
  bg:SetSize(20, 20)
  bg:SetPoint("TOPLEFT", 7, -5)
  bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")

  local icon = btn:CreateTexture(nil, "ARTWORK")
  icon:SetSize(17, 17)
  icon:SetPoint("TOPLEFT", 7, -6)
  icon:SetTexture("Interface\\Icons\\INV_Misc_Map_01")
  icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)
  if icon.SetMask then
    icon:SetMask("Interface\\CharacterFrame\\TempPortraitAlphaMask")
  end
  self.icon = icon

  local border = btn:CreateTexture(nil, "OVERLAY")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

  local dragging = false

  btn:SetScript("OnDragStart", function(self)
    dragging = true
    self:LockHighlight()
    self:SetScript("OnUpdate", function()
      local mx, my = Minimap:GetCenter()
      local scale = Minimap:GetEffectiveScale() or 1
      local cx, cy = GetCursorPosition()
      cx, cy = cx / scale, cy / scale
      local angle = ns.Display.minimapAngle(cx - mx, cy - my)
      ns.Settings.set("minimapAngle", angle)
      place(self)
    end)
  end)

  btn:SetScript("OnDragStop", function(self)
    dragging = false
    self:SetScript("OnUpdate", nil)
    self:UnlockHighlight()
  end)

  btn:SetScript("OnClick", function(_, button)
    if dragging then
      return
    end
    if button == "RightButton" then
      if ns.SettingsUI then
        ns.SettingsUI:toggle()
      end
    else
      if ns.UI then
        ns.UI:toggle()
      end
    end
  end)

  btn:SetScript("OnEnter", function(self)
    if not GameTooltip then
      return
    end
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText("TrueLevel", 1, 0.82, 0)
    local step = ns.UI and ns.UI.currentStep
    if step then
      local line = ns.Display.kindLabel(step) .. "  " .. ns.Util.stepTitle(step)
      GameTooltip:AddLine(line, 1, 1, 1, true)
      local live = ns.UI and ns.UI.livePosition and ns.UI.livePosition(step) or nil
      local hint = ns.Display.whereHint(step, ns.lastWorld, live, true)
      if hint ~= "" then
        GameTooltip:AddLine(hint, 0.85, 0.85, 0.8, true)
      end
    else
      GameTooltip:AddLine(ns.L["NO_GUIDE"] or "No guide loaded.", 0.9, 0.9, 0.9)
    end
    GameTooltip:AddLine("Left-click: toggle window", 0.7, 0.7, 0.7)
    GameTooltip:AddLine("Right-click: options", 0.7, 0.7, 0.7)
    GameTooltip:AddLine("Drag: move around the minimap", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  btn:SetScript("OnLeave", function()
    if GameTooltip then
      GameTooltip:Hide()
    end
  end)

  self.button = btn
  place(btn)
  if Minimap.HookScript then
    Minimap:HookScript("OnSizeChanged", function()
      place(btn)
    end)
  end
  if ns.Settings.get("showMinimap") == false then
    btn:Hide()
  else
    btn:Show()
  end
end

-- Mainline addon compartment (the TOC names these globals). Left-click
-- toggles the window, right-click opens the options.
function TrueLevel_OnAddonCompartmentClick(_, button)
  if button == "RightButton" then
    if ns.SettingsUI then
      ns.SettingsUI:toggle()
    end
  elseif ns.UI then
    ns.UI:toggle()
  end
end

function TrueLevel_OnAddonCompartmentEnter(_, menuButton)
  if not GameTooltip then
    return
  end
  GameTooltip:SetOwner(menuButton or UIParent, "ANCHOR_LEFT")
  GameTooltip:SetText("TrueLevel", 1, 0.82, 0)
  GameTooltip:AddLine("Left-click: toggle window", 0.7, 0.7, 0.7)
  GameTooltip:AddLine("Right-click: options", 0.7, 0.7, 0.7)
  GameTooltip:Show()
end

function TrueLevel_OnAddonCompartmentLeave()
  if GameTooltip then
    GameTooltip:Hide()
  end
end

function MinimapButton:setEnabled(enabled)
  if not self.button then
    if enabled then
      self:create()
    end
    return
  end
  if enabled then
    self.button:Show()
    self:place()
  else
    self.button:Hide()
  end
end
