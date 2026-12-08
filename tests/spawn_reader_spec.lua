-- Guard: no tools/*.py script reads the `creature` or `gameobject` spawn
-- INSERTs itself; they all go through tools/spawns.py (SpawnReader).
--
-- 2026-12-08: cMaNGOS writes id 0 for a spawn whose entry lives in
-- creature_spawn_entry / gameobject_spawn_entry or a spawn group, and
-- extract_serverdb.py, extract_vendors.py and extract_crafted.py each had
-- their own copy of a parse loop that read only the id column, so 2802
-- creature and 3614 gameobject spawns were dropped. The resolver now lives
-- in one module; this spec fails when a script grows its own loop again.
local H = arg.harness
local root = TrueLevelRoot or "."

-- The one module allowed to name the spawn tables.
local RESOLVER = "tools/spawns.py"

-- Returns "line: text" for each line of a Python source that reads a raw
-- spawn table: the table name as a member of a WANTED set on its own line,
-- or compared against with ==, != or `in (...)`.
local function rawSpawnReads(text)
  local hits = {}
  local n = 0
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    n = n + 1
    line = line:gsub("\r$", "")
    local code = " " .. line:gsub("#.*$", "")
    for _, t in ipairs({ "creature", "gameobject" }) do
      local lit = "[\"']" .. t .. "[\"']"
      if code:match("^%s*" .. lit .. "%s*,?%s*$")
        or code:match("[=!]=%s*" .. lit)
        or code:match("[^%w_]in%s*[%(%[{][^%)%]}]*" .. lit) then
        hits[#hits + 1] = n .. ": " .. line
        break
      end
    end
  end
  return hits
end

-- tools/*.py known to git (tracked, or new and not ignored).
local function toolScripts()
  local files = {}
  local p = io.popen("git -C \"" .. root .. "\" ls-files --cached --others --exclude-standard tools")
  if p then
    for path in p:lines() do
      path = path:gsub("\r$", "")
      if path:match("%.py$") then files[#files + 1] = path end
    end
    p:close()
  end
  return files
end

H.describe("spawn reader guard", function()
  H.it("finds the tools scripts (the listing itself works)", function()
    local seen = {}
    for _, path in ipairs(toolScripts()) do seen[path] = true end
    H.isTrue(seen[RESOLVER] and seen["tools/extract_serverdb.py"] and seen["tools/extract_vendors.py"],
      "git ls-files did not list tools/*.py; the guard below would pass on nothing")
  end)

  H.it("no tools script but spawns.py reads the creature or gameobject INSERTs", function()
    local bad = {}
    for _, path in ipairs(toolScripts()) do
      if path ~= RESOLVER then
        local f = io.open(root .. "/" .. path, "r")
        if f then
          local hits = rawSpawnReads(f:read("*a"))
          f:close()
          for _, h in ipairs(hits) do bad[#bad + 1] = path .. ":" .. h end
        end
      end
    end
    H.isTrue(#bad == 0, "read spawns through tools/spawns.py SpawnReader instead:\n" .. table.concat(bad, "\n"))
  end)

  H.it("negative control: the old per-script parse loop is caught", function()
    -- The shape extract_vendors.py had before 2026-12-08, as literal text.
    local old = table.concat({
      "WANTED = {",
      "    \"quest_template\",",
      "    \"creature\",",
      "    \"creature_template\",",
      "}",
      "        elif table == \"creature\":",
      "        elif table in (\"creature\", \"gameobject\"):",
      "        elif t != 'gameobject':",
    }, "\n")
    local hits = rawSpawnReads(old)
    H.eq(#hits, 4, "expected 4 raw reads, got:\n" .. table.concat(hits, "\n"))
    -- Lines that name the tables without reading them stay quiet.
    local fine = table.concat({
      "    \"creature_template\",",
      "        elif table in spawn_reader.tables:",
      "        (\"creature\", npc_loot_rows, npc_loot_to_npc, npc_drops),",
      "    kind names the loot table (\"gameobject\" or \"creature\") in the message.",
      "# elif table == \"creature\":",
    }, "\n")
    local quiet = rawSpawnReads(fine)
    H.eq(#quiet, 0, "false positives:\n" .. table.concat(quiet, "\n"))
  end)
end)
