-- StzxUI Unit Frames: the Party & Raid module
-- Its own section (StzxUI > Sections > Party & Raid), so it can be switched
-- off without touching the player and target frames.
-- Settings: StzxUI > Party & Raid.

local ADDON_NAME, ns = ...
local StzxUI = _G.StzxUI

local PARTY_DEFAULTS = {
	enabled = true,
	look = "CLASSIC",       -- "CLASSIC" (the party frames) or "FLANKS" (beside the HUD, Flanks.lua)
	showPlayer = true,      -- yourself at the top of the party
	showSolo = false,       -- show your own frame even when not in a group
	width = 150,
	height = 36,
	powerHeight = 4,        -- 0 hides the power bar
	spacing = 6,
	growth = "DOWN",        -- "DOWN", "UP", "RIGHT", "LEFT"
	healthText = "PERCENT", -- "BOTH", "NUMBER", "PERCENT", "NONE"
	healthColour = "CLASS",
	showDebuffs = true,
	onlyDispellable = false,
	maxDebuffs = 3,
	debuffSize = 20,
	rangeFade = true,
	powerText = false,
	healPrediction = true,  -- incoming heals and shields on the health bar
	dispelBorder = true,    -- the cell's edge glows when I can remove a debuff
}

local RAID_DEFAULTS = {
	enabled = true,
	width = 72,
	height = 38,
	powerHeight = 0,
	spacing = 3,
	groupsAcross = true,    -- each group is a column (false: each group is a row)
	healthText = "PERCENT",
	healthColour = "CLASS",
	showDebuffs = true,
	onlyDispellable = true,
	maxDebuffs = 2,
	debuffSize = 14,
	rangeFade = true,
	powerText = false,
	healPrediction = true,  -- incoming heals and shields on the health bar
	dispelBorder = true,    -- the cell's edge glows when I can remove a debuff
}

-- Click-casting: which spell a mouse button (with a modifier) casts on the
-- member you click. Plain left-click still targets, plain right-click opens
-- the menu. Each slot holds a spell name ("" for nothing).
-- Ctrl and Alt with middle click and mouse buttons 4/5 are left free for
-- your own key bindings; only Shift is offered there.
local CLICK_SLOTS = {
	{ key = "shift1", label = "Shift + Left", prefix = "shift-", button = 1, card = "Left button" },
	{ key = "ctrl1", label = "Ctrl + Left", prefix = "ctrl-", button = 1 },
	{ key = "alt1", label = "Alt + Left", prefix = "alt-", button = 1 },
	{ key = "shift2", label = "Shift + Right", prefix = "shift-", button = 2, card = "Right button" },
	{ key = "ctrl2", label = "Ctrl + Right", prefix = "ctrl-", button = 2 },
	{ key = "alt2", label = "Alt + Right", prefix = "alt-", button = 2 },
	{ key = "middle", label = "Middle", prefix = "", button = 3, card = "Middle and side buttons" },
	{ key = "shift3", label = "Shift + Middle", prefix = "shift-", button = 3 },
	{ key = "button4", label = "Button 4", prefix = "", button = 4 },
	{ key = "shift4", label = "Shift + Button 4", prefix = "shift-", button = 4 },
	{ key = "button5", label = "Button 5", prefix = "", button = 5 },
	{ key = "shift5", label = "Shift + Button 5", prefix = "shift-", button = 5 },
}
local CLICK_DEFAULTS = {}
for _, slot in ipairs(CLICK_SLOTS) do CLICK_DEFAULTS[slot.key] = "" end
ns.CLICK_SLOTS = CLICK_SLOTS

local GroupFrames = StzxUI:NewModule("GroupFrames", ADDON_NAME, {
	hideBlizzard = true,
	party = PARTY_DEFAULTS,
	raid = RAID_DEFAULTS,
	clickCast = CLICK_DEFAULTS,
}, {
	title = "Party & Raid",
	description = "Party and raid frames: incoming heals, debuffs, dispel glow, range fade and click-casting.",
})

local HEALTH_TEXTS = {
	{ "PERCENT", "Percent" },
	{ "NUMBER", "Number" },
	{ "BOTH", "Number and %" },
	{ "NONE", "None" },
}
local COLOURS = { { "CLASS", "Class colour" }, { "GREEN", "Green" } }

local function Refresh() ns.RefreshGroups() end

