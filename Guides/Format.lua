--[[
  Guide data format
  =================

  Guides are Lua tables, not code. Engine.lua never hard-codes a route.
  Drop a new file in Guides/, register it in Registry.lua, and add the
  file to TrueLevel.toc.

  Required fields on a guide:
    id          stable string, used as the SavedVariables key
    title       shown in the UI
    faction     "Alliance" | "Horde" | nil
    steps       array of step tables, in intended order

  Optional guide fields:
    race        "Human" | "Orc" | ... (UnitRace file name, e.g. "Human")
    minLevel, maxLevel   level bracket; pickDefault uses these
    nextGuide   id of the following bracket (auto-switch when this one is done)
    notes       extra README-style text
    sources     list of { name, url, checked } tables
    verified    "forever" | "partial" | "unverified"

  Required fields on a step:
    id          stable string unique within the guide (never renumber these
                if you can help it; progress keys off them)
    kind        accept | complete | turnin | buy | goto | ding | bind | hearth |
                train | taxi | use
    text        one-line instruction, original wording (not copied from
                other addons)

  Common optional step fields:
    quest           numeric quest ID
    title           fallback name if C_QuestLog.GetTitleForQuestID is empty
    where           { mapID, map, x, y, npc, coordsVerified }
                    x,y are 0-100 map percents (TomTom /way style)
    requiresQuest   array of quest IDs that must be done or skipped first
    class, race, faction   filters; non-matching steps are skipped over
    optional        true = label it optional in the UI. Optional steps are
                    deferred (not current) once a later required guide quest
                    is in the log or completed, even if this optional quest
                    is still in the log. /tl prev can pin one back.
    level           for kind "ding"
    arrive          for travel kinds: auto-complete when the player is near
    arriveRadius    map-percent distance, default 2.5
    verified        true if the quest ID is confirmed on Forever
    note            shown to players as a small caveat (e.g. "coords unverified")
    dev             guide-author note (e.g. "quest ID assumed from Classic");
                    shown only while /tl debug is on, never to players
    travel          cross-continent hint for this step's destination
                    (e.g. "Boat from Booty Bay to Ratchet"); without it the
                    hint comes from Travel.CROSSINGS
    qlevel          intended quest level; mid-route joiners skip grey quests
                    unless that quest is still in the log
    maxLevel        step-level cap (same skip rule as qlevel / grey)
    minLevel        hide the step until the player reaches this level
                    (used for the Rogue 50 chain)

  Optional ding steps pass automatically while the player is still under
  that level so a checkpoint cannot stall the route.

  Mid-route join (level 34 dropping in with a partial log)
  --------------------------------------------------------
    The engine does not rewind to grey quests or earlier brackets the player
    never picked up. A quest still in the log always wins for grey logic.
    /tl skip hides the whole quest until /tl unskip, even if it stays in
    the log. The *displayed* current step is not "first unsatisfied on the
    list": when mapID is known, Planner.lua scores unsatisfied steps with
    the current zone first (pickups you qualify for, then completes/turn-ins
    you already have here). Earlier-zone leftovers in the log are tagged
    away. The curated step order is the zone backbone, not a GPS that
    yanks you back to Arathi while you stand in Theramore.

  Guide selection
  ---------------
    pickDefault matches faction (and race, while still in that starter's
    level band), then the bracket containing player level. Overlapping
    brackets: higher minLevel wins (45 prefers 45-60 over 30-45).
    /tl guide <id> locks. /tl guide auto unlocks.

  How the engine uses a step
  --------------------------
    accept    done if the quest is in the log OR flagged completed
    complete  done if flagged completed OR ReadyForTurnIn / all objectives done
    turnin    done if flagged completed. Displayed only when the quest is
              actually in the log AND ready (complete flag, finished
              objectives, or a true no-objective same-NPC turn-in). Empty
              GetQuestObjectives is not enough for a speak-with chain.
    ding      done if player level >= step.level
    goto/bind/hearth/train/taxi
              done if marked done, skipped, arrived (if arrive=true),
              OR a later quest step is already in the log / completed
    use       done if the related quest is ready/completed, or passed

  Skip: /tl skip records the whole quest (accept, complete, turn-in) in
  per-character skippedQuests. Follow-ups listed in requiresQuest also
  drop. /tl unskip restores the last skip. /tl skipstep hides only the
  current step. A turn-in is never current unless the live log says the
  quest is complete (IsComplete / finished objectives).

  Do not copy route text from OpenXP, RestedXP, or other incompatible
  licenses. Quest names, IDs, NPC names, and map coordinates are facts.
]]

local ns = TrueLevel
local Format = {}
ns.Format = Format

local KINDS = {
  accept = true,
  complete = true,
  turnin = true,
  buy = true,
  goto = true,
  ding = true,
  bind = true,
  hearth = true,
  train = true,
  taxi = true,
  use = true,
}

function Format.validate(guide)
  local errors = {}
  if type(guide) ~= "table" then
    errors[#errors + 1] = "guide is not a table"
    return errors
  end
  if type(guide.id) ~= "string" or guide.id == "" then
    errors[#errors + 1] = "guide.id is required"
  end
  if type(guide.title) ~= "string" or guide.title == "" then
    errors[#errors + 1] = "guide.title is required"
  end
  if type(guide.steps) ~= "table" then
    errors[#errors + 1] = "guide.steps is required"
    return errors
  end
  local seen = {}
  for i = 1, #guide.steps do
    local step = guide.steps[i]
    local prefix = "steps[" .. i .. "]"
    if type(step) ~= "table" then
      errors[#errors + 1] = prefix .. " is not a table"
    else
      if type(step.id) ~= "string" or step.id == "" then
        errors[#errors + 1] = prefix .. ".id is required"
      elseif seen[step.id] then
        errors[#errors + 1] = prefix .. " duplicate id " .. step.id
      else
        seen[step.id] = true
      end
      if not KINDS[step.kind] then
        errors[#errors + 1] = prefix .. " bad kind " .. tostring(step.kind)
      end
      if type(step.text) ~= "string" or step.text == "" then
        errors[#errors + 1] = prefix .. ".text is required"
      end
      if (step.kind == "accept" or step.kind == "complete" or step.kind == "turnin" or step.kind == "buy") and not step.quest then
        errors[#errors + 1] = prefix .. " " .. step.kind .. " needs quest"
      end
      if step.kind == "ding" and type(step.level) ~= "number" then
        errors[#errors + 1] = prefix .. " ding needs level"
      end
    end
  end
  return errors
end
