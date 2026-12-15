-- 0.17.9 slice S1 of docs/plans/2026-12-08-guide-window-design.md: the
-- window renders model rows from a pool of FontStrings, tier by tier with
-- dividers, and never lets a row reach the button row. Driven through
-- UI/Frame.lua with a recording CreateFrame mock (no client).
-- Also the two 0.17.9 bug fixes: the Where row's yards come from the same
-- live position and formula as the arrow, and an object giver reads
-- "Click <name>" under the arrow.
local H = arg.harness
local ns = TrueLevel
local D = ns.Display
local F = _G.WindowFixtures

local created -- every FontString the mock made, to prove reuse

local function mock(kind)
  local o = { kind = kind, shown = true, scripts = {} }
  local m = {}
  function m.SetText(self, s)
    self.text = s
  end
  function m.GetText(self)
    return self.text
  end
  function m.SetFont(self, _, size)
    self.size = size
  end
  function m.GetFont(self)
    return "Fonts\\FRIZQT__.TTF", self.size or 12, ""
  end
  -- One line is 1.2 x the font size; every "\n" adds a line.
  function m.GetStringHeight(self)
    local t = self.text or ""
    if t == "" then
      return 0
    end
    local n = 1
    for _ in t:gmatch("\n") do
      n = n + 1
    end
    return math.floor((self.size or 12) * 1.2 + 0.5) * n
  end
  function m.SetPoint(self, p, rel, rp, x, y)
    self.point = { p, rel, rp, x, y }
  end
  function m.ClearAllPoints(self)
    self.point = nil
  end
  function m.Show(self)
    self.shown = true
  end
  function m.Hide(self)
    self.shown = false
  end
  function m.IsShown(self)
    return self.shown
  end
  function m.SetHeight(self, h)
    self.height = h
  end
  function m.GetHeight(self)
    return self.height or 118
  end
  function m.SetWidth(self, w)
    self.width = w
  end
  function m.GetWidth(self)
    return self.width or 300
  end
  function m.SetSize(self, w, h)
    self.width, self.height = w, h
  end
  function m.SetScript(self, k, fn)
    self.scripts[k] = fn
  end
  -- 0.17.27: colours recorded so the Info bullet spec can read them.
  function m.SetTextColor(self, r, g, b)
    self.color = { r, g, b }
  end
  function m.SetVertexColor(self, r, g, b)
    self.vertex = { r, g, b }
  end
  function m.CreateFontString()
    local fs = mock("fs")
    created[#created + 1] = fs
    return fs
  end
  function m.CreateTexture()
    return mock("tex")
  end
  return setmetatable(o, {
    -- Unknown methods (capitalised) are no-ops; unset data fields are nil.
    __index = function(_, k)
      if m[k] then
        return m[k]
      end
      if type(k) == "string" and k:match("^%u") then
        return function() end
      end
      return nil
    end,
  })
end

-- Loads UI/Frame.lua against the mock, runs fn(UI), restores globals.
local function withWindow(fontScale, fn)
  local prevAccount, prevNs = TrueLevelAccountDB, ns.accountDB
  local prevCreate, prevParent, prevUI = _G.CreateFrame, _G.UIParent, ns.UI
  local prevXY = ns.Compat.playerXYForStep
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  created = {}
  local ok, err = pcall(function()
    ns.Settings.set("fontScale", fontScale or 1)
    _G.CreateFrame = function()
      return mock("frame")
    end
    _G.UIParent = mock("frame")
    local root = _G.TrueLevelRoot or "."
    assert(loadfile(root .. "/UI/Frame.lua"))()
    local UI = ns.UI
    UI.createMenu = function() end
    UI.applyVisibility = function() end
    UI.syncHearth = function() end
    UI:create()
    fn(UI)
  end)
  _G.CreateFrame, _G.UIParent, ns.UI = prevCreate, prevParent, prevUI
  ns.Compat.playerXYForStep = prevXY
  TrueLevelAccountDB, ns.accountDB = prevAccount, prevNs
  if not ok then
    error(err, 0)
  end
end

local function busyRows()
  return D.windowModel(F.busyResult(), F.busyWorld(), { guide = F.guide, showNext = true, progress = F.busyProgress() })
end

local function show(UI, rows, timer)
  UI.timerLine:SetText(timer or "Lv 35: 41m")
  UI:fillRows(rows)
  UI:layoutRows()
end

-- Every shown row, label and the timer end above the button row.
local function assertAboveButtons(UI)
  local limit = UI.frame.height - UI.BOTTOM
  for i = 1, UI.shownRows do
    local fs = UI.rowPool[i].text
    H.isTrue(fs.shown, "row " .. i .. " shown")
    local bottom = -fs.point[5] + fs:GetStringHeight()
    H.isTrue(bottom <= limit, string.format("row %d (%s) ends at %d, buttons at %d", i, UI.rows[i].key, bottom, limit))
  end
  local t = UI.timerLine
  H.isTrue(-t.point[5] + t:GetStringHeight() <= limit, "timer above the buttons")
end

H.describe("0.17.9 tiered window render (S1)", function()
  H.it("busy level 35: one pooled slot per row, tier order, two dividers, nothing below the buttons", function()
    withWindow(1, function(UI)
      local rows = busyRows()
      show(UI, rows)
      H.eq(#UI.rowPool, #rows - 1, "every row but the title has a slot")
      H.eq(UI.title.text, rows[1].text, "the title stays in the header")
      local rank = { now = 1, soon = 2, info = 3 }
      for i = 2, #UI.rows do
        H.isTrue(rank[UI.rows[i - 1].tier] <= rank[UI.rows[i].tier], "tier order at " .. UI.rows[i].key)
      end
      H.eq(UI.shownDividers, 2, "Now|Soon and Soon|Info")
      local shownDiv = 0
      for i = 1, #UI.dividers do
        if UI.dividers[i].shown then
          shownDiv = shownDiv + 1
        end
      end
      H.eq(shownDiv, 2)
      H.isTrue(UI.frame.height <= select(4, D.frameSizeBounds()), "height within the cap")
      assertAboveButtons(UI)
    end)
  end)

  H.it("Soon rows show a muted label column; Info rows are grey at 10pt", function()
    withWindow(1, function(UI)
      show(UI, busyRows())
      for i = 1, UI.shownRows do
        local row, w = UI.rows[i], UI.rowPool[i]
        if row.label then
          H.eq(w.label.text, row.label)
          H.isTrue(w.label.shown, row.key .. " label shown")
          H.isTrue(w.text.point[4] > w.label.point[4], row.key .. " text right of its label")
        else
          H.isTrue(not w.label.shown, row.key .. " has no label")
        end
        if row.tier == "info" then
          H.eq(w.text.size, 10, row.key .. " info size")
        elseif row.tier == "soon" then
          H.eq(w.text.size, 11, row.key .. " soon size")
        end
      end
    end)
  end)

  H.it("Font scale resizes pooled rows and the fixed lines", function()
    withWindow(1.2, function(UI)
      show(UI, busyRows())
      local scale = D.clampFontScale(1.2)
      H.eq(UI.title.size, 14 * scale)
      H.eq(UI.timerLine.size, 11 * scale)
      for i = 1, UI.shownRows do
        if UI.rows[i].tier == "info" then
          H.eq(UI.rowPool[i].text.size, 10 * scale, UI.rows[i].key)
        end
      end
    end)
  end)

  H.it("a second render reuses the pooled FontStrings", function()
    withWindow(1, function(UI)
      show(UI, busyRows())
      local made, slots = #created, {}
      for i = 1, #UI.rowPool do
        slots[i] = UI.rowPool[i].text
      end
      -- A short model hides the extra slots and makes nothing new.
      show(UI, D.windowModel({ done = true }, {}, { guide = F.guide }))
      H.eq(#UI.rowPool, #slots)
      H.eq(UI.shownRows, 1)
      H.isTrue(not UI.rowPool[2].text.shown, "slot 2 hidden")
      show(UI, busyRows())
      H.eq(#created, made, "no new FontStrings")
      for i = 1, #slots do
        H.isTrue(UI.rowPool[i].text == slots[i], "slot " .. i .. " reused")
      end
    end)
  end)

  H.it("too many rows: the rest is counted on a +N more line, never drawn over the buttons", function()
    withWindow(1, function(UI)
      local result = F.busyResult()
      local lines = {}
      for i = 1, 40 do
        lines[i] = "Class quest available: Q" .. i .. " in Z"
      end
      result.classQuests = { lines = lines }
      local rows = D.windowModel(result, F.busyWorld(), { guide = F.guide, showNext = true, progress = F.busyProgress() })
      show(UI, rows)
      local hidden = (#rows - 1) - UI.shownRows
      H.isTrue(hidden > 0, "some rows hidden")
      H.eq(UI.moreLine.text, "+" .. hidden .. " more")
      assertAboveButtons(UI)
      -- Negative control: a short window has no "+N more".
      show(UI, D.windowModel({ done = true }, {}, { guide = F.guide }))
      H.eq(UI.moreLine.text, "")
    end)
  end)

  H.it("clicks follow the row into its pooled slot: Next to the map, Skipped to the skip list", function()
    withWindow(1, function(UI)
      local result = F.busyResult()
      result.vendor, result.classQuests, result.train, result.bindHint = nil, nil, nil, nil
      local rows = D.windowModel(result, F.busyWorld(), { guide = F.guide, showNext = true, progress = F.busyProgress() })
      show(UI, rows)
      local mapped, listed
      UI.onStepClick = function(_, step)
        mapped = step
      end
      UI.toggleSkipList = function()
        listed = true
      end
      local byKey = {}
      for i = 1, UI.shownRows do
        byKey[UI.rows[i].key] = UI.rowPool[i]
      end
      H.notNil(byKey.next, "next shown")
      H.notNil(byKey.skipped, "skipped shown")
      H.isTrue(byKey.next.hit.shown and byKey.skipped.hit.shown and byKey.objectives.hit.shown)
      H.isTrue(not byKey.meta.hit.shown, "a plain row has no click overlay")
      H.eq(UI:rowClick(byKey.next, "LeftButton"), "map")
      H.isTrue(mapped == result.next, "next row maps its step")
      H.eq(UI:rowClick(byKey.skipped, "LeftButton"), "skips")
      H.isTrue(listed, "skip list opened")
      H.eq(UI:rowClick(byKey.objectives, "LeftButton"), "map")
      H.isTrue(mapped == result.current)
    end)
  end)
end)

H.describe("0.17.9 window yards agree with the arrow", function()
  -- The Hidden Key: Bookie Herod's Records at 43.7, 9.4 in Stranglethorn.
  local function keyStep()
    return {
      id = "a30-328-a", kind = "accept", quest = 328, title = "The Hidden Key",
      text = "If you found Bookie Herod's Records, accept The Hidden Key.",
      where = { mapID = 1434, map = "Stranglethorn Vale", x = 43.7, y = 9.4, npc = "Bookie Herod's Records" },
    }
  end
  -- The resolve-time snapshot: a subzone map, far off in its coordinates.
  local staleWorld = { mapID = 1429, x = 10.0, y = 80.0, onQuest = {} }

  H.it("whereHint uses the live position the arrow uses, not the stale snapshot", function()
    local step = keyStep()
    local live = { mapID = 1434, x = 43.8, y = 9.4 }
    local arrowYards = D.stepYards(step, live.mapID, live.x, live.y)
    H.isTrue(arrowYards and arrowYards < 10, "standing on it: " .. tostring(arrowYards))
    local text = D.whereHint(step, staleWorld, live)
    H.isTrue(text:find(D.arrowDistance(step, arrowYards, staleWorld), 1, true) ~= nil, text)
    -- Negative control: without the live position the stale snapshot is far.
    local stale = D.whereHint(step, staleWorld)
    H.isTrue(stale ~= text, "stale snapshot differs: " .. stale)
  end)

  H.it("the window refreshes the Where row from the live position on its beat", function()
    withWindow(1, function(UI)
      local step = keyStep()
      local result = { current = step, doneCount = 1, totalCount = 2 }
      local rows = D.windowModel(result, staleWorld, { guide = F.guide })
      show(UI, rows)
      UI.currentStep = step
      UI.lastRender = { guide = F.guide, world = staleWorld, reminders = "" }
      ns.Compat.playerXYForStep = function(mapID)
        H.eq(mapID, 1434, "asked on the step's own map, as the arrow asks")
        return 1434, 0.438, 0.094
      end
      UI:onUpdate(0.1)
      local slot
      for i = 1, #UI.rows do
        if UI.rows[i].key == "where" then
          slot = UI.rowPool[i]
        end
      end
      local yards = D.arrowDistance(step, D.stepYards(step, 1434, 43.8, 9.4), staleWorld)
      local want = "Stranglethorn Vale  ·  43.7, 9.4  ·  " .. yards
      H.isTrue(slot.text.text ~= want, "not refreshed before the beat: " .. slot.text.text)
      UI:onUpdate(0.2)
      H.eq(slot.text.text, want)
    end)
  end)
end)

H.describe("0.17.9 object givers say Click under the arrow", function()
  H.it("The Hidden Key (object starter) reads Click Bookie Herod's Records", function()
    local step = {
      kind = "accept", quest = 328, title = "The Hidden Key",
      where = { mapID = 1434, x = 43.7, y = 9.4, npc = "Bookie Herod's Records" },
    }
    H.eq(D.arrowObjective(step, {}), "Click Bookie Herod's Records")
    step.kind = "turnin"
    H.eq(D.arrowObjective(step, {}), "Click Bookie Herod's Records", "its ender is an object too")
  end)

  H.it("an NPC giver still reads Talk to; where.object overrides the DB both ways", function()
    local npc = { kind = "accept", quest = 200, title = "Bookie Herod", where = { npc = "Lieutenant Doren" } }
    H.eq(D.arrowObjective(npc, {}), "Talk to Lieutenant Doren")
    npc.where.object = true
    H.eq(D.arrowObjective(npc, {}), "Click Lieutenant Doren")
    local obj = { kind = "accept", quest = 328, title = "The Hidden Key", where = { npc = "Records", object = false } }
    H.eq(D.arrowObjective(obj, {}), "Talk to Records")
  end)

  H.it("a complete step with an object ender reads Click", function()
    local step = {
      kind = "complete", quest = 328, title = "The Hidden Key",
      where = { mapID = 1434, x = 43.7, y = 9.4, npc = "Bookie Herod's Records" },
    }
    H.eq(D.arrowObjective(step, {}), "Click Bookie Herod's Records")
  end)
end)

H.describe("0.17.9 S1 review fixes", function()
  local step = {
    id = "a30-328-a", kind = "accept", quest = 328, title = "The Hidden Key",
    where = { mapID = 1434, map = "Stranglethorn Vale", x = 43.7, y = 9.4, npc = "Records" },
  }
  local staleWorld = { mapID = 1434, x = 10.0, y = 80.0, onQuest = {} }

  H.it("liveOnly with no live position omits the yards; without liveOnly it falls back", function()
    local text = D.whereHint(step, staleWorld, nil, true)
    H.eq(text, "Stranglethorn Vale  ·  43.7, 9.4")
    H.isTrue(D.whereHint(step, staleWorld):find(" yd", 1, true) ~= nil, "negative control: the fallback has yards")
    local live = { mapID = 1434, x = 43.8, y = 9.4 }
    H.isTrue(D.whereHint(step, staleWorld, live, true):find(" yd", 1, true) ~= nil, "live gives yards")
    local rows = D.windowModel({ current = step, doneCount = 1, totalCount = 2 }, staleWorld, { guide = F.guide, liveOnly = true })
    for i = 1, #rows do
      if rows[i].key == "where" then
        H.isTrue(rows[i].text:find(" yd", 1, true) == nil, rows[i].text)
      end
    end
  end)

  H.it("the label column scales with the font", function()
    local function labelWidth(scale)
      local width
      withWindow(scale, function(UI)
        show(UI, busyRows())
        for i = 1, #UI.rows do
          if UI.rows[i].label and not width then
            width = UI.rowPool[i].label.width
          end
        end
      end)
      return width
    end
    local w1, w15 = labelWidth(1), labelWidth(1.5)
    H.eq(w1, 48)
    H.eq(w15, 74)
  end)

  H.it("an unchanged live position skips whereHint; a move redraws", function()
    withWindow(1, function(UI)
      show(UI, D.windowModel({ current = step, doneCount = 1, totalCount = 2 }, staleWorld, { guide = F.guide }))
      UI.currentStep = step
      UI.lastRender = { guide = F.guide, world = staleWorld, reminders = "" }
      local x = 0.438
      ns.Compat.playerXYForStep = function() return 1434, x, 0.094 end
      local calls, real = 0, D.whereHint
      D.whereHint = function(...)
        calls = calls + 1
        return real(...)
      end
      local ok, err = pcall(function()
        UI:syncWhere()
        UI:syncWhere()
        H.eq(calls, 1, "second tick at the same spot does no work")
        x = 0.45
        UI:syncWhere()
        H.eq(calls, 2, "a move redraws")
      end)
      D.whereHint = real
      if not ok then
        error(err, 0)
      end
    end)
  end)
end)

-- 0.17.11 slice S2: the collapsible Info footer, driven through UI:render.
H.describe("0.17.11 Info footer toggle (S2)", function()
  local function keysShown(UI)
    local out = {}
    for i = 1, UI.shownRows do
      out[UI.rows[i].key] = UI.rows[i]
    end
    return out
  end

  H.it("collapsed by default: busy level 35 fits the cap with no +N more, urgent rows in Soon", function()
    withWindow(1, function(UI)
      H.isTrue(ns.Settings.get("infoCollapsed") == true, "default is collapsed")
      UI.timerLine:SetText("Lv 35: 41m")
      UI:render(F.guide, F.busyResult(), F.busyWorld())
      H.eq(UI.shownRows, #UI.rows, "every row shown")
      H.eq(UI.moreLine.text, "", "no +N more line")
      H.isTrue(UI.frame.height <= select(4, D.frameSizeBounds()), "within 420")
      assertAboveButtons(UI)
      local k = keysShown(UI)
      for _, key in ipairs({ "logFull", "crowd", "repair" }) do
        H.notNil(k[key], key .. " shown")
        H.eq(k[key].tier, "soon", key)
      end
      H.isNil(k.later, "later folded")
      H.notNil(k.infoSummary, "summary shown")
      H.isTrue(UI.infoToggle.shown, "toggle shown")
      H.eq(UI.infoToggle.text, "[+]")
    end)
  end)

  H.it("[+] flips the setting and re-lays out; [-] folds it back", function()
    withWindow(1, function(UI)
      UI:render(F.guide, F.busyResult(), F.busyWorld())
      local collapsedRows = #UI.rows
      H.isTrue(UI:toggleInfo() == false)
      H.isTrue(ns.Settings.get("infoCollapsed") == false, "setting flipped")
      local k = keysShown(UI)
      H.notNil(k.later, "expanded shows Later")
      H.isNil(k.infoSummary, "no summary when expanded")
      H.isTrue(#UI.rows > collapsedRows, "more rows expanded")
      H.eq(UI.infoToggle.text, "[-]")
      H.eq(k.repair.tier, "soon", "urgent row still in Soon")
      -- Clicking the summary row does the same as [+].
      UI:toggleInfo()
      H.isTrue(ns.Settings.get("infoCollapsed") == true)
      H.eq(UI.infoToggle.text, "[+]")
      local slot
      for i = 1, UI.shownRows do
        if UI.rows[i].key == "infoSummary" then
          slot = UI.rowPool[i]
        end
      end
      H.notNil(slot, "summary slot")
      H.isTrue(slot.hit.shown, "summary is hoverable")
      H.isTrue(#slot.detail >= 8, "tooltip detail holds the Info lines")
      H.eq(UI:rowClick(slot, "LeftButton"), "info")
      H.isTrue(ns.Settings.get("infoCollapsed") == false, "row click expands")
    end)
  end)

  local function summaryLen(UI)
    -- First summary row only: the budget caps its width.
    for i = 1, #UI.rows do
      if UI.rows[i].key == "infoSummary" then
        return #UI.rows[i].text
      end
    end
    return 0
  end

  H.it("font scale 1.5 fits a shorter summary than 1.0", function()
    local at1, at15
    withWindow(1, function(UI)
      UI:render(F.guide, F.busyResult(), F.busyWorld())
      at1 = summaryLen(UI)
    end)
    withWindow(1.5, function(UI)
      UI:render(F.guide, F.busyResult(), F.busyWorld())
      at15 = summaryLen(UI)
    end)
    H.isTrue(at1 > 0 and at15 > 0, "summary rendered")
    H.isTrue(at15 < at1, "budget shrinks with font scale: " .. at15 .. " vs " .. at1)
  end)

  H.it("a width change with collapse on rerenders once, with no loop", function()
    withWindow(1, function(UI)
      UI:render(F.guide, F.busyResult(), F.busyWorld())
      local calls, renders = 0, 0
      local rerender, render = UI.rerender, UI.render
      UI.rerender = function(self)
        calls = calls + 1
        return rerender(self)
      end
      UI.render = function(self, ...)
        renders = renders + 1
        return render(self, ...)
      end
      UI:reflow()
      H.eq(calls, 0, "same width: no rebuild")
      UI.frame:SetWidth(420)
      UI:reflow()
      H.eq(calls, 1, "one rerender")
      H.eq(renders, 1, "one render, no loop")
      UI:reflow()
      H.eq(calls, 1, "settled: no further rerender")
    end)
  end)

  H.it("toggle stays visible when Info rows overflow the cap while expanded", function()
    withWindow(1.6, function(UI)
      ns.Settings.set("infoCollapsed", false)
      UI:render(F.guide, F.busyResult(), F.busyWorld())
      H.isTrue(UI.shownRows < #UI.rows, "rows overflow the cap")
      local firstInfo
      for i = 1, #UI.rows do
        if UI.rows[i].tier == "info" then
          firstInfo = i
          break
        end
      end
      H.notNil(firstInfo, "an Info row exists")
      H.isTrue(firstInfo > UI.shownRows, "every Info row is cut")
      H.isTrue(UI.infoToggle.shown, "toggle still shown")
      H.eq(UI.infoToggle.text, "[-]")
    end)
  end)

  H.it("no Info rows: the toggle hides", function()
    withWindow(1, function(UI)
      UI:render(F.guide, { done = true }, {})
      H.isTrue(not UI.infoToggle.shown, "nothing to fold")
    end)
  end)
end)

-- 0.17.12 slice S3: a list row with hidden items is hoverable and its
-- tooltip lists every item, even though the row has no click action.
H.describe("0.17.12 list rows hover their full list (S3)", function()
  H.it("8 pick-ups: one row, +5, tooltip names all 8", function()
    withWindow(1, function(UI)
      local result = F.busyResult()
      result.pickups = {}
      for i = 1, 8 do
        result.pickups[i] = { id = "p" .. i, kind = "accept", quest = 700 + i, title = "Pickup " .. i }
      end
      UI:render(F.guide, result, F.busyWorld())
      local slot, n = nil, 0
      for i = 1, UI.shownRows do
        if UI.rows[i].key == "pickups" then
          slot, n = UI.rowPool[i], n + 1
        end
      end
      H.eq(n, 1, "one Pick up row")
      H.notNil(slot, "pick up slot")
      H.eq(slot.text.text, "Pickup 1 · Pickup 2 · Pickup 3  +5")
      H.isTrue(slot.hit.shown, "hoverable without a click action")
      local tip = { lines = {} }
      local prevTip = _G.GameTooltip
      _G.GameTooltip = {
        SetOwner = function() end,
        SetText = function(_, s) tip.title = s end,
        AddLine = function(_, s) tip.lines[#tip.lines + 1] = s end,
        Show = function() tip.shown = true end,
        Hide = function() end,
      }
      local ok, err = pcall(slot.hit.scripts.OnEnter, slot.hit)
      _G.GameTooltip = prevTip
      H.isTrue(ok, tostring(err))
      H.eq(tip.title, "Pick up (8)")
      local all = table.concat(tip.lines, "\n")
      for i = 1, 8 do
        H.isTrue(all:find("Pickup " .. i, 1, true) ~= nil, "tooltip names Pickup " .. i)
      end
    end)
  end)
end)

-- 0.17.27: expanded Info rows are a colour-coded bullet list.
H.describe("0.17.27 Info bullets", function()
  local function same(a, b)
    return a and b and math.abs(a[1] - b[1]) < 1e-6 and math.abs(a[2] - b[2]) < 1e-6 and math.abs(a[3] - b[3]) < 1e-6
  end

  H.it("expanded: each Info row has a bullet and text in its row colour, indented past the bullet", function()
    withWindow(1, function(UI)
      show(UI, busyRows())
      local info = 0
      for i = 1, UI.shownRows do
        local row, w = UI.rows[i], UI.rowPool[i]
        if row.tier == "info" then
          info = info + 1
          local rgb = D.rowRGB(row.key)
          H.notNil(rgb, row.key .. " has a colour")
          H.isTrue(w.bullet.shown, row.key .. " bullet shown")
          H.isTrue(same(w.bullet.vertex, rgb), row.key .. " bullet colour")
          H.isTrue(same(w.text.color, rgb), row.key .. " text colour")
          -- Bullet at the left edge, text (and so its wrapped lines) right of it.
          H.isTrue(w.text.point[4] > w.bullet.point[4], row.key .. " text right of its bullet")
          H.isTrue(w.bullet.point[5] <= w.text.point[5], row.key .. " bullet not above the text top")
        else
          -- Negative control: Now and Soon rows have no bullet.
          H.isTrue(not w.bullet.shown, row.key .. " has no bullet")
          H.isTrue(not same(w.text.color, D.rowRGB("later")), row.key .. " keeps its own colour")
        end
      end
      -- The height cap hides some of the busy fixture's Info rows.
      H.isTrue(info >= 4, "info rows shown: " .. info)
      -- The urgent repair row in Soon stays orange.
      for i = 1, UI.shownRows do
        if UI.rows[i].key == "repair" then
          H.isTrue(same(UI.rowPool[i].text.color, { 1.0, 0.60, 0.30 }), "repair orange")
        end
      end
    end)
  end)

  H.it("collapsed: the summary row has no bullet, grey base, coloured words; timer is dim grey", function()
    withWindow(1, function(UI)
      UI:render(F.guide, F.busyResult(), F.busyWorld())
      local found
      for i = 1, UI.shownRows do
        if UI.rows[i].key == "infoSummary" and not found then
          found = UI.rowPool[i]
        end
      end
      H.notNil(found, "summary slot")
      H.isTrue(not found.bullet.shown, "no bullet on the summary")
      H.isTrue(same(found.text.color, D.rowRGB("infoSummary")), "separators take the summary grey")
      H.isTrue(found.text.text:find("|cff" .. D.ROW_TIERS.later.color .. "Later", 1, true) ~= nil, found.text.text)
      H.isTrue(same(UI.timerLine.color, D.rowRGB("timer")), "timer colour from ROW_TIERS")
      -- A pooled slot reused for a summary after an expanded render hides its bullet.
      UI:toggleInfo()
      UI:toggleInfo()
      for i = UI.shownRows + 1, #UI.rowPool do
        H.isTrue(not UI.rowPool[i].bullet.shown, "spare slot " .. i .. " bullet hidden")
      end
    end)
  end)
end)

-- 0.17.56: the arrow's re-aim renamed an item start's dropper (Skeletal
-- Mage) while the window's header and text still named the old one (Flesh
-- Eater). The window's beat notices the rename and rebuilds its rows.
H.describe("0.17.56 a renamed dropper redraws the window", function()
  H.it("header and text follow the re-aim's new mob", function()
    withWindow(1, function(UI)
      local step = {
        id = "db-337-a", kind = "accept", quest = 337, title = "An Old History Book",
        itemStart = true, dropMob = true, optional = true,
        text = "Loot the starting item from Flesh Eater (starts An Old History Book).",
        where = { mapID = 1431, map = "Duskwood", x = 79.8, y = 66.0, npc = "Flesh Eater" },
      }
      local w = { mapID = 1431, x = 80.95, y = 64.54, onQuest = {} }
      ns.Compat.playerXYForStep = function() return 1431, 0.8095, 0.6454 end
      UI:render(F.guide, { current = step, doneCount = 1, totalCount = 2 }, w)
      local function rowText(key)
        for i = 1, #UI.rows do
          if UI.rows[i].key == key then
            return UI.rows[i].text
          end
        end
      end
      H.isTrue(rowText("meta"):find("Flesh Eater", 1, true) ~= nil, rowText("meta"))
      -- What QuestDB.aimNearestSpot does when another dropper is nearer.
      step.where.npc = "Skeletal Mage"
      step.text = "Loot the starting item from Skeletal Mage (starts An Old History Book)."
      UI:syncWhere()
      H.isTrue(rowText("meta"):find("Skeletal Mage", 1, true) ~= nil, "header: " .. tostring(rowText("meta")))
      H.isTrue(rowText("body"):find("Skeletal Mage", 1, true) ~= nil, "text: " .. tostring(rowText("body")))
    end)
  end)
end)
