-- 0.17.55 fix/hermit-not-offered: a level 23 dwarf priest stood on Elaine
-- Carevin (633) in Darkshire and the step said "Accept The Hermit" (165).
-- Elaine's gossip had nothing for him. Two causes:
--  (a) The Hermit is a breadcrumb for Supplies from Darkshire (148)
--      (quest_template.BreadcrumbForQuestId), and he had turned 148 in
--      (Gather Rot Blossoms 156, later in that chain, was in his log). The
--      DB only knew breadcrumbs from NextQuestInChain, which is 0 for 165.
--  (b) Elaine had offered The Hermit once (when he took Deliveries to Sven
--      164 from her), so it was "confirmed", and a confirmation never
--      expired: a later full gossip list without it could not mark it.
local H = arg.harness
local ns = TrueLevel

local DUSKWOOD = 1431
local ELAINE = 633
local HERMIT, SUPPLIES, ROT_BLOSSOMS, SVEN = 165, 148, 156, 164
local RAVEN_HILL, JITTERS = 163, 5

local function resetChar()
  TrueLevelCharDB = { unavailable = {}, confirmed = {}, guides = {} }
  ns.charDB = TrueLevelCharDB
  ns.Availability.resetSession()
end

-- Standing on Elaine (75.3, 48.7), targeting her. `supplies` = 148 turned in.
local function darkshire(supplies)
  local completed = {}
  if supplies then
    for _, q in ipairs({ SUPPLIES, 149, 154, 157, 158 }) do
      completed[q] = true
    end
  end
  return ns.Snapshot.fromTest({
    level = 23, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = DUSKWOOD, zone = "Duskwood", x = 75.3, y = 48.7,
    completed = completed,
    onQuest = {
      [SVEN] = { complete = true, objectives = {} },
      [ROT_BLOSSOMS] = supplies and { complete = false, objectives = {} } or nil,
    },
    targetNpcId = ELAINE, targetNpcName = "Elaine Carevin",
  })
end

local function guide()
  return ns.Registry.pickDefault({ faction = "Alliance", race = "Dwarf", level = 23, class = "PRIEST" })
end

local function resolve(w)
  return ns.Engine.resolve(guide(), w, ns.Progress.newEmpty())
end

local function anyPickup(r, quest)
  local function is(step)
    return step and step.kind == "accept" and step.quest == quest
  end
  if is(r.current) then
    return true
  end
  for _, list in ipairs({ r.later or {}, r.nearby or {}, r.steps or {} }) do
    for i = 1, #list do
      if is(list[i]) then
        return true
      end
    end
  end
  return false
end

local function talk(w, available, fullList, emptyChecked, dialogQuestID, frameOnly)
  local saved = { App = ns.App, lastWorld = ns.lastWorld }
  ns.App = { activeGuide = function() return guide() end }
  ns.lastWorld = w
  local ok, err = pcall(function()
    ns.Availability.onDialogue(w, available, ELAINE, "Elaine Carevin", dialogQuestID, fullList, emptyChecked,
      frameOnly)
  end)
  ns.App, ns.lastWorld = saved.App, saved.lastWorld
  if not ok then
    error(err, 0)
  end
end

