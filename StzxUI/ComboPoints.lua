-- StzxUI.Combo: combo point pips, shared by the target frame and nameplates
--
-- On Forever, combo points work the Classic way: they sit on your target
-- (switch targets and they're gone, unless you come back). Blizzard reads
-- them with GetComboPoints("player", "target"), and shows them on its own
-- target frame's portrait, which StzxUI hides. So StzxUI draws its own.
--
-- Who has them: rogues always, druids in cat form (Blizzard's own rule:
-- a druid whose power is energy).
--
-- The game may hide the count from addons in some fights ("secret"), and
-- secret numbers can't be compared. So each pip is a tiny bar, pip 1 going
-- from 0 to 1, pip 2 from 1 to 2, and so on. StzxUI hands every pip the
-- same count and each bar fills itself: with 3 points, pips 1-3 are full and
-- 4-5 empty. StzxUI never has to ask "is it 3?".
--
-- Use: local row = StzxUI.Combo.CreateRow(parent); row:Layout(width, height)
-- and StzxUI.Combo.OnChange(fn) to hear when you start or stop using them
-- (cat form on/off). Rows refill themselves on every combo point change.

local StzxUI = _G.StzxUI
local Plain = StzxUI.Plain

local Combo = {}
StzxUI.Combo = Combo

Combo.MAX = 5
Combo.GAP = 2 -- pixels between pips

local WHITE = "Interface\\Buttons\\WHITE8X8"
-- Gold pips, and the fifth red: full means "time for a finisher".
local COLOURS = {
	{ 1, 0.82, 0.1 }, { 1, 0.82, 0.1 }, { 1, 0.82, 0.1 }, { 1, 0.82, 0.1 },
	{ 1, 0.25, 0.15 },
}

local rows = setmetatable({}, { __mode = "k" })
local listeners = {}

---------------------------------------------------------------------------
-- Reading
---------------------------------------------------------------------------

-- Do you use combo points right now? (Plain values only: class and power type.)
function Combo.InUse()
	local _, class = UnitClass("player")
	if class == "ROGUE" then return true end
	if class == "DRUID" then
		local energy = Enum and Enum.PowerType and Enum.PowerType.Energy or 3
		return Plain(UnitPowerType("player")) == energy
	end
	return false
end

-- Combo points on your target. Possibly secret: only ever handed to pips.
function Combo.Count()
	if GetComboPoints then return GetComboPoints("player", "target") end
	return UnitPower("player", Enum.PowerType.ComboPoints)
end

---------------------------------------------------------------------------
-- Pips
---------------------------------------------------------------------------

local function Fill(row)
	local count = Combo.Count()
	for _, pip in ipairs(row.pips) do pip:SetValue(count) end
end
Combo.Fill = Fill

-- Size the row: `width` across all five pips, each `height` tall.
local function Layout(row, width, height)
	local pipWidth = math.max(4, math.floor((width - Combo.GAP * (Combo.MAX - 1)) / Combo.MAX))
	row:SetSize(pipWidth * Combo.MAX + Combo.GAP * (Combo.MAX - 1), height)
	for i, pip in ipairs(row.pips) do
		pip.edge:SetSize(pipWidth, height)
		pip.edge:ClearAllPoints()
		pip.edge:SetPoint("LEFT", row, "LEFT", (i - 1) * (pipWidth + Combo.GAP), 0)
	end
end

function Combo.CreateRow(parent)
	local row = CreateFrame("Frame", nil, parent)
	row:EnableMouse(false)
	row.pips = {}
	for i = 1, Combo.MAX do
		-- A black square with a 1-pixel edge; inside it, a dark empty slot
		-- and the coloured bar that fills it.
		local edge = CreateFrame("Frame", nil, row)
		edge:EnableMouse(false)
		local back = edge:CreateTexture(nil, "BACKGROUND")
		back:SetAllPoints()
		back:SetColorTexture(0, 0, 0, 1)
		local pip = CreateFrame("StatusBar", nil, edge)
		pip:SetPoint("TOPLEFT", 1, -1)
		pip:SetPoint("BOTTOMRIGHT", -1, 1)
		pip:EnableMouse(false)
		local slot = pip:CreateTexture(nil, "BACKGROUND")
		slot:SetAllPoints()
		slot:SetColorTexture(0.12, 0.12, 0.12, 0.9)
		pip:SetStatusBarTexture(WHITE)
		pip:SetStatusBarColor(COLOURS[i][1], COLOURS[i][2], COLOURS[i][3])
		pip:SetMinMaxValues(i - 1, i) -- empty below i, full from i up
		pip:SetValue(0)
		pip.edge = edge
		row.pips[i] = pip
	end
	row.Layout = Layout
	row:SetScript("OnShow", Fill)
	rows[row] = true
	Layout(row, 100, 6)
	return row
end

-- fn() runs when you start or stop using combo points (cat form, login).
function Combo.OnChange(fn)
	table.insert(listeners, fn)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local function FillAll()
	for row in pairs(rows) do
		if row:IsShown() then Fill(row) end
	end
end

local function Changed()
	for _, fn in ipairs(listeners) do fn() end
	FillAll()
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_TARGET_CHANGED")
events:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
events:RegisterUnitEvent("UNIT_POWER_UPDATE", "player")
events:RegisterUnitEvent("UNIT_POWER_FREQUENT", "player")
events:RegisterUnitEvent("UNIT_MAXPOWER", "player")
events:RegisterUnitEvent("UNIT_DISPLAYPOWER", "player")
-- Points moved to a new target keep their count, so no power event fires.
pcall(events.RegisterEvent, events, "COMBO_TARGET_CHANGED")
events:SetScript("OnEvent", function(_, event, _, powerType)
	if event == "UNIT_POWER_UPDATE" or event == "UNIT_POWER_FREQUENT" then
		-- Energy ticks fire this all the time: only combo point changes count.
		if powerType == "COMBO_POINTS" then FillAll() end
	elseif event == "PLAYER_TARGET_CHANGED" or event == "COMBO_TARGET_CHANGED" or event == "UNIT_MAXPOWER" then
		FillAll()
	else
		-- Form or power type changed, or zoning: maybe in or out of cat form.
		Changed()
	end
end)
