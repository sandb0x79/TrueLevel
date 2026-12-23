--[[
  0.17.36 profile export and import: move a TrueLevel setup to another PC
  with no outside tools. /tl profile export shows a string, /tl profile
  import takes it back.

  String: "TLP1|" .. body .. "*" .. checksum
    body      records joined by ";", settings first, so the character after
              the "|" is always "s" (a WoW escape such as |c or |4 never
              starts the body)
    checksum  Adler-32 of body as 8 lowercase hex digits, so a truncated or
              edited paste is rejected
  Records:
    s<key>=b1 | b0        boolean setting
    s<key>=n<number>      number setting
    s<key>=t<text>        text setting, every byte outside [A-Za-z0-9._-]
                          written as %XX
    q<guideId>=<id>,<id>  the skipped quests of one guide
    z=<mapId>,<mapId>     the skipped zones (only when there are any)
    m<questId>=<reason>,<npc>,<level>,<via>   one not-offered mark

  Contents: TrueLevelAccountDB.settings minus Profile.EXCLUDED (machine
  specific), this character's skippedQuests per guide (each set goes back
  to its own guide), its skipped zones (TrueLevelCharDB.skippedZones) and
  its not-offered marks (TrueLevelCharDB.unavailable).

  Import is strict. decode() validates everything before anything changes:
  a bad prefix, checksum or record, a text value with "|" or a control
  byte, or more than MAX_SKIPS skips or MAX_MARKS marks fails the whole
  string. Inside a good string, unknown keys, values whose type differs
  from the default, quest ids missing from the quest DB, and guide ids and
  zones TrueLevel does not know are dropped and counted. apply() sends every
  setting through Settings.set (so clamps apply) and only ever adds skips
  and marks, never clears them. Import is refused in combat, and every
  automation setting it changes is printed with its old and new value.
]]

local ns = TrueLevel
local Profile = {}
ns.Profile = Profile

Profile.PREFIX = "TLP1|"

-- Settings that belong to one PC, not to the player. `point` is the guide
-- window's screen position, which depends on resolution and UI scale;
-- `hidden` is whether the window is shown on this PC right now.
Profile.EXCLUDED = {
  point = true,
  hidden = true,
}

-- Settings that make TrueLevel act for the player. An import prints each
-- one it changes, so a shared string cannot switch automation silently.
-- Every key starting with "auto" counts too (Profile.isAutomation).
Profile.AUTOMATION = {
  partySync = true,
  partyRouting = true,
  recorder = true,
  crowdAutoSwitch = true,
}

function Profile.isAutomation(key)
  return Profile.AUTOMATION[key] or string.find(key, "^auto") ~= nil
end

-- Quest ids on Forever stay well below this (9xxxx custom quests included).
Profile.MAX_QUEST_ID = 1000000
Profile.MAX_LENGTH = 200000
Profile.MAX_TEXT = 64
-- One import carries at most this many skipped quests (over all guides)
-- and this many not-offered marks; a bigger string is refused whole.
Profile.MAX_SKIPS = 2000
Profile.MAX_MARKS = 2000

-- Adler-32 written as two 4-digit halves: string.format("%x") truncates to
-- a 32-bit signed long on Windows Lua 5.1, so one 8-digit format can wrap.
function Profile.checksum(s)
  local a, b = 1, 0
  for i = 1, #s do
    a = (a + string.byte(s, i)) % 65521
    b = (b + a) % 65521
  end
  return string.format("%04x%04x", b, a)
end

local function escapeText(s)
  return (string.gsub(s, "[^%w%._%-]", function(c)
    return string.format("%%%02X", string.byte(c))
  end))
end

local function unescapeText(s)
  if not string.find(s, "^[%w%._%-%%]*$") then
    return nil
  end
  -- Every % must start a two-digit hex escape.
  if string.find((string.gsub(s, "%%%x%x", "")), "%%") then
    return nil
  end
  return (string.gsub(s, "%%(%x%x)", function(h)
    return string.char(tonumber(h, 16))
  end))
