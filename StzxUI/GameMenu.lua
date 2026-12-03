-- StzxUI in Blizzard's Game Menu (Esc): a "StzxUI" button under Shop that
-- opens StzxUI's options window.
--
-- How the Game Menu works (Blizzard_GameMenu, GameMenuFrameMixin:InitButtons
-- on the forever branch): every time it opens, it throws its buttons away and
-- adds them again with AddButton, numbering them 1, 2, 3 ... (layoutIndex);
-- the menu stacks them in that order. AddSection() leaves a gap above the
-- next button (its topPadding).
--
-- So after Blizzard has built the list, StzxUI adds its own button (it lands
-- at the end), then moves it up under Shop by renumbering: everything below
-- Shop shifts down one. The gap that sat above the button after Shop moves to
-- StzxUI's button, so StzxUI heads the AddOns / Edit Mode group.
--
-- Option: core.gameMenuButton (General page). Takes effect the next time the
-- menu opens, as the list is rebuilt every time.

local StzxUI = _G.StzxUI

-- The button's text: "Stzx" in the accent colour, "UI" in white.
local function Label()
	local A = StzxUI.ACCENT
	return ("|cff%02x%02x%02xStzx|rUI"):format(
		math.floor(A.r * 255 + 0.5), math.floor(A.g * 255 + 0.5), math.floor(A.b * 255 + 0.5))
end

-- The button StzxUI goes under: Shop, or Options when there's no Shop.
local function AnchorButton(menu)
	local options
	for _, button in ipairs(menu.buttons or {}) do
		local text = button.GetText and button:GetText()
		if text == _G.BLIZZARD_STORE then return button end
		if text == _G.GAMEMENU_OPTIONS then options = button end
	end
	return options
end

local function AddStzxButton(menu)
	if not (StzxUI.db and StzxUI.db.core.gameMenuButton) then return end
	local anchor = AnchorButton(menu)
	if not anchor or not anchor.layoutIndex then return end -- the menu changed shape: leave it alone

	local button = menu:AddButton(Label(), function()
		if PlaySound and SOUNDKIT then PlaySound(SOUNDKIT.IG_MAINMENU_OPTION) end
		HideUIPanel(menu)
		StzxUI:OpenOptionsWindow()
	end)
	if not button then return end

	-- Move it up to just under the anchor.
	local slot = anchor.layoutIndex + 1
	local after -- the button that was just under the anchor
	for _, other in ipairs(menu.buttons) do
		if other ~= button and other.layoutIndex and other.layoutIndex >= slot then
			if other.layoutIndex == slot then after = other end
			other.layoutIndex = other.layoutIndex + 1
		end
	end
	button.layoutIndex = slot
	-- Keep the gap where it was: it now sits above StzxUI instead of above AddOns.
	button.topPadding = after and after.topPadding or nil
	if after then after.topPadding = nil end
	menu.stzxButton = button
	if menu.MarkDirty then menu:MarkDirty() end
end

-- Hook the menu once it exists (it's part of the game's own UI, there at login).
local hooked = false
function StzxUI:HookGameMenu()
	if hooked or not GameMenuFrame or not GameMenuFrame.InitButtons then return end
	hooked = true
	hooksecurefunc(GameMenuFrame, "InitButtons", AddStzxButton)
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function() StzxUI:HookGameMenu() end)
