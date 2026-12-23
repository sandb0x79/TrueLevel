--[[
  TrueLevel
  A leveling-guide addon for WoW: Forever (interface 16001).

  Design rule: the current step is always recomputed from the live quest log,
  completed-quest flags, and explicit user overrides. There is no incrementing
  step counter that can silently drift.
]]

local addonName, ns = ...
TrueLevel = ns
ns.addonName = addonName
ns.version = "0.17.78"
ns.debug = false

local function printMsg(msg)
  if DEFAULT_CHAT_FRAME then
    DEFAULT_CHAT_FRAME:AddMessage("|cffd4b06aTrueLevel|r " .. tostring(msg))
  end
end

ns.print = printMsg

function ns.dprint(msg)
  if ns.debug then
    printMsg("|cff888888" .. tostring(msg) .. "|r")
  end
end

ns.App = ns.App or {}
local App = ns.App

function App:init()
  ns.Progress.load()
  ns.Settings.load()
  if ns.UI then
    ns.UI:create()
  end
  if ns.Arrow then
    ns.Arrow:create()
  end
  if ns.SettingsUI then
    ns.SettingsUI:create()
  end
  if ns.MinimapButton then
    ns.MinimapButton:create()
  end
  if ns.MapOverlay then
    ns.MapOverlay:create()
  end
  if ns.QuestDB and ns.QuestDB.ensureAreas then
    ns.QuestDB.ensureAreas()
  end
end

function App:activeGuide(world)
  world = world or ns.lastWorld
  if ns.Progress.isGuideLocked() then
    local locked = ns.Registry.get(ns.Progress.getGuideId())
    if locked then
      return locked
    end
  end
  local picked = ns.Registry.pickDefault(world)
  if picked then
    ns.Progress.setGuideId(picked.id, false)
    return picked
  end
  return ns.Registry.get(ns.Progress.getGuideId())
end

-- One full capture per resolve. Picking the guide only needs level, faction
-- and the last known quest state, so the pre-pick world is an identity
-- capture plus the previous snapshot's completed / onQuest tables. Only the
-- very first capture of a session, with no previous snapshot, pays for a
-- second full scan.
-- 0.16.7: captureWorld does not publish ns.lastWorld, so a sliced re-plan
-- (Core/Replan.lua) that is cancelled midway leaves no trace; capture does.
function App:captureWorld()
  local lite
  if ns.lastWorld then
    lite = ns.Snapshot.captureIdentity()
    lite.completed = ns.lastWorld.completed or lite.completed
    lite.onQuest = ns.lastWorld.onQuest or lite.onQuest
  else
    lite = ns.Snapshot.capture(nil)
  end
  local guide = self:activeGuide(lite)
  return ns.Snapshot.capture(guide), guide
end

function App:capture()
  local world, guide = self:captureWorld()
  ns.lastWorld = world
  return world, guide
end

-- 0.16.7: a resolve has two halves. compute is the planning work (capture,
-- Engine.resolve, the bracket hand-off) and publishes nothing; apply
-- publishes the plan (save, targets, party, window, arrow, buttons,
-- overlay) in one go. App:resolve runs both at once; App:requestResolve
-- runs compute across frames and apply when it is done.
function App:compute()
  local world, guide = self:captureWorld()
  if not guide then
    return { world = world }
  end
  local progress = ns.Progress.forGuide(guide.id)
  local result = ns.Engine.resolve(guide, world, progress)
  local switched = false
  -- A route emptied by skipped zones is not a finished bracket.
  if result.done and #(result.zoneSkips or {}) == 0 and not ns.Progress.isGuideLocked() then
    local nxt = ns.Registry.nextGuide(guide, world)
    if nxt then
      switched = true
      guide = nxt
      world = ns.Snapshot.capture(guide)
      progress = ns.Progress.forGuide(guide.id)
      result = ns.Engine.resolve(guide, world, progress)
    end
  end
  return { guide = guide, world = world, progress = progress, result = result, switched = switched }
