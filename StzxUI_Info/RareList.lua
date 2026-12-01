-- StzxUI Info: rares (the Rares readout)
--
-- The rares Rare Alerts has found in the zone you're in (StzxUI_Helpers/Rares.lua).
--
--   Readout   "Rares 3"; green when one was seen in the last 5 minutes
--   Hover     the list: name, level, when you last saw it, where you were
--   Click     a small menu, one row per rare:
--               click        target it (marked with a green triangle too, if
--                            "The macro marks it" is on under Rare Alerts)
--               right-click  a map waypoint where you saw it
--
-- Targeting by name needs Blizzard's secure action buttons (rows here, like
-- the travel menu): the game lets addons set those up only out of combat,
-- so the menu opens out of combat and closes when a fight starts. The
-- StzxRares macro does the same job with one key, fights included.

local StzxUI = _G.StzxUI
local Skin = StzxUI.Skin
local Info = StzxUI:GetModule("Info")

local RareList = {}
Info.RareList = RareList

local GREEN, YELLOW, GREY = "|cff7fdf7f", "|cffffd166", "|cff9a9a9a"
local RECENT = 300 -- seconds: "seen just now" in the readout's colour

-- Rare Alerts, when it's loaded and switched on.
local function Rares()
	local module = StzxUI:GetModule("Rares")
	if module and module.enabled then return module end
end
RareList.Rares = Rares

-- This zone's rares (newest first) and the zone's map ID.
function RareList.Current()
	local R = Rares()
	if not R then return {}, nil end
	local mapID = R.CurrentZone()
	return R.List(mapID), mapID
end

function RareList.Text()
	local list = RareList.Current()
	local recent = list[1] and time() - (list[1].seen or 0) < RECENT
	return ("Rares %s%d|r"):format(recent and GREEN or "", #list)
end

local hooked = false
local function Update(frame)
	local R = Rares()
	if R and not hooked then
		hooked = true
		-- Redraw when the list or the zone changes.
		R.OnChange(function()
			if Info.db.showRares then frame.text:SetText(RareList.Text()) end
		end)
	end
	frame.text:SetText(RareList.Text())
end

local function Tooltip(frame)
	local R = Rares()
	if not R then return end
	local list, mapID = RareList.Current()
	GameTooltip:SetOwner(frame, "ANCHOR_BOTTOM", 0, -4)
	GameTooltip:ClearLines()
	GameTooltip:AddLine("Rares in " .. R.ZoneName(mapID), 1, 1, 1)
	if #list == 0 then
		GameTooltip:AddLine("None found here yet.", 0.8, 0.8, 0.8)
	end
	for _, rare in ipairs(list) do
		local left = YELLOW .. rare.name .. "|r" .. (rare.level and (" " .. GREY .. rare.level .. "|r") or "")
			.. (rare.kind == "Rare elite" and (GREY .. " elite|r") or "")
		local right = R.Ago(rare.seen) .. (rare.x and (GREY .. ("  %.0f, %.0f"):format(rare.x * 100, rare.y * 100) .. "|r") or "")
		GameTooltip:AddDoubleLine(left, right, 1, 1, 1, 1, 1, 1)
	end
	if #list > 0 then
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine("Click for a menu: click a rare to target it, right-click for a map waypoint "
			.. "(out of combat). The StzxRares macro does the same with one key.", 0.6, 0.6, 0.6, true)
	end
	GameTooltip:Show()
end

---------------------------------------------------------------------------
-- The menu
---------------------------------------------------------------------------

local ROW_W, ROW_H = 260, 22
local menu, anchorFrame
local rows = {}

-- What a row's click runs (also used by the tests).
function RareList.MacroText(name, mark)
	if mark then
		-- Clear first, so the marker never lands on your old target when the rare isn't near.
		return "/cleartarget\n/targetexact " .. name .. "\n/tm [exists] !4"
	end
	return "/targetexact " .. name
end

local function MakeRow(i)
	-- A secure action button: the game runs the /targetexact line on click.
	local row = CreateFrame("Button", "StzxUIRareButton" .. i, menu, "SecureActionButtonTemplate")
	row:SetSize(ROW_W - 8, ROW_H - 2)
	row:RegisterForClicks("AnyUp")
	-- Act on the release, whatever "cast on key down" says: the menu closes after the click.
	row:SetAttribute("useOnKeyDown", false)
	row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	row.name:SetPoint("LEFT", 6, 0)
	row.name:SetPoint("RIGHT", -70, 0)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.ago = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.ago:SetPoint("RIGHT", -4, 0)
	local hover = row:CreateTexture(nil, "HIGHLIGHT")
	hover:SetAllPoints()
	hover:SetColorTexture(StzxUI.ACCENT.r, StzxUI.ACCENT.g, StzxUI.ACCENT.b, 0.25)
	row:SetScript("PostClick", function(self, button)
		if button == "RightButton" then
			local R = Rares()
			if R and R.SetWaypoint then R.SetWaypoint(self.mapID, self.rare.x, self.rare.y, self.rare.name) end
		end
		if not InCombatLockdown() then menu:Hide() end
	end)
	row:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(self.rare.name, 1, 0.82, 0.25)
		GameTooltip:AddLine("Click: target it, if it's near.", 0.8, 0.8, 0.8)
		if self.rare.x then GameTooltip:AddLine("Right-click: map waypoint where you saw it.", 0.8, 0.8, 0.8) end
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)
	rows[i] = row
	return row
