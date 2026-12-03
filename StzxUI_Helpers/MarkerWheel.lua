-- StzxUI Helpers: the marker wheel
--
-- Hold your marker-wheel key: a ring of the 8 raid markers pops up round the
-- mouse, with "clear" in the middle.
--
--            [star]
--     [cross]      [circle]
--   [square]  (X)   [diamond]
--     [moon]       [triangle]
--            [skull]
--
-- Let go of the key over a marker: your target gets it (or loses its marker,
-- over the X). Let go anywhere else: nothing happens. You can also just
-- click a marker. Works in fights.
--
-- How, under Midnight's rules (marking a unit is protected: SetRaidTarget):
--   * every slice is a secure action button: type "raidtarget", marker 1-8,
--     action "set" (Blizzard's SECURE_ACTIONS.raidtarget; "set" never
--     toggles a marker off), unit "target"; the middle one has action "clear"
--   * the key is bound (an override binding) to an invisible secure button,
--     the "opener", that hears the key go down and up. Secure code wrapped
--     round its click (SecureHandlerWrapScript) runs in fights too:
--       key down: put the wheel at the cursor ("$cursor") and show it
--       key up:   hide it; if the mouse is over a slice (IsUnderMouse), copy
--                 that slice's marker onto the opener, whose own click then
--                 does the marking (it acts on key up: useOnKeyDown = false)
--   * choosing a key or switching the wheel off changes bindings: out of
--     combat only (waits for the fight to end).

local ADDON_NAME = ...
local StzxUI = _G.StzxUI

local MarkerWheel = StzxUI:NewModule("MarkerWheel", ADDON_NAME, {
	enabled = true,
	key = "",     -- "" until you pick one
	size = 1,     -- scale
}, {
	title = "Marker Wheel",
	description = "Hold a key for a ring of the 8 raid markers at the mouse; let go over one to mark your target.",
})

local RADIUS, SLICE = 78, 34
-- The disc behind the slots, drawn 200 px across (on screen, at wheel size
-- 100%). Art for it is 256 px, so 1 screen px = 1.28 art px: slot centres
-- 100 art px from the middle, slots 22 art px in radius, outer edge at 122.
local RING = 200
local ICON = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_"
local CLEAR_ICON = "Interface\\Buttons\\UI-GroupLoot-Pass-Up"
-- Round the ring clockwise from the top (Blizzard's numbers: 1 star, 2
-- circle, 3 diamond, 4 triangle, 5 moon, 6 square, 7 cross, 8 skull).
local ORDER = { 1, 2, 3, 4, 8, 5, 6, 7 }

local KEYS = {
	{ "", "None" }, { "`", "` (backtick)" }, { "Z", "Z" }, { "X", "X" }, { "C", "C" }, { "V", "V" },
	{ "T", "T" }, { "G", "G" }, { "H", "H" }, { "Y", "Y" },
	{ "BUTTON3", "Middle mouse button" }, { "BUTTON4", "Mouse button 4" }, { "BUTTON5", "Mouse button 5" },
}

local wheel, opener
local pending = false

-- The secure code round the opener's click (restricted: runs in fights too).
local OPENER_CLICK = [[
	local wheel = self:GetFrameRef("wheel")
	if down then
		self:SetAttribute("type", nil)
		wheel:ClearAllPoints()
		wheel:SetPoint("CENTER", "$cursor", "BOTTOMLEFT", 0, 0)
		wheel:Show()
	else
		local chosen
		for i = 0, 8 do
			local slice = self:GetFrameRef("slice" .. i)
			if slice and slice:IsUnderMouse() then chosen = slice end
		end
		wheel:Hide()
		if chosen then
			self:SetAttribute("type", "raidtarget")
			self:SetAttribute("marker", chosen:GetAttribute("marker"))
			self:SetAttribute("action", chosen:GetAttribute("action"))
		else
			self:SetAttribute("type", nil)
		end
	end
]]
-- A slice clicked with the mouse: the wheel goes after its marking.
local SLICE_CLICKED = [[ self:GetParent():Hide() ]]

local function Slice(index, marker, x, y)
	local b = CreateFrame("Button", "StzxUIMarkerWheelSlice" .. index, wheel, "SecureActionButtonTemplate")
	b:SetSize(SLICE, SLICE)
	b:SetPoint("CENTER", wheel, "CENTER", x, y)
	b:RegisterForClicks("AnyUp")
	b:SetAttribute("type", "raidtarget")
	b:SetAttribute("unit", "target")
	b:SetAttribute("marker", marker)
	b:SetAttribute("action", marker == 0 and "clear" or "set")
	local back = b:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0, 0, 0, 0.55)
	local icon = b:CreateTexture(nil, "ARTWORK")
	icon:SetPoint("TOPLEFT", 4, -4)
	icon:SetPoint("BOTTOMRIGHT", -4, 4)
	icon:SetTexture(marker == 0 and CLEAR_ICON or (ICON .. marker))
	-- Under the mouse: lit with the accent colour (looks only, fine in fights).
	local glow = b:CreateTexture(nil, "BORDER")
	glow:SetAllPoints()
	local A = StzxUI.ACCENT
	glow:SetColorTexture(A.r, A.g, A.b, 0.45)
	glow:Hide()
	b:HookScript("OnEnter", function() glow:Show() end)
	b:HookScript("OnLeave", function() glow:Hide() end)
	b.icon, b.glow = icon, glow
	SecureHandlerWrapScript(b, "OnClick", wheel, nil, SLICE_CLICKED)
	SecureHandlerSetFrameRef(opener, "slice" .. index, b)
	return b
