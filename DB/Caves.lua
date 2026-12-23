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
--   boxes     optional list of such boxes, used instead of `box` when the
--             way in has more than one part (a tunnel, then a cove). The
--             player counts as "in" while inside ANY box, so walking the
--             tunnel never flips the arrow back to the entrance; a target
--             in any box is reached through the entrance.
--   note      optional text for the step note, a format taking the
--             entrance x then y; default "in cave, entrance at %.1f, %.1f"
--   arrowPrefix optional arrow caption prefix; default "Cave entrance"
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
  {
    -- Faldir's Cove (Lolo the Lookout 2766 at 31.8, 82.7; Land Ho! 663).
    -- Reached on foot through a tunnel south of Stromgarde Keep, not over
    -- the cliffs. Entrance 21, 75 and cove-side exit 22, 80 are from
    -- warcraft.wiki.gg (Faldir's Cove), APPROXIMATE and unchecked on
    -- Forever; our guide says ramp ~21,75 too. Tunnel box then cove box
    -- (every 1417 spawn between x 19.4 and 34, y 80.5 and 98.2 is a cove
    -- or sunken-ship target); the plateau north of y 75 stays outside.
    mapID = 1417,
    name = "Faldir's Cove tunnel",
    entrance = { x = 21.0, y = 75.0 },
    exit = { x = 22.0, y = 80.0 },
    reach = 0.5,
    boxes = {
      { x1 = 18.5, y1 = 75.0, x2 = 24.5, y2 = 80.0 },
      { x1 = 16.0, y1 = 79.5, x2 = 37.0, y2 = 99.0 },
    },
    note = "reach Faldir's Cove by the tunnel south of Stromgarde Keep, entrance at %.1f, %.1f",
    arrowPrefix = "Tunnel to Faldir's Cove",
  },
}
