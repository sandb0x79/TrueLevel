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
ns.version = "0.1.0"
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
end

function App:activeGuide()
  local id = ns.Progress.getGuideId()
  local guide = ns.Registry.get(id)
  if guide then
    return guide
  end
  guide = ns.Registry.pickDefault(ns.lastWorld)
  if guide then
    ns.Progress.setGuideId(guide.id)
  end
  return guide
end

function App:capture()
  local guide = self:activeGuide()
  ns.lastWorld = ns.Snapshot.capture(guide)
  return ns.lastWorld, guide
end

function App:resolve(reason)
  local world, guide = self:capture()
  if not guide then
    if ns.UI then
      ns.UI:showEmpty("No guide loaded.")
    end
    return nil
  end
  local progress = ns.Progress.forGuide(guide.id)
  local result = ns.Engine.resolve(guide, world, progress)
  ns.Progress.saveGuide(guide.id, progress)
  if result.inconsistent and reason ~= "resync" then
    ns.dprint("state moved (" .. tostring(reason) .. "): " .. tostring(progress.lastStepId or "?") .. " -> " .. tostring(result.current and result.current.id or "done"))
  end
  if ns.UI then
    ns.UI:render(guide, result, world)
  end
  if ns.Arrow then
    ns.Arrow:update(result.current, world)
  end
  return result
end

function App:resync(reason)
  local world, guide = self:capture()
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

function App:skip()
  local world, guide = self:capture()
  if not guide then
    return
  end
  local progress = ns.Progress.forGuide(guide.id)
  local result = ns.Engine.resolve(guide, world, progress)
  if result.current then
    ns.Engine.skip(progress, result.current)
    ns.Progress.saveGuide(guide.id, progress)
  end
  return self:resolve("skip")
end

function App:markDone()
  local world, guide = self:capture()
  if not guide then
    return
  end
  local progress = ns.Progress.forGuide(guide.id)
  local result = ns.Engine.resolve(guide, world, progress)
  if result.current then
    ns.Engine.markDone(progress, result.current)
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
  ns.Engine.previous(guide, world, progress)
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
