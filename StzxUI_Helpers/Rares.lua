-- StzxUI Helpers: rare and treasure alerts
--
-- A warning in the middle of the screen, a sound and a chat line when:
--   * a rare (or rare elite) creature's nameplate appears near you, or
--   * the game puts a rare, treasure or event marker on your minimap
--     (Blizzard's "vignettes"; whether Forever marks its rares this way is
--     for the game to show: the nameplate check works either way)
-- Each one alerts once (again after 5 minutes). Dead rares are skipped.
--
-- StzxUI also remembers every rare it spots, per zone, for the whole
-- account (StzxUIRaresDB): its name, level, when it was last seen and where.
-- That list feeds:
--   * the "StzxRares" macro: a character macro StzxUI keeps filled with
--     "/targetexact <name>" for each rare known in the zone you're in, so
--     one key finds whichever of them is near (and can mark it with a green
--     triangle). Macros can't be edited in a fight: changes wait for it to end.
--   * the map pins (RarePins.lua): this zone's rares on the world map
--   * the Rares readout in the info bar (StzxUI_Info/RareList.lua)
-- The glow on a rare's nameplate lives with the nameplates (StzxUI_Nameplates).
--
-- Why a macro and not an automatic marker: since Midnight (Forever runs its
-- rules) SetRaidTarget is protected, so an addon can't mark anything by
-- itself. A macro you press is still allowed to.
--
-- Where: the game doesn't tell addons where a creature is standing, so a
-- rare spotted by its nameplate is filed where *you* were (nameplates show
-- within about 40 yards). One the game marks on the minimap gets the
-- marker's own spot.

local ADDON_NAME, ns = ...
local StzxUI = _G.StzxUI
local Plain = StzxUI.Plain

local Rares = StzxUI:NewModule("Rares", ADDON_NAME, {
	rares = true,      -- warn about rare creatures
	treasures = true,  -- warn about treasure markers
	sound = true,
	remember = true,   -- keep the per-zone list
	macro = true,      -- keep the StzxRares macro filled in
	macroMark = true,  -- ...and have it put a green triangle on what it finds
	mapPins = true,    -- this zone's rares on the world map (RarePins.lua)
}, {
	title = "Rare Alerts",
	description = "A warning when a rare creature or a treasure is near, and a list of the rares you've found in each zone.",
})
ns.Rares = Rares

local AGAIN_AFTER = 300 -- seconds before the same one alerts again
local HIDDEN_AGAIN_AFTER = 60 -- a rare whose name the game hides (in a fight): one nameless warning a minute
local NORMAL = 0        -- Enum.VignetteType.Normal: rares (and some event markers, which have no rare name)
local TREASURE = 3      -- Enum.VignetteType.Treasure
local alerted = {}      -- key -> GetTime()
local hiddenAlertAt = nil

Rares.MACRO_NAME = "StzxRares"
Rares.MACRO_ICON = "Interface\\Icons\\INV_Misc_Head_Dragon_01"
Rares.MACRO_LIMIT = 255  -- the game's limit on a macro's text
Rares.TRIANGLE = 4       -- target marker 4: the green triangle

---------------------------------------------------------------------------
-- The per-zone list
---------------------------------------------------------------------------
-- StzxUIRaresDB.zones[mapID] = { name = "Elwynn Forest", rares = {
--     ["Foreman Rigger"] = { kind = "Rare elite", level = 24, seen = <time()>, x = 0.42, y = 0.61, count = 3 } } }
-- x, y are 0-1 map positions (nil where the game hides your position).

local listeners = {}

