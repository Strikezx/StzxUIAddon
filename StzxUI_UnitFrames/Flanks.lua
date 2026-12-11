-- StzxUI Unit Frames: Flanks, a party look for the HUD styles
--
--   | CORKY  ●                                         IKO |
--   | 92%           (( you )  [HUD]  ( target ))       23% |
--   | REEL                                         THISTLE |
--   | 64%                                             DEAD |
--
-- Your party, two either side of the HUD: name in class colour, a big
-- percent, and a thin upright bar on the outside that fills with health
-- (incoming heals as a soft green stretch). A red dot means a monster is
-- after them. Out of range, they fade.
--
-- Picked under Party & Raid > Party look. It needs a HUD style (Unit Frames >
-- Frame style); without one the classic party frames show. The left pair
-- moves with "HUD: you", the right pair with "HUD: target". In a raid it
-- steps aside for the raid frames.
--
-- Clicks: each member is a secure unit button (works in fights): left-click
-- targets, right-click opens the menu, and your click-casting spells work on
-- them like on the party frames.
--
-- Idea from the Iko plugin's "flanks" party look; StzxUI's own code. The
-- drawing (the "face") is ordinary frames; the click button sits over it.

local _, ns = ...
local StzxUI = _G.StzxUI
local Plain = StzxUI.Plain
local Style = ns.Style
local HUD = ns.HUD

local Flanks = {}
ns.Flanks = Flanks

local CELL_W, CELL_H = 130, 44
local BAR_W = 4
local OUTSIDE = 28        -- from the HUD frames' outer edges
local ROW_GAP = 12        -- between the two members on one side
local OUT_OF_RANGE = 0.45
local RANGE_EVERY = 0.5   -- seconds between range checks
local VISIBILITY = "[group:raid] hide; [group:party] show; hide"

-- Test frames: made-up members (no unit is read).
local SAMPLES = {
	{ name = "CORKY", class = "WARRIOR", pct = 92, aggro = true },
	{ name = "REEL", class = "PRIEST", pct = 64 },
	{ name = "IKO", class = "MAGE", pct = 23 },
	{ name = "THISTLE", class = "ROGUE", dead = true },
}

local faces, byUnit = {}, {}
local container, root
local testing = false

---------------------------------------------------------------------------
-- Clicks
---------------------------------------------------------------------------

local function ApplyClicks(button)
	button:SetAttribute("*type1", "target")
	button:SetAttribute("*type2", "togglemenu")
	for _, pair in ipairs(ns.ClickCastAttributes()) do button:SetAttribute(pair[1], pair[2]) end
	button:RegisterForClicks("AnyUp") -- buttons 3-5 too, for click-casting
end

-- Click-casting changed (Party & Raid page): now, or when the fight ends.
local clickWaiter
function Flanks.RefreshClickCast()
	if not container then return end
	if InCombatLockdown() then
		clickWaiter = clickWaiter or CreateFrame("Frame")
		clickWaiter:RegisterEvent("PLAYER_REGEN_ENABLED")
		clickWaiter:SetScript("OnEvent", function(self)
			self:UnregisterAllEvents()
			Flanks.RefreshClickCast()
		end)
		return
	end
	for _, face in ipairs(faces) do ApplyClicks(face.button) end
end

---------------------------------------------------------------------------
-- One member
---------------------------------------------------------------------------

