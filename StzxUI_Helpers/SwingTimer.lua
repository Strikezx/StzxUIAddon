-- StzxUI Helpers: swing timer
--
--   MAIN HAND                                    1.4
--   ─────────────────────────────                     (fills over the swing)
--   OFF HAND                                     0.9
--   ───────────────────
--   MAUL  (a queued next-swing attack: melee lines turn warm red)
--
-- One thin line per hand you swing with (main hand, off hand, ranged): the
-- time to your next swing and a line that fills as it comes round. Each line
-- shows only while its swing is running. Out of reach, the line dims and its
-- time turns red.
--
-- How, without the combat log: the Forever client tells addons about each
-- of your own swings (PLAYER_SWING: how long the swing takes and which hand,
-- C_SwingTimer for range), the same events Blizzard's own swing bars use.
-- While StzxUI's timer is on, Blizzard's bars (Edit Mode > Swing timers)
-- stay out of sight.
--
-- Idea from the Iko plugin's swing lines; StzxUI's own code.
-- Settings: Gameplay > Combat > Swing timer. Place it in move mode.

local ADDON_NAME = ...
local StzxUI = _G.StzxUI
local Plain = StzxUI.Plain

local SwingTimer = StzxUI:NewModule("SwingTimer", ADDON_NAME, {
	enabled = true,
	width = 240,
	offHand = true,
	ranged = true,
	hideBlizzard = true,   -- Blizzard's own swing bars stay hidden while this is on
}, {
	title = "Swing Timer",
	description = "Your next melee and ranged swing as thin lines, with queued attacks and range warning.",
})

local FONT = "Fonts\\ARIALN.TTF"
local FLAT = "Interface\\Buttons\\WHITE8x8"
local ROW, GAP = 22, 3
local GRACE = 0.2          -- a finished line stays this long (seconds) for the next swing to start
local RANGED_GRACE = 0.8   -- ranged waits a little longer (the shot's cast)
local DIM = 0.4
local LABEL = { 0.66, 0.69, 0.72 }
local VALUE = { 0.93, 0.94, 0.95 }
local FAR = { 1, 0.35, 0.31 }
local QUEUED = { 0.92, 0.47, 0.38 }
local RANGED = { 0.60, 0.84, 0.58 }

-- Next-swing attacks that replace your next melee hit, by class (first rank's
-- spell ID; looked up by name so every rank counts).
local NEXT_SWING = { WARRIOR = { 78, 845 }, DRUID = { 6807 }, HUNTER = { 2973 } }

local holder
local rows, byType = {}, {}
local queuedName    -- the queued attack's name, or nil
local testing = false
local hookedBlizzard = setmetatable({}, { __mode = "k" }) -- Blizzard's bars we've hooked

---------------------------------------------------------------------------
-- Reading
---------------------------------------------------------------------------

local function Supported()
	return type(C_SwingTimer) == "table" and Enum and Enum.PlayerSwingType ~= nil
end

-- The swing time of your equipped weapon for a hand (UnitAttackSpeed
-- returns main hand, off hand, ranged). nil when there's no such weapon.
local function WeaponSpeed(which)
	local speed = Plain((select(which, UnitAttackSpeed("player"))))
	if type(speed) == "number" and speed > 0 then return speed end
end

-- The next-swing attack you've queued (Heroic Strike, Cleave, Maul, Raptor
-- Strike), by name, or nil.
local function Queued()
	if not (C_Spell and C_Spell.IsCurrentSpell and C_Spell.GetSpellName) then return nil end
	local _, class = UnitClass("player")
	for _, id in ipairs(NEXT_SWING[Plain(class) or ""] or {}) do
		local name = Plain(C_Spell.GetSpellName(id))
		if name and Plain(C_Spell.IsCurrentSpell(name)) == true then return name end
	end
end
SwingTimer.Queued = Queued

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

