-- Hand-curated: caves whose inside cannot be reached in a straight line.
-- When a step's target falls inside a cave's box and the player is not
-- in it yet, the arrow points at the entrance instead of through the
-- mountain, and the step gets a grey "in cave, entrance at x, y" note
-- (Areas.caveFor / Areas.caveEntranceStep, Display.stepNote).
--
-- Each entry, all in map percents on its uiMapID:
--   mapID     the zone map the coordinates are on
--   name      shown nowhere yet; for the reader
--   entrance  { x, y } the cave mouth
--   reach     how close to the entrance (map percent) counts as "at it"
--   box       { x1, y1, x2, y2 } the inside the cave covers
-- To add one: stand at the mouth, read the map coordinates, and give a
-- box around the spawn points inside. Note where the numbers came from.
local ns = TrueLevel

ns.Caves = {
  {
    -- Coldridge Valley troll cave (Grik'nir the Cold 808, The Stolen
    -- Journal 218, at 30.5, 80.2). Entrance APPROXIMATE, from a player
    -- screenshot just inside the mouth at 26.78, 79.78 (2026-12-09); the
    -- box is an estimate around the spawns, east of the mouth.
    mapID = 1426,
    name = "Coldridge Valley troll cave",
    entrance = { x = 26.6, y = 79.6 },
    reach = 0.5,
    box = { x1 = 27.0, y1 = 77.8, x2 = 31.6, y2 = 82.6 },
  },
}
