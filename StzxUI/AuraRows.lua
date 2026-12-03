-- StzxUI.AuraRows: buff and debuff rows the game fills in ("aura containers")
--
-- In a fight the game won't tell addons a unit's auras. Since patch 12.1
-- (Forever 1.60.1 has it too) Blizzard offers a way round that: an addon
-- makes an "aura container", says which unit and which kinds of aura to show
-- (filter words such as "HARMFUL|PLAYER"), and the game itself puts the
-- icons, timers and stacks in it, in fights too. StzxUI never reads an aura,
-- so nothing is refused. (Blizzard's code: Blizzard_AuraContainer on the
-- forever branch of wow-ui-source.)
--
-- Used by the nameplates (StzxUI_Nameplates/Containers.lua), the player /
-- target / focus / small frames (StzxUI_UnitFrames/Auras.lua) and the party
-- and raid frames (StzxUI_UnitFrames/Group.lua). This file has the shared
-- pieces:
--
--   AuraRows.Available()          -> can this client make aura containers?
--   AuraRows.Create(parent)       -> a new, empty container (off until enabled)
--   AuraRows.Dress(button, opts)  -> StzxUI's look on a blank button the game
--                                    hands over (call it from initializeFrame)
--   AuraRows.Resize(set, size)    -> new icon size for a set of dressed
--                                    buttons; waits for the fight to end
--   AuraRows.Locked()             -> true while StzxUI may not touch them
--
-- Rules from Blizzard's code:
--   * a group makes its buttons 10 at a time and hands each one, blank, to
--     initializeFrame: StzxUI makes the icon, swipe and texts there and gives
--     them to the button (SetIcon, SetDurationCooldown, ...), which fills
--     them in from then on
--   * while auras are secret (fights) the game locks addons out of those
--     buttons: later changes (a new size) wait for the fight to end
--   * the buttons bring their own tooltip on hover, and can cancel your own
--     buff on a click (SetCancelAuraButtons), done safely by the game
--   * a container listens for its unit's aura changes, but when "target" or
--     "focus" becomes someone else it must be told: UpdateAllAuras()

local StzxUI = _G.StzxUI
local AuraRows = {}
StzxUI.AuraRows = AuraRows

local FONT = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
local TEMPLATE = "CustomAuraContainerTemplate"

-- True when this client can make aura containers. Asked once.
local available
function AuraRows.Available()
	if available == nil then
		local ok = C_XMLUtil and C_XMLUtil.GetTemplateInfo and C_XMLUtil.GetTemplateInfo(TEMPLATE)
		available = (ok and AuraContainerSortMethod and Enum and Enum.CustomAuraButtonDispelTypeTextureStyle
			and AnchorUtil and AnchorUtil.FlowDirection) and true or false
	end
	return available
end

-- Something went wrong making one: stop trying (callers fall back to the old icons).
function AuraRows.Disable() available = false end

function AuraRows.Locked()
	return (C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret()) or InCombatLockdown()
end

function AuraRows.Create(parent)
	local container = CreateFrame("AuraContainer", nil, parent, TEMPLATE)
	container:SetSize(1, 1)
	container:SetEnabled(false)
	return container
end

---------------------------------------------------------------------------
-- Dressing the game's blank buttons
---------------------------------------------------------------------------

local function SizeButton(button, size)
	button:SetSize(size, size)
	button.stzxTimer:SetFont(FONT, math.max(7, math.floor(size * 0.42)), "OUTLINE")
	button.stzxCount:SetFont(FONT, math.max(7, math.floor(size * 0.38)), "OUTLINE")
end

