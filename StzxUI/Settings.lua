-- StzxUI Settings
-- One "StzxUI" entry in Esc > Options > AddOns:
--   StzxUI            welcome page: what StzxUI is, and a button into StzxUI's own window
--   StzxUI > General  move mode, grid, notices, and Sections (switch modules on/off)
--   StzxUI > Social   (and one page per module)
--   StzxUI > Profiles choose, copy, reset, delete, export, import
-- Built on Blizzard's own Settings API so options look like the game's own.
--
-- Every helper below also notes what it made in StzxUI.optionPages, and
-- StzxUI's own options window (OptionsWindow.lua) draws itself from that
-- list. Both write through the same settings, so they always agree.

local StzxUI = _G.StzxUI

---------------------------------------------------------------------------
-- Building blocks
---------------------------------------------------------------------------

-- Each option needs a name that is unique across the whole game.
local function VariableName(owner, key)
	return ("STZXUI_%s_%s"):format(owner.name:upper(), key:upper())
end

local function LayoutFor(page)
	return (StzxUI.layouts and StzxUI.layouts[page]) or SettingsPanel:GetLayout(page)
end

-- The list the StzxUI window draws from: { { title, items = { ... } }, ... }
StzxUI.optionPages = {}
local pageOf = {}

function StzxUI:NoteOptionPage(page, title)
	if pageOf[page] then return pageOf[page] end
	local entry = { title = title, items = {} }
	table.insert(self.optionPages, entry)
	pageOf[page] = entry
	return entry
end

