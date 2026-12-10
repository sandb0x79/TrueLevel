-- 0.17.32 fix/giver-empty-gossip: in Kharanos a level 6 dwarf turned in
-- "The Great Outdoors" (95998) and took Camping 101: Herbalism (96055),
-- Skinning (96056) and Cooking (96629) from Eric Brighthammer (265813).
-- Eric's gossip then showed only "Greetings, traveler." with no quests,
-- yet the step and arrow still said "Talk to Eric Brighthammer": the other
-- Camping 101 quests (one per profession, each needing that profession)
-- stayed as DB pickups.
local H = arg.harness
local ns = TrueLevel

local DUN_MOROGH = 1426
local ERIC = 265813
local GREAT_OUTDOORS = 95998
local HERB, SKIN, COOK = 96055, 96056, 96629
local LEATHER, MINING, FIRST_AID = 96031, 96046, 96047

-- NIL marks a global the test removes (a table cannot hold nil).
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
  local ok, err = pcall(fn)
  for k, s in pairs(saved) do
    _G[k] = s.v
  end
  if not ok then
    error(err, 0)
  end
end

local function resetChar()
  TrueLevelCharDB = { unavailable = {}, confirmed = {}, guides = {} }
  ns.charDB = TrueLevelCharDB
  ns.Availability.resetSession()
end

-- Standing next to Eric (46.6, 53.8) with the three quests he took.
local function kharanos(fields)
  fields = fields or {}
  return ns.Snapshot.fromTest({
    level = 6, class = "WARRIOR", race = "Dwarf", faction = "Alliance",
    mapID = DUN_MOROGH, zone = "Dun Morogh", x = 46.7, y = 53.9,
    completed = { [GREAT_OUTDOORS] = true },
    onQuest = {
      [HERB] = { complete = false, objectives = {} },
      [SKIN] = { complete = false, objectives = {} },
      [COOK] = { complete = false, objectives = {} },
    },
    skills = fields.skills,
    targetNpcId = fields.target and ERIC or nil,
    targetNpcName = fields.target and "Eric Brighthammer" or nil,
  })
end

local function guide()
  return ns.Registry.pickDefault({ faction = "Alliance", race = "Dwarf", level = 6, class = "WARRIOR" })
end

local function resolve(w)
  return ns.Engine.resolve(guide(), w, ns.Progress.newEmpty())
end

local function isEricPickup(step)
  if not step or step.kind ~= "accept" then
    return false
  end
  local ids = ns.Planner.npcIdsForStep(step) or {}
  for i = 1, #ids do
    if ids[i] == ERIC then
      return true
    end
  end
  return false
end

local function anyEricPickup(r)
  if isEricPickup(r.current) then
    return true
  end
  for _, list in ipairs({ r.later or {}, r.nearby or {}, r.steps or {} }) do
    for i = 1, #list do
      if isEricPickup(list[i]) then
        return true
      end
    end
  end
  return false
end

