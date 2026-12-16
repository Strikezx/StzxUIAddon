-- StzxUI core: Skin
-- StzxUI's look for frames StzxUI didn't make: Blizzard's windows (the
-- Skins section), the tooltip, and later other addons' windows.
--
-- The look: a near-black fill, a 1-pixel edge in the skin colour (StzxUI's
-- accent, your class colour, or black) drawn above everything in the window,
-- a darker title strip with an accent line under it, flat tabs and buttons,
-- a flat close button and slim scrollbars. With the "full" level, everything
-- inside a window too: panels get black backgrounds with softer accent
-- edges, bars go flat, checkboxes become flat boxes, list rows lose their
-- art. Anything with an icon (items, spells, talents) and anything
-- protected is never touched.
--
-- How it stays safe:
--   * only looks change: Blizzard's art is made invisible (alpha 0) and
--     StzxUI's own textures are added underneath. No secure attributes, no
--     anchors of Blizzard's frames, no scripts replaced (only hooked).
--   * nothing is written onto Blizzard's frames: StzxUI keeps its own notes
--     in tables keyed by frame, so Blizzard's code never reads anything of ours.
--   * callers skin out of combat (the Skins section waits for combat to end).
--
-- StzxUI.Skin.Window(frame)          a whole window: frame art, title, close button, inset, tabs, and
--                                    (unless controls == false) the buttons and scrollbars inside it
-- StzxUI.Skin.Backdrop(frame, opts)  fill + edge on any frame; returns the backdrop
-- StzxUI.Skin.Button / CloseButton / Tab / ScrollBar / Inset (frame)
-- StzxUI.Skin.SetColourMode("ACCENT" | "CLASS" | "BLACK"); StzxUI.Skin.SetOpacity(0.5 .. 1)

local StzxUI = _G.StzxUI

local Skin = {}
StzxUI.Skin = Skin

local FONT = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
local FLAT = "Interface\\Buttons\\WHITE8x8"
-- The window background: StzxUI.BACKGROUND (set by the accent choice), read
-- when a window is skinned.
local function FILL_NOW()
	local bg = StzxUI.BACKGROUND
	return { bg.r, bg.g, bg.b }
end
local TITLE = { 0, 0, 0 }
local SOFT_ALPHA = 0.45 -- buttons, tabs, panels: the skin colour, quieter

local skinned = setmetatable({}, { __mode = "k" })  -- frame -> what it was skinned as
local edges = setmetatable({}, { __mode = "k" })    -- texture -> "accent" | "soft"
local fills = setmetatable({}, { __mode = "k" })    -- texture -> its base alpha (scaled by opacity)
local tabs = setmetatable({}, { __mode = "k" })     -- tab -> its StzxUI parts
local sideTabs = setmetatable({}, { __mode = "k" }) -- side tab -> its backdrop
local PaintSideTab -- defined with the side tabs, below
local washes = setmetatable({}, { __mode = "k" })   -- StzxUI button -> its accent wash texture
local PaintWash -- defined with StzxUI's own buttons, below
local mode, opacity = "ACCENT", 0.92
local barMode, barKeepOwn = "CLASS", true -- Blizzard's coloured bars: CLASS or ACCENT; keep reputation colours
local colouredBars = setmetatable({}, { __mode = "k" }) -- bar -> the colour Blizzard last gave it (or true)
local PaintColouredBar -- defined with the bars, below
local level = "FULL" -- FULL: everything inside windows too; FRAMES: window frames, tabs, buttons only

---------------------------------------------------------------------------
-- Colours
---------------------------------------------------------------------------

function Skin.EdgeColour()
	if mode == "BLACK" then return 0, 0, 0 end
	if mode == "CLASS" then
		local _, class = UnitClass("player")
		local c = class and C_ClassColor and C_ClassColor.GetClassColor(class)
		if c then return c.r, c.g, c.b end
	end
	local A = StzxUI.ACCENT
	return A.r, A.g, A.b
end

local function PaintEdge(texture)
	local r, g, b = Skin.EdgeColour()
	if edges[texture] == "soft" then
		if mode == "BLACK" then r, g, b = 0.22, 0.22, 0.25 end -- black on black wouldn't show
		texture:SetColorTexture(r, g, b, SOFT_ALPHA)
	else
		texture:SetColorTexture(r, g, b, 1)
	end
end

local function PaintFill(texture)
	local f = fills[texture]
	texture:SetColorTexture(f.r, f.g, f.b, f.a * opacity)
end

-- Re-colour everything StzxUI has skinned (after a settings change).
function Skin.Refresh()
	for texture in pairs(edges) do PaintEdge(texture) end
	for texture in pairs(fills) do PaintFill(texture) end
	for tab in pairs(tabs) do Skin.PaintTab(tab) end
	for tab in pairs(sideTabs) do PaintSideTab(tab) end
	for _, wash in pairs(washes) do PaintWash(wash) end
	for bar in pairs(colouredBars) do PaintColouredBar(bar) end
end

