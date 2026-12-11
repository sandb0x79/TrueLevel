-- 0.17.45: every fetched or generated data file a build tool reads (the
-- QuestieDB Forever blobs and correction providers, tools/cache/server.lua
-- and recorded.lua) runs in tools/questie_forever.lua's empty sandbox.
-- Before this, tools/build_questdb.lua ran the upstream providers with
-- loadstring + pcall and the full host globals, so a fetched file could call
-- io.open or os.execute. This spec proves a data file cannot reach io, os,
-- loadstring or require, that a failing file is skipped while the load goes
-- on, pins the trace-level rule at its one interface (QF.trace_level), and
-- fails when a tool grows its own unsandboxed loader again.
local H = arg.harness
local root = TrueLevelRoot or "."
local QF = dofile(root .. "/tools/questie_forever.lua")

local tmp = (os.getenv("TEMP") or os.getenv("TMPDIR") or "/tmp"):gsub("\\", "/")
local function exists(path)
  local f = io.open(path, "r")
  if f then f:close() return true end
  return false
end
local function put(path, text)
  local f = assert(io.open(path, "w"))
  f:write(text)
  f:close()
end

local MARKER = tmp .. "/truelevel_sandbox_marker.txt"

-- A data file that tries every way out the old loader left open.
local HOSTILE = table.concat({
  "local f = io.open(" .. string.format("%q", MARKER) .. ", 'w') f:write('x') f:close()",
  "os.execute('echo escaped')",
  "return {}",
}, "\n")

H.describe("data-file sandbox (tools/questie_forever.lua)", function()
  H.it("a data file sees no io, os, loadstring, require, dofile, load, setfenv or getfenv", function()
    local names = { "io", "os", "loadstring", "require", "dofile", "load", "setfenv", "getfenv",
      "_G", "package", "loadfile", "rawset", "getmetatable" }
    local probe = {}
    for i, n in ipairs(names) do probe[i] = n .. " == nil" end
    local ok, seen = QF.sandbox("return { " .. table.concat(probe, ", ") .. " }", "probe")
    H.isTrue(ok, tostring(seen))
    for i, n in ipairs(names) do
      H.eq(seen[i], true, n .. " is reachable from a data file")
    end
  end)

  H.it("negative control: io.open / os.execute in a data file fail and write nothing", function()
    os.remove(MARKER)
    local ok, err = QF.sandbox(HOSTILE, "hostile.lua")
    H.isTrue(not ok, "the hostile chunk ran to the end")
    H.isTrue(tostring(err):find("exec fail", 1, true) ~= nil, tostring(err))
    H.isTrue(not exists(MARKER), "the hostile chunk wrote " .. MARKER)
    -- Control on the control: the same text with the host globals does write.
    local fn = assert(loadstring(HOSTILE:gsub("os%.execute%b()", ""), "control"))
    pcall(fn)
    H.isTrue(exists(MARKER), "the unsandboxed control could not write; the check above proves nothing")
    os.remove(MARKER)
  end)

  H.it("a precompiled chunk is refused", function()
    local ok, err = QF.sandbox(string.dump(function() return {} end), "bin")
    H.isTrue(not ok and tostring(err):find("binary", 1, true) ~= nil, tostring(err))
  end)

  H.it("a hostile file is skipped and the load goes on (blobs row by row, providers, tables)", function()
    local dir = tmp .. "/truelevel_sandbox_qdb"
    os.execute('mkdir "' .. dir .. '"')
    put(dir .. "/foreverQuestDB.lua", table.concat({
      "[1] = {'Good quest',nil,nil,1,5},",
      "[2] = (function() io.open(" .. string.format("%q", MARKER) .. ", 'w') return {} end)(),",
    }, "\n"))
    -- The delta-base is hostile; the authored fixes after it are fine.
    put(dir .. "/foreverBaseQuest.lua", HOSTILE)
    put(dir .. "/foreverQuestFixes.lua", table.concat({
      "local M = QuestieLoader:CreateModule('ForeverQuestFixes')",
      "local QuestieDB = QuestieLoader:ImportModule('QuestieDB')",
      "function M:Load() local k = QuestieDB.questKeys return { [1] = { [k.questLevel] = 7 } } end",
    }, "\n"))
    put(dir .. "/server.lua", HOSTILE)
    os.remove(MARKER)
    local db = QF.load(dir)
    H.eq(db.quests[1][1], "Good quest")
    H.eq(db.quests[1][5], 7, "the fix after the failed delta-base did not apply")
    H.isTrue(db.quests[2] == nil, "the hostile row loaded")
    local log = table.concat(db.log, "\n")
    H.isTrue(log:find("foreverQuestDB.lua: 1 rows failed", 1, true) ~= nil, log)
    H.isTrue(log:find("exec fail " .. dir .. "/foreverBaseQuest.lua", 1, true) ~= nil, log)
    local tlog = {}
    H.isTrue(QF.load_table(dir .. "/server.lua", tlog) == nil)
    H.isTrue((tlog[1] or ""):find("exec fail", 1, true) ~= nil, tostring(tlog[1]))
    H.isTrue(not exists(MARKER), "a hostile file wrote " .. MARKER)
    for _, f in ipairs({ "foreverQuestDB.lua", "foreverBaseQuest.lua", "foreverQuestFixes.lua", "server.lua" }) do
      os.remove(dir .. "/" .. f)
    end
    os.remove(dir)
  end)
end)

