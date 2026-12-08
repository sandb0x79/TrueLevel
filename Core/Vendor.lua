--[[
  Vendor stops (0.13.0): sell junk, repair, and low-priority planner
  stops for repair, ammo (hunters) and food / water.

  Pure logic first (no UI types, no direct WoW calls): which bag slots are
  junk, whether a repair is affordable, which needs are below their
  thresholds, which merchant to point at, and the planner steps. The thin
  I/O section at the bottom reads the client through Core/Compat.lua only.

  Where the stops point:
    - Merchants are learned, not shipped. Every MERCHANT_SHOW records the
      merchant's name, spot and services (repair from CanMerchantRepair;
      ammo / food / water from the item list) per faction in account
      SavedVariables. Auto-sell junk opens every merchant you pass, so the
      table fills as you play. DB/Vendors.lua has no repair flags and the
      server dump is not shipped, so no repair coordinates are guessed.
    - Innkeepers in DB/Inns.lua (ns.TravelDB.innkeepers) sell food and
      water, so they serve food / water stops before any visit.

  Priority (Planner.nearbyWeight): a stop within NEAR_YARDS weighs
  VENDOR_NEAR_WEIGHT (49) plus a little for distance, so it beats far steps
  (50) and loses to every nearby quest step (all below 49). Farther away it
  weighs VENDOR_FAR_WEIGHT and only wins when the zone has nothing else.
  Stops exist only for merchants in the player's own zone, so they never
  pull the player off-route; a merchant in the next step's zone, or no known
  merchant, becomes a window line instead. Each stop has an id per need and
  level (tl-vendor-repair-34) and is skipped through Planner.dropSkipped.
]]

local ns = TrueLevel
local Vendor = {}
ns.Vendor = Vendor

Vendor.DEFAULTS = {
  autoSellJunk = true,
  autoRepair = true,
  repairReminder = true,
  repairThreshold = 30,
  restockReminders = true,
  ammoThreshold = 200,
  foodThreshold = 10,
}

-- Hard cap on grey items sold per merchant visit.
Vendor.SELL_CAP = 40
-- Seconds between two sells, so the server is not flooded.
Vendor.SELL_DELAY = 0.2
-- No food / water prompts before this level (starting food is enough).
Vendor.RESTOCK_MIN_LEVEL = 6

Vendor.MANA_CLASSES = {
  PRIEST = true, WARLOCK = true, DRUID = true, SHAMAN = true, PALADIN = true, HUNTER = true,
}
-- Mages conjure their own food and water.
Vendor.NO_RESTOCK = { MAGE = true }

-- Classic vendor item tiers: { minLevel, itemID, name }.
Vendor.WATER_TIERS = {
  { 1, 159, "Refreshing Spring Water" }, { 5, 1179, "Ice Cold Milk" }, { 15, 1205, "Melon Juice" },
  { 25, 1708, "Sweet Nectar" }, { 35, 1645, "Moonberry Juice" }, { 45, 8766, "Morning Glory Dew" },
}
Vendor.FOOD_TIERS = {
  { 1, 4540, "Tough Hunk of Bread" }, { 5, 4541, "Freshly Baked Bread" }, { 15, 4542, "Moist Cornbread" },
  { 25, 4544, "Mulgore Spice Bread" }, { 35, 4601, "Soft Banana Bread" }, { 45, 8950, "Homemade Cherry Pie" },
}
Vendor.ARROW_TIERS = {
  { 1, 2512, "Rough Arrow" }, { 10, 2515, "Sharp Arrow" }, { 25, 3030, "Razor Arrow" }, { 40, 11285, "Jagged Arrow" },
}
Vendor.SHOT_TIERS = {
  { 1, 2516, "Light Shot" }, { 10, 2519, "Heavy Shot" }, { 25, 3033, "Solid Shot" }, { 40, 11284, "Accurate Slugs" },
}

local function idSet(...)
  local set = {}
  local lists = { ... }
  for i = 1, #lists do
    local list = lists[i]
    for j = 1, #list do
      local v = list[j]
      set[type(v) == "table" and v[2] or v] = true
    end
  end
  return set
