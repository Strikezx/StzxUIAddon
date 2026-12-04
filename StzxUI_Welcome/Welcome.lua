-- StzxUI Welcome: the branded splash screen
--
-- The StzxUI welcome art (the hex lockup, the two command cards) in a small
-- window over the screen: at login if you like, any time with /stzx splash.
-- A click anywhere, a right-click, or Esc closes it — it's only ever a
-- greeting, never a wall.
--
-- The art itself lives in the core's Media folder (StzxUI/Media/) so other
-- parts of StzxUI can use the same files (the options window, a minimap
-- button). Sizes are powers of two, as the game likes.

local ADDON_NAME = ...
local StzxUI = _G.StzxUI

local Welcome = StzxUI:NewModule("Welcome", ADDON_NAME, {
	showOnLogin = true,
	size = 50,   -- % of the biggest splash-window box the screen allows
	dim = 0.6,   -- how dark the screen behind it goes (0 = not at all)
}, {
	title = "Welcome",
	description = "The StzxUI splash screen at login, and /stzx splash any time.",
})

-- PNG files need their ".png" written out (the game finds .tga and .blp
-- without it, but not .png).
local ART = "Interface\\AddOns\\StzxUI\\Media\\welcome-2048.png"

local splash

-- The art file is 2048x1024 (power of two, as the game likes) but the splash
-- only shows a WINDOW of it: Scott's grid trim — the 120 px HUD grid pulled in
-- 4 cells left and right and 1 down from the top: x 480..1568, y 120..1024,
-- a 1088x904 window. Same on-screen scale as before, so the hex and the cards
-- stay the size they were; the dead margin is what went. The art's chrome
-- (stripes, corner ticks, hex) is laid out around exactly that rect in the
-- brand kit, so the crop lands on the frame.
local WIN = { l = 480 / 2048, r = 1568 / 2048, t = 120 / 1024, b = 1 }

-- The "Size" setting's share of the biggest 2:1 box the screen allows is the
-- size the WHOLE sheet would draw at (same as it always was); the window is
-- 1088/2048 of that wide. The two cards ride the empty band at the window's
-- bottom; Layout resizes them with the art, and the art leaves room for them.
local function Layout()
	if not splash then return end
	local sheet = math.min(UIParent:GetWidth(), UIParent:GetHeight() * 2)
	sheet = sheet * (Welcome.db.size or 50) / 100
	local w = sheet * (WIN.r - WIN.l)  -- sheet * 1088/2048
	local h = w * 904 / 1088
	splash.art:SetSize(w, h)
	splash.dim:SetColorTexture(0, 0, 0, Welcome.db.dim or 0.6)
	-- Cards: two across the window's bottom band, sized with the sheet (so
	-- they kept the size they were before the trim).
	local cardW = math.max(130, math.floor(sheet * 0.15 + 0.5))
	local cardH = math.max(40, math.floor(sheet * 0.045 + 0.5))
	local gap = math.max(16, math.floor(sheet * 0.03 + 0.5))
	splash.cards:SetSize(cardW * 2 + gap, cardH)
	splash.cards:ClearAllPoints()
	splash.cards:SetPoint("BOTTOM", splash.art, "BOTTOM", 0, math.floor(h * 0.08 + 0.5))
	for _, card in ipairs(splash.cardList) do
		card:SetSize(cardW, cardH)
		card.spacer:SetWidth(gap)
	end
end