-- One backdrop's edge in a colour of its own (e.g. a tooltip in its item's
-- quality colour), and back to the skin colour.
function Skin.SetEdgeColour(backdrop, r, g, b)
	for _, line in ipairs(backdrop.edges) do line:SetColorTexture(r, g, b, 1) end
end
function Skin.ResetEdges(backdrop)
	for _, line in ipairs(backdrop.edges) do PaintEdge(line) end
end

function Skin.SetColourMode(newMode) mode = newMode or "ACCENT"; Skin.Refresh() end
function Skin.SetLevel(newLevel) level = newLevel or "FULL" end
-- Blizzard's coloured bars (skills, reputation, pet experience): "CLASS" or
-- "ACCENT", and whether a bar Blizzard colours itself (reputation by
-- standing) keeps that colour.
function Skin.SetBarColour(newMode, keepOwn)
	barMode = newMode or "CLASS"
	barKeepOwn = keepOwn ~= false
	Skin.Refresh()
end

-- The fill colour for those bars: a slightly deeper shade of the class or
-- accent colour, so the white numbers on top stay readable.
local BAR_SHADE = 0.75
function Skin.BarColour()
	local r, g, b
	if barMode == "CLASS" then
		local _, class = UnitClass("player")
		local c = class and C_ClassColor and C_ClassColor.GetClassColor(class)
		if c then r, g, b = c.r, c.g, c.b end
	end
	if not r then
		local A = StzxUI.ACCENT
		r, g, b = A.r, A.g, A.b
	end
	return r * BAR_SHADE, g * BAR_SHADE, b * BAR_SHADE
end

function Skin.SetOpacity(value) opacity = math.max(0.3, math.min(1, value or 0.92)); Skin.Refresh() end
function Skin.IsSkinned(frame) return skinned[frame] ~= nil end

---------------------------------------------------------------------------
-- Building blocks
---------------------------------------------------------------------------

-- A frame of StzxUI's own inside someone else's (marked, so the deep pass
-- never strips it).
local function OwnFrame(parent)
	local f = CreateFrame("Frame", nil, parent)
	f:EnableMouse(false)
	skinned[f] = "stzxui"
	return f
end

local function Hide(region)
	if region and region.SetAlpha then region:SetAlpha(0) end
end

local function Fill(frame, layer, sub, colour, alpha)
	local texture = frame:CreateTexture(nil, layer, nil, sub)
	fills[texture] = { r = colour[1], g = colour[2], b = colour[3], a = alpha }
	PaintFill(texture)
	return texture
end

-- Four 1-pixel lines round `frame`'s edge, drawn on `host`.
local function Edges(host, frame, kind)
	local list = {}
	for _, e in ipairs({ { "TOPLEFT", "TOPRIGHT", true }, { "BOTTOMLEFT", "BOTTOMRIGHT", true },
		{ "TOPLEFT", "BOTTOMLEFT", false }, { "TOPRIGHT", "BOTTOMRIGHT", false } }) do
		local line = host:CreateTexture(nil, "BORDER", nil, 7)
		line:SetPoint(e[1], frame, e[1])
		line:SetPoint(e[2], frame, e[2])
		if e[3] then line:SetHeight(1) else line:SetWidth(1) end
		edges[line] = kind or "accent"
		PaintEdge(line)
		list[#list + 1] = line
	end
	return list
end

-- A dark fill with a 1-pixel edge, drawn underneath `frame`'s own content.
-- opts: { edge = "accent" | "soft", fill = {r,g,b}, alpha = 0.92 }
function Skin.Backdrop(frame, opts)
	opts = opts or {}
	local fill = Fill(frame, "BACKGROUND", -8, opts.fill or FILL_NOW(), opts.alpha or 1)
	fill:SetAllPoints(frame)
	return { fill = fill, edges = Edges(frame, frame, opts.edge) }
end

---------------------------------------------------------------------------
-- Controls
---------------------------------------------------------------------------

local function HoverEdges(frame, list)
	frame:HookScript("OnEnter", function()
		local r, g, b = Skin.EdgeColour()
		for _, line in ipairs(list) do line:SetColorTexture(r, g, b, 1) end
	end)
	frame:HookScript("OnLeave", function()
		for _, line in ipairs(list) do PaintEdge(line) end
	end)
end

-- Blizzard's red panel button (Left / Middle / Right pieces): flat instead.
function Skin.Button(button)
	if not button or skinned[button] then return end
	skinned[button] = "button"
	for _, key in ipairs({ "Left", "Middle", "Right", "LeftSeparator", "RightSeparator" }) do Hide(button[key]) end
	if button.GetNormalTexture then Hide(button:GetNormalTexture()) end
	if button.GetPushedTexture then Hide(button:GetPushedTexture()) end
	if button.GetDisabledTexture then Hide(button:GetDisabledTexture()) end
	if button.GetHighlightTexture then Hide(button:GetHighlightTexture()) end
	local back = Skin.Backdrop(button, { edge = "soft", fill = { 0.05, 0.055, 0.07 } })
	HoverEdges(button, back.edges)
end

-- StzxUI's own buttons (options window, move mode, StzxUI's windows): the
-- flat button above plus a wash of the accent colour, brighter on hover and
-- when pressed, and white text. So the red WoW button turns StzxUI blue (or
-- whichever accent is chosen).
local WASH = { idle = 0.16, hover = 0.30, down = 0.45 }
function PaintWash(texture, state)
	local A = StzxUI.ACCENT
	texture:SetColorTexture(A.r, A.g, A.b, WASH[state or "idle"])
