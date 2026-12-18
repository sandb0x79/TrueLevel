-- Guard for feat/seen-npc-spots: every read of an NPC's DB spawn points
-- (the packed list at DB/Spawns.lua N[id][2]) goes through
-- QuestDB.npcSpawns, or QuestDB.npcPoint for a single DB point, so a spot
-- the player saw the NPC at wins wherever a step's where is built. A read
-- that is not a where (an existence check, a whole-DB index, a zone test)
-- carries a "spawn-read:" comment on the same line saying why.
--
-- Flags:
--   N[...][2]                     a direct read of an N row's points
--   <row>[2] where <row> was read from N[...] / .N[...] / lookup[...]
--                                 in the previous few lines
-- Returns a list of { line = n, text = s } for unmarked reads in `src`.
return function(src)
  local bad = {}
  local lines = {}
  for l in (src .. "\n"):gmatch("([^\n]*)\n") do
    lines[#lines + 1] = l
  end
  local function code(l)
    return (l:gsub("%-%-.*$", ""))
  end
  for i = 1, #lines do
    local l = lines[i]
    local c = code(l)
    if not l:find("spawn%-read:") then
      local hit = c:find("%f[%w_]N%[[^%]]+%]%s*%[2%]") ~= nil
      if not hit then
        for var in c:gmatch("([%a_][%w_]*)%[2%]") do
          for j = math.max(1, i - 4), i do
            local cj = code(lines[j])
            if cj:find("%f[%w_]" .. var .. "%s*=%s*[^=]*%f[%w_]N%[")
              or cj:find("%f[%w_]" .. var .. "%s*=%s*[^=]*%f[%w_]lookup%[") then
              hit = true
            end
          end
        end
      end
      if hit then
        bad[#bad + 1] = { line = i, text = l }
      end
    end
  end
  return bad
end
