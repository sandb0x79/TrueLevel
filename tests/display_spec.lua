local H = arg.harness
local ns = TrueLevel

H.describe("display helpers", function()
  H.it("formats a same-map where hint with coords and yards", function()
    local step = {
      where = { mapID = 1445, map = "Dustwallow Marsh", x = 66.4, y = 45.2 },
    }
    local world = { mapID = 1445, x = 66.4, y = 45.2 }
    H.eq(ns.Display.whereHint(step, world), "Dustwallow Marsh  ·  66.4, 45.2  ·  0 yd")
  end)

  H.it("names another map and still uses world yards, not a 4.5 guess", function()
    local step = {
      where = { mapID = 1424, map = "Hillsbrad Foothills", x = 46.0, y = 31.0 },
    }
    local world = { mapID = 1445, x = 66.4, y = 45.2 }
    local hint = ns.Display.whereHint(step, world)
    H.isTrue(hint:find("Hillsbrad Foothills", 1, true) ~= nil, hint)
    H.isTrue(hint:find("46.0, 31.0", 1, true) ~= nil, hint)
    H.isFalse(hint:find(" 9 yd", 1, true) ~= nil, "must not use the old map% * 4.5 guess: " .. hint)
  end)

  H.it("does not report ~9 yd for the 1.5 map-% Vimes gap", function()
    local step = {
      where = { mapID = 1445, map = "Dustwallow Marsh", x = 68.2, y = 48.6, npc = "Captain Garran Vimes" },
    }
    local world = { mapID = 1445, x = 66.7, y = 47.2 }
    local hint = ns.Display.whereHint(step, world)
    H.isTrue(hint:find("68.2, 48.6", 1, true) ~= nil, hint)
    H.isFalse(hint:find(" 9 yd", 1, true) ~= nil, hint)
    local yards = ns.Compat.worldDistance(1445, 66.7, 47.2, 1445, 68.2, 48.6)
    H.notNil(yards)
    H.isTrue(yards > 40, "1.5 map-% of Dustwallow is tens of yards, got " .. tostring(yards))
  end)

  H.it("builds a short arrow caption from live objectives", function()
    local step = { kind = "complete", quest = 1204, title = "Mudrock Soup and Bugs" }
    local world = {
      onQuest = {
        [1204] = {
          objectives = {
            { text = "Mirefin Murloc slain: 3/10", numFulfilled = 3, numRequired = 10, finished = false },
          },
        },
      },
    }
    H.eq(ns.Display.arrowObjective(step, world), "Mirefin Murloc slain (3/10)")
  end)

  H.it("falls back to Talk to <npc> and truncates at 40 characters", function()
    local step = {
      kind = "turnin",
      title = "The Deserters",
      where = { npc = "Captain Garran Vimes" },
    }
    H.eq(ns.Display.arrowObjective(step, {}), "Talk to Captain Garran Vimes")
    local long = ns.Display.truncateEllipsis("Kill 10 Mirefin Murlocs and then some extras (3/10)", 40)
    H.eq(#long, 40)
    H.isTrue(long:sub(-3) == "...")
  end)

  H.it("fills showArrowObjective for existing accounts and defaults it on", function()
    TrueLevelAccountDB = { schema = 1, settings = { locked = true } }
    TrueLevelCharDB = {}
    ns.Progress.load()
    H.isTrue(TrueLevelAccountDB.settings.showArrowObjective)
  end)

  H.it("turns live objectives into 0/8 style lines", function()
    local text, finished = ns.Display.objectiveLine({
      text = "Forked Mudrock Tongue: 0/8",
      numFulfilled = 0,
      numRequired = 8,
      finished = false,
    })
    H.eq(text, "Forked Mudrock Tongue  0/8")
    H.isFalse(finished)
  end)

  H.it("pulls complete-step objectives from the snapshot", function()
    local step = { kind = "complete", quest = 1204 }
    local world = {
      onQuest = {
        [1204] = {
          objectives = {
            { text = "Forked Mudrock Tongue: 2/8", numFulfilled = 2, numRequired = 8, finished = false },
          },
        },
      },
    }
    local lines = ns.Display.objectiveLines(step, world)
    H.eq(#lines, 1)
    H.eq(lines[1].text, "Forked Mudrock Tongue  2/8")
  end)

  H.it("clamps progress fraction", function()
    H.eq(ns.Display.progressFraction(0, 10), 0)
    H.eq(ns.Display.progressFraction(5, 10), 0.5)
    H.eq(ns.Display.progressFraction(10, 10), 1)
    H.eq(ns.Display.progressFraction(12, 10), 1)
    H.eq(ns.Display.progressFraction(1, 0), 0)
  end)

  H.it("builds a quiet next-step hint", function()
    local hint = ns.Display.nextHint({ kind = "accept", title = "Mudrock Soup and Bugs" })
    H.eq(hint, "Next: Accept  Mudrock Soup and Bugs")
  end)

  H.it("does not shout OPTIONAL in the kind label", function()
    H.eq(ns.Display.kindLabel({ kind = "complete", optional = true }), "Complete")
  end)

  H.it("lists nearby pickups as a first-class hint", function()
    local hint = ns.Display.pickupHint({
      { title = "The Black Shield" },
      { title = "Soothing Spices" },
    })
    H.eq(hint, "Pick up: The Black Shield · Soothing Spices")
  end)

  H.it("greys distant log leftovers as out of the way", function()
    local hint = ns.Display.awayHint({
      { title = "Stromgarde Badges", where = { map = "Arathi Highlands" } },
    })
    H.eq(hint, "Out of the way: Stromgarde Badges (Arathi Highlands)")
  end)

  H.it("formats deferred in-log work as Later (level)", function()
    local hint = ns.Display.laterHint({
      { title = "Mudrock Soup and Bugs", readyAt = 36 },
    })
    H.eq(hint, "Later (36): Mudrock Soup and Bugs")
  end)
end)

H.describe("settings defaults", function()
  H.it("migrates the v0.2.0 center float to the minimap-side default", function()
    TrueLevelAccountDB = { schema = 1, settings = { point = { "CENTER", "CENTER", 0, 180 } } }
    TrueLevelCharDB = {}
    ns.Progress.load()
    local p = TrueLevelAccountDB.settings.point
    H.eq(p[1], "TOPRIGHT")
    H.eq(p[2], "TOPRIGHT")
    H.eq(p[3], -280)
    H.eq(p[4], -20)
  end)

  H.it("leaves a custom window position alone", function()
    TrueLevelAccountDB = { schema = 1, settings = { point = { "LEFT", "LEFT", 40, 0 } } }
    TrueLevelCharDB = {}
    ns.Progress.load()
    local p = TrueLevelAccountDB.settings.point
    H.eq(p[1], "LEFT")
    H.eq(p[3], 40)
  end)

  H.it("fills new 0.3.0 setting keys for existing accounts", function()
    TrueLevelAccountDB = { schema = 1, settings = { locked = true } }
    TrueLevelCharDB = {}
    ns.Progress.load()
    H.isTrue(TrueLevelAccountDB.settings.showArrow)
    H.isTrue(TrueLevelAccountDB.settings.showArrowObjective)
    H.isTrue(TrueLevelAccountDB.settings.showMinimap)
    H.eq(TrueLevelAccountDB.settings.arrowSize, 64)
    H.eq(TrueLevelAccountDB.settings.fontScale, 1)
    H.eq(TrueLevelCharDB.frameWidth, 300)
    H.eq(TrueLevelAccountDB.settings.efficiencyMode, "balanced")
    H.eq(TrueLevelAccountDB.settings.overLevel, 2)
    H.eq(TrueLevelAccountDB.settings.autoAccept, "route")
    H.isTrue(TrueLevelAccountDB.settings.autoTurnin)
    H.isFalse(TrueLevelAccountDB.settings.autoPickReward)
  end)

  H.it("fills efficiency settings for existing accounts", function()
    TrueLevelAccountDB = { schema = 1, settings = { locked = true } }
    TrueLevelCharDB = {}
    ns.Progress.load()
    H.eq(TrueLevelAccountDB.settings.efficiencyMode, "balanced")
    H.eq(TrueLevelAccountDB.settings.overLevel, 2)
    H.eq(ns.Display.efficiencyModeLabel("maxxp"), "Max XP")
    H.eq(ns.Display.efficiencyModeLabel("complete"), "Complete everything")
    H.eq(ns.Display.efficiencyModeLabel(nil), "Balanced")
    H.eq(ns.Display.autoAcceptLabel("all"), "All quests")
    H.eq(ns.Display.autoAcceptLabel("off"), "Off")
    H.eq(ns.Display.autoAcceptLabel(nil), "Route quests")
    H.eq(ns.Display.clampOverLevel(99), 10)
    H.eq(ns.Display.clampOverLevel(-2), 0)
  end)

  H.it("clamps saved frame size and persists it per character", function()
    TrueLevelAccountDB = {}
    TrueLevelCharDB = {}
    ns.Progress.load()
    local w, h = ns.Progress.getFrameSize()
    H.eq(w, 300)
    H.eq(h, 118)
    ns.Progress.setFrameSize(12, 999)
    w, h = ns.Progress.getFrameSize()
    H.eq(w, 240)
    H.eq(h, 420)
  end)

  H.it("resetWindowLayout restores the minimap-side default", function()
    TrueLevelAccountDB = {}
    TrueLevelCharDB = {}
    ns.Progress.load()
    TrueLevelAccountDB.settings.point = { "LEFT", "LEFT", 12, 0 }
    TrueLevelCharDB.frameWidth = 500
    ns.Progress.resetWindowLayout()
    H.eq(TrueLevelAccountDB.settings.point[1], "TOPRIGHT")
    H.eq(TrueLevelCharDB.frameWidth, 300)
  end)
end)

H.describe("layout clamps and minimap math", function()
  H.it("clamps font, backdrop, arrow, and scale", function()
    H.eq(ns.Display.clampFontScale(0.1), 0.8)
    H.eq(ns.Display.clampFontScale(3), 1.6)
    H.eq(ns.Display.clampBackdropAlpha(0), 0.35)
    H.eq(ns.Display.clampArrowSize(10), 36)
    H.eq(ns.Display.clampAreaOpacity(0), 0.1)
    H.eq(ns.Display.clampAreaOpacity(1), 0.7)
    H.eq(ns.Display.clampArrowSize(200), 96)
    H.eq(ns.Display.clampScale(0.2), 0.7)
  end)

  H.it("places the minimap button on a circle", function()
    local x, y = ns.Display.minimapOffset(0, 80)
    H.eq(math.floor(x + 0.5), 80)
    H.eq(math.floor(y + 0.5), 0)
    local a = ns.Display.minimapAngle(80, 0)
    H.eq(a, 0)
    local x2, y2 = ns.Display.minimapOffset(90, 80)
    H.eq(math.floor(x2 + 0.5), 0)
    H.eq(math.floor(y2 + 0.5), 80)
  end)

  H.it("strips objective counts at the start or the end of the text", function()
    local S = ns.Display.stripObjectiveCount
    H.eq(S("2/10 Shadowmaw Panther slain"), "Shadowmaw Panther slain")
    H.eq(S("Shadowmaw Panther slain: 2/10"), "Shadowmaw Panther slain")
    H.eq(S("Drum of Crude Oil: 0/4"), "Drum of Crude Oil")
    H.eq(S("0/4 Drum of Crude Oil"), "Drum of Crude Oil")
    H.eq(ns.Display.objectiveLine({ text = "2/10 Shadowmaw Panther slain", numFulfilled = 2, numRequired = 10 }),
      "Shadowmaw Panther slain  2/10")
  end)

  -- Guard: a digits-slash-digits pattern in Core/UI source belongs in
  -- Display.stripObjectiveCount only. Allowlist: Party parses its own wire
  -- format (two lines), not objective text.
  local function countPatternLines(src)
    local n = 0
    for line in (src .. "\n"):gmatch("([^\n]*)\n") do
      if line:find("%d+%s*/%s*%d+", 1, true) or line:find("%d+)/(%d+", 1, true) then
        n = n + 1
      end
    end
    return n
  end
  H.it("keeps objective count parsing inside stripObjectiveCount", function()
    local root = _G.TrueLevelRoot or "."
    local allow = { ["Core/Display.lua"] = 3, ["Core/Party.lua"] = 2 }
    local bad, seen = {}, 0
    for line in io.lines(root .. "/TrueLevel.toc") do
      line = line:gsub("\r", ""):gsub("\\", "/")
      if line:find("^Core/.*%.lua$") or line:find("^UI/.*%.lua$") then
        seen = seen + 1
        local f = assert(io.open(root .. "/" .. line, "rb"))
        local src = f:read("*a")
        f:close()
        local got = countPatternLines(src)
        if got ~= (allow[line] or 0) then
          bad[#bad + 1] = line .. " has " .. got .. " count pattern line(s), allowed " .. (allow[line] or 0)
        end
      end
    end
    H.isTrue(seen > 20, "scanned " .. seen .. " files")
    H.eq(#bad, 0, table.concat(bad, "; "))
  end)

  H.it("negative control: the count-pattern scanner flags a synthetic site", function()
    H.eq(countPatternLines('local n = t:gsub("%s+%d+%s*/%s*%d+%s*$", "")'), 1)
    H.eq(countPatternLines('local a, b = t:match("(%d+)/(%d+)")'), 1)
    H.eq(countPatternLines('local a = t:match("^(%d+):(%d+)$")'), 0)
  end)

  H.it("keeps wrapped content width inside the frame", function()
    H.isTrue(ns.Display.contentWidth(300) < 300)
    H.isTrue(ns.Display.contentWidth(240) >= 160)
  end)
end)
