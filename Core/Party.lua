--[[
  Party sync (0.16.0).

  TrueLevel users in the same party share their level, map, current step
  and quest-log progress over addon messages (prefix "TrueLevel", channel
  PARTY only). Protocol v1, plain strings of at most 250 bytes:

    H|1|<addonVersion>                       hello
    S|1|<level>|<mapID>|<questId>|<kind>|<seq>  state (questId 0 = none)
    Q|1|<seq>|<part>/<total>|<qid>:<done>/<need>,...  quest log chunks

  Received text is data only: every field is parsed strictly (exact field
  counts, digits within ranges, one letter for the step kind) and anything
  else is dropped. Received text is never shown: names come from your own
  party unit reads and titles from your own quest database.

  The first half of this file is pure (encode, decode, member store,
  shared quests, the route bonus, the window lines) and is what
  tests/party_spec.lua drives with a fake clock and a fake party. The
  runtime half at the bottom reads the client only through Core/Compat.lua.
]]

local ns = TrueLevel
local Party = {}
ns.Party = Party

Party.PREFIX = "TrueLevel"
Party.PROTOCOL = "1"
Party.CHANNEL = "PARTY"
Party.MAX_BYTES = 250
Party.THROTTLE_SECONDS = 3
Party.HEARTBEAT_SECONDS = 60
Party.EXPIRE_SECONDS = 300
-- A hello is answered only when we have not sent one this recently, so
-- two clients never answer each other's answers.
Party.HELLO_REPLY_SECONDS = 10
Party.TICK_SECONDS = 1
Party.MAX_MEMBERS = 4
Party.MAX_QUESTS = 40
Party.MAX_PARTS = 8
Party.MAX_SEQ = 999999
-- Score points for a step of a quest shared with a member in the same
-- zone. Below Planner.HYSTERESIS_SCORE (800), so it reorders candidates of
-- equal weight but never flips a held pick on its own, and it is added to
-- the score only: nearbyWeight, which compareRanked sorts by first, is
-- untouched.
Party.ROUTE_BONUS = 600
Party.UNAVAILABLE_TEXT = "Party sync unavailable (trial account or blocked)"

local KIND_CODE = {
  accept = "a", complete = "c", turnin = "t", use = "u", buy = "b", ["goto"] = "g", vendor = "v",
}
local CODE_KIND = { o = "other" }
for kind, code in pairs(KIND_CODE) do
  CODE_KIND[code] = kind
end
Party.KIND_CODE = KIND_CODE
Party.CODE_KIND = CODE_KIND

-- Tests replace Party.now; the addon reads the client clock.
function Party.now()
  return ns.Compat and ns.Compat.time and ns.Compat.time() or 0
end

---------------------------------------------------------------------------
-- Encode / decode (pure)
---------------------------------------------------------------------------

