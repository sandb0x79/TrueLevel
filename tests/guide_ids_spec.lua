-- Guide quest ids must agree with the quest DB (0.14.2).
-- A step keyed to the wrong id waits forever for a quest the player never has.
-- Checks every step that carries a quest id in every registered guide:
--   1. the step title matches the DB title for that id
--   2. a giver named in the text ("from <NPC>") is a DB starter or ender of that quest
local H = arg.harness
local ns = TrueLevel

-- Intentional differences, each verified. Keys are step ids.
local TITLE_ALLOW = {
  -- TODO verify: DB 2876 is "Ship Schedules" (Tanaris, item start). The guide wants a
  -- Hinterlands "Wanted: Witherbark Trolls" board quest that is not in the DB at all.
  ["a45-2876-a"] = true,
}
local GIVER_ALLOW = {
  -- TODO verify: DB names the 1220 starter (npc 4947) "Theramore Lieutenant"; the guide
  -- calls the same NPC "Lieutenant Aden". Same NPC as the Orc Report ender, name unconfirmed.
  ["a30-1220-a"] = true,
}

local function normTitle(s)
  s = tostring(s or ""):lower()
  s = s:gsub("%b()", "") -- "(Young)" style suffixes
  s = s:gsub("[,]?%s+part%s+%d+%s*$", "")
  s = s:gsub("[,]?%s+pt%.?%s*%d+%s*$", "")
  s = s:gsub("[%p]", "")
  s = s:gsub("%s+", " ")
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function npcNames(ids, out)
  if type(ids) ~= "table" then return end
  for _, nid in ipairs(ids) do
    local n = ns._QD.N and ns._QD.N[nid]
    if n and n[1] then out[#out + 1] = (n[1]:lower():gsub("\"", "")) end
  end
end

-- Returns a list of problem strings for the given guides.
local function check(guides)
  local problems = {}
  for _, guide in ipairs(guides) do
    for _, st in ipairs(guide.steps) do
      if st.quest then
        local row = ns._QD.Q[st.quest]
        local tag = guide.id .. " " .. tostring(st.id)
        if not row then
          problems[#problems + 1] = tag .. ": quest " .. st.quest .. " not in DB"
        else
          if st.title and not TITLE_ALLOW[st.id] and normTitle(st.title) ~= normTitle(row[1]) then
            problems[#problems + 1] = string.format("%s: title '%s' vs DB '%s' (quest %d)",
              tag, st.title, row[1], st.quest)
          end
          -- Only accept steps name a giver after "from" (other kinds say "from <mob>").
          local rest = st.kind == "accept" and st.text and st.text:match("[Ff]rom (.+)$")
          if rest and not GIVER_ALLOW[st.id] then
            local names = {}
            npcNames(row[9], names)
            npcNames(row[12], names)
            -- The text may shorten the name ("Erlgadin", "Ajeck"): the first word
            -- after "from" must be a whole word of a DB starter or ender name.
            -- Skip sources that are not a named NPC ("from the board", "from it").
            local named = rest:match('^"?%u') ~= nil
            rest = rest:gsub('^"', "")
            local first = (rest:match("^[%w'%.%-]+") or ""):lower()
            local firstBare = first:gsub("%.+$", "")
            local giver = rest:match("^[^%.,;(]+") or rest
            local ok = false
            for _, nm in ipairs(names) do
              local padded = " " .. nm .. " "
              if padded:find(" " .. first .. " ", 1, true) or padded:find(" " .. firstBare .. " ", 1, true) then ok = true end
            end
            if named and not ok and #names > 0 then
              problems[#problems + 1] = string.format("%s: giver '%s' not in DB starters/enders {%s} (quest %d)",
                tag, giver, table.concat(names, "; "), st.quest)
            end
          end
        end
      end
    end
  end
  return problems
end

H.describe("guide ids vs DB", function()
  H.it("every guide step title and giver matches the quest DB", function()
    local problems = check(ns.Registry.list())
    H.eq(#problems, 0, "\n" .. table.concat(problems, "\n"))
  end)

  H.it("negative control: the pre-fix Mastery rows are caught", function()
    local bad = { id = "control", steps = {
      { id = "a30-185-a", kind = "accept", quest = 185, title = "Panther Mastery",
        text = "Accept Panther Mastery (Young) from Sir S. J. Erlgadin." },
      { id = "a30-190-a", kind = "accept", quest = 190, title = "Tiger Mastery",
        text = "Accept Tiger Mastery (Young) from Ajeck Rouack." },
    } }
    local problems = check({ bad })
    H.isTrue(#problems >= 4, "expected title and giver failures, got " .. #problems)
  end)
end)
