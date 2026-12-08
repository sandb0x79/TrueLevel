local H = arg.harness
local ns = TrueLevel

local function world(fields)
  return ns.Snapshot.fromTest(fields)
end

local function progress()
  return ns.Progress.newEmpty()
end

local function current(guide, w, p)
  local r = ns.Engine.resolve(guide, w, p or progress())
  return r.current and r.current.id, r
end

local function theramoreRogue(onQuest)
  return world({
    level = 34,
    class = "ROGUE",
    race = "Human",
    faction = "Alliance",
    mapID = 1445,
    zone = "Dustwallow Marsh",
    x = 66.4,
    y = 45.2,
    onQuest = onQuest,
  })
end

local function pickupTitles(r)
  local titles = {}
  if not r.pickups then
    return titles
  end
  for i = 1, #r.pickups do
    titles[#titles + 1] = r.pickups[i].title or r.pickups[i].id
  end
  return titles
end

local function hasPickup(r, titleOrId)
  if not r.pickups then
    return false
  end
  for i = 1, #r.pickups do
    local s = r.pickups[i]
    if s.title == titleOrId or s.id == titleOrId or tostring(s.quest) == tostring(titleOrId) then
      return true
    end
  end
  return false
end

local function awayHasQuest(r, quest)
  if not r.away then
    return false
  end
  for i = 1, #r.away do
    if r.away[i].quest == quest then
      return true
    end
  end
  return false
end

H.describe("zone-aware planner: Theramore screenshot", function()
  H.it("a 34 Human Rogue in Theramore with Dustwallow + Stromgarde Badges is sent to Dustwallow, not Arathi", function()
    local guide = ns.Registry.get("alliance-30-45")
    local id, r = current(guide, theramoreRogue({
      [682] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 7, text = "Stromgarde Badge: 0/7" } } },
      [1204] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 8, text = "Forked Mudrock Tongue: 0/8" } } },
      [1252] = { complete = false, objectives = {} },
      [1284] = { complete = false, objectives = {} },
      [185] = { complete = false, objectives = { { finished = false } } },
      [1396] = { complete = false, objectives = { { finished = false } } },
    }))
    H.notNil(r.current)
    H.eq(r.current.where.map, "Dustwallow Marsh")
    H.eq(r.current.where.mapID, 1445)
    H.neq(r.current.quest, 682)
    H.neq(id, "a30-682-c")
    H.neq(id, "a30-682-a")
    H.neq(id, "a30-682-t")
    H.eq(r.planMode, "zone")
    H.eq(r.focusMapID, 1445)
    local d = ns.Util.distance(66.4, 45.2, r.current.where.x, r.current.where.y)
    H.isTrue(d ~= nil and d < 40, "expected a near-Theramore Dustwallow action, got " .. tostring(id) .. " d=" .. tostring(d))
  end)

  H.it("suggests Dustwallow pickups he qualifies for and does not have", function()
    local guide = ns.Registry.get("alliance-30-45")
    local _, r = current(guide, theramoreRogue({
      [682] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 7 } } },
      [1204] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 8 } } },
      [1252] = { complete = false, objectives = {} },
      [1284] = { complete = false, objectives = {} },
    }))
    H.isTrue(#(r.pickups or {}) > 0, "expected Dustwallow pickups")
    -- Shady Rest / Jarl pickups he does not have yet
    H.isTrue(hasPickup(r, "The Black Shield") or hasPickup(r, 1253), "missing Black Shield pickup, got " .. table.concat(pickupTitles(r), ", "))
    H.isTrue(hasPickup(r, "Soothing Spices") or hasPickup(r, 1218), "missing Soothing Spices pickup, got " .. table.concat(pickupTitles(r), ", "))
    local hint = ns.Display.pickupHint(r.pickups, 3)
    H.isTrue(hint:find("Soothing Spices") or hint:find("Black Shield"), "required pickups should lead the list, got " .. hint)
    H.isFalse(hasPickup(r, 1204), "Mudrock is already in the log")
    H.isFalse(hasPickup(r, 682), "Stromgarde must not appear as a Dustwallow pickup")
  end)

  H.it("flags Stromgarde Badges as out of the way, not the current step", function()
    local guide = ns.Registry.get("alliance-30-45")
    local _, r = current(guide, theramoreRogue({
      [682] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 7 } } },
      [1204] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 8 } } },
      [1252] = { complete = false, objectives = {} },
      [1284] = { complete = false, objectives = {} },
      [185] = { complete = false, objectives = { { finished = false } } },
      [1396] = { complete = false, objectives = { { finished = false } } },
    }))
    H.neq(r.current and r.current.quest, 682, "Stromgarde 37 is over-level at 34 / +2")
    local later682
    if r.later then
      for i = 1, #r.later do
        if r.later[i].quest == 682 then
          later682 = r.later[i]
        end
      end
    end
    H.isTrue(later682 or awayHasQuest(r, 682), "682 should be Later or away, not current")
    if later682 then
      H.eq(later682.readyAt, 35)
    else
      local hint = ns.Display.awayHint(r.away)
      H.isTrue(hint:find("Stromgarde"), "away hint should name the badges first, got " .. hint)
      H.isTrue(hint:find("Arathi"), "away hint should name Arathi, got " .. hint)
    end
    H.isTrue(awayHasQuest(r, 185), "STV leftovers stay away, not current")
  end)

  H.it("a 34 in Theramore with an empty log is offered a Dustwallow pickup, not Rebel Camp or Arathi", function()
    local guide = ns.Registry.get("alliance-30-45")
    local id, r = current(guide, theramoreRogue({}))
    H.notNil(r.current)
    H.eq(r.current.where.mapID, 1445)
    H.eq(r.current.kind, "accept")
    H.neq(id, "a30-goto-rebel")
    H.neq(r.current.quest, 682)
    H.isTrue(
      r.current.quest == 1218 or r.current.quest == 1253 or r.current.quest == 1284
        or r.current.quest == 1282 or r.current.quest == 1222 or r.current.quest == 1177,
      "expected a level-appropriate Dustwallow pickup, got " .. tostring(id)
    )
    H.neq(r.current.quest, 1204, "Mudrock is +4 red and must not be current")
  end)

  H.it("without a mapID the linear walk stays on Arathi, not Dustwallow (planner needs position)", function()
    local guide = ns.Registry.get("alliance-30-45")
    local id, r = current(guide, world({
      level = 34,
      class = "ROGUE",
      race = "Human",
      faction = "Alliance",
      onQuest = {
        [682] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 7 } } },
      },
    }))
    H.eq(r.planMode, "linear")
    H.eq(r.current.where.map, "Arathi Highlands")
    H.neq(r.current.where.map, "Dustwallow Marsh")
    H.isTrue(id ~= nil, "got " .. tostring(id))
  end)

  H.it("only routes to Arathi once Dustwallow work is gone and nothing later remains", function()
    local guide = ns.Registry.get("alliance-30-45")
    local p = progress()
    for i = 1, #guide.steps do
      local s = guide.steps[i]
      -- Skip everything except 682 so the only leftover in-log work the
      -- planner can act on is Stromgarde Badges (Arathi).
      if s.quest ~= 682 then
        p.skipped[s.id] = true
        if s.quest then
          p.skippedQuests[s.quest] = true
        end
      end
    end
    -- Live log unsinks 682 even if we skipped its accept. Same-zone DB
    -- gap-fill (Stinky, Hungry) would still count as Dustwallow work.
    local w = theramoreRogue({
      [682] = { complete = false, objectives = { { finished = false, numFulfilled = 0, numRequired = 7 } } },
    })
    w.completed = w.completed or {}
    w.completed[1135] = true
    -- A skipped prereq counts as done in the DB gate too, so skipping 1206
    -- releases Jarl Needs a Blade (81570, Dustwallow); mark it done as well.
    w.completed[81570] = true
    w.completed[1177] = true
    w.completed[1222] = true
    local id, r = current(guide, w, p)
    H.notNil(r.current)
    -- 682 is quest 37: over the default +2 slider at 34, so it is Later,
    -- never the main step. Zone advice names the next on-level hub.
    H.neq(r.current.quest, 682)
    local later682
    if r.later then
      for i = 1, #r.later do
        if r.later[i].quest == 682 then
          later682 = r.later[i]
        end
      end
    end
    H.notNil(later682, "Stromgarde stays in Later")
    H.isTrue(
      r.current.zoneAdvice
        or (r.current.where and (r.current.where.mapID == 1434 or r.current.where.mapID == 1443))
        or ((r.current.text or "") .. (r.whyPick or "")):find("Stranglethorn", 1, true)
        or ((r.current.text or "") .. (r.whyPick or "")):find("Desolace", 1, true),
      "expected zone advice or an on-level hub, got "
        .. tostring(id) .. " " .. tostring(r.current and r.current.quest)
    )
  end)
