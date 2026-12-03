-- StzxUI Unit Frames: incoming heals and shields
--
-- Two thin bars inside a frame's health bar, starting where the health ends:
--
--   [=========== health ===========|++ heals ++|// shield //]
--
--   * light green: heals on their way (yours and everyone else's), from the
--     moment a heal starts casting until it lands
--   * white: shields (absorbs) on the unit, e.g. Power Word: Shield
--
-- How, with secret numbers: the game hands addons incoming heals and shields
-- as secret values (UnitGetIncomingHeals / UnitGetTotalAbsorbs are marked
-- SecretReturns on Forever), so StzxUI can't add them to the health. Instead
-- each extra bar is as wide as the health bar, uses the same 0..max health
-- scale, and starts at the end of the bar before it (anchored to that bar's
-- fill texture). The game draws them where they belong; a clipping frame
-- cuts off anything past full health. No sums, no comparisons.
--
-- Used by the party and raid frames (Group.lua); a setting there.

local _, ns = ...
local StzxUI = _G.StzxUI
local Plain = StzxUI.Plain
local Style = ns.Style

local HEALS = { 0.35, 0.95, 0.45, 0.55 }
local SHIELD = { 1, 1, 1, 0.45 }

-- A value from the game, plain or secret, or 0 when there's none. (A secret
-- can't even be compared to nil, so check that first.)
local function Amount(value)
	if issecretvalue and issecretvalue(value) then return value end
	return Plain(value) or 0
end

local function ExtraBar(parent, after, colour)
	local bar = CreateFrame("StatusBar", nil, parent)
	bar:SetStatusBarTexture(Style.BAR_TEXTURE)
	bar:SetStatusBarColor(colour[1], colour[2], colour[3], colour[4])
	bar:SetPoint("TOPLEFT", after, "TOPRIGHT")
	bar:SetPoint("BOTTOMLEFT", after, "BOTTOMRIGHT")
	bar:SetMinMaxValues(0, 1)
	bar:SetValue(0)
	return bar
end

-- frame.health must be a StatusBar (Style.Bar).
function ns.CreateHealPrediction(frame)
	local health = frame.health
	local clip = CreateFrame("Frame", nil, health)
	clip:SetAllPoints(health)
	clip:SetClipsChildren(true) -- nothing drawn past full health
	clip:SetFrameLevel(health:GetFrameLevel() + 1)
	frame.healBar = ExtraBar(clip, health:GetStatusBarTexture(), HEALS)
	frame.shieldBar = ExtraBar(clip, frame.healBar:GetStatusBarTexture(), SHIELD)
	frame.healClip = clip
end

function ns.UpdateHealPrediction(frame)
	local clip = frame.healClip
	if not clip then return end
	local unit = frame.unit
	local on = frame.settings.healPrediction and unit and Plain(UnitExists(unit))
		and not Plain(UnitIsDeadOrGhost(unit)) and Plain(UnitIsConnected(unit)) ~= false
	if not on then
		clip:Hide()
		return
	end
	clip:Show()
	-- Same width and scale as the health bar, so 1 health = the same pixels.
	local width = frame.health:GetWidth()
	local maximum = UnitHealthMax(unit)
	for _, bar in ipairs({ frame.healBar, frame.shieldBar }) do
		bar:SetWidth(width)
		bar:SetMinMaxValues(0, maximum)
	end
	frame.healBar:SetValue(Amount(UnitGetIncomingHeals and UnitGetIncomingHeals(unit)))
	frame.shieldBar:SetValue(Amount(UnitGetTotalAbsorbs and UnitGetTotalAbsorbs(unit)))
end
