--[[
  Provenance ranks for the quest DB.

  Stored per quest in ns._QD.P (sparse): missing means server-db.
    0 server-db   cMaNGOS classic world dump
    1 questie     QuestieDB Forever gap-fill (9xxxx, Forever deltas)
    2 recorded    aggregated from in-game TrueLevel recorder
    3 manual      tools/forever_overlay.lua

  Override hierarchy (highest wins):
    manual > recorded > server-db > questie
]]

local M = {}
M.SERVER = 0
M.QUESTIE = 1
M.RECORDED = 2
M.MANUAL = 3

-- Numeric stored values are not ordered the way merge is. Use RANK.
M.RANK = {
  [1] = 0, -- questie lowest
  [0] = 1, -- server-db
  [2] = 2, -- recorded
  [3] = 3, -- manual
}

M.LABEL = {
  [0] = "server-db",
  [1] = "questie",
  [2] = "recorded",
  [3] = "manual",
}

function M.rank(prov)
  return M.RANK[prov or 0] or 1
end

function M.wins(newProv, oldProv)
  return M.rank(newProv) >= M.rank(oldProv)
end

function M.label(prov)
  return M.LABEL[prov or 0] or "server-db"
end

return M