-- item: { kind = "header" | "button" | "checkbox" | "dropdown" | "slider", label, tooltip, ... }
-- While StzxUI:Sub is open on the page, new options sit under its switch:
-- item.parent = { item = the switch's item, test = when its value shows them }.
function StzxUI:NoteOption(page, item)
	local entry = pageOf[page] or self:NoteOptionPage(page, "StzxUI")
	if item.kind == "header" then
		entry.subs = nil -- a new section starts at the top level
	elseif entry.subs and entry.subs[1] then
		local sub = entry.subs[#entry.subs]
		item.parent = sub
		-- Blizzard's panel: indented under it, greyed out while it's off.
		if item.initializer and sub.item.initializer and item.initializer.SetParentInitializer then
			item.initializer:SetParentInitializer(sub.item.initializer, function()
				return sub.test(sub.item.setting:GetValue())
			end)
		end
	end
	table.insert(entry.items, item)
end

local function IsOn(value) return value and true or false end

-- Fly-out options: everything added after this sits under `setting` (its
-- switch or dropdown), indented, and shows only while test(value) is true
-- (default: while it's on). Ends at the next header or StzxUI:EndSub(page).
-- Subs can nest.
function StzxUI:Sub(page, setting, test)
	local entry = pageOf[page]
	if not entry then return end
	local parentItem
	for i = #entry.items, 1, -1 do
		if entry.items[i].setting == setting then parentItem = entry.items[i] break end
	end
	if not parentItem then return end
	entry.subs = entry.subs or {}
	table.insert(entry.subs, { item = parentItem, test = test or IsOn })
end

function StzxUI:EndSub(page)
	local entry = pageOf[page]
	if entry and entry.subs then table.remove(entry.subs) end
end

-- A sub-page under StzxUI, e.g. StzxUI > Social. Pages are shared by title:
-- asking for a page that already exists hands back that page, so different
-- parts of StzxUI can each add a headed part to one page (Moving Frames gets
-- Blizzard's windows, move mode and Blizzard frames; General gets Welcome).
-- `description`: one line under the page title in StzxUI's window (the
-- first part to give one sets it).
function StzxUI:AddSettingsPage(title, description)
	self.pagesByTitle = self.pagesByTitle or {}
	local existing = self.pagesByTitle[title]
	if existing then
		if description and pageOf[existing] and not pageOf[existing].description then
			pageOf[existing].description = description
		end
		return existing
	end
	local page, layout = Settings.RegisterVerticalLayoutSubcategory(self.settingsCategory, title)
	self.layouts[page] = layout
	self:NoteOptionPage(page, title).description = description
	self.pagesByTitle[title] = page
	return page
end

-- A section title inside a page: in StzxUI's window, a card. `tab` names the
-- section tab it sits under; headers in a row with the same tab share one
-- (default: its own tab, named after the title).
function StzxUI:AddHeader(page, title, tooltip, tab)
	LayoutFor(page):AddInitializer(CreateSettingsListSectionHeaderInitializer(title, tooltip))
	self:NoteOption(page, { kind = "header", label = title, tooltip = tooltip, tab = tab })
end

-- A button row: label on the left, button on the right.
function StzxUI:AddButton(page, label, buttonText, onClick, tooltip)
	LayoutFor(page):AddInitializer(CreateSettingsButtonInitializer(label, buttonText, onClick, tooltip, true))
	self:NoteOption(page, { kind = "button", label = label, buttonText = buttonText, onClick = onClick, tooltip = tooltip })
end

-- On/off option that writes straight into owner.db[key].
function StzxUI:AddCheckbox(page, owner, key, label, tooltip, onChange)
	local setting = Settings.RegisterAddOnSetting(page, VariableName(owner, key), key, owner.db,
		Settings.VarType.Boolean, label, owner.defaults[key])
	if onChange then
		setting:SetValueChangedCallback(function(_, value) onChange(value) end)
	end
	local init = Settings.CreateCheckbox(page, setting, tooltip)
	self:NoteOption(page, { kind = "checkbox", setting = setting, label = label, tooltip = tooltip, initializer = init })
	return setting
end

-- Pick-one option. `choices` is a list of { value, label } pairs, or a
-- function returning one (for lists that depend on what's installed).
function StzxUI:AddDropdown(page, owner, key, label, tooltip, choices, onChange)
	local setting = Settings.RegisterAddOnSetting(page, VariableName(owner, key), key, owner.db,
		Settings.VarType.String, label, owner.defaults[key])
	if onChange then
		setting:SetValueChangedCallback(function(_, value) onChange(value) end)
	end
	local function Options()
		local container = Settings.CreateControlTextContainer()
		local list = type(choices) == "function" and choices() or choices
		for _, choice in ipairs(list) do
			container:Add(choice[1], choice[2])
		end
		return container:GetData()
	end
	local init = Settings.CreateDropdown(page, setting, Options, tooltip)
	self:NoteOption(page, { kind = "dropdown", setting = setting, label = label, tooltip = tooltip, choices = choices,
		initializer = init })
	return setting
end

-- Readable name for a binding string ("SHIFT-BUTTON4" -> "Shift-Mouse Button 4").
function StzxUI.KeyText(key)
	if not key or key == "" then return "None" end
	if GetBindingText then
		local ok, text = pcall(GetBindingText, key)
		if ok and type(text) == "string" and text ~= "" then return text end
	end
	return key
end

-- A key binding option, saved as the game's binding string ("Z", "SHIFT-F",
-- "BUTTON4", "" for none). StzxUI's window shows a key field: click it and
-- press the key. Blizzard's panel can't take a key press for an addon
-- setting, so it gets a button that opens StzxUI's window at `section`.
function StzxUI:AddKeybind(page, owner, key, label, tooltip, onChange, section)
	local setting = Settings.RegisterAddOnSetting(page, VariableName(owner, key), key, owner.db,
		Settings.VarType.String, label, owner.defaults[key])
	if onChange then
		setting:SetValueChangedCallback(function(_, value) onChange(value) end)
	end
	local entry = pageOf[page]
	local title = entry and entry.title
	LayoutFor(page):AddInitializer(CreateSettingsButtonInitializer(label, "Set in StzxUI", function()
		if title then StzxUI:ShowOptionsPage(title, section) end
	end, tooltip, true))
	self:NoteOption(page, { kind = "keybind", setting = setting, label = label, tooltip = tooltip })
	return setting
end

-- One dropdown over several saved options, so a few related switches read as
-- one pick (what's saved doesn't change). choices: { { value, label, apply =
-- { key = value, ... } }, ... }; the shown choice is the first whose `apply`
-- matches owner.db (else the first). Picking one writes its `apply` keys.
function StzxUI:AddCombo(page, owner, name, label, tooltip, choices, onChange)
	local function Matches(db, choice)
		for key, value in pairs(choice.apply) do
			if db[key] ~= value then return false end
		end
		return true
	end
	local function Current(db)
		for _, choice in ipairs(choices) do
			if Matches(db, choice) then return choice[1] end
		end
		return choices[1][1]
	end
	local setting = Settings.RegisterProxySetting(page, VariableName(owner, name), Settings.VarType.String, label,
		Current(owner.defaults),
		function() return Current(owner.db) end,
		function(value)
			for _, choice in ipairs(choices) do
				if choice[1] == value then
					for key, v in pairs(choice.apply) do owner.db[key] = v end
				end
			end
			if onChange then onChange(value) end
		end)
	local function Options()
		local container = Settings.CreateControlTextContainer()
		for _, choice in ipairs(choices) do container:Add(choice[1], choice[2]) end
		return container:GetData()
	end
	local init = Settings.CreateDropdown(page, setting, Options, tooltip)
	self:NoteOption(page, { kind = "dropdown", setting = setting, label = label, tooltip = tooltip, choices = choices,
		initializer = init })
	return setting
end

-- Number option on a slider. `format` turns the value into its label text.
function StzxUI:AddSlider(page, owner, key, label, tooltip, minValue, maxValue, step, format, onChange)
	local setting = Settings.RegisterAddOnSetting(page, VariableName(owner, key), key, owner.db,
		Settings.VarType.Number, label, owner.defaults[key])
	if onChange then
		setting:SetValueChangedCallback(function(_, value) onChange(value) end)
	end
	local options = Settings.CreateSliderOptions(minValue, maxValue, step)
	if format then
		options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, format)
	end
	local init = Settings.CreateSlider(page, setting, options, tooltip)
	self:NoteOption(page, { kind = "slider", setting = setting, label = label, tooltip = tooltip,
		min = minValue, max = maxValue, step = step, format = format, initializer = init })
	return setting
end

---------------------------------------------------------------------------
-- The main StzxUI page (created when the core loads)
---------------------------------------------------------------------------

-- The welcome page: the first thing you see under Esc > Options > AddOns >
-- StzxUI. A big title, what StzxUI does, and buttons into StzxUI's own window.
local LANDING_FONT = "Fonts\\FRIZQT__.TTF"

local function LandingText(parent, size, r, g, b)
	local text = parent:CreateFontString(nil, "ARTWORK")
	text:SetFont(LANDING_FONT, size, "")
	text:SetTextColor(r or 1, g or 1, b or 1)
	text:SetJustifyH("CENTER")
	return text
end

local function LandingButton(parent, label, width, height, fontSize, onClick)
	local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	button:SetSize(width, height)
	StzxUI.Skin.StzxButton(button) -- first: it sets the button's fonts, the size below comes after
	button:SetText(label)
	local text = button:GetFontString()
	if text then text:SetFont(LANDING_FONT, fontSize, "") end
	button:SetScript("OnClick", onClick)
	return button
end

local function AddonVersion()
	local version = C_AddOns.GetAddOnMetadata("StzxUI", "Version")
	if not version or version:find("project%-version") then return "development copy" end
	return version
end

-- Which sections are switched on, e.g. "Unit Frames, Minimap".
local function SectionsOn(self)
	local on = {}
	for _, name in ipairs(self.moduleOrder or {}) do
		local module = self.modules[name]
		if module.enabled then on[#on + 1] = module.title end
	end
	return #on > 0 and table.concat(on, ", ") or "none"
end

function StzxUI:CreateLandingPage()
	local A = self.ACCENT
	local hex = ("%02x%02x%02x"):format(A.r * 255, A.g * 255, A.b * 255)
	local page = CreateFrame("Frame", "StzxUISettingsLanding")
	page:Hide()

	-- The wordmark: brand art from StzxUI/Media/ (Stzx in the accent, UI in
	-- white) instead of plain text. About as wide as the paragraph under it.
	local title = self:AddBrandMark(page, 46)
	title:SetPoint("TOP", page, "TOP", 0, -54)
	page.title = title

	local tagline = LandingText(page, 18)
	tagline:SetPoint("TOP", title, "BOTTOM", 0, -14)
	tagline:SetText("A complete UI for WoW: Forever")

	local version = LandingText(page, 13, 0.7, 0.7, 0.7)
	version:SetPoint("TOP", tagline, "BOTTOM", 0, -6)

	local about = LandingText(page, 14, 0.9, 0.9, 0.9)
	about:SetPoint("TOP", version, "BOTTOM", 0, -22)
	about:SetWidth(540)
	about:SetWordWrap(true)
	about:SetText("Unit frames, party and raid frames, nameplates, a restyled minimap and action bars, "
		.. "quest helpers, fishing and dungeon-run tools, and more. Switch each part on or off, keep "
		.. "your setup in profiles you can share, and place everything in move mode alongside "
		.. "Blizzard's Edit Mode.")

	local open = LandingButton(page, "Open StzxUI options", 320, 46, 20, function()
		if SettingsPanel and SettingsPanel:IsShown() then SettingsPanel:Close(true) end
		self:OpenOptionsWindow()
	end)
	open:SetPoint("TOP", about, "BOTTOM", 0, -30)
	page.open = open

	local hint = LandingText(page, 13, 0.7, 0.7, 0.7)
	hint:SetPoint("TOP", open, "BOTTOM", 0, -10)
	hint:SetText("or type /stzx in chat")

	local move = LandingButton(page, "Move mode", 150, 26, 13, function() self:EnterMoveMode() end)
	move:SetPoint("TOPRIGHT", hint, "BOTTOM", -6, -22)
	page.move = move
	local test = LandingButton(page, "Test frames", 150, 26, 13, function() self:ToggleTestMode() end)
	test:SetPoint("TOPLEFT", hint, "BOTTOM", 6, -22)
	page.test = test

	local sections = LandingText(page, 12, 0.7, 0.7, 0.7)
	sections:SetPoint("TOP", move, "BOTTOMRIGHT", 6, -28)
	sections:SetWidth(540)
	sections:SetWordWrap(true)
	page.sections = sections

	-- Version and sections can change (a reload, a new build), so fill them in on show.
	page:SetScript("OnShow", function()
		version:SetText("Version: " .. AddonVersion())
		sections:SetText(("|cff%sModules on:|r %s"):format(hex, SectionsOn(self)))
	end)
	return page
end

-- The accent colour choice. It lives on the General page and on the Skins
-- page (where people look for colours); both edit the same saved value.
-- `ownerName` keeps the two settings' names apart.
StzxUI.ACCENT_CHOICES = {
	{ "STZX", "StzxUI blue" }, { "CLASS", "My class colour" },
	{ "RED", "Red/Black" },
}
function StzxUI:AddAccentChoice(page, ownerName)
	local owner = { name = ownerName, db = self.db.core, defaults = self.CORE_DEFAULTS }
	self:AddDropdown(page, owner, "accent", "Accent colour",
		"Highlight colour for StzxUI's windows, frames and move mode. Red/Black also turns window "
		.. "backgrounds neutral black. Needs a reload.",
		self.ACCENT_CHOICES,
		function() self:AskReload("The accent colour changes after a reload.") end)
end

function StzxUI:CreateSettingsPanel()
	-- The top entry is the welcome page; the options themselves are on sub-pages.
	local category = Settings.RegisterCanvasLayoutCategory(self:CreateLandingPage(), "StzxUI")
	self.settingsCategory = category
	local general, layout = Settings.RegisterVerticalLayoutSubcategory(category, "General")
	self.generalPage = general
	self.layouts = { [general] = layout }
	self:NoteOptionPage(general, "General").description = "Colours, chat notices and the login splash."
	self.pagesByTitle = { General = general } -- so StzxUI:AddSettingsPage("General") finds it (Welcome adds to it)
	category = general

	-- The core's own options live in StzxUIDB.core (same on every character).
	local core = { name = "Core", db = self.db.core, defaults = self.CORE_DEFAULTS }

	self:AddHeader(category, "Interface", nil, "General")
	self:AddAccentChoice(category, "Core")
	self:AddCheckbox(category, core, "chatMessages", "Chat notices",
		"Short StzxUI messages in chat, like \"Declined a duel from ...\". Replies to /stzx always show.")
	self:AddCheckbox(category, core, "gameMenuButton", "Game Menu button",
		"A StzxUI button in the Esc menu, under Shop.")
	-- Move mode's options live on the Moving Frames page: see AddMoveModeOptions.
end

-- Move mode's options, as a headed part of the Moving Frames page. Added once.
-- The page reads: Blizzard's windows, Move mode, Blizzard frames (the frames
-- move mode can also place). So BlizzardFrames.lua calls this just before its
-- own part; if that section is off, FinishSettingsPanel adds it at login.
function StzxUI:AddMoveModeOptions()
	if self.moveModeOptionsAdded then return end
	self.moveModeOptionsAdded = true
	local page = self:AddSettingsPage("Moving Frames")
	local core = { name = "Core", db = self.db.core, defaults = self.CORE_DEFAULTS }
	self:AddHeader(page, "Move mode", "Unlock StzxUI's frames to drag, resize (mouse wheel) and line them up.", "Move Mode")
	self:AddButton(page, "Move StzxUI frames", "Unlock",
		function() self:EnterMoveMode() end,
		"Unlocks every StzxUI frame. Same as /stzx move.")
	self:AddCheckbox(page, core, "snapToGrid", "Snap to grid",
		"Frames line up with the grid as you drop them. Hold Shift to place freely.")
	self:AddCheckbox(page, core, "snapToFrames", "Snap to frames",
		"Frames line up with nearby frames' edges and centres. Hold Shift to place freely.")
	self:AddCheckbox(page, core, "withEditMode", "Open with Edit Mode",
		"Edit Mode opens move mode too, sharing its grid and snapping to Blizzard's frames.")
	self:AddDropdown(page, core, "moveTips", "Help tips",
		"Where the help tip sits when you hover a box. It always hides while you drag.",
		self.MOVE_TIP_CHOICES)
	self:AddSlider(page, core, "gridSize", "Grid size",
		"Spacing of move mode's grid.", 8, 64, 8,
		function(value) return ("%d px"):format(value) end,
		function() self:RefreshGrid() end)
end

---------------------------------------------------------------------------
-- Added at login, once every module has registered
---------------------------------------------------------------------------

-- Which card each module's switch sits in on the Modules page (the cards
-- follow the window's tabs). A module not listed goes in "Other".
local MODULE_GROUPS = {
	{ "Frames", { "UnitFrames", "GroupFrames", "Nameplates", "ActionBars", "Minimap", "Bags", "Windows", "BlizzardFrames" } },
	{ "Look", { "Skins", "Tooltip", "Info", "Welcome" } },
	{ "Gameplay", { "Quests", "Combat", "ThreatMeter", "SwingTimer", "MarkerWheel", "Helpers", "Reminders", "Fishing",
		"Rares", "FlightTimer", "Social" } },
	{ "PvP & History", { "WorldPvP", "Battlegrounds", "Runs", "Inventory" } },
}

-- StzxUI > Modules: one switch per module ("section" in the code). Stored in
-- the profile, so a shared profile also carries which parts are on.
local function AddSectionSwitches(self)
	local category = self.generalPage
	LayoutFor(category):AddInitializer(CreateSettingsListSectionHeaderInitializer("Modules",
		"Turn whole parts of StzxUI on or off for this profile. Needs a reload."))
	-- In the StzxUI window, Modules is a page of its own, a card per group.
	local sections = self:NoteOptionPage("SECTIONS", "Modules")
	sections.description = "Turn whole parts of StzxUI on or off for this profile. Changes need a reload."
	local order, placed = {}, {}
	for _, group in ipairs(MODULE_GROUPS) do
		for _, name in ipairs(group[2]) do
			if self.modules[name] then
				order[#order + 1] = { name = name, group = group[1] }
				placed[name] = true
			end
		end
	end
	for _, name in ipairs(self.moduleOrder) do
		if not placed[name] then order[#order + 1] = { name = name, group = "Other" } end
	end
	local lastGroup
	for _, entry in ipairs(order) do
		local name = entry.name
		if entry.group ~= lastGroup then
			lastGroup = entry.group
			table.insert(sections.items, { kind = "header", label = entry.group })
		end
		local module = self.modules[name]
		local setting = Settings.RegisterProxySetting(category, "STZXUI_SECTION_" .. name:upper(),
			Settings.VarType.Boolean, module.title, true,
			function() return self:IsModuleOn(name) end,
			function(value)
				-- Only "off" is stored; on is the default.
				if value then
					self.profile.enabled[name] = nil
				else
					self.profile.enabled[name] = false
				end
				self:AskReload(("%s will be switched %s."):format(module.title, value and "on" or "off"))
			end)
		local tooltip = (module.description and (module.description .. " ") or "") .. "Needs a reload."
		Settings.CreateCheckbox(category, setting, tooltip)
		table.insert(sections.items, { kind = "checkbox", setting = setting, label = module.title, tooltip = tooltip })
	end
end

local function AddProfilesPage(self)
	local page = self:AddSettingsPage("Profiles", "Save, share and swap whole setups: options, frame positions and modules.")

	self:AddHeader(page, "This character",
		"A profile holds every option, frame position and module switch.", "Profile")
	local chosen = Settings.RegisterProxySetting(page, "STZXUI_PROFILE_ACTIVE", Settings.VarType.String,
		"Profile", self.DEFAULT_PROFILE,
		function() return self:GetChosenProfile() end,
		function(value) self:SwitchProfile(value) end)
	local function ProfileOptions()
		local container = Settings.CreateControlTextContainer()
		for _, name in ipairs(self:GetProfileNames()) do container:Add(name, name) end
		return container:GetData()
	end
	Settings.CreateDropdown(page, chosen, ProfileOptions, "The profile this character uses.")
	self:NoteOption(page, { kind = "dropdown", setting = chosen, label = "Profile", tooltip = "The profile this character uses.",
		choices = function()
			local list = {}
			for _, name in ipairs(self:GetProfileNames()) do list[#list + 1] = { name, name } end
			return list
		end })

	self:AddButton(page, "New profile from this one", "New",
		function()
			self:ShowDialog({
				title = "New profile",
				text = ("Name for a copy of '%s'. This character will switch to it."):format(self.profileName),
				input = "line",
				accept = "Create",
				onAccept = function(text)
					local name, problem = self:CreateProfile(text, self.profileName)
					if not name then return false, problem end
					self:SwitchProfile(name)
					return true
				end,
			})
		end,
		"Copy this profile under a new name, like one for healing and one for questing.")

	self:AddButton(page, "Reset this profile", "Reset",
		function()
			self:ShowDialog({
				title = "Reset profile",
				text = ("Put '%s' back to its defaults? Options, frame positions and sections all reset."):format(self.profileName),
				accept = "Reset",
				onAccept = function() self:ResetProfile() return true end,
			})
		end,
		"Back to defaults, this profile only.")

	self:AddButton(page, "Delete this profile", "Delete",
		function()
			if self.profileName == self.DEFAULT_PROFILE then
				self:ShowDialog({ title = "Delete profile", text = "The Default profile can't be deleted." })
				return
			end
			self:ShowDialog({
				title = "Delete profile",
				text = ("Delete '%s' for good? Characters using it go back to Default."):format(self.profileName),
				accept = "Delete",
				onAccept = function() return self:DeleteProfile(self.profileName) end,
			})
		end,
		"Remove this profile. Default can't be deleted.")

	self:AddHeader(page, "Sharing",
		"A profile as one line of text: paste it to a friend or keep it as a backup.", "Share")
	self:AddButton(page, "Export this profile", "Export",
		function()
			local text, problem = self:ExportProfile()
			self:ShowDialog({
				title = "Export profile",
				text = text and "Press Ctrl+C to copy, then paste it wherever you like."
					or (problem or "Export failed."),
				input = text and "box" or nil,
				value = text,
				selectAll = true,
			})
		end,
		"Copy this profile as a text string.")
	self:AddButton(page, "Import a profile", "Import",
		function()
			self:ShowDialog({
				title = "Import profile",
				text = "Paste a StzxUI profile string (Ctrl+V). Next you'll name it; it becomes a new profile and this character switches to it.",
				input = "box",
				accept = "Next",
				onAccept = function(text)
					local data, problem, sharedName = self:DecodeProfile(text)
					if not data then return false, problem end
					-- Step two: name it (suggested: the name it was shared under).
					self:ShowDialog({
						title = "Name the imported profile",
						text = "What should this profile be called?",
						input = "line",
						value = self:FreeProfileName(sharedName),
						selectAll = true,
						accept = "Import",
						onAccept = function(name)
							local made, nameProblem = self:ImportProfile(text, name)
							if not made then return false, nameProblem end
							return true
						end,
					})
					return true
				end,
			})
		end,
		"Add a shared profile. Your own profiles stay as they are.")

	-- Starter layouts (StarterLayouts.lua): ready-made setups to begin from.
	if self.STARTER_LAYOUTS and #self.STARTER_LAYOUTS > 0 then
		self:AddHeader(page, "Starter layouts",
			"Ready-made setups in two parts: StzxUI's settings and frame spots, and an Edit Mode layout for "
			.. "Blizzard's bars. Use both for the full look.", "Starters")
		for _, layout in ipairs(self.STARTER_LAYOUTS) do
			self:AddButton(page, layout.profileName, "Use",
				function()
					self:ShowDialog({
						title = layout.profileName,
						text = ("Add %s's StzxUI settings as a new profile and switch to it? Your own profiles "
							.. "stay as they are. Made on a %s screen: on another size, nudge frames in move mode "
							.. "(/stzx move). Then copy the Edit Mode layout below."):format(layout.by, layout.screen),
						accept = "Use it",
						onAccept = function()
							local made, problem = self:UseStarterLayout(layout)
							if not made then return false, problem end
							return true
						end,
					})
				end,
				"Add it as a new profile and switch to it (needs a reload). Yours stay as they are.")
			self:AddButton(page, layout.editModeName, "Copy",
				function()
					self:ShowDialog({
						title = layout.editModeName,
						text = "Press Ctrl+C to copy. Then: Esc > Edit Mode > the Layout dropdown > Import, "
							.. "paste it (Ctrl+V), name it and Save. (StzxUI leaves the import to Blizzard's own "
							.. "button: it keeps Edit Mode safe from \"action blocked\" errors.)",
						input = "box",
						value = layout.editMode,
						selectAll = true,
					})
				end,
				"Copy the matching Edit Mode layout for the action bars and Blizzard frames.")
		end
	end
end

function StzxUI:FinishSettingsPanel()
	if self.settingsRegistered or not self.settingsCategory then return end
	self:AddMoveModeOptions() -- if the Blizzard Frames section is off, nobody added it yet
	AddSectionSwitches(self)
	AddProfilesPage(self)
	Settings.RegisterAddOnCategory(self.settingsCategory)
	self.settingsRegistered = true
end

-- /stzx and the minimap-style shortcuts open StzxUI's own window.
function StzxUI:OpenSettings()
	self:OpenOptionsWindow()
end

-- Blizzard's Esc > Options > AddOns > StzxUI.
function StzxUI:OpenBlizzardSettings()
	if self.settingsCategory then
		Settings.OpenToCategory(self.settingsCategory:GetID())
	end
end