end

local function finiteNumber(s)
  local n = tonumber(s)
  if type(n) ~= "number" or n ~= n or n == math.huge or n == -math.huge then
    return nil
  end
  return n
end

-- A quest id is accepted only when it is a positive integer in range and
-- the quest DB has a row for it.
local function validQuestId(s)
  if not string.find(s, "^%d+$") or #s > 9 then
    return nil
  end
  local id = tonumber(s)
  if id < 1 or id > Profile.MAX_QUEST_ID or not ns.QuestDB.row(id) then
    return nil
  end
  return id
end

-- Text a profile can carry: short, with no "|" (a WoW escape) and no
-- control byte (below 32).
local function safeText(s)
  return #s <= Profile.MAX_TEXT and not string.find(s, "[%z\1-\31|]")
end

-- Guide ids the string can carry.
local function guideIdText(id)
  return type(id) == "string" and #id <= 64 and string.find(id, "^[%w_%-]+$") ~= nil
end

-- Guide ids an import accepts: a registered guide, or one of the quest DB
-- guides the Registry builds on demand (Registry.ensureSynthetic).
function Profile.knownGuide(id)
  if id == "db-alliance" or id == "db-horde" then
    return true
  end
  return ns.Registry ~= nil and ns.Registry.get(id) ~= nil
end

-- The keys a profile carries, with their default values: every account
-- setting except EXCLUDED and any table-valued one.
function Profile.defaults()
  local out = {}
  local d = ns.Progress.defaultsAccount().settings
  for k, v in pairs(d) do
    local t = type(v)
    if not Profile.EXCLUDED[k] and (t == "boolean" or t == "number" or t == "string") then
      out[k] = v
    end
  end
  return out
end