end

-- Conjured water / food and vendor meat count too.
Vendor.WATER_IDS = idSet(Vendor.WATER_TIERS, { 5350, 2288, 2136, 3772, 8077, 8078, 8079 })
Vendor.FOOD_IDS = idSet(Vendor.FOOD_TIERS, { 5349, 1113, 1114, 1487, 8075, 8076, 117, 2287, 3770, 3771, 4599, 8952 })
Vendor.AMMO_IDS = idSet(Vendor.ARROW_TIERS, Vendor.SHOT_TIERS)

-- Item classes (GetItemInfoInstant): 0/5 Food & Drink, 6 Projectile.
Vendor.CLASS_CONSUMABLE, Vendor.SUBCLASS_FOOD_DRINK, Vendor.CLASS_PROJECTILE = 0, 5, 6

-- DB/Inns.lua innkeepers carry no faction; these two are Horde, the rest
-- of that table is Alliance.
Vendor.HORDE_INNS = { ["The Crossroads"] = true, ["Tarren Mill"] = true }

Vendor.NEED_ORDER = { "repair", "ammo", "food", "water" }

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------

function Vendor.setting(key)
  local v = ns.Settings and ns.Settings.get and ns.Settings.get(key)
  if v == nil then
    return Vendor.DEFAULTS[key]
  end
  return v
end

local function clamp(v, lo, hi, default)
  v = tonumber(v)
  if not v then
    return default
  end
  return math.max(lo, math.min(hi, math.floor(v + 0.5)))
end

function Vendor.clampRepairThreshold(v)
  return clamp(v, 5, 90, Vendor.DEFAULTS.repairThreshold)
end

function Vendor.clampAmmoThreshold(v)
  return clamp(v, 0, 1000, Vendor.DEFAULTS.ammoThreshold)
end

function Vendor.clampFoodThreshold(v)
  return clamp(v, 0, 40, Vendor.DEFAULTS.foodThreshold)
end

---------------------------------------------------------------------------
-- Junk and repair
---------------------------------------------------------------------------

-- Bag items to sell this visit: poor quality (exactly 0) with a sell value,
-- not locked, at most `cap`. Unknown quality is never sold. `priceOf` is
-- optional (itemID -> copper per item) and only feeds the total.
function Vendor.junkToSell(items, cap, priceOf)
  local out = {}
  cap = cap or Vendor.SELL_CAP
  if type(items) ~= "table" then
    return out
  end
  for i = 1, #items do
    if #out >= cap then
      break
    end
    local it = items[i]
    if it and it.itemID and it.quality == 0 and not it.noValue and not it.locked then
      local each = priceOf and priceOf(it.itemID) or nil
      out[#out + 1] = {
        bag = it.bag,
        slot = it.slot,
        itemID = it.itemID,
        value = (each or 0) * (it.count or 1),
      }
    end
  end
  return out
end

-- Count and value of every junk item in the bags (no cap), for /tl vendor.
function Vendor.junkSummary(items, priceOf)
  local list = Vendor.junkToSell(items, math.huge, priceOf)
  local value = 0
  for i = 1, #list do
    value = value + list[i].value
  end
  return #list, value
end

-- A sell pass for one merchant visit.
function Vendor.newSellPass(items, cap, priceOf)
  return { queue = Vendor.junkToSell(items, cap, priceOf), sold = 0, copper = 0, done = false }
end

