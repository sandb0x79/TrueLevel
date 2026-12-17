-- 0.11.0 clear instructions: Gregg's level 34 Dustwallow session showed an
-- optional Badlands turn-in for a quest he never had, 3782 yd across an
-- ocean, a guide-author caveat, and "Go to Gadgetzan" buried as Next.
local H = arg.harness
local ns = TrueLevel

local DUST = 1445
local BADLANDS = 1418

local function withSettings(fn)
  local prevAccount, prevNs = TrueLevelAccountDB, ns.accountDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  local ok, err = pcall(fn)
  TrueLevelAccountDB = prevAccount
  ns.accountDB = prevNs
  if not ok then
    error(err)
  end
end

-- Level 34 in Theramore, Max quest level +1: every Dustwallow quest left is
-- Later (two level-43 quests in the log), the rest of Dustwallow and every
-- earlier curated zone are done. Badlands and Tanaris are still open.
local function greggWorld(fields)
  local onQuest, completed = {}, {}
  local ids = ns.QuestDB.zoneQuests(DUST)
  local n = 0
  for i = 1, #ids do
    local q = ids[i]
    local row = ns.QuestDB.row(q)
    if row and row[2] >= 37 and n < 2 then
      n = n + 1
      onQuest[q] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 5 } } }
    else
      completed[q] = true
    end
  end
  local g = ns.Registry.get("alliance-30-45")
  for i = 1, #g.steps do
    local s = g.steps[i]
    local m = s.where and s.where.mapID
    if s.quest and m ~= BADLANDS and m ~= 1446 and not onQuest[s.quest] then
      completed[s.quest] = true
    end
  end
  local f = {
    level = 34, class = "ROGUE", race = "Human", faction = "Alliance",
    mapID = DUST, zone = "Dustwallow Marsh", x = 67.7, y = 47.3,
    onQuest = onQuest, completed = completed,
  }
  for k, v in pairs(fields or {}) do
    f[k] = v
  end
  return ns.Snapshot.fromTest(f), g
end

local function onLevel(settings)
  TrueLevelAccountDB.settings.overLevel = settings or 1
end

H.describe("0.11.0 A1 quest work not in the log is never current or Next", function()
  H.it("a pinned Martek turn-in (1106 not in the log) is not shown", function()
    withSettings(function()
      onLevel(1)
      local w, g = greggWorld()
      local p = ns.Progress.newEmpty()
      p.pinnedStepId = "a30-1106-t"
      local r = ns.Engine.resolve(g, w, p)
      H.neq(r.current and r.current.id, "a30-1106-t", "Martek turn-in must not be current")
      H.neq(r.next and r.next.id, "a30-1106-t", "Martek turn-in must not be Next")
      H.isNil(p.pinnedStepId, "dead pin dropped")
    end)
  end)

  H.it("negative control: with 1106 in the log the same pin still shows", function()
    withSettings(function()
      onLevel(1)
      local w, g = greggWorld()
      w.onQuest[1106] = { complete = true, objectives = {} }
      local p = ns.Progress.newEmpty()
      p.pinnedStepId = "a30-1106-t"
      local r = ns.Engine.resolve(g, w, p)
      H.eq(r.current and r.current.id, "a30-1106-t")
    end)
  end)

  H.it("previous never pins a turn-in or complete for a quest the player never had", function()
    local g = {
      id = "test-prev-dead", title = "t", faction = "Alliance", minLevel = 1, maxLevel = 60,
      steps = {
        { id = "x-t", kind = "turnin", quest = 90001, title = "Never had", optional = true },
        { id = "x-c", kind = "complete", quest = 90002, title = "Never had either" },
        { id = "go", kind = "goto", title = "Somewhere", where = { mapID = DUST, x = 10, y = 10 } },
      },
    }
    local w = ns.Snapshot.fromTest({ level = 34, faction = "Alliance" })
    local p = ns.Progress.newEmpty()
    ns.Engine.previous(g, w, p)
    H.isNil(p.pinnedStepId, "nothing to pin")
    -- Negative control: a turned-in quest can still be pinned for review.
    w.completed[90002] = true
    ns.Engine.previous(g, w, p)
    H.eq(p.pinnedStepId, "x-c")
  end)

  H.it("every guide turn-in / complete step is dead without its quest (engine audit)", function()
    local w = ns.Snapshot.fromTest({ level = 34 })
    local guides = ns.Registry.list()
    local checked = 0
    for gi = 1, #guides do
      local steps = guides[gi].steps or {}
      for i = 1, #steps do
        local s = steps[i]
        if s.quest and (s.kind == "turnin" or s.kind == "complete") then
          checked = checked + 1
          H.isFalse(ns.Engine.questStepLive(s, w), s.id)
        end
      end
    end
    H.isTrue(checked > 50, "audited " .. checked .. " steps")
  end)
end)

