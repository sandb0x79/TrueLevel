local ns = TrueLevel

SLASH_TRUELEVEL1 = "/tl"
SLASH_TRUELEVEL2 = "/truelevel"

local function printHelp()
  ns.print("commands:")
  ns.print("  /tl              toggle the window (right-click the frame for a menu)")
  ns.print("  /tl next         mark current step done")
  ns.print("  /tl prev         previous step")
  ns.print("  /tl skip         skip the current quest (pickup, objectives, turn-in)")
  ns.print("  /tl skipstep     skip only this step (old behavior)")
  ns.print("  /tl skipzone     take a whole zone off the route (this step's zone, or /tl skipzone <name>)")
  ns.print("  /tl unskipzone   list skipped zones; /tl unskipzone <name> puts one back")
  ns.print("  /tl unskip       undo the last skip / unavailable mark")
  ns.print("  /tl undo         same as unskip: revert the last skip")
  ns.print("  /tl skipped      list skips; /tl unskip <n> unskips entry n")
  ns.print("  /tl done         same as next")
  ns.print("  /tl resync       recompute from quest log + zone + level")
  ns.print("  /tl lock         lock or unlock the window")
  ns.print("  /tl arrow        toggle the waypoint arrow")
  ns.print("  /tl scale 1.0    set UI scale")
  ns.print("  /tl opt          Interface options (TrueLevel)")
  ns.print("  /tl minimap      toggle the minimap button")
  ns.print("  /tl where        print map id and coordinates")
  ns.print("  /tl guide        list guides")
  ns.print("  /tl guide <id>   lock this guide (overrides auto by level)")
  ns.print("  /tl guide auto   pick by faction + level again")
  ns.print("  /tl reset        clear skip/done overrides for this character")
  ns.print("  /tl debug        toggle debug prints")
  ns.print("  /tl arrowdebug   print arrow facing/bearing/world positions")
  ns.print("  /tl timer        time per level and session XP/h (reset clears the session)")
  ns.print("  /tl mount        mount savings: training, mount, gold/h, projected gold at 40")
  ns.print("  /tl trainer      at your class trainer: what the trainer API answers; elsewhere: the saved visit")
  ns.print("  /tl stats        suggestion log: follow rate, minutes per step, skip rate, XP/h (reset clears)")
  ns.print("  /tl blocked      blocked-call log (clear empties it)")
  ns.print("  /tl cleanup      quests in your log the plan does not use (you choose what to abandon)")
  ns.print("  /tl apicheck     which Mainline and classic APIs exist on this client")
  ns.print("  /tl probe        profession source, the open NPC window, and this NPC's not-offered marks")
  ns.print("  /tl vendor       junk value in bags, durability, ammo, food and water")
  ns.print("  /tl addons       other loaded addons that overlap TrueLevel (off <feature>, on <feature>, mute)")
  ns.print("  /tl why          print the top 5 planner candidates (distance, score, flags)")
  ns.print("  /tl perf         time re-plans (n, default 3) into the saved perf log; chat shows the last run, clear empties it")
  ns.print("  /tl mapbounds    save world bounds of Forever maps TrueLevel has none for (developer data)")
  ns.print("  /tl crowd        crowd signals for the current kill / loot area")
  ns.print("  /tl target       quest mobs for this step; /tl target macro writes the TLTarget macro")
  ns.print("  /tl avail        nearby pickups offered vs excluded, with reasons")
  ns.print("  /tl party        party sync: members, versions, last seen, send status")
  ns.print("  /tl recorder     recorder status (on/off to toggle)")
  ns.print("  /tl export       copyable recorder string (nothing is sent anywhere)")
  ns.print("  /tl news         what's new in the latest updates")
  ns.print("  /tl profile      export: copy settings and skips to another PC; import: paste one in")
end

-- 0.17.14: ns.Slash.run is the one dispatcher, so the Settings Tools
-- buttons and the window menu run "/tl why" etc. without copying it.
ns.Slash = ns.Slash or {}

