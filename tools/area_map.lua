--[[
  AreaTable id (Questie zone id) -> Forever uiMapID, shared by the Lua tools.

    local AM = dofile("tools/area_map.lua")
    AM.toUi(33)  --> 1434 (Stranglethorn Vale)

  The same table as tools/build_questdb.lua's areaToMap (that copy also
  feeds its map names, so it stays there). Used by tools/refresh_forever.lua
  and tools/build_triggers.lua.
]]

local M = {}

M.areaToMap = {
  [1]=1426,[3]=1418,[4]=1419,[8]=1435,[9]=1429,[10]=1431,[11]=1437,[12]=1429,[14]=1411,
  [24]=1429,[34]=1429,[59]=1429,[132]=1426,[154]=1420,[155]=1420,[188]=1438,
  [220]=1412,[221]=1412,[256]=1438,[363]=1411,[364]=1411,[365]=1411,
  [15]=1445,[16]=1447,[17]=1413,[28]=1422,[33]=1434,[36]=1416,[38]=1432,[40]=1436,
  [41]=1430,[44]=1433,[45]=1417,[46]=1428,[47]=1425,[51]=1427,[85]=1420,[130]=1421,
  [139]=1423,[141]=1438,[148]=1439,[215]=1412,[267]=1424,[331]=1440,[357]=1444,
  [361]=1448,[400]=1441,[405]=1443,[406]=1442,[440]=1446,[490]=1449,[493]=1450,
  [618]=1452,[1377]=1451,[1497]=1458,[1519]=1453,[1537]=1455,[1637]=1454,[1638]=1456,
  [1657]=1457,[2257]=1453,[2597]=1459,[3277]=1460,[3358]=1461,[616]=2482,
  [16591]=2548,[16606]=2524,[16848]=2482,[392]=1413,[976]=1446,
}

-- AreaTable ids that share their number with a uiMapID but are not that
-- map: QuestieDB zones.lua SUNKEN_TEMPLE = 1417 is an instance, while
-- uiMapID 1417 is Arathi Highlands. The only collision in zones.lua
-- (zone audit 2026-12-17). Read as an area, such an id has no zone map.
M.AREA_NOT_UI = { [1417] = true }

-- Whether a bare number is already a Forever uiMapID (the fallback every
-- toUi uses when Forever patches key spawns or zones by uiMapID). An id in
-- AREA_NOT_UI never is: the caller is holding an AreaTable id.
function M.isUiMapId(n)
  if type(n) ~= "number" or M.AREA_NOT_UI[n] then
    return false
  end
  return (n >= 1411 and n <= 1465) or n == 2482 or n == 2524 or n == 2548
end

function M.toUi(area)
  if type(area) ~= "number" then
    return nil
  end
  if M.areaToMap[area] then
    return M.areaToMap[area]
  end
  -- Forever patches sometimes key spawns by uiMapID already.
  if M.isUiMapId(area) then
    return area
  end
  return nil
end

return M
