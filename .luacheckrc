-- luacheck settings for StzxUI (WoW uses Lua 5.1)
std = "lua51"
max_line_length = false
codes = true

exclude_files = {
	".luacheckrc",
	"Libs/",
	"tests/",
}

ignore = {
	"212", -- unused argument (event handlers get many we don't need)
}

-- Globals StzxUI creates
globals = {
	"StzxUIBattlegroundsDB", "StzxUIWorldPvPDB", "StzxUIFlightsDB", "StzxUIRaresDB", "StzxUIRarePinMixin", "StzxUIWindowsDB",
	"StzxUI",
	"StzxUIDB", "StzxUIRunsDB", "StzxUISocialDB", "StzxUIFishingDB", "StzxUIInventoryDB",
	"SlashCmdList",
	"SLASH_STZXUI1",
	"SLASH_STZXUI2",
}

-- Game globals StzxUI reads (add new ones here as modules grow)
read_globals = {
	-- Marker wheel (MarkerWheel.lua)
	"SecureHandlerSetFrameRef", "SetOverrideBindingClick", "ClearOverrideBindings",
	-- Bags (StzxUI_Bags)
	"ContainerFrameCombinedBags", "NUM_CONTAINER_FRAMES", "IsBagOpen", "CloseAllBags", "ToggleAllBags",
	"NUM_TOTAL_EQUIPPED_BAG_SLOTS", "NUM_BAG_SLOTS", "C_NewItems", "SetItemButtonTexture", "SetItemButtonCount",
	"SetItemButtonDesaturated", "SetItemButtonQuality", "MerchantFrame",
	-- Healing (HealPrediction.lua)
	"UnitGetIncomingHeals", "UnitGetTotalAbsorbs", "SecureHandlerWrapScript",
	-- Flight timer (FlightTimer.lua)
	"TakeTaxiNode", "TaxiNodeName", "TaxiNodeGetType", "NumTaxiNodes", "GetNumRoutes", "TaxiGetNodeSlot",
	"TaxiNodePosition", "TaxiRequestEarlyLanding",
	-- Game Menu (GameMenu.lua)
	"GameMenuFrame", "HideUIPanel",
	-- Rares: macros, world map pins, waypoints
	"GetMacroIndexByName", "GetMacroInfo", "EditMacro", "CreateMacro", "UiMapPoint", "C_SuperTrack", "WorldMapFrame",
	"MapCanvasDataProviderMixin", "MapCanvasPinMixin", "Mixin", "CreateFromMixins", "UpdateUIPanelPositions",
	-- Lua / client helpers
	"C_GossipInfo", "C_Minimap", "C_SkillInfo", "C_Spell", "C_SpellBook", "CanGuildBankRepair", "CanMerchantRepair",
	"GetCVarBool", "C_CurrencyInfo", "GetMoneyString", "GetThreatStatusColor", "UnitThreatPercentageOfLead", "UnitThreatSituation", "C_SwingTimer", "UnitAttackSpeed", "UnitAffectingCombat", "GetInventoryItemCount", "GetItemInfo", "GetNumGroupMembers",
	"GetNumSubgroupMembers", "GetRepairAllCost", "INVSLOT_AMMO", "IsInRaid", "IsModifiedClick", "IsMounted", "IsResting",
	"LootSlot", "RepairAllItems", "UnitGroupRolesAssigned", "UnitHasVehicleUI", "UnitIsDead", "UnitOnTaxi",
	"UnitPowerPercent",
	"AcceptQuest", "CompleteQuest", "GetActiveTitle", "GetAvailableQuestInfo", "GetNumActiveQuests",
	"GetNumAvailableQuests", "GetNumQuestChoices", "GetQuestItemInfo", "GetQuestItemLink", "GetQuestMoneyToGet",
	"GetQuestReward", "IsQuestCompletable", "QuestFlagsPVP", "QuestGetAutoAccept", "QuestInfoFrame",
	"SelectActiveQuest", "SelectAvailableQuest",
	"GetActiveQuestID", "GetGuildBankWithdrawMoney", "GetGuildBankMoney", "CooldownViewerSettings", "strsplit", "IsInInstance", "SetOverrideBindingClick", "ClearOverrideBindings", "WorldFrame", "C_VignetteInfo", "UnitClassification", "SOUNDKIT", "RaidNotice_AddMessage", "RaidWarningUtil", "RaidWarningFrame", "ChatEdit_InsertLink", "GetGuildInfo", "UnitIsEnemy", "UnitIsPlayer",
	"GetQuestLogRewardXP", "GetNumBattlefieldScores", "GetBattlefieldWinner", "GetBattlefieldInstanceRunTime", "C_PvP",
	"issecretvalue", "AuraUtil", "UnitFactionGroup", "GetBindLocation", "GetXPExhaustion", "GetInventoryItemDurability",
	"UpdateAddOnMemoryUsage", "GetAddOnMemoryUsage",
	-- Frames and events
	"CreateFrame",
	"EventUtil",
	-- Addon info
	"C_AddOns",
	-- Settings panel
	"Settings",
	"MinimalSliderWithSteppersMixin",
	-- Chat and emotes
	"C_ChatInfo",
	"DoEmote",
	-- Units and auras
	"UnitName",
	"UnitIsPlayer",
	"UnitIsUnit",
	"UnitInParty",
	"UnitInRaid",
	"C_UnitAuras",
	"C_Secrets",
	"C_XMLUtil", "AuraContainerSortMethod", "AnchorUtil", "GetComboPoints",
	-- Combat state and time
	"InCombatLockdown",
	"IsInInstance",
	"GetTime",
	-- Duels and popups
	"CancelDuel",
	"StaticPopup_Hide",
	-- Frames, fonts, tooltips, keys
	"UIParent",
	"GameTooltip",
	"UISpecialFrames",
	"IsShiftKeyDown",
	"SettingsPanel",
	"CreateSettingsButtonInitializer",
	"CreateSettingsListSectionHeaderInitializer",
	-- Profiles and reload
	"C_EncodingUtil",
	"C_UI",
	"GetRealmName",
	-- Info module
	"C_Map",
	"C_Timer",
	"GetFramerate",
	"GetNetStats",
	"date",
	-- Unit frames
	"UnitHealth", "UnitHealthMax", "UnitHealthPercent", "CurveConstants",
	"UnitPower", "UnitPowerMax", "UnitPowerType",
	"UnitClass", "UnitReaction", "UnitIsTapDenied", "UnitLevel", "UnitClassification",
	"UnitIsGhost", "UnitIsDeadOrGhost", "UnitIsConnected", "UnitExists", "UnitGUID",
	"UnitCastingInfo", "UnitChannelInfo",
	"C_ClassColor", "CLASS_ICON_TCOORDS", "AbbreviateLargeNumbers", "STANDARD_TEXT_FONT",
	"SetPortraitTexture", "RegisterUnitWatch", "UnregisterUnitWatch", "IsAltKeyDown", "GetBindingAction", "GetBindingName", "GetBindingText", "UnitIsPVP", "UnitIsPVPFreeForAll", "RegisterStateDriver", "EventRegistry", "MinimapCluster", "MinimapCompassTexture",
	"MinimapCompassTextureUnderlay", "MinimapBackdrop", "issecurevariable", "NamePlateAuraItemMixin", "PanelTemplates_SelectTab", "PanelTemplates_DeselectTab", "SharedTooltip_SetBackdropStyle", "UnitIsGameObject", "UnitNameplateShowsWidgetsOnly", "UnitIsFriend", "QuestFrame_SetTextColor", "QuestFrame_SetTitleTextColor", "QuestInfo_Display", "IsControlKeyDown", "C_Container", "GetInventoryItemLink",
	"TooltipDataProcessor", "ItemRefTooltip", "MenuUtil", "C_NamePlate", "UnitDetailedThreatSituation", "UnitCanAttack",
	"GetCreatureDifficultyColor", "UnitClassification", "UnitCastingInfo", "UnitChannelInfo", "RANGE_INDICATOR", "C_ActionBar",
	"ActionButton_UpdateRangeIndicator", "MainActionBar", "GetInventoryItemID", "C_Item",
	"GetRealZoneText", "IsFishingLoot", "PlaySound", "SendMailFrame", "MailFrame",
	"SendMailNameEditBox", "SendMailSubjectEditBox", "strtrim", "time", "date", "wipe", "GetMoney",
	"GetInstanceInfo", "IsInInstance", "GetLootSlotInfo", "GetLootSlotLink", "GetNumLootItems", "QuestLogPushQuest", "IsInGroup", "C_QuestLog", "GetMaxLevelForPlayerExpansion", "UnitXP", "UnitXPMax", "C_CVar", "CreateColor", "GetQuestID", "QuestFrame",
	"QuestMapFrame", "QuestMapFrame_CloseQuestDetails", "QuestMapFrame_ShowQuestDetails", "hooksecurefunc", "UnitInRange", "UnitIsGroupLeader",
	"GetRaidTargetIndex", "SetRaidTargetIconTexture", "GameTooltip_SetDefaultAnchor",
	"Enum", "C_UnitAuras",
}
