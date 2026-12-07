local H = arg.harness
local ns = TrueLevel
local wow = arg.wowapi

local function reset()
  wow.reset()
  TrueLevelAccountDB = { settings = { recorder = true }, recorder = ns.Recorder.defaults() }
  ns.accountDB = TrueLevelAccountDB
  ns.Recorder.resetThrottle()
  _G.MockNow = 100
  _G.MockPlayer = _G.MockPlayer or {}
  _G.MockPlayer.mapID = 1429
  _G.MockPlayer.x = 0.488
  _G.MockPlayer.y = 0.416
  _G.MockPlayer.combat = false
end

H.describe("recorder", function()
  H.it("is on by default and logs accept with NPC + position", function()
    reset()
    H.isTrue(ns.Recorder.enabled())
    _G.MockPlayer.npcGUID = "Creature-0-1-1-1-197-1"
    ns.Recorder.onQuestAccepted(1, 7)
    local row = ns.accountDB.recorder.accept[7]
    H.notNil(row)
    H.eq(row.npc, 197)
    H.eq(row.ui, 1429)
    H.eq(row.x, 48.8)
    H.eq(row.y, 41.6)
  end)

  H.it("dedups a second accept of the same quest", function()
    reset()
    H.isTrue(ns.Recorder.logAccept(7, 197, 0, 1429, 48.8, 41.6))
    H.isFalse(ns.Recorder.logAccept(7, 197, 0, 1429, 49.0, 42.0))
    H.eq(ns.Recorder.counts().accept, 1)
  end)

  H.it("clusters nearby NPC sightings and throttles repeats", function()
    reset()
    H.isTrue(ns.Recorder.logNpc(197, 1429, 48.8, 41.6))
    H.isTrue(ns.Recorder.logNpc(197, 1429, 48.9, 41.7))
    H.eq(#ns.accountDB.recorder.npc[197], 1)
    H.isTrue(ns.accountDB.recorder.npc[197][1].n >= 2)
    -- nearby samples merge; a new spawn cell is throttled until NPC_THROTTLE elapses
    H.isFalse(ns.Recorder.logNpc(197, 1429, 80.0, 20.0))
    _G.MockNow = 200
    H.isTrue(ns.Recorder.logNpc(197, 1429, 80.0, 20.0))
    H.eq(#ns.accountDB.recorder.npc[197], 2)
  end)

  H.it("caps NPC keys and counts drops", function()
    reset()
    local old = ns.Recorder.CAPS.npc
    ns.Recorder.CAPS.npc = 3
    H.isTrue(ns.Recorder.logNpc(1, 1429, 10, 10))
    H.isTrue(ns.Recorder.logNpc(2, 1429, 20, 20))
    H.isTrue(ns.Recorder.logNpc(3, 1429, 30, 30))
    H.isFalse(ns.Recorder.logNpc(4, 1429, 40, 40))
    H.eq(ns.Recorder.counts().npc, 3)
    H.isTrue(ns.Recorder.counts().dropped >= 1)
    ns.Recorder.CAPS.npc = old
  end)

  H.it("skips NPC sightings in combat, still logs turn-in", function()
    reset()
    _G.MockPlayer.combat = true
    _G.MockPlayer.targetGUID = "Creature-0-1-1-1-823-1"
    ns.Recorder.onUnit("target")
    H.eq(ns.Recorder.counts().npc, 0)
    ns.Recorder.onQuestTurnedIn(783)
    H.notNil(ns.accountDB.recorder.turnin[783])
  end)

  H.it("round-trips /tl export strings", function()
    reset()
    ns.Recorder.logAccept(7, 197, 0, 1429, 48.8, 41.6)
    ns.Recorder.logTurnin(7, 197, 0, 1429, 48.8, 41.6)
    ns.Recorder.logNpc(197, 1429, 48.8, 41.6)
    ns.Recorder.logObjective(7, "k", 6, 1429, 47.5, 35.2)
    ns.Recorder.logUnknown(91741, "Paxton's Book", 5, "")
    ns.Recorder.logTravel("taxi", 1445, 66.4, 45.2)
    local s = ns.Recorder.encode()
    H.isTrue(s:sub(1, 3) == "TL6", s)
    local back, err = ns.Recorder.decode(s)
    H.eq(err, nil)
    H.eq(back.accept[7].npc, 197)
    H.eq(back.turnin[7].ui, 1429)
    H.eq(back.unknown[91741].title, "Paxton's Book")
    H.eq(back.travel[1].k, "taxi")
    H.eq(back.npc[197][1].ui, 1429)
  end)

  H.it("reports status and estimates a small byte size", function()
    reset()
    ns.Recorder.logAccept(7, 197, 0, 1429, 48.8, 41.6)
    local line = ns.Recorder.statusLine()
    H.isTrue(line:find("recorder on", 1, true) ~= nil, line)
    local bytes = ns.Recorder.estimateBytes()
    H.isTrue(bytes > 0 and bytes < 5000, tostring(bytes))
  end)

  H.it("can be toggled off", function()
    reset()
    ns.Recorder.setEnabled(false)
    H.isFalse(ns.Recorder.enabled())
    ns.Recorder.onQuestAccepted(1, 12)
    H.eq(ns.accountDB.recorder.accept[12], nil)
  end)
end)
