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

local function talk(w, available, fullList, emptyChecked)
  local saved = { App = ns.App, lastWorld = ns.lastWorld }
  ns.App = { activeGuide = function() return guide() end }
  ns.lastWorld = w
  local ok, err = pcall(function()
    ns.Availability.onDialogue(w, available, ELAINE, "Elaine Carevin", nil, fullList, emptyChecked)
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
