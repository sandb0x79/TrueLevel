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
    H.eq(r.targets.label .. ": " .. r.targets.text, ns.Targeting.line(result.targets))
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
