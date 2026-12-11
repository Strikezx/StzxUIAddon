-- StzxUI Unit Frames: HUD styles (Arcs, Brackets, Slab)
--
-- A second way to show you and your target: instead of the two boxed
-- frames, bold flat-coloured bars either side of your character with big
-- numbers beside them. Pick one under Unit Frames > Frame style; it stands
-- in for the player and target frames (focus, target of target, pet and the
-- cast bars stay as they are).
--
--   Arcs       curved bars framing your character, numbers just outside
--                  4,218 97%  (( (character) )  67%
--                  MANA 64%                     1,764 HP
--   Brackets   the same, with straight upright bars
--   Slab       two wide blocks, you left and your target right: name and
--              level, a big number, a solid bar, then a power row
--   Hairline   the same blocks with thin lines instead of bars (light and
--              quiet: the numbers do the talking)
--
-- The idea comes from the Iko plugin for DaylightUI (Scott liked its HUD
-- styles); this is StzxUI's own code and art (Media/hud-arc-*.png).
--
-- Secret values: in a fight, health, power and incoming heals can be
-- secret. They only ever go into StatusBars and the game's number
-- formatting, never into sums or comparisons. The one exception is the
-- incoming-heal arc on Arcs, which needs health + heals: it shows only when
-- every number is plain, and hides itself otherwise.
--
-- Clicks: the HUD is click-through by default (it sits over the world, round
-- your character). "Click the HUD" turns on two secure unit buttons over the
-- name and numbers: left-click targets, right-click opens the menu.

local _, ns = ...
local StzxUI = _G.StzxUI
local Plain = StzxUI.Plain
local Style = ns.Style

local HUD = {}
ns.HUD = HUD

HUD.STYLES = {
	{ "CLASSIC", "Classic frames" },
	{ "ARCS", "Arcs: curved bars around you" },
	{ "BRACKETS", "Brackets: upright bars around you" },
	{ "SLAB", "Slab: wide blocks with solid bars" },
	{ "HAIRLINE", "Hairline: big numbers over thin lines" },
}
HUD.WEIGHTS = { { "THIN", "Thin" }, { "REGULAR", "Regular" }, { "BOLD", "Bold" } }

-- Saved per profile under UnitFrames.hud (the style itself is UnitFrames.hudStyle).
HUD.DEFAULTS = {
	weight = "REGULAR",     -- how thick the bars are
	spread = 170,           -- from the HUD's middle to each side
	height = 220,           -- Arcs and Brackets: how tall the bars are
	gap = 14,               -- between a bar and its numbers
	showPower = true,       -- your mana / rage / energy beside your health
	showTarget = true,
	classColour = true,     -- your health in your class colour (else white)
	healPrediction = true,  -- incoming heals as a soft green stretch, +N by the percent
	targetAuras = true,     -- your target's buffs and debuffs under its side
	clickable = false,      -- secure click areas over the name and numbers
}

local MEDIA = "Interface\\AddOns\\StzxUI_UnitFrames\\Media\\"
local WHITE = Style.BAR_TEXTURE
-- The game's own narrow font: tall numbers that don't spread out.
local NUMBER_FONT = "Fonts\\ARIALN.TTF"
local LABEL_FONT = "Fonts\\ARIALN.TTF"

local COLOUR = {
	value = { 0.93, 0.94, 0.95 },
	label = { 0.66, 0.69, 0.72 },
	track = { 1, 1, 1, 0.10 },
	heal = { 0.40, 0.95, 0.50 },
	warn = { 1, 0.42, 0.37 },     -- "ON YOU"
	elite = { 0.95, 0.76, 0.31 },
	rare = { 0.70, 0.82, 1.00 },
}

-- Arc art: 128 x 512 images. The stroke widths (in the image's pixels) match
-- tools/make_hud_art.py; the power arc is the thin "line" one.
local ARC_W, ARC_H = 128, 512
local ARC_STROKE = { THIN = 14, REGULAR = 22, BOLD = 32 }
local LINE_STROKE = 8
local CURVE_X = 8 + 32 / 2   -- the curve's middle, from the image's outer edge
-- Straight bars: { health, power } thickness.
local BRACKET = { THIN = { 6, 3 }, REGULAR = { 10, 5 }, BOLD = { 14, 7 } }
local SLAB = { THIN = { 8, 4 }, REGULAR = { 12, 6 }, BOLD = { 16, 8 } }
local HAIRLINE = { THIN = { 1, 1 }, REGULAR = { 2, 1 }, BOLD = { 3, 2 } }

local TEXT_W = 230   -- Arcs / Brackets: the number block beside each bar
local SLAB_W = 300   -- Slab: each block's width

local POWER_WORD = { MANA = "MANA", RAGE = "RAGE", ENERGY = "ENERGY", FOCUS = "FOCUS", HAPPINESS = "HAPPINESS" }

local db, hud           -- the UnitFrames settings, and the HUD's own part of them
local root              -- the frame everything hangs from (moved in move mode)
local view              -- the style that's built: bars and text blocks
local testing = false   -- move mode's test frames: a made-up target
local IsOn

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------

local function Weight()
	return ARC_STROKE[hud.weight] and hud.weight or "REGULAR"
end

local function Text(parent, font, size, colour, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY")
	fs:SetFont(font, size, "")
	fs:SetTextColor(colour[1], colour[2], colour[3])
	fs:SetShadowOffset(1, -1)
	fs:SetShadowColor(0, 0, 0, 0.9)
	fs:SetJustifyH(justify or "LEFT")
	fs:SetWordWrap(false)
	return fs
end

local function Paint(fs, colour)
	fs:SetTextColor(colour.r or colour[1], colour.g or colour[2], colour.b or colour[3])
end

-- A name in capitals. Someone else's name can be secret in a fight: then
-- it's shown as it comes (secret text can't be changed, only shown).
local function SetName(fs, unit, suffix)
	local name = UnitName(unit)
	local plain = Plain(name)
	if plain then
		fs:SetText(plain:upper() .. (suffix or ""))
	else
		fs:SetFormattedText("%s%s", name, suffix or "")
	end
end

-- Two colours too alike to tell apart side by side (a shaman's blue health
-- beside mana blue, a rogue's yellow beside energy)?
local function TooClose(a, b)
	local ar, ag, ab = a.r or a[1], a.g or a[2], a.b or a[3]
	local br, bg, bb = b.r or b[1], b.g or b[2], b.b or b[3]
	return math.abs(ar - br) + math.abs(ag - bg) + math.abs(ab - bb) < 0.6
end

local function PowerPercent(unit)
	if UnitPowerPercent and CurveConstants and CurveConstants.ScaleTo100 then
		return UnitPowerPercent(unit, nil, false, CurveConstants.ScaleTo100)
	end
	local current, maximum = Plain(UnitPower(unit)), Plain(UnitPowerMax(unit))
	if current and maximum and maximum > 0 then return current / maximum * 100 end
	return 0
end

-- The level as text: 60, ?? (skull), 61+ (elite), 45 R (rare), BOSS.
local function LevelText(unit)
	local level = Plain(UnitLevel(unit))
	local kind = Plain(UnitClassification(unit))
	local text = (not level or level < 0) and "??" or tostring(level)
	if kind == "elite" or kind == "rareelite" then text = text .. "+"
	elseif kind == "rare" then text = text .. " R"
	elseif kind == "worldboss" then text = "BOSS" end
	return text, kind
end

---------------------------------------------------------------------------
-- Bars
---------------------------------------------------------------------------

-- A flat bar on a faint track. `file` makes it an arc (the bar crops the
-- curved image from the bottom up as it fills, so it follows any value).
local function NewBar(parent, vertical, reverse, file)
	local bar = CreateFrame("StatusBar", nil, parent)
	bar:EnableMouse(false)
	if vertical then bar:SetOrientation("VERTICAL") end
	if reverse then bar:SetReverseFill(true) end
	bar:SetStatusBarTexture(file or WHITE)
	bar:SetMinMaxValues(0, 1)
	bar:SetValue(1)
	bar.track = bar:CreateTexture(nil, "BACKGROUND")
	bar.track:SetAllPoints()
	bar.track:SetTexture(file or WHITE)
	bar.track:SetVertexColor(COLOUR.track[1], COLOUR.track[2], COLOUR.track[3], COLOUR.track[4])
	bar.vertical, bar.reverse, bar.file = vertical, reverse, file
	return bar
end

-- A new image for an arc (when the weight changes).
local function SetArcFile(bar, file)
	bar.file = file
	bar:SetStatusBarTexture(file)
	bar.track:SetTexture(file)
	bar.track:SetVertexColor(COLOUR.track[1], COLOUR.track[2], COLOUR.track[3], COLOUR.track[4])
	if bar.healArc then
		bar.healArc:SetStatusBarTexture(file)
		bar.healArc:SetStatusBarColor(COLOUR.heal[1], COLOUR.heal[2], COLOUR.heal[3], 0.6)
	end
end

-- Incoming heals on a straight bar: a second bar the same size and scale,
-- starting where the health fill ends, cut off at full by a clipping frame.
-- The game places it; StzxUI never adds the heal to the health.
local function AddHealBar(bar)
	local clip = CreateFrame("Frame", nil, bar)
	clip:SetAllPoints(bar)
	clip:SetClipsChildren(true)
	clip:SetFrameLevel(bar:GetFrameLevel() + 1)
	local heal = CreateFrame("StatusBar", nil, clip)
	heal:SetStatusBarTexture(WHITE)
	heal:SetStatusBarColor(COLOUR.heal[1], COLOUR.heal[2], COLOUR.heal[3], 0.6)
	heal:SetMinMaxValues(0, 1)
	heal:SetValue(0)
	local fill = bar:GetStatusBarTexture()
	if bar.vertical then
		heal:SetOrientation("VERTICAL")
		heal:SetPoint("BOTTOMLEFT", fill, "TOPLEFT")
		heal:SetPoint("BOTTOMRIGHT", fill, "TOPRIGHT")
	elseif bar.reverse then
		heal:SetReverseFill(true)
		heal:SetPoint("TOPRIGHT", fill, "TOPLEFT")
		heal:SetPoint("BOTTOMRIGHT", fill, "BOTTOMLEFT")
	else
		heal:SetPoint("TOPLEFT", fill, "TOPRIGHT")
		heal:SetPoint("BOTTOMLEFT", fill, "BOTTOMRIGHT")
	end
	bar.heal, bar.healClip = heal, clip
end

-- Incoming heals on an arc: a second arc behind the health one, filled to
-- health + heals. That's a sum, so it only shows when all three are plain.
local function AddHealArc(bar, parent)
	local heal = CreateFrame("StatusBar", nil, parent)
	heal:SetOrientation("VERTICAL")
	heal:SetAllPoints(bar)
	heal:SetFrameLevel(math.max(0, bar:GetFrameLevel() - 1))
	heal:SetMinMaxValues(0, 1)
	heal:SetValue(0)
	heal:Hide()
	bar.healArc = heal
end

local function Fill(bar, unit, power)
	if power then
		bar:SetMinMaxValues(0, UnitPowerMax(unit))
		bar:SetValue(UnitPower(unit))
	else
		bar:SetMinMaxValues(0, UnitHealthMax(unit))
		bar:SetValue(UnitHealth(unit))
	end
end

-- A value from the game, plain or secret, or 0 when there's none. (A secret
-- can't even be compared to nil, so check that first.)
local function Amount(value)
	if issecretvalue and issecretvalue(value) then return value end
	return Plain(value) or 0
end

-- Heals on their way to `unit`: on the bar, and as "+340" in `text`.
local function ShowHeals(bar, unit, text, dead)
	local heals = (hud.healPrediction and not dead and UnitGetIncomingHeals) and UnitGetIncomingHeals(unit) or nil
	if bar.heal then
		local on = heals ~= nil
		bar.healClip:SetShown(on)
		if on then
			if bar.vertical then bar.heal:SetHeight(bar:GetHeight()) else bar.heal:SetWidth(bar:GetWidth()) end
			bar.heal:SetMinMaxValues(0, UnitHealthMax(unit))
			bar.heal:SetValue(Amount(heals))
		end
	end
	local plainHeals = Plain(heals)
	if bar.healArc then
		local health, maximum = Plain(UnitHealth(unit)), Plain(UnitHealthMax(unit))
		if plainHeals and plainHeals > 0 and health and maximum and maximum > 0 then
			bar.healArc:SetMinMaxValues(0, maximum)
			bar.healArc:SetValue(math.min(maximum, health + plainHeals))
			bar.healArc:Show()
		else
			bar.healArc:Hide()
		end
	end
	if text then
		if plainHeals and plainHeals > 0 then
			text:SetFormattedText("+%s", AbbreviateLargeNumbers(plainHeals))
		else
			text:SetText("")
		end
	end
end

---------------------------------------------------------------------------
-- Text blocks
---------------------------------------------------------------------------

-- Arcs and Brackets: a block of text beside a bar.
--   NAME  ·  LEVEL
--   4,218  97%  +340       (the big number; percent and heals on the outside)
--   MANA 64%               (target: 1,764 HP)
--   ON YOU                 (target: who it's after, threat)
local function SideText(parent, right)
	local t = { right = right }
	local align = right and "RIGHT" or "LEFT"
	local top = right and "TOPRIGHT" or "TOPLEFT"
	local below = right and "BOTTOMRIGHT" or "BOTTOMLEFT"
	t.box = CreateFrame("Frame", nil, parent)
	t.box:SetSize(TEXT_W, 104)
	t.box:EnableMouse(false)
	t.name = Text(t.box, LABEL_FONT, 12, COLOUR.label, align)
	t.name:SetPoint(top)
	t.big = Text(t.box, NUMBER_FONT, 42, COLOUR.value, align)
	t.big:SetPoint(top, t.name, below, 0, -1)
	t.pct = Text(t.box, NUMBER_FONT, 18, COLOUR.label, align)
	if right then t.pct:SetPoint("BOTTOMRIGHT", t.big, "BOTTOMLEFT", -8, 5)
	else t.pct:SetPoint("BOTTOMLEFT", t.big, "BOTTOMRIGHT", 8, 5) end
	t.heal = Text(t.box, NUMBER_FONT, 18, COLOUR.heal, align)
	if right then t.heal:SetPoint("BOTTOMRIGHT", t.pct, "BOTTOMLEFT", -6, 0)
	else t.heal:SetPoint("BOTTOMLEFT", t.pct, "BOTTOMRIGHT", 6, 0) end
	t.line = Text(t.box, NUMBER_FONT, 16, COLOUR.label, align)
	t.line:SetPoint(top, t.big, below, 0, -1)
	t.status = Text(t.box, LABEL_FONT, 11, COLOUR.label, align)
	t.status:SetPoint(top, t.line, below, 0, -4)
	t.threat = Text(t.box, LABEL_FONT, 11, COLOUR.label, align)
	t.threat:SetPoint(top, t.status, below, 0, -2)
	return t
end

-- Slab: one wide block. `right` mirrors it (the target's side).
--   NAME                      60
--   4,218  97%
--   [=========== health ===========]
--   MANA                     64%
--   [====== power ======]           (target: combo points here)
local function SlabSide(parent, right, bigSize)
	local t = { right = right, slab = true }
	local align = right and "RIGHT" or "LEFT"
	t.box = CreateFrame("Frame", nil, parent)
	t.box:SetSize(SLAB_W, 110)
	t.box:EnableMouse(false)
	t.name = Text(t.box, LABEL_FONT, 12, COLOUR.label, "LEFT")
	t.name:SetPoint("TOPLEFT")
	t.name:SetWidth(SLAB_W - 90)
	t.level = Text(t.box, LABEL_FONT, 12, COLOUR.label, "RIGHT")
	t.level:SetPoint("TOPRIGHT")
	t.threat = Text(t.box, LABEL_FONT, 11, COLOUR.label, "RIGHT")
	t.threat:SetPoint("RIGHT", t.level, "LEFT", -10, 0)
	t.big = Text(t.box, NUMBER_FONT, bigSize or 46, COLOUR.value, align)
	t.big:SetPoint(right and "TOPRIGHT" or "TOPLEFT", t.box, right and "TOPRIGHT" or "TOPLEFT", 0, -14)
	t.pct = Text(t.box, NUMBER_FONT, 20, COLOUR.label, align)
	if right then t.pct:SetPoint("BOTTOMRIGHT", t.big, "BOTTOMLEFT", -10, 5)
	else t.pct:SetPoint("BOTTOMLEFT", t.big, "BOTTOMRIGHT", 10, 5) end
	t.heal = Text(t.box, NUMBER_FONT, 20, COLOUR.heal, align)
	if right then t.heal:SetPoint("BOTTOMRIGHT", t.pct, "BOTTOMLEFT", -8, 0)
	else t.heal:SetPoint("BOTTOMLEFT", t.pct, "BOTTOMRIGHT", 8, 0) end
	t.bar = NewBar(t.box, false, right)
	t.bar:SetPoint("TOPLEFT", t.box, "TOPLEFT", 0, -66)
	t.bar:SetPoint("TOPRIGHT", t.box, "TOPRIGHT", 0, -66)
	t.rowLeft = Text(t.box, LABEL_FONT, 11, COLOUR.label, "LEFT")
	t.rowLeft:SetPoint("TOPLEFT", t.bar, "BOTTOMLEFT", 0, -7)
	t.rowRight = Text(t.box, NUMBER_FONT, 16, COLOUR.label, "RIGHT")
	t.rowRight:SetPoint("BOTTOMRIGHT", t.rowLeft, "BOTTOMRIGHT", 0, -1)
	t.rowRight:SetPoint("RIGHT", t.box, "RIGHT")
	t.mp = NewBar(t.box, false, false)
	t.mp:SetPoint("TOPLEFT", t.rowLeft, "BOTTOMLEFT", 0, -4)
	t.mp:SetPoint("TOPRIGHT", t.box, "TOPRIGHT", 0, 0)
	-- The power row doubles as the "status" line (Arcs/Brackets names).
	t.line, t.status = t.rowRight, t.rowRight
	return t
end

---------------------------------------------------------------------------
-- The three views. Each has the same parts, so one update fills them all:
--   hp, mp  your health and power bars;  th  your target's health bar
--   P, T    the player and target text blocks
--   combo   combo point pips on the target side
---------------------------------------------------------------------------

local function ArcFile(side, weight)
	return MEDIA .. "hud-arc-" .. side .. "-" .. weight:lower() .. ".png"
end

local function MakeArcs()
	local v = { style = "ARCS" }
	v.hp = NewBar(root, true, false, ArcFile("left", Weight()))
	v.mp = NewBar(root, true, false, MEDIA .. "hud-arc-left-line.png")
	v.th = NewBar(root, true, false, ArcFile("right", Weight()))
	AddHealArc(v.hp, root)
	AddHealArc(v.th, root)
	v.P = SideText(root, true)
	v.T = SideText(root, false)
	function v.Layout()
		local weight = Weight()
		SetArcFile(v.hp, ArcFile("left", weight))
		SetArcFile(v.th, ArcFile("right", weight))
		local h = hud.height
		local scale = h / ARC_H
		local w = h * ARC_W / ARC_H
		for _, bar in ipairs({ v.hp, v.mp, v.th }) do bar:SetSize(w, h) end
		v.hp:ClearAllPoints()
		v.hp:SetPoint("RIGHT", root, "CENTER", -hud.spread, 0)
		v.th:ClearAllPoints()
		v.th:SetPoint("LEFT", root, "CENTER", hud.spread, 0)
		-- The power arc runs just outside the health one, a few pixels clear.
		v.mp:ClearAllPoints()
		v.mp:SetPoint("RIGHT", v.hp, "RIGHT", -(ARC_STROKE[weight] / 2 + LINE_STROKE / 2 + 8) * scale, 0)
		-- The numbers start a gap past where the curve bows furthest out:
		-- in the art, the middle of the curve sits CURVE_X pixels in from the
		-- image's outer edge (tools/make_hud_art.py), less half its stroke.
		local outer = hud.showPower and v.mp or v.hp
		local outerStroke = hud.showPower and LINE_STROKE or ARC_STROKE[weight]
		local bowP = (CURVE_X - outerStroke / 2) * scale
		local bowT = (CURVE_X - ARC_STROKE[weight] / 2) * scale
		v.P.box:ClearAllPoints()
		v.P.box:SetPoint("RIGHT", outer, "LEFT", bowP - hud.gap, -6)
		v.T.box:ClearAllPoints()
		v.T.box:SetPoint("LEFT", v.th, "RIGHT", hud.gap - bowT, -6)
		return 2 * (hud.spread + 2 * w + hud.gap + TEXT_W), h
	end
	return v
end

local function MakeBrackets()
	local v = { style = "BRACKETS" }
	v.hp = NewBar(root, true)
	v.mp = NewBar(root, true)
	v.th = NewBar(root, true)
	AddHealBar(v.hp)
	AddHealBar(v.th)
	v.P = SideText(root, true)
	v.T = SideText(root, false)
	function v.Layout()
		local h = hud.height * 0.85
		local size = BRACKET[Weight()]
		v.hp:SetSize(size[1], h)
		v.mp:SetSize(size[2], h)
		v.th:SetSize(size[1], h)
		v.hp:ClearAllPoints()
		v.hp:SetPoint("RIGHT", root, "CENTER", -hud.spread, 0)
		v.mp:ClearAllPoints()
		v.mp:SetPoint("RIGHT", v.hp, "LEFT", -4, 0)
		v.th:ClearAllPoints()
		v.th:SetPoint("LEFT", root, "CENTER", hud.spread, 0)
		local outer = hud.showPower and v.mp or v.hp
		v.P.box:ClearAllPoints()
		v.P.box:SetPoint("RIGHT", outer, "LEFT", -hud.gap, -6)
		v.T.box:ClearAllPoints()
		v.T.box:SetPoint("LEFT", v.th, "RIGHT", hud.gap, -6)
		return 2 * (hud.spread + size[1] + size[2] + 4 + hud.gap + TEXT_W), hud.height
	end
	return v
end

-- Slab and Hairline: the same two blocks; `sizes` is how thick the lines are.
local function MakeBlocks(style, sizes, bigSize)
	local v = { style = style, sizes = sizes }
	v.P = SlabSide(root, false, bigSize)
	v.T = SlabSide(root, true, bigSize)
	v.hp, v.mp, v.th = v.P.bar, v.P.mp, v.T.bar
	v.T.mp:Hide() -- the target's power row holds its combo points instead
	AddHealBar(v.hp)
	AddHealBar(v.th)
	function v.Layout()
		local size = sizes[Weight()]
		for _, t in ipairs({ v.P, v.T }) do
			t.bar:SetHeight(size[1])
			t.mp:SetHeight(size[2])
		end
		local inner = math.max(20, hud.spread - 60)
		v.P.box:ClearAllPoints()
		v.P.box:SetPoint("RIGHT", root, "CENTER", -inner, 0)
		v.T.box:ClearAllPoints()
		v.T.box:SetPoint("LEFT", root, "CENTER", inner, 0)
		return 2 * (inner + SLAB_W), 120
	end
	return v
end

local function MakeSlab() return MakeBlocks("SLAB", SLAB, 46) end
local function MakeHairline() return MakeBlocks("HAIRLINE", HAIRLINE, 52) end

---------------------------------------------------------------------------
-- Updating
---------------------------------------------------------------------------

local function PlayerColour(powerColour)
	if not hud.classColour then return COLOUR.value end
	local colour = Style.UnitColour("player")
	-- Class blue beside mana blue: health goes white so the two read apart.
	if hud.showPower and TooClose(colour, powerColour) then return COLOUR.value end
	return colour
end

local function PowerLine(fs, unit, withWord)
	local _, token = UnitPowerType(unit)
	token = Plain(token)
	local word = token and POWER_WORD[token] or ""
	local prefix = (withWord and word ~= "") and (word .. " ") or ""
	if token == "MANA" then
		fs:SetFormattedText("%s%.0f%%", prefix, PowerPercent(unit))
	else
		fs:SetFormattedText("%s%s", prefix, AbbreviateLargeNumbers(UnitPower(unit)))
	end
	return word
end

function HUD.UpdatePlayer()
	if not view then return end
	local unit, P = "player", view.P
	local dead = Plain(UnitIsDeadOrGhost(unit))
	local powerColour = Style.PowerColour(unit)
	local colour = dead and Style.DEAD or PlayerColour(powerColour)
	Paint(P.big, COLOUR.value)

	local r, g, b = colour.r or colour[1], colour.g or colour[2], colour.b or colour[3]
	view.hp:SetStatusBarColor(r, g, b)
	Fill(view.hp, unit)
	ShowHeals(view.hp, unit, P.heal, dead)

	view.mp:SetShown(hud.showPower and true or false)
	if hud.showPower then
		view.mp:SetStatusBarColor(powerColour.r, powerColour.g, powerColour.b)
		Fill(view.mp, unit, true)
	end

	local level = LevelText(unit)
	if P.slab then
		SetName(P.name, unit)
		P.level:SetText(level)
	else
		SetName(P.name, unit, "  ·  " .. level)
	end
	if dead then
		P.big:SetText(Plain(UnitIsGhost(unit)) and "GHOST" or "DEAD")
		P.pct:SetText("")
	else
		P.big:SetText(AbbreviateLargeNumbers(UnitHealth(unit)))
		P.pct:SetFormattedText("%.0f%%", ns.HealthPercent(unit))
	end

	if P.slab then
		P.rowLeft:SetShown(hud.showPower and true or false)
		P.rowRight:SetShown(hud.showPower and true or false)
		if hud.showPower then
			Paint(P.rowRight, powerColour)
			P.rowLeft:SetText(PowerLine(P.rowRight, unit, false))
		end
	else
		if hud.showPower then
			Paint(P.line, powerColour)
			PowerLine(P.line, unit, true)
		else
			P.line:SetText("")
		end
		P.status:SetText("")
		P.threat:SetText("")
	end
end

-- Your threat on the target, as text: "THREAT 87%" in the threat colour (or
-- plain when the game keeps it secret).
local function UpdateThreat(fs)
	if not (db.target.threat and Plain(UnitCanAttack("player", "target"))) then fs:SetText("") return end
	local t = StzxUI.Threat.Read("player", "target")
	if not t then fs:SetText("") return end
	if t.secret then
		fs:SetFormattedText("THREAT %.0f%%", t.percent)
		Paint(fs, COLOUR.label)
	elseif t.percent and t.percent > 0 then
		fs:SetFormattedText("THREAT %.0f%%", t.percent)
		fs:SetTextColor(StzxUI.Threat.Colour(t.status))
	else
		fs:SetText("")
	end
end

local function TargetShown()
	return hud.showTarget and (testing or Plain(UnitExists("target"))) and true or false
end

-- Made-up numbers for move mode's test frames (no unit is read).
local function SampleTarget(T)
	local c = Style.REACTION.hostile
	view.th:SetStatusBarColor(c.r, c.g, c.b)
	view.th:SetMinMaxValues(0, 100)
	view.th:SetValue(67)
	if view.th.healClip then view.th.healClip:Hide() end
	if view.th.healArc then view.th.healArc:Hide() end
	Paint(T.big, c)
	T.heal:SetText("")
	if T.slab then
		T.name:SetText("BURLY ROCKJAW TROGG")
		T.level:SetText("12")
		T.big:SetText("1,764")
		T.pct:SetText("67%")
		T.rowLeft:SetText("TARGETING")
		T.rowRight:SetText("YOU")
		Paint(T.rowRight, COLOUR.warn)
		T.threat:SetText("")
	else
		T.name:SetText("BURLY ROCKJAW TROGG  ·  12")
		T.big:SetText("67%")
		T.pct:SetText("")
		T.line:SetText("1,764 HP")
		T.status:SetText("ON YOU")
		Paint(T.status, COLOUR.warn)
		T.threat:SetText("THREAT 100%")
		Paint(T.threat, COLOUR.warn)
	end
end

function HUD.UpdateTarget()
	if not view then return end
	local T = view.T
	local shown = TargetShown()
	view.th:SetShown(shown)
	T.box:SetShown(shown)
	HUD.UpdateCombo()
	if not shown then return end
	if testing and not Plain(UnitExists("target")) then SampleTarget(T) return end

	local unit = "target"
	local dead = Plain(UnitIsDeadOrGhost(unit))
	local colour = dead and Style.DEAD or Style.UnitColour(unit)
	view.th:SetStatusBarColor(colour.r, colour.g, colour.b)
	Fill(view.th, unit)
	ShowHeals(view.th, unit, T.heal, dead)
	Paint(T.big, colour)

	local level, kind = LevelText(unit)
	-- Who it's after: you (in red), someone else, or no one.
	local hasTarget = Plain(UnitExists("targettarget"))
	local onYou = hasTarget and Plain(UnitIsUnit("targettarget", "player"))

	if T.slab then
		SetName(T.name, unit)
		T.level:SetText(level)
		if kind == "elite" or kind == "rareelite" or kind == "worldboss" then Paint(T.level, COLOUR.elite)
		elseif kind == "rare" then Paint(T.level, COLOUR.rare)
		else Paint(T.level, COLOUR.label) end
		if dead then
			T.big:SetText("DEAD")
			T.pct:SetText("")
		else
			T.big:SetText(AbbreviateLargeNumbers(UnitHealth(unit)))
			T.pct:SetFormattedText("%.0f%%", ns.HealthPercent(unit))
		end
		if hasTarget then
			T.rowLeft:SetText("TARGETING")
			if onYou then
				T.rowRight:SetText("YOU")
				Paint(T.rowRight, COLOUR.warn)
			else
				SetName(T.rowRight, "targettarget")
				Paint(T.rowRight, COLOUR.label)
			end
		else
			T.rowLeft:SetText("")
			T.rowRight:SetText("")
		end
	else
		SetName(T.name, unit, "  ·  " .. level)
		T.pct:SetText("")
		if dead then
			T.big:SetText("DEAD")
			T.line:SetText("")
		else
			T.big:SetFormattedText("%.0f%%", ns.HealthPercent(unit))
			T.line:SetFormattedText("%s HP", AbbreviateLargeNumbers(UnitHealth(unit)))
		end
		if onYou then
			T.status:SetText("ON YOU")
			Paint(T.status, COLOUR.warn)
		else
			T.status:SetText("")
		end
	end
	UpdateThreat(T.threat)
end

-- Combo points (rogue, druid in cat form) on the target side. The pips
-- fill themselves from the possibly secret count (ComboPoints.lua).
function HUD.UpdateCombo()
	local combo = view and view.combo
	if not combo then return end
	local on = db.target.comboPoints and StzxUI.Combo.InUse() and TargetShown()
		and (testing or Plain(UnitCanAttack("player", "target")) ~= false)
	combo:SetShown(on and true or false)
	if on then StzxUI.Combo.Fill(combo) end
end

function HUD.Refresh()
	if not view then return end
	HUD.UpdatePlayer()
	HUD.UpdateTarget()
	if view.auras then
		ns.UpdateAuras(view.auras)
	end
end

---------------------------------------------------------------------------
-- Layout: sizes and spots from the settings
---------------------------------------------------------------------------

-- The HUD's box changes size with the settings; keep its middle where it
-- was (move mode remembers the top-left corner).
local function KeepCentred(width, height)
	local oldW, oldH = root.boxW, root.boxH
	root.boxW, root.boxH = width, height
	local profile = StzxUI.profile
	local saved = profile and profile.positions and profile.positions.HUD
	if oldW and type(saved) == "table" and tonumber(saved.x) and tonumber(saved.y) then
		local scale = tonumber(profile.scales and profile.scales.HUD) or 1
		saved.x = saved.x + (oldW - width) * scale / 2
		saved.y = saved.y + (height - oldH) * scale / 2
	end
end

function HUD.Layout()
	if not view then return end
	local width, height = view.Layout()
	root:SetSize(width, height)
	KeepCentred(width, height)
	StzxUI:SetMoverSize("HUD", width, height)

	-- Combo points: under the target's numbers (Slab: in its power row).
	local combo, T = view.combo, view.T
	combo:ClearAllPoints()
	if T.slab then
		combo:Layout(SLAB_W * 0.6, math.max(4, view.sizes[Weight()][2] + 2))
		combo:SetPoint("TOPRIGHT", T.rowLeft, "BOTTOMRIGHT", 0, -4)
		combo:SetPoint("RIGHT", T.box, "RIGHT")
	else
		combo:Layout(150, 7)
		combo:SetPoint("TOPLEFT", T.threat, "BOTTOMLEFT", 0, -4)
	end

	-- Your target's buffs and debuffs, under its side.
	local auras = view.auras
	if auras then
		auras:ClearAllPoints()
		if T.slab then
			auras:SetPoint("TOPRIGHT", T.box, "BOTTOMRIGHT", 0, 4)
		else
			auras:SetPoint("TOPLEFT", combo, "BOTTOMLEFT", 0, 6)
		end
	end
	HUD.ApplyClicks()
	HUD.Refresh()
end

---------------------------------------------------------------------------
-- Clicks (secure unit buttons, optional)
---------------------------------------------------------------------------

local function ClickButton(name, unit, over)
	local button = CreateFrame("Button", name, root, "SecureUnitButtonTemplate")
	button:SetAttribute("unit", unit)
	button:SetAttribute("*type1", "target")
	button:SetAttribute("*type2", "togglemenu")
	button:RegisterForClicks("AnyUp")
	button:SetAllPoints(over)
	button:SetFrameLevel(over:GetFrameLevel() + 5)
	button:SetScript("OnEnter", function(self)
		GameTooltip_SetDefaultAnchor(GameTooltip, self)
		GameTooltip:SetUnit(unit)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	button:EnableMouse(false)
	return button
end

-- Turn the click areas on or off (secure: out of combat only, else after).
local clickWaiter
function HUD.ApplyClicks()
	if not (view and view.clickPlayer) then return end
	if InCombatLockdown() then
		clickWaiter = clickWaiter or CreateFrame("Frame")
		clickWaiter:RegisterEvent("PLAYER_REGEN_ENABLED")
		clickWaiter:SetScript("OnEvent", function(self)
			self:UnregisterAllEvents()
			HUD.ApplyClicks()
		end)
		return
	end
	local on = hud.clickable and true or false
	view.clickPlayer:EnableMouse(on)
	view.clickTarget:EnableMouse(on)
end

---------------------------------------------------------------------------
-- Building
---------------------------------------------------------------------------

-- A small stand-in "frame" for the shared aura row (Auras.lua): the target
-- unit, the target frame's aura settings, always below, and the HUD's own
-- on/off switch.
local function MakeAuraAnchor(parent, right)
	local anchor = CreateFrame("Frame", nil, parent)
	anchor:SetSize(right and SLAB_W or TEXT_W, 1)
	anchor:EnableMouse(false)
	anchor.unit = "target"
	anchor.side = right and "RIGHT" or "LEFT"
	anchor.dims = { width = right and SLAB_W or TEXT_W }
	anchor.settings = setmetatable({}, { __index = function(_, key)
		if key == "auraPosition" then return "BELOW" end
		if key == "showBuffs" or key == "showDebuffs" then
			return hud.targetAuras and db.target[key]
		end
		return db.target[key]
	end })
	-- Only used where the client has no aura rows: StzxUI reads them itself.
	anchor:SetScript("OnEvent", function(self) ns.UpdateAuras(self) end)
	ns.CreateAuraContainer(anchor)
	return anchor
end

local MAKERS = { ARCS = MakeArcs, BRACKETS = MakeBrackets, SLAB = MakeSlab, HAIRLINE = MakeHairline }

IsOn = function(settings)
	return MAKERS[(settings or db).hudStyle] ~= nil
end
HUD.IsOn = IsOn

local function OnEvent(_, event, unit)
	if event == "PLAYER_TARGET_CHANGED" or event == "PLAYER_ENTERING_WORLD" then
		-- Someone new: the aura row starts over.
		if view.auras then StzxUI.Auras.UnitChanged(view.auras.auraContainer) end
		HUD.Refresh()
	elseif event == "UNIT_TARGET" then
		HUD.UpdateTarget()
	elseif event == "UNIT_THREAT_LIST_UPDATE" or event == "UNIT_THREAT_SITUATION_UPDATE"
		or event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" then
		if TargetShown() then UpdateThreat(view.T.threat) end
	elseif unit == "player" then
		HUD.UpdatePlayer()
	elseif unit == "target" then
		HUD.UpdateTarget()
	end
end

-- Called by the module when a HUD style is picked (out of combat).
function HUD.Build(unitFramesDB)
	db, hud = unitFramesDB, unitFramesDB.hud
	if not IsOn(db) or root then return root end

	root = CreateFrame("Frame", "StzxUIHUD", UIParent)
	root:SetFrameStrata("LOW")
	root:SetSize(600, 220)
	root:EnableMouse(false)
	view = MAKERS[db.hudStyle]()
	view.combo = StzxUI.Combo.CreateRow(root)
	view.combo:SetFrameLevel(root:GetFrameLevel() + 5)
	view.auras = MakeAuraAnchor(root, view.T.slab)
	view.clickPlayer = ClickButton("StzxUIHUDPlayerButton", "player", view.P.box)
	view.clickTarget = ClickButton("StzxUIHUDTargetButton", "target", view.T.box)
	RegisterUnitWatch(view.clickTarget) -- shows only while you have a target

	StzxUI:RegisterMover("HUD", root, {
		label = "HUD (you and your target)",
		category = "Unit frames",
		default = { "CENTER", "CENTER", 0, -40 },
		-- Ctrl + mouse wheel in move mode: the sides closer or further apart.
		widthWheel = function(delta)
			hud.spread = math.max(60, math.min(400, hud.spread + (delta > 0 and 10 or -10)))
			HUD.Layout()
		end,
	})

	for _, event in ipairs({ "UNIT_HEALTH", "UNIT_MAXHEALTH", "UNIT_POWER_FREQUENT", "UNIT_MAXPOWER",
		"UNIT_DISPLAYPOWER", "UNIT_NAME_UPDATE", "UNIT_LEVEL", "UNIT_FACTION", "UNIT_FLAGS",
		"UNIT_CONNECTION", "UNIT_CLASSIFICATION_CHANGED" }) do
		root:RegisterUnitEvent(event, "player", "target")
	end
	pcall(root.RegisterUnitEvent, root, "UNIT_HEAL_PREDICTION", "player", "target")
	root:RegisterUnitEvent("UNIT_TARGET", "target")
	root:RegisterUnitEvent("UNIT_THREAT_LIST_UPDATE", "target")
	root:RegisterUnitEvent("UNIT_THREAT_SITUATION_UPDATE", "player")
	root:RegisterEvent("PLAYER_TARGET_CHANGED")
	root:RegisterEvent("PLAYER_ENTERING_WORLD")
	root:RegisterEvent("PLAYER_REGEN_DISABLED")
	root:RegisterEvent("PLAYER_REGEN_ENABLED")
	root:SetScript("OnEvent", OnEvent)
	StzxUI.Combo.OnChange(HUD.UpdateCombo)

	-- Move mode's test frames: a made-up target so the target side can be placed.
	StzxUI:RegisterTestMode("hud", function(on)
		testing = on
		HUD.UpdateTarget()
	end)

	HUD.Layout()
	return root
end

-- Shared with the Flanks party look (Flanks.lua).
HUD.NewBar, HUD.AddHealBar, HUD.Text, HUD.Paint, HUD.COLOUR = NewBar, AddHealBar, Text, Paint, COLOUR
HUD.NUMBER_FONT, HUD.LABEL_FONT = NUMBER_FONT, LABEL_FONT
function HUD.Settings() return hud end

-- For tests.
function HUD.View() return view end
function HUD.Root() return root end
