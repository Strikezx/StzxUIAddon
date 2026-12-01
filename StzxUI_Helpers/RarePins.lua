-- StzxUI Helpers: rare pins on the world map
--
-- The rares StzxUI has found in the zone you're in (Rares.lua) as small
-- pins on Blizzard's world map, at the spot you were when you saw each one.
-- Only on your current zone's map: open another zone's map and there are
-- none, so the map never fills up. The list itself is kept, so the pins are
-- back when you return.
--
-- Hover a pin: name, level, when you last saw it. Click: a map waypoint
-- there (if the game allows one on that map).
--
-- How: the world map is Blizzard's "map canvas". Things on it come from
-- data providers, each placing pins made from a pin template. StzxUI adds
-- one provider and one template (RarePins.xml). The map's code is loaded
-- on demand, so all of this is set up once Blizzard_WorldMap has loaded.

local _, ns = ...
local StzxUI = _G.StzxUI
local Rares = ns.Rares

local TEMPLATE = "StzxUIRarePinTemplate"
local FRESH = 3600 -- seen within the hour: full colour; older pins are faded

-- The pin's code. RarePins.xml names this table as the template's mixin;
-- the game copies it into each pin when the pin is made, which only happens
-- after Setup() below has filled it in.
StzxUIRarePinMixin = {}

local Pin = {}

function Pin:OnLoad()
	self:SetSize(18, 18)
	self:UseFrameLevelType("PIN_FRAME_LEVEL_VIGNETTE")
	self:SetScalingLimits(1, 1.0, 1.4)
	-- A gold diamond with a dark edge: easy to tell from Blizzard's own icons.
	self.edge = self:CreateTexture(nil, "BACKGROUND")
	self.edge:SetTexture("Interface\\Buttons\\WHITE8x8")
	self.edge:SetVertexColor(0, 0, 0, 0.9)
	self.edge:SetSize(13, 13)
	self.edge:SetPoint("CENTER")
	self.edge:SetRotation(math.pi / 4)
	self.icon = self:CreateTexture(nil, "ARTWORK")
	self.icon:SetTexture("Interface\\Buttons\\WHITE8x8")
	self.icon:SetSize(9, 9)
	self.icon:SetPoint("CENTER")
	self.icon:SetRotation(math.pi / 4)
end

function Pin:OnAcquired(rare, mapID)
	self.rare, self.mapID = rare, mapID
	local fresh = time() - (rare.seen or 0) < FRESH
	if rare.kind == "Rare elite" then
		self.icon:SetVertexColor(1, 0.65, 0.15)  -- orange: rare elite
	else
		self.icon:SetVertexColor(1, 0.85, 0.3)   -- gold: rare
	end
	self:SetAlpha(fresh and 1 or 0.55)
	self:SetPosition(rare.x, rare.y)
end

function Pin:OnMouseEnter()
	local rare = self.rare
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:AddLine(rare.name, 1, 0.82, 0.25)
	GameTooltip:AddDoubleLine(rare.kind or "Rare", rare.level and ("Level " .. rare.level) or "", 0.8, 0.8, 0.8, 1, 1, 1)
	GameTooltip:AddDoubleLine("Last seen", Rares.Ago(rare.seen), 0.8, 0.8, 0.8, 1, 1, 1)
	if (rare.count or 1) > 1 then
		GameTooltip:AddDoubleLine("Times seen", tostring(rare.count), 0.8, 0.8, 0.8, 1, 1, 1)
	end
	GameTooltip:AddLine(" ")
	GameTooltip:AddLine("Where you were when you spotted it (within about 40 yards).", 0.6, 0.6, 0.6, true)
	GameTooltip:AddLine("Click: map waypoint here.", 0.6, 0.6, 0.6)
	GameTooltip:Show()
end

function Pin:OnMouseLeave()
	GameTooltip:Hide()
end

function Pin:OnClick(button)
	if button == "LeftButton" then Rares.SetWaypoint(self.mapID, self.rare.x, self.rare.y, self.rare.name) end
end

---------------------------------------------------------------------------
-- Waypoints (also used by the info bar's list)
---------------------------------------------------------------------------

-- A map waypoint (the game's own, with its arrow) at a spot. Returns true if set.
function Rares.SetWaypoint(mapID, x, y, name)
	if not (mapID and x and y and C_Map and C_Map.SetUserWaypoint and UiMapPoint) then return false end
	if C_Map.CanSetUserWaypointOnMap and not C_Map.CanSetUserWaypointOnMap(mapID) then
		StzxUI:Say("the game doesn't allow a waypoint on this map.")
		return false
	end
	C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, x, y))
	if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
	StzxUI:Say(("waypoint set where you saw |cffffd166%s|r (%.1f, %.1f)."):format(name or "the rare", x * 100, y * 100))
	return true
end

---------------------------------------------------------------------------
-- The data provider
---------------------------------------------------------------------------

local provider

-- The pins this map should show: this zone's rares with a known spot, when
-- the map shows the zone you're in (also used by the tests).
function Rares.PinsFor(mapID)
	local list = {}
	if not (Rares.db and Rares.db.mapPins and Rares.db.remember) or not mapID or mapID ~= Rares.CurrentZone() then
		return list
	end
	for _, rare in ipairs(Rares.List(mapID)) do
		if rare.x and rare.y then list[#list + 1] = rare end
	end
	return list
end

local function Setup()
	if provider or not (WorldMapFrame and WorldMapFrame.AddDataProvider and MapCanvasDataProviderMixin and MapCanvasPinMixin) then
		return
	end
	Mixin(StzxUIRarePinMixin, MapCanvasPinMixin, Pin)
	provider = CreateFromMixins(MapCanvasDataProviderMixin)
	function provider:RemoveAllData()
		self:GetMap():RemoveAllPinsByTemplate(TEMPLATE)
	end
	function provider:RefreshAllData()
		self:RemoveAllData()
		local map = self:GetMap()
		local mapID = map:GetMapID()
		for _, rare in ipairs(Rares.PinsFor(mapID)) do
			map:AcquirePin(TEMPLATE, rare, mapID)
		end
	end
	WorldMapFrame:AddDataProvider(provider)
end

-- Redraw the pins (the list or a setting changed).
function Rares.RefreshPins()
	if provider and provider:GetMap() and WorldMapFrame:IsShown() then provider:RefreshAllData() end
end

-- Called from Rares:OnEnable (Rares.lua): set up now or when the map loads.
function Rares.StartPins()
	Rares.OnChange(Rares.RefreshPins)
	if C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("Blizzard_WorldMap") then
		Setup()
		return
	end
	local waiter = CreateFrame("Frame")
	waiter:RegisterEvent("ADDON_LOADED")
	waiter:SetScript("OnEvent", function(self, _, name)
		if name == "Blizzard_WorldMap" then
			self:UnregisterAllEvents()
			Setup()
		end
	end)
end
