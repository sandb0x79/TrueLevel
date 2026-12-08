local H = arg.harness
local ns = TrueLevel

local DUST, BARRENS = 1445, 1413

-- Swap globals for one test and always restore them. A Lua table cannot
-- hold nil, so NIL marks a global the test removes.
local NIL = {}
local function with(overrides, fn)
  local saved = {}
  for k, v in pairs(overrides) do
    saved[k] = { v = _G[k] }
    if v == NIL then
      _G[k] = nil
    else
      _G[k] = v
    end
  end
  local prevChar = ns.charDB
  local ok, err = pcall(fn)
  for k, s in pairs(saved) do
    _G[k] = s.v
  end
  ns.charDB = prevChar
  if not ok then
    error(err, 0)
  end
end

-- A stand-in for Midnight's issecretvalue: the string "SECRET" and the
-- number 777 are secret, everything else is readable.
local function secretIs(v)
  return v == "SECRET" or v == 777
end

H.describe("0.8.0 API: hearthstone cooldown tries C_Spell first", function()
  H.it("C_Spell table wins over the classic global", function()
    with({
      C_Spell = { GetSpellCooldown = function() return { startTime = 100, duration = 3600 } end },
      GetSpellCooldown = function() return 0, 0 end,
      GetTime = function() return 200 end,
    }, function()
      H.isFalse(ns.Compat.hearthReady(), "C_Spell says 3500 s left")
    end)
    with({
      C_Spell = { GetSpellCooldown = function() return { startTime = 0, duration = 0 } end },
      GetSpellCooldown = NIL,
    }, function()
      H.isTrue(ns.Compat.hearthReady())
    end)
  end)

  H.it("negative control: without C_Spell the classic global still answers", function()
    with({
      C_Spell = NIL,
      GetSpellCooldown = function() return 100, 3600 end,
      GetTime = function() return 200 end,
    }, function()
      H.isFalse(ns.Compat.hearthReady())
    end)
    with({ C_Spell = NIL, GetSpellCooldown = NIL }, function()
      H.isNil(ns.Compat.hearthReady(), "no API is unknown, not false")
    end)
  end)

  H.it("a secret cooldown reads as unknown", function()
    with({
      issecretvalue = secretIs,
      C_Spell = { GetSpellCooldown = function() return { startTime = 777, duration = 3600 } end },
    }, function()
      H.isNil(ns.Compat.hearthReady())
    end)
  end)
end)

H.describe("0.8.0 API: flight nodes from C_TaxiMap", function()
  local nodes = {
    { name = "Sentinel Hill, Westfall", state = 0 },
    { name = "Lakeshire, Redridge", state = 1 },
    { name = "Darkshire, Duskwood", state = 2 },
  }
  local function taxiApi(list)
    return {
      C_TaxiMap = { GetAllTaxiNodes = function(mapID) return mapID == 1415 and list or {} end },
      GetTaxiMapID = function() return 1415 end,
      Enum = { FlightPathState = { Current = 0, Reachable = 1, Unreachable = 2 } },
      NumTaxiNodes = NIL, TaxiNodeName = NIL, TaxiNodeGetType = NIL,
      TrueLevelCharDB = ns.Progress.defaultsChar(),
    }
  end

  H.it("stores Current and Reachable nodes with no classic globals present", function()
    with(taxiApi(nodes), function()
      ns.charDB = TrueLevelCharDB
      H.eq(ns.Travel.captureTaxi(), 2)
      H.isTrue(TrueLevelCharDB.knownTaxi["sentinel hill"])
      H.isTrue(TrueLevelCharDB.knownTaxi["lakeshire"])
      H.isNil(TrueLevelCharDB.knownTaxi["darkshire"], "Unreachable is not known")
    end)
  end)

  H.it("negative control: an empty node list with no classic globals stores nothing", function()
    with(taxiApi({}), function()
      ns.charDB = TrueLevelCharDB
      H.eq(ns.Travel.captureTaxi(), 0)
      H.isNil(next(TrueLevelCharDB.knownTaxi))
    end)
  end)

  H.it("a secret node name is skipped, the rest still stored", function()
    local list = { { name = "SECRET", state = 0 }, { name = "Lakeshire, Redridge", state = 1 } }
    local api = taxiApi(list)
    api.issecretvalue = secretIs
    with(api, function()
      ns.charDB = TrueLevelCharDB
      H.eq(ns.Travel.captureTaxi(), 1)
    end)
  end)
end)

