-- Forever-only quests (ids >= 80000) a player meets on a guide route must
-- have somewhere to point the arrow. A quest is in scope when a registered
-- guide step names it, or when it is in Z[] (quests that start there) for a
-- zone a guide step stands in. It fails when it has kill, object or item
-- objectives and none of them has a location: no spawned N[] or O[] row, and
-- for an item no spawned dropper or chest in I[], no vendor (V[]) and no
-- recipe (R[]). Talk-only and explore quests have no such objectives and are
-- not judged.
--
-- 2026-12-08: tools/refresh_forever.lua filled Forever objective rows from
-- QuestieDB; 97420 "Reduce, Reuse, Reconcile" had no I[277986] row before.
local H = arg.harness
local ns = TrueLevel

local FOREVER = 80000

-- In-scope Forever quests QuestieDB gives no location for either, as of the
-- 2026-12-08 refresh. Shrink only: remove an id when it gains a location.
local NO_LOCATION_YET = {
  80411, 81789, 81817, 81820, 81833, 81834, 81858, 81859, 81860, 81865,
  89228, 91500, 91610, 91738, 91753, 92065, 92456, 92749, 92753, 92754,
  92755, 92814, 93041, 94004, 94212, 94215, 94219, 94220, 94228, 94229,
  94235, 94237, 94239, 94242, 94246, 94247, 94248, 94251, 94253, 94255,
  94256, 94263, 94284, 94293, 94296, 94301, 94308, 94311, 94313, 94314,
  94315, 94322, 94340, 94358, 94497, 94499, 94500, 95195, 95647, 95775,
  95776, 95787, 95788, 95789, 95791, 95810, 96075, 96076, 96088, 96135,
  96222, 96264, 96377, 96602, 96603, 96772, 96773, 96800, 96986, 97130,
  98815, 98824,
  -- Library book quests: the only object linked was the quest's own start object.
  84395, 84396, 84397, 84398, 84399, 84400, 84401, 84402,
}

local function spawned(row)
  return row ~= nil and type(row[2]) == "table" and #row[2] > 0
end

local function located(QD, q)
  local total, found = 0, 0
  for _, id in ipairs(q[17] or {}) do
    total = total + 1
    if spawned(QD.N[id]) then found = found + 1 end
  end
  for _, id in ipairs(q[18] or {}) do
    total = total + 1
    if spawned(QD.O[id]) then found = found + 1 end
  end
  for _, id in ipairs(q[19] or {}) do
    total = total + 1
    local ok = (QD.V and QD.V[id]) or (QD.R and QD.R[id])
    local row = QD.I[id]
    if row then
      for _, nid in ipairs(row[1] or {}) do
        if spawned(QD.N[nid]) then ok = true end
      end
      for _, oid in ipairs(row[2] or {}) do
        if spawned(QD.O[oid]) then ok = true end
      end
    end
    if ok then found = found + 1 end
  end
  return total == 0 or found > 0
end

-- Forever quest ids a guide route reaches, sorted.
local function inScope(QD, guides)
  local seen, zones = {}, {}
  for _, guide in ipairs(guides) do
    for _, st in ipairs(guide.steps) do
      if type(st.quest) == "number" and st.quest >= FOREVER then
        seen[st.quest] = true
      end
      if st.where and st.where.mapID then
        zones[st.where.mapID] = true
      end
    end
  end
  for ui in pairs(zones) do
    for _, qid in ipairs(QD.Z[ui] or {}) do
      if qid >= FOREVER then
        seen[qid] = true
      end
    end
  end
  local out = {}
  for qid in pairs(seen) do
    if QD.Q[qid] then
      out[#out + 1] = qid
    end
  end
  table.sort(out)
  return out
end

local function unlocated(QD, guides)
  local allowed = {}
  for _, id in ipairs(NO_LOCATION_YET) do
    allowed[id] = true
  end
  local bad = {}
  for _, qid in ipairs(inScope(QD, guides)) do
    if not allowed[qid] and not located(QD, QD.Q[qid]) then
      bad[#bad + 1] = qid
    end
  end
  return bad
end

H.describe("2026-12-08 guard: Forever quests on a guide route have an objective location", function()
  H.it("no in-scope Forever quest outside NO_LOCATION_YET lacks every objective location", function()
    local bad = unlocated(ns._QD, ns.Registry.list())
    H.eq(#bad, 0, "Forever quests with no objective location: " .. table.concat(bad, ", "))
  end)

  H.it("97420 Reduce, Reuse, Reconcile points at the Drum of Crude Oil in Stranglethorn", function()
    local QD = ns._QD
    H.eq(QD.Q[97420][19][1], 277986)
    H.isTrue(located(QD, QD.Q[97420]), "97420 has a location")
    H.eq(QD.O[665153][2][1][1], 1434, "Drum of Crude Oil object is in Stranglethorn Vale")
  end)

  H.it("negative control: dropping I[277986] flags 97420 when a guide reaches it", function()
    local QD = ns._QD
    local guide = { id = "neg", steps = { { id = "neg-1", quest = 97420 } } }
    H.eq(#unlocated(QD, { guide }), 0, "located before the break")
    local saved = QD.I[277986]
    QD.I[277986] = nil
    local ok, bad = pcall(unlocated, QD, { guide })
    QD.I[277986] = saved
    H.isTrue(ok, tostring(bad))
    H.eq(#bad, 1)
    H.eq(bad[1], 97420)
  end)

  H.it("NO_LOCATION_YET only shrinks, and every id in it is still unlocated", function()
    local LIMIT = 90 -- may only shrink: lower this when you remove ids
    H.isTrue(#NO_LOCATION_YET <= LIMIT, "NO_LOCATION_YET has " .. #NO_LOCATION_YET .. " ids, limit is " .. LIMIT)
    for _, id in ipairs(NO_LOCATION_YET) do
      H.isTrue(not located(ns._QD, ns._QD.Q[id]), "remove " .. id .. " from NO_LOCATION_YET")
    end
  end)
end)
