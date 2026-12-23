-- 0.17.14 settings pages: UI/Settings.lua lays its options out from one
-- data table (SettingsUI.OPTIONS) on named pages (SettingsUI.PAGES), and
-- its Tools buttons (SettingsUI.TOOLS) call existing App / Slash / UI
-- functions. The window's right-click menu reuses the same TOOLS rows.
local H = arg.harness
local ns = TrueLevel
local root = _G.TrueLevelRoot or "."

-- Every settings key that had a control on the single-scroll page in
-- 0.17.13. Each must keep exactly one control.
local BEFORE = {
  "hidden", "locked", "showNext", "showArrow", "showArrowObjective", "hideInCombat",
  "showMinimap", "showMapPins", "showAreaHighlights", "autoResync", "recorder",
  "autoAccept", "autoTurnin", "autoPickReward", "trainerReminders", "crowdAutoSwitch",
  "autoSkipGrey", "showTimer", "autoSellJunk", "autoRepair", "repairReminder",
  "restockReminders", "repairThreshold", "ammoThreshold", "foodThreshold",
  "includeClassQuests", "showTargetButton", "partySync", "partyRouting", "showMount",
  "infoCollapsed", "efficiencyMode", "overLevel", "overMobLevel", "scale", "fontScale",
  "backdropAlpha", "arrowSize", "areaOpacity", "coexistMuted",
}

-- Account defaults that are set elsewhere, not on a settings page:
-- point (window drag), minimapAngle (button drag), showObjectives (an
-- Other addons feature row, Coexist "objectives").
local NO_CONTROL = { point = true, minimapAngle = true, showObjectives = true }

local PAGE_ORDER = {
  "General", "Window", "Arrow & map", "Route", "Automation",
  "Vendor & restock", "Party", "Other addons", "Advanced",
}

local KINDS = { check = true, slider = true, cycle = true }

-- Loads the real UI/Settings.lua (the loader stubs ns.Settings), runs fn,
-- restores the stubs.
local function withSettingsUI(fn)
  local saved, savedUI = ns.Settings, ns.SettingsUI
  local ok, err = pcall(function()
    assert(loadfile(root .. "/UI/Settings.lua"))()
    fn(ns.SettingsUI)
  end)
  ns.Settings, ns.SettingsUI = saved, savedUI
  if not ok then
    error(err, 0)
  end
end

