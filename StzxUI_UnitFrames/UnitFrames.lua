-- StzxUI Unit Frames: the module
-- Player, target and focus frames (each with its own cast bar), plus small
-- target-of-target and pet frames. All movable and resizable in move mode.
-- "Frame style" swaps the player and target frames for a HUD style (Arcs,
-- Brackets or Slab, see HUD.lua); everything else stays.
-- Settings: StzxUI > Unit Frames.

local ADDON_NAME, ns = ...
local StzxUI = _G.StzxUI

local FRAME_DEFAULTS = {
	enabled = true,
	portrait = "ICON",     -- "ICON" class icon, "PORTRAIT" character portrait, "NONE",
	                       -- or "JI:<style>" with the JiberishUI Icons addon
	healthText = "BOTH",   -- "BOTH" 530 | 76%, "NUMBER", "PERCENT", "NONE"
	powerText = true,
	castBar = true,
	showBuffs = true,
	showDebuffs = true,
	onlyMine = false,       -- target: only debuffs you cast
	auraSize = 24,
	auraSpacing = 1,        -- pixels between icons
	auraPosition = "ABOVE", -- "ABOVE" or "BELOW" the frame
	width = 230,            -- the frame's length (Style.WIDTH)
	threat = true,          -- target and focus: your threat % in a small coloured box
	comboPoints = true,     -- target: combo point pips under the frame (rogue, druid in cat form)
}

-- The small frames start simpler: no portrait, percent only, no auras.
local SMALL_DEFAULTS = {
	enabled = true,
	portrait = "NONE",
	healthText = "PERCENT",
	powerText = false,
	castBar = false,
	showBuffs = false,
	showDebuffs = false,
	onlyMine = false,
	auraSize = 20,
	auraSpacing = 1,
	auraPosition = "ABOVE",
	width = 130,
}

-- Every frame StzxUI can show. `small` frames use the compact size and
-- have no cast bar; `cast` frames get their own movable cast bar.
local SPECS = {
	{ unit = "player", key = "Player", title = "Player", side = "LEFT", cast = true,
		at = { -300, -150 }, castAt = { -300, -200 } },
	{ unit = "target", key = "Target", title = "Target", side = "RIGHT", cast = true,
		at = { 300, -150 }, castAt = { 300, -200 } },
	{ unit = "focus", key = "Focus", title = "Focus", side = "RIGHT", cast = true,
		at = { 520, 20 }, castAt = { 520, -30 } },
	{ unit = "targettarget", key = "TargetTarget", title = "Target of target", side = "RIGHT", small = true,
		at = { 510, -150 } },
	{ unit = "pet", key = "Pet", title = "Pet", side = "LEFT", small = true,
		at = { -510, -150 } },
}

local HUD = ns.HUD
-- The frames a HUD style stands in for.
local HUD_UNITS = { player = true, target = true }

local UnitFrames = StzxUI:NewModule("UnitFrames", ADDON_NAME, {
	hideBlizzard = true,   -- hide Blizzard's frames where StzxUI shows its own
	healthColour = "CLASS", -- "CLASS" (class / reaction colour) or "GREEN"
	hudStyle = "CLASSIC",  -- "CLASSIC" (the frames) or a HUD style: "ARCS", "BRACKETS", "SLAB", "HAIRLINE"
	hud = HUD.DEFAULTS,
	player = FRAME_DEFAULTS,
	target = FRAME_DEFAULTS,
	focus = FRAME_DEFAULTS,
	targettarget = SMALL_DEFAULTS,
	pet = SMALL_DEFAULTS,
}, {
	title = "Unit Frames",
	description = "Player, target, focus, target of target and pet frames with cast bars, or a HUD.",
})
ns.module = UnitFrames

local frames, castBars = {}, {}

local PORTRAITS = {
	{ "ICON", "Class icon" },
	{ "PORTRAIT", "Character portrait" },
	{ "NONE", "None" },
}
local HEALTH_TEXTS = {
	{ "BOTH", "Number and %" },
	{ "NUMBER", "Number" },
	{ "PERCENT", "Percent" },
	{ "NONE", "None" },
}

