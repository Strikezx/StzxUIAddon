-- StzxUI's own options window (/stzx)
--
--   +--------------------------------------------------------------+
--   | StzxUI  v...                                              [x] |
--   |  General | Frames | Look | Gameplay | PvP | History           |
--   | [search.......] |  Unit Frames                                |
--   |  Unit Frames   <|  Player                                     |
--   |  Party & Raid   |  [x] Show the player frame                  |
--   |  Nameplates     |  Portrait ............. [ Class icon v ]    |
--   |  ...            |  Buff and debuff size  [-----o----] 24 px   |
--   |                 |  ...                                        |
--   | [Move] [Test]   |                                             |
--   +--------------------------------------------------------------+
--
-- Tabs along the top (TABS below); the sidebar lists the pages of the open
-- tab only, so it stays short. Each tab remembers the page you last had open
-- in it, and opening a page by name switches to its tab. Search looks through
-- every tab.
--
-- It draws itself from StzxUI.optionPages (filled in by the Settings.lua
-- helpers) and writes through the very same settings as Blizzard's panel,
-- so both always agree and run the same reload prompts.

local StzxUI = _G.StzxUI
local A = StzxUI.ACCENT

local WIDTH, HEIGHT = 820, 540 -- room right of the last tab; tall enough for the biggest tab (Gameplay)
local SIDEBAR = 180
local ROW = 30
local CONTROL_X = 300 -- where controls start inside the page
local TOP_BAR = 36 -- the strip with the StzxUI wordmark
local TAB_H, TAB_W = 28, 100 -- the tab strip under it; six tabs fit right of the sidebar
local TAB_GAP = 2 -- a little space between tabs, so their rounded tops show
local ROUNDED = "Interface\\AddOns\\StzxUI\\Media\\tab-rounded.png" -- white, rounded top corners

local window
local current -- the page entry shown
local openTab -- the name of the tab that's open
local lastPageInTab = {} -- tab name -> the page title you last had open in it
local pools = {}

---------------------------------------------------------------------------
-- Tabs and their pages
---------------------------------------------------------------------------