local function Text(parent, size, colour, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY")
	fs:SetFont(FONT, size, "")
	fs:SetTextColor(colour[1], colour[2], colour[3])
	fs:SetShadowOffset(1, -1)
	fs:SetShadowColor(0, 0, 0, 0.9)
	fs:SetJustifyH(justify or "LEFT")
	fs:SetWordWrap(false)
	return fs
end

local function MakeRow(def)
	local row = CreateFrame("Frame", nil, holder)
	row:SetHeight(ROW)
	row:EnableMouse(false)
	row.def = def
	row.label = Text(row, 11, LABEL)
	row.label:SetPoint("TOPLEFT")
	row.time = Text(row, 12, VALUE, "RIGHT")
	row.time:SetPoint("TOPRIGHT")
	row.track = row:CreateTexture(nil, "BACKGROUND")
	row.track:SetTexture(FLAT)
	row.track:SetVertexColor(1, 1, 1, 0.12)
	row.track:SetHeight(2)
	row.track:SetPoint("BOTTOMLEFT", 0, 3)
	row.track:SetPoint("BOTTOMRIGHT", 0, 3)
	row.fill = row:CreateTexture(nil, "ARTWORK")
	row.fill:SetTexture(FLAT)
	row.fill:SetHeight(2)
	row.fill:SetPoint("BOTTOMLEFT", row.track, "BOTTOMLEFT")
	row:Hide()
	return row
end

local function RowColour(row)
	if row.def.melee and queuedName then return QUEUED end
	if row.def.key == "ranged" then return RANGED end
	local a = StzxUI.ACCENT
	if row.def.key == "off" then return { a.r * 0.75, a.g * 0.75, a.b * 0.75 } end
	return { a.r, a.g, a.b }
end

local function Wanted(row)
	local db = SwingTimer.db
	if row.def.key == "off" then return db.offHand end
	if row.def.key == "ranged" then return db.ranged end
	return true
end

-- Is a row's line live now? While its swing runs, or a moment after.
local function Live(row, now)
	if testing then return row.sample ~= nil end
	if row.start and now >= row.start + row.duration then
		-- The grace counts from when the swing came round, not from this redraw.
		row.graceUntil = row.start + row.duration + (row.def.melee and GRACE or RANGED_GRACE)
		row.start = nil
	end
	return row.start ~= nil or (row.graceUntil ~= nil and now < row.graceUntil)
end

-- Lay the live rows out top to bottom and fill their lines.
function SwingTimer.Paint()
	if not holder then return end
	local db = SwingTimer.db
	if not db.enabled then holder:Hide() return end
	local now, shown = GetTime(), 0
	holder:SetWidth(db.width)
	for _, row in ipairs(rows) do
		if Wanted(row) and Live(row, now) then
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, -shown * (ROW + GAP))
			row:SetPoint("TOPRIGHT", holder, "TOPRIGHT", 0, -shown * (ROW + GAP))
			local progress, left
			if testing then
				progress, left = row.sample[1], row.sample[2]
			elseif row.start then
				progress = (now - row.start) / row.duration
				left = row.start + row.duration - now
			else
				progress, left = 1, 0
			end
			progress = math.max(0, math.min(1, progress))
			row.fill:SetWidth(math.max(1, db.width * progress))
			local c = RowColour(row)
			row.fill:SetVertexColor(c[1], c[2], c[3], row.far and DIM or 1)
			row.label:SetText((row.def.melee and queuedName) and queuedName:upper() or row.def.label)
			row.time:SetFormattedText("%.1f", left)
			if row.far then row.time:SetTextColor(FAR[1], FAR[2], FAR[3])
			else row.time:SetTextColor(VALUE[1], VALUE[2], VALUE[3]) end
			row:Show()
			shown = shown + 1
		else
			row:Hide()
		end
	end
	holder:SetHeight(math.max(ROW, shown * (ROW + GAP) - GAP))
	holder:SetShown(shown > 0)
end

---------------------------------------------------------------------------
-- Blizzard's own swing bars
---------------------------------------------------------------------------

local BLIZZARD_BARS = { "SwingTimerMainHandFrame", "SwingTimerOffHandFrame", "SwingTimerRangedFrame" }

-- Hidden by alpha (they're Edit Mode frames: StzxUI never moves or hides them
-- outright), and shown again when StzxUI's timer or the setting is off.
local function HideBlizzard()
	local db = SwingTimer.db
	local hide = db.enabled and db.hideBlizzard
	for _, name in ipairs(BLIZZARD_BARS) do
		local bar = _G[name]
		if bar then
			if not hookedBlizzard[bar] then
				hookedBlizzard[bar] = true
				bar:HookScript("OnShow", function(self)
					if SwingTimer.db.enabled and SwingTimer.db.hideBlizzard then self:SetAlpha(0) end
				end)
			end
			bar:SetAlpha(hide and 0 or 1)
		end
	end
end
SwingTimer.HideBlizzard = HideBlizzard

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local function CheckRange()
	if not (C_SwingTimer and C_SwingTimer.IsTargetWithinSwingRange) then return end
	for _, row in ipairs(rows) do
		pcall(C_SwingTimer.EnableRangeCheck, row.def.type, true)
		-- nil: no check could be made (no target...). That's not "out of range".
		row.far = Plain(C_SwingTimer.IsTargetWithinSwingRange(row.def.type)) == false
	end
end