end
function Skin.StzxButton(button)
	if not button or washes[button] then return end
	Skin.Button(button)
	local wash = button:CreateTexture(nil, "BACKGROUND", nil, -7) -- over the dark fill, under the text
	wash:SetAllPoints(button)
	washes[button] = wash
	PaintWash(wash)
	button:HookScript("OnEnter", function() PaintWash(wash, "hover") end)
	button:HookScript("OnLeave", function() PaintWash(wash) end)
	button:HookScript("OnMouseDown", function() PaintWash(wash, "down") end)
	button:HookScript("OnMouseUp", function(self) PaintWash(wash, self:IsMouseOver() and "hover" or nil) end)
	if button.SetNormalFontObject then
		button:SetNormalFontObject("GameFontHighlight")
		button:SetHighlightFontObject("GameFontHighlight")
		button:SetDisabledFontObject("GameFontDisable")
	end
end

-- An input box (Blizzard's InputBoxTemplate: Left / Middle / Right pieces): flat, soft edge.
function Skin.EditBox(box)
	if not box or skinned[box] then return end
	skinned[box] = "editbox"
	for _, key in ipairs({ "Left", "Middle", "Right" }) do Hide(box[key]) end
	local back = OwnFrame(box)
	back:SetPoint("TOPLEFT", -5, 0)
	back:SetPoint("BOTTOMRIGHT", 0, 0)
	back:SetFrameLevel(math.max(0, box:GetFrameLevel() - 1))
	local b = Skin.Backdrop(back, { edge = "soft", fill = { 0, 0, 0 }, alpha = 0.6 })
	box:HookScript("OnEditFocusGained", function()
		local r, g, bl = Skin.EdgeColour()
		for _, line in ipairs(b.edges) do line:SetColorTexture(r, g, bl, 1) end
	end)
	box:HookScript("OnEditFocusLost", function() for _, line in ipairs(b.edges) do PaintEdge(line) end end)
end

-- The red X in a window's corner: a flat square with an x.
function Skin.CloseButton(button)
	if not button or skinned[button] then return end
	skinned[button] = "close"
	if button.GetNormalTexture then Hide(button:GetNormalTexture()) end
	if button.GetPushedTexture then Hide(button:GetPushedTexture()) end
	if button.GetDisabledTexture then Hide(button:GetDisabledTexture()) end
	if button.GetHighlightTexture then Hide(button:GetHighlightTexture()) end
	-- Its own box, a little inside the button's (Blizzard's is 24 px with padding).
	local box = OwnFrame(button)
	box:SetPoint("TOPLEFT", 4, -4)
	box:SetPoint("BOTTOMRIGHT", -4, 4)
	box:EnableMouse(false)
	local back = Skin.Backdrop(box, { edge = "soft", fill = { 0.10, 0.10, 0.11 } })
	local x = box:CreateFontString(nil, "OVERLAY")
	x:SetFont(FONT, 12, "")
	x:SetPoint("CENTER", 0, 1)
	x:SetText("x")
	x:SetTextColor(0.8, 0.8, 0.8)
	button:HookScript("OnEnter", function()
		local r, g, b = Skin.EdgeColour()
		x:SetTextColor(r, g, b)
		for _, line in ipairs(back.edges) do line:SetColorTexture(r, g, b, 1) end
	end)
	button:HookScript("OnLeave", function()
		x:SetTextColor(0.8, 0.8, 0.8)
		for _, line in ipairs(back.edges) do PaintEdge(line) end
	end)
end

-- A window tab: flat, with an accent line along the top of the chosen one.
local function TabSelected(tab)
	if tab.LeftActive then return tab.LeftActive:IsShown() end
	if tab.IsEnabled then return not tab:IsEnabled() end -- old tabs: the chosen one is disabled
	return false
end

function Skin.PaintTab(tab)
	local parts = tabs[tab]
	if not parts then return end
	local selected = TabSelected(tab)
	parts.top:SetShown(selected)
	local f = fills[parts.back.fill]
	if selected then f.r, f.g, f.b = 0.08, 0.09, 0.11 else f.r, f.g, f.b = 0.02, 0.022, 0.028 end
	PaintFill(parts.back.fill)
	local text = tab.Text or (tab.GetFontString and tab:GetFontString())
	if text then
		if selected then text:SetTextColor(1, 1, 1) else text:SetTextColor(0.65, 0.65, 0.68) end
	end
end

local tabHooked = false
local function HookTabs()
	if tabHooked then return end
	tabHooked = true
	if PanelTemplates_SelectTab then hooksecurefunc("PanelTemplates_SelectTab", Skin.PaintTab) end
	if PanelTemplates_DeselectTab then hooksecurefunc("PanelTemplates_DeselectTab", Skin.PaintTab) end
