-- StzxUI's own options window (/stzx)
--
--   +--------------------------------------------------------------------------+
--   | STZXUI v...                    [Search......] [Move mode] [Test]      [x] |
--   |                 | General | Frames | Look | Gameplay | PvP | History |    |
--   |  Unit Frames  < |  Unit Frames                                           |
--   |  Party & Raid   |  Player, target, focus and pet frames, or a HUD.       |
--   |  Nameplates     |  ( Frames ) ( HUD ) ( Player ) ( Target ) ( Pet )      |
--   |  ...            |  +--------------------------------------------------+  |
--   |                 |  | PLAYER                                           |  |
--   |                 |  | Show                                     [ O=]  |  |
--   |                 |  |  | Portrait             [ Class icon      v ]   |  |
--   |                 |  |  | Width                ----o----   230 px    |  |
--   |                 |  +--------------------------------------------------+  |
--   | Profile: Default|                                                        |
--   | [ Reload UI ]   |                                                        |
--   +--------------------------------------------------------------------------+
--
-- Tabs along the top (TABS below); the sidebar lists the open tab's pages.
-- A page's headers are cards; cards are grouped into section tabs (the pills
-- under the page title: a header's `tab`, else its title), so one part shows
-- at a time instead of a long scroll. Options under a switch (StzxUI:Sub)
-- fly out beneath it, indented, only while it's on. Search looks through
-- every page and shows every match, fly-outs included.
--
-- It draws itself from StzxUI.optionPages (filled in by the Settings.lua
-- helpers) and writes through the very same settings as Blizzard's panel,
-- so both always agree and run the same reload prompts.

local StzxUI = _G.StzxUI
local A = StzxUI.ACCENT

local WIDTH, HEIGHT = 960, 640
local SIDEBAR = 190
local TOP_BAR = 46 -- wordmark, search, Move mode, Test frames, close
local TAB_H, TAB_W = 30, 104 -- the tab strip under it, starting where the sidebar ends
local TAB_GAP = 2 -- a little space between tabs, so their rounded tops show
local PAD = 16 -- inside a card
local ROW, ROW_TALL = 32, 44 -- a row; a row with a description line
local INDENT = 22 -- each fly-out level
local CONTROL_W = 200 -- dropdowns, sliders and buttons
local MEDIA = "Interface\\AddOns\\StzxUI\\Media\\"
local ROUNDED = MEDIA .. "tab-rounded.png" -- white, rounded top corners
local PILL, KNOB = MEDIA .. "menu-pill.png", MEDIA .. "menu-knob.png"
local CARD, EDGE, CHEVRON = MEDIA .. "menu-card.png", MEDIA .. "menu-edge.png", MEDIA .. "menu-chevron.png"

-- Colours (beside the live accent).
local TEXT = { 1, 1, 1 }
local SUBTLE = { 0.62, 0.65, 0.70 } -- descriptions
local CARD_BG = { 0.105, 0.115, 0.145, 0.96 }
local FIELD_BG = { 0.06, 0.065, 0.08, 1 }
local OFF = { 0.28, 0.30, 0.34 } -- a switch that's off

local window
local current -- the page entry shown
local openTab -- the name of the tab that's open
local lastPageInTab = {} -- tab name -> the page title you last had open in it
local lastSection = {} -- page title -> the section tab you last had open on it
local pools = {}

---------------------------------------------------------------------------
-- Tabs and their pages
---------------------------------------------------------------------------

-- The tabs, in order, and the pages in each (by page title). A page no tab
-- names goes in "More" (a tab shown only when something is in it).
local TABS = {
	{ name = "General", pages = { "General", "Modules", "Profiles" } },
	{ name = "Frames", pages = { "Unit Frames", "Party & Raid", "Nameplates", "Bars, Map & Bags", "Moving Frames" } },
	{ name = "Look", pages = { "Skins", "Tooltip", "Info Bar" } },
	{ name = "Gameplay", pages = { "Quests", "Combat", "Helpers", "Rares", "Travel", "Social" } },
	{ name = "PvP", pages = { "PvP" } },
	{ name = "History", pages = { "Runs", "Inventory" } },
}
local OTHER = "More"
StzxUI.OPTION_TABS = TABS

-- Which tab a page sits in.
function StzxUI:OptionTabOf(title)
	for _, tab in ipairs(TABS) do
		for _, page in ipairs(tab.pages) do
			if page == title then return tab.name end
		end
	end
	return OTHER
end

