-- 0.12.1 QUEST_GREETING (the QuestFrame panel, not the GossipFrame). On
-- Forever C_GossipInfo exists but is empty there, so the greeting lists must
-- come from the QuestFrame globals.
local H = arg.harness
local ns = TrueLevel

local QID = 1204

-- Swap globals for one test and always restore them (NIL removes one).
local NIL = {}
local function with(overrides, fn)
  local saved = {}
  for k, v in pairs(overrides) do
    saved[k] = { v = _G[k] }
    if v == NIL then
      _G[k] = nil
    else
      _G[k] = v
    end
  end
  local prevResult, prevWorld, prevApp = ns.lastResult, ns.lastWorld, ns.App
  local ok, err = pcall(fn)
  for k, s in pairs(saved) do
    _G[k] = s.v
  end
  ns.lastResult, ns.lastWorld, ns.App = prevResult, prevWorld, prevApp
  if not ok then
    error(err, 0)
  end
end

local function reset()
  TrueLevelCharDB = { unavailable = {}, confirmed = {}, guides = {} }
  ns.charDB = TrueLevelCharDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  TrueLevelAccountDB.recorder = ns.Recorder.defaults()
  ns.accountDB = TrueLevelAccountDB
  ns.Availability.resetSession()
  ns.lastWorld = { level = 38, completed = {}, onQuest = {} }
  ns.lastResult = { current = { kind = "accept", quest = QID, title = "Bloodscalp Ears" } }
end

-- Kebok's QuestFrame offers: Bloodscalp Ears is entry 1 with questID 1204
-- as the 5th return of GetAvailableQuestInfo.
local function greetingGlobals(selected)
  return {
    C_GossipInfo = {
      GetAvailableQuests = function() return {} end,
      GetActiveQuests = function() return {} end,
      SelectAvailableQuest = function(id) selected.gossipAvail = id end,
      SelectActiveQuest = function(id) selected.gossipActive = id end,
    },
    GetNumAvailableQuests = function() return 2 end,
    GetAvailableTitle = function(i) return i == 1 and "Bloodscalp Ears" or "Hostile Takeover" end,
    GetAvailableQuestInfo = function(i) return false, 0, false, false, i == 1 and QID or 9999 end,
    GetNumActiveQuests = function() return 1 end,
    GetActiveTitle = function() return "Bloodscalp Ears" end,
    GetActiveQuestID = function() return QID end,
    SelectAvailableQuest = function(i) selected.avail = i end,
    SelectActiveQuest = function(i) selected.active = i end,
  }
end

H.describe("0.12.1 QUEST_GREETING lists", function()
  H.it("reads the greeting globals when C_GossipInfo exists but is empty", function()
    local sel = {}
    with(greetingGlobals(sel), function()
      local list = ns.Compat.availableQuests("greeting")
      H.eq(#list, 2)
      H.eq(list[1].title, "Bloodscalp Ears")
      H.eq(list[1].questID, QID, "questID is the 5th return")
      H.eq(list[1].index, 1)
      -- no kind: the empty gossip list falls back to the greeting lists
      H.eq(#ns.Compat.availableQuests(), 2)
      -- kind gossip stays on the (empty) gossip list
      H.eq(#ns.Compat.availableQuests("gossip"), 0)
      H.eq(ns.Compat.activeQuests("greeting")[1].questID, QID)
    end)
  end)

  H.it("a secret or non-number 5th return is no questID, not an error", function()
    local g = greetingGlobals({})
    g.GetAvailableQuestInfo = function() return false, 0, false, false, 777 end
    g.issecretvalue = function(v) return v == 777 end
    with(g, function()
      local list = ns.Compat.availableQuests("greeting")
      H.eq(list[1].questID, nil)
      H.eq(list[1].title, "Bloodscalp Ears")
    end)
  end)
end)

H.describe("0.12.1 QUEST_GREETING automation", function()
  H.it("selects the route quest by index when C_GossipInfo is empty", function()
    local sel = {}
    with(greetingGlobals(sel), function()
      reset()
      H.isTrue(ns.Automate.onGossip("greeting"))
      H.eq(sel.avail, 1, "SelectAvailableQuest(index)")
      H.eq(sel.gossipAvail, nil, "never the gossip select")
    end)
  end)

  H.it("matches by title when the list carries no questID", function()
    local sel = {}
    local g = greetingGlobals(sel)
    g.GetAvailableQuestInfo = function() return nil end
    with(g, function()
      reset()
      H.isTrue(ns.Automate.onGossip("greeting"))
      H.eq(sel.avail, 1)
    end)
  end)

  H.it("negative control: a quest that is not on the route is not selected", function()
    local sel = {}
    local g = greetingGlobals(sel)
    g.GetNumActiveQuests = function() return 0 end
    with(g, function()
      reset()
      ns.lastResult = { current = { kind = "accept", quest = 4242, title = "Something Else" } }
      H.isFalse(ns.Automate.onGossip("greeting"))
      H.eq(sel.avail, nil)
    end)
  end)

  H.it("turns in by selecting the active quest on the greeting", function()
    local sel = {}
    local g = greetingGlobals(sel)
    g.GetNumAvailableQuests = function() return 0 end
    with(g, function()
      reset()
      ns.lastResult = { current = { kind = "turnin", quest = QID, title = "Bloodscalp Ears" } }
      H.isTrue(ns.Automate.onGossip("greeting"))
      H.eq(sel.active, 1, "SelectActiveQuest(index)")
    end)
  end)

  H.it("a gossip kind still selects through C_GossipInfo by questID", function()
    local sel = {}
    local g = greetingGlobals(sel)
    g.C_GossipInfo.GetAvailableQuests = function()
      return { { questID = QID, title = "Bloodscalp Ears" } }
    end
    with(g, function()
      reset()
      H.isTrue(ns.Automate.onGossip("gossip"))
      H.eq(sel.gossipAvail, QID)
      H.eq(sel.avail, nil)
    end)
  end)
end)

H.describe("0.12.1 QUEST_GREETING availability", function()
  H.it("does not mark the NPC empty when the greeting lists the quest", function()
    with(greetingGlobals({}), function()
      reset()
      local guide = {
        id = "greeting-test",
        steps = {
          { id = "ears-a", kind = "accept", quest = QID, title = "Bloodscalp Ears",
            where = { npc = "Kebok" } },
        },
      }
      ns.App = ns.App or {}
      ns.App.activeGuide = function() return guide end
      local list = ns.Compat.availableQuests("greeting")
      ns.Availability.onDialogue(ns.lastWorld, list, 2496, "Kebok", nil, true)
      H.isTrue(ns.Availability.isConfirmed(QID))
      H.eq(ns.Availability.getMark(QID), nil)
      -- negative control: the old empty gossip list is what flagged Kebok empty
      ns.Availability.resetSession()
      ns.charDB.confirmed = {}
      ns.Availability.onDialogue(ns.lastWorld, {}, 2496, "Kebok", nil, true)
      H.isFalse(ns.Availability.isConfirmed(QID))
    end)
  end)
end)
