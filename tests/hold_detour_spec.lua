local H = arg.harness
local ns = TrueLevel

local DUST = 1445

local function resolve(guide, w)
  return ns.Engine.resolve(guide, w, ns.Progress.newEmpty())
end

-- Live report 0.8.0: standing at Mudcrush Durtfeet (4503) right after
-- accepting Hungry! (1177, 0/12 Mirefin Head), with The Deserters (1286)
-- complete. Balos Jacken (5089) is ~550 yd away; the Mirefin Heads are
-- ~1280 yd away. The nearer delivery must win.
local function mudcrushWorld(onQuest)
  return ns.Snapshot.fromTest({
    level = 34,
    class = "ROGUE",
    race = "Human",
    faction = "Alliance",
    mapID = DUST,
    zone = "Dustwallow Marsh",
    x = 35.2,
    y = 38.5,
    onQuest = onQuest or {
      [1177] = {
        complete = false,
        objectives = { { text = "Mirefin Head: 0/12", numFulfilled = 0, numRequired = 12, finished = false } },
      },
      [1286] = { complete = true, objectives = {} },
    },
  })
end

local function hasStep(r, quest, kind)
  if r.current and r.current.quest == quest and r.current.kind == kind then
    return true
  end
  return false
end

H.describe("0.8.0 hold rule: a nearer delivery is not held behind a far objective", function()
  H.it("Mudcrush: Deserters turn-in (Balos ~550 yd) beats Mirefin Heads (~1280 yd)", function()
    local g = ns.Registry.get("alliance-30-45")
    local r = resolve(g, mudcrushWorld())
    H.notNil(r.current, "no current step")
    H.isTrue(hasStep(r, 1286, "turnin"),
      "expected turn-in 1286 at Balos Jacken, got " .. tostring(r.current.kind) .. " "
        .. tostring(r.current.quest) .. " (" .. tostring(r.whyPick) .. ")")
  end)

  H.it("Planner.holdFarTurnin does not hold a delivery nearer than every objective", function()
    local w = mudcrushWorld()
    local balos = { kind = "turnin", quest = 1286, where = { mapID = DUST, x = 36.1, y = 54.3 } }
    local heads = { kind = "complete", quest = 1177, where = { mapID = DUST, x = 30, y = 70 } }
    local cands = { { step = balos }, { step = heads } }
    H.isFalse(ns.Planner.holdFarTurnin(balos, w, true, cands), "Balos is on the way, must not be held")
  end)

  H.it("negative control: a delivery farther than the objective work is still held", function()
    local w = mudcrushWorld()
    -- Delivery across the zone in Theramore; objectives right next to us.
    local far = { kind = "turnin", quest = 1286, where = { mapID = DUST, x = 68, y = 49 } }
    local near = { kind = "complete", quest = 1177, where = { mapID = DUST, x = 37, y = 40 } }
    local cands = { { step = far }, { step = near } }
    H.isTrue(ns.Planner.holdFarTurnin(far, w, true, cands), "Theramore delivery should still be held")
  end)
end)
