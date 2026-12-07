--[[
  Target list and quest-mob marking (0.15.0). No UI types.

  - Target list: the objective creatures (kill targets and loot-drop
    sources) of the current step, plus the Next step when it is a kill /
    loot step in the same zone. Filtered by the same mob-level rule as the
    area circles (Areas.levelCap: player level + "Max mob level above you";
    an unknown level always fits; when none fit, only the easiest one),
    lowest level first, at most MAX_NAMES, one entry per name.
  - Macrotext for the secure Target button and the TLTarget macro, capped
    at MACRO_MAX characters.
  - The mark decision for a targeted or moused-over unit.
  - A small combat queue: secure attributes change only out of combat, so
    a wish made in combat waits for PLAYER_REGEN_ENABLED.

  Every WoW read goes through Core/Compat.lua.
]]

local ns = TrueLevel
local Targeting = {}
ns.Targeting = Targeting

Targeting.MAX_NAMES = 4
Targeting.MACRO_MAX = 255
Targeting.MACRO_NAME = "TLTarget"
Targeting.CLEAR_LINE = "/cleartarget [dead]"
Targeting.DEFAULT_ICON = 8 -- skull

-- Raid target icons 1..8, in the client's order.
Targeting.ICON_NAMES = { "Star", "Circle", "Diamond", "Triangle", "Moon", "Square", "Cross", "Skull" }

function Targeting.clampIcon(v)
  v = tonumber(v)
  if not v then
    return Targeting.DEFAULT_ICON
  end
  v = math.floor(v)
  if v < 1 or v > 8 then
    return Targeting.DEFAULT_ICON
  end
  return v
end

function Targeting.iconName(v)
  return Targeting.ICON_NAMES[Targeting.clampIcon(v)]
end

-- A step whose objective is killing or looting creatures.
function Targeting.isKillLootStep(step)
  if not step or step.kind ~= "complete" or not step.quest then
    return false
  end
  local QD = ns.QuestDB
  return QD and QD.isKillLootObjective and QD.isKillLootObjective(step.quest) and true or false
end

