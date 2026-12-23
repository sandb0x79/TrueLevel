--[[
  What's new notes (0.17.79).

  After an update, one short chat line per version the player has not seen
  yet. NOTES is the only data: add a row at the top for each release.
  TrueLevelAccountDB.lastSeenVersion remembers the newest version shown.
]]

local ns = TrueLevel

local News = {}
ns.News = News

-- Newest first. One plain-words line each, player language.
News.NOTES = {
  { v = "0.17.79", text = "One finished quest in a far zone with nothing else for you no longer decides where you go next (Ironband Wants You! in Loch Modan). It waits until you are in that zone, or until nothing else is left. /tl why lists it as Held." },
  { v = "0.17.78", text = "Skip a whole zone: right-click the guide window and pick Skip zone, or type /tl skipzone arathi. Its quests, turn-ins and stops leave your route until you bring it back from the Skipped list or with /tl unskipzone. Quests in your log are never abandoned." },
  { v = "0.17.77", text = "Long runs for a talk-to quest are left off the route when nothing else at your level is near either end and it opens nothing you can do yet (Land Ho! in Faldir's Cove at 35). /tl why names them. Complete everything mode still shows them." },
  { v = "0.17.76", text = "When the target is in another zone the arrow now names the zone and spot next to the yards, and between Hillsbrad and Arathi it says to take the road through Thoradin's Wall. Faldir's Cove quests (Land Ho!) lead to the tunnel south of Stromgarde Keep first, not over the cliffs." },
  { v = "0.17.75", text = "Malin's Request and similar quests: a turn-in in another zone no longer takes the spot of its pickup in the zone you stand in, so the Malin's Request turn-in points at Skuerto in Refuge Pointe, not Archmage Malin in Stormwind." },
  { v = "0.17.74", text = "A Noble Brew and similar quests: once you loot one item, its spot stops drawing the arrow whatever label the game gives the objective, so Musquash Root now points at the Wetlands. Objectives are matched to items by name first." },
  { v = "0.17.73", text = "Learned hunting spots now belong to the objective they were learned for: looting one item no longer points the arrow at that spot for another item of the same quest (A Noble Brew's Musquash Root no longer points at Duskwood). If spot recording ever fails, you get one chat line and the details in /tl blocked." },
  { v = "0.17.72", text = "Quest NPCs you talk to are remembered where you found them, so the arrow points where they really stand on Forever (Thomas in the Cathedral of Light), as long as that is within 300 yd of where the data puts them. Shared by all your characters." },
  { v = "0.17.71", text = "Standing beside a flight master you have not learned yet, the route now starts there: \"Talk to the flight master (learn Refuge Pointe) > Fly to Stormwind\" instead of sending you to a known one far away. Once you talk to it the window switches to the usual route." },
  { v = "0.17.70", text = "A quest whose objectives the data does not list no longer sends you to its quest giver: the window shows the quest's zone with \"location unknown\" and the arrow stays still. From the Ashes (Captain Stoutfist, Menethil Keep) now points at the Angerfang Encampment in the Wetlands, where its four Attack Plans are." },
  { v = "0.17.69", text = "Deadmines quests from Stormwind (Oh Brother, Collecting Memories) and the quests for Forever's instance areas (Alcaz Prison, Kroldok Stronghold, the Drowned City and others) are now treated as dungeon quests, not suggested as open-world pickups. Sunken Temple quests are no longer listed as Arathi Highlands work, and mobs at Skull Rock, Boulder Lode Mine, the south Darkshore coast, Magram Village, Chillwind Camp, Felpaw Village and Valley of Bones show in the zone you stand in." },
  { v = "0.17.68", text = "Mount Hyjal, Riverglades and Darkspear Islands now have map sizes read from the game, so their quests are routed: about 300 quests that were skipped now have arrows and distances. Darkspear Islands battle quests count as battleground quests and are never suggested as pickups." },
  { v = "0.17.67", text = "Next on a quest step now keeps it away (a far turn-in like ... and that note you found no longer comes back at every update) and is undoable: it shows in Skipped as (Next), and Unskip or Previous brings it back. Skip and Next always act on the step the window shows, and the boat or zeppelin line under the arrow says which step the trip is for." },
  { v = "0.17.66", text = "Routes no longer send you to a city and back: a quest chain that ends in an earlier zone counts where it started, and landing in a capital keeps the same plan. The flight caption names the step it is for, walks to the Wetlands go through Dun Algaz (fly to Thelsamar for Menethil), and the trainer reminder names the trainer nearest your route and how far off it is." },
  { v = "0.17.65", text = "Mobs you have targeted in game now fill gaps in the spawn data: Dustwallow murlocs, spiders, Darkfang and Mudrock mobs, so Hungry!, Jarl Needs Eyes, Soothing Turtle Bisque and The Black Shield point into Dustwallow, not the Barrens. These spots are where you stood, so they are close, not exact." },
  { v = "0.17.64", text = "/tl mapbounds saves the map size of Mount Hyjal, Riverglades, Darkspear Islands, Zephras Isle and Shen'dralas from your client, so a later update can route quests there. It also checks Duskwood and Durotar against known data and says matches or DIFFERS." },
  { v = "0.17.63", text = "Kill and collect spots near a zone border now count as the zone they are really in: the Raven Hill skeletons for Proving Your Worth are Duskwood work, Hogger is Elwynn Forest, Grawmug's gnolls are Loch Modan. Standing there, the arrow finds the nearest mob and the step is picked as work in your zone." },
  { v = "0.17.62", text = "When the data does not know where a quest's mobs or items are, the window now shows the quest's zone with \"location unknown\" and the arrow stays still, instead of sending you to the quest giver or the person you hand it in to (Curing the Sick no longer points a Darkshore druid at Moonglade). 77 Forever quest givers and turn-in NPCs now have their spots, so quests such as Gleaming Crescent Necklace in Ashenvale show up as pickups." },
  { v = "0.17.61", text = "When the next step is to kill or collect, the window header now names the place the arrow and route take you: Proving Your Worth reads Duskwood at Raven Hill Cemetery, not a spot near Darkshire. Pick-up and turn-in headers are unchanged." },
  { v = "0.17.60", text = "A quest the game itself marks Elite is now treated as elite even when it is not in your log yet, so playing solo it waits until nothing else is left (Gerenzo's Orders from Piznik in Stonetalon Mountains). A quest giver who does not offer a quest that needs no earlier quest (Chef Grual and Seasoned Wolf Kabobs) no longer sends you back after a level-up: it stays set aside until you talk to the giver and they offer it." },
  { v = "0.17.59", text = "About 500 quests that are not on this server are off the route and are never auto-accepted: Season of Discovery quests (Dragonslayer's Helm from Alonso in Ashenvale, where nobody stands), quests from later expansions, duplicates and quests that were never in the game. One already in your log waits, and still turns in once it is complete." },
  { v = "0.17.58", text = "A quest giver who does not offer a quest that needs no earlier quest (Chef Grual and Seasoned Wolf Kabobs in Darkshire) is no longer suggested again after every turn-in: the quest stays set aside until your next level. A quest that does need an earlier one still comes back after your next turn-in." },
  { v = "0.17.57", text = "Walking out of town to do a quest no longer sends you back for a pickup or turn-in there: once you are in a quest's area, or have killed or looted for a quest since leaving, the town's stops wait until you next come through town and show as Pick up lines meanwhile." },
  { v = "0.17.56", text = "A quest started by an item a mob drops no longer says \"Talk to\" that mob: the arrow says \"Kill <mob> for the starting item\" (or \"Loot <chest>\"), it no longer turns into the arrived-beside-an-NPC arrow, and the arrow and the window now name the same mob, the one whose spot you are sent to." },
  { v = "0.17.55", text = "A quest that only leads you to another one (The Hermit, which sends you to Supplies from Darkshire) is no longer suggested once you have that other quest or have done it, and a quest giver whose quest list no longer has a quest now sets it aside, even one she offered you before; it comes back after your next turn-in. Darkshire quests are also listed in Duskwood again, not Deadwind Pass." },
  { v = "0.17.54", text = "Solo, an elite quest no longer keeps you in its zone while other on-level work waits elsewhere (Shadow Magic at Stonewatch over Eight-Legged Menaces in Duskwood), and the Lakeshire flight master is where she stands on this server. Flight masters you open the map at are remembered where you saw them." },
  { v = "0.17.53", text = "Elite quests (Shadow Magic, WANTED: Chok'sul, Mercenaries) are a last resort when you play solo: other work comes first, they read \"Elite: group suggested\", and auto-accept leaves them for you. In a party they are ordinary quests again." },
  { v = "0.17.52", text = "A quest object or NPC found in several places now points at the nearest one as you move (Discarded Fishing Toolbox in Loch Modan), and trainer reminders no longer list spells already in your spellbook." },
  { v = "0.17.51", text = "Ahn'Qiraj War Effort quests (the Commendation Signet turn-ins such as Five Signets for War Supplies, and the supply collections) are off the route and are never auto-accepted: the war effort is not running here. One already in your log waits, and still turns in once it is complete." },
  { v = "0.17.50", text = "Battleground quests (Warsong Gulch, Arathi Basin, Alterac Valley, and quests that ask for their marks) are off the route and are never auto-accepted. You can still take one by hand; in your log it waits, and Cleanup lists it as a battleground quest." },
  { v = "0.17.49", text = "A turn-in on the other continent no longer jumps ahead of turn-ins and quests on yours: in Redridge, The Price of Shoes in Elwynn comes before the boat to Kalimdor for ... and that note you found." },
  { v = "0.17.48", text = "Places now carry the zone the game puts them in: the Burned-Out Remains in the Barrens read The Barrens, not Dustwallow Marsh, where zone maps overlap." },
  { v = "0.17.47", text = "Alliance: ... and that note you found (Westfall) now turns in at the Burned-Out Remains in the Barrens, where the game takes it, instead of pointing back at the Westfall remains where it starts." },
  { v = "0.17.46", text = "A quest giver who is not where the arrow points is noticed for any quest: a wandering giver like the Westfall Mouse sends the arrow to its next spot, and after every spot the quest is set aside for up to 10 min. New setting Max quest level below you (default 4): at 15, level 10 and lower pickups leave the route and are not auto-accepted." },
  { v = "0.17.45", text = "21 Forever chain quests whose chain ends in a quest with an objective are no longer marked as leading to a notable reward." },
  { v = "0.17.44", text = "Twelve Forever quests use the level the game shows: Delicate Instruments is level 8, not 10, so at 14 it is grey and no longer suggested." },
  { v = "0.17.43", text = "A finished kill objective stops counting: with Prowlers 8/8 on Protect the Frontier, the Targets line, the \"in view\" notice and the arrow move on to the Young Forest Bears." },
  { v = "0.17.42", text = "Stormwind, Mulgore, Redridge and Eastern Plaguelands NPCs are where the game shows them again (Archbishop Benedictus at 50.3, 45.4, not 58.6, 59.6), and the arrow inside Stormwind points at the right spot." },
  { v = "0.17.41", text = "A quest several NPCs give or take names the one the arrow points at (Report to Gryan Stoutmantle from Goldshire says Marshal Dughan), and the \"zone done\" arrow reads \"Go to Sentinel Hill\"." },
  { v = "0.17.40", text = "Quests a giver hands you with an item (Stormpike's Delivery, Report to Goldshire) are normal pickups again, not optional \"loot the item\" steps." },
  { v = "0.17.39", text = "Holiday and Scourge Invasion quests show only while the calendar has that event, and a missing event giver is set aside for up to 10 min; profession quests need the profession." },
  { v = "0.17.38", text = "Crowd switches end when that quest is done, so your other objectives where you stand come back first." },
  { v = "0.17.37", text = "What's new notes and a changelog. Type /tl news to see them again." },
  { v = "0.17.36", text = "/tl profile export and /tl profile import copy your settings and skipped quests to another PC." },
}

