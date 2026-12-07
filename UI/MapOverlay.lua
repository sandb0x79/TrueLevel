--[[
  World-map area fills and pooled pins. Minimap tint / rim tick when a
  cluster is in range. No per-frame allocation: a fixed pool of textures
  is shown, hidden, and resized.

  Area objectives draw soft circles (Textures/AreaBlob.tga). Single-point
  steps (pickup, turn-in, talk-to, lone object) draw one reused pin.
]]

local ns = TrueLevel
local MapOverlay = {}
ns.MapOverlay = MapOverlay

local BLOB = "Interface\\AddOns\\TrueLevel\\Textures\\AreaBlob"
local PIN_ACCEPT = "Interface\\GossipFrame\\AvailableQuestIcon"
local PIN_TURNIN = "Interface\\GossipFrame\\ActiveQuestIcon"
local PIN_OTHER = "Interface\\Minimap\\Tracking\\None"
local WHITE = "Interface\\Buttons\\WHITE8X8"

local MAX_AREA = 8
local MAX_PIN = 4
local LAYOUT_DT = 0.20

local function opacity()
  local v = 0.35
  if ns.Settings and ns.Settings.get then
    v = ns.Settings.get("areaOpacity")
  end
  if ns.Display and ns.Display.clampAreaOpacity then
    return ns.Display.clampAreaOpacity(v)
  end
  v = tonumber(v) or 0.35
  if v < 0.1 then
    return 0.1
  end
  if v > 0.7 then
    return 0.7
  end
  return v
end

local function pinTexture(kind)
  if kind == "turnin" then
    return PIN_TURNIN
  end
  if kind == "accept" or kind == "complete" or kind == "buy" then
    return PIN_ACCEPT
  end
  return PIN_OTHER
end

local function shownMapID()
  if WorldMapFrame and WorldMapFrame.GetMapID then
    local id = WorldMapFrame:GetMapID()
    if id then
      return id
    end
  end
  if ns.Compat and ns.Compat.bestMapForPlayer then
    return ns.Compat.bestMapForPlayer()
  end
  return nil
end

local function canvas()
  if not WorldMapFrame then
    return nil
  end
  if WorldMapFrame.ScrollContainer and WorldMapFrame.ScrollContainer.Child then
    return WorldMapFrame.ScrollContainer.Child
  end
  if WorldMapFrame.GetCanvas then
    local c = WorldMapFrame:GetCanvas()
    if c then
      return c
    end
  end
  if WorldMapFrame.ScrollContainer then
    return WorldMapFrame.ScrollContainer
  end
  return nil
end

local function placeOnCanvas(frame, mapID, x, y, size)
  local parent = canvas()
  if not frame or not parent or not x or not y then
    if frame then
      frame:Hide()
    end
    return false
  end
  local shown = shownMapID()
  if mapID and shown and mapID ~= shown then
    frame:Hide()
    return false
  end
  local w = parent.GetWidth and parent:GetWidth() or 0
  local h = parent.GetHeight and parent:GetHeight() or 0
  if not w or w < 8 or not h or h < 8 then
    frame:Hide()
    return false
  end
  frame:SetParent(parent)
  frame:SetSize(size, size)
  frame:ClearAllPoints()
  frame:SetPoint("CENTER", parent, "TOPLEFT", (x / 100) * w, -(y / 100) * h)
  frame:Show()
  return true
end