local function Build()
	local f = CreateFrame("Button", "StzxUIWelcome", UIParent)
	f:SetFrameStrata("HIGH")
	f:SetAllPoints()
	f:EnableMouse(true)
	f:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	f:SetScript("OnClick", function() f:Hide() end)

	f.dim = f:CreateTexture(nil, "BACKGROUND")
	f.dim:SetAllPoints()

	f.art = f:CreateTexture(nil, "ARTWORK")
	f.art:SetTexture(ART)
	f.art:SetTexCoord(WIN.l, WIN.r, WIN.t, WIN.b) -- show the grid window, not the whole sheet
	f.art:SetPoint("CENTER", f, "CENTER")

	-- The two cards along the bottom: real buttons over the empty band
	-- the art leaves for them. Same look as the art's lettering (tracked
	-- caps, command in the accent), HUD chamfer-style: a dark plate with an
	-- accent line along its top edge. They sit above the root button, so a
	-- click on a card runs it and does NOT close the splash the way a click
	-- anywhere else does. (/stzx skins stays off the splash: settings and
	-- move mode are the two people actually reach for.)
	local A = StzxUI.ACCENT
	f.cards = CreateFrame("Frame", nil, f)
	f.cards:SetSize(1, 1)
	f.cardList = {}
	local function Card(prev, command, subtitle, help, onClick)
		local b = CreateFrame("Button", nil, f.cards)
		b.command = command
		local bg = b:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints()
		bg:SetColorTexture(0.05, 0.06, 0.08, 0.92)
		local edge = b:CreateTexture(nil, "BORDER")
		edge:SetPoint("TOPLEFT", b, "TOPLEFT")
		edge:SetPoint("TOPRIGHT", b, "TOPRIGHT")
		edge:SetHeight(2)
		edge:SetColorTexture(A.r, A.g, A.b, 1)
		local hover = b:CreateTexture(nil, "HIGHLIGHT")
		hover:SetAllPoints()
		hover:SetColorTexture(A.r, A.g, A.b, 0.14)
		b.top = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		b.top:SetPoint("CENTER", b, "CENTER", 0, 6)
		b.top:SetText(command)
		b.top:SetTextColor(A.r, A.g, A.b)
		b.bottom = b:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		b.bottom:SetPoint("CENTER", b, "CENTER", 0, -9)
		b.bottom:SetText(subtitle)
		b:SetScript("OnClick", onClick)
		b:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
			GameTooltip:AddLine(help, 0.85, 0.85, 0.85, true)
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", function() GameTooltip:Hide() end)
		if prev then
			b:SetPoint("LEFT", prev.spacer, "RIGHT", 0, 0)
		else
			b:SetPoint("LEFT", f.cards, "LEFT")
		end
		-- Spacer keeps the gap out of the card itself (so hover looks
		-- right); Layout sets its width with everything else.
		local spacer = CreateFrame("Frame", nil, f.cards)
		spacer:SetPoint("LEFT", b, "RIGHT")
		spacer:SetWidth(16)
		spacer:SetHeight(1)
		b.spacer = spacer
		table.insert(f.cardList, b)
		return b
	end
	local function RunThenClose(action)
		return function()
			f:Hide()
			action()
		end
	end
	local first = Card(nil, "/stzx", "SETTINGS", "Open StzxUI's options.",
		RunThenClose(function() StzxUI:OpenSettings() end))
	Card(first, "/stzx move", "LAYOUT", "Unlock StzxUI frames so you can drag them.",
		RunThenClose(function() StzxUI:ToggleMoveMode() end))

	f.hint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.hint:SetPoint("TOP", f.art, "BOTTOM", 0, -10)
	f.hint:SetText("click anywhere, or press Esc, to close")

	f:SetScript("OnShow", Layout)
	f:Hide()

	-- Esc closes us, like a dialog. (The game looks the frame up by name.)
	table.insert(UISpecialFrames, "StzxUIWelcome")
	return f
end

local function Show()
	if not splash then splash = Build() end
	splash:Show()
end

function Welcome:OnInitialize()
	-- A headed part of the General page (pages are shared by title).
	local page = StzxUI:AddSettingsPage("General")
	StzxUI:AddHeader(page, "Welcome screen", "StzxUI's splash: the hex mark and the slash-command cards.")
	StzxUI:AddCheckbox(page, self, "showOnLogin", "Show when you log in",
		"It opens a beat after the loading screen; a click or Esc closes it.")
	StzxUI:AddSlider(page, self, "size", "Size",
		"How big the welcome art is, as a share of the most the screen can fit.", 25, 100, 5,
		function(value) return ("%d%%"):format(value) end, Layout)
	StzxUI:AddSlider(page, self, "dim", "Screen dimming",
		"How dark the screen behind the welcome art goes. 0% leaves it as it is.", 0, 0.9, 0.1,
		function(value) return ("%d%%"):format(value * 100 + 0.5) end, Layout)
	StzxUI:AddButton(page, "See it again", "Show splash", Show,
		"Opens the welcome screen right now. /stzx splash does the same.")
end

-- At login only, not after a /reload (StzxUI asks for reloads when you
-- switch accent, profile or sections, and the splash every time would wear thin).
function Welcome.OnEnteringWorld(isInitialLogin)
	if not (isInitialLogin and Welcome.db.showOnLogin) then return end
	-- Give the UI a moment to settle before covering it.
	C_Timer.After(1, Show)
end

function Welcome:OnEnable()
	local events = CreateFrame("Frame")
	events:RegisterEvent("PLAYER_ENTERING_WORLD")
	events:SetScript("OnEvent", function(frame, _, isInitialLogin)
		frame:UnregisterEvent("PLAYER_ENTERING_WORLD") -- only the first one after loading counts
		Welcome.OnEnteringWorld(isInitialLogin)
	end)
end

---------------------------------------------------------------------------
-- /stzx splash
---------------------------------------------------------------------------

StzxUI.slashCommands.splash = {
	help = "show the StzxUI welcome screen",
	run = function()
		if not StzxUI:IsModuleOn("Welcome") then
			StzxUI:Say("the Welcome section is switched off (StzxUI > Look > Welcome).")
			return
		end
		Show()
	end,
}