-- A frame's length from its setting (out of combat; otherwise after it).
local widthWaiter
function ns.ApplyWidth(unit, width)
	local frame = frames[unit]
	if not frame then return end
	if ns.SetFrameWidth(frame, width) then
		local spec
		for _, s in ipairs(SPECS) do if s.unit == unit then spec = s end end
		StzxUI:SetMoverSize(spec.key .. "Frame", width, frame:GetHeight())
		return
	end
	widthWaiter = widthWaiter or CreateFrame("Frame")
	widthWaiter:RegisterEvent("PLAYER_REGEN_ENABLED")
	widthWaiter:SetScript("OnEvent", function(self)
		self:UnregisterAllEvents()
		for _, s in ipairs(SPECS) do
			if frames[s.unit] then ns.ApplyWidth(s.unit, UnitFrames.db[s.unit].width) end
		end
	end)
end

local function RefreshAll()
	for _, frame in pairs(frames) do ns.UpdateUnitFrame(frame) end
	for _, bar in pairs(castBars) do ns.RefreshCastBar(bar) end
	HUD.Refresh()
end

---------------------------------------------------------------------------
-- Settings page
---------------------------------------------------------------------------

-- Auras: one pick over the frame's showDebuffs / showBuffs / onlyMine
-- switches (what's saved doesn't change). Target and focus can also show
-- only your own debuffs.
local AURAS = {
	{ "ALL", "Buffs and debuffs", apply = { showDebuffs = true, showBuffs = true } },
	{ "DEBUFFS", "Debuffs only", apply = { showDebuffs = true, showBuffs = false } },
	{ "BUFFS", "Buffs only", apply = { showDebuffs = false, showBuffs = true } },
	{ "NONE", "None", apply = { showDebuffs = false, showBuffs = false } },
}
local AURAS_MINE = {
	{ "ALL", "Buffs and debuffs", apply = { showDebuffs = true, showBuffs = true, onlyMine = false } },
	{ "MINEBUFFS", "Buffs and my debuffs", apply = { showDebuffs = true, showBuffs = true, onlyMine = true } },
	{ "DEBUFFS", "Debuffs only", apply = { showDebuffs = true, showBuffs = false, onlyMine = false } },
	{ "MINE", "My debuffs only", apply = { showDebuffs = true, showBuffs = false, onlyMine = true } },
	{ "BUFFS", "Buffs only", apply = { showDebuffs = false, showBuffs = true } },
	{ "NONE", "None", apply = { showDebuffs = false, showBuffs = false } },
}
local SHORT = { targettarget = "ToT" } -- section tab names

local function AddFrameOptions(page, spec)
	local unit, title = spec.unit, spec.title
	-- A small "owner" so the settings helpers write into db.player / db.target ...
	local owner = { name = "UnitFrames" .. spec.key, db = UnitFrames.db[unit],
		defaults = spec.small and SMALL_DEFAULTS or FRAME_DEFAULTS }
	StzxUI:AddHeader(page, title .. " frame",
		HUD_UNITS[unit] and "Replaced by the HUD while a HUD style is picked." or nil, SHORT[unit] or title)
	local enabled = StzxUI:AddCheckbox(page, owner, "enabled", "Enable",
		"Show StzxUI's " .. title:lower() .. " frame. Needs a reload.",
		function() StzxUI:AskReload(("The %s frame changes after a reload."):format(title:lower())) end)
	StzxUI:Sub(page, enabled)
	StzxUI:AddSlider(page, owner, "width", "Width",
		"Frame width. Ctrl + mouse wheel in move mode does the same (not in combat).",
		spec.small and 80 or 140, spec.small and 240 or 400, 5, function(value) return ("%d px"):format(value) end,
		function(value) ns.ApplyWidth(unit, value) end)
	StzxUI:AddDropdown(page, owner, "portrait", "Portrait",
		"Class icon, 3D portrait or none. JiberishUI Icons styles show here if installed. NPCs always show their face.",
		function()
			local list = {}
			for _, choice in ipairs(PORTRAITS) do table.insert(list, choice) end
			for _, choice in ipairs(ns.JiberishStyles()) do table.insert(list, choice) end
			return list
		end, RefreshAll)
	StzxUI:AddDropdown(page, owner, "healthText", "Health text",
		"Number, percent, both or none.", HEALTH_TEXTS, RefreshAll)
	StzxUI:AddCheckbox(page, owner, "powerText", "Power text",
		"Mana, rage or energy as current / max.", RefreshAll)
	if spec.cast then
		StzxUI:AddCheckbox(page, owner, "castBar", "Cast bar",
			"A separate cast bar. Place it in move mode.", RefreshAll)
	end
	if unit == "target" or unit == "focus" then
		StzxUI:AddCheckbox(page, owner, "threat", "Threat",
			"Your threat % in a box on the frame: grey safe, yellow near aggro, orange pulled, red tanking. "
			.. "Tanks see their lead over the next player. If threat is secret in a fight, the % shows uncoloured.",
			RefreshAll)
		if unit == "target" then
			StzxUI:AddCheckbox(page, owner, "comboPoints", "Combo points",
				"Five pips under the frame; the fifth is red. Rogues and cat-form druids.", RefreshAll)
		end
	end
	local auras = StzxUI:AddCombo(page, owner, "auras", "Auras",
		"Which buffs and debuffs to show. Debuffs are bordered by type: blue Magic, purple Curse, "
		.. "brown Disease, green Poison.",
		(unit == "target" or unit == "focus") and AURAS_MINE or AURAS, RefreshAll)
	StzxUI:Sub(page, auras, function(value) return value ~= "NONE" end)
	StzxUI:AddSlider(page, owner, "auraSize", "Icon size",
		"Buff and debuff icon size.", 16, 36, 2, function(value) return ("%d px"):format(value) end, RefreshAll)
	StzxUI:AddSlider(page, owner, "auraSpacing", "Icon spacing",
		"Gap between icons.", 0, 6, 1, function(value) return ("%d px"):format(value) end, RefreshAll)
	StzxUI:AddDropdown(page, owner, "auraPosition", "Position",
		"Above or below the frame.", { { "ABOVE", "Above the frame" }, { "BELOW", "Below the frame" } }, RefreshAll)
	StzxUI:EndSub(page)
	StzxUI:EndSub(page)
