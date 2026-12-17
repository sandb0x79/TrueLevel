-- fix/note-quest: Bram (level 26 Alliance priest, Darkshire) had
-- "... and that note you found" (79008) complete in the log; its turn-in is
-- at the Barrens remains (a Booty Bay to Ratchet boat). He pressed Next on
-- it (forceDone db-79008-t in his SavedVariables) and skipped other steps
-- to make it go away, and the window kept returning to it. Cause:
-- Planner.dropSkipped honoured progress.skipped but not progress.forceDone,
-- so Next on a generated (db-*) step was forgotten at the next re-plan.
local H = arg.harness
local ns = TrueLevel

local DUSKWOOD, NOTE = 1431, 79008
local STEP = "db-" .. NOTE .. "-t"

-- Every other quest done: like Bram after his skips, the note is the only
-- quest work the planner can find.
local function world()
  local done = {}
  for id in pairs(ns._QD.Q) do
    if id ~= NOTE then
      done[id] = true
    end
  end
  return ns.Snapshot.fromTest({
    level = 26, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = DUSKWOOD, zone = "Duskwood", x = 75.0, y = 45.0,
    onQuest = { [NOTE] = { complete = true, objectives = {} } },
    completed = done,
  })
end

local function guide()
  return ns.Registry.pickDefault({ faction = "Alliance", race = "Dwarf", level = 26, class = "PRIEST" })
end

local function idOf(step)
  return step and tostring(step.id) or "nil"
end

H.describe("fix/note-quest: Next on a generated turn-in keeps it away", function()
  H.it("control: with only the note in the log, its turn-in is the current step", function()
    local r = ns.Engine.resolve(guide(), world(), ns.Progress.newEmpty())
    H.eq(idOf(r.current), STEP, "current " .. idOf(r.current))
  end)

  H.it("Next (forceDone) on the turn-in keeps it off current and Next across re-plans", function()
    local g, w = guide(), world()
    local p = ns.Progress.newEmpty()
    ns.Engine.markDone(p, { id = STEP })
    p.lastStepId = STEP -- Bram's saved state: the dismissed step was last shown
    for pass = 1, 3 do
      local r = ns.Engine.resolve(g, w, p)
      H.isTrue(idOf(r.current) ~= STEP, "pass " .. pass .. " current " .. idOf(r.current))
      H.isTrue(idOf(r.next) ~= STEP, "pass " .. pass .. " next " .. idOf(r.next))
    end
  end)

  H.it("Planner.dropSkipped drops a forceDone generated step", function()
    local p = ns.Progress.newEmpty()
    p.forceDone[STEP] = true
    local cands = { { step = { id = STEP, kind = "turnin", quest = NOTE } } }
    ns.Planner.dropSkipped(cands, world(), p)
    H.eq(#cands, 0, "forceDone step kept")
  end)
end)

-- Guard: a step-id dismissal read outside Engine.lua must go through
-- Engine.stepDismissed. An inline progress.skipped[<id>] check forgets
-- forceDone, which is how this bug happened (two Planner sites).
local INLINE = "skipped%[[%w_%.]*[iI]d%]"

local function inlineHits(text)
  local hits = {}
  local n = 0
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    n = n + 1
    if not line:match("^%s*%-%-") and line:match(INLINE) then
      hits[#hits + 1] = n .. ": " .. line
    end
  end
  return hits
end

H.describe("fix/note-quest guard: dismissal reads use Engine.stepDismissed", function()
  H.it("negative control: the old dropSkipped line is flagged", function()
    H.eq(#inlineHits("    local drop = (st.id and skipped[st.id])"), 1, "old line not flagged")
    H.eq(#inlineHits("  if progress.skipped[id] then"), 1, "plain id read not flagged")
    H.eq(#inlineHits("      or (skipped and skipped[q]))"), 0, "quest-keyed read flagged")
  end)

  H.it("no Core file but Engine.lua reads progress.skipped by step id", function()
    local root = _G.TrueLevelRoot or "."
    local files = { "Planner", "QuestDB", "Trainer", "Travel", "Vendor", "Replan", "Automate",
      "Availability", "Blocked", "Cleanup", "Display", "Events", "Profile", "Progress", "Stats" }
    for _, name in ipairs(files) do
      local f = io.open(root .. "/Core/" .. name .. ".lua", "r")
      H.notNil(f, "missing Core/" .. name .. ".lua")
      if f then
        local hits = inlineHits(f:read("*a"))
        f:close()
        H.eq(#hits, 0, "Core/" .. name .. ".lua " .. table.concat(hits, " | "))
      end
    end
  end)
end)
