local ns = TrueLevel
local UI = {}
ns.UI = UI

local PAD = 12

local TOOLTIP_BACKDROP = {
  bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
  edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  tile = true,
  tileSize = 16,
  edgeSize = 16,
  insets = { left = 4, right = 4, top = 4, bottom = 4 },
}

local function colorize(hex, text)
  return "|cff" .. hex .. text .. "|r"
end

local function tooltip(frame, text, detail)
  frame:SetScript("OnEnter", function(self)
    if not GameTooltip then
      return
    end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText(text or "", 1, 0.82, 0)
    if type(detail) == "table" then
      for i = 1, #detail do
        if detail[i] and detail[i] ~= "" then
          GameTooltip:AddLine(detail[i], 0.9, 0.9, 0.9, true)
        end
      end
    elseif detail then
      GameTooltip:AddLine(detail, 0.9, 0.9, 0.9, true)
    end
    GameTooltip:Show()
  end)
  frame:SetScript("OnLeave", function()
    if GameTooltip then
      GameTooltip:Hide()
    end
  end)
end

-- 0.10.1 an invisible button over a step line: click shows it on the
-- map, shift-click links the quest.
local function mapClickArea(parent, fs, getStep)
  local b = CreateFrame("Button", nil, parent)
  b:SetAllPoints(fs)
  if b.RegisterForClicks then
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  end
  -- The overlay sits on top of the window, so it must pass drag and
  -- right-click through: drag moves the window, right-click opens the menu.
  if b.RegisterForDrag then
    b:RegisterForDrag("LeftButton")
  end
  b:SetScript("OnClick", function(_, button)
    UI:overlayClick(button, getStep)
  end)
  b:SetScript("OnDragStart", function()
    UI:overlayDragStart(parent)
  end)
  b:SetScript("OnDragStop", function()
    UI:overlayDragStop(parent)
  end)
  tooltip(b, ns.L["SHOW_ON_MAP"] or "Click: show on map", "Shift-click: link the quest in chat")
  return b
end

-- Left-click shows the step on the map; right-click is the window menu.
function UI:overlayClick(button, getStep)
  if button == "RightButton" then
    UI:toggleMenu()
    return "menu"
  end
  UI:onStepClick(getStep())
  return "map"
end

function UI:overlayDragStart(f)
  if ns.Settings.get("locked") then
    return false
  end
  f:StartMoving()
  return true
end

function UI:overlayDragStop(f)
  f:StopMovingOrSizing()
  UI:saveTopLeft(f)
end

function UI:onStepClick(step)
  if not step then
    return "none"
  end
  return ns.Display.onStepClick(step, ns.lastWorld)
end

-- 0.10.1 resize grip. The window used to sit TOPRIGHT, so sizing from
-- BOTTOMRIGHT made it jump right. Re-anchor TOPLEFT first (no visual
-- move), and save the TOPLEFT point when sizing ends.
function UI:saveTopLeft(f)
  local p = ns.Display.anchorTopLeft(f, UIParent)
  if p then
    ns.Settings.set("point", p)
  end
  UI:syncHearth()
end

function UI:gripDown(f)
  if ns.Settings.get("locked") then
    return
  end
  ns.Display.anchorTopLeft(f, UIParent)
  UI._sizing = true
  f:StartSizing("BOTTOMRIGHT")
end

function UI:gripUp(f)
  UI._sizing = false
  f:StopMovingOrSizing()
  local nw, nh = ns.Display.clampFrameSize(f:GetWidth(), f:GetHeight())
  f:SetSize(nw, nh)
  ns.Progress.setFrameSize(nw, nh)
  UI:saveTopLeft(f)
  UI:reflow()
end

local function texButton(parent, size, normal, pushed, tip, onClick)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(size, size)
  b:SetNormalTexture(normal)
  if pushed then
    b:SetPushedTexture(pushed)
  end
  b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight")
  local hi = b:GetHighlightTexture()
  if hi then
    hi:SetBlendMode("ADD")
    hi:SetAllPoints()
  end
  b:SetScript("OnClick", onClick)
  tooltip(b, tip)
  return b
end

