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

function Registry.pickDefault(world)
  world = world or {}
  for i = 1, #order do
    local g = guides[order[i]]
    local raceOK = not g.race or not world.race or g.race == world.race
    local facOK = not g.faction or not world.faction or g.faction == world.faction
    if raceOK and facOK then
      return g
    end
  end
  if order[1] then
    return guides[order[1]]
  end
  return nil
end