end

local function BuildMenu()
	menu = CreateFrame("Frame", "StzxUIRareMenu", UIParent)
	menu:SetFrameStrata("DIALOG")
	menu:SetClampedToScreen(true)
	menu:EnableMouse(true)
	Skin.Backdrop(menu, { edge = "accent", fill = { 0, 0, 0 }, alpha = 0.92 })
	menu:Hide()
	-- Close when a fight starts (just before the game locks secure frames),
	-- or on a click anywhere else.
	local events = CreateFrame("Frame")
	events:RegisterEvent("PLAYER_REGEN_DISABLED")
	events:RegisterEvent("GLOBAL_MOUSE_DOWN")
	events:SetScript("OnEvent", function(_, event)
		if not menu:IsShown() or InCombatLockdown() then return end
		if event == "GLOBAL_MOUSE_DOWN" and (menu:IsMouseOver() or (anchorFrame and anchorFrame:IsMouseOver())) then return end
		menu:Hide()
	end)
	table.insert(UISpecialFrames, "StzxUIRareMenu") -- Escape closes it
end

function RareList.Open(anchor)
	if InCombatLockdown() then
		StzxUI:Say("the rares menu opens out of combat (the StzxRares macro works in fights).")
		return false
	end
	local R = Rares()
	if not R then return false end
	local list, mapID = RareList.Current()
	if #list == 0 then
		StzxUI:Say(("no rares found in %s yet."):format(R.ZoneName(mapID)))
		return false
	end
	if not menu then BuildMenu() end
	local mark = R.db.macroMark
	for i, rare in ipairs(list) do
		local row = rows[i] or MakeRow(i)
		row.rare, row.mapID = rare, mapID
		-- Left button only: a right-click runs nothing secure (it sets the waypoint in PostClick).
		row:SetAttribute("type1", "macro")
		row:SetAttribute("macrotext1", RareList.MacroText(rare.name, mark))
		row.name:SetText(YELLOW .. rare.name .. "|r" .. (rare.level and (" " .. GREY .. rare.level .. "|r") or ""))
		row.ago:SetText(R.Ago(rare.seen))
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", menu, "TOPLEFT", 4, -4 - (i - 1) * ROW_H)
		row:Show()
	end
	for i = #list + 1, #rows do rows[i]:Hide() end
	menu:SetSize(ROW_W, #list * ROW_H + 8)
	-- Under the readout (above it if there's no room below), placed on the
	-- screen itself: secure frames shouldn't hang off ours.
	anchorFrame = anchor
	local scale = anchor:GetEffectiveScale() / UIParent:GetEffectiveScale()
	local left, bottom, top = (anchor:GetLeft() or 0) * scale, (anchor:GetBottom() or 0) * scale, (anchor:GetTop() or 0) * scale
	menu:ClearAllPoints()
	if bottom - menu:GetHeight() - 4 > 0 then
		menu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, bottom - 4)
	else
		menu:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left, top + 4)
	end
	menu:Show()
	return true
end

function RareList.Toggle(anchor)
	if menu and menu:IsShown() then
		if not InCombatLockdown() then menu:Hide() end
		return
	end
	RareList.Open(anchor)
end

-- Plug into the rares readout.
for _, def in ipairs(Info.READOUTS) do
	if def.id == "rares" then
		def.update = Update
		def.tooltip = Tooltip
		def.available = function() return Rares() ~= nil end
		def.click = function(frame, button)
			if button == "LeftButton" then
				GameTooltip:Hide()
				RareList.Toggle(frame)
			end
		end
	end
end
