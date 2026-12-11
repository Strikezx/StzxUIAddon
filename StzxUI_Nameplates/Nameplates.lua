-- StzxUI Nameplates: the module
--
-- Every nameplate the game lets addons touch gets a StzxUI plate (see
-- Plate.lua). Blizzard's own plate stays where it is but invisible, so
-- clicking and tab-targeting work exactly as before.
--
-- Some plates are "forbidden" to addons (friendly players inside dungeons
-- and raids): those keep Blizzard's look. Your own personal resource bar is
-- left alone too.
--
-- Auras: in a fight the game won't tell addons a unit's auras. By default
-- each plate gets an aura row the game fills in itself (Containers.lua):
-- crowd control, your debuffs and purgeable buffs, in StzxUI's look, in
-- fights too. On a client without those, Blizzard's own debuff row shows
-- instead (Blizzard's code may read auras), restyled square with a thin
-- border. StzxUI's own icons are still an option; out of combat only.
--
-- Rares and rare elites get a gently pulsing glow round their plate (works
-- in fights: the game doesn't hide whether a mob is rare), so you can find
-- one once the fight's done.
--
-- Settings: StzxUI > Nameplates. /stzx test shows three pretend plates.

local ADDON_NAME, ns = ...
local StzxUI = _G.StzxUI
local Plain = StzxUI.Plain

local Nameplates = StzxUI:NewModule("Nameplates", ADDON_NAME, {
	width = 130,
	height = 10,
	healthText = "PERCENT", -- "PERCENT", "NUMBER", "NONE"
	classColours = true,    -- enemy players in their class colour
	showLevel = true,
	nameSize = 14,          -- the name above the bar (the level follows it)
	castBar = true,
	castHeight = 10,
	debuffs = true,         -- your debuffs on enemies
	showCC = true,          -- crowd control on a unit (anyone's), in the aura row
	showPurgeable = true,   -- buffs on enemies you can purge, dispel or soothe, in the aura row
	-- CONTAINER: the game fills StzxUI's aura row (works in fights)
	-- BLIZZARD:  Blizzard's own debuff row, restyled (works in fights)
	-- STZXUI:    StzxUI's own icons (out of fights only)
	debuffSource = "CONTAINER",
	objects = "HIDE",       -- plates on objects (logs, chairs, quest items): HIDE or NAME (name only)
	friendlyNameOnly = true, -- friendly players and NPCs: just their name
	maxDebuffs = 5,
	debuffSize = 20,
	targetOutline = true,
	comboPoints = true,     -- your combo points under your target's plate (rogue, druid in cat form)
	fadeOthers = 70,        -- other plates' opacity (%) while you have a target; 100 = no fading
	aggro = true,           -- red edge when the mob is attacking you
	rareGlow = true,        -- a pulsing glow round rares' plates (works in fights)
	rareGlowColour = "GOLD", -- GOLD, GREEN, SILVER or ACCENT
}, {
	title = "Nameplates",
	description = "Plates with a target outline, interruptible casts, your debuffs, crowd control and purgeable buffs.",
})

function ns.db() return Nameplates.db end

local plates = {}   -- unit token -> StzxUI plate
local platesOf = setmetatable({}, { __mode = "k" }) -- Blizzard nameplate -> StzxUI plate
local parked = setmetatable({}, { __mode = "k" })   -- Blizzard UnitFrame -> its hidden children
local alphaHooked = setmetatable({}, { __mode = "k" }) -- Blizzard UnitFrames we watch
local hidden = CreateFrame("Frame")
hidden:Hide()

---------------------------------------------------------------------------
-- Blizzard's plate: invisible, but left in place
---------------------------------------------------------------------------

-- Where aura icons come from right now: the setting, except that the aura
-- row falls back to Blizzard's row on a client that can't make one.
function ns.DebuffSource()
	local source = Nameplates.db.debuffSource
	if source == "CONTAINER" and not ns.ContainersAvailable() then return "BLIZZARD" end
	return source
end

-- Blizzard's debuff row: visible on its own (ignoring the invisible plate)
-- when it's the debuff source, invisible with the rest otherwise.
local function ApplyDebuffSource(uf)
	local auras = uf.AurasFrame
	if not (auras and auras.SetIgnoreParentAlpha) then return end
	local db = Nameplates.db
	auras:SetIgnoreParentAlpha(parked[uf] ~= nil and db.debuffs and ns.DebuffSource() == "BLIZZARD")
end
ns.UsesBlizzardDebuffs = function()
	return ns.DebuffSource() == "BLIZZARD"
end

-- Children kept: the widget container (quest/objective widgets), the
-- soft-target icon and the debuff row. Protected or forbidden pieces are
-- only made invisible.
local function HideBlizzard(nameplate)
	local uf = nameplate.UnitFrame
	if not uf then return end
	uf:SetAlpha(0)
	-- Blizzard's shared unit-frame code sets the frame fully visible again
	-- now and then (e.g. its range and status update, around combat), which
	-- brought back its big name above ours. Put it straight back to invisible.
	if not alphaHooked[uf] then
		alphaHooked[uf] = true
		hooksecurefunc(uf, "SetAlpha", function(self, alpha)
			if parked[self] and alpha ~= 0 then self:SetAlpha(0) end
		end)
	end
	if parked[uf] then return end
	local list = {}
	for i = uf:GetNumChildren(), 1, -1 do
		local child = select(i, uf:GetChildren())
		if child and child ~= uf.WidgetContainer and child ~= uf.SoftTargetFrame and child ~= uf.AurasFrame
			and not (child.IsForbidden and child:IsForbidden()) and not (child.IsProtected and child:IsProtected()) then
			child:SetParent(hidden)
			list[#list + 1] = child
		end
	end
	parked[uf] = list
	ApplyDebuffSource(uf)
end

local function ShowBlizzard(nameplate)
	local uf = nameplate.UnitFrame
	if not uf then return end
	for _, child in ipairs(parked[uf] or {}) do child:SetParent(uf) end
	parked[uf] = nil
	uf:SetAlpha(1)
	ApplyDebuffSource(uf)
end

---------------------------------------------------------------------------
-- Blizzard's debuff icons in StzxUI's look
---------------------------------------------------------------------------
-- Runs right after Blizzard fills in an icon (only looks are changed: no
-- anchors of Blizzard's frames, nothing it reads back).
local styledAura = setmetatable({}, { __mode = "k" })

local function StyleAuraItem(item)
	if not ns.UsesBlizzardDebuffs() then return end
	local size = item:GetHeight()
	local icon = item.Icon
	if not styledAura[item] then
		styledAura[item] = true
		if icon then
			for i = (icon.GetNumMaskTextures and icon:GetNumMaskTextures() or 0), 1, -1 do
				icon:RemoveMaskTexture(icon:GetMaskTexture(i))
			end
			icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
			icon:ClearAllPoints()
			icon:SetPoint("TOPLEFT", 1, -1)
			icon:SetPoint("BOTTOMRIGHT", -1, 1)
		end
		-- Blizzard's rounded overlay ring off; a 1-pixel black edge instead.
		for _, region in ipairs({ item:GetRegions() }) do
			if region ~= icon and region.GetAtlas and region:GetAtlas() == "UI-HUD-CoolDownManager-IconOverlay" then
				region:SetAlpha(0)
			end
		end
		local border = item:CreateTexture(nil, "BACKGROUND", nil, -8)
		border:SetAllPoints()
		border:SetColorTexture(0, 0, 0, 1)
		if item.Cooldown and item.Cooldown.SetSwipeColor then item.Cooldown:SetSwipeColor(0, 0, 0, 0.6) end
	end
	-- Numbers sized to the icon, like StzxUI's own.
	local count = item.CountFrame and item.CountFrame.Count
	if count then count:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", math.max(8, size * 0.42), "OUTLINE") end
	local timer = item.Cooldown and item.Cooldown.GetCountdownFontString and item.Cooldown:GetCountdownFontString()
	if timer then timer:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", math.max(8, size * 0.45), "OUTLINE") end
end
ns.StyleAuraItem = StyleAuraItem

local auraHooked = false
local function HookBlizzardAuras()
	if auraHooked or not NamePlateAuraItemMixin then return end
	auraHooked = true
	-- Icons made from now on use the hooked SetAura (Blizzard copies the
	-- mixin into each icon when it makes it).
	hooksecurefunc(NamePlateAuraItemMixin, "SetAura", StyleAuraItem)
end

---------------------------------------------------------------------------
-- Plates coming and going
---------------------------------------------------------------------------

local function Added(unit)
	local nameplate = C_NamePlate.GetNamePlateForUnit(unit) -- nil for forbidden plates
	if not nameplate then return end
	-- Your own personal resource bar keeps Blizzard's look.
	if Plain(UnitIsUnit(unit, "player")) then
		ShowBlizzard(nameplate)
		if platesOf[nameplate] then platesOf[nameplate]:Hide() end
		return
	end
	HideBlizzard(nameplate)
	local p = platesOf[nameplate]
	if not p then
		p = ns.CreatePlate(nameplate)
		p:SetPoint("CENTER", nameplate, "CENTER")
		platesOf[nameplate] = p
	end
	ns.LayoutPlate(p, Nameplates.db)
	p.unit = unit
	plates[unit] = p
	-- Objects (a fallen log, a chair, a quest item to pick up) get plates too.
	-- Blizzard shows them a name at most (no health bar).
	p.isObject = (Plain(UnitIsGameObject(unit)) or Plain(UnitNameplateShowsWidgetsOnly(unit))) and true or false
	ns.ApplyPlateMode(p)
	ns.UpdatePlate(p)
end

-- Full plate, name only, or nothing:
--   objects:                   the "Objects" setting (no plate / name only)
--   friendly players and NPCs: name only when "Friendly: just their name" is on
function ns.ApplyPlateMode(p)
	local db = Nameplates.db
	local friendly = not p.isObject and Plain(UnitIsFriend("player", p.unit)) and true or false
	local nameOnly = p.isObject or (friendly and db.friendlyNameOnly)
	ns.SetNameOnly(p, nameOnly and true or false)
	p:SetShown(not (p.isObject and db.objects == "HIDE"))
	ns.UpdateAuraRow(p)
end

-- The game-filled aura row: on for real plates when it's the source.
function ns.UpdateAuraRow(p)
	if p.unit and ns.DebuffSource() == "CONTAINER" then
		ns.AttachContainer(p)
	else
		ns.DetachContainer(p)
	end
end

local function Removed(unit)
	local p = plates[unit]
	if not p then return end
	plates[unit] = nil
	ns.DetachContainer(p)
	p.unit = nil
	p.cast.casting = false
	p.cast:Hide()
	p:Hide()
end

function Nameplates:RefreshAll()
	if ns.DebuffSource() == "CONTAINER" then ns.ResizeContainerButtons() end
	for nameplate in pairs(platesOf) do
		if nameplate.UnitFrame then ApplyDebuffSource(nameplate.UnitFrame) end
	end
	for _, p in pairs(plates) do
		ns.LayoutPlate(p, self.db)
		ns.ApplyPlateMode(p)
		ns.UpdatePlate(p)
	end
	if ns.testHolder and ns.testHolder:IsShown() then ns.ShowTest(true) end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local UNIT_EVENTS = {
	UNIT_HEALTH = ns.UpdateHealth,
	UNIT_MAXHEALTH = ns.UpdateHealth,
	UNIT_FACTION = function(p) -- e.g. a player flagged for PvP: friendly <-> hostile
		ns.ApplyPlateMode(p)
		ns.UpdateName(p)
		ns.UpdateHealth(p)
	end,
	UNIT_NAME_UPDATE = ns.UpdateName,
	UNIT_LEVEL = ns.UpdateName,
	UNIT_AURA = ns.UpdateDebuffs,
	UNIT_THREAT_LIST_UPDATE = ns.UpdateThreat,
	UNIT_THREAT_SITUATION_UPDATE = ns.UpdateThreat,
	UNIT_SPELLCAST_START = ns.UpdateCast,
	UNIT_SPELLCAST_STOP = ns.UpdateCast,
	UNIT_SPELLCAST_FAILED = ns.UpdateCast,
	UNIT_SPELLCAST_DELAYED = ns.UpdateCast,
	UNIT_SPELLCAST_CHANNEL_START = ns.UpdateCast,
	UNIT_SPELLCAST_CHANNEL_UPDATE = ns.UpdateCast,
	UNIT_SPELLCAST_CHANNEL_STOP = ns.UpdateCast,
	UNIT_SPELLCAST_INTERRUPTIBLE = ns.UpdateCast,
	UNIT_SPELLCAST_NOT_INTERRUPTIBLE = ns.UpdateCast,
	UNIT_SPELLCAST_INTERRUPTED = ns.CastInterrupted,
}
local ALL_EVENTS = {
	PLAYER_TARGET_CHANGED = ns.UpdateTarget,
	RAID_TARGET_UPDATE = ns.UpdateMarker,
	PLAYER_REGEN_ENABLED = ns.UpdateThreat,
	PLAYER_REGEN_DISABLED = ns.UpdateThreat,
}

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, unit)
	if event == "NAME_PLATE_UNIT_ADDED" then
		Added(unit)
	elseif event == "NAME_PLATE_UNIT_REMOVED" then
		Removed(unit)
	elseif UNIT_EVENTS[event] then
		local p = unit and plates[unit]
		if p then UNIT_EVENTS[event](p) end
	elseif ALL_EVENTS[event] then
		for _, p in pairs(plates) do ALL_EVENTS[event](p) end
		-- A new icon size picked mid-fight reaches the aura rows now.
		if event == "PLAYER_REGEN_ENABLED" then ns.ContainerFightEnded() end
	end
end)

-- The aura row failed to build (Containers.lua): redraw with Blizzard's row.
function ns.FallBack() Nameplates:RefreshAll() end

---------------------------------------------------------------------------
-- /stzx auras: what the game tells StzxUI about your debuffs (to track down
-- debuffs missing from plates or frames). Try it in a fight.
---------------------------------------------------------------------------
-- One line per unit: how many of your debuffs (and all debuffs) the game
-- reports, or that it refused.
local function Report(label, unit, extra)
	local mine, err = StzxUI.Auras.Try(unit, "HARMFUL|PLAYER")
	if not mine then
		StzxUI:Say(("%s: refused (%s)"):format(label, err))
		return
	end
	local all = StzxUI.Auras.Try(unit, "HARMFUL") or 0
	StzxUI:Say(("%s: %d of your debuffs, %d in all%s"):format(label, mine, all, extra or ""))
end

local function IconsShown(p)
	local count = 0
	for _, icon in ipairs(p.debuffs) do
		if icon:IsShown() then count = count + 1 end
	end
	return count
end

StzxUI.slashCommands.auras = {
	help = "check which units' auras the game lets StzxUI read (try it in a fight)",
	run = function()
		local secret = C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret()
		StzxUI:Say(("in combat: %s, aura details hidden: %s"):format(
			InCombatLockdown() and "yes" or "no", secret and "yes" or "no"))
		StzxUI:Say(("aura rows the game fills in: %s; nameplate icons from: %s"):format(
			ns.ContainersAvailable() and "available" or "not on this client",
			({ CONTAINER = "StzxUI's aura row", BLIZZARD = "Blizzard's debuff row", STZXUI = "StzxUI's own icons" })[ns.DebuffSource()]
				or tostring(ns.DebuffSource())))
		Report("you", "player")
		if UnitExists("target") then Report("target", "target") end
		if UnitExists("party1") then Report("party1", "party1") end
		if UnitExists("pet") then Report("pet", "pet") end
		local any = false
		for unit, p in pairs(plates) do
			any = true
			Report(unit, unit, (", %d icons shown"):format(IconsShown(p)))
		end
		if not any then StzxUI:Say("no StzxUI nameplates on screen.") end
	end,
}

---------------------------------------------------------------------------
-- Test plates: three pretend enemies in the middle of the screen
---------------------------------------------------------------------------

local TESTS = {
	{ name = "Defias Pillager", level = 18, health = 0.72, colour = "hostile", target = true,
		debuffs = { "Interface\\Icons\\Spell_Shadow_ShadowWordPain", "Interface\\Icons\\Spell_Shadow_AbominationExplosion" } },
	{ name = "Defias Conjurer", level = 19, health = 0.45, colour = "hostile", cast = "Fireball",
		castIcon = "Interface\\Icons\\Spell_Fire_FlameBolt", aggro = true },
	{ name = "Mr. Smite", level = 20, elite = true, health = 0.9, colour = "hostile", cast = "Smite Slam",
		castIcon = "Interface\\Icons\\Ability_Warrior_Cleave", locked = true, rare = true },
}

local function PaintTest(p, t, db)
	local C = ns.COLOURS
	p.health:SetMinMaxValues(0, 1)
	p.health:SetValue(t.health)
	p.health:SetColor(C[t.colour])
	p.healthText:SetText(db.healthText == "PERCENT" and (math.floor(t.health * 100) .. "%")
		or db.healthText == "NUMBER" and tostring(math.floor(t.health * 2800)) or "")
	p.name:SetText(t.name)
	p.level:SetText(t.level .. (t.elite and "+" or ""))
	p.level:SetTextColor(1, 0.82, 0)
	p.marker:Hide()
	p.target:SetAlpha(1)
	p.target:SetShown(db.targetOutline and t.target or false)
	p:SetAlpha(t.target and 1 or db.fadeOthers / 100)
	p.aggro:SetAlpha(1)
	p.aggro:SetShown(db.aggro and t.aggro or false)
	if db.rareGlow and t.rare then
		ns.ColourGlow(p.rareGlow, db.rareGlowColour == "ACCENT" and StzxUI.ACCENT or ns.GLOW_COLOURS[db.rareGlowColour]
			or ns.GLOW_COLOURS.GOLD)
	end
	p.rareGlow:SetShown(db.rareGlow and t.rare or false)
	-- Pretend combo points (3 of 5) on the target, whatever your class.
	p.combo:SetAlpha(1)
	p.combo:SetShown(db.comboPoints and t.target or false)
	for _, pip in ipairs(p.combo.pips) do pip:SetValue(3) end
	local shown = 0
	if db.debuffs and t.debuffs then
		for _, icon in ipairs(t.debuffs) do
			if shown >= db.maxDebuffs then break end
			shown = shown + 1
			StzxUI.Auras.Set(p.debuffs[shown], "player",
				{ auraInstanceID = 0, icon = icon, duration = 0, expirationTime = 0, applications = 0, dispelName = "Magic" }, true)
		end
	end
	ns.PlaceDebuffs(p, shown)
	if db.castBar and t.cast then
		local c = t.locked and C.locked or C.cast
		p.cast.casting = false
		p.cast:SetMinMaxValues(0, 1)
		p.cast:SetValue(0.6)
		p.cast:GetStatusBarTexture():SetVertexColor(c.r, c.g, c.b)
		p.castText:SetText(t.cast)
		p.castIcon:SetTexture(t.castIcon)
		p.shield:SetAlpha(t.locked and 1 or 0)
		p.cast:Show()
	else
		p.cast:Hide()
	end
end

function ns.ShowTest(on)
	if on and not ns.testHolder then
		local holder = CreateFrame("Frame", "StzxUINameplateTest", UIParent)
		holder:SetSize(1, 1)
		holder:SetPoint("CENTER", 0, 140)
		holder.plates = {}
		ns.testHolder = holder
	end
	local holder = ns.testHolder
	if not holder then return end
	holder:SetShown(on)
	if not on then return end
	local db = Nameplates.db
	for i, t in ipairs(TESTS) do
		local p = holder.plates[i] or ns.CreatePlate(holder)
		holder.plates[i] = p
		ns.LayoutPlate(p, db)
		p:ClearAllPoints()
		p:SetPoint("CENTER", holder, "CENTER", (i - 2) * (db.width + 40), 0)
		PaintTest(p, t, db)
		p:Show()
	end
end

---------------------------------------------------------------------------
-- Settings, start-up
---------------------------------------------------------------------------

function Nameplates:OnInitialize()
	local page = StzxUI:AddSettingsPage("Nameplates", "StzxUI plates with interruptible casts, combo points, auras and rare glow.")
	local function Refresh() self:RefreshAll() end
	StzxUI:AddHeader(page, "Plates",
		"StzxUI draws on top of Blizzard's plates; clicking works as usual. Friendly players in dungeons "
		.. "keep Blizzard's plates (addons can't change those).", "Plates")
	StzxUI:AddSlider(page, self, "width", "Width", nil, 80, 220, 2, nil, Refresh)
	StzxUI:AddSlider(page, self, "height", "Height", nil, 6, 24, 1, nil, Refresh)
	StzxUI:AddDropdown(page, self, "healthText", "Health text", nil,
		{ { "PERCENT", "Percent" }, { "NUMBER", "Number" }, { "NONE", "None" } }, Refresh)
	StzxUI:AddSlider(page, self, "nameSize", "Name size", "Level text scales with it.", 8, 24, 1, nil, Refresh)
	StzxUI:AddCheckbox(page, self, "showLevel", "Level", "Coloured by difficulty; + means elite.", Refresh)
	StzxUI:AddCheckbox(page, self, "classColours", "Class colours", "Enemy players in their class colour.", Refresh)
	StzxUI:AddCheckbox(page, self, "friendlyNameOnly", "Friendly: name only",
		"No health bar on friendly plates; players' names in class colour.", Refresh)
	StzxUI:AddDropdown(page, self, "objects", "Objects",
		"Logs, chairs, quest items and other non-creatures that get plates.",
		{ { "HIDE", "No plate" }, { "NAME", "Name only" } }, Refresh)
	StzxUI:AddButton(page, "Preview", "Test plates", function() StzxUI:ToggleTestMode() end,
		"Three fake plates mid-screen with these settings. Also /stzx test.")

	StzxUI:AddHeader(page, "Target and combat", nil, "Combat")
	StzxUI:AddCheckbox(page, self, "targetOutline", "Target outline", "An accent edge round your target's plate.", Refresh)
	StzxUI:AddSlider(page, self, "fadeOthers", "Non-target opacity",
		"How visible other plates are while you have a target. 100% = no fade.", 30, 100, 5,
		function(v) return v .. "%" end, Refresh)
	StzxUI:AddCheckbox(page, self, "aggro", "Aggro edge", "A red edge on mobs attacking you.", Refresh)
	StzxUI:AddCheckbox(page, self, "comboPoints", "Combo points",
		"Five pips under your target's plate; the fifth is red. Rogues and cat-form druids.", Refresh)
	local cast = StzxUI:AddCheckbox(page, self, "castBar", "Cast bars",
		"Yellow: interruptible. Grey with a shield: can't be interrupted. Blue: channelled.", Refresh)
	StzxUI:Sub(page, cast)
	StzxUI:AddSlider(page, self, "castHeight", "Height", "Cast bar height.", 6, 20, 1, nil, Refresh)
	StzxUI:EndSub(page)
	local glow = StzxUI:AddCheckbox(page, self, "rareGlow", "Rare glow",
		"A pulsing glow round living rares and rare elites, even in combat, until it dies. Alerts and the "
		.. "rares list are on the Rares page.", Refresh)
	StzxUI:Sub(page, glow)
	StzxUI:AddDropdown(page, self, "rareGlowColour", "Colour", "Rare glow colour.",
		{ { "GOLD", "Gold" }, { "GREEN", "Green" }, { "SILVER", "Silver" }, { "ACCENT", "StzxUI accent" } }, Refresh)
	StzxUI:EndSub(page)

	StzxUI:AddHeader(page, "Auras",
		"The game hides auras from addons in combat. StzxUI's aura row is filled in by the game itself, so it "
		.. "works in combat.", "Auras")
	local source = StzxUI:AddDropdown(page, self, "debuffSource", "Aura row",
		"Which aura row plates use. StzxUI row: works in combat. Blizzard debuffs: yours only, in StzxUI's look. "
		.. "StzxUI icons: out of combat only. Falls back to Blizzard's row if this client can't make one.",
		{ { "CONTAINER", "StzxUI row (in combat)" }, { "BLIZZARD", "Blizzard debuffs" },
			{ "STZXUI", "StzxUI icons (out of combat)" } },
		Refresh)
	StzxUI:AddCheckbox(page, self, "debuffs", "My debuffs", "Your DoTs and debuffs on enemies.", Refresh)
	local notBlizzard = function(value) return value ~= "BLIZZARD" end
	StzxUI:Sub(page, source, notBlizzard)
	StzxUI:AddCheckbox(page, self, "showCC", "Crowd control",
		"Anyone's sheep, stuns and fears, shown first.", Refresh)
	StzxUI:AddCheckbox(page, self, "showPurgeable", "Purgeable buffs",
		"Enemy buffs you can purge, dispel or soothe (enrages too), shown last.", Refresh)
	StzxUI:AddSlider(page, self, "maxDebuffs", "Max debuffs", "Most of your debuffs shown.", 1, 8, 1, nil, Refresh)
	StzxUI:AddSlider(page, self, "debuffSize", "Icon size",
		"Changed in combat, the row catches up after the fight.", 12, 32, 1, nil, Refresh)
	StzxUI:EndSub(page)
end

function Nameplates:OnEnable()
	events:RegisterEvent("NAME_PLATE_UNIT_ADDED")
	events:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
	for event in pairs(UNIT_EVENTS) do pcall(events.RegisterEvent, events, event) end
	for event in pairs(ALL_EVENTS) do events:RegisterEvent(event) end
	-- Into or out of cat form: combo point pips on or off, casts move.
	StzxUI.Combo.OnChange(function() Nameplates:RefreshAll() end)
	StzxUI:RegisterTestMode("nameplates", ns.ShowTest)
	HookBlizzardAuras()
	if not auraHooked then -- Blizzard's nameplates not loaded yet
		local waiter = CreateFrame("Frame")
		waiter:RegisterEvent("ADDON_LOADED")
		waiter:SetScript("OnEvent", function(w, _, name)
			if name == "Blizzard_NamePlates" then HookBlizzardAuras(); w:UnregisterAllEvents() end
		end)
	end
	-- Plates already on screen (after a /reload).
	for _, nameplate in ipairs(C_NamePlate.GetNamePlates and C_NamePlate.GetNamePlates() or {}) do
		local unit = nameplate.namePlateUnitToken or (nameplate.UnitFrame and nameplate.UnitFrame.unit)
		if unit then Added(unit) end
	end
end
