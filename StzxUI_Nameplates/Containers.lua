-- StzxUI Nameplates: aura rows the game fills in ("aura containers")
--
-- In a fight the game won't tell addons a unit's auras. Since patch 12.1
-- (Forever 1.60.1 has it too) Blizzard offers a way round that: an addon
-- builds an "aura container", tells it which unit and which kinds of aura
-- to show, and the game itself puts the icons, timers and stacks in it.
-- StzxUI never reads an aura, so nothing is refused, in or out of combat.
--
-- Each StzxUI plate gets one container: a single row centred above the name,
-- made of up to three groups, left to right:
--   1. crowd control on the unit (sheep, stuns, fears; anyone's)
--   2. your own debuffs
--   3. buffs on an enemy you can purge, dispel or soothe
-- Each group is a filter word list the game understands (see FILTERS).
--
-- The game hands StzxUI blank buttons to dress (InitButton): StzxUI makes
-- the icon, swipe, time-left and stack text, then gives each to the button,
-- which fills them in. Rules from Blizzard's code:
--   * dress a button when it's made; while auras are secret (fights) the
--     game locks StzxUI out of them, so later changes (a new icon size) wait
--     for the fight to end
--   * a group makes its buttons 10 at a time, so a plate's container is made
--     once and kept with the plate (Blizzard reuses its nameplates)
--
-- If the client has no aura containers, the Nameplates module falls back to
-- Blizzard's own debuff row (see ns.DebuffSource in Nameplates.lua).

local _, ns = ...
local StzxUI = _G.StzxUI
local Plain = StzxUI.Plain

local FONT = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
local TEMPLATE = "CustomAuraContainerTemplate"

-- Most icons per group (your own debuffs follow the "Debuffs shown" slider).
local CC_MAX = 2
local PURGE_MAX = 2

---------------------------------------------------------------------------
-- Is it there?
---------------------------------------------------------------------------

-- True when this client can make aura containers. Asked once.
function ns.ContainersAvailable()
	if ns.containersAvailable == nil then
		local ok = C_XMLUtil and C_XMLUtil.GetTemplateInfo and C_XMLUtil.GetTemplateInfo(TEMPLATE)
		ns.containersAvailable = (ok and AuraContainerSortMethod and Enum
			and Enum.CustomAuraButtonDispelTypeTextureStyle) and true or false
	end
	return ns.containersAvailable
end

---------------------------------------------------------------------------
-- What each group shows
---------------------------------------------------------------------------

-- The filter words (Blizzard's AuraUtil.AuraFilters; "!" means "not"):
--   HARMFUL / HELPFUL   debuffs / buffs
--   PLAYER              cast by you (or your pet)
--   CROWD_CONTROL       stuns, sheep, fears and the like
--   RAID_PLAYER_DISPELLABLE  someone in your group can remove it (incl. enrages)
local function Filters(db)
	return {
		cc = "HARMFUL|CROWD_CONTROL",
		-- With the crowd control group on, your own sheep shows there, once.
		mine = db.showCC and "HARMFUL|PLAYER|!CROWD_CONTROL" or "HARMFUL|PLAYER",
		purge = "HELPFUL|RAID_PLAYER_DISPELLABLE",
	}
end
ns.ContainerFilters = Filters

-- Left to right in the row.
local GROUP_ORDER = { "cc", "mine", "purge" }

local function GroupMax(db, key)
	if key == "mine" then return db.maxDebuffs end
	if key == "cc" then return CC_MAX end
	return PURGE_MAX
end

-- Which groups are on for this plate. Purgeable buffs only matter on
-- something you can attack.
local function GroupOn(db, key, canAttack)
	if key == "mine" then return db.debuffs end
	if key == "cc" then return db.showCC end
	return db.showPurgeable and canAttack
end

---------------------------------------------------------------------------
-- Buttons
---------------------------------------------------------------------------

local made = setmetatable({}, { __mode = "k" }) -- every button StzxUI dressed
local pendingSize -- a new icon size waiting for the fight to end

-- Size and text sizes. Only while the game lets StzxUI touch the buttons.
local function SizeButton(button, size)
	button:SetSize(size, size)
	button.stzxTimer:SetFont(FONT, math.max(7, math.floor(size * 0.42)), "OUTLINE")
	button.stzxCount:SetFont(FONT, math.max(7, math.floor(size * 0.38)), "OUTLINE")
end

local function Locked()
	return (C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret()) or InCombatLockdown()
end

-- Called by the game for each new button (blank: no icon, no text).
-- StzxUI's look, as on StzxUI's own icons: square, cropped, a 1-pixel edge
-- coloured by debuff type, time left in the middle, stacks bottom-right.
local function InitButton(button)
	made[button] = true
	-- Never in the way of clicking or targeting through the plate.
	pcall(button.EnableMouse, button, false)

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
	SizeButton(button, ns.db().debuffSize)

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
ns.InitContainerButton = InitButton

-- A new icon size: now if allowed, else when the fight ends.
function ns.ResizeContainerButtons()
	local size = ns.db().debuffSize
	if Locked() then
		pendingSize = size
		return
	end
	pendingSize = nil
	for button in pairs(made) do pcall(SizeButton, button, size) end
end

function ns.ContainerFightEnded()
	if pendingSize then ns.ResizeContainerButtons() end
end

---------------------------------------------------------------------------
-- Containers
---------------------------------------------------------------------------

local function GroupOptions(db, key, layoutIndex)
	return {
		maxFrameCount = GroupMax(db, key),
		initializeFrame = InitButton,
		layout = { elementSpacing = 1, groupSpacing = 4, layoutIndex = layoutIndex },
	}
end

-- One row, growing right from its bottom-left corner; the container sizes
-- itself to the icons, and it's anchored by its bottom centre, so the row
-- stays centred over the plate.
local function Create(p)
	local db = ns.db()
	local container = CreateFrame("AuraContainer", nil, p, TEMPLATE)
	container:SetSize(1, 1)
	container:SetEnabled(false)
	container:SetFlowLayoutAnchorPoint("BOTTOMLEFT")
	container:SetFlowLayoutGrowthDirection(AnchorUtil.FlowDirection.Right, AnchorUtil.FlowDirection.Up)
	local filters = Filters(db)
	for i, key in ipairs(GROUP_ORDER) do
		container:AddAuraGroup(key, filters[key], GroupOptions(db, key, i))
	end
	return container
end

-- Settings into an existing container (filters, counts, which groups).
local function Apply(p)
	local container, db = p.auraRow, ns.db()
	local filters = Filters(db)
	local canAttack = p.unit and Plain(UnitCanAttack("player", p.unit)) and true or false
	for _, key in ipairs(GROUP_ORDER) do
		container:SetAuraGroupFilterString(key, filters[key])
		container:SetAuraGroupMaxFrameCount(key, GroupMax(db, key))
		container:SetAuraGroupEnabled(key, GroupOn(db, key, canAttack) and true or false)
	end
	-- Clear of the name, however big it is. (Moving the container is fine;
	-- guarded anyway so a surprise here can't stop the row working.)
	pcall(function()
		container:ClearAllPoints()
		container:SetPoint("BOTTOM", p.health, "TOP", 0, db.nameSize + 6)
	end)
end

-- Show this plate's unit in its row (made the first time it's needed).
-- Off for name-only plates and when nothing is switched on.
function ns.AttachContainer(p)
	local db = ns.db()
	local wanted = p.unit and not p.nameOnly and (db.debuffs or db.showCC or db.showPurgeable)
	if not wanted then
		ns.DetachContainer(p)
		return
	end
	if not p.auraRow then
		local ok, container = pcall(Create, p)
		if not ok then
			-- Shouldn't happen; if it does, say so once and fall back.
			ns.containersAvailable = false
			StzxUI:Say("nameplate aura rows unavailable (" .. tostring(container) .. "); using Blizzard's debuff icons.")
			if ns.FallBack then ns.FallBack() end
			return
		end
		p.auraRow = container
	end
	Apply(p)
	p.auraRow:SetUnit(p.unit)
	p.auraRow:SetEnabled(true)
	p.auraRow:Show()
end

-- Plate gone (or row switched off): stop listening for its unit.
function ns.DetachContainer(p)
	local container = p.auraRow
	if not container then return end
	container:SetEnabled(false)
	container:Hide()
end
