# TrueLevel

A standalone leveling guide for **WoW: Forever**. It tells you what to do next, points an arrow at it, and keeps up when you go off script.

Most guide addons count steps, so one missed event or out-of-order quest leaves them stuck on the wrong step. TrueLevel has no step counter. Every time something changes (a quest, a zone, a level, a flight, a reload) it looks at your actual quest log and completed quests and works out the best next move from where you are standing. Drop in at level 34 with a messy log and it still knows what to do.

You do **not** need Questie, TomTom or any other addon. TrueLevel ships its own 1 to 60 quest database for both factions.

## Install

1. Copy the `TrueLevel` folder into `World of Warcraft\_forever_\Interface\AddOns\`, so you end up with `AddOns\TrueLevel\TrueLevel.toc`. Release zips already contain the `TrueLevel` folder: extract them straight into `AddOns`.
2. Restart the game (a new addon is not picked up by `/reload`).
3. Enable **TrueLevel** at the character select screen.

CurseForge flavor: **Forever**. Game version **1.60.1**, interface **16001**.

## What you get

**Guidance**
- A compact step window by the minimap: the quest, live objective counts (`3/8`), where to go and how far, and what comes next.
- A 3D waypoint arrow. Inside a kill or loot area it points at the nearest spawn of a mob you still need, and it names quest mobs you target or can see.
- Map and minimap highlights for kill and loot areas, and pins for quest givers and turn-ins.
- A `Targets:` line and a **Target** button (bindable) for the mobs your current step needs.

**Smart routing**
- Works in every zone, 1 to 60, both factions. Hand-written routes cover Human 1 to 10 and Alliance 30 to 60; the quest database covers everything else.
- Finishes the zone you are in before sending you elsewhere, and batches town stops (turn-ins and pickups) before you head out.
- Skips quests that are too high or too low for you (both limits are settings), grey quests, dungeon, battleground and War Effort quests, and quests for other classes or professions. Elite quests come last when you are solo ("Elite: group suggested").
- Holds far turn-ins until your route passes by, then delivers them together.
- Suggests your hearthstone or a flight path when it is clearly faster, and shows each leg of the trip (`Walk to flight master > Fly to Lakeshire > Turn in X`).
- Puts timed quests and escorts first.
- Offers an alternate when your kill area is crowded.

**Quality of life**
- Auto-accept and auto-turn-in for route quests (hold Shift to pause). Escorts, shared quests, quests that cost gold and reward choices are left to you.
- Sells grey items and repairs at vendors, and reminds you about repairs, food, water and ammo.
- Class trainer reminders that name your new spells and their cost.
- A leveling timer (`Lv 34: 41m | 12.3k XP/h | next in 52m`) and a mount savings tracker from level 30.
- Log cleanup: `/tl cleanup` lists quests your route will not use and lets you abandon them.
- Party sync: TrueLevel users in your party see each other's current quest and who still needs what. Off in raids; turn it off in Settings.
- Skip anything, even a whole zone, with an Undo button. `/tl skipped` lists what you skipped.
- Your settings and skipped quests can move to another PC (see below).

Everything is configurable under **Options > AddOns > TrueLevel**, and every option's tooltip names its slash command.

## Slash commands

| Command | What it does |
| --- | --- |
| `/tl` | Show or hide the window |
| `/tl why` | Why this step was picked, and the runners-up |
| `/tl skip` | Skip the current quest (`/tl skipstep` skips just this step) |
| `/tl skipzone` | Take a whole zone off your route: this step's zone, or `/tl skipzone <name>` (also in the right-click menu). `/tl unskipzone <name>` puts it back |
| `/tl undo` | Undo the last skip |
| `/tl skipped` | List skipped quests and zones; `/tl unskip <n>` brings one back |
| `/tl next` / `/tl prev` | Mark this step done / go back a step |
| `/tl resync` | Recompute everything from your quest log |
| `/tl cleanup` | Quests in your log the route will not use |
| `/tl avail` | Quests available to you here, and why any are left out |
| `/tl target` | Quest mobs for this step (`/tl target macro` makes a `TLTarget` macro) |
| `/tl timer` | Time per level and XP per hour |
| `/tl mount` | Mount savings breakdown |
| `/tl vendor` | Junk value, durability, food, water and ammo |
| `/tl party` | Party sync status |
| `/tl guide` | List guides; `/tl guide <id>` locks one, `/tl guide auto` unlocks |
| `/tl arrow` / `/tl lock` / `/tl minimap` | Toggle the arrow, window dragging, minimap button |
| `/tl opt` | Open the options |
| `/tl news` | What changed in recent updates |
| `/tl profile export` / `import` | Move your setup to another PC |
| `/tl help` | Every command |

Troubleshooting commands (`/tl probe`, `/tl apicheck`, `/tl debug`, `/tl perf` and others) are listed in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Moving your setup to another PC

On the old PC, type `/tl profile export`, press Ctrl+C on the highlighted text and get it to the new PC however you like. There, log in the same character, type `/tl profile import`, paste with Ctrl+V and press Import.

It carries your settings, skipped quests, skipped zones and "not offered" marks. It does not carry the window position, leveling timer history or recorded data. A damaged or edited string is refused and nothing changes, and an import never unskips anything.

## Privacy

Nothing leaves your PC except party sync, which sends your level, zone, current step and quest progress to TrueLevel users in your own party. TrueLevel also keeps an optional in-game recorder of quest giver and mob locations in your SavedVariables to improve future quest data; it is never sent anywhere. Turn it off with `/tl recorder off`.

## Data and accuracy

The quest database is built from the cMaNGOS classic world database, with QuestieDB Forever filling in Forever-only quests. Coordinates are classic-era and mostly accurate on Forever, but some are unconfirmed in game; the window marks those. Details are in [tools/SOURCES.md](tools/SOURCES.md).

## For developers

How the planner works, building the quest database, tests, adding a guide and what is verified on Forever: [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md). Release notes: [CHANGELOG.md](CHANGELOG.md).

## License

**GPL-3.0**. See `LICENSE`. Quest names, IDs, NPC names and coordinates are facts; step text is original. TrueLevel does not copy code or guide wording from other guide addons.
