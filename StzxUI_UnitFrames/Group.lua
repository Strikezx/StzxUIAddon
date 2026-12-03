-- StzxUI Unit Frames: party and raid frames
--
-- Each group member gets a small "cell":
--
--     party (a row)                        raid (a grid cell)
--     [Name Surname ........ 76%] ▪▪▪      [  Name   ]
--     [=========== power ========]         [   76%  ▪]
--
-- How it works:
--   * Blizzard's secure group header (SecurePartyHeaderTemplate /
--     SecureRaidGroupHeaderTemplate) decides who goes in which button and
--     handles clicks in combat. Left-click targets, right-click opens the menu.
--   * All buttons are made up front, out of combat (5 for party, 40 for raid),
--     so the header never has to create a secure frame mid-fight.
--   * Everything drawn sits on an ordinary child frame ("art") and only ever
--     shows values. Health, range and target checks can be secret in combat:
--     they go straight into bars, text and SetAlphaFromBoolean, never into
--     comparisons.
--   * Debuffs: a row the game fills in (StzxUI.AuraRows, like the nameplates
--     and unit frames), so they keep updating in fights. Without aura
--     containers on the client, StzxUI reads them itself (and keeps the last
--     icons through a fight). The same container has a one-aura "dispel"
--     slot: an edge round the cell, tinted by the game in the debuff's type
--     colour, shown only while the member has a debuff you can remove.
--   * Incoming heals and shields: HealPrediction.lua.
--   * Healing clicks: click-casting (mouse buttons with Shift / Ctrl / Alt)
--     and hover casting (keys, while the mouse is over a member), both set
--     as secure attributes on the buttons; see the Click-casting section.

local _, ns = ...
local StzxUI = _G.StzxUI
local Plain = StzxUI.Plain
local Style = ns.Style
local A = StzxUI.ACCENT
local AuraRows = StzxUI.AuraRows

local RANGE_EVERY = 0.5        -- seconds between range checks
local OUT_OF_RANGE_ALPHA = 0.4
local LEADER_ICON = "Interface\\GroupFrame\\UI-Group-LeaderIcon"
local MARKER_ICONS = "Interface\\TargetingFrame\\UI-RaidTargetingIcons"

-- How many buttons each header makes up front.
local BUTTONS = { party = 5, raid = 40 }

local byUnit = {}    -- unit token -> { [button] = true }
local headers = {}   -- kind -> header

---------------------------------------------------------------------------
-- Debuffs the game fills in (one row per button)
---------------------------------------------------------------------------

local function DebuffFilter(settings)
	-- "RAID" asks the game for debuffs you can remove.
	return settings.onlyDispellable and "HARMFUL|RAID" or "HARMFUL"
end

-- Raid cells: inside the bottom-right corner, growing left. Party rows: to
-- the right of the frame, growing right.
local function ApplyDebuffRow(button)
	local row, s = button.auraRow, button.settings
	local raid = button.kind == "raid"
	local F = AnchorUtil.FlowDirection
	row:ClearAllPoints()
	if raid then
		row:SetPoint("BOTTOMRIGHT", button.health, "BOTTOMRIGHT", -2, 2)
		row:SetFlowLayoutAnchorPoint("BOTTOMRIGHT")
		row:SetFlowLayoutGrowthDirection(F.Left, F.Up)
	else
		row:SetPoint("LEFT", button, "RIGHT", 4, 0)
		row:SetFlowLayoutAnchorPoint("TOPLEFT")
		row:SetFlowLayoutGrowthDirection(F.Right, F.Down)
	end
	row:SetAuraGroupFilterString("debuffs", DebuffFilter(s))
	row:SetAuraGroupMaxFrameCount("debuffs", s.maxDebuffs)
	row:SetAuraGroupLayout("debuffs", { elementSpacing = raid and 1 or 2 })
	row:SetAuraGroupEnabled("debuffs", s.showDebuffs and true or false)
	if button.dispelSlot then row:SetAuraSlotEnabled("dispel", s.dispelBorder and true or false) end
	AuraRows.Resize(button.auraSet, s.debuffSize) -- waits for the fight to end if need be
end

-- Whether the row has anything to do for this button's settings.
local function RowWanted(button)
	local s = button.settings
	return s.showDebuffs or (s.dispelBorder and button.dispelSlot ~= nil)
end