function UI:create()
  if self.frame then
    return
  end
  local f = CreateFrame("Frame", "TrueLevelFrame", UIParent, "BackdropTemplate")
  local w, h = ns.Progress.getFrameSize()
  f:SetSize(w, h)
  f:SetFrameStrata("MEDIUM")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:SetResizable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetBackdrop(TOOLTIP_BACKDROP)

  local minW, minH, maxW, maxH = ns.Display.frameSizeBounds()
  if f.SetResizeBounds then
    f:SetResizeBounds(minW, minH, maxW, maxH)
  else
    if f.SetMinResize then
      f:SetMinResize(minW, minH)
    end
    if f.SetMaxResize then
      f:SetMaxResize(maxW, maxH)
    end
  end

  local s = ns.Settings.get("point") or { "TOPRIGHT", "TOPRIGHT", -280, -20 }
  f:ClearAllPoints()
  f:SetPoint(s[1] or "TOPRIGHT", UIParent, s[2] or "TOPRIGHT", s[3] or -280, s[4] or -20)
  f:SetScale(ns.Settings.get("scale") or 1)

  f:SetScript("OnDragStart", function(self)
    if not ns.Settings.get("locked") then
      self:StartMoving()
    end
  end)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    UI:saveTopLeft(self)
  end)
  f:SetScript("OnMouseUp", function(self, button)
    if button == "RightButton" then
      UI:toggleMenu()
    end
  end)
  f:SetScript("OnSizeChanged", function()
    if UI._sizing then
      UI:reflow()
    end
  end)

  local icon = f:CreateTexture(nil, "ARTWORK")
  icon:SetSize(16, 16)
  icon:SetPoint("TOPLEFT", PAD, -11)
  self.icon = icon

  local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", icon, "TOPRIGHT", 6, 1)
  title:SetPoint("RIGHT", f, "RIGHT", -28, 0)
  title:SetJustifyH("LEFT")
  title:SetWordWrap(false)
  self.title = title

  local whyHit = CreateFrame("Frame", nil, f)
  whyHit:SetPoint("TOPLEFT", icon, "TOPLEFT", 0, 2)
  whyHit:SetPoint("RIGHT", f, "RIGHT", -28, 0)
  whyHit:SetHeight(22)
  whyHit:EnableMouse(true)
  whyHit:RegisterForDrag("LeftButton")
  whyHit:SetScript("OnDragStart", function()
    UI._titleDragged = true
    if not ns.Settings.get("locked") then
      f:StartMoving()
    end
  end)
  whyHit:SetScript("OnDragStop", function()
    f:StopMovingOrSizing()
    UI:saveTopLeft(f)
  end)
  whyHit:SetScript("OnMouseDown", function()
    UI._titleDragged = false
  end)
  whyHit:SetScript("OnMouseUp", function(_, button)
    if button == "RightButton" then
      UI:toggleMenu()
    elseif button == "LeftButton" and not UI._titleDragged then
      -- 0.10.1 a click (not a drag) on the title shows the step on the map.
      UI:onStepClick(UI.currentStep)
    end
  end)
  tooltip(whyHit, ns.L["SHOW_ON_MAP"] or "Click: show on map", "Shift-click: link the quest in chat")
  self.whyHit = whyHit

  local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 2, 2)
  close:SetScale(0.72)
  close:SetScript("OnClick", function()
    f:Hide()
    UI:syncHearth()
    ns.Settings.set("hidden", true)
    ns.print("Hidden. Type /tl to show.")
  end)
  tooltip(close, ns.L["HIDE"] or "Hide window")

  local meta = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  meta:SetPoint("TOPLEFT", icon, "BOTTOMLEFT", 0, -6)
  meta:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
  meta:SetJustifyH("LEFT")
  meta:SetTextColor(0.78, 0.72, 0.55)
  self.meta = meta

  local where = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  where:SetPoint("TOPLEFT", meta, "BOTTOMLEFT", 0, -4)
  where:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
  where:SetJustifyH("LEFT")
  where:SetWordWrap(false)
  where:SetTextColor(0.95, 0.95, 0.92)
  self.where = where

  -- 0.9.0: travel legs ("Walk to flight master X > Fly to Y > Turn in Z").
  local travelLine = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  travelLine:SetPoint("TOPLEFT", where, "BOTTOMLEFT", 0, -3)
  travelLine:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
  travelLine:SetJustifyH("LEFT")
  travelLine:SetWordWrap(true)
  travelLine:SetTextColor(0.55, 0.80, 0.95)
  self.travelLine = travelLine

  local body = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  body:SetPoint("TOPLEFT", travelLine, "BOTTOMLEFT", 0, -6)
  body:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
  body:SetJustifyH("LEFT")
  body:SetJustifyV("TOP")
  body:SetTextColor(0.92, 0.90, 0.84)
  body:SetWordWrap(true)
  self.body = body

  local objectives = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  objectives:SetPoint("TOPLEFT", body, "BOTTOMLEFT", 0, -4)
  objectives:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
  objectives:SetJustifyH("LEFT")
  objectives:SetJustifyV("TOP")
  objectives:SetWordWrap(true)
  self.objectives = objectives

  -- 0.15.0 "Targets: Crystal Spine Basilisk" (result.targets).
  local targetLine = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  targetLine:SetPoint("TOPLEFT", objectives, "BOTTOMLEFT", 0, -3)
  targetLine:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
  targetLine:SetJustifyH("LEFT")
  targetLine:SetWordWrap(false)
  targetLine:SetTextColor(0.90, 0.45, 0.40)
  self.targetLine = targetLine

  local nextLine = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  nextLine:SetPoint("TOPLEFT", targetLine, "BOTTOMLEFT", 0, -3)
  nextLine:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
  nextLine:SetJustifyH("LEFT")
  nextLine:SetWordWrap(false)
  nextLine:SetTextColor(0.62, 0.60, 0.55)
  self.nextLine = nextLine

  local pickupLine = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  pickupLine:SetPoint("TOPLEFT", nextLine, "BOTTOMLEFT", 0, -3)
  pickupLine:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
  pickupLine:SetJustifyH("LEFT")
  pickupLine:SetWordWrap(true)
  pickupLine:SetTextColor(0.85, 0.78, 0.45)
  self.pickupLine = pickupLine

  local laterLine = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  laterLine:SetPoint("TOPLEFT", pickupLine, "BOTTOMLEFT", 0, -2)
  laterLine:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
  laterLine:SetJustifyH("LEFT")
  laterLine:SetWordWrap(false)
  laterLine:SetTextColor(0.78, 0.55, 0.32)
  self.laterLine = laterLine

  -- 0.10.1 click a step line to show it on the map (wired here, in code).
  self.objectivesClick = mapClickArea(f, objectives, function() return UI.currentStep end)
  self.nextClick = mapClickArea(f, nextLine, function() return UI.nextStep end)
  self.laterClick = mapClickArea(f, laterLine, function() return UI.laterStep end)

  local awayLine = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  awayLine:SetPoint("TOPLEFT", laterLine, "BOTTOMLEFT", 0, -2)
  awayLine:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
  awayLine:SetJustifyH("LEFT")
  awayLine:SetWordWrap(false)
  awayLine:SetTextColor(0.55, 0.55, 0.52)
  self.awayLine = awayLine

  -- 0.9.0: trainer reminder ("Train: 3 new spells ..." or the generic line).
  local trainLine = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  trainLine:SetPoint("TOPLEFT", awayLine, "BOTTOMLEFT", 0, -2)
  trainLine:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
  trainLine:SetJustifyH("LEFT")
  trainLine:SetWordWrap(true)
  trainLine:SetTextColor(0.70, 0.62, 0.95)
  self.trainLine = trainLine

  -- 0.16.0 Party block (Core/Party.lua): member steps, shared quests,
  -- "They need". Empty, so zero height, when solo or Party sync is off.
  local partyLine = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  partyLine:SetPoint("TOPLEFT", trainLine, "BOTTOMLEFT", 0, -2)
  partyLine:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
  partyLine:SetJustifyH("LEFT")
  partyLine:SetWordWrap(true)
  partyLine:SetTextColor(0.55, 0.80, 0.95)
  self.partyLine = partyLine

  -- 0.11.0 "Skipped (N)": click lists the skips; pick one to unskip it.
  local skippedLine = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  skippedLine:SetPoint("TOPLEFT", partyLine, "BOTTOMLEFT", 0, -2)
  skippedLine:SetJustifyH("LEFT")
  skippedLine:SetWordWrap(false)
  skippedLine:SetTextColor(0.60, 0.60, 0.60)
  self.skippedLine = skippedLine
  local skippedHit = CreateFrame("Button", nil, f)
  skippedHit:SetAllPoints(skippedLine)
  skippedHit:SetScript("OnClick", function()
    UI:toggleSkipList()
  end)
  tooltip(skippedHit, "Skipped", "Click: list skips and unskip one")
  self.skippedHit = skippedHit

  -- 0.12.0 leveling timer footer: "Lv 34: 41m  |  12.3k XP/h  |  next in 52m".
  local timerLine = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  timerLine:SetPoint("TOPLEFT", skippedLine, "BOTTOMLEFT", 0, -2)
  timerLine:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
  timerLine:SetJustifyH("LEFT")
  timerLine:SetWordWrap(false)
  timerLine:SetTextColor(0.55, 0.72, 0.55)
  self.timerLine = timerLine

  -- 0.11.0 Undo: shown for 10 s after a skip (App.UNDO_SECONDS).
  local undo = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  undo:SetSize(46, 18)
  undo:SetPoint("TOPRIGHT", -24, -4)
  undo:SetText("Undo")
  undo:SetScript("OnClick", function()
    ns.App:undo()
  end)
  tooltip(undo, "Undo skip", "/tl undo")
  undo:Hide()
  self.undoBtn = undo

  local barBg = f:CreateTexture(nil, "ARTWORK")
  barBg:SetTexture("Interface\\Buttons\\WHITE8X8")
  barBg:SetVertexColor(0.05, 0.05, 0.05, 0.7)
  barBg:SetHeight(8)
  self.barBg = barBg

  local bar = CreateFrame("StatusBar", nil, f)
  bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  bar:SetStatusBarColor(0.85, 0.70, 0.28)
  bar:SetMinMaxValues(0, 1)
  bar:SetHeight(6)
  self.bar = bar
  tooltip(bar, ns.L["PROGRESS"] or "Route progress")

  local btnY = 10
  local prev = texButton(f, 22, "Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up", "Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Down", ns.L["PREV"] or "Previous step", function()
    ns.App:previous()
  end)
  prev:SetPoint("BOTTOMLEFT", PAD - 2, btnY)
  self.prevBtn = prev

  local nxt = texButton(f, 22, "Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up", "Interface\\Buttons\\UI-SpellbookIcon-NextPage-Down", ns.L["NEXT_STEP"] or "Mark done / next", function()
    ns.App:next()
  end)
  nxt:SetPoint("LEFT", prev, "RIGHT", 2, 0)
  self.nextBtn = nxt

  local skip = texButton(f, 20, "Interface\\Buttons\\UI-GroupLoot-Pass-Up", "Interface\\Buttons\\UI-GroupLoot-Pass-Down", ns.L["SKIP"] or "Skip this quest", function()
    ns.App:skip()
  end)
  skip:SetPoint("LEFT", nxt, "RIGHT", 8, 0)

  local sync = texButton(f, 20, "Interface\\Buttons\\UI-RotationRight-Button-Up", "Interface\\Buttons\\UI-RotationRight-Button-Down", ns.L["SYNC"] or "Resync from quest log", function()
    ns.App:resync("manual")
  end)
  sync:SetPoint("LEFT", skip, "RIGHT", 4, 0)

  local opt = texButton(f, 20, "Interface\\Buttons\\UI-OptionsButton", "Interface\\Buttons\\UI-OptionsButton", ns.L["SETTINGS"] or "Settings", function()
    ns.SettingsUI:toggle()
  end)
  opt:SetPoint("LEFT", sync, "RIGHT", 4, 0)

  local arrowBtn = texButton(f, 20, "Interface\\AddOns\\TrueLevel\\Textures\\Arrow", "Interface\\AddOns\\TrueLevel\\Textures\\Arrow", ns.L["ARROW"] or "Toggle waypoint arrow", function()
    local on = not ns.Settings.get("showArrow")
    ns.Settings.set("showArrow", on)
    ns.print(on and "Arrow on." or "Arrow off.")
  end)
  arrowBtn:SetPoint("LEFT", opt, "RIGHT", 4, 0)
  self.arrowBtn = arrowBtn

  barBg:SetPoint("LEFT", arrowBtn, "RIGHT", 10, 0)
  barBg:SetPoint("RIGHT", f, "RIGHT", -22, 0)
  barBg:SetPoint("BOTTOM", f, "BOTTOM", 0, 14)
  bar:SetPoint("LEFT", barBg, "LEFT", 1, 0)
  bar:SetPoint("RIGHT", barBg, "RIGHT", -1, 0)
  bar:SetPoint("CENTER", barBg, "CENTER")

  local grip = CreateFrame("Button", nil, f)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -1, 1)
  local gt = grip:CreateTexture(nil, "OVERLAY")
  gt:SetAllPoints()
  gt:SetTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function()
    UI:gripDown(f)
  end)
  grip:SetScript("OnMouseUp", function()
    UI:gripUp(f)
  end)
  tooltip(grip, ns.L["RESIZE"] or "Drag to resize")
  self.grip = grip

  self.frame = f
  self.fonts = {
    { fs = title, base = 14 },
    { fs = meta, base = 12 },
    { fs = where, base = 13 },
    { fs = body, base = 13 },
    { fs = objectives, base = 13 },
    { fs = targetLine, base = 11 },
    { fs = nextLine, base = 11 },
    { fs = pickupLine, base = 11 },
    { fs = laterLine, base = 11 },
    { fs = awayLine, base = 11 },
    { fs = timerLine, base = 11 },
  }
  self:createMenu()
  self:applyBackdrop()
  self:applyFonts()
  self:applyLock()
  self:reflow()
  self:applyVisibility()
  self:syncHearth()