function MapOverlay:ensure()
  if self.ready or not CreateFrame then
    return self.ready
  end
  if not WorldMapFrame and not Minimap then
    return false
  end

  self.worldAreas = self.worldAreas or {}
  self.worldPins = self.worldPins or {}
  self.miniAreas = self.miniAreas or {}
  self.miniTicks = self.miniTicks or {}

  local parent = canvas() or WorldMapFrame or UIParent
  for i = 1, MAX_AREA do
    if not self.worldAreas[i] then
      local f = CreateFrame("Frame", nil, parent)
      f:SetSize(32, 32)
      f:Hide()
      local tex = f:CreateTexture(nil, "ARTWORK")
      tex:SetAllPoints()
      tex:SetTexture(BLOB)
      tex:SetBlendMode("BLEND")
      tex:SetVertexColor(0.92, 0.74, 0.22, 1)
      f.tex = tex
      self.worldAreas[i] = f
    end
    if Minimap and not self.miniAreas[i] then
      local f = CreateFrame("Frame", nil, Minimap)
      f:SetFrameStrata("MEDIUM")
      f:SetSize(24, 24)
      f:Hide()
      local tex = f:CreateTexture(nil, "ARTWORK")
      tex:SetAllPoints()
      tex:SetTexture(BLOB)
      tex:SetBlendMode("BLEND")
      tex:SetVertexColor(0.92, 0.74, 0.22, 1)
      f.tex = tex
      self.miniAreas[i] = f
    end
    if Minimap and not self.miniTicks[i] then
      local f = CreateFrame("Frame", nil, Minimap)
      f:SetFrameStrata("HIGH")
      f:SetSize(8, 8)
      f:Hide()
      local tex = f:CreateTexture(nil, "OVERLAY")
      tex:SetAllPoints()
      tex:SetTexture(WHITE)
      tex:SetVertexColor(0.92, 0.74, 0.22, 0.7)
      f.tex = tex
      self.miniTicks[i] = f
    end
  end
  for i = 1, MAX_PIN do
    if not self.worldPins[i] then
      local f = CreateFrame("Frame", nil, parent)
      f:SetSize(18, 18)
      f:Hide()
      local tex = f:CreateTexture(nil, "OVERLAY")
      tex:SetAllPoints()
      tex:SetTexture(PIN_ACCEPT)
      f.tex = tex
      self.worldPins[i] = f
    end
  end

  if not self.ticker then
    local elapsed = 0
    local host = Minimap or WorldMapFrame or UIParent
    if host and host.SetScript then
      local tick = CreateFrame("Frame", "TrueLevelMapOverlayTick", host)
      tick:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed < LAYOUT_DT then
          return
        end
        elapsed = 0
        if self.pool and (self.pool.areaUsed > 0 or self.pool.pinUsed > 0) then
          self:layout()
        end
      end)
      self.ticker = tick
    end
  end

  if WorldMapFrame and not self.hooked and WorldMapFrame.HookScript then
    WorldMapFrame:HookScript("OnShow", function()
      self:layout()
    end)
    if WorldMapFrame.ScrollContainer and WorldMapFrame.ScrollContainer.HookScript then
      WorldMapFrame.ScrollContainer:HookScript("OnSizeChanged", function()
        self:layout()
      end)
    end
    self.hooked = true
  end

  self.ready = true
  return true
end

function MapOverlay:create()
  self:ensure()
end

local function hidePool(list)
  if not list then
    return
  end
  for i = 1, #list do
    if list[i] then
      list[i]:Hide()
    end
  end
end

function MapOverlay:hideAll()
  hidePool(self.worldAreas)
  hidePool(self.worldPins)
  hidePool(self.miniAreas)
  hidePool(self.miniTicks)
end

-- Minimap pixel offset (+x east, +y north) from the player to a cluster
-- centre. Map-percent deltas are not square in yards, so world positions
-- (Compat.worldPosFromMap: continent, world X = north, world Y = west) are
-- used whenever both ends convert; the percent guess is only a fallback.
function MapOverlay.minimapOffset(pMap, px, py, ui, x, y, scale)
  local ox = (x - px) * scale * 4
  local oy = -(y - py) * scale * 4
  if ns.Compat and ns.Compat.worldPosFromMap then
    local _, wx1, wy1 = ns.Compat.worldPosFromMap(pMap, px, py)
    local _, wx2, wy2 = ns.Compat.worldPosFromMap(ui or pMap, x, y)
    if wx1 and wy1 and wx2 and wy2 then
      local dNorth = wx2 - wx1
      local dWest = wy2 - wy1
      ox = (-dWest) * scale
      oy = dNorth * scale
    end
  end
  return ox, oy
end

