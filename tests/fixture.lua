local ns = TrueLevel

local function guide()
  return {
    id = "test-chain",
    title = "Test Chain",
    faction = "Alliance",
    steps = {
      { id = "q1-a", kind = "accept", quest = 1, title = "One", text = "Accept One." },
      { id = "q1-c", kind = "complete", quest = 1, title = "One", text = "Do One." },
      { id = "q1-t", kind = "turnin", quest = 1, title = "One", text = "Turn in One." },
      { id = "goto-camp", kind = "goto", title = "Camp", text = "Run to camp.", where = { mapID = 1429, x = 40, y = 40 } },
      { id = "q2-a", kind = "accept", quest = 2, title = "Two", text = "Accept Two.", requiresQuest = { 1 } },
      { id = "q2-t", kind = "turnin", quest = 2, title = "Two", text = "Turn in Two." },
      { id = "side-a", kind = "accept", quest = 9, title = "Side", text = "Accept side.", optional = true },
      { id = "side-t", kind = "turnin", quest = 9, title = "Side", text = "Turn in side.", optional = true },
      { id = "q3-a", kind = "accept", quest = 3, title = "Three", text = "Accept Three." },
      { id = "ding8", kind = "ding", title = "Level 8", text = "Reach 8.", level = 8 },
      { id = "train", kind = "train", title = "Train", text = "Train.", class = "WARRIOR" },
      { id = "q4-a", kind = "accept", quest = 4, title = "Four", text = "Accept Four." },
    },
  }
end

local function world(fields)
  return ns.Snapshot.fromTest(fields)
end

local function progress()
  return ns.Progress.newEmpty()
end

local function currentId(g, w, p)
  local r = ns.Engine.resolve(g, w, p)
  return r.current and r.current.id, r
end

return {
  guide = guide,
  world = world,
  progress = progress,
  currentId = currentId,
}
