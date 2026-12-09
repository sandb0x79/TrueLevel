-- 0.17.34 fix/skill-objectives: Gregg's level 6 dwarf priest in Kharanos
-- learned First Aid and took "Camping 101: First Aid" (96047), objective
-- "Raise your first aid skill to 20", at skill 9. The main step became
-- "Complete Camping 101: First Aid. Raise your first aid skill to 20 1/1"
-- with the arrow on Thamner Pol (47.2, 52.6): the DB lists the trainer as a
-- creature objective, and Forever reports the unfinished objective as 1/1.
-- A skill raise is done anywhere, so it is a side line, never the route.
local H = arg.harness
local ns = TrueLevel

local DUN_MOROGH = 1426
local GREAT_OUTDOORS = 95998
local FIRST_AID = 96047
local FIRST_AID_TEXT = "Raise your first aid skill to 20"
-- Synthetic rows, not in the generated DB.
local SWORDS = 99901 -- a non-Camping weapon-skill quest
local MIXED = 99902 -- a skill raise plus a kill objective

local function resetChar()
  TrueLevelCharDB = { unavailable = {}, confirmed = {}, guides = {} }
  ns.charDB = TrueLevelCharDB
  ns.Availability.resetSession()
end

local function obj(text, have, need, finished, kind)
  return { text = text, numFulfilled = have, numRequired = need, finished = finished, type = kind or "monster" }
end

local function firstAid(finished)
  return {
    complete = finished,
    objectives = { obj(FIRST_AID_TEXT, 1, 1, finished) },
  }
end

-- Standing on Thamner Pol, the First Aid trainer, with First Aid known.
local function kharanos(onQuest, x, y)
  return ns.Snapshot.fromTest({
    level = 6, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = DUN_MOROGH, zone = "Dun Morogh", x = x or 47.2, y = y or 52.6,
    completed = { [GREAT_OUTDOORS] = true },
    onQuest = onQuest,
    skills = { ["first aid"] = true },
  })
end

local function guide()
  return ns.Registry.pickDefault({ faction = "Alliance", race = "Dwarf", level = 6, class = "PRIEST" })
end

local function resolve(w)
  return ns.Engine.resolve(guide(), w, ns.Progress.newEmpty())
end

local function describe(step)
  return step and (tostring(step.kind) .. " " .. tostring(step.quest) .. " " .. tostring(step.text)) or "nil"
end

-- Adds synthetic quest rows for one test and removes them after.
local function withRows(rows, fn)
  local Q = ns._QD.Q
  for id, row in pairs(rows) do
    Q[id] = row
  end
  ns.QuestDB.resetCaches()
  local ok, err = pcall(fn)
  for id in pairs(rows) do
    Q[id] = nil
  end
  ns.QuestDB.resetCaches()
  if not ok then
    error(err, 0)
  end
end

local function row(title)
  return { title, 10, 5, 0, 0, DUN_MOROGH, 0, 0, { 2326 }, nil, nil, { 2326 }, nil, nil, nil, nil, nil, nil, nil, 0 }
end

local function complete(id)
  return { kind = "complete", quest = id, id = "test-complete-" .. id, text = "Complete " .. id }
end

