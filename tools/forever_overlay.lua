-- TrueLevel Forever overlay, applied last by tools/build_questdb.lua.
-- Each entry notes how it was verified. Do not scrape sites whose terms
-- forbid it; owner / in-game / Questing.wiki Forever records only.
return {
  disable = {
    -- Fiora Longears (Classic Desolace breadcrumb). Disputed on Forever;
    -- TrueLevel's Alliance 30-45 guide never used it. Verified: owner decision
    -- + Questing.wiki Forever silence on 1132 as a live breadcrumb.
    [1132] = {
      reason = "Fiora Longears breadcrumb disputed on Forever",
      verified = "owner",
    },
  },
  -- Objective areas: quests whose log shows objectives the data cannot place
  -- (no kill, object or item row anywhere). tools/build_objective_areas.lua
  -- writes DB/ObjectiveAreas.lua from these rows: the area is the centroid
  -- of the listed NPCs' spawns on `mapID` in DB/Spawns.lua, its radius the
  -- mean distance of those spawns from it. List NPCs that stand where the
  -- objectives are; never invent object ids.
  objectiveAreas = {
    -- From the Ashes (Forever-only): "destroy the 4 sets of Attack Plans in
    -- the Angerfang Encampment" (QuestieDB Forever objective text). Neither
    -- QuestieDB nor the server data has the four Attack Plan objects, so one
    -- area for all four: the Dragonmaw of the encampment.
    [98221] = {
      area = "Angerfang Encampment",
      mapID = 1437,
      npcs = { 1034, 1035, 1036, 1037, 1038, 1057 },
      verified = "quest text names the area; Dragonmaw spawns in DB/Spawns.lua",
    },
  },
  -- Travel notes (not encoded as quest rows; planner uses map coords from DB).
  travel = {
    {
      note = "Stormwind Harbor ↔ Auberdine boat (replaces classic Menethil–Auberdine direct)",
      verified = "forever-docs",
    },
    {
      note = "One-way loop Auberdine → Menethil → Southshore → Auberdine",
      verified = "forever-docs",
    },
    {
      note = "Menethil left dock ↔ Theramore; Booty Bay ↔ Ratchet unchanged",
      verified = "forever-docs",
    },
  },
  assumed = {
    "QuestieDB Forever files are a converted Classic 1.15.9 baseline plus generated Forever deltas (foreverBase*) and authored foreverQuestFixes. QuestieDB itself labels this 'converted Era baseline, not complete Forever content'.",
    "Hyjal / Riverglades / Darkspear Islands / Skyborne race bits are present when Questie encoded them; we did not independently verify every 9xxxx quest in a live client.",
    "NPC/object coordinates are cMaNGOS world coords converted to Forever uiMap percents (tools/coords.py). Treat as Classic-era percents unless a curated guide step sets coordsVerified or the recorder has overwritten the spawn.",
    "Dungeon / raid / repeatable quests are in the DB but the planner skips them unless they are already in the quest log.",
  },
}
