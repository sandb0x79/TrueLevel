-- 0.17.7 slice S0 of docs/plans/2026-12-08-guide-window-design.md:
-- Display.windowModel builds the window as ordered rows, every row key has
-- a tier entry, and the text of each row equals what the window showed
-- before the model existed (the named builders in Core/Display.lua).
local H = arg.harness
local ns = TrueLevel
local D = ns.Display

local guide = { id = "wm_test", title = "Window model test", steps = {} }

local function keysOf(rows)
  local out = {}
  for i = 1, #rows do
    out[i] = rows[i].key
  end
  return table.concat(out, ",")
end

local function byKey(rows)
  local out = {}
  for i = 1, #rows do
    out[rows[i].key] = rows[i]
  end
  return out
end

local function busyStep()
  return {
    id = "stv-raptor", kind = "complete", quest = 194, title = "Raptor Hunting",
    text = "Kill raptors north of Nesingwary's.",
    note = "Elite patrol nearby",
    optional = true,
    where = { map = "Stranglethorn Vale", mapID = 1434, x = 38.0, y = 20.0, npc = "Hemet Nesingwary" },
  }
end

-- Busy, solo, level 35 (design doc section 1): every optional line on.
local function busyResult()
  local nextStep = { id = "n1", kind = "turnin", quest = 195, title = "Tiger Mastery" }
  return {
    current = busyStep(),
    next = nextStep,
    travel = { caption = "Walk to flight master > Fly to Booty Bay" },
    targets = { { name = "Stranglethorn Raptor" }, { name = "Lashtail Raptor" } },
    pickups = {
      { id = "p1", kind = "accept", quest = 201, title = "Investigate the Camp" },
      { id = "p2", kind = "accept", quest = 202, title = "Panther Mastery" },
      { id = "p3", kind = "accept", quest = 203, title = "Bloodscalp Ears" },
      { id = "p4", kind = "accept", quest = 204, title = "Hunt for Yenniku" },
    },
    later = { { id = "l1", kind = "accept", quest = 205, title = "The Green Hills", readyAt = 37 } },
    away = { { id = "a1", kind = "turnin", quest = 206, title = "Deliver the Thread", where = { map = "Duskwood" } } },
    logFull = "Quest log full: /tl cleanup",
    crowd = { text = "Crowded here: try the north camp (120 yd)" },
    train = { reminder = { text = "Train: 2 new spells" } },
    bindHint = { step = { text = "Set hearth at Booty Bay" } },
    vendor = { lines = { "Repair: 40%", "Ammo: 180 left", "Food: 4 left" }, kinds = { "repair", "ammo", "food" } },
    classQuests = { lines = { "Class quest available: A in B", "Class quest available: C in D" } },
    mount = { show = true, have = 230000, target = 1200000, level = 35, onTrack = true },
    doneCount = 10, totalCount = 40,
  }
end

local function busyWorld()
  return {
    mapID = 1434, x = 38.5, y = 21.0,
    onQuest = {
      [194] = {
        objectives = {
          { text = "Stranglethorn Raptor slain: 4/10", numFulfilled = 4, numRequired = 10, finished = false },
          { text = "Lashtail Raptor slain: 10/10", numFulfilled = 10, numRequired = 10, finished = true },
        },
      },
    },
  }
end

local function busyProgress()
  return { skipped = {}, skippedQuests = { [301] = true }, forceDone = {} }
end

-- Shared with tests/window_frame_spec.lua (runs after this file).
_G.WindowFixtures = { guide = guide, busyResult = busyResult, busyWorld = busyWorld, busyProgress = busyProgress }

local BUSY_KEYS = "title,meta,where,travel,body,objectives,targets,next,pickups,later,away,"
  .. "logFull,crowd,train,bind,repair,vendor,classQuests,mount,skipped"

