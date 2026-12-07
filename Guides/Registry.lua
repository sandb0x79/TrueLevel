local ns = TrueLevel
local Registry = {}
ns.Registry = Registry

local guides = {}
local order = {}

function Registry.register(guide)
  local errors = ns.Format.validate(guide)
  if #errors > 0 then
    if ns.print then
      ns.print("Guide " .. tostring(guide and guide.id) .. " failed validation:")
      for i = 1, #errors do
        ns.print("  " .. errors[i])
      end
    end
    return false
  end
  if not guides[guide.id] then
    order[#order + 1] = guide.id
  end
  guides[guide.id] = guide
  return true
end

function Registry.get(id)
  return id and guides[id] or nil
end

function Registry.list()
  local list = {}
  for i = 1, #order do
    list[i] = guides[order[i]]
  end
  return list
end

function Registry.matchesIdentity(guide, world)
  world = world or {}
  if guide.faction and world.faction and guide.faction ~= world.faction then
    return false
  end
  -- Race-locked starters (Human 1-10) only compete in their level band.
  if guide.race then
    if world.race and guide.race ~= world.race then
      return false
    end
    if world.level and guide.maxLevel and world.level > guide.maxLevel then
      return false
    end
  end
  return true
end

local function containsLevel(guide, level)
  local minL = guide.minLevel or 1
  local maxL = guide.maxLevel or 60
  return level >= minL and level <= maxL
end

function Registry.ensureSynthetic(world)
  local faction = world and world.faction
  if faction ~= "Alliance" and faction ~= "Horde" then
    faction = "Alliance"
  end
  local id = "db-" .. string.lower(faction)
  if guides[id] then
    return guides[id]
  end
  local guide = {
    id = id,
    title = faction .. " leveling (quest DB)",
    faction = faction,
    minLevel = 1,
    maxLevel = 60,
    verified = "partial",
    synthetic = true,
    steps = {
      {
        id = id .. "-boot",
        kind = "ding",
        level = 1,
        optional = true,
        text = "Open-world leveling from the Forever quest database.",
      },
    },
  }
  guides[id] = guide
  return guide
end

-- Pick the faction (and race, when in-band) guide whose level bracket fits.
-- If two overlap at a boundary, the higher minLevel wins (45 beats 30-45 at 45).
-- If none contain the player, use the quest DB (Alliance 10-30 / Horde / TN)
-- rather than jumping to the next curated ding.
function Registry.pickDefault(world)
  world = world or {}
  local level = world.level or 1
  local best, bestMin
  local upcoming, upMin
  for i = 1, #order do
    local g = guides[order[i]]
    if Registry.matchesIdentity(g, world) then
      local minL = g.minLevel or 1
      if containsLevel(g, level) then
        if not best or minL > bestMin then
          best = g
          bestMin = minL
        end
      elseif minL > level then
        if not upcoming or minL < upMin then
          upcoming = g
          upMin = minL
        end
      end
    end
  end
  if best then
    return best
  end
  -- No curated bracket contains this level: use the quest DB so Alliance
  -- 10-30, Thousand Needles, and Horde still get a planner.
  if ns.QuestDB and ns.QuestDB.ready() then
    return Registry.ensureSynthetic(world)
  end
  if upcoming then
    return upcoming
  end
  -- Outleveled every matching guide: stay on the highest maxLevel.
  local highest, highMax
  for i = 1, #order do
    local g = guides[order[i]]
    if Registry.matchesIdentity(g, world) then
      local maxL = g.maxLevel or 0
      if not highest or maxL > highMax then
        highest = g
        highMax = maxL
      end
    end
  end
  return highest
end

function Registry.nextGuide(guide, world)
  if not guide then
    return nil
  end
  if guide.nextGuide then
    local n = guides[guide.nextGuide]
    if n and Registry.matchesIdentity(n, world or {}) then
      return n
    end
  end
  local world2 = {}
  for k, v in pairs(world or {}) do
    world2[k] = v
  end
  world2.level = (guide.maxLevel or 0) + 1
  local picked = Registry.pickDefault(world2)
  if picked and picked.id ~= guide.id then
    return picked
  end
  return nil
end