end

function UI:applyBackdrop()
  if not self.frame then
    return
  end
  local a = ns.Display.clampBackdropAlpha(ns.Settings.get("backdropAlpha"))
  self.frame:SetBackdropColor(0.06, 0.06, 0.07, a)
  self.frame:SetBackdropBorderColor(0.72, 0.58, 0.28, 0.85)
end

function UI:applyFonts()
  local scale = ns.Display.clampFontScale(ns.Settings.get("fontScale"))
  local list = self.fonts
  if not list then
    return
  end
  for i = 1, #list do
    local item = list[i]
    local fs = item.fs
    if fs and fs.GetFont then
      local font, _, flags = fs:GetFont()
      if font then
        fs:SetFont(font, item.base * scale, flags)
      end
    end
  end
end

function UI:applyLock()
  if self.grip then
    if ns.Settings.get("locked") then
      self.grip:Hide()
    else
      self.grip:Show()
    end
  end
end

function UI:reflow()
  local f = self.frame
  if not f then
    return
  end
  local wrap = ns.Display.contentWidth(f:GetWidth())
  if self.body then
    self.body:SetWidth(wrap)
  end
  if self.objectives then
    self.objectives:SetWidth(wrap)
  end
  if self.targetLine then
    self.targetLine:SetWidth(wrap)
  end
  if self.pickupLine then
    self.pickupLine:SetWidth(wrap)
  end
  if self.laterLine then
    self.laterLine:SetWidth(wrap)
  end
  if self.awayLine then
    self.awayLine:SetWidth(wrap)
  end
  if self.travelLine then
    self.travelLine:SetWidth(wrap)
  end
  if self.trainLine then
    self.trainLine:SetWidth(wrap)
  end
  if self.partyLine then
    self.partyLine:SetWidth(wrap)
  end
  self:fitHeight()
