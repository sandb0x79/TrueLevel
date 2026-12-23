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

-- quiet (0.17.36): skip the re-plan a route key triggers; the caller
-- (Profile.import) sets many keys and re-plans once at the end.
function Settings.set(key, value, quiet)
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
  elseif key == "underLevel" then
    value = ns.Display.clampUnderLevel(value)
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
  if (key == "efficiencyMode" or key == "overLevel" or key == "underLevel" or key == "overMobLevel" or key == "autoAccept" or key == "autoTurnin" or key == "autoPickReward" or key == "showMapPins" or key == "showAreaHighlights" or key == "areaOpacity" or key == "trainerReminders" or key == "crowdAutoSwitch" or key == "autoSkipGrey" or key == "includeClassQuests" or key == "partySync" or key == "partyRouting" or VENDOR_PLAN_KEYS[key]) and ns.App and not quiet then
    ns.App:resolve("settings")
  end
end

local SettingsUI = {}
ns.SettingsUI = SettingsUI

-- 0.17.14 settings pages. Options > AddOns shows "TrueLevel" with a "+";
-- the first page is the TrueLevel entry itself, the rest are its children,
-- in this order. toolsHeading titles the page's TOOLS buttons, if any.
SettingsUI.PAGES = {
  { id = "general", title = "General", toolsHeading = "Tools" },
  { id = "window", title = "Window" },
  { id = "arrowmap", title = "Arrow & map" },
  { id = "route", title = "Route" },
  { id = "automation", title = "Automation" },
  { id = "vendor", title = "Vendor & restock" },
  { id = "party", title = "Party" },
  { id = "other", title = "Other addons" },
  { id = "advanced", title = "Advanced" },
}

local EFFICIENCY_MODES = { "balanced", "maxxp", "complete" }
local ACCEPT_MODES = { "route", "all", "off" }

