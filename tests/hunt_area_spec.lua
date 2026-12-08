-- Gregg in game: Panther Mastery (192), "Shadowmaw Panther slain 7/10",
-- standing at Stranglethorn 38.7, 38.8 where he had killed several
-- panthers. The arrow read "Hunting: ..." and pointed 123 yd away at the
-- DB spawn 37.6, 36.4 instead of keeping him where the panthers are.
-- Real DB rows (Q[192], N[684]) and Stranglethorn's real map bounds.
local H = arg.harness
local ns = TrueLevel
local root = _G.TrueLevelRoot or "."

local STV = 1434
local QUEST = 192
local HERE = { 38.7, 38.8 }

-- DB/MapBounds.lua B[1434] = { 0, left, right, top, bottom } (world yards).
local function realBounds(fn)
  local saved = C_Map.GetWorldPosFromMapPos
  local b = { 2220.8333, -4160.4165, -11168.75, -15422.916 }
  C_Map.GetWorldPosFromMapPos = function(mapID, pos)
    if mapID ~= STV then
      return saved(mapID, pos)
    end
    local fx, fy
    if pos.GetXY then
      fx, fy = pos:GetXY()
    else
      fx, fy = pos.x, pos.y
    end
    return 0, { x = b[3] + fy * (b[4] - b[3]), y = b[1] + fx * (b[2] - b[1]) }
  end
  local ok, err = pcall(fn)
  C_Map.GetWorldPosFromMapPos = saved
  if not ok then
    error(err, 0)
  end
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

local function fakeFrame()
  local f = { shown = true }
  function f:IsShown()
    return self.shown
  end
  function f:Show()
    self.shown = true
  end
  function f:Hide()
    self.shown = false
  end
  return f
end

local function standAt(x, y)
  _G.MockPlayer = {
    level = 36,
    class = "WARRIOR",
    race = "Human",
    faction = "Alliance",
    mapID = STV,
    bestMapID = STV,
    facing = 0,
    mapPositions = { [STV] = { x / 100, y / 100 } },
  }
end

local function logQuest(have)
  return {
    [QUEST] = {
      complete = false,
      objectives = {
        { type = "monster", text = "Shadowmaw Panther slain: " .. have .. "/10", finished = false,
          numFulfilled = have, numRequired = 10 },
      },
    },
  }
end

local function worldAt(x, y, have)
  return { level = 36, mapID = STV, x = x, y = y, onQuest = logQuest(have), completed = {} }
end

-- The guide step a30-mastery-192-c, shaped by Areas as a resolve does.
local function pantherStep(w)
  local s = { id = "a30-mastery-192-c", kind = "complete", quest = QUEST,
    where = { mapID = STV, x = 39.5, y = 37.2 } }
  return ns.Areas.applyToStep(s, w)
end

-- Real DB, fresh account store, fresh Arrow; everything restored afterwards.
local function with(fn)
  local saved = { Arrow = ns.Arrow, player = _G.MockPlayer, accountDB = ns.accountDB, now = _G.MockNow }
  ns.accountDB = { settings = { recorder = true } }
  ns.Recorder.invalidateSpots()
  _G.MockNow = 1000
  assert(loadfile(root .. "/UI/Arrow.lua"))()
  local A = ns.Arrow
  A.frame = fakeFrame()
  A.tex, A.dist, A.obj = fakeTex(), fakeText(), fakeText()
  A.useSheet = false
  local ok, err = pcall(realBounds, function()
    fn(A)
  end)
  ns.Arrow = saved.Arrow
  _G.MockPlayer = saved.player
  ns.accountDB = saved.accountDB
  ns.Recorder.invalidateSpots()
  _G.MockNow = saved.now
  if not ok then
    error(err, 0)
  end
end

local function yardsShown(A)
  return tonumber((A.dist.text or ""):match("(%d+) yd"))
end

-- One panther dies at (x, y): the recorder samples the spot, the arrow
-- marks spots near you, and the quest-log update re-resolves the step.
local function kill(A, x, y, have)
  standAt(x, y)
  ns.Recorder.onObjective(QUEST)
  A:onProgress(QUEST)
  local w = worldAt(x, y, have)
  A:update(pantherStep(w), w)
  A:tick()
