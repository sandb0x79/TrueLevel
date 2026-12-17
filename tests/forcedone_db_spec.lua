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

local root = _G.TrueLevelRoot or "."

local function withApp(w, g, fn)
  local prevAccount, prevNs = TrueLevelAccountDB, ns.accountDB
  local prevChar, prevCharNs = TrueLevelCharDB, ns.charDB
  local prevLast, prevSlash, prevList = ns.lastResult, ns.Slash, _G.SlashCmdList
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  TrueLevelCharDB = ns.Progress.defaultsChar()
  ns.charDB = TrueLevelCharDB
  local ok, err = pcall(function()
    assert(loadfile(root .. "/TrueLevel.lua"))("TrueLevel", TrueLevel)
    ns.App.capture = function()
      return w, g
    end
    ns.App.captureWorld = ns.App.capture
    ns.Progress.setGuideId(g.id, true)
    fn(ns.Progress.forGuide(g.id))
  end)
  TrueLevelAccountDB, ns.accountDB = prevAccount, prevNs
  TrueLevelCharDB, ns.charDB = prevChar, prevCharNs
  ns.lastResult, ns.Slash, _G.SlashCmdList = prevLast, prevSlash, prevList
  if not ok then
    error(err, 0)
  end
end

-- Bram's window: in Duskwood with Duskwood, Stonetalon and Darkshore quests
-- in the log as well as the complete note. Before the fix the Next'd note
-- stayed in the "Out of the way" line while each skip took the current
-- quest: Unrequited Love, Look To The Stars and the rest went that way.
local function bramWorld()
  local onQuest = { [NOTE] = { complete = true, objectives = {} } }
  local open = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 1 } } }
  for _, q in ipairs({ 174, 1078, 965, 98461 }) do
    onQuest[q] = open
  end
  return ns.Snapshot.fromTest({
    level = 26, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = DUSKWOOD, zone = "Duskwood", x = 75.0, y = 45.0,
    onQuest = onQuest, completed = {},
  })
end

local function hasNote(list)
  for i = 1, #(list or {}) do
    if list[i].id == STEP then
      return true
    end
  end
  return false
end

H.describe("fix/note-quest: a Next'd generated step leaves the whole window", function()
  H.it("control: with the note not dismissed it is in the Out of the way list", function()
    local r = ns.Engine.resolve(guide(), bramWorld(), ns.Progress.newEmpty())
    H.isTrue(idOf(r.current) == STEP or hasNote(r.away), "note shown")
  end)

  H.it("after Next it is not current, not Next and not Out of the way", function()
    local p = ns.Progress.newEmpty()
    ns.Engine.markDone(p, { id = STEP, quest = NOTE }, guide())
    local r = ns.Engine.resolve(guide(), bramWorld(), p)
    H.isTrue(idOf(r.current) ~= STEP and idOf(r.next) ~= STEP, "current " .. idOf(r.current))
    H.isFalse(hasNote(r.away), "note still Out of the way")
  end)
end)

