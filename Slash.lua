local ns = TrueLevel

SLASH_TRUELEVEL1 = "/tl"
SLASH_TRUELEVEL2 = "/truelevel"

local function printHelp()
  ns.print("commands:")
  ns.print("  /tl              toggle the window")
  ns.print("  /tl next         mark current step done")
  ns.print("  /tl prev         previous step")
  ns.print("  /tl skip         skip current step (and its quest chain)")
  ns.print("  /tl done         same as next")
  ns.print("  /tl resync       recompute from quest log + zone + level")
  ns.print("  /tl lock         lock or unlock the window")
  ns.print("  /tl arrow        toggle the waypoint arrow")
  ns.print("  /tl scale 1.0    set UI scale")
  ns.print("  /tl opt          compact settings")
  ns.print("  /tl where        print map id and coordinates")
  ns.print("  /tl guide        list guides /tl guide <id>")
  ns.print("  /tl reset        clear skip/done overrides for this character")
  ns.print("  /tl debug        toggle debug prints")
end

SlashCmdList["TRUELEVEL"] = function(msg)
  msg = ns.Util.trim(msg or "")
  local cmd, rest = msg:match("^(%S+)%s*(.*)$")
  cmd = cmd and string.lower(cmd) or ""

  if cmd == "" then
    ns.UI:toggle()
  elseif cmd == "help" or cmd == "?" then
    printHelp()
  elseif cmd == "next" or cmd == "done" then
    ns.App:next()
  elseif cmd == "prev" or cmd == "previous" or cmd == "back" then
    ns.App:previous()
  elseif cmd == "skip" then
    ns.App:skip()
  elseif cmd == "resync" or cmd == "sync" then
    ns.App:resync("slash")
  elseif cmd == "lock" then
    local locked = not ns.Settings.get("locked")
    ns.Settings.set("locked", locked)
    ns.print(locked and "Window locked." or "Window unlocked.")
  elseif cmd == "arrow" then
    local on = not ns.Settings.get("showArrow")
    ns.Settings.set("showArrow", on)
    ns.print(on and "Arrow on." or "Arrow off.")
  elseif cmd == "scale" then
    local n = tonumber(rest)
    if n then
      n = math.max(0.7, math.min(1.6, n))
      ns.Settings.set("scale", n)
      ns.print("Scale " .. n)
    else
      ns.print("Usage: /tl scale 1.0")
    end
  elseif cmd == "opt" or cmd == "options" or cmd == "config" then
    ns.SettingsUI:toggle()
  elseif cmd == "where" then
    local mapID = ns.Compat.bestMapForPlayer()
    local x, y = ns.Compat.playerMapXY(mapID)
    x, y = ns.Util.toPercent(x, y)
    local name = ns.Compat.mapName(mapID) or "?"
    ns.print(string.format("%s (%s)  %.1f, %.1f", name, tostring(mapID), x or 0, y or 0))
  elseif cmd == "guide" then
    if rest == "" then
      local list = ns.Registry.list()
      local cur = ns.Progress.getGuideId()
      for i = 1, #list do
        local mark = list[i].id == cur and "*" or " "
        ns.print(mark .. " " .. list[i].id .. " — " .. list[i].title)
      end
    else
      local g = ns.Registry.get(rest)
      if not g then
        ns.print("Unknown guide " .. rest)
        return
      end
      ns.Progress.setGuideId(g.id)
      ns.print("Guide: " .. g.title)
      ns.App:resync("guide")
    end
  elseif cmd == "reset" then
    ns.App:resetGuide()
  elseif cmd == "debug" then
    ns.debug = not ns.debug
    ns.print("Debug " .. (ns.debug and "on" or "off"))
  else
    printHelp()
  end
end