H.describe("0.8.0 API: secret values never reach string code", function()
  H.it("Compat.safeString drops secrets and non-strings", function()
    with({ issecretvalue = secretIs }, function()
      H.isNil(ns.Compat.safeString("SECRET"))
      H.isNil(ns.Compat.safeString(5))
      H.eq(ns.Compat.safeString("Lakeshire"), "Lakeshire")
      H.isNil(ns.Travel.key("SECRET"))
    end)
  end)

  H.it("negative control: without issecretvalue the same string is readable", function()
    with({ issecretvalue = NIL }, function()
      H.eq(ns.Compat.safeString("SECRET"), "SECRET")
    end)
  end)

  H.it("secret unit name and GUID read as nil", function()
    with({
      issecretvalue = function(v) return v == "SECRET" or v == "Creature-0-1-2-3-5089-0000" end,
      UnitName = function() return "SECRET" end,
      UnitGUID = function() return "Creature-0-1-2-3-5089-0000" end,
    }, function()
      H.isNil(ns.Compat.unitName("target"))
      H.isNil(ns.Compat.unitGUID("target"))
      H.isNil(ns.Recorder.unitNpcId("target"))
    end)
    with({
      issecretvalue = NIL,
      UnitGUID = function() return "Creature-0-1-2-3-5089-0000" end,
    }, function()
      H.eq(ns.Recorder.unitNpcId("target"), 5089, "negative control: readable GUID parses")
    end)
  end)

  H.it("a secret bind location is never learned", function()
    with({
      issecretvalue = secretIs,
      GetBindLocation = function() return "SECRET" end,
      GetSubZoneText = function() return "SECRET" end,
      TrueLevelCharDB = ns.Progress.defaultsChar(),
    }, function()
      ns.charDB = TrueLevelCharDB
      H.isNil(ns.Compat.bindZone())
      H.isNil(ns.Travel.learnBindHere())
      H.isNil(TrueLevelCharDB.bind)
    end)
  end)
end)

H.describe("0.8.0 API: item sell price tries C_Item first", function()
  local function info(price)
    return function() return "n", "l", 1, 1, 1, "t", "s", 1, "e", 1, price end
  end

  H.it("C_Item.GetItemInfo wins over the classic global", function()
    with({ C_Item = { GetItemInfo = info(77) }, GetItemInfo = info(5) }, function()
      H.eq(ns.Compat.itemSellPrice("item:1"), 77)
    end)
  end)

  H.it("negative control: without C_Item the classic global answers", function()
    with({ C_Item = NIL, GetItemInfo = info(5) }, function()
      H.eq(ns.Compat.itemSellPrice("item:1"), 5)
    end)
    with({ C_Item = NIL, GetItemInfo = NIL }, function()
      H.isNil(ns.Compat.itemSellPrice("item:1"))
    end)
  end)
end)