end

-- Gregg's session: he enters at 38.7, 38.8 on 4/10 and kills three
-- panthers around where he stands, then stands at HERE again.
local function greggKills(A)
  standAt(HERE[1], HERE[2])
  local w = worldAt(HERE[1], HERE[2], 4)
  local step = pantherStep(w)
  H.isTrue(step.areaKind == "area", "an area step")
  A:update(step, w)
  A:tick()
  H.isTrue(step.inArea == true, "Gregg stands inside the area")
  kill(A, 38.7, 38.8, 5)
  kill(A, 38.2, 39.4, 6)
  kill(A, 39.0, 38.3, 7)
  standAt(HERE[1], HERE[2])
  A:tick()
end

H.describe("hunt area: Panther Mastery at Stranglethorn 38.7, 38.8 (real DB)", function()
  H.it("the DB knows only four Shadowmaw Panther spawns, none where Gregg stands", function()
    local row = ns._QD.N[684]
    H.eq(row[1], "Shadowmaw Panther")
    H.eq(#row[2][1][2], 4)
  end)

  H.it("negative control: before any kill, quiet aims at the nearest DB spawn, 124 yd", function()
    with(function(A)
      standAt(HERE[1], HERE[2])
      local w = worldAt(HERE[1], HERE[2], 4)
      A:update(pantherStep(w), w)
      A:tick()
      H.eq(A.obj.text, "Hunting: Shadowmaw Panther slain 4/10")
      H.eq(yardsShown(A), 124, "37.6, 36.4 on Stranglethorn's real bounds")
      H.eq(A.tex.alpha, 1)
    end)
  end)

  H.it("kills here keep the arrow here: no aim at a spawn 124 yd away", function()
    with(function(A)
      greggKills(A)
      -- The kills did check every spot near him (learned ones included).
      H.eq(#ns.Recorder.learnedSpots(QUEST), 3, "three learned spots")
      H.eq(A.obj.text, "Hunting: Shadowmaw Panther slain 7/10", "the Hunting line")
      H.eq(yardsShown(A), nil, "no far aim (showed " .. tostring(A.dist.text) .. ")")
      H.isTrue(A.tex.alpha < 1, "the faded in-area hold")
    end)
  end)

  H.it("wandering off the hot spot inside the area points back at it", function()
    with(function(A)
      greggKills(A)
      -- 40.5, 38.8: about 120 yd east of the last kill, still inside the circle.
      standAt(40.5, 38.8)
      A:tick()
      local yd = yardsShown(A)
      H.isTrue(yd ~= nil and yd > A.HOT_YARDS and yd < 130, "aims back at the hot spot: " .. tostring(A.dist.text))
      H.eq(A.tex.alpha, 1)
      H.eq(A.obj.text, "Hunting: Shadowmaw Panther slain 7/10")
    end)
  end)

  H.it("exhausted: a minute of hunting with no kill moves him on", function()
    with(function(A)
      greggKills(A)
      _G.MockNow = _G.MockNow + A.NUDGE_SECONDS - 1
      A:tick()
      H.eq(yardsShown(A), nil, "still held just before the nudge")
      _G.MockNow = _G.MockNow + 2
      A:tick()
      H.eq(A.obj.text, "Shadowmaw Panther", "the nudge names the next spot")
      H.eq(yardsShown(A), 124, "the nearest unchecked spawn")
      -- A kill anywhere brings the hold back to that place.
      kill(A, HERE[1], HERE[2], 8)
      H.eq(yardsShown(A), nil, "held again after the next kill")
    end)
  end)

  H.it("leaving the area or a new step drops the hold", function()
    with(function(A)
      greggKills(A)
      standAt(60, 60)
      A:tick()
      standAt(HERE[1], HERE[2])
      A:tick()
      H.eq(yardsShown(A), 124, "re-entering starts without a hot spot")
      kill(A, HERE[1], HERE[2], 8)
      local w = worldAt(HERE[1], HERE[2], 8)
      local other = pantherStep(w)
      other.id = "another-step"
      A:update(other, w)
      A:tick()
      H.eq(yardsShown(A), 124, "the hot spot belongs to its step")
    end)
  end)
end)
