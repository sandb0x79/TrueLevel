-- 0.17.53 feat/elite-solo: Gregg's level 20 dwarf priest was sent to
-- "Shadow Magic" (115, level 23, Redridge, Marshal Marris N 382), an
-- elite quest (Questie prints [23+]), and in Loch Modan to WANTED:
-- Chok'sul [22+], Vyrin's Revenge [20+] and Mercenaries [19+]. Solo, an
-- elite quest is a last resort: it never leads while other work exists,
-- and wherever it is shown it says "Elite: group suggested". In a party it
-- is ordinary work. Auto-accept refuses it solo ("elite"). The flag comes
-- from DB/Elite.lua (tools/build_elite.py: quest_template.Type 1) plus the
-- client's live quest tag.
local H = arg.harness
local ns = TrueLevel
local Q = ns.QuestDB

local REDRIDGE, LOCH = 1433, 1432
local SHADOW_MAGIC = 115
local MERCENARIES, CHOKSUL, VYRIN = 255, 256, 271
local KOBOLD = 7 -- Kobold Camp Cleanup, an ordinary quest
local SHOES = 118 -- The Price of Shoes, an ordinary level 18 Redridge quest
local JITTERS = 5 -- Jitters' Growling Gut, an ordinary Duskwood quest
local NOTE = "Elite: group suggested"

local function withSettings(fn)
  local prevAccount, prevNs = TrueLevelAccountDB, ns.accountDB
  local prevChar, prevCharNs = TrueLevelCharDB, ns.charDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  TrueLevelCharDB = ns.Progress.defaultsChar()
  ns.charDB = TrueLevelCharDB
  -- Shadow Magic is +3 at level 20; the default "Max quest level above
  -- you" (2) would defer it as Later and hide the bug. Gregg was offered
  -- it, so his slider allows +3.
  ns.Settings.set("overLevel", 3)
  local ok, err = pcall(fn)
  TrueLevelAccountDB, ns.accountDB = prevAccount, prevNs
  TrueLevelCharDB, ns.charDB = prevChar, prevCharNs
  if not ok then
    error(err, 0)
  end
end

-- Gregg at Marshal Marris (the Shadow Magic giver) in Lakeshire.
local function world(groupKind, onQuest, mapID)
  local fields = {
    level = 20, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = mapID or REDRIDGE, onQuest = onQuest, groupKind = groupKind or "solo",
    completed = { [20] = true }, -- Blackrock Menace, Shadow Magic's prerequisite
  }
  local w = ns.Snapshot.fromTest(fields)
  local giver = Q.starterWhere(SHADOW_MAGIC, w)
  if not mapID then
    w.x, w.y = giver.x, giver.y
  end
  return w
end

local function guide()
  return ns.Registry.pickDefault({ faction = "Alliance", race = "Dwarf", level = 20, class = "PRIEST" })
end

local function stepFor(kind, id, w)
  return Q.makeStep(kind, id, w)
end

-- A two-step guide: Shadow Magic at your feet, an ordinary on-level
-- pickup across the zone. Nearest-first would pick the elite.
local function eliteVsFar(w)
  local elite = stepFor("accept", SHADOW_MAGIC, w)
  local far = stepFor("accept", SHOES, w)
  far.where = { mapID = REDRIDGE, x = 15, y = 70 }
  elite.id, far.id = "elite", "far"
  return { id = "elite-test", title = "Elite", faction = "Alliance", minLevel = 1, maxLevel = 60,
    steps = { elite, far } }
end