-- Every page that has something on it, in tab order (and each tab's own
-- order); pages no tab names come last.
function StzxUI:OptionPagesInOrder()
	local byTitle = {}
	for _, entry in ipairs(self.optionPages) do
		if #entry.items > 0 then byTitle[entry.title] = entry end
	end
	local list, placed = {}, {}
	for _, tab in ipairs(TABS) do
		for _, title in ipairs(tab.pages) do
			if byTitle[title] then
				list[#list + 1] = byTitle[title]
				placed[title] = true
			end
		end
	end
	for _, entry in ipairs(self.optionPages) do
		if byTitle[entry.title] and not placed[entry.title] then list[#list + 1] = entry end
	end
	return list
end

-- Section tab order on pages several modules share (the game loads addons
-- alphabetically, so their parts arrive in that order). Tabs not listed
-- follow, in the order they were added.
local SECTION_ORDER = {
	General = { "General", "Splash" },
	["Bars, Map & Bags"] = { "Action Bars", "Minimap", "Bags" },
	["Moving Frames"] = { "Windows", "Move Mode", "Blizzard Frames" },
	Combat = { "General", "Threat", "Swing Timer", "Marker Wheel" },
	Helpers = { "Convenience", "Reminders", "Fishing" },
	PvP = { "World PvP", "Battlegrounds" },
}

-- A page split into its section tabs, each a list of cards:
-- { { name, cards = { { header = item or nil, items = { ... } }, ... } }, ... }
-- Headers with the same tab name share it, wherever they sit on the page.
local function Sections(entry)
	local sections, byName, card = {}, {}, nil
	local function Section(name)
		if not byName[name] then
			byName[name] = { name = name, cards = {} }
			sections[#sections + 1] = byName[name]
		end
		return byName[name]
	end
	for _, item in ipairs(entry.items) do
		if item.kind == "header" then
			card = { header = item, items = {} }
			table.insert(Section(item.tab or item.label).cards, card)
		else
			if not card then
				card = { items = {} }
				table.insert(Section(entry.title).cards, card)
			end
			table.insert(card.items, item)
		end
	end
	local order = SECTION_ORDER[entry.title]
	if order then
		local rank = {}
		for i, name in ipairs(order) do rank[name] = i end
		local added = {}
		for i, section in ipairs(sections) do added[section] = i end
		table.sort(sections, function(x, y)
			local rx, ry = rank[x.name] or (100 + added[x]), rank[y.name] or (100 + added[y])
			return rx < ry
		end)
	end
	return sections
end
StzxUI.OptionSections = Sections

-- Every option whose label or tooltip has the words in it.
function StzxUI:SearchOptions(text)
	text = (text or ""):lower():match("^%s*(.-)%s*$")
	local found = {}
	if text == "" then return found end
	for _, entry in ipairs(self:OptionPagesInOrder()) do
		local header
		for _, item in ipairs(entry.items) do
			if item.kind == "header" then
				header = item
			else
				local haystack = ((item.label or "") .. " " .. (item.tooltip or "")):lower()
				if haystack:find(text, 1, true) then found[#found + 1] = { page = entry, header = header, item = item } end
			end
		end
	end
	return found
end

-- Shown? A fly-out option only while every switch above it allows.
local function Visible(item)
	local parent = item.parent
	if not parent then return true end
	return Visible(parent.item) and parent.test(parent.item.setting:GetValue()) and true or false
end

local function Depth(item)
	local depth, parent = 0, item.parent
	while parent do
		depth = depth + 1
		parent = parent.item.parent
	end
	return depth
end

---------------------------------------------------------------------------
-- Small drawing helpers
---------------------------------------------------------------------------

-- A texture that keeps its rounded corners at any size (slice margins).
local function Sliced(parent, layer, file, margin)
	local t = parent:CreateTexture(nil, layer)
	t:SetTexture(file)
	if t.SetTextureSliceMargins then
		t:SetTextureSliceMargins(margin, margin, margin, margin)
		if t.SetTextureSliceMode and Enum and Enum.UITextureSliceMode then
			t:SetTextureSliceMode(Enum.UITextureSliceMode.Stretched)
		end
	end
	return t
end

local function Font(parent, template, colour)
	local fs = parent:CreateFontString(nil, "OVERLAY", template)
	fs:SetJustifyH("LEFT")
	if colour then fs:SetTextColor(colour[1], colour[2], colour[3]) end
	return fs
end

local function ShowTip(owner, title, text)
	if not text or text == "" then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:AddLine(title, 1, 1, 1)
	GameTooltip:AddLine(text, 0.85, 0.85, 0.85, true)
	GameTooltip:Show()
end

-- The first sentence of a tooltip, for the grey line under an option's name
-- (the whole text shows on hover).
local function Summary(text)
	if not text or text == "" then return nil end
	local first = text:match("^(.-[%.%!%?])%s") or text
	return first
end

---------------------------------------------------------------------------
-- Controls (pooled: pages reuse them)
---------------------------------------------------------------------------

local function Acquire(kind, make)
	pools[kind] = pools[kind] or { list = {}, used = 0 }
	local pool = pools[kind]
	pool.used = pool.used + 1
	local widget = pool.list[pool.used]
	if not widget then
		widget = make()
		pool.list[pool.used] = widget
	end
	widget:Show()
	return widget
end

local function ReleaseAll()
	for _, pool in pairs(pools) do
		for _, widget in ipairs(pool.list) do widget:Hide() end
		pool.used = 0
	end
end

local function Refresh(keepScroll)
	if window and window:IsShown() then StzxUI:RefreshOptionsWindow(keepScroll) end
end

-- A row: name (and a grey line under it) on the left, the control on the
-- right; a fly-out row is indented with an accent line beside it. Hover for
-- the full description.
local function Row(content)
	local row = CreateFrame("Frame", nil, content)
	row:SetFrameLevel(content:GetFrameLevel() + 5) -- always above the cards
	row:SetHeight(ROW)
	row.label = Font(row, "GameFontHighlight", TEXT)
	row.desc = Font(row, "GameFontDisableSmall", SUBTLE)
	row.desc:SetWordWrap(false)
	row.line = row:CreateTexture(nil, "ARTWORK") -- the fly-out's accent line
	row.line:SetWidth(2)
	row.line:SetPoint("TOP", 0, -4)
	row.line:SetPoint("BOTTOM", 0, 4)
	row.line:SetColorTexture(A.r, A.g, A.b, 0.55)
	row.rule = row:CreateTexture(nil, "BACKGROUND") -- a faint line between rows
	row.rule:SetHeight(1)
	row.rule:SetPoint("TOPLEFT", PAD, 0)
	row.rule:SetPoint("TOPRIGHT", -PAD, 0)
	row.rule:SetColorTexture(1, 1, 1, 0.045)
	row:EnableMouse(true)
	row:SetScript("OnEnter", function(self) ShowTip(self, self.item.label, self.item.tooltip) end)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return row
end

-- Text and indent for a row (`control` is how wide its control is).
local function DressRow(row, item, control, depth, first)
	local x = PAD + depth * INDENT
	row.line:ClearAllPoints()
	row.line:SetPoint("TOPLEFT", row, "TOPLEFT", x - INDENT / 2 - 1, -4)
	row.line:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", x - INDENT / 2 - 1, 4)
	row.line:SetShown(depth > 0)
	row.rule:SetShown(not first)
	row.label:SetText(item.label)
	local desc = Summary(item.tooltip)
	row.desc:SetText(desc or "")
	row.desc:SetShown(desc ~= nil)
	row.label:ClearAllPoints()
	row.desc:ClearAllPoints()
	local width = (window.content:GetWidth() or 700) - x - control - PAD * 2
	row.label:SetWidth(width)
	row.desc:SetWidth(width)
	if desc then
		row.label:SetPoint("TOPLEFT", row, "TOPLEFT", x, -7)
		row.desc:SetPoint("TOPLEFT", row.label, "BOTTOMLEFT", 0, -3)
	else
		row.label:SetPoint("LEFT", row, "LEFT", x, 0)
	end
	return desc and ROW_TALL or ROW
end

local MAKERS = {}

-- A card: a rounded panel behind a section's rows, with its title and text.
function MAKERS.card(content)
	local card = CreateFrame("Frame", nil, content)
	card:SetFrameLevel(content:GetFrameLevel() + 1) -- under the rows, whichever was made first
	card.bg = Sliced(card, "BACKGROUND", CARD, 8)
	card.bg:SetAllPoints()
	card.bg:SetVertexColor(CARD_BG[1], CARD_BG[2], CARD_BG[3], CARD_BG[4])
	card.edge = Sliced(card, "BORDER", EDGE, 8)
	card.edge:SetAllPoints()
	card.edge:SetVertexColor(1, 1, 1, 0.07)
	card.title = Font(card, "GameFontNormal", { A.r, A.g, A.b })
	card.title:SetPoint("TOPLEFT", PAD, -PAD)
	card.text = Font(card, "GameFontHighlightSmall", SUBTLE)
	card.text:SetPoint("TOPLEFT", card.title, "BOTTOMLEFT", 0, -5)
	card.text:SetSpacing(2)
	-- Search results: the title jumps to the page and section.
	card.jump = CreateFrame("Button", nil, card)
	card.jump:SetPoint("TOPLEFT", card.title, "TOPLEFT", -4, 4)
	card.jump:SetPoint("BOTTOMRIGHT", card.title, "BOTTOMRIGHT", 4, -4)
	card.jump:SetScript("OnClick", function(self)
		if self.page then StzxUI:ShowOptionsPage(self.page, self.section) end
	end)
	return card
end

-- A slide switch (a CheckButton underneath, so it still has SetChecked).
local function PaintSwitch(check)
	local on = check:GetChecked() and true or false
	check.knob:ClearAllPoints()
	if on then
		check.track:SetVertexColor(A.r, A.g, A.b, 1)
		check.knob:SetPoint("RIGHT", check, "RIGHT", -3, 0)
	else
		check.track:SetVertexColor(OFF[1], OFF[2], OFF[3], 1)
		check.knob:SetPoint("LEFT", check, "LEFT", 3, 0)
	end
end

function MAKERS.checkbox(content)
	local row = Row(content)
	local check = CreateFrame("CheckButton", nil, row)
	check:SetSize(40, 22)
	check:SetPoint("RIGHT", row, "RIGHT", -PAD, 0)
	check.track = Sliced(check, "BACKGROUND", PILL, 10)
	check.track:SetAllPoints()
	check.knob = check:CreateTexture(nil, "ARTWORK")
	check.knob:SetTexture(KNOB)
	check.knob:SetSize(16, 16)
	local hover = Sliced(check, "HIGHLIGHT", PILL, 10)
	hover:SetAllPoints()
	hover:SetVertexColor(1, 1, 1, 0.12)
	check:SetScript("OnClick", function(self)
		PaintSwitch(self)
		row.item.setting:SetValue(self:GetChecked() and true or false)
		Refresh(true) -- fly-outs under it open or close
	end)
	row.check = check
	return row
end

-- A flat button in StzxUI's look.
function MAKERS.button(content)
	local row = Row(content)
	row.button = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
	row.button:SetSize(CONTROL_W - 40, 26)
	row.button:SetPoint("RIGHT", row, "RIGHT", -PAD, 0)
	StzxUI.Skin.StzxButton(row.button) -- StzxUI's button, not WoW's red one
	row.button:SetScript("OnClick", function() row.item.onClick() Refresh(true) end)
	return row
end

local function Choices(item)
	return type(item.choices) == "function" and item.choices() or item.choices or {}
end

local function ChoiceLabel(item, value)
	for _, choice in ipairs(Choices(item)) do
		if choice[1] == value then return choice[2] end
	end
	return tostring(value or "")
end

-- A dropdown: a dark field with the choice and a chevron; the game's own
-- pop-up menu lists the choices.
function MAKERS.dropdown(content)
	local row = Row(content)
	local button = CreateFrame("Button", nil, row)
	button:SetSize(CONTROL_W, 26)
	button:SetPoint("RIGHT", row, "RIGHT", -PAD, 0)
	local bg = Sliced(button, "BACKGROUND", CARD, 8)
	bg:SetAllPoints()
	bg:SetVertexColor(FIELD_BG[1], FIELD_BG[2], FIELD_BG[3], FIELD_BG[4])
	local edge = Sliced(button, "BORDER", EDGE, 8)
	edge:SetAllPoints()
	edge:SetVertexColor(1, 1, 1, 0.12)
	local hover = Sliced(button, "HIGHLIGHT", EDGE, 8)
	hover:SetAllPoints()
	hover:SetVertexColor(A.r, A.g, A.b, 0.9)
	local chevron = button:CreateTexture(nil, "ARTWORK")
	chevron:SetTexture(CHEVRON)
	chevron:SetSize(14, 14)
	chevron:SetPoint("RIGHT", -8, 0)
	chevron:SetVertexColor(A.r, A.g, A.b)
	local text = Font(button, "GameFontHighlight", TEXT)
	text:SetPoint("LEFT", 10, 0)
	text:SetPoint("RIGHT", chevron, "LEFT", -6, 0)
	text:SetWordWrap(false)
	function button:SetText(value) text:SetText(value) self.text = value end
	button:SetScript("OnClick", function(self)
		local item = row.item
		local list = Choices(item)
		-- The game's own pop-up menu where there is one; otherwise step to the next choice.
		if MenuUtil and MenuUtil.CreateContextMenu then
			MenuUtil.CreateContextMenu(self, function(_, root)
				for _, choice in ipairs(list) do
					root:CreateRadio(choice[2],
						function() return item.setting:GetValue() == choice[1] end,
						function() item.setting:SetValue(choice[1]) Refresh(true) end)
				end
			end)
			return
		end
		local now, nextValue = item.setting:GetValue(), list[1] and list[1][1]
		for i, choice in ipairs(list) do
			if choice[1] == now and list[i + 1] then nextValue = list[i + 1][1] end
		end
		if nextValue ~= nil then item.setting:SetValue(nextValue) end
		Refresh(true)
	end)
	row.button = button
	return row
end

-- A key field: shows the bound key; click it and press a key (with Shift,
-- Ctrl or Alt if you like) to set it. Middle and side mouse buttons count.
-- Escape or left-click cancels, right-click clears.
local MODIFIER_KEYS = {
	LSHIFT = true, RSHIFT = true, LCTRL = true, RCTRL = true, LALT = true, RALT = true,
	LMETA = true, RMETA = true, UNKNOWN = true,
}
local MOUSE_KEYS = { MiddleButton = "BUTTON3", Button4 = "BUTTON4", Button5 = "BUTTON5" }

-- The game's binding string for `key` with the modifiers held now ("ALT-CTRL-SHIFT-" order).
local function WithModifiers(key)
	local prefix = ""
	if IsAltKeyDown and IsAltKeyDown() then prefix = prefix .. "ALT-" end
	if IsControlKeyDown and IsControlKeyDown() then prefix = prefix .. "CTRL-" end
	if IsShiftKeyDown and IsShiftKeyDown() then prefix = prefix .. "SHIFT-" end
	return prefix .. key
end

-- Tell the player when the new key already does something in WoW: while the
-- option is on, StzxUI's binding wins.
local function WarnClash(item, key)
	if key == "" or not GetBindingAction then return end
	local action = GetBindingAction(key)
	if not action or action == "" or action:find("StzxUI") then return end
	local name = GetBindingName and GetBindingName(action) or action
	StzxUI:Print(("%s: %s is also bound to %s. StzxUI's %s takes it while it's on."):format(
		item.label, StzxUI.KeyText(key), name, item.label:lower()))
end

function MAKERS.keybind(content)
	local row = Row(content)
	local button = CreateFrame("Button", nil, row)
	button:SetSize(CONTROL_W, 26)
	button:SetPoint("RIGHT", row, "RIGHT", -PAD, 0)
	local bg = Sliced(button, "BACKGROUND", CARD, 8)
	bg:SetAllPoints()
	bg:SetVertexColor(FIELD_BG[1], FIELD_BG[2], FIELD_BG[3], FIELD_BG[4])
	local edge = Sliced(button, "BORDER", EDGE, 8)
	edge:SetAllPoints()
	local hover = Sliced(button, "HIGHLIGHT", EDGE, 8)
	hover:SetAllPoints()
	hover:SetVertexColor(A.r, A.g, A.b, 0.9)
	local text = Font(button, "GameFontHighlight", TEXT)
	text:SetPoint("LEFT", 10, 0)
	text:SetPoint("RIGHT", -10, 0)
	text:SetJustifyH("CENTER")
	text:SetWordWrap(false)
	button.label = text

	function button:Paint()
		if self.listening then
			edge:SetVertexColor(A.r, A.g, A.b, 1)
			text:SetText("Press a key (Esc cancels)")
			text:SetTextColor(A.r, A.g, A.b)
		else
			edge:SetVertexColor(1, 1, 1, 0.12)
			local value = row.item and row.item.setting:GetValue() or ""
			text:SetText(StzxUI.KeyText(value))
			text:SetTextColor(TEXT[1], TEXT[2], TEXT[3])
		end
	end
	function button:Listen(on)
		if on and InCombatLockdown() then
			StzxUI:Print("Key bindings can't change in combat; try again after the fight.")
			on = false
		end
		self.listening = on and true or false
		self:EnableKeyboard(self.listening)
		if self.listening then self:SetPropagateKeyboardInput(false) end
		self:Paint()
	end
	function button:Choose(key)
		local item = row.item
		self:Listen(false)
		if key ~= item.setting:GetValue() then
			item.setting:SetValue(key)
			WarnClash(item, key)
		end
		self:Paint()
	end

	button:SetScript("OnKeyDown", function(self, key)
		if not self.listening then return end
		if key == "ESCAPE" then self:Listen(false) return end
		if MODIFIER_KEYS[key] then return end -- wait for the key itself
		self:Choose(WithModifiers(key))
	end)
	button:SetScript("OnMouseDown", function(self, mouse)
		if self.listening then
			local key = MOUSE_KEYS[mouse]
			if key then self:Choose(WithModifiers(key))
			else self:Listen(false) end -- left or right button: cancel
		elseif mouse == "LeftButton" then
			self:Listen(true)
		elseif mouse == "RightButton" then
			self:Choose("")
		end
	end)
	button:SetScript("OnHide", function(self) if self.listening then self:Listen(false) end end)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(row.item.label)
		GameTooltip:AddLine("Click, then press a key. Shift, Ctrl and Alt combinations, the middle mouse button "
			.. "and mouse buttons 4 and 5 work.", 1, 1, 1, true)
		GameTooltip:AddLine("Escape cancels. Right-click clears.", 0.7, 0.7, 0.7, true)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	row.button = button
	return row
end

-- A slider: a thin track filled in the accent up to a round thumb, and the
-- value in a small box beside it.
function MAKERS.slider(content)
	local row = Row(content)
	local slider = CreateFrame("Slider", nil, row)
	slider:SetOrientation("HORIZONTAL")
	slider:SetSize(CONTROL_W - 64, 16)
	slider:SetPoint("RIGHT", row, "RIGHT", -PAD - 64, 0)
	slider:SetObeyStepOnDrag(true)
	slider:EnableMouse(true)
	local track = Sliced(slider, "BACKGROUND", PILL, 2)
	track:SetPoint("LEFT")
	track:SetPoint("RIGHT")
	track:SetHeight(4)
	track:SetVertexColor(OFF[1], OFF[2], OFF[3], 1)
	local thumb = slider:CreateTexture(nil, "OVERLAY")
	thumb:SetTexture(KNOB)
	thumb:SetSize(14, 14)
	thumb:SetVertexColor(1, 1, 1)
	slider:SetThumbTexture(thumb)
	local fill = Sliced(slider, "ARTWORK", PILL, 2)
	fill:SetPoint("LEFT")
	fill:SetPoint("RIGHT", thumb, "CENTER")
	fill:SetHeight(4)
	fill:SetVertexColor(A.r, A.g, A.b, 1)
	local box = CreateFrame("Frame", nil, row)
	box:SetSize(56, 22)
	box:SetPoint("RIGHT", row, "RIGHT", -PAD, 0)
	local boxBg = Sliced(box, "BACKGROUND", CARD, 6)
	boxBg:SetAllPoints()
	boxBg:SetVertexColor(FIELD_BG[1], FIELD_BG[2], FIELD_BG[3], FIELD_BG[4])
	row.value = Font(box, "GameFontHighlightSmall", TEXT)
	row.value:SetPoint("CENTER")
	row.value:SetJustifyH("CENTER")
	slider:SetScript("OnValueChanged", function(self, value, userInput)
		local item = row.item
		local step = item.step or 1
		value = math.floor(value / step + 0.5) * step
		row.value:SetText(item.format and item.format(value) or tostring(value))
		if userInput and value ~= item.setting:GetValue() then item.setting:SetValue(value) end
	end)
	slider:SetScript("OnMouseUp", function() Refresh(true) end) -- fly-outs keyed to it catch up
	row.slider = slider
	return row
end

-- A section tab (the pills under the page title).
function MAKERS.pill(parent)
	local pill = CreateFrame("Button", nil, parent)
	pill:SetHeight(26)
	pill.bg = Sliced(pill, "BACKGROUND", PILL, 10)
	pill.bg:SetAllPoints()
	local hover = Sliced(pill, "HIGHLIGHT", PILL, 10)
	hover:SetAllPoints()
	hover:SetVertexColor(1, 1, 1, 0.07)
	pill.text = Font(pill, "GameFontHighlightSmall", TEXT)
	pill.text:SetPoint("CENTER", 0, 0)
	pill.text:SetJustifyH("CENTER")
	pill:SetScript("OnClick", function(self)
		if current then
			lastSection[current.title] = self.section
			StzxUI:RefreshOptionsWindow()
		end
	end)
	return pill
end

---------------------------------------------------------------------------
-- Drawing a page (or search results)
---------------------------------------------------------------------------

local function Place(widget, x, y, height)
	widget:ClearAllPoints()
	widget:SetPoint("TOPLEFT", window.content, "TOPLEFT", x, -y)
	widget:SetPoint("RIGHT", window.content, "RIGHT", 0, 0)
	widget:SetHeight(height)
	return y + height
end

-- One option row; returns the y under it.
local function DrawItem(item, y, depth, first)
	local widget = Acquire(item.kind, function() return MAKERS[item.kind](window.content) end)
	widget.item = item
	local control = (item.kind == "checkbox" and 40) or CONTROL_W
	local height = DressRow(widget, item, control, depth, first)
	if item.kind == "checkbox" then
		widget.check:SetChecked(item.setting:GetValue() and true or false)
		PaintSwitch(widget.check)
	elseif item.kind == "button" then
		widget.button:SetText(item.buttonText)
	elseif item.kind == "dropdown" then
		widget.button:SetText(ChoiceLabel(item, item.setting:GetValue()))
	elseif item.kind == "keybind" then
		widget.button:Paint()
	elseif item.kind == "slider" then
		widget.slider:SetMinMaxValues(item.min, item.max)
		widget.slider:SetValueStep(item.step or 1)
		local value = item.setting:GetValue()
		widget.slider:SetValue(value)
		widget.value:SetText(item.format and item.format(value) or tostring(value))
	end
	return Place(widget, 0, y, height)
end

-- A card: its title and text, then its rows. `jump` (search results) makes
-- the title a link to { page, section }. Returns the y under it.
local function DrawCard(header, items, y, opts)
	opts = opts or {}
	local card = Acquire("card", function() return MAKERS.card(window.content) end)
	card.item = header
	local top = y
	local inner = PAD
	local title = opts.title or (header and header.label)
	card.title:SetText(title or "")
	card.title:SetShown(title ~= nil)
	card.jump.page, card.jump.section = opts.page, opts.section
	card.jump:SetShown(opts.page ~= nil)
	local text = (not opts.page) and header and header.tooltip or nil
	card.text:SetWidth((window.content:GetWidth() or 700) - PAD * 2)
	card.text:SetText(text or "")
	card.text:SetShown(text ~= nil and text ~= "")
	if title then inner = inner + 18 end
	if text and text ~= "" then inner = inner + (card.text:GetStringHeight() or 14) + 8 end
	y = y + inner
	local first = true
	for _, item in ipairs(items) do
		if opts.all or Visible(item) then
			y = DrawItem(item, y, opts.all and 0 or Depth(item), first)
			first = false
		end
	end
	if first and (not title or (#items > 0 and not text)) then
		-- Nothing to show (every option is folded away): no empty card. A
		-- card with text (it says why) still shows.
		card:Hide()
		return top
	end
	y = y + PAD / 2
	Place(card, 0, top, y - top)
	return y + 12
end

-- The section tabs for a page (none when there's only one), wrapping onto a
-- second line if they don't fit.
local function DrawPills(sections, chosen)
	local strip = window.pills
	local x, line = 0, 0
	local maxX = (window.content:GetWidth() or 700)
	if #sections < 2 then
		strip:SetHeight(1)
		return
	end
	for _, section in ipairs(sections) do
		local pill = Acquire("pill", function() return MAKERS.pill(strip) end)
		pill.section = section.name
		pill.text:SetText(section.name)
		local width = math.max(56, (pill.text:GetStringWidth() or (#section.name * 7)) + 28)
		pill:SetWidth(width)
		if x > 0 and x + width > maxX then
			x, line = 0, line + 1
		end
		pill:ClearAllPoints()
		pill:SetPoint("TOPLEFT", strip, "TOPLEFT", x, -line * 32)
		x = x + width + 6
		local open = section.name == chosen
		pill.selected = open
		if open then
			pill.bg:SetVertexColor(A.r, A.g, A.b, 0.9)
			pill.text:SetTextColor(1, 1, 1)
		else
			pill.bg:SetVertexColor(1, 1, 1, 0.06)
			pill.text:SetTextColor(SUBTLE[1], SUBTLE[2], SUBTLE[3])
		end
	end
	strip:SetHeight((line + 1) * 32)
end

function StzxUI:RefreshOptionsWindow(keepScroll)
	if not window then return end
	local scrolled = window.scroll:GetVerticalScroll() or 0
	ReleaseAll()
	local y = 0
	local query = window.search:GetText()
	local searching = query and query:match("%S")
	if searching then
		local results = self:SearchOptions(query)
		window.pageTitle:SetText(("Search: %d found"):format(#results))
		window.pageText:SetText(#results > 0 and "Click a section's title to open it." or "Try a shorter word.")
		DrawPills({})
		-- One card per page section that has matches.
		local i = 1
		while results[i] do
			local hit = results[i]
			local items = {}
			while results[i] and results[i].page == hit.page and results[i].header == hit.header do
				items[#items + 1] = results[i].item
				i = i + 1
			end
			local section = hit.header and (hit.header.tab or hit.header.label) or nil
			local title = hit.page.title
			if section and section ~= hit.header.label and not hit.header.label:find(section, 1, true) then
				title = title .. "  >  " .. section
			end
			if hit.header then title = title .. "  >  " .. hit.header.label end
			y = DrawCard(hit.header, items, y, { title = title, page = hit.page.title, section = section, all = true })
		end
	elseif current then
		window.pageTitle:SetText(current.title)
		window.pageText:SetText(current.description or "")
		local sections = Sections(current)
		local chosen = lastSection[current.title]
		local shown
		for _, section in ipairs(sections) do
			if section.name == chosen then shown = section end
		end
		shown = shown or sections[1]
		if shown then lastSection[current.title] = shown.name end
		DrawPills(sections, shown and shown.name)
		for _, card in ipairs(shown and shown.cards or {}) do y = DrawCard(card.header, card.items, y) end
	end
	window.content:SetHeight(math.max(y + 10, 1))
	window.scroll:SetVerticalScroll(keepScroll and math.min(scrolled, window.scroll:GetVerticalScrollRange() or 0) or 0)
	for _, b in ipairs(window.pageButtons) do
		b.selected:SetShown(b.entry == current and not searching)
		b.mark:SetShown(b.entry == current and not searching)
		if b.entry == current and not searching then b.text:SetTextColor(1, 1, 1)
		else b.text:SetTextColor(0.78, 0.80, 0.84) end
	end
	if window.profile then
		window.profile:SetText("Profile: |cffffffff" .. tostring(StzxUI.profileName or "Default") .. "|r")
	end
end

-- The tab strip: the open tab lit with an accent line; "More" only if it has pages.
-- The sidebar: the open tab's pages, one under another.
local SIDE_TOP, SIDE_STEP = -(TOP_BAR + TAB_H + 14), 30
local function Layout()
	if not window then return end
	local x = SIDEBAR -- the first tab starts where the sidebar ends, in line with the page
	for _, tab in ipairs(window.tabButtons) do
		if #tab.pages > 0 then
			tab:ClearAllPoints()
			tab:SetPoint("TOPLEFT", window, "TOPLEFT", x, -TOP_BAR)
			tab:Show()
			x = x + TAB_W
			local open = tab.name == openTab
			tab.selected:SetShown(open)
			tab.mark:SetShown(open)
			if open then tab.text:SetTextColor(1, 1, 1) else tab.text:SetTextColor(0.65, 0.67, 0.72) end
		else
			tab:Hide()
		end
	end
	for _, b in ipairs(window.pageButtons) do b:Hide() end
	local y = SIDE_TOP
	for _, tab in ipairs(window.tabButtons) do
		if tab.name == openTab then
			for _, b in ipairs(tab.pages) do
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", 10, y)
				b:Show()
				y = y - SIDE_STEP
			end
		end
	end
end

-- Open a tab: the page you last had open in it, or its first page.
function StzxUI:ShowOptionsTab(name)
	if not window then return end
	for _, tab in ipairs(window.tabButtons) do
		if tab.name == name and tab.pages[1] then
			self:ShowOptionsPage(lastPageInTab[name] or tab.pages[1].entry.title)
			return
		end
	end
end

-- Open a page by title (its tab opens with it), on a section if named.
function StzxUI:ShowOptionsPage(title, section)
	if not window then return end
	for _, entry in ipairs(self:OptionPagesInOrder()) do
		if entry.title == title then current = entry end
	end
	if current then
		openTab = self:OptionTabOf(current.title)
		lastPageInTab[openTab] = current.title
		if section then lastSection[current.title] = section end
	end
	Layout()
	window.search:SetText("")
	self:RefreshOptionsWindow()
end

-- The section tab open on the page shown (for tests and links).
function StzxUI:OptionsSection()
	return current and lastSection[current.title]
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------

local function Build()
	local f = CreateFrame("Frame", "StzxUIOptions", UIParent)
	f:SetSize(WIDTH, HEIGHT)
	f:SetPoint("CENTER")
	f:SetFrameStrata("HIGH") -- below StzxUI's pop-ups (reload prompts) and move mode
	f:SetToplevel(true)
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", f.StopMovingOrSizing)
	f:Hide()
	table.insert(UISpecialFrames, "StzxUIOptions") -- Escape closes it

	local bg = f:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	local back = StzxUI.BACKGROUND -- a touch lighter than windows behind it
	bg:SetColorTexture(back.r + 0.02, back.g + 0.02, back.b + 0.03, 0.97)
	-- The top bar, the tab strip under it, a hairline, then the sidebar.
	local top = f:CreateTexture(nil, "BORDER")
	top:SetPoint("TOPLEFT")
	top:SetPoint("TOPRIGHT")
	top:SetHeight(TOP_BAR)
	top:SetColorTexture(0.05, 0.055, 0.07, 1)
	local strip = f:CreateTexture(nil, "BORDER")
	strip:SetPoint("TOPLEFT", 0, -TOP_BAR)
	strip:SetPoint("TOPRIGHT", 0, -TOP_BAR)
	strip:SetHeight(TAB_H)
	strip:SetColorTexture(0.06, 0.07, 0.09, 1)
	local under = f:CreateTexture(nil, "ARTWORK")
	under:SetPoint("TOPLEFT", 0, -(TOP_BAR + TAB_H))
	under:SetPoint("TOPRIGHT", 0, -(TOP_BAR + TAB_H))
	under:SetHeight(1)
	under:SetColorTexture(1, 1, 1, 0.08)
	local side = f:CreateTexture(nil, "BORDER")
	side:SetPoint("TOPLEFT", 0, -(TOP_BAR + TAB_H))
	side:SetPoint("BOTTOMLEFT")
	side:SetWidth(SIDEBAR)
	side:SetColorTexture(0.075, 0.085, 0.11, 1)
	local sideEdge = f:CreateTexture(nil, "ARTWORK")
	sideEdge:SetPoint("TOPLEFT", SIDEBAR, -(TOP_BAR + TAB_H))
	sideEdge:SetPoint("BOTTOMLEFT", SIDEBAR, 0)
	sideEdge:SetWidth(1)
	sideEdge:SetColorTexture(1, 1, 1, 0.06)
	local line = f:CreateTexture(nil, "ARTWORK")
	line:SetPoint("TOPLEFT")
	line:SetPoint("TOPRIGHT")
	line:SetHeight(2)
	line:SetColorTexture(A.r, A.g, A.b, 1)

	-- The wordmark: brand art from StzxUI/Media/, tinted to the live accent
	-- (StzxUI:AddBrandMark - one place for the art, sizes and re-tinting).
	local brand = StzxUI:AddBrandMark(f, 16)
	brand:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -15)
	f.brand = brand
	local version = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	version:SetPoint("LEFT", brand, "RIGHT", 8, -1)
	version:SetText(StzxUI.version or "dev")
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -6, -8)
	StzxUI.Skin.CloseButton(close)

	-- Move mode and Test frames, top right; search beside them.
	local test = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	test:SetSize(104, 26)
	test:SetPoint("RIGHT", close, "LEFT", -8, 0)
	test:SetText("Test frames")
	test:SetScript("OnClick", function() StzxUI:ToggleTestMode() end)
	local move = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	move:SetSize(104, 26)
	move:SetPoint("RIGHT", test, "LEFT", -6, 0)
	move:SetText("Move mode")
	move:SetScript("OnClick", function() f:Hide() StzxUI:EnterMoveMode() end)
	StzxUI.Skin.StzxButton(move)
	StzxUI.Skin.StzxButton(test)
	f.moveButton, f.testButton = move, test
	local search = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
	search:SetSize(230, 24)
	search:SetPoint("RIGHT", move, "LEFT", -14, 0)
	search:SetAutoFocus(false)
	search:SetScript("OnTextChanged", function() StzxUI:RefreshOptionsWindow() end)
	search:SetScript("OnEscapePressed", function(self) self:SetText("") self:ClearFocus() end)
	StzxUI.Skin.EditBox(search)
	f.search = search
	local hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	hint:SetPoint("LEFT", search, "LEFT", 4, 0)
	hint:SetText("Search options...")
	search:HookScript("OnTextChanged", function(self) hint:SetShown(self:GetText() == "") end)

	-- A rounded-top piece of a tab, tinted. The corners are kept crisp at any
	-- width by the texture's slice margins (the middle stretches, corners don't).
	local function Rounded(tab, layer, r, g, b, a)
		local t = Sliced(tab, layer, ROUNDED, 8)
		t:SetPoint("TOPLEFT", TAB_GAP, 0)
		t:SetPoint("BOTTOMRIGHT", -TAB_GAP, 0)
		t:SetVertexColor(r, g, b, a)
		return t
	end

	-- A tab per entry in TABS (plus "More"), and a sidebar button per page.
	f.tabButtons = {}
	local tabByName = {}
	local specs = {}
	for _, spec in ipairs(TABS) do specs[#specs + 1] = spec end
	specs[#specs + 1] = { name = OTHER, pages = {} }
	for _, spec in ipairs(specs) do
		local tab = CreateFrame("Button", nil, f)
		tab:SetSize(TAB_W, TAB_H)
		tab.name, tab.pages = spec.name, {}
		tab.text = tab:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		tab.text:SetPoint("CENTER", 0, 1)
		tab.text:SetText(spec.name)
		-- Every tab: a faint rounded shape; brighter under the mouse.
		Rounded(tab, "BACKGROUND", 1, 1, 1, 0.035)
		Rounded(tab, "HIGHLIGHT", 1, 1, 1, 0.06)
		-- The open tab: an accent wash and an accent line along its bottom.
		tab.selected = Rounded(tab, "BORDER", A.r, A.g, A.b, 0.18)
		local mark = tab:CreateTexture(nil, "ARTWORK")
		mark:SetPoint("BOTTOMLEFT", TAB_GAP, 0)
		mark:SetPoint("BOTTOMRIGHT", -TAB_GAP, 0)
		mark:SetHeight(2)
		mark:SetColorTexture(A.r, A.g, A.b, 1)
		tab.mark = mark
		tab:SetScript("OnClick", function() StzxUI:ShowOptionsTab(spec.name) end)
		f.tabButtons[#f.tabButtons + 1] = tab
		tabByName[spec.name] = tab
	end
	f.pageButtons = {}
	for i, entry in ipairs(StzxUI:OptionPagesInOrder()) do -- already in each tab's order
		local b = CreateFrame("Button", nil, f)
		b:SetSize(SIDEBAR - 20, 26)
		b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		b.text:SetPoint("LEFT", 14, 0)
		b.text:SetText(entry.title)
		local hover = Sliced(b, "HIGHLIGHT", CARD, 6)
		hover:SetAllPoints()
		hover:SetVertexColor(1, 1, 1, 0.05)
		b.entry = entry
		b.selected = Sliced(b, "BACKGROUND", CARD, 6)
		b.selected:SetAllPoints()
		b.selected:SetVertexColor(A.r, A.g, A.b, 0.22)
		b.selected:Hide()
		b.mark = b:CreateTexture(nil, "ARTWORK") -- an accent bar on the open page
		b.mark:SetPoint("TOPLEFT", 0, -5)
		b.mark:SetPoint("BOTTOMLEFT", 0, 5)
		b.mark:SetWidth(3)
		b.mark:SetColorTexture(A.r, A.g, A.b, 1)
		b.mark:Hide()
		b:SetScript("OnClick", function() StzxUI:ShowOptionsPage(entry.title) end)
		b.tab = tabByName[StzxUI:OptionTabOf(entry.title)]
		table.insert(b.tab.pages, b)
		f.pageButtons[i] = b
	end

	-- The foot of the sidebar: which profile, and a reload (many changes need one).
	local reload = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	reload:SetSize(SIDEBAR - 24, 26)
	reload:SetPoint("BOTTOMLEFT", 12, 12)
	reload:SetText("Reload UI")
	reload:SetScript("OnClick", function() C_UI.Reload() end)
	StzxUI.Skin.StzxButton(reload)
	f.reloadButton = reload
	f.profile = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.profile:SetPoint("BOTTOMLEFT", reload, "TOPLEFT", 2, 8)

	-- The page: title, a line about it, the section tabs, then a scrolling
	-- area of cards (mouse wheel).
	local left = SIDEBAR + 24
	f.pageTitle = f:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
	f.pageTitle:SetPoint("TOPLEFT", left, -(TOP_BAR + TAB_H + 16))
	f.pageTitle:SetTextColor(1, 1, 1)
	f.pageText = Font(f, "GameFontHighlight", SUBTLE)
	f.pageText:SetPoint("TOPLEFT", f.pageTitle, "BOTTOMLEFT", 0, -6)
	f.pageText:SetWidth(WIDTH - left - 24)
	f.pills = CreateFrame("Frame", nil, f)
	f.pills:SetPoint("TOPLEFT", left, -(TOP_BAR + TAB_H + 72))
	f.pills:SetPoint("RIGHT", f, "RIGHT", -24, 0)
	f.pills:SetHeight(1)
	local scroll = CreateFrame("ScrollFrame", nil, f)
	scroll:SetPoint("TOPLEFT", f.pills, "BOTTOMLEFT", 0, -10)
	scroll:SetPoint("BOTTOMRIGHT", -20, 12)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local range = self:GetVerticalScrollRange() or 0
		local y = math.max(0, math.min(range, self:GetVerticalScroll() - delta * 48))
		self:SetVerticalScroll(y)
	end)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(WIDTH - left - 24, 1)
	scroll:SetScrollChild(content)
	f.scroll, f.content = scroll, content
	window = f
	Layout()
	return f
end

function StzxUI:OpenOptionsWindow(title)
	window = window or Build()
	if title then
		self:ShowOptionsPage(title)
	elseif not current then
		self:ShowOptionsPage("General")
	else
		self:RefreshOptionsWindow()
	end
	window:Show()
	return window
end

function StzxUI:ToggleOptionsWindow()
	if window and window:IsShown() then window:Hide() else self:OpenOptionsWindow() end
end