H.describe("0.8.0 planner: a cross-map or unmeasured delivery is never on the way", function()
  local function world()
    return ns.Snapshot.fromTest({
      level = 34, class = "ROGUE", race = "Human", faction = "Alliance",
      mapID = DUST, zone = "Dustwallow Marsh", x = 35.2, y = 38.5,
      onQuest = {
        [1177] = {
          complete = false,
          objectives = { { text = "Mirefin Head: 0/12", numFulfilled = 0, numRequired = 12, finished = false } },
        },
        [1286] = { complete = true, objectives = {} },
      },
    })
  end
  local heads = { kind = "complete", quest = 1177, where = { mapID = DUST, x = 30, y = 70 } }

  -- Pin the distances so only the map rule decides.
  local function withYards(deliveryYards, fn)
    local base = ns.Planner.stepYards
    ns.Planner.stepYards = function(step, w, from)
      if step.kind == "turnin" and not from then
        return deliveryYards
      end
      return 500
    end
    local ok, err = pcall(fn)
    ns.Planner.stepYards = base
    if not ok then
      error(err, 0)
    end
  end

  H.it("a near delivery on another map is not on the way", function()
    withYards(100, function()
      local other = { kind = "turnin", quest = 1286, where = { mapID = BARRENS, x = 50, y = 50 } }
      H.isFalse(ns.Planner.deliveryOnTheWay(other, world(), { { step = other }, { step = heads } }))
    end)
  end)

  H.it("negative control: the same delivery on the player's map is on the way", function()
    withYards(100, function()
      local here = { kind = "turnin", quest = 1286, where = { mapID = DUST, x = 50, y = 50 } }
      H.isTrue(ns.Planner.deliveryOnTheWay(here, world(), { { step = here }, { step = heads } }))
    end)
  end)

  H.it("objective work with no distance (4000 fallback) does not make a delivery on the way", function()
    local balos = { kind = "turnin", quest = 1286, where = { mapID = DUST, x = 36.1, y = 54.3 } }
    local noCoords = { kind = "complete", quest = 1177, where = {} }
    H.isFalse(ns.Planner.deliveryOnTheWay(balos, world(), { { step = balos }, { step = noCoords } }))
    -- Negative control: with measured objective work the same Balos is on the way.
    H.isTrue(ns.Planner.deliveryOnTheWay(balos, world(), { { step = balos }, { step = heads } }))
  end)
end)

