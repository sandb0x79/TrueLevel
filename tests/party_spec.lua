local H = arg.harness
local ns = TrueLevel
local P = ns.Party

-- 0.16.0 party sync. Pure logic in Core/Party.lua driven with a fake
-- clock and a fake party; the runtime half with Party.now, Party.roster,
-- Party.groupKind and Compat.sendAddonMessage swapped for stubs.

local DUST, BARRENS = 1445, 1413

local BOB = { unit = "party1", name = "Bob", realm = "", guid = "Player-1-0001" }
local ANN = { unit = "party2", name = "Ann", realm = "Stormrage", guid = "Player-2-0002" }
local ROSTER = { BOB, ANN }

local function freshStatus()
  local st = P.status
  st.registered, st.disabled, st.notified = true, false, false
  st.seq, st.sent, st.lastBurst, st.lastHello, st.lastSig = 0, 0, nil, nil, nil
  st.replyDue, st.helloDue, st.lastResult, st.refreshDue = false, false, nil, false
  st.lastAttempt, st.helloed, st.lastKind = nil, {}, nil
end

-- Swap fields on a table for one test and always restore them.
local function patch(tbl, fields, fn)
  local saved = {}
  for k, v in pairs(fields) do
    saved[k] = { v = tbl[k] }
    tbl[k] = v
  end
  local ok, err = pcall(fn)
  for k, s in pairs(saved) do
    tbl[k] = s.v
  end
  if not ok then
    error(err, 0)
  end
end

local function recv(text, sender, now, roster, channel)
  return P.receive("TrueLevel", text, channel or "PARTY", sender or "Bob", now or 0, roster or ROSTER, "Elune")
end

local function onlyMember()
  local list = P.members()
  return list[1], #list
end