-- The character's spells that can be cast on someone else (from the
-- spellbook), for the click-casting menus: helpful AND with a range. Forms,
-- Prowl, Enrage, teleports and other spells only for yourself have no range,
-- so they're left out; heals, buffs, cures and resurrections stay.
function ns.HelpfulSpells()
	local names, seen = {}, {}
	local book = C_SpellBook
	if book and book.GetNumSpellBookSkillLines and Enum and Enum.SpellBookSpellBank then
		for line = 1, book.GetNumSpellBookSkillLines() do
			local info = book.GetSpellBookSkillLineInfo(line)
			if info and not info.isGuild and not info.shouldHide then
				for slot = info.itemIndexOffset + 1, info.itemIndexOffset + info.numSpellBookItems do
					local item = book.GetSpellBookItemInfo(slot, Enum.SpellBookSpellBank.Player)
					if item and item.spellID and not item.isPassive and item.itemType == Enum.SpellBookItemType.Spell
						and C_Spell.IsSpellHelpful(item.spellID) and not seen[item.name]
						and (not C_Spell.SpellHasRange or C_Spell.SpellHasRange(item.spellID)) then
						seen[item.name] = true
						names[#names + 1] = item.name
					end
				end
			end
		end
	end
	table.sort(names)
	return names
end
local function NeedsReload() StzxUI:AskReload("This change takes effect after a reload.") end

---------------------------------------------------------------------------
-- Settings page
---------------------------------------------------------------------------

-- Debuffs: one pick over showDebuffs / onlyDispellable (saved as before).
local DEBUFFS = {
	{ "ALL", "All debuffs", apply = { showDebuffs = true, onlyDispellable = false } },
	{ "DISPEL", "Only ones I can dispel", apply = { showDebuffs = true, onlyDispellable = true } },
	{ "NONE", "None", apply = { showDebuffs = false } },
}

-- Party and raid share these cards (Layout, Health, Debuffs), each under the
-- frames' own switches (`subs`: the settings they fly out under).
local function AddCommonOptions(page, owner, tab, subs, extraLayout)
	local function Under()
		for _, sub in ipairs(subs) do StzxUI:Sub(page, sub[1], sub[2]) end
	end
	StzxUI:AddHeader(page, tab .. " layout", nil, tab)
	Under()
	StzxUI:AddSlider(page, owner, "width", "Width", nil, 50, 300, 2, nil, Refresh)
	StzxUI:AddSlider(page, owner, "height", "Height", nil, 20, 80, 1, nil, Refresh)
	StzxUI:AddSlider(page, owner, "powerHeight", "Power bar", "Power bar height. 0 hides it.", 0, 10, 1, nil, Refresh)
	StzxUI:AddSlider(page, owner, "spacing", "Spacing", "Gap between members.", 0, 20, 1, nil, Refresh)
	if extraLayout then extraLayout() end

	StzxUI:AddHeader(page, tab .. " health", nil, tab)
	Under()
	StzxUI:AddDropdown(page, owner, "healthText", "Health text", nil, HEALTH_TEXTS, Refresh)
	StzxUI:AddDropdown(page, owner, "healthColour", "Health colour", nil, COLOURS, Refresh)
	StzxUI:AddCheckbox(page, owner, "healPrediction", "Incoming heals",
		"Green for heals on the way (from cast start), white for absorbs like Power Word: Shield.", Refresh)
	StzxUI:AddCheckbox(page, owner, "rangeFade", "Range fade",
		"Fade members out of healing range (about 40 yd).", Refresh)

	StzxUI:AddHeader(page, tab .. " debuffs", nil, tab)
	Under()
	local debuffs = StzxUI:AddCombo(page, owner, "debuffs", "Debuffs",
		"All, only ones you can dispel, or none. Dispellable: Magic, Curse, Poison or Disease your class removes.",
		DEBUFFS, Refresh)
	StzxUI:Sub(page, debuffs, function(value) return value ~= "NONE" end)
	StzxUI:AddSlider(page, owner, "maxDebuffs", "Max debuffs", nil, 1, 6, 1, nil, Refresh)
	StzxUI:AddSlider(page, owner, "debuffSize", "Icon size", nil, 10, 32, 1, nil, Refresh)
	StzxUI:EndSub(page)
	StzxUI:AddCheckbox(page, owner, "dispelBorder", "Dispel glow",
		"The frame's edge glows in the debuff's colour when your class can remove it. Works in combat.", Refresh)
end

function GroupFrames:OnInitialize()
	local page = StzxUI:AddSettingsPage("Party & Raid", "Party and raid frames with heal prediction, dispel glow and click-casting.")
	StzxUI:AddHeader(page, "Party and raid frames", nil, "General")
	StzxUI:AddCheckbox(page, self, "hideBlizzard", "Hide Blizzard frames",
		"Hide Blizzard's party and raid frames. Turning this off needs a reload.", function(value)
			if value then self:HideBlizzard() else NeedsReload() end
		end)
	StzxUI:AddButton(page, "Positions", "Move mode",
		function() StzxUI:EnterMoveMode() end, "Party and raid each have a box to drag.")
	StzxUI:AddButton(page, "Test frames", "Show / hide",
		function() StzxUI:ToggleTestMode() end,
		"Fake party and raid members to preview and place the frames solo. Also /stzx test. Hides in combat.")

	local party = { name = "GroupParty", db = self.db.party, defaults = PARTY_DEFAULTS }
	StzxUI:AddHeader(page, "Party frames", nil, "Party")
	local partyOn = StzxUI:AddCheckbox(page, party, "enabled", "Enable", "StzxUI's party frames. Needs a reload.",
		NeedsReload)
	StzxUI:Sub(page, partyOn)
	local look = StzxUI:AddDropdown(page, party, "look", "Look",
		"Classic frames, or Flanks beside the HUD. Flanks puts two members either side with a big % and a thin "
		.. "bar; click-casting works. It needs a HUD style, otherwise the classic frames show. Needs a reload.",
		{ { "CLASSIC", "Classic frames" }, { "FLANKS", "Flanks (beside the HUD)" } }, NeedsReload)
	local classic = function(value) return value ~= "FLANKS" end
	StzxUI:Sub(page, look, classic)
	StzxUI:AddCheckbox(page, party, "showPlayer", "Show yourself", "Include your own frame.", Refresh)
	StzxUI:AddCheckbox(page, party, "showSolo", "Show when solo",
		"Show the party frames outside a group, handy for setup. Needs a reload.", NeedsReload)
	AddCommonOptions(page, party, "Party", { { partyOn }, { look, classic } }, function()
		StzxUI:AddDropdown(page, party, "growth", "Growth", "Direction new members are added.",
			{ { "DOWN", "Down" }, { "UP", "Up" }, { "RIGHT", "Right" }, { "LEFT", "Left" } }, Refresh)
	end)

	local raid = { name = "GroupRaid", db = self.db.raid, defaults = RAID_DEFAULTS }
	StzxUI:AddHeader(page, "Raid frames", nil, "Raid")
	local raidOn = StzxUI:AddCheckbox(page, raid, "enabled", "Enable", "StzxUI's raid frames. Needs a reload.",
		NeedsReload)
	StzxUI:Sub(page, raidOn)
	StzxUI:AddCheckbox(page, raid, "groupsAcross", "Group columns",
		"Each group in its own column. Off: one row per group.", Refresh)
	AddCommonOptions(page, raid, "Raid", { { raidOn } })

	-- The spells to choose from: your helpful spells, plus whatever is set
	-- already (a spell set on another character).
	local function SpellChoices(db, key)
		return function()
			local list = { { "", "Nothing" } }
			local current = db[key]
			local found = current == ""
			for _, name in ipairs(ns.HelpfulSpells()) do
				list[#list + 1] = { name, name }
				if name == current then found = true end
			end
			if not found then list[#list + 1] = { current, current } end
			return list
		end
	end

	ns.clickCastDB = self.db.clickCast
	local click = { name = "GroupClick", db = self.db.clickCast, defaults = CLICK_DEFAULTS }
	for i, slot in ipairs(CLICK_SLOTS) do
		if slot.card then
			StzxUI:AddHeader(page, slot.card, i == 1 and ("Cast a spell on the party or raid member you click, in combat "
				.. "too. Plain left-click targets, right-click opens the menu. For mouseover casting with your keys, "
				.. "use Options > Combat > Mouseover Cast.") or nil, "Click-casting")
		end
		StzxUI:AddDropdown(page, click, slot.key, slot.label, nil, SpellChoices(self.db.clickCast, slot.key),
			function() ns.RefreshClickCast() end)
	end
end

---------------------------------------------------------------------------
-- Building
---------------------------------------------------------------------------

function GroupFrames:HideBlizzard()
	if not self.db.hideBlizzard then return end
	if self.db.party.enabled then ns.HideBlizzardFrames("party") end
	if self.db.raid.enabled then ns.HideBlizzardFrames("raid") end
end

local SPOTS = {
	party = { key = "PartyFrames", label = "Party", at = { "LEFT", "LEFT", 30, 120 } },
	raid = { key = "RaidFrames", label = "Raid", at = { "TOPLEFT", "TOPLEFT", 30, -180 } },
}

local function Build(self)
	for _, kind in ipairs({ "party", "raid" }) do
		local settings = self.db[kind]
		-- Flanks: the party sits either side of the HUD instead (if one is on).
		local flanks = kind == "party" and settings.enabled and settings.look == "FLANKS" and ns.Flanks.Build()
		if settings.enabled and not flanks then
			local spot = SPOTS[kind]
			-- An ordinary box the size of a full group: this is what moves.
			local area = CreateFrame("Frame", "StzxUI" .. spot.key, UIParent)
			area:SetSize(ns.GroupAreaSize(kind, settings))
			ns.CreateGroupHeader(kind, area, settings)
			StzxUI:RegisterMover(spot.key, area, {
				label = spot.label,
				category = "Group frames",
				default = spot.at,
			})
		end
	end
	ns.StartGroupEvents()
	self:HideBlizzard()
end

function GroupFrames:OnEnable()
	if InCombatLockdown() then
		local waiter = CreateFrame("Frame")
		waiter:RegisterEvent("PLAYER_REGEN_ENABLED")
		waiter:SetScript("OnEvent", function()
			waiter:UnregisterAllEvents()
			Build(self)
		end)
		StzxUI:Say("party and raid frames will appear when combat ends.")
		return
	end
	Build(self)
end