H.describe("0.17.32 Eric Brighthammer with nothing left to give", function()
  H.it("baseline: with no skill read, the other Camping 101 quests are Eric pickups", function()
    resetChar()
    local r = resolve(kharanos({ target = true }))
    H.isTrue(isEricPickup(r.current), "current " .. tostring(r.current and r.current.text))
  end)

  H.it("an empty gossip from Eric marks his remaining DB pickups and the step moves on", function()
    resetChar()
    local w = kharanos({ target = true })
    local saved = { App = ns.App, lastWorld = ns.lastWorld }
    ns.App = { activeGuide = function() return guide() end }
    ns.lastWorld = w
    local ok, err = pcall(function()
      ns.Availability.onDialogue(w, {}, ERIC, "Eric Brighthammer", nil, true, true)
    end)
    ns.App, ns.lastWorld = saved.App, saved.lastWorld
    if not ok then
      error(err, 0)
    end
    H.notNil(ns.Availability.getMark(LEATHER), "Leatherworking marked")
    H.notNil(ns.Availability.getMark(MINING), "Mining marked")
    H.isNil(ns.Availability.getMark(HERB), "a quest in the log is never marked")
    local r = resolve(kharanos({ target = true }))
    H.isFalse(isEricPickup(r.current), "current " .. tostring(r.current and r.current.text))
  end)

  H.it("a later gossip that offers one of them confirms it again (marks recover)", function()
    resetChar()
    local w = kharanos({ target = true })
    local saved = { App = ns.App, lastWorld = ns.lastWorld }
    ns.App = { activeGuide = function() return guide() end }
    ns.lastWorld = w
    local ok, err = pcall(function()
      ns.Availability.onDialogue(w, {}, ERIC, "Eric Brighthammer", nil, true, true)
      ns.Availability.onDialogue(w, { { questID = FIRST_AID, title = "Camping 101: First Aid" } },
        ERIC, "Eric Brighthammer", nil, true)
    end)
    ns.App, ns.lastWorld = saved.App, saved.lastWorld
    if not ok then
      error(err, 0)
    end
    H.isNil(ns.Availability.getMark(FIRST_AID), "offered again, mark cleared")
    H.notNil(ns.Availability.getMark(LEATHER), "still not offered")
  end)

  H.it("a profession quest needs that profession when the skill list is known", function()
    resetChar()
    local skills = { herbalism = true, skinning = true, cooking = true }
    local r = resolve(kharanos({ skills = skills }))
    H.isFalse(anyEricPickup(r), "no Camping 101 pickup for a profession the character lacks")
    H.isFalse(ns.QuestDB.eligible(LEATHER, kharanos({ skills = skills })), "Leatherworking needs Leatherworking")
    H.isTrue(ns.QuestDB.eligible(LEATHER, kharanos({ skills = { leatherworking = true } })), "with the skill it is open")
    H.isTrue(ns.QuestDB.eligible(LEATHER, kharanos()), "an unknown skill list gates nothing")
  end)

  H.it("Compat.skillNames reads the skill lines on an English client, and gives up elsewhere", function()
    with({
      GetLocale = function() return "enUS" end,
      GetNumSkillLines = function() return 3 end,
      GetSkillLineInfo = function(i)
        local name = ({ "Professions", "Herbalism", "Skinning" })[i]
        return name, i == 1, i == 1
      end,
    }, function()
      local s = ns.Compat.skillNames()
      H.isTrue(s and s.herbalism and s.skinning and true or false)
      H.isNil(s.leatherworking)
    end)
    with({
      GetLocale = function() return "enUS" end,
      GetNumSkillLines = function() return 2 end,
      GetSkillLineInfo = function(i)
        if i == 1 then return "Weapon Skills", true, true end
        return "Professions", true, false
      end,
    }, function()
      local s = ns.Compat.skillNames()
      H.isNil(s, "collapsed header: unknown, nothing is gated")
      H.isTrue(ns.QuestDB.eligible(LEATHER, kharanos({ skills = s })), "Camping 101 pickup stays eligible")
    end)
    with({
      GetLocale = function() return "deDE" end,
      GetNumSkillLines = function() return 1 end,
      GetSkillLineInfo = function() return "Kräuterkunde" end,
    }, function()
      H.isNil(ns.Compat.skillNames(), "another locale: unknown, so nothing is gated")
    end)
    with({ GetNumSkillLines = NIL, GetSkillLineInfo = NIL }, function()
      H.isNil(ns.Compat.skillNames())
    end)
  end)

  -- 0.17.33: on Forever GetNumSkillLines lists nothing (Gregg's /run loop
  -- printed no rows), so the gate never closed. Spell knowledge answers.
  local HERB_APPRENTICE = 2366
  local function knows(ids)
    return function(spellID)
      return ids[spellID] == true
    end
  end

  H.it("spell fallback: an empty skill-line list falls through to the profession spells", function()
    resetChar()
    with({
      GetLocale = function() return "enUS" end,
      GetNumSkillLines = function() return 0 end,
      GetSkillLineInfo = function() return nil end,
      GetProfessions = NIL,
      IsPlayerSpell = knows({ [HERB_APPRENTICE] = true, [6603] = true }),
      IsSpellKnown = NIL,
    }, function()
      local s, source = ns.Compat.readSkills()
      H.eq(source, "spells")
      H.isTrue(s and s.herbalism == true or false, "Herbalism known by its Apprentice spell")
      H.isNil(s["first aid"])
      local w = kharanos({ skills = ns.Compat.skillNames() })
      H.isFalse(ns.QuestDB.eligible(FIRST_AID, w), "Camping 101: First Aid gated without First Aid")
      H.isFalse(ns.QuestDB.skillOk(FIRST_AID, w))
      H.isTrue(ns.QuestDB.skillOk(HERB, w), "Camping 101: Herbalism allowed with Herbalism")
      H.isFalse(anyEricPickup(resolve(w)), "no Camping 101 pickup left at Eric")
    end)
  end)

  H.it("spell fallback: IsSpellKnown alone works, and a higher rank counts", function()
    with({
      GetNumSkillLines = NIL, GetSkillLineInfo = NIL, GetProfessions = NIL,
      IsPlayerSpell = NIL,
      IsSpellKnown = knows({ [3274] = true }),
    }, function()
      local s, source = ns.Compat.readSkills()
      H.eq(source, "spells")
      H.isTrue(s["first aid"] == true, "Journeyman First Aid")
      H.isTrue(ns.QuestDB.skillOk(FIRST_AID, kharanos({ skills = s })))
    end)
  end)

  H.it("spell fallback: an API that knows nothing, not even Attack, is not an answer", function()
    with({
      GetNumSkillLines = NIL, GetSkillLineInfo = NIL, GetProfessions = NIL,
      IsPlayerSpell = function() return false end,
      IsSpellKnown = NIL,
    }, function()
      H.isNil(ns.Compat.skillNames(), "unknown, so nothing is gated")
    end)
    with({
      GetNumSkillLines = NIL, GetSkillLineInfo = NIL, GetProfessions = NIL,
      IsPlayerSpell = knows({ [6603] = true }),
      IsSpellKnown = NIL,
    }, function()
      -- Fails open: Forever may hide profession rank spells, so knowing
      -- only Attack is not proof of no professions.
      H.isNil(ns.Compat.skillNames(), "Attack only: unknown, nothing gated")
    end)
  end)

  H.it("GetProfessions answers first, by skill-line ID", function()
    with({
      GetLocale = function() return "deDE" end,
      GetProfessions = function() return 1, nil, nil, nil, 2 end,
      GetProfessionInfo = function(i)
        if i == 1 then return "Kräuterkunde", 0, 1, 75, 1, 0, 182 end
        return "Kochkunst", 0, 1, 75, 1, 0, 185
      end,
      IsPlayerSpell = knows({ [3273] = true, [6603] = true }),
    }, function()
      local s, source = ns.Compat.readSkills()
      H.eq(source, "professions")
      H.isTrue(s.herbalism == true and s.cooking == true)
      H.isNil(s["first aid"], "the spell source is not consulted once professions answered")
    end)
  end)

  H.it("all sources missing: unknown, no gate", function()
    resetChar()
    with({
      GetProfessions = NIL, GetProfessionInfo = NIL,
      GetNumSkillLines = NIL, GetSkillLineInfo = NIL,
      IsPlayerSpell = NIL, IsSpellKnown = NIL,
    }, function()
      local s, source = ns.Compat.readSkills()
      H.isNil(s)
      H.isNil(source)
      local w = kharanos({ skills = ns.Compat.skillNames(), target = true })
      H.isTrue(ns.QuestDB.eligible(FIRST_AID, w), "Camping 101: First Aid stays eligible")
      H.isTrue(isEricPickup(resolve(w).current), "Eric still ranks first, as before the gate")
    end)
  end)

  H.it("every Camping 101 title gates on a profession the readers know", function()
    local known = {}
    for i = 1, #ns.Compat.PROFESSIONS do
      local p = ns.Compat.PROFESSIONS[i]
      known[p.name] = true
      H.eq(#p.spells, 4, p.name .. " has four rank spells")
    end
    for title, skill in pairs(ns.QuestDB.SKILL_BY_TITLE) do
      H.isTrue(known[skill] == true, title .. " -> " .. skill)
    end
  end)

  H.it("/tl probe prints the skill source, the window and the marks", function()
    resetChar()
    ns.Availability.mark(LEATHER, "not-offered", { npc = ERIC })
    local savedNpc, savedEvents, savedSlash = ns.Compat.unitNpcId, ns.Events, ns.Slash
    with({ SlashCmdList = {} }, function()
      assert(loadfile((TrueLevelRoot or ".") .. "/Slash.lua"))()
    end)
    ns.Compat.unitNpcId = function(unit)
      return unit == "target" and ERIC or nil
    end
    ns.Events = { lastDialogue = { reason = "gossip", npcId = ERIC, npcName = "Eric Brighthammer",
      answered = true, count = 0, recheck = "re-read 0 offers, marked pickups" } }
    local ok, err = pcall(function()
      with({
        GetNumSkillLines = NIL, GetSkillLineInfo = NIL, GetProfessions = NIL,
        IsPlayerSpell = knows({ [HERB_APPRENTICE] = true }), IsSpellKnown = NIL,
      }, function()
        local lines = ns.Slash.probeLines()
        H.eq(#lines, 5)
        H.eq(lines[1], "skills: spells -> herbalism")
        H.eq(lines[2], "window: none")
        H.isTrue(lines[3]:find("answered true, 0 available, re-check re-read 0 offers", 1, true) ~= nil, lines[3])
        -- 0.17.39: no C_Calendar in the harness, so the event line says unknown.
        H.isTrue(lines[4]:find("^calendar .*: no answer, event pickups hidden") ~= nil, lines[4])
        H.isTrue(lines[5]:find("target 265813", 1, true) ~= nil, lines[5])
        H.isTrue(lines[5]:find("96031", 1, true) ~= nil, lines[5])
      end)
    end)
    ns.Compat.unitNpcId, ns.Events, ns.Slash = savedNpc, savedEvents, savedSlash
    if not ok then
      error(err, 0)
    end
  end)
end)
