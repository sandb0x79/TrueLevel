-- 0.17.38 fix/local-before-city: Gregg's level 10 dwarf priest stood in
-- Gol'Bolar Quarry (Dun Morogh 68.6, 54.6) with three open objectives
-- there (Stolen Blasting Powder 0/16, The Public Servant 0/10, Never
-- Saddle on Quality 0/6), yet the main step was "Talk to Jemma
-- Quikswitch" for Data Hoarders, about 900 yd away in Ironforge. The panel
-- still showed "Crowded at Those Blasted Troggs!: switched to ...".
-- Cause: the crowd demotion made at Those Blasted Troggs! (auto-switch on)
-- outlived the quest. Troggs was turned in, but for the rest of the 10 min
-- every objective whose aim lay in the Troggs circles stayed demoted, so
-- the re-pick fell through to the far pickup. A demotion now ends when its
-- quest has no open objectives left.
local H = arg.harness
local ns = TrueLevel

local DUN_MOROGH = 1426
local TROGGS = 432
local POWDER, SERVANT, PELTS = 95214, 433, 95212
local LOCAL_WORK = { [POWDER] = true, [SERVANT] = true, [PELTS] = true }
local DATA_HOARDERS = 95041 -- Jemma Quikswitch, Ironforge
local QUARRY = { 68.6, 54.6 }
-- Ready turn-ins whose enders stand in Ironforge: The Reports, Desperate
-- Prayer, Camping 101 Herbalism and Skinning.
local IRONFORGE_TURNINS = { [291] = true, [5635] = true, [96055] = true, [96056] = true }

-- Pickups Gregg had already done by level 10 (Kharanos and around), so
-- the far pickup left is the Ironforge one, as on his screen.
local DONE = { 95213, 95998, 95217, 314, 99159, 99160, 317, 313, 5541, 98322, 99158, 99161, 99162, 318, 98319, 384, 412,
  98321, 400, 312, 98326, 315, 2160, 310, 3364 }

local clock = 1000

local function objective(text, have, need, kind)
  return { { text = text .. ": " .. have .. "/" .. need, type = kind or "item", finished = have >= need,
    numFulfilled = have, numRequired = need } }
end

-- troggs: "open", "done" (turned in) or nil (never taken).
-- localsDone: the three quarry quests are finished and turned in.
local function at(pos, troggs, localsDone)
  local log = {
    [291] = { complete = true, objectives = {} }, -- The Reports
    [413] = { complete = true, objectives = {} }, -- Shimmer Stout
    [5635] = { complete = true, objectives = {} }, -- Desperate Prayer
    [96055] = { complete = true, objectives = {} }, -- Camping 101: Herbalism
    [96056] = { complete = true, objectives = {} }, -- Camping 101: Skinning
  }
  local done = {}
  for _, q in ipairs(DONE) do
    done[q] = true
  end
  if localsDone then
    done[POWDER], done[SERVANT], done[PELTS] = true, true, true
  else
    log[POWDER] = { complete = false, objectives = objective("Stolen Blasting Powder", 0, 16) }
    log[SERVANT] = { complete = false, objectives = objective("Rockjaw Bonesnapper slain", 0, 10, "monster") }
    log[PELTS] = { complete = false, objectives = objective("Pristine Leopard Pelt", 0, 6) }
  end
  if troggs == "open" then
    log[TROGGS] = { complete = false, objectives = objective("Rockjaw Skullthumper slain", 0, 6, "monster") }
  elseif troggs == "done" then
    done[TROGGS] = true
  end
  return ns.Snapshot.fromTest({
    level = 10, class = "PRIEST", race = "Dwarf", faction = "Alliance",
    mapID = DUN_MOROGH, zone = "Dun Morogh", x = pos[1], y = pos[2],
    onQuest = log, completed = done, skills = { herbalism = true, skinning = true },
  })
end

local function guide()
  return ns.Registry.pickDefault({ faction = "Alliance", race = "Dwarf", level = 10, class = "PRIEST" })
end

local function describe(step)
  return step and (tostring(step.kind) .. " " .. tostring(step.quest) .. " " .. tostring(step.title or step.text)) or "nil"
end

