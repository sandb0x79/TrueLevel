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

  H.it("classifySend: throttle is transient, a raised call or false fails", function()
    local enum = { Success = 0, AddonMessageThrottle = 3, NotInGroup = 5, ChannelThrottle = 8, GeneralError = 9 }
    H.eq(P.classifySend(true, 0, enum), "ok")
    H.eq(P.classifySend(true, nil, nil), "ok")
    H.eq(P.classifySend(true, true, nil), "ok")
    H.eq(P.classifySend(true, 3, enum), "transient")
    H.eq(P.classifySend(true, 8, enum), "transient")
    H.eq(P.classifySend(true, 9, enum), "failed")
    H.eq(P.classifySend(true, false, nil), "failed")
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
          H.eq(sent[1], "H|1|0.16.0", "first burst says hello")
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
          H.eq(sent[1], "H|1|0.16.0")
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
