-- StzxUI Unit Frames: buffs and debuffs
-- Small aura icons above (or below) the player, target, focus and small
-- frames: debuffs first, nearest the frame, then buffs on a line of their
-- own. Each icon shows a duration swipe, time left and a stack count;
-- debuffs get an edge in their type's colour. Hover an icon for its tooltip;
-- right-click one of your own buffs on the player frame to cancel it.
--
-- Two ways to fill them:
--
--  1. A row the game fills in (StzxUI.AuraRows, the same as the nameplates):
--     StzxUI only says which unit and which kinds of aura; the game puts the
--     icons in, in fights too. Used whenever the client has aura containers
--     (Forever 1.60.1 does). Each frame gets one container with two groups,
--     "debuffs" and "buffs" (buffs start a new line), wrapped at the frame's
--     width. When "target" / "focus" / the pet becomes someone else the row
--     is told to refresh (UpdateAllAuras); "target of target" has no aura
--     events of its own, so its row refreshes with the frame's polling.
--
--  2. Fallback, for a client without containers: StzxUI reads the list
--     (C_UnitAuras.GetUnitAuras) and draws its own icons. In a fight the game
--     refuses that, so the rows keep the icons they had (Auras.Keeping).

local _, ns = ...
local StzxUI = _G.StzxUI
local Plain = StzxUI.Plain
local Auras = StzxUI.Auras -- the fallback's icons live in the core (StzxUI/Auras.lua)
local AuraRows = StzxUI.AuraRows

-- Shared with the party and raid frames (Group.lua).
ns.GetAuras = Auras.Get
ns.CreateAuraButton = Auras.Create
ns.SizeAuraButton = Auras.Size
ns.SetAuraButton = Auras.Set
local GetAuras, CreateButton, SizeButton = Auras.Get, Auras.Create, Auras.Size

