--[[
  Crowd-aware alternates (0.10.0).

  While you stand inside the current kill / loot step's area, a 2 s ticker
  samples three cheap signals:
    tapped   quest mobs (the step's creature IDs) that someone outside your
             group already tapped, from the nameplates and the target
    players  other players (not in your party or raid) among the nameplates
             and the target
    stall    seconds spent inside the area since the objective count last rose;
             about 30 s outside the area clears it
  Crowded = inside, a known objective count stalled for STALL_SECONDS, and
  either a recent tap by others or at least CROWD_PLAYERS other players.

  Every read goes through Core/Compat.lua and is tri-state. A secret value
  or an unknown is "no signal": it never counts a tap or a player, and an
  unreadable objective count clears the stall clock.

  The planner (Planner.crowdCheck) reads the verdict, names an alternate
  and, with the crowdAutoSwitch setting on, demotes the crowded step (and
  any area objective inside the same circles) for DEMOTE_SECONDS.
  State is session memory only; a reload starts clean.
]]

local ns = TrueLevel
local Crowd = {}
ns.Crowd = Crowd

Crowd.SAMPLE_SECONDS = 2
Crowd.STALL_SECONDS = 180
Crowd.TAP_MEMORY_SECONDS = 60
Crowd.CROWD_PLAYERS = 3
Crowd.DEMOTE_SECONDS = 600
-- A sample gap longer than this (loading screen, paused ticker) adds at
-- most this much to the stall clock.
Crowd.MAX_SAMPLE_GAP = 5
-- Time outside the area after which the stall clock starts over.
Crowd.OUTSIDE_RESET_SECONDS = 30
-- A crowded verdict flips back to clear only after this many clear samples
-- in a row (6 s at the 2 s ticker), so one empty plate sweep does not flap.
Crowd.CLEAR_SAMPLES = 3

-- Tests replace Crowd.now; the addon reads the client clock.
function Crowd.now()
  return ns.Compat and ns.Compat.time and ns.Compat.time() or 0
end

local state = nil
local demoted = {}
local lastVerdict = false
local clearStreak = 0

function Crowd.reset()
  state = nil
  demoted = {}
  lastVerdict = false
  clearStreak = 0
end

function Crowd.state()
  return state
end

-- Kill / loot step whose quest still has open objectives.
function Crowd.isWatchable(step, world)
  if not step or not step.quest or not world then
    return false
  end
  if step.kind ~= "complete" and step.kind ~= "use" then
    return false
  end
  if not (ns.Areas and ns.Areas.isAreaObjective and ns.Areas.isAreaObjective(step, world)) then
    return false
  end
  return ns.Engine.objectivesOpen(world, step.quest) and true or false
end

function Crowd.clustersFor(step, world)
  if step.area then
    return step.area
  end
  if ns.Areas and ns.Areas.clustersForQuest then
    return ns.Areas.clustersForQuest(step.quest, world)
  end
  return nil
end

function Crowd.inside(step, world)
  if not world or not world.x or not world.y then
    return false
  end
  local clusters = Crowd.clustersFor(step, world)
  if type(clusters) ~= "table" or #clusters == 0 then
    return false
  end
  return ns.Areas.inArea(clusters, world.x, world.y, world.mapID) and true or false
end

-- Creature IDs that count for this quest: kill targets (row 17) and the
-- creatures that drop its loot items (row 19 through the item table).
-- 0.17.43: with world, only the still-open objectives' creatures
-- (Targeting.openWant), so a finished Prowler 8/8 is no quest mob; with
-- no world, or a log that cannot say, every creature counts.
function Crowd.mobIds(questID, world)
  local Q = ns._QD and ns._QD.Q
  local q = Q and questID and Q[questID]
  local set, any = {}, false
  if not q or not ns.QuestDB or not ns.QuestDB.objectiveCreatures then
    return set, false
  end
  local T = ns.Targeting
  local want = world and T and T.openWant and T.openWant(world, questID) or nil
  local ids = ns.QuestDB.objectiveCreatures(questID, want)
  for i = 1, #ids do
    set[ids[i]] = true
    any = true
  end
  return set, any
end

-- Sum of numFulfilled over the quest's objectives, or nil when any count
-- is missing or secret.
function Crowd.objectiveCount(world, questID)
  local q = world and world.onQuest and world.onQuest[questID]
  local objs = q and q.objectives
  if type(objs) ~= "table" or #objs == 0 then
    return nil
  end
  local C = ns.Compat
  local total = 0
  for i = 1, #objs do
    local n = objs[i].numFulfilled
    if type(n) ~= "number" or (C and C.isSecret(n)) then
      return nil
    end
    total = total + n
  end
  return total
end

-- One pass over the target and the nameplates. Returns tapped quest mobs
-- and other players; secrets and unknowns count as nothing.
function Crowd.scanUnits(mobs)
  local C = ns.Compat
  local units = { "target" }
  local plates = C.nameplateUnits and C.nameplateUnits() or {}
  for i = 1, #plates do
    units[#units + 1] = plates[i]
  end
  local tapped, players = 0, 0
  local seen = {}
  for i = 1, #units do
    local u = units[i]
    local dup = false
    for s = 1, #seen do
      if C.unitIsUnit(u, seen[s]) == true then
        dup = true
        break
      end
    end
    if not dup and C.unitExists(u) == true then
      seen[#seen + 1] = u
      if C.unitIsPlayer(u) == true then
        -- Count only a plain false from every check; a secret or missing
        -- read (nil) never counts a player.
        if C.unitIsUnit(u, "player") == false and C.unitInParty(u) == false
          and C.unitInRaid(u) == false then
          players = players + 1
        end
      else
        local id = C.unitNpcId(u)
        if id and mobs[id] and C.unitIsTapDenied(u) == true then
          tapped = tapped + 1
        end
      end
    end
  end
  return tapped, players
end

-- Record one sample for step. Cheap: returns at once when the step is not
-- a watchable area objective.
function Crowd.sample(step, world, now)
  now = now or Crowd.now()
  if not step or not Crowd.isWatchable(step, world) then
    state = nil
    return nil
  end
  if not state or state.stepId ~= step.id then
    state = { stepId = step.id, quest = step.quest, stall = 0 }
  end
  local s = state
  local inside = Crowd.inside(step, world)
  local count = Crowd.objectiveCount(world, step.quest)
  local gap = s.at and math.min(math.max(now - s.at, 0), Crowd.MAX_SAMPLE_GAP) or 0
  if inside then
    s.outside = 0
  else
    s.outside = (s.outside or 0) + gap
    if s.outside >= Crowd.OUTSIDE_RESET_SECONDS then
      s.stall = 0
    end
  end
  if count == nil then
    s.stall = 0
  elseif s.count == nil or count > s.count then
    s.stall = 0
  elseif inside and s.inside then
    s.stall = s.stall + gap
  end
  s.count = count
  s.inside = inside
  s.at = now
  if inside then
    local mobs = Crowd.mobIds(step.quest, world)
    local tapped, players = Crowd.scanUnits(mobs)
    s.tapped = tapped
    s.players = players
    if tapped > 0 then
      s.lastTapAt = now
    end
  else
    s.tapped, s.players = 0, 0
  end
  return s
end

-- Verdict for step from the stored samples. Pure read.
function Crowd.assess(step, world, now)
  now = now or Crowd.now()
  local out = { crowded = false, inside = false, tapped = 0, players = 0, stall = 0 }
  local s = state
  if not step or not s or s.stepId ~= step.id then
    return out
  end
  out.inside = s.inside and true or false
  out.tapped = s.tapped or 0
  out.players = s.players or 0
  out.stall = s.stall or 0
  out.known = s.count ~= nil
  out.tappedRecent = s.lastTapAt ~= nil and (now - s.lastTapAt) <= Crowd.TAP_MEMORY_SECONDS
  out.crowded = out.inside and out.known and out.stall >= Crowd.STALL_SECONDS
    and (out.tappedRecent or out.players >= Crowd.CROWD_PLAYERS) or false
  return out
end

function Crowd.detail(v)
  local bits = {}
  if v.tappedRecent then
    bits[#bits + 1] = "quest mobs tapped by others"
  end
  if v.players >= Crowd.CROWD_PLAYERS then
    bits[#bits + 1] = v.players .. " other players"
  end
  bits[#bits + 1] = "no progress " .. math.floor(v.stall / 60) .. " min"
  return table.concat(bits, ", ")
end

-- Demote step for DEMOTE_SECONDS. Area objectives whose aim lies in the
-- same circles are demoted with it. Idempotent: an active demotion keeps
-- its original expiry.
-- Returns true when a new demotion was made.
function Crowd.demote(step, world, now)
  now = now or Crowd.now()
  if not step or not step.id then
    return false
  end
  local d = demoted[step.id]
  if d and d.untilAt > now then
    return false
  end
  demoted[step.id] = {
    untilAt = now + Crowd.DEMOTE_SECONDS,
    quest = step.quest,
    title = step.title,
    clusters = Crowd.clustersFor(step, world),
    prevState = state,
  }
  state = nil
  return true
end

-- Take back a demotion made this resolve (the planner found no other work
-- to switch to), restoring the samples so the hint stays up.
function Crowd.undemote(stepId)
  local d = stepId and demoted[stepId]
  if not d then
    return
  end
  demoted[stepId] = nil
  state = d.prevState
end

-- The "switched to" notice outlives the samples that caused it: it is kept
-- with the demotion and replayed by the planner until the demotion expires.
function Crowd.setNotice(stepId, text, why, now)
  local d = stepId and demoted[stepId]
  if d then
    d.notice = { text = text, why = why, crowdedId = stepId, crowdedTitle = d.title, switched = true, replay = true }
    d.noticeAt = now or Crowd.now()
  end
end

-- Most recent live notice, or nil.
function Crowd.activeNotice(now)
  now = now or Crowd.now()
  local best, bestAt
  for _, d in pairs(demoted) do
    if d.notice and d.untilAt > now and (not bestAt or d.noticeAt >= bestAt) then
      best, bestAt = d.notice, d.noticeAt
    end
  end
  if not best then
    return nil
  end
  return { text = best.text, why = best.why, crowdedId = best.crowdedId,
    crowdedTitle = best.crowdedTitle, switched = true, replay = true }
end

-- Drop expired demotions; true when one expired (the caller re-plans).
function Crowd.expire(now)
  now = now or Crowd.now()
  local any = false
  for id, d in pairs(demoted) do
    if d.untilAt <= now then
      demoted[id] = nil
      any = true
    end
  end
  return any
end

-- 0.17.38: a demotion is about competing for one quest's mobs, so it ends
-- when that quest has no open objectives left (turned in, ready to turn
-- in, or abandoned). Without this a turned-in Those Blasted Troggs! kept
-- every Gol'Bolar Quarry objective demoted for the rest of its 10 min and
-- the re-pick fell through to a pickup 900 yd away in Ironforge.
-- The planner calls this at the top of every plan. True when one ended.
function Crowd.dropFinished(world)
  -- An empty log is unknown (a transient capture), not "every quest done".
  if not world or not world.onQuest or next(world.onQuest) == nil then
    return false
  end
  local any = false
  for id, d in pairs(demoted) do
    if d.quest and not ns.Engine.objectivesOpen(world, d.quest) then
      demoted[id] = nil
      any = true
    end
  end
  return any
end

-- True when step sits in a crowded area: its own demotion, or an area
-- objective whose aim point is inside a demoted step's circles.
function Crowd.inDemotedArea(step, now)
  now = now or Crowd.now()
  if not step then
    return false
  end
  local d = step.id and demoted[step.id]
  if d and d.untilAt > now then
    return true
  end
  if step.kind ~= "complete" and step.kind ~= "use" then
    return false
  end
  local w = step.where
  if not w or not w.x or not w.y then
    return false
  end
  for _, e in pairs(demoted) do
    if e.untilAt > now and type(e.clusters) == "table" and #e.clusters > 0
      and ns.Areas.inArea(e.clusters, w.x, w.y, w.mapID) then
      return true
    end
  end
  return false
end

function Crowd.demotions(now)
  now = now or Crowd.now()
  local out = {}
  for id, d in pairs(demoted) do
    if d.untilAt > now then
      out[#out + 1] = { id = id, title = d.title, left = d.untilAt - now }
    end
  end
  table.sort(out, function(a, b)
    return a.id < b.id
  end)
  return out
end

function Crowd.autoSwitch()
  return ns.Settings and ns.Settings.get and ns.Settings.get("crowdAutoSwitch") == true or false
end

-- /tl crowd
function Crowd.report(result, world, now)
  now = now or Crowd.now()
  local step = result and result.current
  local lines = {}
  if not step or not Crowd.isWatchable(step, world) then
    lines[#lines + 1] = "Crowd: the current step is not a kill / loot area; nothing to watch."
  else
    local v = Crowd.assess(step, world, now)
    local mobs, anyMob = Crowd.mobIds(step.quest, world)
    lines[#lines + 1] = "Crowd: " .. ns.Util.stepTitle(step) .. (v.crowded and " (crowded)" or " (not crowded)")
    lines[#lines + 1] = "  inside area: " .. (v.inside and "yes" or "no")
    lines[#lines + 1] = "  quest mobs tapped by others: " .. v.tapped
      .. (v.tappedRecent and " (seen in the last minute)" or "")
      .. (anyMob and "" or " (no creature IDs for this quest)")
    lines[#lines + 1] = "  other players nearby: " .. v.players
    lines[#lines + 1] = "  no progress inside: " .. math.floor(v.stall) .. " s of " .. Crowd.STALL_SECONDS
      .. (v.known and "" or " (objective count unknown)")
  end
  local c = result and result.crowd
  if c and c.text then
    lines[#lines + 1] = "  " .. c.text
  end
  lines[#lines + 1] = "  auto-switch: " .. (Crowd.autoSwitch() and "on" or "off")
  local ds = Crowd.demotions(now)
  for i = 1, #ds do
    lines[#lines + 1] = "  demoted: " .. tostring(ds[i].title or ds[i].id) .. " for " .. math.ceil(ds[i].left / 60) .. " more min"
  end
  return lines
end

-- Ticker body: sample the shown step, re-plan when the verdict flips or a
-- demotion expires. No work unless the step is a watchable area objective.
function Crowd.tick()
  local now = Crowd.now()
  local replan = Crowd.expire(now)
  local result = ns.lastResult
  local step = result and result.current
  -- Cheap exit first: the live world is only read for a watchable step.
  local raw = false
  if step and ns.lastWorld and Crowd.isWatchable(step, ns.lastWorld) then
    local world = ns.Events and ns.Events.liveWorld and ns.Events.liveWorld() or ns.lastWorld
    Crowd.sample(step, world, now)
    raw = Crowd.assess(step, world, now).crowded
  else
    state = nil
  end
  -- Hysteresis: true holds until CLEAR_SAMPLES clear samples in a row.
  local verdict = raw
  if raw then
    clearStreak = 0
  elseif lastVerdict then
    clearStreak = clearStreak + 1
    verdict = clearStreak < Crowd.CLEAR_SAMPLES
  end
  if verdict ~= lastVerdict then
    clearStreak = 0
    lastVerdict = verdict
    replan = true
  end
  -- 0.17.39: the same beat samples an absent pickup giver.
  local A = ns.Availability
  if A and A.absentTick and ns.lastWorld then
    local accept = step and step.kind == "accept" and not step.itemStart
    local world = accept and ns.Events and ns.Events.liveWorld and ns.Events.liveWorld() or ns.lastWorld
    if A.absentTick(step, world, now) then
      replan = true
    end
  end
  -- 0.16.7: a ticker, so the re-plan is sliced across frames.
  if replan and ns.App and ns.App.requestResolve then
    ns.App:requestResolve("crowd")
  end
end

function Crowd.start()
  if Crowd.ticker or not ns.Compat.newTicker then
    return
  end
  Crowd.ticker = ns.Compat.newTicker(Crowd.SAMPLE_SECONDS, Crowd.tick)
end