-- Runs fn with auto-switch on, a pinned clock and a clean crowd memory.
local function scenario(fn)
  local prevNow, prevAssess = ns.Crowd.now, ns.Crowd.assess
  local prevAccount, prevNs = TrueLevelAccountDB, ns.accountDB
  TrueLevelAccountDB = ns.Progress.defaultsAccount()
  ns.accountDB = TrueLevelAccountDB
  TrueLevelCharDB = { unavailable = {}, confirmed = {}, guides = {} }
  ns.charDB = TrueLevelCharDB
  ns.Availability.resetSession()
  ns.Crowd.reset()
  ns.Crowd.now = function() return clock end
  ns.Settings.set("crowdAutoSwitch", true)
  local ok, err = pcall(fn)
  ns.Crowd.now, ns.Crowd.assess = prevNow, prevAssess
  ns.Crowd.reset()
  TrueLevelAccountDB = prevAccount
  ns.accountDB = prevNs
  if not ok then
    error(err, 0)
  end
end

-- Gregg's crowd at the Troggs: the verdict is pinned crowded for that
-- quest (the samples themselves are crowd_spec's job), one resolve makes
-- the demotion, then the verdict is real again.
local function crowdedAtTroggs(progress)
  local real = ns.Crowd.assess
  ns.Crowd.assess = function(step, w, now)
    if step and step.quest == TROGGS then
      return { crowded = true, inside = true, known = true, tapped = 1, tappedRecent = true, players = 3, stall = 200 }
    end
    return real(step, w, now)
  end
  local r = ns.Engine.resolve(guide(), at(QUARRY, "open"), progress)
  ns.Crowd.assess = real
  return r
end

H.describe("0.17.38 local objectives before a far city pickup", function()
  H.it("setup: the crowd at the Troggs demotes it and switches away", function()
    scenario(function()
      local r = crowdedAtTroggs(ns.Progress.newEmpty())
      H.isTrue(r.crowd ~= nil and r.crowd.switched == true, "switched: " .. tostring(r.crowd and r.crowd.text))
      H.eq(#ns.Crowd.demotions(clock), 1)
    end)
  end)

  H.it("Troggs turned in: the main step is quarry work, not Jemma in Ironforge", function()
    scenario(function()
      local progress = ns.Progress.newEmpty()
      crowdedAtTroggs(progress)
      clock = clock + 120
      local r = ns.Engine.resolve(guide(), at(QUARRY, "done"), progress)
      H.isTrue(r.current ~= nil and LOCAL_WORK[r.current.quest] == true, "current " .. describe(r.current))
      H.isTrue(r.current.quest ~= DATA_HOARDERS, "not Data Hoarders")
      H.eq(#ns.Crowd.demotions(clock), 0, "the Troggs demotion ended with the quest")
      H.isTrue(r.crowd == nil or not r.crowd.switched, "no stale 'switched to' notice")
    end)
  end)

  H.it("Troggs objectives done but not yet turned in also ends the demotion", function()
    scenario(function()
      local progress = ns.Progress.newEmpty()
      crowdedAtTroggs(progress)
      clock = clock + 120
      local w = at(QUARRY, "open")
      w.onQuest[TROGGS] = { complete = true, objectives = {} }
      ns.Engine.resolve(guide(), w, progress)
      H.eq(#ns.Crowd.demotions(clock), 0)
    end)
  end)

  H.it("negative control: Troggs still open keeps its demotion for the 10 min", function()
    scenario(function()
      local progress = ns.Progress.newEmpty()
      crowdedAtTroggs(progress)
      clock = clock + 120
      ns.Engine.resolve(guide(), at(QUARRY, "open"), progress)
      H.eq(#ns.Crowd.demotions(clock), 1, "still demoted while its quest is open")
    end)
  end)

  H.it("negative control: with the quarry work done, the route leaves for the far stops", function()
    scenario(function()
      local w = at(QUARRY, "done", true)
      local r = ns.Engine.resolve(guide(), w, ns.Progress.newEmpty())
      H.notNil(r.current, "a current step")
      H.isTrue(not LOCAL_WORK[r.current.quest], "current " .. describe(r.current))
      H.isTrue(ns.Planner.stepYards(r.current, w) > ns.Planner.NEAR_YARDS, "a far stop: " .. describe(r.current))
    end)
  end)

  H.it("negative control: with the quarry work and Kharanos turn-ins done, the step is an Ironforge stop", function()
    scenario(function()
      local w = at(QUARRY, "done", true)
      -- Shimmer Stout went back to Kharanos; the rest wait in Ironforge.
      w.onQuest[413] = nil
      w.completed[413] = true
      w.completed[414] = true -- Stout to Kadrell, its follow-up
      local r = ns.Engine.resolve(guide(), w, ns.Progress.newEmpty())
      H.notNil(r.current, "a current step")
      local q = r.current.quest
      local stop = q == DATA_HOARDERS or (r.current.kind == "turnin" and IRONFORGE_TURNINS[q] == true)
      H.isTrue(stop, "an Ironforge stop: " .. describe(r.current))
    end)
  end)
end)