H.describe("fix/note-quest: Next on a generated step can be undone", function()
  local function nextd()
    local g = guide()
    local p = ns.Progress.newEmpty()
    ns.Engine.markDone(p, { id = STEP, quest = NOTE }, g)
    H.isTrue(idOf(ns.Engine.resolve(g, world(), p).current) ~= STEP, "Next hid it")
    return g, p
  end

  local function back(g, p, how)
    H.eq(idOf(ns.Engine.resolve(g, world(), p).current), STEP, how .. " brought it back")
    H.isNil(p.forceDone[STEP], how .. " cleared forceDone")
  end

  H.it("the Skipped list shows it as Next, titled by its quest", function()
    local g, p = nextd()
    local list = ns.Engine.skipList(p, g, world())
    H.eq(#list, 1)
    H.eq(list[1].id, STEP)
    H.isTrue(list[1].next, "flagged Next")
    H.eq(list[1].title, "... and that note you found (Next)")
    -- A turned-in quest's Next is gone for good and is not listed.
    local done = world()
    done.completed[NOTE] = true
    H.eq(#ns.Engine.skipList(p, g, done), 0, "turned-in quest listed")
  end)

  H.it("clicking its Skipped entry (unskipEntry) brings it back", function()
    local g, p = nextd()
    ns.Engine.unskipEntry(p, g, ns.Engine.skipList(p, g, world())[1])
    back(g, p, "unskipEntry")
    H.eq(#p.skipOrder, 0, "undo record dropped with it")
  end)

  H.it("/tl unskip (last) brings it back", function()
    local g, p = nextd()
    H.eq(ns.Engine.unskip(p, g).id, STEP)
    back(g, p, "unskip")
  end)

  H.it("Previous brings it back", function()
    local g, p = nextd()
    ns.Engine.previous(g, world(), p)
    back(g, p, "previous")
  end)

  H.it("a guide step's Next stays with Previous: no undo record, not listed", function()
    local g = guide()
    local p = ns.Progress.newEmpty()
    ns.Engine.markDone(p, g.steps[1], g)
    H.eq(#p.skipOrder, 0)
    H.eq(#ns.Engine.skipList(p, g, world()), 0)
  end)
end)

-- Guard: skip, Next and their slash commands act on exactly the step the
-- window renders (Display.windowModel's title row, built from
-- ns.lastResult), even when a fresh resolve would pick another step.
local function renderedId()
  local rows = ns.Display.windowModel(ns.lastResult, ns.lastWorld, {})
  for i = 1, #rows do
    if rows[i].key == "title" then
      return rows[i].step and rows[i].step.id
    end
  end
  return nil
end

H.describe("fix/note-quest guard: skip and Next act on the step the window shows", function()
  -- shift = true makes the window show the fresh pick's Next step, so a
  -- button that re-resolves acts on a step other than the one on screen.
  local function shown(shift)
    local r = ns.App:resolve("test")
    if shift and r.next then
      local copy = {}
      for k, v in pairs(r) do
        copy[k] = v
      end
      copy.current, copy.next = r.next, nil
      ns.lastResult = copy
    end
    local id = renderedId()
    H.notNil(id, "window renders a step")
    if shift then
      H.isTrue(r.current and id ~= r.current.id, "the window really differs from the fresh pick")
    end
    return id
  end

  local function slash(cmd)
    _G.SlashCmdList = {}
    ns.Slash = nil
    assert(loadfile(root .. "/Slash.lua"))()
    ns.Slash.run(cmd)
  end

  local paths = {
    { "skip button", function() ns.App:skip() end, "skipped" },
    { "/tl skip", function() slash("skip") end, "skipped" },
    { "Next button", function() ns.App:next() end, "forceDone" },
    { "/tl next", function() slash("next") end, "forceDone" },
  }
  for _, shift in ipairs({ false, true }) do
    for _, path in ipairs(paths) do
      local label = path[1] .. (shift and " (fresh pick differs)" or "")
      H.it(label .. " acts on the rendered step", function()
        withApp(bramWorld(), guide(), function()
          local id = shown(shift)
          path[2]()
          local p = ns.Progress.forGuide(guide().id)
          H.isTrue(p[path[3]][id], label .. " missed " .. tostring(id))
          local others = {}
          for k in pairs(p[path[3]]) do
            if k ~= id then
              others[#others + 1] = tostring(k)
            end
          end
          H.eq(#others, 0, label .. " also hit " .. table.concat(others, ","))
        end)
      end)
    end
  end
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

  -- Every Core/*.lua, UI/*.lua and root *.lua the repo tracks (git
  -- ls-files, as sandbox_spec does), so a new file is covered unasked.
  -- Not caught: a read keyed by a local not ending in id/Id (skipped[k]),
  -- or the table under another name (local s = progress.skipped; s[x]).
  local function addonFiles()
    local out = {}
    local p = io.popen('git -C "' .. root .. '" ls-files --cached --others --exclude-standard -- "*.lua"')
    for path in p:lines() do
      path = path:gsub("\r$", "")
      if (path:match("^Core/[^/]+%.lua$") or path:match("^UI/[^/]+%.lua$") or path:match("^[^/]+%.lua$"))
        and path ~= "Core/Engine.lua" then
        out[#out + 1] = path
      end
    end
    p:close()
    return out
  end

  H.it("no addon file but Engine.lua reads progress.skipped by step id", function()
    local files = addonFiles()
    local seen = {}
    for _, path in ipairs(files) do
      seen[path] = true
      local f = io.open(root .. "/" .. path, "r")
      H.notNil(f, "missing " .. path)
      if f then
        local hits = inlineHits(f:read("*a"))
        f:close()
        H.eq(#hits, 0, path .. " " .. table.concat(hits, " | "))
      end
    end
    -- The listing really reached the three folders the scan promises.
    H.isTrue(seen["Core/Planner.lua"] and seen["UI/Frame.lua"] and seen["TrueLevel.lua"], "file list incomplete")
    H.isNil(seen["Core/Engine.lua"], "Engine.lua owns the predicate and is excluded")
  end)
end)
