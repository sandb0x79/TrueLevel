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
  version = "0.6.0",
  debug = false,
  L = {},
}

local files = {
  "Locales/enUS.lua",
  "DB/Meta.lua",
  "DB/Quest.lua",
  "DB/Spawns.lua",
  "DB/Index.lua",
  "Core/Util.lua",
  "Core/Display.lua",
  "Core/Compat.lua",
  "Core/QuestDB.lua",
  "Core/Progress.lua",
  "Core/Recorder.lua",
  "Core/Snapshot.lua",
  "Core/Engine.lua",
  "Core/Planner.lua",
  "Guides/Format.lua",
  "Guides/Registry.lua",
  "Guides/Alliance_Human_1_10.lua",
  "Guides/Alliance_30_45.lua",
  "Guides/Alliance_45_60.lua",
}

for i = 1, #files do
  loadfile_into(root .. "/" .. files[i])
end

return TrueLevel, root