end

function UI:resetLayout()
  if not self.frame then
    return
  end
  local w, h = ns.Progress.getFrameSize()
  self.frame:SetSize(w, h)
  self.frame:ClearAllPoints()
  local s = ns.Settings.get("point") or { "TOPRIGHT", "TOPRIGHT", -280, -20 }
  self.frame:SetPoint(s[1] or "TOPRIGHT", UIParent, s[2] or "TOPRIGHT", s[3] or -280, s[4] or -20)
  self:reflow()
end

function UI:createMenu()
  if self.menu then
    return
  end
  local m = CreateFrame("Frame", "TrueLevelMenu", UIParent, "BackdropTemplate")
  m:SetSize(200, 212)
  m:SetFrameStrata("DIALOG")
  m:SetBackdrop(TOOLTIP_BACKDROP)
  m:SetBackdropColor(0.07, 0.07, 0.08, 0.94)
  m:SetBackdropBorderColor(0.72, 0.58, 0.28, 0.9)
  m:Hide()
  m:EnableMouse(true)
  m:SetClampedToScreen(true)

  local function row(label, y, fn)
    local b = CreateFrame("Button", nil, m)
    b:SetPoint("TOPLEFT", 8, y)
    b:SetPoint("RIGHT", -8, 0)
    b:SetHeight(20)
    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    fs:SetAllPoints()
    fs:SetJustifyH("LEFT")
    fs:SetText(label)
    b:SetScript("OnEnter", function()
      fs:SetTextColor(1, 0.82, 0)
    end)
    b:SetScript("OnLeave", function()
      fs:SetTextColor(1, 1, 1)
    end)
    b:SetScript("OnClick", function()
      m:Hide()
      fn()
    end)
    return b
  end

  row(ns.L["SKIP"] or "Skip this quest", -10, function()
    ns.App:skip()
  end)
  row(ns.L["UNSKIP"] or "Unskip last skip", -30, function()
    ns.App:unskip()
  end)
  row(ns.L["SYNC"] or "Resync from quest log", -50, function()
    ns.App:resync("manual")
  end)
  row(ns.L["SETTINGS"] or "Settings", -70, function()
    ns.SettingsUI:toggle()
  end)
  row(ns.L["LOCK"] or "Lock window", -90, function()
    local locked = not ns.Settings.get("locked")
    ns.Settings.set("locked", locked)
    ns.print(locked and "Window locked." or "Window unlocked.")
  end)
  row(ns.L["ARROW"] or "Toggle waypoint arrow", -110, function()
    local on = not ns.Settings.get("showArrow")
    ns.Settings.set("showArrow", on)
    ns.print(on and "Arrow on." or "Arrow off.")
  end)
  row(ns.L["MINIMAP"] or "Toggle minimap button", -130, function()
    local on = not ns.Settings.get("showMinimap")
    ns.Settings.set("showMinimap", on)
    ns.print(on and "Minimap button on." or "Minimap button off.")
  end)
  row(ns.L["CLEANUP"] or "Log cleanup", -150, function()
    if ns.CleanupUI then
      ns.CleanupUI:toggle()
    end
  end)
  row(ns.L["HIDE"] or "Hide window", -170, function()
    self.frame:Hide()
    self:syncHearth()
    ns.Settings.set("hidden", true)
    ns.print("Hidden. Type /tl to show.")
  end)

  local catcher = CreateFrame("Button", "TrueLevelMenuCatcher", UIParent)
  catcher:SetAllPoints(UIParent)
  catcher:SetFrameStrata("HIGH")
  catcher:Hide()
  catcher:SetScript("OnClick", function()
    m:Hide()
    catcher:Hide()
  end)
  m:SetScript("OnHide", function()
    catcher:Hide()
  end)
  self.menu = m
  self.menuCatcher = catcher