H.describe("0.17.53 elite quests: the data", function()
  H.it("Shadow Magic and the three Loch Modan elites are flagged; ordinary quests are not", function()
    H.isTrue(Q.isElite(SHADOW_MAGIC), "115 Shadow Magic")
    H.isTrue(Q.isElite(MERCENARIES), "255 Mercenaries")
    H.isTrue(Q.isElite(CHOKSUL), "256 WANTED: Chok'sul")
    H.isTrue(Q.isElite(VYRIN), "271 Vyrin's Revenge")
    H.isFalse(Q.isElite(KOBOLD), "negative control: Kobold Camp Cleanup")
    H.isFalse(Q.isElite(JITTERS), "negative control: Jitters' Growling Gut")
    H.isFalse(Q.isElite(nil), "nil id")
  end)

  H.it("the client's Elite tag on a quest in the log adds an elite the DB lacks", function()
    local w = world("solo", { [KOBOLD] = { complete = false, objectives = {}, eliteTag = true } })
    H.isTrue(ns.Planner.isEliteStep({ kind = "complete", quest = KOBOLD }, w))
    H.isFalse(ns.Planner.isEliteStep({ kind = "accept", quest = JITTERS }, w), "untagged, not in DB/Elite.lua")
  end)
end)

H.describe("0.17.53 elite quests solo: a last resort", function()
  H.it("Gregg's case: at 20 solo, standing at its giver, Shadow Magic does not lead", function()
    withSettings(function()
      local w = world("solo")
      H.isTrue(ns.Planner.shouldDeprioritize(stepFor("accept", SHADOW_MAGIC, w), w), "deprioritized")
      local r = ns.Engine.resolve(guide(), w, ns.Progress.newEmpty())
      H.isTrue(r.current ~= nil, "a step leads")
      H.isTrue(r.current.quest ~= SHADOW_MAGIC, "Shadow Magic leads")
      H.isFalse(ns.Planner.isEliteStep(r.current, w), "an elite leads: " .. tostring(r.current.quest))
      H.isFalse(r.next and ns.Planner.isEliteStep(r.next, w), "an elite is Next while other work exists")
      -- The elite at your feet, ordinary work across the zone: the far work leads.
      r = ns.Engine.resolve(eliteVsFar(w), w, ns.Progress.newEmpty())
      H.eq(r.current and r.current.quest, SHOES, "the far ordinary pickup leads")
    end)
  end)

  H.it("with nothing else left, the elite is still offered (last resort)", function()
    withSettings(function()
      local w = world("solo")
      local g = eliteVsFar(w)
      g.steps = { g.steps[1] }
      local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
      H.isTrue(r.current ~= nil, "a step leads")
    end)
  end)

  H.it("in the log solo, its objective sinks below other work too", function()
    withSettings(function()
      local open = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 3 } } }
      local w = world("solo", { [SHADOW_MAGIC] = open })
      H.isTrue(ns.Planner.shouldDeprioritize(stepFor("complete", SHADOW_MAGIC, w), w))
      local r = ns.Engine.resolve(guide(), w, ns.Progress.newEmpty())
      H.isTrue(r.current and r.current.quest ~= SHADOW_MAGIC, "Shadow Magic objective leads")
    end)
  end)

  H.it("Loch Modan: Chok'sul, Vyrin's Revenge and Mercenaries never lead solo", function()
    withSettings(function()
      local w = world("solo", nil, LOCH)
      w.x, w.y = 35, 47 -- Thelsamar
      local r = ns.Engine.resolve(guide(), w, ns.Progress.newEmpty())
      H.isTrue(r.current ~= nil, "a step leads")
      for _, id in ipairs({ MERCENARIES, CHOKSUL, VYRIN }) do
        H.isTrue(r.current.quest ~= id, "elite leads: " .. id)
        H.isTrue(ns.Planner.shouldDeprioritize(stepFor("accept", id, w), w), "deprioritized " .. id)
      end
    end)
  end)

  H.it("a ready elite still turns in", function()
    withSettings(function()
      local w = world("solo", { [SHADOW_MAGIC] = { complete = true, objectives = {} } })
      local turnin = stepFor("turnin", SHADOW_MAGIC, w)
      H.isFalse(ns.Planner.shouldDeprioritize(turnin, w))
      H.isTrue(ns.Planner.nearbyWeight(turnin, 0, w) < 50, "ranked as nearby work, not a last resort")
      local g = eliteVsFar(w)
      turnin.id = "turnin"
      g.steps[1] = turnin
      local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
      H.eq(r.current and r.current.quest, SHADOW_MAGIC, "standing at Marris with it done")
      H.eq(r.current and r.current.kind, "turnin")
    end)
  end)

  H.it("an elite is never a town stop", function()
    withSettings(function()
      local w = world("solo")
      local town = ns.Planner.currentTown(w, REDRIDGE)
      if town then
        H.isFalse(ns.Planner.isTownStop(stepFor("accept", SHADOW_MAGIC, w), w, town))
      end
    end)
  end)