end)

H.describe("The Deserters chain (Theramore 0.6.0 screenshot)", function()
  local function atVimes(onQuest, completed)
    return world({
      level = 34,
      class = "ROGUE",
      race = "Human",
      faction = "Alliance",
      mapID = 1445,
      zone = "Dustwallow Marsh",
      x = 66.7,
      y = 47.2,
      completed = completed,
      onQuest = onQuest,
    })
  end

  H.it("does not show a Deserters turn-in when the quest is not in the log", function()
    local guide = ns.Registry.get("alliance-30-45")
    -- 1285 done so 1286 is the pickup sitting on Vimes.
    local id, r = current(guide, atVimes({}, { [1285] = true }))
    H.notNil(r.current)
    H.neq(r.current.kind, "turnin")
    H.neq(id, "a30-1286-t")
    H.neq(id, "a30-1287-t")
    H.isTrue(
      r.current.kind == "accept" or r.current.kind == "complete",
      "expected a pickup or other local work, got " .. tostring(id) .. " " .. tostring(r.current.kind)
    )
    if r.current.quest == 1286 or r.current.quest == 1287 then
      H.eq(r.current.kind, "accept")
    end
  end)

  H.it("sends an in-log incomplete Deserters (empty objectives) to Balos, not a Vimes turn-in", function()
    local guide = ns.Registry.get("alliance-30-45")
    local p = progress()
    -- Hub pickups would otherwise win; this case is Balos vs Vimes only.
    for i = 1, #guide.steps do
      local s = guide.steps[i]
      if s.kind == "accept" and s.where and s.where.mapID == 1445 and s.quest ~= 1286 then
        p.skipped[s.id] = true
        if s.quest then
          p.skippedQuests[s.quest] = true
        end
      end
    end
    local id, r = current(guide, atVimes({
      [1286] = { complete = false, objectives = {} },
    }), p)
    H.notNil(r.current)
    -- 1286 is quest level 38: red for a 34, so it is Later not current.
    H.neq(r.current.quest, 1286)
    local laterHas
    if r.later then
      for i = 1, #r.later do
        if r.later[i].quest == 1286 then
          laterHas = r.later[i]
        end
      end
    end
    H.notNil(laterHas, "Deserters should sit in Later")
    H.eq(laterHas.readyAt, 36)
  end)

  H.it("only offers the Vimes Deserters turn-in for part 2 once the live log says complete", function()
    local guide = ns.Registry.get("alliance-30-45")
    -- Stand on Vimes: optional 1287-t is while-you're-here, and must beat
    -- a required inn pickup ~150 yd away. From the keep approach (66.7, 47.2)
    -- that pickup would correctly win instead.
    local id, r = current(guide, world({
      level = 34,
      class = "ROGUE",
      race = "Human",
      faction = "Alliance",
      mapID = 1445,
      zone = "Dustwallow Marsh",
      x = 68.2,
      y = 48.6,
      onQuest = { [1287] = { complete = true, objectives = {} } },
      completed = { [1286] = true },
    }))
    H.notNil(r.current)
    H.eq(r.current.quest, 1287)
    H.eq(r.current.kind, "turnin")
    H.isTrue(
      math.abs((r.current.where.x or 0) - 68.2) < 0.3,
      "part 2 turns in at Vimes, got " .. tostring(r.current.where.x) .. "," .. tostring(r.current.where.y)
        .. " id=" .. tostring(id)
    )
  end)

  H.it("refuses a turn-in candidate that is not in the live log", function()
    local step = { kind = "turnin", quest = 1286, title = "The Deserters" }
    H.isFalse(ns.Planner.isActionable(step, world({ onQuest = {} }), "need-turnin"))
    H.isFalse(ns.Planner.isActionable(step, world({
      onQuest = { [1286] = { complete = false, objectives = {} } },
    }), "need-turnin"))
    H.isTrue(ns.Planner.isActionable(step, world({
      onQuest = { [1286] = { complete = true, objectives = {} } },
    }), "need-turnin"))
  end)

  H.it("does not treat empty objectives as ready when starter and ender NPCs differ", function()
    H.isTrue(ns.QuestDB.talkToOtherNpc(1286))
    H.isFalse(ns.Engine.questReady(world({
      onQuest = { [1286] = { complete = false, objectives = {} } },
    }), 1286))
    H.isTrue(ns.Engine.questReady(world({
      onQuest = { [1286] = { complete = true, objectives = {} } },
    }), 1286))
  end)
end)

