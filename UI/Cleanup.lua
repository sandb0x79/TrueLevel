--[[
  0.17.4 Log cleanup panel. Opened by /tl cleanup or the window's
  right-click menu "Log cleanup". One row per quest the plan does not use
  (Core/Cleanup.lua): title, reason and an Abandon button.

  TrueLevel never abandons on its own. Abandon opens TrueLevel's own small
  confirm frame; only its Yes button calls Compat.abandonQuest, inside that
  button's OnClick (a hardware event). No StaticPopupDialogs and no writes
  to any _G or C_ table: frames are unnamed. Out of combat only: every
  button is disabled in combat and Yes refuses there too. A blocked call is
  logged by Core/Blocked.lua (/tl blocked).

  The click flow (requestAbandon, confirmYes, confirmNo) is plain Lua with
  no frame needed, so tests drive it directly.
]]

local ns = TrueLevel
local CleanupUI = {}
ns.CleanupUI = CleanupUI

CleanupUI.WIDTH = 400
CleanupUI.ROW_HEIGHT = 34
CleanupUI.MAX_ROWS = 20

local BACKDROP = {
  bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
  edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  tile = true,
  tileSize = 16,
  edgeSize = 16,
  insets = { left = 4, right = 4, top = 4, bottom = 4 },
}

-- PLAYER_REGEN_DISABLED fires a moment before InCombatLockdown turns true,
-- so the event's own flag (onCombat) counts as well.
local function inCombat()
  return CleanupUI.fighting or ns.Compat.inCombatLockdown() or ns.Compat.inCombat()
end

local function say(msg)
  if ns.print then
    ns.print(msg)
  end
end

function CleanupUI.confirmText(title)
  return "Abandon " .. tostring(title) .. "? Progress and quest items are lost."
end

-- The flagged quests for the last resolve.
function CleanupUI:entries()
  local guide = ns.App and ns.App.activeGuide and ns.App:activeGuide() or nil
  return ns.Cleanup.scan(ns.lastWorld, ns.lastResult, guide, {
    titleOf = function(id)
      return ns.Compat.safeString(ns.Compat.getQuestTitle(id))
    end,
  })
end

-- The same scan, reused while ns.lastResult is the same table.
function CleanupUI:cachedEntries()
  local key = ns.lastResult
  if key ~= nil and self.cacheKey == key and self.cacheList then
    return self.cacheList
  end
  local list = self:entries()
  self.cacheKey, self.cacheList = key, list
  return list
end

-- Step 1: an Abandon click only asks. Nothing is abandoned here.
function CleanupUI:requestAbandon(entry)
  if not entry or not entry.questID then
    return false
  end
  if inCombat() then
    say("Not in combat. Try again after the fight.")
    return false
  end
  self.pending = entry
  self:showConfirm(entry)
  return true
end

-- Step 2: only the confirm frame's Yes lands here.
function CleanupUI:confirmYes()
  local entry = self.pending
  if not entry then
    self:hideConfirm()
    return false
  end
  if inCombat() then
    say("Not in combat. Try again after the fight.")
    return false
  end
  -- Re-validate on a fresh scan (never the cache): the plan may have
  -- changed since the row was built.
  local still = false
  local list = self:entries()
  for i = 1, #list do
    if list[i].questID == entry.questID then
      still = true
      break
    end
  end
  self.pending = nil
  self:hideConfirm()
  if not still then
    say("Plan changed, quest kept")
    return false
  end
  local ok = ns.Compat.abandonQuest(entry.questID)
  if ok then
    say("Abandoned " .. tostring(entry.title) .. ".")
  else
    say("Could not abandon " .. tostring(entry.title) .. " (not in your log, or the client has no abandon call).")
  end
  return ok
end

function CleanupUI:confirmNo()
  self.pending = nil
  self:hideConfirm()
end

-- Frames ---------------------------------------------------------------

local function makeButton(parent, label, width, onClick)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width, 22)
  b:SetText(label)
  b:SetScript("OnClick", onClick)
  return b
end

function CleanupUI:createConfirm()
  if self.confirm or not CreateFrame then
    return self.confirm
  end
  local c = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
  c:SetSize(320, 96)
  c:SetFrameStrata("FULLSCREEN_DIALOG")
  c:SetBackdrop(BACKDROP)
  c:SetBackdropColor(0.07, 0.07, 0.08, 0.97)
  c:SetBackdropBorderColor(0.85, 0.3, 0.25, 0.95)
  c:SetPoint("CENTER", UIParent, "CENTER", 0, 120)
  c:EnableMouse(true)
  c:SetClampedToScreen(true)
  c:Hide()
  local text = c:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  text:SetPoint("TOPLEFT", 12, -12)
  text:SetPoint("TOPRIGHT", -12, -12)
  text:SetJustifyH("CENTER")
  c.text = text
  c.yes = makeButton(c, "Yes", 90, function()
    CleanupUI:confirmYes()
  end)
  c.yes:SetPoint("BOTTOMRIGHT", c, "BOTTOM", -6, 12)
  c.no = makeButton(c, "No", 90, function()
    CleanupUI:confirmNo()
  end)
  c.no:SetPoint("BOTTOMLEFT", c, "BOTTOM", 6, 12)
  self.confirm = c
  return c