-- An existing account with no lastSeenVersion is treated as upgrading from
-- here, so players on 0.17.36 or older see the notes for 0.17.36 onward.
News.LEGACY_VERSION = "0.17.35"

-- "0.17.10" -> 0, 17, 10 as numbers; nil when it is not x.y.z.
function News.parse(v)
  local a, b, c = tostring(v or ""):match("^(%d+)%.(%d+)%.(%d+)$")
  if not a then
    return nil
  end
  return tonumber(a), tonumber(b), tonumber(c)
end

-- -1, 0 or 1. An unparseable version sorts below every real one.
function News.compare(x, y)
  local xa, xb, xc = News.parse(x)
  local ya, yb, yc = News.parse(y)
  if not xa and not ya then
    return 0
  elseif not xa then
    return -1
  elseif not ya then
    return 1
  end
  local xs, ys = { xa, xb, xc }, { ya, yb, yc }
  for i = 1, 3 do
    if xs[i] ~= ys[i] then
      return xs[i] < ys[i] and -1 or 1
    end
  end
  return 0
end

-- Notes with last < v <= current, oldest first.
function News.pending(last, current)
  local out = {}
  for _, n in ipairs(News.NOTES) do
    if News.compare(n.v, last) > 0 and News.compare(n.v, current) <= 0 then
      out[#out + 1] = n
    end
  end
  table.sort(out, function(p, q)
    return News.compare(p.v, q.v) < 0
  end)
  return out
end

local function show(note, say)
  say("What's new in " .. note.v .. ": " .. note.text)
end

-- Run once per login after the DB loads. fresh: no account DB existed
-- before this login. Returns how many notes were printed.
function News.onLogin(db, fresh, current, say)
  if type(db) ~= "table" then
    return 0
  end
  say = say or ns.print
  current = current or ns.version
  local shown = 0
  if not fresh and not (db.settings and db.settings.showNews == false) then
    for _, n in ipairs(News.pending(db.lastSeenVersion or News.LEGACY_VERSION, current)) do
      show(n, say)
      shown = shown + 1
    end
  end
  if News.compare(current, db.lastSeenVersion) > 0 then
    db.lastSeenVersion = current
  end
  return shown
end

-- /tl news: the newest notes again, oldest of them first.
function News.recent(count, say)
  say = say or ns.print
  local n = math.min(count or 3, #News.NOTES)
  for i = n, 1, -1 do
    show(News.NOTES[i], say)
  end
  return n
end