end

local function Build()
	wheel = CreateFrame("Frame", "StzxUIMarkerWheel", UIParent, "SecureHandlerBaseTemplate")
	wheel:SetSize(RADIUS * 2 + SLICE, RADIUS * 2 + SLICE)
	wheel:SetFrameStrata("DIALOG")
	wheel:Hide()
	local ring = wheel:CreateTexture(nil, "BACKGROUND")
	ring:SetPoint("CENTER")
	ring:SetSize(RING, RING)
	ring:SetTexture("Interface\\Buttons\\WHITE8x8")
	ring:SetVertexColor(0.05, 0.06, 0.08, 0.6)
	if wheel.CreateMaskTexture then -- a round disc behind the slices
		local mask = wheel:CreateMaskTexture()
		mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		mask:SetAllPoints(ring)
		ring:AddMaskTexture(mask)
	end

	opener = CreateFrame("Button", "StzxUIMarkerWheelKey", UIParent, "SecureActionButtonTemplate")
	opener:SetSize(1, 1)
	opener:RegisterForClicks("AnyDown", "AnyUp")
	opener:SetAttribute("useOnKeyDown", false) -- mark on key up (key down shows the wheel)
	opener:SetAttribute("unit", "target")
	SecureHandlerSetFrameRef(opener, "wheel", wheel)

	wheel.slices = {}
	for i, marker in ipairs(ORDER) do
		local angle = math.rad(90 - (i - 1) * 45) -- clockwise from the top
		wheel.slices[i] = Slice(i, marker, math.cos(angle) * RADIUS, math.sin(angle) * RADIUS)
	end
	wheel.slices[0] = Slice(0, 0, 0, 0) -- clear, in the middle
	SecureHandlerWrapScript(opener, "OnClick", wheel, OPENER_CLICK)
end

-- The key binding and size (out of combat only).
function MarkerWheel.Apply()
	if not opener then return end
	if InCombatLockdown() then
		pending = true
		return
	end
	pending = false
	ClearOverrideBindings(opener)
	local db = MarkerWheel.db
	if db.enabled and db.key and db.key ~= "" then
		SetOverrideBindingClick(opener, false, db.key, opener:GetName())
	end
	wheel:SetScale(db.size or 1)
end

function MarkerWheel:OnInitialize()
	-- A part of the Combat page.
	local page = StzxUI:AddSettingsPage("Combat")
	StzxUI:AddHeader(page, "Marker wheel",
		"Hold the key: the 8 raid markers appear in a ring round the mouse. Let go over one to put it on "
		.. "your target (over the X in the middle: take its marker off). Let go anywhere else to do nothing, or "
		.. "just click a marker. Works in fights. While the wheel is on, the key does only this.")
	StzxUI:AddCheckbox(page, self, "enabled", "Marker wheel on", nil, MarkerWheel.Apply)
	StzxUI:AddDropdown(page, self, "key", "Wheel key", "Pick a key you don't use for anything else.",
		KEYS, MarkerWheel.Apply)
	StzxUI:AddSlider(page, self, "size", "Wheel size", nil, 0.6, 1.6, 0.1,
		function(value) return ("%d%%"):format(math.floor(value * 100 + 0.5)) end, MarkerWheel.Apply)
end

function MarkerWheel:OnEnable()
	-- The game's secure-handler helpers (always there in the real client).
	if not (SecureHandlerWrapScript and SecureHandlerSetFrameRef and SetOverrideBindingClick) then return end
	local function Start()
		Build()
		MarkerWheel.Apply()
		local events = CreateFrame("Frame")
		events:RegisterEvent("PLAYER_REGEN_ENABLED")
		events:SetScript("OnEvent", function() if pending then MarkerWheel.Apply() end end)
	end
	if InCombatLockdown() then
		-- Secure frames are made out of combat.
		local waiter = CreateFrame("Frame")
		waiter:RegisterEvent("PLAYER_REGEN_ENABLED")
		waiter:SetScript("OnEvent", function()
			waiter:UnregisterAllEvents()
			Start()
		end)
		return
	end
	Start()
end