-- Close the class: only Core/Compat.lua may call these globals. Every
-- other file goes through a Compat wrapper that tries Mainline first.
local GUARDED = {
  "GetSpellCooldown", "GetSpellInfo", "GetItemInfo", "NumTaxiNodes", "TaxiNodeName",
  "TaxiNodeGetType", "UnitName", "UnitGUID", "GetBindLocation",
  -- 0.9.0
  "GetItemCooldown", "GetNumTrainerServices", "GetTrainerServiceInfo",
  "GetTrainerServiceLevelReq", "GetTrainerServiceCost", "IsTradeskillTrainer", "IsAddOnLoaded",
  -- 0.10.0 crowd signals
  "UnitExists", "UnitIsPlayer", "UnitIsUnit", "UnitIsTapDenied", "UnitInParty", "UnitInRaid",
  -- 0.10.1 mob levels and click-to-map
  "UnitLevel", "OpenWorldMap", "GetQuestLink", "ChatEdit_InsertLink",
  -- 0.12.0 leveling timer
  "UnitXP", "UnitXPMax", "UnitIsAFK",
  -- 0.13.0 vendor stops
  "GetContainerNumSlots", "GetContainerItemInfo", "UseContainerItem", "GetItemInfoInstant",
  "GetInventoryItemDurability", "GetInventoryItemID", "GetInventoryItemCount", "GetMoney",
  "CanMerchantRepair", "GetRepairAllCost", "RepairAllItems", "GetMerchantNumItems", "GetMerchantItemID",
  -- 0.15.0 target button and the TLTarget macro
  "CreateMacro", "EditMacro", "GetMacroIndexByName", "GetNumMacros",
  -- 0.16.0 party sync
  "IsInGroup", "IsInRaid", "GetNormalizedRealmName", "SendAddonMessage", "RegisterAddonMessagePrefix",
  -- 0.17.4 log cleanup (abandon on the player's own click)
  "SelectQuestLogEntry", "SetAbandonQuest", "AbandonQuest", "GetQuestLogIndexByID",
  -- 0.17.6 arrow: a live objective mob targeted or on a nameplate
  "UnitIsDead", "UnitCanAttack",
  -- 0.17.14 settings sub-pages
  "InterfaceOptions_AddCategory", "InterfaceOptionsFrame_OpenToCategory",
}

local function stripComments(src)
  src = src:gsub("%-%-%[(=*)%[.-%]%1%]", "")
  src = src:gsub("%-%-[^\n]*", "")
  return src
end

-- Names of guarded globals called directly in src (comments ignored;
-- C_Spell.GetSpellCooldown( and obj:UnitName( are member calls, not hits).
local function directCalls(src)
  local text = "\n" .. stripComments(src)
  local hits = {}
  for i = 1, #GUARDED do
    local name = GUARDED[i]
    if text:find("[^%w_%.:]" .. name .. "%s*%(") or text:find("_G%." .. name .. "%s*%(") then
      hits[#hits + 1] = name
    end
  end
  return hits
end

local function tocFiles()
  local root = _G.TrueLevelRoot or "."
  local out = {}
  for line in io.lines(root .. "/TrueLevel.toc") do
    line = line:gsub("\r", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if line ~= "" and not line:find("^#") then
      out[#out + 1] = line:gsub("\\", "/")
    end
  end
  return out
end

H.describe("0.8.0 API guard: classic globals are called only from Core/Compat.lua", function()
  H.it("no TOC file other than Core/Compat.lua calls a guarded global", function()
    local root = _G.TrueLevelRoot or "."
    local files = tocFiles()
    H.isTrue(#files > 20, "TOC parse found " .. #files .. " files")
    local bad = {}
    for i = 1, #files do
      if files[i] ~= "Core/Compat.lua" then
        local f = assert(io.open(root .. "/" .. files[i], "rb"))
        local src = f:read("*a")
        f:close()
        local hits = directCalls(src)
        if #hits > 0 then
          bad[#bad + 1] = files[i] .. ": " .. table.concat(hits, ", ")
        end
      end
    end
    H.eq(#bad, 0, table.concat(bad, "; "))
  end)

  H.it("negative control: the scanner flags a synthetic direct call", function()
    H.eq(#directCalls("local s, d = GetSpellCooldown(8690)"), 1)
    H.eq(#directCalls("x = _G.UnitGUID(\"target\")"), 1)
    H.eq(#directCalls("if UnitName then return UnitName (unit) end"), 1)
    H.eq(#directCalls("local i = C_Spell.GetSpellCooldown(8690)"), 0)
    H.eq(#directCalls("-- GetItemInfo(link) in a comment"), 0)
    H.eq(#directCalls("--[[ TaxiNodeName(i) ]] local x = 1"), 0)
    H.eq(#directCalls("if not UnitGUID then return end"), 0)
  end)

  H.it("/tl apicheck reports each API and issecretvalue as yes or no", function()
    with({ issecretvalue = NIL, C_TaxiMap = { GetAllTaxiNodes = function() return {} end } }, function()
      local text = table.concat(ns.Compat.apiReport(), "\n")
      H.isTrue(text:find("issecretvalue: no", 1, true) ~= nil, text)
      H.isTrue(text:find("C_TaxiMap.GetAllTaxiNodes: yes", 1, true) ~= nil, text)
      H.isTrue(text:find("GetSpellCooldown: yes", 1, true) ~= nil, text)
      for i = 1, #GUARDED do
        H.isTrue(text:find("\n  " .. GUARDED[i] .. ": ", 1, true) ~= nil, "missing " .. GUARDED[i])
      end
    end)
    with({ issecretvalue = secretIs }, function()
      H.isTrue(table.concat(ns.Compat.apiReport(), "\n"):find("issecretvalue: yes", 1, true) ~= nil)
    end)
  end)
end)
