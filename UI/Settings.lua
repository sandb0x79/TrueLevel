local ns = TrueLevel

local Settings = {}
ns.Settings = Settings

function Settings.load()
  if not ns.accountDB then
    ns.Progress.load()
  end
end

function Settings.get(key)
  local db = ns.accountDB or TrueLevelAccountDB
  if not db or not db.settings then
    return nil
  end
  return db.settings[key]
end

local function apply(key, value)
  if key == "scale" and ns.UI then
    ns.UI:setScale(value)
  elseif key == "fontScale" and ns.UI then
    ns.UI:applyFonts()
    ns.UI:reflow()
  elseif key == "backdropAlpha" and ns.UI then
    ns.UI:applyBackdrop()
  elseif key == "showArrow" and ns.Arrow then
    ns.Arrow:setEnabled(value)
  elseif key == "hideInCombat" then
    -- 0.17.6: toggled mid-fight, the window and arrow follow at once.
    if ns.Arrow then
      ns.Arrow:applyVisibility()
    end
    if ns.UI and ns.UI.applyVisibility then
      ns.UI:applyVisibility()
    end
  elseif key == "arrowSize" and ns.Arrow then
    ns.Arrow:applySize()
  elseif key == "showArrowObjective" and ns.Arrow then
    ns.Arrow:applySize()
    if ns.Arrow.tick then
      ns.Arrow:tick()
    end
  elseif key == "showMinimap" and ns.MinimapButton then
    ns.MinimapButton:setEnabled(value)
  elseif key == "minimapAngle" and ns.MinimapButton then
    ns.MinimapButton:place()
  elseif key == "showMapPins" or key == "showAreaHighlights" or key == "areaOpacity" then
    if ns.MapOverlay and ns.MapOverlay.refresh then
      ns.MapOverlay:refresh()
    end
  elseif key == "hidden" and ns.UI and ns.UI.frame then
    ns.UI:applyVisibility()
  elseif key == "showTimer" and ns.UI and ns.UI.syncTimer then
    ns.UI:syncTimer()
  elseif key == "showMount" and ns.Mount then
    -- 0.17.5: no re-plan; recompute the "Mount:" line and redraw it.
    ns.Mount.onMoney()
  elseif key == "locked" and ns.UI then
    ns.UI:applyLock()
  elseif key == "showTargetButton" and ns.TargetButton then
    ns.TargetButton:sync()
  elseif key == "infoCollapsed" and ns.UI and ns.UI.rerender then
    ns.UI:rerender()
    local widgets = ns.SettingsUI and ns.SettingsUI.widgets
    for i = 1, widgets and #widgets or 0 do
      if widgets[i]._key == "infoCollapsed" and widgets[i]._refresh then
        widgets[i]._refresh()
      end
    end
  end
end

-- 0.13.0 vendor settings that change planner stops re-plan on change.
local VENDOR_PLAN_KEYS = {
  repairReminder = true, repairThreshold = true, restockReminders = true,
  ammoThreshold = true, foodThreshold = true,
}

