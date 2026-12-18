-- Load TrueLevel core files without the WoW client.
local root = TrueLevelRoot or (arg and arg[0] and arg[0]:match("(.+)[/\\]tests[/\\]")) or "."
if root == "" then
  root = "."
end

local function loadfile_into(path)
  local chunk, err = loadfile(path)
  if not chunk then
    error("load " .. path .. ": " .. tostring(err))
  end
  chunk()
end

TrueLevel = {
  addonName = "TrueLevel",
  version = "0.17.39",
  debug = false,
  L = {},
}

local files = {
  "Core/Blocked.lua",
  "Locales/enUS.lua",
  "DB/Meta.lua",
  "DB/MapBounds.lua",
  "DB/Quest.lua",
  "DB/Spawns.lua",
  "DB/Vendors.lua",
  "DB/Crafted.lua",
  "DB/MobLevels.lua",
  "DB/Index.lua",
  "DB/Chains.lua",
  "DB/Areas.lua",
  "DB/Triggers.lua",
  "DB/ObjectiveAreas.lua",
  "DB/Escorts.lua",
  "DB/Caves.lua",
  "DB/Inns.lua",
  "DB/InnkeepersGen.lua",
  "DB/FlightMasters.lua",
  "DB/Events.lua",
  "DB/Elite.lua",
  "DB/Breadcrumbs.lua",
  "DB/QuestSkills.lua",
  "Core/Util.lua",
  "Core/Display.lua",
  "Core/Compat.lua",
  "Core/QuestDB.lua",
  "Core/Areas.lua",
  "Core/Availability.lua",
  "Core/Automate.lua",
  "Core/Progress.lua",
  "Core/Recorder.lua",
  "Core/Profile.lua",
  "Core/News.lua",
  "Core/Travel.lua",
  "Core/SeenSpots.lua",
  "Core/Trainer.lua",
  "Core/Vendor.lua",
  "Core/Coexist.lua",
  "Core/Crowd.lua",
  "Core/Party.lua",
  "Core/Snapshot.lua",
  "Core/Targeting.lua",
  "Core/Timer.lua",
  "Core/Mount.lua",
  "Core/Stats.lua",
  "Core/Engine.lua",
  "Core/Planner.lua",
  "Core/Perf.lua",
  "Core/MapCapture.lua",
  "Core/Replan.lua",
  "Core/Cleanup.lua",
  "Guides/Format.lua",
  "Guides/Registry.lua",
  "Guides/Alliance_Human_1_10.lua",
  "Guides/Alliance_30_45.lua",
  "Guides/Alliance_45_60.lua",
}

for i = 1, #files do
  loadfile_into(root .. "/" .. files[i])
end

-- Tests do not load UI/Settings.lua. Planner still reads efficiency keys.
if not TrueLevel.Settings then
  TrueLevel.Settings = {}
  function TrueLevel.Settings.get(key)
    local db = TrueLevel.accountDB or TrueLevelAccountDB
    if not db or not db.settings then
      return nil
    end
    return db.settings[key]
  end
  function TrueLevel.Settings.set(key, value)
    local db = TrueLevel.accountDB or TrueLevelAccountDB
    if not db then
      return
    end
    db.settings = db.settings or {}
    if key == "overLevel" and TrueLevel.Display then
      value = TrueLevel.Display.clampOverLevel(value)
    elseif key == "overMobLevel" and TrueLevel.Display then
      value = TrueLevel.Display.clampOverMobLevel(value)
    elseif key == "efficiencyMode" then
      if value ~= "maxxp" and value ~= "complete" then
        value = "balanced"
      end
    elseif key == "areaOpacity" and TrueLevel.Display then
      value = TrueLevel.Display.clampAreaOpacity(value)
    end
    db.settings[key] = value
  end
end

return TrueLevel, root
