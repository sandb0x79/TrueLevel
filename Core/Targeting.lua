--[[
  Target list for the Target button and TLTarget macro (0.15.0). No UI types.

  - Target list: the objective creatures (kill targets and loot-drop
    sources) of the current step, plus the Next step when it is a kill /
    loot step in the same zone. Filtered by the same mob-level rule as the
    area circles (Areas.levelCap: player level + "Max mob level above you";
    an unknown level always fits; when none fit, only the easiest one),
    at most MAX_NAMES, one entry per name. The current step's creatures
    always come first (on-map first, then lowest level); the Next step's
    only fill the slots left over (0.16.11).
  - Macrotext for the secure Target button and the TLTarget macro, capped
    at MACRO_MAX characters.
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

-- A step whose objective is killing or looting creatures.
function Targeting.isKillLootStep(step)
  if not step or step.kind ~= "complete" or not step.quest then
    return false
  end
  local QD = ns.QuestDB
  return QD and QD.isKillLootObjective and QD.isKillLootObjective(step.quest) and true or false
end

-- Which live objectives are the DB's item objectives (row[19], in log
-- order), as a set of log indexes. Normally the ones typed "item". When
-- that count does not match the DB list, the client typed an item
-- objective otherwise (A Noble Brew, 335: Tear of Tilloa and Musquash
-- Root are both looted from objects; with them not typed "item" the
-- finished Tear's object kept the arrow in Duskwood). Then, if the DB lists no
-- direct object objectives (row[18]): with no creatures either (items
-- only) and as many log objectives as items, all of them are the items;
-- else every objective not typed kill or exploration counts as an item,
-- provided that count matches. Anything else: only the "item" typed
-- ones, as before.
function Targeting.itemObjectives(objs, row)
  local byType, other = {}, {}
  for i = 1, #objs do
    local t = objs[i].type
    if t == "item" then
      byType[i] = true
      byType.n = (byType.n or 0) + 1
    end
    if t ~= "monster" and t ~= "event" then
      other[i] = true
      other.n = (other.n or 0) + 1
    end
  end
  local itemIds = row and type(row[19]) == "table" and row[19] or nil
  local directObjects = row and type(row[18]) == "table" and row[18][1] ~= nil
  local kills = row and type(row[17]) == "table" and row[17][1] ~= nil
  if itemIds and (byType.n or 0) ~= #itemIds and not directObjects then
    if not kills and #objs == #itemIds then
      -- The DB lists items only and the log has as many objectives.
      local all = {}
      for i = 1, #objs do
        all[i] = true
      end
      return all
    end
    if (other.n or 0) == #itemIds then
      other.n = nil
      return other
    end
  end
  byType.n = nil
  return byType
end

-- Which creature groups still matter, from the live quest log:
-- { kill = bool, drop = bool }, or nil when the log is unknown (keep all).
-- An objective with no type counts for both groups. Same finished /
-- count rule as Engine.objectivesOpen.
function Targeting.openWant(world, questId)
  local q = world and world.onQuest and questId and world.onQuest[questId]
  if not q then
    return nil
  end
  if q.complete then
    return { kill = false, drop = false }
  end
  local objs = q.objectives
  if type(objs) ~= "table" or #objs == 0 then
    return nil
  end
  local want = { kill = false, drop = false }
  -- 0.17.14: item objectives in log order line up with the DB item list
  -- (q[19]). When the counts agree, want.items is the set of item ids
  -- still open, so a looted tablet or a finished drop stops drawing the
  -- arrow, the pins and the Targets line.
  local row = ns.QuestDB and ns.QuestDB.row and ns.QuestDB.row(questId)
  local itemIds = row and type(row[19]) == "table" and row[19] or nil
  local isItem = Targeting.itemObjectives(objs, row)
  local items, itemSeen = {}, 0
  local monsters = {}
  local otherOpen = false
  for i = 1, #objs do
    local o = objs[i]
    local open = not o.finished
    if not open and o.numRequired and o.numFulfilled and o.numFulfilled < o.numRequired then
      open = true
    end
    if o.type == "monster" and not isItem[i] then
      monsters[#monsters + 1] = { open = open, text = o.text }
    end
    if isItem[i] then
      itemSeen = itemSeen + 1
      if open and itemIds and itemIds[itemSeen] then
        items[itemIds[itemSeen]] = true
      end
    end
    if open then
      if isItem[i] then
        want.drop = true
      elseif o.type == "monster" then
        want.kill = true
      else
        want.kill, want.drop = true, true
        otherOpen = true
      end
    end
  end
  if itemIds and itemSeen == #itemIds then
    want.items = items
  end
  -- An open event, object or untyped objective can be about any kill
  -- creature (want.kill above), so the per-creature cut only applies when
  -- every open objective is a monster or an item one.
  if not otherOpen then
    want.mobs = Targeting.openMobs(row and row[17], monsters)
  end
  return want
end

-- The creature name of npcId, or nil.
local function npcName(npcId)
  local N = ns._QD and ns._QD.N
  local row = N and N[npcId]
  local name = row and row[1]
  if type(name) == "string" and name ~= "" then
    return name
  end
  return nil
end

-- 0.17.43: the set of kill creatures (q[17]) still open, from the log's
-- monster objectives ({ open =, text = }, in log order), or nil when the
-- log cannot say which is which (every creature then counts as open).
-- Protect the Frontier (52): with "Prowler slain: 8/8" done, only the
-- Young Forest Bear is left, so the Prowler drops from the Targets line,
-- the "in view" notice and the arrow's spots.
--   1. By name: each objective names the creature whose name its text
--      contains (the longest, so "Young Prowler" beats "Prowler"). When
--      every objective names one, a creature is open when an open
--      objective names it, or when no objective names it (unknown, kept).
--   2. Else by order, as items do: when the counts agree, the i-th monster
--      objective is the i-th creature of q[17].
--   3. Else nil.
function Targeting.openMobs(killIds, monsters)
  if type(killIds) ~= "table" or #killIds == 0 or #monsters == 0 then
    return nil
  end
  local named, openSet, allNamed = {}, {}, true
  for m = 1, #monsters do
    local text = monsters[m].text
    local best, bestLen = nil, 0
    if type(text) == "string" then
      for k = 1, #killIds do
        local name = npcName(killIds[k])
        if name and #name > bestLen and text:find(name, 1, true) then
          best, bestLen = killIds[k], #name
        end
      end
    end
    if not best then
      allNamed = false
      break
    end
    named[best] = true
    if monsters[m].open then
      openSet[best] = true
    end
  end
  if allNamed then
    for k = 1, #killIds do
      if not named[killIds[k]] then
        openSet[killIds[k]] = true
      end
    end
    return openSet
  end
  if #monsters ~= #killIds then
    return nil
  end
  local byOrder = {}
  for k = 1, #killIds do
    if monsters[k].open then
      byOrder[killIds[k]] = true
    end
  end
  return byOrder
end

-- True when npcId's kill objective is still open under want (openWant).
-- Unknown (no want, or no per-creature set) counts as open.
function Targeting.mobOpen(want, npcId)
  if not want or type(want.mobs) ~= "table" then
    return true
  end
  return want.mobs[npcId] == true
end

-- True when itemId's objective is still open under want (openWant).
-- Unknown (no want, or no per-item set) counts as open.
function Targeting.itemOpen(want, itemId)
  if not want or type(want.items) ~= "table" then
    return true
  end
  return want.items[itemId] == true
end

-- { {name=, level=, npc=, far=}, ... } for every creature of a quest's
-- still-open objectives that has a name in the DB. level is nil when
-- unknown; far is true when the creature has no spawn on world.mapID (or
-- in the quest's area circles). world is optional: without it nothing is
-- filtered and nothing is far.
-- opts (optional): { knownLog = true } returns nothing unless the quest is
-- in the log with readable objectives; { specificDrops = true } leaves
-- out world drops (QuestDB.GENERIC_DROP_SOURCES or more sources).
function Targeting.candidatesForQuest(questId, world, opts)
  local QD = ns.QuestDB
  local N = ns._QD and ns._QD.N
  local out = {}
  if not questId or not QD or not QD.objectiveCreatures or not N then
    return out
  end
  local want = Targeting.openWant(world, questId)
  if opts and opts.knownLog and not want then
    return out
  end
  if want and opts and opts.specificDrops then
    want.specificDrops = true
  end
  local ids = QD.objectiveCreatures(questId, want)
  local here = world and world.mapID
  for i = 1, #ids do
    local row = N[ids[i]]
    local name = row and row[1]
    if type(name) == "string" and name ~= "" then
      local far = nil
      if here and QD.spawnsHere and not QD.spawnsHere(ids[i], questId, here) then
        far = true
      end
      out[#out + 1] = { name = name, level = QD.mobLevel and QD.mobLevel(ids[i]) or nil, npc = ids[i], far = far }
    end
  end
  return out
end

local function lowerFirst(a, b)
  return (a.level or 0) < (b.level or 0)
end

-- Ranking: creatures spawning on the player's map first, then lowest level.
local function ranksBefore(a, b)
  if (a.far and true or false) ~= (b.far and true or false) then
    return not a.far
  end
  return lowerFirst(a, b)
end

-- Stable sort by ranksBefore (insertion sort keeps DB order on ties).
local function sortByLevel(list)
  for i = 2, #list do
    local v, j = list[i], i - 1
    while j >= 1 and ranksBefore(v, list[j]) do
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

-- Merge per-step lists in step order (current step first): each step's
-- names are ranked on their own (on-map first, then lowest level) and a
-- later step only fills the slots left over, so the Next step can never
-- push the current step's creatures out (0.16.11). One entry per name: a
-- name already listed by an earlier step keeps its place there (taking
-- the lowest level seen). At most maxN.
function Targeting.select(stepLists, cap, maxN)
  maxN = maxN or Targeting.MAX_NAMES
  local byName, out = {}, {}
  for s = 1, #stepLists do
    local group = {}
    local fit = Targeting.fitCandidates(stepLists[s], cap)
    for i = 1, #fit do
      local c = fit[i]
      local have = byName[c.name]
      if not have then
        local e = { name = c.name, level = c.level, npc = c.npc, far = c.far }
        byName[c.name] = e
        group[#group + 1] = e
      else
        if c.level and (not have.level or c.level < have.level) then
          have.level, have.npc = c.level, c.npc
        end
        if not c.far then
          have.far = nil
        end
      end
    end
    sortByLevel(group)
    for i = 1, #group do
      if #out >= maxN then
        return out
      end
      out[#out + 1] = group[i]
    end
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
    lists[#lists + 1] = Targeting.candidatesForQuest(cur.quest, world)
  end
  local nxt = result.next
  if nxt and nxt ~= cur and Targeting.isKillLootStep(nxt) and nxt.quest ~= cur.quest then
    local here = stepMap(cur) or (world and world.mapID)
    local there = stepMap(nxt)
    if here and there and here == there then
      lists[#lists + 1] = Targeting.candidatesForQuest(nxt.quest, world)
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

-- The window's "Targets: A, B, C  +N" row is Display.targetsHint (0.17.12).

-- A name safe for one macro line. A name with ";" or "[" (macro syntax) or
-- a control character such as a line break is skipped, not repaired.
local function macroSafe(name)
  if type(name) ~= "string" or name:find("[;%[%c]") then
    return nil
  end
  name = name:gsub("^%s+", ""):gsub("%s+$", "")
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

-- Per-character macro plan: "edit" (index known and in the per-character
-- range, above maxAccount), "create" (a free character slot) or "full". A
-- same-named account macro is left alone. numChar / maxChar from
-- GetNumMacros and MAX_CHARACTER_MACROS; maxAccount from MAX_ACCOUNT_MACROS.
function Targeting.macroPlan(index, numChar, maxChar, maxAccount)
  if index and index > (maxAccount or 120) then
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
  local plan = Targeting.macroPlan(index, numChar, maxChar, C.maxAccountMacros())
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
    table.insert(lines, 1, "Targets (current step first, then lowest level):")
  end
  lines[#lines + 1] = "/tl target macro creates or updates the " .. Targeting.MACRO_NAME .. " character macro."
  return lines
end
