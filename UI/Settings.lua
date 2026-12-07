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

function Settings.set(key, value)
  local db = ns.accountDB or TrueLevelAccountDB
  if not db then
    return
  end
  db.settings = db.settings or {}
  db.settings[key] = value
  if key == "scale" and ns.UI then
    ns.UI:setScale(value)
  end
  if key == "showArrow" and ns.Arrow then
    ns.Arrow:setEnabled(value)
  end
end

local SettingsUI = {}
ns.SettingsUI = SettingsUI

local function checkbox(parent, label, key, y)
  local b = CreateFrame("Button", nil, parent)
  b:SetPoint("TOPLEFT", 16, y)
  b:SetSize(220, 20)
  local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  fs:SetAllPoints()
  fs:SetJustifyH("LEFT")
  local function paint()
    local on = ns.Settings.get(key) and true or false
    fs:SetText((on and "[x]  " or "[ ]  ") .. label)
  end
  paint()
  b:SetScript("OnClick", function()
    ns.Settings.set(key, not ns.Settings.get(key))
    paint()
    if ns.App then
      ns.App:resolve("settings")
    end
  end)
  return b
end

function SettingsUI:create()
  if self.frame then
    return
  end
  local f = CreateFrame("Frame", "TrueLevelSettings", UIParent, "BackdropTemplate")
  f:SetSize(260, 220)
  f:SetPoint("CENTER", 220, 40)
  f:SetFrameStrata("DIALOG")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(self)
    self:StartMoving()
  end)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
  end)
  f:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Buttons\\WHITE8X8",
    edgeSize = 1,
  })
  f:SetBackdropColor(0.07, 0.08, 0.10, 0.95)
  f:SetBackdropBorderColor(0.28, 0.26, 0.22, 0.9)

  local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 16, -12)
  title:SetText("TrueLevel")
  title:SetTextColor(0.85, 0.70, 0.32)

  checkbox(f, "Lock window", "locked", -36)
  checkbox(f, "Show next step", "showNext", -60)
  checkbox(f, "Show waypoint arrow", "showArrow", -84)
  checkbox(f, "Hide in combat", "hideInCombat", -108)
  checkbox(f, "Auto-resync when inconsistent", "autoResync", -132)

  local scaleLabel = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  scaleLabel:SetPoint("TOPLEFT", 16, -164)
  scaleLabel:SetText("Scale")

  local minus = CreateFrame("Button", nil, f)
  minus:SetSize(22, 18)
  minus:SetPoint("LEFT", scaleLabel, "RIGHT", 12, 0)
  local minusFs = minus:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  minusFs:SetAllPoints()
  minusFs:SetText("–")
  minus:SetScript("OnClick", function()
    local s = ns.Settings.get("scale") or 1
    s = math.max(0.7, math.floor((s - 0.1) * 10 + 0.5) / 10)
    ns.Settings.set("scale", s)
    self.value:SetText(string.format("%.1f", s))
  end)

  local value = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  value:SetPoint("LEFT", minus, "RIGHT", 8, 0)
  value:SetText(string.format("%.1f", ns.Settings.get("scale") or 1))
  self.value = value

  local plus = CreateFrame("Button", nil, f)
  plus:SetSize(22, 18)
  plus:SetPoint("LEFT", value, "RIGHT", 8, 0)
  local plusFs = plus:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  plusFs:SetAllPoints()
  plusFs:SetText("+")
  plus:SetScript("OnClick", function()
    local s = ns.Settings.get("scale") or 1
    s = math.min(1.6, math.floor((s + 0.1) * 10 + 0.5) / 10)
    ns.Settings.set("scale", s)
    self.value:SetText(string.format("%.1f", s))
  end)

  local close = CreateFrame("Button", nil, f)
  close:SetSize(40, 18)
  close:SetPoint("BOTTOMRIGHT", -12, 10)
  local closeFs = close:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  closeFs:SetAllPoints()
  closeFs:SetText("close")
  close:SetScript("OnClick", function()
    f:Hide()
  end)

  f:Hide()
  self.frame = f
end

function SettingsUI:toggle()
  if not self.frame then
    self:create()
  end
  if self.frame:IsShown() then
    self.frame:Hide()
  else
    self.frame:Show()
  end
end
