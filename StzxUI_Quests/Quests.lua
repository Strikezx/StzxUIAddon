-- StzxUI Quests
--   * Forever quest tint: quests that are new to WoW: Forever (not in original
--     Classic) get a coloured glow rising from the bottom of the parchment,
--     in the quest giver's window and on the quest log's detail page.
--   * Quest item sparkles: keeps the game's loot sparkle on quest items
--     switched on, even after a graphics preset turns it off.
--   * Quest helpers (QuestHelpers.lua): accept and hand in quests
--     automatically (Shift pauses), and reward choices' vendor prices.
--
-- Which quests are new? Every original Classic quest has an ID of 9665 or
-- lower. Forever's own quests use later IDs (its new Scholomance quests, for
-- example, are 27146 and up), so anything above 9665 counts as new. No quest
-- list is needed, so nothing is copied from other addons.

local ADDON_NAME, ns = ...
local StzxUI = _G.StzxUI

local LAST_CLASSIC_QUEST = 9665
local SPARKLE_CVAR = "outlineModeShowLootEffectWhenDisabled"

local Quests = StzxUI:NewModule("Quests", ADDON_NAME, {
	tint = true,
	tintColour = "TEAL",  -- see COLOURS
	tintStrength = 45,    -- % opacity at the bottom of the page
	tintHeight = 70,      -- % of the page the glow reaches up
	sparkles = true,
	partyStatus = true,   -- party panel beside the open quest
	autoAccept = false,   -- accept offered quests (Shift: pause); off: Zygor may do it, and quest text is worth reading
	autoTurnIn = false,   -- hand in finished quests (Shift: pause)   (QuestHelpers.lua)
	skipTrivial = true,   -- ...but not grey quests
	rewardValue = true,   -- vendor price on reward choices
}, {
	title = "Quests",
	description = "Auto accept and turn-in, reward values, the Forever quest tint, party quest status and loot sparkles.",
})
ns.Quests = Quests

local COLOURS = {
	TEAL = { 0.25, 0.85, 0.80 },   -- the Forever logo's teal
	ACCENT = "accent",             -- StzxUI blue, or your class colour
	GOLD = { 1.00, 0.78, 0.25 },
	PURPLE = { 0.70, 0.45, 1.00 },
}

-- Is this quest new to Forever? nil when there's no quest.
function Quests.IsNewToForever(questID)
	questID = tonumber(questID)
	if not questID or questID <= 0 then return nil end
	return questID > LAST_CLASSIC_QUEST
end

---------------------------------------------------------------------------
-- The tint
---------------------------------------------------------------------------

local glows = {} -- every glow made, so settings changes can repaint them

local function Colour(db)
	local c = COLOURS[db.tintColour] or COLOURS.TEAL
	if c == "accent" then
		local A = StzxUI.ACCENT
		return A.r, A.g, A.b
	end
	return c[1], c[2], c[3]
end

-- A glow texture over a parchment background texture.
local function MakeGlow(parent, page)
	local glow = parent:CreateTexture(nil, "ARTWORK", nil, 7)
	glow:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT")
	glow:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT")
	glow:SetColorTexture(1, 1, 1, 1)
	glow.page = page
	glow:Hide()
	table.insert(glows, glow)
	return glow
end

local function Paint(glow, db)
	local r, g, b = Colour(db)
	local bottom = db.tintStrength / 100
	glow:SetGradient("VERTICAL", CreateColor(r, g, b, bottom), CreateColor(r, g, b, 0))
	local height = glow.page:GetHeight() or 0
	glow:SetHeight(math.max(1, height * db.tintHeight / 100))
end

local function ShowGlow(glow, questID)
	local db = Quests.db
	if glow and db.tint and Quests.IsNewToForever(questID) then
		Paint(glow, db)
		glow:Show()
	elseif glow then
		glow:Hide()
	end
end

-- The quest giver's window: detail, progress and reward pages.
local giverGlows = {}
local function UpdateGiver()
	local questID = GetQuestID and GetQuestID()
	for _, glow in ipairs(giverGlows) do ShowGlow(glow, questID) end
end

-- The quest log's detail page (beside the world map).
local logGlow
local function UpdateLog()
	local details = QuestMapFrame and QuestMapFrame.DetailsFrame
	ShowGlow(logGlow, details and details.questID)
end