-- { {name=, level=, npc=}, ... } for every objective creature of a quest
-- that has a name in the DB. level is nil when unknown.
function Targeting.candidatesForQuest(questId)
  local QD = ns.QuestDB
  local N = ns._QD and ns._QD.N
  local out = {}
  if not questId or not QD or not QD.objectiveCreatures or not N then
    return out
  end
  local ids = QD.objectiveCreatures(questId)
  for i = 1, #ids do
    local row = N[ids[i]]
    local name = row and row[1]
    if type(name) == "string" and name ~= "" then
      out[#out + 1] = { name = name, level = QD.mobLevel and QD.mobLevel(ids[i]) or nil, npc = ids[i] }
    end
  end
  return out
end

local function lowerFirst(a, b)
  return (a.level or 0) < (b.level or 0)
end

-- Stable lowest-level-first sort (insertion sort keeps DB order on ties).
local function sortByLevel(list)
  for i = 2, #list do
    local v, j = list[i], i - 1
    while j >= 1 and lowerFirst(v, list[j]) do
      list[j + 1] = list[j]
      j = j - 1
    end
    list[j + 1] = v
  end
  return list
end

-- The area-circle level rule applied to one step's creatures: keep those
-- at or below cap (unknown level fits); none fit means only the easiest.
-- cap nil means no filter.
function Targeting.fitCandidates(cands, cap)
  if not cap or #cands == 0 then
    return cands
  end
  local fit = {}
  for i = 1, #cands do
    local lv = cands[i].level
    if not lv or lv <= cap then
      fit[#fit + 1] = cands[i]
    end
  end
  if #fit > 0 then
    return fit
  end
  local low = cands[1]
  for i = 2, #cands do
    if lowerFirst(cands[i], low) then
      low = cands[i]
    end
  end
  return { low }
end

-- Merge per-step lists: one entry per name (the lowest level seen), lowest
-- level first, at most maxN.
function Targeting.select(stepLists, cap, maxN)
  maxN = maxN or Targeting.MAX_NAMES
  local byName, merged = {}, {}
  for s = 1, #stepLists do
    local fit = Targeting.fitCandidates(stepLists[s], cap)
    for i = 1, #fit do
      local c = fit[i]
      local have = byName[c.name]
      if not have then
        local e = { name = c.name, level = c.level, npc = c.npc }
        byName[c.name] = e
        merged[#merged + 1] = e
      elseif c.level and (not have.level or c.level < have.level) then
        have.level, have.npc = c.level, c.npc
      end
    end
  end
  sortByLevel(merged)
  local out = {}
  for i = 1, math.min(maxN, #merged) do
    out[i] = merged[i]
  end
  return out
end

local function stepMap(step)
  return step and step.where and step.where.mapID or nil
end

-- The resolved result's target list. Next counts only when it is a kill /
-- loot step on the current step's map (the player's map when the current
-- step has none).
function Targeting.list(result, world)
  if not result or result.done or not result.current then
    return {}
  end
  local lists = {}
  local cur = result.current
  if Targeting.isKillLootStep(cur) then
    lists[#lists + 1] = Targeting.candidatesForQuest(cur.quest)
  end
  local nxt = result.next
  if nxt and nxt ~= cur and Targeting.isKillLootStep(nxt) and nxt.quest ~= cur.quest then
    local here = stepMap(cur) or (world and world.mapID)
    local there = stepMap(nxt)
    if here and there and here == there then
      lists[#lists + 1] = Targeting.candidatesForQuest(nxt.quest)
    end
  end
  if #lists == 0 then
    return {}
  end
  local cap = ns.Areas and ns.Areas.levelCap and ns.Areas.levelCap(world) or nil
  return Targeting.select(lists, cap, Targeting.MAX_NAMES)
end

function Targeting.names(list)
  local out = {}
  for i = 1, #(list or {}) do
    out[i] = list[i].name
  end
  return out
end

-- "Targets: A, B" or nil for an empty list.
function Targeting.line(list)
  local names = Targeting.names(list)
  if #names == 0 then
    return nil
  end
  return "Targets: " .. table.concat(names, ", ")
end

-- A name safe for one macro line: no line breaks or control characters.
local function macroSafe(name)
  if type(name) ~= "string" then
    return nil
  end
  name = name:gsub("[%c]", ""):gsub("^%s+", ""):gsub("%s+$", "")
  if name == "" then
    return nil
  end
  return name
end

-- "/cleartarget [dead]" then one "/targetexact <name>" per name. Names are
-- in priority order (first = most wanted); each /targetexact that finds a
-- unit replaces the target, so the lines are written lowest priority
-- first and the most wanted name runs last. Names that would push the
-- text past maxLen (default 255) are dropped from the low-priority end.
-- Returns the text ("" for no names) and the names it holds.
function Targeting.macrotext(names, maxLen)
  maxLen = maxLen or Targeting.MACRO_MAX
  local kept = {}
  local len = #Targeting.CLEAR_LINE
  for i = 1, #(names or {}) do
    local n = macroSafe(names[i])
    if n then
      local line = "/targetexact " .. n
      if len + 1 + #line <= maxLen then
        kept[#kept + 1] = n
        len = len + 1 + #line
      end
    end
  end
  if #kept == 0 then
    return "", kept
  end
  local lines = { Targeting.CLEAR_LINE }
  for i = #kept, 1, -1 do
    lines[#lines + 1] = "/targetexact " .. kept[i]
  end
  return table.concat(lines, "\n"), kept
end

-- Set of listed names for marking.
function Targeting.nameSet(list)
  local set = {}
  for i = 1, #(list or {}) do
    set[list[i].name] = true
  end
  return set
end

--[[
  Mark decision. info fields (each read through Compat, nil = unknown):
    name       plain name, nil when secret or unreadable
    isPlayer, isDead, tapDenied   true / false / nil
    icon       0 for no raid icon, 1..8 for an icon, nil unknown
    role       "solo", "lead", "assist", "member", or nil unknown
  Returns mark (bool), reason.
]]
function Targeting.shouldMark(info, set, enabled)
  if enabled == false then
    return false, "off"
  end
  if not info or not info.name then
    return false, "no readable name"
  end
  if not set or not set[info.name] then
    return false, "not listed"
  end
  if info.isPlayer == true then
    return false, "player"
  end
  if info.isDead == true then
    return false, "dead"
  end
  if info.icon == nil then
    return false, "icon unknown"
  end
  if info.icon ~= 0 then
    return false, "already marked"
  end
  if info.tapDenied ~= false then
    return false, info.tapDenied and "tapped by others" or "tap unknown"
  end
  if info.role ~= "solo" and info.role ~= "lead" and info.role ~= "assist" then
    return false, "group: not leader or assist"
  end
  return true, "mark"
end

function Targeting.readUnit(unit)
  local C = ns.Compat
  if not C or not unit or C.unitExists(unit) ~= true then
    return nil
  end
  return {
    name = C.unitName(unit),
    isPlayer = C.unitIsPlayer(unit),
    isDead = C.unitIsDead(unit),
    tapDenied = C.unitIsTapDenied(unit),
    icon = C.raidTargetIndex(unit),
    role = C.groupRole(),
  }
end

-- Event hook (target / mouseover). Returns true when a mark was set.
function Targeting.markUnit(unit, list)
  local enabled = ns.Settings and ns.Settings.get("markTargets")
  if enabled == false or not list or #list == 0 then
    return false
  end
  local info = Targeting.readUnit(unit)
  local ok = Targeting.shouldMark(info, Targeting.nameSet(list), enabled ~= false)
  if not ok then
    return false
  end
  local icon = Targeting.clampIcon(ns.Settings and ns.Settings.get("markIcon"))
  return ns.Compat.setRaidTarget(unit, icon) and true or false
end

--[[
  Combat queue for the secure button. A wish is { text = macrotext,
  show = bool }. request returns the wish to apply now, or nil when it is
  already applied or was queued (locked = in combat lockdown). flush
  returns the queued wish once lockdown ends. The caller reports a
  successful apply with Targeting.applied.
]]
function Targeting.newQueue()
  return { applied = nil, pending = nil }
end

local function sameWish(a, b)
  return a and b and a.text == b.text and a.show == b.show
end

function Targeting.request(q, wish, locked)
  if sameWish(wish, q.applied) then
    q.pending = nil
    return nil
  end
  if locked then
    q.pending = wish
    return nil
  end
  q.pending = nil
  return wish
end

function Targeting.flush(q, locked)
  if locked or not q.pending then
    return nil
  end
  local wish = q.pending
  q.pending = nil
  if sameWish(wish, q.applied) then
    return nil
  end
  return wish
end

function Targeting.applied(q, wish)
  q.applied = wish
end

-- Per-character macro plan: "edit" (index known), "create" (a free
-- character slot) or "full". numChar / maxChar from GetNumMacros and
-- MAX_CHARACTER_MACROS.
function Targeting.macroPlan(index, numChar, maxChar)
  if index and index > 0 then
    return "edit"
  end
  if numChar and maxChar and numChar < maxChar then
    return "create"
  end
  return "full"
end

-- /tl target macro: create or update the TLTarget macro. Out of combat only.
-- Returns ok, message.
function Targeting.writeMacro(list)
  local C = ns.Compat
  if C.inCombatLockdown() then
    return false, "Not in combat. Try again after combat."
  end
  local text = Targeting.macrotext(Targeting.names(list))
  if text == "" then
    return false, "No targets for this step, macro not changed."
  end
  local index = C.macroIndexByName(Targeting.MACRO_NAME)
  local numChar, maxChar = C.characterMacroSlots()
  local plan = Targeting.macroPlan(index, numChar, maxChar)
  if plan == "edit" then
    if C.editMacro(index, Targeting.MACRO_NAME, text) then
      return true, "Updated macro " .. Targeting.MACRO_NAME .. "."
    end
    return false, "Could not edit macro " .. Targeting.MACRO_NAME .. "."
  elseif plan == "create" then
    if C.createMacro(Targeting.MACRO_NAME, text, true) then
      return true, "Created character macro " .. Targeting.MACRO_NAME .. " (drag it from /macro)."
    end
    return false, "Could not create macro " .. Targeting.MACRO_NAME .. "."
  end
  return false, "No free character macro slot (or the macro API is missing)."
end

-- /tl target lines.
function Targeting.report(list)
  local lines = {}
  local names = Targeting.names(list)
  if #names == 0 then
    lines[1] = "Targets: none for this step."
  else
    for i = 1, #list do
      lines[#lines + 1] = string.format("  %d. %s%s", i, list[i].name, list[i].level and (" (level " .. list[i].level .. ")") or "")
    end
    table.insert(lines, 1, "Targets (lowest level first):")
  end
  local mark = ns.Settings and ns.Settings.get("markTargets")
  lines[#lines + 1] = "Mark quest mobs: " .. ((mark == false) and "off" or ("on, " .. Targeting.iconName(ns.Settings and ns.Settings.get("markIcon"))))
  lines[#lines + 1] = "/tl target macro creates or updates the " .. Targeting.MACRO_NAME .. " character macro."
  return lines
end
