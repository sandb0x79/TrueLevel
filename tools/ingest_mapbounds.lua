--[[
  Writes the map bounds captured in game by /tl mapbounds into
  DB/MapBounds.lua (see Core/MapCapture.lua for how they are read).

    luajit tools/ingest_mapbounds.lua --sv "<WoW>/WTF/Account/<ACCOUNT>/SavedVariables/TrueLevel.lua" [--out DB] [--dry-run]

  - Reads TrueLevelAccountDB.mapBoundsCapture from the SavedVariables file
    in an empty sandbox (the file is data, nothing in it can call out).
  - Adds one row per captured map: B[id]={continent,left,right,top,bottom}
    with the same number format as tools/build_mapbounds.py, marked
    "-- captured in game, build <build>".
  - Never replaces a vendored row (one without that marker). A row it
    wrote earlier is replaced by the newer capture.
  - tools/build_mapbounds.py keeps captured rows when it regenerates the
    file, unless conversion.json gains a row for that map.

  The spec (tests/mapbounds_capture_spec.lua) loads this file as a module;
  the command line part only runs when this file is the script.
]]

local M = {}

M.MARK = "-- captured in game"

-- Same output as fmt() in tools/build_mapbounds.py: 4 decimals, trailing
-- zeros and point dropped, "-0" written as "0".
function M.fmt(n)
  local s = string.format("%.4f", n)
  s = s:gsub("0+$", ""):gsub("%.$", "")
  if s == "-0" then
    s = "0"
  end
  return s
end

local function finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- A captured row is usable: five finite numbers and a non-zero size.
function M.validRow(row)
  if type(row) ~= "table" then
    return false
  end
  for i = 1, 5 do
    if not finite(row[i]) then
      return false
    end
  end
  return math.abs(row[2] - row[3]) > 1e-6 and math.abs(row[4] - row[5]) > 1e-6
end

function M.rowLine(id, row, build)
  local parts = {}
  for i = 1, 5 do
    parts[i] = M.fmt(row[i])
  end
  return string.format("B[%d]={%s} %s, build %s", id, table.concat(parts, ","), M.MARK, tostring(build or "unknown"))
end

-- TrueLevelAccountDB.mapBoundsCapture from a SavedVariables file, or nil
-- and a reason.
function M.loadCapture(path)
  local chunk, err = loadfile(path)
  if not chunk then
    return nil, "cannot read " .. tostring(path) .. ": " .. tostring(err)
  end
  local env = {}
  setfenv(chunk, env)
  local ok, runErr = pcall(chunk)
  if not ok then
    return nil, "cannot run " .. tostring(path) .. ": " .. tostring(runErr)
  end
  local db = env.TrueLevelAccountDB
  local cap = type(db) == "table" and db.mapBoundsCapture or nil
  if type(cap) ~= "table" or type(cap.maps) ~= "table" then
    return nil, "no mapBoundsCapture in " .. tostring(path) .. " (run /tl mapbounds, then /reload)"
  end
  return cap
end

-- Merge a capture into the text of DB/MapBounds.lua. Returns the new text
-- and a report { added = {ids}, replaced = {ids}, skipped = {ids}, bad = {ids} }.
function M.merge(text, cap)
  local head, rows, tail = {}, {}, {}
  local seenRow = false
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do
    local id = line:match("^B%[(%d+)%]=")
    if id then
      seenRow = true
      rows[tonumber(id)] = line
    elseif seenRow then
      tail[#tail + 1] = line
    else
      head[#head + 1] = line
    end
  end
  -- Drop the empty strings left by the final newline(s).
  while #tail > 0 and tail[#tail] == "" do
    tail[#tail] = nil
  end

  local report = { added = {}, replaced = {}, skipped = {}, bad = {}, newContinents = {} }
  local known = {}
  for _, line in pairs(rows) do
    local c = line:match("^B%[%d+%]={(%-?%d+),")
    if c then
      known[tonumber(c)] = true
    end
  end
  local ids = {}
  for id in pairs(cap.maps or {}) do
    if type(id) == "number" then
      ids[#ids + 1] = id
    end
  end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local row = cap.maps[id]
    local old = rows[id]
    if not M.validRow(row) then
      report.bad[#report.bad + 1] = id
    elseif old and not old:find(M.MARK, 1, true) then
      report.skipped[#report.skipped + 1] = id
    else
      local build = type(cap.builds) == "table" and cap.builds[id] or cap.build
      rows[id] = M.rowLine(id, row, build)
      if not known[row[1]] then
        report.newContinents[#report.newContinents + 1] = id
      end
      local list = old and report.replaced or report.added
      list[#list + 1] = id
    end
  end

  local order = {}
  for id in pairs(rows) do
    order[#order + 1] = id
  end
  table.sort(order)
  local out = {}
  for _, l in ipairs(head) do
    out[#out + 1] = l
  end
  for _, id in ipairs(order) do
    out[#out + 1] = rows[id]
  end
  for _, l in ipairs(tail) do
    out[#out + 1] = l
  end
  out[#out + 1] = ""
  -- Keep the file's own line ending (a Windows checkout has CRLF).
  local eol = text:find("\r\n", 1, true) and "\r\n" or "\n"
  return table.concat(out, eol), report
end

local function isScript()
  local a0 = arg and arg[0]
  return type(a0) == "string" and a0:match("ingest_mapbounds%.lua$") ~= nil
end

if isScript() then
  local SV, OUT, DRY
  OUT = "DB"
  local i = 1
  while i <= #arg do
    local a = arg[i]
    if a == "--sv" then SV = arg[i + 1]; i = i + 2
    elseif a == "--out" then OUT = arg[i + 1]; i = i + 2
    elseif a == "--dry-run" then DRY = true; i = i + 1
    else error("unknown argument " .. tostring(a)) end
  end
  if not SV then
    error("usage: luajit tools/ingest_mapbounds.lua --sv <SavedVariables/TrueLevel.lua> [--out DB] [--dry-run]")
  end
  local cap, why = M.loadCapture(SV)
  if not cap then
    io.stderr:write(why .. "\n")
    os.exit(1)
  end
  local path = OUT .. "/MapBounds.lua"
  local f = assert(io.open(path, "rb"))
  local text = f:read("*a")
  f:close()
  local newText, rep = M.merge(text, cap)
  local function ids(t)
    local s = {}
    for k = 1, #t do s[k] = tostring(t[k]) end
    return #t > 0 and table.concat(s, " ") or "-"
  end
  io.stderr:write(string.format("build %s: added %s; replaced %s; skipped (vendored row) %s; unusable %s\n",
    tostring(cap.build), ids(rep.added), ids(rep.replaced), ids(rep.skipped), ids(rep.bad)))
  for _, id in ipairs(rep.newContinents) do
    io.stderr:write(string.format("WARNING: map %d has continent %s, which no row in %s uses; check it before committing\n",
      id, tostring(cap.maps[id][1]), path))
  end
  if type(cap.failed) == "table" then
    for id, reason in pairs(cap.failed) do
      io.stderr:write(string.format("client could not answer %s: %s\n", tostring(id), tostring(reason)))
    end
  end
  if not DRY then
    local w = assert(io.open(path, "wb"))
    w:write(newText)
    w:close()
    io.stderr:write("wrote " .. path .. "\n")
  end
end

return M