H.describe("0.17.7 window model (S0)", function()
  H.it("idle: a finished guide shows only its title and the done line", function()
    local rows = D.windowModel({ done = true }, {}, { guide = guide, showNext = true })
    H.eq(keysOf(rows), "title,body")
    H.eq(rows[1].text, "Window model test")
    H.eq(rows[1].tier, "now")
    H.eq(rows[2].text, ns.L["GUIDE_DONE"] or "This guide is complete.")
    H.isNil(rows[1].step)
  end)

  H.it("busy level 35 solo: keys, order and tiers", function()
    local rows = D.windowModel(busyResult(), busyWorld(), { guide = guide, showNext = true, progress = busyProgress() })
    H.eq(keysOf(rows), BUSY_KEYS)
    -- 0.17.9: Targets moved to Soon; log full, crowded and repair are
    -- urgent, so they are lifted from Info into Soon.
    local want = {
      title = "now", meta = "now", where = "now", travel = "now", body = "now",
      objectives = "now", targets = "soon", next = "soon", pickups = "soon",
      later = "info", away = "info", logFull = "soon", crowd = "soon", train = "info",
      bind = "info", repair = "soon", vendor = "info", classQuests = "info", mount = "info",
      skipped = "info",
    }
    for i = 1, #rows do
      H.eq(rows[i].tier, want[rows[i].key], rows[i].key)
    end
  end)

  H.it("busy: each row's text equals today's builder", function()
    local result, world, progress = busyResult(), busyWorld(), busyProgress()
    local r = byKey(D.windowModel(result, world, { guide = guide, showNext = true, progress = progress }))
    local step = result.current
    H.eq(r.title.text, ns.Util.stepTitle(step))
    H.eq(r.meta.text, D.kindLabel(step) .. "  ·  Optional  ·  Hemet Nesingwary")
    H.eq(r.where.text, D.whereHint(step, world))
    H.eq(r.travel.text, D.travelLine(result))
    H.eq(r.body.text, step.text .. "  |cff9a9488" .. D.stepNote(step) .. "|r")
    -- 0.17.6 UI:render: white open objectives, grey finished, one per line.
    local objs = D.objectiveLines(step, world)
    H.eq(#objs, 2)
    H.eq(r.objectives.text, "|cffffffff" .. objs[1].text .. "|r\n|cff888888" .. objs[2].text .. "|r")
    -- 0.17.9 labelled Soon rows: label column plus value equals the builder.
    H.eq(r.targets.label, "Targets")
    H.eq(r.targets.label .. ": " .. r.targets.text, (D.targetsHint(result.targets)))
    H.eq(r.next.label, "Next")
    H.eq(r.next.label .. ": " .. r.next.text, D.nextHint(result.next))
    H.eq(r.pickups.label, "Pick up")
    H.eq(r.pickups.label .. ": " .. r.pickups.text, D.pickupHint(result.pickups, 3))
    H.isNil(r.logFull.label, "urgent rows have no label")
    H.isNil(r.later.label, "info rows have no label")
    H.eq(r.later.text, D.laterHint(result.later))
    H.eq(r.away.text, D.awayHint(result.away))
    H.eq(r.skipped.text, D.skippedLine(progress, guide))
    -- The reminder rows, joined in model order, are the old reminder block.
    local rows = D.windowModel(result, world, { guide = guide, showNext = true, progress = progress })
    local reminder = { logFull = true, crowd = true, train = true, bind = true,
      repair = true, vendor = true, classQuests = true, mount = true }
    local bits = {}
    for i = 1, #rows do
      if reminder[rows[i].key] then
        bits[#bits + 1] = rows[i].text
      end
    end
    H.eq(table.concat(bits, "\n"), D.reminderLines(result))
  end)

  H.it("clickable rows carry their step", function()
    local result = busyResult()
    local r = byKey(D.windowModel(result, busyWorld(), { guide = guide, showNext = true, progress = busyProgress() }))
    H.isTrue(r.title.step == result.current, "title")
    H.isTrue(r.objectives.step == result.current, "objectives")
    H.isTrue(r.next.step == result.next, "next")
    H.isTrue(r.later.step == result.later[1], "later")
  end)

  H.it("showNext off drops the Next row; no progress drops Skipped", function()
    local rows = D.windowModel(busyResult(), busyWorld(), { guide = guide, showNext = false })
    local r = byKey(rows)
    H.isNil(r.next)
    H.isNil(r.skipped)
  end)

  H.it("full group: the party block is an info row, They need an urgent Soon row", function()
    local result = busyResult()
    result.logFull, result.crowd, result.train, result.bindHint = nil, nil, nil, nil
    result.vendor, result.classQuests, result.mount = nil, nil, nil
    result.party = {
      "Anna: Raptor Hunting", "Bert: Tiger Mastery", "Cid: Panther Mastery", "Dora: Bloodscalp Ears",
      "Shared: Raptor Hunting", "They need: Investigate the Camp",
    }
    local rows = D.windowModel(result, busyWorld(), { guide = guide, showNext = true })
    H.eq(keysOf(rows), "title,meta,where,travel,body,objectives,targets,next,pickups,later,away,party,partyNeed")
    local r = byKey(rows)
    H.eq(r.party.tier, "info")
    H.eq(r.partyNeed.tier, "soon")
    H.eq(r.partyNeed.home, "info")
    H.eq(r.partyNeed.text, "They need: Investigate the Camp")
    -- Re-joined, the two rows are today's party block.
    H.eq(r.party.text .. "\n" .. r.partyNeed.text, D.partyBlock(result))
  end)

  H.it("a party with no They need line has no urgent row", function()
    local result = busyResult()
    result.party = { "Anna: Raptor Hunting" }
    local r = byKey(D.windowModel(result, busyWorld(), { guide = guide, showNext = true }))
    H.eq(r.party.text, D.partyBlock(result))
    H.isNil(r.partyNeed)
  end)

  H.it("repair below threshold is its own urgent row; ammo and food stay in Info", function()
    local result = busyResult()
    local r = byKey(D.windowModel(result, busyWorld(), { guide = guide, showNext = true }))
    H.eq(r.repair.text, "Repair: 40%")
    H.eq(r.repair.tier, "soon")
    H.eq(r.repair.home, "info")
    H.isTrue(r.repair.urgent == true)
    H.eq(r.vendor.text, "Ammo: 180 left\nFood: 4 left")
    H.eq(r.vendor.tier, "info")
    H.eq(r.repair.text .. "\n" .. r.vendor.text, D.vendorLine(result))
    -- Negative control: no repair need, no repair row and nothing lifted.
    result.vendor = { lines = { "Ammo: 180 left" }, kinds = { "ammo" } }
    local r2 = byKey(D.windowModel(result, busyWorld(), { guide = guide, showNext = true }))
    H.isNil(r2.repair)
    H.eq(r2.vendor.tier, "info")
  end)

  H.it("urgent lift: tierOrder puts log full and repair in Soon, before every Info row", function()
    local rows = D.tierOrder(D.windowModel(busyResult(), busyWorld(), { guide = guide, showNext = true, progress = busyProgress() }))
    H.eq(keysOf(rows), "title,meta,where,travel,body,objectives,targets,next,pickups,logFull,crowd,repair,"
      .. "later,away,train,bind,vendor,classQuests,mount,skipped")
    local rank = { now = 1, soon = 2, info = 3 }
    for i = 2, #rows do
      H.isTrue(rank[rows[i - 1].tier] <= rank[rows[i].tier], "tier order at " .. rows[i].key)
    end
  end)

  H.it("Vendor.planInfo lists each line's need kind", function()
    local V = ns.Vendor
    local saved = V.needs
    V.needs = function()
      return { { kind = "repair", have = 20, threshold = 30 }, { kind = "food", have = 2, threshold = 10 } }
    end
    local ok, info = pcall(V.planInfo, { mapID = 1434 }, nil, nil)
    V.needs = saved
    H.isTrue(ok, tostring(info))
    H.eq(#info.lines, 2)
    H.eq(info.kinds[1], "repair")
    H.eq(info.kinds[2], "food")
  end)

  H.it("every key the model can emit has a tier entry, and only valid tiers", function()
    local valid = { now = true, soon = true, info = true }
    local result = busyResult()
    result.party = { "Anna: Raptor Hunting", "They need: Investigate the Camp" }
    local rows = D.windowModel(result, busyWorld(), { guide = guide, showNext = true, progress = busyProgress() })
    H.eq(#rows, 22, "busy plus party emits every key")
    for i = 1, #rows do
      local entry = D.ROW_TIERS[rows[i].key]
      H.notNil(entry, "tier entry for " .. rows[i].key)
      H.isTrue(entry and valid[entry.tier], "valid tier for " .. rows[i].key)
    end
    for key, entry in pairs(D.ROW_TIERS) do
      H.isTrue(valid[entry.tier], "valid tier for table key " .. key)
    end
  end)

  H.it("urgent flag marks log full, crowded, repair and They need only (ruling 4)", function()
    local urgent = {}
    for key, entry in pairs(D.ROW_TIERS) do
      if entry.urgent then
        urgent[#urgent + 1] = key
      end
    end
    table.sort(urgent)
    H.eq(table.concat(urgent, ","), "crowd,logFull,partyNeed,repair")
    for key, entry in pairs(D.ROW_TIERS) do
      if entry.urgent then
        H.eq(entry.tier, "info", key .. " is urgent, so it must be an info row")
      end
    end
  end)
end)

-- 0.17.11 slice S2: the collapsible Info footer.
H.describe("0.17.11 Info footer summary (S2)", function()
  local function infoRow(key, count, text)
    return { key = key, tier = "info", home = "info", text = text or (key .. " line"), count = count }
  end
  local function nine()
    return {
      infoRow("later", 1), infoRow("away", 1), infoRow("train"), infoRow("bind"), infoRow("vendor"),
      infoRow("classQuests", 2), infoRow("mount"), infoRow("party", 2), infoRow("skipped", 1),
    }
  end
  -- 0.17.27: summary words carry colour codes; plain() is what shows.
  local function plain(s)
    return (s:gsub("|cff%x%x%x%x%x%x", ""):gsub("|r", ""))
  end
  local function visible(s)
    local _, n = plain(s):gsub("[^\128-\191]", "")
    return n
  end

  H.it("0 Info rows: no summary lines (Now and Soon rows are ignored)", function()
    H.eq(#D.infoSummary({}, 238), 0)
    local rows = { { key = "next", tier = "soon", text = "Turn in X" }, { key = "repair", tier = "soon", home = "info", urgent = true, text = "Repair: 40%" } }
    H.eq(#D.infoSummary(rows, 238), 0)
  end)

  H.it("1 Info row: its short word and count", function()
    local out = D.infoSummary({ infoRow("later", 1) }, 238)
    H.eq(#out, 1)
    H.eq(plain(out[1]), "Later 1")
    -- A row with no short word shows its first line.
    out = D.infoSummary({ infoRow("custom", nil, "First line\nsecond") }, 238)
    H.eq(out[1], "First line")
  end)

  H.it("9 Info rows at the default width: two lines, every row named", function()
    local out = D.infoSummary(nine(), 238)
    H.eq(#out, 2)
    H.eq(plain(out[1]), "Later 1 · Away 1 · Train · Hearth · Vendor")
    H.eq(plain(out[2]), "Class 2 · Mount · Party 2 · Skipped 1")
  end)

  H.it("truncates to two lines; line two ends with +N for the rest", function()
    local width = 110
    local maxChars = math.floor(width / D.INFO_CHAR_PX)
    local out = D.infoSummary(nine(), width)
    H.eq(#out, 2)
    local left = tonumber(out[2]:match("  %+(%d+)$"))
    H.notNil(left, "line two ends with +N: " .. out[2])
    local shown = 0
    for i = 1, 2 do
      H.isTrue(visible(out[i]) <= maxChars, "line " .. i .. " fits: " .. out[i])
      local body = out[i]:gsub("  %+%d+$", "")
      local _, seps = body:gsub(" · ", "")
      shown = shown + seps + 1
    end
    H.eq(shown + left, 9, "shown plus +N is every row")
    -- Negative control: wide enough, no +N.
    H.isNil(D.infoSummary(nine(), 600)[1]:match("%+%d+$"))
  end)

  H.it("busy level 35 collapsed: at most 14 rows, urgent rows still in Soon", function()
    local result = busyResult()
    local rows = D.windowModel(result, busyWorld(), {
      guide = guide, showNext = true, progress = busyProgress(), infoCollapsed = true, infoWidth = 238,
    })
    H.isTrue(#rows <= 14, "rows collapsed: " .. #rows)
    local r = byKey(rows)
    for _, key in ipairs({ "logFull", "crowd", "repair" }) do
      H.notNil(r[key], key .. " kept")
      H.eq(r[key].tier, "soon", key)
    end
    for _, key in ipairs({ "later", "away", "train", "bind", "vendor", "classQuests", "mount", "skipped" }) do
      H.isNil(r[key], key .. " folded into the summary")
    end
    local summary = {}
    for i = 1, #rows do
      if rows[i].key == "infoSummary" then
        summary[#summary + 1] = rows[i]
      end
    end
    H.isTrue(#summary >= 1 and #summary <= 2, "one or two summary rows")
    H.eq(summary[1].tier, "info")
    H.isTrue(plain(summary[1].text):find("Later 1", 1, true) == 1, summary[1].text)
    -- The hover detail holds every Info line in full.
    local detail = table.concat(summary[1].detail, "\n")
    H.isTrue(detail:find(D.laterHint(result.later), 1, true) ~= nil, "later in detail")
    H.isTrue(detail:find(D.awayHint(result.away), 1, true) ~= nil, "away in detail")
    H.isTrue(detail:find("Food: 4 left", 1, true) ~= nil, "vendor in detail")
    -- Negative control: expanded, the busy fixture is 20 rows.
    H.eq(#D.windowModel(result, busyWorld(), { guide = guide, showNext = true, progress = busyProgress() }), 20)
  end)

  H.it("full group collapsed: Party N in the summary, They need stays in Soon", function()
    local result = busyResult()
    result.party = {
      "Anna: Raptor Hunting", "Bert: Tiger Mastery", "Shared: Raptor Hunting", "They need: Investigate the Camp",
    }
    local r = byKey(D.windowModel(result, busyWorld(), { guide = guide, showNext = true, infoCollapsed = true, infoWidth = 238 }))
    H.eq(r.partyNeed.tier, "soon")
    H.isNil(r.party)
    local all = {}
    for _, row in ipairs(D.windowModel(result, busyWorld(), { guide = guide, showNext = true, infoCollapsed = true, infoWidth = 238 })) do
      if row.key == "infoSummary" then
        all[#all + 1] = row.text
      end
    end
    H.isTrue(table.concat(all, " "):find("Party 2", 1, true) ~= nil, table.concat(all, " | "))
  end)
end)

-- 0.17.12 slice S3 (ruling 5): lists never drop silently. A list row shows
-- the first items plus "+N"; its detail is the full list (hover tooltip).
H.describe("0.17.12 overflow counts and hover detail (S3)", function()
  local function pickups(n)
    local out = {}
    for i = 1, n do
      -- Synthetic ids (no DB row): 504 is a real elite quest, and an
      -- elite pick-up carries "(Elite: group suggested)" since 0.17.53.
      out[i] = { id = "p" .. i, kind = "accept", quest = 990500 + i, title = "Pickup " .. i }
    end
    return out
  end

  -- The first item of `want` missing from `detail`, or nil when every one
  -- is there. This is the check the cases below rely on.
  local function missing(detail, want)
    local have = {}
    for i = 1, #(detail or {}) do
      have[detail[i]] = true
    end
    for i = 1, #want do
      if not have[want[i]] then
        return want[i]
      end
    end
    return nil
  end

  local function titles(n)
    local out = {}
    for i = 1, n do
      out[i] = "Pickup " .. i
    end
    return out
  end

  local function model(result)
    return byKey(D.windowModel(result, busyWorld(), { guide = guide, showNext = true }))
  end

  H.it("0 pick-ups: no Pick up row and an empty hint", function()
    local result = busyResult()
    result.pickups = {}
    H.eq(D.pickupHint(result.pickups), "")
    H.isNil(model(result).pickups)
  end)

  H.it("3 pick-ups: all named, no +N, detail lists all 3", function()
    local result = busyResult()
    result.pickups = pickups(3)
    local row = model(result).pickups
    H.eq(row.label, "Pick up")
    H.eq(row.text, "Pickup 1 · Pickup 2 · Pickup 3")
    H.isNil(row.text:find("+", 1, true), "no +N when nothing is hidden")
    H.eq(row.count, 3)
    H.eq(#row.detail, 3)
    H.isNil(missing(row.detail, titles(3)))
  end)

  H.it("8 pick-ups: first 3 plus +5, count 8, detail lists all 8", function()
    local result = busyResult()
    result.pickups = pickups(8)
    local row = model(result).pickups
    H.eq(row.text, "Pickup 1 · Pickup 2 · Pickup 3  +5")
    H.eq(row.count, 8)
    H.eq(row.shown, 3)
    H.eq(#row.detail, 8)
    H.isNil(missing(row.detail, titles(8)))
    H.eq(D.rowTipTitle(row), "Pick up (8)")
    local text, detail = D.pickupHint(result.pickups)
    H.eq(text, "Pick up: Pickup 1 · Pickup 2 · Pickup 3  +5")
    H.eq(#detail, 8)
  end)

  H.it("4 targets: first 3 plus +1, detail lists all 4", function()
    local result = busyResult()
    result.targets = { { name = "A" }, { name = "B" }, { name = "C" }, { name = "D" } }
    local row = model(result).targets
    H.eq(row.label, "Targets")
    H.eq(row.text, "A, B, C  +1")
    H.eq(row.count, 4)
    H.isNil(missing(row.detail, { "A", "B", "C", "D" }))
    -- The busy fixture's two targets fit: no +N.
    H.eq(model(busyResult()).targets.text, "Stranglethorn Raptor, Lashtail Raptor")
  end)

  H.it("Later, Away and class quests show +N and list the rest", function()
    local result = busyResult()
    result.later = {
      { id = "l1", kind = "accept", quest = 205, title = "The Green Hills", readyAt = 37 },
      { id = "l2", kind = "accept", quest = 207, title = "Raptor Mastery", readyAt = 38 },
      { id = "l3", kind = "accept", quest = 990208, title = "Big Game Hunter", readyAt = 40 }, -- 208 is elite
    }
    result.away = {
      { id = "a1", kind = "turnin", quest = 206, title = "Deliver the Thread", where = { map = "Duskwood" } },
      { id = "a2", kind = "turnin", quest = 209, title = "Old Letters", where = { map = "Wetlands" } },
    }
    result.classQuests = {
      lines = { "Class quest available: A in B", "Class quest available: C in D" },
      all = { "Class quest available: A in B", "Class quest available: C in D",
        "Class quest available: E in F", "Class quest available: G in H" },
    }
    local r = model(result)
    H.eq(r.later.text, "Later (37): The Green Hills  +2")
    H.eq(r.later.count, 3)
    H.isNil(missing(r.later.detail, { "The Green Hills (37)", "Raptor Mastery (38)", "Big Game Hunter (40)" }))
    H.eq(r.away.text, "Out of the way: Deliver the Thread (Duskwood)  +1")
    H.isNil(missing(r.away.detail, { "Deliver the Thread (Duskwood)", "Old Letters (Wetlands)" }))
    H.eq(r.classQuests.text, "Class quest available: A in B\nClass quest available: C in D  +2")
    H.eq(r.classQuests.count, 4)
    H.isNil(missing(r.classQuests.detail, result.classQuests.all))
    -- A single item has no +N.
    H.eq(model(busyResult()).later.text, "Later (37): The Green Hills")
  end)

  H.it("the collapsed footer's detail keeps the items behind +N", function()
    local result = busyResult()
    result.later = {
      { id = "l1", kind = "accept", quest = 205, title = "The Green Hills", readyAt = 37 },
      { id = "l2", kind = "accept", quest = 207, title = "Raptor Mastery", readyAt = 38 },
    }
    local rows = D.windowModel(result, busyWorld(), { guide = guide, showNext = true, infoCollapsed = true, infoWidth = 238 })
    local detail
    for i = 1, #rows do
      if rows[i].key == "infoSummary" then
        detail = table.concat(rows[i].detail, "\n")
      end
    end
    H.notNil(detail, "summary row")
    H.isTrue(detail:find("Raptor Mastery (38)", 1, true) ~= nil, detail)
  end)

  H.it("Planner.classLines caps the lines but returns every offer in all", function()
    local offers = {}
    for i = 1, 5 do
      offers[i] = { quest = 600 + i, qlevel = 20 - i, title = "Class " .. i, where = { map = "Zone " .. i } }
    end
    local lines, steps, all = ns.Planner.classLines(offers)
    H.eq(#lines, ns.Planner.CLASS_LINE_LIMIT)
    H.eq(#steps, 5)
    H.eq(#all, 5)
    H.eq(all[5], "Class quest available: Class 5 in Zone 5")
  end)

  H.it("negative control: the checks fail when items are dropped", function()
    local result = busyResult()
    result.pickups = pickups(8)
    local row = model(result).pickups
    -- A detail missing one pick-up is caught.
    local dropped = {}
    for i = 1, #row.detail - 1 do
      dropped[i] = row.detail[i]
    end
    H.eq(missing(dropped, titles(8)), "Pickup 8")
    -- The pre-S3 text (three names, nothing more) does not pass the 8 case.
    local old = "Pickup 1 · Pickup 2 · Pickup 3"
    H.isFalse(old == row.text, "the old silent-drop text must not match")
    H.isNil(old:find("+5", 1, true))
  end)
end)

-- 0.17.13 slice S4, ruling 6: objectives for the current step only, and a
-- Coexist toggle (showObjectives) that drops the row from the model.
H.describe("0.17.13 objectives toggle (S4)", function()
  local function count(rows, key)
    local n = 0
    for i = 1, #rows do
      if rows[i].key == key then
        n = n + 1
      end
    end
    return n
  end

  -- The next step is also an open log quest with objectives of its own.
  local function busyWithNextOnLog()
    local result, world = busyResult(), busyWorld()
    result.next = { id = "n1", kind = "complete", quest = 195, title = "Tiger Mastery" }
    world.onQuest[195] = {
      objectives = { { text = "Young Stranglethorn Tiger slain: 2/10", numFulfilled = 2, numRequired = 10, finished = false } },
    }
    return result, world
  end

  H.it("on (and by default): one objectives row, the current step's", function()
    local result, world = busyWithNextOnLog()
    for _, flag in ipairs({ true, "unset" }) do
      local opts = { guide = guide, showNext = true, progress = busyProgress() }
      if flag ~= "unset" then
        opts.showObjectives = flag
      end
      local rows = D.windowModel(result, world, opts)
      H.eq(count(rows, "objectives"), 1, tostring(flag))
      local r = byKey(rows)
      H.isTrue(r.objectives.step == result.current, "current step's row")
      H.eq(r.objectives.text, D.objectivesText(result.current, world))
      H.isNil(r.objectives.text:find("Tiger", 1, true), "no objectives for the next step")
    end
  end)

  H.it("off: the objectives row is gone and every other row stays", function()
    local result, world = busyWithNextOnLog()
    local on = D.windowModel(result, world, { guide = guide, showNext = true, progress = busyProgress() })
    local off = D.windowModel(result, world, { guide = guide, showNext = true, progress = busyProgress(), showObjectives = false })
    H.eq(count(off, "objectives"), 0)
    H.eq(#off, #on - 1)
    H.eq(keysOf(off), (keysOf(on):gsub("objectives,", "")))
  end)
end)

-- 0.17.27: Info rows are a colour-coded list. Each Info key has a colour
-- in ROW_TIERS; the collapsed summary paints each word in it.
H.describe("0.17.27 colour-coded Info rows", function()
  local function plain(s)
    return (s:gsub("|cff%x%x%x%x%x%x", ""):gsub("|r", ""))
  end

  H.it("every non-urgent info key has a 6-digit hex colour", function()
    local n = 0
    for key, entry in pairs(D.ROW_TIERS) do
      if entry.tier == "info" and not entry.urgent then
        n = n + 1
        H.isTrue(type(entry.color) == "string" and entry.color:match("^%x%x%x%x%x%x$") ~= nil, "colour for " .. key)
        H.notNil(D.rowRGB(key), "rowRGB for " .. key)
      end
    end
    H.isTrue(n >= 12, "info keys checked: " .. n)
    -- Every Info row the busy plus party fixture emits has one.
    local result = busyResult()
    result.party = { "Anna: Raptor Hunting" }
    local seen = 0
    for _, row in ipairs(D.windowModel(result, busyWorld(), { guide = guide, progress = busyProgress() })) do
      if row.tier == "info" then
        seen = seen + 1
        H.notNil(D.rowRGB(row.key), "emitted info row " .. row.key .. " has a colour")
      end
    end
    H.isTrue(seen >= 9, "info rows emitted: " .. seen)
    -- Negative controls: no table row, or an urgent row, has no colour.
    H.isNil(D.rowRGB("noSuchRow"))
    H.isNil(D.rowRGB("logFull"), "urgent rows render orange in Soon")
  end)

  H.it("rowRGB reads the hex as 0 to 1 components", function()
    local rgb = D.rowRGB("bind")
    local hex = string.format("%02x%02x%02x",
      math.floor(rgb[1] * 255 + 0.5), math.floor(rgb[2] * 255 + 0.5), math.floor(rgb[3] * 255 + 0.5))
    H.eq(hex, D.ROW_TIERS.bind.color)
  end)

  H.it("a crafted Away lead is its own key and colour; a plain one stays away", function()
    local result = busyResult()
    H.eq(D.awayKey(result.away), "away")
    result.away = { { id = "c1", kind = "complete", quest = 1203, title = "Crafted test", where = { map = "Barrens" } } }
    H.isTrue(ns.QuestDB.isCraftedObjective(1203), "fixture quest is crafted")
    H.eq(D.awayKey(result.away), "crafted")
    local r = byKey(D.windowModel(result, busyWorld(), { guide = guide }))
    H.notNil(r.crafted, "crafted row")
    H.isNil(r.away)
    H.isTrue(r.crafted.text:find("Needs crafted item", 1, true) == 1, r.crafted.text)
    H.isTrue(D.ROW_TIERS.crafted.color ~= D.ROW_TIERS.away.color, "crafted stands out from away")
    H.eq(plain(D.infoSummary({ { key = "crafted", tier = "info", count = 1 } }, 238)[1]), "Away 1")
  end)

  H.it("summary words carry their row's colour; separators and +N stay plain", function()
    local rows = {
      { key = "later", tier = "info", count = 1 }, { key = "train", tier = "info" }, { key = "bind", tier = "info" },
    }
    local out = D.infoSummary(rows, 238)
    H.eq(#out, 1)
    H.eq(out[1], "|cff" .. D.ROW_TIERS.later.color .. "Later 1|r · |cff" .. D.ROW_TIERS.train.color
      .. "Train|r · |cff" .. D.ROW_TIERS.bind.color .. "Hearth|r")
    -- Truncated: "+N" follows the last |r, uncoloured.
    local many = {}
    for _, key in ipairs({ "later", "away", "train", "bind", "vendor", "classQuests", "mount", "party", "skipped" }) do
      many[#many + 1] = { key = key, tier = "info", count = 2 }
    end
    local cut = D.infoSummary(many, 110)
    H.isTrue(cut[2]:match("|r  %+%d+$") ~= nil, cut[2])
    -- Negative control: a row with no colour shows its first line unpainted.
    H.eq(D.infoSummary({ { key = "custom", tier = "info", text = "First line" } }, 238)[1], "First line")
  end)
end)
