local H = arg.harness
local ns = TrueLevel

H.describe("guide format", function()
  H.it("validates the Human 1-10 guide", function()
    local guide = ns.Registry.get("alliance-human-1-10")
    H.notNil(guide)
    local errors = ns.Format.validate(guide)
    H.eq(#errors, 0, table.concat(errors, "; "))
  end)

  H.it("registers a unique id for every Human 1-10 step", function()
    local guide = ns.Registry.get("alliance-human-1-10")
    local seen = {}
    for i = 1, #guide.steps do
      local id = guide.steps[i].id
      H.isFalse(seen[id], "duplicate " .. tostring(id))
      seen[id] = true
    end
  end)

  H.it("starts a fresh Human in Northshire on A Threat Within", function()
    local guide = ns.Registry.get("alliance-human-1-10")
    local world = ns.Snapshot.fromTest({
      level = 1,
      class = "WARRIOR",
      race = "Human",
      faction = "Alliance",
    })
    local r = ns.Engine.resolve(guide, world, ns.Progress.newEmpty())
    H.eq(r.current.id, "n-783-a")
    H.eq(r.current.quest, 783)
  end)

  H.it("a Human who turned in 783 and has 7 in the log is sent to Eagan next", function()
    local guide = ns.Registry.get("alliance-human-1-10")
    local world = ns.Snapshot.fromTest({
      level = 2,
      class = "WARRIOR",
      race = "Human",
      faction = "Alliance",
      completed = { [783] = true },
      onQuest = {
        [7] = { complete = false, objectives = { { finished = false, numFulfilled = 3, numRequired = 10 } } },
      },
    })
    local r = ns.Engine.resolve(guide, world, ns.Progress.newEmpty())
    H.eq(r.current.id, "n-5261-a")
  end)

  H.it("completed Northshire kobold campaign plus wolves lands in Goldshire-bound steps", function()
    local guide = ns.Registry.get("alliance-human-1-10")
    local done = {
      [783] = true, [7] = true, [15] = true, [21] = true, [54] = true,
      [5261] = true, [33] = true, [18] = true, [6] = true,
      [3903] = true, [3904] = true, [3905] = true, [2158] = true,
      [3100] = true,
    }
    local world = ns.Snapshot.fromTest({
      level = 6,
      class = "WARRIOR",
      race = "Human",
      faction = "Alliance",
      completed = done,
    })
    local r = ns.Engine.resolve(guide, world, ns.Progress.newEmpty())
    H.notNil(r.current)
    -- 54 is already complete, so the Goldshire bind/travel steps count as passed
    H.eq(r.current.id, "g-60-a")
  end)

  H.it("rejects a guide with a duplicate step id", function()
    local errors = ns.Format.validate({
      id = "bad",
      title = "Bad",
      steps = {
        { id = "a", kind = "goto", text = "x" },
        { id = "a", kind = "goto", text = "y" },
      },
    })
    H.isTrue(#errors > 0)
  end)

  H.it("picks the Human guide for a Human Alliance snapshot", function()
    local g = ns.Registry.pickDefault({ race = "Human", faction = "Alliance" })
    H.eq(g.id, "alliance-human-1-10")
  end)
end)

H.describe("util", function()
  H.it("normalizes 0-1 map positions to percents", function()
    local x, y = ns.Util.toPercent(0.482, 0.428)
    H.eq(math.floor(x * 10 + 0.5) / 10, 48.2)
    H.eq(math.floor(y * 10 + 0.5) / 10, 42.8)
  end)

  H.it("distance is zero at the same point whether 0-1 or 0-100", function()
    local d = ns.Util.distance(0.5, 0.5, 50, 50)
    H.isTrue(d < 0.001)
  end)

  H.it("arrow rotation is defined for a point due north", function()
    local rot = ns.Util.arrowRotationWorld(0, 0, 10, 0, 0)
    H.notNil(rot)
    H.isTrue(math.abs(rot) < 0.01, "facing north at a north target should be ~0")
  end)

  H.it("arrow rotates clockwise (negative) toward a target due east", function()
    local rot = ns.Util.arrowRotationWorld(0, 0, 0, -10, 0)
    H.notNil(rot)
    H.isTrue(math.abs(rot - (-math.pi / 2)) < 0.01, "east of north-facing should be -pi/2, got " .. tostring(rot))
  end)

  H.it("Theramore Vimes is southeast, so a north-facing player turns right not left", function()
    local aim = ns.Util.arrowAim(1445, 66.7, 47.2, 1445, 68.2, 48.6, 0)
    H.notNil(aim.rotation)
    H.isTrue(aim.rotation < 0, "SE must be clockwise (right) from north, got " .. tostring(aim.rotation))
    H.isTrue(math.abs(aim.rotation) > math.pi / 4 and math.abs(aim.rotation) < math.pi,
      "SE heading should be a rear-right turn, got " .. tostring(aim.rotation))
  end)
end)