end

-- The HUD styles' own options (live, except the style itself). Shown only
-- while a HUD style is picked.
local function AddHUDOptions(page, styleSetting)
	local owner = { name = "UnitFramesHUD", db = UnitFrames.db.hud, defaults = HUD.DEFAULTS }
	local function Relayout() HUD.Layout() end
	StzxUI:AddHeader(page, "HUD",
		"Bars and numbers around your character, as two frames: HUD: you and HUD: target. Move each in move mode. "
		.. "Pick a HUD style under General to set it up.", "HUD")
	StzxUI:Sub(page, styleSetting, function(value) return value ~= "CLASSIC" end)
	StzxUI:AddDropdown(page, owner, "weight", "Weight", "Thickness of the arcs and bars.", HUD.WEIGHTS, Relayout)
	StzxUI:AddSlider(page, owner, "height", "Height", "Arc and bracket height.",
		120, 420, 10, function(value) return ("%d px"):format(value) end, Relayout)
	StzxUI:AddSlider(page, owner, "gap", "Text gap", "Space between each bar and its numbers.",
		0, 60, 1, function(value) return ("%d px"):format(value) end, Relayout)
	StzxUI:AddCheckbox(page, owner, "showPower", "Power bar",
		"Your mana, rage or energy beside your health.", Relayout)
	StzxUI:AddCheckbox(page, owner, "classColour", "Class colour",
		"Health in your class colour (white if it clashes with your power colour).", RefreshAll)
	StzxUI:AddCheckbox(page, owner, "healPrediction", "Incoming heals",
		"A green stretch and +amount for heals on the way. Arcs hide it when the game keeps the amount secret.",
		RefreshAll)
	StzxUI:AddCheckbox(page, owner, "statusIcons", "Status icons",
		"Raid marker, group leader and PvP flag by the name; combat or resting by yours.", RefreshAll)
	StzxUI:AddCheckbox(page, owner, "clickThrough", "Click-through",
		"Clicks pass through to the world. Off: click to target, right-click for the unit menu, like Blizzard's frames.",
		function() HUD.ApplyClicks() end)
	local target = StzxUI:AddCheckbox(page, owner, "showTarget", "Target",
		"Your target's frame, in reaction or class colour. Shows while you have a target.", Relayout)
	StzxUI:Sub(page, target)
	StzxUI:AddCheckbox(page, owner, "targetAuras", "Target auras",
		"Your target's buffs and debuffs under its side, using the Target tab's aura settings.", RefreshAll)
	StzxUI:EndSub(page)
	StzxUI:EndSub(page)
end