function Settings.set(key, value)
  local db = ns.accountDB or TrueLevelAccountDB
  if not db then
    return
  end
  db.settings = db.settings or {}
  if key == "fontScale" then
    value = ns.Display.clampFontScale(value)
  elseif key == "backdropAlpha" then
    value = ns.Display.clampBackdropAlpha(value)
  elseif key == "arrowSize" then
    value = ns.Display.clampArrowSize(value)
  elseif key == "scale" then
    value = ns.Display.clampScale(value)
  elseif key == "overLevel" then
    value = ns.Display.clampOverLevel(value)
  elseif key == "overMobLevel" then
    value = ns.Display.clampOverMobLevel(value)
  elseif key == "efficiencyMode" then
    if value ~= "maxxp" and value ~= "complete" then
      value = "balanced"
    end
  elseif key == "autoAccept" then
    if value == false or value == "off" then
      value = "off"
    elseif value == "all" then
      value = "all"
    else
      value = "route"
    end
  elseif key == "areaOpacity" then
    value = ns.Display.clampAreaOpacity(value)
  elseif key == "repairThreshold" then
    value = ns.Vendor.clampRepairThreshold(value)
  elseif key == "ammoThreshold" then
    value = ns.Vendor.clampAmmoThreshold(value)
  elseif key == "foodThreshold" then
    value = ns.Vendor.clampFoodThreshold(value)
  end
  db.settings[key] = value
  apply(key, value)
  if key == "partySync" and ns.Party then
    ns.Party.resetDisabled()
  end
  if (key == "efficiencyMode" or key == "overLevel" or key == "overMobLevel" or key == "autoAccept" or key == "autoTurnin" or key == "autoPickReward" or key == "showMapPins" or key == "showAreaHighlights" or key == "areaOpacity" or key == "trainerReminders" or key == "crowdAutoSwitch" or key == "autoSkipGrey" or key == "includeClassQuests" or key == "partySync" or key == "partyRouting" or VENDOR_PLAN_KEYS[key]) and ns.App then
    ns.App:resolve("settings")
  end
end

local SettingsUI = {}
ns.SettingsUI = SettingsUI

local function checkbox(parent, label, key, y, invert)
  local b = CreateFrame("CheckButton", nil, parent)
  b:SetPoint("TOPLEFT", 16, y)
  b:SetSize(24, 24)
  b:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
  b:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
  b:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight")
  b:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
  local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  fs:SetPoint("LEFT", b, "RIGHT", 6, 1)
  fs:SetText(label)
  b._key = key
  b._invert = invert
  b._refresh = function()
    local on = ns.Settings.get(key) and true or false
    if invert then
      on = not on
    end
    b:SetChecked(on)
  end
  b._refresh()
  b:SetScript("OnClick", function(self)
    local on = self:GetChecked() and true or false
    if invert then
      on = not on
    end
    ns.Settings.set(key, on)
    if ns.App and (key == "showNext" or key == "hidden" or key == "showMapPins" or key == "showAreaHighlights") then
      ns.App:resolve("settings")
    end
  end)
  return b
end

local function slider(parent, label, key, y, minV, maxV, step, fmt, clampFn)
  local name = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  name:SetPoint("TOPLEFT", 20, y)
  name:SetText(label)
  local valueFs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  valueFs:SetPoint("LEFT", name, "RIGHT", 8, 0)
  local s = CreateFrame("Slider", nil, parent)
  s:SetPoint("TOPLEFT", 20, y - 18)
  s:SetSize(280, 16)
  s:SetOrientation("HORIZONTAL")
  s:SetMinMaxValues(minV, maxV)
  s:SetValueStep(step or 0.05)
  if s.SetObeyStepOnDrag then
    s:SetObeyStepOnDrag(true)
  end
  s:SetHitRectInsets(0, 0, -10, -10)
  s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
  local thumb = s:GetThumbTexture()
  if thumb then
    thumb:SetSize(16, 16)
  end
  local left = s:CreateTexture(nil, "BACKGROUND")
  left:SetTexture("Interface\\Buttons\\UI-SliderBar-Border")
  left:SetPoint("LEFT", -2, 0)
  left:SetSize(8, 16)
  local right = s:CreateTexture(nil, "BACKGROUND")
  right:SetTexture("Interface\\Buttons\\UI-SliderBar-Border")
  right:SetPoint("RIGHT", 2, 0)
  right:SetSize(8, 16)
  local mid = s:CreateTexture(nil, "BACKGROUND")
  mid:SetTexture("Interface\\Buttons\\UI-SliderBar-Background")
  mid:SetPoint("LEFT", left, "RIGHT", -2, 0)
  mid:SetPoint("RIGHT", right, "LEFT", 2, 0)
  mid:SetHeight(8)

  local function paint()
    local v = ns.Settings.get(key)
    if clampFn then
      v = clampFn(v)
    end
    s:SetValue(v)
    valueFs:SetText(string.format(fmt or "%.2f", v))
  end
  paint()
  s:SetScript("OnValueChanged", function(self, value)
    if clampFn then
      value = clampFn(value)
    end
    ns.Settings.set(key, value)
    valueFs:SetText(string.format(fmt or "%.2f", value))
  end)
  s._refresh = paint
  return s
