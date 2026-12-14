--[[
  Human 1-10: Northshire Valley and Elwynn Forest.

  Quest IDs marked verified=true are from Wowhead Forever / Questing.wiki
  records for 1.60.1 (checked 2026-09-28 to 2026-10-01). Coordinates marked
  coordsVerified=true are from those same Forever records. All other
  coordinates are Classic-era public map percents on Elwynn Forest (uiMap
  1429 on Forever 1.60.1.70888) and are labelled unverified for Forever.

  Step text is original. Quest names, IDs, NPC names, and coordinates are
  facts, not copied from OpenXP, RestedXP, or other addon guides.

  Forever-only "Paxton's stolen library" quests (91741+) are omitted from
  this route on purpose; they need in-game routing before they can sit in
  a linear 1-10 path. See docs/DEVELOPMENT.md.
]]

local ns = TrueLevel

local MAP = 1429 -- Elwynn Forest, Forever 1.60.1 client data

local function loc(x, y, npc, forever)
  return {
    mapID = MAP,
    map = "Elwynn Forest",
    x = x,
    y = y,
    npc = npc,
    coordsVerified = forever and true or false,
  }
end

local WILLEM = loc(48.2, 42.8, "Deputy Willem", true)
local MCBRIDE = loc(48.8, 41.6, "Marshal McBride", true)
local EAGAN = loc(48.9, 40.2, "Eagan Peltskinner")
local MILLY = loc(50.7, 39.4, "Milly Osworth")
local NEALS = loc(49.5, 41.6, "Brother Neals")
local FALKHAAN = loc(45.6, 47.7, "Falkhaan Isenstrider")
local FARLEY = loc(43.8, 65.8, "Innkeeper Farley")
local DUGHAN = loc(42.1, 65.9, "Marshal Dughan")
local REMY = loc(42.1, 67.3, "Remy Two Times")
local WILLIAM = loc(43.3, 65.7, "William Pestle")
local BERNICE = loc(34.5, 84.2, "Auntie Bernice Stonefield")
local MA = loc(34.7, 84.5, "Ma Stonefield")
local BILLY = loc(43.1, 85.7, "Billy Maclure")
local MAYBELL = loc(43.1, 89.6, "Maybell Maclure")
local TOMMY = loc(29.8, 86.0, "Tommy Joe Stonefield")
local GRAMMA = loc(34.9, 83.9, "Gramma Stonefield")
local RAINER = loc(24.2, 74.5, "Deputy Rainer")
local THOMAS = loc(74.0, 72.2, "Guard Thomas")
local RAELEN = loc(81.4, 66.1, "Supervisor Raelen")
local SARA = loc(79.5, 68.8, "Sara Timberlain")
local BODY = loc(72.7, 60.3, "A half-eaten body")
local ROLF = loc(79.8, 55.5, "Rolf's corpse")

local function S(id, kind, quest, title, text, where, extra)
  local step = {
    id = id,
    kind = kind,
    quest = quest,
    title = title,
    text = text,
    where = where,
    verified = extra and extra.verified,
  }
  if extra then
    for k, v in pairs(extra) do
      step[k] = v
    end
  end
  return step
end

local V = { verified = true }

