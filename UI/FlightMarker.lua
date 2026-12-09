--[[
  Flight-map destination marker (0.9.0). When the planner's chosen leg is
  "Fly to X", opening the flight master's map rings node X.

  Mainline: FlightMapFrame pins (FlightMap_FlightPointPinTemplate) carry
  taxiNodeData.name / nodeID. Fallback: the classic TaxiFrame buttons
  TaxiButton1..N, in Compat.taxiNodes() slot order. Names are matched with
  Travel.key, the same rule the known-node capture uses.
]]

local ns = TrueLevel
local FM = {}
ns.FlightMarker = FM

function FM.destination(result)
  local t = result and result.travel
  if t and t.kind == "taxi" and t.node then
    return t.node
  end
  return nil
end

-- The frame to ring for `node`, or nil. Mainline pins first.
function FM.findTarget(node)
  local key = ns.Travel.key(node)
  if not key then
    return nil
  end
  local fmap = _G.FlightMapFrame
  if fmap and fmap.IsShown and fmap:IsShown() and fmap.EnumeratePinsByTemplate then
    for pin in fmap:EnumeratePinsByTemplate("FlightMap_FlightPointPinTemplate") do
      local data = pin.taxiNodeData
      if data and ns.Travel.key(data.name) == key then
        return pin, "flightmap"
      end
    end
  end
  local taxi = _G.TaxiFrame
  if taxi and taxi.IsShown and taxi:IsShown() then
    local nodes = ns.Compat.taxiNodes and ns.Compat.taxiNodes()
    local i = ns.Travel.matchNode(nodes, node)
    if i then
      -- 0.17.28: only a real slot; list position is not slot order, so no
      -- ring beats a ring on the wrong node.
      local slot = nodes[i].slot
      local button = slot and _G["TaxiButton" .. slot]
      if button then
        return button, "taxiframe"
      end
    end
  end
  return nil
end

local function ring(self)
  if self.ring then
    return self.ring
  end
  local r = CreateFrame("Frame", nil, UIParent)
  local tex = r:CreateTexture(nil, "OVERLAY")
  tex:SetAllPoints(r)
  tex:SetTexture("Interface\\Buttons\\CheckButtonHilight")
  tex:SetBlendMode("ADD")
  tex:SetVertexColor(1, 0.82, 0.2, 1)
  r.tex = tex
  r:Hide()
  self.ring = r
  return r
end

-- Ring the destination node. Returns the marked frame or nil.
function FM:mark(result)
  self:hide()
  local node = FM.destination(result or ns.lastResult)
  if not node then
    return nil
  end
  local target = FM.findTarget(node)
  if not target then
    return nil
  end
  local r = ring(self)
  r:SetParent(target)
  r:ClearAllPoints()
  r:SetPoint("CENTER", target, "CENTER", 0, 0)
  local w = target.GetWidth and target:GetWidth() or 16
  r:SetSize(w * 2.2, w * 2.2)
  if target.GetFrameLevel then
    r:SetFrameLevel(target:GetFrameLevel() + 5)
  end
  r:Show()
  self.target = target
  return target
end

-- TAXIMAP_OPENED: the map builds its pins after the event; mark next frame.
FM.RETRIES = 5
FM.RETRY_DELAY = 0.1

function FM:onOpened()
  local tries = 0
  local function try()
    tries = tries + 1
    if FM:mark(ns.lastResult) or tries >= FM.RETRIES then
      FM:hookMap()
      return
    end
    ns.Compat.after(FM.RETRY_DELAY, try)
  end
  ns.Compat.after(0.05, try)
end

-- Re-mark when the flight map changes continent or zoom (pins are rebuilt).
function FM:hookMap()
  local fmap = _G.FlightMapFrame
  if not fmap or self.hooked == fmap or not fmap.HookScript then
    return
  end
  self.hooked = fmap
  fmap:HookScript("OnShow", function()
    FM:onOpened()
  end)
  if fmap.SetMapID and _G.hooksecurefunc then
    _G.hooksecurefunc(fmap, "SetMapID", function()
      ns.Compat.after(0.05, function()
        FM:mark(ns.lastResult)
      end)
    end)
  end
end

function FM:hide()
  if self.ring then
    self.ring:Hide()
  end
  self.target = nil
end
