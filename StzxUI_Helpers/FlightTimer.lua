-- StzxUI Helpers: flight timer
--
-- A slim bar while you're on a flight:
--
--   Ironforge                 You                  Lakeshire
--   [=========================|------+-------------------]   4:12
--                                    Morgan's Vigil
--
-- The ends are where you left from and where you're going; "+" ticks are the
-- stops on the way (the next one is named under its tick); the marker is you.
--
-- How long a flight takes: the game doesn't tell addons, so StzxUI LEARNS each
-- route. The first time you fly one, the bar shows how long you've been
-- flying; when you land at the end, that time is saved (StzxUIFlightsDB,
-- shared by all your characters). Next time the same route shows a countdown
-- and real progress. Landing early (the Land button) doesn't save a time.
--
-- How it knows the route: Blizzard's flight map calls TakeTaxiNode(index)
-- when you pick a destination (forever branch, Blizzard_UIPanels_Game/Shared/
-- TaxiFrame.lua). StzxUI hooks it and, while the map is still open, reads the
-- start (the node of type "CURRENT"), the destination and each hop's stop
-- (GetNumRoutes, TaxiGetNodeSlot) plus their map spots (TaxiNodePosition):
-- the distance between spots places the stop ticks along the bar. The flight
-- itself starts when UnitOnTaxi("player") turns true. Flights aren't combat:
-- nothing here is secret.
--
-- Survives a /reload mid-flight: the flight in progress is kept in the saved
-- table (with its start as a clock time, which a /reload doesn't disturb) and
-- picked up again if you're still on a taxi.
--
-- Landing early (StzxUI's Land button or Blizzard's own leave button, which
-- both call TaxiRequestEarlyLanding) marks the flight so its time isn't saved.

local ADDON_NAME = ...
local StzxUI = _G.StzxUI
local Plain = StzxUI.Plain

local FlightTimer = StzxUI:NewModule("FlightTimer", ADDON_NAME, {
	enabled = true,
	width = 320,
	thickness = 4,     -- the bar's height
	showNames = true,  -- start and destination names
	showStops = true,  -- ticks for stops on the way, the next one named
	earlyExit = true,  -- a "Land" button (lands at the next flight master)
	fade = true,       -- fade in and out instead of popping
}, {
	title = "Flight Timer",
	description = "A bar while you fly: where from, where to, stops on the way, and the time left once StzxUI has learned the route.",
})

local FONT = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
local FLAT = "Interface\\Buttons\\WHITE8x8"
local MIN_LEARN = 5        -- seconds: anything shorter isn't saved as a route time
local RESUME_WITHIN = 3600 -- seconds: after a /reload, only pick up a flight this recent
local FADE_SPEED = 4       -- alpha per second

local bar
local flight   -- the flight in progress: { from, to, stops = { {name, at} }, key, startedAt (time()), early }
local pending  -- picked on the map, waiting for the taxi to start: { ..., pickedAt (GetTime()) }
local testing = false

---------------------------------------------------------------------------
-- Pure helpers (tested in the harness)
---------------------------------------------------------------------------

-- "Ironforge, Dun Morogh" -> "Ironforge".
function FlightTimer.ShortName(name)
	if type(name) ~= "string" then return "?" end
	return (name:match("^([^,]+)") or name)
end

-- One key per route, start to end (a route with different stops is a
-- different flight, so the stops are part of it).
function FlightTimer.RouteKey(from, to, stops)
	local parts = { from or "?" }
	for _, stop in ipairs(stops or {}) do parts[#parts + 1] = stop.name end
	parts[#parts + 1] = to or "?"
	return table.concat(parts, " > ")
end

-- Where each stop sits along the bar (0 start .. 1 end), from the map spots
-- of start, stops and end: the share of the whole path flown at each stop.
function FlightTimer.StopFractions(points)
	local total, legs = 0, {}
	for i = 2, #points do
		local a, b = points[i - 1], points[i]
		local d = (a.x and b.x) and math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2) or 0
		legs[i - 1] = d
		total = total + d
	end
	local fractions, run = {}, 0
	for i = 1, #points - 2 do -- one per stop (points between start and end)
		run = run + legs[i]
		fractions[i] = total > 0 and run / total or i / (#points - 1)
	end
	return fractions
end

-- 75 -> "1:15", 3725 -> "1:02:05".
function FlightTimer.FormatTime(seconds)
	seconds = math.max(0, math.floor((seconds or 0) + 0.5))
	local h, m, s = math.floor(seconds / 3600), math.floor(seconds / 60) % 60, seconds % 60
	if h > 0 then return ("%d:%02d:%02d"):format(h, m, s) end
	return ("%d:%02d"):format(m, s)
end

-- The saved table (account-wide).
local function DB()
	StzxUIFlightsDB = type(StzxUIFlightsDB) == "table" and StzxUIFlightsDB or {}
	StzxUIFlightsDB.routes = StzxUIFlightsDB.routes or {}
	return StzxUIFlightsDB
end

-- The learned time for a route, or nil.
function FlightTimer.Known(key)
	local route = DB().routes[key]
	return route and route.seconds
end

-- A flight ended at its destination after `seconds`: remember it.
function FlightTimer.Learn(key, seconds)
	if not key or not seconds or seconds < MIN_LEARN then return false end
	local routes = DB().routes
	local route = routes[key] or { flights = 0 }
	route.seconds = math.floor(seconds + 0.5)
	route.flights = (route.flights or 0) + 1
	routes[key] = route
	return true
end

function FlightTimer.CountRoutes()
	local n = 0
	for _ in pairs(DB().routes) do n = n + 1 end
	return n
end

---------------------------------------------------------------------------
-- Reading the route off the flight map
---------------------------------------------------------------------------

local function NodePoint(slot)
	if not TaxiNodePosition then return {} end
	local x, y = TaxiNodePosition(slot)
	return { x = x, y = y }
end

-- Called (via the TakeTaxiNode hook) with the destination's node index while
-- the flight map is still open.
function FlightTimer.ReadRoute(index)
	if not (NumTaxiNodes and TaxiNodeName and TaxiNodeGetType) then return nil end
	local from, fromSlot
	for i = 1, NumTaxiNodes() do
		if TaxiNodeGetType(i) == "CURRENT" then
			from, fromSlot = TaxiNodeName(i), i
			break
		end
	end
	local route = { from = from, to = TaxiNodeName(index), stops = {} }
	local points = { fromSlot and NodePoint(fromSlot) or {} }
	local hops = GetNumRoutes and GetNumRoutes(index) or 1
	if TaxiGetNodeSlot then
		for hop = 1, hops - 1 do -- each hop but the last ends at a stop
			local slot = TaxiGetNodeSlot(index, hop, false)
			if slot then
				route.stops[#route.stops + 1] = { name = TaxiNodeName(slot) }
				points[#points + 1] = NodePoint(slot)
			end
		end
	end
	points[#points + 1] = NodePoint(index)
	for i, at in ipairs(FlightTimer.StopFractions(points)) do
		if route.stops[i] then route.stops[i].at = at end
	end
	route.key = FlightTimer.RouteKey(route.from, route.to, route.stops)
	return route
end

---------------------------------------------------------------------------
-- The bar
---------------------------------------------------------------------------

local function Text(parent, size, r, g, b)
	local fs = parent:CreateFontString(nil, "OVERLAY")
	fs:SetFont(FONT, size, "OUTLINE")
	fs:SetTextColor(r or 1, g or 1, b or 1)
	fs:SetWordWrap(false)
	return fs
end

local function Build()
	local A = StzxUI.ACCENT
	bar = CreateFrame("Frame", "StzxUIFlightTimer", UIParent)
	bar:SetSize(FlightTimer.db.width, 40)
	bar:SetFrameStrata("MEDIUM")
	bar:Hide()
	bar:SetAlpha(0)

	-- The track (dark), the flown part (accent), end caps and the "you" marker.
	bar.track = bar:CreateTexture(nil, "BACKGROUND")
	bar.track:SetTexture(FLAT)
	bar.track:SetVertexColor(0, 0, 0, 0.65)
	bar.fill = bar:CreateTexture(nil, "BORDER")
	bar.fill:SetTexture(FLAT)
	bar.fill:SetVertexColor(A.r, A.g, A.b, 0.9)
	bar.startCap = bar:CreateTexture(nil, "ARTWORK")
	bar.endCap = bar:CreateTexture(nil, "ARTWORK")
	for _, cap in ipairs({ bar.startCap, bar.endCap }) do
		cap:SetTexture(FLAT)
		cap:SetVertexColor(A.r, A.g, A.b, 1)
	end
	bar.you = bar:CreateTexture(nil, "OVERLAY")
	bar.you:SetTexture(FLAT)
	bar.you:SetVertexColor(1, 1, 1, 1)
	bar.youLabel = Text(bar, 10)
	bar.youLabel:SetText("You")

	bar.fromText = Text(bar, 11)
	bar.toText = Text(bar, 11)
	bar.timeText = Text(bar, 12, A.r, A.g, A.b)
	bar.learning = Text(bar, 9, 0.7, 0.7, 0.7)
	bar.learning:SetText("learning this route")
	bar.stopText = Text(bar, 10, 0.8, 0.8, 0.8)
	bar.ticks = {}

	-- Land early: lands at the next flight master on the way.
	bar.land = CreateFrame("Button", nil, bar, "UIPanelButtonTemplate")
	bar.land:SetSize(48, 18)
	StzxUI.Skin.StzxButton(bar.land)
	bar.land:SetText("Land")
	bar.land:SetScript("OnClick", function(self)
		if TaxiRequestEarlyLanding and Plain(UnitOnTaxi("player")) then
			TaxiRequestEarlyLanding() -- the hook in OnEnable marks the flight as cut short
			self:Disable()
		end
	end)
	bar.land:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Land at the next flight master")
		GameTooltip:Show()
	end)
	bar.land:SetScript("OnLeave", function() GameTooltip:Hide() end)

	bar:SetScript("OnUpdate", function(self, elapsed)
		FlightTimer.Tick(elapsed)
		-- Fade towards shown or hidden.
		local target = self.wanted and 1 or 0
		local alpha = self:GetAlpha()
		if not FlightTimer.db.fade then alpha = target
		elseif alpha < target then alpha = math.min(target, alpha + elapsed * FADE_SPEED)
		elseif alpha > target then alpha = math.max(target, alpha - elapsed * FADE_SPEED) end
		self:SetAlpha(alpha)
		if alpha == 0 and not self.wanted and not pending then self:Hide() end
	end)

	StzxUI:RegisterMover("FlightTimer", bar, {
		label = "Flight timer",
		category = "Helpers",
		default = { "TOP", "TOP", 0, -120 },
		isShown = function() return FlightTimer.db.enabled end,
	})
end

-- Lay the bar out for the current width and thickness.
function FlightTimer.Layout()
	if not bar then return end
	local db = FlightTimer.db
	local w, t = db.width, db.thickness
	bar:SetWidth(w)
	bar.track:ClearAllPoints()
	bar.track:SetPoint("LEFT", bar, "LEFT", 0, 0)
	bar.track:SetSize(w, t)
	bar.fill:ClearAllPoints()
	bar.fill:SetPoint("LEFT", bar.track, "LEFT", 0, 0)
	bar.fill:SetHeight(t)
	bar.startCap:ClearAllPoints()
	bar.startCap:SetPoint("CENTER", bar.track, "LEFT", 0, 0)
	bar.startCap:SetSize(t + 4, t + 4)
	bar.endCap:ClearAllPoints()
	bar.endCap:SetPoint("CENTER", bar.track, "RIGHT", 0, 0)
	bar.endCap:SetSize(t + 4, t + 4)
	bar.you:SetSize(2, t + 10)
	bar.fromText:ClearAllPoints()
	bar.fromText:SetPoint("BOTTOMLEFT", bar.track, "TOPLEFT", -2, 6)
	bar.toText:ClearAllPoints()
	bar.toText:SetPoint("BOTTOMRIGHT", bar.track, "TOPRIGHT", 2, 6)
	bar.timeText:ClearAllPoints()
	bar.timeText:SetPoint("LEFT", bar.track, "RIGHT", 10, 0)
	bar.learning:ClearAllPoints()
	bar.learning:SetPoint("TOP", bar.track, "BOTTOM", 0, -4)
	bar.land:ClearAllPoints()
	bar.land:SetPoint("LEFT", bar.timeText, "RIGHT", 8, 0)
end

local function TickMark(i)
	local tick = bar.ticks[i]
	if not tick then
		tick = bar:CreateTexture(nil, "ARTWORK")
		tick:SetTexture(FLAT)
		bar.ticks[i] = tick
	end
	return tick
end

-- Draw the bar for a flight `elapsed` seconds in (known: the route's time, or nil).
function FlightTimer.Draw(route, elapsed, known)
	if not bar then return end
	local db = FlightTimer.db
	local w, t = db.width, db.thickness
	local progress = known and known > 0 and math.min(1, elapsed / known) or nil

	bar.fromText:SetText(FlightTimer.ShortName(route.from))
	bar.toText:SetText(FlightTimer.ShortName(route.to))
	bar.fromText:SetShown(db.showNames)
	bar.toText:SetShown(db.showNames)

	if progress then
		bar.fill:SetWidth(math.max(1, w * progress))
		bar.fill:Show()
		bar.you:ClearAllPoints()
		bar.you:SetPoint("CENTER", bar.track, "LEFT", w * progress, 0)
		bar.you:Show()
		bar.youLabel:ClearAllPoints()
		bar.youLabel:SetPoint("BOTTOM", bar.you, "TOP", 0, 2)
		-- "You" would sit on top of a name near either end: hide it there.
		bar.youLabel:SetShown(not db.showNames or (progress > 0.18 and progress < 0.82))
		bar.timeText:SetText(FlightTimer.FormatTime(known - elapsed))
		bar.learning:Hide()
	else
		bar.fill:Hide()
		bar.you:Hide()
		bar.youLabel:Hide()
		bar.timeText:SetText(FlightTimer.FormatTime(elapsed))
		bar.learning:Show()
	end

	-- Stops: a tick each; the next one ahead named under it.
	local A = StzxUI.ACCENT
	local nextStop
	for i, stop in ipairs(route.stops or {}) do
		local tick = TickMark(i)
		tick:ClearAllPoints()
		tick:SetPoint("CENTER", bar.track, "LEFT", w * (stop.at or 0.5), 0)
		tick:SetSize(2, t + 6)
		local passed = progress and stop.at and progress >= stop.at
		if passed then tick:SetVertexColor(A.r, A.g, A.b, 1) else tick:SetVertexColor(0.85, 0.85, 0.85, 1) end
		tick:SetShown(db.showStops)
		if not passed and not nextStop then nextStop = { stop = stop, tick = tick } end
	end
	for i = #(route.stops or {}) + 1, #bar.ticks do bar.ticks[i]:Hide() end
	if db.showStops and nextStop and not bar.learning:IsShown() then
		bar.stopText:ClearAllPoints()
		bar.stopText:SetPoint("TOP", nextStop.tick, "BOTTOM", 0, -2)
		bar.stopText:SetText(FlightTimer.ShortName(nextStop.stop.name))
		bar.stopText:Show()
	else
		bar.stopText:Hide()
	end

	bar.land:SetShown(db.earlyExit and not testing and TaxiRequestEarlyLanding ~= nil)
end

local function Want(shown)
	if not bar then return end
	bar.wanted = shown
	if shown then
		bar:Show()
		if not FlightTimer.db.fade then bar:SetAlpha(1) end
	end
end

---------------------------------------------------------------------------
-- Following a flight
---------------------------------------------------------------------------

local function StartFlight(route, startedAt)
	flight = route
	flight.startedAt = startedAt or time()
	flight.guid = Plain(UnitGUID("player"))
	DB().current = flight -- for picking it up again after a /reload
	if bar then bar.land:Enable() end
	Want(FlightTimer.db.enabled)
end

local function EndFlight()
	if not flight then return end
	local seconds = time() - flight.startedAt
	if not flight.early then FlightTimer.Learn(flight.key, seconds) end
	flight = nil
	DB().current = nil
	if not testing then Want(false) end
end

-- Every frame while the bar is up (and while waiting for a picked flight).
function FlightTimer.Tick()
	if testing then return end
	local onTaxi = Plain(UnitOnTaxi("player"))
	if pending then
		if onTaxi then
			local route = pending
			pending = nil
			StartFlight(route)
		elseif GetTime() - pending.pickedAt > 10 then
			pending = nil -- never took off (not enough money, map closed ...)
			if not flight then Want(false) end
		end
	end
	if flight then
		if not onTaxi then
			EndFlight()
			return
		end
		FlightTimer.Draw(flight, time() - flight.startedAt, FlightTimer.Known(flight.key))
	end
end

-- The flight map: a destination was picked.
local function OnTakeTaxiNode(index)
	if not FlightTimer.db.enabled then return end
	local route = FlightTimer.ReadRoute(index)
	if not route or not route.from or not route.to then return end
	route.pickedAt = GetTime()
	pending = route
	if bar then
		bar:Show() -- so OnUpdate runs and sees the take-off (still invisible: not wanted yet)
	end
end

-- After a /reload or login: still on the flight we were following?
local function Resume()
	local current = DB().current
	if not current then return end
	local onTaxi = Plain(UnitOnTaxi("player"))
	local sameCharacter = current.guid == nil or current.guid == Plain(UnitGUID("player"))
	if onTaxi and sameCharacter and current.startedAt and time() - current.startedAt < RESUME_WITHIN then
		-- Keep following: the start is a clock time, so the time is still right.
		StartFlight(current, current.startedAt)
	else
		DB().current = nil
	end
end

---------------------------------------------------------------------------
-- Test frames: a sample flight, for placing the bar
---------------------------------------------------------------------------

local SAMPLE = {
	from = "Ironforge, Dun Morogh", to = "Lakeshire, Redridge",
	stops = { { name = "Thelsamar, Loch Modan", at = 0.32 }, { name = "Morgan's Vigil, Burning Steppes", at = 0.66 } },
}

function FlightTimer.ShowTest(on)
	testing = on and FlightTimer.db.enabled
	if not bar then return end
	if testing then
		FlightTimer.Layout()
		FlightTimer.Draw(SAMPLE, 101, 245)
		Want(true)
	elseif not flight then
		Want(false)
	end
end

---------------------------------------------------------------------------
-- Module
---------------------------------------------------------------------------

local function Relayout()
	FlightTimer.Layout()
	if testing then FlightTimer.Draw(SAMPLE, 101, 245) end
	if not FlightTimer.db.enabled and not testing then Want(false) end
end

function FlightTimer:OnInitialize()
	-- Its own page, Travel (Gameplay tab).
	local page = StzxUI:AddSettingsPage("Travel")
	StzxUI:AddHeader(page, "Flight timer",
		"A bar while you fly: where you left from, where you're going, the stops on the way and you. "
		.. "The game doesn't tell addons how long a flight takes, so StzxUI learns each route: the first "
		.. "time it shows how long you've been flying, after that a countdown. Place it in move mode.")
	StzxUI:AddCheckbox(page, self, "enabled", "Show the flight timer", nil, Relayout)
	StzxUI:AddSlider(page, self, "width", "Width", nil, 180, 600, 10,
		function(value) return ("%d px"):format(value) end, Relayout)
	StzxUI:AddSlider(page, self, "thickness", "Bar height", nil, 2, 12, 1,
		function(value) return ("%d px"):format(value) end, Relayout)
	StzxUI:AddCheckbox(page, self, "showNames", "Show where from and where to", nil, Relayout)
	StzxUI:AddCheckbox(page, self, "showStops", "Show stops on the way",
		"A tick for each flight master you pass; the next one is named under the bar.", Relayout)
	StzxUI:AddCheckbox(page, self, "earlyExit", "A Land button",
		"Lands at the next flight master on the way. A flight cut short isn't saved as the route's time.", Relayout)
	StzxUI:AddCheckbox(page, self, "fade", "Fade in and out")
	StzxUI:AddButton(page, "Learned flight times", "Forget", function()
		StzxUI:ShowDialog({
			title = "Forget flight times",
			text = ("Forget the %d learned flight time(s)? Each route is learned again the next time you fly it.")
				:format(FlightTimer.CountRoutes()),
			accept = "Forget",
			onAccept = function() DB().routes = {} return true end,
		})
	end, "Shared by all your characters. Forget them if a route's time looks wrong.")
end

function FlightTimer:OnEnable()
	Build()
	FlightTimer.Layout()
	if TakeTaxiNode then hooksecurefunc("TakeTaxiNode", OnTakeTaxiNode) end
	-- Either Land button (ours or Blizzard's leave button): a cut-short flight.
	if TaxiRequestEarlyLanding then
		hooksecurefunc("TaxiRequestEarlyLanding", function() if flight then flight.early = true end end)
	end
	StzxUI:RegisterTestMode("flighttimer", FlightTimer.ShowTest)
	local events = CreateFrame("Frame")
	events:RegisterEvent("PLAYER_ENTERING_WORLD")
	events:SetScript("OnEvent", Resume)
	Resume()
end
