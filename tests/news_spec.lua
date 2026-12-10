-- 0.17.37 what's new notes (Core/News.lua): drives the real News.onLogin,
-- News.compare, News.pending and News.recent.
local H = arg.harness
local ns = TrueLevel
local N = ns.News

local function run(db, fresh, current)
  local lines = {}
  local shown = N.onLogin(db, fresh, current, function(msg)
    lines[#lines + 1] = msg
  end)
  return lines, shown
end

H.describe("what's new notes", function()
  H.it("compares versions numerically, not as strings", function()
    H.eq(N.compare("0.17.9", "0.17.10"), -1)
    H.eq(N.compare("0.17.10", "0.17.9"), 1)
    H.eq(N.compare("0.17.10", "0.17.10"), 0)
    H.eq(N.compare("0.9.0", "0.17.0"), -1)
    H.eq(N.compare("junk", "0.0.1"), -1)
  end)

  H.it("existing DB with no lastSeenVersion sees 0.17.36 then 0.17.37", function()
    local db = { schema = 1, settings = {} }
    local lines, shown = run(db, false, "0.17.37")
    H.eq(shown, 2)
    H.isTrue(lines[1]:find("0.17.36", 1, true) ~= nil, lines[1])
    H.isTrue(lines[2]:find("0.17.37", 1, true) ~= nil, lines[2])
    H.eq(db.lastSeenVersion, "0.17.37")
  end)

  H.it("fresh install stores the version and prints nothing", function()
    local db = { schema = 1, settings = {} }
    local lines, shown = run(db, true, "0.17.37")
    H.eq(shown, 0)
    H.eq(#lines, 0)
    H.eq(db.lastSeenVersion, "0.17.37")
  end)

  H.it("same version prints nothing", function()
    local db = { schema = 1, settings = {}, lastSeenVersion = "0.17.37" }
    local lines = run(db, false, "0.17.37")
    H.eq(#lines, 0)
  end)

  H.it("only versions newer than the stored one are shown", function()
    local db = { schema = 1, settings = {}, lastSeenVersion = "0.17.36" }
    local lines = run(db, false, "0.17.37")
    H.eq(#lines, 1)
    H.isTrue(lines[1]:find("0.17.37", 1, true) ~= nil)
  end)

  H.it("catch-up prints oldest first and a rollback never lowers the stored version", function()
    local saved = N.NOTES
    N.NOTES = {
      { v = "0.17.10", text = "c" },
      { v = "0.17.9", text = "b" },
      { v = "0.17.8", text = "a" },
    }
    local db = { schema = 1, settings = {}, lastSeenVersion = "0.17.7" }
    local lines = run(db, false, "0.17.10")
    N.NOTES = saved
    H.eq(#lines, 3)
    H.isTrue(lines[1]:find("0.17.8", 1, true) ~= nil, lines[1])
    H.isTrue(lines[2]:find("0.17.9", 1, true) ~= nil, lines[2])
    H.isTrue(lines[3]:find("0.17.10", 1, true) ~= nil, lines[3])
    local db2 = { schema = 1, settings = {}, lastSeenVersion = "0.17.37" }
    local l2 = run(db2, false, "0.17.36")
    H.eq(#l2, 0)
    H.eq(db2.lastSeenVersion, "0.17.37")
  end)

  H.it("the setting off prints nothing but still stores the version", function()
    local db = { schema = 1, settings = { showNews = false } }
    local lines = run(db, false, "0.17.37")
    H.eq(#lines, 0)
    H.eq(db.lastSeenVersion, "0.17.37")
  end)

  H.it("/tl news prints the recent notes, oldest of them first", function()
    local lines = {}
    local n = N.recent(3, function(m)
      lines[#lines + 1] = m
    end)
    H.eq(n, math.min(3, #N.NOTES)) -- 0.17.39: the fourth note made the old count wrong
    H.isTrue(lines[#lines]:find(N.NOTES[1].v, 1, true) ~= nil)
  end)

  H.it("every note is one line and the newest matches the running version", function()
    H.eq(N.NOTES[1].v, ns.version)
    for _, note in ipairs(N.NOTES) do
      H.isTrue(note.text:find("\n", 1, true) == nil)
    end
  end)

  H.it("Progress.load marks a missing DB or schema-less stub as fresh", function()
    local keepDB, keepChar = TrueLevelAccountDB, TrueLevelCharDB
    TrueLevelAccountDB = nil
    ns.Progress.load()
    H.isTrue(ns.freshAccountDB)
    H.isTrue(TrueLevelAccountDB.settings.showNews)
    ns.Progress.load()
    H.isFalse(ns.freshAccountDB)
    TrueLevelAccountDB, TrueLevelCharDB = keepDB, keepChar
    ns.accountDB, ns.charDB = keepDB, keepChar
  end)
end)
