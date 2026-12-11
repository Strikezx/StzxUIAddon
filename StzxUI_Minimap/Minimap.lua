-- StzxUI Minimap: Blizzard's minimap in StzxUI's look
--
--   * square, with a 1-pixel border (black, or StzxUI's accent colour)
--   * the round frame art and compass ring hidden
--   * the + and - zoom buttons hidden (the mouse wheel already zooms: that's
--     Blizzard's own)
--   * addons' minimap buttons gathered into a fly-out panel (AddonButtons.lua)
--
-- Edit Mode still places and sizes the minimap. StzxUI repaints right after
-- Blizzard's own minimap setup (which runs again when you turn on "rotate
-- minimap"), and tells minimap-button addons the map is square, so their
-- buttons move to the corners. For a clock and coordinates under the map,
-- place StzxUI's Info readouts there in move mode.

local ADDON_NAME, ns = ...
local StzxUI = _G.StzxUI
local A = StzxUI.ACCENT

local MinimapModule = StzxUI:NewModule("Minimap", ADDON_NAME, {
	square = true,
	accentBorder = false, -- border in StzxUI's accent colour instead of black
	hideZoomButtons = true,
	collectButtons = true, -- addon buttons into the fly-out panel
	collectOtherButtons = true, -- not only LibDBIcon ones
	buttonColumns = 4,
	buttonsOpen = "LEFT", -- LEFT, RIGHT, DOWN or UP of the minimap
	closeOnClick = false,
}, {
	title = "Minimap",
	description = "A square, tidy minimap and a panel for addon buttons. Edit Mode places it.",
})
ns.module = MinimapModule

local border

local function Paint()
	local db = MinimapModule.db
	local map = _G.Minimap
	if not map then return end
	if db.square then
		map:SetMaskTexture("Interface\\Buttons\\WHITE8x8")
		if MinimapCompassTexture then MinimapCompassTexture:SetAlpha(0) end
		if MinimapCompassTextureUnderlay then MinimapCompassTextureUnderlay:SetAlpha(0) end
		if border then
			local c = db.accentBorder and A or { r = 0, g = 0, b = 0 }
			for _, edge in ipairs(border.edges) do edge:SetColorTexture(c.r, c.g, c.b, 1) end
			border:Show()
		end
	elseif border then
		border:Hide()
	end
	local hide = db.hideZoomButtons
	for _, key in ipairs({ "ZoomIn", "ZoomOut" }) do
		local button = map[key]
		if button then
			button:SetAlpha(hide and 0 or 1)
			button:EnableMouse(not hide)
		end
	end
end
MinimapModule.Paint = Paint

-- Minimap-button addons ask this to know where buttons can go.
local function SquareShape()
	if MinimapModule.db.square then return "SQUARE" end
	return "ROUND"
end

function MinimapModule:OnInitialize()
	local page = StzxUI:AddSettingsPage("Bars, Map & Bags", "Action bar looks, the minimap and its addon buttons, and StzxUI's bags.")
	StzxUI:AddHeader(page, "Minimap", "Place and size it in Edit Mode.", "Minimap")
	StzxUI:AddCheckbox(page, self, "square", "Square",
		"A square minimap. Back to round needs a reload.", function(on)
			if on then Paint() else StzxUI:AskReload("The round minimap comes back after a reload.") end
		end)
	StzxUI:AddCheckbox(page, self, "accentBorder", "Accent border", "Border in StzxUI's accent colour; black when off.", Paint)
	StzxUI:AddCheckbox(page, self, "hideZoomButtons", "Hide zoom buttons",
		"Hide + and -. The mouse wheel still zooms.", Paint)
	ns.AddButtonSettings(page, self)
end

function MinimapModule:OnEnable()
	local map = _G.Minimap
	if not map then return end
	border = CreateFrame("Frame", nil, map)
	border:SetAllPoints()
	border:SetFrameLevel(map:GetFrameLevel() + 5)
	border.edges = {}
	for _, edge in ipairs({ { "TOPLEFT", "TOPRIGHT", true }, { "BOTTOMLEFT", "BOTTOMRIGHT", true },
		{ "TOPLEFT", "BOTTOMLEFT", false }, { "TOPRIGHT", "BOTTOMRIGHT", false } }) do
		local line = border:CreateTexture(nil, "OVERLAY")
		line:SetPoint(edge[1])
		line:SetPoint(edge[2])
		if edge[3] then line:SetHeight(1) else line:SetWidth(1) end
		border.edges[#border.edges + 1] = line
	end
	_G.GetMinimapShape = SquareShape
	if MinimapCluster and MinimapCluster.UpdateMinimapConfig then
		hooksecurefunc(MinimapCluster, "UpdateMinimapConfig", Paint)
	end
	Paint()
	ns.StartAddonButtons()
end
