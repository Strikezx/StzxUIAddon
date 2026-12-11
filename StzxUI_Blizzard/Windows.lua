-- StzxUI Blizzard Frames: movable windows
--
-- Drag Blizzard's windows (character, spellbook, social, quest log, bank,
-- mail, merchant, trainers, auction house, ...) and StzxUI's own windows
-- wherever you like. They open there again next time.
--
--   Drag           left-drag an empty part of the window (the title or edge;
--                  buttons and lists keep their clicks)
--   Ctrl + wheel   makes the window bigger or smaller
--   Reset          "Put all windows back" in the settings, or /stzx windows reset
--
-- How it works: Blizzard places most windows itself each time one opens
-- or closes (its panel manager: ShowUIPanel / HideUIPanel /
-- UpdateUIPanelPositions). StzxUI lets that happen, then puts back any
-- window you've moved. Windows that load later (auction house, trainers,
-- talents, ...) are picked up as they load.
--
-- Positions are kept for the whole account (StzxUIWindowsDB) as screen
-- spots, so they survive UI-scale changes.
--
-- Combat: some Blizzard windows are protected. Those can't be moved or
-- resized in a fight (the game blocks it); they're put in place once it
-- ends. Unprotected windows move any time. The world map is left alone (it
-- has its own sizes, and OpenMap may replace it).

local ADDON_NAME = ...
local StzxUI = _G.StzxUI

