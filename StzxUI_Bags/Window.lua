-- StzxUI Bags: the window
--
--   Bags                     [search......]   38 free   12g 40s 7c   [Clean up] [x]
--   Gear (4)
--   [] [] [] []
--   Quest items (2)
--   [] []
--   ...
--   Junk (3)                                             [Sell junk] (at a vendor)
--   [] [] []
--   Empty (38)
--   []   <- drop an item here
--
-- Every bag slot has one item button of its own, made from Blizzard's own
-- template (ContainerFrameItemButtonTemplate), so clicking, right-click to
-- use, dragging, splitting stacks and tooltips are Blizzard's own code. The
-- slot is given to the button the safe way: SetBagID stores the bag as an
-- attribute (Blizzard's own comment: so the bag number can't "taint" item
-- use), and SetID the slot. StzxUI then only places the buttons and paints
-- what's in them.

local _, ns = ...
local StzxUI = _G.StzxUI
local A = StzxUI.ACCENT

local PAD, TOP, HEADER, SECTION_GAP, GAP, BOTTOM = 10, 66, 18, 6, 3, 10
local FONT = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"

local window
local buttons = {}   -- "bag:slot" -> item button
local headers = {}   -- pool of section header font strings
local headerIcons = {} -- ...and the small icon before each one
-- Section icons (Augure's art: white, tinted with the accent colour here).
-- Sections without one (Other, Empty) just show their name.
local ICONS = "Interface\\AddOns\\StzxUI\\Media\\bag-section-"
local ICON_SIZE = 14
local HAS_ICON = { NEW = "new", GEAR = "gear", QUEST = "quest", CONSUMABLE = "consumable", TRADE = "trade",
	RECIPE = "recipe", BAGS = "bags", KEYS = "keys", JUNK = "junk" }
local items = {}     -- what's in the bags now: list of item tables (see ns.ReadSlot)
local layoutPending = false
local KEYRING = Enum and Enum.BagIndex and Enum.BagIndex.Keyring -- its free slots aren't bag space

---------------------------------------------------------------------------
-- What's in the bags
---------------------------------------------------------------------------

-- The bags shown: backpack, the four bag slots, the reagent bag and the
-- keyring when this client has them.
function ns.BagIDs()
	local list = {}
	local last = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
	for bag = 0, last do list[#list + 1] = bag end
	local keyring = Enum and Enum.BagIndex and Enum.BagIndex.Keyring
	if keyring then
		local ok, slots = pcall(C_Container.GetContainerNumSlots, keyring)
		if ok and slots and slots > 0 then list[#list + 1] = keyring end
	end
	return list
end

-- One slot's item, as plain facts (nil: empty).
function ns.ReadSlot(bag, slot)
	local info = C_Container.GetContainerItemInfo(bag, slot)
	if not info then return nil end
	local _, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(info.itemID)
	local quest = C_Container.GetContainerItemQuestInfo and C_Container.GetContainerItemQuestInfo(bag, slot)
	return {
		bag = bag, slot = slot, itemID = info.itemID, icon = info.iconFileID, count = info.stackCount,
		locked = info.isLocked, quality = info.quality, link = info.hyperlink, noValue = info.hasNoValue,
		classID = classID, subClassID = subClassID,
		isQuest = quest and quest.isQuestItem or false, questID = quest and quest.questID, questActive = quest and quest.isActive,
		isNew = C_NewItems and C_NewItems.IsNewItem and C_NewItems.IsNewItem(bag, slot) or false,
	}
end

---------------------------------------------------------------------------
-- Item buttons
---------------------------------------------------------------------------

-- StzxUI's look on Blizzard's button: no slot art, a cropped icon on a dark
-- square. The quality border, quest mark, new-item glow, junk coin and
-- cooldown swipe stay Blizzard's.
local function Style(button)
	local normal = button.GetNormalTexture and button:GetNormalTexture()
	if normal then normal:SetAlpha(0) end
	local icon = button.icon or button.Icon
	if icon and icon.SetTexCoord then icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
	local back = button:CreateTexture(nil, "BACKGROUND", nil, -8)
	back:SetAllPoints()
	back:SetColorTexture(0, 0, 0, 0.55)
end

local function ButtonFor(bag, slot)
	local key = bag .. ":" .. slot
	local button = buttons[key]
	if not button then
		button = CreateFrame("ItemButton", "StzxUIBagItem" .. (bag + 2) .. "_" .. slot, window.content,
			"ContainerFrameItemButtonTemplate")
		button:SetBagID(bag) -- an attribute: the safe way (see the top of this file)
		button:SetID(slot)
		Style(button)
		buttons[key] = button
	end
	return button
end

local function Call(button, method, ...)
	if button[method] then pcall(button[method], button, ...) end
end

-- Show what's in the slot (item: from ns.ReadSlot, or nil for empty).
local function Paint(button, item)
	if SetItemButtonTexture then SetItemButtonTexture(button, item and item.icon) end
	if SetItemButtonCount then SetItemButtonCount(button, item and item.count or 0) end
	if SetItemButtonDesaturated then SetItemButtonDesaturated(button, item and item.locked or false) end
	if SetItemButtonQuality then pcall(SetItemButtonQuality, button, item and item.quality, item and item.link) end
	Call(button, "UpdateQuestItem", item and item.isQuest, item and item.questID, item and item.questActive)
	Call(button, "UpdateNewItem", item and item.quality)
	Call(button, "UpdateJunkItem", item and item.quality, item and item.noValue)
	-- Cooldowns can be secret in a fight; Blizzard's helper compares them, so out of fights only.
	if not InCombatLockdown() then Call(button, "UpdateCooldown", item ~= nil) end
end

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------

local function Header(i)
	local h = headers[i]
	if not h then
		h = window.content:CreateFontString(nil, "OVERLAY")
		h:SetFont(FONT, 11, "")
		h:SetTextColor(A.r, A.g, A.b)
		headers[i] = h
		local icon = window.content:CreateTexture(nil, "OVERLAY")
		icon:SetSize(ICON_SIZE, ICON_SIZE)
		headerIcons[i] = icon
	end
	return h, headerIcons[i]
end

-- Can the buttons be moved right now? (Blizzard's item buttons aren't
-- protected, but if a client ever makes them so, moving waits for the fight.)
local function CanPlace()
	if not InCombatLockdown() then return true end
	local any = next(buttons)
	return not (any and buttons[any].IsProtected and buttons[any]:IsProtected())
end

function ns.Layout()
	if not window then return end
	if not CanPlace() then
		layoutPending = true
		return
	end
	layoutPending = false
	local db = ns.db()
	local size, columns = db.iconSize, db.columns
	local query = window.search:GetText()
	local opts = { grouped = db.grouped, newFirst = db.newFirst }

	-- Sort the items into sections.
	local bySection, empties = {}, {}
	for _, entry in ipairs(items) do
		if entry.item then
			if ns.Matches(entry.item, query) then
				local key = ns.SectionOf(entry.item, opts)
				bySection[key] = bySection[key] or {}
				table.insert(bySection[key], entry.item)
			end
		else
			empties[#empties + 1] = entry
		end
	end

	for _, button in pairs(buttons) do button:Hide() end
	for i, h in ipairs(headers) do
		h:Hide()
		headerIcons[i]:Hide()
	end

	local y, headerIndex = -4, 0
	local function Place(list)
		for i, item in ipairs(list) do
			local button = ButtonFor(item.bag, item.slot)
			local col, row = (i - 1) % columns, math.floor((i - 1) / columns)
			button:SetSize(size, size)
			button:ClearAllPoints()
			button:SetPoint("TOPLEFT", window.content, "TOPLEFT", PAD + col * (size + GAP), y - row * (size + GAP))
			button:Show()
		end
		local rows = math.ceil(#list / columns)
		y = y - rows * (size + GAP) - SECTION_GAP
	end
	local function Title(text, key)
		headerIndex = headerIndex + 1
		local h, icon = Header(headerIndex)
		local x = PAD
		if HAS_ICON[key] then
			icon:SetTexture(ICONS .. HAS_ICON[key] .. ".png")
			icon:SetVertexColor(A.r, A.g, A.b) -- follows the accent colour
			icon:ClearAllPoints()
			icon:SetPoint("TOPLEFT", window.content, "TOPLEFT", PAD, y + 1)
			icon:Show()
			x = PAD + ICON_SIZE + 4
		end
		h:ClearAllPoints()
		h:SetPoint("TOPLEFT", window.content, "TOPLEFT", x, y)
		h:SetText(text)
		h:Show()
		y = y - HEADER
	end

	window.sellJunk:Hide()
	for _, section in ipairs(ns.SECTIONS) do
		if section.key == "EMPTY" then
			-- One free slot to drop items on, and how many there are. Only
			-- ordinary bags count as space (as on Blizzard's backpack
			-- button); free slots in a quiver, ammo pouch or the keyring
			-- are mentioned on the side.
			local general, special = {}, 0
			for _, e in ipairs(empties) do
				if StzxUI.IsGeneralBag(e.bag) then general[#general + 1] = e
				elseif e.bag ~= KEYRING then special = special + 1 end
			end
			if (#general > 0 or special > 0) and query == "" then
				local text = ("%s (%d)"):format(section.label, #general)
				if special > 0 then text = text .. ("  + %d in quiver / special bags"):format(special) end
				Title(text, section.key)
				if #general > 0 then Place({ { bag = general[1].bag, slot = general[1].slot } }) end
			end
		else
			local list = bySection[section.key]
			if list and #list > 0 then
				table.sort(list, ns.SortItems)
				-- Ungrouped: one list with no heading.
				if db.grouped then Title(("%s (%d)"):format(section.label, #list), section.key) end
				if section.key == "JUNK" and MerchantFrame and MerchantFrame:IsShown() then
					window.sellJunk:ClearAllPoints()
					window.sellJunk:SetPoint("TOPRIGHT", window.content, "TOPRIGHT", -PAD, y + HEADER + 1)
					window.sellJunk:Show()
				end
				Place(list)
			end
		end
	end

	local width = PAD * 2 + columns * (size + GAP) - GAP
	window.content:SetSize(width, -y)
	window:SetSize(math.max(width, 300), TOP + (-y) + BOTTOM)
	window.free:SetText(("%d free"):format(StzxUI.FreeBagSlots()))
end

-- Read every slot again, repaint, lay out.
function ns.Refresh()
	if not (window and window:IsShown()) then return end
	items = {}
	for _, bag in ipairs(ns.BagIDs()) do
		for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
			local item = ns.ReadSlot(bag, slot)
			items[#items + 1] = { bag = bag, slot = slot, item = item }
			Paint(ButtonFor(bag, slot), item)
		end
	end
	window.money:SetText(StzxUI.Money(GetMoney()))
	ns.Layout()
end

-- One slot only (its lock changed, e.g. picked up): repaint it.
function ns.RefreshSlot(bag, slot)
	local button = buttons[bag .. ":" .. (slot or 0)]
	if button and window:IsShown() then Paint(button, ns.ReadSlot(bag, slot)) end
end

function ns.LayoutWaiting() return layoutPending end

---------------------------------------------------------------------------
-- Selling junk (at a vendor): one item every 0.2 s, so the vendor keeps up.
---------------------------------------------------------------------------

function ns.SellJunk()
	local list = {}
	for _, entry in ipairs(items) do
		local item = entry.item
		if item and item.quality == 0 and not item.noValue then list[#list + 1] = item end
	end
	local i = 0
	local function Next()
		i = i + 1
		local item = list[i]
		if not item or not (MerchantFrame and MerchantFrame:IsShown()) then return end
		C_Container.UseContainerItem(item.bag, item.slot)
		C_Timer.After(0.2, Next)
	end
	Next()
	return #list
end

---------------------------------------------------------------------------
-- Building the window
---------------------------------------------------------------------------

function ns.Window() return window end

function ns.BuildWindow()
	local db = ns.db()
	local f = CreateFrame("Frame", "StzxUIBags", UIParent)
	f:SetFrameStrata("HIGH")
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, _, x, y = self:GetPoint()
		ns.db().point = { point, x, y }
	end)
	local p = db.point
	if p then f:SetPoint(p[1], UIParent, p[1], p[2], p[3]) else f:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -80, 120) end
	f:Hide()
	table.insert(UISpecialFrames, "StzxUIBags") -- Esc closes it

	local bg = f:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0.05, 0.06, 0.08, 0.96)
	local line = f:CreateTexture(nil, "BORDER")
	line:SetPoint("TOPLEFT")
	line:SetPoint("TOPRIGHT")
	line:SetHeight(2)
	line:SetColorTexture(A.r, A.g, A.b, 1)

	local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", PAD + 2, -10)
	title:SetText("Bags")
	title:SetTextColor(A.r, A.g, A.b)

	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", 2, 2)
	StzxUI.Skin.CloseButton(close)

	f.search = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
	f.search:SetSize(140, 20)
	f.search:SetPoint("TOPLEFT", PAD + 6, -36)
	f.search:SetAutoFocus(false)
	StzxUI.Skin.EditBox(f.search)
	f.search:SetScript("OnTextChanged", function() ns.Layout() end)
	f.search:SetScript("OnEscapePressed", function(self) self:SetText("") self:ClearFocus() end)

	f.free = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.free:SetPoint("LEFT", f.search, "RIGHT", 12, 0)
	f.money = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.money:SetPoint("TOPRIGHT", -PAD - 26, -14)

	f.cleanUp = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.cleanUp:SetSize(72, 20)
	f.cleanUp:SetPoint("TOPRIGHT", -PAD, -36)
	StzxUI.Skin.StzxButton(f.cleanUp)
	f.cleanUp:SetText("Clean up")
	f.cleanUp:SetScript("OnClick", function()
		if C_Container.SortBags then C_Container.SortBags() end
	end)
	f.cleanUp:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Clean up")
		GameTooltip:AddLine("The game's own sort: stacks items and moves them around your bags.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	f.cleanUp:SetScript("OnLeave", function() GameTooltip:Hide() end)

	f.content = CreateFrame("Frame", nil, f)
	f.content:SetPoint("TOPLEFT", 0, -TOP)
	f.content:SetSize(300, 10)

	f.sellJunk = CreateFrame("Button", nil, f.content, "UIPanelButtonTemplate")
	f.sellJunk:SetSize(72, 16)
	StzxUI.Skin.StzxButton(f.sellJunk)
	f.sellJunk:SetText("Sell junk")
	f.sellJunk:SetScript("OnClick", function()
		local n = ns.SellJunk()
		if n > 0 then StzxUI:Print(("selling %d junk item%s."):format(n, n == 1 and "" or "s")) end
	end)
	f.sellJunk:Hide()

	f:SetScript("OnShow", function()
		ns.Refresh()
		if PlaySound and SOUNDKIT then PlaySound(SOUNDKIT.IG_BACKPACK_OPEN) end
	end)
	f:SetScript("OnHide", function()
		f.search:SetText("")
		f.search:ClearFocus()
		-- Seen now: next time they're not "new" any more (as Blizzard's bags do on closing).
		if C_NewItems and C_NewItems.ClearAll then C_NewItems.ClearAll() end
		if PlaySound and SOUNDKIT then PlaySound(SOUNDKIT.IG_BACKPACK_CLOSE) end
		ns.WindowClosed()
	end)
	window = f
	return f
end
