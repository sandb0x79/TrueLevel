local H = arg.harness
local ns = TrueLevel

-- Library mode: arg[0] is tests/run.lua, so ingest returns helpers.
local ingest = dofile(TrueLevelRoot .. "/tools/ingest_recorded.lua")

H.describe("ingest aggregation", function()
  H.it("clusters many samples into a few spawn points", function()
    local bucket = {}
    for i = 1, 20 do
      bucket[#bucket + 1] = { ui = 1429, x = 48.8 + (i % 3) * 0.1, y = 41.6, n = 1 }
    end
    for i = 1, 15 do
      bucket[#bucket + 1] = { ui = 1429, x = 72.0, y = 80.0 + (i % 2) * 0.2, n = 2 }
    end
    local packed = ingest.cluster_bucket(bucket, 4)
    H.eq(#packed, 1)
    H.eq(packed[1][1], 1429)
    H.isTrue(#packed[1][2] >= 2 and #packed[1][2] <= 4)
    local sawNorth, sawSE
    for i = 1, #packed[1][2] do
      local x, y = packed[1][2][i][1], packed[1][2][i][2]
      if x > 47 and x < 51 and y > 40 and y < 43 then
        sawNorth = true
      end
      if x > 70 and y > 78 then
        sawSE = true
      end
    end
    H.isTrue(sawNorth, "expected Northshire cluster")
    H.isTrue(sawSE, "expected second cluster")
  end)

  H.it("merges two recorder stores without duplicating accepts", function()
    local a = ns.Recorder.defaults()
    a.accept[7] = { npc = 197, obj = 0, ui = 1429, x = 48.8, y = 41.6 }
    a.npc[197] = { { ui = 1429, x = 48.8, y = 41.6, n = 1 } }
    local b = ns.Recorder.defaults()
    b.accept[7] = { npc = 197, obj = 0, ui = 1429, x = 49.0, y = 42.0 }
    b.accept[12] = { npc = 234, obj = 0, ui = 1436, x = 56.3, y = 47.5 }
    b.npc[197] = { { ui = 1429, x = 48.9, y = 41.7, n = 3 } }
    ingest.merge_store(a, b)
    H.eq(a.accept[7].x, 48.8) -- first write wins for accept
    H.eq(a.accept[12].npc, 234)
    H.eq(#a.npc[197], 2)
  end)
end)
