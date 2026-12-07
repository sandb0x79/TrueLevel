--[[
  Target button (0.15.0): a SecureActionButtonTemplate of type "macro"
  whose macrotext is "/cleartarget [dead]" plus one "/targetexact <name>"
  line per listed quest mob (Core/Targeting.lua builds the text). Sits to
  the left of the hearth button. The keybinding "Target quest mob"
  (Bindings.xml) clicks it, so it is created at the first resolve even
  when the setting hides it.

  Same rules as UI/HearthButton.lua: the button is built, shown, hidden
  and given attributes only out of combat. In combat a change is queued
  (Targeting.request) and PLAYER_REGEN_ENABLED (Events.lua) calls flush.
  Parented to UIParent and placed in screen space, never anchored to the
  step window, so the window never becomes protected. No insecure code
  calls a protected function.
]]

local ns = TrueLevel
local TB = {}
ns.TargetButton = TB

TB.SIZE = 26
TB.NAME = "TrueLevelTargetButton"

-- Keybinding labels (Bindings.xml).
BINDING_HEADER_TRUELEVEL = "TrueLevel"
_G["BINDING_NAME_CLICK " .. TB.NAME .. ":LeftButton"] = "Target quest mob"

TB.queue = ns.Targeting.newQueue()

local function locked()
  return ns.Compat and ns.Compat.inCombatLockdown and ns.Compat.inCombatLockdown()
end

-- Out of combat only. Returns the button or nil.
function TB:create()
  if self.button then
    return self.button
  end
  if locked() then
    return nil
  end
  local b = CreateFrame("Button", TB.NAME, UIParent, "SecureActionButtonTemplate")
  b:SetSize(TB.SIZE, TB.SIZE)
  b:RegisterForClicks("AnyUp")
  b:SetAttribute("type", "macro")
  b:SetAttribute("macrotext", "")
  local icon = b:CreateTexture(nil, "ARTWORK")
  icon:SetAllPoints(b)
  icon:SetTexture("Interface\\Icons\\Ability_Hunter_SniperShot")
  b.icon = icon
  b:SetScript("OnEnter", function(self)
    if GameTooltip then
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:SetText("Target quest mob", 1, 0.82, 0)
      local list = ns.lastResult and ns.lastResult.targets
      local names = ns.Targeting.names(list)
      for i = 1, #names do
        GameTooltip:AddLine(names[i], 1, 1, 1)
      end
      GameTooltip:Show()
    end
  end)
  b:SetScript("OnLeave", function()
    if GameTooltip then
      GameTooltip:Hide()
    end
  end)
  b:Hide()
  self.button = b
  return b
end

-- Screen-space placement left of the hearth button's spot.
function TB:place()
  local b, f = self.button, ns.UI and ns.UI.frame
  if not b or not f or not f.GetRight then
    return false
  end
  local right, top = f:GetRight(), f:GetTop()
  if not right or not top then
    return false
  end
  local s = (f.GetEffectiveScale and f:GetEffectiveScale() or 1) / ((UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()) or 1)
  local hearth = (ns.HearthButton and ns.HearthButton.SIZE) or 26
  b:ClearAllPoints()
  b:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", right * s - 8 - hearth - 4, top * s - 24)
  if f.GetFrameStrata then
    b:SetFrameStrata(f:GetFrameStrata())
  end
  if f.GetFrameLevel then
    b:SetFrameLevel(f:GetFrameLevel() + 10)
  end
  return true
end

-- What the button should be for this list (setting + window visibility).
function TB.wish(list)
  local text = ns.Targeting.macrotext(ns.Targeting.names(list))
  local enabled = ns.Settings.get("showTargetButton") ~= false
  local windowShown = not (ns.UI and ns.UI.frame and ns.UI.frame.IsShown) or ns.UI.frame:IsShown()
  return { text = text, show = (enabled and windowShown and text ~= "") and true or false }
end

-- Out of combat: set the macrotext and visibility.
function TB:applyWish(wish)
  local b = self:create()
  if not b then
    return false
  end
  b:SetAttribute("macrotext", wish.text)
  if wish.show and self:place() then
    b:Show()
  else
    b:Hide()
  end
  ns.Targeting.applied(self.queue, wish)
  return true
end

-- Returns true when applied now, false when queued or unchanged.
function TB:update(list)
  self.list = list
  local wish = ns.Targeting.request(self.queue, TB.wish(list), locked())
  if not wish then
    -- Unchanged: still re-place a shown button (the window may have moved).
    if not locked() and self.button and self.button:IsShown() then
      self:place()
    end
    return false
  end
  return self:applyWish(wish)
end

-- Window hide/show/move/scale and setting changes.
function TB:sync()
  return self:update(self.list)
end

-- PLAYER_REGEN_ENABLED.
function TB:flush()
  local wish = ns.Targeting.flush(self.queue, locked())
  if wish then
    return self:applyWish(wish)
  end
  return false
end