end

-- 0.11.0 Undo button visibility; App calls this again when 10 s pass.
function UI:syncUndo()
  if not self.undoBtn then
    return
  end
  if ns.App and ns.App:undoVisible() then
    self.undoBtn:Show()
  else
    self.undoBtn:Hide()
  end
end

-- 0.11.0 list of skips (Engine.skipList); clicking a row unskips it.
-- 0.12.0 leveling timer footer (Options: "Show leveling timer"). Called on
-- render and on the timer beat; reflows only when the line appears or
-- disappears, unless the caller reflows anyway.
function UI:syncTimer(noReflow)
  local line = self.timerLine
  if not line then
    return
  end
  local text = ""
  if ns.Settings.get("showTimer") and ns.Timer and ns.timerSession then
    local charDB = ns.charDB or TrueLevelCharDB
    if charDB then
      text = ns.Timer.footerLine(ns.timerSession, ns.Timer.db(charDB)) or ""
    end
  end
  local had = (line:GetText() or "") ~= ""
  line:SetText(text)
  if not noReflow and had ~= (text ~= "") then
    self:fitHeight()
  end
end

-- 0.17.5: redraw the reminder lines between re-plans (PLAYER_MONEY moves
-- the "Mount:" line). Only while a step is shown; refits only on change.
function UI:syncReminders()
  local line, result = self.trainLine, ns.lastResult
  if not line or not result or not result.current then
    return
  end
  local text = ns.Display.reminderLines(result) or ""
  if text ~= (line:GetText() or "") then
    line:SetText(text)
    self:fitHeight()
  end