local function OnEvent(_, event, a, b, c)
	if not SwingTimer.db.enabled then return end
	if event == "PLAYER_SWING" then
		local row = byType[b]
		if row then
			-- The swing's length from the game; your weapon's speed if it's secret.
			local duration = Plain(a)
			if type(duration) ~= "number" or duration <= 0 then duration = WeaponSpeed(row.def.speed) end
			if duration then
				row.start, row.duration, row.graceUntil = GetTime(), duration, nil
			end
		end
	elseif event == "PLAYER_SWING_RANGE_UPDATE" then
		local row = byType[a]
		if row then row.far = Plain(c) == true and Plain(b) == false end
	elseif event == "PLAYER_TARGET_CHANGED" then
		CheckRange()
	elseif event == "ACTIONBAR_UPDATE_STATE" or event == "CURRENT_SPELL_CAST_CHANGED" then
		queuedName = Queued()
	elseif event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_REGEN_ENABLED" then
		HideBlizzard()
		CheckRange()
	end
	SwingTimer.Paint()
end

---------------------------------------------------------------------------
-- Settings and start
---------------------------------------------------------------------------

function SwingTimer:OnInitialize()
	local page = StzxUI:AddSettingsPage("Combat", "Combat timer, pet and healer mana, threat, swing timer and the marker wheel.")
	StzxUI:AddHeader(page, "Swing timer",
		"Thin lines to your next main-hand, off-hand and ranged swing. A queued Heroic Strike, Cleave, Maul or "
		.. "Raptor Strike turns them red and shows its name; out of range, the time turns red.", "Swing Timer")
	local on = StzxUI:AddCheckbox(page, self, "enabled", "Enable", "Show the swing timer. Place it in move mode.",
		function()
			HideBlizzard()
			SwingTimer.Paint()
		end)
	StzxUI:Sub(page, on)
	StzxUI:AddSlider(page, self, "width", "Width", nil, 120, 400, 10,
		function(value) return ("%d px"):format(value) end, function()
			StzxUI:SetMoverSize("SwingTimer", SwingTimer.db.width, ROW * 3 + GAP * 2)
			SwingTimer.Paint()
		end)
	StzxUI:AddCheckbox(page, self, "offHand", "Off hand", "A line for your off-hand weapon when dual wielding.",
		SwingTimer.Paint)
	StzxUI:AddCheckbox(page, self, "ranged", "Ranged", "Bows, guns, crossbows, wands and thrown.",
		SwingTimer.Paint)
	StzxUI:AddCheckbox(page, self, "hideBlizzard", "Hide Blizzard's",
		"Hide Blizzard's own swing bars (Edit Mode) while this is on.", HideBlizzard)
	StzxUI:EndSub(page)
end

function SwingTimer:OnEnable()
	holder = CreateFrame("Frame", "StzxUISwingTimer", UIParent)
	holder:SetSize(self.db.width, ROW)
	holder:EnableMouse(false)
	holder:Hide()

	if Supported() then
		local T = Enum.PlayerSwingType
		local defs = {
			{ type = T.MainHand, key = "main", label = "MAIN HAND", melee = true, speed = 1 },
			{ type = T.OffHand, key = "off", label = "OFF HAND", melee = true, speed = 2 },
			{ type = T.Ranged, key = "ranged", label = "RANGED", speed = 3 },
		}
		for _, def in ipairs(defs) do
			local row = MakeRow(def)
			rows[#rows + 1] = row
			byType[def.type] = row
		end
	else
		StzxUI:Say("swing timer: this client has no swing events (C_SwingTimer), so it stays off.")
	end

	StzxUI:RegisterMover("SwingTimer", holder, {
		label = "Swing timer",
		category = "Helpers",
		default = { "CENTER", "CENTER", -120, -230 },
		width = self.db.width,
		height = ROW * 3 + GAP * 2,
		isShown = function() return SwingTimer.db.enabled end,
	})

	local events = CreateFrame("Frame")
	for _, event in ipairs({ "PLAYER_SWING", "PLAYER_SWING_RANGE_UPDATE", "PLAYER_TARGET_CHANGED",
		"PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED", "ACTIONBAR_UPDATE_STATE", "CURRENT_SPELL_CAST_CHANGED" }) do
		pcall(events.RegisterEvent, events, event)
	end
	events:SetScript("OnEvent", OnEvent)
	-- The lines move every frame while a swing runs: redraw ~20 times a second while shown.
	local wait = 0
	holder:SetScript("OnUpdate", function(_, elapsed)
		wait = wait - elapsed
		if wait > 0 then return end
		wait = 0.05
		SwingTimer.Paint()
	end)

	-- Test frames: three sample lines to place.
	StzxUI:RegisterTestMode("swingtimer", function(on)
		testing = on
		local samples = { { 0.62, 1.4 }, { 0.30, 1.9 }, { 0.80, 0.6 } }
		for i, row in ipairs(rows) do row.sample = on and samples[i] or nil end
		SwingTimer.Paint()
	end)
	HideBlizzard()
	SwingTimer.Paint()
end

-- For tests.
SwingTimer.rows = rows