-- Most icons per group in the game-filled row (it wraps at the frame's width).
local MAX_DEBUFFS, MAX_BUFFS = 16, 32
-- Units whose frame checks them a few times a second (no aura events of their own).
local POLLED = { targettarget = true, focustarget = true }

---------------------------------------------------------------------------
-- Where the row goes (both ways)
---------------------------------------------------------------------------

-- Just outside the frame, on the portrait's side; above or below.
local function Place(frame, holder)
	local left = frame.side == "LEFT"
	local above = frame.settings.auraPosition ~= "BELOW"
	holder:ClearAllPoints()
	if above then
		holder:SetPoint(left and "BOTTOMLEFT" or "BOTTOMRIGHT", frame, left and "TOPLEFT" or "TOPRIGHT", 0, 4)
	else
		holder:SetPoint(left and "TOPLEFT" or "TOPRIGHT", frame, left and "BOTTOMLEFT" or "BOTTOMRIGHT", 0, -4)
	end
	return left, above
end

local function DebuffFilter(frame)
	return (frame.settings.onlyMine and frame.unit ~= "player") and "HARMFUL|PLAYER" or "HARMFUL"
end

---------------------------------------------------------------------------
-- 1. The row the game fills in
---------------------------------------------------------------------------

local function GroupLayout(spacing, index, newLine)
	return { elementSpacing = spacing, lineSpacing = spacing, groupSpacing = spacing,
		groupLineSpacing = spacing, layoutIndex = index, forceNewLine = newLine or nil }
end

local function CreateRow(frame)
	local row = AuraRows.Create(frame)
	frame.auraSet = {}
	local function Dresser(cancel)
		return function(button)
			AuraRows.Dress(button, {
				size = frame.settings.auraSize or 24,
				set = frame.auraSet,
				mouse = true, -- hover: the aura's tooltip
				tooltipAnchor = "ANCHOR_BOTTOMRIGHT",
				cancel = cancel,
			})
		end
	end
	local spacing = frame.settings.auraSpacing or 1
	row:AddAuraGroup("debuffs", DebuffFilter(frame), {
		maxFrameCount = MAX_DEBUFFS, initializeFrame = Dresser(nil), layout = GroupLayout(spacing, 1),
	})
	row:AddAuraGroup("buffs", "HELPFUL", {
		maxFrameCount = MAX_BUFFS,
		-- Your own buffs, on your own frame: right-click cancels (done by the game).
		initializeFrame = Dresser(frame.unit == "player" and "RightButtonUp" or nil),
		layout = GroupLayout(spacing, 2, true), -- buffs start a line of their own
	})
	return row
end

-- The settings as one string, so the row is only re-set up when one changed.
local function Signature(frame)
	local s = frame.settings
	return table.concat({ tostring(s.showDebuffs), tostring(s.showBuffs), DebuffFilter(frame),
		s.auraSize or 24, s.auraSpacing or 1, s.auraPosition or "ABOVE", frame.side, frame.dims.width }, "|")
end

local function ApplyRow(frame)
	local row, s = frame.auraRow, frame.settings
	local left, above = Place(frame, row)
	row:SetFlowLayoutAnchorPoint(above and (left and "BOTTOMLEFT" or "BOTTOMRIGHT") or (left and "TOPLEFT" or "TOPRIGHT"))
	local F = AnchorUtil.FlowDirection
	row:SetFlowLayoutGrowthDirection(left and F.Right or F.Left, above and F.Up or F.Down)
	row:SetFlowLayoutMaximumLineSize(frame.dims.width) -- wrap at the frame's width
	local spacing = s.auraSpacing or 1
	row:SetAuraGroupFilterString("debuffs", DebuffFilter(frame))
	row:SetAuraGroupLayout("debuffs", GroupLayout(spacing, 1))
	row:SetAuraGroupLayout("buffs", GroupLayout(spacing, 2, true))
	row:SetAuraGroupEnabled("debuffs", s.showDebuffs and true or false)
	row:SetAuraGroupEnabled("buffs", s.showBuffs and true or false)
	AuraRows.Resize(frame.auraSet, s.auraSize or 24) -- waits for the fight to end if need be
end

local function UpdateRow(frame)
	local row, s = frame.auraRow, frame.settings
	local wanted = s.showDebuffs or s.showBuffs
	local signature = Signature(frame)
	if signature ~= row.stzxSignature then
		local ok, err = pcall(ApplyRow, frame)
		if not ok then
			StzxUI:Say("buff and debuff row for " .. frame.unit .. ": " .. tostring(err))
		end
		row.stzxSignature = signature
	end
	if not wanted then
		row:SetEnabled(false)
		row:Hide()
		return
	end
	row:SetUnit(frame.unit)
	row:SetEnabled(true)
	row:Show()
	-- Someone else in this unit since last time (or a polled unit, or we
	-- can't tell because the GUID is secret): show their auras.
	local guid = Plain(UnitGUID(frame.unit))
	if POLLED[frame.unit] or guid == nil or guid ~= row.stzxGUID then
		row.stzxGUID = guid
		row:UpdateAllAuras()
	end
end

---------------------------------------------------------------------------
-- 2. Fallback: StzxUI reads the auras and draws its own icons
---------------------------------------------------------------------------

local function UpdateByReading(frame)
	local container, settings, unit = frame.auraContainer, frame.settings, frame.unit
	local size = settings.auraSize or 24
	local SPACING = settings.auraSpacing or 1
	local left, above = Place(frame, container)
	local perRow = math.max(1, math.floor((frame.dims.width + SPACING) / (size + SPACING)))

	local groups, refused = {}, false
	if settings.showDebuffs then
		local list, no = GetAuras(unit, DebuffFilter(frame))
		refused = refused or no
		table.insert(groups, { harmful = true, auras = list })
	end
	if settings.showBuffs then
		local list, no = GetAuras(unit, "HELPFUL")
		refused = refused or no
		table.insert(groups, { harmful = false, auras = list })
	end
	-- In a fight the game says no: keep what's shown (same unit) until combat ends.
	if Auras.Keeping(container, unit, refused) then return end

	local used, row, col = 0, 0, 0
	local side = left and "LEFT" or "RIGHT"
	local direction = left and 1 or -1
	for _, group in ipairs(groups) do
		if col > 0 then row, col = row + 1, 0 end -- each group starts on a new row
		for _, aura in ipairs(group.auras) do
			used = used + 1
			local button = container.buttons[used]
			if not button then
				button = CreateButton(container)
				container.buttons[used] = button
			end
			SizeButton(button, size)
			button:ClearAllPoints()
			local x, y = col * (size + SPACING) * direction, row * (size + SPACING)
			if above then
				button:SetPoint("BOTTOM" .. side, container, "BOTTOM" .. side, x, y)
			else
				button:SetPoint("TOP" .. side, container, "TOP" .. side, x, -y)
			end
			ns.SetAuraButton(button, unit, aura, group.harmful)
			col = col + 1
			if col >= perRow then row, col = row + 1, 0 end
		end
	end
	for i = used + 1, #container.buttons do
		container.buttons[i]:Hide()
	end
end

---------------------------------------------------------------------------
-- Both
---------------------------------------------------------------------------

-- Called when the frame refreshes: a new unit, polling, a setting changed
-- (and, for the fallback only, UNIT_AURA and the end of a fight).
function ns.UpdateAuras(frame)
	if frame.auraRow then
		UpdateRow(frame)
	elseif frame.auraContainer then
		UpdateByReading(frame)
	end
end

function ns.CreateAuraContainer(frame)
	-- The fallback's holder always exists (other code sizes it and tells it
	-- when the unit changes); it stays empty while the game fills the row.
	local container = CreateFrame("Frame", nil, frame)
	container:SetSize(frame.dims.width, 1)
	container.buttons = {}
	frame.auraContainer = container

	if AuraRows.Available() then
		local ok, row = pcall(CreateRow, frame)
		if ok then
			frame.auraRow = row
			return container -- the game watches the auras: no UNIT_AURA needed here
		end
		AuraRows.Disable()
		StzxUI:Say("buff and debuff rows the game fills in unavailable (" .. tostring(row) .. "); StzxUI reads them itself.")
	end
	frame:RegisterUnitEvent("UNIT_AURA", frame.unit)
	frame:RegisterEvent("PLAYER_REGEN_ENABLED") -- fight over: read them again
	return container
end