H.describe("0.17.34 skill-raise objectives are side lines", function()
  H.it("First Aid at skill 9: some other step leads and the side line is present", function()
    resetChar()
    local w = kharanos({ [FIRST_AID] = firstAid(false) })
    local r = resolve(w)
    H.notNil(r.current, "there is still a step")
    H.isFalse(r.current.quest == FIRST_AID, "current " .. describe(r.current))
    H.isFalse(r.next ~= nil and r.next.quest == FIRST_AID, "next " .. describe(r.next))
    local line = ns.Display.skillLine(r)
    H.eq(line, "Camping 101: First Aid: raise First Aid to 20 (craft anywhere)")
    H.isTrue(ns.Display.reminderLines(r):find(line, 1, true) ~= nil, "in the reminder lines")
    local rows = ns.Display.windowModel(r, w, {})
    local found = false
    for i = 1, #rows do
      if rows[i].key == "skillRaise" then
        found = true
        H.eq(rows[i].tier, "info")
      end
    end
    H.isTrue(found, "a skillRaise window row")
  end)

  H.it("the unfinished objective reads 0/1, not Forever's 1/1", function()
    local text, finished = ns.Display.objectiveLine(obj(FIRST_AID_TEXT, 1, 1, false))
    H.eq(text, FIRST_AID_TEXT .. "  0/1")
    H.isFalse(finished)
    local done = ns.Display.objectiveLine(obj(FIRST_AID_TEXT, 1, 1, true))
    H.eq(done, FIRST_AID_TEXT .. "  1/1")
    H.eq(ns.Display.objectiveLine(obj("Kobold Vermin slain", 4, 10, false)), "Kobold Vermin slain  4/10")
  end)

  H.it("objective complete: the turn-in is routed and the side line is gone", function()
    resetChar()
    local w = kharanos({ [FIRST_AID] = firstAid(true) })
    local r = resolve(w)
    H.eq(r.current and r.current.quest, FIRST_AID, "current " .. describe(r.current))
    H.eq(r.current and r.current.kind, "turnin")
    H.isNil(ns.Display.skillLine(r))
  end)

  H.it("every Camping 101 objective text is detected, whatever the profession", function()
    for _, skill in ipairs({ "alchemy", "blacksmithing", "cooking", "enchanting", "engineering",
      "fishing", "herbalism", "leatherworking", "mining", "skinning", "tailoring", "first aid" }) do
      local s, lvl = ns.QuestDB.skillObjective({ text = "Raise your " .. skill .. " skill to 20" })
      H.eq(s, skill)
      H.eq(lvl, 20)
    end
  end)

  H.it("a non-Camping weapon-skill quest is a side line too (synthetic row)", function()
    withRows({ [SWORDS] = row("Sword Practice") }, function()
      resetChar()
      local w = kharanos({ [SWORDS] = { complete = false,
        objectives = { obj("Raise Your Swords Skill To 25", 0, 1, false) } } })
      H.isTrue(ns.QuestDB.onlySkillObjectivesOpen(SWORDS, w))
      H.isFalse(ns.Planner.isActionable(complete(SWORDS), w, "need-complete"))
      H.isTrue(ns.Engine.skillOnlyStep(complete(SWORDS), w))
      local r = resolve(w)
      H.isFalse(r.current ~= nil and r.current.quest == SWORDS, "current " .. describe(r.current))
      H.eq(ns.Display.skillLine(r), "Sword Practice: raise Swords to 25 (anywhere)")
    end)
  end)

  H.it("a mixed quest keeps its route step for the other objective (synthetic row)", function()
    withRows({ [MIXED] = row("Field Medic") }, function()
      resetChar()
      local w = kharanos({ [MIXED] = { complete = false, objectives = {
        obj(FIRST_AID_TEXT, 0, 1, false),
        obj("Frostmane Troll slain: 2/8", 2, 8, false),
      } } })
      H.isFalse(ns.QuestDB.onlySkillObjectivesOpen(MIXED, w))
      H.isTrue(ns.Planner.isActionable(complete(MIXED), w, "need-complete"), "kill objective still routes")
      H.eq(ns.Display.skillLine({ skillRaise = ns.QuestDB.skillReminders(w) }),
        "Field Medic: raise First Aid to 20 (craft anywhere)")
      -- Kill part done, skill part open: now only the side line.
      w.onQuest[MIXED].objectives[2] = obj("Frostmane Troll slain: 8/8", 8, 8, true)
      H.isTrue(ns.QuestDB.onlySkillObjectivesOpen(MIXED, w))
      H.isFalse(ns.Planner.isActionable(complete(MIXED), w, "need-complete"))
    end)
  end)

  H.it("negative control: a normal kill quest is unaffected", function()
    resetChar()
    local KILL = 313 -- "The Grizzled Den": collect Wendigo Manes in Dun Morogh
    local w = kharanos({ [KILL] = { complete = false,
      objectives = { obj("Wendigo Mane: 3/8", 3, 8, false, "item") } } })
    H.isNil(ns.QuestDB.skillObjective(w.onQuest[KILL].objectives[1]))
    H.isFalse(ns.QuestDB.onlySkillObjectivesOpen(KILL, w))
    H.isTrue(ns.Planner.isActionable(complete(KILL), w, "need-complete"))
    H.isFalse(ns.Engine.skillOnlyStep(complete(KILL), w))
    H.eq(#ns.QuestDB.skillReminders(w), 0)
    H.isNil(ns.Display.skillLine(resolve(w)))
  end)
end)