H.describe("0.17.55 (a) The Hermit is a breadcrumb for Supplies from Darkshire", function()
  H.it("the DB knows 165 leads to 148, and 163, 164 to their targets", function()
    H.eq(ns.QuestDB.breadcrumbTarget(HERMIT), SUPPLIES)
    H.eq(ns.QuestDB.breadcrumbTarget(RAVEN_HILL), JITTERS)
    H.eq(ns.QuestDB.breadcrumbTarget(SVEN), 95)
    H.isTrue(ns.QuestDB.isBreadcrumb(HERMIT))
    H.isNil(ns.QuestDB.breadcrumbTarget(SUPPLIES), "148 itself is no breadcrumb")
  end)

  H.it("with 148 turned in, The Hermit is gone and never an Elaine pickup", function()
    resetChar()
    local w = darkshire(true)
    H.eq(ns.Availability.pickupBlocked(HERMIT, w), "breadcrumb")
    H.isTrue(ns.QuestDB.breadcrumbGone(HERMIT, w))
    H.isFalse(anyPickup(resolve(w), HERMIT), "The Hermit still planned")
  end)

  H.it("before 148, The Hermit is still a pickup (control)", function()
    resetChar()
    local w = darkshire(false)
    H.isNil(ns.Availability.pickupBlocked(HERMIT, w))
    H.isFalse(ns.QuestDB.breadcrumbGone(HERMIT, w))
  end)

  H.it("with 148 in the log, The Hermit is gone too", function()
    resetChar()
    local w = ns.Snapshot.fromTest({
      level = 23, class = "PRIEST", race = "Dwarf", faction = "Alliance",
      mapID = DUSKWOOD, x = 75.3, y = 48.7,
      onQuest = { [SUPPLIES] = { complete = false, objectives = {} } },
    })
    H.eq(ns.Availability.pickupBlocked(HERMIT, w), "breadcrumb")
  end)

  H.it("Snapshot asks about every breadcrumb target of the quests it lists", function()
    local ids = ns.QuestDB.relevantIds({ mapID = DUSKWOOD, onQuest = {} })
    local listed = {}
    for i = 1, #ids do
      listed[ids[i]] = true
    end
    local crumbs = 0
    for i = 1, #ids do
      local t = ns.QuestDB.breadcrumbTarget(ids[i])
      if t then
        crumbs = crumbs + 1
        H.isTrue(listed[t], "target " .. t .. " of " .. ids[i] .. " not asked")
      end
    end
    H.isTrue(crumbs > 0, "Duskwood has breadcrumbs")
  end)
end)

H.describe("0.17.55 (b) a giver's whole list without a confirmed quest marks it", function()
  H.it("an earlier offer, then an empty gossip: The Hermit is marked and the step moves on", function()
    resetChar()
    local w = darkshire(false)
    -- He took 164 from Elaine while she still listed 165.
    talk(w, { { questID = SVEN, title = "Deliveries to Sven" }, { questID = HERMIT, title = "The Hermit" } }, true)
    H.isTrue(ns.Availability.isConfirmed(HERMIT), "offered once")
    -- Now her gossip is text only, re-read and still empty.
    talk(w, {}, true, true)
    local mark = ns.Availability.getMark(HERMIT)
    H.notNil(mark, "The Hermit not marked")
    H.eq(mark and mark.reason, "not-offered")
    H.isFalse(ns.Availability.isConfirmed(HERMIT), "the old offer is void")
    H.isFalse(anyPickup(resolve(w), HERMIT), "The Hermit still planned at 0 yd")
  end)

  H.it("a list of other quests without it marks it too", function()
    resetChar()
    local w = darkshire(false)
    ns.Availability.confirm(HERMIT)
    talk(w, { { questID = 99999, title = "Something Else" } }, true)
    H.notNil(ns.Availability.getMark(HERMIT))
  end)

  H.it("a quest frame reached from a list (not the whole offer) keeps the confirmation", function()
    resetChar()
    local w = darkshire(false)
    ns.Availability.confirm(HERMIT)
    talk(w, { { questID = 99999, title = "Something Else" } }, false)
    talk(w, {}, true)
    H.isTrue(ns.Availability.isConfirmed(HERMIT), "unproven empty list or partial list")
    H.isNil(ns.Availability.getMark(HERMIT))
  end)

  H.it("a later offer confirms it again (the mark recovers)", function()
    resetChar()
    local w = darkshire(false)
    ns.Availability.confirm(HERMIT)
    talk(w, {}, true, true)
    H.notNil(ns.Availability.getMark(HERMIT))
    talk(w, { { questID = HERMIT, title = "The Hermit" } }, true)
    H.isNil(ns.Availability.getMark(HERMIT))
    H.isTrue(ns.Availability.isConfirmed(HERMIT))
  end)
end)