local function SetUpTint()
	for _, name in ipairs({ "QuestFrameDetailPanel", "QuestFrameProgressPanel", "QuestFrameRewardPanel" }) do
		local panel = _G[name]
		if panel and panel.Bg then
			table.insert(giverGlows, MakeGlow(panel, panel.Bg))
			panel:HookScript("OnShow", UpdateGiver)
		end
	end
	local details = QuestMapFrame and QuestMapFrame.DetailsFrame
	if details and details.Bg then
		logGlow = MakeGlow(details, details.Bg)
	end
	if QuestMapFrame_ShowQuestDetails then hooksecurefunc("QuestMapFrame_ShowQuestDetails", UpdateLog) end
	if QuestMapFrame_CloseQuestDetails then hooksecurefunc("QuestMapFrame_CloseQuestDetails", UpdateLog) end
end

function Quests:Repaint()
	UpdateGiver()
	UpdateLog()
end

---------------------------------------------------------------------------
-- Quest item sparkles
---------------------------------------------------------------------------

local function KeepSparkles()
	if not Quests.db.sparkles then return end
	if C_CVar.GetCVar(SPARKLE_CVAR) ~= "1" then
		pcall(C_CVar.SetCVar, SPARKLE_CVAR, "1")
	end
end

local function SetSparkles(on)
	if on then
		KeepSparkles()
	else
		-- The game remembers this itself, so switch it back off; it takes
		-- effect after restarting the game.
		pcall(C_CVar.SetCVar, SPARKLE_CVAR, "0")
		StzxUI:ShowDialog({
			title = "Quest item sparkles",
			text = "The sparkle goes away after you restart the game (a /reload isn't enough).",
		})
	end
end

---------------------------------------------------------------------------
-- Settings, events, command
---------------------------------------------------------------------------

function Quests:OnInitialize()
	local page = StzxUI:AddSettingsPage("Quests", "Auto accept and turn-in, reward values, the Forever tint and party quest status.")
	local function Repaint() self:Repaint() end
	ns.QuestHelpers.Settings(page, self)
	StzxUI:AddHeader(page, "Forever quest tint",
		"Quests added in WoW: Forever get a coloured glow on the parchment.", "Forever Tint")
	local tint = StzxUI:AddCheckbox(page, self, "tint", "Tint new quests",
		"In the quest dialog and the quest log's details.", Repaint)
	StzxUI:Sub(page, tint)
	StzxUI:AddDropdown(page, self, "tintColour", "Colour", nil, {
		{ "TEAL", "Forever teal" }, { "ACCENT", "StzxUI accent" }, { "GOLD", "Gold" }, { "PURPLE", "Purple" },
	}, Repaint)
	StzxUI:AddSlider(page, self, "tintStrength", "Strength", "Glow strength at the bottom of the page.",
		10, 90, 5, function(v) return v .. "%" end, Repaint)
	StzxUI:AddSlider(page, self, "tintHeight", "Height", "How far up the page the glow reaches.",
		20, 100, 5, function(v) return v .. "%" end, Repaint)
	StzxUI:EndSub(page)
	StzxUI:AddHeader(page, "Party and loot", nil, "Extras")
	StzxUI:AddCheckbox(page, self, "partyStatus", "Party quest status",
		"In a party, a panel by the quest dialog and quest log shows who has the quest, with Share and Share all. "
		.. "/stzx shareall shares every quest you can.",
		function() if ns.PartyQuests then ns.PartyQuests.RefreshAll() end end)
	StzxUI:AddCheckbox(page, self, "sparkles", "Loot sparkles",
		"Keep quest items and quest givers sparkling even when graphics presets turn it off.",
		SetSparkles)
end

function Quests:OnEnable()
	SetUpTint()
	ns.PartyQuests.SetUp()
	ns.QuestHelpers.Enable(self)
	KeepSparkles()
	local events = CreateFrame("Frame")
	for _, event in ipairs({ "QUEST_DETAIL", "QUEST_PROGRESS", "QUEST_COMPLETE", "CVAR_UPDATE" }) do
		pcall(events.RegisterEvent, events, event)
	end
	events:SetScript("OnEvent", function(_, event)
		if event == "CVAR_UPDATE" then KeepSparkles() else UpdateGiver() end
	end)
end

StzxUI.slashCommands.quest = {
	help = "say whether the open quest is new to Forever",
	run = function()
		local details = QuestMapFrame and QuestMapFrame.DetailsFrame
		local questID = (QuestFrame and QuestFrame:IsShown() and GetQuestID()) or (details and details.questID)
		local new = Quests.IsNewToForever(questID)
		if new == nil then
			StzxUI:Print("open a quest first (quest giver window or quest log).")
		else
			StzxUI:Print(("quest %d is %s."):format(questID, new and "new to Forever" or "from original Classic"))
		end
	end,
}