-- One row per option, walked in order by the page builder. Each settings
-- key appears exactly once (tests/settings_pages_spec.lua checks it).
--   kind  "check" | "slider" | "cycle"
--   tip   one or two plain lines for the hover tooltip
--   slash the matching /tl command, shown under the tip, when one exists
--   invert (check) the box shows "not value"
--   min/max/step/fmt/clamp (slider); values/nameFn (cycle)
SettingsUI.OPTIONS = {
  -- General
  { page = "general", kind = "check", key = "hidden", invert = true, label = "Show guide window",
    tip = "Shows the step-by-step guide window. Hidden, the guide keeps tracking your log.",
    slash = "/tl (toggles the window)" },
  { page = "general", kind = "check", key = "showNext", label = "Show next step",
    tip = "Adds the step after the current one to the window, so you can plan ahead." },
  { page = "general", kind = "check", key = "hideInCombat", label = "Hide window and arrow in combat",
    tip = "Hides the guide window and the arrow while you are in combat. They come back when the fight ends." },
  { page = "general", kind = "check", key = "showNews", label = "Show what's new after updates",
    tip = "Prints a short note in chat the first time you log in after TrueLevel updates.",
    slash = "/tl news" },
  { page = "general", kind = "check", key = "showMinimap", label = "Show minimap button",
    tip = "Shows the TrueLevel button on the minimap ring. Drag it to move it.",
    slash = "/tl minimap" },

  -- Window
  { page = "window", kind = "check", key = "locked", label = "Lock window (no drag / resize)",
    tip = "Stops the guide window from being dragged or resized by accident.",
    slash = "/tl lock" },
  { page = "window", kind = "check", key = "infoCollapsed", label = "Collapse the Info footer to a summary line",
    tip = "Shrinks the window's Info footer to one summary line. [+] on the window expands it again." },
  { page = "window", kind = "check", key = "showTimer", label = "Show leveling timer (time on level, XP/h, next level)",
    tip = "Adds a footer line with time on this level, XP per hour and time to the next level.",
    slash = "/tl timer (full table)" },
  { page = "window", kind = "check", key = "showMount", label = "Mount savings line from level 30 (gold for riding at 40)",
    tip = "From level 30, shows how much gold you still need for riding training and a mount at 40.",
    slash = "/tl mount (details)" },
  { page = "window", kind = "check", key = "showTargetButton", label = "Show Target button (keybind: Target quest mob)",
    tip = "Shows a button on the window that targets the nearest quest mob for this step.",
    slash = "/tl target" },
  { page = "window", kind = "slider", key = "scale", label = "Window scale",
    min = 0.7, max = 1.6, step = 0.05, fmt = "%.2f", clamp = ns.Display.clampScale,
    tip = "Scales the whole guide window.",
    slash = "/tl scale 1.0" },
  { page = "window", kind = "slider", key = "fontScale", label = "Font size",
    min = 0.8, max = 1.6, step = 0.05, fmt = "%.2f", clamp = ns.Display.clampFontScale,
    tip = "Makes the window's text larger or smaller without changing the window scale." },
  { page = "window", kind = "slider", key = "backdropAlpha", label = "Backdrop opacity",
    min = 0.35, max = 0.95, step = 0.05, fmt = "%.2f", clamp = ns.Display.clampBackdropAlpha,
    tip = "How solid the window's background is. Lower lets more of the world show through." },

  -- Arrow & map
  { page = "arrowmap", kind = "check", key = "showArrow", label = "Show waypoint arrow",
    tip = "Shows the arrow that points to the current step's location.",
    slash = "/tl arrow" },
  { page = "arrowmap", kind = "check", key = "showArrowObjective", label = "Show objective text under the arrow",
    tip = "Prints the step's objective and distance under the arrow." },
  { page = "arrowmap", kind = "slider", key = "arrowSize", label = "Arrow size",
    min = 36, max = 96, step = 2, fmt = "%.0f", clamp = ns.Display.clampArrowSize,
    tip = "Size of the waypoint arrow, in pixels." },
  { page = "arrowmap", kind = "check", key = "showMapPins", label = "Show map pins (pickups, turn-ins, talk-to)",
    tip = "Marks quest givers, turn-ins and talk-to NPCs on the world map." },
  { page = "arrowmap", kind = "check", key = "showAreaHighlights", label = "Show area highlights (kill / loot / objects)",
    tip = "Shades the areas on the world map where this step's mobs or objects are." },
  { page = "arrowmap", kind = "slider", key = "areaOpacity", label = "Area highlight opacity",
    min = 0.1, max = 0.7, step = 0.05, fmt = "%.2f", clamp = ns.Display.clampAreaOpacity,
    tip = "How strongly the area highlights are shaded on the map." },

  -- Route
  { page = "route", kind = "cycle", key = "efficiencyMode", label = "Efficiency",
    values = EFFICIENCY_MODES, nameFn = ns.Display.efficiencyModeLabel,
    tip = "Click to cycle. Balanced mixes XP and travel; Max XP chases XP per hour; Complete does every quest.",
    slash = "/tl why (shows how steps were picked)" },
  { page = "route", kind = "slider", key = "overLevel", label = "Max quest level above you",
    min = 0, max = 10, step = 1, fmt = "%.0f", clamp = ns.Display.clampOverLevel,
    tip = "Quests more than this many levels above you wait until you catch up.",
    slash = "/tl avail (lists excluded pickups)" },
  { page = "route", kind = "slider", key = "underLevel", label = "Max quest level below you",
    min = 0, max = 10, step = 1, fmt = "%.0f", clamp = ns.Display.clampUnderLevel,
    tip = "Pickups more than this many levels below you leave the route, unless their chain leads back in range. Quests in your log still finish.",
    slash = "/tl why (names quests cut this way)" },
  { page = "route", kind = "slider", key = "overMobLevel", label = "Max mob level above you",
    min = 0, max = 10, step = 1, fmt = "%.0f", clamp = ns.Display.clampOverMobLevel,
    tip = "Objectives whose mobs are more than this many levels above you wait until you catch up." },
  { page = "route", kind = "check", key = "includeClassQuests", label = "Include class quests (far ones show as a line)",
    tip = "Adds your class quests to the route. Ones far away show as a reminder line instead of a step." },
  { page = "route", kind = "check", key = "autoSkipGrey", label = "Auto-skip grey quests (grey quests in your log are named once)",
    tip = "Drops quests that have gone grey from the route. Grey quests still in your log are named once.",
    slash = "/tl skipped (lists skips)" },
  { page = "route", kind = "check", key = "crowdAutoSwitch", label = "Crowded objective: switch to the alternate for 10 min",
    tip = "When other players crowd an objective's mobs, moves you to another objective for 10 minutes.",
    slash = "/tl crowd" },
  { page = "route", kind = "check", key = "trainerReminders", label = "Trainer reminders (new spells, riding at 40)",
    tip = "Adds a trainer stop when you have new spells to learn, and riding at 40." },

  -- Automation
  { page = "automation", kind = "cycle", key = "autoAccept", label = "Auto-accept",
    values = ACCEPT_MODES, nameFn = ns.Display.autoAcceptLabel,
    tip = "Click to cycle. Route accepts quests on your route; All accepts any quest; Off accepts none." },
  { page = "automation", kind = "check", key = "autoTurnin", label = "Auto turn-in (Shift pauses)",
    tip = "Hands in finished quests when you talk to the NPC. Hold Shift to pause it." },
  { page = "automation", kind = "check", key = "autoPickReward", label = "Auto-pick highest vendor-value reward",
    tip = "When a quest offers a choice of rewards, takes the one that sells for the most." },

  -- Vendor & restock
  { page = "vendor", kind = "check", key = "autoSellJunk", label = "Auto-sell grey items at any merchant",
    tip = "Sells grey (junk) items whenever you open a merchant.",
    slash = "/tl vendor (junk value, durability, supplies)" },
  { page = "vendor", kind = "check", key = "autoRepair", label = "Auto-repair when affordable",
    tip = "Repairs all your gear at a repair merchant when you can afford it." },
  { page = "vendor", kind = "check", key = "repairReminder", label = "Repair stop when durability is low",
    tip = "Adds a repair stop to the route when your gear drops below the durability below." },
  { page = "vendor", kind = "check", key = "restockReminders", label = "Restock stops (hunter ammo, food, water)",
    tip = "Adds a vendor stop when ammo, food or water runs below the amounts below." },
  { page = "vendor", kind = "slider", key = "repairThreshold", label = "Repair below durability %",
    min = 5, max = 90, step = 5, fmt = "%.0f", clamp = ns.Vendor.clampRepairThreshold,
    tip = "Durability percent that triggers a repair stop." },
  { page = "vendor", kind = "slider", key = "ammoThreshold", label = "Ammo below",
    min = 0, max = 1000, step = 50, fmt = "%.0f", clamp = ns.Vendor.clampAmmoThreshold,
    tip = "Hunters: ammo count that triggers a restock stop. 0 turns ammo stops off." },
  { page = "vendor", kind = "slider", key = "foodThreshold", label = "Food / water below",
    min = 0, max = 40, step = 1, fmt = "%.0f", clamp = ns.Vendor.clampFoodThreshold,
    tip = "Food or drink count that triggers a restock stop. 0 turns these stops off." },

  -- Party
  { page = "party", kind = "check", key = "partySync", label = "Party sync (share step and quest progress with TrueLevel party members)",
    tip = "Shares your current step and quest progress with party members who also run TrueLevel.",
    slash = "/tl party (members and status)" },
  { page = "party", kind = "check", key = "partyRouting", label = "Party-aware routing (prefer quests shared with a member in your zone)",
    tip = "Prefers quests you share with a party member in your zone, so you quest together." },

  -- Advanced (owner and troubleshooting options)
  { page = "advanced", kind = "check", key = "recorder", label = "Record quest/NPC positions (owner, local only)",
    tip = "Saves quest giver and NPC positions to your SavedVariables to improve the guide. Nothing is uploaded.",
    slash = "/tl recorder on|off, /tl export" },
  { page = "advanced", kind = "check", key = "autoResync", label = "Auto-resync when the log disagrees",
    tip = "Re-reads your quest log when it disagrees with the guide, instead of waiting for you.",
    slash = "/tl resync (once, by hand)" },
  { page = "advanced", kind = "check", key = "coexistMuted", invert = true, label = "Show the login note about other addons",
    tip = "At login, names other loaded addons that overlap TrueLevel.",
    slash = "/tl addons mute" },
}

