--[[
  Sliced re-plan (0.16.7).

  One App:resolve costs 30 to 45 ms live, all in one frame, which shows as
  a hitch. Event paths (Core/Events.lua, the crowd ticker) call
  App:requestResolve instead, which lands here. The capture and
  Engine.resolve run in a coroutine that one OnUpdate frame resumes with a
  BUDGET_MS budget per frame; the planner gives the frame back at safe
  points through Util.maybeYield. When the coroutine finishes, the apply
  phase (save, targets, party, window, arrow, buttons, overlay) runs in
  that frame, exactly as App:resolve runs it. The window and arrow update a
  few frames later than before; nothing else changes.

  Rules:
    - One run at a time. A request during a run marks it dirty; when the
      run applies, exactly one more run starts (never more than one queued).
      A request before the run's first slice simply joins that run.
    - App:resolve (slash, skip, undo, /tl perf) cancels any run, then runs
      synchronously and returns the result.
    - The run's memo state (Util.swapMemoState) is swapped in on each resume
      and out on each yield. Cancel, error and finish all drop it, so the
      memo is closed in every case and no caller between slices sees it.
    - An error inside the run is caught by coroutine.resume, printed with
      ns.dprint, and nothing is applied.
    - A run older than MAX_MS is cancelled and one synchronous resolve runs.
]]

local ns = TrueLevel
local Replan = {}
ns.Replan = Replan

Replan.BUDGET_MS = 3
Replan.MAX_MS = 2000

-- Millisecond clock (debugprofilestop in game). nil = Compat.profileClock()
-- on first use; tests put a fake clock here.
Replan.clock = nil

-- Stats of the last run that finished (slices, yields, maxSliceMs,
-- totalMs, reason), and the last error. Read by tests and the bench.
Replan.last = nil
Replan.lastError = nil

-- run = { co, job = { reason, before }, memo, started, slices, yields,
-- maxSliceMs }. pending = the one queued rerun, { reason, before }.
local run = nil
local pending = nil
local frame = nil

local function clock()
  if not Replan.clock then
    Replan.clock = ns.Compat.profileClock()
  end
  return Replan.clock()
end

-- The OnUpdate script is set only while there is work, so an idle addon
-- pays nothing per frame. Offline there is no CreateFrame; tests call
-- Replan.tick themselves.
local function setDriving(on)
  if not frame then
    if not on or type(CreateFrame) ~= "function" then
      return
    end
    frame = CreateFrame("Frame")
  end
  if on then
    frame:SetScript("OnUpdate", function()
      Replan.tick()
    end)
  else
    frame:SetScript("OnUpdate", nil)
  end
end

local function start(reason, before)
  local job = { reason = reason, before = before }
  local co = coroutine.create(function()
    if job.before then
      job.before()
    end
    return ns.App:compute()
  end)
  run = { co = co, job = job, memo = nil, started = clock(), slices = 0, yields = 0, maxSliceMs = 0 }
  setDriving(true)
end

-- Folds a new request into a job that has not started yet. The latest
-- reason wins; a wish to auto-resync first is never dropped.
local function merge(job, reason, before)
  job.reason = reason
  job.before = job.before or before
end

-- App:requestResolve lands here. before (optional) runs at the start of
-- the run, inside the coroutine (Events uses it for the auto-resync check).
function Replan.request(reason, before)
  if run and run.slices == 0 then
    merge(run.job, reason, before)
  elseif run then
    if pending then
      merge(pending, reason, before)
    else
      pending = { reason = reason, before = before }
    end
  else
    start(reason, before)
  end
end

-- Drops any run in flight (its memo state goes with it) and the queued
-- rerun. App:resolve calls this before it resolves synchronously.
function Replan.cancel()
  run = nil
  pending = nil
  setDriving(false)
end

function Replan.busy()
  return run ~= nil
end

function Replan.queued()
  return pending ~= nil
end

-- One slice of a run: install the slice and the run's memo state, resume
-- its coroutine until it yields, finishes or errors, then take both away
-- again. r = { co, memo, slices, yields, maxSliceMs }. Returns what
-- coroutine.resume returned.
function Replan.resume(r, budgetMs)
  local U = ns.Util
  local t0 = clock()
  local s = { co = r.co, clock = Replan.clock, deadline = t0 + budgetMs, count = 0, yields = 0 }
  U.setSlice(s)
  local outer = U.swapMemoState(r.memo)
  local ok, out = coroutine.resume(r.co)
  r.memo = U.swapMemoState(outer)
  U.setSlice(nil)
  local ms = clock() - t0
  r.slices = r.slices + 1
  r.yields = r.yields + s.yields
  if ms > r.maxSliceMs then
    r.maxSliceMs = ms
  end
  return ok, out
end

-- Runs fn sliced, back to back, until it finishes: the same coroutine,
-- slices and memo swap as a real run, without frames, App or apply. For
-- tests and tools/bench_resolve.lua. onSlice(r), if given, runs between
-- slices (where a frame would end). Returns ok, result, r.
function Replan.runToEnd(fn, budgetMs, onSlice)
  local r = { co = coroutine.create(fn), memo = nil, slices = 0, yields = 0, maxSliceMs = 0 }
  while true do
    local ok, out = Replan.resume(r, budgetMs or Replan.BUDGET_MS)
    if not ok or coroutine.status(r.co) == "dead" then
      return ok, out, r
    end
    if onSlice then
      onSlice(r)
    end
  end
end

-- One frame of work: resume the run for up to BUDGET_MS, then apply it if
-- it finished. Starts the queued rerun when nothing is running.
function Replan.tick()
  if not run then
    if not pending then
      setDriving(false)
      return
    end
    local p = pending
    pending = nil
    start(p.reason, p.before)
  end
  local r = run
  local t0 = clock()
  if t0 - r.started > Replan.MAX_MS then
    local reason = r.job.reason
    Replan.cancel()
    ns.dprint("re-plan ran over " .. Replan.MAX_MS .. " ms (" .. tostring(reason) .. "); resolving at once")
    ns.App:resolve(reason)
    return
  end
  local ok, out = Replan.resume(r, Replan.BUDGET_MS)
  if run ~= r then
    -- Cancelled from inside the slice; whatever it produced is stale.
    return
  end
  if not ok then
    run = nil
    Replan.lastError = out
    ns.dprint("re-plan failed (" .. tostring(r.job.reason) .. "): " .. tostring(out))
    return
  end
  if coroutine.status(r.co) ~= "dead" then
    return
  end
  run = nil
  Replan.last = {
    reason = r.job.reason,
    slices = r.slices,
    yields = r.yields,
    maxSliceMs = r.maxSliceMs,
    totalMs = clock() - r.started,
  }
  ns.App:apply(r.job.reason, out)
end