function UnitFrames:OnInitialize()
	local page = StzxUI:AddSettingsPage("Unit Frames", "Player, target, focus, target of target and pet frames, or a HUD.")
	StzxUI:AddHeader(page, "Frames", nil, "General")
	local style = StzxUI:AddDropdown(page, self, "hudStyle", "Frame style",
		"Classic frames, or a HUD around your character: Arcs, Brackets, Slab or Hairline. "
		.. "Focus, target of target, pet and cast bars stay either way. Needs a reload.",
		HUD.STYLES, function() StzxUI:AskReload("The new frame style shows after a reload.") end)
	StzxUI:AddDropdown(page, self, "healthColour", "Health colour",
		"Class colour for players and reaction colour for NPCs, or always green.",
		{ { "CLASS", "Class and reaction" }, { "GREEN", "Green" } }, RefreshAll)
	StzxUI:AddCheckbox(page, self, "hideBlizzard", "Hide Blizzard frames",
		"Hide Blizzard's frames where StzxUI shows its own. Turning this off needs a reload.",
		function(value)
			if not value then StzxUI:AskReload("Blizzard's frames come back after a reload.") end
			if value then UnitFrames:HideBlizzard() end
		end)
	StzxUI:AddButton(page, "Positions", "Move mode",
		function() StzxUI:EnterMoveMode() end, "Drag, resize (mouse wheel) and line up the frames.")
	AddHUDOptions(page, style)
	for _, spec in ipairs(SPECS) do AddFrameOptions(page, spec) end
end

---------------------------------------------------------------------------
-- Building the frames
---------------------------------------------------------------------------

function UnitFrames:HideBlizzard()
	if not self.db.hideBlizzard then return end
	local hudOn = HUD.IsOn(self.db)
	for _, spec in ipairs(SPECS) do
		if self.db[spec.unit].enabled or (hudOn and HUD_UNITS[spec.unit]) then ns.HideBlizzardFrames(spec.unit) end
	end
end

local function Build(self)
	local db = self.db
	local hudOn = HUD.IsOn(db)
	for _, spec in ipairs(SPECS) do
		local settings = db[spec.unit]
		-- With a HUD style, the HUD stands in for the player and target frames.
		local byHUD = hudOn and HUD_UNITS[spec.unit]
		local name = "StzxUI" .. spec.key .. "Frame"
		if settings.enabled and not byHUD then
			local size = spec.small and ns.SIZES.compact or ns.SIZES.full
			local frame = ns.CreateUnitFrame(spec.unit, name, spec.side, settings, size)
			frames[spec.unit] = frame
			StzxUI:RegisterMover(spec.key .. "Frame", frame, {
				label = spec.title,
				category = "Unit frames",
				default = { "CENTER", "CENTER", spec.at[1], spec.at[2] },
				-- Ctrl + mouse wheel in move mode: longer or shorter, 10 px a notch.
				widthWheel = function(delta)
					local lo, hi = spec.small and 80 or 140, spec.small and 240 or 400
					settings.width = math.max(lo, math.min(hi, settings.width + (delta > 0 and 10 or -10)))
					ns.ApplyWidth(spec.unit, settings.width)
				end,
			})
		end

		-- Cast bars are frames of their own: they stay with a HUD style too.
		if spec.cast and (settings.enabled or byHUD) then
			local bar = ns.CreateCastBar(spec.unit, name .. "CastBar", function() return settings.castBar end)
			castBars[spec.unit] = bar
			StzxUI:RegisterMover(spec.key .. "CastBar", bar, {
				label = spec.title .. " cast bar",
				category = "Unit frames",
				default = { "CENTER", "CENTER", spec.castAt[1], spec.castAt[2] },
				isShown = function() return settings.castBar end,
			})
		end
	end
	if hudOn then HUD.Build(db) end
	self:HideBlizzard()
	RefreshAll()
end

function UnitFrames:OnEnable()
	-- Secure frames can't be set up in combat (e.g. a /reload mid-fight):
	-- wait for combat to end.
	if InCombatLockdown() then
		local waiter = CreateFrame("Frame")
		waiter:RegisterEvent("PLAYER_REGEN_ENABLED")
		waiter:SetScript("OnEvent", function()
			waiter:UnregisterAllEvents()
			Build(self)
		end)
		StzxUI:Say("unit frames will appear when combat ends.")
		return
	end
	Build(self)
end

-- For tests and other modules.
ns.frames, ns.castBars = frames, castBars
UnitFrames.frames, UnitFrames.castBars = frames, castBars