-- Notes printed at the foot of a page.
SettingsUI.NOTES = {
  automation = "Hold Shift while talking to pause auto-accept / auto-turn-in. Never auto-accepts escorts, party shares, gold-cost, or dungeon quests, nor elite quests while solo (unless Auto-accept is All).",
  advanced = "Tracking stays log-driven. The recorder stays on your PC; nothing is uploaded.",
}

-- Buttons. Each calls an existing App, UI or Slash function; none holds
-- logic of its own. page: the settings page it appears on. inMenu: also a
-- row in the guide window's right-click menu (false where the menu already
-- has its own row for it).
SettingsUI.TOOLS = {
  { id = "cleanup", page = "general", inMenu = false, label = ns.L["CLEANUP"] or "Log cleanup",
    tip = "Lists quests in your log the route does not use. You choose what to abandon.",
    slash = "/tl cleanup",
    run = function()
      if ns.CleanupUI then
        ns.CleanupUI:toggle()
      end
    end },
  { id = "why", page = "general", inMenu = true, label = ns.L["WHY_PICK"] or "Why this step",
    tip = "Prints to chat why the current step was picked, and the next candidates.",
    slash = "/tl why",
    run = function()
      ns.Slash.run("why")
    end },
  { id = "skipped", page = "general", inMenu = true, label = "Skipped quests",
    tip = "Prints your skipped quests and zones to chat, numbered. /tl unskip <n> brings one back.",
    slash = "/tl skipped",
    run = function()
      ns.Slash.run("skipped")
    end },
  { id = "resync", page = "general", inMenu = false, label = ns.L["SYNC"] or "Resync from quest log",
    tip = "Recomputes the current step from your quest log, zone and level.",
    slash = "/tl resync",
    run = function()
      ns.App:resync("manual")
    end },
  { id = "help", page = "general", inMenu = true, label = "Help",
    tip = "Prints every /tl command to chat.",
    slash = "/tl help",
    run = function()
      ns.Slash.run("help")
    end },
  { id = "profileExport", page = "advanced", inMenu = false, label = "Export profile",
    tip = "Shows your settings and this character's skipped quests as one string to copy to another PC.",
    slash = "/tl profile export",
    run = function()
      ns.Slash.run("profile export")
    end },
  { id = "profileImport", page = "advanced", inMenu = false, label = "Import profile",
    tip = "Paste a string from /tl profile export. Settings are replaced; skips are added, never cleared.",
    slash = "/tl profile import",
    run = function()
      ns.Slash.run("profile import")
    end },
  { id = "resetWindow", page = "window", inMenu = false, label = "Reset window position",
    tip = "Moves the guide window back to its default place and size.",
    run = function()
      ns.Progress.resetWindowLayout()
      if ns.UI then
        ns.UI:resetLayout()
      end
      ns.print("Window position and size reset.")
    end },
}