end

function CleanupUI:showConfirm(entry)
  local c = self:createConfirm()
  if not c then
    return
  end
  c.text:SetText(CleanupUI.confirmText(entry.title))
  self:syncCombat()
  c:Show()
end

function CleanupUI:hideConfirm()
  if self.confirm then
    self.confirm:Hide()
  end
end

function CleanupUI:create()
  if self.frame or not CreateFrame then
    return self.frame
  end
  local f = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
  f:SetSize(CleanupUI.WIDTH, 120)
  f:SetFrameStrata("DIALOG")
  f:SetBackdrop(BACKDROP)
  f:SetBackdropColor(0.07, 0.07, 0.08, 0.94)
  f:SetBackdropBorderColor(0.72, 0.58, 0.28, 0.9)
  f:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  f:SetMovable(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f:SetScript("OnHide", function()
    CleanupUI:confirmNo()
  end)
  f:Hide()

  local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 12, -10)
  f.title = title

  local close = makeButton(f, "Close", 64, function()
    f:Hide()
  end)
  close:SetPoint("TOPRIGHT", -8, -6)
  f.close = close

  local empty = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  empty:SetPoint("TOPLEFT", 12, -36)
  empty:SetPoint("RIGHT", -12, 0)
  empty:SetJustifyH("LEFT")
  f.empty = empty

  local footer = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  footer:SetPoint("BOTTOMLEFT", 12, 10)
  footer:SetPoint("RIGHT", -12, 0)
  footer:SetJustifyH("LEFT")
  f.footer = footer

  f.rows = {}
  self.frame = f
  return f
end

local function rowFor(f, i)
  local r = f.rows[i]
  if r then
    return r
  end
  r = CreateFrame("Frame", nil, f)
  r:SetHeight(CleanupUI.ROW_HEIGHT)
  r:SetPoint("TOPLEFT", 10, -32 - (i - 1) * CleanupUI.ROW_HEIGHT)
  r:SetPoint("RIGHT", -10, 0)
  r.title = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  r.title:SetPoint("TOPLEFT", 2, -2)
  r.title:SetPoint("RIGHT", -96, 0)
  r.title:SetJustifyH("LEFT")
  r.reason = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.reason:SetPoint("TOPLEFT", r.title, "BOTTOMLEFT", 0, -2)
  r.reason:SetPoint("RIGHT", -96, 0)
  r.reason:SetJustifyH("LEFT")
  r.reason:SetTextColor(0.7, 0.68, 0.62)
  r.button = makeButton(r, "Abandon", 86, function()
    CleanupUI:requestAbandon(r.entry)
  end)
  r.button:SetPoint("RIGHT", 0, 0)
  f.rows[i] = r
  return r
end

-- Buttons off in combat, on out of it; the footer says which.
function CleanupUI:syncCombat()
  local fight = inCombat()
  local function set(b)
    if b then
      if fight then
        b:Disable()
      else
        b:Enable()
      end
    end
  end
  if self.frame then
    for i = 1, #self.frame.rows do
      set(self.frame.rows[i].button)
    end
    local foot = "Abandoning is your click; TrueLevel never abandons on its own. A blocked call shows in /tl blocked."
    if fight then
      foot = "In combat: buttons are off until the fight ends. " .. foot
    end
    self.frame.footer:SetText(foot)
  end
  if self.confirm then
    set(self.confirm.yes)
  end
end

function CleanupUI:refresh()
  local f = self:create()
  if not f then
    return
  end
  local list = self:cachedEntries()
  if self.pending then
    local found = false
    for i = 1, #list do
      if list[i].questID == self.pending.questID then
        found = true
        break
      end
    end
    if not found then
      self.pending = nil
      self:hideConfirm()
    end
  end
  local world = ns.lastWorld or {}
  local cap = world.questCap or ns.Cleanup.DEFAULT_CAP
  local count = world.questCount or 0
  f.title:SetText(string.format("Log cleanup  (log %d / %d)", count, cap))
  local shown = math.min(#list, CleanupUI.MAX_ROWS)
  for i = 1, shown do
    local r = rowFor(f, i)
    r.entry = list[i]
    r.title:SetText(list[i].title)
    r.reason:SetText(list[i].reason)
    r:Show()
  end
  for i = shown + 1, #f.rows do
    f.rows[i].entry = nil
    f.rows[i]:Hide()
  end
  if shown == 0 then
    f.empty:SetText("Nothing to clean up: the plan uses every quest in your log.")
    f.empty:Show()
  else
    f.empty:Hide()
  end
  local body = shown > 0 and shown * CleanupUI.ROW_HEIGHT or 24
  f:SetHeight(32 + body + 44)
  self:syncCombat()
end

function CleanupUI:open()
  local f = self:create()
  if not f then
    return
  end
  self:refresh()
  f:Show()
end

function CleanupUI:toggle()
  local f = self:create()
  if not f then
    return
  end
  if f:IsShown() then
    f:Hide()
  else
    self:open()
  end
end

function CleanupUI:refreshIfShown()
  if self.frame and self.frame:IsShown() then
    self:refresh()
  end
end

function CleanupUI:onCombat(fighting)
  CleanupUI.fighting = fighting and true or false
  self:syncCombat()
end
