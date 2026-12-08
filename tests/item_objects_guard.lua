-- Guard for DB item-to-object links (I[item][2]). A link is mismatched
-- when none of the item's spawned objects lies on any map of a quest that
-- needs the item. A quest's maps: its zone (q[6]), its start and end NPCs
-- (q[9], q[12]), its kill targets (q[17]), its objects (q[18]), and the
-- creatures that drop the same item (I[item][1]). Objects with no spawn
-- cannot misdirect the arrow and are not judged here.
--
-- 0.17.14: Kurzen's Mystery pointed its four tablets at Silverpine
-- signposts (O[1689..1692]) because tools/extract_serverdb.py wrote loot
-- template ids as object ids. Returns a sorted list of item ids.
return function(Q, N, O, I)
  local function addMaps(row, set)
    local packed = row and row[2]
    if type(packed) == "table" then
      for i = 1, #packed do
        set[packed[i][1]] = true
      end
    end
  end
  local function addAll(ids, lookup, set)
    if type(ids) == "table" then
      for i = 1, #ids do
        addMaps(lookup[ids[i]], set)
      end
    end
  end
  local needers = {}
  for qid, q in pairs(Q) do
    if type(q[19]) == "table" then
      for i = 1, #q[19] do
        local it = q[19][i]
        needers[it] = needers[it] or {}
        needers[it][#needers[it] + 1] = qid
      end
    end
  end
  local bad = {}
  for itemId, row in pairs(I) do
    local objs = row[2]
    local spawned = {}
    if type(objs) == "table" then
      for i = 1, #objs do
        local o = O[objs[i]]
        if o and type(o[2]) == "table" then
          spawned[#spawned + 1] = o
        end
      end
    end
    if #spawned > 0 and needers[itemId] then
      local maps = {}
      for _, qid in ipairs(needers[itemId]) do
        local q = Q[qid]
        if q[6] and q[6] ~= 0 then
          maps[q[6]] = true
        end
        addAll(q[9], N, maps)
        addAll(q[12], N, maps)
        addAll(q[17], N, maps)
        addAll(q[18], O, maps)
      end
      addAll(row[1], N, maps)
      local hit = false
      for i = 1, #spawned do
        local packed = spawned[i][2]
        for j = 1, #packed do
          if maps[packed[j][1]] then
            hit = true
          end
        end
      end
      if not hit then
        bad[#bad + 1] = itemId
      end
    end
  end
  table.sort(bad)
  return bad
end