local function sortedKeys(t)
  local keys = {}
  for k in pairs(t) do
    keys[#keys + 1] = k
  end
  table.sort(keys, function(a, b)
    return tostring(a) < tostring(b)
  end)
  return keys
end

-- Reads a profile out of the saved tables. Returns
-- { settings = { key = value }, skips = { guideId = { questId = true } },
--   marks = { questId = { reason, npc, level, via } } }.
-- A saved value decode() would refuse (a NaN or infinite number, text with
-- "|" or a control byte, text too long) is exported as its default, so an
-- export is always importable.
function Profile.collect(accountDB, charDB)
  local defaults = Profile.defaults()
  local saved = accountDB and accountDB.settings or {}
  local data = { settings = {}, skips = {}, marks = {}, zones = {} }
  for zone, on in pairs(charDB and type(charDB.skippedZones) == "table" and charDB.skippedZones or {}) do
    if on and type(zone) == "number" then
      data.zones[zone] = true
    end
  end
  for k, def in pairs(defaults) do
    local v = saved[k]
    if type(v) ~= type(def) then
      v = def
    elseif type(v) == "number" and (v ~= v or v == math.huge or v == -math.huge) then
      v = def
    elseif type(v) == "string" and not safeText(v) then
      v = def
    end
    data.settings[k] = v
  end
  local guides = charDB and charDB.guides or {}
  for guideId, g in pairs(guides) do
    local set = {}
    for q, on in pairs(guideIdText(guideId) and type(g) == "table" and g.skippedQuests or {}) do
      if on and type(q) == "number" then
        set[q] = true
      end
    end
    if next(set) then
      data.skips[guideId] = set
    end
  end
  for q, row in pairs(charDB and charDB.unavailable or {}) do
    if type(q) == "number" and type(row) == "table" then
      data.marks[q] = {
        reason = row.reason or "not-offered",
        npc = tonumber(row.npc) or 0,
        level = tonumber(row.level) or 0,
        via = row.via,
      }
    end
  end
  return data
end

local function markField(s)
  s = tostring(s or "")
  if string.find(s, "^[%w%-]*$") and #s <= 32 then
    return s
  end
  return ""
end

function Profile.encode(data)
  local records = {}
  local settings = data.settings or {}
  local keys = sortedKeys(settings)
  for i = 1, #keys do
    local k, v = keys[i], settings[keys[i]]
    local t = type(v)
    if t == "boolean" then
      records[#records + 1] = "s" .. k .. "=b" .. (v and "1" or "0")
    elseif t == "number" then
      records[#records + 1] = "s" .. k .. "=n" .. tostring(v)
    elseif t == "string" then
      records[#records + 1] = "s" .. k .. "=t" .. escapeText(v)
    end
  end
  local guideIds = sortedKeys(data.skips or {})
  for i = 1, #guideIds do
    local ids = sortedKeys(data.skips[guideIds[i]])
    for j = 1, #ids do
      ids[j] = string.format("%d", ids[j])
    end
    if #ids > 0 then
      records[#records + 1] = "q" .. guideIds[i] .. "=" .. table.concat(ids, ",")
    end
  end
  local zones = sortedKeys(data.zones or {})
  if #zones > 0 then
    records[#records + 1] = "z=" .. table.concat(zones, ",")
  end
  local marks = sortedKeys(data.marks or {})
  for i = 1, #marks do
    local m = data.marks[marks[i]]
    local reason = markField(m.reason)
    if reason == "" then
      reason = "not-offered"
    end
    records[#records + 1] = string.format("m%d=%s,%d,%d,%s", marks[i], reason,
      math.max(0, math.floor(tonumber(m.npc) or 0)),
      math.max(0, math.floor(tonumber(m.level) or 0)),
      markField(m.via))
  end
  local body = table.concat(records, ";")
  return Profile.PREFIX .. body .. "*" .. Profile.checksum(body)
end

-- Parses and validates a pasted string. Returns data, or nil and a plain
-- error. data has settings, skips and marks as in collect(), plus
-- `ignored`, the count of records dropped as unknown or the wrong type.
function Profile.decode(s)
  if type(s) ~= "string" then
    return nil, "That is not a TrueLevel profile string."
  end
  if #s > Profile.MAX_LENGTH then
    return nil, "That profile string is too long."
  end
  -- Pasting may add line breaks or spaces; the format has none. A WoW edit
  -- box may also hand back a typed "|" doubled as "||".
  s = string.gsub(s, "%s+", "")
  s = string.gsub(s, "||", "|")
  if string.sub(s, 1, #Profile.PREFIX) ~= Profile.PREFIX then
    return nil, "That is not a TrueLevel profile string (it should start with " .. Profile.PREFIX .. ")."
  end
  local body, sum = string.match(string.sub(s, #Profile.PREFIX + 1), "^(.*)%*(%x%x%x%x%x%x%x%x)$")
  if not body or string.lower(sum) ~= Profile.checksum(body) then
    return nil, "The profile string is incomplete or changed (checksum mismatch). Copy all of it and paste again."
  end

  local defaults = Profile.defaults()
  local data = { settings = {}, skips = {}, marks = {}, zones = {}, ignored = 0 }
  local bad, tooMany
  local nSkips, nMarks = 0, 0
  for rec in string.gmatch(body, "[^;]+") do
    local tag = string.sub(rec, 1, 1)
    if tag == "s" then
      local key, kind, raw = string.match(rec, "^s([%a][%w_]*)=([bnt])(.*)$")
      if not key or #key > 40 then
        bad = rec
        break
      end
      local value
      if kind == "b" then
        if raw == "1" then
          value = true
        elseif raw == "0" then
          value = false
        end
      elseif kind == "n" then
        value = finiteNumber(raw)
      else
        value = unescapeText(raw)
        if value and not safeText(value) then
          value = nil
        end
      end
      if value == nil then
        bad = rec
        break
      end
      local def = defaults[key]
      if def ~= nil and type(def) == type(value) then
        data.settings[key] = value
      else
        data.ignored = data.ignored + 1
      end
    elseif tag == "q" then
      local guideId, list = string.match(rec, "^q([%w_%-]+)=([%d,]+)$")
      if not guideId or #guideId > 64 then
        bad = rec
        break
      end
      local known = Profile.knownGuide(guideId)
      if not known then
        -- The whole guide counts as one ignored entry.
        data.ignored = data.ignored + 1
      end
      for qs in string.gmatch(list, "[^,]+") do
        nSkips = nSkips + 1
        if nSkips > Profile.MAX_SKIPS then
          break
        end
        if known then
          local id = validQuestId(qs)
          if id then
            data.skips[guideId] = data.skips[guideId] or {}
            data.skips[guideId][id] = true
          else
            data.ignored = data.ignored + 1
          end
        end
      end
      if nSkips > Profile.MAX_SKIPS then
        tooMany = "skipped quests"
        break
      end
    elseif tag == "z" then
      local list = string.match(rec, "^z=([%d,]+)$")
      if not list then
        bad = rec
        break
      end
      for id in string.gmatch(list, "[^,]+") do
        local zone = tonumber(id)
        if ns.QuestDB.mapName(zone) then
          data.zones[zone] = true
        else
          data.ignored = data.ignored + 1
        end
      end
    elseif tag == "m" then
      local qs, reason, npc, level, via = string.match(rec, "^m(%d+)=([%w%-]+),(%d+),(%d+),([%w%-]*)$")
      local id = qs and validQuestId(qs)
      nMarks = nMarks + 1
      if nMarks > Profile.MAX_MARKS then
        tooMany = "not-offered marks"
        break
      end
      if not qs then
        bad = rec
        break
      elseif id and #reason <= 32 and #via <= 32 and #npc <= 9 and #level <= 3 then
        data.marks[id] = {
          reason = reason,
          npc = tonumber(npc),
          level = tonumber(level),
          via = via ~= "" and via or nil,
        }
      else
        data.ignored = data.ignored + 1
      end
    else
      bad = rec
      break
    end
  end
  if tooMany then
    return nil, string.format("The profile string has too many %s (at most %d skipped quests and %d not-offered marks), so nothing was imported.",
      tooMany, Profile.MAX_SKIPS, Profile.MAX_MARKS)
  end
  if bad then
    return nil, "The profile string has a record TrueLevel cannot read, so nothing was imported."
  end
  return data
end

-- Applies decoded data. target:
--   set(key, value)        the settings writer (Settings.set in game)
--   get(key)               the settings reader (optional); with it, only
--                          settings whose value changed are counted
--   progressFor(guideId)   that guide's progress table, or nil when it
--                          cannot be reached (optional)
--   unavailable            the character's not-offered marks (optional)
--   skippedZones           the character's skipped zones (optional)
--   confirmed              quests this character has seen offered (optional)
-- Returns settings changed, skips added, marks added, and info:
--   info.changes          list of { key, from, to } for changed settings
--   info.unreachedGuides  guides whose skips had no progress table
--   info.zones            zones added
--   info.zonesUnreached   true when zones came in but had nowhere to go
--   info.marksUnreached   true when marks came in but had nowhere to go
function Profile.apply(data, target)
  local nSettings, nSkips, nMarks = 0, 0, 0
  local info = { changes = {}, unreachedGuides = 0, marksUnreached = false, zones = 0, zonesUnreached = false }
  local keys = sortedKeys(data.settings or {})
  for i = 1, #keys do
    local key = keys[i]
    local from = target.get and target.get(key)
    target.set(key, data.settings[key])
    local to = target.get and target.get(key)
    if not target.get or from ~= to then
      nSettings = nSettings + 1
      info.changes[#info.changes + 1] = { key = key, from = from, to = to }
    end
  end
  for guideId, set in pairs(data.skips or {}) do
    local progress = target.progressFor and target.progressFor(guideId)
    local skipped = progress and progress.skippedQuests
    if skipped then
      for q in pairs(set) do
        if not skipped[q] then
          skipped[q] = true
          nSkips = nSkips + 1
        end
      end
    else
      info.unreachedGuides = info.unreachedGuides + 1
    end
  end
  for zone in pairs(data.zones or {}) do
    if not target.skippedZones then
      info.zonesUnreached = true
    elseif not target.skippedZones[zone] then
      target.skippedZones[zone] = true
      info.zones = info.zones + 1
    end
  end
  local marks, confirmed = target.unavailable, target.confirmed or {}
  if marks then
    for q, m in pairs(data.marks or {}) do
      if not marks[q] and not confirmed[q] then
        marks[q] = { reason = m.reason, npc = m.npc, level = m.level, via = m.via, at = 0 }
        nMarks = nMarks + 1
      end
    end
  elseif next(data.marks or {}) then
    info.marksUnreached = true
  end
  return nSettings, nSkips, nMarks, info
end

local function showValue(v)
  if v == true then
    return "on"
  elseif v == false then
    return "off"
  end
  return tostring(v)
end

-- In game: the string for the current account and character.
function Profile.export()
  return Profile.encode(Profile.collect(ns.accountDB or TrueLevelAccountDB, ns.charDB or TrueLevelCharDB))
end

-- In game: decode, apply to the live tables, re-plan once. Returns ok, the
-- summary line, and a list of lines naming each changed automation
-- setting with its old and new value (print them all).
function Profile.import(s)
  if ns.Compat.inCombatLockdown() then
    return false, "TrueLevel cannot import a profile during combat. Try again when the fight is over.", {}
  end
  local data, err = Profile.decode(s)
  if not data then
    return false, err, {}
  end
  local charDB = ns.charDB or TrueLevelCharDB
  if charDB then
    charDB.unavailable = charDB.unavailable or {}
    charDB.skippedZones = charDB.skippedZones or {}
    charDB.confirmed = charDB.confirmed or {}
  end
  local nSettings, nSkips, nMarks, info = Profile.apply(data, {
    -- quiet: one re-plan at the end, not one per route setting.
    set = function(k, v)
      ns.Settings.set(k, v, true)
    end,
    get = ns.Settings.get,
    -- Each guide's skips go back to that guide. forGuide hands out the
    -- saved table itself, so nothing needs saving afterwards; with no
    -- character table it returns a loose copy, so that counts as unreached.
    progressFor = function(guideId)
      return charDB and ns.Progress.forGuide(guideId) or nil
    end,
    unavailable = charDB and charDB.unavailable,
    confirmed = charDB and charDB.confirmed,
    skippedZones = charDB and charDB.skippedZones,
  })
  if ns.SettingsUI and ns.SettingsUI.refreshAll then
    ns.SettingsUI.refreshAll()
  end
  if ns.App and ns.App.resolve then
    ns.App:resolve("profile")
  end
  local msg = string.format("Imported %d changed settings", nSettings)
  if info.unreachedGuides > 0 then
    msg = msg .. string.format(", but the skipped quests of %d guides were NOT imported (this character's progress could not be reached)", info.unreachedGuides)
  else
    msg = msg .. string.format(", %d skipped quests", nSkips)
  end
  if info.zonesUnreached then
    msg = msg .. ", and the skipped zones were NOT imported (this character's data could not be reached)"
  elseif info.zones > 0 then
    msg = msg .. string.format(", %d skipped zone%s", info.zones, info.zones == 1 and "" or "s")
  end
  if info.marksUnreached then
    msg = msg .. ", and the not-offered marks were NOT imported (this character's data could not be reached)"
  elseif nMarks > 0 then
    msg = msg .. string.format(", %d not-offered marks", nMarks)
  end
  if data.ignored > 0 then
    msg = msg .. string.format(" (%d unknown or wrong-type entries ignored)", data.ignored)
  end
  local automation = {}
  for i = 1, #info.changes do
    local c = info.changes[i]
    if Profile.isAutomation(c.key) then
      automation[#automation + 1] = string.format("Automation changed by import: %s from %s to %s.", c.key, showValue(c.from), showValue(c.to))
    end
  end
  return true, msg .. ".", automation
end

return Profile
