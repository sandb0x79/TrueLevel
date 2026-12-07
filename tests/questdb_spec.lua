local H = arg.harness
local ns = TrueLevel

H.describe("quest DB load", function()
  H.it("loads generated Forever tables", function()
    H.isTrue(ns.QuestDB.ready(), "QuestDB.ready")
    H.notNil(ns._QD.Q)
    H.notNil(ns._QD.N)
    H.notNil(ns._QD.Z)
    H.notNil(ns._QD.backbone)
  end)

  H.it("has both-faction coverage in the classic 1-60 outdoor maps", function()
    local n = 0
    for _ in pairs(ns._QD.Q) do
      n = n + 1
    end
    H.isTrue(n > 4000, "expected thousands of quests, got " .. n)
    H.notNil(ns._QD.Z[1429], "Elwynn")
    H.notNil(ns._QD.Z[1436], "Westfall")
    H.notNil(ns._QD.Z[1441], "Thousand Needles")
    H.notNil(ns._QD.Z[1411], "Durotar")
    H.notNil(ns._QD.Z[1445], "Dustwallow")
    H.isTrue(#ns._QD.Z[1441] > 20, "TN should have a real quest list")
    H.isTrue(#ns._QD.Z[1411] > 10, "Durotar should have a real quest list")
  end)

  H.it("loads in a reasonable Lua 5.1 memory budget", function()
    collectgarbage("collect")
    local kb = collectgarbage("count")
    H.isTrue(kb < 25000, "loaded addon+DB used " .. string.format("%.1f", kb) .. " KB")
  end)

  H.it("knows starter quests used by the planner scenarios", function()
    H.eq(ns.QuestDB.name(7), "Kobold Camp Cleanup")
    H.eq(ns.QuestDB.name(12), "The People's Militia")
    H.eq(ns.QuestDB.name(788), "Cutting Teeth")
    H.eq(ns.QuestDB.name(1149), "Test of Faith")
    H.eq(ns.QuestDB.name(1204), "Mudrock Soup and Bugs")
    H.eq(ns.QuestDB.factionOf(ns.QuestDB.row(7)[4]), "Alliance")
    H.eq(ns.QuestDB.factionOf(ns.QuestDB.row(788)[4]), "Horde")
  end)
end)

H.describe("quest DB integrity", function()
  H.it("has no dangling starter/ender/objective entity refs and coords in range", function()
    local dangling, badCoord, missingNext, n = 0, 0, 0, 0
    local Q, N, O = ns._QD.Q, ns._QD.N, ns._QD.O
    local function checkIds(list, lookup)
      if type(list) ~= "table" then
        return
      end
      for i = 1, #list do
        if not lookup[list[i]] then
          dangling = dangling + 1
        end
      end
    end
    local function checkPacked(packed)
      if type(packed) ~= "table" then
        return
      end
      for i = 1, #packed do
        local ui, pts = packed[i][1], packed[i][2]
        if type(ui) ~= "number" or ui < 1400 or ui > 3000 then
          badCoord = badCoord + 1
        end
        if type(pts) == "table" then
          for j = 1, #pts do
            local x, y = pts[j][1], pts[j][2]
            if type(x) ~= "number" or type(y) ~= "number" or x < 0 or x > 100 or y < 0 or y > 100 then
              badCoord = badCoord + 1
            end
          end
        end
      end
    end
    for id, q in pairs(Q) do
      n = n + 1
      checkIds(q[9], N)
      checkIds(q[12], N)
      checkIds(q[17], N)
      checkIds(q[10], O)
      checkIds(q[13], O)
      checkIds(q[18], O)
      local nxt = q[8]
      if nxt and nxt ~= 0 and not Q[nxt] then
        missingNext = missingNext + 1
      end
    end
    for _, row in pairs(N) do
      checkPacked(row[2])
    end
    for _, row in pairs(O) do
      checkPacked(row[2])
    end
    H.isTrue(n > 4000)
    H.isTrue(dangling < 80, "too many dangling entity refs: " .. dangling)
    H.eq(badCoord, 0, "coords out of range: " .. badCoord)
    H.isTrue(missingNext < 30, "unresolvable nextQuestInChain: " .. missingNext)
  end)

  H.it("resolves a starter chain (preQuestSingle points at a real quest)", function()
    local q = ns.QuestDB.row(7)
    H.notNil(q)
    local pre = q[14]
    H.isTrue(type(pre) == "table" and pre[1] ~= nil, "Kobold Cleanup should have a prereq")
    H.notNil(ns.QuestDB.row(pre[1]))
    H.isFalse(ns.QuestDB.prereqsMet(7, { completed = {} }))
    H.isTrue(ns.QuestDB.prereqsMet(7, { completed = { [pre[1]] = true } }))
  end)

  H.it("maps Northshire / Elwynn starter NPC onto uiMapID 1429", function()
    local w = ns.QuestDB.starterWhere(7)
    H.notNil(w)
    H.eq(w.mapID, 1429)
    H.isTrue(w.x > 40 and w.x < 55)
    H.isTrue(w.y > 35 and w.y < 50)
    -- Converted from cMaNGOS world coords; Forever-verified McBride is 48.8, 41.6.
    H.isTrue(math.abs(w.x - 48.8) < 1.5, "McBride x " .. tostring(w.x))
    H.isTrue(math.abs(w.y - 41.6) < 1.5, "McBride y " .. tostring(w.y))
  end)
end)
