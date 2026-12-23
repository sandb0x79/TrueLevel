local ns = TrueLevel
local UI = {}
ns.UI = UI

local PAD = 12
local INFO_TOGGLE_W = 20 -- the Info footer's [+] / [-] (0.17.11)
UI.INFO_TOGGLE_W = INFO_TOGGLE_W

local TOOLTIP_BACKDROP = {
  bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
  edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  tile = true,
  tileSize = 16,
  edgeSize = 16,
  insets = { left = 4, right = 4, top = 4, bottom = 4 },
}


local function showTooltip(owner, text, detail)
  if not GameTooltip then
    return
  end
  GameTooltip:SetOwner(owner, "ANCHOR_TOP")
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
end

local function hideTooltip()
  if GameTooltip then
    GameTooltip:Hide()
  end
end

-- 0.17.9: a row's overlay can change or hide while the cursor sits on it
-- (no OnLeave then), so drop the tooltip if that overlay owns it.
local function dropTooltipFor(hit)
  if not GameTooltip or not hit then
    return
  end
  local owned
  if GameTooltip.IsOwned then
    owned = GameTooltip:IsOwned(hit)
  elseif GameTooltip.GetOwner then
    owned = GameTooltip:GetOwner() == hit
  end
  if owned then
    GameTooltip:Hide()
  end
end

local function tooltip(frame, text, detail)
  frame:SetScript("OnEnter", function(self)
    showTooltip(self, text, detail)
  end)
  frame:SetScript("OnLeave", hideTooltip)
end

-- 0.17.9 what a click on a window row does, by row key. "map": show the
-- row's step on the map (0.10.1). "skips": list skips to unskip (0.11.0).
local ROW_CLICK = {
  objectives = "map",
  next = "map",
  later = "map",
  skipped = "skips",
  infoSummary = "info", -- 0.17.11: expands the Info footer
}
UI.ROW_CLICK = ROW_CLICK