H.describe("0.11.0 A2 no yards between continents", function()
  H.it("worldDistance is nil from Dustwallow to Badlands, a number inside a continent", function()
    H.isNil(ns.Compat.worldDistance(DUST, 67.7, 47.3, BADLANDS, 42.2, 52.7))
    -- Negative control: same continent still measures.
    H.notNil(ns.Compat.worldDistance(DUST, 67.7, 47.3, 1446, 51.0, 29.3))
  end)

  H.it("whereHint names the continent and the boat instead of yards", function()
    local w = ns.Snapshot.fromTest({ level = 34, faction = "Alliance", mapID = DUST, x = 67.7, y = 47.3 })
    local step = { id = "s", kind = "turnin", quest = 1106, title = "Martek the Exiled",
      where = { mapID = BADLANDS, map = "Badlands", x = 42.2, y = 52.7 } }
    local hint = ns.Display.whereHint(step, w)
    H.isFalse(hint:find(" yd", 1, true), hint)
    H.isTrue(hint:find("Eastern Kingdoms: Boat from Theramore to Menethil Harbor", 1, true), hint)
    -- Negative control: same-continent target still shows yards.
    step.where = { mapID = 1446, map = "Tanaris", x = 51.0, y = 29.3 }
    H.isTrue(ns.Display.whereHint(step, w):find(" yd", 1, true), "yards inside Kalimdor")
  end)

  H.it("the arrow caption names the crossing and aims at the dock", function()
    local w = ns.Snapshot.fromTest({ level = 34, faction = "Alliance", mapID = DUST, x = 67.7, y = 47.3 })
    local step = { id = "s", kind = "goto", title = "Badlands",
      where = { mapID = BADLANDS, map = "Badlands", x = 42.2, y = 52.7 } }
    local aim = ns.Travel.arrowStep({ current = step }, w)
    H.eq(aim.travelCaption, "Eastern Kingdoms: Boat from Theramore to Menethil Harbor (dock location approximate) > Go to Badlands")
    H.eq(aim.where.mapID, DUST, "aims at the Theramore docks")
    -- A guide-provided travel hint wins over the table.
    step.travel = "Portal from Theramore"
    H.eq(ns.Travel.arrowStep({ current = step }, w).travelCaption, "Eastern Kingdoms: Portal from Theramore (dock location approximate) > Go to Badlands")
    -- Negative control: same continent keeps the plain step.
    local near = { id = "n", kind = "goto", title = "Tanaris", where = { mapID = 1446, x = 51, y = 29 } }
    H.isNil(ns.Travel.arrowStep({ current = near }, w).travelCaption)
  end)
end)