H.describe("0.16.0 party sync: encode and decode", function()
  H.it("hello and state round-trip", function()
    local h = P.decode(P.encodeHello("0.16.0"))
    H.eq(h.type, "H")
    H.eq(h.version, "0.16.0")
    local text = P.encodeState({ level = 23, mapID = DUST, questId = 1177, kind = "turnin", seq = 41 })
    H.eq(text, "S|1|23|1445|1177|t|41")
    local s = P.decode(text)
    H.eq(s.level, 23)
    H.eq(s.mapID, DUST)
    H.eq(s.questId, 1177)
    H.eq(s.kind, "turnin")
    H.eq(s.seq, 41)
    local none = P.decode(P.encodeState({ level = 5, mapID = 1429, kind = "goto", seq = 0 }))
    H.isNil(none.questId, "quest id 0 reads as no quest")
    H.eq(none.kind, "goto")
  end)

  H.it("state with an unknown level or map is not encoded", function()
    H.isNil(P.encodeState({ mapID = DUST, seq = 1 }))
    H.isNil(P.encodeState({ level = 10, seq = 1 }))
    H.isNil(P.encodeHello("0.16.0|cffff0000"))
  end)

  H.it("40 quests chunk under 250 bytes and reassemble exactly", function()
    local quests = {}
    for i = 1, 45 do
      quests[i] = { id = 99950 + i, done = 999, need = 1000 }
    end
    local chunks = P.encodeQuests(123456, quests)
    H.isTrue(#chunks > 1, "expected several chunks, got " .. #chunks)
    for i = 1, #chunks do
      H.isTrue(#chunks[i] <= 250, "chunk " .. i .. " is " .. #chunks[i] .. " bytes")
      H.notNil(P.decode(chunks[i]), "chunk " .. i .. " must decode")
    end
    P.reset()
    local done
    for i = #chunks, 1, -1 do
      done = recv(chunks[i], "Bob", 5)
    end
    H.isTrue(done, "last part completes the set")
    local m = onlyMember()
    local n = 0
    for _ in pairs(m.quests) do
      n = n + 1
    end
    H.eq(n, 40, "only the first 40 quests are sent")
    H.eq(m.quests[99951].done, 999)
    H.eq(m.quests[99951].need, 1000)
    H.isNil(m.quests[99991], "the 41st quest is cut")
    P.reset()
  end)

  H.it("an empty log is one empty chunk", function()
    local chunks = P.encodeQuests(3, {})
    H.eq(#chunks, 1)
    H.eq(chunks[1], "Q|1|3|1/1|")
    local q = P.decode(chunks[1])
    H.eq(#q.quests, 0)
    H.isNil(P.decode("Q|1|3|1/2|"), "an empty chunk is only valid as the whole list")
  end)

  H.it("malformed and hostile messages are rejected", function()
    local bad = {
      "H|1|0.16.0|extra",
      "H|1",
      "H|2|0.16.0",
      "H|1|0.16",
      "S|1|23|1445|1177|t",
      "S|1|23|1445|1177|t|41|9",
      "S|1|201|1445|1177|t|41",
      "S|1|0|1445|1177|t|41",
      "S|1|99999999999999|1445|1177|t|41",
      "S|1|23|100001|1177|t|41",
      "S|1|23|1445|100001|t|41",
      "S|1|abc|1445|1177|t|41",
      "S|1|23|1445|1177|tt|41",
      "S|1|23|1445|1177|x|41",
      "S|1||1445|1177|t|41",
      "S|1|-5|1445|1177|t|41",
      "S|1|2.5|1445|1177|t|41",
      "S|1|23|1445|1177|t|1e5",
      "S|1|23 |1445|1177|t|41",
      "S|1|23|1445|1177|t|41\n",
      "S|1|23|1445|1177|t|41|cffff0000",
      "|cffff0000S|1|23|1445|1177|t|41|r",
      "Q|1|5|1/1|1177:2/8|Hquest:1177|h",
      "Q|1|5|1/1|1177:2/8,|Hitem:1|h[x]|h",
      "Q|1|5|1/1|1177:2/1001",
      "Q|1|5|1/1|0:2/8",
      "Q|1|5|1/1|100001:2/8",
      "Q|1|5|1/1|1177:2/8,,1178:1/1",
      "Q|1|5|1/1|1177:2",
      "Q|1|5|2/1|1177:2/8",
      "Q|1|5|1/9|1177:2/8",
      "Q|1|5|0/1|1177:2/8",
      "Q|1|5|1/1|1177:2/8|",
      "X|1|23",
      "",
      "S|1|23|1445|1177|t|41" .. string.rep("0", 240),
      "S|1|23|1445|1177|t|41;/run print(1)",
      "S|1|23|1445|1177|t|41%s",
    }
    for i = 1, #bad do
      H.isNil(P.decode(bad[i]), "accepted: " .. bad[i])
    end
    -- 41 entries never fit in 250 bytes, so the per-chunk count cap is
    -- driven with a lowered cap: one over is rejected, at the cap decodes.
    patch(P, { MAX_QUESTS = 3 }, function()
      H.isNil(P.decode("Q|1|5|1/1|2:0/1,3:0/1,4:0/1,5:0/1"), "over the cap in one chunk")
      H.notNil(P.decode("Q|1|5|1/1|2:0/1,3:0/1,4:0/1"), "negative control: at the cap")
    end)
  end)

  H.it("the over-cap total across chunks is dropped, not stored", function()
    P.reset()
    local a, b = {}, {}
    for i = 1, 30 do
      a[i] = (i + 1) .. ":0/1"
      b[i] = (i + 101) .. ":0/1"
    end
    H.isFalse(recv("Q|1|7|1/2|" .. table.concat(a, ","), "Bob", 1))
    H.isFalse(recv("Q|1|7|2/2|" .. table.concat(b, ","), "Bob", 1))
    local m = onlyMember()
    H.isNil(next(m.quests), "60 quests across chunks must not be stored")
    P.reset()
  end)
end)

H.describe("0.16.0 party sync: who may talk to you", function()
  H.it("a party member's state is stored with your own name read", function()
    P.reset()
    H.isTrue(recv("S|1|23|1445|1177|t|1", "Bob-Elune", 10))
    local m, n = onlyMember()
    H.eq(n, 1)
    H.eq(m.name, "Bob")
    H.eq(m.unit, "party1")
    H.eq(m.level, 23)
    H.eq(m.lastSeen, 10)
    P.reset()
  end)

  H.it("non-party, secret, wrong-channel and wrong-prefix senders are dropped", function()
    P.reset()
    H.isFalse(recv("S|1|23|1445|1177|t|1", "Mallory", 1))
    H.isFalse(P.receive("TrueLevel", "S|1|23|1445|1177|t|1", "PARTY", nil, 1, ROSTER, "Elune"),
      "a secret sender reads as nil")
    H.isFalse(recv("S|1|23|1445|1177|t|1", "Bob", 1, ROSTER, "RAID"))
    H.isFalse(recv("S|1|23|1445|1177|t|1", "Bob", 1, ROSTER, "WHISPER"))
    H.isFalse(P.receive("Other", "S|1|23|1445|1177|t|1", "PARTY", "Bob", 1, ROSTER, "Elune"))
    H.isFalse(recv("S|1|23|1445|1177|t|1", "Bob-OtherRealm", 1), "same name, foreign realm")
    H.isFalse(recv("S|1|23|1445|1177|t|1", "Ann-Elune", 1), "Ann is on Stormrage")
    H.isNil(next(P.members()), "nothing stored")
    -- Negative control: the real members get through, realm blank or named.
    H.isTrue(recv("S|1|23|1445|1177|t|1", "Ann-Stormrage", 1))
    H.isTrue(recv("S|1|23|1445|1177|t|1", "Bob", 1))
    H.eq(#P.members(), 2)
    P.reset()
  end)

  H.it("two roster entries with the same name are ambiguous and dropped", function()
    P.reset()
    local twins = { BOB, { unit = "party2", name = "Bob", realm = "", guid = "Player-3-0003" } }
    H.isFalse(recv("S|1|23|1445|1177|t|1", "Bob", 1, twins))
    P.reset()
  end)

  H.it("members expire after 5 minutes and when they leave the roster", function()
    P.reset()
    recv("S|1|23|1445|1177|t|1", "Bob", 100)
    recv("S|1|20|1445|1177|t|1", "Ann-Stormrage", 200)
    H.isFalse(P.expire(400, ROSTER), "Bob heard 300 s ago is still in")
    H.isTrue(P.expire(401, ROSTER))
    local m, n = onlyMember()
    H.eq(n, 1)
    H.eq(m.name, "Ann")
    H.eq(#P.members(501), 0, "members() also hides a stale entry")
    H.isTrue(P.expire(210, { BOB }), "Ann left the party")
    H.isNil(next(P.members()))
    P.reset()
  end)
end)

H.describe("0.16.0 party sync: sending", function()
  local function world()
    return ns.Snapshot.fromTest({
      level = 12, mapID = DUST,
      onQuest = {
        [1177] = { objectives = { { numFulfilled = 2, numRequired = 8 } } },
        [1178] = { complete = true, objectives = {} },
      },
    })
  end

  H.it("a failed send disables sending and says so once", function()
    local calls, printed = 0, {}
    local enum = { Success = 0, AddonMessageThrottle = 3, NotInGroup = 5, ChannelThrottle = 8, GeneralError = 9 }
    patch(ns.Compat, {
      sendAddonMessage = function()
        calls = calls + 1
        return true, enum.GeneralError, enum
      end,
    }, function()
      patch(ns, { print = function(t) printed[#printed + 1] = t end }, function()
        freshStatus()
        H.isFalse(P.send("H|1|0.16.0"))
        H.isTrue(P.status.disabled)
        H.isFalse(P.send("H|1|0.16.0"))
        H.eq(calls, 1, "no call after the failure")
        P.disable()
        H.eq(#printed, 1)
        H.eq(printed[1], P.UNAVAILABLE_TEXT)
      end)
    end)
  end)

  H.it("classifySend: throttle or false is transient, a raised call fails", function()
    local enum = { Success = 0, AddonMessageThrottle = 3, NotInGroup = 5, ChannelThrottle = 8, GeneralError = 9 }
    H.eq(P.classifySend(true, 0, enum), "ok")
    H.eq(P.classifySend(true, nil, nil), "ok")
    H.eq(P.classifySend(true, true, nil), "ok")
    H.eq(P.classifySend(true, 3, enum), "transient")
    H.eq(P.classifySend(true, 8, enum), "transient")
    H.eq(P.classifySend(true, 9, enum), "failed")
    H.eq(P.classifySend(true, false, nil), "transient", "older clients return false when throttled")
    H.eq(P.classifySend(false, nil, nil), "failed")
    H.eq(P.classifySend(true, 2, nil), "failed")
  end)

  H.it("bursts are throttled to 3 s, change-driven, with a 60 s heartbeat", function()
    local sent, clock = {}, 0
    local w = world()
    patch(ns.Compat, {
      sendAddonMessage = function(prefix, text, channel)
        H.eq(prefix, "TrueLevel")
        H.eq(channel, "PARTY")
        sent[#sent + 1] = text
        return true, 0, { Success = 0 }
      end,
    }, function()
      patch(P, {
        now = function() return clock end,
        groupKind = function() return "party" end,
        roster = function() return ROSTER end,
      }, function()
        patch(ns, { lastWorld = w, lastResult = { current = { quest = 1177, kind = "complete" } } }, function()
          freshStatus()
          P.tick()
          H.eq(sent[1], "H|1|" .. ns.version, "first burst says hello")
          H.eq(sent[2], "S|1|12|1445|1177|c|1")
          H.eq(sent[3], "Q|1|1|1/1|1177:2/8,1178:1/1")
          H.eq(#sent, 3)
          clock = 1
          P.tick()
          H.eq(#sent, 3, "nothing changed")
          w.onQuest[1177].objectives[1].numFulfilled = 3
          clock = 2
          P.tick()
          H.eq(#sent, 3, "changed but inside 3 s")
          clock = 3
          P.tick()
          H.eq(#sent, 5, "S and Q after the throttle")
          H.eq(sent[5], "Q|1|2|1/1|1177:3/8,1178:1/1")
          clock = 62
          P.tick()
          H.eq(#sent, 5, "heartbeat not yet due")
          clock = 63
          P.tick()
          H.eq(#sent, 7, "heartbeat at 60 s")
          -- Outside a party nothing is sent.
          patch(P, { groupKind = function() return "raid" end }, function()
            clock = 200
            P.tick()
            H.eq(#sent, 7)
          end)
        end)
      end)
    end)
  end)

  H.it("a hello is answered once with hello and state, never ping-ponged", function()
    local sent, clock = {}, 100
    patch(ns.Compat, {
      sendAddonMessage = function(_, text)
        sent[#sent + 1] = text
        return true, 0, { Success = 0 }
      end,
      safeString = function(v) return type(v) == "string" and v or nil end,
      playerRealm = function() return "Elune" end,
    }, function()
      patch(P, {
        now = function() return clock end,
        groupKind = function() return "party" end,
        roster = function() return ROSTER end,
      }, function()
        patch(ns, { lastWorld = world(), lastResult = { current = { quest = 1177, kind = "complete" } } }, function()
          freshStatus()
          P.status.lastBurst, P.status.lastHello = 90, 50
          P.status.lastSig = P.signature(P.ownPayload())
          P.onAddonMessage("TrueLevel", "H|1|0.16.0", "PARTY", "Bob")
          P.tick()
          H.eq(sent[1], "H|1|" .. ns.version)
          H.eq(sent[2], "S|1|12|1445|1177|c|1")
          local n = #sent
          -- Bob answers our hello; we said hello 4 s ago, so no answer back.
          clock = 104
          P.onAddonMessage("TrueLevel", "H|1|0.16.0", "PARTY", "Bob")
          P.tick()
          H.eq(#sent, n, "no reply inside HELLO_REPLY_SECONDS")
        end)
      end)
    end)
  end)
end)

H.describe("0.16.0 party sync: window lines and route bonus", function()
  local function titleOf(qid)
    return ({ [1177] = "Hungry!", [1178] = "Goblin Sponsorship" })[qid]
  end

  H.it("lines use your own titles, never received text", function()
    P.reset()
    recv("S|1|12|1445|1177|c|1", "Bob", 1)
    recv("Q|1|1|1/1|1177:2/8,1178:1/1,4242:0/1", "Bob", 1)
    local w = ns.Snapshot.fromTest({
      level = 12, mapID = DUST,
      onQuest = {
        [1177] = { objectives = { { numFulfilled = 5, numRequired = 8 } } },
        [1178] = { complete = true, objectives = {} },
      },
    })
    local lines = P.lines(w, P.members(), titleOf)
    H.eq(lines[1], "Bob (12): Hungry!")
    H.eq(lines[2], "Shared: Hungry!, Goblin Sponsorship")
    H.eq(lines[3], "They need: Hungry! (2/8)")
    H.eq(#lines, 3, "4242 is not in your log, 1178 is not behind")
    H.eq(#P.lines(w, {}, titleOf), 0, "hidden when nobody is synced")
    P.reset()
  end)

  H.it("the bonus is score only, same zone only, and stays inside the weight band", function()
    local function step(id, quest, x)
      return { id = id, kind = "complete", quest = quest, title = id, qlevel = 12, where = { mapID = DUST, x = x, y = 45.5 } }
    end
    local w = ns.Snapshot.fromTest({
      level = 12, class = "WARRIOR", race = "Human", faction = "Alliance",
      mapID = DUST, x = 66.3, y = 45.5, completed = {},
      onQuest = { [91001] = { objectives = {} }, [91002] = { objectives = {} } },
    })
    local near, shared = step("near", 91001, 66.4), step("shared", 91002, 67.0)
    local function decorate(st)
      local yards = ns.Planner.stepYards(st, w, w)
      return {
        step = st, yards = yards, index = 1,
        score = ns.Planner.score(st, w, DUST, 1, { from = w }),
        weight = ns.Planner.nearbyWeight(st, yards, w),
      }
    end
    P.reset()
    local base = decorate(shared)
    local baseNear = decorate(near)
    patch(P, { now = function() return 10 end }, function()
      recv("S|1|12|1445|0|g|1", "Bob", 10)
      recv("Q|1|1|1/1|91002:0/1", "Bob", 10)
      local withBonus = decorate(shared)
      H.eq(withBonus.score - base.score, P.ROUTE_BONUS, "score moves by exactly the bonus")
      H.eq(withBonus.weight, base.weight, "nearbyWeight is untouched")
      H.eq(decorate(near).score, baseNear.score, "an unshared quest gets nothing")
      H.isTrue(base.weight > baseNear.weight, "fixture: the shared step is farther")
      H.isTrue(ns.Planner.compareRanked(decorate(near), withBonus), "the nearer step still ranks first")
      -- Member in another zone: no bonus.
      recv("S|1|12|1413|0|g|2", "Bob", 10)
      H.eq(decorate(shared).score, base.score, "member in another zone")
      -- Routing off: no bonus.
      recv("S|1|12|1445|0|g|3", "Bob", 10)
      patch(ns.Settings, { get = function(k) return k ~= "partyRouting" end }, function()
        H.eq(decorate(shared).score, base.score, "Party-aware routing off")
      end)
      -- Negative control: back on, the bonus returns.
      H.eq(decorate(shared).score - base.score, P.ROUTE_BONUS)
    end)
    P.reset()
    H.isTrue(P.ROUTE_BONUS < ns.Planner.HYSTERESIS_SCORE, "never flips a held pick alone")
    H.eq(P.routeBonus(91002, BARRENS, {}, {}, nil), 0)
  end)

  H.it("cleanup: no member or send state leaks into later specs", function()
    P.reset()
    freshStatus()
    H.isNil(next(P.members()))
  end)
end)

H.describe("0.16.0 party sync: fix round", function()
  local enum = { Success = 0, AddonMessageThrottle = 3, NotInGroup = 5, ChannelThrottle = 8, GeneralError = 9 }
  local function world()
    return ns.Snapshot.fromTest({
      level = 12, mapID = DUST,
      onQuest = { [1177] = { objectives = { { numFulfilled = 2, numRequired = 8 } } } },
    })
  end

  H.it("a burst that fails midway keeps lastSig and the due flags, and retries", function()
    local sent, clock, failNext = {}, 0, true
    patch(ns.Compat, {
      sendAddonMessage = function(_, text)
        if failNext and #sent == 1 then
          failNext = false
          return true, enum.AddonMessageThrottle, enum
        end
        sent[#sent + 1] = text
        return true, 0, enum
      end,
    }, function()
      patch(P, {
        now = function() return clock end,
        groupKind = function() return "party" end,
        roster = function() return ROSTER end,
      }, function()
        patch(ns, { lastWorld = world(), lastResult = { current = { quest = 1177, kind = "complete" } } }, function()
          freshStatus()
          P.status.helloDue = true
          P.tick()
          H.eq(#sent, 1, "hello went, the state hit the throttle")
          H.isNil(P.status.lastSig, "not marked sent")
          H.isNil(P.status.lastHello)
          H.isTrue(P.status.helloDue, "still due")
          H.isFalse(P.status.disabled, "a throttle never disables")
          clock = 1
          P.tick()
          H.eq(#sent, 1, "retry waits out the 3 s throttle")
          clock = 3
          P.tick()
          H.eq(#sent, 4, "whole burst resent: hello, S, Q")
          H.isTrue(P.status.lastSig ~= nil)
          H.eq(P.status.lastHello, 3)
          H.isFalse(P.status.helloDue)
        end)
      end)
    end)
  end)

  H.it("Compat.groupKind asks for the home group so instance groups are not party", function()
    local seen = {}
    patch(_G, {
      LE_PARTY_CATEGORY_HOME = 1,
      IsInGroup = function(cat) seen.group = cat; return cat == 1 end,
      IsInRaid = function(cat) seen.raid = cat; return false end,
    }, function()
      H.eq(ns.Compat.groupKind(), "party")
      H.eq(seen.group, 1)
      H.eq(seen.raid, 1)
    end)
    patch(_G, {
      LE_PARTY_CATEGORY_HOME = 1,
      IsInGroup = function(cat) return cat ~= 1 end,
      IsInRaid = function() return false end,
    }, function()
      H.eq(ns.Compat.groupKind(), "solo", "in an LFG group only")
    end)
  end)

  H.it("disabled and notified clear on a group change and when the setting toggles", function()
    local kind = "solo"
    patch(P, { groupKind = function() return kind end, roster = function() return ROSTER end }, function()
      freshStatus()
      P.status.lastKind = "solo"
      P.status.disabled, P.status.notified = true, true
      P.onRoster()
      H.isTrue(P.status.disabled, "same kind: still disabled")
      kind = "party"
      P.onRoster()
      H.isFalse(P.status.disabled)
      H.isFalse(P.status.notified)
      P.status.disabled, P.status.notified = true, true
      P.resetDisabled()
      H.isFalse(P.status.disabled)
      H.isFalse(P.status.notified)
    end)
    freshStatus()
  end)

  H.it("a hello goes out once per new member, not on every roster update", function()
    local roster = { BOB }
    patch(P, { groupKind = function() return "party" end, roster = function() return roster end,
               now = function() return 5 end }, function()
      freshStatus()
      P.onRoster()
      H.isTrue(P.status.helloDue)
      P.status.helloDue = false
      P.onRoster()
      P.onRoster()
      H.isFalse(P.status.helloDue, "same member, no new hello")
      roster = { BOB, ANN }
      P.onRoster()
      H.isTrue(P.status.helloDue, "a new member")
      P.status.helloDue = false
      roster = { ANN }
      P.onRoster()
      roster = { ANN, BOB }
      P.onRoster()
      H.isTrue(P.status.helloDue, "Bob left and came back")
    end)
    P.reset()
    freshStatus()
  end)

  H.it("older seq is ignored; a wrap, a restart or a hello resets", function()
    P.reset()
    H.isTrue(recv("S|1|10|1445|0|g|50", "Bob", 1))
    H.isFalse(recv("S|1|99|1445|0|g|49", "Bob", 2), "older S")
    H.eq((onlyMember()).level, 10)
    P.reset()
    recv("S|1|10|1445|0|g|50", "Bob", 1)
    H.isFalse(recv("Q|1|49|1/1|1177:2/8", "Bob", 2), "older Q set dropped")
    H.isNil(next((onlyMember()).quests))
    H.isTrue(recv("Q|1|50|1/1|1177:2/8", "Bob", 2), "current Q set accepted")
    recv("S|1|10|1445|0|g|999990", "Bob", 2)
    H.isTrue(recv("S|1|11|1445|0|g|3", "Bob", 3), "wrap: far lower seq is accepted")
    H.eq((onlyMember()).level, 11)
    -- A hello clears the stored seq.
    recv("S|1|12|1445|0|g|900000", "Bob", 4)
    H.isTrue(recv("H|1|0.16.0", "Bob", 5))
    H.isTrue(recv("S|1|13|1445|0|g|2", "Bob", 6))
    H.eq((onlyMember()).level, 13)
    P.reset()
  end)

  H.it("a member keeps one entry when the GUID shows up later; a new GUID is a new player", function()
    P.reset()
    local noGuid = { unit = "party1", name = "Bob", realm = "" }
    P.receive("TrueLevel", "S|1|10|1445|0|g|1", "PARTY", "Bob", 1, { noGuid }, "Elune")
    P.receive("TrueLevel", "S|1|10|1445|0|g|2", "PARTY", "Bob", 2, { BOB }, "Elune")
    local _, n = onlyMember()
    H.eq(n, 1, "GUID appearing later does not re-key")
    H.isFalse(P.expire(3, { BOB }), "still in the roster")
    local other = { unit = "party1", name = "Bob", realm = "", guid = "Player-9-0009" }
    H.isTrue(P.receive("TrueLevel", "S|1|40|1445|0|g|1", "PARTY", "Bob", 4, { other }, "Elune"))
    local m, n2 = onlyMember()
    H.eq(n2, 1)
    H.eq(m.level, 40, "namesake with another GUID starts fresh")
    P.reset()
  end)

  H.it("receive reports a change only when a stored field differs", function()
    P.reset()
    H.isTrue(recv("S|1|10|1445|0|g|1", "Bob", 1))
    H.isFalse(recv("S|1|10|1445|0|g|2", "Bob", 20), "same fields, new seq")
    H.eq((onlyMember()).lastSeen, 20, "lastSeen still moves")
    H.isTrue(recv("S|1|11|1445|0|g|3", "Bob", 21))
    H.isTrue(recv("Q|1|3|1/1|1177:2/8", "Bob", 22))
    H.isFalse(recv("Q|1|3|1/1|1177:2/8", "Bob", 23), "same quests")
    H.isTrue(recv("Q|1|4|1/1|1177:3/8", "Bob", 24), "progress moved")
    local ok, action = P.receive("TrueLevel", "H|1|0.16.0", "PARTY", "Bob", 25, ROSTER, "Elune")
    H.isTrue(ok)
    H.eq(action, "hello")
    local again, action2 = P.receive("TrueLevel", "H|1|0.16.0", "PARTY", "Bob", 26, ROSTER, "Elune")
    H.isFalse(again, "same version")
    H.eq(action2, "hello", "a repeated hello is still answered by the runtime")
    P.reset()
  end)

  H.it("matchSender drops yourself and prefers blank-realm entries for a bare name", function()
    local me = { unit = "party1", name = "Me", realm = "", guid = "G1" }
    H.isNil(P.matchSender("Me", { me }, "Elune", "Me"), "your own name, realm blank")
    H.isNil(P.matchSender("Me-Elune", { me }, "Elune", "Me"), "your own name and realm")
    local foreign = { unit = "party2", name = "Me", realm = "Stormrage", guid = "G2" }
    H.eq(P.matchSender("Me-Stormrage", { foreign }, "Elune", "Me"), foreign, "a namesake on another realm is fine")
    local both = { { unit = "party1", name = "Cal", realm = "Stormrage" }, { unit = "party2", name = "Cal", realm = "" } }
    H.eq(P.matchSender("Cal", both, "Elune", "Me"), both[2], "bare name prefers the blank realm")
    local twoBlank = { both[2], { unit = "party3", name = "Cal", realm = "" } }
    H.isNil(P.matchSender("Cal", twoBlank, "Elune", "Me"), "still ambiguous")
    H.eq(P.matchSender("Cal-Stormrage", both, "Elune", "Me"), both[1], "named realm still resolves")
  end)

  H.it("partyBonus reads the member list and each zone once per plan", function()
    local lists, parents = 0, 0
    local real = P.members
    local w = ns.Snapshot.fromTest({
      level = 12, mapID = DUST, onQuest = { [91002] = { objectives = {} }, [91003] = { objectives = {} } },
    })
    P.reset()
    recv("S|1|12|1445|0|g|1", "Bob", 10)
    recv("Q|1|1|1/1|91002:0/1,91003:0/1", "Bob", 10)
    patch(P, { now = function() return 10 end, members = function(now) lists = lists + 1; return real(now) end }, function()
      patch(ns.Compat, { mapParentID = function() parents = parents + 1; return nil end }, function()
        local ctx = { partyCache = {} }
        local a = { kind = "complete", quest = 91002, where = { mapID = DUST } }
        local b = { kind = "complete", quest = 91003, where = { mapID = DUST } }
        H.eq(ns.Planner.partyBonus(a, w, 99999, ctx), 0, "member's zone is DUST, step zone differs")
        ns.Planner.partyBonus(b, w, 99999, ctx)
        ns.Planner.partyBonus(a, w, 99999, ctx)
        H.eq(lists, 1, "one member list per plan")
        H.eq(parents, 1, "each unknown map walked once (member DUST is a known zone)")
      end)
    end)
    P.reset()
  end)

  H.it("Compat.mapParentID survives an error and a secret", function()
    patch(_G, { C_Map = { GetMapInfo = function() error("boom") end } }, function()
      H.isNil(ns.Compat.mapParentID(5))
    end)
    patch(_G, { C_Map = { GetMapInfo = function() return { parentMapID = 7 } end } }, function()
      H.eq(ns.Compat.mapParentID(5), 7)
    end)
  end)

  H.it("cleanup after the fix round", function()
    P.reset()
    freshStatus()
    H.isNil(next(P.members()))
  end)
end)