-- Sell the next queued item. `io` = { read(bag, slot) -> item or nil,
-- use(bag, slot), isOpen() -> bool, inCombat() -> bool (optional) }.
-- Before each sell the slot is read again: an item that moved, changed or
-- is no longer grey is passed over, so a bag shuffle mid-pass can never
-- sell a non-grey item. An item counts as sold only once its slot is seen
-- empty (or changed) on the next step, so a refused sale is not counted.
-- Stops for good once the merchant closes or combat starts. Returns true
-- while there is more to do.
function Vendor.sellStep(pass, io)
  if pass.done then
    return false
  end
  local before = pass.pending
  if before then
    pass.pending = nil
    local after = io.read(before.bag, before.slot)
    if not after or after.itemID ~= before.itemID then
      pass.sold = pass.sold + 1
      pass.copper = pass.copper + (before.value or 0)
    end
  end
  if not io.isOpen() then
    pass.done = true
    pass.stopped = "closed"
    return false
  end
  if io.inCombat and io.inCombat() then
    pass.done = true
    pass.stopped = "combat"
    return false
  end
  local nxt = table.remove(pass.queue, 1)
  if not nxt then
    pass.done = true
    return false
  end
  local now = io.read(nxt.bag, nxt.slot)
  if now and now.itemID == nxt.itemID and now.quality == 0 and not now.noValue and not now.locked then
    io.use(nxt.bag, nxt.slot)
    pass.pending = nxt
  end
  -- The last sale is settled on one more step, so keep going while pending.
  return #pass.queue > 0 or pass.pending ~= nil
end

-- "repair", "unaffordable", "none" (cannot repair / nothing to repair) or
-- "unknown" (cost or money unreadable, so no action).
function Vendor.repairDecision(canRepair, cost, money)
  if canRepair ~= true then
    return "none"
  end
  if type(cost) ~= "number" or type(money) ~= "number" then
    return "unknown"
  end
  if cost <= 0 then
    return "none"
  end
  if cost > money then
    return "unaffordable"
  end
  return "repair"
end

---------------------------------------------------------------------------
-- Needs
---------------------------------------------------------------------------

-- Ammo / food / water counts from bag items. `classOf(itemID)` answers
-- classID, subclassID (optional). Unknown Food & Drink counts as food.
-- `slotAmmo` is the ammo-slot count; the larger of it and the bag total wins
-- (the slot reports the bag count of that ammo, so they are not added).
function Vendor.countSupplies(items, classOf, slotAmmo)
  if type(items) ~= "table" then
    return { ammo = slotAmmo }
  end
  local ammo, food, water = 0, 0, 0
  for i = 1, #items do
    local it = items[i]
    local id, n = it.itemID, it.count or 1
    if Vendor.WATER_IDS[id] then
      water = water + n
    elseif Vendor.FOOD_IDS[id] then
      food = food + n
    elseif Vendor.AMMO_IDS[id] then
      ammo = ammo + n
    elseif classOf then
      local classID, sub = classOf(id)
      if classID == Vendor.CLASS_PROJECTILE then
        ammo = ammo + n
      elseif classID == Vendor.CLASS_CONSUMABLE and sub == Vendor.SUBCLASS_FOOD_DRINK then
        food = food + n
      end
    end
  end
  if slotAmmo and slotAmmo > ammo then
    ammo = slotAmmo
  end
  return { ammo = ammo, food = food, water = water }
end

-- Highest tier at or below `level`, or nil.
function Vendor.tierFor(tiers, level)
  local pick
  for i = 1, #tiers do
    if (level or 1) >= tiers[i][1] then
      pick = tiers[i]
    end
  end
  return pick
end

function Vendor.itemFor(kind, level)
  if kind == "food" then
    local t = Vendor.tierFor(Vendor.FOOD_TIERS, level)
    return t and t[3]
  elseif kind == "water" then
    local t = Vendor.tierFor(Vendor.WATER_TIERS, level)
    return t and t[3]
  elseif kind == "ammo" then
    local a, s = Vendor.tierFor(Vendor.ARROW_TIERS, level), Vendor.tierFor(Vendor.SHOT_TIERS, level)
    return a and s and (a[3] .. " or " .. s[3]) or nil
  end
  return nil
end