-- Tooltip body for an option or tool row: its tip, then its slash command.
function SettingsUI.tipLines(row)
  local lines = { row.tip }
  if row.slash then
    lines[#lines + 1] = "Slash: " .. row.slash
  end
  return lines
end

local function attachTip(frame, title, lines)
  local hook = frame.HookScript and "HookScript" or "SetScript"
  frame[hook](frame, "OnEnter", function(self)
    ns.Compat.showTooltip(self, title, lines)
  end)
  frame[hook](frame, "OnLeave", function()
    ns.Compat.hideTooltip()
  end)
  frame._tip = lines
end

-- Row heights for the page cursor.
local ROW_HEIGHT = { check = 26, slider = 50, cycle = 30, button = 28, heading = 24 }

local function checkbox(parent, row, y)
  local key, invert = row.key, row.invert
  local b = CreateFrame("CheckButton", nil, parent)
  b:SetPoint("TOPLEFT", 16, y)
  b:SetSize(24, 24)
  b:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
  b:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
  b:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight")
  b:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
  local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  fs:SetPoint("LEFT", b, "RIGHT", 6, 1)
  fs:SetText(row.label)
  -- The label is part of the hit area, so hovering it shows the tooltip
  -- and clicking it toggles the box.
  local labelWidth = fs:GetStringWidth() or 0
  b:SetHitRectInsets(0, -(labelWidth + 8), 0, 0)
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

local function slider(parent, row, y)
  local key, clampFn, fmt = row.key, row.clamp, row.fmt
  local name = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  name:SetPoint("TOPLEFT", 20, y)
  name:SetText(row.label)
  local valueFs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  valueFs:SetPoint("LEFT", name, "RIGHT", 8, 0)
  local s = CreateFrame("Slider", nil, parent)
  s:SetPoint("TOPLEFT", 20, y - 18)
  s:SetSize(280, 16)
  s:SetOrientation("HORIZONTAL")
  s:SetMinMaxValues(row.min, row.max)
  s:SetValueStep(row.step or 0.05)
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
  s._key = key
  s._refresh = paint
  return s
end

local function cycle(parent, row, y)
  local key, values, nameFn = row.key, row.values, row.nameFn
  local name = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  name:SetPoint("TOPLEFT", 20, y)
  name:SetText(row.label)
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
  b._key = key
  b._refresh = paint
  return b
end

local BUILDERS = { check = checkbox, slider = slider, cycle = cycle }

local function toolButton(parent, tool, y)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(200, 22)
  b:SetPoint("TOPLEFT", 20, y)
  b:SetText(tool.label)
  b:SetScript("OnClick", function()
    tool.run()
  end)
  attachTip(b, tool.label, SettingsUI.tipLines(tool))
  return b
end

-- A registered page: `host` is what Options shows; it holds a scroll frame
-- whose child `content` is where rows go. Built at load, out of combat,
-- nothing protected.
local function newPage(globalName, scrollName)
  local host = CreateFrame("Frame", globalName)
  host:Hide()
  local scroll = CreateFrame("ScrollFrame", scrollName, host, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 4, -6)
  scroll:SetPoint("BOTTOMRIGHT", -28, 6)
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(520, 600)
  scroll:SetScrollChild(content)
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnSizeChanged", function(_, w)
    if w and w > 100 then
      content:SetWidth(w)
    end
  end)
  return host, content