end

function Skin.Tab(tab)
	if not tab or skinned[tab] then return end
	skinned[tab] = "tab"
	HookTabs()
	for _, texture in ipairs(tab.TabTextures or {}) do Hide(texture) end
	for _, key in ipairs({ "Left", "Middle", "Right", "LeftActive", "MiddleActive", "RightActive",
		"LeftHighlight", "MiddleHighlight", "RightHighlight", "LeftDisabled", "MiddleDisabled", "RightDisabled" }) do
		Hide(tab[key])
	end
	if tab.GetHighlightTexture then Hide(tab:GetHighlightTexture()) end
	-- Inset a little so neighbouring tabs don't touch.
	local box = OwnFrame(tab)
	box:SetPoint("TOPLEFT", 3, -3)
	box:SetPoint("BOTTOMRIGHT", -3, 3)
	box:SetFrameLevel(math.max(0, tab:GetFrameLevel() - 1))
	box:EnableMouse(false)
	local back = Skin.Backdrop(box, { edge = "soft", fill = { 0.07, 0.075, 0.085 } })
	local top = box:CreateTexture(nil, "OVERLAY")
	top:SetPoint("TOPLEFT")
	top:SetPoint("TOPRIGHT")
	top:SetHeight(2)
	edges[top] = "accent"
	PaintEdge(top)
	tabs[tab] = { back = back, top = top }
	Skin.PaintTab(tab)
end

-- Side tabs (LargeSideTabButtonTemplate: the round icon tabs down the side of
-- the Character window): a square, cropped icon in a black box; the chosen
-- one edged in the full skin colour. Re-painted after Blizzard's SetChecked.
function PaintSideTab(tab)
	local back = sideTabs[tab]
	if not back then return end
	local chosen = tab.SelectedTexture and tab.SelectedTexture:IsShown()
	for _, line in ipairs(back.edges) do
		if chosen then
			local r, g, b = Skin.EdgeColour()
			line:SetColorTexture(r, g, b, 1)
		else
			PaintEdge(line)
		end
	end
end

function Skin.SideTab(tab)
	if not tab or skinned[tab] then return end
	skinned[tab] = "sidetab"
	Hide(tab.Background)
	Hide(tab.SelectedTexture)
	local icon = tab.Icon
	if icon then
		if tab.Mask and icon.RemoveMaskTexture then icon:RemoveMaskTexture(tab.Mask) end
		icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	end
	local box = OwnFrame(tab)
	if icon then
		box:SetPoint("TOPLEFT", icon, "TOPLEFT", -2, 2)
		box:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 2, -2)
	else
		box:SetAllPoints()
	end
	box:SetFrameLevel(math.max(0, tab:GetFrameLevel() - 1))
	sideTabs[tab] = Skin.Backdrop(box, { edge = "soft", fill = { 0, 0, 0 }, alpha = 0.85 })
	if tab.SetChecked then hooksecurefunc(tab, "SetChecked", PaintSideTab) end
	PaintSideTab(tab)
end

-- Modern scrollbars (Track and Thumb, each with Begin / Middle / End pieces).
function Skin.ScrollBar(bar)
	if not bar or skinned[bar] or not (bar.Track or bar.Thumb) then return end
	skinned[bar] = "scrollbar"
	local track = bar.Track
	if track then
		for _, key in ipairs({ "Begin", "Middle", "End" }) do Hide(track[key]) end
		local line = Fill(track, "BACKGROUND", -8, { 0, 0, 0 }, 0.5)
		line:SetPoint("TOP")
		line:SetPoint("BOTTOM")
		line:SetWidth(4)
	end
	local thumb = (track and track.Thumb) or bar.Thumb
	if thumb then
		for _, key in ipairs({ "Begin", "Middle", "End" }) do Hide(thumb[key]) end
		local knob = thumb:CreateTexture(nil, "ARTWORK")
		knob:SetPoint("TOP", 0, -1)
		knob:SetPoint("BOTTOM", 0, 1)
		knob:SetWidth(4)
		edges[knob] = "accent"
		PaintEdge(knob)
	end
end

-- A window's inner panel (InsetFrameTemplate): a slightly darker well.
function Skin.Inset(inset)
	if not inset or skinned[inset] then return end
	skinned[inset] = "inset"
	Hide(inset.NineSlice)
	Hide(inset.Bg)
	Skin.Backdrop(inset, { edge = "soft", fill = { 0, 0, 0 }, alpha = 0.35 })
end

---------------------------------------------------------------------------
-- Whole windows
---------------------------------------------------------------------------

-- The window's own decorative textures (old-style windows draw their frame
-- art straight onto the window, in its background and border layers).
local NINE_PIECES = { "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner",
	"TopEdge", "BottomEdge", "LeftEdge", "RightEdge", "Center" }

local function HideOwnArt(frame, keep)
	for _, region in ipairs({ frame:GetRegions() }) do
		if not keep[region] and region.GetObjectType and region:GetObjectType() == "Texture" then
			local layer = region.GetDrawLayer and region:GetDrawLayer()
			if layer == "BACKGROUND" or layer == "BORDER" then Hide(region) end
		end
	end
