local ns = TrueLevel
local UI = {}
ns.UI = UI

local function colorize(hex, text)
  return "|cff" .. hex .. text .. "|r"
end

function UI:create()
  if self.frame then
    return
  end
  local f = CreateFrame("Frame", "TrueLevelFrame", UIParent, "BackdropTemplate")
  f:SetSize(300, 96)
  f:SetFrameStrata("MEDIUM")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Buttons\\WHITE8X8",
    edgeSize = 1,
  })
  f:SetBackdropColor(0.07, 0.08, 0.10, 0.92)
  f:SetBackdropBorderColor(0.28, 0.26, 0.22, 0.9)

  local s = ns.Settings.get("point") or { "CENTER", "CENTER", 0, 180 }
  f:ClearAllPoints()
  f:SetPoint(s[1] or "CENTER", UIParent, s[2] or "CENTER", s[3] or 0, s[4] or 180)
  f:SetScale(ns.Settings.get("scale") or 1)

  f:SetScript("OnDragStart", function(self)
    if not ns.Settings.get("locked") then
      self:StartMoving()
    end
  end)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local a, _, b, x, y = self:GetPoint()
    ns.Settings.set("point", { a, b, x, y })
  end)

  local verb = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  verb:SetPoint("TOPLEFT", 12, -10)
  verb:SetTextColor(0.85, 0.70, 0.32)
  self.verb = verb

  local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  title:SetPoint("LEFT", verb, "RIGHT", 8, 0)
  title:SetPoint("RIGHT", f, "RIGHT", -12, 0)
  title:SetJustifyH("LEFT")
  title:SetWordWrap(false)
  self.title = title

  local body = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  body:SetPoint("TOPLEFT", 12, -30)
  body:SetPoint("RIGHT", f, "RIGHT", -12, 0)
  body:SetJustifyH("LEFT")
  body:SetJustifyV("TOP")
  body:SetTextColor(0.90, 0.88, 0.82)
  body:SetWordWrap(true)
  self.body = body

  local nextLine = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  nextLine:SetPoint("BOTTOMLEFT", 12, 28)
  nextLine:SetPoint("RIGHT", f, "RIGHT", -12, 0)
  nextLine:SetJustifyH("LEFT")
  nextLine:SetWordWrap(false)
  nextLine:SetTextColor(0.55, 0.54, 0.50)
  self.nextLine = nextLine

  local function tiny(label, x, onClick)
    local b = CreateFrame("Button", nil, f)
    b:SetSize(44, 18)
    b:SetPoint("BOTTOMLEFT", x, 8)
    b:SetScript("OnClick", onClick)
    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetAllPoints()
    fs:SetText(label)
    fs:SetTextColor(0.70, 0.68, 0.62)
    b:SetScript("OnEnter", function()
      fs:SetTextColor(0.95, 0.90, 0.75)
    end)
    b:SetScript("OnLeave", function()
      fs:SetTextColor(0.70, 0.68, 0.62)
    end)
    return b
  end

  tiny("‹", 8, function()
    ns.App:previous()
  end)
  tiny("›", 36, function()
    ns.App:next()
  end)
  tiny("skip", 68, function()
    ns.App:skip()
  end)
  tiny("sync", 112, function()
    ns.App:resync("manual")
  end)
  tiny("opt", 156, function()
    ns.SettingsUI:toggle()
  end)
  tiny("hide", 196, function()
    f:Hide()
    ns.print("Hidden. Type /tl to show.")
  end)

  local stepCount = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  stepCount:SetPoint("BOTTOMRIGHT", -12, 10)
  stepCount:SetTextColor(0.50, 0.48, 0.44)
  self.stepCount = stepCount

  self.frame = f
  if ns.Settings.get("hidden") then
    f:Hide()
  else
    f:Show()
  end
end

function UI:toggle()
  if not self.frame then
    return
  end
  if self.frame:IsShown() then
    self.frame:Hide()
    ns.Settings.set("hidden", true)
  else
    self.frame:Show()
    ns.Settings.set("hidden", false)
    ns.App:resolve("show")
  end
end

function UI:setScale(scale)
  if self.frame then
    self.frame:SetScale(scale)
  end
end

function UI:onCombat(inCombat)
  if not self.frame then
    return
  end
  if ns.Settings.get("hideInCombat") then
    if inCombat then
      self.frame:Hide()
    elseif not ns.Settings.get("hidden") then
      self.frame:Show()
    end
  end
end

function UI:showEmpty(msg)
  if not self.frame then
    return
  end
  self.verb:SetText("")
  self.title:SetText("TrueLevel")
  self.body:SetText(msg or "No guide loaded.")
  self.nextLine:SetText("")
  self.stepCount:SetText("")
end

function UI:render(guide, result, world)
  if not self.frame then
    return
  end
  if result.done or not result.current then
    self.verb:SetText("")
    self.title:SetText(guide.title)
    self.body:SetText(ns.L["GUIDE_DONE"] or "This guide is complete.")
    self.nextLine:SetText("")
    self.stepCount:SetText(#guide.steps .. "/" .. #guide.steps)
    return
  end

  local step = result.current
  local verb = ns.Util.kindVerb(step.kind)
  if step.optional then
    verb = verb .. " · " .. (ns.L["OPTIONAL"] or "optional")
  end
  self.verb:SetText(string.upper(verb))
  self.title:SetText(ns.Util.stepTitle(step))

  local body = step.text or ""
  if step.where and step.where.npc then
    body = body
  end
  if step.note then
    body = body .. "  " .. colorize("8a8680", step.note)
  elseif step.where and step.where.coordsVerified == false then
    body = body .. "  " .. colorize("8a8680", ns.L["UNVERIFIED"] or "coords unverified")
  end
  if world and step.kind == "complete" and step.quest and world.onQuest[step.quest] then
    local objs = world.onQuest[step.quest].objectives
    if objs and #objs > 0 then
      local bits = {}
      for i = 1, #objs do
        local o = objs[i]
        local mark = o.finished and "✓" or "·"
        bits[#bits + 1] = mark .. " " .. (o.text or (tostring(o.numFulfilled) .. "/" .. tostring(o.numRequired)))
      end
      body = body .. "\n" .. table.concat(bits, "  ")
    end
  end
  self.body:SetText(body)

  if ns.Settings.get("showNext") and result.next then
    local n = result.next
    self.nextLine:SetText((ns.L["NEXT"] or "Next") .. ": " .. ns.Util.kindVerb(n.kind) .. " " .. ns.Util.stepTitle(n))
  else
    self.nextLine:SetText("")
  end

  local idx = result.index or 0
  self.stepCount:SetText(idx .. "/" .. #guide.steps)
end