H.describe("planner helpers", function()
  H.it("builds a backbone of unique mapIDs in guide order", function()
    local guide = ns.Registry.get("alliance-30-45")
    local bb = ns.Planner.backbone(guide)
    H.isTrue(#bb >= 5)
    local seen = {}
    local stv, hills, arathi, dust
    for i = 1, #bb do
      H.isTrue(not seen[bb[i]], "duplicate map " .. tostring(bb[i]))
      seen[bb[i]] = true
      if bb[i] == 1434 then stv = i end
      if bb[i] == 1424 then hills = i end
      if bb[i] == 1417 then arathi = i end
      if bb[i] == 1445 then dust = i end
    end
    H.notNil(stv)
    H.notNil(hills)
    H.notNil(arathi)
    H.notNil(dust)
    H.isTrue(stv < hills, "STV before Hillsbrad")
    H.isTrue(hills < arathi, "Hillsbrad before Arathi")
    H.isTrue(arathi < dust, "Arathi before Dustwallow")
  end)

  H.it("does not treat a complete step as actionable unless the quest is in the log", function()
    local step = { kind = "complete", quest = 682, title = "Stromgarde Badges" }
    H.isFalse(ns.Planner.isActionable(step, world({ onQuest = {} }), "need-complete"))
    H.isTrue(ns.Planner.isActionable(step, world({
      onQuest = { [682] = { complete = false, objectives = { { finished = false } } } },
    }), "need-complete"))
  end)

  H.it("does not offer a follow-up accept before its requiresQuest is turned in", function()
    local step = { kind = "accept", quest = 1258, title = "... and Bugs", requiresQuest = { 1204 } }
    H.isFalse(ns.Planner.isActionable(step, world({
      onQuest = { [1204] = { complete = false, objectives = {} } },
    }), "need-accept"))
    H.isTrue(ns.Planner.isActionable(step, world({
      completed = { [1204] = true },
    }), "need-accept"))
  end)
end)