local function MakeFace(i)
	local right = i > 2 -- party1 and 2 on the left, 3 and 4 on the right
	local unit = "party" .. i
	local face = CreateFrame("Frame", nil, root)
	face:SetSize(CELL_W, CELL_H)
	face:EnableMouse(false)
	face.unit, face.right = unit, right
	local align = right and "RIGHT" or "LEFT"

	-- The bar on the outer edge, the words inside it.
	face.bar = HUD.NewBar(face, true)
	face.bar:SetSize(BAR_W, CELL_H)
	face.bar:SetPoint(right and "RIGHT" or "LEFT")
	HUD.AddHealBar(face.bar)

	face.name = HUD.Text(face, HUD.LABEL_FONT, 11, HUD.COLOUR.label, align)
	face.name:SetPoint(right and "TOPRIGHT" or "TOPLEFT", face.bar, right and "TOPLEFT" or "TOPRIGHT", right and -8 or 8, 0)
	face.name:SetWidth(CELL_W - BAR_W - 24)
	face.big = HUD.Text(face, HUD.NUMBER_FONT, 26, HUD.COLOUR.value, align)
	face.big:SetPoint(right and "TOPRIGHT" or "TOPLEFT", face.name, right and "BOTTOMRIGHT" or "BOTTOMLEFT", 0, -1)

	-- A small red dot beside the number: something is attacking them.
	face.aggro = face:CreateTexture(nil, "OVERLAY")
	face.aggro:SetTexture(Style.ROUND_MASK)
	face.aggro:SetSize(7, 7)
	face.aggro:SetVertexColor(HUD.COLOUR.warn[1], HUD.COLOUR.warn[2], HUD.COLOUR.warn[3])
	face.aggro:SetPoint(right and "RIGHT" or "LEFT", face.big, right and "LEFT" or "RIGHT", right and -6 or 6, 0)
	face.aggro:Hide()

	-- The secure button over it: target, menu and click-casting, in fights too.
	local button = CreateFrame("Button", "StzxUIFlank" .. i, container, "SecureUnitButtonTemplate")
	button:SetAttribute("unit", unit)
	ApplyClicks(button)
	button:SetAllPoints(face)
	button:SetFrameLevel(face:GetFrameLevel() + 5)
	button:SetScript("OnEnter", function(self)
		GameTooltip_SetDefaultAnchor(GameTooltip, self)
		GameTooltip:SetUnit(unit)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	RegisterUnitWatch(button) -- shows only while that member is there
	face.button = button

	faces[i], byUnit[unit] = face, face
	return face
end

local function Place()
	local you, them = HUD.Frames()
	for i, face in ipairs(faces) do
		local right, upper = face.right, (i % 2 == 1)
		face:ClearAllPoints()
		local point = (upper and "BOTTOM" or "TOP") .. (right and "LEFT" or "RIGHT")
		face:SetPoint(point, right and them or you, right and "RIGHT" or "LEFT",
			right and OUTSIDE or -OUTSIDE, upper and ROW_GAP / 2 or -ROW_GAP / 2)
	end
end

local function PaintSample(face, sample)
	local c = C_ClassColor and C_ClassColor.GetClassColor(sample.class) or HUD.COLOUR.value
	face.name:SetText(sample.name)
	HUD.Paint(face.name, c)
	face.bar.healClip:Hide()
	face.bar:SetMinMaxValues(0, 100)
	face:SetAlpha(1)
	if sample.dead then
		face.big:SetText("DEAD")
		HUD.Paint(face.big, Style.DEAD)
		face.bar:SetValue(0)
	else
		face.big:SetFormattedText("%d%%", sample.pct)
		HUD.Paint(face.big, HUD.COLOUR.value)
		face.bar:SetValue(sample.pct)
		face.bar:SetStatusBarColor(c.r or c[1], c.g or c[2], c.b or c[3])
	end
	face.aggro:SetShown(sample.aggro and true or false)
end

local function UpdateRange(face)
	local inRange, checked = UnitInRange(face.unit)
	if issecretvalue and issecretvalue(inRange) then
		face:SetAlphaFromBoolean(inRange, 1, OUT_OF_RANGE)
	elseif checked and not inRange then
		face:SetAlpha(OUT_OF_RANGE)
	else
		face:SetAlpha(1)
	end
end

local function Shown(face)
	if testing then return true end
	return Plain(IsInGroup()) and not Plain(IsInRaid()) and Plain(UnitExists(face.unit)) and true or false
end

function Flanks.Update(face)
	local shown = Shown(face)
	face:SetShown(shown)
	if not shown then return end
	local unit = face.unit
	if testing and not Plain(UnitExists(unit)) then
		PaintSample(face, SAMPLES[tonumber(unit:match("%d"))])
		return
	end

	local name = UnitName(unit)
	local plainName = Plain(name)
	if plainName then face.name:SetText(plainName:upper()) else face.name:SetFormattedText("%s", name) end
	local colour = Style.UnitColour(unit)
	HUD.Paint(face.name, colour)

	local offline = Plain(UnitIsConnected(unit)) == false
	local dead = Plain(UnitIsDeadOrGhost(unit))
	face.bar:SetMinMaxValues(0, UnitHealthMax(unit))
	face.bar:SetValue(UnitHealth(unit))
	if offline or dead then
		face.big:SetText(offline and "OFFLINE" or "DEAD")
		HUD.Paint(face.big, Style.DEAD)
		face.bar:SetStatusBarColor(Style.DEAD.r, Style.DEAD.g, Style.DEAD.b)
		face.bar.healClip:Hide()
	else
		face.big:SetFormattedText("%.0f%%", ns.HealthPercent(unit))
		HUD.Paint(face.big, HUD.COLOUR.value)
		face.bar:SetStatusBarColor(colour.r, colour.g, colour.b)
		-- Incoming heals: a second bar from where the health ends (no sums).
		local heals = (HUD.Settings().healPrediction and UnitGetIncomingHeals) and UnitGetIncomingHeals(unit) or nil
		face.bar.healClip:SetShown(heals ~= nil)
		if heals ~= nil then
			face.bar.heal:SetHeight(CELL_H)
			face.bar.heal:SetMinMaxValues(0, UnitHealthMax(unit))
			face.bar.heal:SetValue(heals)
		end
	end

	-- 2 or 3: a monster is attacking them (3: they're its main target).
	local status = UnitThreatSituation and Plain(UnitThreatSituation(unit)) or nil
	face.aggro:SetShown(status ~= nil and status >= 2)
	UpdateRange(face)
end

function Flanks.UpdateAll()
	for _, face in ipairs(faces) do Flanks.Update(face) end
end

---------------------------------------------------------------------------
-- Building
---------------------------------------------------------------------------

local UNIT_EVENTS = { "UNIT_HEALTH", "UNIT_MAXHEALTH", "UNIT_CONNECTION", "UNIT_NAME_UPDATE", "UNIT_FLAGS",
	"UNIT_FACTION", "UNIT_THREAT_SITUATION_UPDATE" }

-- Called by the Party & Raid module (out of combat). Returns true when the
-- flanks were built (a HUD style is on), false to fall back to the party frames.
function Flanks.Build()
	if container then return true end
	if not HUD.Root() then return false end
	-- The faces' own parent: on the screen, not inside a HUD frame, so they
	-- keep their size when a HUD frame is scaled in move mode.
	root = CreateFrame("Frame", nil, UIParent)
	root:SetAllPoints(UIParent)
	root:SetFrameStrata("LOW")
	root:EnableMouse(false)

	-- A secure parent so the buttons can step aside in a raid, fights included.
	container = CreateFrame("Frame", "StzxUIFlanks", UIParent, "SecureHandlerStateTemplate")
	container:SetAllPoints(root)
	container:SetFrameStrata("LOW")
	RegisterStateDriver(container, "visibility", VISIBILITY)
	for i = 1, 4 do MakeFace(i) end
	Place()

	local events = CreateFrame("Frame")
	for _, event in ipairs(UNIT_EVENTS) do events:RegisterEvent(event) end
	pcall(events.RegisterEvent, events, "UNIT_HEAL_PREDICTION")
	events:RegisterEvent("GROUP_ROSTER_UPDATE")
	events:RegisterEvent("PLAYER_ENTERING_WORLD")
	events:SetScript("OnEvent", function(_, event, unit)
		if event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_ENTERING_WORLD" then
			Flanks.UpdateAll()
		elseif byUnit[unit] then
			Flanks.Update(byUnit[unit])
		end
	end)
	-- Range has no event: a light check twice a second while anyone shows.
	local wait = 0
	events:SetScript("OnUpdate", function(_, elapsed)
		wait = wait - elapsed
		if wait > 0 then return end
		wait = RANGE_EVERY
		for _, face in ipairs(faces) do
			if face:IsShown() and not testing then UpdateRange(face) end
		end
	end)

	StzxUI:RegisterTestMode("flanks", function(on)
		testing = on
		Flanks.UpdateAll()
	end)
	Flanks.UpdateAll()
	return true
end

-- For tests.
function Flanks.Faces() return faces end
