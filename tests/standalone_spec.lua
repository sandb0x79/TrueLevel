local H = arg.harness
local ns = TrueLevel
local root = TrueLevelRoot or "."

-- 0.9.0 standalone guard: TrueLevel never requires or calls another addon.
-- The TOC has no Dependencies / RequiredDeps line, and no TOC-listed .lua
-- names another addon's globals. The single exception is Core/Coexist.lua,
-- which may name addons only inside string literals (its ADDONS table,
-- checked through Compat.addonLoaded).

local COEXIST = "Core/Coexist.lua"

-- Lua patterns for other addons' globals. RXP* and Zygor* are families.
local function patterns()
  local list = {
    "%f[%w_]Questie%f[^%w_]",
    "%f[%w_]QuestieLoader%f[^%w_]",
    "%f[%w_]TomTom%f[^%w_]",
    "%f[%w_]RXP[%w_]*",
    "%f[%w_]Guidelime%f[^%w_]",
    "%f[%w_]Zygor[%w_]*",
    "%f[%w_]LibStub%f[^%w_]",
  }
  for i = 1, #(ns.Coexist and ns.Coexist.ADDONS or {}) do
    local name = ns.Coexist.ADDONS[i][1]
    list[#list + 1] = "%f[%w_]" .. name:gsub("%p", "%%%0") .. "%f[^%w_]"
  end
  return list
end

local function stripComments(src)
  src = src:gsub("%-%-%[(=*)%[.-%]%1%]", "")
  src = src:gsub("%-%-[^\n]*", "")
  return src
end

local function stripStrings(src)
  src = src:gsub("%[(=*)%[.-%]%1%]", "\"\"")
  src = src:gsub("\"[^\"\n]*\"", "\"\"")
  src = src:gsub("'[^'\n]*'", "''")
  return src
end

-- Other-addon names found in src. Comments never count. In the coexist
-- file string literals are allowed; everywhere else they count too.
local function addonRefs(src, allowStrings)
  local text = stripComments(src)
  if allowStrings then
    text = stripStrings(text)
  end
  local hits = {}
  for _, p in ipairs(patterns()) do
    local m = text:match(p)
    if m then
      hits[#hits + 1] = m
    end
  end
  return hits
end

local function depLines(toc)
  local bad = {}
  for line in (toc .. "\n"):gmatch("([^\n]*)\n") do
    line = line:gsub("\r$", "")
    if line:match("^##%s*Dependencies%s*:") or line:match("^##%s*RequiredDeps%s*:") or line:match("^##%s*Dep%s*:") then
      bad[#bad + 1] = line
    end
  end
  return bad
end

local function readFile(rel)
  local f = assert(io.open(root .. "/" .. rel, "rb"))
  local s = f:read("*a")
  f:close()
  return s
end

local function tocFiles(toc)
  local out = {}
  for line in (toc .. "\n"):gmatch("([^\n]*)\n") do
    line = line:gsub("\r", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if line ~= "" and not line:find("^#") then
      out[#out + 1] = (line:gsub("\\", "/"))
    end
  end
  return out
end

H.describe("0.9.0 standalone guard: no other addon required or called", function()
  H.it("TrueLevel.toc has no Dependencies / RequiredDeps line", function()
    local bad = depLines(readFile("TrueLevel.toc"))
    H.eq(#bad, 0, table.concat(bad, "; "))
  end)

  H.it("no TOC-listed .lua names another addon (Coexist strings excepted)", function()
    local files = tocFiles(readFile("TrueLevel.toc"))
    H.isTrue(#files > 30, "TOC parse found " .. #files)
    local bad, sawCoexist = {}, false
    for i = 1, #files do
      local rel = files[i]
      if rel == COEXIST then
        sawCoexist = true
      end
      local hits = addonRefs(readFile(rel), rel == COEXIST)
      if #hits > 0 then
        bad[#bad + 1] = rel .. ": " .. table.concat(hits, ", ")
      end
    end
    H.isTrue(sawCoexist, "Core/Coexist.lua not in the TOC")
    H.eq(#bad, 0, table.concat(bad, "; "))
  end)

  H.it("Core/Coexist.lua checks addons only through Compat.addonLoaded", function()
    local src = stripComments(readFile(COEXIST))
    H.isTrue(src:find("C.addonLoaded(", 1, true) ~= nil)
    H.isNil(src:find("IsAddOnLoaded", 1, true), "direct IsAddOnLoaded in Coexist")
    H.isNil(src:find("_G[", 1, true), "Coexist must not index _G")
  end)

  H.it("negative control: the scanners flag a dependency and addon references", function()
    H.eq(#depLines("## Interface: 16001\n## Dependencies: Questie\n"), 1)
    H.eq(#depLines("## RequiredDeps: TomTom\r\n"), 1)
    H.eq(#depLines("## OptionalDeps: none\n## Title: TrueLevel\n"), 0)
    H.isTrue(#addonRefs("if Questie then Questie:Hook() end", false) > 0)
    H.isTrue(#addonRefs("local a = QuestieLoader:ImportModule('x')", false) > 0)
    H.isTrue(#addonRefs("TomTom:AddWaypoint(1, 0.5, 0.5)", false) > 0)
    H.isTrue(#addonRefs("RXPCData.x = 1", false) > 0)
    H.isTrue(#addonRefs("local L = LibStub('AceLocale-3.0')", false) > 0)
    H.isTrue(#addonRefs("if ZygorGuidesViewer then end", false) > 0)
    -- A name in a string counts outside Coexist, not inside it.
    H.isTrue(#addonRefs("local s = \"Leatrix_Plus\"", false) > 0)
    H.eq(#addonRefs("local s = \"Leatrix_Plus\"", true), 0)
    -- ...but code in the Coexist file still counts.
    H.isTrue(#addonRefs("if TomTom then end", true) > 0)
    H.eq(#addonRefs("-- TomTom style /way coords", false), 0)
    H.eq(#addonRefs("local source = 'QuestieDB Forever gap-fill'", false), 0)
  end)
end)