end)

H.describe("0.17.53 elite quests in a party: ordinary work", function()
  H.it("not deprioritized, and leads when it is the nearest work", function()
    withSettings(function()
      local w = world("party")
      local elite = stepFor("accept", SHADOW_MAGIC, w)
      H.isFalse(ns.Planner.shouldDeprioritize(elite, w), "party")
      local raid = world("raid")
      H.isTrue(ns.Planner.shouldDeprioritize(stepFor("accept", SHADOW_MAGIC, raid), raid), "raid counts as solo")
      local r = ns.Engine.resolve(eliteVsFar(w), w, ns.Progress.newEmpty())
      H.eq(r.current and r.current.quest, SHADOW_MAGIC, "party: the elite leads")
      local solo = world("solo")
      r = ns.Engine.resolve(eliteVsFar(solo), solo, ns.Progress.newEmpty())
      H.isTrue(r.current and r.current.quest ~= SHADOW_MAGIC, "negative control: solo it does not")
    end)
  end)
end)

H.describe("0.17.53 elite quests: the note", function()
  H.it("solo the note reads Elite: group suggested; in a party a plain Elite; none for ordinary quests", function()
    local solo, party = world("solo"), world("party")
    H.eq(ns.Planner.eliteNote(stepFor("accept", SHADOW_MAGIC, solo), solo), NOTE)
    H.eq(ns.Planner.eliteNote(stepFor("accept", SHADOW_MAGIC, party), party), "Elite")
    H.isNil(ns.Planner.eliteNote(stepFor("accept", KOBOLD, solo), solo))
  end)

  H.it("current, Next, Pick up and Later rows carry it", function()
    local w = world("solo")
    local elite = stepFor("accept", SHADOW_MAGIC, w)
    local plain = stepFor("accept", KOBOLD, w)
    H.isTrue((ns.Display.stepNote(elite, w) or ""):find(NOTE, 1, true) ~= nil, "current body note")
    H.isNil(ns.Display.stepNote(plain, w) and ns.Display.stepNote(plain, w):find(NOTE, 1, true), "plain has no note")
    H.isTrue(ns.Display.nextHint(elite, w):find(NOTE, 1, true) ~= nil, "Next")
    local pick, detail = ns.Display.pickupHint({ elite, plain }, 3, w)
    H.isTrue(pick:find(NOTE, 1, true) ~= nil, "Pick up text")
    H.isTrue(detail[1]:find(NOTE, 1, true) ~= nil, "Pick up hover")
    H.isTrue(detail[2]:find(NOTE, 1, true) == nil, "Pick up plain entry")
    local later = ns.Display.laterHint({ elite }, w)
    H.isTrue(later:find(NOTE, 1, true) ~= nil, "Later")
    local rows = ns.Display.windowModel({ current = elite, next = elite, pickups = { elite } }, w, { showNext = true })
    local hits = 0
    for _, row in ipairs(rows) do
      if (row.text or ""):find(NOTE, 1, true) then
        hits = hits + 1
      end
    end
    H.eq(hits, 3, "body, Next and Pick up rows in the window model")
  end)

  H.it("/tl why and /tl avail name it", function()
    withSettings(function()
      local w = world("solo")
      local r = ns.Engine.resolve(guide(), w, ns.Progress.newEmpty())
      local lines = ns.Planner.formatWhy({ { kind = "accept", title = "Shadow Magic", quest = SHADOW_MAGIC,
        elite = ns.Planner.eliteNote(stepFor("accept", SHADOW_MAGIC, w), w) } })
      H.isTrue(lines[1]:find(NOTE, 1, true) ~= nil, "why line")
      for _, e in ipairs(r.whyList or {}) do
        if e.quest == SHADOW_MAGIC then
          H.eq(e.elite, NOTE, "why entry for Shadow Magic")
        elseif e.quest and not Q.isElite(e.quest) then
          H.isNil(e.elite, "why entry for " .. tostring(e.quest))
        end
      end
      local report = ns.Planner.availReport(w, r, ns.Progress.newEmpty())
      local found
      for _, list in ipairs({ report.offered, report.excluded }) do
        for _, row in ipairs(list) do
          if row.quest == SHADOW_MAGIC then
            found = row
          end
        end
      end
      H.isTrue(found ~= nil, "Shadow Magic in /tl avail")
      H.eq(found.elite, NOTE)
      local text = table.concat(ns.Planner.formatAvail(report), "\n")
      H.isTrue(text:find(NOTE, 1, true) ~= nil, "avail text names it")
    end)
  end)
end)