-- Which NPC window is up: gossip, greeting, quest, other or none.
local function openWindowKind()
  local C = ns.Compat
  local function shown(f)
    return type(f) == "table" and type(f.IsShown) == "function" and f:IsShown() and true or false
  end
  if shown(GossipFrame) then
    return "gossip"
  end
  if shown(QuestFrame) then
    return (C.greetingShown and C.greetingShown()) and "greeting" or "quest"
  end
  if C.dialogueOpen and C.dialogueOpen() then
    return "other"
  end
  return "none"
end

-- 0.17.33 /tl probe: live data for the profession gate and the empty-giver
-- path. One line each: the skill source and what it found, the open NPC
-- window as the list API reads it now, the last window Events saw (with its
-- empty-list re-check), and the not-offered marks for the targeted or last
-- NPC.
-- 0.17.39 /tl probe: the calendar holidays today and the events they open.
function ns.Slash.calendarLine()
  local C = ns.Compat
  local today = C.calendarToday and C.calendarToday()
  local day = today and string.format("%d/%d", today.day, today.month) or "date unknown"
  local titles = C.calendarHolidayTitles and C.calendarHolidayTitles()
  if not titles then
    return "calendar " .. day .. ": no answer, event pickups hidden"
  end
  local set = ns.QuestDB.eventsFromTitles(C.calendarHolidays()) or {}
  local events = {}
  for name in pairs(set) do
    events[#events + 1] = name
  end
  table.sort(events)
  return "calendar " .. day .. ": " .. table.concat(titles, ", ") .. " -> events "
    .. (#events > 0 and table.concat(events, ", ") or "none")
end

function ns.Slash.probeLines()
  local C = ns.Compat
  local out = {}
  local skills, source = C.readSkills()
  if skills then
    local names = {}
    for name in pairs(skills) do
      names[#names + 1] = name
    end
    table.sort(names)
    out[#out + 1] = "skills: " .. source .. " -> " .. (#names > 0 and table.concat(names, ", ") or "no professions")
  else
    local okLocale, locale = pcall(GetLocale or function() return nil end)
    out[#out + 1] = "skills: unknown, no source answered (locale " .. tostring(okLocale and locale or nil)
      .. "), nothing is gated"
  end

  local kind = openWindowKind()
  if kind == "none" or kind == "other" then
    out[#out + 1] = "window: " .. kind
  else
    local available, answered = C.availableQuests(kind ~= "quest" and kind or nil)
    out[#out + 1] = string.format("window: %s, answered %s, %d available", kind, tostring(answered and true or false),
      #(available or {}))
  end

  local last = ns.Events and ns.Events.lastDialogue
  if last then
    out[#out + 1] = string.format("last window: %s at %s (%s), answered %s, %d available, re-check %s",
      tostring(last.reason), tostring(last.npcName), tostring(last.npcId), tostring(last.answered and true or false),
      last.count or 0, tostring(last.recheck))
  else
    out[#out + 1] = "last window: none this session"
  end

  -- 0.17.39: today's calendar holidays as the event gate reads them.
  out[#out + 1] = ns.Slash.calendarLine()

  local npcId = C.unitNpcId and C.unitNpcId("target") or nil
  local via = "target"
  if not npcId then
    npcId = (last and last.npcId) or (ns.lastWorld and ns.lastWorld.talkNpcId) or nil
    via = "last NPC"
  end
  if not npcId then
    out[#out + 1] = "marks: no targeted or last NPC"
    return out
  end
  local marks = {}
  local rows = ns.Availability and ns.Availability.listUnavailable and ns.Availability.listUnavailable() or {}
  for i = 1, #rows do
    local row = rows[i]
    if row.npc == npcId and row.reason == "not-offered" then
      local name = ns.QuestDB and ns.QuestDB.name and ns.QuestDB.name(row.quest) or nil
      marks[#marks + 1] = tostring(row.quest) .. (name and (" " .. name) or "")
    end
  end
  out[#out + 1] = string.format("marks (%s %s): %s", via, tostring(npcId),
    #marks > 0 and table.concat(marks, "; ") or "none not-offered")
  return out
end

-- /tl skipzone [name] and /tl unskipzone [name]. A name that fits no zone,
-- or several, changes nothing.
function ns.Slash.skipZone(name)
  if name == "" then
    ns.App:skipZone(ns.App:zoneToSkip())
    return
  end
  local zone, fits = ns.Planner.findZone(name)
  if zone then
    ns.App:skipZone(zone)
  elseif #fits > 1 then
    ns.print('"' .. name .. '" fits several zones: ' .. table.concat(fits, ", ") .. ". Type more of the name.")
  else
    ns.print('No zone called "' .. name .. '".')
  end
end

function ns.Slash.unskipZone(name)
  local skipped = ns.Progress.skippedZones()
  if name == "" then
    local names = {}
    for zone in pairs(skipped) do
      names[#names + 1] = ns.Planner.zoneName(zone)
    end
    table.sort(names)
    ns.print(#names == 0 and "No zones skipped."
      or ("Skipped zones: " .. table.concat(names, ", ") .. ". /tl unskipzone <name> puts one back."))
    return
  end
  local zone, fits = ns.Planner.findZone(name, skipped)
  if zone then
    ns.App:unskipZone(zone)
  elseif #fits > 1 then
    ns.print('"' .. name .. '" fits several skipped zones: ' .. table.concat(fits, ", ") .. ". Type more of the name.")
  else
    ns.print('"' .. name .. '" is not a skipped zone. /tl unskipzone lists them.')
  end
end

function ns.Slash.run(msg)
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
  elseif cmd == "skipstep" then
    ns.App:skipStep()
  elseif cmd == "skipzone" then
    ns.Slash.skipZone(ns.Util.trim(rest or ""))
  elseif cmd == "unskipzone" then
    ns.Slash.unskipZone(ns.Util.trim(rest or ""))
  elseif cmd == "unskip" then
    local n = tonumber(rest)
    if n then
      local list = ns.App:skipList()
      if list[n] then
        ns.App:unskipEntry(list[n])
      else
        ns.print("No skipped entry " .. n .. ". /tl skipped lists them.")
      end
    else
      ns.App:unskip()
    end
  elseif cmd == "undo" then
    ns.App:undo()
  elseif cmd == "skipped" then
    local list = ns.App:skipList()
    if #list == 0 then
      ns.print("Nothing skipped.")
    end
    for i = 1, #list do
      ns.print(string.format("  %d. %s", i, tostring(list[i].title)))
    end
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
  elseif cmd == "minimap" then
    local on = not ns.Settings.get("showMinimap")
    ns.Settings.set("showMinimap", on)
    ns.print(on and "Minimap button on." or "Minimap button off.")
  elseif cmd == "where" then
    local mapID = ns.Compat.bestMapForPlayer()
    local x, y = ns.Compat.playerMapXY(mapID)
    x, y = ns.Util.toPercent(x, y)
    local name = ns.Compat.mapName(mapID) or "?"
    ns.print(string.format("%s (%s)  %.1f, %.1f", name, tostring(mapID), x or 0, y or 0))
  elseif cmd == "guide" then
    rest = ns.Util.trim(rest or "")
    if rest == "" then
      local list = ns.Registry.list()
      local cur = ns.Progress.getGuideId()
      local locked = ns.Progress.isGuideLocked()
      ns.print(locked and "Guide is locked. /tl guide auto to unlock." or "Guide auto-picks by faction and level.")
      for i = 1, #list do
        local mark = list[i].id == cur and "*" or " "
        local band = ""
        if list[i].minLevel or list[i].maxLevel then
          band = " [" .. tostring(list[i].minLevel or 1) .. "-" .. tostring(list[i].maxLevel or 60) .. "]"
        end
        ns.print(mark .. " " .. list[i].id .. " — " .. list[i].title .. band)
      end
    elseif rest == "auto" then
      ns.Progress.setGuideId(nil, false)
      local world = ns.lastWorld or ns.Snapshot.capture(nil)
      local g = ns.Registry.pickDefault(world)
      if g then
        ns.Progress.setGuideId(g.id, false)
        ns.print("Auto: " .. g.title)
      else
        ns.print("No matching guide.")
      end
      ns.App:resync("guide")
    else
      local g = ns.Registry.get(rest)
      if not g then
        ns.print("Unknown guide " .. rest)
        return
      end
      ns.Progress.setGuideId(g.id, true)
      ns.print("Guide locked: " .. g.title .. "  (/tl guide auto to unlock)")
      ns.App:resync("guide")
    end
  elseif cmd == "reset" then
    ns.App:resetGuide()
  elseif cmd == "debug" then
    ns.debug = not ns.debug
    ns.print("Debug " .. (ns.debug and "on" or "off"))
  elseif cmd == "why" then
    local result = ns.App and ns.App:resolve("why")
    local zoneLine = ns.Planner and ns.Planner.zoneSkipWhy(result and result.zoneSkips)
    local whyList = result and result.whyList
    if (not whyList or #whyList == 0) and ns.Planner and ns.lastWorld then
      local guide = ns.App and ns.App:activeGuide()
      if guide then
        local planned = ns.Planner.plan(guide, ns.lastWorld, ns.Progress.forGuide(guide.id))
        whyList = planned and planned.whyList
        if planned and planned.whyPick and (not result or not result.whyPick) then
          result = planned
        end
      end
    end
    if result and result.whyPick and result.whyPick ~= "" then
      ns.print(result.whyPick)
    end
    if zoneLine then
      ns.print(zoneLine)
    end
    -- Pickups set aside because the giver opened no window at all.
    local emptyLines = ns.Availability and ns.Availability.formatNoDialogue
      and ns.Availability.formatNoDialogue() or {}
    for i = 1, #emptyLines do
      ns.print(emptyLines[i])
    end
    local lines = ns.Planner and ns.Planner.formatWhy(whyList) or { "Planner is not loaded." }
    ns.print("why (top " .. tostring(#lines) .. "):")
    for i = 1, #lines do
      ns.print(lines[i])
    end
    local later = result and result.later
    if (not later or #later == 0) and ns.Planner and ns.lastWorld then
      local guide = ns.App and ns.App:activeGuide()
      if guide then
        local planned = ns.Planner.plan(guide, ns.lastWorld, ns.Progress.forGuide(guide.id))
        later = planned and planned.later
      end
    end
    -- Guide pickups the quest DB's prerequisites are holding back.
    local waitGuide = ns.App and ns.App:activeGuide()
    local waitProgress = waitGuide and ns.Progress.forGuide(waitGuide.id)
    local waitLines = ns.Planner and ns.Planner.formatPrereqWaits
      and ns.Planner.formatPrereqWaits(waitGuide, ns.lastWorld, waitProgress) or {}
    for i = 1, #waitLines do
      ns.print(waitLines[i])
    end
    local laterLines = ns.Planner and ns.Planner.formatLater and ns.Planner.formatLater(later) or {}
    for i = 1, #laterLines do
      ns.print(laterLines[i])
    end
    if ns.Planner and ns.Planner.availReport and ns.lastWorld then
      local g = ns.App and ns.App.activeGuide and ns.App:activeGuide(ns.lastWorld)
      local report = ns.Planner.availReport(ns.lastWorld, result, g and ns.Progress.forGuide(g.id) or nil)
      local n = report and report.excluded and #report.excluded or 0
      if n > 0 then
        ns.print(n .. " nearby pickups excluded. /tl avail for reasons.")
      end
    end
  elseif cmd == "avail" or cmd == "available" then
    local result = ns.App and ns.App:resolve("avail")
    local world = ns.lastWorld
    if not world then
      ns.print("No player snapshot yet.")
      return
    end
    if not ns.Planner or not ns.Planner.availReport then
      ns.print("Planner is not loaded.")
      return
    end
    local g = ns.App and ns.App.activeGuide and ns.App:activeGuide(world)
    local report = ns.Planner.availReport(world, result, g and ns.Progress.forGuide(g.id) or nil)
    local lines = ns.Planner.formatAvail(report)
    for i = 1, #lines do
      ns.print(lines[i])
    end
  elseif cmd == "addons" then
    local verb, feature = (rest or ""):lower():match("^(%S*)%s*(%S*)")
    if verb == "mute" then
      ns.Settings.set("coexistMuted", true)
      ns.print("Login note about other addons hidden.")
      return
    elseif (verb == "off" or verb == "on") and ns.Coexist.FEATURES[feature] then
      ns.Coexist.setFeature(feature, verb == "on")
      ns.print("TrueLevel " .. ns.Coexist.FEATURES[feature].label .. ": " .. verb)
      ns.App:resolve("settings")
      return
    end
    local lines = ns.Coexist.report()
    for i = 1, #lines do
      ns.print(lines[i])
    end
  elseif cmd == "crowd" then
    local result = ns.App and ns.App:resolve("crowd") or ns.lastResult
    local lines = ns.Crowd.report(result, ns.Events and ns.Events.liveWorld and ns.Events.liveWorld() or ns.lastWorld)
    for i = 1, #lines do
      ns.print(lines[i])
    end
  elseif cmd == "timer" then
    -- 0.12.0 leveling timer: per-level table and session stats.
    if ns.Events and ns.Events.timerPoll then
      ns.Events.timerPoll()
    end
    ns.timerSession = ns.timerSession or ns.Timer.newSession()
    local verb = string.lower(ns.Util.trim(rest or ""))
    if verb == "reset" then
      ns.Timer.resetSession(ns.timerSession)
      if ns.UI and ns.UI.syncTimer then
        ns.UI:syncTimer()
      end
      ns.print("Session XP and rate cleared. Time per level is kept.")
      return
    elseif verb ~= "" then
      ns.print("Usage: /tl timer [reset]")
      return
    end
    local lines = ns.Timer.report(ns.timerSession, ns.Timer.db(ns.charDB or TrueLevelCharDB), ns.Compat.hasAFKCheck())
    for i = 1, #lines do
      ns.print(lines[i])
    end
  elseif cmd == "mount" then
    -- 0.17.5 mount savings: training, mount, gold now, gold/h, gold at 40.
    if not ns.Mount then
      return
    end
    if ns.Events and ns.Events.timerPoll then
      ns.Events.timerPoll()
    end
    local st = ns.Mount.refresh()
    if not st then
      ns.print("Mount savings: no character data yet.")
      return
    end
    local lines = ns.Mount.report(st, ns.Mount.db(ns.charDB or TrueLevelCharDB))
    for i = 1, #lines do
      ns.print(lines[i])
    end
  elseif cmd == "trainer" then
    -- 0.17.29: trainer API answers (window open) or the saved visit.
    if ns.Trainer and ns.Trainer.diagnose then
      local lines = ns.Trainer.diagnose()
      for i = 1, #lines do
        ns.print(lines[i])
      end
    end
  elseif cmd == "stats" then
    -- 0.17.0 suggestion log (Core/Stats.lua). Local only, never sent.
    local charDB = ns.charDB or TrueLevelCharDB
    if not charDB then
      ns.print("Stats are not loaded yet.")
      return
    end
    local db = ns.Stats.db(charDB)
    local verb = string.lower(ns.Util.trim(rest or ""))
    if verb == "reset" then
      ns.Stats.reset(db)
      ns.print("Suggestion log cleared.")
      return
    elseif verb ~= "" then
      ns.print("Usage: /tl stats [reset]")
      return
    end
    local lines = ns.Stats.lines(db)
    for i = 1, #lines do
      ns.print(lines[i])
    end
  elseif cmd == "blocked" then
    -- 0.17.1 blocked-action log (Core/Blocked.lua).
    local db = ns.accountDB or TrueLevelAccountDB
    local verb = string.lower(ns.Util.trim(rest or ""))
    if verb == "clear" then
      ns.Blocked.clear(db)
      ns.print("Blocked-call log cleared.")
      return
    elseif verb ~= "" then
      ns.print("Usage: /tl blocked [clear]")
      return
    end
    local lines = ns.Blocked.lines(db)
    for i = 1, #lines do
      ns.print(lines[i])
    end
  elseif cmd == "cleanup" then
    -- 0.17.4 Log cleanup panel (UI/Cleanup.lua): suggestions only.
    if ns.CleanupUI then
      ns.CleanupUI:toggle()
    end
  elseif cmd == "vendor" then
    -- 0.13.0 vendor stops: live state, read through Compat.
    local world = ns.lastWorld
    local lines = ns.Vendor.report(ns.Vendor.readState(true), (world and world.class) or ns.Compat.playerClass())
    for i = 1, #lines do
      ns.print(lines[i])
    end
  elseif cmd == "target" or cmd == "targets" then
    -- 0.15.0 target list; "macro" creates or updates the TLTarget macro.
    local result = ns.App and ns.App:resolve("target") or ns.lastResult
    local list = result and result.targets or {}
    local verb = string.lower(ns.Util.trim(rest or ""))
    if verb == "macro" then
      local _, msg = ns.Targeting.writeMacro(list)
      ns.print(msg)
      return
    elseif verb ~= "" then
      ns.print("Usage: /tl target [macro]")
      return
    end
    local lines = ns.Targeting.report(list)
    for i = 1, #lines do
      ns.print(lines[i])
    end
  elseif cmd == "party" then
    local lines = ns.Party.report()
    for i = 1, #lines do
      ns.print(lines[i])
    end
  elseif cmd == "perf" then
    -- 0.16.3: one instrumented resolve; everything is restored afterwards.
    -- 0.16.5: /tl perf [n | chat | clear]; results go to TrueLevelAccountDB.perfLog.
    local lines = ns.Perf.command(rest)
    for i = 1, #lines do
      ns.print(lines[i])
    end
  elseif cmd == "mapbounds" then
    -- Saved to TrueLevelAccountDB.mapBoundsCapture; tools/ingest_mapbounds.lua writes the rows.
    local lines = ns.MapCapture.command(rest)
    for i = 1, #lines do
      ns.print(lines[i])
    end
  elseif cmd == "apicheck" then
    local lines = ns.Compat.apiReport()
    for i = 1, #lines do
      ns.print(lines[i])
    end
  elseif cmd == "probe" then
    local lines = ns.Slash.probeLines()
    for i = 1, #lines do
      ns.print(lines[i])
    end
  elseif cmd == "arrowdebug" then
    local lines
    if ns.Arrow and ns.Arrow.debugLines then
      lines = ns.Arrow:debugLines()
    end
    if not lines then
      ns.print("Arrow is not loaded.")
      return
    end
    for i = 1, #lines do
      ns.print(lines[i])
    end
  elseif cmd == "recorder" then
    rest = ns.Util.trim(rest or "")
    if rest == "on" or rest == "off" then
      ns.Recorder.setEnabled(rest == "on")
    elseif rest ~= "" then
      ns.print("Usage: /tl recorder [on|off]")
      return
    end
    ns.print(ns.Recorder.statusLine())
    ns.print("SavedVariables: WTF\\Account\\<ACCOUNT>\\SavedVariables\\TrueLevel.lua  (nothing is uploaded)")
  elseif cmd == "export" then
    if ns.Recorder.showExport then
      ns.Recorder.showExport()
    else
      local s = ns.Recorder.encode()
      ns.print(ns.Recorder.statusLine())
      if #s < 220 then
        ns.print(s)
      else
        ns.print("Export is " .. #s .. " bytes. Copy from SavedVariables TrueLevel.lua (recorder table). Nothing is sent anywhere.")
      end
    end
  elseif cmd == "news" then
    ns.News.recent(3)
  elseif cmd == "profile" then
    ns.Slash.profile(rest)
  else
    printHelp()
  end
end

-- 0.17.36 /tl profile export | import (Core/Profile.lua). The paste goes in
-- a dialog box, because a chat line stops near 255 characters.
function ns.Slash.profile(rest)
  local sub = string.lower(ns.Util.trim(rest or ""))
  local R = ns.Recorder
  if sub == "export" then
    local s = ns.Profile.export()
    ns.print("Profile: settings (not the window position) and this character's skipped quests. Copy the string, then /tl profile import on the other PC.")
    if not (R.showTextDialog and R.showTextDialog("TrueLevel profile export", s)) then
      ns.print(s)
    end
  elseif sub == "import" then
    local function run(text)
      local ok, msg, automation = ns.Profile.import(text)
      ns.print(msg)
      for i = 1, #(automation or {}) do
        ns.print(automation[i])
      end
      return ok
    end
    local shown = R.showTextDialog and R.showTextDialog("TrueLevel profile import: paste with Ctrl+V, then Import", "",
      { label = "Import", run = run, maxLetters = ns.Profile.MAX_LENGTH })
    if not shown then
      ns.print("The import box needs the game UI.")
    end
  else
    ns.print("Usage: /tl profile export | import")
  end
end

SlashCmdList["TRUELEVEL"] = ns.Slash.run