-- The tabs, in order, and the pages in each (by page title). A page no tab
-- names goes in "More" (a tab shown only when something is in it).
local TABS = {
	{ name = "General", pages = { "General", "Sections", "Profiles" } },
	{ name = "Frames", pages = { "Unit Frames", "Party & Raid", "Nameplates", "Action Bars", "Minimap", "Bags", "Moving Frames" } },
	{ name = "Look", pages = { "Skins", "Tooltip", "Info & Data Bars" } },
	{ name = "Gameplay", pages = { "Quests", "Helpers", "Combat", "Reminders", "Rare Alerts", "Fishing", "Travel", "Social" } },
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

-- Every option whose label or tooltip has the words in it.
function StzxUI:SearchOptions(text)
	text = (text or ""):lower():match("^%s*(.-)%s*$")
	local found = {}
	if text == "" then return found end
	for _, entry in ipairs(self:OptionPagesInOrder()) do
		for _, item in ipairs(entry.items) do
			if item.kind ~= "header" then
				local haystack = ((item.label or "") .. " " .. (item.tooltip or "")):lower()
				if haystack:find(text, 1, true) then found[#found + 1] = { page = entry, item = item } end
			end
		end
	end
	return found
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

local function ShowTip(owner, title, text)
	if not text or text == "" then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:AddLine(title, 1, 1, 1)
	GameTooltip:AddLine(text, 0.85, 0.85, 0.85, true)
	GameTooltip:Show()
end

-- A row: label on the left (hover for the tooltip), control on the right.
local function Row(content)
	local row = CreateFrame("Frame", nil, content)
	row:SetHeight(ROW)
	row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	row.label:SetPoint("LEFT", 8, 0)
	row.label:SetWidth(CONTROL_X - 16)
	row.label:SetJustifyH("LEFT")
	row:EnableMouse(true)
	row:SetScript("OnEnter", function(self) ShowTip(self, self.item.label, self.item.tooltip) end)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return row
end

local function Refresh() if window and window:IsShown() then StzxUI:RefreshOptionsWindow() end end

local MAKERS = {}

function MAKERS.header(content)
	local h = CreateFrame("Frame", nil, content)
	h.title = h:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	h.title:SetPoint("TOPLEFT", 4, -6)
	h.title:SetTextColor(A.r, A.g, A.b)
	h.text = h:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	h.text:SetPoint("TOPLEFT", h.title, "BOTTOMLEFT", 0, -4)
	h.text:SetJustifyH("LEFT")
	h.text:SetTextColor(0.75, 0.75, 0.75)
	return h
end

function MAKERS.checkbox(content)
	local row = Row(content)
	row.check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
	row.check:SetSize(26, 26)
	row.check:SetPoint("LEFT", row, "LEFT", CONTROL_X, 0)
	StzxUI.Skin.CheckBox(row.check) -- StzxUI's tick box, not WoW's gold tick
	row.check:SetScript("OnClick", function(self)
		row.item.setting:SetValue(self:GetChecked() and true or false)
		Refresh()
	end)
	return row
end

function MAKERS.button(content)
	local row = Row(content)
	row.button = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
	row.button:SetSize(140, 24)
	row.button:SetPoint("LEFT", row, "LEFT", CONTROL_X, 0)
	StzxUI.Skin.StzxButton(row.button) -- StzxUI's button, not WoW's red one
	row.button:SetScript("OnClick", function() row.item.onClick() Refresh() end)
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

function MAKERS.dropdown(content)
	local row = Row(content)
	row.button = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
	row.button:SetSize(200, 24)
	row.button:SetPoint("LEFT", row, "LEFT", CONTROL_X, 0)
	StzxUI.Skin.StzxButton(row.button)
	row.button:SetScript("OnClick", function(self)
		local item = row.item
		local list = Choices(item)
		-- The game's own pop-up menu where there is one; otherwise step to the next choice.
		if MenuUtil and MenuUtil.CreateContextMenu then
			MenuUtil.CreateContextMenu(self, function(_, root)
				for _, choice in ipairs(list) do
					root:CreateRadio(choice[2],
						function() return item.setting:GetValue() == choice[1] end,
						function() item.setting:SetValue(choice[1]) Refresh() end)
				end
			end)
			return
		end
		local now, nextValue = item.setting:GetValue(), list[1] and list[1][1]
		for i, choice in ipairs(list) do
			if choice[1] == now and list[i + 1] then nextValue = list[i + 1][1] end
		end
		if nextValue ~= nil then item.setting:SetValue(nextValue) end
		Refresh()
	end)
	return row
end

function MAKERS.slider(content)
	local row = Row(content)
	local slider = CreateFrame("Slider", nil, row)
	slider:SetOrientation("HORIZONTAL")
	slider:SetSize(200, 14)
	slider:SetPoint("LEFT", row, "LEFT", CONTROL_X, 0)
	slider:SetObeyStepOnDrag(true)
	slider:EnableMouse(true)
	local track = slider:CreateTexture(nil, "BACKGROUND")
	track:SetPoint("LEFT")
	track:SetPoint("RIGHT")
	track:SetHeight(4)
	track:SetColorTexture(0.25, 0.27, 0.3, 1)
	local thumb = slider:CreateTexture(nil, "OVERLAY")
	thumb:SetSize(10, 16)
	thumb:SetColorTexture(A.r, A.g, A.b, 1)
	slider:SetThumbTexture(thumb)
	row.value = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	row.value:SetPoint("LEFT", slider, "RIGHT", 10, 0)
	slider:SetScript("OnValueChanged", function(self, value, userInput)
		local item = row.item
		local step = item.step or 1
		value = math.floor(value / step + 0.5) * step
		row.value:SetText(item.format and item.format(value) or tostring(value))
		if userInput and value ~= item.setting:GetValue() then item.setting:SetValue(value) end
	end)
	row.slider = slider
	return row
end

---------------------------------------------------------------------------
-- Drawing a page (or search results)
---------------------------------------------------------------------------

local function Place(widget, y, height)
	widget:ClearAllPoints()
	widget:SetPoint("TOPLEFT", window.content, "TOPLEFT", 0, -y)
	widget:SetPoint("RIGHT", window.content, "RIGHT", 0, 0)
	widget:SetHeight(height)
	return y + height
end

local function Draw(item, y)
	local widget = Acquire(item.kind, function() return MAKERS[item.kind](window.content) end)
	widget.item = item
	if item.kind == "header" then
		widget.title:SetText(item.label)
		widget.text:SetWidth(WIDTH - SIDEBAR - 60)
		widget.text:SetText(item.tooltip or "")
		local extra = (item.tooltip and item.tooltip ~= "") and 30 or 4
		return Place(widget, y + (y > 0 and 10 or 0), 28 + extra)
	end
	widget.label:SetText(item.label)
	if item.kind == "checkbox" then
		widget.check:SetChecked(item.setting:GetValue() and true or false)
	elseif item.kind == "button" then
		widget.button:SetText(item.buttonText)
	elseif item.kind == "dropdown" then
		widget.button:SetText(ChoiceLabel(item, item.setting:GetValue()))
	elseif item.kind == "slider" then
		widget.slider:SetMinMaxValues(item.min, item.max)
		widget.slider:SetValueStep(item.step or 1)
		local value = item.setting:GetValue()
		widget.slider:SetValue(value)
		widget.value:SetText(item.format and item.format(value) or tostring(value))
	end
	return Place(widget, y, ROW)
end

function StzxUI:RefreshOptionsWindow()
	if not window then return end
	ReleaseAll()
	local y = 0
	local query = window.search:GetText()
	if query and query:match("%S") then
		local results = self:SearchOptions(query)
		window.pageTitle:SetText(("Search: %d found"):format(#results))
		local lastPage
		for _, hit in ipairs(results) do
			if hit.page ~= lastPage then
				y = Draw({ kind = "header", label = hit.page.title }, y)
				lastPage = hit.page
			end
			y = Draw(hit.item, y)
		end
		if #results == 0 then y = Draw({ kind = "header", label = "Nothing matches", tooltip = "Try a shorter word." }, y) end
	elseif current then
		window.pageTitle:SetText(current.title)
		for _, item in ipairs(current.items) do y = Draw(item, y) end
	end
	window.content:SetHeight(math.max(y + 10, 1))
	window.scroll:SetVerticalScroll(0)
	local searching = query and query:match("%S")
	for _, b in ipairs(window.pageButtons) do
		b.selected:SetShown(b.entry == current and not searching)
	end
end

-- The tab strip: the open tab lit with an accent line; "More" only if it has pages.
-- The sidebar: the open tab's pages, one under another.
local SIDE_TOP, SIDE_STEP = -(TOP_BAR + TAB_H + 44), 26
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
				b:SetPoint("TOPLEFT", 6, y)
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

-- Open a page by title (its tab opens with it).
function StzxUI:ShowOptionsPage(title)
	if not window then return end
	for _, entry in ipairs(self:OptionPagesInOrder()) do
		if entry.title == title then current = entry end
	end
	if current then
		openTab = self:OptionTabOf(current.title)
		lastPageInTab[openTab] = current.title
	end
	Layout()
	window.search:SetText("")
	self:RefreshOptionsWindow()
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
	-- The tab strip under the wordmark, a hairline under it, then the sidebar.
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
	side:SetColorTexture(0.08, 0.09, 0.12, 1)
	local line = f:CreateTexture(nil, "ARTWORK")
	line:SetPoint("TOPLEFT")
	line:SetPoint("TOPRIGHT")
	line:SetHeight(2)
	line:SetColorTexture(A.r, A.g, A.b, 1)

	-- The wordmark: brand art from StzxUI/Media/, tinted to the live accent
	-- (StzxUI:AddBrandMark - one place for the art, sizes and re-tinting).
	local brand = StzxUI:AddBrandMark(f, 15)
	brand:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -13)
	f.brand = brand
	local version = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	version:SetPoint("LEFT", brand, "RIGHT", 8, -1)
	version:SetText(StzxUI.version or "dev")
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", 2, 2)
	StzxUI.Skin.CloseButton(close)

	-- Search.
	local search = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
	search:SetSize(SIDEBAR - 28, 22)
	search:SetPoint("TOPLEFT", 18, -(TOP_BAR + TAB_H + 10))
	search:SetAutoFocus(false)
	search:SetScript("OnTextChanged", function() StzxUI:RefreshOptionsWindow() end)
	search:SetScript("OnEscapePressed", function(self) self:SetText("") self:ClearFocus() end)
	StzxUI.Skin.EditBox(search)
	f.search = search
	local hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	hint:SetPoint("LEFT", search, "LEFT", 2, 0)
	hint:SetText("Search")
	search:HookScript("OnTextChanged", function(self) hint:SetShown(self:GetText() == "") end)

	-- A rounded-top piece of a tab, tinted. The corners are kept crisp at any
	-- width by the texture's slice margins (the middle stretches, corners don't).
	local function Rounded(tab, layer, r, g, b, a)
		local t = tab:CreateTexture(nil, layer)
		t:SetPoint("TOPLEFT", TAB_GAP, 0)
		t:SetPoint("BOTTOMRIGHT", -TAB_GAP, 0)
		t:SetTexture(ROUNDED)
		if t.SetTextureSliceMargins then
			t:SetTextureSliceMargins(8, 8, 8, 8)
			if t.SetTextureSliceMode and Enum and Enum.UITextureSliceMode then
				t:SetTextureSliceMode(Enum.UITextureSliceMode.Stretched)
			end
		end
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
		b:SetSize(SIDEBAR - 12, 24)
		b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		b.text:SetPoint("LEFT", 10, 0)
		b.text:SetText(entry.title)
		local hover = b:CreateTexture(nil, "HIGHLIGHT")
		hover:SetAllPoints()
		hover:SetColorTexture(1, 1, 1, 0.06)
		b.entry = entry
		b.selected = b:CreateTexture(nil, "BACKGROUND")
		b.selected:SetAllPoints()
		b.selected:SetColorTexture(A.r, A.g, A.b, 0.25)
		b.selected:Hide()
		b:SetScript("OnClick", function() StzxUI:ShowOptionsPage(entry.title) end)
		b.tab = tabByName[StzxUI:OptionTabOf(entry.title)]
		table.insert(b.tab.pages, b)
		f.pageButtons[i] = b
	end

	-- Quick buttons at the bottom of the sidebar.
	local move = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	move:SetSize(SIDEBAR - 24, 24)
	move:SetPoint("BOTTOMLEFT", 12, 40)
	move:SetText("Move mode")
	move:SetScript("OnClick", function() f:Hide() StzxUI:EnterMoveMode() end)
	local test = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	test:SetSize(SIDEBAR - 24, 24)
	test:SetPoint("BOTTOMLEFT", 12, 12)
	test:SetText("Test frames")
	test:SetScript("OnClick", function() StzxUI:ToggleTestMode() end)
	StzxUI.Skin.StzxButton(move)
	StzxUI.Skin.StzxButton(test)
	f.moveButton, f.testButton = move, test

	-- The page: a scrolling area (mouse wheel).
	f.pageTitle = f:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
	f.pageTitle:SetPoint("TOPLEFT", SIDEBAR + 20, -(TOP_BAR + TAB_H + 10))
	f.pageTitle:SetTextColor(1, 1, 1)
	local scroll = CreateFrame("ScrollFrame", nil, f)
	scroll:SetPoint("TOPLEFT", SIDEBAR + 16, -(TOP_BAR + TAB_H + 44))
	scroll:SetPoint("BOTTOMRIGHT", -16, 12)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local range = self:GetVerticalScrollRange() or 0
		local y = math.max(0, math.min(range, self:GetVerticalScroll() - delta * 40))
		self:SetVerticalScroll(y)
	end)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(WIDTH - SIDEBAR - 40, 1)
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