H.describe("0.11.0 crossing caption and nearest dock", function()
  local step = { id = "s", kind = "goto", title = "Badlands",
    where = { mapID = BADLANDS, map = "Badlands", x = 42.2, y = 52.7 } }

  H.it("an unverified dock says so; a verified one does not", function()
    local w = ns.Snapshot.fromTest({ level = 34, faction = "Alliance", mapID = DUST, x = 67.7, y = 47.3 })
    local c = ns.Travel.crossing(DUST, step, "Alliance", w)
    H.isTrue(c.caption:find("(dock location approximate)", 1, true) ~= nil, c.caption)
    local row
    for i = 1, #ns.Travel.CROSSINGS do
      if ns.Travel.CROSSINGS[i].where.mapID == DUST then
        row = ns.Travel.CROSSINGS[i].where
      end
    end
    row.coordsVerified = true
    local ok, c2 = pcall(ns.Travel.crossing, DUST, step, "Alliance", w)
    row.coordsVerified = false
    H.isTrue(ok)
    H.isNil(c2.caption:find("approximate", 1, true), c2.caption)
  end)

  H.it("outside a dock zone the nearest faction dock wins, not the first listed", function()
    -- From Teldrassil the nearest dock (test map bounds) is Ratchet; Theramore is listed first.
    local w = ns.Snapshot.fromTest({ level = 34, faction = "Alliance", mapID = 1438, x = 50, y = 50 })
    local c = ns.Travel.crossing(1438, step, "Alliance", w)
    H.eq(c.where.mapID, 1413, "Ratchet docks, nearest by the test map bounds")
    -- Negative control: no position, first listed.
    H.eq(ns.Travel.crossing(1438, step, "Alliance").where.mapID, DUST)
  end)

  H.it("no crossing to a continent with no dock row (Darkspear Islands, 2997)", function()
    local island = { id = "i", kind = "goto", title = "Island",
      where = { mapID = 2524, map = "Darkspear Islands", x = 50, y = 50 } }
    H.isNil(ns.Travel.crossing(DUST, island, "Alliance"))
    -- Negative control: a Kalimdor to Eastern Kingdoms trip still crosses.
    H.isTrue(ns.Travel.crossing(DUST, step, "Alliance") ~= nil)
  end)
end)

