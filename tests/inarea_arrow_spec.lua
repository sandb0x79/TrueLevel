-- 0.16.4: in the objective area the arrow points at the nearest known spawn
-- of a still-open objective (yards over the target name) instead of a faded
-- "In area / In area". The candidate list is built once per resolve; a tick
-- only scans it, so it makes no Compat.worldPosFromMap call.
local H = arg.harness
local ns = TrueLevel
local root = _G.TrueLevelRoot or "."

local MAP = 1445 -- tests/wow_api.lua: linear, 4000 yd square
local QUEST = 900

-- One kill quest: Warrior (35) and Mystic (50, over the level cap), an
-- object objective (Troll Idol) and an item dropped by a Scavenger.
local function fakeDB(extraWarriorPts)
  local warrior = { { 40, 40 }, { 60, 60 } }
  for i = 1, #(extraWarriorPts or {}) do
    warrior[#warrior + 1] = extraWarriorPts[i]
  end
  local q = {}
  q[17] = { 101, 102 }
  q[18] = { 301 }
  q[19] = { 401 }
  return {
    Q = { [QUEST] = q },
    N = {
      [101] = { "Bloodscalp Warrior", { { MAP, warrior } } },
      [102] = { "Bloodscalp Mystic", { { MAP, { { 50, 70 } } } } },
      [103] = { "Bloodscalp Scavenger", { { MAP, { { 30, 70 } } } } },
    },
    O = { [301] = { "Troll Idol", { { MAP, { { 45, 50 } } } } } },
    I = { [401] = { { 103 } } },
    Lv = { [101] = 35, [102] = 50, [103] = 34 },
  }
end

local function fakeText()
  local t = { text = "" }
  function t:SetText(s)
    self.text = s or ""
  end
  return t
end

local function fakeTex()
  local t = { alpha = 1 }
  function t:SetAlpha(a)
    self.alpha = a
  end
  function t:SetTexCoord() end
  function t:SetRotation(r)
    self.rot = r
  end
  return t
end

-- A fresh Arrow with recording widgets, a fake DB and a counted
-- worldPosFromMap. Everything is restored, also when fn errors.
local function with(db, fn, settings)
  local saved = {
    QD = ns._QD,
    Arrow = ns.Arrow,
    player = _G.MockPlayer,
    wpm = ns.Compat.worldPosFromMap,
    accountDB = ns.accountDB,
    now = _G.MockNow,
    cleu = _G.CombatLogGetCurrentEventInfo,
  }
  ns._QD = db
  ns.accountDB = { settings = settings or {} }
  local chunk = assert(loadfile(root .. "/UI/Arrow.lua"))
  chunk()
  local A = ns.Arrow
  A.frame = {
    IsShown = function()
      return true
    end,
    Show = function() end,
    Hide = function() end,
  }
  A.tex, A.dist, A.obj = fakeTex(), fakeText(), fakeText()
  A.useSheet = false
  local calls = { n = 0 }
  local real = saved.wpm
  ns.Compat.worldPosFromMap = function(...)
    calls.n = calls.n + 1
    return real(...)
  end
  local ok, err = pcall(fn, A, calls)
  ns._QD = saved.QD
  ns.Arrow = saved.Arrow
  _G.MockPlayer = saved.player
  ns.Compat.worldPosFromMap = saved.wpm
  ns.accountDB = saved.accountDB
  _G.MockNow = saved.now
  _G.CombatLogGetCurrentEventInfo = saved.cleu
  if not ok then
    error(err, 0)
  end
end

local function standAt(x, y)
  _G.MockPlayer = {
    level = 34,
    class = "ROGUE",
    race = "Human",
    faction = "Alliance",
    mapID = MAP,
    bestMapID = MAP,
    facing = 0,
    mapPositions = { [MAP] = { x / 100, y / 100 } },
  }
end

local function world(onQuest)
  return { level = 34, mapID = MAP, x = 50, y = 50, onQuest = onQuest or {}, completed = {} }
end

-- A spread area step whose one circle covers the whole test camp.
local function areaStep()
  return {
    id = "q900-c",
    kind = "complete",
    quest = QUEST,
    area = { ns.Areas.packCluster(MAP, 50, 50, 30) },
    areaKind = "area",
    where = { mapID = MAP, x = 50, y = 50 },
  }
end

local function close(a, b, msg)
  H.isTrue(a ~= nil, (msg or "angle") .. " was nil")
  local d = ns.Util.normalizeAngle(a - b)
  H.isTrue(math.abs(d) < 0.01, (msg or "angle") .. " got " .. tostring(a) .. " want " .. tostring(b))
end

local OFFSET = ns.Util.ARROW_ART_OFFSET or 0

H.describe("0.16.4 in-area arrow points at the nearest open spawn", function()
  H.it("aims at the nearest spawn with yards over its name, and re-aims as you move", function()
    with(fakeDB(), function(A)
      local step = areaStep()
      standAt(41, 41)
      A:update(step, world())
      A:tick()
      H.isTrue(step.inArea, "the player stands inside the circle")
      H.eq(A.obj.text, "Bloodscalp Warrior")
      -- 1 map % = 40 yd on both axes: (40, 40) is sqrt(2) * 40 = 57 yd away.
      H.eq(A.dist.text, "57 yd")
      H.eq(A.tex.alpha, 1, "full alpha while a spawn is known")
      -- North-west of the player: bearing pi/4, facing 0.
      close(A.tex.rot, math.pi / 4 + OFFSET, "north-west")

      standAt(59, 59)
      A:tick()
      H.eq(A.obj.text, "Bloodscalp Warrior")
      H.eq(A.dist.text, "57 yd")
      close(A.tex.rot, -3 * math.pi / 4 + OFFSET, "south-east after moving")

      standAt(46, 50)
      A:tick()
      H.eq(A.obj.text, "Troll Idol", "objects count as targets")
      H.eq(A.dist.text, "40 yd")
    end)
  end)

  H.it("skips mobs over the level cap, like the circles and the Targets: line", function()
    with(fakeDB(), function(A)
      local step = areaStep()
      standAt(50, 69) -- one map % from the level 50 Mystic
      A:update(step, world())
      A:tick()
      H.neq(A.obj.text, "Bloodscalp Mystic")
      H.eq(A.obj.text, "Bloodscalp Warrior")
    end)
  end)

  H.it("only still-open objectives: a finished kill leaves the drop source", function()
    with(fakeDB(), function(A)
      local step = areaStep()
      standAt(41, 41)
      local w = world({
        [QUEST] = {
          complete = false,
          objectives = {
            { type = "monster", finished = true, numFulfilled = 8, numRequired = 8 },
            { type = "item", finished = false, numFulfilled = 1, numRequired = 5 },
          },
        },
      })
      A:update(step, w)
      A:tick()
      H.eq(A.obj.text, "Bloodscalp Scavenger")
      -- Negative control: with the log unknown the Warrior at (40, 40) wins.
      A:update(step, world())
      A:tick()
      H.eq(A.obj.text, "Bloodscalp Warrior")
    end)
  end)

  H.it("caps the list at IN_AREA_MAX, keeping the spawns nearest the player", function()
    local extra = {}
    for i = 1, 500 do
      extra[#extra + 1] = { 20 + (i % 50) * 0.5, 75 + math.floor(i / 50) * 0.5 }
    end
    with(fakeDB(extra), function(A, calls)
      H.eq(A.IN_AREA_MAX, 200)
      local step = areaStep()
      standAt(41, 41)
      A:update(step, world())
      A:tick()
      H.eq(#A.inAreaList.points, 200)
      H.eq(calls.n, 3, "the build makes exactly three client conversions, not one per point")
      -- Negative control: a per-candidate conversion would make more than 3.
      local before = calls.n
      for i = 1, #A.inAreaList.points do
        ns.Compat.worldPosFromMap(MAP, 50, 50)
      end
      H.isTrue(calls.n - before > 3, "negative control: per-candidate conversion counts " .. (calls.n - before))
      -- A second resolve on the same map reuses the session frame: 0 conversions.
      calls.n = 0
      A:update(step, world())
      A:tick()
      H.eq(calls.n, 0, "second resolve on the same map converts nothing")
      H.eq(#A.inAreaList.points, 200)
      H.eq(A.obj.text, "Bloodscalp Warrior", "the near spawn survives the cap")
      H.eq(A.dist.text, "57 yd")
    end)
    -- The data function on its own, nearest first.
    with(fakeDB(extra), function()
      local pts = ns.Areas.inAreaPoints(areaStep(), world(), MAP, 41, 41, 200)
      H.eq(#pts, 200)
      H.eq(pts[1].x, 40, "nearest point first")
      local all = ns.Areas.inAreaPoints(areaStep(), world(), MAP, 41, 41, nil)
      H.isTrue(#all > 500, "negative control: no cap keeps every point, got " .. #all)
    end)
  end)

  H.it("no known spawn: one faded In area label, not two", function()
    local db = fakeDB()
    db.N[101][2] = { { 1429, { { 40, 40 } } } } -- other map only
    db.N[102] = nil
    db.N[103] = nil
    db.O = {}
    with(db, function(A)
      local step = areaStep()
      standAt(41, 41)
      A:update(step, world())
      A:tick()
      H.isTrue(step.inArea)
      H.eq(A.tex.alpha, 0.22)
      H.eq(A.dist.text, "")
      H.eq(A.obj.text, "In area")
    end)
    with(db, function(A)
      local step = areaStep()
      standAt(41, 41)
      A:update(step, world())
      A:tick()
      H.eq(A.dist.text, "In area", "captions off: the label moves to the yards line")
      H.eq(A.obj.text, "")
    end, { showArrowObjective = false })
  end)

  H.it("a degenerate frame falls back to the faded In area label", function()
    with(fakeDB(), function(A)
      -- Collinear stub: world x and y both follow map x only, determinant 0.
      ns.Compat.worldPosFromMap = function(_, x)
        return 1, x * 10, x * 10
      end
      local step = areaStep()
      standAt(41, 41)
      A:update(step, world())
      A:tick()
      H.isTrue(step.inArea)
      H.eq(A.tex.alpha, 0.22)
      H.eq(A.obj.text, "In area")
    end)
  end)

  H.it("ticks make no worldPosFromMap call; the build and the travel arrow do", function()
    with(fakeDB(), function(A, calls)
      local step = areaStep()
      standAt(41, 41)
      A:update(step, world())
      calls.n = 0
      A:tick()
      H.isTrue(calls.n > 0, "negative control: the first in-area tick builds the list")
      for i = 1, 20 do
        standAt(41 + i * 0.5, 41 + i * 0.25)
        calls.n = 0
        A:tick()
        H.eq(calls.n, 0, "tick " .. i .. " called worldPosFromMap")
      end
      H.eq(A.obj.text, "Troll Idol", "re-aimed at a different spawn on the way")
      -- Negative control: outside the circle the travel arrow converts per tick.
      standAt(95, 95)
      calls.n = 0
      A:tick()
      H.isFalse(step.inArea and true or false)
      H.isTrue(calls.n > 0, "travel tick should use worldPosFromMap")
      -- A new resolve rebuilds once, then ticks are free again.
      standAt(41, 41)
      A:update(step, world())
      calls.n = 0
      A:tick()
      H.eq(calls.n, 0, "rebuilt from the session frame after update")
      calls.n = 0
      A:tick()
      H.eq(calls.n, 0)
    end)
  end)
end)

-- 0.16.8: a spot you walked within VISIT_YARDS of, or killed its mob near,
-- is skipped for RESPAWN_SECONDS. The DB only knows where mobs can spawn,
-- so a camp you just cleared must not keep the arrow.
H.describe("0.16.8 in-area arrow skips spots you already checked", function()
  H.it("a walked-by spot is skipped until its cooldown ends", function()
    with(fakeDB(), function(A, calls)
      _G.MockNow = 0
      H.eq(A.VISIT_YARDS, 25)
      H.eq(A.RESPAWN_SECONDS, 300)
      local step = areaStep()
      standAt(41, 41)
      A:update(step, world())
      A:tick()
      -- Negative control: unchecked, the Warrior at (40, 40) wins from here.
      H.eq(A.obj.text, "Bloodscalp Warrior")
      H.eq(A.dist.text, "57 yd", "57 yd is outside VISIT_YARDS, nothing marked")
      -- Walk to 17 yd of (40, 40): checked, the arrow moves on.
      standAt(40.3, 40.3)
      calls.n = 0
      A:tick()
      H.eq(calls.n, 0, "marking costs no client map conversion")
      H.eq(A.obj.text, "Troll Idol", "the checked spot is skipped")
      H.eq(A.tex.alpha, 1, "unchecked spots remain: full alpha")
      standAt(41, 41)
      A:tick()
      H.eq(A.obj.text, "Troll Idol", "still skipped after stepping back")
      -- One second before the end of the cooldown: still skipped.
      _G.MockNow = 299
      A:tick()
      H.eq(A.obj.text, "Troll Idol")
      -- Cooldown over: the spot is back.
      _G.MockNow = 301
      A:tick()
      H.eq(A.obj.text, "Bloodscalp Warrior", "expired cooldown restores the spot")
      H.eq(A.dist.text, "57 yd")
    end)
  end)

  H.it("checked spots survive a re-plan that rebuilds the list", function()
    with(fakeDB(), function(A)
      _G.MockNow = 0
      local step = areaStep()
      standAt(40.3, 40.3)
      A:update(step, world())
      A:tick()
      H.eq(A.obj.text, "Troll Idol")
      local oldList = A.inAreaList
      A:update(step, world())
      H.isNil(A.inAreaList, "update drops the list")
      standAt(41, 41)
      A:tick()
      H.isTrue(A.inAreaList ~= nil and A.inAreaList ~= oldList, "the list was rebuilt")
      H.eq(A.obj.text, "Troll Idol", "the checked spot is still skipped")
    end)
  end)

  H.it("every spot checked: faded, pointing at the one that comes back soonest", function()
    local db = fakeDB()
    db.N[101][2] = { { MAP, { { 40, 40 }, { 40.4, 40 } } } }
    db.N[102] = nil
    db.N[103] = nil
    db.O = {}
    with(db, function(A)
      _G.MockNow = 0
      local step = areaStep()
      standAt(39.5, 40) -- 20 yd from (40, 40), 36 yd from (40.4, 40)
      A:update(step, world())
      A:tick()
      H.eq(A.obj.text, "Bloodscalp Warrior")
      H.eq(A.dist.text, "36 yd", "(40, 40) checked, (40.4, 40) still open")
      H.eq(A.tex.alpha, 1)
      _G.MockNow = 100
      standAt(40.9, 40) -- 20 yd from (40.4, 40): now every spot is checked
      A:tick()
      H.eq(A.tex.alpha, A.ALL_CHECKED_ALPHA, "all checked: faded")
      H.eq(A.obj.text, "Bloodscalp Warrior", "still names a target, not In area")
      -- (40, 40) was checked at 0 and comes back first, though (40.4, 40)
      -- is nearer (20 yd): the negative control is the nearest pick.
      H.eq(A.dist.text, "36 yd", "points at the soonest cooldown, not the nearest")
      close(A.tex.rot, math.pi / 2 + OFFSET, "west, toward (40, 40)")
      -- That cooldown ends: full alpha again.
      _G.MockNow = 301
      A:tick()
      H.eq(A.tex.alpha, 1)
      H.eq(A.dist.text, "36 yd")
    end)
  end)

  H.it("a kill marks spots of that name near you checked", function()
    with(fakeDB(), function(A, calls)
      _G.MockNow = 0
      H.eq(A.KILL_YARDS, 40)
      local step = areaStep()
      standAt(41, 41)
      A:update(step, world())
      A:tick()
      H.eq(A.obj.text, "Bloodscalp Warrior")
      local event = {}
      _G.CombatLogGetCurrentEventInfo = function()
        return 0, event.sub, false, "Player-1", "Me", 0, 0, event.guid, event.name
      end
      -- The real handler from Core/Events.lua, loaded fresh; ns.Events and
      -- the event frame are put back so later specs see what they expect.
      local savedEvents, savedFrame, savedCreate = ns.Events, ns.eventFrame, CreateFrame
      CreateFrame = function()
        return { RegisterEvent = function() end, SetScript = function() end }
      end
      local okLoad, loadErr = pcall(function()
        assert(loadfile(root .. "/Core/Events.lua"))()
      end)
      local fire = ns.Events and ns.Events.handlers.COMBAT_LOG_EVENT_UNFILTERED
      ns.Events, ns.eventFrame, CreateFrame = savedEvents, savedFrame, savedCreate
      assert(okLoad, loadErr)
      H.isTrue(type(fire) == "function", "Events.lua has a COMBAT_LOG_EVENT_UNFILTERED handler")
      -- Negative controls: none of these mark anything.
      event.sub, event.guid, event.name = "PARTY_KILL", "Creature-0-1-2-3-101-0", "Bloodscalp Warrior"
      fire() -- 57 yd: outside KILL_YARDS
      event.sub, event.guid, event.name = "PARTY_KILL", "Creature-0-1-2-3-102-0", "Bloodscalp Mystic"
      standAt(40.6, 40.6) -- 34 yd from (40, 40): inside KILL_YARDS, outside VISIT_YARDS
      fire() -- another npc id
      event.sub, event.guid, event.name = "SPELL_DAMAGE", "Creature-0-1-2-3-101-0", "Bloodscalp Warrior"
      fire() -- not a death
      event.sub, event.guid, event.name = "UNIT_DIED", "Creature-0-1-2-3-101-0", "Bloodscalp Warrior"
      fire() -- a stranger's kill: UNIT_DIED marks nothing
      event.sub, event.guid, event.name = "PARTY_KILL", "Player-1-2", "Bloodscalp Warrior"
      fire() -- a player
      H.isNil(next(A.visited), "nothing marked by the negative controls")
      A:tick()
      H.eq(A.obj.text, "Bloodscalp Warrior")
      -- The real kill: the Warrior spot at 34 yd is checked.
      -- The localized destName is ignored: the npc id from the GUID matches.
      event.sub, event.guid, event.name = "PARTY_KILL", "Creature-0-1-2-3-101-0", "Guerrier Cranesang"
      calls.n = 0
      fire()
      H.eq(calls.n, 0, "the kill uses the session map frame")
      H.isTrue(next(A.visited) ~= nil, "the kill marked a spot")
      A:tick()
      H.eq(A.obj.text, "Troll Idol", "the killed mob's spot is skipped")
    end)
  end)

  H.it("a non-kill sub-event returns before the full combat log read", function()
    with(fakeDB(), function(A)
      local reads = 0
      local sub = "SPELL_DAMAGE"
      _G.CombatLogGetCurrentEventInfo = function()
        reads = reads + 1
        return 0, sub, false, "Player-1", "Me", 0, 0, "Creature-0-1-2-3-101-0", "x"
      end
      H.isNil(ns.Compat.combatLogKill())
      H.eq(reads, 1, "one read for a non-kill sub-event")
      sub, reads = "PARTY_KILL", 0
      H.eq(ns.Compat.combatLogKill(), 101)
      H.eq(reads, 2, "the kill reads the GUID too")
      H.isNil(ns.Compat.npcIdFromGuid("Pet-0-1-2-3-101-0"))
      H.isNil(ns.Compat.npcIdFromGuid("Player-1-2"))
    end)
  end)

  H.it("update wipes expired checked spots and keeps live ones", function()
    with(fakeDB(), function(A)
      _G.MockNow = 100
      A.visited.old = 50
      A.visited.edge = 100
      A.visited.live = 400
      A:update(areaStep(), world())
      H.isNil(A.visited.old)
      H.isNil(A.visited.edge)
      H.eq(A.visited.live, 400)
    end)
  end)
end)
