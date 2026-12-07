local H = arg.harness
local ns = TrueLevel
local V = ns.Vendor

local DUST = 1445

-- Swap globals for one test and always restore them. NIL removes one.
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
  local prevChar, prevAcc, prevOpen, prevPrint = ns.charDB, ns.accountDB, V.merchantOpen, ns.print
  local ok, err = pcall(fn)
  for k, s in pairs(saved) do
    _G[k] = s.v
  end
  ns.charDB, ns.accountDB, V.merchantOpen, ns.print = prevChar, prevAcc, prevOpen, prevPrint
  if not ok then
    error(err, 0)
  end
end

local function freshDBs()
  ns.charDB = ns.Progress.defaultsChar()
  ns.accountDB = ns.Progress.defaultsAccount()
end

-- "SECRET" and 777 stand in for Midnight secret values.
local function secretIs(v)
  return v == "SECRET" or v == 777
end

local function item(bag, slot, id, quality, extra)
  local it = { bag = bag, slot = slot, itemID = id, count = 1, quality = quality }
  for k, v in pairs(extra or {}) do
    it[k] = v
  end
  return it
end

H.describe("0.13.0 vendor: junk selection never sells non-grey", function()
  H.it("only readable quality-0 items with a sell value, unlocked", function()
    local bags = {
      item(0, 1, 101, 0),
      item(0, 2, 102, 1),
      item(0, 3, 103, 2),
      item(0, 4, 104, nil),
      item(0, 5, 105, 0, { noValue = true }),
      item(0, 6, 106, 0, { locked = true }),
      item(1, 1, 107, 0, { count = 3 }),
    }
    local list = V.junkToSell(bags, 40, function(id) return id == 107 and 25 or 10 end)
    H.eq(#list, 2)
    H.eq(list[1].itemID, 101)
    H.eq(list[2].itemID, 107)
    H.eq(list[2].value, 75)
  end)

  H.it("a slot that changed to a non-grey item mid-pass is not sold", function()
    local bags = { item(0, 1, 101, 0), item(0, 2, 102, 0) }
    local live = { ["0:1"] = item(0, 1, 101, 0), ["0:2"] = item(0, 2, 555, 3) }
    local used = {}
    local pass = V.newSellPass(bags, 40)
    local io = {
      read = function(b, s) return live[b .. ":" .. s] end,
      use = function(b, s) used[#used + 1] = b .. ":" .. s; live[b .. ":" .. s] = nil end,
      isOpen = function() return true end,
    }
    while V.sellStep(pass, io) do end
    H.eq(#used, 1)
    H.eq(used[1], "0:1")
    H.eq(pass.sold, 1)
  end)
end)

H.describe("0.13.0 vendor: sell cap and merchant close", function()
  local function greys(n)
    local out = {}
    for i = 1, n do
      out[i] = item(math.floor((i - 1) / 16), (i - 1) % 16 + 1, 1000 + i, 0)
    end
    return out
  end
  local function liveOf(list)
    local live = {}
    for i = 1, #list do
      live[list[i].bag .. ":" .. list[i].slot] = list[i]
    end
    return live
  end

  H.it("sells at most the cap per visit", function()
    local bags = greys(60)
    local live = liveOf(bags)
    local n = 0
    local pass = V.newSellPass(bags, V.SELL_CAP)
    local io = {
      read = function(b, s) return live[b .. ":" .. s] end,
      use = function() n = n + 1 end,
      isOpen = function() return true end,
    }
    while V.sellStep(pass, io) do end
    H.eq(n, V.SELL_CAP)
    H.isTrue(V.SELL_CAP < 60)
  end)

  H.it("stops when the merchant closes", function()
    local bags = greys(10)
    local live = liveOf(bags)
    local n, open = 0, true
    local pass = V.newSellPass(bags, 40)
    local io = {
      read = function(b, s) return live[b .. ":" .. s] end,
      use = function()
        n = n + 1
        if n == 3 then
          open = false
        end
      end,
      isOpen = function() return open end,
    }
    while V.sellStep(pass, io) do end
    H.eq(n, 3)
    H.eq(pass.stopped, "closed")
  end)
end)

H.describe("0.13.0 vendor: repair", function()
  H.it("decision: repair when affordable, skip when not, nothing when unknown", function()
    H.eq(V.repairDecision(true, 500, 1000), "repair")
    H.eq(V.repairDecision(true, 5000, 1000), "unaffordable")
    H.eq(V.repairDecision(true, 0, 1000), "none")
    H.eq(V.repairDecision(false, 500, 1000), "none")
    H.eq(V.repairDecision(nil, 500, 1000), "none")
    H.eq(V.repairDecision(true, nil, 1000), "unknown")
    H.eq(V.repairDecision(true, 500, nil), "unknown")
  end)

  H.it("an unaffordable repair is skipped and never calls RepairAllItems", function()
    local repaired = 0
    local said
    with({
      CanMerchantRepair = function() return true end,
      GetRepairAllCost = function() return 5000, true end,
      GetMoney = function() return 1200 end,
      RepairAllItems = function() repaired = repaired + 1 end,
    }, function()
      freshDBs()
      ns.print = function(m) said = m end
      H.eq(V.tryRepair(), "unaffordable")
      H.eq(repaired, 0)
      H.isTrue(said and said:find("skipped", 1, true) ~= nil, tostring(said))
    end)
  end)

  H.it("negative control: an affordable repair runs and prints the cost", function()
    local repaired = 0
    local said
    with({
      CanMerchantRepair = function() return true end,
      GetRepairAllCost = function() return 1234, true end,
      GetMoney = function() return 50000 end,
      RepairAllItems = function() repaired = repaired + 1 end,
    }, function()
      freshDBs()
      ns.print = function(m) said = m end
      H.eq(V.tryRepair(), "repair")
      H.eq(repaired, 1)
      H.eq(said, "Repaired for 12s 34c")
    end)
  end)

  H.it("a secret cost or a missing API takes no action", function()
    local repaired = 0
    with({
      issecretvalue = secretIs,
      CanMerchantRepair = function() return true end,
      GetRepairAllCost = function() return 777, true end,
      GetMoney = function() return 50000 end,
      RepairAllItems = function() repaired = repaired + 1 end,
    }, function()
      freshDBs()
      ns.print = function() end
      H.eq(V.tryRepair(), "unknown")
    end)
    with({ CanMerchantRepair = NIL, GetRepairAllCost = NIL, GetMoney = NIL, RepairAllItems = function() repaired = repaired + 1 end }, function()
      freshDBs()
      H.eq(V.tryRepair(), "none")
    end)
    H.eq(repaired, 0)
  end)
end)

H.describe("0.13.0 vendor: Compat reads, secret or missing means no signal", function()
  H.it("C_Container table path reads bag items; classic positional path too", function()
    with({
      C_Container = {
        GetContainerNumSlots = function(bag) return bag == 0 and 2 or 0 end,
        GetContainerItemInfo = function(bag, slot)
          if slot == 1 then
            return { itemID = 101, stackCount = 2, quality = 0, hasNoValue = false, isLocked = false }
          end
          return nil
        end,
      },
    }, function()
      local items = ns.Compat.bagItems()
      H.eq(#items, 1)
      H.eq(items[1].quality, 0)
      H.eq(items[1].count, 2)
    end)
    with({
      C_Container = NIL,
      GetContainerNumSlots = function(bag) return bag == 0 and 1 or 0 end,
      GetContainerItemInfo = function() return "tex", 4, false, 0, false, false, "link", false, false, 202 end,
    }, function()
      local items = ns.Compat.bagItems()
      H.eq(#items, 1)
      H.eq(items[1].itemID, 202)
      H.eq(items[1].count, 4)
    end)
    with({ C_Container = NIL, GetContainerNumSlots = NIL }, function()
      H.isNil(ns.Compat.bagItems(), "no container API is no signal")
    end)
  end)

  H.it("a secret quality is never sold", function()
    with({
      issecretvalue = secretIs,
      C_Container = {
        GetContainerNumSlots = function(bag) return bag == 0 and 1 or 0 end,
        GetContainerItemInfo = function() return { itemID = 101, stackCount = 1, quality = 777 } end,
      },
    }, function()
      local items = ns.Compat.bagItems()
      H.isNil(items[1].quality)
      H.eq(#V.junkToSell(items, 40), 0)
    end)
  end)

  H.it("durability: lowest percent, nil when missing or secret", function()
    with({
      GetInventoryItemDurability = function(slot)
        if slot == 1 then return 30, 60 end
        if slot == 5 then return 80, 100 end
        return nil
      end,
    }, function()
      H.eq(ns.Compat.lowestDurability(), 50)
    end)
    with({ GetInventoryItemDurability = NIL }, function()
      H.isNil(ns.Compat.lowestDurability())
    end)
    with({ issecretvalue = secretIs, GetInventoryItemDurability = function() return 777, 100 end }, function()
      H.isNil(ns.Compat.lowestDurability())
    end)
  end)
end)

H.describe("0.13.0 vendor: needs", function()
  H.it("ammo is hunter-only", function()
    freshDBs()
    local state = { ammo = 40, food = 50, water = 50, durability = 100 }
    H.eq(V.needsKey(V.needs(state, "HUNTER", 30)), "ammo")
    H.eq(V.needsKey(V.needs(state, "WARRIOR", 30)), "")
    H.eq(V.needsKey(V.needs(state, "ROGUE", 30)), "")
    local need = V.needs(state, "HUNTER", 30)[1]
    H.eq(need.item, "Razor Arrow or Solid Shot")
  end)

  H.it("water for mana classes only, nothing for mages or below level 6", function()
    freshDBs()
    local state = { food = 2, water = 2, durability = 100 }
    H.eq(V.needsKey(V.needs(state, "PRIEST", 20)), "food,water")
    H.eq(V.needsKey(V.needs(state, "WARRIOR", 20)), "food")
    H.eq(V.needsKey(V.needs(state, "MAGE", 20)), "")
    H.eq(V.needsKey(V.needs(state, "PRIEST", 4)), "")
    H.eq(V.needs(state, "PRIEST", 20)[2].item, "Melon Juice")
  end)

  H.it("durability below the threshold; settings move it or turn it off", function()
    freshDBs()
    H.eq(V.needsKey(V.needs({ durability = 25 }, "WARRIOR", 30)), "repair")
    H.eq(V.needsKey(V.needs({ durability = 35 }, "WARRIOR", 30)), "")
    ns.Settings.set("repairThreshold", 50)
    H.eq(V.needsKey(V.needs({ durability = 35 }, "WARRIOR", 30)), "repair")
    ns.Settings.set("repairReminder", false)
    H.eq(V.needsKey(V.needs({ durability = 5 }, "WARRIOR", 30)), "")
    freshDBs()
  end)

  H.it("a missing or secret reading raises no need", function()
    freshDBs()
    H.eq(V.needsKey(V.needs({}, "HUNTER", 30)), "")
    H.eq(V.needsKey(V.needs(nil, "HUNTER", 30)), "")
  end)

  H.it("supplies: known ids, class fallback, ammo slot not double counted", function()
    local bags = {
      item(0, 1, 159, 1, { count = 5 }),
      item(0, 2, 4541, 1, { count = 4 }),
      item(0, 3, 9999, 1, { count = 3 }),
      item(0, 4, 2515, 1, { count = 150 }),
    }
    local classOf = function(id) if id == 9999 then return 0, 5 end end
    local s = V.countSupplies(bags, classOf, 150)
    H.eq(s.water, 5)
    H.eq(s.food, 7)
    H.eq(s.ammo, 150)
  end)
end)

-- Planner stops ---------------------------------------------------------

local function guide(steps)
  return { id = "test-0130", title = "0.13.0", faction = "Alliance", minLevel = 1, maxLevel = 60, steps = steps }
end

local function questAt(x, y)
  return {
    {
      id = "t-v-1", kind = "accept", quest = 999501, title = "Theramore work", qlevel = 34,
      where = { mapID = DUST, map = "Dustwallow Marsh", x = x, y = y, npc = "Someone" },
    },
  }
end

local function smith()
  return { [DUST] = { ["Test Smith"] = { x = 66.5, y = 45.7, repair = true, map = "Theramore Isle" } } }
end

local function at(extra)
  local f = {
    level = 34, class = "WARRIOR", race = "Human", faction = "Alliance",
    mapID = DUST, zone = "Dustwallow Marsh", x = 66.4, y = 45.6,
    bindZone = "Theramore Isle", bindMapID = DUST, hearthReady = false,
    vendorState = { durability = 12 },
    merchants = smith(),
  }
  for k, v in pairs(extra or {}) do
    f[k] = v
  end
  return ns.Snapshot.fromTest(f)
end

H.describe("0.13.0 vendor stop never outranks a nearby quest step", function()
  H.it("a quest step 60 yd away beats the repair stop beside you", function()
    freshDBs()
    local r = ns.Engine.resolve(guide(questAt(67.5, 46.4)), at(), ns.Progress.newEmpty())
    H.eq(r.current and r.current.id, "t-v-1")
    H.isTrue((ns.Display.reminderLines(r) or ""):find("Repair at Test Smith", 1, true) ~= nil,
      tostring(ns.Display.reminderLines(r)))
  end)

  H.it("negative control: with the quest far away, the repair stop beside you wins", function()
    freshDBs()
    local r = ns.Engine.resolve(guide(questAt(36.1, 54.2)), at(), ns.Progress.newEmpty())
    H.eq(r.current and r.current.id, "tl-vendor-repair-34")
    H.eq(r.current.title, "Repair at Test Smith")
    H.isNil(ns.Display.vendorLine(r), "the current stop is not repeated as a line")
  end)

  H.it("weights: near stop sits between nearby quest work and far steps", function()
    local stop = { vendorStop = true, kind = "vendor" }
    local nearW = ns.Planner.nearbyWeight(stop, 170, at())
    H.isTrue(nearW < 50 and nearW >= 49, tostring(nearW))
    H.eq(ns.Planner.nearbyWeight(stop, 400, at()), ns.Planner.VENDOR_FAR_WEIGHT)
  end)

  H.it("a skipped stop id is dropped from the merged list and from the lines", function()
    freshDBs()
    local p = ns.Progress.newEmpty()
    p.skipped["tl-vendor-repair-34"] = true
    local r = ns.Engine.resolve(guide(questAt(36.1, 54.2)), at(), p)
    H.isTrue(r.current == nil or r.current.id ~= "tl-vendor-repair-34")
    H.isNil(ns.Display.vendorLine(r))
  end)

  H.it("no known merchant here: no stop, a plain line instead", function()
    freshDBs()
    local r = ns.Engine.resolve(guide(questAt(36.1, 54.2)), at({ merchants = {} }), ns.Progress.newEmpty())
    H.isTrue(r.current == nil or r.current.id ~= "tl-vendor-repair-34")
    H.eq(ns.Display.vendorLine(r), "Repair at the next merchant: Lowest durability 12%")
  end)

  H.it("food and water stops use the innkeeper before any merchant visit", function()
    freshDBs()
    local w = at({ class = "PRIEST", merchants = {}, vendorState = { food = 50, water = 1 } })
    local stops = V.stops(w)
    H.eq(#stops, 1)
    H.eq(stops[1].title, "Buy water at Innkeeper Janene")
    H.isTrue(stops[1].text:find("Sweet Nectar", 1, true) ~= nil, stops[1].text)
    -- Negative control: a Horde priest in the same zone gets no Alliance inn.
    H.eq(#V.stops(at({ class = "PRIEST", faction = "Horde", merchants = {}, vendorState = { water = 1 } })), 0)
  end)
end)

H.describe("0.13.0 vendor: learning a merchant", function()
  H.it("MERCHANT_SHOW records name, spot and services per faction and zone", function()
    with({
      UnitName = function() return "Test Smith" end,
      UnitFactionGroup = function() return "Alliance" end,
      CanMerchantRepair = function() return true end,
      GetMerchantNumItems = function() return 2 end,
      GetMerchantItemID = function(i) return i == 1 and 2515 or 159 end,
      C_Map = {
        GetBestMapForUnit = function() return DUST end,
        GetPlayerMapPosition = function() return { x = 0.665, y = 0.457, GetXY = function(self) return self.x, self.y end } end,
      },
    }, function()
      freshDBs()
      local row = V.learnMerchant()
      H.notNil(row, "nothing learned")
      local stored = ns.accountDB.merchants.Alliance[DUST]["Test Smith"]
      H.isTrue(stored.repair)
      H.isTrue(stored.ammo)
      H.isTrue(stored.water)
      H.isNil(stored.food)
    end)
  end)

  H.it("negative control: a secret merchant name learns nothing", function()
    with({
      issecretvalue = secretIs,
      UnitName = function() return "SECRET" end,
      C_Map = { GetBestMapForUnit = function() return DUST end },
    }, function()
      freshDBs()
      H.isNil(V.learnMerchant())
      H.isNil(ns.accountDB.merchants)
    end)
  end)
end)

H.describe("0.13.0 fix round: far stops, skip titles, sell pass, learning", function()
  H.it("a far water need is a window line only, the zone-done step stays current", function()
    freshDBs()
    local w = at({ class = "PRIEST", merchants = {}, vendorState = { food = 50, water = 1 }, x = 20, y = 20 })
    local r = ns.Engine.resolve(guide({}), w, ns.Progress.newEmpty())
    H.isTrue(r.current == nil or not r.current.vendorStop, tostring(r.current and r.current.id))
    H.isTrue((ns.Display.vendorLine(r) or ""):find("water", 1, true) ~= nil, tostring(ns.Display.vendorLine(r)))
  end)

  H.it("negative control: the same need beside the innkeeper is the current stop", function()
    freshDBs()
    local w = at({ class = "PRIEST", merchants = {}, vendorState = { food = 50, water = 1 } })
    local r = ns.Engine.resolve(guide({}), w, ns.Progress.newEmpty())
    H.eq(r.current and r.current.vendorNeed, "water")
  end)

  H.it("skipped vendor ids get readable titles", function()
    local p = ns.Progress.newEmpty()
    p.skipped["tl-vendor-repair-34"] = true
    p.skipped["tl-vendor-food-34"] = true
    p.skipped["tl-vendor-water-34"] = true
    p.skipped["tl-vendor-ammo-34"] = true
    local titles = {}
    for _, e in ipairs(ns.Engine.skipList(p, guide({}))) do
      titles[e.title] = true
    end
    H.isTrue(titles["Repair stop (level 34)"] and titles["Food restock"]
      and titles["Water restock"] and titles["Ammo restock"])
  end)

  H.it("sell pass: only emptied slots are counted, combat stops it", function()
    local live = { ["0:1"] = item(0, 1, 101, 0), ["0:2"] = item(0, 2, 102, 0), ["0:3"] = item(0, 3, 103, 0) }
    local pass = V.newSellPass({ live["0:1"], live["0:2"], live["0:3"] }, 40, function() return 10 end)
    local io = {
      read = function(b, s) return live[b .. ":" .. s] end,
      use = function(b, s)
        if s ~= 2 then -- the sale of slot 2 is refused: it stays full
          live[b .. ":" .. s] = nil
        end
      end,
      isOpen = function() return true end,
    }
    while V.sellStep(pass, io) do end
    H.eq(pass.sold, 2, "refused sale must not count")
    H.eq(pass.copper, 20)
    -- Combat starts after the first sale: the pass stops there.
    local live2 = { ["0:1"] = item(0, 1, 101, 0), ["0:2"] = item(0, 2, 102, 0) }
    local p2 = V.newSellPass({ live2["0:1"], live2["0:2"] }, 40)
    local n = 0
    local io2 = {
      read = function(b, s) return live2[b .. ":" .. s] end,
      use = function(b, s) n = n + 1; live2[b .. ":" .. s] = nil end,
      isOpen = function() return true end,
      inCombat = function() return n >= 1 end,
    }
    while V.sellStep(p2, io2) do end
    H.eq(n, 1)
    H.eq(p2.stopped, "combat")
  end)

  H.it("learnMerchant keeps a learned repair flag when the API is unknown", function()
    local function visit(canRepair)
      with({
        UnitName = function() return "Test Smith" end,
        UnitFactionGroup = function() return "Alliance" end,
        CanMerchantRepair = canRepair == nil and NIL or function() return canRepair end,
        GetMerchantNumItems = function() return 0 end,
        C_Map = {
          GetBestMapForUnit = function() return DUST end,
          GetPlayerMapPosition = function() return { x = 0.665, y = 0.457, GetXY = function(self) return self.x, self.y end } end,
        },
      }, function() V.learnMerchant() end)
    end
    freshDBs()
    visit(true)
    visit(nil)
    H.isTrue(ns.accountDB.merchants.Alliance[DUST]["Test Smith"].repair)
    visit(false)
    H.isTrue(ns.accountDB.merchants.Alliance[DUST]["Test Smith"].repair == false)
  end)

  H.it("innkeepers: a nil faction means both sides", function()
    freshDBs()
    local w = at({ class = "PRIEST", merchants = {}, vendorState = { water = 1 } })
    w.faction = nil
    H.eq(#V.stops(w), 1)
  end)
end)