local Windows = StzxUI:NewModule("Windows", ADDON_NAME, {
	drag = true,        -- drag Blizzard's windows
	shiftDrag = false,  -- ...only while Shift is held
	remember = true,    -- open where you left them (off: back to Blizzard's spot when closed)
	wheelScale = true,  -- Ctrl + mouse wheel resizes
}, {
	title = "Moving Windows",
	description = "Drag Blizzard's and StzxUI's windows anywhere; they reopen there. Ctrl + wheel scales them.",
})

-- Windows that can be moved, if the game has them (names from Blizzard's
-- source for Forever; ones a client doesn't have are skipped).
Windows.NAMES = {
	-- character and spells
	"CharacterFrame", "PlayerSpellsFrame", "SpellBookFrame", "PlayerTalentFrame", "TalentFrame", "InspectFrame",
	"DressUpFrame", "ItemSocketingFrame", "AchievementFrame", "CollectionsJournal", "EncounterJournal",
	-- social and groups
	"SocialUIFrame", "FriendsFrame", "CommunitiesFrame", "GuildFrame", "ChannelFrame", "RaidParentFrame",
	"PVEFrame", "LFGParentFrame", "PVPUIFrame", "PVPFrame", "BattlefieldFrame",
	-- quests and NPCs
	"QuestLogFrame", "QuestLogPopupDetailFrame", "QuestFrame", "GossipFrame", "ItemTextFrame",
	"MerchantFrame", "ClassTrainerFrame", "TaxiFrame", "TabardFrame", "PetitionFrame", "GuildRegistrarFrame",
	"StableFrame", "PetStableFrame",
	-- trade, mail, bank, auction
	"TradeFrame", "MailFrame", "OpenMailFrame", "BankFrame", "GuildBankFrame", "AuctionHouseFrame", "AuctionFrame",
	"ProfessionsFrame", "TradeSkillFrame", "CraftFrame",
	-- system
	"SettingsPanel", "AddonList", "MacroFrame", "HelpFrame", "ChatConfigFrame", "ColorPickerFrame",
	"TimeManagerFrame", "CalendarFrame", "LegacySystemFrame",
	-- StzxUI's own
	"StzxUIOptions", "StzxUIItems", "StzxUIRunsWindow",
}

local MIN_SCALE, MAX_SCALE, STEP = 0.5, 1.6, 0.05

local tracked = {}   -- frame name -> frame
local original = {}  -- frame name -> the scale it had before StzxUI touched it
local pending = {}   -- frame name -> true: protected, waiting for the fight to end
local moving = setmetatable({}, { __mode = "k" }) -- windows being dragged (kept here, not on Blizzard's frames)
local warned = false

local function Store()
	StzxUIWindowsDB = StzxUIWindowsDB or {}
	StzxUIWindowsDB.positions = StzxUIWindowsDB.positions or {}
	return StzxUIWindowsDB.positions
end
Windows.Store = Store

-- The game refuses to move a protected window in a fight.
local function Locked(frame)
	return InCombatLockdown() and frame:IsProtected()
end

-- Where a window is now, as a spot on the screen: left, top (screen units).
local function ScreenSpot(frame)
	local left, top = frame:GetLeft(), frame:GetTop()
	if not left or not top then return nil end
	local scale = frame:GetEffectiveScale()
	return left * scale, top * scale
end

-- Put a moved window back where you left it (nothing for windows not moved).
function Windows.Apply(frame)
	local name = frame:GetName()
	local spot = name and Store()[name]
	if not spot then return false end
	if Locked(frame) then
		pending[name] = true
		return false
	end
	if spot.scale and frame:GetScale() ~= spot.scale then frame:SetScale(spot.scale) end
	local scale = frame:GetEffectiveScale()
	frame:ClearAllPoints()
	frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", spot.x / scale, spot.y / scale)
	return true
end

-- Every open, moved window (after Blizzard's panel manager has had its turn).
function Windows.ApplyAll()
	for _, frame in pairs(tracked) do
		if frame:IsShown() then Windows.Apply(frame) end
	end
end

local function Save(frame)
	local x, y = ScreenSpot(frame)
	if not x then return end
	local spot = Store()[frame:GetName()] or {}
	spot.x, spot.y = x, y
	Store()[frame:GetName()] = spot
end

-- Ctrl + mouse wheel: bigger or smaller, keeping the top-left corner put.
function Windows.Resize(frame, delta)
	if Locked(frame) then return false end
	local name = frame:GetName()
	local x, y = ScreenSpot(frame)
	local scale = math.floor((frame:GetScale() + delta * STEP) * 100 + 0.5) / 100
	scale = math.max(MIN_SCALE, math.min(MAX_SCALE, scale))
	frame:SetScale(scale)
	local spot = Store()[name] or {}
	spot.scale = scale
	if x then spot.x, spot.y = x, y end
	Store()[name] = spot
	Windows.Apply(frame)
	return true
end

local function StartDrag(frame)
	if not Windows.db.drag or (Windows.db.shiftDrag and not IsShiftKeyDown()) then return end
	if Locked(frame) then
		if not warned then
			warned = true
			StzxUI:Say("this window can't be moved in a fight (the game locks it). Try again after.")
		end
		return
	end
	frame:StartMoving()
	moving[frame] = true
end

local function StopDrag(frame)
	if not moving[frame] then return end
	moving[frame] = nil
	frame:StopMovingOrSizing()
	-- StzxUI keeps the spot itself; don't let the game's layout cache fight it.
	if frame.SetUserPlaced and frame:IsMovable() then frame:SetUserPlaced(false) end
	Save(frame)
end

-- Make one window movable (once, out of combat for protected ones).
function Windows.Setup(name)
	local frame = _G[name]
	if tracked[name] and tracked[name] == frame then return true end
	if type(frame) ~= "table" or not frame.GetObjectType then return false end
	if Locked(frame) then
		pending[name] = true
		return false
	end
	tracked[name] = frame
	original[name] = frame:GetScale()
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:HookScript("OnDragStart", StartDrag)
	frame:HookScript("OnDragStop", StopDrag)
	frame:EnableMouseWheel(true)
	frame:HookScript("OnMouseWheel", function(self, delta)
		if Windows.db.wheelScale and IsControlKeyDown() then Windows.Resize(self, delta) end
	end)
	frame:HookScript("OnShow", Windows.Apply)
	frame:HookScript("OnHide", function(self)
		if moving[self] then StopDrag(self) end
		-- "Remember" off: closed windows go back to Blizzard's spot next time.
		if not Windows.db.remember and Store()[name] then
			Store()[name] = nil
			if not Locked(self) and original[name] then self:SetScale(original[name]) end
		end
	end)
	if frame:IsShown() then Windows.Apply(frame) end
	return true
end

-- Look for windows that exist now (at login, and as Blizzard loads more).
function Windows.Scan()
	if not Windows.db.drag then return end
	for _, name in ipairs(Windows.NAMES) do Windows.Setup(name) end
end

-- Forget every spot and size; open windows go back to Blizzard's places.
function Windows.Reset()
	local positions = Store()
	for name in pairs(positions) do positions[name] = nil end
	for name, frame in pairs(tracked) do
		if not Locked(frame) and original[name] and frame:GetScale() ~= original[name] then frame:SetScale(original[name]) end
	end
	-- Let Blizzard place the open ones again.
	if UpdateUIPanelPositions then UpdateUIPanelPositions() end
end

StzxUI.slashCommands.windows = {
	help = "windows reset: put every moved window back in Blizzard's place",
	run = function(rest)
		if (rest or ""):lower() == "reset" then
			Windows.Reset()
			StzxUI:Say("all windows are back in their usual places.")
		else
			StzxUI:Say("drag a window to move it, Ctrl + mouse wheel to resize. /stzx windows reset puts them all back.")
		end
	end,
}

function Windows:OnInitialize()
	Store()
	local page = StzxUI:AddSettingsPage("Moving Frames", -- shared: move mode and Blizzard frames follow
		"Drag Blizzard's windows, place StzxUI's frames, and move Blizzard frames Edit Mode can't.")
	StzxUI:AddHeader(page, "Windows",
		"Character, spellbook, quest log, bank, mail, merchants, trainers, auction house and more, plus "
		.. "StzxUI's windows. Drag the title or an empty edge. Windows locked in combat move after it.", "Windows")
	local drag = StzxUI:AddCheckbox(page, self, "drag", "Draggable windows",
		"Drag Blizzard's windows anywhere. Turning this off needs a reload.",
		function() if Windows.db.drag then Windows.Scan() else StzxUI:AskReload("Windows stop being draggable after a reload.") end end)
	StzxUI:Sub(page, drag)
	StzxUI:AddCheckbox(page, self, "shiftDrag", "Hold Shift to drag",
		"Only drag while Shift is held, so stray drags never move a window.")
	StzxUI:AddCheckbox(page, self, "remember", "Remember positions",
		"Windows reopen where you left them. Off: back to Blizzard's spot on close.")
	StzxUI:AddCheckbox(page, self, "wheelScale", "Ctrl + wheel to scale",
		"Ctrl + mouse wheel over an empty part of a window resizes it.")
	StzxUI:EndSub(page)
	StzxUI:AddButton(page, "Reset windows", "Reset", function()
		Windows.Reset()
		StzxUI:Say("all windows are back in their usual places.")
	end, "Forget every window's position and size. Same as /stzx windows reset.")
end

function Windows:OnEnable()
	Windows.Scan()
	-- After Blizzard places its windows (opening or closing one moves the
	-- others), put the moved ones back.
	for _, fn in ipairs({ "ShowUIPanel", "HideUIPanel", "UpdateUIPanelPositions" }) do
		if _G[fn] then hooksecurefunc(fn, Windows.ApplyAll) end
	end
	local events = CreateFrame("Frame")
	events:RegisterEvent("ADDON_LOADED")
	events:RegisterEvent("PLAYER_REGEN_ENABLED")
	events:SetScript("OnEvent", function(_, event)
		if event == "ADDON_LOADED" then
			Windows.Scan()
		else
			-- The fight's over: set up and place the windows that were locked.
			for name in pairs(pending) do
				pending[name] = nil
				if Windows.Setup(name) then
					local frame = tracked[name]
					if frame:IsShown() then Windows.Apply(frame) end
				end
			end
		end
	end)
end
