-- 0.17.46: the absent-giver watch covers every NPC giver, and a giver the
-- data places at several spots is looked for spot by spot. Live case: a
-- level 15 human in Westfall on "Accept Of Mice and Milk" (Q93928) from
-- Mouse (N[6271], a wandering critter at 35.9,76.6 / 60.2,43.3 /
-- 32.5,71.8 / 51.8,53.9). The arrow sat at 7 yd on 60.2,43.3 with no
-- mouse there and the step never moved.
local H = arg.harness
local ns = TrueLevel
local C = ns.Compat
local A = ns.Availability
local QD = ns.QuestDB

local WESTFALL = 1436
local MICE = 93928 -- Of Mice and Milk, giver Mouse
local MOUSE = 6271
local MILITIA = 12 -- The People's Militia, Gryan Stoutmantle (one spot, 56.3,47.5)
local GRYAN = 234
local FOOTLOCKER = 138 -- Captain Sander's Hidden Treasure, an object start

local function human(x, y)
  return ns.Snapshot.fromTest({
    level = 15, class = "WARRIOR", race = "Human", faction = "Alliance",
    mapID = WESTFALL, x = x, y = y,
  })
end

local seen = {} -- unit token -> npc id the stub client shows
local busy = {} -- { dialogue = true } or { service = true }: a window is open
local reads = 0 -- how many times the watch read the units

-- Samples the watch every 2 s for `seconds` (clock from t0). No reset, so
-- a run carries the checked spots of the run before it.
local function dwell(step, w, seconds, t0)
  local saved = {}
  local stubs = {
    unitExists = function(u) return seen[u] ~= nil end,
    unitNpcId = function(u) return seen[u] end,
    unitName = function() return nil end,
    nameplateUnits = function()
      reads = reads + 1
      return seen.nameplate1 and { "nameplate1" } or {}
    end,
    dialogueOpen = function() return busy.dialogue == true end,
    serviceFrameOpen = function() return busy.service == true end,
    inCombat = function() return false end,
    unitIsDead = function() return false end,
    isGhost = function() return false end,
  }
  for k, v in pairs(stubs) do
    saved[k] = C[k]
    C[k] = v
  end
  local fired = false
  local ok, err = pcall(function()
    for t = t0 or 0, (t0 or 0) + seconds, 2 do
      if A.absentTick(step, w, t) then
        fired = true
      end
    end
  end)
  for k, v in pairs(saved) do
    C[k] = v
  end
  A.absentReset()
  if not ok then
    error(err, 0)
  end
  return fired
end

local function fresh()
  seen = {}
  busy = {}
  TrueLevelCharDB = { unavailable = {}, confirmed = {}, guides = {} }
  ns.charDB = TrueLevelCharDB
  A.resetSession()
end

local function atClock(t, fn)
  local prev = _G.MockNow
  _G.MockNow = t
  local ok, err = pcall(fn)
  _G.MockNow = prev
  if not ok then
    error(err, 0)
  end
end