H.describe("0.17.53 elite quests: auto-accept", function()
  H.it("solo it refuses with elite; in a party it accepts; all mode accepts", function()
    withSettings(function()
      local base = { route = true, level = 20, qlevel = 23, mode = "route" }
      local function ctx(extra)
        local c = {}
        for k, v in pairs(base) do
          c[k] = v
        end
        for k, v in pairs(extra) do
          c[k] = v
        end
        return c
      end
      local ok, why = ns.Automate.shouldAccept(SHADOW_MAGIC, ctx({ elite = true, party = false }))
      H.isFalse(ok)
      H.eq(why, "elite")
      ok = ns.Automate.shouldAccept(SHADOW_MAGIC, ctx({ elite = true, party = true }))
      H.isTrue(ok, "party")
      ok = ns.Automate.shouldAccept(SHADOW_MAGIC, ctx({ elite = true, party = false, mode = "all" }))
      H.isTrue(ok, "all mode")
      ok, why = ns.Automate.shouldAccept(SHADOW_MAGIC, ctx({ dungeon = true, party = true }))
      H.isFalse(ok, "a dungeon quest stays refused in a party")
      H.eq(why, "elite")
    end)
  end)

  H.it("the live context reads the DB flag and the group kind", function()
    withSettings(function()
      local prev = ns.lastWorld
      ns.lastWorld = world("solo")
      local c = ns.Automate.routeCtx(SHADOW_MAGIC, { route = true, qlevel = 23 })
      H.isTrue(c.elite, "elite from DB/Elite.lua")
      H.isFalse(c.party, "solo")
      local ok, why = ns.Automate.shouldAccept(SHADOW_MAGIC, c)
      H.isFalse(ok)
      H.eq(why, "elite")
      ns.lastWorld = world("party")
      c = ns.Automate.routeCtx(SHADOW_MAGIC, { route = true, qlevel = 23 })
      H.isTrue(c.party, "party")
      H.isTrue((ns.Automate.shouldAccept(SHADOW_MAGIC, c)), "party accepts")
      ns.lastWorld = world("solo")
      c = ns.Automate.routeCtx(KOBOLD, { route = true, qlevel = 20 })
      H.isFalse(c.elite, "negative control: ordinary quest")
      ns.lastWorld = prev
    end)
  end)
end)

-- 0.17.53 review: nearbyWeight's kill branches (+3 or orange: 42) ran
-- before the sink-to-60 rule, so an elite objective in the log still led
-- solo ahead of far on-level work.
local function eliteObjectiveVsFar(w, kind)
  local g = eliteVsFar(w)
  local elite = stepFor(kind or "complete", SHADOW_MAGIC, w)
  -- +3 kill mobs at level 20: the 42 branch, short of red (deferred).
  elite.id, elite.kill, elite.mobLevel = "elite", true, 23
  elite.where = { mapID = REDRIDGE, x = w.x, y = w.y }
  g.steps[1] = elite
  return g, elite
end

local OPEN = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 3 } } }