end

-- Other addons: built on first show, because addons that load after
-- TrueLevel are not known when the pages are created.
local function buildOther(page, y)
  if page.otherBuilt or not ns.Coexist then
    return
  end
  page.otherBuilt = true
  local content = page.content
  local rows = ns.Coexist.byFeature(ns.Coexist.detect())
  if #rows == 0 then
    local none = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    none:SetPoint("TOPLEFT", 20, y)
    none:SetText("No loaded addon overlaps TrueLevel.")
    return
  end
  for i = 1, #rows do
    local r = rows[i]
    local b = CreateFrame("CheckButton", nil, content)
    b:SetPoint("TOPLEFT", 16, y)
    b:SetSize(24, 24)
    b:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
    b:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
    b:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight")
    b:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
    local label = "Use TrueLevel's " .. r.label .. " (also in " .. table.concat(r.addons, ", ") .. ")"
    local fs = content:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    fs:SetPoint("LEFT", b, "RIGHT", 6, 1)
    fs:SetText(label)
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
    attachTip(b, label, {
      "Off leaves the " .. r.label .. " to " .. table.concat(r.addons, ", ") .. ".",
      "Slash: /tl addons off " .. r.feature .. " (or on)",
    })
    page.widgets[#page.widgets + 1] = b
    SettingsUI.widgets[#SettingsUI.widgets + 1] = b
    y = y - ROW_HEIGHT.check
  end
  content:SetHeight(math.max(400, -y + 40))
end

-- Lays one page out top to bottom with a running y cursor: header, its
-- OPTIONS rows, its TOOLS buttons, its note.
local function buildPage(page, isFirst)
  local content = page.content
  local y = -16
  local title = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 16, y)
  title:SetText(isFirst and "TrueLevel" or ("TrueLevel: " .. page.def.title))
  y = y - 24
  if isFirst then
    local sub = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    sub:SetPoint("TOPLEFT", 16, y)
    sub:SetText("v" .. tostring(ns.version or "0.3.0") .. "  ·  Forever  ·  drag the guide window, or the Window page's sliders")
    y = y - 22
  end
  y = y - 8

  for i = 1, #SettingsUI.OPTIONS do
    local row = SettingsUI.OPTIONS[i]
    if row.page == page.def.id then
      local w = BUILDERS[row.kind](content, row, y)
      attachTip(w, row.label, SettingsUI.tipLines(row))
      page.widgets[#page.widgets + 1] = w
      SettingsUI.widgets[#SettingsUI.widgets + 1] = w
      y = y - ROW_HEIGHT[row.kind]
    end
  end

  local headed = false
  for i = 1, #SettingsUI.TOOLS do
    local tool = SettingsUI.TOOLS[i]
    if tool.page == page.def.id then
      if not headed and page.def.toolsHeading then
        y = y - 8
        local head = content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        head:SetPoint("TOPLEFT", 16, y)
        head:SetText(page.def.toolsHeading)
        y = y - ROW_HEIGHT.heading
      end
      headed = true
      toolButton(content, tool, y)
      y = y - ROW_HEIGHT.button
    end
  end

  local text = SettingsUI.NOTES[page.def.id]
  if text then
    y = y - 8
    local note = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    note:SetPoint("TOPLEFT", 20, y)
    note:SetPoint("RIGHT", -20, 0)
    note:SetJustifyH("LEFT")
    note:SetText(text)
    y = y - 48
  end
  page.nextY = y
  content:SetHeight(math.max(400, -y + 40))
end

function SettingsUI:create()
  if self.panel then
    return
  end
  self.widgets = {}
  self.pages = {}
  local parent
  for i = 1, #self.PAGES do
    local def = self.PAGES[i]
    local host, content = newPage(i == 1 and "TrueLevelOptionsPanel" or ("TrueLevelOptionsPage" .. i), i == 1 and "TrueLevelOptionsPanelScroll" or ("TrueLevelOptionsScroll" .. i))
    local page = { def = def, host = host, content = content, widgets = {} }
    self.pages[i] = page
    buildPage(page, i == 1)
    host:SetScript("OnShow", function()
      if def.id == "other" then
        buildOther(page, page.nextY)
      end
      for j = 1, #page.widgets do
        if page.widgets[j]._refresh then
          page.widgets[j]._refresh()
        end
      end
    end)
    if i == 1 then
      parent = host
      self.kind = ns.Compat.registerOptionsCategory(host, "TrueLevel")
    else
      ns.Compat.registerOptionsSubcategory(parent, host, def.title)
    end
  end
  self.panel = parent
end

-- 0.17.36: repaint every built control, after a profile import.
function SettingsUI.refreshAll()
  local widgets = SettingsUI.widgets
  for i = 1, widgets and #widgets or 0 do
    if widgets[i]._refresh then
      widgets[i]._refresh()
    end
  end
end

function SettingsUI:toggle()
  if not self.panel then
    self:create()
  end
  if ns.Compat.openOptionsCategory(self.panel) then
    return
  end
  -- Standalone fallback if neither Settings nor Interface Options exists:
  -- shows the first (General) page only.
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