H.describe("0.17.46: a several-spot giver is looked for spot by spot", function()
  H.it("Mouse: the data has four Westfall spots and the step starts at the nearest", function()
    local spots = QD.starterSpots(MICE, human(60.2, 43.3))
    H.eq(#spots, 4)
    local step = QD.makeStep("accept", MICE, human(60.0, 43.5))
    H.eq(step.where.x, 60.2)
    H.eq(step.where.y, 43.3)
    H.eq(step.where.npc, "Mouse")
  end)

  H.it("a miss at 60.2,43.3 checks that spot and moves the step to 51.8,53.9; four misses set it aside", function()
    fresh()
    atClock(10, function()
      local w = human(60.1, 43.4)
      local step = QD.makeStep("accept", MICE, w)
      H.isFalse(dwell(step, w, A.ABSENT_STATIC_SECONDS - 6), "short of the dwell")
      H.isNil(A.spotCheck(MICE))
      H.isTrue(dwell(step, w, A.ABSENT_STATIC_SECONDS + 2), "a full dwell asks for a re-plan")
      H.isNil(A.getMark(MICE), "one empty spot of four does not set the pickup aside")
      H.isNil(A.pickupBlocked(MICE, w))
      local c = A.spotCheck(MICE)
      H.eq(c.count, 1)
      H.eq(c.total, 4)
      local why = A.formatNoDialogue()
      H.isTrue(why[1]:find("was not at 1 of its 4 spots", 1, true) ~= nil, why[1])

      local moved = A.repointGiver(step, w)
      H.isTrue(moved ~= step, "a copy")
      H.eq(step.where.x, 60.2, "the original step is not changed")
      H.eq(moved.where.x, 51.8)
      H.eq(moved.where.y, 53.9)
      H.eq(moved.where.npc, "Mouse")
      H.eq(moved.where.npcId, MOUSE)
      H.eq(moved.id, step.id)

      -- Walk to each next spot in turn and miss there too.
      local visited = { [60.2] = true }
      local t = 100
      for i = 1, 3 do
        H.isNil(visited[moved.where.x], "a new spot each time")
        visited[moved.where.x] = true
        local here = human(moved.where.x, moved.where.y)
        H.isTrue(dwell(moved, here, A.ABSENT_STATIC_SECONDS + 2, t))
        t = t + 100
        if i < 3 then
          H.isNil(A.getMark(MICE), "spot " .. (i + 1) .. " of 4")
          moved = A.repointGiver(moved, here)
        end
      end
      local mark = A.getMark(MICE)
      H.eq(mark and mark.via, "absent")
      H.eq(mark and mark.spots, 4)
      H.eq(A.pickupBlocked(MICE, human(32.5, 71.8)), "not-offered")
      H.isNil(TrueLevelCharDB.unavailable[MICE], "session only")
      why = A.formatNoDialogue()
      H.isTrue(why[1]:find("Mouse was not at any of its 4 spots", 1, true) ~= nil, why[1])
    end)
  end)

  H.it("seeing the giver drops the checked spots and the mark, whatever the current step", function()
    fresh()
    atClock(10, function()
      local w = human(60.1, 43.4)
      local step = QD.makeStep("accept", MICE, w)
      H.isTrue(dwell(step, w, A.ABSENT_STATIC_SECONDS + 2))
      H.isTrue(A.spotCheck(MICE) ~= nil)
      seen = { mouseover = MOUSE }
      H.isTrue(dwell(nil, w, 0), "the drop asks for a re-plan")
      H.isNil(A.spotCheck(MICE))
      H.eq(A.repointGiver(step, w), step, "back to the nearest spot")
    end)
  end)

  H.it("checked spots lapse after ABSENT_TTL and clear on a zone change", function()
    fresh()
    local w = human(60.1, 43.4)
    local step = QD.makeStep("accept", MICE, w)
    atClock(10, function()
      H.isTrue(dwell(step, w, A.ABSENT_STATIC_SECONDS + 2))
    end)
    atClock(10 + A.ABSENT_STATIC_SECONDS + A.ABSENT_TTL + 5, function()
      H.isNil(A.spotCheck(MICE))
    end)
    atClock(10, function()
      H.isTrue(dwell(step, w, A.ABSENT_STATIC_SECONDS + 2))
      ns.Events.handlers.ZONE_CHANGED_NEW_AREA()
      H.isNil(A.spotCheck(MICE))
    end)
  end)
end)

H.describe("0.17.46: ordinary givers and the guards", function()
  H.it("a one-spot ordinary giver is set aside after ABSENT_STATIC_SECONDS, not sooner", function()
    fresh()
    atClock(10, function()
      local w = human(56.2, 47.4)
      local step = QD.makeStep("accept", MILITIA, w)
      H.eq(#QD.starterSpots(MILITIA, w), 1)
      H.isFalse(dwell(step, w, A.ABSENT_STATIC_SECONDS - 6))
      H.isNil(A.getMark(MILITIA))
      H.isTrue(dwell(step, w, A.ABSENT_STATIC_SECONDS + 2))
      local mark = A.getMark(MILITIA)
      H.eq(mark and mark.via, "absent")
      H.eq(mark and mark.npc, GRYAN)
      H.isNil(mark and mark.spots)
      H.isTrue(A.formatNoDialogue()[1]:find("was not at the spot", 1, true) ~= nil)
    end)
  end)

  H.it("a present giver is never marked: nameplate, target, mouseover or the NPC you talk to", function()
    for _, unit in ipairs({ "nameplate1", "target", "mouseover", "npc" }) do
      fresh()
      seen = { [unit] = GRYAN }
      local w = human(56.2, 47.4)
      H.isFalse(dwell(QD.makeStep("accept", MILITIA, w), w, 300), unit)
      H.isNil(A.getMark(MILITIA), unit)
      seen = { [unit] = MOUSE }
      local m = human(60.1, 43.4)
      H.isFalse(dwell(QD.makeStep("accept", MICE, m), m, 300), unit)
      H.isNil(A.spotCheck(MICE), unit)
    end
  end)

  H.it("negative control: an object start is never watched", function()
    fresh()
    local w = human(25.9, 47.8)
    local step = QD.makeStep("accept", FOOTLOCKER, w)
    H.isTrue(step ~= nil and step.where ~= nil)
    H.isFalse(dwell(step, w, 300))
    H.isNil(A.getMark(FOOTLOCKER))
    H.isNil(A.absentState())
  end)

  H.it("negative control: waiting away from the spot checks nothing", function()
    fresh()
    local w = human(45.0, 60.0)
    local step = QD.makeStep("accept", MICE, human(60.1, 43.4))
    H.isFalse(dwell(step, w, 300))
    H.isNil(A.spotCheck(MICE))
    H.isNil(A.getMark(MICE))
  end)
end)

-- 0.17.46 review round: err toward not marking, and exit cheap.
H.describe("0.17.46: the watch errs toward not marking", function()
  H.it("negative control: no ordinary giver is marked or checked at 20 s, one spot or several", function()
    fresh()
    local g = human(56.2, 47.4)
    H.isFalse(dwell(QD.makeStep("accept", MILITIA, g), g, A.ABSENT_SECONDS + 10))
    H.isNil(A.getMark(MILITIA))
    local m = human(60.1, 43.4)
    H.isFalse(dwell(QD.makeStep("accept", MICE, m), m, A.ABSENT_SECONDS + 10))
    H.isNil(A.spotCheck(MICE), "a several-spot giver also waits ABSENT_STATIC_SECONDS per spot")
  end)

  H.it("negative control: dwell pauses while a gossip, quest or merchant window is open", function()
    for _, kind in ipairs({ "dialogue", "service" }) do
      fresh()
      busy = { [kind] = true }
      local g = human(56.2, 47.4)
      H.isFalse(dwell(QD.makeStep("accept", MILITIA, g), g, 300), kind)
      H.isNil(A.getMark(MILITIA), kind)
      local m = human(60.1, 43.4)
      H.isFalse(dwell(QD.makeStep("accept", MICE, m), m, 300), kind)
      H.isNil(A.spotCheck(MICE), kind)
    end
  end)

  H.it("a step point near no data spot checks the spot nearest it and moves on, not set aside", function()
    fresh()
    atClock(10, function()
      local m = human(60.1, 43.4)
      local step = QD.makeStep("accept", MICE, m)
      local off = {}
      for k, v in pairs(step) do
        off[k] = v
      end
      off.where = {}
      for k, v in pairs(step.where) do
        off.where[k] = v
      end
      off.where.x = 57.5 -- a guide's own coords, well over 30 yd from every spot
      local w = human(57.5, 43.3)
      H.isTrue(dwell(off, w, A.ABSENT_STATIC_SECONDS + 2))
      H.isNil(A.getMark(MICE), "one dwell does not set a four-spot giver aside")
      local c = A.spotCheck(MICE)
      H.eq(c and c.count, 1)
      local moved = A.repointGiver(off, w)
      H.isTrue(moved.where.x ~= 60.2, "60.2,43.3 (nearest the step point) is the checked one")
      H.isTrue(moved.where.x ~= 57.5, "pointed at a data spot")
    end)
  end)

  H.it("no unit read while nothing is marked and no accept step is near", function()
    fresh()
    reads = 0
    local w = human(45.0, 60.0)
    dwell(nil, w, 20)
    dwell(QD.makeStep("accept", MICE, human(60.1, 43.4)), w, 20)
    H.eq(reads, 0, "cheap exit before visibleNpcs")
    -- Control: a checked spot makes every sample read the units.
    local m = human(60.1, 43.4)
    H.isTrue(dwell(QD.makeStep("accept", MICE, m), m, A.ABSENT_STATIC_SECONDS + 2))
    reads = 0
    dwell(nil, w, 20)
    H.isTrue(reads > 0, "a checked spot is looked for on every sample")
  end)
end)