end

-- Synchronous: slash commands, skip, undo, /tl perf and anything that
-- needs the result now. Cancels a sliced run in flight first.
function App:resolve(reason)
  if ns.Replan then
    ns.Replan.cancel()
  end
  return self:apply(reason, self:compute())
end

-- 0.16.7: event paths re-plan through here, spread across frames
-- (Core/Replan.lua). before, if given, runs at the start of the run.
function App:requestResolve(reason, before)
  if not ns.Replan then
    if before then
      before()
    end
    return self:resolve(reason)
  end
  ns.Replan.request(reason, before)
end

function App:apply(reason, plan)
  local world, guide = plan.world, plan.guide
  ns.lastWorld = world
  if not guide then
    if ns.UI then
      ns.UI:showEmpty("No guide loaded.")
    end
    if ns.MapOverlay then
      ns.MapOverlay:clear()
    end
    if ns.Compat and ns.Compat.clearWaypoint then
      ns.Compat.clearWaypoint()
    end
    if ns.TargetButton then
      ns.TargetButton:update({})
    end
    return nil
  end
  local progress, result = plan.progress, plan.result
  if plan.switched then
    ns.Progress.setGuideId(guide.id, false)
    if reason == "slash" or reason == "manual" or reason == "login" then
      ns.print("Bracket complete. Now: " .. guide.title)
    end
  end
  -- 0.11.0: grey quests in the log are named once, never forced.
  if ns.Engine.greyNotices then
    local lines = ns.Engine.greyNotices(result, progress)
    for i = 1, #lines do
      ns.print(lines[i])
    end
  end
  ns.Progress.saveGuide(guide.id, progress)
  result.guideId = guide.id
  -- 0.15.0: one target list per resolve; the window line and the Target
  -- button both read result.targets.
  if ns.Targeting then
    result.targets = ns.Targeting.list(result, world)
  end
  -- 0.16.0: the Party block (empty when solo or Party sync is off).
  if ns.Party then
    result.party = ns.Party.windowLines(world)
  end
  -- 0.17.4: the log-full hint, once per resolve (Core/Cleanup.lua).
  if ns.Cleanup then
    result.logFull = ns.Cleanup.logFullHint(world.questCount, world.questCap or ns.Cleanup.DEFAULT_CAP, result)
  end
  -- 0.17.5: mount savings, once per resolve (Core/Mount.lua).
  if ns.Mount then
    result.mount = ns.Mount.refresh()
  end
  ns.lastResult = result
  -- 0.17.0 suggestion log: works only when the top step changed.
  if ns.Stats and ns.charDB then
    ns.Stats.observe(ns.Stats.db(ns.charDB), result, world, progress, guide, ns.timerSession, ns.Compat.epoch())
  end
  if ns.Travel and ns.Travel.noteFlight and not world.onTaxi then
    ns.Travel.noteFlight(result)
  end
  if result.inconsistent and reason ~= "resync" then
    ns.dprint("state moved (" .. tostring(reason) .. "): " .. tostring(progress.lastStepId or "?") .. " -> " .. tostring(result.current and result.current.id or "done"))
  end
  if ns.UI then
    ns.UI:render(guide, result, world)
  end
  if ns.Arrow then
    local aim = ns.Travel and ns.Travel.arrowStep and ns.Travel.arrowStep(result, world) or result.current
    ns.Arrow:update(aim, world)
  end
  if ns.HearthButton then
    ns.HearthButton:update(result)
  end
  if ns.TargetButton then
    ns.TargetButton:update(result.targets)
  end
  -- 0.17.4: an open Log cleanup panel follows the new plan (an abandon
  -- re-plans through QUEST_LOG_UPDATE and lands here).
  if ns.CleanupUI then
    ns.CleanupUI:refreshIfShown()
  end
  if ns.MapOverlay then
    ns.MapOverlay:show(result.current, world)
  elseif result.current == nil and ns.Areas then
    ns.Areas.clearOverlay()
  end
  return result