end

local EFFICIENCY_MODES = { "balanced", "maxxp", "complete" }
local ACCEPT_MODES = { "route", "all", "off" }

local function cycle(parent, label, key, y, values, nameFn)
  local name = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  name:SetPoint("TOPLEFT", 20, y)
  name:SetText(label)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(200, 22)
  b:SetPoint("TOPLEFT", 160, y + 2)
  local function paint()
    local v = ns.Settings.get(key)
    b:SetText(nameFn and nameFn(v) or tostring(v))
  end
  paint()
  b:SetScript("OnClick", function()
    local cur = ns.Settings.get(key)
    local idx = 1
    for i = 1, #values do
      if values[i] == cur then
        idx = i
        break
      end
    end
    idx = idx + 1
    if idx > #values then
      idx = 1
    end
    ns.Settings.set(key, values[idx])
    paint()
    if ns.App then
      ns.App:resolve("settings")
    end
  end)
  b._refresh = paint
  return b
end

function SettingsUI:create()
  if self.panel then
    return
  end
  -- 0.13.0: the options are taller than any canvas or the fallback frame,
  -- so `host` (what the Settings canvas registers, or the standalone frame)
  -- holds a scroll frame and `panel` is its tall content. Built at load,
  -- out of combat, nothing protected.
  local host = CreateFrame("Frame", "TrueLevelOptionsPanel")
  host.name = "TrueLevel"
  host:Hide()
  local scroll = CreateFrame("ScrollFrame", "TrueLevelOptionsScroll", host, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 4, -6)
  scroll:SetPoint("BOTTOMRIGHT", -28, 6)
  local panel = CreateFrame("Frame", nil, scroll)
  panel:SetSize(520, 1800)
  scroll:SetScrollChild(panel)
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnSizeChanged", function(_, w)
    if w and w > 100 then
      panel:SetWidth(w)
    end
  end)

  local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 16, -16)
  title:SetText("TrueLevel")

  local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
  sub:SetText("v" .. tostring(ns.version or "0.3.0") .. "  ·  Forever  ·  drag the guide window, or this panel's sliders")

  local widgets = {}
  widgets[#widgets + 1] = checkbox(panel, "Show guide window", "hidden", -70, true)
  widgets[#widgets + 1] = checkbox(panel, "Lock window (no drag / resize)", "locked", -96)
  widgets[#widgets + 1] = checkbox(panel, "Show next step", "showNext", -122)
  widgets[#widgets + 1] = checkbox(panel, "Show waypoint arrow", "showArrow", -148)
  widgets[#widgets + 1] = checkbox(panel, "Show objective text under the arrow", "showArrowObjective", -174)
  widgets[#widgets + 1] = checkbox(panel, "Hide window and arrow in combat", "hideInCombat", -200)
  widgets[#widgets + 1] = checkbox(panel, "Show minimap button", "showMinimap", -226)
  widgets[#widgets + 1] = checkbox(panel, "Show map pins (pickups, turn-ins, talk-to)", "showMapPins", -252)
  widgets[#widgets + 1] = checkbox(panel, "Show area highlights (kill / loot / objects)", "showAreaHighlights", -278)
  widgets[#widgets + 1] = checkbox(panel, "Auto-resync when the log disagrees", "autoResync", -304)
  widgets[#widgets + 1] = checkbox(panel, "Record quest/NPC positions (owner, local only)", "recorder", -330)

  widgets[#widgets + 1] = cycle(panel, "Auto-accept", "autoAccept", -356, ACCEPT_MODES, ns.Display.autoAcceptLabel)
  widgets[#widgets + 1] = checkbox(panel, "Auto turn-in (Shift pauses)", "autoTurnin", -382)
  widgets[#widgets + 1] = checkbox(panel, "Auto-pick highest vendor-value reward", "autoPickReward", -408)
  widgets[#widgets + 1] = checkbox(panel, "Trainer reminders (new spells, riding at 40)", "trainerReminders", -882)
  widgets[#widgets + 1] = checkbox(panel, "Crowded objective: switch to the alternate for 10 min", "crowdAutoSwitch", -908)
  widgets[#widgets + 1] = checkbox(panel, "Auto-skip grey quests (grey quests in your log are named once)", "autoSkipGrey", -934)
  widgets[#widgets + 1] = checkbox(panel, "Show leveling timer (time on level, XP/h, next level)", "showTimer", -960)

  -- 0.13.0 vendor stops (Core/Vendor.lua)
  widgets[#widgets + 1] = checkbox(panel, "Auto-sell grey items at any merchant", "autoSellJunk", -986)
  widgets[#widgets + 1] = checkbox(panel, "Auto-repair when affordable", "autoRepair", -1012)
  widgets[#widgets + 1] = checkbox(panel, "Repair stop when durability is low", "repairReminder", -1038)
  widgets[#widgets + 1] = checkbox(panel, "Restock stops (hunter ammo, food, water)", "restockReminders", -1064)
  widgets[#widgets + 1] = slider(panel, "Repair below durability %", "repairThreshold", -1100, 5, 90, 5, "%.0f", ns.Vendor.clampRepairThreshold)
  widgets[#widgets + 1] = slider(panel, "Ammo below", "ammoThreshold", -1150, 0, 1000, 50, "%.0f", ns.Vendor.clampAmmoThreshold)
  widgets[#widgets + 1] = slider(panel, "Food / water below", "foodThreshold", -1200, 0, 40, 1, "%.0f", ns.Vendor.clampFoodThreshold)

  -- 0.14.0 class quests (Planner.includeClassQuests)
  widgets[#widgets + 1] = checkbox(panel, "Include class quests (far ones show as a line)", "includeClassQuests", -1246)

  -- 0.15.0 target button (Core/Targeting.lua)
  widgets[#widgets + 1] = checkbox(panel, "Show Target button (keybind: Target quest mob)", "showTargetButton", -1272)

  -- 0.16.0 party sync (Core/Party.lua)
  widgets[#widgets + 1] = checkbox(panel, "Party sync (share step and quest progress with TrueLevel party members)", "partySync", -1298)
  widgets[#widgets + 1] = checkbox(panel, "Party-aware routing (prefer quests shared with a member in your zone)", "partyRouting", -1324)

  -- 0.17.5 mount savings (Core/Mount.lua)
  widgets[#widgets + 1] = checkbox(panel, "Mount savings line from level 30 (gold for riding at 40)", "showMount", -1350)

  -- 0.17.11 guide window Info footer ([+] / [-] on the window too)
  widgets[#widgets + 1] = checkbox(panel, "Collapse the Info footer to a summary line", "infoCollapsed", -1376)

  widgets[#widgets + 1] = cycle(panel, "Efficiency", "efficiencyMode", -440, EFFICIENCY_MODES, ns.Display.efficiencyModeLabel)
  widgets[#widgets + 1] = slider(panel, "Max quest level above you", "overLevel", -468, 0, 10, 1, "%.0f", ns.Display.clampOverLevel)
  widgets[#widgets + 1] = slider(panel, "Max mob level above you", "overMobLevel", -518, 0, 10, 1, "%.0f", ns.Display.clampOverMobLevel)

  widgets[#widgets + 1] = slider(panel, "Window scale", "scale", -568, 0.7, 1.6, 0.05, "%.2f", ns.Display.clampScale)
  widgets[#widgets + 1] = slider(panel, "Font size", "fontScale", -618, 0.8, 1.6, 0.05, "%.2f", ns.Display.clampFontScale)
  widgets[#widgets + 1] = slider(panel, "Backdrop opacity", "backdropAlpha", -668, 0.35, 0.95, 0.05, "%.2f", ns.Display.clampBackdropAlpha)
  widgets[#widgets + 1] = slider(panel, "Arrow size", "arrowSize", -718, 36, 96, 2, "%.0f", ns.Display.clampArrowSize)
  widgets[#widgets + 1] = slider(panel, "Area highlight opacity", "areaOpacity", -768, 0.1, 0.7, 0.05, "%.2f", ns.Display.clampAreaOpacity)

  local reset = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  reset:SetSize(200, 22)
  reset:SetPoint("TOPLEFT", 20, -820)
  reset:SetText("Reset window position")
  reset:SetScript("OnClick", function()
    ns.Progress.resetWindowLayout()
    if ns.UI then
      ns.UI:resetLayout()
    end
    ns.print("Window position and size reset.")
  end)

  local note = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  note:SetPoint("TOPLEFT", 20, -852)
  note:SetPoint("RIGHT", -20, 0)
  note:SetJustifyH("LEFT")
  note:SetText("Hold Shift while talking to pause auto-accept / auto-turn-in. Never auto-accepts escorts, party shares, gold-cost, or elite quests (unless Auto-accept is All). Tracking stays log-driven. The recorder stays on your PC; nothing is uploaded.")

  -- Other addons: built on first show, because addons that load after
  -- TrueLevel are not known when this panel is created.
  local otherY = -1452
  local function buildOther()
    if panel._otherBuilt or not ns.Coexist then
      return
    end
    panel._otherBuilt = true
    local head = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    head:SetPoint("TOPLEFT", 16, otherY)
    head:SetText("Other addons")
    local rows = ns.Coexist.byFeature(ns.Coexist.detect())
    local y = otherY - 22
    if #rows == 0 then
      local none = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
      none:SetPoint("TOPLEFT", 20, y)
      none:SetText("No loaded addon overlaps TrueLevel.")
      return
    end
    for i = 1, #rows do
      local r = rows[i]
      local b = CreateFrame("CheckButton", nil, panel)
      b:SetPoint("TOPLEFT", 16, y)
      b:SetSize(24, 24)
      b:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
      b:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
      b:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight")
      b:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
      local fs = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
      fs:SetPoint("LEFT", b, "RIGHT", 6, 1)
      fs:SetText("Use TrueLevel's " .. r.label .. " (also in " .. table.concat(r.addons, ", ") .. ")")
      b._refresh = function()
        b:SetChecked(ns.Coexist.featureOn(r.feature))
      end
      b._refresh()
      b:SetScript("OnClick", function(self)
        ns.Coexist.setFeature(r.feature, self:GetChecked() and true or false)
        if ns.App then
          ns.App:resolve("settings")
        end
      end)
      widgets[#widgets + 1] = b
      y = y - 26
    end
    widgets[#widgets + 1] = checkbox(panel, "Show the login note about other addons", "coexistMuted", y, true)
  end

  host:SetScript("OnShow", function()
    buildOther()
    for i = 1, #widgets do
      if widgets[i]._refresh then
        widgets[i]._refresh()
      end
    end
  end)

  self.kind = ns.Compat.registerOptionsCategory(host, "TrueLevel")
  self.panel = host
  self.widgets = widgets
end

function SettingsUI:toggle()
  if not self.panel then
    self:create()
  end
  if ns.Compat.openOptionsCategory(self.panel) then
    return
  end
  -- Standalone fallback if neither Settings nor Interface Options exists.
  local f = self.panel
  f:SetParent(UIParent)
  f:ClearAllPoints()
  f:SetSize(440, 640)
  f:SetPoint("CENTER", 180, 20)
  f:SetFrameStrata("DIALOG")
  if f.SetBackdrop then
    f:SetBackdrop({
      bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
      edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
      tile = true,
      tileSize = 16,
      edgeSize = 16,
      insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    f:SetBackdropColor(0.06, 0.06, 0.07, 0.94)
    f:SetBackdropBorderColor(0.72, 0.58, 0.28, 0.9)
  end
  if f:IsShown() then
    f:Hide()
  else
    f:Show()
  end
end