H.describe("trace-level rule (QF.trace_level, the one copy)", function()
  H.it("a traced level above 0 replaces a different level above 0", function()
    H.eq(QF.trace_level(10, 8), 8) -- Delicate Instruments 91723
    H.eq(QF.trace_level("10", "8"), 8)
  end)
  H.it("keeps the level otherwise", function()
    H.eq(QF.trace_level(0, 60), nil) -- 0 scales to the player (96088)
    H.eq(QF.trace_level(nil, 60), nil)
    H.eq(QF.trace_level(10, 0), nil)
    H.eq(QF.trace_level(10, nil), nil)
    H.eq(QF.trace_level(10, 10), nil)
  end)
  H.it("names the trace layer the way db.levelFrom records it", function()
    H.eq(QF.TRACES, "foreverQuestTraces.lua")
  end)
end)

-- Guard. In tools/*.lua a loadstring must be followed within three lines
-- by setfenv (or live in questie_forever.lua, the sandbox itself), and a
-- dofile may only name a repo file: a "tools/" or "Core/" literal, root ..,
-- OUT .. (generated DB/ files), or the questPath / path locals that hold one.
local DOFILE_OK = { '^"tools/', '^"Core/', "^root%s*%.%.", "^OUT%s*%.%.", "^questPath$", "^path$" }

local function unsandboxedLoads(text)
  local lines, hits = {}, {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    lines[#lines + 1] = (line:gsub("\r$", ""))
  end
  for n, line in ipairs(lines) do
    local code = line:gsub("%-%-.*$", "")
    if code:find("loadstring%s*%(") then
      local fenced = false
      for k = n, math.min(n + 3, #lines) do
        if lines[k]:find("setfenv%s*%(") then fenced = true end
      end
      if not fenced then hits[#hits + 1] = n .. ": " .. line end
    end
    for argText in code:gmatch("dofile%s*(%b())") do
      local a = argText:sub(2, -2):gsub("^%s+", ""):gsub("%s+$", "")
      local ok = false
      for _, pat in ipairs(DOFILE_OK) do
        if a:find(pat) then ok = true end
      end
      if not ok then hits[#hits + 1] = n .. ": " .. line end
    end
  end
  return hits
end

local function toolLua()
  local files = {}
  local p = io.popen('git -C "' .. root .. '" ls-files --cached --others --exclude-standard tools')
  if p then
    for path in p:lines() do
      path = path:gsub("\r$", "")
      if path:match("%.lua$") and path ~= "tools/questie_forever.lua" then files[#files + 1] = path end
    end
    p:close()
  end
  return files
end

H.describe("no tool runs a data file outside the sandbox", function()
  H.it("finds the tools (the listing itself works)", function()
    local seen = {}
    for _, path in ipairs(toolLua()) do seen[path] = true end
    H.isTrue(seen["tools/build_questdb.lua"] and seen["tools/refresh_spawns.lua"],
      "git ls-files did not list tools/*.lua; the guard below would pass on nothing")
  end)

  H.it("every loadstring is fenced and every dofile names a repo file", function()
    local bad = {}
    for _, path in ipairs(toolLua()) do
      local f = io.open(root .. "/" .. path, "r")
      if f then
        for _, h in ipairs(unsandboxedLoads(f:read("*a"))) do bad[#bad + 1] = path .. ":" .. h end
        f:close()
      end
    end
    H.isTrue(#bad == 0, "load data through tools/questie_forever.lua (QF.sandbox / load_table / load_blob):\n"
      .. table.concat(bad, "\n"))
  end)

  H.it("negative control: the pre-0.17.45 loaders are caught, repo loads stay quiet", function()
    local old = table.concat({
      "  local fn, err = loadstring(text, path)",   -- build_questdb load_correction
      "  if not fn then return {} end",
      "  local ok, e = pcall(fn)",
      "  local fn = loadstring(blob)",               -- build_moblevels load_blob
      "  return fn()",
      "local server = dofile(SERVER)",               -- refresh_item_links
      "local old, new = dofile(OLD), dofile(NEW)",   -- refresh_spawns
    }, "\n")
    local hits = unsandboxedLoads(old)
    H.eq(#hits, 5, "expected 5 hits, got:\n" .. table.concat(hits, "\n"))
    local fine = table.concat({
      '  local chunk = assert(loadstring(text:sub(s + 2, e)))',
      '  setfenv(chunk, {})',
      'local PROV = dofile("tools/provenance.lua")',
      'dofile(root .. "/tests/loader.lua")',
      'dofile(OUT .. "/Quest.lua")',
      '  dofile(questPath)',
      '-- local x = loadstring(text)',
    }, "\n")
    local quiet = unsandboxedLoads(fine)
    H.eq(#quiet, 0, "false positives:\n" .. table.concat(quiet, "\n"))
  end)
end)