-- Review fix 1: only a list that could have matched by id voids an offer.
H.describe("0.17.55 review: weak whole-offer signals keep an old offer", function()
  H.it("a titles-only list without it keeps the confirmation (a title can miss)", function()
    resetChar()
    local w = darkshire(false)
    ns.Availability.confirm(HERMIT)
    talk(w, { { title = "Something Else" } }, true)
    H.isTrue(ns.Availability.isConfirmed(HERMIT), "titles-only list voided the offer")
    H.isNil(ns.Availability.getMark(HERMIT))
  end)

  H.it("a quest frame opened straight from the NPC keeps the confirmation", function()
    resetChar()
    local w = darkshire(false)
    ns.Availability.confirm(HERMIT)
    talk(w, { { questID = 99999 } }, true, nil, 99999, true)
    H.isTrue(ns.Availability.isConfirmed(HERMIT), "frame-only open voided the offer")
    H.isNil(ns.Availability.getMark(HERMIT))
  end)

  H.it("an id-bearing whole list without it still voids the offer (control)", function()
    resetChar()
    local w = darkshire(false)
    ns.Availability.confirm(HERMIT)
    talk(w, { { questID = 99999, title = "Something Else" } }, true)
    H.isFalse(ns.Availability.isConfirmed(HERMIT))
    H.notNil(ns.Availability.getMark(HERMIT))
  end)
end)

-- Review fix 3: a turn-in after the mark may satisfy what the giver waited on.
-- 0.17.58: only a quest that lists a prerequisite lapses that way, so the
-- lapse cases use Ghost Hair Thread (149, lists Supplies from Darkshire 148);
-- The Hermit lists none and keeps its mark (tests/not_offered_lapse_spec.lua).
H.describe("0.17.55 review: a not-offered mark lapses when a quest is turned in", function()
  local THREAD = 149
  local function withDone(ids)
    local w = darkshire(false)
    for i = 1, #ids do
      w.completed[ids[i]] = true
    end
    return w
  end

  -- The stamp onDialogue writes, on a quest that lists a prerequisite.
  local function markThread(w)
    ns.Availability.mark(THREAD, "not-offered", {
      level = w.level, done = ns.Availability.doneCount(w), npc = 265,
    })
  end

  H.it("the mark keeps while the completed count is unchanged", function()
    resetChar()
    local w = withDone({ 33 })
    talk(w, { { questID = 99999, title = "Something Else" } }, true)
    H.eq(ns.Availability.getMark(HERMIT).done, 1, "mark stamped with the completed count")
    markThread(withDone({ SUPPLIES }))
    H.eq(ns.Availability.pickupBlocked(THREAD, withDone({ SUPPLIES })), "not-offered")
  end)

  H.it("one more turn-in lapses the mark and the pickup comes back", function()
    resetChar()
    markThread(withDone({ SUPPLIES }))
    H.isNil(ns.Availability.pickupBlocked(THREAD, withDone({ SUPPLIES, 34 })), "mark held after a turn-in")
    H.isNil(ns.Availability.getMark(THREAD))
  end)

  H.it("a breadcrumb whose target is done stays gone (breadcrumbGone answers first)", function()
    resetChar()
    talk(darkshire(false), { { questID = 99999, title = "Something Else" } }, true)
    H.eq(ns.Availability.pickupBlocked(HERMIT, darkshire(true)), "breadcrumb")
  end)

  H.it("an old mark with no stamp keeps", function()
    resetChar()
    ns.Availability.mark(THREAD, "not-offered", { level = 23, npc = 265 })
    H.eq(ns.Availability.pickupBlocked(THREAD, withDone({ SUPPLIES, 34 })), "not-offered")
  end)
end)

-- Review fix 2: the map indexes file a starter by the quest's stored zone.
local QD = ns.QuestDB