-- Problems with an option table, as a list of strings (empty = good).
local function problems(ui, options)
  local out = {}
  local defaults = ns.Progress.defaultsAccount().settings
  local pageIds = {}
  for i = 1, #ui.PAGES do
    pageIds[ui.PAGES[i].id] = true
  end
  local count = {}
  for i = 1, #options do
    local row = options[i]
    local key = tostring(row.key)
    count[key] = (count[key] or 0) + 1
    if not pageIds[row.page] then
      out[#out + 1] = key .. ": unknown page " .. tostring(row.page)
    end
    if not KINDS[row.kind] then
      out[#out + 1] = key .. ": unknown kind " .. tostring(row.kind)
    end
    if defaults[row.key] == nil then
      out[#out + 1] = key .. ": not an account default"
    end
    if type(row.label) ~= "string" or row.label == "" then
      out[#out + 1] = key .. ": no label"
    end
    if type(row.tip) ~= "string" or row.tip:gsub("%s", "") == "" then
      out[#out + 1] = key .. ": no tip"
    end
  end
  for i = 1, #BEFORE do
    local n = count[BEFORE[i]] or 0
    if n ~= 1 then
      out[#out + 1] = BEFORE[i] .. ": " .. n .. " controls"
    end
  end
  for key in pairs(defaults) do
    if not NO_CONTROL[key] and not count[key] then
      out[#out + 1] = key .. ": account default with no control and not in NO_CONTROL"
    end
  end
  return out
end

-- Recording frame mock: text, scripts, parent links; unknown capitalised
-- methods are no-ops.
local M = {}
local function mock(kind)
  return setmetatable({ kind = kind, scripts = {}, shown = true, fonts = {} }, {
    __index = function(_, k)
      if M[k] then
        return M[k]
      end
      if type(k) == "string" and k:match("^%u") then
        return function() end
      end
      return nil
    end,
  })
end
function M.SetText(self, s)
  self.text = s
end
function M.GetText(self)
  return self.text
end
function M.SetScript(self, k, fn)
  self.scripts[k] = fn
end
function M.HookScript(self, k, fn)
  self.scripts[k] = fn
end
function M.CreateFontString(self)
  local fs = mock("fs")
  self.fonts[#self.fonts + 1] = fs
  return fs
end
function M.CreateTexture()
  return mock("tex")
end
function M.GetThumbTexture()
  return mock("tex")
end
function M.SetChecked(self, v)
  self.checked = v
end
function M.GetChecked(self)
  return self.checked
end
function M.Hide(self)
  self.shown = false
end
function M.Show(self)
  self.shown = true
end
function M.IsShown(self)
  return self.shown
end

-- Swaps CreateFrame / UIParent / the global Settings API for mocks.
local function withMocks(fn)
  local prev = { _G.CreateFrame, _G.UIParent, _G.Settings, _G.InterfaceOptions_AddCategory }
  local prevAccount, prevNs, prevCat = TrueLevelAccountDB, ns.accountDB, ns.optionsCategory
  local frames, registered = {}, {}
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  _G.CreateFrame = function(kind, name, parent, template)
    local f = mock(kind)
    f.parentFrame, f.template = parent, template
    frames[#frames + 1] = f
    return f
  end
  _G.UIParent = mock("frame")
  _G.InterfaceOptions_AddCategory = nil
  _G.Settings = {
    RegisterCanvasLayoutCategory = function(panel, name)
      registered[#registered + 1] = { panel = panel, name = name, top = true }
      return { name = name }
    end,
    RegisterAddOnCategory = function() end,
    RegisterCanvasLayoutSubcategory = function(cat, panel, name)
      registered[#registered + 1] = { panel = panel, name = name, parent = cat.name }
      return { name = name }
    end,
  }
  local ok, err = pcall(fn, frames, registered)
  _G.CreateFrame, _G.UIParent, _G.Settings, _G.InterfaceOptions_AddCategory = prev[1], prev[2], prev[3], prev[4]
  TrueLevelAccountDB, ns.accountDB, ns.optionsCategory = prevAccount, prevNs, prevCat
  if not ok then
    error(err, 0)
  end
end

-- Records calls to the functions the Tools rows should reach.
local function withToolStubs(fn)
  local prev = { ns.App, ns.Slash, ns.CleanupUI, ns.UI, ns.print, ns.Progress.resetWindowLayout }
  local calls = {}
  local function rec(name)
    return function(_, arg1)
      calls[#calls + 1] = name .. (arg1 ~= nil and (":" .. tostring(arg1)) or "")
    end
  end
  ns.App = { resync = rec("App.resync"), skipList = function()
    calls[#calls + 1] = "App.skipList"
    return { { title = "Kobold Camp Cleanup" } }
  end, resolve = function() end }
  ns.Slash = { run = function(msg)
    calls[#calls + 1] = "Slash.run:" .. tostring(msg)
  end }
  ns.CleanupUI = { toggle = rec("CleanupUI.toggle") }
  ns.UI = { resetLayout = rec("UI.resetLayout") }
  ns.print = function() end
  ns.Progress.resetWindowLayout = function()
    calls[#calls + 1] = "Progress.resetWindowLayout"
  end
  local ok, err = pcall(fn, calls)
  ns.App, ns.Slash, ns.CleanupUI, ns.UI, ns.print, ns.Progress.resetWindowLayout =
    prev[1], prev[2], prev[3], prev[4], prev[5], prev[6]
  if not ok then
    error(err, 0)
  end
end

local EXPECTED_TOOL_CALLS = {
  cleanup = "CleanupUI.toggle",
  why = "Slash.run:why",
  skipped = "Slash.run:skipped",
  resync = "App.resync:manual",
  help = "Slash.run:help",
  profileExport = "Slash.run:profile export",
  profileImport = "Slash.run:profile import",
  resetWindow = "Progress.resetWindowLayout,UI.resetLayout",
}

H.describe("0.17.14 settings pages: option table", function()
  H.it("every pre-0.17.14 control keeps exactly one row, on a named page, with a tip", function()
    withSettingsUI(function(ui)
      local bad = problems(ui, ui.OPTIONS)
      H.eq(#bad, 0, table.concat(bad, "; "))
    end)
  end)

  H.it("negative control: dropping one row or duplicating one fails the check", function()
    withSettingsUI(function(ui)
      local dropped = {}
      for i = 2, #ui.OPTIONS do
        dropped[#dropped + 1] = ui.OPTIONS[i]
      end
      local bad = problems(ui, dropped)
      H.isTrue(#bad > 0, "a dropped row is caught")
      H.isTrue(table.concat(bad, ";"):find(ui.OPTIONS[1].key .. ": 0 controls", 1, true) ~= nil, table.concat(bad, ";"))
      local dup = { ui.OPTIONS[1] }
      for i = 1, #ui.OPTIONS do
        dup[#dup + 1] = ui.OPTIONS[i]
      end
      H.isTrue(table.concat(problems(ui, dup), ";"):find(": 2 controls", 1, true) ~= nil, "a duplicate is caught")
      local tipless = {}
      for i = 1, #ui.OPTIONS do
        tipless[i] = ui.OPTIONS[i]
      end
      tipless[1] = { page = ui.OPTIONS[1].page, kind = ui.OPTIONS[1].kind, key = ui.OPTIONS[1].key, label = "x", tip = " " }
      H.isTrue(table.concat(problems(ui, tipless), ";"):find(": no tip", 1, true) ~= nil, "an empty tip is caught")
    end)
  end)

  H.it("pages are in the agreed order", function()
    withSettingsUI(function(ui)
      H.eq(#ui.PAGES, #PAGE_ORDER)
      for i = 1, #PAGE_ORDER do
        H.eq(ui.PAGES[i].title, PAGE_ORDER[i], "page " .. i)
      end
    end)
  end)

  H.it("Advanced holds the recorder, auto-resync and the other-addons login note", function()
    withSettingsUI(function(ui)
      local page = {}
      for i = 1, #ui.OPTIONS do
        page[ui.OPTIONS[i].key] = ui.OPTIONS[i].page
      end
      H.eq(page.recorder, "advanced")
      H.eq(page.autoResync, "advanced")
      H.eq(page.coexistMuted, "advanced")
    end)
  end)

  H.it("the tooltip body is the tip plus the slash command", function()
    withSettingsUI(function(ui)
      local lines = ui.tipLines({ tip = "Locks it.", slash = "/tl lock" })
      H.eq(#lines, 2)
      H.eq(lines[1], "Locks it.")
      H.eq(lines[2], "Slash: /tl lock")
      H.eq(#ui.tipLines({ tip = "No command." }), 1)
    end)
  end)
end)

H.describe("0.17.14 settings pages: built pages", function()
  H.it("registers General as the TrueLevel entry and the rest as its children, in order", function()
    withSettingsUI(function(ui)
      withMocks(function(_, registered)
        ui:create()
        H.eq(#registered, #PAGE_ORDER)
        H.isTrue(registered[1].top, "first is the top entry")
        H.eq(registered[1].name, "TrueLevel")
        for i = 2, #PAGE_ORDER do
          H.eq(registered[i].name, PAGE_ORDER[i], "child " .. i)
          H.eq(registered[i].parent, "TrueLevel", "child " .. i .. " parent")
        end
        H.eq(ui.panel, registered[1].panel)
      end)
    end)
  end)

  H.it("every option row becomes one widget with a tooltip, and General keeps the version line", function()
    withSettingsUI(function(ui)
      withMocks(function()
        ui:create()
        H.eq(#ui.widgets, #ui.OPTIONS, "one widget per row (Other addons rows build on show)")
        for i = 1, #ui.widgets do
          local w = ui.widgets[i]
          H.notNil(w.scripts.OnEnter, tostring(w._key) .. " has a tooltip")
          H.notNil(w._tip, tostring(w._key) .. " tip lines")
        end
        local general = ui.pages[1].content
        local found
        for i = 1, #general.fonts do
          local t = general.fonts[i].text or ""
          if t:find("Forever", 1, true) and t:find("drag the guide window", 1, true) then
            found = t
          end
        end
        H.notNil(found, "version line on General")
        H.isTrue(found:find("^v" .. ns.version:gsub("%.", "%%.")) ~= nil, found)
      end)
    end)
  end)

  H.it("the infoCollapsed apply hook still refreshes its checkbox", function()
    withSettingsUI(function(ui)
      withMocks(function()
        ui:create()
        local box
        for i = 1, #ui.widgets do
          if ui.widgets[i]._key == "infoCollapsed" then
            box = ui.widgets[i]
          end
        end
        H.notNil(box)
        local prevUI = ns.UI
        ns.UI = { rerender = function() end }
        ns.Settings.set("infoCollapsed", false)
        local off = box.checked
        ns.Settings.set("infoCollapsed", true)
        local on = box.checked
        ns.UI = prevUI
        H.isFalse(off)
        H.isTrue(on)
      end)
    end)
  end)
end)

H.describe("0.17.14 Tools buttons and window menu", function()
  H.it("each Tools row calls its App / Slash / UI function", function()
    withSettingsUI(function(ui)
      withToolStubs(function(calls)
        local seen = {}
        for i = 1, #ui.TOOLS do
          local tool = ui.TOOLS[i]
          for k in pairs(calls) do
            calls[k] = nil
          end
          tool.run()
          H.eq(table.concat(calls, ","), EXPECTED_TOOL_CALLS[tool.id], tool.id)
          H.isTrue(type(tool.tip) == "string" and tool.tip ~= "", tool.id .. " tip")
          seen[tool.id] = true
        end
        for id in pairs(EXPECTED_TOOL_CALLS) do
          H.isTrue(seen[id], id .. " present")
        end
      end)
    end)
  end)

  H.it("the Settings buttons are built from TOOLS and click through to the same functions", function()
    withSettingsUI(function(ui)
      withMocks(function(frames)
        ui:create()
        withToolStubs(function(calls)
          local byLabel = {}
          for i = 1, #frames do
            if frames[i].template == "UIPanelButtonTemplate" and frames[i].text then
              byLabel[frames[i].text] = frames[i]
            end
          end
          for i = 1, #ui.TOOLS do
            local b = byLabel[ui.TOOLS[i].label]
            H.notNil(b, ui.TOOLS[i].label .. " button")
            for k in pairs(calls) do
              calls[k] = nil
            end
            b.scripts.OnClick(b)
            H.eq(table.concat(calls, ","), EXPECTED_TOOL_CALLS[ui.TOOLS[i].id], ui.TOOLS[i].label)
            H.notNil(b.scripts.OnEnter, ui.TOOLS[i].label .. " tooltip")
          end
        end)
      end)
    end)
  end)

  H.it("/tl skipped through Slash.run reaches App:skipList; SlashCmdList uses the same function", function()
    local prevList, prevSlash = _G.SlashCmdList, ns.Slash
    _G.SlashCmdList = {}
    local ok, err = pcall(function()
      ns.Slash = nil
      assert(loadfile(root .. "/Slash.lua"))()
      local run = ns.Slash.run
      H.eq(_G.SlashCmdList.TRUELEVEL, run)
      withToolStubs(function(calls)
        local printed = {}
        ns.print = function(s)
          printed[#printed + 1] = s
        end
        run("skipped")
        H.eq(calls[1], "App.skipList")
        H.isTrue(table.concat(printed, "\n"):find("Kobold Camp Cleanup", 1, true) ~= nil)
      end)
    end)
    _G.SlashCmdList, ns.Slash = prevList, prevSlash
    if not ok then
      error(err, 0)
    end
  end)

  H.it("the window menu gains Why / Skipped / Help once each and keeps Cleanup and Resync once", function()
    withSettingsUI(function(ui)
      withMocks(function(frames)
        local prevUI = ns.UI
        local ok, err = pcall(function()
          assert(loadfile(root .. "/UI/Frame.lua"))()
          ns.UI:createMenu()
          local rows = {}
          for i = 1, #frames do
            local f = frames[i]
            if f.kind == "Button" and f.fonts[1] and f.fonts[1].text then
              local label = f.fonts[1].text
              rows[label] = rows[label] or {}
              table.insert(rows[label], f)
            end
          end
          for i = 1, #ui.TOOLS do
            local label = ui.TOOLS[i].label
            if ui.TOOLS[i].page == "general" then
              H.eq(rows[label] and #rows[label] or 0, 1, label .. " in the menu once")
            end
          end
          -- feat/skip-zone: the row is labelled when the menu opens and skips
          -- the zone it was labelled with.
          local skipRow, frameUI = rows["Skip zone"][1], ns.UI
          withToolStubs(function()
            local zone, skipped = 1417, nil
            ns.App.zoneToSkip = function()
              return zone
            end
            ns.App.skipZone = function(_, z)
              skipped = z
            end
            frameUI.menu.IsShown = function()
              return false
            end
            frameUI:toggleMenu()
            H.eq(skipRow.fonts[1].text, "Skip zone: Arathi Highlands")
            zone = 1424
            skipRow.scripts.OnClick(skipRow)
            H.eq(skipped, 1417)
          end)
          withToolStubs(function(calls)
            for i = 1, #ui.TOOLS do
              local tool = ui.TOOLS[i]
              if tool.inMenu then
                for k in pairs(calls) do
                  calls[k] = nil
                end
                local b = rows[tool.label][1]
                b.scripts.OnClick(b)
                H.eq(table.concat(calls, ","), EXPECTED_TOOL_CALLS[tool.id], "menu " .. tool.label)
              end
            end
          end)
        end)
        ns.UI = prevUI
        if not ok then
          error(err, 0)
        end
      end)
    end)
  end)
end)
