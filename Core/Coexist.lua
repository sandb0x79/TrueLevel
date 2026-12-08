--[[
  Other addons that overlap TrueLevel features (0.9.0).

  Detection is by folder name only, through Compat.addonLoaded. TrueLevel
  never calls into another addon and never changes a setting on its own:
  it tells the player once per session (unless muted) and offers a toggle
  for the TrueLevel side in Settings > Other addons and in /tl addons.

  This is the ONLY file allowed to name another addon, and only inside
  string literals in ADDONS below (tests/standalone_spec.lua enforces it).
  Only folder names known with confidence are listed.
]]

local ns = TrueLevel
local Coexist = {}
ns.Coexist = Coexist

-- TrueLevel features another addon can overlap. Each key lists the
-- settings that turn the TrueLevel side off: { key, offValue, onValue }.
Coexist.FEATURES = {
  autoquest = {
    label = "auto accept / turn-in",
    keys = { { "autoAccept", "off", "route" }, { "autoTurnin", false, true } },
  },
  arrow = {
    label = "waypoint arrow",
    keys = { { "showArrow", false, true } },
  },
  pins = {
    label = "map pins and objective areas",
    keys = { { "showMapPins", false, true }, { "showAreaHighlights", false, true } },
  },
  guide = {
    label = "guide window",
    keys = { { "hidden", true, false } },
  },
  -- 0.17.13 (guide window slice S4): the objective count rows under the
  -- current step in the window (Display.windowModel opts.showObjectives).
  objectives = {
    label = "quest objective counts",
    keys = { { "showObjectives", false, true } },
  },
}

Coexist.FEATURE_ORDER = { "guide", "autoquest", "arrow", "pins", "objectives" }

-- { folder name, overlapping features }
Coexist.ADDONS = {
  { "Questie", { "autoquest", "pins", "objectives" } },
  { "Leatrix_Plus", { "autoquest" } },
  { "QuickQuest", { "autoquest" } },
  { "AutoTurnIn", { "autoquest" } },
  { "Immersion", { "autoquest" } },
  { "TomTom", { "arrow" } },
  { "RXPGuides", { "guide", "autoquest", "arrow" } },
  { "ZygorGuidesViewer", { "guide", "autoquest", "arrow" } },
  { "ZygorGuidesViewerClassic", { "guide", "autoquest", "arrow" } },
  { "Guidelime", { "guide" } },
  { "WoWPro", { "guide" } },
  { "APR", { "guide", "autoquest" } },
}

-- Loaded overlapping addons: list of { name, features }.
function Coexist.detect()
  local out = {}
  local C = ns.Compat
  if not C or not C.addonLoaded then
    return out
  end
  for i = 1, #Coexist.ADDONS do
    local row = Coexist.ADDONS[i]
    if C.addonLoaded(row[1]) then
      out[#out + 1] = { name = row[1], features = row[2] }
    end
  end
  return out
end

local function get(key)
  return ns.Settings and ns.Settings.get and ns.Settings.get(key)
end

-- Is the TrueLevel side of a feature on? Any key not at its off value.
function Coexist.featureOn(feature)
  local f = Coexist.FEATURES[feature]
  if not f then
    return false
  end
  for i = 1, #f.keys do
    local k = f.keys[i]
    local v = get(k[1])
    if k[2] == false then
      if v ~= false and v ~= nil then
        return true
      end
    elseif v ~= k[2] then
      return true
    end
  end
  return false
end

-- Turn the TrueLevel side of a feature on or off (player's choice only).
function Coexist.setFeature(feature, on)
  local f = Coexist.FEATURES[feature]
  if not f or not ns.Settings or not ns.Settings.set then
    return false
  end
  for i = 1, #f.keys do
    local k = f.keys[i]
    ns.Settings.set(k[1], on and k[3] or k[2])
  end
  return true
end

-- feature -> list of detected addon names, in FEATURE_ORDER.
function Coexist.byFeature(detected)
  local map, out = {}, {}
  for i = 1, #(detected or {}) do
    local d = detected[i]
    for j = 1, #d.features do
      local f = d.features[j]
      map[f] = map[f] or {}
      map[f][#map[f] + 1] = d.name
    end
  end
  for i = 1, #Coexist.FEATURE_ORDER do
    local f = Coexist.FEATURE_ORDER[i]
    if map[f] then
      out[#out + 1] = { feature = f, label = Coexist.FEATURES[f].label, addons = map[f], on = Coexist.featureOn(f) }
    end
  end
  return out
end

-- /tl addons lines.
function Coexist.report(detected)
  detected = detected or Coexist.detect()
  local rows = Coexist.byFeature(detected)
  if #rows == 0 then
    return { "No loaded addon overlaps TrueLevel." }
  end
  local lines = { "Other addons that overlap TrueLevel (suggestions only, nothing is changed for you):" }
  for i = 1, #rows do
    local r = rows[i]
    lines[#lines + 1] = string.format("  %s: %s. TrueLevel's is %s; /tl addons off %s to turn it off.",
      r.label, table.concat(r.addons, ", "), r.on and "ON" or "off", r.feature)
  end
  lines[#lines + 1] = "  Toggles also under Settings > Other addons. /tl addons mute hides the login note."
  return lines
end

-- The one login chat line, or nil: muted, nothing loaded, or every
-- overlapping TrueLevel feature already off.
function Coexist.loginLine(detected)
  if get("coexistMuted") then
    return nil
  end
  detected = detected or Coexist.detect()
  local bits = {}
  local rows = Coexist.byFeature(detected)
  for i = 1, #rows do
    if rows[i].on then
      bits[#bits + 1] = rows[i].label .. " (" .. table.concat(rows[i].addons, ", ") .. ")"
    end
  end
  if #bits == 0 then
    return nil
  end
  return "Overlaps with other addons: " .. table.concat(bits, "; ") .. ". Type /tl addons for options."
end

-- PLAYER_LOGIN, once per session.
local announced = false
function Coexist.announce()
  if announced then
    return nil
  end
  announced = true
  local line = Coexist.loginLine()
  if line and ns.print then
    ns.print(line)
  end
  return line
end
