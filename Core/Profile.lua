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
    q<questId>            one skipped quest
    m<questId>=<reason>,<npc>,<level>,<via>   one not-offered mark

  Contents: TrueLevelAccountDB.settings minus Profile.EXCLUDED (machine
  specific), the union of this character's skippedQuests over every guide,
  and this character's not-offered marks (TrueLevelCharDB.unavailable).

  Import is strict. decode() validates everything before anything changes:
  a bad prefix, checksum or record fails the whole string. Inside a good
  string, unknown keys and values whose type differs from the default are
  dropped and counted. apply() sends every setting through Settings.set (so
  clamps apply) and only ever adds skips and marks, never clears them.
]]

local ns = TrueLevel
local Profile = {}
ns.Profile = Profile

Profile.PREFIX = "TLP1|"

-- Settings that belong to one PC, not to the player. `point` is the guide
-- window's screen position, which depends on resolution and UI scale.
Profile.EXCLUDED = {
  point = true,
}

-- Quest ids on Forever stay well below this (9xxxx custom quests included).
Profile.MAX_QUEST_ID = 1000000
Profile.MAX_LENGTH = 200000
Profile.MAX_TEXT = 64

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

local function validQuestId(s)
  if not string.find(s, "^%d+$") or #s > 9 then
    return nil
  end
  local id = tonumber(s)
  if id < 1 or id > Profile.MAX_QUEST_ID then
    return nil
  end
  return id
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
-- { settings = { key = value }, skips = { questId = true },
--   marks = { questId = { reason, npc, level, via } } }.
function Profile.collect(accountDB, charDB)
  local defaults = Profile.defaults()
  local saved = accountDB and accountDB.settings or {}
  local data = { settings = {}, skips = {}, marks = {} }
  for k, def in pairs(defaults) do
    local v = saved[k]
    if type(v) ~= type(def) then
      v = def
    end
    data.settings[k] = v
  end
  local guides = charDB and charDB.guides or {}
  for _, g in pairs(guides) do
    for q, on in pairs(type(g) == "table" and g.skippedQuests or {}) do
      if on and type(q) == "number" then
        data.skips[q] = true
      end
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
  local skips = sortedKeys(data.skips or {})
  for i = 1, #skips do
    records[#records + 1] = "q" .. string.format("%d", skips[i])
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
  local data = { settings = {}, skips = {}, marks = {}, ignored = 0 }
  local bad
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
        if value and #value > Profile.MAX_TEXT then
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
      local id = validQuestId(string.sub(rec, 2))
      if id then
        data.skips[id] = true
      else
        data.ignored = data.ignored + 1
      end
    elseif tag == "m" then
      local qs, reason, npc, level, via = string.match(rec, "^m(%d+)=([%w%-]+),(%d+),(%d+),([%w%-]*)$")
      local id = qs and validQuestId(qs)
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
  if bad then
    return nil, "The profile string has a record TrueLevel cannot read, so nothing was imported."
  end
  return data
end

-- Applies decoded data. target:
--   set(key, value)  the settings writer (Settings.set in game)
--   skippedQuests    the active guide's skippedQuests table
--   unavailable      the character's not-offered marks (optional)
--   confirmed        quests this character has seen offered (optional)
-- Returns settings applied, skips added, marks added.
function Profile.apply(data, target)
  local nSettings, nSkips, nMarks = 0, 0, 0
  local keys = sortedKeys(data.settings or {})
  for i = 1, #keys do
    target.set(keys[i], data.settings[keys[i]])
    nSettings = nSettings + 1
  end
  local skipped = target.skippedQuests
  if skipped then
    for q in pairs(data.skips or {}) do
      if not skipped[q] then
        skipped[q] = true
        nSkips = nSkips + 1
      end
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
  end
  return nSettings, nSkips, nMarks
end

-- In game: the string for the current account and character.
function Profile.export()
  return Profile.encode(Profile.collect(ns.accountDB or TrueLevelAccountDB, ns.charDB or TrueLevelCharDB))
end

-- In game: decode, apply to the live tables, re-plan once. Returns ok and
-- the one line to print.
function Profile.import(s)
  local data, err = Profile.decode(s)
  if not data then
    return false, err
  end
  local charDB = ns.charDB or TrueLevelCharDB
  local guide = ns.App and ns.App.activeGuide and ns.App:activeGuide()
  local guideId = guide and guide.id or ns.Progress.getGuideId()
  local progress = guideId and ns.Progress.forGuide(guideId)
  if charDB then
    charDB.unavailable = charDB.unavailable or {}
    charDB.confirmed = charDB.confirmed or {}
  end
  local nSettings, nSkips, nMarks = Profile.apply(data, {
    -- quiet: one re-plan at the end, not one per route setting.
    set = function(k, v)
      ns.Settings.set(k, v, true)
    end,
    skippedQuests = progress and progress.skippedQuests,
    unavailable = charDB and charDB.unavailable,
    confirmed = charDB and charDB.confirmed,
  })
  if progress then
    ns.Progress.saveGuide(guideId, progress)
  end
  if ns.SettingsUI and ns.SettingsUI.refreshAll then
    ns.SettingsUI.refreshAll()
  end
  if ns.App and ns.App.resolve then
    ns.App:resolve("profile")
  end
  local msg = string.format("Imported %d settings, %d skipped quests", nSettings, nSkips)
  if nMarks > 0 then
    msg = msg .. string.format(", %d not-offered marks", nMarks)
  end
  if data.ignored > 0 then
    msg = msg .. string.format(" (%d unknown or wrong-type entries ignored)", data.ignored)
  end
  return true, msg .. "."
end

return Profile