end

-- Text --------------------------------------------------------------------
-- Blizzard writes quest, gossip, book and letter text in dark brown or black,
-- made for its parchment. On StzxUI's black it can't be read, so:
--   * its dark font objects get light text (titles gold), and
--   * any text still dark in a skinned window is brightened (after Blizzard's
--     quest code colours it, and when a window opens).
local LIGHT = { 0.9, 0.9, 0.9 } -- the dialogue text colour (Skin.SetTextColour)
local brightened = setmetatable({}, { __mode = "k" }) -- text StzxUI re-coloured, re-coloured again on a change
local TITLE_TEXT = { 1, 0.82, 0.25 }
local DARK_FONTS = { "QuestFont", "QuestFontNormalSmall", "QuestFontLeft", "GameFontBlack", "GameFontBlackSmall",
	"GameFontBlackSmall2", "GameFontBlackMedium", "GameFontBlackTiny", "GameFontBlackTiny2", "GameFontNormalMed1",
	"QuestDifficulty_Header" }
local TITLE_FONTS = { "QuestTitleFont", "QuestTitleFontBlackShadow", "QuestFontNormalLarge" }

-- Dialogue text size: the fonts quest and gossip text are written in (not
-- every dark font: GameFontBlack and friends are used for small labels too).
local DIALOGUE_FONTS = { QuestFont = 0, QuestFontNormalSmall = -1, QuestFontLeft = 0, QuestTitleFont = 3,
	QuestTitleFontBlackShadow = 3 }
local textSize -- nil: leave Blizzard's sizes

function Skin.SetTextSize(size) textSize = size end

local function Style(font, r, g, b)
	font:SetTextColor(r, g, b)
	-- A black shadow behind light text makes it stand out on any background.
	if font.SetShadowColor then
		font:SetShadowColor(0, 0, 0, 1)
		font:SetShadowOffset(1, -1)
	end
end

function Skin.LightFonts()
	for _, name in ipairs(DARK_FONTS) do
		local font = _G[name]
		if type(font) == "table" and font.SetTextColor then Style(font, LIGHT[1], LIGHT[2], LIGHT[3]) end
	end
	for _, name in ipairs(TITLE_FONTS) do
		local font = _G[name]
		if type(font) == "table" and font.SetTextColor then Style(font, TITLE_TEXT[1], TITLE_TEXT[2], TITLE_TEXT[3]) end
	end
	if textSize then
		for name, offset in pairs(DIALOGUE_FONTS) do
			local font = _G[name]
			if type(font) == "table" and font.GetFont then
				local file, _, flags = font:GetFont()
				font:SetFont(file or FONT, textSize + offset, flags or "")
			end
		end
	end
end

local function Brighten(fontString)
	local r, g, b = fontString:GetTextColor()
	if brightened[fontString] or (r and (r + g + b) < 0.9) then
		brightened[fontString] = true
		fontString:SetTextColor(LIGHT[1], LIGHT[2], LIGHT[3])
		if fontString.SetShadowColor then
			fontString:SetShadowColor(0, 0, 0, 1)
			fontString:SetShadowOffset(1, -1)
		end
	end
end

-- Text Blizzard colours itself, and may colour again later (the gossip
-- window does): always the dialogue colour. Colour codes written into the
-- text are ignored too, as in Blizzard's own light-text mode (it writes quest
-- names in black that way).
local function ForceBright(fontString)
	if not fontString or not fontString.SetTextColor then return end
	if fontString.SetFixedColor then fontString:SetFixedColor(true) end
	brightened[fontString] = true
	fontString:SetTextColor(LIGHT[1], LIGHT[2], LIGHT[3])
	if fontString.SetShadowColor then
		fontString:SetShadowColor(0, 0, 0, 1)
		fontString:SetShadowOffset(1, -1)
	end
end
Skin.ForceBright = ForceBright

