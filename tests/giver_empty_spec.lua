-- A giver that opens no window, and a quest frame that opens with no list.
-- Driven through the real event dispatcher (Core/Events.lua reloaded with a
-- stub frame) and a hand-cranked C_Timer.
local H = arg.harness
local wowapi = arg.wowapi
local ns = TrueLevel
local root = TrueLevelRoot or "."

local DUST = 1445
local THORSEN, DOREN, OTHER = 738, 469, 4794

-- Hand-cranked timer: Compat.after queues, advance(dt) runs what is due.
local now, queue = 0, {}
local function advance(dt)
  now = now + dt
  local i = 1
  while i <= #queue do
    if queue[i].due <= now then
      local fn = table.remove(queue, i).fn
      fn()
      i = 1
    else
      i = i + 1
    end
  end
end

local clientAnswers = true

local function resetChar()
  TrueLevelCharDB = { unavailable = {}, confirmed = {}, guides = {} }
  ns.charDB = TrueLevelCharDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  TrueLevelAccountDB.recorder = ns.Recorder.defaults()
  ns.accountDB = TrueLevelAccountDB
  ns.Availability.resetSession()
end

H.describe("giver with nothing to say, and direct quest frames", function()
  local saved = {
    CreateFrame = CreateFrame,
    C_Timer = C_Timer,
    Events = ns.Events,
    App = ns.App,
    Automate = ns.Automate,
    unitNpcId = ns.Compat.unitNpcId,
    availableQuests = ns.Compat.availableQuests,
    onUnit = ns.Recorder.onUnit,
    lastWorld = ns.lastWorld,
    lastResult = ns.lastResult,
  }
  local script
  CreateFrame = function()
    return {
      RegisterEvent = function() end,
      SetScript = function(_, _, fn)
        script = fn
      end,
    }
  end
  assert(loadfile(root .. "/Core/Events.lua"))()
  CreateFrame = saved.CreateFrame

  local function fire(ev, ...)
    script(nil, ev, ...)
  end

  -- Unit ids by token; the mock UnitName reads MockPlayer names.
  local ids = {}
  local offers = {}
  local resolves = 0
  local guide = {
    id = "giver-empty",
    title = "Giver empty",
    faction = "Alliance",
    minLevel = 1,
    maxLevel = 60,
    steps = {
      { id = "thorsen-a", kind = "accept", quest = 990215, title = "Jungle Secrets",
        where = { mapID = DUST, map = "Dustwallow Marsh", x = 60.0, y = 40.0, npc = "Private Thorsen" } },
      { id = "far-a", kind = "accept", quest = 990216, title = "Elsewhere",
        where = { mapID = DUST, map = "Dustwallow Marsh", x = 70.0, y = 50.0, npc = "Someone Else" } },
    },
  }

  local function setup(opts)
    opts = opts or {}
    resetChar()
    wowapi.reset()
    ns.Events.interactionEnded()
    now, queue = 0, {}
    C_Timer = {
      After = function(sec, fn)
        queue[#queue + 1] = { due = now + sec, fn = fn }
      end,
    }
    ids = {}
    offers = {}
    resolves = 0
    ns.Automate = nil
    ns.Recorder.onUnit = function() end
    ns.Compat.unitNpcId = function(unit)
      return ids[unit]
    end
    clientAnswers = true
    ns.Compat.availableQuests = function(kind)
      return offers[kind or "none"] or {}, clientAnswers
    end
    local g = opts.guide or guide
    ns.App = {
      activeGuide = function()
        return g
      end,
      resolve = function()
        resolves = resolves + 1
      end,
      requestResolve = function() end,
    }
    -- Player 3 yd east of Thorsen's spot (4000-yd mock map: 1% = 40 yd).
    MockPlayer.mapID = DUST
    MockPlayer.x, MockPlayer.y = 0.60075, 0.40
    MockPlayer.level = 36
    ns.lastWorld = ns.Snapshot.fromTest(opts.world or { level = 36, mapID = DUST, x = 60.075, y = 40.0 })
    ns.lastResult = { current = g.steps[1] }
    -- Start with no target, so the first target() is a real change
    -- (Events.unitChanged remembers the last NPC across specs).
    MockPlayer.targetName = nil
    fire("PLAYER_TARGET_CHANGED")
    queue = {}
  end

  local function target(npcId, name)
    ids.target = npcId
    MockPlayer.targetName = name
    fire("PLAYER_TARGET_CHANGED")
  end

  local function current()
    local w = ns.Snapshot.fromTest({ level = 36, mapID = DUST, x = 60.075, y = 40.0 })
    return ns.Engine.resolve(guide, w, ns.Progress.newEmpty()).current
  end

  H.it("starts on the Thorsen accept (baseline for the specs below)", function()
    setup()
    H.eq(current().id, "thorsen-a")
  end)

  H.it("marks the pickup when the giver at 3 yd opens nothing in 2 s, and the planner moves on", function()
    setup()
    target(THORSEN, "Private Thorsen")
    H.isNil(ns.Availability.getMark(990215), "no mark before the window")
    advance(2)
    local mark = ns.Availability.getMark(990215)
    H.notNil(mark)
    H.eq(mark.reason, "not-offered")
    H.eq(mark.via, "no-dialogue")
    H.isTrue(resolves >= 1, "a mark re-plans at once")
    H.eq(current().id, "far-a")
    local lines = ns.Availability.formatNoDialogue()
    H.eq(#lines, 1)
    H.isTrue(lines[1]:find("Private Thorsen had nothing to offer", 1, true) ~= nil)
  end)

  H.it("marks nothing when GOSSIP_SHOW fires inside the window", function()
    setup()
    target(THORSEN, "Private Thorsen")
    ids.npc = THORSEN
    MockPlayer.npcName = "Private Thorsen"
    fire("GOSSIP_SHOW")
    advance(2)
    H.isNil(ns.Availability.getMark(990215))
    H.eq(current().id, "thorsen-a")
  end)

  H.it("marks nothing when a vendor window opens inside the window", function()
    setup()
    target(THORSEN, "Private Thorsen")
    fire("MERCHANT_SHOW")
    advance(2)
    H.isNil(ns.Availability.getMark(990215))
  end)

  H.it("marks nothing for a different NPC", function()
    setup()
    target(OTHER, "Morgan Stern")
    advance(2)
    H.isNil(ns.Availability.getMark(990215))
  end)

  H.it("marks nothing when the giver is 8 yd away, in combat, or retargeted", function()
    setup()
    MockPlayer.x = 0.602
    target(THORSEN, "Private Thorsen")
    advance(2)
    H.isNil(ns.Availability.getMark(990215), "8 yd is near, not up close")
    setup()
    MockPlayer.combat = true
    target(THORSEN, "Private Thorsen")
    advance(2)
    H.isNil(ns.Availability.getMark(990215), "never in combat")
    setup()
    target(THORSEN, "Private Thorsen")
    target(OTHER, "Morgan Stern")
    advance(2)
    H.isNil(ns.Availability.getMark(990215), "target moved off the giver")
  end)

  H.it("a false mark recovers: a gossip listing the quest confirms it and the step returns", function()
    setup()
    target(THORSEN, "Private Thorsen")
    advance(2)
    H.notNil(ns.Availability.getMark(990215))
    H.eq(current().id, "far-a")
    ids.npc = THORSEN
    MockPlayer.npcName = "Private Thorsen"
    offers.gossip = { { questID = 990215, title = "Jungle Secrets" } }
    fire("GOSSIP_SHOW")
    H.isNil(ns.Availability.getMark(990215))
    H.isTrue(ns.Availability.isConfirmed(990215))
    H.eq(current().id, "thorsen-a")
    -- Confirmed now, so a later silent target cannot mark it again.
    fire("GOSSIP_CLOSED")
    advance(1)
    target(nil, nil)
    target(THORSEN, "Private Thorsen")
    advance(2)
    H.isNil(ns.Availability.getMark(990215))
  end)

  -- Bookie Herod (200) from Lieutenant Doren, whose only business with
  -- this player is Special Forces (574) in progress.
  local doren = {
    id = "doren",
    steps = {
      { id = "a30-200-a", kind = "accept", quest = 200, title = "Bookie Herod",
        where = { mapID = 1434, x = 38.0, y = 3.5, npc = "Lieutenant Doren" } },
      { id = "a30-574-a", kind = "accept", quest = 574, title = "Special Forces",
        where = { mapID = 1434, x = 38.0, y = 3.5, npc = "Lieutenant Doren" } },
    },
  }
  local dorenWorld = {
    level = 36,
    completed = { [215] = true },
    onQuest = { [574] = { complete = false } },
  }

  H.it("a direct QUEST_PROGRESS for 574 at Doren marks the pending accept 200", function()
    setup({ guide = doren, world = dorenWorld })
    ids.target, ids.npc, ids.questnpc = DOREN, DOREN, DOREN
    MockPlayer.npcName = "Lieutenant Doren"
    MockPlayer.dialogQuestID = 574
    fire("QUEST_PROGRESS")
    local mark = ns.Availability.getMark(200)
    H.notNil(mark)
    H.eq(mark.reason, "not-offered")
    H.isNil(ns.Availability.getMark(574), "the in-progress quest's own step is never marked")
  end)

  -- The gossip lists no available quest (only 574, active), so it can mark
  -- nothing itself; any mark of 200 below would come from the quest frame.
  local function gossipThenClick(reason, quest, endFirst)
    setup({ guide = doren, world = dorenWorld })
    ids.target, ids.npc, ids.questnpc = DOREN, DOREN, DOREN
    MockPlayer.npcName = "Lieutenant Doren"
    offers.gossip = {}
    fire("GOSSIP_SHOW")
    H.isNil(ns.Availability.getMark(200), "an empty gossip list marks nothing")
    fire("GOSSIP_CLOSED")
    if endFirst then
      advance(1)
    end
    MockPlayer.dialogQuestID = quest
    fire(reason)
    advance(1)
  end

  H.it("GOSSIP_SHOW, a click, then QUEST_DETAIL marks nothing extra", function()
    gossipThenClick("QUEST_DETAIL", 990301)
    H.isNil(ns.Availability.getMark(200))
    gossipThenClick("QUEST_PROGRESS", 574)
    H.isNil(ns.Availability.getMark(200))
  end)

  H.it("negative control: the same frame after the interaction ended is direct and marks", function()
    -- The list-seen guard is what holds the spec above: once the gossip
    -- closed with no window following, the next quest frame is direct.
    gossipThenClick("QUEST_PROGRESS", 574, true)
    H.notNil(ns.Availability.getMark(200))
  end)

  H.it("negative control: the different-NPC events mark once that NPC is the step's giver", function()
    -- Sanity of the matcher seam: the different-NPC spec only passes
    -- because stepGiverMatches rejects it. Naming the step after the
    -- other NPC makes the same events mark.
    setup()
    local renamed = guide.steps[1].where.npc
    guide.steps[1].where.npc = "Morgan Stern"
    target(OTHER, "Morgan Stern")
    advance(2)
    guide.steps[1].where.npc = renamed
    H.notNil(ns.Availability.getMark(990215))
  end)

  -- Restore the shared stubs for the specs that run after this file.
  -- 0.17.32: an empty gossip is re-read a moment later; still open and
  -- still empty is the whole offer (Eric Brighthammer, Kharanos).
  local function emptyGossip(open)
    setup()
    target(THORSEN, "Private Thorsen")
    ids.npc = THORSEN
    MockPlayer.npcName = "Private Thorsen"
    offers.gossip = {}
    local savedOpen = ns.Compat.dialogueOpen
    local ok, err = pcall(function()
      ns.Compat.dialogueOpen = function()
        return open.now
      end
      fire("GOSSIP_SHOW")
      H.isNil(ns.Availability.getMark(990215), "nothing marked at the event itself")
      if open.populate then
        offers.gossip = open.populate
      end
      if open.closeAt then
        advance(open.closeAt)
        open.now = false
      end
      advance(ns.Events.EMPTY_LIST_RECHECK)
    end)
    ns.Compat.dialogueOpen = savedOpen
    if not ok then
      error(err, 0)
    end
  end

  H.it("an empty gossip still open and empty after the re-check marks the giver's pickup", function()
    emptyGossip({ now = true })
    local mark = ns.Availability.getMark(990215)
    H.notNil(mark)
    H.eq(mark.reason, "not-offered")
    H.isTrue(resolves > 0, "re-planned")
    H.eq(current().id, "far-a")
  end)

  H.it("negative control: the gossip closed before the re-check marks nothing", function()
    emptyGossip({ now = true, closeAt = 0.1 })
    H.isNil(ns.Availability.getMark(990215))
    H.eq(current().id, "thorsen-a")
  end)

  H.it("negative control: no gossip API answering (answered false) marks nothing", function()
    setup()
    target(THORSEN, "Private Thorsen")
    ids.npc = THORSEN
    MockPlayer.npcName = "Private Thorsen"
    offers.gossip = {}
    clientAnswers = false
    local savedOpen = ns.Compat.dialogueOpen
    local ok, err = pcall(function()
      ns.Compat.dialogueOpen = function() return true end
      fire("GOSSIP_SHOW")
      advance(ns.Events.EMPTY_LIST_RECHECK)
    end)
    ns.Compat.dialogueOpen = savedOpen
    if not ok then
      error(err, 0)
    end
    H.isNil(ns.Availability.getMark(990215), "an empty window from a missing API is not evidence")
    H.eq(current().id, "thorsen-a")
  end)

  H.it("negative control: no timer means the re-check never runs and marks nothing", function()
    setup()
    target(THORSEN, "Private Thorsen")
    ids.npc = THORSEN
    MockPlayer.npcName = "Private Thorsen"
    offers.gossip = {}
    C_Timer = nil
    local savedOpen = ns.Compat.dialogueOpen
    local ok, err = pcall(function()
      ns.Compat.dialogueOpen = function() return true end
      fire("GOSSIP_SHOW")
    end)
    ns.Compat.dialogueOpen = savedOpen
    if not ok then
      error(err, 0)
    end
    H.isNil(ns.Availability.getMark(990215), "no timer: Compat.after would run at once, so nothing is marked")
  end)

  H.it("a list that populated late is judged as the real list (offered, so confirmed)", function()
    emptyGossip({ now = true, populate = { { questID = 990215, title = "Jungle Secrets" } } })
    H.isNil(ns.Availability.getMark(990215))
    H.isTrue(ns.Availability.isConfirmed(990215))
  end)

  -- 0.17.33: the same path with the real Compat list read and window check:
  -- C_GossipInfo.GetAvailableQuests answers an empty table and GossipFrame
  -- shows only greeting text ("Greetings, traveler."). The event must reach
  -- the re-check with answered true, and the re-check must mark.
  local function realGossip(gossipShown, getAvailable)
    setup()
    target(THORSEN, "Private Thorsen")
    ids.npc = THORSEN
    MockPlayer.npcName = "Private Thorsen"
    ns.Compat.availableQuests = saved.availableQuests
    local prev = { C_GossipInfo = C_GossipInfo, GossipFrame = GossipFrame,
      GetGossipAvailableQuests = GetGossipAvailableQuests }
    local ok, err = pcall(function()
      C_GossipInfo = { GetAvailableQuests = getAvailable, GetText = function() return "Greetings, traveler." end }
      GetGossipAvailableQuests = nil
      GossipFrame = { IsShown = function() return gossipShown.now end }
      fire("GOSSIP_SHOW")
      local last = ns.Events.lastDialogue
      H.eq(last.reason, "gossip")
      H.eq(last.answered, true, "C_GossipInfo answered")
      H.eq(last.count, 0)
      H.eq(last.npcId, THORSEN)
      H.eq(last.recheck, "waiting", "the empty list schedules the re-check")
      H.isNil(ns.Availability.getMark(990215), "nothing marked at the event itself")
      if gossipShown.closeAt then
        advance(gossipShown.closeAt)
        gossipShown.now = false
      end
      advance(ns.Events.EMPTY_LIST_RECHECK)
    end)
    C_GossipInfo, GossipFrame, GetGossipAvailableQuests =
      prev.C_GossipInfo, prev.GossipFrame, prev.GetGossipAvailableQuests
    if not ok then
      error(err, 0)
    end
  end

  H.it("real list read: a greeting-only gossip (C_GossipInfo answers {}) marks after the re-check", function()
    realGossip({ now = true }, function() return {} end)
    local mark = ns.Availability.getMark(990215)
    H.notNil(mark)
    H.eq(mark.reason, "not-offered")
    H.eq(ns.Events.lastDialogue.recheck, "re-read 0 offers, marked pickups")
    H.eq(current().id, "far-a")
  end)

  H.it("negative control: real list read, the gossip closed before the re-check marks nothing", function()
    realGossip({ now = true, closeAt = 0.1 }, function() return {} end)
    H.isNil(ns.Availability.getMark(990215))
    H.eq(ns.Events.lastDialogue.recheck, "window closed")
  end)

  H.it("restores stubs", function()
    CreateFrame = saved.CreateFrame
    C_Timer = saved.C_Timer
    ns.Events = saved.Events
    ns.App = saved.App
    ns.Automate = saved.Automate
    ns.Compat.unitNpcId = saved.unitNpcId
    ns.Compat.availableQuests = saved.availableQuests
    ns.Recorder.onUnit = saved.onUnit
    ns.lastWorld = saved.lastWorld
    ns.lastResult = saved.lastResult
    wowapi.reset()
    resetChar()
    H.isTrue(true)
  end)
end)