-- Does map m legitimately list quest id? m is the stored quest zone q[6],
-- or (for a giver spawn that is not on q[6]) a map whose rectangle holds it.
local function spawnOn(ui, x, y, m)
  return ui == m or QD.remapPointRect(ui, x, y, m) == m
end

local function listingOk(id, m)
  local q = QD.row(id)
  if q[6] == m then
    return true
  end
  local N = ns._QD.N
  for i = 1, #q[9] do
    local packed = N[q[9][i]] and N[q[9][i]][2]
    for j = 1, type(packed) == "table" and #packed or 0 do
      local pts = packed[j][2]
      local x = type(pts) == "table" and pts[1] and pts[1][1]
      local y = type(pts) == "table" and pts[1] and pts[1][2]
      if x and not (q[6] and spawnOn(packed[j][1], x, y, q[6])) and spawnOn(packed[j][1], x, y, m) then
        return true
      end
    end
  end
  return false
end

-- Every listing an index gives: lister(m) -> quest ids on map m.
local function badListings(lister)
  local bad, ids = 0, {}
  for m in pairs(ns._QD.B) do
    local list = lister(m) or {}
    for i = 1, #list do
      local q = QD.row(list[i])
      if q and type(q[9]) == "table" and #q[9] > 0 and (type(q[10]) ~= "table" or #q[10] == 0)
        and not listingOk(list[i], m) then
        bad = bad + 1
        ids[list[i] .. "@" .. m] = true
      end
    end
  end
  return bad, ids
end

-- The pre-fix index: every giver spawn under its smallest rectangle.
local function oldLister()
  local byMap = {}
  for id, q in pairs(ns._QD.Q) do
    if type(q[9]) == "table" then
      for i = 1, #q[9] do
        local packed = ns._QD.N[q[9][i]] and ns._QD.N[q[9][i]][2]
        for j = 1, type(packed) == "table" and #packed or 0 do
          local pts = packed[j][2]
          local x = type(pts) == "table" and pts[1] and pts[1][1]
          local y = type(pts) == "table" and pts[1] and pts[1][2]
          local m = QD.remapPointRect(packed[j][1], x, y, q[6])
          if m then
            byMap[m] = byMap[m] or {}
            byMap[m][id] = true
          end
        end
      end
    end
  end
  return function(m)
    local out = {}
    for id in pairs(byMap[m] or {}) do
      out[#out + 1] = id
    end
    return out
  end
end

H.describe("0.17.55 review: a starter is listed where its giver stands", function()
  H.it("The Hermit starts in Duskwood, not Deadwind Pass", function()
    QD.resetZoneLabels()
    local function has(list, id)
      for i = 1, list and #list or 0 do
        if list[i] == id then
          return true
        end
      end
      return false
    end
    H.isTrue(has(QD.questsStartingOn(DUSKWOOD), HERMIT), "Hermit not on Duskwood")
    H.isFalse(has(QD.questsStartingOn(1430), HERMIT), "Hermit listed on Deadwind Pass")
  end)

  H.it("Elaine Carevin is a Duskwood giver, not a Deadwind Pass one", function()
    ns.Planner.resetTownCaches()
    local function has(list)
      for i = 1, #list do
        if list[i].npc == ELAINE then
          return true
        end
      end
      return false
    end
    H.isTrue(has(ns.Planner.giversOn(DUSKWOOD)), "Elaine not on Duskwood")
    H.isFalse(has(ns.Planner.giversOn(1430)), "Elaine on Deadwind Pass")
  end)

  H.it("guard: every NPC-started quest is listed on its stored zone or a map holding its giver", function()
    QD.resetZoneLabels()
    local bad = badListings(QD.questsStartingOn)
    H.eq(bad, 0, "quests listed under a map that merely overlaps")
  end)

  H.it("negative control: the smallest-rectangle index fails the guard", function()
    local bad, ids = badListings(oldLister())
    H.isTrue(bad > 0, "guard cannot fail")
    H.isTrue(ids[HERMIT .. "@1430"], "Hermit@Deadwind not caught")
  end)
end)
