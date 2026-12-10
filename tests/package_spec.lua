local H = arg.harness
local root = TrueLevelRoot or "."

H.describe("toc metadata", function()
  H.it("Version line is ## Version: x.y.z with no stray quotes", function()
    local f = assert(io.open(root .. "/TrueLevel.toc", "r"))
    local found
    for line in f:lines() do
      line = line:gsub("\r$", "")
      if line:match("^## Version:") then
        found = line
        break
      end
    end
    f:close()
    H.notNil(found, "missing ## Version: in TrueLevel.toc")
    H.isTrue(found:match("^## Version: %d+%.%d+%.%d+$") ~= nil,
      "TOC Version must match ## Version: x.y.z, got " .. tostring(found))
  end)
end)

H.describe("addon zip layout", function()
  H.it("nests files under TrueLevel/ and omits tests/ and tools/", function()
    -- On Windows os.tmpname() returns a drive-root name like "\s1a2.";
    -- put it under %TEMP% instead, with forward slashes so bash keeps them.
    local base = os.tmpname()
    local tempDir = os.getenv("TEMP") or os.getenv("TMP")
    if base:sub(1, 1) == "\\" and tempDir then
      base = tempDir .. base
    end
    base = base:gsub("\\", "/")
    local zip = base .. "-TrueLevel.zip"
    local log = base .. "-package.out"
    local cmd = "bash \"" .. root .. "/tools/package.sh\" \"" .. zip .. "\" >\"" .. log .. "\" 2>&1"
    local rc = os.execute(cmd)
    local function readLog()
      local f = io.open(log, "r")
      if not f then return "" end
      local s = f:read("*a")
      f:close()
      return s
    end
    H.isTrue(rc == 0 or rc == true, "package.sh failed rc=" .. tostring(rc) .. " " .. readLog())
    -- List entries with unzip, or Python's zipfile where unzip is missing.
    -- Each command is quoted so it runs the same under sh and cmd.exe.
    local pyList = " -c \"import sys,zipfile;[print(n) for n in zipfile.ZipFile(sys.argv[1]).namelist()]\" \""
      .. zip .. "\" 2>\"" .. log .. "\""
    local listing = ""
    for _, c in ipairs({ "unzip -Z1 \"" .. zip .. "\" 2>\"" .. log .. "\"", "python3" .. pyList, "python" .. pyList }) do
      local p = io.popen(c)
      if p then
        listing = (p:read("*a") or ""):gsub("\r", "")
        p:close()
      end
      if listing:find("TrueLevel/", 1, true) then break end
    end
    os.remove(zip)
    os.remove(log)
    H.isTrue(listing:find("TrueLevel/TrueLevel.toc", 1, true) ~= nil,
      "missing TrueLevel/TrueLevel.toc in\n" .. listing)
    H.isTrue(listing:find("TrueLevel/Core/Planner.lua", 1, true) ~= nil)
    H.isTrue(listing:find("TrueLevel/DB/Vendors.lua", 1, true) ~= nil)
    H.isTrue(listing:find("TrueLevel/DB/Crafted.lua", 1, true) ~= nil)
    H.isTrue(listing:find("TrueLevel/DB/Escorts.lua", 1, true) ~= nil)
    H.isTrue(listing:find("TrueLevel/DB/Inns.lua", 1, true) ~= nil)
    H.isTrue(listing:find("TrueLevel/DB/InnkeepersGen.lua", 1, true) ~= nil)
    H.isTrue(listing:find("TrueLevel/DB/FlightMasters.lua", 1, true) ~= nil)
    H.isTrue(listing:find("TrueLevel/Core/Travel.lua", 1, true) ~= nil)
    for _, rel in ipairs({ "Core/Trainer.lua", "Core/Coexist.lua", "Core/Crowd.lua", "Core/Party.lua", "UI/HearthButton.lua", "UI/FlightMarker.lua", "Core/News.lua", "CHANGELOG.md", "Core/Timer.lua", "Core/Vendor.lua", "Core/Targeting.lua", "UI/TargetButton.lua", "Bindings.xml" }) do
      H.isTrue(listing:find("TrueLevel/" .. rel, 1, true) ~= nil, "zip is missing " .. rel)
    end
    local rootToc = listing:match("\nTrueLevel%.toc\n") or listing:match("^TrueLevel%.toc\n")
    H.isNil(rootToc, "TrueLevel.toc must not sit at the zip root")
    H.isTrue(listing:find("tests/", 1, true) == nil, "zip must not contain tests/")
    H.isTrue(listing:find("tools/", 1, true) == nil, "zip must not contain tools/")
    for line in listing:gmatch("[^\n]+") do
      H.isTrue(line:sub(1, 10) == "TrueLevel/", "path not under TrueLevel/: " .. line)
    end
  end)
end)