ns.Registry.register({
  id = "alliance-human-1-10",
  title = "Human 1–10: Northshire & Elwynn",
  faction = "Alliance",
  race = "Human",
  minLevel = 1,
  maxLevel = 10,
  nextGuide = "alliance-30-45",
  verified = "partial",
  notes = "Vanilla-era Human starter route. Forever-confirmed quest IDs; mixed coordinate verification.",
  sources = {
    { name = "Questing.wiki Forever Elwynn", url = "https://questing.wiki/wow-forever/leveling/elwynn/", checked = "2026-12-07" },
    { name = "Wowhead Forever quest records", url = "https://www.wowhead.com/forever", checked = "2026-12-07" },
    { name = "Forever UiMap 1429 Elwynn Forest", url = "https://wow.thepootler.uk/Maps/Detail/1429", checked = "2026-12-07" },
  },
  steps = {
    -- Northshire
    S("n-783-a", "accept", 783, "A Threat Within",
      "Talk to Deputy Willem in front of Northshire Abbey.", WILLEM, V),
    S("n-783-t", "turnin", 783, "A Threat Within",
      "Inside the abbey, turn in to Marshal McBride.", MCBRIDE, V),
    S("n-7-a", "accept", 7, "Kobold Camp Cleanup",
      "Accept Kobold Camp Cleanup from McBride.", MCBRIDE, { verified = true, requiresQuest = { 783 } }),
    S("n-5261-a", "accept", 5261, "Eagan Peltskinner",
      "Back outside, accept Eagan Peltskinner from Willem.", WILLEM, { verified = true, requiresQuest = { 783 } }),
    S("n-5261-t", "turnin", 5261, "Eagan Peltskinner",
      "Walk around the north wall of the abbey and talk to Eagan.", EAGAN, { verified = true, requiresQuest = { 5261 } }),
    S("n-33-a", "accept", 33, "Wolves Across the Border",
      "Accept Wolves Across the Border from Eagan.", EAGAN, { verified = true, requiresQuest = { 5261 } }),
    S("n-33-c", "complete", 33, "Wolves Across the Border",
      "Kill wolves north of the abbey until you have 8 Tough Wolf Meat.",
      loc(49.4, 37.8, nil), { verified = true }),
    S("n-7-c", "complete", 7, "Kobold Camp Cleanup",
      "Kill 10 Kobold Vermin in the woods just north of the abbey.",
      loc(49.2, 36.5, nil), { verified = true }),
    S("n-33-t", "turnin", 33, "Wolves Across the Border",
      "Return the wolf meat to Eagan.", EAGAN, V),
    S("n-18-a", "accept", 18, "Brotherhood of Thieves",
      "Accept Brotherhood of Thieves from Deputy Willem.", WILLEM, { verified = true, requiresQuest = { 783 } }),
    S("n-7-t", "turnin", 7, "Kobold Camp Cleanup",
      "Turn in Kobold Camp Cleanup to McBride.", MCBRIDE, V),
    S("n-15-a", "accept", 15, "Investigate Echo Ridge",
      "Accept Investigate Echo Ridge from McBride.", MCBRIDE, { verified = true, requiresQuest = { 7 } }),

    -- Class letters (IDs are Classic; not independently confirmed on Forever)
    S("n-letter-warr-a", "accept", 3100, "Simple Letter",
      "If McBride offered a class letter, accept it.", MCBRIDE, { requiresQuest = { 7 }, class = "WARRIOR", optional = true, note = "quest ID unverified on Forever" }),
    S("n-letter-warr-t", "turnin", 3100, "Simple Letter",
      "Turn the letter in to Llane Beshere in the abbey.", loc(50.2, 42.3, "Llane Beshere"), { class = "WARRIOR", optional = true }),
    S("n-letter-pal-a", "accept", 3101, "Consecrated Letter",
      "If McBride offered a class letter, accept it.", MCBRIDE, { requiresQuest = { 7 }, class = "PALADIN", optional = true, note = "quest ID unverified on Forever" }),
    S("n-letter-pal-t", "turnin", 3101, "Consecrated Letter",
      "Turn the letter in to Brother Sammuel.", loc(50.4, 42.1, "Brother Sammuel"), { class = "PALADIN", optional = true }),
    S("n-letter-rogue-a", "accept", 3102, "Encrypted Letter",
      "If McBride offered a class letter, accept it.", MCBRIDE, { requiresQuest = { 7 }, class = "ROGUE", optional = true, note = "quest ID unverified on Forever" }),
    S("n-letter-rogue-t", "turnin", 3102, "Encrypted Letter",
      "Turn the letter in to Jorik Kerridan.", loc(50.3, 39.9, "Jorik Kerridan"), { class = "ROGUE", optional = true }),
    S("n-letter-priest-a", "accept", 3103, "Hallowed Letter",
      "If McBride offered a class letter, accept it.", MCBRIDE, { requiresQuest = { 7 }, class = "PRIEST", optional = true, note = "quest ID unverified on Forever" }),
    S("n-letter-priest-t", "turnin", 3103, "Hallowed Letter",
      "Turn the letter in to Priestess Anetta.", loc(49.8, 39.5, "Priestess Anetta"), { class = "PRIEST", optional = true }),
    S("n-letter-mage-a", "accept", 3104, "Glyphic Letter",
      "If McBride offered a class letter, accept it.", MCBRIDE, { requiresQuest = { 7 }, class = "MAGE", optional = true, note = "quest ID unverified on Forever" }),
    S("n-letter-mage-t", "turnin", 3104, "Glyphic Letter",
      "Turn the letter in to Khelden Bremen.", loc(49.7, 39.4, "Khelden Bremen"), { class = "MAGE", optional = true }),
    S("n-letter-lock-a", "accept", 3105, "Tainted Letter",
      "If McBride offered a class letter, accept it.", MCBRIDE, { requiresQuest = { 7 }, class = "WARLOCK", optional = true, note = "quest ID unverified on Forever" }),
    S("n-letter-lock-t", "turnin", 3105, "Tainted Letter",
      "Turn the letter in to Drusilla La Salle.", loc(49.9, 42.6, "Drusilla La Salle"), { class = "WARLOCK", optional = true }),

    S("n-train", "train", nil, "Train",
      "Train your level 2–4 abilities from your class trainer in the abbey.", loc(49.8, 40.5, nil), { optional = true }),

    S("n-15-c", "complete", 15, "Investigate Echo Ridge",
      "Kill 10 Kobold Workers around the Echo Ridge Mine entrance.",
      loc(48.1, 34.0, nil), { verified = true }),
    S("n-15-t", "turnin", 15, "Investigate Echo Ridge",
      "Report back to McBride.", MCBRIDE, V),
    S("n-21-a", "accept", 21, "Skirmish at Echo Ridge",
      "Accept Skirmish at Echo Ridge from McBride.", MCBRIDE, { verified = true, requiresQuest = { 15 } }),
    S("n-21-c", "complete", 21, "Skirmish at Echo Ridge",
      "Kill 12 Kobold Laborers inside Echo Ridge Mine.",
      loc(48.5, 28.1, nil), { verified = true }),
    S("n-18-c", "complete", 18, "Brotherhood of Thieves",
      "Cross the stream east of the abbey and loot 12 Red Burlap Bandanas from Defias Thugs.",
      loc(54.1, 47.8, nil), { verified = true }),
    S("n-18-t", "turnin", 18, "Brotherhood of Thieves",
      "Return the bandanas to Deputy Willem.", WILLEM, V),
    S("n-6-a", "accept", 6, "Bounty on Garrick Padfoot",
      "Accept Bounty on Garrick Padfoot from Willem.", WILLEM, { verified = true, requiresQuest = { 18 } }),
    S("n-3903-a", "accept", 3903, "Milly Osworth",
      "Accept Milly Osworth from Willem.", WILLEM, { verified = true, requiresQuest = { 33 } }),
    S("n-21-t", "turnin", 21, "Skirmish at Echo Ridge",
      "Turn in Skirmish at Echo Ridge to McBride.", MCBRIDE, V),
    S("n-54-a", "accept", 54, "Report to Goldshire",
      "Accept Report to Goldshire from McBride. Keep his documents.", MCBRIDE, { verified = true, requiresQuest = { 21 } }),
    S("n-3903-t", "turnin", 3903, "Milly Osworth",
      "Talk to Milly Osworth by the wagon near the stable.", MILLY, V),
    S("n-3904-a", "accept", 3904, "Milly's Harvest",
      "Accept Milly's Harvest.", MILLY, { verified = true, requiresQuest = { 3903 } }),
    S("n-3904-c", "complete", 3904, "Milly's Harvest",
      "Loot 8 crates of Milly's Harvest in the vineyards. Killing Defias does not collect grapes.",
      loc(53.9, 48.8, nil), { verified = true }),
    S("n-6-c", "complete", 6, "Bounty on Garrick Padfoot",
      "Kill Garrick Padfoot at the shack on the far side of the vineyards and loot his head.",
      loc(57.5, 48.2, "Garrick Padfoot"), { verified = true }),
    S("n-3904-t", "turnin", 3904, "Milly's Harvest",
      "Return the harvest to Milly.", MILLY, V),
    S("n-3905-a", "accept", 3905, "Grape Manifest",
      "Accept Grape Manifest. Keep the document.", MILLY, { verified = true, requiresQuest = { 3904 } }),
    S("n-3905-t", "turnin", 3905, "Grape Manifest",
      "Climb the abbey spiral staircase to the top and turn in to Brother Neals.", NEALS, V),
    S("n-6-t", "turnin", 6, "Bounty on Garrick Padfoot",
      "Turn in Garrick's Head to Deputy Willem.", WILLEM, V),
    S("n-2158-a", "accept", 2158, "Rest and Relaxation",
      "On the road out of the valley, accept Rest and Relaxation from Falkhaan Isenstrider.", FALKHAAN, V),

    -- Goldshire
    S("g-2158-t", "turnin", 2158, "Rest and Relaxation",
      "Follow the road south to the Lion's Pride Inn and talk to Innkeeper Farley.", FARLEY, V),
    S("g-bind", "bind", nil, "Bind hearthstone",
      "Make Goldshire your home with Innkeeper Farley.", FARLEY, { arrive = true }),
    S("g-60-a", "accept", 60, "Kobold Candles",
      "Inside the inn, accept Kobold Candles from William Pestle.", WILLIAM, V),
    S("g-54-t", "turnin", 54, "Report to Goldshire",
      "Turn in Report to Goldshire to Marshal Dughan.", DUGHAN, V),
    S("g-62-a", "accept", 62, "The Fargodeep Mine",
      "Accept The Fargodeep Mine from Dughan.", DUGHAN, V),
    S("g-47-a", "accept", 47, "Gold Dust Exchange",
      "Accept Gold Dust Exchange from Remy Two Times.", REMY, V),
    S("g-train", "train", nil, "Train",
      "Train in Goldshire if you dinged on the road south.", DUGHAN, { optional = true }),

    S("g-85-a", "accept", 85, "Lost Necklace",
      "At Stonefield Farm, accept Lost Necklace from Auntie Bernice.", BERNICE, V),
    S("g-85-t", "turnin", 85, "Lost Necklace",
      "Ask Billy Maclure at the vineyards about the necklace.", BILLY, V),
    S("g-86-a", "accept", 86, "Pie for Billy",
      "Accept Pie for Billy from Billy.", BILLY, { verified = true, requiresQuest = { 85 } }),
    S("g-106-a", "accept", 106, "Young Lovers",
      "In the house south of the vineyard, accept Young Lovers from Maybell. Keep her letter.", MAYBELL, V),
    S("g-86-c", "complete", 86, "Pie for Billy",
      "Kill Stonetusk Boars around the farms for 4 Chunks of Boar Meat.",
      loc(38.6, 86.2, nil), { verified = true }),
    S("g-88-a", "accept", 88, "Princess Must Die!",
      "Accept Princess Must Die! from Ma Stonefield. Hold it for Eastvale.", MA, { optional = true, verified = true }),
    S("g-86-t", "turnin", 86, "Pie for Billy",
      "Take the boar meat back to Bernice.", BERNICE, V),
    S("g-84-a", "accept", 84, "Back to Billy",
      "Accept Back to Billy. Keep the pie; do not eat it.", BERNICE, { verified = true, requiresQuest = { 86 } }),
    S("g-84-t", "turnin", 84, "Back to Billy",
      "Deliver the pie to Billy.", BILLY, V),
    S("g-87-a", "accept", 87, "Goldtooth",
      "Accept Goldtooth from Billy.", BILLY, { verified = true, requiresQuest = { 84 } }),
    S("g-62-c", "complete", 62, "The Fargodeep Mine",
      "Enter Fargodeep Mine by the lower entrance and walk in until the explore credit lands.",
      loc(38.9, 81.5, nil), { verified = true }),
    S("g-60-c", "complete", 60, "Kobold Candles",
      "Loot 8 Large Candles from the mine kobolds.", loc(38.9, 81.5, nil), { verified = true }),
    S("g-47-c", "complete", 47, "Gold Dust Exchange",
      "Loot 10 Gold Dust from the same kobolds.", loc(38.9, 81.5, nil), { verified = true }),
    S("g-87-c", "complete", 87, "Goldtooth",
      "Kill Goldtooth deeper in the mine and loot Bernice's Necklace. Pull extra kobolds first.",
      loc(41.7, 78.0, "Goldtooth"), { verified = true }),
    S("g-106-t", "turnin", 106, "Young Lovers",
      "West of the farm, turn in Young Lovers to Tommy Joe Stonefield.", TOMMY, V),
    S("g-111-a", "accept", 111, "Speak with Gramma",
      "Accept Speak with Gramma.", TOMMY, { verified = true, requiresQuest = { 106 } }),
    S("g-87-t", "turnin", 87, "Goldtooth",
      "Return Bernice's Necklace to Auntie Bernice.", BERNICE, V),
    S("g-111-t", "turnin", 111, "Speak with Gramma",
      "Talk to Gramma Stonefield inside the farmhouse.", GRAMMA, V),
    S("g-107-a", "accept", 107, "Note to William",
      "Accept Note to William. Keep Gramma's note.", GRAMMA, { verified = true, requiresQuest = { 111 } }),
    S("g-hearth", "hearth", nil, "Hearth to Goldshire",
      "Hearth to the Lion's Pride Inn if the stone is ready; otherwise run.", FARLEY, { optional = true }),

    S("g-60-t", "turnin", 60, "Kobold Candles",
      "Turn in Kobold Candles to William Pestle.", WILLIAM, V),
    S("g-107-t", "turnin", 107, "Note to William",
      "Turn in Note to William.", WILLIAM, V),
    S("g-112-a", "accept", 112, "Collecting Kelp",
      "Accept Collecting Kelp from William.", WILLIAM, { verified = true, requiresQuest = { 107 } }),
    S("g-61-a", "accept", 61, "Shipment to Stormwind",
      "Optional: accept Shipment to Stormwind if William offers it. Hold it for a Stormwind visit.", WILLIAM, { requiresQuest = { 60 }, optional = true, verified = true }),
    S("g-47-t", "turnin", 47, "Gold Dust Exchange",
      "Turn in Gold Dust Exchange to Remy.", REMY, V),
    S("g-40-a", "accept", 40, "A Fishy Peril",
      "Accept A Fishy Peril from Remy.", REMY, V),
    S("g-40-t", "turnin", 40, "A Fishy Peril",
      "Tell Marshal Dughan about the murlocs.", DUGHAN, V),
    S("g-62-t", "turnin", 62, "The Fargodeep Mine",
      "Turn in The Fargodeep Mine to Dughan.", DUGHAN, V),
    S("g-35-a", "accept", 35, "Further Concerns",
      "Accept Further Concerns from Dughan.", DUGHAN, { verified = true, requiresQuest = { 40 } }),
    S("g-76-a", "accept", 76, "The Jasperlode Mine",
      "Accept The Jasperlode Mine from Dughan.", DUGHAN, { verified = true, requiresQuest = { 62 } }),
    S("g-76-c", "complete", 76, "The Jasperlode Mine",
      "Follow the road east, then north into Jasperlode. Walk in for explore credit and leave.",
      loc(61.5, 53.3, nil), { verified = true }),
    S("g-112-c", "complete", 112, "Collecting Kelp",
      "At Crystal Lake, loot 4 Crystal Kelp Fronds from the murlocs.",
      loc(54.9, 66.8, nil), { verified = true }),
    S("g-112-t", "turnin", 112, "Collecting Kelp",
      "Return the kelp to William.", WILLIAM, V),
    S("g-114-a", "accept", 114, "The Escape",
      "Accept The Escape. Keep the liquor; do not drink it.", WILLIAM, { verified = true, requiresQuest = { 112 } }),
    S("g-76-t", "turnin", 76, "The Jasperlode Mine",
      "Turn in The Jasperlode Mine to Dughan.", DUGHAN, V),
    S("g-239-a", "accept", 239, "Westbrook Garrison Needs Help!",
      "Accept Westbrook Garrison Needs Help! from Dughan.", DUGHAN, { verified = true, requiresQuest = { 76 } }),
    S("g-114-t", "turnin", 114, "The Escape",
      "Run south and give the liquor to Maybell Maclure.", MAYBELL, V),

    -- Westbrook
    S("w-239-t", "turnin", 239, "Westbrook Garrison Needs Help!",
      "Follow the road west of Goldshire to Deputy Rainer at Westbrook Garrison.", RAINER, V),
    S("w-11-a", "accept", 11, "Riverpaw Gnoll Bounty",
      "Accept Riverpaw Gnoll Bounty from Rainer.", RAINER, { verified = true, requiresQuest = { 239 } }),
    S("w-176-a", "accept", 176, "WANTED: \"Hogger\"",
      "Optional group: take the Wanted poster outside the garrison. Hogger is elite.",
      loc(24.6, 74.7, "Wanted Poster"), { optional = true, verified = true, note = "poster object ID may be 68 or 156561" }),
    S("w-11-c", "complete", 11, "Riverpaw Gnoll Bounty",
      "Kill Riverpaw gnolls south of the garrison for 8 Painted Gnoll Armbands. Keep a Gold Pickup Schedule if one drops.",
      loc(28.0, 81.3, nil), { verified = true }),
    S("w-123-a", "accept", 123, "The Collector",
      "If a Gold Pickup Schedule dropped, accept The Collector from it.",
      loc(28.0, 81.3, nil), { optional = true, verified = true, note = "item start; skip if it never dropped" }),
    S("w-11-t", "turnin", 11, "Riverpaw Gnoll Bounty",
      "Turn in the armbands to Deputy Rainer.", RAINER, V),
    S("w-123-t", "turnin", 123, "The Collector",
      "Take the schedule to Marshal Dughan if you have it.", DUGHAN, { optional = true, verified = true }),
    S("w-147-a", "accept", 147, "Manhunt",
      "Accept Manhunt from Dughan.", DUGHAN, { optional = true, verified = true, requiresQuest = { 123 } }),
    S("w-176-c", "complete", 176, "WANTED: \"Hogger\"",
      "Group kill Hogger in the southwestern gnoll camps and loot his claw.",
      loc(27.4, 92.7, "Hogger"), { optional = true, verified = true }),
    S("w-176-t", "turnin", 176, "WANTED: \"Hogger\"",
      "Turn in Hogger's claw to Marshal Dughan.", DUGHAN, { optional = true, verified = true }),

    -- Eastvale
    S("e-35-t", "turnin", 35, "Further Concerns",
      "Run east to Guard Thomas on the bridge.", THOMAS, V),
    S("e-37-a", "accept", 37, "Find the Lost Guards",
      "Accept Find the Lost Guards from Thomas.", THOMAS, { verified = true, requiresQuest = { 35 } }),
    S("e-52-a", "accept", 52, "Protect the Frontier",
      "Accept Protect the Frontier from Thomas.", THOMAS, V),
    S("e-46-a", "accept", 46, "Bounty on Murlocs",
      "Accept Bounty on Murlocs from Thomas.", THOMAS, V),
    S("e-52-c", "complete", 52, "Protect the Frontier",
      "Kill 8 Prowlers and 5 Young Forest Bears around Eastvale.",
      loc(81.8, 77.2, nil), { verified = true }),
    S("e-5545-a", "accept", 5545, "A Bundle of Trouble",
      "At Eastvale Logging Camp, accept A Bundle of Trouble from Supervisor Raelen.", RAELEN, V),
    S("e-37-t", "turnin", 37, "Find the Lost Guards",
      "Inspect the half-eaten body on the shore of Stone Cairn Lake.", BODY, V),
    S("e-45-a", "accept", 45, "Discover Rolf's Fate",
      "Accept Discover Rolf's Fate from the body.", BODY, { verified = true, requiresQuest = { 37 } }),
    S("e-46-c", "complete", 46, "Bounty on Murlocs",
      "Loot 8 Torn Murloc Fins from the murlocs along the lake.",
      loc(78.5, 56.2, nil), { verified = true }),
    S("e-45-t", "turnin", 45, "Discover Rolf's Fate",
      "Find Rolf's corpse in the murloc camp. Clear around it before you click.", ROLF, V),
    S("e-71-a", "accept", 71, "Report to Thomas",
      "Accept Report to Thomas. Keep the bundled medallions.", ROLF, { verified = true, requiresQuest = { 45 } }),
    S("e-5545-c", "complete", 5545, "A Bundle of Trouble",
      "Loot 8 Bundles of Wood around the logging camp. You do not need to chop trees.",
      loc(80.2, 61.5, nil), { verified = true }),
    S("e-5545-t", "turnin", 5545, "A Bundle of Trouble",
      "Turn in the wood to Supervisor Raelen.", RAELEN, V),
    S("e-83-a", "accept", 83, "Red Linen Goods",
      "Accept Red Linen Goods from Sara Timberlain.", SARA, V),
    S("e-71-t", "turnin", 71, "Report to Thomas",
      "Return to Guard Thomas on the bridge.", THOMAS, V),
    S("e-46-t", "turnin", 46, "Bounty on Murlocs",
      "Turn in Bounty on Murlocs.", THOMAS, V),
    S("e-52-t", "turnin", 52, "Protect the Frontier",
      "Turn in Protect the Frontier.", THOMAS, V),
    S("e-39-a", "accept", 39, "Deliver Thomas' Report",
      "Accept Deliver Thomas' Report.", THOMAS, { verified = true, requiresQuest = { 71 } }),
    S("e-83-c", "complete", 83, "Red Linen Goods",
      "Loot 6 Red Linen Bandanas from Defias at the Brackwell Pumpkin Patch.",
      loc(68.3, 77.7, nil), { verified = true }),
    S("e-88-c", "complete", 88, "Princess Must Die!",
      "Kill Princess and loot the Brass Collar. Pull her boar pack one at a time.",
      loc(69.7, 79.2, "Princess"), { optional = true, verified = true }),
    S("e-147-c", "complete", 147, "Manhunt",
      "Kill Morgan the Collector at the pumpkin patch and loot his ring. Clear Defias first.",
      loc(71.1, 80.7, "Morgan the Collector"), { optional = true, verified = true }),
    S("e-83-t", "turnin", 83, "Red Linen Goods",
      "Turn in Red Linen Goods to Sara Timberlain.", SARA, V),
    S("e-hearth", "hearth", nil, "Hearth to Goldshire",
      "Hearth to Goldshire, or run west along the road.", FARLEY, { optional = true }),
    S("e-39-t", "turnin", 39, "Deliver Thomas' Report",
      "Turn in Deliver Thomas' Report to Marshal Dughan.", DUGHAN, V),
    S("e-59-a", "accept", 59, "Cloth and Leather Armor",
      "If Dughan offers Cloth and Leather Armor, accept it.", DUGHAN, { optional = true, verified = true, requiresQuest = { 39 } }),
    S("e-147-t", "turnin", 147, "Manhunt",
      "Turn in Manhunt to Dughan if you have the ring.", DUGHAN, { optional = true, verified = true }),
    S("e-88-t", "turnin", 88, "Princess Must Die!",
      "Run back to Ma Stonefield with the Brass Collar.", MA, { optional = true, verified = true }),
    S("e-59-t", "turnin", 59, "Cloth and Leather Armor",
      "Take the armor marker to Sara Timberlain at Eastvale if you picked it up.", SARA, { optional = true, verified = true }),
    S("e-109-a", "accept", 109, "Report to Gryan Stoutmantle",
      "Accept Report to Gryan Stoutmantle from Dughan. Westfall is next.", DUGHAN, { optional = true, dev = "quest ID assumed from Classic; confirm on Forever" }),
    S("e-ding10", "ding", nil, "Level 10",
      "You should be near 10. Train, then take the west road to Westfall.", DUGHAN, { level = 10, optional = true }),
  },
})