local function rowTip(click, detail, title)
  if click == "skips" then
    return "Skipped", "Click: list skips and unskip one"
  end
  if click == "info" then
    -- The collapsed footer: every Info line in full, then the hint.
    local lines = {}
    for i = 1, #(detail or {}) do
      lines[i] = detail[i]
    end
    lines[#lines + 1] = "Click: show details"
    return "Details", lines
  end
  local mapHint = ns.L["SHOW_ON_MAP"] or "Click: show on map"
  local linkHint = "Shift-click: link the quest in chat"
  if detail then
    -- 0.17.12 (slice S3): a list row's full list, then its click hints.
    local lines = {}
    for i = 1, #detail do
      lines[i] = detail[i]
    end
    if click == "map" then
      lines[#lines + 1] = mapHint
      lines[#lines + 1] = linkHint
    end
    return title or "Details", lines
  end
  return mapHint, linkHint
end
UI.rowTip = rowTip

-- An invisible button over one pooled row (0.10.1 map click, moved onto
-- the row pool in 0.17.9). w.click and w.step are set on every render, so
-- one button serves whatever row the slot shows; it is hidden when the
-- row is not clickable.
local function rowHitArea(parent, w)
  local b = CreateFrame("Button", nil, parent)
  b:SetAllPoints(w.text)
  if b.RegisterForClicks then
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  end
  -- The overlay sits on top of the window, so it must pass drag and
  -- right-click through: drag moves the window, right-click opens the menu.
  if b.RegisterForDrag then
    b:RegisterForDrag("LeftButton")
  end
  b:SetScript("OnClick", function(_, button)
    UI:rowClick(w, button)
  end)
  b:SetScript("OnDragStart", function()
    UI:overlayDragStart(parent)
  end)
  b:SetScript("OnDragStop", function()
    UI:overlayDragStop(parent)
  end)
  b:SetScript("OnEnter", function(self)
    showTooltip(self, rowTip(w.click, w.detail, w.tipTitle))
  end)
  b:SetScript("OnLeave", hideTooltip)
  b:Hide()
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

-- A click on a pooled row: the skip list for Skipped, the Info footer
-- for its summary, else the map.
function UI:rowClick(w, button)
  if w.click == "skips" and button ~= "RightButton" then
    UI:toggleSkipList()
    return "skips"
  end
  if w.click == "info" and button ~= "RightButton" then
    UI:toggleInfo()
    return "info"
  end
  return UI:overlayClick(button, function()
    return w.step
  end)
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
  f:SetScript("OnUpdate", function(_, dt)
    UI:onUpdate(dt)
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

  -- 0.17.9 (slice S1 of docs/plans/2026-12-08-guide-window-design.md):
  -- every row under the title comes from a pool of FontStrings, created on
  -- demand and reused (UI:acquireRow), laid out by UI:layoutRows. Thin
  -- divider textures separate the Now, Soon and Info tiers.
  self.rowPool = {}
  self.dividers = {}
  self.rows = {}

  -- Shown under the last row when rows do not fit above the button row.
  local moreLine = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  moreLine:SetJustifyH("LEFT")
  moreLine:SetWordWrap(false)
  moreLine:SetTextColor(0.60, 0.60, 0.58)
  self.moreLine = moreLine

  -- 0.17.11 (slice S2): [+] / [-] at the right of the first Info row
  -- collapses or expands the Info footer (setting infoCollapsed).
  local infoToggle = CreateFrame("Button", nil, f)
  infoToggle:SetSize(INFO_TOGGLE_W, 14)
  if infoToggle.SetNormalFontObject then
    infoToggle:SetNormalFontObject("GameFontHighlightSmall")
  end
  infoToggle:SetScript("OnClick", function()
    UI:toggleInfo()
  end)
  infoToggle:SetScript("OnEnter", function(b)
    local collapsed = ns.Settings.get("infoCollapsed")
    showTooltip(b, collapsed and "Show details" or "Hide details")
  end)
  infoToggle:SetScript("OnLeave", hideTooltip)
  infoToggle:Hide()
  self.infoToggle = infoToggle

  -- 0.12.0 leveling timer footer: "Lv 34: 41m  |  12.3k XP/h  |  next in 52m".
  local timerLine = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  timerLine:SetJustifyH("LEFT")
  timerLine:SetWordWrap(false)
  -- 0.17.27: dim grey, from Display.ROW_TIERS.timer.
  local timerRGB = ns.Display.rowRGB("timer") or { 0.55, 0.55, 0.52 }
  timerLine:SetTextColor(timerRGB[1], timerRGB[2], timerRGB[3])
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
  -- The fixed FontStrings. Pooled rows take their size from ROW_STYLE
  -- and the Font scale setting on every layout.
  self.fonts = {
    { fs = title, base = 14 },
    { fs = timerLine, base = 11 },
    { fs = moreLine, base = 10 },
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
  -- 0.17.11: the collapsed summary is fitted to a pixel width at build
  -- time, so a resize or font scale change rebuilds it (once, no loop).
  if
    not self._rendering
    and self.lastRender
    and ns.Settings.get("infoCollapsed")
    and (
      self._infoBuiltWidth ~= f:GetWidth()
      or self._infoBuiltScale ~= ns.Display.clampFontScale(ns.Settings.get("fontScale"))
    )
  then
    self:rerender()
    return
  end
  self:layoutRows()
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
  m:SetSize(240, 212) -- wide enough for "Skip zone: ..."; height set from the row count below
  m:SetFrameStrata("DIALOG")
  m:SetBackdrop(TOOLTIP_BACKDROP)
  m:SetBackdropColor(0.07, 0.07, 0.08, 0.94)
  m:SetBackdropBorderColor(0.72, 0.58, 0.28, 0.9)
  m:Hide()
  m:EnableMouse(true)
  m:SetClampedToScreen(true)

  -- Rows stack from a running y cursor (0.17.14).
  local y = -10
  local function row(label, fn)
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
    y = y - 20
    return b, fs
  end

  row(ns.L["SKIP"] or "Skip this quest", function()
    ns.App:skip()
  end)
  -- toggleMenu writes the zone into this row when the menu opens; the click
  -- skips that zone even if the step changed meanwhile.
  local _, zoneLabel = row("Skip zone", function()
    ns.App:skipZone(self.menuZone)
  end)
  self.menuZoneLabel = zoneLabel
  row(ns.L["UNSKIP"] or "Unskip last skip", function()
    ns.App:unskip()
  end)
  row(ns.L["SYNC"] or "Resync from quest log", function()
    ns.App:resync("manual")
  end)
  row(ns.L["SETTINGS"] or "Settings", function()
    ns.SettingsUI:toggle()
  end)
  row(ns.L["LOCK"] or "Lock window", function()
    local locked = not ns.Settings.get("locked")
    ns.Settings.set("locked", locked)
    ns.print(locked and "Window locked." or "Window unlocked.")
  end)
  row(ns.L["ARROW"] or "Toggle waypoint arrow", function()
    local on = not ns.Settings.get("showArrow")
    ns.Settings.set("showArrow", on)
    ns.print(on and "Arrow on." or "Arrow off.")
  end)
  row(ns.L["MINIMAP"] or "Toggle minimap button", function()
    local on = not ns.Settings.get("showMinimap")
    ns.Settings.set("showMinimap", on)
    ns.print(on and "Minimap button on." or "Minimap button off.")
  end)
  row(ns.L["CLEANUP"] or "Log cleanup", function()
    if ns.CleanupUI then
      ns.CleanupUI:toggle()
    end
  end)
  -- 0.17.14: the Settings General page's Tools the menu has no row for
  -- yet (Why this step, Skipped quests, Help); same rows, same functions.
  local tools = ns.SettingsUI and ns.SettingsUI.TOOLS or {}
  for i = 1, #tools do
    local tool = tools[i]
    if tool.inMenu then
      row(tool.label, tool.run)
    end
  end
  row(ns.L["HIDE"] or "Hide window", function()
    self.frame:Hide()
    self:syncHearth()
    ns.Settings.set("hidden", true)
    ns.print("Hidden. Type /tl to show.")
  end)
  m:SetHeight(-y + 22)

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
-- the "Mount:" line). Only while a step is shown; re-renders only when the
-- reminder text changed since the last render (0.17.9: rows are pooled, so
-- a re-render is the one way to redraw them).
function UI:syncReminders()
  local last, result = self.lastRender, ns.lastResult
  if not last or not result or not result.current then
    return
  end
  local text = ns.Display.reminderLines(result) or ""
  if text ~= last.reminders then
    self:render(last.guide, result, last.world)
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
  self.menuZone = ns.App:zoneToSkip()
  self.menuZoneLabel:SetText(self.menuZone
    and string.format(ns.L["SKIP_ZONE"] or "Skip zone: %s", ns.Planner.zoneName(self.menuZone)) or "Skip zone")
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

-- 0.17.9 tiered render (slice S1). Sizes are at Font scale 1. Info rows
-- are 10pt; Now and Soon rows may set their own size and colour in
-- ROW_STYLE; an urgent row lifted into Soon is orange. 0.17.27: an Info
-- row takes its colour from Display.ROW_TIERS (`color`) and, expanded,
-- starts with a small square bullet in that colour (a texture, so no
-- font glyph is needed); the tier grey is only the fallback.
local TIER_STYLE = {
  now = { size = 13, gap = 4, color = { 0.92, 0.90, 0.84 } },
  soon = { size = 11, gap = 3, color = { 0.92, 0.90, 0.84 } },
  info = { size = 10, gap = 2, color = { 0.60, 0.60, 0.58 } },
}
local ROW_STYLE = {
  meta = { size = 12, color = { 0.78, 0.72, 0.55 } },
  where = { color = { 0.95, 0.95, 0.92 }, noWrap = true },
  travel = { size = 11, color = { 0.55, 0.80, 0.95 } },
  objectives = { color = { 1, 1, 1 } },
  targets = { color = { 0.90, 0.45, 0.40 }, noWrap = true },
  next = { noWrap = true },
  pickups = { color = { 0.85, 0.78, 0.45 } },
}
local URGENT_COLOR = { 1.0, 0.60, 0.30 }
local LABEL_COLOR = { 0.55, 0.55, 0.52 }
UI.TIER_STYLE = TIER_STYLE

-- Window geometry, in pixels from the frame's top edge.
local HEADER_TOP = 33 -- icon at 11, 16 tall, then 6
local LABEL_W = 52 -- the Soon label column, text starts after it
local BULLET_W, BULLET_SIZE = 10, 4 -- 0.17.27: Info bullet column and square
local DIVIDER_ABOVE, DIVIDER_BELOW = 4, 5
local MORE_H = 14 -- the "+N more" line when rows do not fit
local BOTTOM = 40 -- button row and progress bar
UI.BOTTOM = BOTTOM

local function setSize(fs, base, scale)
  if fs.GetFont then
    local font, _, flags = fs:GetFont()
    if font then
      fs:SetFont(font, base * scale, flags)
    end
  end
end

-- 0.17.27: an expanded Info row starts with a bullet; the collapsed
-- summary line does not (its words carry the colours).
local function hasBullet(row)
  return row.tier == "info" and row.key ~= "infoSummary"
end
UI.hasBullet = hasBullet

-- Pool slot i: a label FontString, a text FontString, a bullet texture
-- (Info rows) and a click overlay, created the first time a render needs
-- i rows and reused after that.
function UI:acquireRow(i)
  local w = self.rowPool[i]
  if w then
    return w
  end
  local f = self.frame
  w = {}
  w.label = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  w.label:SetJustifyH("LEFT")
  w.label:SetWordWrap(false)
  w.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  w.text:SetJustifyH("LEFT")
  w.text:SetJustifyV("TOP")
  w.bullet = f:CreateTexture(nil, "OVERLAY")
  w.bullet:SetTexture("Interface\\Buttons\\WHITE8X8")
  w.bullet:Hide()
  w.hit = rowHitArea(f, w)
  self.rowPool[i] = w
  return w
end

function UI:acquireDivider(i)
  local d = self.dividers[i]
  if not d then
    d = self.frame:CreateTexture(nil, "ARTWORK")
    d:SetTexture("Interface\\Buttons\\WHITE8X8")
    d:SetVertexColor(0.72, 0.58, 0.28, 0.35)
    self.dividers[i] = d
  end
  return d
end

-- Font, colour and wrap for one row in its slot.
function UI:styleRow(w, row, scale)
  local tier = TIER_STYLE[row.tier] or TIER_STYLE.info
  local own = row.tier ~= "info" and ROW_STYLE[row.key] or nil
  local info = row.tier == "info" and ns.Display.rowRGB(row.key) or nil
  local color = (row.urgent and URGENT_COLOR) or (own and own.color) or info or tier.color
  setSize(w.text, (own and own.size) or tier.size, scale)
  w.text:SetTextColor(color[1], color[2], color[3])
  w.bullet:SetVertexColor(color[1], color[2], color[3])
  w.bullet:SetSize(BULLET_SIZE * scale, BULLET_SIZE * scale)
  -- A summary line is already cut to fit (Display.infoSummary).
  w.text:SetWordWrap(not ((own and own.noWrap) or row.key == "infoSummary"))
  setSize(w.label, tier.size, scale)
  w.label:SetTextColor(LABEL_COLOR[1], LABEL_COLOR[2], LABEL_COLOR[3])
end

-- Puts the model rows into pool slots (tier order) and the title into the
-- header; layoutRows positions them. Extra slots are cleared and hidden.
function UI:fillRows(rows)
  local titleText, body = "", {}
  for i = 1, #rows do
    if rows[i].key == "title" then
      titleText = rows[i].text
    else
      body[#body + 1] = rows[i]
    end
  end
  if self.title then
    self.title:SetText(titleText)
  end
  self.rows = ns.Display.tierOrder(body)
  for i = 1, #self.rows do
    local w, row = self:acquireRow(i), self.rows[i]
    local click = ROW_CLICK[row.key]
    local detailKey = row.detail and table.concat(row.detail, "\n") or nil
    if w.click ~= click or w.detailKey ~= detailKey then
      dropTooltipFor(w.hit)
    end
    w.click = click
    w.step = row.step
    w.detail, w.detailKey = row.detail, detailKey
    w.tipTitle = ns.Display.rowTipTitle(row)
    w.label:SetText(row.label or "")
    w.text:SetText(row.text)
  end
  for i = #self.rows + 1, #self.rowPool do
    local w = self.rowPool[i]
    if w.click or w.detail then
      dropTooltipFor(w.hit)
    end
    w.click, w.step = nil, nil
    w.detail, w.detailKey, w.tipTitle = nil, nil, nil
    w.label:SetText("")
    w.text:SetText("")
  end
end

--[[
  Lays the pooled rows out top to bottom, a divider where the tier
  changes, then the timer footer, and sets the frame height from them.
  Rows that would reach the button row at the frame's maximum height are
  hidden and counted on a grey "+N more" line, so nothing spills over the
  buttons. UI.shownRows and UI.shownDividers record the result.
]]
function UI:layoutRows()
  local f = self.frame
  if not f then
    return
  end
  local rows = self.rows or {}
  local scale = ns.Display.clampFontScale(ns.Settings.get("fontScale"))
  local wrap = ns.Display.contentWidth(f:GetWidth())
  local labelW = LABEL_W * scale -- the label column grows with the font
  local _, minH, _, maxH = ns.Display.frameSizeBounds()
  -- Where a row's text starts: after the Soon label column, or after the
  -- Info bullet, so wrapped lines indent under the text, not the bullet.
  local function textXOf(row)
    if row.label then
      return labelW
    end
    return hasBullet(row) and BULLET_W * scale or 0
  end
  -- The bullet sits on the middle of the first 10pt line.
  local bulletY = math.floor((TIER_STYLE.info.size - BULLET_SIZE) * scale / 2 + 0.5) + 1

  -- Measure every row and where it would sit with nothing hidden.
  local tops, bottoms, divs = {}, {}, {}
  local y = HEADER_TOP
  for i = 1, #rows do
    local row, w = rows[i], self.rowPool[i]
    self:styleRow(w, row, scale)
    local textX = textXOf(row)
    -- Info rows leave room on the right for the [+] / [-] toggle.
    local toggleW = row.tier == "info" and INFO_TOGGLE_W or 0
    w.text:SetWidth(wrap - textX - toggleW)
    w.label:SetWidth(labelW - 4)
    local h = math.max(stringHeight(w.text), stringHeight(w.label))
    if i > 1 then
      local prev = rows[i - 1]
      if prev.tier ~= row.tier then
        divs[i] = y + DIVIDER_ABOVE
        y = divs[i] + 1 + DIVIDER_BELOW
      else
        y = y + (TIER_STYLE[prev.tier] or TIER_STYLE.info).gap
      end
    end
    tops[i], bottoms[i] = y, y + h
    y = y + h
  end

  -- How many rows fit above the timer footer and the button row.
  local timerH = stringHeight(self.timerLine)
  local footer = timerH > 0 and (timerH + 4) or 0
  local limit = maxH - BOTTOM - footer
  local shown = #rows
  if shown > 0 and bottoms[shown] > limit then
    shown = 0
    for i = 1, #rows do
      if bottoms[i] + MORE_H <= limit then
        shown = i
      end
    end
  end

  -- Place the shown rows and their dividers; hide the rest of the pool.
  local nDiv = 0
  for i = 1, #self.rowPool do
    local w = self.rowPool[i]
    if i <= shown then
      local row = rows[i]
      local textX = textXOf(row)
      w.text:ClearAllPoints()
      w.text:SetPoint("TOPLEFT", f, "TOPLEFT", PAD + textX, -tops[i])
      w.text:Show()
      if hasBullet(row) then
        w.bullet:ClearAllPoints()
        w.bullet:SetPoint("TOPLEFT", f, "TOPLEFT", PAD + 1, -(tops[i] + bulletY))
        w.bullet:Show()
      else
        w.bullet:Hide()
      end
      if row.label then
        w.label:ClearAllPoints()
        w.label:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -tops[i])
        w.label:Show()
      else
        w.label:Hide()
      end
      if w.click or w.detail then
        w.hit:Show()
      else
        dropTooltipFor(w.hit)
        w.hit:Hide()
      end
      if divs[i] then
        nDiv = nDiv + 1
        local d = self:acquireDivider(nDiv)
        d:ClearAllPoints()
        d:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -divs[i])
        d:SetSize(wrap, 1)
        d:Show()
      end
    else
      w.text:Hide()
      w.label:Hide()
      w.bullet:Hide()
      dropTooltipFor(w.hit)
      w.hit:Hide()
    end
  end
  for i = nDiv + 1, #self.dividers do
    self.dividers[i]:Hide()
  end
  self.shownRows, self.shownDividers = shown, nDiv
  self:placeInfoToggle(rows, tops, shown, wrap)

  local bottom = shown > 0 and bottoms[shown] or HEADER_TOP
  local more = self.moreLine
  if more then
    if shown < #rows then
      more:SetText("+" .. (#rows - shown) .. " more")
      more:ClearAllPoints()
      more:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -(bottom + 2))
      more:SetWidth(wrap)
      bottom = bottom + MORE_H
    else
      more:SetText("")
    end
  end
  if self.timerLine then
    self.timerLine:ClearAllPoints()
    self.timerLine:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -(bottom + 4))
    self.timerLine:SetWidth(wrap)
    bottom = bottom + footer
  end

  local h = bottom + 6 + BOTTOM
  local _, savedH = ns.Progress.getFrameSize()
  if savedH and savedH > h then
    h = savedH
  end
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

-- 0.17.11: the [+] / [-] sits at the right of the first shown Info row;
-- when the height cap hides every Info row but one exists, it sits on the
-- last shown row instead (the "+N more" line stays below it); with no Info
-- row at all there is nothing to fold, so it hides.
function UI:placeInfoToggle(rows, tops, shown, wrap)
  local b = self.infoToggle
  if not b then
    return
  end
  local at
  for i = 1, shown do
    if rows[i].tier == "info" then
      at = i
      break
    end
  end
  if not at and shown > 0 then
    for i = shown + 1, #rows do
      if rows[i].tier == "info" then
        at = shown
        break
      end
    end
  end
  if at then
    b:SetText(ns.Settings.get("infoCollapsed") and "[+]" or "[-]")
    b:ClearAllPoints()
    b:SetPoint("TOPRIGHT", self.frame, "TOPLEFT", PAD + wrap, -tops[at] + 2)
    b:Show()
    return
  end
  dropTooltipFor(b)
  b:Hide()
end

-- Flips the Info footer setting and re-lays out the window. In game
-- Settings.set already re-renders (UI/Settings.lua apply); the check
-- below re-renders only if the window still shows the old state.
function UI:toggleInfo()
  local collapsed = not ns.Settings.get("infoCollapsed")
  dropTooltipFor(self.infoToggle)
  ns.Settings.set("infoCollapsed", collapsed)
  if self.renderedCollapsed ~= collapsed then
    self:rerender()
  end
  return collapsed
end

-- Rebuilds the rows from the last render's result (a display setting
-- changed); with nothing rendered yet, just lays out again.
function UI:rerender()
  local last = self.lastRender
  if last and last.result then
    self:render(last.guide, last.result, last.world)
  else
    self:layoutRows()
  end
end

-- Kept for callers that refit after one line changes (syncTimer).
function UI:fitHeight()
  self:layoutRows()
end

-- 0.17.9 the player's position now, read exactly as Arrow:tick reads it
-- (on the step's own map when possible), as { mapID, x, y } in percent.
function UI.livePosition(step)
  local targetMap = step and step.where and step.where.mapID
  local mapID, x, y = ns.Compat.playerXYForStep(targetMap)
  if not x or not y then
    return nil
  end
  x, y = ns.Util.toPercent(x, y)
  return { mapID = mapID, x = x, y = y }
end

-- The Where row's yards follow the player between re-plans, on the same
-- beat as the arrow would notice (the window's OnUpdate, while shown).
UI.WHERE_REFRESH = 0.25 -- seconds

function UI:onUpdate(dt)
  self._whereClock = (self._whereClock or 0) + (dt or 0)
  if self._whereClock < UI.WHERE_REFRESH then
    return
  end
  self._whereClock = 0
  self:syncWhere()
end

-- Redraws the Where row from the live position. The row does not wrap,
-- so its height never changes and no relayout is needed.
function UI:syncWhere()
  local step, last, rows = self.currentStep, self.lastRender, self.rows
  if not step or not last or not rows then
    return nil
  end
  for i = 1, #rows do
    if rows[i].key == "where" then
      local live = UI.livePosition(step)
      -- 0.17.52: the same nearest-spot re-aim the arrow runs, so the row's
      -- coords and yards follow you even with the arrow hidden.
      if live and ns.QuestDB and ns.QuestDB.aimNearestSpot then
        ns.QuestDB.aimNearestSpot(step, live)
      end
      -- 0.17.56: the re-aim (here or on the arrow's tick) renamed the
      -- target, e.g. an item start's dropper; the header and text name it
      -- too, so rebuild the rows rather than leave them naming the old one.
      if step.where and step.where.npc ~= self._renderedNpc and last.result and last.guide then
        self:rerender()
        return nil
      end
      local key = live and (tostring(live.mapID) .. ":" .. tostring(live.x) .. ":" .. tostring(live.y)) or "none"
      if key == self._whereKey then
        return rows[i].text
      end
      self._whereKey = key
      local text = ns.Display.whereHint(step, last.world, live, true)
      if text ~= "" and text ~= rows[i].text then
        rows[i].text = text
        self.rowPool[i].text:SetText(text)
      end
      return rows[i].text
    end
  end
  return nil
end

function UI:showEmpty(msg)
  if not self.frame then
    return
  end
  self.currentStep = nil
  self.lastRender = nil
  self.icon:SetTexture(ns.Display.kindIcon("goto"))
  self:fillRows({
    { key = "title", tier = "now", text = "TrueLevel" },
    { key = "body", tier = "now", text = msg or ns.L["NO_GUIDE"] or "No guide loaded." },
  })
  self.bar:SetValue(0)
  if self.whyHit then
    tooltip(self.whyHit, "TrueLevel", nil)
  end
  self:reflow()
end

function UI:render(guide, result, world)
  local was = self._rendering
  self._rendering = true
  self:renderBody(guide, result, world)
  self._rendering = was
end

function UI:renderBody(guide, result, world)
  if not self.frame then
    return
  end
  local collapsed = ns.Settings.get("infoCollapsed") and true or false
  self.renderedCollapsed = collapsed
  local fontScale = ns.Display.clampFontScale(ns.Settings.get("fontScale"))
  self._infoBuiltWidth, self._infoBuiltScale = self.frame:GetWidth(), fontScale
  local rows = ns.Display.windowModel(result, world, {
    guide = guide,
    showNext = ns.Settings.get("showNext"),
    showObjectives = ns.Settings.get("showObjectives"),
    progress = ns.Progress.forGuide(guide.id),
    live = result.current and UI.livePosition(result.current) or nil,
    liveOnly = true,
    infoCollapsed = collapsed,
    infoWidth = (ns.Display.contentWidth(self.frame:GetWidth()) - INFO_TOGGLE_W) / fontScale,
  })
  self._whereKey = nil -- the Where row was rebuilt, so the next beat redraws
  -- 0.17.56: the name these rows were built with (syncWhere's rename check).
  self._renderedNpc = result.current and result.current.where and result.current.where.npc
  self:fillRows(rows)
  self.lastRender = { guide = guide, result = result, world = world, reminders = ns.Display.reminderLines(result) or "" }

  if result.done or not result.current then
    self.currentStep = nil
    self.icon:SetTexture(ns.Display.kindIcon("turnin"))
    self.bar:SetValue(1)
    self:syncUndo()
    if self.whyHit then
      tooltip(self.whyHit, guide.title, nil)
    end
    self:reflow()
    return
  end

  local step = result.current
  self.currentStep = step
  self.icon:SetTexture(ns.Display.kindIcon(step.kind))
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
