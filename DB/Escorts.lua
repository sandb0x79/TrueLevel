-- Hand-curated: classic-era escort quests (an NPC walks off and you follow).
-- The planner pins the escort as the current step only for quests listed
-- here, while the quest is in the log, not complete and not failed.
-- Exploration quests share the live "event" objective type, so the type
-- alone cannot tell an escort apart; this list is the positive marker.
--
-- Only entries confirmed escorts are listed. Each was checked against
-- DB/Quest.lua: the title matches and the DB lists no kill, object or
-- item objective (tests/escort_spec.lua enforces both). Stationary
-- "defend" events and escorts that also need an item are left out.
-- To add one: append the ID with its title and starter NPC as a comment.
local ns = TrueLevel

ns.Escorts = {
  -- Alliance
  [155] = true, -- The Defias Brotherhood (Defias Traitor, Westfall)
  [309] = true, -- Protecting the Shipment (Miran, Loch Modan)
  [660] = true, -- Hints of a New Plague? (Kinelory, Arathi)
  [731] = true, -- The Absent Minded Prospector (Remtravel, Darkshore)
  [945] = true, -- Therylune's Escape (Darkshore)
  [994] = true, -- Escape Through Force (Volcor, Darkshore)
  [995] = true, -- Escape Through Stealth (Volcor, Darkshore)
  [1222] = true, -- Stinky's Escape (Dustwallow Marsh)
  [1440] = true, -- Return to Vahlarriel (Dalinda Malem, Desolace)
  [3367] = true, -- Suntara Stones (Dorius, Searing Gorge)
  [4261] = true, -- Ancient Spirit (Arei, Felwood)
  [4322] = true, -- Jail Break! (Marshal Windsor, Blackrock Depths)
  [4901] = true, -- Guardians of the Altar (Ranshalla, Winterspring)

  -- Horde
  [435] = true, -- Escorting Erland (Silverpine Forest)
  [863] = true, -- The Escape (Wizzlecrank, The Barrens)
  [898] = true, -- Free From the Hold (Gilthares, The Barrens)
  [1270] = true, -- Stinky's Escape (Dustwallow Marsh)
  [2742] = true, -- Rin'ji is Trapped! (The Hinterlands)
  [4770] = true, -- Homeward Bound (Pao'ka, Thousand Needles)
  [4904] = true, -- Free at Last (Lakota, Thousand Needles)
  [6482] = true, -- Freedom to Ruul (Ashenvale)
  [6523] = true, -- Protect Kaya (Stonetalon Mountains)
  [6641] = true, -- Vorsha the Lasher (Muglash, Ashenvale)

  -- Both factions
  [648] = true, -- Rescue OOX-17/TN! (Tanaris)
  [665] = true, -- Sunken Treasure (Phizzlethorpe, Arathi)
  [836] = true, -- Rescue OOX-09/HL! (The Hinterlands)
  [1144] = true, -- Willix the Importer (Razorfen Kraul)
  [1393] = true, -- Galen's Escape (Swamp of Sorrows)
  [1560] = true, -- Tooga's Quest (Tanaris)
  [2767] = true, -- Rescue OOX-22/FE! (Feralas)
  [2904] = true, -- A Fine Mess (Kernobee, Gnomeregan)
  [4245] = true, -- Chasing A-Me 01 (Un'Goro Crater)
  [4491] = true, -- A Little Help From My Friends (Ringo, Un'Goro Crater)
  [5203] = true, -- Rescue From Jaedenar (Arko'narin, Felwood)
  [5821] = true, -- Bodyguard for Hire (Gizelton caravan, Desolace)
  [5943] = true, -- Gizelton Caravan (Desolace)
  [6132] = true, -- Get Me Out of Here! (Melizza, Desolace)
}
