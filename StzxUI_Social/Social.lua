-- StzxUI Social
-- Being polite (and left alone): decline duels, thank people who buff you.
-- This file sets up the module and its settings page; Duels.lua and
-- Thanks.lua hold the two features.

local ADDON_NAME, ns = ...
local StzxUI = _G.StzxUI

local Social = StzxUI:NewModule("Social", ADDON_NAME, {
	-- Duels
	declineDuels = true,      -- decline every duel request
	declineDeathDuels = true, -- also decline duels to the death
	announceDuels = true,     -- say in chat who we declined

	-- Thanks
	thankEnabled = true,      -- thank players who buff you
	thankMode = "EMOTE",      -- "EMOTE" (/thank) or "WHISPER"
	thankMessage = "Thanks for the buff, %s!", -- %s = their name
	thankGroup = false,       -- also thank party/raid members
	thankCooldown = 5,        -- minutes before thanking the same person again

	-- Mail
	mailRecent = true,        -- recent names and your characters beside Send Mail
	mailKeep = 10,            -- recent names kept
}, {
	title = "Social",
	description = "Auto-decline duels, thank players who buff you, and recent mail names.",
})
ns.Social = Social

-- Duels: one pick over declineDuels / declineDeathDuels (saved as before).
local DUELS = {
	{ "OFF", "Off", apply = { declineDuels = false } },
	{ "NORMAL", "Normal duels", apply = { declineDuels = true, declineDeathDuels = false } },
	{ "ALL", "All, incl. to the death", apply = { declineDuels = true, declineDeathDuels = true } },
}

function Social:OnInitialize()
	local page = StzxUI:AddSettingsPage("Social", "Auto-decline duels, thank players who buff you, and quick mail names.")

	-- Three cards: Duels, Etiquette (thanking players who buff you), and Mail.
	StzxUI:AddHeader(page, "Duels", nil, "Duels")
	local duels = StzxUI:AddCombo(page, self, "duels", "Auto-decline",
		"Decline duel requests automatically: normal duels, or duels to the death too.", DUELS)
	StzxUI:Sub(page, duels, function(value) return value ~= "OFF" end)
	StzxUI:AddCheckbox(page, self, "announceDuels", "Report in chat",
		"Say in chat who asked.")
	StzxUI:EndSub(page)

	StzxUI:AddHeader(page, "Etiquette", "Thank players who buff you.", "Etiquette")
	local thank = StzxUI:AddCheckbox(page, self, "thankEnabled", "Thank buffers",
		"Out of combat, at most once every few minutes per player.")
	StzxUI:Sub(page, thank)
	StzxUI:AddDropdown(page, self, "thankMode", "How",
		"An emote everyone nearby sees, or a whisper.",
		{ { "EMOTE", "Emote (/thank)" }, { "WHISPER", "Whisper" } })
	StzxUI:AddCheckbox(page, self, "thankGroup", "Party and raid too",
		"Also thank group members (off by default: groups rebuff each other constantly).")
	StzxUI:AddSlider(page, self, "thankCooldown", "Cooldown",
		"Minutes before the same player is thanked again.", 1, 30, 1,
		function(value) return ("%d min"):format(value) end)
	StzxUI:EndSub(page)

	StzxUI:AddHeader(page, "Mail", nil, "Mail")
	local recent = StzxUI:AddCheckbox(page, self, "mailRecent", "Recent names",
		"People you mailed lately and your own characters beside the Send Mail tab. Click to fill in To; "
		.. "right-click a recent name to forget it.",
		function() ns.Mail.Refresh() end)
	StzxUI:Sub(page, recent)
	StzxUI:AddSlider(page, self, "mailKeep", "Names kept", "How many recent names to keep.", 5, 20, 1)
	StzxUI:EndSub(page)
end

function Social:OnEnable()
	ns.EnableDuels()
	ns.EnableThanks()
	ns.EnableMail()
end

-- /stzx thanks <message>  (sets the whisper text; there is no text box in
-- Blizzard's option lists, so this is the way to change it for now)
StzxUI.slashCommands.thanks = {
	help = "set the thank-you whisper, %s = their name (e.g. /stzx thanks Cheers %s!)",
	run = function(text)
		if not Social.db then return end
		if text == "" then
			StzxUI:Say("thank-you whisper is:", Social.db.thankMessage)
			return
		end
		Social.db.thankMessage = text
		StzxUI:Say("thank-you whisper set to:", text)
	end,
}
