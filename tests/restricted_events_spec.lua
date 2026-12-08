-- 0.17.2 guard: Events never registers a restricted event (the combat log).
-- Registering one raises the "blocked from an action only available to the
-- Blizzard UI" popup at load, even inside pcall.
local H = arg.harness
local ns = TrueLevel
local Events = ns.Events

-- Names of handlers (or registered events) that are restricted.
local function violations(handlers, restricted)
  local bad = {}
  for event in pairs(handlers) do
    if restricted[event] then
      bad[#bad + 1] = event
    end
  end
  table.sort(bad)
  return bad
end

H.describe("0.17.2 restricted events", function()
  H.it("the restricted list names the combat log events", function()
    H.isTrue(Events.RESTRICTED.COMBAT_LOG_EVENT_UNFILTERED)
    H.isTrue(Events.RESTRICTED.COMBAT_LOG_EVENT)
  end)

  H.it("Events.handlers holds no restricted event", function()
    H.eq(#violations(Events.handlers, Events.RESTRICTED), 0)
  end)

  H.it("negative control: the check fails when a restricted handler is added", function()
    Events.handlers.COMBAT_LOG_EVENT_UNFILTERED = function() end
    local bad = violations(Events.handlers, Events.RESTRICTED)
    Events.handlers.COMBAT_LOG_EVENT_UNFILTERED = nil
    H.eq(#bad, 1)
    H.eq(bad[1], "COMBAT_LOG_EVENT_UNFILTERED")
  end)

  H.it("registerAll skips a restricted event even if a handler exists", function()
    Events.handlers.COMBAT_LOG_EVENT = function() end
    local registered = {}
    local target = {
      RegisterEvent = function(_, event)
        registered[event] = true
      end,
    }
    Events.registerAll(target)
    Events.handlers.COMBAT_LOG_EVENT = nil
    H.isNil(registered.COMBAT_LOG_EVENT)
    H.isNil(registered.COMBAT_LOG_EVENT_UNFILTERED)
    H.isTrue(registered.PLAYER_REGEN_ENABLED, "other events still register")
  end)
end)
