--[[--------------------------------------------------------------------------
  CT-Reborn -- Minimap.lua
  Hand-rolled minimap button. LibDBIcon would do this too, but embedding a
  library for one button is exactly what this addon avoids.
----------------------------------------------------------------------------]]

local ADDON, ns = ...
local L = ns.L
local rad, deg, cos, sin, atan2 = math.rad, math.deg, math.cos, math.sin, math.atan2

local ICON = "Interface\\Icons\\Ability_Warrior_Rampage"

local button

--------------------------------------------------------------------------------
-- Placement
--------------------------------------------------------------------------------

-- Square minimaps (ElvUI and friends) need the point clamped to the edge of a
-- square rather than projected onto a circle, or the button floats off the
-- corners. Addons publish the shape through this well-known global.
local function IsRound()
  local shape = _G.GetMinimapShape and _G.GetMinimapShape()
  return shape == nil or shape == "ROUND"
end

local function UpdatePosition()
  if not button then return end

  local angle = rad(ns.db.minimap.angle or 202)
  local half  = (Minimap:GetWidth() or 140) / 2
  local x, y

  if IsRound() then
    local r = half + 10
    x, y = cos(angle) * r, sin(angle) * r
  else
    -- Project onto the square, then push out past the border.
    local r = half + 10
    x, y = cos(angle), sin(angle)
    local m = math.max(math.abs(x), math.abs(y))
    x, y = (x / m) * r, (y / m) * r
  end

  button:ClearAllPoints()
  button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end
ns.UpdateMinimapPosition = UpdatePosition

--------------------------------------------------------------------------------
-- Tooltip
--------------------------------------------------------------------------------
local function ShowTooltip(self)
  GameTooltip:SetOwner(self, "ANCHOR_LEFT")
  GameTooltip:AddLine("CT-Reborn", 0.36, 0.78, 1)
  GameTooltip:AddLine(" ")
  GameTooltip:AddDoubleLine(L["Left click"], L["Open the options"], 1, 1, 1, 0.8, 0.8, 0.8)
  GameTooltip:AddDoubleLine(L["Right click"], L["Lock / unlock the frames"], 1, 1, 1, 0.8, 0.8, 0.8)
  GameTooltip:AddDoubleLine(L["Shift + left click"], L["Show sample text"], 1, 1, 1, 0.8, 0.8, 0.8)
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(L["Drag to move around the minimap."], 0.6, 0.6, 0.6)
  GameTooltip:Show()
end

--------------------------------------------------------------------------------
-- Construction
--------------------------------------------------------------------------------
local function Build()
  -- Named so minimap button collectors (MinimapButtonButton and the like) can
  -- find and gather it.
  button = CreateFrame("Button", "CTRebornMinimapButton", Minimap)
  button:SetSize(31, 31)
  button:SetFrameStrata("MEDIUM")
  button:SetFrameLevel(8)
  button:RegisterForClicks("AnyUp")
  button:RegisterForDrag("LeftButton")
  button:SetMovable(true)

  local bg = button:CreateTexture(nil, "BACKGROUND")
  bg:SetSize(20, 20)
  bg:SetPoint("TOPLEFT", 7, -5)
  bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")

  local icon = button:CreateTexture(nil, "ARTWORK")
  icon:SetSize(18, 18)
  icon:SetPoint("TOPLEFT", 7, -6)
  icon:SetTexture(ICON)
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  button.icon = icon

  local border = button:CreateTexture(nil, "OVERLAY")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

  button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")

  button:SetScript("OnEnter", ShowTooltip)
  button:SetScript("OnLeave", function() GameTooltip:Hide() end)

  button:SetScript("OnClick", function(_, mouseButton)
    if mouseButton == "RightButton" then
      ns:SetLocked(not ns.db.locked)
    elseif IsShiftKeyDown() then
      ns:RunTest()
    else
      ns:ToggleOptions()
    end
  end)

  -- Dragging: the angle is recomputed from the cursor every frame while held.
  button:SetScript("OnDragStart", function(self)
    self.dragging = true
    GameTooltip:Hide()
    self:SetScript("OnUpdate", function(s)
      local mx, my = Minimap:GetCenter()
      local scale = Minimap:GetEffectiveScale()
      if not mx or not scale or scale == 0 then return end
      local px, py = GetCursorPosition()
      px, py = px / scale, py / scale
      ns.db.minimap.angle = deg(atan2(py - my, px - mx)) % 360
      UpdatePosition()
    end)
  end)

  button:SetScript("OnDragStop", function(self)
    self.dragging = nil
    self:SetScript("OnUpdate", nil)
    UpdatePosition()
  end)

  UpdatePosition()
end

--------------------------------------------------------------------------------
-- Public
--------------------------------------------------------------------------------
function ns:UpdateMinimapButton()
  if ns.db.minimap.hide then
    if button then button:Hide() end
    return
  end
  if not button then Build() end
  UpdatePosition()
  button:Show()
end

function ns:InitMinimap()
  if not Minimap then return end
  ns:UpdateMinimapButton()
end