H.describe("0.17.53 elite quests: every step kind sinks solo", function()
  H.it("solo, an elite kill objective at +3 in the log weighs 60 and the far pickup leads", function()
    withSettings(function()
      -- Shadow Magic's own mobs sit above +2; the slider lets them in, so
      -- the step reaches the kill branches instead of red (Later).
      ns.Settings.set("overMobLevel", 10)
      local w = world("solo", { [SHADOW_MAGIC] = OPEN })
      for _, kind in ipairs({ "accept", "complete", "use" }) do
        local _, elite = eliteObjectiveVsFar(w, kind)
        H.eq(ns.Planner.nearbyWeight(elite, 0, w), 60, "solo " .. kind)
      end
      local r = ns.Engine.resolve((eliteObjectiveVsFar(w)), w, ns.Progress.newEmpty())
      H.eq(r.current and r.current.quest, SHOES, "the far ordinary pickup leads")
    end)
  end)

  H.it("in a party the elite objective may lead", function()
    withSettings(function()
      ns.Settings.set("overMobLevel", 10)
      local w = world("party", { [SHADOW_MAGIC] = OPEN })
      local g, elite = eliteObjectiveVsFar(w)
      H.isTrue(ns.Planner.nearbyWeight(elite, 0, w) < 50, "party: ranked as nearby work")
      local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
      H.eq(r.current and r.current.quest, SHADOW_MAGIC, "party: the elite leads")
    end)
  end)

  H.it("a ready elite still turns in ahead of the far pickup", function()
    withSettings(function()
      local w = world("solo", { [SHADOW_MAGIC] = { complete = true, objectives = {} } })
      local g = eliteVsFar(w)
      local turnin = stepFor("turnin", SHADOW_MAGIC, w)
      turnin.id = "turnin"
      g.steps[1] = turnin
      H.isTrue(ns.Planner.nearbyWeight(turnin, 0, w) < 50)
      local r = ns.Engine.resolve(g, w, ns.Progress.newEmpty())
      H.eq(r.current and r.current.kind, "turnin")
      H.eq(r.current and r.current.quest, SHADOW_MAGIC)
    end)
  end)
end)

H.describe("0.17.53 elite quests in Complete everything", function()
  H.it("solo they are still done, but last; in a party they lead as usual", function()
    withSettings(function()
      ns.Settings.set("efficiencyMode", "complete")
      local solo = world("solo")
      H.isTrue(ns.Planner.shouldDeprioritize(stepFor("accept", SHADOW_MAGIC, solo), solo), "solo")
      local r = ns.Engine.resolve(eliteVsFar(solo), solo, ns.Progress.newEmpty())
      H.eq(r.current and r.current.quest, SHOES, "solo: the far ordinary pickup leads")
      local g = eliteVsFar(solo)
      g.steps = { g.steps[1] }
      r = ns.Engine.resolve(g, solo, ns.Progress.newEmpty())
      H.eq(r.current and r.current.quest, SHADOW_MAGIC, "solo, nothing else left: still offered")
      local party = world("party")
      H.isFalse(ns.Planner.shouldDeprioritize(stepFor("accept", SHADOW_MAGIC, party), party), "party")
      r = ns.Engine.resolve(eliteVsFar(party), party, ns.Progress.newEmpty())
      H.eq(r.current and r.current.quest, SHADOW_MAGIC, "party: the elite leads")
    end)
  end)
end)

H.describe("0.17.53 group kind", function()
  H.it("a world without groupKind counts as solo and never asks the client", function()
    local prev = ns.Compat.groupKind
    local asked = 0
    ns.Compat.groupKind = function()
      asked = asked + 1
      return "party"
    end
    local ok, err = pcall(function()
      H.isFalse(ns.Planner.inParty({ level = 20 }), "nil groupKind")
      H.isFalse(ns.Planner.inParty(nil), "nil world")
      H.isTrue(ns.Planner.inParty({ groupKind = "party" }))
      H.eq(asked, 0, "client calls")
    end)
    ns.Compat.groupKind = prev
    if not ok then
      error(err, 0)
    end
  end)
end)