H.describe("0.11.0 A3 guide-author notes are dev-only", function()
  local BANNED = { "confirm on Forever", "assumed" }
  local function visibleText(step)
    local bits = { step.text or "", step.title or "", ns.Display.stepNote(step) or "" }
    if step.where then
      bits[#bits + 1] = step.where.npc or ""
      bits[#bits + 1] = step.where.map or ""
    end
    return table.concat(bits, " | ")
  end
  local function leaks(step)
    local t = visibleText(step)
    for i = 1, #BANNED do
      if t:find(BANNED[i], 1, true) then
        return BANNED[i]
      end
    end
    return nil
  end

  H.it("no player-visible guide text says 'confirm on Forever' or 'assumed'", function()
    local prev = ns.debug
    ns.debug = false
    local guides = ns.Registry.list()
    local n = 0
    for gi = 1, #guides do
      local steps = guides[gi].steps or {}
      for i = 1, #steps do
        n = n + 1
        H.isNil(leaks(steps[i]), steps[i].id)
      end
    end
    ns.debug = prev
    H.isTrue(n > 100, "scanned " .. n)
  end)

  H.it("negative control: the scanner catches a note, and debug shows dev text", function()
    local prev = ns.debug
    ns.debug = false
    H.eq(leaks({ id = "x", text = "t", note = "quest ID assumed from Classic" }), "assumed")
    local step = { id = "y", text = "t", dev = "quest ID assumed from Classic; confirm on Forever" }
    H.isNil(leaks(step))
    ns.debug = true
    H.isTrue((ns.Display.stepNote(step) or ""):find("confirm on Forever", 1, true), "debug shows dev")
    ns.debug = prev
  end)

  H.it("unverified-location notes show only in debug mode", function()
    local prev = ns.debug
    local a = { id = "u1", text = "t", where = { map = 1434, x = 1, y = 1, coordsVerified = false } }
    local b = { id = "u2", text = "t", locationUnverified = true }
    ns.debug = false
    H.isNil(ns.Display.stepNote(a))
    H.isNil(ns.Display.stepNote(b))
    ns.debug = true
    H.isTrue((ns.Display.stepNote(a) or ""):find("unverified", 1, true) ~= nil, "debug shows coords note")
    H.isTrue((ns.Display.stepNote(b) or ""):find("unverified", 1, true) ~= nil, "debug shows location note")
    ns.debug = prev
  end)
end)

H.describe("0.11.0 A4 zone done for your level", function()
  H.it("Dustwallow with only Later work says so plainly and points at a hub", function()
    withSettings(function()
      onLevel(1)
      local w, g = greggWorld()
      local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
      local c = r.current
      H.notNil(c)
      H.eq(c.title, "Dustwallow Marsh done for your level")
      H.isTrue((c.text or ""):find("^Go to "), c.text)
      H.isFalse(c.optional, "not an optional curated step")
      H.neq(c.id, "a30-goto-badlands")
      H.neq(r.next and r.next.id, "a30-goto-badlands", "the replaced all-Later goto is not Next")
      H.notNil(c.where and c.where.x, "arrow has a target")
    end)
  end)

  -- 0.17.41: the arrow read "Go to Dustwallow Marsh done for your level".
  H.it("the zone-done arrow label is the leg caption, not the title", function()
    withSettings(function()
      onLevel(1)
      local w, g = greggWorld()
      local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
      local c = r.current
      H.notNil(c and c.legCaption)
      H.eq(ns.Display.arrowObjective(c, w), ns.Display.truncateEllipsis(c.legCaption, 40))
      H.isNil(ns.Display.arrowObjective(c, w):find("done for your level", 1, true))
    end)
  end)

  H.it("Next never offers the all-Later Tanaris hub at 34 (cap +1); Desolace comes with a reason", function()
    withSettings(function()
      onLevel(1)
      local w, g = greggWorld()
      local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
      H.neq(r.next and r.next.id, "a30-goto-tanaris", "no Next: Go to Gadgetzan")
      H.isFalse(r.next and r.next.where and r.next.where.mapID == 1446, "nothing in Tanaris as Next")
      local text = r.current.text or ""
      H.isTrue(text:find("Nijel's Point (Desolace)", 1, true) ~= nil, text)
      H.isTrue(text:find("Tanaris quests start at %d+ %(you are 34%)") ~= nil, text)
      H.isTrue(text:find("Desolace has %d+ on%-level quests") ~= nil, text)
    end)
  end)

  H.it("negative control: at 43 the Tanaris goto can be Next again", function()
    withSettings(function()
      onLevel(1)
      local w, g = greggWorld()
      w.level = 43
      local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
      H.isFalse((r.current.text or ""):find("Tanaris quests start at", 1, true) ~= nil, "no Later reason for Tanaris at 43")
    end)
  end)

  H.it("an optional curated step in another zone never outranks it", function()
    withSettings(function()
      onLevel(1)
      local w = ns.Snapshot.fromTest({ level = 34, faction = "Alliance", mapID = DUST, x = 67.7, y = 47.3 })
      local g = {
        id = "test-zone-done", title = "t", faction = "Alliance", minLevel = 30, maxLevel = 45,
        steps = {
          { id = "far-opt", kind = "goto", title = "Badlands", optional = true,
            where = { mapID = BADLANDS, map = "Badlands", x = 42.2, y = 52.7 } },
        },
      }
      local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
      H.eq(r.current and r.current.title, "Dustwallow Marsh done for your level")
    end)
  end)

  H.it("negative control: on-level work here keeps the quest step", function()
    withSettings(function()
      onLevel(1)
      local w, g = greggWorld()
      -- A ready on-level turn-in in Theramore (Soothing Spices 1218,
      -- Jarl, Dustwallow) is stay-work.
      w.completed[1218] = nil
      w.onQuest[1218] = { complete = true, objectives = {} }
      local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
      H.neq(r.current and r.current.title, "Dustwallow Marsh done for your level")
      H.eq(r.current and r.current.quest, 1218)
    end)
  end)
end)
