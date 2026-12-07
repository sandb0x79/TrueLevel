--[[
  Hearthstone button (0.9.0): a SecureActionButtonTemplate that uses item
  6948, with a cooldown swipe. Shown only while the planner's chosen leg is
  "Hearth to X".

  Secure frames cannot be created, shown, hidden, moved or given new
  attributes in combat. Every such change goes through HearthButton:apply,
  which during InCombatLockdown only records the wish; PLAYER_REGEN_ENABLED
  (Events.lua) calls flush to apply it. The cooldown swipe is not
  protected and updates at any time.

  The button is parented to UIParent and placed at the step window's
  screen corner, never anchored to the window: anchoring a protected frame
  to the window would make the window itself protected and break
  hide-in-combat and dragging.
]]

local ns = TrueLevel
local HB = {}
ns.HearthButton = HB

HB.ITEM_ID = 6948
HB.SIZE = 26

local function locked()
  return ns.Compat and ns.Compat.inCombatLockdown and ns.Compat.inCombatLockdown()
end

function HB.wanted(result)
  local t = result and result.travel
  return (t and t.kind == "hearth" and result.current) and true or false
end

-- Out of combat only. Returns the button or nil.
function HB:create()
  if self.button then
    return self.button
  end
  if locked() then
    self.pending = true
    return nil
  end
  local b = CreateFrame("Button", "TrueLevelHearthButton", UIParent, "SecureActionButtonTemplate")
  b:SetSize(HB.SIZE, HB.SIZE)
  b:RegisterForClicks("AnyUp", "AnyDown")
  b:SetAttribute("type", "item")
  b:SetAttribute("item", "item:" .. HB.ITEM_ID)
  local icon = b:CreateTexture(nil, "ARTWORK")
  icon:SetAllPoints(b)
  icon:SetTexture("Interface\\Icons\\INV_Misc_Rune_01")
  b.icon = icon
  local cd = CreateFrame("Cooldown", nil, b, "CooldownFrameTemplate")
  cd:SetAllPoints(b)
  b.cooldown = cd
  b:SetScript("OnEnter", function(self)
    if GameTooltip then
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:SetText("Hearthstone", 1, 0.82, 0)
      local t = ns.lastResult and ns.lastResult.travel
      if t and t.text then
        GameTooltip:AddLine(t.text, 1, 1, 1)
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

-- Screen-space placement at the window's top-right, below the close box.
function HB:place()
  local b, f = self.button, ns.UI and ns.UI.frame
  if not b or not f or not f.GetRight then
    return
  end
  local right, top = f:GetRight(), f:GetTop()
  if not right or not top then
    return
  end
  local s = (f.GetEffectiveScale and f:GetEffectiveScale() or 1) / ((UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()) or 1)
  b:ClearAllPoints()
  b:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", right * s - 8, top * s - 24)
  if f.GetFrameStrata then
    b:SetFrameStrata(f:GetFrameStrata())
  end
  if f.GetFrameLevel then
    b:SetFrameLevel(f:GetFrameLevel() + 10)
  end
end

-- Show or hide. In combat this only records the wish (returns false).
function HB:apply(show)
  self.want = show and true or false
  if locked() then
    self.pending = true
    return false
  end
  self.pending = nil
  local b = self:create()
  if not b then
    return false
  end
  local windowShown = not (ns.UI and ns.UI.frame and ns.UI.frame.IsShown) or ns.UI.frame:IsShown()
  if self.want and windowShown then
    self:place()
    b:Show()
  else
    b:Hide()
  end
  self:updateCooldown()
  return true
end

-- Window hide/show/move/scale hook: re-run the last wish (placement and
-- visibility follow the window). In combat it only records and flushes later.
function HB:sync()
  return self:apply(self.want)
end

function HB:update(result)
  self:updateCooldown()
  return self:apply(HB.wanted(result))
end

-- PLAYER_REGEN_ENABLED: apply whatever was asked for during combat.
function HB:flush()
  if self.pending then
    return self:apply(self.want)
  end
  return false
end

function HB:updateCooldown()
  local b = self.button
  if not b or not b.cooldown or not ns.Compat.itemCooldown then
    return
  end
  local start, duration = ns.Compat.itemCooldown(HB.ITEM_ID)
  if start and duration then
    b.cooldown:SetCooldown(start, duration)
  end
end
