-- 0.17.1 blocked-action catcher (Core/Blocked.lua).
local H = arg.harness
local ns = TrueLevel
local B = ns.Blocked

local function withPrint(fn)
  local printed = {}
  local saved = ns.print
  ns.print = function(s)
    printed[#printed + 1] = s
  end
  local ok, err = pcall(fn, printed)
  ns.print = saved
  if not ok then
    error(err, 0)
  end
end

local function fresh()
  B.clear({})
  local db = {}
  ns.accountDB, TrueLevelAccountDB = db, db
  return db
end

H.describe("0.17.1 blocked: records only TrueLevel's own blocked calls", function()
  H.it("records a forbidden call and prints once", function()
    local db = fresh()
    withPrint(function(printed)
      B.onEvent(nil, "ADDON_ACTION_FORBIDDEN", "TrueLevel", "SetRaidTarget()")
      H.eq(#db.blocked, 1)
      H.eq(db.blocked[1].func, "SetRaidTarget()")
      H.eq(db.blocked[1].event, "ADDON_ACTION_FORBIDDEN")
      H.eq(#printed, 1)
      H.isTrue(printed[1]:find("SetRaidTarget()", 1, true) ~= nil)
    end)
  end)

  H.it("negative control: another addon's name records nothing", function()
    local db = fresh()
    withPrint(function(printed)
      B.onEvent(nil, "ADDON_ACTION_FORBIDDEN", "SomeOtherAddon", "Foo()")
      H.eq(#(db.blocked or {}), 0)
      H.eq(B.pendingCount(), 0)
      H.eq(#printed, 0)
    end)
  end)

  H.it("entries before the saved table exists merge on ADDON_LOADED", function()
    B.clear({})
    ns.accountDB, TrueLevelAccountDB = nil, nil
    withPrint(function()
      B.onEvent(nil, "ADDON_ACTION_BLOCKED", "TrueLevel", "Early()")
      H.eq(B.pendingCount(), 1)
      local db = {}
      TrueLevelAccountDB = db
      B.onEvent(nil, "ADDON_LOADED", "OtherAddon")
      H.eq(B.pendingCount(), 1, "other addon's load does not merge")
      B.onEvent(nil, "ADDON_LOADED", "TrueLevel")
      H.eq(B.pendingCount(), 0)
      H.eq(db.blocked[1].func, "Early()")
    end)
    ns.accountDB, TrueLevelAccountDB = nil, nil
  end)

  H.it("keeps the last 20", function()
    local db = fresh()
    withPrint(function()
      for i = 1, 25 do
        B.onEvent(nil, "ADDON_ACTION_FORBIDDEN", "TrueLevel", "F" .. i)
      end
    end)
    H.eq(#db.blocked, 20)
    H.eq(db.blocked[1].func, "F6")
    H.eq(db.blocked[20].func, "F25")
  end)

  H.it("breadcrumb keeps the last 15, oldest first", function()
    for i = 1, 20 do
      B.crumb("EV" .. i)
    end
    local last = B.lastEvents()
    H.eq(#last, 15)
    H.eq(last[1], "EV6")
    H.eq(last[15], "EV20")
  end)

  H.it("entry carries the breadcrumb; lines are newest first, at most 5; clear empties", function()
    local db = fresh()
    withPrint(function()
      for i = 1, 7 do
        B.onEvent(nil, "ADDON_ACTION_FORBIDDEN", "TrueLevel", "G" .. i)
      end
    end)
    H.eq(#db.blocked[1].lastEvents, 15)
    local lines = B.lines(db)
    H.eq(#lines, 5)
    H.isTrue(lines[1]:find("G7", 1, true) == 1)
    B.clear(db)
    H.eq(#db.blocked, 0)
    H.eq(B.lines(db)[1], "No blocked calls logged.")
  end)
end)