-- The colour dark dialogue text becomes (white, light grey, StzxUI's accent...).
-- Fonts and text already re-coloured follow straight away.
function Skin.SetTextColour(r, g, b)
	LIGHT[1], LIGHT[2], LIGHT[3] = r, g, b
	Skin.LightFonts()
	for fontString in pairs(brightened) do fontString:SetTextColor(r, g, b) end
end

-- Dark text in `frame` (and a few levels down) made light.
function Skin.BrightenText(frame, depth)
	if not frame or not frame.GetRegions then return end
	depth = depth or 6
	for _, region in ipairs({ frame:GetRegions() }) do
		if region:GetObjectType() == "FontString" then Brighten(region) end
	end
	if depth > 1 then
		for _, child in ipairs({ frame:GetChildren() }) do
			if not (child.IsForbidden and child:IsForbidden()) then Skin.BrightenText(child, depth - 1) end
		end
	end
end
Skin.Brighten = Brighten

-- Inside a window ------------------------------------------------------

local function IsPanelButton(child)
	return child.GetObjectType and child:GetObjectType() == "Button" and child.Left and child.Right and child.Middle
end

-- Never restyled: anything showing an icon (item slots, spells, talents,
-- action buttons) and anything protected (it may cast or use something).
local function Untouchable(f)
	if (f.IsForbidden and f:IsForbidden()) or (f.IsProtected and f:IsProtected()) then return true end
	return f.icon ~= nil or f.Icon ~= nil or f.IconTexture ~= nil or f.IconBorder ~= nil
		or f.GetItemButtonIconTexture ~= nil
end

-- A bar (reputation, skill...): flat, on black, with a thin edge. Keeps
-- Blizzard's colour.
function Skin.StatusBar(bar)
	if skinned[bar] then return end
	if Skin.IsColouredBar(bar) then return Skin.ColouredBar(bar) end
	skinned[bar] = "bar"
	local texture = bar:GetStatusBarTexture()
	for _, region in ipairs({ bar:GetRegions() }) do
		if region ~= texture and region:GetObjectType() == "Texture" then Hide(region) end
	end
	for _, key in ipairs({ "LeftTexture", "RightTexture", "MiddleTexture", "BarBG", "Background", "Border" }) do
		Hide(bar[key])
	end
	local r, g, b, a = bar:GetStatusBarColor()
	bar:SetStatusBarTexture(FLAT)
	if r then bar:SetStatusBarColor(r, g, b, a) end
	Skin.Backdrop(bar, { edge = "soft", fill = { 0, 0, 0 }, alpha = 0.7 })
end

-- Blizzard's newer bar on Forever (ColoredProgressBarTemplate: the Skills
-- window, reputation, pet experience). Whatever kind of frame it is, the
-- fill is its own texture (bar.Fill) that Blizzard sizes with SetFillPercent,
-- in a coloured picture (atlas) it sets again on every refresh. So StzxUI
-- keeps that texture, and after each of Blizzard's refreshes swaps the
-- picture for a flat fill in the bar colour (Skin.BarColour). A bar Blizzard
-- tints itself (reputation, by standing) keeps its tint unless the setting
-- says otherwise; plain white (skills) always takes the bar colour.
function Skin.IsColouredBar(bar)
	return bar.Fill ~= nil and bar.FillArea ~= nil and bar.SetFillPercent ~= nil
end

local BAR_HEIGHT = 17 -- tall enough to sit behind the numbers

-- Blizzard's colours (ColorMixin) carry r, g, b.
local function IsWhite(colour)
	return (colour.r or 1) > 0.95 and (colour.g or 1) > 0.95 and (colour.b or 1) > 0.95
end

function PaintColouredBar(bar)
	local fill = bar.Fill
	local own = colouredBars[bar]
	local r, g, b
	if barKeepOwn and type(own) == "table" and own.r and not IsWhite(own) then
		r, g, b = own.r, own.g, own.b
	else
		r, g, b = Skin.BarColour()
	end
	fill:SetTexture(FLAT)
	fill:SetHeight(BAR_HEIGHT)
	fill:SetVertexColor(r, g, b)
end

function Skin.ColouredBar(bar)
	if skinned[bar] then return end
	skinned[bar] = "bar"
	local fill = bar.Fill
	-- Blizzard's rounded track and the rounded mask on the fill go.
	for _, region in ipairs({ bar:GetRegions() }) do
		if region ~= fill and region:GetObjectType() == "Texture" then Hide(region) end
	end
	if bar.Mask and fill.RemoveMaskTexture then fill:RemoveMaskTexture(bar.Mask) end
	-- A dark track the height of the fill, across the fill area, with a thin edge.
	local track = OwnFrame(bar)
	track:SetPoint("LEFT", bar.FillArea, "LEFT")
	track:SetPoint("RIGHT", bar.FillArea, "RIGHT")
	track:SetHeight(BAR_HEIGHT)
	local back = Fill(bar, "BACKGROUND", -8, { 0, 0, 0 }, 0.7)
	back:SetAllPoints(track)
	Edges(bar, track, "soft")
	-- White numbers get a black shadow, readable on any colour.
	if bar.Text and bar.Text.SetShadowColor then
		bar.Text:SetShadowColor(0, 0, 0, 1)
		bar.Text:SetShadowOffset(1, -1)
	end
	colouredBars[bar] = true
	hooksecurefunc(bar, "SetFillTextureByColorType", PaintColouredBar)
	if bar.UpdateBarColor then
		hooksecurefunc(bar, "UpdateBarColor", function(self, colour)
			colouredBars[self] = colour or true
			PaintColouredBar(self)
		end)
	end
	PaintColouredBar(bar)
end