end

function UI:toggleSkipList()
  local m = self.skipMenu
  if m and m:IsShown() then
    m:Hide()
    return
  end
  if not m then
    m = CreateFrame("Frame", "TrueLevelSkipList", UIParent, "BackdropTemplate")
    m:SetFrameStrata("DIALOG")
    m:SetBackdrop(TOOLTIP_BACKDROP)
    m:SetBackdropColor(0.07, 0.07, 0.08, 0.94)
    m:SetBackdropBorderColor(0.72, 0.58, 0.28, 0.9)
    m:EnableMouse(true)
    m:SetClampedToScreen(true)
    m.rows = {}
    self.skipMenu = m
  end
  local list = ns.App:skipList()
  local shown = math.min(#list, 20)
  for i = 1, math.max(shown, #m.rows) do
    local b = m.rows[i]
    if i <= shown then
      if not b then
        b = CreateFrame("Button", nil, m)
        b:SetPoint("TOPLEFT", 8, -8 - (i - 1) * 18)
        b:SetPoint("RIGHT", -8, 0)
        b:SetHeight(18)
        b.fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        b.fs:SetAllPoints()
        b.fs:SetJustifyH("LEFT")
        b:SetScript("OnEnter", function()
          b.fs:SetTextColor(1, 0.82, 0)
        end)
        b:SetScript("OnLeave", function()
          b.fs:SetTextColor(1, 1, 1)
        end)
        m.rows[i] = b
      end
      local entry = list[i]
      b.fs:SetText("Unskip: " .. tostring(entry.title))
      b:SetScript("OnClick", function()
        m:Hide()
        ns.App:unskipEntry(entry)
      end)
      b:Show()
    elseif b then
      b:Hide()
    end
  end
  if shown == 0 then
    return
  end
  m:SetSize(260, 16 + shown * 18)
  m:ClearAllPoints()
  m:SetPoint("TOPLEFT", self.frame, "BOTTOMLEFT", 0, -2)
  m:Show()
end

function UI:toggleMenu()
  if not self.menu then
    self:createMenu()
  end
  if self.menu:IsShown() then
    self.menu:Hide()
    return
  end
  self.menu:ClearAllPoints()
  self.menu:SetPoint("TOPLEFT", self.frame, "BOTTOMLEFT", 0, -2)
  self.menu:Show()
  self.menuCatcher:Show()
end

-- The hearth button is a secure frame NOT parented to the window, so every
-- window hide/show/move/scale path calls this (queued in combat).
function UI:syncHearth()
  if ns.HearthButton and ns.HearthButton.sync then
    ns.HearthButton:sync()
  end
  -- 0.15.0: the Target button is a secure frame placed the same way.
  if ns.TargetButton and ns.TargetButton.sync then
    ns.TargetButton:sync()
  end
end

function UI:toggle()
  if not self.frame then
    return
  end
  if not ns.Settings.get("hidden") then
    ns.Settings.set("hidden", true)
    self:applyVisibility()
    self:syncHearth()
  else
    ns.Settings.set("hidden", false)
    self:applyVisibility()
    self:syncHearth()
    ns.App:resolve("show")
  end
end

function UI:setScale(scale)
  local f = self.frame
  if not f then
    return
  end
  -- The window is anchored TOPLEFT with absolute offsets in its own scale,
  -- so SetScale alone moves it. Keep the on-screen top-left fixed.
  local old = (f.GetScale and f:GetScale()) or 1
  local left, top = f:GetLeft(), f:GetTop()
  f:SetScale(scale)
  if left and top and scale > 0 then
    local x, y = left * old / scale, top * old / scale
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x, y)
    ns.Settings.set("point", { "TOPLEFT", "BOTTOMLEFT", x, y })
  end
  self:syncHearth()
end

-- 0.17.6: the one rule for whether the window is shown, like
-- Arrow:applyVisibility. Hidden when the "hidden" setting is on, or in
-- combat with "hide in combat" on. Combat is the PLAYER_REGEN flag
-- (onCombat) or the client's own answer.
function UI:shouldShow()
  if ns.Settings.get("hidden") then
    return false
  end
  local fighting = self.fighting == true or ns.Compat.inCombat()
  if ns.Settings.get("hideInCombat") and fighting then
    return false
  end
  return true
end

function UI:applyVisibility()
  if not self.frame then
    return
  end
  if self:shouldShow() then
    self.frame:Show()
  else
    self.frame:Hide()
  end
end

function UI:onCombat(inCombat)
  self.fighting = inCombat and true or false
  if not self.frame then
    return
  end
  self:applyVisibility()
  self:syncHearth()
end

local function stringHeight(fs)
  if not fs then
    return 0
  end
  local t = fs:GetText()
  if not t or t == "" then
    return 0
  end
  return fs:GetStringHeight() or 12
end

function UI:fitHeight()
  local f = self.frame
  if not f then
    return
  end
  local h = 14 + 16 + 6
  h = h + stringHeight(self.meta) + 4
  h = h + stringHeight(self.where) + 6
  h = h + stringHeight(self.travelLine) + 3
  h = h + stringHeight(self.body) + 4
  h = h + stringHeight(self.objectives) + 3
  h = h + stringHeight(self.targetLine) + 3
  h = h + stringHeight(self.nextLine) + 4
  h = h + stringHeight(self.pickupLine) + 2
  h = h + stringHeight(self.laterLine) + 2
  h = h + stringHeight(self.awayLine) + 2
  h = h + stringHeight(self.trainLine) + 2
  h = h + stringHeight(self.partyLine) + 2
  h = h + stringHeight(self.skippedLine) + 2
  h = h + stringHeight(self.timerLine) + 6
  h = h + 24 + 10
  local _, savedH = ns.Progress.getFrameSize()
  if savedH and savedH > h then
    h = savedH
  end
  local _, minH, _, maxH = ns.Display.frameSizeBounds()
  if h < minH then
    h = minH
  end
  if h > maxH then
    h = maxH
  end
  if not self._sizing then
    f:SetHeight(h)
  end
end

function UI:clearTravelLines()
  if self.travelLine then
    self.travelLine:SetText("")
  end
  if self.skippedLine then
    self.skippedLine:SetText("")
  end
  if self.trainLine then
    self.trainLine:SetText("")
  end
  if self.partyLine then
    self.partyLine:SetText("")
  end
end

function UI:showEmpty(msg)
  if not self.frame then
    return
  end
  self.currentStep = nil
  self.icon:SetTexture(ns.Display.kindIcon("goto"))
  self.title:SetText("TrueLevel")
  self.meta:SetText("")
  self.where:SetText("")
  self.body:SetText(msg or ns.L["NO_GUIDE"] or "No guide loaded.")
  self.objectives:SetText("")
  if self.targetLine then
    self.targetLine:SetText("")
  end
  self.nextLine:SetText("")
  if self.pickupLine then
    self.pickupLine:SetText("")
  end
  if self.laterLine then
    self.laterLine:SetText("")
  end
  if self.awayLine then
    self.awayLine:SetText("")
  end
  self:clearTravelLines()
  self.bar:SetValue(0)
  if self.whyHit then
    tooltip(self.whyHit, "TrueLevel", nil)
  end
  self:reflow()
end

function UI:render(guide, result, world)
  if not self.frame then
    return
  end
  if result.done or not result.current then
    self.currentStep = nil
    self.icon:SetTexture(ns.Display.kindIcon("turnin"))
    self.title:SetText(guide.title)
    self.meta:SetText("")
    self.where:SetText("")
    self.body:SetText(ns.L["GUIDE_DONE"] or "This guide is complete.")
    self.objectives:SetText("")
    if self.targetLine then
      self.targetLine:SetText("")
    end
    self.nextLine:SetText("")
    if self.pickupLine then
      self.pickupLine:SetText("")
    end
    if self.laterLine then
      self.laterLine:SetText("")
    end
    if self.awayLine then
      self.awayLine:SetText("")
    end
    self:clearTravelLines()
    self.bar:SetValue(1)
    if self.whyHit then
      tooltip(self.whyHit, guide.title, nil)
    end
    self:reflow()
    return
  end

  local step = result.current
  self.currentStep = step
  self.icon:SetTexture(ns.Display.kindIcon(step.kind))
  self.title:SetText(ns.Util.stepTitle(step))

  local metaBits = { ns.Display.kindLabel(step) }
  if step.optional then
    metaBits[#metaBits + 1] = ns.L["OPTIONAL"] or "Optional"
  end
  if step.where and step.where.npc then
    metaBits[#metaBits + 1] = step.where.npc
  end
  self.meta:SetText(table.concat(metaBits, "  ·  "))

  self.where:SetText(ns.Display.whereHint(step, world))

  local body = step.text or ""
  local note = ns.Display.stepNote(step)
  if note then
    body = body .. "  " .. colorize("9a9488", note)
  end
  self.body:SetText(body)

  local objs = ns.Display.objectiveLines(step, world)
  if #objs > 0 then
    local bits = {}
    for i = 1, #objs do
      local o = objs[i]
      if o.finished then
        bits[#bits + 1] = colorize("888888", o.text)
      else
        bits[#bits + 1] = colorize("ffffff", o.text)
      end
    end
    self.objectives:SetText(table.concat(bits, "\n"))
  else
    self.objectives:SetText("")
  end

  if self.targetLine then
    self.targetLine:SetText(ns.Targeting and ns.Targeting.line(result.targets) or "")
  end

  self.nextStep = result.next
  self.laterStep = result.later and result.later[1] or nil
  if ns.Settings.get("showNext") and result.next then
    self.nextLine:SetText(ns.Display.nextHint(result.next))
  else
    self.nextLine:SetText("")
  end

  if self.pickupLine then
    self.pickupLine:SetText(ns.Display.pickupHint(result.pickups, 3) or "")
  end
  if self.laterLine then
    self.laterLine:SetText(ns.Display.laterHint(result.later) or "")
  end
  if self.awayLine then
    self.awayLine:SetText(ns.Display.awayHint(result.away) or "")
  end
  if self.travelLine then
    self.travelLine:SetText(ns.Display.travelLine(result) or "")
  end
  if self.trainLine then
    self.trainLine:SetText(ns.Display.reminderLines(result) or "")
  end
  if self.partyLine then
    self.partyLine:SetText(ns.Display.partyBlock(result) or "")
  end
  if self.skippedLine then
    local progress = ns.Progress.forGuide(guide.id)
    self.skippedLine:SetText(ns.Display.skippedLine(progress, guide) or "")
  end
  self:syncUndo()
  self:syncTimer(true)

  local frac = ns.Display.progressFraction(result.doneCount, result.totalCount)
  self.bar:SetValue(frac)
  tooltip(self.bar, ns.L["PROGRESS"] or "Route progress", string.format("%d / %d", result.doneCount or 0, result.totalCount or 0))
  if self.whyHit then
    local lines = ns.Display.tooltipLines and ns.Display.tooltipLines(result, world) or nil
    if (not lines or #lines == 0) then
      local why = ns.Display.whyPickLine(result)
      lines = (why ~= "" and { why }) or { ns.L["WHY_PICK"] or "Why this step" }
    end
    tooltip(self.whyHit, ns.Util.stepTitle(step), lines)
  end

  self:reflow()
end