-- StzxUI's look, as on StzxUI's other icons: square, cropped, a 1-pixel edge
-- coloured by debuff type, time left in the middle, stacks bottom-right.
-- opts:
--   size           icon size in pixels
--   set            a table to note the button in (for Resize later)
--   mouse          true: hover shows the aura's tooltip (Blizzard's own)
--   passClicks     true: clicks go through to the frame underneath (raid
--                  cells: click-casting and targeting still work)
--   cancel         e.g. "RightButtonUp": that click cancels the buff (only
--                  works on your own buffs; the game does it)
--   tooltipAnchor  e.g. "ANCHOR_BOTTOMRIGHT"
function AuraRows.Dress(button, opts)
	opts = opts or {}
	if opts.set then opts.set[button] = true end
	pcall(button.EnableMouse, button, opts.mouse and true or false)
	if opts.mouse then
		if opts.passClicks and button.SetPropagateMouseClicks then pcall(button.SetPropagateMouseClicks, button, true) end
		if opts.tooltipAnchor and button.SetTooltipAnchorPoint then
			pcall(button.SetTooltipAnchorPoint, button, opts.tooltipAnchor)
		end
		if opts.cancel and button.SetCancelAuraButtons then pcall(button.SetCancelAuraButtons, button, opts.cancel) end
	end

	-- A black edge, and over it the same edge coloured by the game by
	-- debuff type (Magic blue, Curse purple, Poison green, Disease brown,
	-- no type red). PreserveAsset keeps StzxUI's plain square texture.
	local base = button:CreateTexture(nil, "BACKGROUND", nil, -8)
	base:SetAllPoints()
	base:SetColorTexture(0, 0, 0, 1)
	local edge = button:CreateTexture(nil, "BACKGROUND", nil, -7)
	edge:SetAllPoints()
	edge:SetColorTexture(1, 1, 1, 1)

	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetPoint("TOPLEFT", 1, -1)
	icon:SetPoint("BOTTOMRIGHT", -1, 1)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

	local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
	cooldown:SetPoint("TOPLEFT", 1, -1)
	cooldown:SetPoint("BOTTOMRIGHT", -1, 1)
	cooldown:SetReverse(true)
	cooldown:SetDrawEdge(false)
	cooldown:SetDrawBling(false)
	cooldown:SetHideCountdownNumbers(true) -- StzxUI's own time text instead
	cooldown:SetSwipeColor(0, 0, 0, 0.6)
	cooldown:EnableMouse(false)

	-- Numbers sit above the swipe.
	local text = CreateFrame("Frame", nil, button)
	text:SetAllPoints()
	text:SetFrameLevel(cooldown:GetFrameLevel() + 2)
	text:EnableMouse(false)
	local timer = text:CreateFontString(nil, "OVERLAY")
	timer:SetPoint("CENTER", 0, 1)
	local count = text:CreateFontString(nil, "OVERLAY")
	count:SetPoint("BOTTOMRIGHT", -1, 2)
	count:SetJustifyH("RIGHT")
	button.stzxTimer, button.stzxCount = timer, count
	SizeButton(button, opts.size or 20)

	-- Hand each piece to the game, which fills it in from now on.
	button:SetIcon(icon)
	button:SetDurationCooldown(cooldown)
	button:SetDurationText(timer)
	button:SetApplicationCount(count)
	local ok = pcall(button.AddDispelTypeTexture, button, edge, {
		style = Enum.CustomAuraButtonDispelTypeTextureStyle.PreserveAsset,
		showWhenHarmful = true,
		showWhenHelpful = true,
		showWithoutDispelType = true,
	})
	if not ok then edge:Hide() end -- plain black edge then
end

---------------------------------------------------------------------------
-- New sizes, when allowed
---------------------------------------------------------------------------

local pending = setmetatable({}, { __mode = "k" }) -- set -> size waiting for the fight to end

-- A new icon size for every button in `set`: now if allowed, else when the fight ends.
function AuraRows.Resize(set, size)
	if not set then return end
	if AuraRows.Locked() then
		pending[set] = size
		return
	end
	pending[set] = nil
	for button in pairs(set) do pcall(SizeButton, button, size) end
end

function AuraRows.FlushPending()
	if AuraRows.Locked() then return end
	for set, size in pairs(pending) do AuraRows.Resize(set, size) end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function() AuraRows.FlushPending() end)