function MapOverlay:layout()
  local p = self.pool or (ns.Areas and ns.Areas.pool)
  if not p then
    return
  end
  if not self:ensure() then
    return
  end
  local a = opacity()
  local world = self.world or ns.lastWorld
  local shown = shownMapID()

  for i = 1, MAX_AREA do
    local cluster = i <= (p.areaUsed or 0) and p.areas[i]
    local wf = self.worldAreas and self.worldAreas[i]
    local mf = self.miniAreas and self.miniAreas[i]
    local tk = self.miniTicks and self.miniTicks[i]
    if cluster and cluster.x then
      local ui, x, y, r = cluster.mapID, cluster.x, cluster.y, cluster.r or 2.4
      local parent = canvas()
      local h = parent and parent.GetHeight and parent:GetHeight() or 0
      local size = math.max(24, (r * 2 / 100) * (h > 0 and h or 400))
      if wf then
        if wf.tex then
          wf.tex:SetAlpha(a)
          wf.tex:SetVertexColor(0.92, 0.74, 0.22, a)
        end
        placeOnCanvas(wf, ui, x, y, size)
      end
      -- Minimap: faint blob when the cluster is inside the view; otherwise
      -- a rim tick on the edge facing the nearest cluster.
      if mf and Minimap then
        local px = world and world.x
        local py = world and world.y
        local pMap = world and world.mapID
        local inRange = false
        local onRim = false
        local ox, oy = 0, 0
        local msize = 28
        if px and py and (not ui or not pMap or ui == pMap) then
          local yards
          if ns.Compat and ns.Compat.worldDistance then
            yards = ns.Compat.worldDistance(pMap, px, py, ui or pMap, x, y)
          end
          local view = 175
          if C_Minimap and C_Minimap.GetViewRadius then
            view = C_Minimap.GetViewRadius() or view
          end
          local rYards = (r / 100) * (view > 0 and (view / 0.4) or 400)
          if ns.Compat and ns.Compat.worldDistance then
            -- Approximate cluster radius in yards from a point on the rim.
            local rimX = x + r
            local rimYards = ns.Compat.worldDistance(ui or pMap, x, y, ui or pMap, rimX, y)
            if rimYards then
              rYards = rimYards
            end
          end
          local d = yards or 9999
          if d <= (view + rYards) then
            inRange = true
            local minimapW = Minimap.GetWidth and Minimap:GetWidth() or 140
            local scale = (minimapW * 0.5) / math.max(view, 1)
            -- Map % delta is not square in yards; use world axes when we can.
            ox, oy = MapOverlay.minimapOffset(pMap, px, py, ui or pMap, x, y, scale)
            msize = math.max(16, math.min(minimapW * 0.9, (rYards * 2) * scale))
            local distPx = math.sqrt(ox * ox + oy * oy)
            local half = minimapW * 0.5 - 6
            if distPx > half then
              inRange = false
              onRim = true
              local t = half / distPx
              ox, oy = ox * t, oy * t
            end
          elseif d < view * 3 then
            onRim = true
            local minimapW = Minimap.GetWidth and Minimap:GetWidth() or 140
            local half = minimapW * 0.5 - 6
            local dxPct, dyPct = x - px, y - py
            local len = math.sqrt(dxPct * dxPct + dyPct * dyPct)
            if len < 0.01 then
              len = 0.01
            end
            ox = (dxPct / len) * half
            oy = -(dyPct / len) * half
          end
        end
        if inRange then
          mf:ClearAllPoints()
          mf:SetSize(msize, msize)
          mf:SetPoint("CENTER", Minimap, "CENTER", ox, oy)
          if mf.tex then
            mf.tex:SetAlpha(a * 0.55)
          end
          mf:Show()
          if tk then
            tk:Hide()
          end
        else
          mf:Hide()
          if tk then
            if onRim then
              tk:ClearAllPoints()
              tk:SetPoint("CENTER", Minimap, "CENTER", ox, oy)
              tk:Show()
            else
              tk:Hide()
            end
          end
        end
      end
    else
      if wf then
        wf:Hide()
      end
      if mf then
        mf:Hide()
      end
      if tk then
        tk:Hide()
      end
    end
  end

  for i = 1, MAX_PIN do
    local pin = i <= (p.pinUsed or 0) and p.pins[i]
    local f = self.worldPins and self.worldPins[i]
    if f then
      if pin and pin.x then
        if f.tex then
          f.tex:SetTexture(pinTexture(pin.kind))
        end
        placeOnCanvas(f, pin.mapID or shown, pin.x, pin.y, 18)
      else
        f:Hide()
      end
    end
  end
end

function MapOverlay:show(step, world)
  self.step = step
  self.world = world
  local p = ns.Areas and ns.Areas.applyOverlay(step, world)
  self.pool = p
  if ns.Compat and ns.Compat.clearWaypoint then
    ns.Compat.clearWaypoint()
  end
  if not p or ((p.pinUsed or 0) == 0 and (p.areaUsed or 0) == 0) then
    if self.ready then
      self:hideAll()
    end
    return p
  end
  if CreateFrame then
    self:ensure()
    self:layout()
  end
  return p
end

function MapOverlay:clear()
  self.step = nil
  return self:show(nil, nil)
end

function MapOverlay:refresh()
  return self:show(self.step, self.world or ns.lastWorld)
end
