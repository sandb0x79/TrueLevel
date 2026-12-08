-- Guard: every creature objective (Q[q][17]) of a quest that a shipped
-- guide steps through has at least one spawn in DB/Spawns.lua (N[id][2]).
-- A spawnless objective gives the arrow and the in-area check nothing to
-- aim at, so the step never knows the player is standing among the mobs.
--
-- 2026-12-08: Panther Mastery (192) wants Shadowmaw Panther (N[684]),
-- which had no spawns because tools/extract_serverdb.py read only
-- creature.id, and all 77 panther spawns are id 0 with their entry in
-- creature_spawn_entry. The extractor now resolves those side tables.
local H = arg.harness
local ns = TrueLevel

-- Creature objectives of guide quests that have no spawn on purpose, each
-- with its reason. Shrink only: lower LIMIT below when you remove an id.
local ALLOW = {
  -- Tamed Kodo, Kodo Roundup (5561): summoned when the Kodo Kombobulator
  -- tames an Aged Kodo; the dump has no creature row for it.
  [11627] = true,
  -- Screecher Spirit, Screecher Spirits (3520): summoned by Yeh'kinya's
  -- Bramble on a dead screecher; the dump has no creature row for it.
  [8612] = true,
}
local LIMIT = 2

-- Returns sorted "npc (quest)" strings for spawnless creature objectives
-- of every quest a registered guide names, minus the allowlist.
local function spawnless(guides, Q, N)
  local seen, out = {}, {}
  for _, guide in ipairs(guides) do
    for _, st in ipairs(guide.steps) do
      local q = st.quest and Q[st.quest]
      if q and type(q[17]) == "table" then
        for _, nid in ipairs(q[17]) do
          local key = nid .. " (" .. st.quest .. ")"
          local row = N[nid]
          local spawned = row and type(row[2]) == "table" and #row[2] > 0
          if not spawned and not ALLOW[nid] and not seen[key] then
            seen[key] = true
            out[#out + 1] = key
          end
        end
      end
    end
  end
  table.sort(out)
  return out
end

H.describe("guard: guide creature objectives have spawns", function()
  H.it("every creature objective of a guide quest has at least one spawn", function()
    local bad = spawnless(ns.Registry.list(), ns._QD.Q, ns._QD.N)
    H.eq(#bad, 0, "spawnless creature objectives: " .. table.concat(bad, ", "))
  end)

  H.it("Shadowmaw Panther has spawns in Stranglethorn Vale", function()
    local row = ns._QD.N[684]
    H.isTrue(row and type(row[2]) == "table", "N[684] has spawns")
    local inStv = false
    for _, block in ipairs(row and row[2] or {}) do
      if block[1] == 1434 then inStv = true end
    end
    H.isTrue(inStv, "N[684] spawns include uiMapID 1434")
  end)

  H.it("negative control: clearing N[684] spawns fails the guard", function()
    local N = ns._QD.N
    local saved = N[684]
    N[684] = { saved[1], nil }
    local ok, bad = pcall(spawnless, ns.Registry.list(), ns._QD.Q, N)
    N[684] = saved
    H.isTrue(ok, tostring(bad))
    H.eq(#bad, 1)
    H.eq(bad[1], "684 (192)")
  end)

  H.it("ALLOW only shrinks and every listed id is still spawnless", function()
    local count = 0
    for nid in pairs(ALLOW) do
      count = count + 1
      local row = ns._QD.N[nid]
      H.isTrue(not (row and type(row[2]) == "table" and #row[2] > 0),
        "N[" .. nid .. "] has spawns now: remove it from ALLOW")
    end
    H.isTrue(count <= LIMIT, "ALLOW has " .. count .. " ids, limit is " .. LIMIT)
  end)
end)