end

function App:resync(reason)
  local world, guide = self:capture()
  -- A full resync rereads the log: learned-spot baselines start over too,
  -- from the snapshot capture just took.
  if ns.Recorder and ns.Recorder.resetProgress then
    ns.Recorder.resetProgress()
  end
  if not guide then
    return self:resolve(reason or "resync")
  end
  local progress = ns.Progress.forGuide(guide.id)
  ns.Engine.resync(progress)
  ns.Progress.saveGuide(guide.id, progress)
  if reason == "slash" or reason == "manual" or reason == "guide" then
    ns.print("Resynced from quest log.")
  end
  return self:resolve("resync")
end

-- 0.11.0: skip acts on the step the window shows (ns.lastResult, the
-- planner's pick), not on a fresh engine call that may pick another step.
-- A fresh resolve is only the fallback before the first render.
function App:shownStep(guide, world, progress)
  local last = ns.lastResult
  if last and last.current and (last.guideId == nil or last.guideId == guide.id) then
    return last.current
  end
  return ns.Engine.resolve(guide, world, progress).current
end

App.UNDO_SECONDS = 10

local function now()
  if GetTime then
    return GetTime()
  end
  return os.time()
end

-- The Undo button shows for UNDO_SECONDS after a skip.
function App:undoVisible(at)
  return self.lastSkipAt ~= nil and ((at or now()) - self.lastSkipAt) <= self.UNDO_SECONDS
end

function App:afterSkip()
  self.lastSkipAt = now()
  if C_Timer and C_Timer.After then
    C_Timer.After(self.UNDO_SECONDS + 0.1, function()
      if ns.UI and ns.UI.syncUndo then
        ns.UI:syncUndo()
      end
    end)
  end
end

-- Generated steps (zone done, in flight) are never skipped themselves: a
-- skip would hide an id that is rebuilt every resolve and clutter undo.
-- Zone-done skips its target quest when it has one; In flight does nothing.
local function skippable(step)
  if not step then
    return nil
  end
  if step.inFlight then
    return nil
  end
  if step.zoneDone then
    local t = step.target
    if t and t.quest and not t.zoneDone and not t.inFlight then
      return t
    end
    return nil
  end
  return step
end

-- 0.17.0 suggestion log: a skip of the shown step marks its record.
function App.statsSkip()
  if ns.Stats and ns.charDB then
    ns.Stats.onSkip(ns.Stats.db(ns.charDB), ns.Compat.epoch())
  end
end

function App:skip()
  local world, guide = self:capture()
  if not guide then
    return
  end
  local progress = ns.Progress.forGuide(guide.id)
  local step = skippable(self:shownStep(guide, world, progress))
  if step then
    App.statsSkip()
    ns.Engine.skip(progress, step, guide)
    ns.Progress.saveGuide(guide.id, progress)
    self:afterSkip()
  end
  return self:resolve("skip")
end

function App:skipStep()
  local world, guide = self:capture()
  if not guide then
    return
  end
  local progress = ns.Progress.forGuide(guide.id)
  local step = skippable(self:shownStep(guide, world, progress))
  if step then
    App.statsSkip()
    ns.Engine.skipStep(progress, step)
    ns.Progress.saveGuide(guide.id, progress)
    self:afterSkip()
  end
  return self:resolve("skipstep")
end

function App:unskip()
  local world, guide = self:capture()
  if not guide then
    return
  end
  local progress = ns.Progress.forGuide(guide.id)
  local rec = ns.Engine.unskip(progress, guide)
  ns.Progress.saveGuide(guide.id, progress)
  self.lastSkipAt = nil
  if rec and rec.zone then
    ns.print(App.zoneBackText(rec.zone))
  elseif rec then
    ns.print("Unskipped " .. tostring(rec.id or rec.quest or "last step") .. ".")
  else
    ns.print("Nothing to unskip.")
  end
  return self:resolve("unskip")
end

-- /tl undo and the Undo button: revert the last skip.
function App:undo()
  return self:unskip()
end

-- Skipped (N) list for the window and /tl skipped.
function App:skipList()
  local guide = self:activeGuide()
  if not guide then
    return {}
  end
  return ns.Engine.skipList(ns.Progress.forGuide(guide.id), guide, ns.lastWorld)
end

-- The zone "Skip zone" acts on: the shown step's, else the player's. On a
-- taxi that is the step after landing. nil when neither is a known zone.
function App:zoneToSkip()
  local last = ns.lastResult
  local step = last and last.current
  if step and step.inFlight then
    step = last.next
  end
  local P = ns.Planner
  return P.knownZone(step and step.where and step.where.mapID)
    or P.knownZone(ns.Compat.bestMapForPlayer())
end

function App.zoneBackText(zone)
  local name = ns.Planner.zoneName(zone)
  return name .. " is back on your route. /tl skipzone " .. name .. " skips it again."
end

-- Take a zone off the route until the player puts it back.
function App:skipZone(zone)
  if not zone then
    ns.print("No zone to skip here. Type /tl skipzone <name>.")
    return
  end
  local name = ns.Planner.zoneName(zone)
  local undo = "/tl unskipzone " .. name .. " brings it back."
  if ns.Progress.skippedZones()[zone] then
    ns.print(name .. " is already skipped. " .. undo)
    return
  end
  if self:zoneToSkip() == zone then
    App.statsSkip()
  end
  local _, guide = self:capture()
  ns.Engine.skipZone(guide and ns.Progress.forGuide(guide.id), zone)
  self:afterSkip()
  ns.print("Skipping " .. name .. ": its quests are off your route. " .. undo)
  return self:resolve("skipzone")
end

function App:unskipZone(zone)
  ns.Progress.setZoneSkipped(zone, false)
  ns.print(App.zoneBackText(zone))
  return self:resolve("unskipzone")
end

function App:unskipEntry(entry)
  if entry and entry.zone then
    return self:unskipZone(entry.zone)
  end
  local guide = self:activeGuide()
  if not guide or not entry then
    return
  end
  local progress = ns.Progress.forGuide(guide.id)
  ns.Engine.unskipEntry(progress, guide, entry)
  ns.Progress.saveGuide(guide.id, progress)
  ns.print("Unskipped " .. tostring(entry.title) .. ".")
  return self:resolve("unskip")
end

function App:markDone()
  local world, guide = self:capture()
  if not guide then
    return
  end
  local progress = ns.Progress.forGuide(guide.id)
  -- fix/note-quest: Next acts on the step the window shows, like skip; a
  -- fresh resolve could pick another step than the one on screen.
  local step = self:shownStep(guide, world, progress)
  if step then
    ns.Engine.markDone(progress, step, guide)
    ns.Progress.saveGuide(guide.id, progress)
  end
  return self:resolve("done")
end

function App:next()
  local world, guide = self:capture()
  if not guide then
    return
  end
  local progress = ns.Progress.forGuide(guide.id)
  if progress.pinnedStepId then
    progress.pinnedStepId = nil
    ns.Progress.saveGuide(guide.id, progress)
    return self:resolve("next")
  end
  return self:markDone()
end

function App:previous()
  local world, guide = self:capture()
  if not guide then
    return
  end
  local progress = ns.Progress.forGuide(guide.id)
  ns.Engine.previous(guide, world, progress, self:shownStep(guide, world, progress))
  ns.Progress.saveGuide(guide.id, progress)
  return self:resolve("prev")
end

function App:resetGuide()
  local guide = self:activeGuide()
  if not guide then
    return
  end
  ns.Progress.resetGuide(guide.id)
  ns.print("Progress reset for " .. guide.title .. ".")
  return self:resolve("reset")
end