-- Splits on "|" keeping empty fields, so "a||b" is three fields.
function Party.split(text)
  local out = {}
  local start = 1
  while true do
    local i = text:find("|", start, true)
    if not i then
      out[#out + 1] = text:sub(start)
      return out
    end
    out[#out + 1] = text:sub(start, i - 1)
    start = i + 1
  end
end

-- A plain run of 1..7 digits within [lo, hi], or nil.
local function int(s, lo, hi)
  if type(s) ~= "string" or #s == 0 or #s > 7 or not s:match("^%d+$") then
    return nil
  end
  local n = tonumber(s)
  if not n or n < lo or n > hi then
    return nil
  end
  return n
end
Party.int = int

local function clamp(n, lo, hi)
  n = math.floor(tonumber(n) or lo)
  if n < lo then
    return lo
  end
  if n > hi then
    return hi
  end
  return n
end

local function validVersion(v)
  return type(v) == "string" and #v <= 16 and v:match("^%d+%.%d+%.%d+$") ~= nil
end

function Party.encodeHello(version)
  if not validVersion(version) then
    return nil
  end
  return "H|1|" .. version
end

-- st = { level, mapID, questId, kind, seq }. nil when level or map is
-- unknown: a state message is never sent with a made-up value.
function Party.encodeState(st)
  local level = st and tonumber(st.level)
  local mapID = st and tonumber(st.mapID)
  if not level or level < 1 or level > 200 or not mapID or mapID < 1 or mapID > 100000 then
    return nil
  end
  local qid = tonumber(st.questId) or 0
  if qid < 1 or qid > 100000 then
    qid = 0
  end
  local code = KIND_CODE[st.kind] or "o"
  return table.concat({
    "S", Party.PROTOCOL, math.floor(level), math.floor(mapID), math.floor(qid), code,
    clamp(st.seq, 0, Party.MAX_SEQ),
  }, "|")
end

-- quests: list of { id, done, need } (at most MAX_QUESTS are sent).
-- Returns the chunk strings, each at most MAX_BYTES, parts numbered 1..n.
function Party.encodeQuests(seq, quests)
  seq = clamp(seq, 0, Party.MAX_SEQ)
  local entries = {}
  for i = 1, math.min(#quests, Party.MAX_QUESTS) do
    local q = quests[i]
    local id = tonumber(q.id)
    if id and id >= 1 and id <= 100000 then
      local need = clamp(q.need, 0, 1000)
      local done = clamp(q.done, 0, need)
      entries[#entries + 1] = math.floor(id) .. ":" .. done .. "/" .. need
    end
  end
  -- Header worst case: "Q|1|999999|8/8|" is 15 bytes.
  local room = Party.MAX_BYTES - 15
  local groups, cur, len = {}, {}, 0
  for i = 1, #entries do
    local e = entries[i]
    local add = #e + (#cur > 0 and 1 or 0)
    if #cur > 0 and len + add > room then
      groups[#groups + 1] = cur
      cur, len = {}, 0
      add = #e
    end
    cur[#cur + 1] = e
    len = len + add
  end
  groups[#groups + 1] = cur
  local out = {}
  for i = 1, #groups do
    out[i] = "Q|1|" .. seq .. "|" .. i .. "/" .. #groups .. "|" .. table.concat(groups[i], ",")
  end
  return out
end

-- Returns a message table or nil, reason. Strict: the whole string is a
-- small charset, every field is checked, nothing extra is accepted.
function Party.decode(text)
  if type(text) ~= "string" or #text == 0 or #text > Party.MAX_BYTES then
    return nil, "length"
  end
  if not text:match("^[%w|:/,%.]+$") then
    return nil, "charset"
  end
  local f = Party.split(text)
  if f[2] ~= Party.PROTOCOL then
    return nil, "protocol"
  end
  local t = f[1]
  if t == "H" then
    if #f ~= 3 or not validVersion(f[3]) then
      return nil, "hello"
    end
    return { type = "H", version = f[3] }
  end
  if t == "S" then
    if #f ~= 7 then
      return nil, "state fields"
    end
    local level = int(f[3], 1, 200)
    local mapID = int(f[4], 1, 100000)
    local qid = int(f[5], 0, 100000)
    local kind = #f[6] == 1 and CODE_KIND[f[6]] or nil
    local seq = int(f[7], 0, Party.MAX_SEQ)
    if not level or not mapID or not qid or not kind or not seq then
      return nil, "state values"
    end
    return { type = "S", level = level, mapID = mapID, questId = qid > 0 and qid or nil, kind = kind, seq = seq }
  end
  if t == "Q" then
    if #f ~= 5 then
      return nil, "quest fields"
    end
    local seq = int(f[3], 0, Party.MAX_SEQ)
    local ps, ts = f[4]:match("^(%d+)/(%d+)$")
    local part = int(ps, 1, Party.MAX_PARTS)
    local total = int(ts, 1, Party.MAX_PARTS)
    if not seq or not part or not total or part > total then
      return nil, "quest header"
    end
    local list = {}
    if f[5] == "" then
      if total ~= 1 then
        return nil, "empty chunk"
      end
    else
      local body = f[5] .. ","
      local pos = 1
      while pos <= #body do
        local comma = body:find(",", pos, true)
        local e = body:sub(pos, comma - 1)
        local a, b, c = e:match("^(%d+):(%d+)/(%d+)$")
        local id, done, need = int(a, 1, 100000), int(b, 0, 1000), int(c, 0, 1000)
        if not id or not done or not need then
          return nil, "quest entry"
        end
        list[#list + 1] = { id = id, done = done, need = need }
        if #list > Party.MAX_QUESTS then
          return nil, "too many quests"
        end
        pos = comma + 1
      end
    end
    return { type = "Q", seq = seq, part = part, total = total, quests = list }
  end
  return nil, "type"
end

---------------------------------------------------------------------------
-- Your own state (pure: reads a world snapshot and a step)
---------------------------------------------------------------------------

-- Sorted { id, done, need } for every quest in the world's log. Counts are
-- the summed objective numbers; an unreadable count falls back to 1/1
-- when the quest is complete, else 0/1.
function Party.questProgress(world)
  local out = {}
  local log = world and world.onQuest
  if type(log) ~= "table" then
    return out
  end
  local isSecret = ns.Compat and ns.Compat.isSecret or function()
    return false
  end
  for qid, q in pairs(log) do
    if type(qid) == "number" and qid >= 1 and qid <= 100000 then
      local done, need, ok = 0, 0, true
      local objs = type(q) == "table" and q.objectives or nil
      if type(objs) == "table" and #objs > 0 then
        for i = 1, #objs do
          local a, b = objs[i].numFulfilled, objs[i].numRequired
          if type(a) ~= "number" or type(b) ~= "number" or isSecret(a) or isSecret(b) then
            ok = false
            break
          end
          -- An unfinished objective never counts as met (Util.objectiveCounts).
          if not objs[i].finished and b > 0 and a >= b then
            a = b - 1
          end
          done, need = done + a, need + b
        end
      else
        ok = false
      end
      if not ok or need <= 0 then
        need = 1
        done = (type(q) == "table" and q.complete) and 1 or 0
      end
      need = clamp(need, 0, 1000)
      out[#out + 1] = { id = qid, done = clamp(done, 0, need), need = need }
    end
  end
  table.sort(out, function(a, b)
    return a.id < b.id
  end)
  return out
end

---------------------------------------------------------------------------
-- Member store (pure; the roster and the clock are passed in)
---------------------------------------------------------------------------

local members = {}

function Party.reset()
  members = {}
end

local function normRealm(r)
  return (tostring(r or ""):gsub("[%s']", ""):lower())
end

-- The roster entry a sender ("Name" or "Name-Realm") belongs to, or nil.
-- roster entries come from Compat.partyRoster (your own unit reads). A
-- sender that matches no member, or more than one, is dropped.
function Party.matchSender(sender, roster, myRealm, myName)
  if type(sender) ~= "string" or #sender == 0 or #sender > 80 or type(roster) ~= "table" then
    return nil
  end
  local name, realm = sender:match("^([^%-]+)%-(.*)$")
  if not name then
    name, realm = sender, ""
  end
  -- Never accept a message that claims to be from you.
  if myName and name == myName and (realm == "" or not myRealm or normRealm(realm) == normRealm(myRealm)) then
    return nil
  end
  local matches = {}
  for i = 1, #roster do
    local e = roster[i]
    if e.name == name then
      local okRealm
      if realm == "" then
        okRealm = true
      elseif e.realm and e.realm ~= "" then
        okRealm = normRealm(realm) == normRealm(e.realm)
      else
        -- Same realm as you: UnitName leaves the realm blank.
        okRealm = not myRealm or normRealm(realm) == normRealm(myRealm)
      end
      if okRealm then
        matches[#matches + 1] = e
      end
    end
  end
  if #matches > 1 and realm == "" then
    -- A bare name prefers the same-realm (blank realm) entry.
    local blank = {}
    for i = 1, #matches do
      if not matches[i].realm or matches[i].realm == "" then
        blank[#blank + 1] = matches[i]
      end
    end
    matches = blank
  end
  return #matches == 1 and matches[1] or nil
end

-- Roster name + realm: stable from the first roster read. The GUID may
-- appear later, so it is only an extra check (see receive), never the key.
local function memberKey(e)
  return "name:" .. e.name .. "-" .. normRealm(e.realm)
end

-- True when `new` is older than `old`. A drop of more than half the range
-- is a wrap or a restart, not an old message.
local function seqStale(old, new)
  if not old or not new or new >= old then
    return false
  end
  return old - new <= Party.MAX_SEQ / 2
end

local function memberCount()
  local n = 0
  for _ in pairs(members) do
    n = n + 1
  end
  return n
end

-- Handles one addon message. Returns changed (true when the store moved)
-- and "hello" when the sender said hello (the runtime decides whether to
-- answer). Everything not from a party member on PARTY is dropped.
function Party.receive(prefix, text, channel, sender, now, roster, myRealm, myName)
  if prefix ~= Party.PREFIX or channel ~= Party.CHANNEL then
    return false
  end
  local e = Party.matchSender(sender, roster, myRealm, myName)
  if not e then
    return false
  end
  local msg = Party.decode(text)
  if not msg then
    return false
  end
  local key = memberKey(e)
  local m = members[key]
  if m and m.guid and e.guid and e.guid ~= "" and m.guid ~= e.guid then
    -- Same name, different character (left and a namesake joined).
    m = nil
  end
  if not m then
    if members[key] == nil and memberCount() >= Party.MAX_MEMBERS then
      return false
    end
    m = { quests = {} }
    members[key] = m
  end
  if not m.guid and e.guid and e.guid ~= "" then
    m.guid = e.guid
  end
  m.key = key
  m.name = e.name
  m.unit = e.unit
  m.lastSeen = now or 0
  if msg.type == "H" then
    -- A hello means the sender (re)started: its seq counter starts over.
    m.seq, m.questSeq, m.pending = nil, nil, nil
    local changed = m.version ~= msg.version
    m.version = msg.version
    return changed, "hello"
  end
  if msg.type == "S" then
    if seqStale(m.seq, msg.seq) then
      return false
    end
    local changed = m.level ~= msg.level or m.mapID ~= msg.mapID or m.questId ~= msg.questId
      or m.kind ~= msg.kind
    m.level, m.mapID, m.questId, m.kind, m.seq = msg.level, msg.mapID, msg.questId, msg.kind, msg.seq
    return changed
  end
  if seqStale(m.seq or m.questSeq, msg.seq) or seqStale(m.questSeq, msg.seq) then
    return false
  end
  -- Q: collect the parts of one seq; a new seq or a new total starts over.
  local p = m.pending
  if not p or p.seq ~= msg.seq or p.total ~= msg.total then
    p = { seq = msg.seq, total = msg.total, parts = {}, have = 0, count = 0 }
    m.pending = p
  end
  if p.parts[msg.part] then
    return false
  end
  p.count = p.count + #msg.quests
  if p.count > Party.MAX_QUESTS then
    m.pending = nil
    return false
  end
  p.parts[msg.part] = msg.quests
  p.have = p.have + 1
  if p.have < p.total then
    return false
  end
  local quests = {}
  for i = 1, p.total do
    local list = p.parts[i]
    for j = 1, #list do
      quests[list[j].id] = { done = list[j].done, need = list[j].need }
    end
  end
  local changed = false
  for id, q in pairs(quests) do
    local old = m.quests[id]
    if not old or old.done ~= q.done or old.need ~= q.need then
      changed = true
    end
  end
  for id in pairs(m.quests) do
    if not quests[id] then
      changed = true
    end
  end
  m.quests = quests
  m.questSeq = p.seq
  m.pending = nil
  return changed
end

-- Drops members silent for EXPIRE_SECONDS and members no longer in the
-- roster. Returns true when anything was dropped.
function Party.expire(now, roster)
  local inRoster = {}
  for i = 1, #(roster or {}) do
    inRoster[memberKey(roster[i])] = true
  end
  local dropped = false
  for key, m in pairs(members) do
    if not inRoster[key] or (now or 0) - (m.lastSeen or 0) > Party.EXPIRE_SECONDS then
      members[key] = nil
      dropped = true
    end
  end
  return dropped
end

-- Members heard from in the last EXPIRE_SECONDS, sorted by name.
function Party.members(now)
  local out = {}
  for _, m in pairs(members) do
    if not now or now - (m.lastSeen or 0) <= Party.EXPIRE_SECONDS then
      out[#out + 1] = m
    end
  end
  table.sort(out, function(a, b)
    return a.name < b.name
  end)
  return out
end

---------------------------------------------------------------------------
-- Shared quests, the route bonus and the window lines (pure)
---------------------------------------------------------------------------

-- Quests in your log and in at least one member's log, sorted by id. Each
-- entry: { id, mine = {done, need}, members = { {member, done, need} } }.
function Party.shared(world, list)
  local mine = {}
  local progress = Party.questProgress(world)
  for i = 1, #progress do
    mine[progress[i].id] = progress[i]
  end
  local byId = {}
  for i = 1, #list do
    local m = list[i]
    for qid, q in pairs(m.quests or {}) do
      if mine[qid] then
        byId[qid] = byId[qid] or { id = qid, mine = mine[qid], members = {} }
        local t = byId[qid].members
        t[#t + 1] = { member = m, done = q.done, need = q.need }
      end
    end
  end
  local out = {}
  for _, s in pairs(byId) do
    out[#out + 1] = s
  end
  table.sort(out, function(a, b)
    return a.id < b.id
  end)
  return out
end

-- ROUTE_BONUS when questID is in your log and in the log of a member whose
-- zone (zoneOf(member.mapID)) is `zone`; otherwise 0. Never a negative and
-- never more than ROUTE_BONUS.
function Party.routeBonus(questID, zone, world, list, zoneOf)
  if not questID or not zone or not world or type(world.onQuest) ~= "table" or not world.onQuest[questID] then
    return 0
  end
  for i = 1, #(list or {}) do
    local m = list[i]
    if m.quests and m.quests[questID] and m.mapID then
      local mz = zoneOf and zoneOf(m.mapID) or m.mapID
      if mz == zone then
        return Party.ROUTE_BONUS
      end
    end
  end
  return 0
end

local function plainName(s)
  return (tostring(s or "?"):gsub("|", ""))
end

-- Window lines: one per member, then "Shared:" and "They need:". Titles
-- come from titleOf(questID) (your own DB), never from received text.
-- Display.partyParts splits the need lines off by NEED_PREFIX (0.17.9).
Party.NEED_PREFIX = "They need: "

function Party.lines(world, list, titleOf, mapNameOf)
  local out = {}
  if #list == 0 then
    return out
  end
  local function title(qid)
    local t = titleOf and titleOf(qid)
    if type(t) ~= "string" or t == "" then
      return "Quest " .. tostring(qid)
    end
    return plainName(t)
  end
  for i = 1, #list do
    local m = list[i]
    local doing
    if m.questId then
      doing = title(m.questId)
    elseif m.mapID then
      local zn = mapNameOf and mapNameOf(m.mapID)
      doing = type(zn) == "string" and ("in " .. plainName(zn)) or "between steps"
    else
      doing = "synced"
    end
    local lvl = m.level and (" (" .. m.level .. ")") or ""
    out[#out + 1] = plainName(m.name) .. lvl .. ": " .. doing
  end
  local shared = Party.shared(world, list)
  if #shared > 0 then
    local names = {}
    for i = 1, math.min(#shared, 4) do
      names[#names + 1] = title(shared[i].id)
    end
    local more = #shared > 4 and (" +" .. (#shared - 4)) or ""
    out[#out + 1] = "Shared: " .. table.concat(names, ", ") .. more
  end
  local needs = 0
  for i = 1, #shared do
    local s = shared[i]
    for j = 1, #s.members do
      local x = s.members[j]
      if needs < 3 and x.done < x.need and x.done < s.mine.done then
        needs = needs + 1
        local who = #list > 1 and (plainName(x.member.name) .. " ") or ""
        out[#out + 1] = Party.NEED_PREFIX .. title(s.id) .. " (" .. who .. x.done .. "/" .. x.need .. ")"
      end
    end
  end
  return out
end

---------------------------------------------------------------------------
-- Runtime (client reads through Core/Compat.lua only)
---------------------------------------------------------------------------

Party.status = {
  registered = nil,
  disabled = false,
  notified = false,
  seq = 0,
  sent = 0,
  lastBurst = nil,
  lastAttempt = nil,
  helloed = {},
  lastKind = nil,
  lastHello = nil,
  lastSig = nil,
  replyDue = false,
  helloDue = false,
  lastResult = nil,
}

function Party.syncOn()
  return not (ns.Settings and ns.Settings.get("partySync") == false)
end

function Party.routingOn()
  return Party.syncOn() and not (ns.Settings and ns.Settings.get("partyRouting") == false)
end

function Party.roster()
  return ns.Compat.partyRoster and ns.Compat.partyRoster() or {}
end

function Party.groupKind()
  return ns.Compat.groupKind and ns.Compat.groupKind() or nil
end

-- "ok", "transient" (throttled or not in a group: try later) or "failed"
-- (refused: a trial account or a blocked client). Pure.
function Party.classifySend(callOk, result, enum)
  if not callOk then
    return "failed"
  end
  if result == nil or result == true then
    return "ok"
  end
  if result == false then
    -- Older clients return false when throttled.
    return "transient"
  end
  if type(result) == "number" then
    if enum then
      if result == enum.Success then
        return "ok"
      end
      if result == enum.AddonMessageThrottle or result == enum.ChannelThrottle or result == enum.NotInGroup then
        return "transient"
      end
      return "failed"
    end
    return result == 0 and "ok" or "failed"
  end
  return "failed"
end

local function say(text)
  if ns.print then
    ns.print(text)
  end
end

-- A new group, or the setting toggled: try sending again and allow the
-- unavailable notice once more.
function Party.resetDisabled()
  local st = Party.status
  st.disabled, st.notified = false, false
end

-- Turns sending off for the session and says so once.
function Party.disable()
  local st = Party.status
  st.disabled = true
  if not st.notified then
    st.notified = true
    say(Party.UNAVAILABLE_TEXT)
  end
end

-- One message. False when it was not sent (the burst stops there).
function Party.send(text)
  local st = Party.status
  if st.disabled or not text then
    return false
  end
  local callOk, result, enum = ns.Compat.sendAddonMessage(Party.PREFIX, text, Party.CHANNEL)
  local verdict = Party.classifySend(callOk, result, enum)
  st.lastResult = verdict
  if verdict == "ok" then
    st.sent = st.sent + 1
    return true
  end
  if verdict == "failed" then
    Party.disable()
  end
  return false
end

-- Your own state and quest list from the last snapshot and plan.
function Party.ownPayload()
  local world = ns.lastWorld
  if not world then
    return nil
  end
  local step = ns.lastResult and ns.lastResult.current
  local state = {
    level = world.level,
    mapID = world.mapID,
    questId = step and step.quest or nil,
    kind = step and step.kind or nil,
  }
  local quests = Party.questProgress(world)
  if #quests > Party.MAX_QUESTS then
    local cut = {}
    for i = 1, Party.MAX_QUESTS do
      cut[i] = quests[i]
    end
    quests = cut
  end
  return state, quests
end

-- Signature of what we would send, without the seq, so an unchanged
-- state does not send again before the heartbeat.
function Party.signature(state, quests)
  local bits = { tostring(state.level), tostring(state.mapID), tostring(state.questId), tostring(state.kind) }
  for i = 1, #quests do
    bits[#bits + 1] = quests[i].id .. ":" .. quests[i].done .. "/" .. quests[i].need
  end
  return table.concat(bits, ",")
end

-- True when the whole burst went out. Only then are lastSig, lastHello and
-- lastBurst marked; a transient failure leaves them so the next tick retries
-- (lastAttempt keeps the retry inside the 3 s throttle).
function Party.burst(now, state, quests, withHello)
  local st = Party.status
  st.seq = (st.seq % Party.MAX_SEQ) + 1
  st.lastAttempt = now
  if withHello and not Party.send(Party.encodeHello(ns.version)) then
    return false
  end
  state.seq = st.seq
  local s = Party.encodeState(state)
  if s and not Party.send(s) then
    return false
  end
  local chunks = Party.encodeQuests(st.seq, quests)
  for i = 1, #chunks do
    if not Party.send(chunks[i]) then
      return false
    end
  end
  st.lastBurst = now
  st.lastSig = Party.signature(state, quests)
  if withHello then
    st.lastHello = now
  end
  return true
end

-- 1 s ticker: expire members, then send when something changed (at most
-- one burst per THROTTLE_SECONDS) or on the HEARTBEAT_SECONDS beat.
function Party.tick()
  local now = Party.now()
  local st = Party.status
  Party.flushRefresh()
  if Party.groupKind() ~= "party" or not Party.syncOn() then
    if next(members) then
      Party.reset()
      Party.refresh()
    end
    st.lastBurst, st.lastAttempt, st.lastSig, st.replyDue, st.helloDue = nil, nil, nil, false, false
    return
  end
  if Party.expire(now, Party.roster()) then
    Party.refresh()
  end
  if st.disabled or st.registered == false then
    return
  end
  local recent = math.max(st.lastBurst or -math.huge, st.lastAttempt or -math.huge)
  if now - recent < Party.THROTTLE_SECONDS then
    return
  end
  local state, quests = Party.ownPayload()
  if not state then
    return
  end
  local first = st.lastBurst == nil
  local hello = first or st.helloDue or st.replyDue
  local due = hello or Party.signature(state, quests) ~= st.lastSig
    or now - st.lastBurst >= Party.HEARTBEAT_SECONDS
  if due and Party.burst(now, state, quests, hello) then
    st.replyDue, st.helloDue = false, false
  end
end

-- Re-plan (the route bonus) and redraw (the Party block) after the store
-- changed. Marks it due; the 1 s ticker runs it, so a chatty (or hostile)
-- sender costs at most one re-plan a second. Events sets Party.onChange.
function Party.refresh()
  Party.status.refreshDue = true
end

function Party.flushRefresh()
  local st = Party.status
  if st.refreshDue then
    st.refreshDue = false
    if Party.onChange then
      Party.onChange()
    end
  end
end

function Party.onAddonMessage(prefix, text, channel, sender)
  local C = ns.Compat
  prefix, text, channel, sender = C.safeString(prefix), C.safeString(text), C.safeString(channel), C.safeString(sender)
  if prefix ~= Party.PREFIX or not Party.syncOn() or Party.groupKind() ~= "party" then
    return false
  end
  local now = Party.now()
  local changed, action = Party.receive(prefix, text, channel, sender, now, Party.roster(), C.playerRealm(), (C.unitNameRealm("player")))
  if action == "hello" then
    local st = Party.status
    if not st.lastHello or now - st.lastHello >= Party.HELLO_REPLY_SECONDS then
      st.replyDue = true
    end
  end
  if changed then
    Party.refresh()
  end
  return changed
end

-- Roster changed: drop members who left, say hello when someone joined.
function Party.onRoster()
  local st = Party.status
  local kind = Party.groupKind()
  if kind ~= st.lastKind then
    st.lastKind = kind
    Party.resetDisabled()
  end
  if kind ~= "party" then
    if next(members) then
      Party.reset()
      Party.refresh()
    end
    st.lastBurst, st.lastAttempt, st.lastSig = nil, nil, nil
    st.helloed = {}
    return
  end
  local roster = Party.roster()
  -- One hello per new member (plus the heartbeat), not one per roster
  -- update while a member without TrueLevel is present.
  local now, seen = st.helloed, {}
  for i = 1, #roster do
    local key = memberKey(roster[i])
    seen[key] = true
    if not now[key] then
      now[key] = true
      st.helloDue = true
    end
  end
  for key in pairs(now) do
    if not seen[key] then
      now[key] = nil
    end
  end
  if Party.expire(Party.now(), roster) then
    Party.refresh()
  end
end

function Party.start()
  local st = Party.status
  if st.registered == nil then
    st.registered = ns.Compat.registerAddonPrefix(Party.PREFIX)
  end
  if not Party.ticker and ns.Compat.newTicker then
    Party.ticker = ns.Compat.newTicker(Party.TICK_SECONDS, Party.tick)
  end
end

-- Lines for the step window (empty when solo, off, or nobody synced).
function Party.windowLines(world)
  if not Party.syncOn() or Party.groupKind() ~= "party" then
    return {}
  end
  local QDB = ns.QuestDB
  return Party.lines(world, Party.members(Party.now()), QDB and QDB.name, QDB and QDB.mapName)
end

-- /tl party
function Party.report()
  local st = Party.status
  local now = Party.now()
  local lines = {}
  local group = Party.groupKind()
  local sendState
  if not Party.syncOn() then
    sendState = "off (Settings: Party sync)"
  elseif st.disabled then
    sendState = Party.UNAVAILABLE_TEXT
  elseif st.registered == false then
    sendState = "prefix not registered"
  elseif group ~= "party" then
    sendState = group == "raid" and "paused (raid; party only)" or "idle (not in a party)"
  else
    sendState = "on"
  end
  lines[#lines + 1] = "Party sync: " .. sendState .. "; " .. st.sent .. " messages sent"
    .. (st.lastBurst and string.format(", last burst %ds ago", now - st.lastBurst) or "")
    .. (st.lastResult and ("; last send " .. st.lastResult) or "")
  local list = Party.members(now)
  if #list == 0 then
    lines[#lines + 1] = "  no TrueLevel party members heard from"
  end
  for i = 1, #list do
    local m = list[i]
    local n = 0
    for _ in pairs(m.quests or {}) do
      n = n + 1
    end
    lines[#lines + 1] = string.format("  %s: v%s, level %s, map %s, %d quests, last seen %ds ago",
      plainName(m.name), m.version or "?", tostring(m.level or "?"), tostring(m.mapID or "?"), n, now - (m.lastSeen or now))
  end
  return lines
end