-- Something to run when the list changes (the info bar and map pins use it).
function Rares.OnChange(fn) listeners[#listeners + 1] = fn end

local function Changed()
	for _, fn in ipairs(listeners) do pcall(fn) end
	Rares.UpdateMacro()
end
Rares.Changed = Changed

local function Store()
	StzxUIRaresDB = StzxUIRaresDB or {}
	StzxUIRaresDB.zones = StzxUIRaresDB.zones or {}
	return StzxUIRaresDB.zones
end

-- The map the player is on right now (nil in places without a map).
function Rares.CurrentZone()
	return C_Map and C_Map.GetBestMapForUnit and Plain(C_Map.GetBestMapForUnit("player")) or nil
end

local function ZoneName(mapID)
	local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
	return info and Plain(info.name) or nil
end
Rares.ZoneName = function(mapID)
	local zone = mapID and Store()[mapID]
	return (zone and zone.name) or (mapID and ZoneName(mapID)) or "this zone"
end

-- Where you are on a map: x, y (0-1), or nil.
local function PlayerXY(mapID)
	if not (mapID and C_Map and C_Map.GetPlayerMapPosition) then return nil end
	local position = C_Map.GetPlayerMapPosition(mapID, "player")
	if not position then return nil end
	local x, y = position:GetXY()
	x, y = Plain(x), Plain(y)
	if x and y and (x > 0 or y > 0) then return x, y end
	return nil
end

-- File a rare. Returns true if it's new to this zone's list.
function Rares.Remember(name, kind, level, mapID, x, y)
	if not (Rares.db and Rares.db.remember) or not name or name == "" or not mapID then return false end
	local zones = Store()
	local zone = zones[mapID]
	if not zone then
		zone = { name = ZoneName(mapID), rares = {} }
		zones[mapID] = zone
	end
	local entry = zone.rares[name]
	local isNew = entry == nil
	if isNew then
		entry = { count = 0 }
		zone.rares[name] = entry
	end
	entry.kind = kind or entry.kind or "Rare"
	if level and level ~= 0 then entry.level = level end
	if x and y then entry.x, entry.y = x, y end
	-- A plate comes and goes as you turn the camera: count a sighting once
	-- per 5 minutes, not every time.
	if isNew or time() - (entry.seen or 0) >= AGAIN_AFTER then entry.count = (entry.count or 0) + 1 end
	entry.seen = time()
	Changed()
	return isNew
end

-- A zone's rares, most recently seen first:
-- { { name, kind, level, seen, x, y, count }, ... }
function Rares.List(mapID)
	local list = {}
	local zone = mapID and Store()[mapID]
	if not zone then return list end
	for name, entry in pairs(zone.rares) do
		list[#list + 1] = { name = name, kind = entry.kind, level = entry.level, seen = entry.seen or 0,
			x = entry.x, y = entry.y, count = entry.count or 1 }
	end
	table.sort(list, function(a, b)
		if a.seen ~= b.seen then return a.seen > b.seen end
		return a.name < b.name
	end)
	return list
end

-- Forget one zone's rares (or one rare in it).
function Rares.Forget(mapID, name)
	local zone = mapID and Store()[mapID]
	if not zone then return end
	if name then zone.rares[name] = nil else Store()[mapID] = nil end
	Changed()
end

-- "just now", "12m ago", "3h ago", "2d ago"
function Rares.Ago(seen)
	local seconds = math.max(0, time() - (seen or 0))
	if seconds < 60 then return "just now" end
	if seconds < 3600 then return ("%dm ago"):format(math.floor(seconds / 60)) end
	if seconds < 86400 then return ("%dh ago"):format(math.floor(seconds / 3600)) end
	return ("%dd ago"):format(math.floor(seconds / 86400))
end

---------------------------------------------------------------------------
-- The StzxRares macro
---------------------------------------------------------------------------
-- With marking on:
--   /cleartarget                 (so nothing else gets marked if no rare is near)
--   /targetexact Old Find
--   /targetexact Newest Find     (most recent last: if two are near, it wins)
--   /tm [exists] !4              (green triangle on it; "!" = don't take it off again)
-- Without marking, just the /targetexact lines. Rares that don't fit in the
-- game's 255 characters are left out, oldest first.

function Rares.MacroBody(list, mark)
	local head = mark and "/cleartarget\n" or ""
	local tail = mark and ("/tm [exists] !" .. Rares.TRIANGLE) or ""
	local lines, used = {}, #head + #tail
	for _, rare in ipairs(list) do -- newest first
		local line = "/targetexact " .. rare.name .. "\n"
		if used + #line > Rares.MACRO_LIMIT then break end
		used = used + #line
		table.insert(lines, 1, line) -- so the newest ends up last
	end
	if #lines == 0 then
		return "/stzx rares" -- nothing known here yet: say so when pressed
	end
	local body = head .. table.concat(lines) .. tail
	return (body:gsub("\n$", ""))
end

local macroPending = false

-- Fill in (or make) the StzxRares macro for the zone you're in. Out of
-- combat only (the game refuses macro edits in a fight): waits for it to end.
function Rares.UpdateMacro()
	if not (Rares.db and Rares.db.macro) or not (GetMacroIndexByName and EditMacro and CreateMacro) then return end
	if InCombatLockdown() then
		macroPending = true
		return
	end
	macroPending = false
	local body = Rares.MacroBody(Rares.List(Rares.CurrentZone()), Rares.db.macroMark)
	local index = GetMacroIndexByName(Rares.MACRO_NAME) or 0
	if index > 0 then
		local _, _, current = GetMacroInfo(index)
		if current ~= body then EditMacro(index, Rares.MACRO_NAME, nil, body) end
		return
	end
	-- Not there yet: make it as a character macro.
	local ok, made = pcall(CreateMacro, Rares.MACRO_NAME, Rares.MACRO_ICON, body, true)
	if not ok or not made or made == 0 then
		ok, made = pcall(CreateMacro, Rares.MACRO_NAME, 134400, body, true) -- the question-mark icon
	end
	if not ok or not made or made == 0 then
		if not Rares.macroWarned then
			Rares.macroWarned = true
			StzxUI:Say("couldn't make the StzxRares macro: your character macros may be full. "
				.. "Free a slot and it's made on the next zone change.")
		end
	elseif not Rares.macroAnnounced then
		Rares.macroAnnounced = true
		StzxUI:Print("made the |cffffd166StzxRares|r macro (Character macros): put it on a bar and press it to "
			.. "target a rare found in this zone.")
	end
end

---------------------------------------------------------------------------
-- Alerts
---------------------------------------------------------------------------

-- Alert once per key (also used by the tests). Returns true if it alerted.
function Rares.Alert(key, kind, name, level)
	if not key or not name or name == "" then return false end
	if alerted[key] and GetTime() - alerted[key] < AGAIN_AFTER then return false end
	alerted[key] = GetTime()
	local text = ("%s: %s%s"):format(kind, name, level and level > 0 and (" (" .. level .. ")") or "")
	StzxUI:Warn(text, 1, 0.82, 0.25)
	if Rares.db.sound and PlaySound and SOUNDKIT and SOUNDKIT.RAID_WARNING then PlaySound(SOUNDKIT.RAID_WARNING) end
	StzxUI:Say("|cffffd166" .. text .. "|r nearby.")
	return true
end

-- A rare whose name the game is hiding right now (some fights): a nameless
-- warning; it's looked at again, name and all, when the fight ends.
local function AlertHidden()
	if hiddenAlertAt and GetTime() - hiddenAlertAt < HIDDEN_AGAIN_AFTER then return false end
	hiddenAlertAt = GetTime()
	StzxUI:Warn("A rare is nearby!", 1, 0.82, 0.25)
	if Rares.db.sound and PlaySound and SOUNDKIT and SOUNDKIT.RAID_WARNING then PlaySound(SOUNDKIT.RAID_WARNING) end
	return true
end

-- A nameplate: rare or rare elite, alive.
function Rares.CheckUnit(unit)
	if not unit or not (Rares.db.rares or Rares.db.remember) then return false end
	local class = Plain(UnitClassification(unit))
	if class ~= "rare" and class ~= "rareelite" then return false end
	if Plain(UnitIsDead(unit)) or Plain(UnitIsPlayer(unit)) then return false end
	local kind = class == "rareelite" and "Rare elite" or "Rare"
	local name = Plain(UnitName(unit))
	if not name then
		Rares.recheck = true -- look at the plates again when the fight ends
		return Rares.db.rares and AlertHidden() or false
	end
	local level = Plain(UnitLevel(unit))
	local mapID = Rares.CurrentZone()
	Rares.Remember(name, kind, level, mapID, PlayerXY(mapID))
	if not Rares.db.rares then return false end
	local key = Plain(UnitGUID(unit)) or name
	return Rares.Alert(key, kind, name, level)
end

-- A minimap marker's spot on a map, or nil.
local function VignetteXY(info, mapID)
	if not (mapID and C_VignetteInfo.GetVignettePosition and info.vignetteGUID) then return nil end
	local position = C_VignetteInfo.GetVignettePosition(info.vignetteGUID, mapID)
	if not position then return nil end
	local x, y = position:GetXY()
	return Plain(x), Plain(y)
end

-- A minimap marker.
function Rares.CheckVignette(guid)
	if not (guid and C_VignetteInfo and C_VignetteInfo.GetVignetteInfo) then return false end
	local info = C_VignetteInfo.GetVignetteInfo(guid)
	if not info or Plain(info.isDead) or not Plain(info.onMinimap) then return false end
	local kind = Plain(info.type)
	if kind ~= NORMAL and kind ~= TREASURE then return false end -- PvP bounties and the like
	local isTreasure = kind == TREASURE
	local name = Plain(info.name)
	if not isTreasure and name and name ~= "" then
		local mapID = Rares.CurrentZone()
		Rares.Remember(name, "Rare", nil, mapID, VignetteXY(info, mapID))
	end
	if isTreasure and not Rares.db.treasures then return false end
	if not isTreasure and not Rares.db.rares then return false end
	return Rares.Alert(Plain(info.vignetteID) and ("v" .. Plain(info.vignetteID) .. ":" .. tostring(Plain(info.objectGUID)))
		or guid, isTreasure and "Treasure" or "Rare", name)
end

local function CheckAllVignettes()
	if not (C_VignetteInfo and C_VignetteInfo.GetVignettes) then return end
	for _, guid in ipairs(C_VignetteInfo.GetVignettes() or {}) do Rares.CheckVignette(guid) end
end

-- Every nameplate on screen (after a fight that hid names).
local function CheckAllPlates()
	if not (C_NamePlate and C_NamePlate.GetNamePlates) then return end
	for _, nameplate in ipairs(C_NamePlate.GetNamePlates() or {}) do
		local unit = nameplate.namePlateUnitToken or (nameplate.UnitFrame and nameplate.UnitFrame.unit)
		if unit then Rares.CheckUnit(unit) end
	end
end

---------------------------------------------------------------------------
-- /stzx rares
---------------------------------------------------------------------------

local function PrintList()
	local mapID = Rares.CurrentZone()
	local list = Rares.List(mapID)
	if #list == 0 then
		StzxUI:Say(("no rares found in %s yet."):format(Rares.ZoneName(mapID)))
		return
	end
	StzxUI:Say(("rares found in %s:"):format(Rares.ZoneName(mapID)))
	for _, rare in ipairs(list) do
		local where = rare.x and (" at %.1f, %.1f"):format(rare.x * 100, rare.y * 100) or ""
		print(("  |cffffd166%s|r%s - %s, seen %s%s"):format(rare.name, rare.level and (" (" .. rare.level .. ")") or "",
			rare.kind or "Rare", Rares.Ago(rare.seen), where))
	end
end

StzxUI.slashCommands.rares = {
	help = "list the rares found in this zone (/stzx rares forget: clear this zone's list)",
	run = function(rest)
		if (rest or ""):lower() == "forget" then
			local mapID = Rares.CurrentZone()
			Rares.Forget(mapID)
			StzxUI:Say(("forgot the rares in %s."):format(Rares.ZoneName(mapID)))
			return
		end
		PrintList()
	end,
}

---------------------------------------------------------------------------
-- Settings, start-up
---------------------------------------------------------------------------

function Rares:OnInitialize()
	Store()
	local page = StzxUI:AddSettingsPage("Rare Alerts")
	StzxUI:AddHeader(page, "Warnings")
	StzxUI:AddCheckbox(page, self, "rares", "Warn me about rare creatures",
		"When a rare or rare elite's nameplate appears, or the game marks a rare on your minimap. Once each, "
		.. "again after 5 minutes. Nameplates need to be on to see them. If the game hides its name in a fight, "
		.. "you get a nameless warning and the name once the fight ends.")
	StzxUI:AddCheckbox(page, self, "treasures", "Warn me about treasures",
		"When the game marks a treasure on your minimap (if Forever marks them).")
	StzxUI:AddCheckbox(page, self, "sound", "Play a sound", nil)
	StzxUI:AddHeader(page, "Rares found",
		"StzxUI remembers each rare it spots, per zone, for all your characters: when you last saw it and where "
		.. "you were (within about 40 yards of it). The glow on a rare's nameplate is under Nameplates; the list "
		.. "in the info bar is under Info.")
	StzxUI:AddCheckbox(page, self, "remember", "Remember the rares I find", nil, Changed)
	StzxUI:AddCheckbox(page, self, "macro", "Keep a StzxRares macro",
		"A character macro StzxUI fills with the rares found in the zone you're in. Put it on a bar: one press "
		.. "targets whichever of them is near. Updated when you change zone or find a new one (after the fight: the "
		.. "game doesn't allow macro edits in combat). Off: StzxUI stops changing it (delete it yourself if you like).",
		Rares.UpdateMacro)
	StzxUI:AddCheckbox(page, self, "macroMark", "The macro marks it with a green triangle",
		"Adds a target marker to the rare it finds, so you can spot it after a fight (your party sees it too). "
		.. "It clears your target first, so it never marks the wrong thing when no rare is near. In a raid you need "
		.. "lead or assist to mark.", Rares.UpdateMacro)
	StzxUI:AddCheckbox(page, self, "mapPins", "Show this zone's rares on the world map",
		"A pin where you were when you spotted each one. Only the zone you're in, so the map stays tidy; the list "
		.. "is kept for when you come back. Click a pin to set a map waypoint.", function()
			if Rares.RefreshPins then Rares.RefreshPins() end
		end)
	StzxUI:AddButton(page, "Forget this zone's rares", "Forget", function()
		local mapID = Rares.CurrentZone()
		Rares.Forget(mapID)
		StzxUI:Say(("forgot the rares in %s."):format(Rares.ZoneName(mapID)))
	end, "Clears the list for the zone you're in now. /stzx rares forget does the same.")
end

function Rares:OnEnable()
	local events = CreateFrame("Frame")
	events:RegisterEvent("NAME_PLATE_UNIT_ADDED")
	events:RegisterEvent("VIGNETTE_MINIMAP_UPDATED")
	events:RegisterEvent("VIGNETTES_UPDATED")
	events:RegisterEvent("PLAYER_REGEN_ENABLED")
	events:RegisterEvent("PLAYER_ENTERING_WORLD")
	events:RegisterEvent("ZONE_CHANGED_NEW_AREA")
	events:RegisterEvent("ZONE_CHANGED")
	events:RegisterEvent("ZONE_CHANGED_INDOORS")
	events:SetScript("OnEvent", function(_, event, arg)
		if event == "NAME_PLATE_UNIT_ADDED" then
			Rares.CheckUnit(arg)
		elseif event == "VIGNETTE_MINIMAP_UPDATED" then
			Rares.CheckVignette(arg)
		elseif event == "VIGNETTES_UPDATED" then
			CheckAllVignettes()
		elseif event == "PLAYER_REGEN_ENABLED" then
			if Rares.recheck then
				Rares.recheck = false
				CheckAllPlates()
			end
			if macroPending then Rares.UpdateMacro() end
		else
			-- Entering the world (login, /reload, a loading screen) or a new zone
			-- or sub-map: the macro, readout and pins follow it.
			Changed()
		end
	end)
	Rares.StartPins() -- RarePins.lua
	-- The macro is first filled in on PLAYER_ENTERING_WORLD (above): at login
	-- the game may not have loaded your macros yet, and looking too early
	-- would make a second StzxRares.
end