-- A checkbox: a flat box with a square of the skin colour when ticked.
function Skin.CheckBox(box)
	if skinned[box] then return end
	skinned[box] = "checkbox"
	Hide(box:GetNormalTexture())
	Hide(box:GetPushedTexture())
	Hide(box:GetHighlightTexture())
	Hide(box:GetDisabledTexture())
	local size = math.max(10, math.min(16, math.floor(math.min(box:GetWidth(), box:GetHeight()) * 0.5)))
	local square = OwnFrame(box)
	square:SetSize(size, size)
	square:SetPoint("CENTER")
	square:EnableMouse(false)
	local back = Skin.Backdrop(square, { edge = "soft", fill = { 0, 0, 0 }, alpha = 0.8 })
	HoverEdges(box, back.edges)
	box:SetCheckedTexture(FLAT)
	local tick = box:GetCheckedTexture()
	if tick then
		tick:ClearAllPoints()
		tick:SetPoint("TOPLEFT", square, "TOPLEFT", 3, -3)
		tick:SetPoint("BOTTOMRIGHT", square, "BOTTOMRIGHT", -3, 3)
		edges[tick] = "accent" -- coloured with the edges
		PaintEdge(tick)
	end
	if box.GetDisabledCheckedTexture and box:GetDisabledCheckedTexture() then
		local grey = box:GetDisabledCheckedTexture()
		grey:SetTexture(FLAT)
		grey:SetVertexColor(0.4, 0.4, 0.4)
		grey:ClearAllPoints()
		grey:SetPoint("TOPLEFT", square, "TOPLEFT", 3, -3)
		grey:SetPoint("BOTTOMRIGHT", square, "BOTTOMRIGHT", -3, 3)
	end
end

-- Scrollbar arrows: Blizzard's gold arrows toned to grey.
local function GreyArrows(bar)
	for _, key in ipairs({ "Back", "Forward", "ScrollUpButton", "ScrollDownButton" }) do
		local button = bar[key]
		if button and button.GetRegions then
			for _, region in ipairs({ button:GetRegions() }) do
				if region:GetObjectType() == "Texture" and region.SetDesaturated then
					region:SetDesaturated(true)
					region:SetVertexColor(0.75, 0.75, 0.78)
				end
			end
		end
	end
end

-- A panel's own frame art: Blizzard's usual names, and (old-style panels)
-- textures drawn straight onto it in its background and border layers.
-- Returns true if it had any.
local PANEL_PARTS = { "NineSlice", "Border", "Bg", "Background", "TopTileStreaks", "BackgroundTexture" }
local function StripPanel(f)
	local had = false
	for _, key in ipairs(PANEL_PARTS) do
		local part = f[key]
		if type(part) == "table" and part.SetAlpha and part ~= f then
			Hide(part)
			had = true
		end
	end
	for _, region in ipairs({ f:GetRegions() }) do
		if region:GetObjectType() == "Texture" then
			local layer = region:GetDrawLayer()
			if layer == "BACKGROUND" or layer == "BORDER" then
				Hide(region)
				had = true
			end
		end
	end
	return had
end