-- Needs below threshold, in NEED_ORDER, as { kind, have, threshold, item }.
-- `state` = { durability, ammo, food, water }; a nil field (missing API or
-- secret value) is no signal and never raises a need.
function Vendor.needs(state, class, level)
  local out = {}
  if type(state) ~= "table" then
    return out
  end
  if Vendor.setting("repairReminder") ~= false and type(state.durability) == "number" then
    local t = Vendor.clampRepairThreshold(Vendor.setting("repairThreshold"))
    if state.durability < t then
      out[#out + 1] = { kind = "repair", have = state.durability, threshold = t }
    end
  end
  if Vendor.setting("restockReminders") ~= false then
    if class == "HUNTER" and type(state.ammo) == "number" then
      local t = Vendor.clampAmmoThreshold(Vendor.setting("ammoThreshold"))
      if state.ammo < t then
        out[#out + 1] = { kind = "ammo", have = state.ammo, threshold = t, item = Vendor.itemFor("ammo", level) }
      end
    end
    if class and not Vendor.NO_RESTOCK[class] and (level or 0) >= Vendor.RESTOCK_MIN_LEVEL then
      local t = Vendor.clampFoodThreshold(Vendor.setting("foodThreshold"))
      if type(state.food) == "number" and state.food < t then
        out[#out + 1] = { kind = "food", have = state.food, threshold = t, item = Vendor.itemFor("food", level) }
      end
      if Vendor.MANA_CLASSES[class] and type(state.water) == "number" and state.water < t then
        out[#out + 1] = { kind = "water", have = state.water, threshold = t, item = Vendor.itemFor("water", level) }
      end
    end
  end
  return out
end

-- "repair,food": a cheap signature to tell whether a bag or durability
-- change altered the needs (Events re-plans only then).
function Vendor.needsKey(needs)
  local bits = {}
  for i = 1, #(needs or {}) do
    bits[#bits + 1] = needs[i].kind
  end
  return table.concat(bits, ",")
end

function Vendor.stepId(kind, level)
  return "tl-vendor-" .. kind .. "-" .. tostring(level or 0)
end

---------------------------------------------------------------------------
-- Where
---------------------------------------------------------------------------

local function zoneOf(mapID)
  if ns.Planner and ns.Planner.zoneMapID then
    return ns.Planner.zoneMapID(mapID) or mapID
  end
  return mapID
end

local function serves(row, kind)
  return row and row[kind] == true
end

-- Every merchant known in zone `mapID` that serves `kind`, as
-- { npc, x, y, mapID, map }. Learned merchants (world.merchants, by zone
-- then npc) first; innkeepers for food and water.
function Vendor.spotsIn(kind, mapID, world)
  local out = {}
  if not mapID then
    return out
  end
  local learned = world and type(world.merchants) == "table" and world.merchants[mapID]
  if type(learned) == "table" then
    local names = {}
    for npc in pairs(learned) do
      names[#names + 1] = npc
    end
    table.sort(names)
    for i = 1, #names do
      local row = learned[names[i]]
      if serves(row, kind) and row.x and row.y then
        out[#out + 1] = { npc = names[i], x = row.x, y = row.y, mapID = mapID, map = row.map }
      end
    end
  end
  if kind == "food" or kind == "water" then
    local inns = ns.TravelDB and ns.TravelDB.inns
    local keepers = ns.TravelDB and ns.TravelDB.innkeepers
    if inns and keepers then
      -- A nil faction (unreadable) means both: no side is guessed.
      local faction = world and world.faction
      local names = {}
      for name in pairs(keepers) do
        names[#names + 1] = name
      end
      table.sort(names)
      for i = 1, #names do
        local name = names[i]
        local k = keepers[name]
        local hordeInn = Vendor.HORDE_INNS[name] and true or false
        local sideOk = faction == nil or hordeInn == (faction == "Horde")
        if inns[name] == mapID and sideOk then
          out[#out + 1] = { npc = k[1], x = k[2], y = k[3], mapID = mapID, map = name }
        end
      end
    end
  end
  return out
end

-- Nearest spot for `kind` in `mapID` (percent distance from the player
-- when the player stands on that map), or nil.
function Vendor.nearestSpot(kind, mapID, world)
  local spots = Vendor.spotsIn(kind, mapID, world)
  local best, bestD
  local here = world and zoneOf(world.mapID)
  for i = 1, #spots do
    local s = spots[i]
    local d = 0
    if here == mapID and world.x and world.y then
      d = (s.x - world.x) ^ 2 + (s.y - world.y) ^ 2
    end
    if not bestD or d < bestD then
      best, bestD = s, d
    end
  end
  return best
end

local VERB = { repair = "Repair", ammo = "Buy ammo", food = "Buy food", water = "Buy water" }

function Vendor.needText(need)
  if need.kind == "repair" then
    return "Lowest durability " .. need.have .. "%"
  end
  local s = need.have .. " " .. need.kind .. " left (want " .. need.threshold .. ")"
  if need.item then
    s = s .. ": " .. need.item
  end
  return s
end

local function isSkipped(progress, id)
  return progress and ((progress.skipped and progress.skipped[id]) or (progress.forceDone and progress.forceDone[id])) and true or false
end

-- Planner steps for needs with a known merchant in the player's own zone.
-- Skips are applied later by Planner.dropSkipped on the merged list.
function Vendor.stops(world)
  local out = {}
  if not world or not world.mapID then
    return out
  end
  local here = zoneOf(world.mapID)
  local needs = Vendor.needs(world.vendorState, world.class, world.level)
  for i = 1, #needs do
    local need = needs[i]
    local spot = Vendor.nearestSpot(need.kind, here, world)
    if spot then
      out[#out + 1] = {
        id = Vendor.stepId(need.kind, world.level),
        kind = "vendor",
        title = VERB[need.kind] .. " at " .. spot.npc,
        text = Vendor.needText(need),
        optional = true,
        vendorStop = true,
        vendorNeed = need.kind,
        qlevel = world.level,
        where = { mapID = here, x = spot.x, y = spot.y, map = spot.map, npc = spot.npc },
      }
    end
  end
  return out
end

-- Window lines for needs that are not the current step and not skipped:
-- the merchant here, else one in the current pick's zone, else a plain
-- "at the next merchant". Returns { lines, needs } or nil.
function Vendor.planInfo(world, progress, current)
  if not world then
    return nil
  end
  local needs = Vendor.needs(world.vendorState, world.class, world.level)
  if #needs == 0 then
    return nil
  end
  local here = zoneOf(world.mapID)
  local there = current and current.where and current.where.mapID and zoneOf(current.where.mapID)
  local lines, kinds = {}, {}
  local isCurrent = false
  for i = 1, #needs do
    local need = needs[i]
    local id = Vendor.stepId(need.kind, world.level)
    if current and current.id == id then
      isCurrent = true
    elseif not isSkipped(progress, id) then
      local spot = here and Vendor.nearestSpot(need.kind, here, world)
      local where
      if spot then
        where = " at " .. spot.npc
      else
        spot = there and there ~= here and Vendor.nearestSpot(need.kind, there, world)
        if spot then
          where = " at " .. spot.npc .. (spot.map and (" (" .. spot.map .. ")") or "")
        else
          where = " at the next merchant"
        end
      end
      lines[#lines + 1] = VERB[need.kind] .. where .. ": " .. Vendor.needText(need)
      -- 0.17.9: kinds[i] is lines[i]'s need, so the window can lift repair.
      kinds[#kinds + 1] = need.kind
    end
  end
  return { needs = needs, lines = lines, kinds = kinds, isCurrent = isCurrent }
end

-- /tl vendor lines from a state table (see Vendor.readState).
function Vendor.report(state, class)
  local money = ns.Trainer and ns.Trainer.money or tostring
  local function num(v, unit)
    return v == nil and "unknown" or (tostring(v) .. (unit or ""))
  end
  local lines = { "TrueLevel vendor:" }
  lines[#lines + 1] = "  Junk: " .. num(state.junkCount) .. " grey item(s)"
    .. (state.junkValue and (", " .. money(state.junkValue)) or "")
  lines[#lines + 1] = "  Lowest durability: " .. num(state.durability, "%")
  if class == "HUNTER" then
    lines[#lines + 1] = "  Ammo: " .. num(state.ammo)
  end
  lines[#lines + 1] = "  Food: " .. num(state.food) .. ", water: " .. num(state.water)
  local needs = Vendor.needs(state, class, state.level)
  lines[#lines + 1] = "  Needs: " .. (#needs > 0 and Vendor.needsKey(needs) or "none")
  return lines
end

---------------------------------------------------------------------------
-- Client I/O (Compat only)
---------------------------------------------------------------------------

local function accountDB()
  return ns.accountDB or TrueLevelAccountDB
end

-- 0.13.0 perf: the full bag scan (supplies plus grey junk) is cached for
-- STATE_TTL seconds, so a BAG_UPDATE burst does not rescan every event.
-- `fresh` forces a read: merchant show, /tl vendor. Vendor.invalidate()
-- drops the cache (merchant close, after a sell pass).
Vendor.STATE_TTL = 2
local stateCache, stateAt

function Vendor.invalidate()
  stateCache, stateAt = nil, nil
end

function Vendor.readState(fresh)
  local C = ns.Compat
  local now = C and C.time and C.time() or nil
  if not fresh and stateCache and now and stateAt and now >= stateAt and now - stateAt < Vendor.STATE_TTL then
    return stateCache
  end
  local state = Vendor.scanState()
  stateCache, stateAt = state, now
  return state
end

-- Live bag / durability / supply state. Fields are nil when unreadable.
function Vendor.scanState()
  local C = ns.Compat
  local state = {}
  if not C then
    return state
  end
  state.level = C.playerLevelOrNil and C.playerLevelOrNil() or nil
  state.durability = C.lowestDurability and C.lowestDurability() or nil
  local items = C.bagItems and C.bagItems() or nil
  local slotAmmo = C.ammoSlotCount and C.ammoSlotCount() or nil
  if items then
    local sup = Vendor.countSupplies(items, C.itemClass, slotAmmo)
    state.ammo, state.food, state.water = sup.ammo, sup.food, sup.water
    state.junkCount, state.junkValue = Vendor.junkSummary(items, C.itemSellPrice)
  else
    state.ammo = slotAmmo
  end
  return state
end

-- Snapshot hook: supplies plus the learned merchants for this faction.
function Vendor.fillWorld(world)
  if not world then
    return world
  end
  world.vendorState = Vendor.readState()
  local db = accountDB()
  local byFaction = db and type(db.merchants) == "table" and db.merchants[world.faction or "any"]
  world.merchants = type(byFaction) == "table" and byFaction or {}
  return world
end

-- Did a bag or durability change alter the needs since the last snapshot?
function Vendor.needsChanged(world)
  if not world then
    return false
  end
  local before = Vendor.needsKey(Vendor.needs(world.vendorState, world.class, world.level))
  local after = Vendor.needsKey(Vendor.needs(Vendor.readState(), world.class, world.level))
  return before ~= after
end

-- Services of the open merchant from its item list.
function Vendor.classifyMerchant(itemIDs, canRepair, classOf)
  local row = { repair = canRepair == true }
  for i = 1, #(itemIDs or {}) do
    local id = itemIDs[i]
    if Vendor.AMMO_IDS[id] then
      row.ammo = true
    elseif Vendor.FOOD_IDS[id] then
      row.food = true
    elseif Vendor.WATER_IDS[id] then
      row.water = true
    elseif classOf and classOf(id) == Vendor.CLASS_PROJECTILE then
      row.ammo = true
    end
  end
  return row
end

-- MERCHANT_SHOW: remember who this is, where, and what they offer.
function Vendor.learnMerchant()
  local C = ns.Compat
  local db = accountDB()
  if not C or not db then
    return nil
  end
  local npc = C.unitName and C.safeString(C.unitName("npc")) or nil
  local zone = zoneOf(C.bestMapForPlayer and C.bestMapForPlayer())
  if not npc or not zone then
    return nil
  end
  -- Two results: `C.playerMapXY and C.playerMapXY(zone)` would keep only x.
  local x, y
  if C.playerMapXY then
    x, y = C.playerMapXY(zone)
  end
  if not x or not y then
    return nil
  end
  if ns.Util and ns.Util.toPercent then
    x, y = ns.Util.toPercent(x, y)
  end
  -- `x and f() or nil` would turn a real false into nil, so branch.
  local canRepair
  if C.canMerchantRepair then
    canRepair = C.canMerchantRepair()
  end
  local row = Vendor.classifyMerchant(C.merchantItemIDs and C.merchantItemIDs() or nil, canRepair, C.itemClass)
  row.x, row.y = x, y
  row.map = C.safeString(C.zoneText and C.zoneText()) or (C.mapName and C.mapName(zone)) or nil
  local faction = (C.playerFaction and C.playerFaction()) or "any"
  db.merchants = type(db.merchants) == "table" and db.merchants or {}
  db.merchants[faction] = db.merchants[faction] or {}
  db.merchants[faction][zone] = db.merchants[faction][zone] or {}
  -- Unknown repair ability (nil) keeps what was learned on an earlier visit.
  local old = db.merchants[faction][zone][npc]
  if canRepair == nil and type(old) == "table" and old.repair then
    row.repair = true
  end
  db.merchants[faction][zone][npc] = row
  return row
end

Vendor.merchantOpen = false

local function say(msg)
  if ns.print then
    ns.print(msg)
  end
end

function Vendor.tryRepair()
  local C = ns.Compat
  if Vendor.setting("autoRepair") == false or not C then
    return nil
  end
  local cost = C.repairAllCost and C.repairAllCost() or nil
  local decision = Vendor.repairDecision(C.canMerchantRepair and C.canMerchantRepair(), cost, C.money and C.money())
  if decision == "repair" and C.repairAll() then
    say("Repaired for " .. ns.Trainer.money(cost))
  elseif decision == "unaffordable" then
    say("Repair costs " .. ns.Trainer.money(cost) .. ", more than you carry: skipped")
  end
  return decision
end

-- One pass at a time: Vendor.activePass is the token. A second
-- MERCHANT_SHOW while a pass runs gets the running pass back.
Vendor.activePass = nil

function Vendor.startSelling()
  local C = ns.Compat
  if Vendor.setting("autoSellJunk") == false or not C or not C.bagItems then
    return nil
  end
  if Vendor.activePass and not Vendor.activePass.done then
    return Vendor.activePass
  end
  local items = C.bagItems()
  if not items then
    return nil
  end
  local pass = Vendor.newSellPass(items, Vendor.SELL_CAP, C.itemSellPrice)
  if #pass.queue == 0 then
    return pass
  end
  Vendor.activePass = pass
  local io = {
    read = C.containerItem,
    use = C.useContainerItem,
    isOpen = function()
      return Vendor.merchantOpen
    end,
    inCombat = C.inCombatLockdown,
  }
  local function tick()
    if Vendor.activePass ~= pass then
      return
    end
    if Vendor.sellStep(pass, io) then
      C.after(Vendor.SELL_DELAY, tick)
      return
    end
    Vendor.activePass = nil
    Vendor.invalidate()
    if pass.sold > 0 then
      say("Sold " .. pass.sold .. " grey item" .. (pass.sold == 1 and "" or "s")
        .. " for " .. ns.Trainer.money(pass.copper))
    end
  end
  tick()
  return pass
end

-- Merchant windows are not protected, but nothing is sold or repaired
-- while in combat lockdown, to stay clear of taint on a modern client.
function Vendor.onMerchantShow()
  Vendor.merchantOpen = true
  Vendor.invalidate()
  Vendor.learnMerchant()
  local C = ns.Compat
  if C and C.inCombatLockdown and C.inCombatLockdown() then
    return
  end
  Vendor.tryRepair()
  Vendor.startSelling()
end

function Vendor.onMerchantClosed()
  Vendor.merchantOpen = false
  Vendor.activePass = nil
  Vendor.invalidate()
end