-- The dispel slot's button: no icon, just a 2-pixel edge round the cell that
-- the game tints by debuff type. It never takes the mouse (clicks go to the cell).
local EDGE = 2
local function DressDispelEdge(slot, cell)
	slot:EnableMouse(false)
	slot:ClearAllPoints()
	slot:SetAllPoints(cell)
	local edges = {}
	for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
		local t = slot:CreateTexture(nil, "OVERLAY", nil, 7)
		t:SetColorTexture(1, 1, 1, 1)
		if side == "TOP" or side == "BOTTOM" then
			t:SetPoint(side .. "LEFT")
			t:SetPoint(side .. "RIGHT")
			t:SetHeight(EDGE)
		else
			t:SetPoint("TOP" .. side)
			t:SetPoint("BOTTOM" .. side)
			t:SetWidth(EDGE)
		end
		edges[#edges + 1] = t
		slot:AddDispelTypeTexture(t, {
			style = Enum.CustomAuraButtonDispelTypeTextureStyle.PreserveAsset,
			showWhenHarmful = true,
			showWithoutDispelType = false,
		})
	end
	return edges
end

local function RowSignature(button)
	local s = button.settings
	return table.concat({ tostring(s.showDebuffs), tostring(s.dispelBorder), DebuffFilter(s), s.maxDebuffs,
		s.debuffSize, button.kind }, "|")
end

-- Settings into the row (only when one changed), and the button's unit.
local function SyncDebuffRow(button)
	local row = button.auraRow
	local signature = RowSignature(button)
	if signature ~= row.stzxSignature then
		local ok, err = pcall(ApplyDebuffRow, button)
		if not ok then StzxUI:Say("group debuff row: " .. tostring(err)) end
		row.stzxSignature = signature
	end
	local on = button.unit and RowWanted(button)
	if on then
		-- A new unit, or the same "party1" now meaning someone else (someone
		-- left the group), or we can't tell (GUID secret): show their debuffs.
		local guid = Plain(UnitGUID(button.unit))
		if row.stzxUnit ~= button.unit or guid == nil or guid ~= row.stzxGUID then
			row.stzxUnit, row.stzxGUID = button.unit, guid
			row:SetUnit(button.unit)
			row:UpdateAllAuras()
		end
		row:SetEnabled(true)
		row:Show()
	else
		row.stzxUnit, row.stzxGUID = nil, nil -- whoever comes next gets a fresh look
		row:SetEnabled(false)
		row:Hide()
	end
end

local function CreateDebuffRow(button)
	local s = button.settings
	local row = AuraRows.Create(button.art)
	button.auraSet = {}
	row:AddAuraGroup("debuffs", DebuffFilter(s), {
		maxFrameCount = s.maxDebuffs,
		initializeFrame = function(icon)
			AuraRows.Dress(icon, {
				size = button.settings.debuffSize,
				set = button.auraSet,
				mouse = true,        -- hover: the debuff's tooltip
				passClicks = true,   -- a click still targets / click-casts the member
				tooltipAnchor = "ANCHOR_BOTTOMRIGHT",
			})
		end,
		layout = { elementSpacing = button.kind == "raid" and 1 or 2 },
	})
	-- "HARMFUL|RAID": a debuff you can remove. Optional: if this client's
	-- containers can't make the slot, the debuff icons still work.
	local ok, slot = pcall(row.AddAuraSlot, row, "dispel", "HARMFUL|RAID", {
		initializeFrame = function(frame) DressDispelEdge(frame, button) end,
	})
	if ok and slot then button.dispelSlot = slot end
	button.auraRow = row
	SyncDebuffRow(button)
end

---------------------------------------------------------------------------
-- Drawing one button
---------------------------------------------------------------------------

-- Debuffs: the game-filled row, or (fallback) StzxUI reads them itself.
local function UpdateDebuffs(button)
	if button.auraRow then
		SyncDebuffRow(button) -- the game keeps the icons up to date
		return
	end
	local settings, unit = button.settings, button.unit
	local icons = button.debuffs
	local used = 0
	if settings.showDebuffs then
		local list, refused = ns.GetAuras(unit, DebuffFilter(settings), settings.maxDebuffs)
		-- In a fight the game says no: keep what's shown (same person).
		if StzxUI.Auras.Keeping(button, unit, refused) then return end
		for _, aura in ipairs(list) do
			if used >= settings.maxDebuffs or not icons[used + 1] then break end
			used = used + 1
			ns.SetAuraButton(icons[used], unit, aura, true)
		end
	end
	for i = used + 1, #icons do icons[i]:Hide() end
end

-- Highlight around the button of whoever you're targeting.
local function UpdateTarget(button)
	local isTarget = UnitIsUnit(button.unit, "target")
	if issecretvalue and issecretvalue(isTarget) then
		button.highlight:Show()
		button.highlight:SetAlphaFromBoolean(isTarget, 1, 0)
	else
		button.highlight:SetAlpha(1)
		button.highlight:SetShown(isTarget and true or false)
	end
end

local function UpdateIcons(button)
	local unit = button.unit
	button.leader:SetShown(Plain(UnitIsGroupLeader(unit)) == true)
	-- Raid markers are secret in combat; they catch up when it ends.
	local index = Plain(GetRaidTargetIndex(unit))
	if index and SetRaidTargetIconTexture then
		SetRaidTargetIconTexture(button.marker, index)
		button.marker:Show()
	else
		button.marker:Hide()
	end
end

-- Fade members who are too far away to heal.
local function UpdateRange(button)
	local art = button.art
	if not button.settings.rangeFade or button.unit == "player" then
		art:SetAlpha(1)
		return
	end
	local inRange, checked = UnitInRange(button.unit)
	if issecretvalue and issecretvalue(inRange) then
		art:SetAlphaFromBoolean(inRange, 1, OUT_OF_RANGE_ALPHA)
	elseif checked and not inRange then
		art:SetAlpha(OUT_OF_RANGE_ALPHA)
	else
		art:SetAlpha(1)
	end
end

local function UpdateButton(button)
	if not button.unit or not Plain(UnitExists(button.unit)) then return end
	ns.UpdateName(button)
	ns.UpdateHealth(button)
	ns.UpdateHealPrediction(button)
	if button.settings.powerHeight > 0 then ns.UpdatePower(button) end
	UpdateDebuffs(button)
	UpdateTarget(button)
	UpdateIcons(button)
	UpdateRange(button)
end
ns.UpdateGroupButton = UpdateButton

---------------------------------------------------------------------------
-- Layout of one button (size and settings can change, so this re-runs)
---------------------------------------------------------------------------

local function LayoutButton(button)
	local s = button.settings
	local raid = button.kind == "raid"
	local powerHeight = s.powerHeight

	button.health:ClearAllPoints()
	button.health:SetPoint("TOPLEFT")
	button.health:SetPoint("TOPRIGHT")
	button.health:SetPoint("BOTTOM", 0, powerHeight > 0 and (powerHeight + 1) or 0)
	button.power:SetHeight(math.max(powerHeight, 1))
	button.power:SetShown(powerHeight > 0)

	button.nameText:ClearAllPoints()
	button.healthText:ClearAllPoints()
	if raid then
		-- Grid cell: name on top, health text under it, both centred.
		button.nameText:SetPoint("TOP", button.health, "TOP", 0, -3)
		button.nameText:SetJustifyH("CENTER")
		button.healthText:SetPoint("BOTTOM", button.health, "BOTTOM", 0, 3)
	else
		-- Party row: name on the left, health text on the right.
		button.nameText:SetPoint("LEFT", button.health, "LEFT", 5, 0)
		button.nameText:SetJustifyH("LEFT")
		button.healthText:SetPoint("RIGHT", button.health, "RIGHT", -5, 0)
	end
	button.nameText:SetWidth(s.width - (raid and 6 or 50))

	-- Debuffs: inside the bottom-right corner for raid cells, to the right
	-- of the frame for party rows. Make more icons if the setting went up.
	for i = #button.debuffs + 1, s.maxDebuffs do
		button.debuffs[i] = ns.CreateAuraButton(button.art)
		button.debuffs[i]:Hide()
	end
	local size = s.debuffSize
	for i, icon in ipairs(button.debuffs) do
		ns.SizeAuraButton(icon, size)
		icon:ClearAllPoints()
		if raid then
			icon:SetPoint("BOTTOMRIGHT", button.health, "BOTTOMRIGHT", -2 - (i - 1) * (size + 1), 2)
		else
			icon:SetPoint("LEFT", button, "RIGHT", 4 + (i - 1) * (size + 2), 0)
		end
	end
	if button.auraRow then SyncDebuffRow(button) end -- the game-filled row follows the settings
end

-- Turns one of the header's secure buttons into a StzxUI cell. `preview`:
-- an ordinary frame drawn the same way for test frames (no clicks, no unit).
local function StyleButton(button, header, preview)
	button.kind, button.settings = header.kind, header.settings
	button.dims = { width = header.settings.width }
	if not preview then button:RegisterForClicks("AnyUp") end

	-- All the drawing hangs off "art" so range fading never touches the
	-- secure button itself.
	local art = CreateFrame("Frame", nil, button)
	art:SetAllPoints()
	Style.Panel(art)
	button.art = art

	button.health = Style.Bar(art, 10)
	ns.CreateHealPrediction(button) -- incoming heals and shields (HealPrediction.lua)
	button.power = Style.Bar(art, 4)
	button.power:SetPoint("BOTTOMLEFT")
	button.power:SetPoint("BOTTOMRIGHT")

	local text = CreateFrame("Frame", nil, art) -- keeps text above the bars
	text:SetAllPoints()
	text:SetFrameLevel(button.health:GetFrameLevel() + 2)
	button.nameText = Style.Text(text, header.kind == "raid" and 10 or 12)
	button.healthText = Style.Text(text, header.kind == "raid" and 10 or 11)
	button.powerText = Style.Text(text, 8) -- unused on group cells, kept for UpdatePower

	-- Target highlight: a 2-pixel accent border just outside the cell.
	local highlight = CreateFrame("Frame", nil, art)
	highlight:SetPoint("TOPLEFT", -2, 2)
	highlight:SetPoint("BOTTOMRIGHT", 2, -2)
	highlight:SetFrameLevel(text:GetFrameLevel() + 1)
	for _, edge in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" },
		{ "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
		local line = highlight:CreateTexture(nil, "OVERLAY")
		line:SetColorTexture(A.r, A.g, A.b, 1)
		line:SetPoint(edge[1])
		line:SetPoint(edge[2])
		if edge[1] == "TOPLEFT" and edge[2] == "BOTTOMLEFT" or edge[1] == "TOPRIGHT" then
			line:SetWidth(2)
		else
			line:SetHeight(2)
		end
	end
	highlight:Hide()
	button.highlight = highlight

	button.leader = text:CreateTexture(nil, "OVERLAY")
	button.leader:SetTexture(LEADER_ICON)
	button.leader:SetSize(12, 12)
	button.leader:SetPoint("TOPLEFT", -3, 5)
	button.leader:Hide()

	button.marker = text:CreateTexture(nil, "OVERLAY")
	button.marker:SetTexture(MARKER_ICONS)
	button.marker:SetSize(14, 14)
	button.marker:SetPoint("TOP", 0, 6)
	button.marker:Hide()

	button.debuffs = {}
	if preview then
		LayoutButton(button)
		return
	end

	button:HookScript("OnEnter", function(self)
		if not self.unit then return end
		GameTooltip_SetDefaultAnchor(GameTooltip, self)
		GameTooltip:SetUnit(self.unit)
		GameTooltip:Show()
	end)
	button:HookScript("OnLeave", function() GameTooltip:Hide() end)

	-- Debuffs the game fills in, when the client can (else StzxUI reads them).
	if AuraRows.Available() then
		local ok, err = pcall(CreateDebuffRow, button)
		if not ok then
			button.auraRow = nil
			AuraRows.Disable()
			StzxUI:Say("group debuff rows the game fills in unavailable (" .. tostring(err) .. "); StzxUI reads them itself.")
		end
	end

	-- The header hands each button its unit through the "unit" attribute.
	button:HookScript("OnAttributeChanged", function(self, name, value)
		if name ~= "unit" then return end
		if self.unit and byUnit[self.unit] then byUnit[self.unit][self] = nil end
		self.unit = value
		StzxUI.Auras.UnitChanged(self) -- a different member: kept debuff icons go (fallback)
		if self.auraRow then SyncDebuffRow(self) end -- the row follows the new member
		if value then
			byUnit[value] = byUnit[value] or {}
			byUnit[value][self] = true
			UpdateButton(self)
		end
	end)
	button.stzxStyled = true
	LayoutButton(button)
end

---------------------------------------------------------------------------
-- Headers
---------------------------------------------------------------------------

-- Header attributes for each growth direction. Offsets in the secure
-- header are signed: negative y goes down, positive x goes right.
local function Growth(direction, spacing)
	if direction == "UP" then return "BOTTOM", 0, spacing end
	if direction == "RIGHT" then return "LEFT", spacing, 0 end
	if direction == "LEFT" then return "RIGHT", -spacing, 0 end
	return "TOP", 0, -spacing -- "DOWN"
end

-- Where the header sits inside its mover box, so it grows away from it.
local CORNER = { DOWN = "TOPLEFT", RIGHT = "TOPLEFT", UP = "BOTTOMLEFT", LEFT = "TOPRIGHT" }

-- The size of the mover box: room for a full party / raid.
function ns.GroupAreaSize(kind, s)
	local across, down
	if kind == "party" then
		local count = s.showPlayer and 5 or 4
		if s.growth == "LEFT" or s.growth == "RIGHT" then across, down = count, 1 else across, down = 1, count end
	elseif s.groupsAcross then
		across, down = 8, 5 -- each group a column
	else
		across, down = 5, 8 -- each group a row
	end
	return across * s.width + (across - 1) * s.spacing, down * s.height + (down - 1) * s.spacing
end

-- Click-casting (bindings chosen on the Party & Raid page): the secure
-- attributes for each slot, e.g. shift-type1 = "spell", shift-spell1 = "Flash
-- Heal". An empty slot clears them, so plain *type1 (target) applies again.
function ns.ClickCastAttributes()
	local list = {}
	local db = ns.clickCastDB or {}
	for _, slot in ipairs(ns.CLICK_SLOTS or {}) do
		local spell = db[slot.key]
		local typeKey, spellKey = slot.prefix .. "type" .. slot.button, slot.prefix .. "spell" .. slot.button
		if spell and spell ~= "" then
			list[#list + 1] = { typeKey, "spell" }
			list[#list + 1] = { spellKey, spell }
		else
			list[#list + 1] = { typeKey, nil }
			list[#list + 1] = { spellKey, nil }
		end
	end
	return list
end

-- Hover casting (keys chosen on the Party & Raid page). Each key slot is a
-- made-up mouse button, "hoverA" / "hoverB": the spell attributes are e.g.
-- type-hoverA = "spell", shift-spell-hoverA = "Rejuvenation" (Blizzard's
-- secure buttons turn button "hoverA" into the suffix "-hoverA"). The keys to
-- bind while the mouse is over a member go in stzx-hk1..8 (key, e.g.
-- "SHIFT-1") and stzx-hb1..8 (which made-up button it clicks). Only keys
-- with a spell are bound, so an unused Shift+1 keeps its normal job.
local HOVER_BINDS = 8
function ns.HoverCastAttributes()
	local list, n = {}, 0
	local db = ns.hoverCastDB or {}
	for _, slot in ipairs(ns.HOVER_SLOTS or {}) do
		local key = db["key" .. slot]
		local suffix = "-hover" .. slot
		for _, m in ipairs(ns.HOVER_MODIFIERS or {}) do
			local spell = db[m.key .. slot]
			local set = key and key ~= "" and spell and spell ~= ""
			list[#list + 1] = { m.prefix .. "type" .. suffix, set and "spell" or nil }
			list[#list + 1] = { m.prefix .. "spell" .. suffix, set and spell or nil }
			if set and n < HOVER_BINDS then
				n = n + 1
				list[#list + 1] = { "stzx-hk" .. n, m.binding .. key }
				list[#list + 1] = { "stzx-hb" .. n, "hover" .. slot }
			end
		end
	end
	for i = n + 1, HOVER_BINDS do -- clear what's no longer used
		list[#list + 1] = { "stzx-hk" .. i, nil }
		list[#list + 1] = { "stzx-hb" .. i, nil }
	end
	return list
end

-- Secure code run as the mouse enters / leaves a member: bind the hover keys
-- to click this button with its made-up button, then unbind. Runs in fights
-- (restricted code); also unbinds if the button hides under the mouse.
local HOVER_ENTER = [[
	self:ClearBindings()
	for i = 1, 8 do
		local key = self:GetAttribute("stzx-hk" .. i)
		if key then self:SetBindingClick(true, key, self, self:GetAttribute("stzx-hb" .. i)) end
	end
]]
local HOVER_LEAVE = [[ self:ClearBindings() ]]
local hoverOwner
local function WrapHover(button)
	if button.stzxHoverWrapped or not SecureHandlerWrapScript then return end
	hoverOwner = hoverOwner or CreateFrame("Frame", nil, UIParent, "SecureHandlerBaseTemplate")
	SecureHandlerWrapScript(button, "OnEnter", hoverOwner, HOVER_ENTER)
	SecureHandlerWrapScript(button, "OnLeave", hoverOwner, HOVER_LEAVE)
	SecureHandlerWrapScript(button, "OnHide", hoverOwner, HOVER_LEAVE)
	button.stzxHoverWrapped = true
end

local function ApplyClickCast(button)
	for _, pair in ipairs(ns.ClickCastAttributes()) do button:SetAttribute(pair[1], pair[2]) end
	for _, pair in ipairs(ns.HoverCastAttributes()) do button:SetAttribute(pair[1], pair[2]) end
	WrapHover(button) -- once per button, out of combat (ApplyLayout waits for the fight to end)
	-- Buttons 3-5 need registering for clicks too.
	button:RegisterForClicks("AnyUp")
end

-- Secure code run for each new button (also for any made later in combat).
local function ConfigCode(s)
	local code = ("self:SetWidth(%d) self:SetHeight(%d) self:SetAttribute('*type1', 'target') "
		.. "self:SetAttribute('*type2', 'togglemenu')"):format(s.width, s.height)
	for _, pair in ipairs(ns.ClickCastAttributes()) do
		if pair[2] then code = code .. (" self:SetAttribute(%q, %q)"):format(pair[1], pair[2]) end
	end
	for _, pair in ipairs(ns.HoverCastAttributes()) do
		if pair[2] then code = code .. (" self:SetAttribute(%q, %q)"):format(pair[1], pair[2]) end
	end
	return code
end

local pending = {}
local function ApplyLayout(header)
	if InCombatLockdown() then
		pending[header] = true
		return
	end
	local s, kind = header.settings, header.kind
	header:SetAttribute("_ignore", "attributeChanges") -- one update at the end
	header:SetAttribute("initialConfigFunction", ConfigCode(s))
	if kind == "party" then
		local point, x, y = Growth(s.growth, s.spacing)
		header:SetAttribute("point", point)
		header:SetAttribute("xOffset", x)
		header:SetAttribute("yOffset", y)
		header:SetAttribute("showPlayer", s.showPlayer)
		header:SetAttribute("showSolo", s.showSolo)
		header:ClearAllPoints()
		local corner = CORNER[s.growth] or "TOPLEFT"
		header:SetPoint(corner, header.area, corner)
	else
		if s.groupsAcross then
			-- Members go down, groups go right.
			header:SetAttribute("point", "TOP")
			header:SetAttribute("xOffset", 0)
			header:SetAttribute("yOffset", -s.spacing)
			header:SetAttribute("columnAnchorPoint", "LEFT")
		else
			-- Members go right, groups go down.
			header:SetAttribute("point", "LEFT")
			header:SetAttribute("xOffset", s.spacing)
			header:SetAttribute("yOffset", 0)
			header:SetAttribute("columnAnchorPoint", "TOP")
		end
		header:SetAttribute("columnSpacing", s.spacing)
		header:SetAttribute("groupBy", "GROUP")
		header:SetAttribute("groupingOrder", "1,2,3,4,5,6,7,8")
		header:SetAttribute("unitsPerColumn", 5)
		header:SetAttribute("maxColumns", 8)
		header:ClearAllPoints()
		header:SetPoint("TOPLEFT", header.area, "TOPLEFT")
	end
	header:SetAttribute("_ignore", nil)

	local i = 1
	while header[i] do
		local button = header[i]
		button:SetSize(s.width, s.height)
		ApplyClickCast(button)
		button.dims.width = s.width
		LayoutButton(button)
		if button.unit then UpdateButton(button) end
		i = i + 1
	end
	header.area:SetSize(ns.GroupAreaSize(kind, s))
	header:SetAttribute("startingIndex", 1) -- triggers the header to re-place its buttons
	if header.preview and header.preview:IsShown() then ns.LayoutPreview(header) end
end
ns.ApplyGroupLayout = ApplyLayout

local VISIBILITY = {
	party = "[group:raid] hide; [group:party] show; hide",
	partySolo = "[group:raid] hide; show",
	raid = "[group:raid] show; hide",
}

-- kind: "party" or "raid". area: the movable box the header sits in.
function ns.CreateGroupHeader(kind, area, settings)
	local template = kind == "party" and "SecurePartyHeaderTemplate" or "SecureRaidGroupHeaderTemplate"
	local name = kind == "party" and "StzxUIPartyHeader" or "StzxUIRaidHeader"
	-- Parented to its box, so resizing the box in move mode resizes the frames.
	local header = CreateFrame("Frame", name, area, template)
	header.kind, header.area, header.settings = kind, area, settings
	header:SetAttribute("template", "SecureUnitButtonTemplate")
	header:SetAttribute("templateType", "Button")
	header:SetFrameStrata("LOW")
	headers[kind] = header
	ApplyLayout(header)

	-- Make every button now, out of combat: with a negative starting index
	-- the header builds buttons for members that aren't there yet.
	header:Show()
	header:SetAttribute("startingIndex", 1 - BUTTONS[kind])
	header:SetAttribute("startingIndex", 1)
	local i = 1
	while header[i] do
		if not header[i].stzxStyled then StyleButton(header[i], header) end
		i = i + 1
	end

	local visibility = VISIBILITY[kind]
	if kind == "party" and settings.showSolo then visibility = VISIBILITY.partySolo end
	RegisterStateDriver(header, "visibility", visibility)
	return header
end

---------------------------------------------------------------------------
-- Test frames: pretend members drawn exactly like the real cells
---------------------------------------------------------------------------
-- The secure header only ever shows real group members, so test frames are
-- ordinary frames on top, laid out the way the header would, using the same
-- settings. They cover the cases worth seeing: dead, offline, out of range,
-- the leader, a raid marker, your target and some debuffs.

local NAMES = { "Liala", "Gorr", "Tamsin", "Brannoc", "Elowen", "Krag", "Mirel", "Doran", "Sefa", "Thalric" }
local CLASSES = { "DRUID", "WARRIOR", "MAGE", "PALADIN", "PRIEST", "SHAMAN", "ROGUE", "HUNTER", "WARLOCK" }
local DEBUFFS = {
	{ icon = "Interface\\Icons\\Spell_Shadow_ShadowWordPain", dispelName = "Magic" },
	{ icon = "Interface\\Icons\\Spell_Nature_CorrosiveBreath", dispelName = "Poison", applications = 3 },
	{ icon = "Interface\\Icons\\Spell_Shadow_CurseOfSargeras", dispelName = "Curse" },
	{ icon = "Interface\\Icons\\Spell_Nature_NullifyDisease", dispelName = "Disease" },
}
local GREY = { r = 0.45, g = 0.45, b = 0.45 }
local MANA, RAGE = { r = 0.00, g = 0.44, b = 0.87 }, { r = 0.78, g = 0.25, b = 0.25 }

-- Pretend member number i of a party (5) or raid (40).
function ns.TestMember(kind, i, withPlayer)
	local m = {
		name = NAMES[(i - 1) % #NAMES + 1],
		class = CLASSES[(i - 1) % #CLASSES + 1],
		health = ((i * 37) % 85 + 15) / 100,
	}
	if kind == "raid" and i > #NAMES then m.name = m.name .. " " .. math.ceil(i / #NAMES) end
	if kind == "party" and withPlayer and i == 1 then
		local name = Plain(UnitName("player"))
		local _, class = UnitClass("player")
		m.name, m.class, m.health, m.you = name or "You", Plain(class) or m.class, 1, true
	end
	local leader, dead, offline, target = 2, 3, 5, 2
	local far = { [4] = true }
	local debuffs = { [2] = { 1, 2 }, [4] = { 3 } }
	if kind == "raid" then
		leader, dead, offline, target = 1, 7, 12, 9
		far = { [15] = true, [16] = true, [17] = true, [33] = true }
		debuffs = { [3] = { 1 }, [9] = { 2, 4 }, [21] = { 3 }, [26] = { 1, 2 } }
		if i == 1 then m.marker = 8 elseif i == 4 then m.marker = 7 end
	end
	m.leader, m.dead, m.offline, m.target, m.far = i == leader, i == dead, i == offline, i == target, far[i]
	m.debuffs = debuffs[i]
	return m
end

local function PaintPreview(cell, m)
	local s = cell.settings
	cell.nameText:SetText(m.name)
	cell.nameText:SetTextColor(1, 1, 1)

	local bar, text = cell.health, cell.healthText
	local colour = Style.GREEN
	if s.healthColour ~= "GREEN" then
		colour = (C_ClassColor and C_ClassColor.GetClassColor(m.class)) or Style.GREEN
	end
	bar:SetMinMaxValues(0, 1)
	if m.dead or m.offline then
		bar:SetValue(m.offline and 1 or 0)
		bar:SetColor(GREY)
		text:SetText(m.offline and "Offline" or "Dead")
	else
		bar:SetValue(m.health)
		bar:SetColor(colour)
		local hp, pct = math.floor(m.health * 4200), math.floor(m.health * 100 + 0.5)
		if s.healthText == "NUMBER" then
			text:SetText(hp)
		elseif s.healthText == "PERCENT" then
			text:SetText(pct .. "%")
		elseif s.healthText == "BOTH" then
			text:SetText(("%d | %d%%"):format(hp, pct))
		else
			text:SetText("")
		end
	end

	if s.powerHeight > 0 then
		cell.power:SetMinMaxValues(0, 1)
		cell.power:SetValue((m.dead or m.offline) and 0 or 0.65)
		cell.power:SetColor(m.class == "WARRIOR" and RAGE or MANA)
	end

	local shown = 0
	if s.showDebuffs and m.debuffs and not m.dead then
		for _, index in ipairs(m.debuffs) do
			if shown >= s.maxDebuffs or not cell.debuffs[shown + 1] then break end
			local d = DEBUFFS[index]
			shown = shown + 1
			ns.SetAuraButton(cell.debuffs[shown], "player", { auraInstanceID = 0, icon = d.icon,
				duration = 0, expirationTime = 0, applications = d.applications or 0, dispelName = d.dispelName }, true)
		end
	end
	for i = shown + 1, #cell.debuffs do cell.debuffs[i]:Hide() end

	cell.art:SetAlpha((m.far and s.rangeFade) and OUT_OF_RANGE_ALPHA or 1)
	cell.leader:SetShown(m.leader)
	if m.marker and SetRaidTargetIconTexture then
		SetRaidTargetIconTexture(cell.marker, m.marker)
		cell.marker:Show()
	else
		cell.marker:Hide()
	end
	cell.highlight:SetAlpha(1)
	cell.highlight:SetShown(m.target)
end

-- Place and paint the pretend cells where the header would put real ones.
function ns.LayoutPreview(header)
	local s, kind, preview = header.settings, header.kind, header.preview
	local count = kind == "party" and (s.showPlayer and 5 or 4) or 40
	for i = 1, math.max(count, #preview.cells) do
		local cell = preview.cells[i]
		if i > count then
			if cell then cell:Hide() end
		else
			if not cell then
				cell = CreateFrame("Frame", nil, preview)
				StyleButton(cell, header, true)
				preview.cells[i] = cell
			end
			cell:SetSize(s.width, s.height)
			cell.dims.width = s.width
			LayoutButton(cell)
			cell:ClearAllPoints()
			local stepX, stepY = s.width + s.spacing, s.height + s.spacing
			if kind == "party" then
				local n = i - 1
				if s.growth == "UP" then
					cell:SetPoint("BOTTOMLEFT", preview, "BOTTOMLEFT", 0, n * stepY)
				elseif s.growth == "RIGHT" then
					cell:SetPoint("TOPLEFT", preview, "TOPLEFT", n * stepX, 0)
				elseif s.growth == "LEFT" then
					cell:SetPoint("TOPRIGHT", preview, "TOPRIGHT", -n * stepX, 0)
				else
					cell:SetPoint("TOPLEFT", preview, "TOPLEFT", 0, -n * stepY)
				end
				PaintPreview(cell, ns.TestMember("party", s.showPlayer and i or i + 1, s.showPlayer))
			else
				local group, slot = math.floor((i - 1) / 5), (i - 1) % 5
				if s.groupsAcross then
					cell:SetPoint("TOPLEFT", preview, "TOPLEFT", group * stepX, -slot * stepY)
				else
					cell:SetPoint("TOPLEFT", preview, "TOPLEFT", slot * stepX, -group * stepY)
				end
				PaintPreview(cell, ns.TestMember("raid", i))
			end
			cell:Show()
		end
	end
end

local function ShowTest(on)
	for _, header in pairs(headers) do
		if on and not header.preview then
			local preview = CreateFrame("Frame", nil, header.area)
			preview:SetAllPoints()
			preview:SetFrameLevel(header:GetFrameLevel() + 20)
			preview.cells = {}
			header.preview = preview
		end
		if header.preview then
			header.preview:SetShown(on)
			if on then ns.LayoutPreview(header) end
		end
		-- Real members (if you're grouped) step aside while testing. Never in
		-- combat: test frames are switched off before combat starts.
		if not InCombatLockdown() then header:SetAlpha(on and 0 or 1) end
	end
end

---------------------------------------------------------------------------
-- Events: one listener for every group button
---------------------------------------------------------------------------

local function ForUnit(unit, fn)
	local set = unit and byUnit[unit]
	if not set then return end
	for button in pairs(set) do
		if button:IsVisible() then fn(button) end
	end
end

local function ForAll(fn)
	for _, set in pairs(byUnit) do
		for button in pairs(set) do
			if button:IsVisible() then fn(button) end
		end
	end
end

local UNIT_EVENTS = {
	UNIT_HEALTH = function(b) ns.UpdateHealth(b) ns.UpdateHealPrediction(b) end,
	UNIT_MAXHEALTH = function(b) ns.UpdateHealth(b) ns.UpdateHealPrediction(b) end,
	UNIT_CONNECTION = function(b) ns.UpdateHealth(b) ns.UpdateHealPrediction(b) end,
	UNIT_FLAGS = ns.UpdateHealth,
	UNIT_HEAL_PREDICTION = function(b) ns.UpdateHealPrediction(b) end,
	UNIT_ABSORB_AMOUNT_CHANGED = function(b) ns.UpdateHealPrediction(b) end,
	UNIT_POWER_FREQUENT = function(b) if b.settings.powerHeight > 0 then ns.UpdatePower(b) end end,
	UNIT_MAXPOWER = function(b) if b.settings.powerHeight > 0 then ns.UpdatePower(b) end end,
	UNIT_DISPLAYPOWER = function(b) if b.settings.powerHeight > 0 then ns.UpdatePower(b) end end,
	UNIT_NAME_UPDATE = ns.UpdateName,
	UNIT_AURA = function(b) if not b.auraRow then UpdateDebuffs(b) end end, -- rows: the game watches
}
local ALL_EVENTS = {
	PLAYER_TARGET_CHANGED = UpdateTarget,
	PARTY_LEADER_CHANGED = UpdateIcons,
	RAID_TARGET_UPDATE = UpdateIcons,
	GROUP_ROSTER_UPDATE = UpdateButton,
	PLAYER_ENTERING_WORLD = UpdateButton,
}

local driver = CreateFrame("Frame")
ns.groupDriver = driver
function ns.StartGroupEvents()
	StzxUI:RegisterTestMode("groups", ShowTest)
	for event in pairs(UNIT_EVENTS) do driver:RegisterEvent(event) end
	for event in pairs(ALL_EVENTS) do driver:RegisterEvent(event) end
	driver:RegisterEvent("PLAYER_REGEN_ENABLED")
end
driver:SetScript("OnEvent", function(_, event, unit)
	if UNIT_EVENTS[event] then
		ForUnit(unit, UNIT_EVENTS[event])
	elseif ALL_EVENTS[event] then
		ForAll(ALL_EVENTS[event])
	elseif event == "PLAYER_REGEN_ENABLED" then
		for header in pairs(pending) do
			pending[header] = nil
			ApplyLayout(header)
		end
		ForAll(UpdateIcons) -- raid markers set during combat
		ForAll(UpdateDebuffs) -- debuffs: read again now the game allows it
	end
end)

local wait = 0
driver:SetScript("OnUpdate", function(_, elapsed)
	wait = wait - elapsed
	if wait > 0 then return end
	wait = RANGE_EVERY
	ForAll(UpdateRange)
end)

-- For the options page: redraw after a setting changes.
-- Click-casting changed: every button now (or when the fight ends).
function ns.RefreshClickCast()
	for _, header in pairs(headers) do ApplyLayout(header) end
end

function ns.RefreshGroups()
	for _, header in pairs(headers) do ApplyLayout(header) end
end
