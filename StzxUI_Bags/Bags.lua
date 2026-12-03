-- StzxUI Bags: the module
--
-- Replaces Blizzard's bags with StzxUI's one-window bags (Window.lua).
--
-- How it takes over without touching Blizzard's secure code:
--   * Blizzard's bag windows (the combined bag and ContainerFrame1-13) are
--     moved into a hidden parent once, out of combat, so they never show.
--     Blizzard still opens and closes them as usual behind the scenes.
--   * After each of Blizzard's bag functions runs (B, the backpack button,
--     opening a vendor or mailbox, Esc ...), StzxUI looks whether Blizzard
--     now has the backpack open, and opens or closes its own window to match.
--   * Closing StzxUI's window (X or Esc) closes Blizzard's too, so both agree.
-- Switching the Bags section off (Sections page) brings Blizzard's bags back
-- after a reload.
--
-- Settings: StzxUI > Frames > Bags.

local ADDON_NAME, ns = ...
local StzxUI = _G.StzxUI

local Bags = StzxUI:NewModule("Bags", ADDON_NAME, {
	columns = 10,     -- items per row
	iconSize = 36,
	grouped = true,   -- sections (gear, quest items ...); off: one list
	newFirst = true,  -- new items in a section of their own at the top
	point = nil,      -- where the window was dragged to
}, {
	title = "Bags",
	description = "One bag window in StzxUI's look with your items in sections (gear, quest items, consumables, "
		.. "junk ...), search, clean up and sell junk. Replaces Blizzard's bags.",
})

function ns.db() return Bags.db end

---------------------------------------------------------------------------
-- Blizzard's bags: hidden, but still opened and closed by the game
---------------------------------------------------------------------------

local hiddenParent
local function HideBlizzardBags()
	if InCombatLockdown() then return false end
	hiddenParent = hiddenParent or CreateFrame("Frame")
	hiddenParent:Hide()
	local frames = { ContainerFrameCombinedBags }
	for i = 1, NUM_CONTAINER_FRAMES or 13 do frames[#frames + 1] = _G["ContainerFrame" .. i] end
	for _, frame in ipairs(frames) do
		if frame and frame.SetParent then frame:SetParent(hiddenParent) end
	end
	return true
end

-- Is Blizzard's backpack open (behind the scenes)?
local function BlizzardOpen()
	return IsBagOpen and IsBagOpen(0) and true or false
end

local syncing = false
-- Match StzxUI's window to Blizzard's open / closed state.
local function Sync()
	local window = ns.Window()
	if not window or syncing then return end
	syncing = true
	if BlizzardOpen() then
		if not window:IsShown() then window:Show() end
	elseif window:IsShown() then
		window:Hide()
	end
	syncing = false
end

-- StzxUI's window was closed (X, Esc): close Blizzard's too.
function ns.WindowClosed()
	if syncing then return end
	if BlizzardOpen() and CloseAllBags then
		syncing = true
		CloseAllBags()
		syncing = false
	end
end

local HOOKS = { "ToggleAllBags", "OpenAllBags", "CloseAllBags", "ToggleBackpack", "OpenBackpack",
	"CloseBackpack", "ToggleBag", "OpenBag", "CloseBag" }

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------

local function Relayout() ns.Layout() end

function Bags:OnInitialize()
	local page = StzxUI:AddSettingsPage("Bags")
	StzxUI:AddHeader(page, "Bags",
		"Your bags in one window, sorted into sections. Clicking, right-click to use, dragging and tooltips "
		.. "work as in Blizzard's bags. Switch this section off on the Sections page to get Blizzard's bags back.")
	StzxUI:AddButton(page, "Open my bags", "Open", function() if ToggleAllBags then ToggleAllBags() end end,
		"The same as pressing B.")
	StzxUI:AddSlider(page, self, "columns", "Items per row", nil, 6, 20, 1, nil, Relayout)
	StzxUI:AddSlider(page, self, "iconSize", "Icon size", nil, 28, 44, 2,
		function(value) return ("%d px"):format(value) end, Relayout)
	StzxUI:AddCheckbox(page, self, "grouped", "Sort into sections",
		"Gear, quest items, consumables, trade goods, recipes, bags, keys, other and junk, each under its own "
		.. "heading. Off: one list, best items first.", Relayout)
	StzxUI:AddCheckbox(page, self, "newFirst", "New items first",
		"Items you just got sit in a \"New items\" section at the top until you close your bags.", Relayout)
end

---------------------------------------------------------------------------
-- Module
---------------------------------------------------------------------------

local function Start()
	ns.BuildWindow()
	HideBlizzardBags()
	for _, name in ipairs(HOOKS) do
		if type(_G[name]) == "function" then hooksecurefunc(name, Sync) end
	end

	local events = CreateFrame("Frame")
	for _, event in ipairs({ "BAG_UPDATE_DELAYED", "ITEM_LOCK_CHANGED", "BAG_UPDATE_COOLDOWN", "PLAYER_MONEY",
		"MERCHANT_SHOW", "MERCHANT_CLOSED", "QUEST_ACCEPTED", "QUEST_REMOVED", "BAG_NEW_ITEMS_UPDATED",
		"PLAYER_REGEN_ENABLED" }) do
		events:RegisterEvent(event)
	end
	events:SetScript("OnEvent", function(_, event, a, b)
		if event == "ITEM_LOCK_CHANGED" then
			if a and b then ns.RefreshSlot(a, b) end
		elseif event == "PLAYER_MONEY" then
			local window = ns.Window()
			if window:IsShown() then window.money:SetText(StzxUI.Money(GetMoney())) end
		elseif event == "PLAYER_REGEN_ENABLED" then
			if ns.LayoutWaiting() then ns.Layout() end
		else
			ns.Refresh() -- only does anything while the window is open
		end
	end)
	StzxUI.slashCommands.bags = {
		help = "open or close your bags",
		run = function() if ToggleAllBags then ToggleAllBags() end end,
	}
end

function Bags:OnEnable()
	if InCombatLockdown() then
		-- Blizzard's bag windows are moved out of the way only out of combat.
		local waiter = CreateFrame("Frame")
		waiter:RegisterEvent("PLAYER_REGEN_ENABLED")
		waiter:SetScript("OnEvent", function()
			waiter:UnregisterAllEvents()
			Start()
		end)
		return
	end
	Start()
end
