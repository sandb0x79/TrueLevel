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
    local zip = os.tmpname() .. "-TrueLevel.zip"
    local cmd = "bash " .. root .. "/tools/package.sh " .. zip .. " >/tmp/tl-package.out 2>&1"
    local rc = os.execute(cmd)
    H.isTrue(rc == 0 or rc == true, "package.sh failed rc=" .. tostring(rc)
      .. " " .. tostring((io.open("/tmp/tl-package.out") and io.open("/tmp/tl-package.out"):read("*a"))))
    local p = io.popen("unzip -Z1 " .. zip .. " 2>/dev/null")
    H.notNil(p)
    local listing = p:read("*a") or ""
    p:close()
    os.remove(zip)
    H.isTrue(listing:find("TrueLevel/TrueLevel.toc", 1, true) ~= nil,
      "missing TrueLevel/TrueLevel.toc in\n" .. listing)
    H.isTrue(listing:find("TrueLevel/Core/Planner.lua", 1, true) ~= nil)
    H.isTrue(listing:find("TrueLevel/DB/Vendors.lua", 1, true) ~= nil)
    H.isTrue(listing:find("TrueLevel/DB/Crafted.lua", 1, true) ~= nil)
    local rootToc = listing:match("\nTrueLevel%.toc\n") or listing:match("^TrueLevel%.toc\n")
    H.isNil(rootToc, "TrueLevel.toc must not sit at the zip root")
    H.isTrue(listing:find("tests/", 1, true) == nil, "zip must not contain tests/")
    H.isTrue(listing:find("tools/", 1, true) == nil, "zip must not contain tools/")
    for line in listing:gmatch("[^\n]+") do
      H.isTrue(line:sub(1, 10) == "TrueLevel/", "path not under TrueLevel/: " .. line)
    end
  end)
end)