-- Everything inside a window, `depth` levels down. FRAMES level: only panel
-- buttons, scrollbars and insets; FULL: panels, bars, checkboxes, rows too.
-- Is `f` inside `root` (a few pixels' slack)? Panels bigger than their
-- window get no backdrop, or it would stick out past the window.
local function Inside(f, root)
	local l, r, t, b = f:GetLeft(), f:GetRight(), f:GetTop(), f:GetBottom()
	local L, R, T, B = root:GetLeft(), root:GetRight(), root:GetTop(), root:GetBottom()
	if not (l and r and t and b and L and R and T and B) then return false end
	return l >= L - 4 and r <= R + 4 and t <= T + 4 and b >= B - 4
end

-- Scrolling lists (Blizzard's ScrollBox) make their rows as they're needed:
-- when the list grows, a group opens or you scroll. Rows made after the
-- window was skinned would keep Blizzard's look (gold ticks next to StzxUI
-- squares), so after each of the list's updates its new rows get skinned too.
local watchedLists = setmetatable({}, { __mode = "k" })
local function WatchList(list, depth, root)
	if watchedLists[list] or not list.Update then return end
	watchedLists[list] = true
	hooksecurefunc(list, "Update", function(self)
		if level == "FULL" then Skin.Controls(self, depth, root) end
	end)
end

function Skin.Controls(frame, depth, root)
	depth = depth or (level == "FULL" and 8 or 4)
	root = root or frame
	if depth <= 0 or not frame.GetChildren then return end
	for _, child in ipairs({ frame:GetChildren() }) do
		if not skinned[child] and not Untouchable(child) then
			local kind = child:GetObjectType()
			if IsPanelButton(child) then
				Skin.Button(child)
			elseif child.Track and (child.Track.Thumb or child.Thumb) then
				Skin.ScrollBar(child)
				GreyArrows(child)
			elseif child.layoutType == "InsetFrameTemplate" then
				Skin.Inset(child)
				Skin.Controls(child, depth - 1, root)
			elseif level ~= "FULL" then
				Skin.Controls(child, depth - 1, root)
			elseif kind == "StatusBar" or Skin.IsColouredBar(child) then
				Skin.StatusBar(child)
			elseif kind == "CheckButton" then
				Skin.CheckBox(child)
			elseif kind == "Slider" or kind == "EditBox" or kind == "ScrollFrame" or kind == "Model"
				or kind == "PlayerModel" or kind == "ModelScene" then
				-- Leave these as they are (sliders and text boxes have their own
				-- art that shows how to use them); look inside scroll frames.
				if kind == "ScrollFrame" then Skin.Controls(child, depth - 1, root) end
			else
				if child.ScrollUpButton or child.ScrollDownButton then GreyArrows(child) end
				if child.ForEachFrame and child.GetScrollTarget then WatchList(child, depth - 1, root) end
				local had = StripPanel(child)
				-- Panels (not small things like rows) get a black background and an edge.
				if had and kind == "Frame" and child:GetWidth() >= 60 and child:GetHeight() >= 40 and Inside(child, root) then
					skinned[child] = "panel"
					Skin.Backdrop(child, { edge = "soft", fill = { 0, 0, 0 }, alpha = 0.45 })
				end
				Skin.Controls(child, depth - 1, root)
			end
		end
	end
end

-- opts: { controls = true }
function Skin.Window(frame, opts)
	if not frame or skinned[frame] then return false end
	opts = opts or {}
	skinned[frame] = "window"
	-- Blizzard's frame art.
	Hide(frame.NineSlice)
	Hide(frame.Border)
	Hide(frame.Bg)
	Hide(frame.TopTileStreaks)
	Hide(frame.PortraitContainer)
	Hide(frame.portrait)
	if frame.GetName and frame:GetName() then
		Hide(_G[frame:GetName() .. "Portrait"])
		Hide(_G[frame:GetName() .. "Bg"])
	end
	-- The background on the window itself; its edge on a layer above
	-- everything inside, so panels can't cover it.
	local fill = Fill(frame, "BACKGROUND", -8, FILL_NOW(), 1)
	fill:SetAllPoints(frame)
	-- opts.keep: the window's own textures that are content, not art (the
	-- flight map is painted onto TaxiFrame.InsetBg). opts.leave: parts left
	-- exactly as Blizzard made them (the flight routes).
	local keep = { [fill] = true }
	for _, key in ipairs(opts.keep or {}) do
		if frame[key] then keep[frame[key]] = true end
	end
	for _, key in ipairs(opts.leave or {}) do
		local part = frame[key] or _G[key]
		if type(part) == "table" and not skinned[part] then skinned[part] = "left" end
	end
	HideOwnArt(frame, keep)
	-- A Blizzard border laid straight onto the window (NineSliceUtil on the
	-- window itself, as DBM does, rather than on a .NineSlice child): its
	-- pieces are keyed on the window and can sit on any layer.
	for _, key in ipairs(NINE_PIECES) do
		local piece = frame[key]
		if piece and not keep[piece] and piece.GetObjectType and piece:GetObjectType() == "Texture" then Hide(piece) end
	end
	local overlay = OwnFrame(frame)
	overlay:SetAllPoints()
	overlay:SetFrameLevel(frame:GetFrameLevel() + 40)
	overlay:EnableMouse(false)
	Edges(overlay, frame)
	-- A darker title strip with an accent line under it.
	local title = Fill(frame, "BACKGROUND", -7, TITLE, 1)
	title:SetPoint("TOPLEFT", 1, -1)
	title:SetPoint("TOPRIGHT", -1, -1)
	title:SetHeight(22)
	local line = frame:CreateTexture(nil, "BORDER", nil, 6)
	line:SetPoint("TOPLEFT", title, "BOTTOMLEFT")
	line:SetPoint("TOPRIGHT", title, "BOTTOMRIGHT")
	line:SetHeight(1)
	edges[line] = "accent"
	PaintEdge(line)
	local titleText = (frame.TitleContainer and frame.TitleContainer.TitleText) or frame.TitleText
		or (frame.GetName and frame:GetName() and _G[frame:GetName() .. "TitleText"])
	if titleText and titleText.SetTextColor then titleText:SetTextColor(1, 1, 1) end

	local name = frame.GetName and frame:GetName()
	Skin.CloseButton(frame.CloseButton or (name and (_G[name .. "CloseButton"] or _G[name .. "ClosePanelButton"])))
	if frame.Inset then Skin.Inset(frame.Inset) end
	for _, tab in ipairs(frame.Tabs or {}) do
		if tab.SelectedTexture and tab.Icon then Skin.SideTab(tab) else Skin.Tab(tab) end
	end
	-- The Character window's side tabs (Forever: CharacterFrame.ModeTabs).
	for _, tab in ipairs(frame.ModeTabs and frame.ModeTabs.Tabs or {}) do Skin.SideTab(tab) end
	-- Old-style tabs are named <Window>Tab1, Tab2...
	if name then
		for i = 1, 12 do
			local tab = _G[name .. "Tab" .. i]
			if not tab then break end
			Skin.Tab(tab)
		end
	end
	if level == "FULL" then pcall(Skin.BrightenText, frame) end -- never let text stop the rest
	if opts.controls ~= false then
		Skin.Controls(frame)
		-- Some windows make their buttons only when first opened (the game
		-- menu does): look again each time it opens, out of combat.
		frame:HookScript("OnShow", function(shown)
			if not InCombatLockdown() then Skin.Controls(shown) end
			if level == "FULL" then pcall(Skin.BrightenText, shown) end
		end)
	end
	return true
end
