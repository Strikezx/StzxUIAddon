-- Offline test harness for StzxUI.
-- Fakes just enough of the WoW client to load the addons in the game's order,
-- fire events, drag frames and click buttons. It can't prove anything about
-- the real client: it catches typos, load-order mistakes and logic slips
-- before you /reload. A frame method the fake doesn't know raises an error,
-- so new API calls get noticed (then check them against Blizzard's source).
--
-- Run from the repo root:  lua5.1 tests/harness.lua

local failures, passes = 0, 0
local function check(cond, label)
	if cond then passes = passes + 1 else failures = failures + 1; io.write("FAIL: " .. label .. "\n") end
end

---------------------------------------------------------------------------
-- Fake client state
---------------------------------------------------------------------------
local log
local now, inCombat, aurasSecret, shiftDown = 1000, false, false, false
local units, mapPos = {}, nil
local frames, tickers
local SECRET = { __secret = true }
local SECRET_TEXT = "<secret>"
local unitState = {}   -- [unit] = fake unit data for the unit frames
local casting = {}     -- [unit] = { name, texture, startMS, endMS, castID, notInterruptible, channel }
local blizzard = {}
local auraState = {}   -- [unit] = list of fake auras { auraInstanceID, icon, duration, expirationTime, applications, dispelName, harmful, mine }
local realmName = "Testrealm"
local group = { kind = nil, units = {} } -- fake roster: kind "party"/"raid", units in order
local rangeOf = {}     -- [unit] = { inRange, checked }
local questID = 0      -- the quest open in the quest giver window
local questLog, questOffers = {}, {}
local instance, money, lootWindow = nil, 0, {}
local nameplates = {}
local extra = { free = {}, durability = {}, addons = {}, macros = {} } -- macros: the character's { name, icon, body } -- info bar: free bag slots, durability, addons, hearthstone, rested XP
-- Bags and bank: containers[bag] = { { id, count, link }, ... }; gear[slot] = id
local containers, gear = {}, {}
local mailLoaded = true
local fishing = { pole = false, lureMS = nil, zone = "Elwynn Forest", fishingLoot = false }
-- Action bars: keybinds by button name, and which actions are usable.
local bindings = { ActionButton1 = "1", ActionButton2 = "SHIFT-Mouse Button 4", ActionButton3 = "c-s-Num Pad 5" }
local usable = {}  -- [action] = "yes" | "mana" | "no"
local afters = {}
local function RunAfters() local list = afters; afters = {}; for _, fn in ipairs(list) do fn() end end
local function TickAll(list)
	for _, t in ipairs(list) do
		if not t.cancelled and (t.left == nil or t.left > 0) then
			if t.left then t.left = t.left - 1 end
			t.fn(t)
		end
	end
end
local editMode = { active = false, gridShown = true, spacing = 20 }
local cvars = {}
local jiberishInstalled = false
local SCREEN_W, SCREEN_H = 1600, 900

local function ResetLog()
	log = { sounds = {}, pushed = {}, prints = {}, emotes = {}, whispers = {}, cancelled = 0, hidden = {}, settings = {},
		reloads = 0, categories = {}, settingsClosed = 0 }
end
ResetLog()

function print(...) local t = {} for i = 1, select("#", ...) do t[#t+1] = tostring(select(i, ...)) end table.insert(log.prints, table.concat(t, " ")) end
local function lastPrint() return log.prints[#log.prints] or "" end
function issecretvalue(v) return type(v) == "table" and v.__secret == true end
date = os.date

---------------------------------------------------------------------------
-- Fake frames (with simple geometry for anchoring and dragging)
---------------------------------------------------------------------------
local FRACTION = {
	TOPLEFT = { 0, 1 }, TOP = { 0.5, 1 }, TOPRIGHT = { 1, 1 },
	LEFT = { 0, 0.5 }, CENTER = { 0.5, 0.5 }, RIGHT = { 1, 0.5 },
	BOTTOMLEFT = { 0, 0 }, BOTTOM = { 0.5, 0 }, BOTTOMRIGHT = { 1, 0 },
}

local Frame = {}
Frame.__index = Frame
local UIParentRect = { left = 0, bottom = 0, w = SCREEN_W, h = SCREEN_H }

local function NewFrame(kind, name, parent)
	local f = setmetatable({ kind = kind, name = name, parent = parent, points = {}, w = 0, h = 0,
		shown = true, scripts = {}, events = {}, unitEvents = {}, text = "" }, Frame)
	table.insert(frames, f)
	if parent then parent.childList = parent.childList or {}; table.insert(parent.childList, f) end
	if name then _G[name] = f end
	return f
end

function Frame:Rect()
	if self.isUIParent then return UIParentRect end
	if self.allPointsOf then
		local r = self.allPointsOf:Rect()
		return r and { left = r.left, bottom = r.bottom, w = r.w, h = r.h }
	end
	local p = self.points[1]
	if not p then return nil end
	local rel = p.rel or self.parent or UIParent
	local rr = rel:Rect()
	if not rr then return nil end
	local rf, pf = FRACTION[p.relPoint], FRACTION[p.point]
	local ax, ay = rr.left + rf[1] * rr.w + p.x, rr.bottom + rf[2] * rr.h + p.y
	return { left = ax - pf[1] * self.w, bottom = ay - pf[2] * self.h, w = self.w, h = self.h }
end
function Frame:SetPoint(point, rel, relPoint, x, y)
	if type(rel) == "number" then rel, relPoint, x, y = nil, point, rel, relPoint end
	if type(relPoint) == "number" then relPoint, x, y = point, relPoint, x end
	relPoint = relPoint or point
	assert(FRACTION[point] and FRACTION[relPoint], "bad anchor point " .. tostring(point))
	self.allPointsOf = nil
	table.insert(self.points, { point = point, rel = rel, relPoint = relPoint, x = x or 0, y = y or 0 })
end
function Frame:ClearAllPoints() self.points = {}; self.allPointsOf = nil end
function Frame:SetAllPoints(rel) self.allPointsOf = rel or self.parent end
function Frame:GetLeft() local r = self:Rect(); return r and r.left end
function Frame:GetEffectiveScale() return self.effScale or 1 end
-- In the frame's own units: divided by its scale, as the game does.
function Frame:GetRect()
	local r = self:Rect()
	if not r then return nil end
	local s = self.effScale or 1
	return r.left / s, r.bottom / s, r.w / s, r.h / s
end
function Frame:SetEnabled(on) self.enabled = on and true or false end
function Frame:GetTop() local r = self:Rect(); return r and (r.bottom + r.h) end
function Frame:GetRight() local r = self:Rect(); return r and (r.left + r.w) end
function Frame:GetBottom() local r = self:Rect(); return r and r.bottom end
function Frame:GetCenter() local r = self:Rect(); if r then return r.left + r.w / 2, r.bottom + r.h / 2 end end
function Frame:SetSize(w, h) self.w, self.h = w, h end
function Frame:SetWidth(w) self.w = w end
function Frame:SetHeight(h) self.h = h end
function Frame:GetWidth() return self.isUIParent and SCREEN_W or self.w end
function Frame:GetHeight() return self.isUIParent and SCREEN_H or self.h end
function Frame:Show() local was = self.shown; self.shown = true; if not was and self.scripts.OnShow then self.scripts.OnShow(self) end end
function Frame:Hide() local was = self.shown; self.shown = false; if was and self.scripts.OnHide then self.scripts.OnHide(self) end end
function Frame:SetShown(v) if v then self:Show() else self:Hide() end end
function Frame:IsShown() return self.shown end
function Frame:SetScript(name, fn) self.scripts[name] = fn end
function Frame:RegisterEvent(e) self.events[e] = true end
function Frame:UnregisterEvent(e) self.events[e] = nil end
-- Like the game's: one or two units (RegisterUnitEvent(event, unit1 [, unit2])).
function Frame:RegisterUnitEvent(e, u, u2) self.events[e] = true; self.unitEvents[e] = u2 and { [u] = true, [u2] = true } or u end
function Frame:StartMoving() self.moving = true end
function Frame:StopMovingOrSizing() self.moving = false end
function Frame:CreateTexture(_, layer) local t = NewFrame("Texture", nil, self); t.layer = layer; return t end
function Frame:GetDrawLayer() return self.layer end
function Frame:GetNormalTexture() return self.normalTex end
function Frame:GetPushedTexture() return self.pushedTex end
function Frame:GetDisabledTexture() return self.disabledTex end
function Frame:IsEnabled() return self.disabled ~= true end
function Frame:SetDesaturated(v) self.desaturated = v end
function Frame:GetHighlightTexture() return self.highlightTex end
function Frame:Enable() self.disabled = false end
function Frame:Disable() self.disabled = true end
function Frame:CreateFontString() return NewFrame("FontString", nil, self) end
function Frame:SetText(t) self.text = t or "" end
function Frame:GetText() return self.text end
function Frame:SetFormattedText(fmt, ...) self.text = fmt:format(...) end
function Frame:SetChecked(v) self.checked = v end
function Frame:GetChecked() return self.checked end
function Frame:SetCheckedTexture(t) self.checkedTex = self.checkedTex or self:CreateTexture(); self.checkedTex.texture = t end
function Frame:GetCheckedTexture() return self.checkedTex end
function Frame:GetDisabledCheckedTexture() return self.disabledCheckedTex end
function Frame:Click(button) if self.scripts.OnClick then self.scripts.OnClick(self, button or "LeftButton") end end
function Frame:EnableKeyboard(v) self.keyboard = v end
function Frame:SetPropagateKeyboardInput(v) self.propagate = v end
function Frame:GetStringHeight() return 14 end
function Frame:GetStringWidth() return #(self.text or "") * 7 end
function Frame:SetSpacing(n) self.spacing = n end
function Frame:HighlightText() self.highlighted = true end
function Frame:SetFocus() self.focused = true end
function Frame:SetCursorPosition(n) self.cursor = n end
function Frame:SetTextColor(r, g, b) self.color = { r, g, b } end
function Frame:GetTextColor() local c = self.color or { 1, 1, 1 } return c[1], c[2], c[3] end
function Frame:SetFixedColor(on) self.fixedColor = on end
function Frame:SetFont(file, size, flags) self.font = { file = file, size = size, flags = flags } end
-- A cooldown's countdown numbers (made on first ask, like the game's).
function Frame:GetCountdownFontString()
	if self.kind ~= "Cooldown" then return nil end
	self.countdownText = self.countdownText or NewFrame("FontString", nil, self)
	return self.countdownText
end
function Frame:SetFormattedText(fmt, ...)
	local args, secret = { ... }, false
	for i = 1, select("#", ...) do if issecretvalue(args[i]) then secret = true end end
	if secret then self.text = SECRET_TEXT else self.text = fmt:format(...) end
end
function Frame:SetText(t) if issecretvalue(t) then self.text = SECRET_TEXT else self.text = t or "" end end
function Frame:SetMinMaxValues(lo, hi) self.min, self.max = lo, hi end
function Frame:SetValue(v) self.value = v end
function Frame:GetValue() return self.value end
function Frame:SetStatusBarColor(r, g, b) self.colour = { r, g, b } end
function Frame:SetReverseFill(v) self.reverse = v end
function Frame:SetAttribute(k, v)
	self.attributes = self.attributes or {}
	self.attributes[k] = v
	if self.scripts.OnAttributeChanged then self.scripts.OnAttributeChanged(self, k, v) end
end
function Frame:HookScript(name, fn)
	local old = self.scripts[name]
	self.scripts[name] = old and function(...) old(...); fn(...) end or fn
end
function Frame:SetGradient(_, from, to) self.gradient = { from = from, to = to } end
function Frame:SetAlphaFromBoolean(v, yes, no)
	self.alpha = issecretvalue(v) and "secret" or (v and yes or no)
end
function Frame:GetAttribute(k) return self.attributes and self.attributes[k] end
function Frame:SetTexture(t) self.texture = t end
function Frame:SetTexCoord(...) self.texCoord = { ... } end
function Frame:SetAlpha(a) self.alpha = a end
function Frame:SetColorTexture(r, g, b, a) self.colour = { r, g, b, a } end
function Frame:SetVertexColor(r, g, b) self.vertex = { r, g, b } end
function Frame:RemoveMaskTexture(m)
	self.removedMask = m
	for i, x in ipairs(self.masks or {}) do if x == m then table.remove(self.masks, i) break end end
end
function Frame:GetAlpha() return self.alpha or 1 end
function Frame:SetScale(sc) self.scale = sc end
function Frame:GetScale() return self.scale or 1 end
function Frame:GetFrameLevel() return self.level or 1 end
function Frame:SetFrameLevel(l) self.level = l end
function Frame:CreateMaskTexture() return NewFrame("MaskTexture", nil, self) end
function Frame:AddMaskTexture(m) self.mask = m end
function Frame:UnregisterAllEvents() self.events = {} end
function Frame:SetParent(p)
	local old = self.parent
	if old and old.childList then
		for i, c in ipairs(old.childList) do if c == self then table.remove(old.childList, i) break end end
	end
	self.parent = p
	if p then p.childList = p.childList or {}; table.insert(p.childList, self) end
end
-- Child frames (not textures or text), in creation order, following SetParent.
local function IsRegion(f) return f.kind == "Texture" or f.kind == "FontString" end
function Frame:GetChildren()
	local list = {}
	for _, f in ipairs(self.childList or {}) do if not IsRegion(f) then list[#list + 1] = f end end
	return unpack(list)
end
function Frame:GetNumChildren() return select("#", self:GetChildren()) end
function Frame:IsForbidden() return self.forbidden or false end
function Frame:EnableMouse(on) self.mouseEnabled = on and true or false end
-- Sliders and scroll areas (the options window).
function Frame:SetOrientation() end
function Frame:SetObeyStepOnDrag() end
function Frame:SetThumbTexture() end
function Frame:SetValueStep(step) self.step = step end
function Frame:SetVerticalScroll(y) self.scrollY = y end
function Frame:GetVerticalScroll() return self.scrollY or 0 end
function Frame:GetVerticalScrollRange() return 0 end
function Frame:ClearFocus() self.focused = false end
function Frame:IsProtected() return self.protected or false end
function Frame:SetClipsChildren(on) self.clips = on end
function Frame:GetStatusBarTexture()
	self.barTexture = self.barTexture or NewFrame("Texture", nil, self)
	return self.barTexture
end
function Frame:SetVertexColorFromBoolean(v, yes, no)
	if issecretvalue(v) then self.vertex = "secret" return end
	local c = v and yes or no
	self.vertex = { c.r, c.g, c.b }
end
function Frame:GetParent() return self.parent end
function Frame:GetName() return self.name end
function Frame:SetIgnoreParentAlpha(v) self.ignoreParentAlpha = v and true or false end
function Frame:GetAtlas() return self.atlas end
function Frame:SetSwipeTexture(t) self.swipeTexture = t end
function Frame:IsMouseOver() return self.mouseOver or false end
function Frame:SetID(id) self.id = id end
function Frame:GetID() return self.id or 0 end
function Frame:GetNumMaskTextures() return #(self.masks or {}) end
function Frame:GetMaskTexture(i) return (self.masks or {})[i] end
function Frame:GetRegions()
	local list = {}
	for _, f in ipairs(self.childList or {}) do if f.kind == "Texture" or f.kind == "FontString" then list[#list + 1] = f end end
	return unpack(list)
end
function Frame:GetFontString()
	self.fontString = self.fontString or NewFrame("FontString", nil, self)
	return self.fontString
end
function Frame:GetObjectType() return self.kind end
function Frame:GetScript(name) return self.scripts[name] end
function Frame:GetNumPoints() return #self.points end
function Frame:GetPoint(i)
	local p = self.points[i or 1]
	if p then return p.point, p.rel, p.relPoint, p.x, p.y end
end
-- SetPoint on a point the frame already has replaces it, as in the game.
local AddPoint = Frame.SetPoint
function Frame:SetPoint(point, ...)
	for i, p in ipairs(self.points) do if p.point == point then table.remove(self.points, i) break end end
	return AddPoint(self, point, ...)
end
function Frame:SetCooldown(start, duration) self.cooldownStart, self.cooldownDuration, self.durationObject = start, duration, nil end
function Frame:SetCooldownFromDurationObject(d) self.durationObject, self.cooldownStart = d, nil end
function Frame:Clear() self.cooldownStart, self.durationObject = nil, nil end
function Frame:IsVisible() local f = self while f do if not f.shown then return false end f = f.parent end return true end
local NOOPS = { "SetFrameStrata", "SetToplevel", "SetClampedToScreen", "SetMovable",
	"RegisterForDrag", "RegisterForClicks", "SetDontSavePosition", "SetSwipeColor",
	"SetJustifyH", "SetShadowOffset", "SetAutoFocus", "SetMaxLetters", "SetMultiLine", "SetFontObject",
	"SetScrollChild", "SetOwner", "AddLine", "ClearLines", "SetSpellByID", "SetItemByID", "SetShadowColor", "SetWordWrap",
	"SetStatusBarTexture", "EnableMouseWheel", "SetUserPlaced", "IsMovable", "SetUnit", "SetReverse", "SetDrawEdge", "SetDrawBling", "SetHideCountdownNumbers" }
for _, m in ipairs(NOOPS) do Frame[m] = function() end end

local function Fire(event, ...)
	for _, f in ipairs(frames) do
		if f.events[event] and f.scripts.OnEvent then
			local unit = f.unitEvents[event]
			if not unit or unit == (...) or (type(unit) == "table" and unit[(...)]) then f.scripts.OnEvent(f, event, ...) end
		end
	end
end
local function Script(f, name, ...) assert(f.scripts[name], "no " .. name .. " script")(f, ...) end

---------------------------------------------------------------------------
-- Fake game API
---------------------------------------------------------------------------
local function InstallClient()
	frames, tickers = {}, {}
	UIParent = setmetatable({ isUIParent = true, points = {}, shown = true, scripts = {}, events = {}, unitEvents = {} }, Frame)
	GameTooltip = NewFrame("GameTooltip", "GameTooltip")
	UISpecialFrames = {}
	SlashCmdList = {}
	-- The secure group header: rebuilds its buttons from the fake roster
	-- whenever it's shown or an attribute changes, like Blizzard's.
	local function HeaderUnits(h)
		local a = h.attributes or {}
		if group.kind == "raid" and a.showRaid then return group.units end
		if group.kind == "party" and a.showParty then
			local list = {}
			if a.showPlayer then list[1] = "player" end
			for _, u in ipairs(group.units) do list[#list + 1] = u end
			return list
		end
		if group.kind == nil and a.showSolo then return { "player" } end
		return {}
	end
	local function HeaderUpdate(h)
		if not h:IsVisible() or (h.attributes and h.attributes._ignore) then return end
		local list = HeaderUnits(h)
		local start = h:GetAttribute("startingIndex") or 1
		local shown = #list - (start - 1)
		for i = 1, math.max(1, shown) do
			if not h[i] then
				h[i] = NewFrame("Button", h.name .. "UnitButton" .. i, h)
				h[i].template = h:GetAttribute("template")
				h[i].configCode = h:GetAttribute("initialConfigFunction")
			end
		end
		local i = 1
		while h[i] do
			local unit = (i <= shown) and list[start + i - 1] or nil
			if h[i]:GetAttribute("unit") ~= unit then h[i]:SetAttribute("unit", unit) end
			h[i].shown = unit ~= nil
			i = i + 1
		end
		log.headerUpdates = (log.headerUpdates or 0) + 1
	end
	function CreateFrame(kind, name, parent, template)
		local f = NewFrame(kind, name, parent or UIParent)
		if template and template:find("Header") then
			f.shown = false
			f.attributes = {
				showParty = template == "SecurePartyHeaderTemplate" or nil,
				showRaid = template == "SecureRaidGroupHeaderTemplate" or nil,
			}
			f.scripts.OnShow = HeaderUpdate
			f.scripts.OnAttributeChanged = function(h, k) if k ~= "_ignore" then HeaderUpdate(h) end end
			f.headerUpdate = HeaderUpdate
		end
		return f
	end
	-- Quest windows: three quest giver pages and the quest log's detail page,
	-- each with its parchment texture (.Bg).
	for _, name in ipairs({ "QuestFrameDetailPanel", "QuestFrameProgressPanel", "QuestFrameRewardPanel" }) do
		local panel = NewFrame("Frame", name)
		panel.Bg = panel:CreateTexture()
		panel.Bg:SetSize(300, 400)
		panel.shown = false
	end
	QuestFrame = NewFrame("Frame", "QuestFrame")
	QuestFrame.shown = false
	QuestMapFrame = NewFrame("Frame", "QuestMapFrame")
	QuestMapFrame.DetailsFrame = NewFrame("Frame", nil, QuestMapFrame)
	QuestMapFrame.DetailsFrame.Bg = QuestMapFrame.DetailsFrame:CreateTexture()
	QuestMapFrame.DetailsFrame.Bg:SetSize(280, 500)
	function QuestMapFrame_ShowQuestDetails(id) QuestMapFrame.DetailsFrame.questID = id end
	function QuestMapFrame_CloseQuestDetails() QuestMapFrame.DetailsFrame.questID = nil end
	function hooksecurefunc(t, name, fn)
		if type(t) == "string" then t, name, fn = _G, t, name end
		local old = t[name]
		t[name] = function(...) local a, b = old(...); fn(...); return a, b end
	end
	-- Blizzard's panel manager: puts a panel at its usual spot (top left) when
	-- it opens, and re-places every open panel when asked.
	function ShowUIPanel(frame)
		if not frame or frame:IsShown() then return end
		frame:Show()
		frame:ClearAllPoints()
		frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
	end
	function HideUIPanel(frame) if frame then frame:Hide() end end
	function UpdateUIPanelPositions()
		for _, f in ipairs(frames) do
			if f.uiPanel and f:IsShown() then
				f:ClearAllPoints()
				f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
			end
		end
	end
	function GetQuestID() return questID end
	function UnitXP() return unitState.player.xp or 0 end
	function UnitXPMax() return unitState.player.xpMax or 1000 end
	function GetMaxLevelForPlayerExpansion() return 60 end
	function CreateColor(r, g, b, a) return { r = r, g = g, b = b, a = a } end
	C_CVar = {
		GetCVar = function(k) return cvars[k] end,
		SetCVar = function(k, v) cvars[k] = tostring(v); log.cvarSets = (log.cvarSets or 0) + 1 end,
	}
	function RegisterStateDriver(frame, state, condition) frame.stateDriver = { state = state, condition = condition } end
	function UnitInRange(u) local r = rangeOf[u]; if r then return r[1], r[2] end return true, true end
	function UnitIsGroupLeader(u) local d = unitState[u]; return d and d.leader or false end
	function GetRaidTargetIndex(u) local d = unitState[u]; return d and d.marker end
	function SetRaidTargetIconTexture(tex, index) tex.markerIndex = index end
	C_AddOns = { GetAddOnMetadata = function() return "@project-version@" end }
	function GetTime() return now end
	function InCombatLockdown() return inCombat end
	function IsControlKeyDown() return ctrlDown == true end
	-- Objects and friendly units on nameplates.
	function UnitIsGameObject(u) return (unitState[u] or {}).object == true end
	function UnitNameplateShowsWidgetsOnly(u) return (unitState[u] or {}).widgetsOnly == true end
	function UnitIsFriend(_, u) return (unitState[u] or {}).friendly == true end
	-- Instances: instance = nil (outside) or { name, kind, id }.
	function IsInInstance() if instance then return true, instance.kind end return false, "none" end
	function GetInstanceInfo()
		if not instance then return "Eastern Kingdoms", "none", 0, "", 0, 0, false, 0 end
		return instance.name, instance.kind, 1, "Normal", 5, 0, false, instance.id
	end
	function time() return math.floor(now) end
	function date(fmt, t) return os.date(fmt, t) end
	function wipe(t) for k in pairs(t) do t[k] = nil end return t end
	function GetMoney() return money end
	function strtrim(t) return (t:gsub("^%s+", ""):gsub("%s+$", "")) end
	-- The mail window (Blizzard_MailFrame): made when "mailLoaded" is set.
	if mailLoaded then
		MailFrame = NewFrame("Frame", "MailFrame")
		SendMailFrame = NewFrame("Frame", "SendMailFrame", MailFrame)
		SendMailNameEditBox = NewFrame("EditBox", "SendMailNameEditBox", SendMailFrame)
		SendMailSubjectEditBox = NewFrame("EditBox", "SendMailSubjectEditBox", SendMailFrame)
		function SendMailFrame_SendMail() log.mailSent = SendMailNameEditBox:GetText() end
	else
		MailFrame, SendMailFrame, SendMailNameEditBox, SendMailFrame_SendMail = nil, nil, nil, nil
	end
	function GetNumLootItems() return #lootWindow end
	function GetLootSlotLink(i) return lootWindow[i] and lootWindow[i].link end
	function GetLootSlotInfo(i) local l = lootWindow[i]; if l then return nil, l.link, 1, nil, l.quality end end
	function IsShiftKeyDown() return shiftDown end
	C_Secrets = { ShouldAurasBeSecret = function() return aurasSecret end,
		ShouldUnitThreatStateBeSecret = function() return extra.threatSecret or false end,
		ShouldUnitThreatValuesBeSecret = function() return extra.threatSecret or false end }
	function UnitName(u) local d = units[u]; if d then return d.name, d.surname end end
	function UnitIsPlayer(u) local d = units[u]; return d and d.isPlayer or false end
	function UnitIsUnit(a, b)
		if b == "player" then local d = units[a]; return d and d.isSelf or false end
		if unitState[a] and unitState[a] == unitState[b] then return true end
		return a == b
	end
	function UnitInParty(u) local d = units[u]; return d and d.inParty or false end
	function UnitInRaid() return nil end
	function GetRealmName() return realmName end
	function CancelDuel() log.cancelled = log.cancelled + 1 end
	function StaticPopup_Hide(which) table.insert(log.hidden, which) end
	C_ChatInfo = {
		PerformEmote = function(emote, target) table.insert(log.emotes, emote .. ">" .. tostring(target)); return true end,
		SendChatMessage = function(msg, kind, _, target) table.insert(log.whispers, kind .. ">" .. target .. ">" .. msg) end,
	}
	C_UI = { Reload = function() log.reloads = log.reloads + 1 end }
	-- Unit frame APIs
	local function U(unit) return unitState[unit] or {} end
	function UnitExists(u) return unitState[u] ~= nil end
	-- A unit's GUID: the same while it's the same fake unit table (a new target is a new table).
	function UnitGUID(u)
		local st = unitState[u]
		if not st then return nil end
		st.guid = st.guid or tostring(st)
		return st.guid
	end
	function UnitClass(u) return U(u).class and "Class", U(u).class end
	function UnitHealth(u) return U(u).hp or 0 end
	function UnitHealthMax(u) return U(u).hpMax or 1 end
	CurveConstants = { ScaleTo100 = {} }
	function UnitHealthPercent(u, _, curve)
		local d = U(u)
		if issecretvalue(d.hp) then return SECRET end
		return (d.hp or 0) / (d.hpMax or 1) * (curve and 100 or 1)
	end
	function UnitPower(u) return U(u).power or 0 end
	function UnitPowerMax(u) return U(u).powerMax or 0 end
	function UnitPowerType(u) return U(u).powerType or 0, U(u).powerToken or "MANA" end
	-- Combo points sit on the target (Forever): unitState.player.combo, maybe secret.
	function GetComboPoints(u, t) return unitState[t] and U(u).combo or 0 end
	function UnitReaction(u) return U(u).reaction end
	function UnitIsTapDenied(u) return U(u).tapped or false end
	function UnitLevel(u) return U(u).level or 1 end
	function UnitClassification(u) return U(u).classification or "normal" end
	function UnitIsDeadOrGhost(u) return U(u).dead or false end
	function UnitIsGhost(u) return U(u).ghost or false end
	function UnitIsConnected(u) return U(u).offline ~= true end
	function AbbreviateLargeNumbers(n)
		if issecretvalue(n) then return SECRET end
		if n >= 1000 then return (("%.1fK"):format(n / 1000)) end
		return tostring(n)
	end
	C_ClassColor = { GetClassColor = function(class)
		local c = ({ DRUID = { 1, 0.49, 0.04 }, SHAMAN = { 0, 0.44, 0.87 } })[class]
		if c then return { r = c[1], g = c[2], b = c[3] } end
	end }
	CLASS_ICON_TCOORDS = { DRUID = { 0.75, 1, 0, 0.25 }, SHAMAN = { 0.25, 0.5, 0.25, 0.5 } }
	STANDARD_TEXT_FONT = "Fonts\\FRIZQT__.TTF"
	function SetPortraitTexture(tex, unit) tex.portraitOf = unit end
	function RegisterUnitWatch(frame) frame.unitWatch = true end
	function UnregisterUnitWatch(frame) frame.unitWatch = false end
	function UnitIsPVP(u) local d = unitState[u]; return d and d.pvp or false end
	function UnitIsPVPFreeForAll() return false end
	function GameTooltip_SetDefaultAnchor() end
	local function Cast(u, wantChannel)
		local c = casting[u]
		if not c or (c.channel or false) ~= wantChannel then return nil end
		if wantChannel then return c.name, c.name, c.texture, c.startMS, c.endMS, false, c.notInterruptible end
		return c.name, c.name, c.texture, c.startMS, c.endMS, false, c.castID, c.notInterruptible
	end
	function UnitCastingInfo(u) return Cast(u, false) end
	-- Nameplates: nameplates[unit] = Blizzard's plate (with .UnitFrame and its children).
	C_NamePlate = {
		GetNamePlateForUnit = function(u) local np = nameplates[u]; if np and not np.forbiddenPlate then return np end end,
		GetNamePlates = function() local list = {} for _, np in pairs(nameplates) do if not np.forbiddenPlate then list[#list + 1] = np end end return list end,
	}
	function UnitCanAttack(_, u) return U(u).attackable or false end
	-- Threat on mob u: unitState[u].tanking / .threatStatus / .threatPercent / .threatLead.
	-- (or per person: unitState[u].threatBy[who] = { tanking, status, raw, lead })
	function UnitDetailedThreatSituation(who, u)
		local d = U(u)
		if d.threatBy then
			local t = d.threatBy[who]
			if not t then return nil end
			return t.tanking, t.status, t.raw, t.raw, 1000
		end
		return d.tanking, d.threatStatus, d.threatPercent, d.threatPercent, 1000
	end
	function UnitThreatPercentageOfLead(who, u)
		local d = U(u)
		if d.threatBy then return d.threatBy[who] and d.threatBy[who].lead end
		return d.threatLead
	end
	function GetThreatStatusColor(status)
		local c = ({ [0] = { 0.69, 0.69, 0.69 }, { 1, 1, 0.47 }, { 1, 0.6, 0 }, { 1, 0, 0 } })[status]
		return c[1], c[2], c[3]
	end
	function UnitAffectingCombat() return inCombat end
	function GetCreatureDifficultyColor() return { r = 1, g = 1, b = 0 } end
	function UnitChannelInfo(u) return Cast(u, true) end
	-- Auras
	Enum = { UnitAuraSortRule = { Expiration = 3 }, EditModeAccountSetting = { ShowGrid = 0, GridSpacing = 1 },
		TooltipDataType = { Item = 0, Spell = 1, Unit = 2 },
		WeaponSlot = { MainHand = 0, OffHand = 1, Ranged = 2 } }
	-- Fishing: a pole in the main hand (item 6256), an optional lure on it.
	function GetInventoryItemID(_, slot)
		if gear[slot] then return gear[slot] end
		if slot == 16 then return fishing.pole and 6256 or 2131 end
	end
	function GetInventoryItemLink(_, slot) local id = GetInventoryItemID(nil, slot); return id and ("[Item " .. id .. "]") end
	function UnitFactionGroup() return extra.faction or "Alliance" end
	function GetBindLocation() return extra.bind or "Ironforge" end
	function GetXPExhaustion() return extra.rested end
	function GetInventoryItemDurability(slot) local d = extra.durability[slot]; if d then return d[1], d[2] end end
	function UpdateAddOnMemoryUsage() extra.memoryChecked = true end
	function GetAddOnMemoryUsage(i) return extra.addons[i] and extra.addons[i][2] or 0 end
	C_AddOns.GetNumAddOns = function() return #extra.addons end
	C_AddOns.IsAddOnLoaded = function() return true end
	C_AddOns.GetAddOnInfo = function(i) return extra.addons[i][1], extra.addons[i][1] end
	C_Container = {
		GetItemCooldown = function() return extra.hearthStart or 0, extra.hearthDuration or 0, 1 end,
		GetContainerNumFreeSlots = function(bag) return extra.free[bag] or 0, 0 end,
		GetContainerNumSlots = function(bag) return containers[bag] and #containers[bag] or 0 end,
		GetContainerItemInfo = function(bag, slot)
			local i = containers[bag] and containers[bag][slot]
			if i then return { itemID = i[1], stackCount = i[2], hyperlink = i[3], quality = i[4] } end
		end,
	}
	local tooltipCalls = {}
	TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn) tooltipCalls[#tooltipCalls + 1] = { kind = kind, fn = fn } end }
	local function ShowTooltip(kind, data)
		GameTooltip.lines = {}
		if GameTooltip.scripts.OnTooltipCleared then GameTooltip.scripts.OnTooltipCleared(GameTooltip) end
		for _, c in ipairs(tooltipCalls) do if c.kind == kind then c.fn(GameTooltip, data) end end
		return GameTooltip.lines
	end
	function ShowItemTooltip(id, link) GameTooltip.itemLink = link; return ShowTooltip(0, { id = id }) end
	function ShowSpellTooltip(id) return ShowTooltip(1, { id = id }) end
	function ShowUnitTooltip(unit) GameTooltip.unit = unit; return ShowTooltip(2, {}) end
	function GameTooltip:AddDoubleLine(l, r) table.insert(self.lines, l .. " " .. r) end
	function GameTooltip:AddLine(text, r, g, b)
		self.lines = self.lines or {}
		table.insert(self.lines, text)
		self.lastLineColour = { r, g, b }
	end
	function GameTooltip:GetUnit() return "Someone", self.unit end
	function GameTooltip:GetItem() return "Item", self.itemLink end
	GameTooltip.NineSlice = NewFrame("Frame", nil, GameTooltip)
	ItemRefTooltip = NewFrame("GameTooltip", "ItemRefTooltip")
	ItemRefTooltip.NineSlice = NewFrame("Frame", nil, ItemRefTooltip)
	GameTooltipStatusBar = NewFrame("StatusBar", "GameTooltipStatusBar", GameTooltip)
	function GameTooltipStatusBar:SetStatusBarTexture(t) self.barTex = t end
	-- Blizzard's tooltip fonts.
	for _, n in ipairs({ "GameTooltipHeaderText", "GameTooltipText", "GameTooltipTextSmall" }) do
		local font = { font = { "Fonts\\FRIZQT__.TTF", n == "GameTooltipHeaderText" and 14 or 12, "" } }
		function font:GetFont() return self.font[1], self.font[2], self.font[3] end
		function font:SetFont(f, size, flags) self.font = { f, size, flags } end
		_G[n] = font
	end
	SharedTooltip_SetBackdropStyle = function(tooltip) tooltip.NineSlice:SetAlpha(1) end
	C_Item = {
		GetItemIconByID = function() return 134400 end,
		GetItemQualityByID = function(id) return ({ [2770] = 1, [6256] = 4 })[id] or 2 end,
		GetItemQualityColor = function(q)
			local c = ({ [2] = { 0.12, 1, 0 }, [4] = { 0.64, 0.21, 0.93 } })[q]
			return c[1], c[2], c[3]
		end,
		GetDetailedItemLevelInfo = function() return 33 end,
		GetItemInfoInstant = function(id) if id == 6256 then return id, "Weapon", "Fishing Poles", "INVTYPE_2HWEAPON", 1, 2, 20 end return id, "Weapon", "Daggers", "INVTYPE_WEAPON", 1, 2, 15 end,
		GetWeaponEnchantInfo = function(slot)
			if slot == 0 and fishing.lureMS then return { { hasEnchant = true, timeLeft = fishing.lureMS, charges = 0 } } end
			return {}
		end,
	}
	function GetRealZoneText() return fishing.zone end
	-- Blizzard's action buttons, with the bits of its own behaviour StzxUI hooks.
	RANGE_INDICATOR = "\226\151\143"
	C_ActionBar = { IsUsableAction = function(action)
		local u = usable[action] or "yes"
		return u == "yes", u == "mana"
	end }
	local function ActionButton(name, width, action)
		local b = NewFrame("CheckButton", name)
		b:SetSize(width, width)
		b.action = action
		for _, key in ipairs({ "icon", "IconMask", "SlotArt", "SlotBackground", "NormalTexture", "PushedTexture",
			"HighlightTexture", "CheckedTexture" }) do b[key] = b:CreateTexture() end
		b.HotKey, b.Count, b.Name = NewFrame("FontString", nil, b), NewFrame("FontString", nil, b), NewFrame("FontString", nil, b)
		b.cooldown = NewFrame("Cooldown", nil, b)
		function b:UpdateButtonArt() self.NormalTexture:SetAlpha(1); self.SlotArt:Show(); self.PushedTexture:SetAlpha(1) end
		function b:UpdateHotkeys()
			local key = bindings[self.name]
			self.HotKey:SetText(key or RANGE_INDICATOR)
			self.HotKey:ClearAllPoints()
			self.HotKey:SetPoint("TOPRIGHT", self, "TOPRIGHT", 0, 0)
		end
		function b:UpdateUsable()
			local u = usable[self.action] or "yes"
			if u == "yes" then self.icon:SetVertexColor(1, 1, 1)
			elseif u == "mana" then self.icon:SetVertexColor(0.5, 0.5, 1)
			else self.icon:SetVertexColor(0.4, 0.4, 0.4) end
		end
		b:UpdateButtonArt(); b:UpdateHotkeys(); b:UpdateUsable()
		return b
	end
	MainActionBar = NewFrame("Frame", "MainActionBar")
	MainActionBar.actionButtons = {}
	for i = 1, 12 do MainActionBar.actionButtons[i] = ActionButton("ActionButton" .. i, 45, i) end
	-- Blizzard frames Edit Mode doesn't place.
	for _, name in ipairs({ "AlertFrame", "UIErrorsFrame", "ZoneTextFrame", "UIWidgetTopCenterContainerFrame",
		"BossBanner", "EventToastManagerFrame" }) do
		local f = NewFrame("Frame", name)
		f:SetSize(100, 20)
		f:SetPoint("TOP", UIParent, "TOP", 0, -100)
	end
	-- The minimap, as Forever builds it.
	MinimapCluster = NewFrame("Frame", "MinimapCluster")
	Minimap = NewFrame("Frame", "Minimap", MinimapCluster)
	Minimap:SetSize(198, 198)
	Minimap:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -20, -20)
	Minimap.ZoomIn, Minimap.ZoomOut = NewFrame("Button", nil, Minimap), NewFrame("Button", nil, Minimap)
	function Minimap:SetMaskTexture(t) self.mask = t end
	MinimapCompassTexture = NewFrame("Texture", "MinimapCompassTexture", MinimapCluster)
	MinimapCompassTextureUnderlay = NewFrame("Texture", "MinimapCompassTextureUnderlay", MinimapCluster)
	function MinimapCluster:UpdateMinimapConfig()
		Minimap:SetMaskTexture("ui-hud-minimap-frame-generic-mask")
		MinimapCompassTexture:SetAlpha(1)
	end
	GetMinimapShape = nil
	MinimapBackdrop = NewFrame("Frame", "MinimapBackdrop", MinimapCluster)
	-- Blizzard's nameplate aura icon (its code; it fills in an icon).
	NamePlateAuraItemMixin = { SetAura = function(self, aura) self.Icon:SetTexture(aura.icon) end }
	-- Blizzard's dark "parchment" fonts and quest text colouring.
	for _, n in ipairs({ "QuestFont", "QuestTitleFont", "GameFontBlack" }) do
		local font = { colour = { 0, 0, 0 }, font = { "Fonts\\FRIZQT__.TTF", 13, "" } }
		function font:SetTextColor(r, g, b) self.colour = { r, g, b } end
		function font:GetFont() return self.font[1], self.font[2], self.font[3] end
		function font:SetFont(f, size, flags) self.font = { f, size, flags } end
		function font:SetShadowColor(r, g, b, a) self.shadow = { r, g, b, a } end
		function font:SetShadowOffset(x, y) self.shadowOffset = { x, y } end
		_G[n] = font
	end
	function QuestFrame_SetTextColor(fontString) fontString:SetTextColor(0.18, 0.12, 0.06) end
	function QuestFrame_SetTitleTextColor(fontString) fontString:SetTextColor(0, 0, 0) end
	function QuestInfo_Display() end
	QuestInfoFrame = NewFrame("Frame", "QuestInfoFrame")
	-- Blizzard's window tabs.
	function PanelTemplates_SelectTab(tab) tab.LeftActive:Show() end
	function PanelTemplates_DeselectTab(tab) tab.LeftActive:Hide() end
	-- Globals Blizzard made are "secure"; an addon's (marked .addon here) aren't.
	function issecurevariable(t, k)
		if k == nil then k = t end
		local v = _G[k]
		return not (type(v) == "table" and v.addon)
	end
	-- Blizzard's own named button on the minimap: must stay.
	NewFrame("Button", "MiniMapTrackingButton", Minimap):SetSize(20, 20)
	LibStub = nil
	PetActionBar = NewFrame("Frame", "PetActionBar")
	PetActionBar.actionButtons = { ActionButton("PetActionButton1", 30, 121) }
	function ActionButton_UpdateRangeIndicator(button, checksRange, inRange)
		button.HotKey:SetTextColor(checksRange and not inRange and 1 or 0.6, 0.6, 0.6)
	end
	function IsFishingLoot() return fishing.fishingLoot end
	function PlaySound(id) table.insert(log.sounds, id) end
	-- Edit Mode: Blizzard's callback registry and its manager frame, with one
	-- system frame (an action bar at half scale) to snap to.
	local callbacks = {}
	EventRegistry = {
		RegisterCallback = function(_, event, fn, owner) callbacks[event] = callbacks[event] or {}; callbacks[event][owner] = fn end,
		TriggerEvent = function(_, event) for _, fn in pairs(callbacks[event] or {}) do fn() end end,
	}
	EditModeManagerFrame = NewFrame("Frame", "EditModeManagerFrame")
	EditModeManagerFrame.Grid = NewFrame("Frame", nil, EditModeManagerFrame)
	function EditModeManagerFrame:IsEditModeActive() return editMode.active end
	function EditModeManagerFrame:GetAccountSettingValue(setting) if setting == 1 then return editMode.spacing end end
	function EditModeManagerFrame:SetGridShown(on) editMode.gridShown = on; self.Grid.shown = on end
	function EditModeManagerFrame:SetGridSpacing(n) editMode.spacing = n end
	local bar = NewFrame("Frame", "EditModeTestBar")
	bar.effScale = 0.5
	bar:SetSize(500, 50)
	bar:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 600, 100)
	EditModeManagerFrame.registeredSystemFrames = { bar }
	C_UnitAuras = {
		GetUnitAuras = function(unit, filter, maxCount)
			local list = {}
			for _, a in ipairs(auraState[unit] or {}) do
				local wantHarmful = filter:find("HARMFUL", 1, true) ~= nil
				local onlyMine = filter:find("PLAYER", 1, true) ~= nil
				if (a.harmful or false) == wantHarmful and (not onlyMine or a.mine) and #list < (maxCount or 99) then
					table.insert(list, a)
				end
			end
			return list
		end,
		GetAuraDuration = function(unit, id) return { durationOf = id } end,
		GetAuraApplicationDisplayCount = function(unit, id) return SECRET end,
	}
	function GameTooltip:SetUnitAuraByAuraInstanceID(unit, id) self.auraShown = id end
	-- The optional JiberishUI Icons addon (only its public table)
	if jiberishInstalled then
		local JI = { mergedStylePacks = {
			class = { styles = { fabled = { name = "Fabled" }, fabledrealm = { name = "Fabled Realm" } } },
			race = { styles = { fabledazeroth = { name = "Fabled Azeroth" } } },
		} }
		function JI:GetUnitIcon(unit, style)
			if not (unitState[unit] and unitState[unit].class) or not UnitIsPlayer(unit) then return end
			return { texCoords = { 0.125, 0.125, 0.125, 0.25, 0.25, 0.125, 0.25, 0.25 } }, "Interface\\AddOns\\JiberishIcons\\Media\\Class\\" .. style, 1024
		end
		JiberishIcons = { JI }
	else
		JiberishIcons = nil
	end
	-- Blizzard's own frames that StzxUI hides
	for _, name in ipairs({ "PlayerFrame", "TargetFrame", "PlayerCastingBarFrame", "TargetFrameSpellBar",
		"FocusFrame", "FocusFrameSpellBar", "PetFrame", "TargetFrameToT", "PartyFrame",
		"CompactRaidFrameManager", "CompactRaidFrameContainer" }) do
		blizzard[name] = NewFrame("Frame", name)
		blizzard[name].events.SOMETHING = true
	end
	function GetFramerate() return 59.6 end
	function GetNetStats() return 0, 0, 42, 61 end
	C_Map = {
		GetBestMapForUnit = function() return extra.mapID or 1429 end,
		GetPlayerMapPosition = function() if mapPos then return { GetXY = function() return mapPos[1], mapPos[2] end } end end,
	}
	C_Timer = {
		NewTicker = function(_, fn, iterations)
			local t = { fn = fn, left = iterations }
			function t:Cancel() self.cancelled = true end
			table.insert(tickers, t)
			return t
		end,
		After = function(_, fn) table.insert(afters, fn) end,
	}
	-- Quest log and party: questLog = list of { questID, pushable, onQuest = { [unit] = bool } }
	C_QuestLog = {
		GetNumQuestLogEntries = function() return #questLog end,
		GetInfo = function(i) local q = questLog[i]; return q and { questID = q.questID, isHeader = q.header } end,
		GetLogIndexForQuestID = function(id) for i, q in ipairs(questLog) do if q.questID == id then return i end end end,
		IsPushableQuest = function(id) for _, q in ipairs(questLog) do if q.questID == id then return q.pushable end end return false end,
		IsComplete = function(id) for _, q in ipairs(questLog) do if q.questID == id then return q.complete or false end end return false end,
		IsUnitOnQuest = function(unit, id)
			for _, q in ipairs(questLog) do if q.questID == id then return (q.onQuest or {})[unit] or false end end
			return (questOffers[id] or {})[unit] or false
		end,
	}
	function GetQuestLogRewardXP(id) for _, q in ipairs(questLog) do if q.questID == id then return q.xp or 0 end end return 0 end
	function QuestLogPushQuest(index) table.insert(log.pushed, questLog[index].questID) end
	function IsInGroup() return group.kind ~= nil end
	-- Helpers: merchants, looting, NPC chat, errors, combat, reminders, gathering.
	function IsInRaid() return group.kind == "raid" end
	function GetNumGroupMembers() return #group.units end
	function GetNumSubgroupMembers() local n = 0 for _, u in ipairs(group.units) do if u:find("^party") then n = n + 1 end end return n end
	function UnitGroupRolesAssigned(u) return (unitState[u] or {}).role or "NONE" end
	function UnitIsDead(u) return (unitState[u] or {}).dead or false end
	function UnitIsEnemy(_, u) return (unitState[u] or {}).enemy or false end
	if not UnitIsPlayer then function UnitIsPlayer(u) return (unitState[u] or {}).isPlayer or false end end
	function GetGuildInfo(u) return (unitState[u] or {}).guild end
	function RaidNotice_AddMessage(_, text) log.raidWarning = "old way: " .. text end
	RaidWarningUtil = { AddMessage = function(text, colour) log.raidWarning, log.raidColour = text, colour end }
	RaidWarningFrame = RaidWarningFrame or {}
	SOUNDKIT = SOUNDKIT or { RAID_WARNING = 8959, UI_BNET_TOAST = 18019 }
	function strsplit(sep, text)
		local parts = {}
		for part in (text .. sep):gmatch("(.-)" .. sep:gsub("%p", "%%%0")) do parts[#parts + 1] = part end
		return unpack(parts)
	end
	WorldFrame = WorldFrame or NewFrame("Frame", "WorldFrame", UIParent)
	function SetOverrideBindingClick(owner, _, key, name) log.binding = { owner = owner, key = key, name = name } end
	function ClearOverrideBindings() log.binding = nil end
	C_VignetteInfo = {
		GetVignettes = function() local list = {} for guid in pairs(extra.vignettes or {}) do list[#list + 1] = guid end return list end,
		GetVignetteInfo = function(guid) return (extra.vignettes or {})[guid] end,
		GetVignettePosition = function(guid)
			local v = (extra.vignettes or {})[guid]
			if v and v.x then return { GetXY = function() return v.x, v.y end } end
		end,
	}
	-- Macros (the game refuses edits in combat).
	function GetMacroIndexByName(name) for i, m in ipairs(extra.macros) do if m.name == name then return i end end return 0 end
	function GetMacroInfo(i) local m = extra.macros[i]; if m then return m.name, m.icon, m.body end end
	function EditMacro(i, name, icon, body)
		assert(not inCombat, "EditMacro in combat")
		local m = extra.macros[i]
		m.name, m.icon, m.body = name or m.name, icon or m.icon, body or m.body
		log.macroEdits = (log.macroEdits or 0) + 1
		return i
	end
	function CreateMacro(name, icon, body, perCharacter)
		assert(not inCombat, "CreateMacro in combat")
		if extra.macrosFull then return 0 end
		extra.macros[#extra.macros + 1] = { name = name, icon = icon, body = body, perCharacter = perCharacter }
		return #extra.macros
	end
	-- Map waypoints.
	C_Map.GetMapInfo = function(id) return ({ [1429] = { name = "Elwynn Forest" }, [1436] = { name = "Westfall" } })[id] end
	C_Map.CanSetUserWaypointOnMap = function() return true end
	C_Map.SetUserWaypoint = function(point) log.waypoint = point end
	UiMapPoint = { CreateFromCoordinates = function(mapID, x, y) return { mapID = mapID, x = x, y = y } end }
	C_SuperTrack = { SetSuperTrackedUserWaypoint = function(on) log.superTracked = on end }
	function UnitOnTaxi() return extra.taxi or false end
	function UnitHasVehicleUI() return false end
	function IsMounted() return extra.mounted or false end
	function IsResting() return extra.resting or false end
	function GetCVarBool(name) return cvars[name] == "1" end
	function IsModifiedClick() return false end
	function LootSlot(i) log.looted = log.looted or {}; table.insert(log.looted, i) end
	function CanMerchantRepair() return extra.canRepair or false end
	function GetRepairAllCost() return extra.repairCost or 0, (extra.repairCost or 0) > 0 end
	function CanGuildBankRepair() return extra.guildRepair or false end
	function RepairAllItems(guild) log.repaired = guild and "guild" or "own" end
	function GetGuildBankWithdrawMoney() return extra.guildAllowance or -1 end
	function GetGuildBankMoney() return extra.guildBank or 1000000 end
	function GetActiveQuestID() return nil end
	-- Like the game: the coin formatter is only in C_CurrencyInfo (no global GetCoinTextureString).
	C_CurrencyInfo = C_CurrencyInfo or {}
	function C_CurrencyInfo.GetCoinTextureString(c) return c .. "c" end
	function GetInventoryItemCount() return extra.ammoCount or 0 end
	INVSLOT_AMMO = 0
	-- Battleground scoreboard: extra.bgWinner (0 Horde, 1 Alliance), extra.scores = { PVPScoreInfo, ... }.
	function GetBattlefieldWinner() return extra.bgWinner end
	function GetNumBattlefieldScores() return #(extra.scores or {}) end
	function GetBattlefieldInstanceRunTime() return 900000 end
	C_PvP = { GetScoreInfo = function(i) return extra.scores[i] end }
	-- Quest giver buttons (what auto quests would click).
	function AcceptQuest() log.accepted = (log.accepted or 0) + 1 end
	function CompleteQuest() log.completed = (log.completed or 0) + 1 end
	function GetQuestReward(choice) log.rewardTaken = choice end
	function IsQuestCompletable() return extra.completable or false end
	function GetNumQuestChoices() return #(extra.choices or {}) end
	function GetQuestMoneyToGet() return extra.questCost or 0 end
	function GetQuestItemInfo(_, i) return "Choice", 1, extra.choices[i].count or 1 end
	function GetQuestItemLink(_, i) return extra.choices[i].id end
	function QuestGetAutoAccept() return false end
	function QuestFlagsPVP() return extra.pvpQuest or false end
	function GetNumActiveQuests() return 0 end
	function GetNumAvailableQuests() return 0 end
	C_GossipInfo = {
		GetOptions = function() return extra.gossipOptions or {} end,
		GetNumAvailableQuests = function() return #(extra.gossipAvailable or {}) end,
		GetNumActiveQuests = function() return #(extra.gossipActive or {}) end,
		GetAvailableQuests = function() return extra.gossipAvailable or {} end,
		GetActiveQuests = function() return extra.gossipActive or {} end,
		SelectOptionByIndex = function(i) log.gossipPicked = i end,
		SelectAvailableQuest = function(id) log.questPicked = "available " .. id end,
		SelectActiveQuest = function(id) log.questPicked = "active " .. id end,
		ForceGossip = function() return false end,
	}
	C_SpellBook = { IsSpellKnown = function(id) return extra.known and extra.known[id] or false end }
	C_Spell = {
		GetSpellName = function(id) return "Spell " .. id end,
		GetSpellTexture = function(id) return id end,
		GetSpellCooldown = function(id)
			local cd = extra.spellCD and extra.spellCD[id]
			return { startTime = cd and cd[1] or 0, duration = cd and cd[2] or 0, isEnabled = true }
		end,
	}
	C_Item.GetItemCount = function(id) return (extra.items or { [6948] = 1 })[id] or 0 end
	C_Item.IsEquippedItem = function(id) return extra.equipped and extra.equipped[id] or false end
	C_Item.GetItemNameByID = function(id) return "Item " .. id end
	C_Item.GetItemIconByID = function(id) return id end
	-- Spellbook: one skill line holding extra.spellbook = { { name, spellID, helpful, passive } }.
	C_SpellBook.GetNumSpellBookSkillLines = function() return 1 end
	C_SpellBook.GetSpellBookSkillLineInfo = function() return { itemIndexOffset = 0, numSpellBookItems = #(extra.spellbook or {}) } end
	C_SpellBook.GetSpellBookItemInfo = function(i)
		local sp = extra.spellbook[i]
		return { name = sp.name, spellID = sp.spellID, isPassive = sp.passive or false, itemType = 1 }
	end
	C_Spell.IsSpellHelpful = function(id)
		for _, sp in ipairs(extra.spellbook or {}) do if sp.spellID == id then return sp.helpful or false end end
		return false
	end
	C_Spell.SpellHasRange = function(id) -- self-only spells (forms, Prowl) have no range
		for _, sp in ipairs(extra.spellbook or {}) do if sp.spellID == id then return not sp.selfOnly end end
		return false
	end
	-- Swing timer: the game's swing events (Blizzard_SwingTimer / C_SwingTimer).
	C_Spell.IsCurrentSpell = function(name) return extra.currentSpell == name end
	Enum.PlayerSwingType = { MainHand = 0, OffHand = 1, Ranged = 2 }
	C_SwingTimer = {
		EnableRangeCheck = function(t, on) extra.swingRangeChecks = extra.swingRangeChecks or {}; extra.swingRangeChecks[t] = on end,
		IsTargetWithinSwingRange = function(t) return extra.swingInRange and extra.swingInRange[t] end,
	}
	-- Main hand, off hand, ranged swing times (0 / nil: no such weapon).
	function UnitAttackSpeed() local s = extra.speeds or { 2.6 } return s[1], s[2], s[3] end
	Enum.SpellBookSpellBank = { Player = 0, Pet = 1 }
	Enum.SpellBookItemType = { None = 0, Spell = 1, FutureSpell = 2, PetAction = 3, Flyout = 4 }
	C_Minimap = {
		GetNumTrackingTypes = function() return #(extra.tracking or {}) end,
		GetTrackingInfo = function(i) return extra.tracking[i] end,
	}
	C_SkillInfo = {
		GetNumSkillLines = function() return #(extra.skills or {}) end,
		GetSkillLineInfo = function(i) return extra.skills[i] end,
		GetSkillLineInfoByID = function(id)
			for _, line in ipairs(extra.skills or {}) do if line.skillLineID == id then return line end end
		end,
	}
	C_UnitAuras.GetAuraDataBySpellName = function(unit, name)
		for _, a in ipairs(auraState[unit] or {}) do if a.name == name then return a end end
	end
	C_Item.GetItemInfo = function(id) return "Item", nil, 0, 1, 1, "", "", 1, "", 0, extra.sellPrice and extra.sellPrice[id] or 0 end
	C_Container.UseContainerItem = function(bag, slot) log.used = log.used or {}; table.insert(log.used, bag .. ":" .. slot) end
	LE_GAME_ERR_OUT_OF_MANA, LE_GAME_ERR_OUT_OF_RANGE = 51, 52
	function UIErrorsFrame:SetMessageTypeEnabled(kind, on) self.typeOn = self.typeOn or {}; self.typeOn[kind] = on end
	-- Profile strings: a tiny stand-in for CBOR/compress/base64 that round-trips Lua tables.
	local function Ser(v)
		if type(v) == "table" then
			local parts = {}
			for k, x in pairs(v) do parts[#parts + 1] = "[" .. Ser(k) .. "]=" .. Ser(x) end
			return "{" .. table.concat(parts, ",") .. "}"
		end
		return type(v) == "string" and ("%q"):format(v) or tostring(v)
	end
	C_EncodingUtil = {
		SerializeCBOR = Ser,
		DeserializeCBOR = function(s) return assert(loadstring("return " .. s))() end,
		CompressString = function(s) return "Z" .. s end,
		DecompressString = function(s) assert(s:sub(1, 1) == "Z", "bad data"); return s:sub(2) end,
		EncodeBase64 = function(s) return (s:gsub(".", function(c) return ("%02x"):format(c:byte()) end)) end,
		DecodeBase64 = function(s)
			assert(#s % 2 == 0 and not s:find("[^0-9a-f]"), "bad base64")
			return (s:gsub("..", function(h) return string.char(tonumber(h, 16)) end))
		end,
	}

	-- Settings API: record what gets registered; settings read/write their table like the real one.
	local nextId = 0
	local function NewCategory(name, parent)
		nextId = nextId + 1
		local layout = { initializers = {} }
		function layout:AddInitializer(init) table.insert(self.initializers, init) end
		local c = { name = name, id = nextId, parent = parent, layout = layout, controls = {} }
		function c:GetID() return self.id end
		table.insert(log.categories, c)
		return c, layout
	end
	local function NewSetting(var, get, set)
		local s = { var = var, GetValue = get, SetValue = function(self, v) set(v); if self.cb then self.cb(self, v) end end }
		function s:SetValueChangedCallback(fn) self.cb = fn end
		assert(not log.settings[var], "setting registered twice: " .. var)
		log.settings[var] = s
		return s
	end
	SettingsPanel = { shown = false }
	function SettingsPanel:IsShown() return self.shown end
	function SettingsPanel:Close() self.shown = false; log.settingsClosed = log.settingsClosed + 1 end
	function SettingsPanel:GetLayout(c) return c.layout end
	Settings = {
		VarType = { Boolean = "boolean", String = "string", Number = "number" },
		RegisterVerticalLayoutCategory = function(name) return NewCategory(name) end,
		RegisterVerticalLayoutSubcategory = function(parent, name) return NewCategory(name, parent) end,
		RegisterCanvasLayoutCategory = function(frame, name) local c = NewCategory(name); c.frame = frame; return c end,
		RegisterAddOnSetting = function(_, var, key, tbl, _, _, default)
			if tbl[key] == nil then tbl[key] = default end
			return NewSetting(var, function() return tbl[key] end, function(v) tbl[key] = v end)
		end,
		RegisterProxySetting = function(_, var, _, _, _, get, set) return NewSetting(var, get, set) end,
		RegisterAddOnCategory = function(c) log.registered = c.name end,
		CreateCheckbox = function(c, s) table.insert(c.controls, s.var) end,
		CreateDropdown = function(c, s, options) table.insert(c.controls, s.var); log.options = log.options or {}; log.options[s.var] = options end,
		CreateSlider = function(c, s) table.insert(c.controls, s.var) end,
		CreateSliderOptions = function() return { SetLabelFormatter = function() end } end,
		CreateControlTextContainer = function()
			local c = { data = {} }
			function c:Add(v, l) table.insert(self.data, { value = v, label = l }) end
			function c:GetData() return self.data end
			return c
		end,
		OpenToCategory = function(id) log.opened = id end,
	}
	function CreateSettingsButtonInitializer(name, buttonText, click) return { kind = "button", name = name, buttonText = buttonText, click = click } end
	function CreateSettingsListSectionHeaderInitializer(name) return { kind = "header", name = name } end
	MinimalSliderWithSteppersMixin = { Label = { Right = 2 } }
end

---------------------------------------------------------------------------
-- Loading like the game: each addon's files in TOC order, then ADDON_LOADED.
---------------------------------------------------------------------------
local ADDONS = { "StzxUI", "StzxUI_Social", "StzxUI_Info", "StzxUI_UnitFrames", "StzxUI_Quests", "StzxUI_Runs", "StzxUI_Fishing", "StzxUI_ActionBars", "StzxUI_Nameplates", "StzxUI_Blizzard", "StzxUI_Inventory", "StzxUI_Minimap", "StzxUI_Skins", "StzxUI_Helpers", "StzxUI_Welcome", "StzxUI_Bags" }
local function LoadAddon(folder)
	local toc = assert(io.open(folder .. "/" .. folder .. ".toc")):read("*a")
	local ns = {}
	for line in toc:gmatch("[^\r\n]+") do
		if line:match("%.lua$") then assert(loadfile(folder .. "/" .. line))(folder, ns) end
	end
	Fire("ADDON_LOADED", folder)
end
-- beforeAddons: runs once the fake client is up, before StzxUI loads
-- (e.g. to add what other addons would have made first).
local function StartGame(savedDB, beforeAddons)
	ResetLog()
	InstallClient()
	if beforeAddons then beforeAddons() end
	StzxUI, StzxUIDB = nil, savedDB
	for _, folder in ipairs(ADDONS) do LoadAddon(folder) end
	Fire("PLAYER_LOGIN")
end
local function Reload() StartGame(StzxUIDB) end

-- Helpers for the settings UI
local function Category(name) for _, c in ipairs(log.categories) do if c.name == name then return c end end end
local function Button(categoryName, label)
	for _, init in ipairs(Category(categoryName).layout.initializers) do
		if init.kind == "button" and init.name == label then return init end
	end
end
local function DialogText() return StzxUIDialog and StzxUIDialog.text.text or "" end
local function DialogShown() return StzxUIDialog and StzxUIDialog.shown end
local function DialogAccept(input)
	if input then
		if StzxUIDialog.options.input == "line" then StzxUIDialog.line:SetText(input) else StzxUIDialog.box:SetText(input) end
	end
	StzxUIDialog.acceptButton:Click()
end

units.player = { name = "Strikezx", surname = "Kincrag", isPlayer = true, isSelf = true }
unitState.player = { class = "SHAMAN", hp = 530, hpMax = 700, power = 18200, powerMax = 22000, level = 18 }
local CHAR = "Strikezx Kincrag - Testrealm"

---------------------------------------------------------------------------
-- 1. Upgrade from the first release's saved settings
---------------------------------------------------------------------------
StartGame({ core = { chatMessages = false }, modules = { Social = { thankMode = "WHISPER", thankCooldown = 7 } } })
check(StzxUIDB.version == 4, "saved settings upgraded to version 4")
do
	local saved = StzxUIDB
	StzxUIDB = { version = 2, core = {}, profiles = { Default = { modules = { UnitFrames = {
		player = { auraSize = 22 }, target = { auraSize = 30 }, pet = { auraSize = 18 } } } } } }
	StzxUI:LoadProfiles()
	local uf = StzxUIDB.profiles.Default.modules.UnitFrames
	check(uf.player.auraSize == 24 and uf.pet.auraSize == 20 and uf.target.auraSize == 30,
		"version 3: icons bumped from the old default, your own size kept")
	StzxUIDB = saved
end
check(StzxUIDB.modules == nil, "old module settings moved out")
check(StzxUIDB.profiles.Default.modules.Social.thankMode == "WHISPER", "your Social choices kept in the Default profile")
check(StzxUIDB.profiles.Default.modules.Social.thankCooldown == 7, "your cooldown kept")
check(StzxUIDB.core.chatMessages == false and StzxUIDB.core.snapToGrid == true and StzxUIDB.core.gridSize == 16, "core options kept, new ones added")
check(StzxUIDB.profileKeys[CHAR] == "Default", "character uses Default, keyed with surname and realm")
check(StzxUI:GetModule("Social").db.thankMode == "WHISPER", "Social reads the profile")

---------------------------------------------------------------------------
-- 2. Fresh install: modules, settings pages, sections
---------------------------------------------------------------------------
StartGame(nil)
local Social, Info = StzxUI:GetModule("Social"), StzxUI:GetModule("Info")
check(StzxUI.version == "dev", "version placeholder shows as dev")
check(Social.enabled and Info.enabled, "Social and Info started")
check(log.registered == "StzxUI", "settings registered at login")
check(Category("Social") and Category("Info Bar") and Category("Profiles"), "Social, Info Bar and Profiles pages exist")
do -- The Social page is split into three headed parts.
	local headers = {}
	for _, page in ipairs(StzxUI.optionPages) do
		if page.title == "Social" then
			for _, item in ipairs(page.items) do
				if item.kind == "header" then headers[#headers + 1] = item.label end
			end
		end
	end
	check(table.concat(headers, ",") == "Duels,Etiquette,Mail", "Social page: Duels, Etiquette and Mail headings, in that order")
end
check(log.settings.STZXUI_SECTION_SOCIAL and log.settings.STZXUI_SECTION_INFO, "a section switch per module")
check(Button("Moving Frames", "Move StzxUI frames") and not Button("General", "Move StzxUI frames"),
	"move mode button on the Moving Frames page (not General any more)")
check(log.settings.STZXUI_CORE_SNAPTOGRID and log.settings.STZXUI_CORE_GRIDSIZE, "snap and grid size options")

---------------------------------------------------------------------------
-- 3. Social still works
---------------------------------------------------------------------------
Fire("DUEL_REQUESTED", "Grumpy Orcface")
check(log.cancelled == 1 and log.hidden[1] == "DUEL_REQUESTED", "duel declined and popup hidden")
check(lastPrint():find("Grumpy Orcface", 1, true), "declined duel announced")
Social.db.declineDeathDuels = false
Fire("DUEL_TO_THE_DEATH_REQUESTED", "Someone Else")
check(log.cancelled == 1, "death duel left alone when that option is off")
Fire("DUEL_REQUESTED", SECRET)
check(log.cancelled == 2 and lastPrint():find("someone", 1, true), "secret name still declines")

units.nameplate1 = { name = "Petra", surname = "Stonewell", isPlayer = true }
units.party1 = { name = "Buddy", surname = "Pal", isPlayer = true, inParty = true }
local function Buffed(source, helpful)
	Fire("UNIT_AURA", "player", { addedAuras = { { isHelpful = helpful ~= false, sourceUnit = source } } })
end
Buffed("nameplate1")
check(log.emotes[1] == "THANK>Petra Stonewell", "emote thanks with the full two-part name")
now = now + 30; Buffed("nameplate1")
check(#log.emotes == 1, "same player not thanked inside the cooldown")
now = now + 600; Buffed("party1"); Buffed("player")
check(#log.emotes == 1, "party and self not thanked")
inCombat = true; Buffed("nameplate1"); inCombat = false
check(#log.emotes == 1, "no thanks in combat")
Social.db.thankMode = "WHISPER"; Buffed("nameplate1")
check(log.whispers[1] == "WHISPER>Petra Stonewell>Thanks for the buff, Petra!", "whisper to full name")

---------------------------------------------------------------------------
-- 4a. Info bar (on by default)
---------------------------------------------------------------------------
local stats, coords = StzxUIInfoStats, StzxUIInfoCoords
local infoBar = StzxUIInfoBar
check(infoBar:IsShown() and infoBar.w == SCREEN_W and infoBar.h == 13 + 12, "info bar across the top of the screen")
check(infoBar:GetTop() == SCREEN_H and StzxUI.movers.InfoBar, "...at the very top, and movable")
check(infoBar.bottom.colour[1] == StzxUI.ACCENT.r and not infoBar.ends[1].shown, "accent line along its bottom")
check(stats.points[1].rel == infoBar and stats.points[1].point == "RIGHT", "stats sit at the bar's right")
check(coords.points[1].rel == infoBar and coords.points[1].relPoint == "CENTER", "coordinates in its centre")
check(stats.text.font.size == 13, "bigger text than before (13)")
check(not StzxUI.movers.InfoStats.isShown() and StzxUI.movers.InfoBar.isShown(),
	"in the bar, readouts have no box of their own in move mode; the bar does")
log.settings.STZXUI_INFO_TEXTSIZE:SetValue(18)
check(stats.text.font.size == 18 and infoBar.h == 30 and stats.w == 12.5 * 18, "text size: readouts and bar grow")
log.settings.STZXUI_INFO_BARLENGTH:SetValue(50)
check(infoBar.w == SCREEN_W / 2 and infoBar.ends[1].shown and StzxUI.movers.InfoBar.w == SCREEN_W / 2,
	"shorter bar: ends get an accent line, its box follows")
log.settings.STZXUI_INFO_STATS:SetValue("LEFT")
check(stats.points[1].point == "LEFT" and stats.points[1].rel == infoBar, "a readout can move to the bar's left")
log.settings.STZXUI_INFO_COORDS:SetValue("LEFT")
check(coords.points[1].x < stats.points[1].x and stats.points[1].x - coords.points[1].x >= coords.w, "two on one side sit side by side, not on top of each other")
log.settings.STZXUI_INFO_COORDS:SetValue("OFF")
log.settings.STZXUI_INFO_COORDS:SetValue("LEFT")
check(coords.points[1].point == "LEFT", "...and stay put through hide and show")
-- Off: each readout on its own again, sized by the text size.
log.settings.STZXUI_INFO_TOPBAR:SetValue(false)
check(not infoBar:IsShown() and stats.points[1].rel == StzxUI.movers.InfoStats and stats.w == 170 * 1.8,
	"bar off: readouts back in their own boxes, sized to the text")
check(StzxUI.movers.InfoStats.isShown() and StzxUI.movers.InfoStats.w == 170 * 1.8, "...and movable on their own again")
-- The rest of the tests use the readouts on their own at the old size.
log.settings.STZXUI_INFO_TEXTSIZE:SetValue(10)
log.settings.STZXUI_INFO_STATS:SetValue("RIGHT")
log.settings.STZXUI_INFO_COORDS:SetValue("CENTER")
log.settings.STZXUI_INFO_BARLENGTH:SetValue(100)
check(stats.w == 170 and stats.h == 20, "text size 10: the old size")

---------------------------------------------------------------------------
-- 4. Info readouts
---------------------------------------------------------------------------
check(stats.text.text:find("60 fps", 1, true) and stats.text.text:find("61 ms", 1, true), "stats show fps and the higher latency")
mapPos = { 0.4523, 0.6781 }; for _, t in ipairs(tickers) do t.fn(t) end
check(coords.text.text == "45.2, 67.8", "coordinates shown to one decimal")
mapPos = nil; for _, t in ipairs(tickers) do t.fn(t) end
check(coords.text.text == "--, --", "coordinates blank where the game hides them")
log.settings.STZXUI_INFO_COORDS:SetValue("OFF")
check(not coords.shown and tickers[#tickers].fn ~= nil, "coordinates hide when switched off")
log.settings.STZXUI_INFO_COORDS:SetValue("CENTER")
check(coords.shown, "and come back when switched on")

---------------------------------------------------------------------------
-- 5. Move mode
---------------------------------------------------------------------------
local statsHolder = StzxUI.movers.InfoStats
check(statsHolder and StzxUI.movers.InfoCoords, "both readouts are movable")
check(stats.points[1].rel == statsHolder, "readout follows its holder")
check(statsHolder:GetTop() == SCREEN_H - 8, "default spot used before any move")

inCombat = true; SlashCmdList.STZXUI("move"); inCombat = false
check(not StzxUI.moveMode and lastPrint():find("combat", 1, true), "move mode refused in combat")

SettingsPanel.shown = true
Button("Moving Frames", "Move StzxUI frames").click()
check(StzxUI.moveMode and log.settingsClosed == 1, "Unlock button opens move mode and closes the options")
check(statsHolder.overlay.shown and StzxUIMoveToolbar.shown, "boxes and toolbar shown")
check(StzxUIMoveToolbar.snap:GetChecked() == true, "toolbar shows snapping on")

local function DragTo(holder, left, top)
	Script(holder.overlay, "OnDragStart")
	holder:ClearAllPoints()
	holder:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
	Script(holder.overlay, "OnDragStop")
end
StzxUIDB.core.snapToFrames = false -- grid only for these checks
DragTo(statsHolder, 805, 455) -- 5,5 from centre
local pos = StzxUI.profile.positions.InfoStats
check(pos.x == 0 and pos.y == 0, "drop snaps to the 16-unit grid")
check(statsHolder:GetLeft() == 800 and statsHolder:GetTop() == 450, "holder re-placed on the grid")
shiftDown = true; DragTo(statsHolder, 805, 455); shiftDown = false
check(pos ~= StzxUI.profile.positions.InfoStats and StzxUI.profile.positions.InfoStats.x == 5, "Shift-drag places freely")
Script(statsHolder.overlay, "OnEnter")
check(statsHolder.overlay.keyboard and statsHolder.overlay.propagate == true, "hover takes arrow keys, other keys still reach the game")
Script(statsHolder.overlay, "OnKeyDown", "UP")
check(StzxUI.profile.positions.InfoStats.y == 6 and statsHolder.overlay.propagate == false, "arrow nudges 1 unit")
shiftDown = true; Script(statsHolder.overlay, "OnKeyDown", "RIGHT"); shiftDown = false
check(StzxUI.profile.positions.InfoStats.x == 21, "Shift-arrow nudges one grid step")
Script(statsHolder.overlay, "OnKeyDown", "W")
check(statsHolder.overlay.propagate == true, "other keys pass through")
Script(statsHolder.overlay, "OnLeave")
check(not statsHolder.overlay.keyboard, "keys released when the mouse leaves")

-- The hover tip: side picked by the "Tips" button, hidden while dragging.
do
	local tipOwner
	local oldSetOwner = GameTooltip.SetOwner
	GameTooltip.SetOwner = function(self, owner) tipOwner = owner end
	local box = statsHolder.overlay
	check(StzxUIMoveToolbar.tipButton.text:find("Above", 1, true), "Tips button starts on Above")
	GameTooltip:Hide(); Script(box, "OnEnter")
	check(GameTooltip.shown and tipOwner == box and GameTooltip:GetPoint() == "BOTTOM", "tip shows above the box")
	Script(box, "OnDragStart")
	check(not GameTooltip.shown, "tip hides as the drag starts")
	Script(box, "OnEnter")
	check(not GameTooltip.shown, "...and stays hidden while dragging")
	Script(box, "OnDragStop"); Script(box, "OnLeave")
	StzxUIMoveToolbar.tipButton:Click()
	check(StzxUIDB.core.moveTips == "BOTTOM" and StzxUIMoveToolbar.tipButton.text:find("Below", 1, true),
		"Tips button steps to Below")
	Script(box, "OnEnter")
	check(GameTooltip.shown and GameTooltip:GetPoint() == "TOP", "tip shows below the box")
	Script(box, "OnLeave")
	StzxUIMoveToolbar.tipButton:Click(); StzxUIMoveToolbar.tipButton:Click()
	Script(box, "OnEnter")
	check(GameTooltip:GetPoint() == "LEFT", "Right puts the tip to the right of the box")
	Script(box, "OnLeave")
	StzxUIMoveToolbar.tipButton:Click()
	check(StzxUIDB.core.moveTips == "OFF", "...then Off")
	GameTooltip:Hide(); Script(box, "OnEnter")
	check(not GameTooltip.shown and box.keyboard, "Off: no tip, arrow keys still work")
	Script(box, "OnLeave")
	StzxUIMoveToolbar.tipButton:Click()
	check(StzxUIDB.core.moveTips == "TOP", "...and round to Above")
	GameTooltip.SetOwner = oldSetOwner
end
Script(statsHolder.overlay, "OnClick", "RightButton")
check(StzxUI.profile.positions.InfoStats == nil and statsHolder:GetTop() == SCREEN_H - 8, "right-click resets one frame")

StzxUIMoveToolbar.gridButton:Click()
check(StzxUIDB.core.gridSize == 32, "grid button steps to 32")
DragTo(statsHolder, 800 + 40, 450 + 40)
check(StzxUI.profile.positions.InfoStats.x == 32, "snapping uses the new grid size")
StzxUIMoveToolbar.snap:SetChecked(false); Script(StzxUIMoveToolbar.snap, "OnClick")
DragTo(statsHolder, 803, 452)
check(StzxUI.profile.positions.InfoStats.x == 3, "snapping can be switched off")
StzxUIDB.core.snapToGrid = true

-- Snap to other frames: the target frame's left edge is at 985.
StzxUIDB.core.snapToFrames = true
DragTo(statsHolder, 808, 380) -- right edge lands at 978, 7 short of 985 (a height clear of other frames' edges)
check(statsHolder:GetLeft() + statsHolder:GetWidth() == 985, "right edge lines up with a nearby frame's edge")
check(StzxUI.profile.positions.InfoStats.y % 16 == 0, "the other direction still snaps to the grid")
local playerHolder = StzxUI.movers.PlayerFrame
DragTo(StzxUI.movers.PlayerCastBar, playerHolder:GetLeft() + 4, playerHolder:GetTop() - playerHolder:GetHeight() - 3)
check(StzxUI.movers.PlayerCastBar:GetLeft() == playerHolder:GetLeft()
	and StzxUI.movers.PlayerCastBar:GetTop() == playerHolder:GetTop() - playerHolder:GetHeight(),
	"cast bar dropped under the player frame lines up with it")
shiftDown = true; DragTo(statsHolder, 808, 600); shiftDown = false
check(statsHolder:GetLeft() == 808, "Shift ignores frame snapping too")

-- Mouse wheel resizes
local frameHolder = StzxUI.movers.PlayerFrame
local topBefore, leftBefore = frameHolder:GetTop(), frameHolder:GetLeft()
Script(frameHolder.overlay, "OnMouseWheel", 1)
Script(frameHolder.overlay, "OnMouseWheel", 1)
check(StzxUI.profile.scales.PlayerFrame == 1.1 and StzxUIPlayerFrame.scale == 1.1, "mouse wheel up makes the frame 10% bigger")
check(math.abs(frameHolder:GetWidth() - 230 * 1.1) < 0.01, "its box grows with it")
check(frameHolder:GetTop() == topBefore and frameHolder:GetLeft() == leftBefore, "top-left corner stays put")
check(frameHolder.overlay.label.text:find("110%", 1, true), "box shows the new size")
for _ = 1, 30 do Script(frameHolder.overlay, "OnMouseWheel", -1) end
check(StzxUI.profile.scales.PlayerFrame == 0.5, "can't shrink below half size")
Script(frameHolder.overlay, "OnClick", "RightButton")
check(StzxUI.profile.scales.PlayerFrame == nil and StzxUIPlayerFrame.scale == 1, "right-click also resets the size")

-- "Show" filter on the toolbar
local filters = {}
for _, f in ipairs(StzxUIMoveToolbar.filters) do if f.shown then filters[f.category] = f end end
check(filters.Info and filters["Unit frames"], "a Show switch for Info and for Unit frames")
filters.Info:SetChecked(false); Script(filters.Info, "OnClick")
check(not statsHolder.overlay.shown and frameHolder.overlay.shown, "unticking Info hides only Info's boxes")
check(StzxUIDB.core.hiddenCategories.Info == true, "the choice is remembered")
filters.Info:SetChecked(true); Script(filters.Info, "OnClick")
check(statsHolder.overlay.shown and StzxUIDB.core.hiddenCategories.Info == nil, "ticking brings them back")
StzxUI:ResetMover("InfoStats"); StzxUI:ResetMover("PlayerCastBar")

DragTo(StzxUI.movers.InfoCoords, 700, 300)
-- "Reset all" asks first
local resetAll
for _, f in ipairs(frames) do if f.text == "Reset all" and f.scripts.OnClick then resetAll = f end end
resetAll:Click()
check(DialogShown() and DialogText():find("every StzxUI frame", 1, true), "Reset all asks first")
DialogAccept()
check(next(StzxUI.profile.positions) == nil and not DialogShown(), "Reset all clears every position")

log.settings.STZXUI_INFO_STATS:SetValue("OFF")
StzxUI:ExitMoveMode(); StzxUI:EnterMoveMode()
check(not statsHolder.overlay.shown and StzxUI.movers.InfoCoords.overlay.shown, "hidden readouts have no box")
log.settings.STZXUI_INFO_STATS:SetValue("RIGHT")

Fire("PLAYER_REGEN_DISABLED")
check(not StzxUI.moveMode and not StzxUIMoveToolbar.shown and not StzxUI.movers.InfoCoords.overlay.shown, "combat closes move mode")
SlashCmdList.STZXUI("move")
check(StzxUI.moveMode, "/stzx move opens it")
StzxUIMoveToolbar:Hide() -- what Escape does
check(not StzxUI.moveMode, "Escape closes it")

-- Moving in combat waits until combat ends
DragTo(statsHolder, 900, 500) -- (out of move mode the script still works in the fake)
local leftBefore = statsHolder:GetLeft()
inCombat = true
StzxUI:ResetMover("InfoStats")
check(statsHolder:GetLeft() == leftBefore and leftBefore ~= nil, "no re-placing in combat")
inCombat = false; Fire("PLAYER_REGEN_ENABLED")
check(statsHolder:GetTop() == SCREEN_H - 8, "re-placed when combat ends")

-- Positions survive a reload
DragTo(statsHolder, 800 + 64, 450 - 32)
Reload()
statsHolder = StzxUI.movers.InfoStats
check(statsHolder:GetLeft() == 864 and statsHolder:GetTop() == 418, "positions kept after /reload")

---------------------------------------------------------------------------
-- 6. Profiles
---------------------------------------------------------------------------
check(select(2, StzxUI:CheckProfileName("   ")) == "Type a name first.", "empty name refused")
check(select(2, StzxUI:CheckProfileName("Default")):find("already", 1, true), "duplicate name refused")
check(select(2, StzxUI:CheckProfileName(("x"):rep(40))):find("under", 1, true), "long name refused")

Button("Profiles", "New profile from this one").click()
DialogAccept("   ")
check(DialogShown() and StzxUIDialog.problem.text == "Type a name first.", "dialog stays open and explains a bad name")
DialogAccept("Healing")
check(StzxUIDB.profiles.Healing and StzxUIDB.profileKeys[CHAR] == "Healing", "new profile created and chosen")
check(DialogShown() and DialogText():find("Reload", 1, true), "reload prompt stays open after creating (bug fix)")
check(StzxUIDB.profiles.Healing.positions.InfoStats.x == 64, "new profile is a copy")
check(StzxUIDB.profiles.Healing.positions ~= StzxUIDB.profiles.Default.positions, "and a separate copy")
DialogAccept()
check(log.reloads == 1, "Reload now reloads")
Reload()
check(StzxUI.profileName == "Healing" and StzxUI.movers.InfoStats:GetLeft() == 864, "after reload the new profile is live")
DragTo(StzxUI.movers.InfoStats, 800, 450)
check(StzxUIDB.profiles.Default.positions.InfoStats.x == 64, "moving in one profile leaves the other alone")

log.settings.STZXUI_PROFILE_ACTIVE:SetValue("Default")
check(StzxUIDB.profileKeys[CHAR] == "Default" and DialogShown(), "switching back via the dropdown asks to reload")
check(#log.options.STZXUI_PROFILE_ACTIVE() == 2 and log.options.STZXUI_PROFILE_ACTIVE()[1].value == "Default", "dropdown lists Default first")
StzxUIDialog.cancelButton:Click()

-- Export, then import as a new profile
local exported = StzxUI:ExportProfile()
check(type(exported) == "string" and exported:sub(1, 7) == "!STZX1!", "export makes a StzxUI string")
Button("Profiles", "Import a profile").click()
DialogAccept("hello")
check(DialogShown() and StzxUIDialog.problem.text:find("isn't a StzxUI", 1, true), "foreign text refused")
DialogAccept("!STZX1!zz")
check(StzxUIDialog.problem.text:find("damaged", 1, true), "damaged string refused")
DialogAccept("  " .. exported .. "\n")
check(DialogShown() and StzxUIDialog.title.text == "Name the imported profile" and StzxUIDialog.line.text == "Healing 2", -- exported while Healing was live
	"step two: name it, suggesting the name it was shared under (made free)")
DialogAccept("Healing")
check(StzxUIDialog.problem.text:find("already a profile", 1, true), "a name already in use is refused")
DialogAccept("  Raid night  ")
check(StzxUIDB.profiles["Raid night"] and StzxUIDB.profiles["Raid night"].positions.InfoStats.x == 0,
	"import creates the profile under your name, with the shared positions")
check(StzxUIDB.profileKeys[CHAR] == "Raid night", "and switches to it")
StzxUIDialog.cancelButton:Click()
check(StzxUI:ImportProfile(exported) == "Healing 2", "without a name: a free one based on the shared name")
check(StzxUI:ImportProfile(exported, "  ") == nil, "an empty name is refused")
do -- a string from before names were included
	local old = "!STZX1!" .. C_EncodingUtil.EncodeBase64(C_EncodingUtil.CompressString(C_EncodingUtil.SerializeCBOR(
		{ addon = "StzxUI", v = 1, profile = { positions = {} } })))
	check(StzxUI:ImportProfile(old) == "Imported", "older strings still suggest 'Imported'")
	-- Starter layouts: the shipped strings are real game exports (CBOR + deflate), which this fake can't
	-- read, so the check swaps in a fake export of a profile with click-cast spells set.
	local layout = StzxUI.STARTER_LAYOUTS[1]
	check(layout and layout.profile:sub(1, 7) == "!STZX1!" and layout.editMode:sub(1, 4) == "5 0 ",
		"starter layout: Strikezx's StzxUI profile and Edit Mode layout are shipped")
	local saved = layout.profile
	StzxUI.profile.modules.GroupFrames = StzxUI.profile.modules.GroupFrames or {}
	StzxUI.profile.modules.GroupFrames.clickCast = { shift1 = "Healing Wave" }
	layout.profile = StzxUI:ExportProfile()
	StzxUI.profile.modules.GroupFrames.clickCast = nil
	local made = StzxUI:UseStarterLayout(layout)
	check(made == "Strikezx's StzxUI layout" and StzxUI:GetChosenProfile() == made and DialogShown(),
		"...'Use' adds it as a new profile and switches to it (asks to reload)")
	StzxUIDialog.cancelButton:Click()
	check(StzxUIDB.profiles[made].modules.GroupFrames.clickCast == nil, "...without anyone's click-cast spells")
	check(StzxUI:UseStarterLayout(layout) == "Strikezx's StzxUI layout 2", "...again: a second copy, nothing overwritten")
	StzxUIDialog.cancelButton:Click()
	layout.profile = saved
end

-- Delete
StzxUIDB.profileKeys["Alt Character - Testrealm"] = "Healing"
check(StzxUI:DeleteProfile("Default") == false, "Default can't be deleted")
Button("Profiles", "Delete this profile").click() -- current live profile is Healing
DialogAccept()
check(StzxUIDB.profiles.Healing == nil and StzxUIDB.profileKeys["Alt Character - Testrealm"] == "Default", "deleted; characters using it fall back to Default")
check(DialogShown() and DialogText():find("Reload", 1, true), "deleting the live profile asks to reload")
StzxUIDialog.cancelButton:Click()

-- Reset
StzxUIDB.profileKeys[CHAR] = "Default"
Reload()
StzxUI:GetModule("Social").db.thankMode = "WHISPER"
Button("Profiles", "Reset this profile").click()
DialogAccept()
check(next(StzxUIDB.profiles.Default.modules) == nil and next(StzxUIDB.profiles.Default.positions) == nil, "reset empties the profile")
Reload()
check(StzxUI:GetModule("Social").db.thankMode == "EMOTE", "defaults back after reload")

---------------------------------------------------------------------------
-- 7. Sections on/off
---------------------------------------------------------------------------
log.settings.STZXUI_SECTION_INFO:SetValue(false)
check(StzxUIDB.profiles.Default.enabled.Info == false and DialogShown(), "switching Info off is saved and asks to reload")
log.settings.STZXUI_SECTION_UNITFRAMES:SetValue(false)
log.settings.STZXUI_SECTION_GROUPFRAMES:SetValue(false)
log.settings.STZXUI_SECTION_RUNS:SetValue(false)
log.settings.STZXUI_SECTION_FISHING:SetValue(false)
log.settings.STZXUI_SECTION_BLIZZARDFRAMES:SetValue(false)
log.settings.STZXUI_SECTION_COMBAT:SetValue(false)
log.settings.STZXUI_SECTION_REMINDERS:SetValue(false)
log.settings.STZXUI_SECTION_WORLDPVP:SetValue(false)
log.settings.STZXUI_SECTION_THREATMETER:SetValue(false)
log.settings.STZXUI_SECTION_FLIGHTTIMER:SetValue(false)
log.settings.STZXUI_SECTION_SWINGTIMER:SetValue(false)
Reload()
check(not StzxUI:GetModule("Info").active and StzxUI.movers.InfoStats == nil and not Category("Info Bar"), "Info stays off: no frames, no page")
check(log.settings.STZXUI_SECTION_INFO:GetValue() == false, "its switch shows off")
do -- Blizzard Frames is off too: move mode's options still show, once, on Moving Frames.
	local count = 0
	for _, init in ipairs(Category("Moving Frames").layout.initializers) do
		if init.kind == "button" and init.name == "Move StzxUI frames" then count = count + 1 end
	end
	check(count == 1, "Blizzard Frames section off: move mode's options are still on the Moving Frames page, once")
end
SlashCmdList.STZXUI("move")
check(not StzxUI.moveMode and lastPrint():find("nothing to move", 1, true), "move mode explains when there's nothing to move")
log.settings.STZXUI_SECTION_INFO:SetValue(true)
log.settings.STZXUI_SECTION_UNITFRAMES:SetValue(true)
log.settings.STZXUI_SECTION_GROUPFRAMES:SetValue(true)
log.settings.STZXUI_SECTION_RUNS:SetValue(true)
log.settings.STZXUI_SECTION_FISHING:SetValue(true)
log.settings.STZXUI_SECTION_BLIZZARDFRAMES:SetValue(true)
log.settings.STZXUI_SECTION_THREATMETER:SetValue(true)
log.settings.STZXUI_SECTION_FLIGHTTIMER:SetValue(true)
log.settings.STZXUI_SECTION_SWINGTIMER:SetValue(true)
check(StzxUIDB.profiles.Default.enabled.Info == nil, "switching on clears the flag")
Reload()
check(StzxUI:GetModule("Info").enabled and StzxUI.movers.InfoStats, "Info back after reload")

---------------------------------------------------------------------------
-- 9. Unit frames
---------------------------------------------------------------------------
StartGame(nil)
local UF = StzxUI:GetModule("UnitFrames")
local P, T = StzxUIPlayerFrame, StzxUITargetFrame
check(UF.enabled and P and T, "player and target frames built")
check(P.attributes.unit == "player" and P.attributes["*type1"] == "target" and P.attributes["*type2"] == "togglemenu",
	"player frame: left-click targets, right-click opens the menu")
check(T.unitWatch and not P.unitWatch, "target frame shows only while you have a target")
check(Category("Unit Frames") and log.settings.STZXUI_UNITFRAMESPLAYER_HEALTHTEXT, "Unit Frames settings page")
for _, key in ipairs({ "PlayerFrame", "PlayerCastBar", "TargetFrame", "TargetCastBar" }) do
	check(StzxUI.movers[key] and StzxUI.movers[key].category == "Unit frames", key .. " is movable under Unit frames")
end

-- Player frame contents
check(P.nameText.text == "Strikezx Kincrag", "name with surname")
check(P.healthText.text == "530 | 76%", "health shows number and percent")
check(P.health.max == 700 and P.health.value == 530, "health bar filled from health")
check(P.powerText.text == "18.2K / 22.0K", "power shows current / maximum")
check(P.portrait.badge.text.text == "18", "level badge")
check(P.portrait.icon.shown and not P.portrait.face.shown and P.portrait.icon.texCoord[1] == 0.25, "class icon portrait")
check(P.health.colour[1] == 0 and P.health.colour[3] == 0.87, "health in class colour")
check(not P.health.reverse and T.health.reverse, "target mirrors the player frame")

log.settings.STZXUI_UNITFRAMESPLAYER_HEALTHTEXT:SetValue("NUMBER")
check(P.healthText.text == "530", "health text: number")
log.settings.STZXUI_UNITFRAMESPLAYER_HEALTHTEXT:SetValue("PERCENT")
check(P.healthText.text == "76%", "health text: percent")
log.settings.STZXUI_UNITFRAMESPLAYER_HEALTHTEXT:SetValue("NONE")
check(P.healthText.text == "", "health text: none")
log.settings.STZXUI_UNITFRAMESPLAYER_HEALTHTEXT:SetValue("BOTH")
log.settings.STZXUI_UNITFRAMESPLAYER_PORTRAIT:SetValue("PORTRAIT")
check(P.portrait.face.shown and P.portrait.face.portraitOf == "player" and P.portrait.face.mask, "character portrait, round")
log.settings.STZXUI_UNITFRAMESPLAYER_PORTRAIT:SetValue("NONE")
check(not P.portrait.shown, "portrait can be switched off")
log.settings.STZXUI_UNITFRAMESPLAYER_PORTRAIT:SetValue("ICON")
log.settings.STZXUI_UNITFRAMESPLAYER_POWERTEXT:SetValue(false)
check(P.powerText.text == "", "power numbers can be switched off")
log.settings.STZXUI_UNITFRAMES_HEALTHCOLOUR:SetValue("GREEN")
check(P.health.colour[2] == 0.76, "health colour: green")
log.settings.STZXUI_UNITFRAMES_HEALTHCOLOUR:SetValue("CLASS")

-- Live updates and secret values (combat)
unitState.player.hp = 350; Fire("UNIT_HEALTH", "player")
check(P.healthText.text == "350 | 50%", "health text updates on UNIT_HEALTH")
unitState.player.hp = SECRET; Fire("UNIT_HEALTH", "player")
check(P.health.value == SECRET and P.healthText.text == SECRET_TEXT, "secret health goes straight to the bar and text, no errors")
unitState.player.hp = 530
unitState.player.dead = true; Fire("UNIT_HEALTH", "player")
check(P.healthText.text == "Dead" and P.health.colour[1] == 0.4, "dead shows Dead, grey")
unitState.player.dead = false; Fire("UNIT_HEALTH", "player")

-- Target: an elite hostile NPC
units.target = { name = "Murloc Raider", isPlayer = false }
unitState.target = { hp = 120, hpMax = 480, reaction = 2, level = 17, classification = "elite", power = 0, powerMax = 0 }
Fire("PLAYER_TARGET_CHANGED")
check(T.nameText.text == "Murloc Raider", "target name without surname")
check(T.healthText.text == "120 | 25%" and T.health.colour[1] == 0.85, "hostile target in red")
check(T.portrait.badge.text.text == "17+", "elite level badge")
check(T.portrait.face.shown and T.portrait.face.portraitOf == "target", "NPCs show their face even in icon mode")
check(T.powerText.text == "", "no power numbers when the unit has no power")
unitState.target.tapped = true; Fire("UNIT_FLAGS", "target")
check(T.health.colour[1] == 0.55, "tapped target turns grey")
unitState.target.level = -1; Fire("UNIT_LEVEL", "target")
check(T.portrait.badge.text.text == "??+", "skull-level target shows ??")
units.target = { name = "Wrenzx", surname = SECRET, isPlayer = true }
unitState.target = { class = "DRUID", hp = 100, hpMax = 100, level = 18 }
Fire("PLAYER_TARGET_CHANGED")
check(T.nameText.text == SECRET_TEXT, "a secret surname is shown, not tested")
check(T.portrait.icon.shown and T.health.colour[1] == 1, "player target: class icon and class colour")

-- Cast bars
local PC, TC = StzxUIPlayerFrameCastBar, StzxUITargetFrameCastBar
local function Updates(seconds) local steps = math.floor(seconds / 0.1 + 0.5) for _ = 1, steps do now = now + 0.1 if PC.shown then PC.scripts.OnUpdate(PC, 0.1) end if TC.shown then TC.scripts.OnUpdate(TC, 0.1) end end end
casting.player = { name = "Healing Wave", texture = 136052, startMS = now * 1000, endMS = (now + 2) * 1000, castID = "cast-1" }
Fire("UNIT_SPELLCAST_START", "player", "cast-1")
check(PC.shown and PC.text.text == "Healing Wave" and PC.icon.texture == 136052, "player cast bar shows the spell")
Updates(0.5)
check(math.abs(PC.bar.value - 0.5) < 0.01 and PC.time.text == "1.5", "fills and counts down")
Fire("UNIT_SPELLCAST_STOP", "player", "old-cast")
check(PC.active, "the stop of an older cast is ignored")
casting.player = nil
Fire("UNIT_SPELLCAST_STOP", "player", "cast-1")
check(not PC.active and PC.shown, "cast done: starts fading")
Updates(0.5)
check(not PC.shown, "and is gone after the fade")
Fire("UNIT_SPELLCAST_FAILED", "player", "cast-2")
check(not PC.shown, "a failed attempt with no cast running shows nothing")

casting.player = { name = "Tranquility", startMS = now * 1000, endMS = (now + 4) * 1000, channel = true }
Fire("UNIT_SPELLCAST_CHANNEL_START", "player")
Updates(1)
check(math.abs(PC.bar.value - 3) < 0.01, "channels drain")
Fire("UNIT_SPELLCAST_INTERRUPTED", "player")
check(PC.text.text == "Interrupted" and PC.bar.colour[1] == 0.85, "interrupted: red with the reason")
Updates(1.2)
check(not PC.shown, "then fades")

casting.target = { name = "Shadow Bolt", startMS = SECRET, endMS = SECRET, castID = SECRET, notInterruptible = SECRET }
Fire("UNIT_SPELLCAST_START", "target", SECRET)
check(TC.shown and TC.bar.min == SECRET and TC.time.text == "", "secret cast times: bar still fills, no countdown")
Updates(0.3)
check(type(TC.bar.value) == "number", "bar is fed the clock")
Fire("UNIT_SPELLCAST_STOP", "target", SECRET)
check(not TC.active, "secret cast ends on its stop event")
casting.target = nil

log.settings.STZXUI_UNITFRAMESPLAYER_CASTBAR:SetValue(false)
casting.player = { name = "Healing Wave", startMS = now * 1000, endMS = (now + 2) * 1000, castID = "c3" }
Fire("UNIT_SPELLCAST_START", "player", "c3")
check(not PC.shown, "cast bar switched off stays hidden")
StzxUI:EnterMoveMode()
check(not StzxUI.movers.PlayerCastBar.overlay.shown and StzxUI.movers.PlayerFrame.overlay.shown, "and has no box in move mode")
StzxUI:ExitMoveMode()
log.settings.STZXUI_UNITFRAMESPLAYER_CASTBAR:SetValue(true)
casting.player = nil

-- Blizzard's frames
check(blizzard.PlayerFrame.parent ~= UIParent and not blizzard.PlayerFrame:IsVisible() and next(blizzard.PlayerFrame.events) == nil,
	"Blizzard's player frame hidden and silenced")
check(not blizzard.TargetFrame:IsVisible() and not blizzard.PlayerCastingBarFrame:IsVisible(), "Blizzard's target frame and cast bar hidden")

StzxUIDB.profiles.Default.modules.UnitFrames.hideBlizzard = false
Reload()
check(blizzard.PlayerFrame:IsVisible(), "with the option off, Blizzard's frames stay")
StzxUIDB.profiles.Default.modules.UnitFrames.hideBlizzard = true

-- Switching off the target frame (after reload) leaves Blizzard's target alone
StzxUIDB.profiles.Default.modules.UnitFrames.target.enabled = false
Reload()
check(StzxUITargetFrame == nil or not StzxUI.movers.TargetFrame, "no StzxUI target frame")
check(blizzard.TargetFrame:IsVisible() and not blizzard.PlayerFrame:IsVisible(), "Blizzard's target frame kept, player still hidden")
StzxUIDB.profiles.Default.modules.UnitFrames.target.enabled = true

-- Logging in mid-fight: frames wait for combat to end
inCombat = true
Reload()
check(StzxUI.movers.PlayerFrame == nil and lastPrint():find("combat ends", 1, true), "in combat: frames wait")
inCombat = false; Fire("PLAYER_REGEN_ENABLED")
check(StzxUI.movers.PlayerFrame and StzxUIPlayerFrame.shown, "built when combat ends")

---------------------------------------------------------------------------
-- 10. Accent colour
---------------------------------------------------------------------------
check(StzxUI.ACCENT.b == 0.97, "StzxUI blue by default")
log.settings.STZXUI_CORE_ACCENT:SetValue("CLASS")
check(DialogShown() and DialogText():find("after a reload", 1, true), "changing the accent asks to reload")
Reload()
check(StzxUI.ACCENT.r == 0 and StzxUI.ACCENT.b == 0.87, "class accent: Shaman blue")
StzxUIDB.core.accent = "RED"
Reload()
check(StzxUI.ACCENT.r == 0.8 and StzxUI.ACCENT.g == 0.067, "red palette: #CC1111 accent")
check(StzxUI.BACKGROUND.r == 0.051 and StzxUI.BACKGROUND.b == 0.051, "...on #0D0D0D black")
StzxUIDB.core.accent = "BRIGHTRED" -- retired choice
Reload()
check(StzxUI.ACCENT.r == 0.8 and StzxUIDB.core.accent == "RED", "Bright red (retired) turns into Red/Black, and is saved as such")
do
	local labels = {}
	for _, choice in ipairs(StzxUI.ACCENT_CHOICES) do labels[#labels + 1] = choice[2] end
	check(table.concat(labels, ",") == "StzxUI blue,My class colour,Red/Black", "accent choices: blue, class colour, Red/Black")
end
log.settings.STZXUI_SKINSACCENT_ACCENT:SetValue("RED")
check(StzxUIDB.core.accent == "RED" and DialogShown(), "the Skins page has the same accent choice (one saved value, asks to reload)")
StzxUIDialog.cancelButton:Click()
StzxUIDB.core.accent = "STZX"
Reload()
check(StzxUI.ACCENT.r == 0.31, "back to StzxUI blue")

-- 10b. StzxUI in the Game Menu. A stand-in menu that builds its buttons the
-- way Blizzard's GameMenuFrameMixin:InitButtons does (numbered in order,
-- AddSection leaving a gap above the next one).
do
	BLIZZARD_STORE, GAMEMENU_OPTIONS = "Shop", "Options"
	local menu = CreateFrame("Frame", "GameMenuFrame")
	function menu:AddSection() self.sectionSpacing = 20 end
	function menu:AddButton(text, onClick)
		local b = CreateFrame("Button", nil, self)
		b:SetText(text)
		b:SetScript("OnClick", onClick)
		b.layoutIndex, self.nextLayoutIndex = self.nextLayoutIndex, self.nextLayoutIndex + 1
		b.topPadding, self.sectionSpacing = self.sectionSpacing, nil
		table.insert(self.buttons, b)
		return b
	end
	function menu:MarkDirty() self.dirty = true end
	function menu:InitButtons()
		self.buttons, self.nextLayoutIndex, self.sectionSpacing = {}, 1, nil
		self:AddButton("Options") self:AddButton("Shop")
		self:AddSection()
		self:AddButton("AddOns") self:AddButton("Edit Mode") self:AddButton("Support")
		self:AddSection()
		self:AddButton("Log Out") self:AddButton("Exit Game")
	end
	StzxUI:HookGameMenu() -- at login there was no menu in the test client
	local function Order()
		table.sort(menu.buttons, function(x, y) return x.layoutIndex < y.layoutIndex end)
		local list = {}
		for _, b in ipairs(menu.buttons) do list[#list + 1] = (b:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
		return table.concat(list, ",")
	end
	menu:InitButtons()
	check(Order() == "Options,Shop,StzxUI,AddOns,Edit Mode,Support,Log Out,Exit Game",
		"Game Menu: StzxUI sits under Shop, everything else keeps its order")
	local stzx = menu.stzxButton
	check(stzx:GetText():find("^|cff4fc2f7Stzx|rUI$") ~= nil, "...\"Stzx\" in the accent colour, \"UI\" in white")
	local addons
	for _, b in ipairs(menu.buttons) do if b:GetText() == "AddOns" then addons = b end end
	check(stzx.topPadding == 20 and addons.topPadding == nil and menu.dirty,
		"...the gap that was above AddOns is above StzxUI now (StzxUI heads that group)")
	menu:Show()
	stzx:Click()
	check(not menu:IsShown() and StzxUIOptions and StzxUIOptions:IsShown(), "...clicking it closes the menu and opens StzxUI's options")
	StzxUIOptions:Hide()
	StzxUI.db.core.gameMenuButton = false
	menu:InitButtons()
	check(Order() == "Options,Shop,AddOns,Edit Mode,Support,Log Out,Exit Game", "...and with the option off, the menu is Blizzard's own")
	StzxUI.db.core.gameMenuButton = true
	menu.buttons = {}
	menu:InitButtons()
	BLIZZARD_STORE = "Shop (none)" -- no Shop on this account: StzxUI goes under Options
	menu:InitButtons()
	check(Order():find("^Options,StzxUI,") ~= nil, "...with no Shop, it goes under Options")
	BLIZZARD_STORE = "Shop"
end
check(StzxUI.BACKGROUND.b == 0.035, "...and StzxUI's own blue-black behind windows")

---------------------------------------------------------------------------
-- 11. JiberishUI Icons (optional addon)
---------------------------------------------------------------------------
local function PortraitChoices()
	local values = {}
	for _, o in ipairs(log.options.STZXUI_UNITFRAMESPLAYER_PORTRAIT()) do values[o.value] = o.label end
	return values
end
check(PortraitChoices()["JI:fabled"] == nil and PortraitChoices().ICON, "without Jiberish: only StzxUI's portrait choices")
StzxUIDB.profiles.Default.modules.UnitFrames.player.portrait = "JI:fabledrealm"
Reload()
check(StzxUIPlayerFrame.portrait.icon.shown and StzxUIPlayerFrame.portrait.icon.texCoord[1] == 0.25,
	"a saved Jiberish style with the addon gone falls back to the class icon")
jiberishInstalled = true
Reload()
local choices = PortraitChoices()
check(choices["JI:fabled"] == "Jiberish: Fabled" and choices["JI:fabledrealm"] and choices["JI:fabledazeroth"] == "Jiberish: Fabled Azeroth (race)",
	"with Jiberish: its class and race styles are listed")
local icon = StzxUIPlayerFrame.portrait.icon
check(icon.shown and icon.texture:find("fabledrealm", 1, true) and #icon.texCoord == 8, "player shows the Jiberish icon")
units.target = { name = "Murloc Raider", isPlayer = false }
unitState.target = { hp = 10, hpMax = 10, reaction = 2, level = 12 }
log.settings.STZXUI_UNITFRAMESTARGET_PORTRAIT:SetValue("JI:fabled")
Fire("PLAYER_TARGET_CHANGED")
check(StzxUITargetFrame.portrait.face.shown and not StzxUITargetFrame.portrait.icon.shown, "NPC target falls back to its face")
log.settings.STZXUI_UNITFRAMESPLAYER_PORTRAIT:SetValue("ICON")
check(StzxUIPlayerFrame.portrait.icon.texture:find("UI%-Classes%-Circles"), "back to the plain class icon")
log.settings.STZXUI_UNITFRAMESTARGET_PORTRAIT:SetValue("ICON")
jiberishInstalled = false

---------------------------------------------------------------------------
-- 12. Character key without a realm name (Forever returns "")
---------------------------------------------------------------------------
StzxUIDB.profiles.Old = { modules = {}, positions = {}, scales = {}, enabled = {} }
StzxUIDB.profileKeys = { ["Strikezx Kincrag - "] = "Old" } -- how version 2 saved it on Forever
realmName = ""
Reload()
check(StzxUI.charKey == "Strikezx Kincrag", "no realm: the key is just the name")
check(StzxUI.profileName == "Old" and StzxUIDB.profileKeys["Strikezx Kincrag - "] == nil, "old 'Name - ' key carried over")
realmName = "Forever"
Reload()
check(StzxUI.charKey == "Strikezx Kincrag - Forever" and StzxUI.profileName == "Old", "if a realm name appears later, the choice follows")
realmName = "Testrealm"
StzxUIDB.profileKeys = {}
Reload()

---------------------------------------------------------------------------
-- 13. Buffs and debuffs on the frames
---------------------------------------------------------------------------
units.target = { name = "Murloc Raider", isPlayer = false }
unitState.target = { hp = 100, hpMax = 100, reaction = 2, level = 12 }
auraState.player = {
	{ auraInstanceID = 1, icon = 135932, duration = 1800, expirationTime = now + 1200, applications = 0 },
	{ auraInstanceID = 2, icon = 136048, duration = 0, expirationTime = 0, applications = 0 },
}
auraState.target = {
	{ auraInstanceID = 11, icon = 136207, duration = 18, expirationTime = now + 9, applications = 3, dispelName = "Magic", harmful = true, mine = true },
	{ auraInstanceID = 12, icon = 132100, duration = 30, expirationTime = now + 20, applications = 1, harmful = true, mine = false },
	{ auraInstanceID = 13, icon = 135987, duration = 0, expirationTime = 0, applications = 0, harmful = false },
}
Reload()
local PA, TA = StzxUIPlayerFrame.auraContainer.buttons, StzxUITargetFrame.auraContainer.buttons
local function Shown(buttons) local n = 0 for _, b in ipairs(buttons) do if b.shown then n = n + 1 end end return n end
Fire("PLAYER_TARGET_CHANGED")
check(Shown(PA) == 2 and PA[1].icon.texture == 135932, "player buffs shown")
check(PA[1].cooldown.cooldownDuration == 1800 and PA[1].cooldown.cooldownStart == now + 1200 - 1800, "buff swipe from its duration")
check(not PA[2].cooldown.shown, "no swipe on a buff with no duration")
check(Shown(TA) == 3 and TA[1].icon.texture == 136207 and TA[3].icon.texture == 135987, "target: debuffs first, then buffs")
check(TA[1].count.text == 3 and TA[2].count.text == "", "stack count shown from 2 up")
check(TA[3].points[1].point == "BOTTOMRIGHT" and TA[3].points[1].y > 0, "target buffs start a new row, growing from the right")
check(PA[1].w == 24 and PA[2].points[1].x == 25, "icons 24 px by default, 1 px apart")
check(PA[1].icon.points[1].x == 1 and PA[1].icon.points[2].x == -1, "border inside the icon's edge, picture inset 1 px")
check(PA[1].count.font.size == 9 and PA[1].cooldown.countdownText.font.size == 10,
	"stack count and time left sized to fit inside a 24 px icon")
check(PA[1].count.points[1].point == "BOTTOMRIGHT" and PA[1].count.points[1].x < 0 and PA[1].count.points[1].y > 0,
	"stack count tucked inside the corner")
log.settings.STZXUI_UNITFRAMESPLAYER_AURASPACING:SetValue(4)
check(PA[2].points[1].x == 28, "space between icons is adjustable")
log.settings.STZXUI_UNITFRAMESPLAYER_AURASPACING:SetValue(1)
log.settings.STZXUI_UNITFRAMESTARGET_AURAS:SetValue("MINEBUFFS")
check(Shown(TA) == 2 and TA[1].auraInstanceID == 11 and TA[2].auraInstanceID == 13, "only my debuffs (buffs still shown)")
log.settings.STZXUI_UNITFRAMESTARGET_AURAS:SetValue("ALL")
log.settings.STZXUI_UNITFRAMESTARGET_AURAS:SetValue("DEBUFFS")
check(Shown(TA) == 2, "buffs can be hidden")
log.settings.STZXUI_UNITFRAMESTARGET_AURAS:SetValue("NONE")
check(Shown(TA) == 0, "debuffs can be hidden too")
log.settings.STZXUI_UNITFRAMESTARGET_AURAS:SetValue("ALL")
log.settings.STZXUI_UNITFRAMESPLAYER_AURASIZE:SetValue(30)
check(PA[1].w == 30 and PA[1].count.font.size == 11 and PA[1].cooldown.countdownText.font.size == 12,
	"icon size option: numbers grow with the icon")
log.settings.STZXUI_UNITFRAMESPLAYER_AURAPOSITION:SetValue("BELOW")
check(StzxUIPlayerFrame.auraContainer.points[1].point == "TOPLEFT" and PA[1].points[1].point == "TOPLEFT", "auras can go below the frame")
log.settings.STZXUI_UNITFRAMESPLAYER_AURAPOSITION:SetValue("ABOVE")

-- A new debuff arrives in combat with every detail secret
table.insert(auraState.target, 1, { auraInstanceID = 14, icon = SECRET, duration = SECRET, expirationTime = SECRET,
	applications = SECRET, dispelName = SECRET, harmful = true })
Fire("UNIT_AURA", "target")
check(Shown(TA) == 4 and TA[1].icon.texture == SECRET, "secret aura still shows its icon")
check(TA[1].cooldown.durationObject and TA[1].cooldown.durationObject.durationOf == 14 and TA[1].cooldown.shown,
	"secret aura: swipe from the game's duration object")
check(TA[1].count.text == SECRET_TEXT, "secret aura: the game's own stack text")
Script(TA[1], "OnEnter")
check(GameTooltip.auraShown == 14, "hovering an icon shows the aura tooltip")
do -- In a fight the game refuses addons every unit's auras (tested on Forever).
	local realAsk = C_UnitAuras.GetUnitAuras
	C_UnitAuras.GetUnitAuras = function() error("GetUnitAuras(): Auras cannot be accessed when secret while tainted by 'StzxUI'") end
	inCombat = true
	Fire("UNIT_AURA", "target")
	check(Shown(TA) == 4, "in a fight the game says no: the icons already shown stay")
	now = now + 10 -- aura 11 (9 s left) runs out
	Script(TA[2].cooldown, "OnCooldownDone")
	Script(TA[3].cooldown, "OnCooldownDone") -- 20 s left: not yet
	check(not TA[2].shown and TA[3].shown, "...each dropping off when its time runs out")
	local oldTarget = unitState.target
	unitState.target = { hp = 50, hpMax = 50, reaction = 2, level = 12 }
	Fire("PLAYER_TARGET_CHANGED")
	check(Shown(TA) == 0, "a new target mid-fight: empty row, never the old target's auras")
	unitState.target = oldTarget
	Fire("PLAYER_TARGET_CHANGED")
	check(Shown(TA) == 0, "...and back to the first one: still nothing stale")
	-- Where the game hides who the target is (its GUID secret): kept until the target changes.
	C_UnitAuras.GetUnitAuras = realAsk
	inCombat = false
	Fire("PLAYER_REGEN_ENABLED")
	C_UnitAuras.GetUnitAuras = function() error("GetUnitAuras(): Auras cannot be accessed when secret while tainted") end
	inCombat = true
	local savedGUID = oldTarget.guid
	oldTarget.guid = SECRET
	Fire("UNIT_AURA", "target")
	local keptCount = Shown(TA)
	check(keptCount == 4, "identity hidden too: icons still kept (" .. keptCount .. ")")
	Fire("PLAYER_TARGET_CHANGED")
	check(Shown(TA) == 0, "...until the target changes")
	oldTarget.guid = savedGUID
	C_UnitAuras.GetUnitAuras = realAsk
	inCombat = false
	Fire("PLAYER_REGEN_ENABLED")
	check(Shown(TA) == 4, "fight over: auras read again")
	now = now - 10
end
auraState.player, auraState.target = {}, {}
Fire("UNIT_AURA", "player"); Fire("UNIT_AURA", "target")
check(Shown(PA) == 0 and Shown(TA) == 0, "icons cleared when auras go")

---------------------------------------------------------------------------
-- 14. Focus, target-of-target and pet frames
---------------------------------------------------------------------------
Reload()
local F, TT, PET = StzxUIFocusFrame, StzxUITargetTargetFrame, StzxUIPetFrame
check(F and TT and PET and F.unitWatch and TT.unitWatch and PET.unitWatch, "focus, target-of-target and pet frames, shown only when the unit exists")
check(StzxUIFocusFrameCastBar and StzxUI.movers.FocusCastBar and not StzxUI.movers.TargetTargetCastBar, "focus has a cast bar; small frames don't")
check(TT.w == 130 and F.w == 230, "target-of-target is compact")
check(log.settings.STZXUI_UNITFRAMESFOCUS_AURAS and not log.settings.STZXUI_UNITFRAMESPET_CASTBAR, "per-frame options fit each frame")
check(not TT.portrait.shown and TT.healthText.text ~= nil, "small frames start without a portrait")
units.focus = { name = "Defias Pillager", isPlayer = false }
unitState.focus = { hp = 300, hpMax = 600, reaction = 2, level = 15 }
Fire("PLAYER_FOCUS_CHANGED")
check(F.nameText.text == "Defias Pillager" and F.healthText.text == "300 | 50%", "focus frame fills in")
casting.focus = { name = "Fireball", startMS = now * 1000, endMS = (now + 3) * 1000, castID = "f1" }
Fire("UNIT_SPELLCAST_START", "focus", "f1")
check(StzxUIFocusFrameCastBar.shown and StzxUIFocusFrameCastBar.text.text == "Fireball", "focus cast bar")
casting.focus = nil
units.targettarget = { name = "Strikezx", surname = "Kincrag", isPlayer = true }
unitState.targettarget = { class = "SHAMAN", hp = 50, hpMax = 100 }
TT.scripts.OnUpdate(TT, 0.3)
check(TT.nameText.text == "Strikezx Kincrag" and TT.healthText.text == "50%", "target-of-target updates by itself")
unitState.targettarget.hp = 25
TT.scripts.OnUpdate(TT, 0.1)
check(TT.healthText.text == "50%", "...but not every frame")
TT.scripts.OnUpdate(TT, 0.2)
check(TT.healthText.text == "25%", "...a few times a second")
units.pet = { name = "Wolf", isPlayer = false }
unitState.pet = { hp = 80, hpMax = 100, reaction = 5, level = 18 }
Fire("UNIT_PET", "player")
check(PET.nameText.text == "Wolf" and PET.health.colour[2] == 0.76, "pet frame fills in, friendly green")
check(not blizzard.FocusFrame:IsVisible() and not blizzard.PetFrame:IsVisible() and not blizzard.TargetFrameToT:IsVisible(),
	"Blizzard's focus, pet and target-of-target frames hidden")
StzxUIDB.profiles.Default.modules.UnitFrames.focus.enabled = false
Reload()
check(not StzxUI.movers.FocusFrame and blizzard.FocusFrame:IsVisible(), "focus switched off: Blizzard's stays")
StzxUIDB.profiles.Default.modules.UnitFrames.focus.enabled = true
units.focus, units.targettarget, units.pet = nil, nil, nil
unitState.focus, unitState.targettarget, unitState.pet = nil, nil, nil

---------------------------------------------------------------------------
-- 15. Party and raid frames
---------------------------------------------------------------------------
StartGame(nil)
local PH, RH = StzxUIPartyHeader, StzxUIRaidHeader
check(PH and RH and StzxUI.movers.PartyFrames and StzxUI.movers.RaidFrames, "party and raid frames, each with a mover")
check(PH[5] and not PH[6] and RH[40] and not RH[41], "every button made up front, out of combat (5 party, 40 raid)")
check(PH[1].stzxStyled and RH[40].stzxStyled and PH[1].art, "every button styled")
check(PH.stateDriver.condition:find("[group:party] show", 1, true) and RH.stateDriver.condition == "[group:raid] show; hide",
	"party shows in a party, raid in a raid")
check(PH[1].configCode:find("SetWidth(150)", 1, true) and PH[1].configCode:find("togglemenu", 1, true),
	"buttons get their size and click actions in secure code")
check(PH.parent == StzxUIPartyFrames and StzxUIPartyFrames.h == 5 * 36 + 4 * 6, "header sits in a movable box sized for a full party")
check(Category("Party & Raid") and log.settings.STZXUI_GROUPPARTY_DEBUFFS, "Party & Raid options page")
check(not blizzard.PartyFrame:IsVisible(), "Blizzard's party frames hidden")

-- Join a party.
units.party1 = { name = "Liala", surname = "Brightwood", isPlayer = true }
unitState.party1 = { class = "DRUID", hp = 300, hpMax = 400, power = 50, powerMax = 100, leader = true, marker = 8 }
units.party2 = { name = "Gorr", isPlayer = true }
unitState.party2 = { class = "SHAMAN", hp = 0, hpMax = 500, dead = true }
group.kind, group.units = "party", { "party1", "party2" }
PH:Show()
PH.headerUpdate(PH)
local me, liala, gorr = PH[1], PH[2], PH[3]
check(me.unit == "player" and liala.unit == "party1" and gorr.unit == "party2" and not PH[4].shown, "you first, then the party")
check(liala.nameText.text == "Liala Brightwood" and liala.healthText.text == "75%", "name with surname, health percent")
check(liala.health.colour[1] == 1 and liala.leader.shown and liala.marker.markerIndex == 8, "class colour, leader crown, raid marker")
check(gorr.healthText.text == "Dead", "dead members say so")
check(me.power.shown and me.power.max == 22000, "thin power bar")
unitState.party1.hp = 100
Fire("UNIT_HEALTH", "party1")
check(liala.healthText.text == "25%", "health updates by event")
auraState.party1 = {
	{ auraInstanceID = 71, icon = 136, duration = 10, expirationTime = now + 5, applications = 0, dispelName = "Magic", harmful = true },
	{ auraInstanceID = 72, icon = 137, duration = 0, expirationTime = 0, applications = 2, harmful = true },
	{ auraInstanceID = 73, icon = 138, duration = 0, expirationTime = 0, applications = 0, harmful = true },
	{ auraInstanceID = 74, icon = 139, duration = 0, expirationTime = 0, applications = 0, harmful = true },
}
Fire("UNIT_AURA", "party1")
check(liala.debuffs[1].shown and liala.debuffs[3].shown and not (liala.debuffs[4] and liala.debuffs[4].shown),
	"up to 3 debuffs on a party member")
check(liala.debuffs[1].auraInstanceID == 71 and liala.debuffs[2].count.text == 2, "debuff icons with stacks")
do -- In a fight: party debuffs kept, read again when it ends.
	local realAsk = C_UnitAuras.GetUnitAuras
	C_UnitAuras.GetUnitAuras = function() error("GetUnitAuras(): Auras cannot be accessed when secret while tainted") end
	inCombat = true
	Fire("UNIT_AURA", "party1")
	check(liala.debuffs[1].shown and liala.debuffs[3].shown, "party debuffs stay in a fight (the game refuses addons)")
	C_UnitAuras.GetUnitAuras = realAsk
	inCombat = false
	local saved = auraState.party1
	auraState.party1 = {}
	Fire("PLAYER_REGEN_ENABLED")
	check(not liala.debuffs[1].shown, "...and are read again when the fight ends")
	auraState.party1 = saved
	Fire("UNIT_AURA", "party1")
end
rangeOf.party1 = { false, true }
for _, f in ipairs(frames) do if f.scripts.OnUpdate and f.events.GROUP_ROSTER_UPDATE then f.scripts.OnUpdate(f, 1) end end
check(liala.art.alpha == 0.4 and me.art.alpha == 1, "out-of-range members fade (you never do)")
rangeOf.party1 = { SECRET, SECRET }
for _, f in ipairs(frames) do if f.scripts.OnUpdate and f.events.GROUP_ROSTER_UPDATE then f.scripts.OnUpdate(f, 1) end end
check(liala.art.alpha == "secret", "in combat the secret range check fades without being compared")
units.target = units.party1
function UnitIsUnit(a, b) return (a == "party1" and b == "target") or a == b end
Fire("PLAYER_TARGET_CHANGED")
check(liala.highlight.shown and not me.highlight.shown, "your target is highlighted")
unitState.party1.hp = SECRET
Fire("UNIT_HEALTH", "party1")
check(liala.healthText.text == "<secret>", "secret health is shown, not compared")

-- Settings apply straight away, out of combat.
local partyDB = StzxUIDB.profiles.Default.modules.GroupFrames.party
partyDB.width, partyDB.growth = 120, "RIGHT"
log.settings.STZXUI_GROUPPARTY_WIDTH:SetValue(120)
check(liala.w == 120 and PH:GetAttribute("point") == "LEFT" and StzxUIPartyFrames.w == 5 * 120 + 4 * 6,
	"width and growth change live")
inCombat = true
log.settings.STZXUI_GROUPPARTY_SPACING:SetValue(10)
check(PH:GetAttribute("xOffset") == 6, "...but wait while in combat")
inCombat = false
Fire("PLAYER_REGEN_ENABLED")
check(PH:GetAttribute("xOffset") == 10, "...and catch up after")

-- A raid.
group.kind, group.units = "raid", {}
for i = 1, 12 do
	local u = "raid" .. i
	units[u] = { name = "Raider" .. i, isPlayer = true }
	unitState[u] = { class = "SHAMAN", hp = 50, hpMax = 100 }
	group.units[i] = u
end
RH:Show()
RH.headerUpdate(RH)
check(RH[12].unit == "raid12" and not RH[13].shown and RH[12].healthText.text == "50%", "raid cells fill in")
check(not blizzard.CompactRaidFrameContainer:IsVisible() and blizzard.CompactRaidFrameManager:IsVisible(),
	"Blizzard's raid frames hidden, its raid manager panel kept")
check(RH:GetAttribute("groupBy") == "GROUP" and RH:GetAttribute("unitsPerColumn") == 5, "raid sorted by group, 5 per column")
check(not RH[1].power.shown, "raid cells have no power bar by default")
do -- Click-casting: a spell per click, on every party and raid button (secure attributes, out of combat).
	extra.spellbook = { { name = "Flash Heal", spellID = 2061, helpful = true }, { name = "Smite", spellID = 585 },
		{ name = "Power Word: Shield", spellID = 17, helpful = true }, { name = "Spirit Tap", spellID = 15270, helpful = true, passive = true },
		{ name = "Bear Form", spellID = 5487, helpful = true, selfOnly = true } }
	local choices
	for _, page in ipairs(StzxUI.optionPages) do
		for _, item in ipairs(page.items) do
			if item.label == "Shift + Left" then choices = item.choices() end
		end
	end
	local spells = {}
	for _, c in ipairs(choices or {}) do spells[#spells + 1] = c[2] end
	check(table.concat(spells, ",") == "Nothing,Flash Heal,Power Word: Shield", "click-cast menus list spells you can cast on others (not attacks, passives or self-only spells like forms)")
	check(PH[1]:GetAttribute("shift-type1") == nil, "nothing bound by default: shift-click targets as before")
	log.settings.STZXUI_GROUPCLICK_SHIFT1:SetValue("Flash Heal")
	check(PH[2]:GetAttribute("shift-type1") == "spell" and PH[2]:GetAttribute("shift-spell1") == "Flash Heal"
		and RH[12]:GetAttribute("shift-spell1") == "Flash Heal", "shift + left-click casts Flash Heal on party and raid")
	check(PH[2]:GetAttribute("*type1") == "target" or PH[1].configCode:find("'*type1', 'target'", 1, true),
		"...plain left-click still targets")
	check(PH:GetAttribute("initialConfigFunction"):find('"shift-spell1", "Flash Heal"', 1, true),
		"...and buttons made later (even in a fight) get it too")
	inCombat = true
	log.settings.STZXUI_GROUPCLICK_MIDDLE:SetValue("Power Word: Shield")
	check(PH[2]:GetAttribute("spell3") == nil, "changed in a fight: waits")
	inCombat = false
	Fire("PLAYER_REGEN_ENABLED")
	check(PH[2]:GetAttribute("type3") == "spell" and PH[2]:GetAttribute("spell3") == "Power Word: Shield", "...and applies after it")
	log.settings.STZXUI_GROUPCLICK_SHIFT5:SetValue("Flash Heal")
	check(PH[2]:GetAttribute("shift-type5") == "spell" and PH[2]:GetAttribute("shift-spell5") == "Flash Heal"
		and PH[2]:GetAttribute("type5") == nil and not log.settings.STZXUI_GROUPCLICK_ALT5
		and not log.settings.STZXUI_GROUPCLICK_CTRL4,
		"Shift with middle click and mouse buttons 4 and 5; Ctrl and Alt left free there")
	log.settings.STZXUI_GROUPCLICK_SHIFT5:SetValue("")
	log.settings.STZXUI_GROUPCLICK_SHIFT1:SetValue("")
	log.settings.STZXUI_GROUPCLICK_MIDDLE:SetValue("")
	check(PH[2]:GetAttribute("shift-type1") == nil and PH[2]:GetAttribute("type3") == nil, "...and set back to nothing")
	extra.spellbook = nil
end

StzxUIDB.profiles.Default.modules.GroupFrames.raid.enabled = false
Reload()
check(StzxUIPartyHeader and not StzxUI.movers.RaidFrames, "raid frames can be switched off on their own")
StzxUIDB.profiles.Default.modules.GroupFrames.raid.enabled = true
group.kind, group.units = nil, {}
for i = 1, 12 do units["raid" .. i], unitState["raid" .. i] = nil, nil end
units.party1, units.party2, unitState.party1, unitState.party2, auraState.party1 = nil, nil, nil, nil, nil
units.target = nil
rangeOf = {}

---------------------------------------------------------------------------
-- 16. Quests: Forever tint and quest item sparkles
---------------------------------------------------------------------------
cvars.outlineModeShowLootEffectWhenDisabled = "0"
StartGame(nil)
local Q = StzxUI:GetModule("Quests")
check(Q.enabled and Category("Quests"), "Quests module and options page")
check(Q.IsNewToForever(27146) == true and Q.IsNewToForever(9665) == false and Q.IsNewToForever(176) == false
	and Q.IsNewToForever(0) == nil, "new to Forever: above the last original Classic quest ID")
check(cvars.outlineModeShowLootEffectWhenDisabled == "1", "quest item sparkles switched on at login")
cvars.outlineModeShowLootEffectWhenDisabled = "0" -- a graphics preset turns it off
Fire("CVAR_UPDATE", "outlineModeShowLootEffectWhenDisabled")
check(cvars.outlineModeShowLootEffectWhenDisabled == "1", "...and back on after a graphics change")

local detail = QuestFrameDetailPanel
local glow = (function() for _, f in ipairs(frames) do if f.parent == detail and f.page == detail.Bg then return f end end end)()
questID = 27146
detail:Show()
check(glow and glow.shown and glow.gradient.from.a == 0.45 and glow.gradient.to.a == 0 and glow.h == 400 * 0.7,
	"new quest: glow on the parchment, fading upwards")
detail:Hide(); questID = 176; detail:Show()
check(not glow.shown, "original Classic quest: plain parchment")
questID = 27147
Fire("QUEST_DETAIL")
check(glow.shown, "updates when the quest giver shows another quest")

local logGlow = (function() for _, f in ipairs(frames) do if f.page == QuestMapFrame.DetailsFrame.Bg then return f end end end)()
QuestMapFrame_ShowQuestDetails(30000)
check(logGlow.shown, "quest log detail page tinted too")
QuestMapFrame_ShowQuestDetails(100)
check(not logGlow.shown, "...and not for Classic quests")

Q.db.tintColour = "GOLD"
log.settings.STZXUI_QUESTS_TINTSTRENGTH:SetValue(80)
check(glow.gradient.from.r == 1 and glow.gradient.from.a == 0.8, "colour and strength apply straight away")
log.settings.STZXUI_QUESTS_TINT:SetValue(false)
check(not glow.shown, "tint can be switched off")

QuestFrame.shown = true
SlashCmdList.STZXUI("quest")
check(lastPrint():find("27147 is new to Forever", 1, true), "/stzx quest says what it is")
QuestFrame.shown = false

log.settings.STZXUI_QUESTS_SPARKLES:SetValue(false)
check(cvars.outlineModeShowLootEffectWhenDisabled == "0" and DialogShown() and DialogText():find("restart", 1, true),
	"switching sparkles off says it needs a game restart")
Fire("CVAR_UPDATE", "outlineModeShowLootEffectWhenDisabled")
check(cvars.outlineModeShowLootEffectWhenDisabled == "0", "...and stops turning them back on")
questID = 0

---------------------------------------------------------------------------
-- 17. Info: levelling pace
---------------------------------------------------------------------------
unitState.player.xp, unitState.player.xpMax = 4500, 10000
StartGame(nil)
local InfoMod = StzxUI:GetModule("Info")
check(StzxUIInfoLevelling and StzxUI.movers.InfoLevelling and InfoMod.XPText() == "Lv 18  45%  -- xp/h",
	"levelling readout: level and progress, no pace yet")
now = now + 600
unitState.player.xp = 6500
Fire("PLAYER_XP_UPDATE", "player")
check(InfoMod.XPText() == "Lv 18  65%  12.0k xp/h  17m", "2000 XP in 10 minutes: 12k an hour, 17 minutes to go")
now = now + 600
unitState.player.level, unitState.player.xp, unitState.player.xpMax = 19, 500, 11000
Fire("PLAYER_XP_UPDATE", "player")
check(InfoMod.XPText():find("Lv 19  4%  ", 1, true) and InfoMod.XPText():find("18.0k xp/h", 1, true), -- 2000 + 3500 + 500 in 20 min
	"a level-up counts the XP on both sides of it")
SlashCmdList.STZXUI("xp")
check(InfoMod.XPText() == "Lv 19  4%  -- xp/h", "/stzx xp starts again")
unitState.player.level = 60
check(InfoMod.XPText() == nil, "hidden at max level")
unitState.player.level, unitState.player.xp, unitState.player.xpMax = 18, nil, nil

---------------------------------------------------------------------------
-- 17b. Info: hearthstone, gold, bags, durability, XP bar, addon memory
---------------------------------------------------------------------------
;(function() -- its own function: the main chunk is near Lua's 200-locals limit
	unitState.player.xp, unitState.player.xpMax = 4500, 10000
	extra.rested = 2000
	money = 1234567 -- 123g 45s 67c
	StzxUIDB = nil
	StartGame(nil)
	local InfoMod = StzxUI:GetModule("Info")
	local R = {}
	for _, def in ipairs(InfoMod.READOUTS) do R[def.id] = def.frame end
	check(R.gold and R.bags and R.durability and R.hearth and StzxUI.movers.InfoGold and StzxUI.movers.InfoHearth,
		"new readouts: hearthstone, gold, bags, durability (each movable on its own)")
	check(InfoMod.MoneyText(1234567):find("^123") and InfoMod.MoneyText(1234567):find("45") and not InfoMod.MoneyText(1234567):find("67"),
		"gold: 123g 45s (no copper once there's gold)")
	check(InfoMod.MoneyText(123456789):find("^12,345"), "...thousands separated")
	check(InfoMod.MoneyText(4506):find("^45") and InfoMod.MoneyText(4506):find("6|T", 1, true), "under a gold: silver and copper")
	check(R.gold.text.text == InfoMod.MoneyText(1234567), "gold readout shows your money")
	-- Another character's gold, noted when they logged in.
	StzxUIDB.characters["Alt Twoname"] = { class = "MAGE", faction = "Alliance", money = 50000 }
	GameTooltip.lines = {}
	Script(R.gold, "OnEnter")
	local lines = table.concat(GameTooltip.lines, "\n")
	check(lines:find("Alt Twoname", 1, true) and lines:find("Total", 1, true) and lines:find("128", 1, true),
		"gold tooltip: every character and the total (123g + 5g = 128g)")
	money = 1334567; Fire("PLAYER_MONEY")
	check(R.gold.text.text == InfoMod.MoneyText(1334567), "gold readout follows your money")
	check(StzxUIDB.characters[StzxUI:MyCharacterName()].money == 1334567, "...and your character's note for other characters")
	-- Bags: free slots, yellow and red as they run out.
	containers[0], containers[1] = { {}, {}, {}, {} }, { {}, {}, {}, {} }
	extra.free[0], extra.free[1] = 3, 2
	Fire("BAG_UPDATE_DELAYED")
	check(R.bags.text.text:find("Bags", 1, true) and R.bags.text.text:find("5", 1, true) and R.bags.text.text:find("ffd166", 1, true),
		"bags: 5 free, in yellow")
	extra.free[0], extra.free[1] = 1, 0
	Fire("BAG_UPDATE_DELAYED")
	check(R.bags.text.text:find("ff6b6b", 1, true), "...red when nearly full")
	containers[0], containers[1], extra.free[0], extra.free[1] = nil, nil, nil, nil
	-- Durability: the most worn item.
	extra.durability[5] = { 30, 100 }
	extra.durability[7] = { 80, 100 }
	Fire("UPDATE_INVENTORY_DURABILITY")
	check(R.durability.text.text:find("30%", 1, true) and R.durability.text.text:find("ffd166", 1, true), "durability: most worn item, yellow under 50%")
	extra.durability[5] = { 10, 100 }
	Fire("UPDATE_INVENTORY_DURABILITY")
	check(R.durability.text.text:find("10%", 1, true) and R.durability.text.text:find("ff6b6b", 1, true), "...red under 25%")
	extra.durability = {}
	-- Hearthstone: where, or how long to go.
	TickAll(tickers)
	check(R.hearth.text.text:find("Ironforge", 1, true), "hearthstone: where it's set")
	extra.hearthStart, extra.hearthDuration = now - 600, 1800
	TickAll(tickers)
	check(R.hearth.text.text:find("20m", 1, true), "...or how long until it's ready")
	extra.hearthStart, extra.hearthDuration = nil, nil
	-- Travel: only what this character has; Astral Recall when the hearthstone is cooling down.
	extra.known = { [556] = true } -- a shaman
	extra.hearthStart, extra.hearthDuration = now - 600, 1800
	TickAll(tickers)
	check(R.hearth.text.text:find("Recall: ", 1, true) and R.hearth.text.text:find("Ironforge", 1, true),
		"hearthstone cooling down, Astral Recall ready: \"Recall: Ironforge\"")
	extra.spellCD = { [556] = { now - 60, 900 } }
	TickAll(tickers)
	check(R.hearth.text.text:find("Recall ", 1, true) and R.hearth.text.text:find("14m", 1, true),
		"...both cooling down: the one ready first, and when")
	GameTooltip.lines = {}
	Script(R.hearth, "OnEnter")
	local tip = table.concat(GameTooltip.lines, "\n")
	check(tip:find("Item 6948", 1, true) and tip:find("Spell 556", 1, true) and not tip:find("Spell 18960", 1, true),
		"travel tooltip: this character's options only (no Moonglade for a shaman)")
	Script(R.hearth, "OnMouseUp", "LeftButton")
	local menu = StzxUITravelMenu
	check(menu and menu.shown and StzxUITravelButton1.shown and StzxUITravelButton2.shown
		and not (StzxUITravelButton3 and StzxUITravelButton3.shown), "click: a travel menu with a row each")
	check(StzxUITravelButton1:GetAttribute("type") == "item" and StzxUITravelButton1:GetAttribute("item") == "item:6948"
		and StzxUITravelButton2:GetAttribute("type") == "spell" and StzxUITravelButton2:GetAttribute("spell") == 556,
		"...rows are secure buttons that use the hearthstone / cast Astral Recall")
	check(StzxUITravelButton1:GetAttribute("useOnKeyDown") == false, "...acting on the mouse release, whatever \"cast on key down\" says")
	Script(StzxUITravelButton2, "PostClick")
	check(not menu.shown, "...and the menu closes after one is clicked")
	Script(R.hearth, "OnMouseUp", "LeftButton")
	Fire("PLAYER_REGEN_DISABLED")
	check(not menu.shown, "...and when a fight starts")
	inCombat = true; log.prints = {}
	Script(R.hearth, "OnMouseUp", "LeftButton")
	check(not menu.shown and lastPrint():find("out of combat", 1, true), "it doesn't open in a fight")
	inCombat = false
	log.settings.STZXUI_INFO_TRAVELMENU:SetValue(false)
	Script(R.hearth, "OnMouseUp", "LeftButton")
	check(not menu.shown, "...and it has its own switch")
	log.settings.STZXUI_INFO_TRAVELMENU:SetValue(true)
	extra.known, extra.spellCD, extra.hearthStart, extra.hearthDuration = nil, nil, nil, nil
	-- XP bar under the info bar, rested lighter.
	check(StzxUIInfoXPBar.shown and StzxUIInfoXPBar.value == 4500 and StzxUIInfoXPBar.rested.value == 6500,
		"XP bar along the info bar, rested XP lighter behind it")
	log.settings.STZXUI_INFO_XPBAR:SetValue(false)
	check(not StzxUIInfoXPBar.shown, "...with its own switch")
	log.settings.STZXUI_INFO_XPBAR:SetValue(true)
	-- Addon memory in the stats tooltip (not measured in a fight).
	extra.addons = { { "Small", 100 }, { "Big", 4096 } }
	GameTooltip.lines = {}
	Script(R.stats, "OnEnter")
	lines = table.concat(GameTooltip.lines, "\n")
	check(lines:find("Big 4.0 MB", 1, true) and lines:find("Small 100 KB", 1, true) and lines:find("Big", 1, true) < lines:find("Small", 1, true),
		"stats tooltip: addon memory, biggest first")
	inCombat = true; extra.memoryChecked = false
	Script(R.stats, "OnEnter")
	check(not extra.memoryChecked, "...not measured during a fight")
	inCombat = false
	extra.addons = {}
	-- Levelling: hover for the exact numbers.
	local saved = questLog
	questLog = { { questID = 501, complete = true, xp = 1200 }, { questID = 502, complete = false, xp = 900 } }
	now = now + 120
	unitState.player.xp = 4800; Fire("PLAYER_XP_UPDATE")
	GameTooltip.lines = {}
	Script(R.levelling, "OnEnter")
	lines = table.concat(GameTooltip.lines, "\n")
	check(lines:find("Experience 4,800 / 10,000 (48.0%)", 1, true) and lines:find("To level 19 5,200", 1, true),
		"levelling tooltip: exact XP and what's left")
	check(lines:find("Rested 2,000 (20% of a level)", 1, true), "...rested XP")
	check(lines:find("Quests to hand in (1) 1,200 XP", 1, true) and lines:find("After handing in 60.0%, 4,000 to go", 1, true),
		"...finished quests' XP and where it gets you")
	check(lines:find("XP gained 300", 1, true) and lines:find("Last gain 300 XP", 1, true)
		and lines:find("about 18 more to level", 1, true), "...this session: gained, last gain, how many more like it")
	questLog = saved
	-- Layer: read from creatures' IDs.
	check(InfoMod.LayerFromGUID("Creature-0-4372-0-48-1234-0000AB12") == 48 and InfoMod.LayerFromGUID("Player-4372-0ABC") == nil,
		"layer number read from a creature's ID (not a player's)")
	log.settings.STZXUI_INFO_LAYER:SetValue("CENTER")
	check(R.layer.shown and R.layer.text.text == "Layer --", "layer readout (off by default): nothing read yet")
	local savedTarget = unitState.target
	unitState.target = { guid = "Creature-0-4372-0-48-1234-0000AB12" }
	units.target = { name = "Stormwind Guard" }
	Fire("PLAYER_TARGET_CHANGED")
	check(R.layer.text.text == "Layer 48", "...target a creature: its layer")
	unitState.target.guid = "Creature-0-4372-0-52-1234-0000AB13"
	Fire("PLAYER_TARGET_CHANGED")
	GameTooltip.lines = {}
	Script(R.layer, "OnEnter")
	lines = table.concat(GameTooltip.lines, "\n")
	check(R.layer.text.text == "Layer 52" and lines:find("Before that 48", 1, true) and lines:find("Stormwind Guard", 1, true),
		"...moved layer: the new number, the old one in the tooltip")
	Fire("ZONE_CHANGED_NEW_AREA")
	unitState.target = savedTarget
	units.target = nil
	TickAll(tickers)
	check(R.layer.text.text == "Layer --", "...a new zone reads it afresh")
	log.settings.STZXUI_INFO_LAYER:SetValue("OFF")
	-- In the bar: the new ones sit beside the old ones without overlapping.
	local rightmost = R.stats.points[1]
	check(rightmost.point == "RIGHT" and R.gold.points[1].point == "RIGHT" and R.gold.points[1].x < rightmost.x,
		"gold, bags and durability sit to the left of the stats on the right side")
	unitState.player.xp, unitState.player.xpMax, extra.rested, money = nil, nil, nil, 0
end)()

---------------------------------------------------------------------------
-- 18. Move mode alongside Edit Mode
---------------------------------------------------------------------------
StartGame(nil)
local function OpenEditMode()
	editMode.active = true
	EditModeManagerFrame.shown = true
	EditModeManagerFrame.Grid.shown = editMode.gridShown
	EventRegistry:TriggerEvent("EditMode.Enter")
end
local function CloseEditMode()
	editMode.active = false
	EditModeManagerFrame.shown = false
	EventRegistry:TriggerEvent("EditMode.Exit")
end
local bar = StzxUIMoveToolbar
OpenEditMode()
check(StzxUI.moveMode and StzxUIMoveToolbar and StzxUIMoveToolbar.shown, "opening Edit Mode opens move mode")
bar = StzxUIMoveToolbar
check(bar.points[1].point == "TOPLEFT", "toolbar moves to the corner, clear of Edit Mode's panel")
check(StzxUIMoveToolbar.gridButton.text == "Grid: 20 (Edit Mode)" and StzxUIMoveToolbar.gridButton.enabled == false,
	"uses Edit Mode's grid size")
local sh = StzxUI.movers.InfoStats
StzxUIDB.core.snapToFrames = false
DragTo(sh, 800 + 23, 450 + 3)
check(StzxUI.profile.positions.InfoStats.x == 20 and StzxUI.profile.positions.InfoStats.y == 0,
	"drops snap to Edit Mode's 20-unit grid")
StzxUIDB.core.snapToFrames = true
DragTo(sh, 604, 300 + 3)
check(StzxUI.profile.positions.InfoStats.x == -200, "snaps to a Blizzard frame's edge (action bar, even at its own scale)")
EditModeManagerFrame:SetGridShown(false)
check(StzxUIMoveToolbar.gridButton.text == "Grid: 16" and StzxUIMoveToolbar.gridButton.enabled,
	"Edit Mode's grid switched off: StzxUI's own grid comes back")
EditModeManagerFrame:SetGridShown(true)
CloseEditMode()
check(not StzxUI.moveMode, "closing Edit Mode closes move mode it opened")

StzxUI:EnterMoveMode()
OpenEditMode()
check(StzxUI.moveMode and StzxUIMoveToolbar.points[1].point == "TOPLEFT", "already open: stays open, toolbar moves aside")
CloseEditMode()
check(StzxUI.moveMode and StzxUIMoveToolbar.points[1].point == "TOP", "...and stays open after Edit Mode closes")
StzxUI:ExitMoveMode()

check(log.settings.STZXUI_CORE_WITHEDITMODE, "setting: Open with Edit Mode")
log.settings.STZXUI_CORE_WITHEDITMODE:SetValue(false)
OpenEditMode()
check(not StzxUI.moveMode, "switched off: Edit Mode opens alone")
CloseEditMode()
log.settings.STZXUI_CORE_WITHEDITMODE:SetValue(true)
inCombat = true
OpenEditMode()
check(not StzxUI.moveMode, "never in combat")
inCombat = false
CloseEditMode()

---------------------------------------------------------------------------
-- 19. Quests: party quest status
---------------------------------------------------------------------------
StartGame(nil)
local logPanel, giverPanel = StzxUIPartyQuestslog, StzxUIPartyQuestsgiver
check(logPanel and giverPanel and logPanel.parent == QuestMapFrame.DetailsFrame and giverPanel.parent == QuestFrame,
	"party panels beside the quest log page and the quest giver window")
check(log.settings.STZXUI_QUESTS_PARTYSTATUS, "setting: Show who in my party is on a quest")

questLog = {
	{ questID = 100, pushable = true, onQuest = { party1 = true } },
	{ questID = 200, header = true },
	{ questID = 300, pushable = false },
	{ questID = 400, pushable = true },
}
units.party1 = { name = "Liala", isPlayer = true }
unitState.party1 = { class = "DRUID" }
units.party2 = { name = "Gorr", isPlayer = true }
unitState.party2 = { class = "SHAMAN" }
units.party3 = { name = "Tamsin", isPlayer = true }
unitState.party3 = { class = "MAGE", offline = true }

-- Solo: no panel.
QuestMapFrame.shown, QuestMapFrame.DetailsFrame.shown = true, true
QuestMapFrame_ShowQuestDetails(100)
check(not logPanel.shown, "solo: no panel")

group.kind, group.units = "party", { "party1", "party2", "party3" }
QuestMapFrame_ShowQuestDetails(100)
check(logPanel.shown and logPanel.rows[1].name.text == "Liala" and logPanel.rows[1].status.text == "On it",
	"party member on the quest")
check(logPanel.rows[2].status.text == "Not on it" and logPanel.rows[3].status.text == "Offline" and not logPanel.rows[4].name.shown,
	"...one who isn't, one offline, no empty rows")
check(logPanel.share.enabled == true and logPanel.h == 30 + 3 * 16 + 28, "Share button on, panel sized to fit")
Script(logPanel.share, "OnClick")
check(log.pushed[1] == 100, "Share offers the quest to the party")
QuestMapFrame_ShowQuestDetails(300)
check(logPanel.share.enabled == false, "quests that can't be shared: button off")

-- Someone picks the quest up: refreshes on the event (after a short wait).
questLog[3].onQuest = { party2 = true }
Fire("UNIT_QUEST_LOG_CHANGED", "party2")
check(logPanel.rows[2].status.text == "Not on it", "waits a moment (events come in bursts)...")
RunAfters()
check(logPanel.rows[2].status.text == "On it", "...then updates")

-- Share all: every shareable quest, one a second.
log.pushed = {}
Script(logPanel.shareAll, "OnClick")
check(#log.pushed == 1 and log.pushed[1] == 100 and lastPrint():find("sharing 2 quests", 1, true), "Share all starts at once")
TickAll(tickers)
TickAll(tickers)
check(#log.pushed == 2 and log.pushed[2] == 400, "...then one a second, skipping headers and unshareable quests")

-- Quest giver: a quest you're being offered.
questOffers[500] = { party2 = true }
questID = 500
QuestFrame.shown = true
Fire("QUEST_DETAIL")
RunAfters()
check(giverPanel.shown and giverPanel.rows[2].status.text == "On it" and not giverPanel.share,
	"quest giver: shows who already has the quest you're offered")

log.settings.STZXUI_QUESTS_PARTYSTATUS:SetValue(false)
check(not logPanel.shown and not giverPanel.shown, "can be switched off")
log.settings.STZXUI_QUESTS_PARTYSTATUS:SetValue(true)

group.kind = nil
SlashCmdList.STZXUI("shareall")
check(lastPrint():find("join a party", 1, true), "/stzx shareall needs a party")
QuestFrame.shown, questID, questLog, questOffers = false, 0, {}, {}
QuestMapFrame.shown = false
group.units = {}
for i = 1, 3 do units["party" .. i], unitState["party" .. i] = nil, nil end

---------------------------------------------------------------------------
-- 20. Runs: dungeon run history
---------------------------------------------------------------------------
StzxUIRunsDB = nil
unitState.player.xp, unitState.player.xpMax = 1000, 10000
money = 50000
StartGame(nil)
local Runs = StzxUI:GetModule("Runs")
check(Runs.enabled and Category("Runs") and StzxUI.movers.RunTimer, "Runs section, options page and a movable timer")
check(Runs.Current() == nil and not StzxUIRunTimer.shown, "outside: no run")

local start = now
instance = { name = "The Deadmines", kind = "party", id = 36 }
Fire("PLAYER_ENTERING_WORLD")
local run = Runs.Current()
check(run and run.name == "The Deadmines" and run.level == 18, "going in starts a run")
check(StzxUIRunTimer.shown and Runs.TimerText() == "The Deadmines  0:00", "run timer shows while inside")

now = now + 600
unitState.player.xp = 4000
Fire("PLAYER_XP_UPDATE", "player")
Fire("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
Fire("ENCOUNTER_END", 2, "Sneed", 1, 5, 0) -- a wipe
Fire("PLAYER_DEAD")
check(run.xp == 3000 and #run.bosses == 1 and run.deaths == 1, "XP, bosses killed (not wipes) and deaths counted")
check(Runs.TimerText() == "The Deadmines  10:00  1 boss", "timer shows time and bosses")

lootWindow = {
	{ link = "[Linen Cloth]", quality = 1 },
	{ link = "[Cruel Barb]", quality = 3 },
	{ link = "[Smelting Pants]", quality = 2 },
}
Fire("LOOT_READY")
Fire("LOOT_SLOT_CLEARED", 2)
Fire("LOOT_SLOT_CLEARED", 1)
Fire("LOOT_CLOSED")
check(#run.loot == 1 and run.loot[1] == "[Cruel Barb]", "loot you pick up, green and better")

-- A /reload inside carries the run on.
now = now + 60
Reload()
check(Runs.Current() == run or (Runs.Current() and Runs.Current().start == start), "/reload inside: same run")

money = 62345
Fire("PLAYER_MONEY")
now = now + 1500
TickAll(tickers) -- the game's "still inside" check, every 30 seconds
unitState.player.level, unitState.player.xp, unitState.player.xpMax = 19, 500, 11000
Fire("PLAYER_XP_UPDATE", "player")
-- Leave.
instance = nil
Fire("PLAYER_ENTERING_WORLD")
local done = Runs.History()[1]
check(Runs.Current() == nil and done and done.duration == 2160 and done.money == 12345,
	"leaving ends the run: 36 minutes, +1g 23s 45c")
check(done.xp == 3000 + 6000 + 500, "XP across a level-up")
local cols = Runs.Columns(done)
check(cols.time == "36:00" and cols.gold == "+1g 23s" and cols.xp == "9.5k" and cols.bosses == "1" and cols.loot == "1",
	"history row text")
check(not StzxUIRunTimer.shown, "timer hides outside")
check(Runs.Money(-4500) == "-45s" and Runs.Money(0) == "0" and Runs.Money(7) == "+7c", "money text")

-- Window.
SlashCmdList.STZXUI("runs")
check(StzxUIRunsWindow.shown and StzxUIRunsWindow.rows[1].cells.name.text == "The Deadmines"
	and not StzxUIRunsWindow.rows[2].shown and StzxUIRunsWindow.count.text == "1-1 of 1", "/stzx runs opens the history")

-- Raids can be left out; a logout inside and coming back much later is a new run.
Runs.db.raids = false
instance = { name = "Molten Core", kind = "raid", id = 409 }
Fire("PLAYER_ENTERING_WORLD")
check(Runs.Current() == nil, "raids off: not tracked")
Runs.db.raids = true
Fire("PLAYER_ENTERING_WORLD")
check(Runs.Current() and Runs.Current().name == "Molten Core", "raids on: tracked")
now = now + 3 * 3600
Reload()
check(#Runs.History() == 2 and Runs.Current().start == math.floor(now), "back hours later: old run closed, new one started")
check(Runs.History()[1].duration < 3600, "...ending when you were last seen inside")

-- Keep only so many.
Runs.db.keep = 3
for i = 1, 5 do
	instance = nil; Fire("PLAYER_ENTERING_WORLD")
	instance = { name = "Run " .. i, kind = "party", id = 100 + i }; Fire("PLAYER_ENTERING_WORLD")
end
instance = nil; Fire("PLAYER_ENTERING_WORLD")
check(#Runs.History() == 3 and Runs.History()[1].name == "Run 5", "history keeps the newest runs only")
Runs.db.keep = 50
StzxUIRunsWindow:Hide()
unitState.player.level, unitState.player.xp, unitState.player.xpMax = 18, nil, nil
money, lootWindow = 0, {}

---------------------------------------------------------------------------
-- 21. Social: recent mail names
---------------------------------------------------------------------------
StzxUISocialDB = { characters = { ["Sorchawyn Ashvale"] = { class = "WARLOCK" } } }
StartGame(nil)
local Mail = StzxUISocialDB and StzxUIMailNames
check(Mail and Mail.parent == SendMailFrame, "mail names panel on the Send Mail tab")
check(StzxUISocialDB.characters["Strikezx Kincrag"], "this character is noted for your others to mail")
check(log.settings.STZXUI_SOCIAL_MAILRECENT and log.settings.STZXUI_SOCIAL_MAILKEEP, "Mail options on the Social page")
SendMailFrame:Hide(); SendMailFrame:Show() -- open the Send Mail tab
check(Mail.shown and Mail.altsTitle.shown and not Mail.recentTitle.shown and Mail.buttons[1].text.text == "Sorchawyn Ashvale"
	and not Mail.buttons[2], "first time: just your other characters")

local function Send(name, ok)
	SendMailNameEditBox:SetText(name)
	SendMailFrame_SendMail()
	SendMailNameEditBox:SetText("") -- Blizzard clears the box after sending
	Fire(ok == false and "MAIL_FAILED" or "MAIL_SEND_SUCCESS")
end
Send("Liala Brightwood")
Send("Gorr")
Send("Nobody", false)
Send("liala brightwood ")
local names = {}
for i, b in ipairs(Mail.buttons) do if b.shown then names[i] = b.text.text end end
check(names[1] == "liala brightwood" and names[2] == "Gorr" and names[3] == "Sorchawyn Ashvale" and #names == 3,
	"newest first, no repeats, failed mail not kept, your characters below")
Mail.buttons[2]:Click()
check(SendMailNameEditBox.text == "Gorr" and SendMailSubjectEditBox.focused, "click a name: fills the To box")
Mail.buttons[2]:Click("RightButton")
check(Mail.buttons[2].text.text == "Sorchawyn Ashvale" and #StzxUISocialDB.recentMail == 1, "right-click forgets a recent name")
Mail.buttons[2]:Click("RightButton")
check(StzxUISocialDB.characters["Sorchawyn Ashvale"], "...but never your own characters")

StzxUI:GetModule("Social").db.mailKeep = 5
for i = 1, 8 do Send("Friend" .. i) end
check(#StzxUISocialDB.recentMail == 5 and StzxUISocialDB.recentMail[1] == "Friend8", "keeps the newest few")
log.settings.STZXUI_SOCIAL_MAILRECENT:SetValue(false)
check(not Mail.shown, "can be switched off")
log.settings.STZXUI_SOCIAL_MAILRECENT:SetValue(true)

-- Mail window loading later than StzxUI.
mailLoaded = false
Reload()
check(not StzxUIMailNames or StzxUIMailNames.parent ~= SendMailFrame, "no mail window yet: waits")
mailLoaded = true
MailFrame = NewFrame("Frame", "MailFrame")
SendMailFrame = NewFrame("Frame", "SendMailFrame", MailFrame)
SendMailNameEditBox = NewFrame("EditBox", "SendMailNameEditBox", SendMailFrame)
function SendMailFrame_SendMail() end
Fire("ADDON_LOADED", "Blizzard_MailFrame")
check(StzxUIMailNames and StzxUIMailNames.parent == SendMailFrame, "...and joins it when it loads")
do
	local edges = 0
	for _, t in ipairs(StzxUIMailNames.childList or {}) do
		if t.colour and t.colour[1] == StzxUI.ACCENT.r and t.colour[4] == 1 then edges = edges + 1 end
	end
	check(edges >= 4 and StzxUIMailNames.altsTitle.rule, "...in StzxUI's box: accent edges all round, a line under each heading")
end
StzxUISocialDB = nil

---------------------------------------------------------------------------
-- 22. Fishing: lure timer and catch log
---------------------------------------------------------------------------
StzxUIFishingDB = nil
StartGame(nil)
local Fish = StzxUI:GetModule("Fishing")
local readout = StzxUIFishing
check(Fish.enabled and Category("Helpers") and StzxUI.movers.Fishing, "Fishing section, options page and a mover")
check(not readout.shown, "no pole: no readout")
fishing.pole = true
Fire("PLAYER_EQUIPMENT_CHANGED")
check(readout.shown and readout.text.text == "No lure", "pole in hand: 'No lure'")
fishing.lureMS = 272000
Fire("UNIT_INVENTORY_CHANGED", "player")
check(readout.text.text == "Lure 4:32", "lure time left")
fishing.lureMS = 25000
TickAll(tickers)
check(readout.text.text == "Lure 0:25" and readout.text.color and readout.text.color[1] == 1 and readout.text.color[2] == 0.3,
	"last 30 seconds: red")
fishing.lureMS = nil
TickAll(tickers)
check(readout.text.text == "No lure" and #log.sounds == 1, "lure ran out: a chime")
TickAll(tickers)
check(#log.sounds == 1, "...only once")

-- Catches.
fishing.fishingLoot = true
lootWindow = { { link = "[Raw Brilliant Smallfish]", quality = 1 }, { link = "[Sealed Crate]", quality = 1 } }
Fire("LOOT_READY")
lootWindow = { { link = "[Raw Brilliant Smallfish]", quality = 1 } }
Fire("LOOT_READY")
fishing.fishingLoot = false
lootWindow = { { link = "[Linen Cloth]", quality = 1 } }
Fire("LOOT_READY")
local list, total = Fish.Catches()
check(total == 3 and list[1].name == "Raw Brilliant Smallfish" and list[1].count == 2 and list[1].percent == 67,
	"fishing loot counted per zone (other loot isn't)")
check(readout.text.text == "No lure  3 caught here", "readout shows catches here")
SlashCmdList.STZXUI("fishing")
check(lastPrint():find("Sealed Crate", 1, true), "/stzx fishing lists them")
fishing.zone = "Westfall"
Fire("ZONE_CHANGED_NEW_AREA")
check(readout.text.text == "No lure" and select(2, Fish.Catches()) == 0, "each zone has its own log")
do -- Easy cast: double right-click the world casts Fishing (out of combat, pole in hand).
	extra.known = { [7620] = true }
	log.binding, GameTooltip.shown = nil, false
	Script(WorldFrame, "OnMouseDown", "RightButton")
	check(log.binding == nil, "easy cast: one right-click does nothing extra")
	now = now + 0.2
	Script(WorldFrame, "OnMouseDown", "RightButton")
	check(log.binding and log.binding.key == "BUTTON2" and log.binding.name == "StzxUIFishingCast"
		and StzxUIFishingCast:GetAttribute("spell") == 7620, "...a double right-click casts Fishing")
	check(StzxUIFishingCast:GetAttribute("useOnKeyDown") == false, "...casting on the release, whatever \"cast on key down\" says")
	Script(StzxUIFishingCast, "PostClick", "RightButton", true)
	check(log.binding ~= nil, "...still ours while the button is held down")
	Script(StzxUIFishingCast, "PostClick", "RightButton", false)
	check(log.binding == nil, "...and right-click is back to normal once it's let go")
	-- A fight starts while right-click is still ours: given back before the lockdown.
	now = now + 1
	Script(WorldFrame, "OnMouseDown", "RightButton"); now = now + 0.2; Script(WorldFrame, "OnMouseDown", "RightButton")
	check(log.binding ~= nil, "(bound again)")
	Fire("PLAYER_REGEN_DISABLED")
	check(log.binding == nil, "...a fight starting gives right-click back to the camera straight away")
	now = now + 1
	GameTooltip.shown = true
	Script(WorldFrame, "OnMouseDown", "RightButton"); now = now + 0.2; Script(WorldFrame, "OnMouseDown", "RightButton")
	check(log.binding == nil, "...not over the bobber (its tooltip is showing): that click loots it")
	GameTooltip.shown = false
	now = now + 1
	inCombat = true
	Script(WorldFrame, "OnMouseDown", "RightButton"); now = now + 0.2; Script(WorldFrame, "OnMouseDown", "RightButton")
	inCombat = false
	check(log.binding == nil, "...not in a fight")
	-- Auto lure: no lure on the pole and some in the bags: the double-click puts one on first.
	local savedSkills, savedItems = extra.skills, extra.items
	extra.skills = { { skillLineID = 356, skillLineDisplayName = "Fishing", skillLineRank = 75, rank = 75 } }
	extra.items = { [6529] = 4, [6530] = 2, [6532] = 5 } -- Shiny Bauble, Nightcrawlers, Bright Baubles (needs 100)
	Fire("UNIT_INVENTORY_CHANGED", "player")
	check(readout.text.text:find("No lure (Nightcrawlers next)", 1, true), "auto lure: the readout says which lure goes on next")
	now = now + 1
	Script(WorldFrame, "OnMouseDown", "RightButton"); now = now + 0.2; Script(WorldFrame, "OnMouseDown", "RightButton")
	check(log.binding and StzxUIFishingCast:GetAttribute("type") == "macro"
		and StzxUIFishingCast:GetAttribute("macrotext") == "/use item:6530\n/use 16",
		"...the double right-click puts on the best lure your skill allows (Nightcrawlers, not Bright Baubles)")
	Script(StzxUIFishingCast, "PostClick", "RightButton", false)
	log.settings.STZXUI_FISHING_LURECHOICE:SetValue("WEAKEST")
	check(Fish.PickLure().id == 6529, "...or the weakest first, to save the good ones")
	log.settings.STZXUI_FISHING_LURECHOICE:SetValue("BEST")
	fishing.lureMS = 600000
	now = now + 1
	Script(WorldFrame, "OnMouseDown", "RightButton"); now = now + 0.2; Script(WorldFrame, "OnMouseDown", "RightButton")
	check(StzxUIFishingCast:GetAttribute("type") == "spell", "...with a lure on, it casts")
	Script(StzxUIFishingCast, "PostClick", "RightButton", false)
	-- The lure ran out, but the last try was moments ago and didn't take: cast anyway.
	fishing.lureMS = nil
	now = now + 1
	Script(WorldFrame, "OnMouseDown", "RightButton"); now = now + 0.2; Script(WorldFrame, "OnMouseDown", "RightButton")
	check(StzxUIFishingCast:GetAttribute("type") == "spell",
		"...if putting a lure on didn't take, the next double right-click casts instead of trying again")
	Script(StzxUIFishingCast, "PostClick", "RightButton", false)
	now = now + 30
	Script(WorldFrame, "OnMouseDown", "RightButton"); now = now + 0.2; Script(WorldFrame, "OnMouseDown", "RightButton")
	check(StzxUIFishingCast:GetAttribute("type") == "macro", "...and tries the lure again a little later")
	Script(StzxUIFishingCast, "PostClick", "RightButton", false)
	-- Only lures your skill can't use yet: it casts.
	now = now + 30
	extra.items = { [6532] = 5 }
	Script(WorldFrame, "OnMouseDown", "RightButton"); now = now + 0.2; Script(WorldFrame, "OnMouseDown", "RightButton")
	check(StzxUIFishingCast:GetAttribute("type") == "spell", "...with only lures you can't use yet, it casts")
	Script(StzxUIFishingCast, "PostClick", "RightButton", false)
	-- No lures at all: it casts.
	extra.items = {}
	now = now + 30
	Script(WorldFrame, "OnMouseDown", "RightButton"); now = now + 0.2; Script(WorldFrame, "OnMouseDown", "RightButton")
	check(StzxUIFishingCast:GetAttribute("type") == "spell" and StzxUIFishingCast:GetAttribute("spell") == 7620,
		"...and with no lures at all, it casts")
	extra.items = { [6529] = 4, [6530] = 2, [6532] = 5 }
	fishing.lureMS = 600000
	Script(StzxUIFishingCast, "PostClick", "RightButton", false)
	fishing.lureMS = nil
	log.settings.STZXUI_FISHING_AUTOLURE:SetValue(false)
	now = now + 1
	Script(WorldFrame, "OnMouseDown", "RightButton"); now = now + 0.2; Script(WorldFrame, "OnMouseDown", "RightButton")
	check(StzxUIFishingCast:GetAttribute("type") == "spell", "...auto lure has its own switch")
	Script(StzxUIFishingCast, "PostClick", "RightButton", false)
	log.settings.STZXUI_FISHING_AUTOLURE:SetValue(true)
	local box = Fish.TackleBox()
	check(#box == 3 and box[3].lure.name == "Bright Baubles" and not box[3].usable and box[1].count == 4,
		"tackle box: the lures you carry, how many, and which you can use yet")
	SlashCmdList.STZXUI("fishing")
	local said = table.concat(log.prints, " ")
	check(said:find("Bright Baubles x5 (can't use yet)", 1, true), "...listed by /stzx fishing too")
	extra.skills, extra.items = savedSkills, savedItems
	extra.known = nil
end
fishing.pole = false
Fire("PLAYER_EQUIPMENT_CHANGED")
check(not readout.shown, "pole put away: readout hides")
now = now + 1
Script(WorldFrame, "OnMouseDown", "RightButton"); now = now + 0.2; Script(WorldFrame, "OnMouseDown", "RightButton")
check(log.binding == nil, "no pole: right-clicks are left alone")
Reload()
check(select(2, Fish.Catches("Elwynn Forest")) == 3, "the log is kept")
fishing.zone, lootWindow, StzxUIFishingDB = "Elwynn Forest", {}, nil

---------------------------------------------------------------------------
-- 23. Test frames
---------------------------------------------------------------------------
StartGame(nil)
local PH2, RH2 = StzxUIPartyHeader, StzxUIRaidHeader
check(StzxUI.testModes.groups and not StzxUI.testMode, "party and raid register test frames; off to start")
SlashCmdList.STZXUI("test")
check(StzxUI.testMode and PH2.preview.shown and RH2.preview.shown, "/stzx test shows pretend party and raid")
local PC, RC = PH2.preview.cells, RH2.preview.cells
check(#PC == 5 and #RC == 40 and PH2.preview.parent == StzxUIPartyFrames, "5 party cells and 40 raid cells, inside the movable boxes")
check(PC[1].nameText.text == "Strikezx" and PC[1].healthText.text == "100%", "you first, at full health")
check(PC[2].leader.shown and PC[2].highlight.shown and PC[2].debuffs[1].shown and PC[2].debuffs[2].count.text == 3,
	"a leader, your target and debuffs with stacks")
check(PC[3].healthText.text == "Dead" and PC[5].healthText.text == "Offline" and PC[4].art.alpha == 0.4,
	"dead, offline and out of range")
check(PC[2].points[1].point == "TOPLEFT" and PC[2].points[1].y == -42, "laid out like the real party (36 high, 6 apart, growing down)")
check(RC[6].points[1].x == 75 and RC[6].points[1].y == 0 and RC[2].points[1].y == -41, "raid: one column per group")
check(RC[1].marker.markerIndex == 8 and RC[7].healthText.text == "Dead", "raid markers and the rest")
check(PH2.alpha == 0, "real frames step aside while testing")

local partyDB2 = StzxUIDB.profiles.Default.modules.GroupFrames.party
partyDB2.healthText = "BOTH"
log.settings.STZXUI_GROUPPARTY_WIDTH:SetValue(120)
check(PC[2].w == 120 and PC[2].healthText.text:find(" | ", 1, true), "settings show on the test frames straight away")
log.settings.STZXUI_GROUPPARTY_SHOWPLAYER:SetValue(false)
check(not PC[5].shown and PC[1].nameText.text ~= "Strikezx", "without yourself: four members")
log.settings.STZXUI_GROUPPARTY_SHOWPLAYER:SetValue(true)
partyDB2.healthText = "PERCENT"

SlashCmdList.STZXUI("test")
check(not StzxUI.testMode and not PH2.preview.shown and PH2.alpha == 1, "/stzx test again hides them")

-- From the move mode toolbar.
StzxUI:EnterMoveMode()
local tb = StzxUIMoveToolbar
check(tb.test.shown, "toolbar has a Test frames switch")
tb.test:SetChecked(true)
Script(tb.test, "OnClick")
check(StzxUI.testMode and RH2.preview.shown, "switch shows the test frames")
StzxUI:ExitMoveMode()
check(not StzxUI.testMode, "...and they go when move mode closes")

-- Combat.
SlashCmdList.STZXUI("test")
Fire("PLAYER_REGEN_DISABLED")
check(not StzxUI.testMode and not RH2.preview.shown and RH2.alpha == 1, "hidden as combat starts")
inCombat = true
SlashCmdList.STZXUI("test")
check(not StzxUI.testMode and lastPrint():find("combat", 1, true), "not in combat")
inCombat = false
check(Button("Party & Raid", "Test frames"), "button on the Party & Raid page")

log.settings.STZXUI_SECTION_GROUPFRAMES:SetValue(false)
log.settings.STZXUI_SECTION_NAMEPLATES:SetValue(false)
log.settings.STZXUI_SECTION_THREATMETER:SetValue(false)
log.settings.STZXUI_SECTION_FLIGHTTIMER:SetValue(false)
log.settings.STZXUI_SECTION_SWINGTIMER:SetValue(false)
Reload()
SlashCmdList.STZXUI("test")
check(lastPrint():find("nothing has test frames", 1, true), "Party & Raid off: says so")
StzxUI:EnterMoveMode()
check(not StzxUIMoveToolbar.test.shown, "...and no switch on the toolbar")
StzxUI:ExitMoveMode()
log.settings.STZXUI_SECTION_GROUPFRAMES:SetValue(true)
log.settings.STZXUI_SECTION_NAMEPLATES:SetValue(true)
log.settings.STZXUI_SECTION_THREATMETER:SetValue(true)
log.settings.STZXUI_SECTION_FLIGHTTIMER:SetValue(true)
log.settings.STZXUI_SECTION_SWINGTIMER:SetValue(true)
Reload()

---------------------------------------------------------------------------
-- 24. Action bars: restyled Blizzard buttons
---------------------------------------------------------------------------
StartGame(nil)
local AB = StzxUI:GetModule("ActionBars")
local b1, b2, b3, pet = ActionButton1, ActionButton2, ActionButton3, PetActionButton1
check(AB.enabled and Category("Bars, Map & Bags") and #AB.Buttons() == 13, "Action Bars section restyles every bar's buttons")
check(b1.NormalTexture.alpha == 0 and not b1.SlotArt.shown and b1.icon.removedMask == b1.IconMask
	and b1.icon.texCoord[1] == 0.08, "Blizzard's rounded art gone; square, cropped icon")
check(b1.icon.points[1].x == 1 and b1.PushedTexture.colour[4] == 0.35 and b1.CheckedTexture.colour[1] == StzxUI.ACCENT.r,
	"icon inside a 1-pixel border; pressed and active in StzxUI colours")
local function BorderOf(button)
	for _, f in ipairs(frames) do
		if f.parent == button and f.kind == "Texture" and f.allPointsOf == button and f.colour and f.colour[4] == 1 then return f end
	end
end
check(BorderOf(b1) and BorderOf(b1).colour[1] == 0, "black 1-pixel border by default")
log.settings.STZXUI_ACTIONBARS_BORDERCOLOUR:SetValue("ACCENT")
check(BorderOf(b1).colour[1] == StzxUI.ACCENT.r and BorderOf(pet).colour[3] == StzxUI.ACCENT.b,
	"or the StzxUI accent colour, on every bar")
log.settings.STZXUI_ACTIONBARS_BORDERCOLOUR:SetValue("BLACK")
check(BorderOf(b1).colour[1] == 0, "...and back to black")
b1:UpdateButtonArt() -- Blizzard redraws its art (e.g. after an Edit Mode change)
check(b1.NormalTexture.alpha == 0 and not b1.SlotArt.shown, "...and it stays gone after Blizzard redraws")

check(b1.HotKey.text == "1" and b2.HotKey.text == "SM4" and b3.HotKey.text == "CSN5", "short keybinds")
check(AB.ShortKey("Mouse Wheel Up") == "WU" and AB.ShortKey("ALT-Spacebar") == "ASpc" and AB.ShortKey(RANGE_INDICATOR) == RANGE_INDICATOR,
	"short keybind names")
bindings.ActionButton1 = "CTRL-Mouse Button 5"
b1:UpdateHotkeys()
check(b1.HotKey.text == "CM5" and b1.HotKey.points[1].x == -2 and b1.HotKey.font.size == 11, "rebinding: shortened and placed again")
check(b1.Count.font.size == 13 and b1.cooldown.countdownText.font.size == 16 and pet.HotKey.font.size == 7,
	"text sized to the button (pet buttons smaller)")

-- Out of range: whole icon red, back to Blizzard's colours after.
ActionButton_UpdateRangeIndicator(b1, true, false)
check(b1.icon.vertex[1] == 0.90 and b1.icon.vertex[2] == 0.25, "out of range: red icon")
b1:UpdateUsable() -- Blizzard re-colours (e.g. mana changed)
check(b1.icon.vertex[1] == 0.90, "...stays red through Blizzard's usable updates")
usable[1] = "mana"
ActionButton_UpdateRangeIndicator(b1, true, true)
check(b1.icon.vertex[1] == 0.5 and b1.icon.vertex[3] == 1, "back in range: Blizzard's out-of-mana blue")
ActionButton_UpdateRangeIndicator(b1, false, false)
check(b1.icon.vertex[1] == 0.5, "no range check (no target): not red")

-- Options.
ActionButton_UpdateRangeIndicator(b2, true, false)
log.settings.STZXUI_ACTIONBARS_RANGETINT:SetValue(false)
check(b2.icon.vertex[1] == 1, "range tint can be switched off")
log.settings.STZXUI_ACTIONBARS_RANGETINT:SetValue(true)
check(b2.icon.vertex[1] == 0.90, "...and on again")
log.settings.STZXUI_ACTIONBARS_SHOWKEYBINDS:SetValue(false)
log.settings.STZXUI_ACTIONBARS_SHOWMACRONAMES:SetValue(false)
check(b1.HotKey.alpha == 0 and b1.Name.alpha == 0, "keybinds and macro names can be hidden")
b1:UpdateHotkeys()
check(b1.HotKey.alpha == 0, "...and stay hidden after Blizzard redraws them")
log.settings.STZXUI_ACTIONBARS_SHOWKEYBINDS:SetValue(true)
log.settings.STZXUI_ACTIONBARS_SHOWMACRONAMES:SetValue(true)
log.settings.STZXUI_ACTIONBARS_TEXTSIZE:SetValue(14)
log.settings.STZXUI_ACTIONBARS_COOLDOWNSIZE:SetValue(20)
check(b1.HotKey.font.size == 14 and b1.Count.font.size == 16 and b1.cooldown.countdownText.font.size == 20, "text sizes")
usable[1] = nil

-- Login in combat: waits.
inCombat = true
Reload()
check(ActionButton1.NormalTexture.alpha == 1, "in combat: waits")
inCombat = false
Fire("PLAYER_REGEN_ENABLED")
check(ActionButton1.NormalTexture.alpha == 0, "...restyles once combat ends")

---------------------------------------------------------------------------
-- 25. Nameplates
---------------------------------------------------------------------------
-- Blizzard's plate for a unit: the plate, its UnitFrame and some children.
local function BlizzardPlate(unit, opts)
	opts = opts or {}
	local np = NewFrame("Frame", nil, UIParent)
	np.namePlateUnitToken = unit
	np.forbiddenPlate = opts.forbidden
	local uf = NewFrame("Button", nil, np)
	np.UnitFrame = uf
	uf.healthBar = NewFrame("StatusBar", nil, uf)
	uf.castBar = NewFrame("StatusBar", nil, uf)
	uf.WidgetContainer = NewFrame("Frame", nil, uf)
	uf.SoftTargetFrame = NewFrame("Frame", nil, uf)
	uf.AurasFrame = NewFrame("Frame", nil, uf)
	uf.locked = NewFrame("Frame", nil, uf)
	uf.locked.protected = true
	nameplates[unit] = np
	return np
end

local np1 = BlizzardPlate("nameplate1")
units.nameplate1 = { name = "Defias Pillager" }
unitState.nameplate1 = { hp = 300, hpMax = 400, reaction = 2, level = 18, attackable = true }
StartGame(nil)
local NP = StzxUI:GetModule("Nameplates")
check(NP.enabled and Category("Nameplates"), "Nameplates section and options page")
local function PlateOf(np) for _, f in ipairs(frames) do if f.parent == np and f.health then return f end end end
local p1 = PlateOf(np1)
check(p1 and p1.shown and p1.unit == "nameplate1", "plates already on screen after a /reload get styled")
check(np1.UnitFrame.alpha == 0 and np1.UnitFrame.healthBar.parent ~= np1.UnitFrame, "Blizzard's plate invisible, its parts tucked away")
check(np1.UnitFrame.WidgetContainer.parent == np1.UnitFrame and np1.UnitFrame.SoftTargetFrame.parent == np1.UnitFrame
	and np1.UnitFrame.locked.parent == np1.UnitFrame, "...but widgets, the soft-target icon and protected parts stay")
check(p1.name.text == "Defias Pillager" and p1.level.text == "18" and p1.healthText.text == "75%"
	and p1.health.colour[1] == 0.85, "name, level, health percent, hostile red")
check(p1.w == 130 and p1.health.h == 10, "default size")

-- New plates come and go.
local np2 = BlizzardPlate("nameplate2")
units.nameplate2 = { name = "Defias Conjurer" }
unitState.nameplate2 = { hp = 100, hpMax = 100, reaction = 2, level = 19, classification = "elite", attackable = true }
Fire("NAME_PLATE_UNIT_ADDED", "nameplate2")
local p2 = PlateOf(np2)
check(p2 and p2.shown and p2.level.text == "19+", "new plate; elites get a +")
Fire("NAME_PLATE_UNIT_REMOVED", "nameplate2")
check(not p2.shown, "plate gone with its unit")
Fire("NAME_PLATE_UNIT_ADDED", "nameplate2")
check(PlateOf(np2) == p2 and p2.shown, "the same Blizzard plate reuses its StzxUI plate")

-- Forbidden plates and your own resource bar are left alone.
local np3 = BlizzardPlate("nameplate3", { forbidden = true })
Fire("NAME_PLATE_UNIT_ADDED", "nameplate3")
check(not PlateOf(np3) and np3.UnitFrame.alpha == nil, "forbidden plates (friendly players in dungeons) keep Blizzard's look")
local np4 = BlizzardPlate("nameplate4")
units.nameplate4 = { name = "Strikezx", isSelf = true }
unitState.nameplate4 = { hp = 1, hpMax = 1 }
Fire("NAME_PLATE_UNIT_ADDED", "nameplate4")
check(not PlateOf(np4) and np4.UnitFrame.alpha ~= 0, "your personal resource bar stays Blizzard's")

-- Objects (a fallen log) and friendly units.
do
	local npObj = BlizzardPlate("nameplate5")
	units.nameplate5 = { name = "Fallen Log" }
	unitState.nameplate5 = { hp = 0, hpMax = 0, level = 0, object = true }
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate5")
	local pObj = PlateOf(npObj)
	check(pObj and not pObj.shown, "objects (logs, chairs, quest items): no plate by default")
	log.settings.STZXUI_NAMEPLATES_OBJECTS:SetValue("NAME")
	check(pObj.shown and pObj.name.text == "Fallen Log" and not pObj.health.shown and not pObj.level.shown,
		"...or name only")
	log.settings.STZXUI_NAMEPLATES_OBJECTS:SetValue("HIDE")
	check(not pObj.shown, "...back to no plate")
	Fire("NAME_PLATE_UNIT_REMOVED", "nameplate5")
	local npFriend = BlizzardPlate("nameplate6")
	units.nameplate6 = { name = "Guard Thomas" }
	unitState.nameplate6 = { hp = 100, hpMax = 100, reaction = 5, level = 30, friendly = true }
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate6")
	local pFriend = PlateOf(npFriend)
	check(pFriend.shown and not pFriend.health.shown and pFriend.name.color[2] == 1 and pFriend.name.color[1] < 1,
		"friendly NPC: just the name, in green")
	local npPal = BlizzardPlate("nameplate7")
	units.nameplate7 = { name = "Gorvak Ironhand", isPlayer = true }
	unitState.nameplate7 = { hp = 100, hpMax = 100, reaction = 5, level = 20, friendly = true, class = "SHAMAN" }
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate7")
	local pPal = PlateOf(npPal)
	check(not pPal.health.shown and pPal.name.color[3] == 0.87, "friendly player: just the name, in class colour")
	log.settings.STZXUI_NAMEPLATES_FRIENDLYNAMEONLY:SetValue(false)
	check(pFriend.health.shown and pFriend.name.color[1] == 1, "option off: full friendly plates again")
	log.settings.STZXUI_NAMEPLATES_FRIENDLYNAMEONLY:SetValue(true)
	unitState.nameplate7.friendly = false -- flagged for PvP: now an enemy
	Fire("UNIT_FACTION", "nameplate7")
	check(pPal.health.shown, "a player turning hostile gets the full plate")
	check(not p1.nameOnly and p1.health.shown, "enemies keep the full plate")
	Fire("NAME_PLATE_UNIT_REMOVED", "nameplate6")
	Fire("NAME_PLATE_UNIT_REMOVED", "nameplate7")
end

-- Health and target.
unitState.nameplate1.hp = 100
Fire("UNIT_HEALTH", "nameplate1")
check(p1.healthText.text == "25%", "health updates")
unitState.target = unitState.nameplate1
Fire("PLAYER_TARGET_CHANGED")
check(p1.target.shown and p1.alpha == 1 and not p2.target.shown and p2.alpha == 0.7,
	"target outlined; other plates faded to 70%")
unitState.target = nil
Fire("PLAYER_TARGET_CHANGED")
check(not p1.target.shown and p2.alpha == 1, "no target: nothing faded")

-- Aggro.
unitState.nameplate2.tanking = true
Fire("UNIT_THREAT_SITUATION_UPDATE", "nameplate2")
check(p2.aggro.shown and not p1.aggro.shown, "red edge when a mob is attacking you")
unitState.nameplate2.tanking = SECRET
Fire("UNIT_THREAT_SITUATION_UPDATE", "nameplate2")
check(p2.aggro.shown and p2.aggro.alpha == "secret", "secret threat: shown by the game, not compared")

-- Casts.
casting.nameplate2 = { name = "Fireball", texture = 135812, startMS = now * 1000, endMS = (now + 3) * 1000, castID = "n1", notInterruptible = false }
Fire("UNIT_SPELLCAST_START", "nameplate2")
check(p2.cast.shown and p2.castText.text == "Fireball" and p2.cast.barTexture.vertex[1] == 0.95 and p2.shield.alpha == 0,
	"cast you can interrupt: yellow, no shield")
casting.nameplate2.notInterruptible = true
Fire("UNIT_SPELLCAST_NOT_INTERRUPTIBLE", "nameplate2")
check(p2.cast.barTexture.vertex[1] == 0.55 and p2.shield.alpha == 1, "can't interrupt: grey with a shield")
casting.nameplate2 = { name = SECRET, texture = SECRET, startMS = SECRET, endMS = SECRET, castID = SECRET, notInterruptible = SECRET }
Fire("UNIT_SPELLCAST_START", "nameplate2")
check(p2.cast.shown and p2.castText.text == SECRET_TEXT and p2.cast.barTexture.vertex == "secret" and p2.shield.alpha == "secret",
	"secret cast in combat: shown and coloured by the game")
casting.nameplate2 = nil
Fire("UNIT_SPELLCAST_INTERRUPTED", "nameplate2")
check(p2.castText.text == "Interrupted" and p2.cast.shown, "interrupted: says so...")
RunAfters()
check(not p2.cast.shown, "...then goes")

-- Your debuffs. By default: Blizzard's own debuff row (the game lets
-- Blizzard's code read auras in a fight; it refuses addons).
auraState.nameplate1 = {
	{ auraInstanceID = 41, icon = 136207, duration = 18, expirationTime = now + 9, applications = 0, harmful = true, mine = true },
	{ auraInstanceID = 42, icon = 136208, duration = 18, expirationTime = now + 9, applications = 0, harmful = true, mine = false },
}
local blizzAuras = np1.UnitFrame.AurasFrame
check(blizzAuras.parent == np1.UnitFrame and blizzAuras.ignoreParentAlpha == true,
	"Blizzard's debuff row stays, visible above the invisible Blizzard plate")
local auraAsks = 0
local realGetCount = C_UnitAuras.GetUnitAuras
C_UnitAuras.GetUnitAuras = function(...) auraAsks = auraAsks + 1 return realGetCount(...) end
Fire("UNIT_AURA", "nameplate1")
check(auraAsks == 0 and not p1.debuffs[1].shown, "...and StzxUI doesn't ask the game itself (it would be refused in a fight)")
C_UnitAuras.GetUnitAuras = realGetCount
-- Blizzard makes a debuff icon (copying its mixin, as the game does) and fills it in.
local item = NewFrame("Frame", nil, blizzAuras)
for k, v in pairs(NamePlateAuraItemMixin) do item[k] = v end
item:SetSize(20, 20)
item.Icon = item:CreateTexture()
item.Icon.masks = { item:CreateMaskTexture() }
local ring = item:CreateTexture()
ring.atlas = "UI-HUD-CoolDownManager-IconOverlay"
item.Cooldown = NewFrame("Cooldown", nil, item)
item.CountFrame = NewFrame("Frame", nil, item)
item.CountFrame.Count = item.CountFrame:CreateFontString()
item:SetAura({ icon = 136207 })
local edgeFound
for _, f in ipairs(frames) do if f.parent == item and f.kind == "Texture" and f.allPointsOf == item and f.colour then edgeFound = f end end
check(item.Icon.texture == 136207 and #item.Icon.masks == 0 and item.Icon.texCoord[1] == 0.08 and ring.alpha == 0
	and edgeFound and edgeFound.colour[1] == 0, "Blizzard's icons restyled: square, cropped, thin black edge, no ring")
check(item.CountFrame.Count.font.size == 8.4 and item.Cooldown.countdownText.font.size == 9,
	"...with numbers sized to the icon")
-- StzxUI's own icons instead (out of combat only).
log.settings.STZXUI_NAMEPLATES_DEBUFFSOURCE:SetValue("STZXUI")
check(blizzAuras.ignoreParentAlpha == false, "StzxUI icons chosen: Blizzard's row hidden with its plate")
Fire("UNIT_AURA", "nameplate1")
check(p1.debuffs[1].shown and p1.debuffs[1].auraInstanceID == 41 and not p1.debuffs[2].shown, "only your debuffs")
check(p1.debuffs[1].mouseEnabled == false, "debuff icons never block clicking the plate")
-- If the game refuses a sorted list (it might, for addons in combat), ask unsorted.
local realGet = C_UnitAuras.GetUnitAuras
C_UnitAuras.GetUnitAuras = function(unit, filter, maxCount, sortRule)
	if sortRule ~= nil then error("sorting secret auras not allowed") end
	return realGet(unit, filter, maxCount)
end
p1.debuffs[1]:Hide()
Fire("UNIT_AURA", "nameplate1")
check(p1.debuffs[1].shown and p1.debuffs[1].auraInstanceID == 41, "debuffs still shown when a sorted list is refused")
log.prints = {}
SlashCmdList.STZXUI("auras")
local said = table.concat(log.prints, "\n")
check(said:find("nameplate1: 1 of your debuffs, 2 in all, 1 icons shown") and said:find("you: 0 of your debuffs", 1, true),
	"/stzx auras says what the game reports for each unit")
C_UnitAuras.GetUnitAuras = function(unit, filter, maxCount)
	if unit:find("^nameplate") then error("GetUnitAuras(): Auras cannot be accessed when secret while tainted by 'StzxUI'") end
	return realGet(unit, filter, maxCount)
end
log.prints = {}
SlashCmdList.STZXUI("auras")
said = table.concat(log.prints, "\n")
check(said:find("nameplate1: refused (", 1, true) and said:find("Auras cannot be accessed when secret while tainted", 1, true)
	and said:find("you: 0 of your debuffs", 1, true), "...and which units it refuses")
C_UnitAuras.GetUnitAuras = realGet
-- Blizzard's shared code makes its plate visible again (range/status update in combat).
np1.UnitFrame:SetAlpha(1)
check(np1.UnitFrame.alpha == 0, "Blizzard's plate goes straight back to invisible (no second, bigger name)")
check(p1.name.font.size == 14 and p1.debuffs[1].points[1].y == 20, "a bigger name by default, debuffs above it")
log.settings.STZXUI_NAMEPLATES_NAMESIZE:SetValue(20)
check(p1.name.font.size == 20 and p1.level.font.size == 17 and p1.debuffs[1].points[1].y == 26,
	"name size: name and level grow, debuffs move up to stay clear")
log.settings.STZXUI_NAMEPLATES_NAMESIZE:SetValue(14)

-- Options.
log.settings.STZXUI_NAMEPLATES_WIDTH:SetValue(160)
log.settings.STZXUI_NAMEPLATES_HEALTHTEXT:SetValue("NONE")
check(p1.w == 160 and p1.healthText.text == "", "size and health text options")
log.settings.STZXUI_NAMEPLATES_DEBUFFS:SetValue(false)
check(not p1.debuffs[1].shown, "debuffs can be switched off")

-- Test plates.
SlashCmdList.STZXUI("test")
local th = StzxUINameplateTest
check(th and th.shown and #th.plates == 3 and th.plates[1].target.shown and th.plates[3].shield.alpha == 1
	and th.plates[2].aggro.shown, "test plates: target, a cast you can interrupt (with aggro) and one you can't")
SlashCmdList.STZXUI("test")
check(not th.shown, "...hidden again")
nameplates, auraState.nameplate1 = {}, nil
for i = 1, 4 do units["nameplate" .. i], unitState["nameplate" .. i] = nil, nil end

-- The aura rows the game fills in (Blizzard's 12.1 aura containers). A fake
-- container records what StzxUI asks of it; like the real one, each group
-- makes 10 blank buttons up front and has StzxUI dress them. Shared by the
-- nameplate tests here and the unit / group frame tests further down.
FakeAuras = { made = {}, failNext = false } -- global: the file is at Lua's 200-local limit
function FakeAuras.Container(parent)
	if FakeAuras.failNext then FakeAuras.failNext = false error("no aura containers today") end
	local c = NewFrame("Frame", nil, parent)
	c.groups, c.order, c.enabled, c.refreshes = {}, {}, true, 0
	function c:SetEnabled(on) self.enabled = on end
	function c:SetUnit(u) self.unitToken = u end
	function c:UpdateAllAuras() self.refreshes = self.refreshes + 1 end
	function c:SetFlowLayoutAnchorPoint(a) self.flowAnchor = a end
	function c:SetFlowLayoutGrowthDirection(h, v) self.growth = { h, v } end
	function c:SetFlowLayoutMaximumLineSize(n) self.lineSize = n end
	function c:AddAuraGroup(key, filter, opts)
		local g = { filter = filter, max = opts.maxFrameCount, enabled = true, layout = opts.layout, buttons = {} }
		for i = 1, 10 do
			local b = NewFrame("Button", nil, c)
			b.mouseEnabled = true
			for _, m in ipairs({ "SetIcon", "SetDurationCooldown", "SetDurationText", "SetApplicationCount" }) do
				b[m] = function(self, obj) self.given = self.given or {}; self.given[m] = obj end
			end
			function b:AddDispelTypeTexture(t, o) self.dispel = { texture = t, options = o } end
			function b:SetCancelAuraButtons(v) self.cancel = v end
			function b:SetTooltipAnchorPoint(v) self.tooltipAnchor = v end
			function b:SetPropagateMouseClicks(v) self.passClicks = v end
			opts.initializeFrame(b)
			g.buttons[i] = b
		end
		self.groups[key] = g
		table.insert(self.order, key)
	end
	function c:SetAuraGroupFilterString(k, f) self.groups[k].filter = f end
	function c:SetAuraGroupMaxFrameCount(k, n) self.groups[k].max = n end
	function c:SetAuraGroupEnabled(k, on) self.groups[k].enabled = on end
	function c:SetAuraGroupLayout(k, l) self.groups[k].layout = l end
	c.slots = {}
	function c:AddAuraSlot(key, filter, opts)
		local b = NewFrame("Button", nil, c)
		b.mouseEnabled = true
		b.dispelTextures = {}
		function b:AddDispelTypeTexture(t, o) table.insert(self.dispelTextures, { texture = t, options = o }) end
		opts.initializeFrame(b)
		self.slots[key] = { filter = filter, enabled = true, frame = b }
		return b
	end
	function c:SetAuraSlotEnabled(k, on) self.slots[k].enabled = on end
	FakeAuras.made[#FakeAuras.made + 1] = c
	return c
end
-- Give the test client aura containers (call from StartGame's beforeAddons).
function FakeAuras.Install()
	C_XMLUtil = { GetTemplateInfo = function(name) if name == "CustomAuraContainerTemplate" then return {} end end }
	AuraContainerSortMethod = { Default = 0 }
	Enum = Enum or {}
	Enum.CustomAuraButtonDispelTypeTextureStyle = { PreserveAsset = 3 }
	AnchorUtil = { FlowDirection = { Left = -1, Right = 1, Up = 1, Down = -1 } }
	local realCreate = CreateFrame
	CreateFrame = function(kind, name, parent, template)
		if kind == "AuraContainer" then
			assert(template == "CustomAuraContainerTemplate", "aura containers need Blizzard's template")
			return FakeAuras.Container(parent)
		end
		return realCreate(kind, name, parent, template)
	end
end
function FakeAuras.Remove()
	C_XMLUtil, AuraContainerSortMethod, AnchorUtil = nil, nil, nil
	Enum.CustomAuraButtonDispelTypeTextureStyle = nil
end

do
	-- Only the plates' own rows (unit and group frames make rows too now).
	local function PlateRows()
		local n = 0
		for _, c in ipairs(FakeAuras.made) do
			local u = c.parent and c.parent.unit
			if type(u) == "string" and u:find("^nameplate") then n = n + 1 end
		end
		return n
	end
	-- Saved settings from before: Blizzard's debuff row (the old default).
	StartGame({ version = 3, profiles = { Default = { modules = { Nameplates = { debuffSource = "BLIZZARD" } } } } },
		FakeAuras.Install)
	local NP2 = StzxUI:GetModule("Nameplates")
	check(NP2.db.debuffSource == "CONTAINER", "saved settings: Blizzard's debuff row moves to StzxUI's aura row")

	local np = BlizzardPlate("nameplate1")
	units.nameplate1 = { name = "Defias Pillager" }
	unitState.nameplate1 = { hp = 300, hpMax = 400, reaction = 2, level = 18, attackable = true }
	local asked = 0
	local realGet = C_UnitAuras.GetUnitAuras
	C_UnitAuras.GetUnitAuras = function(...) asked = asked + 1 return realGet(...) end
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	Fire("UNIT_AURA", "nameplate1")
	local p = PlateOf(np)
	local row = p and p.auraRow
	check(row and PlateRows() == 1 and row.parent == p and row.unitToken == "nameplate1" and row.enabled and row.shown,
		"each plate gets an aura row for its unit, on")
	check(asked == 0 and not p.debuffs[1].shown, "...and StzxUI never asks the game for auras itself")
	check(np.UnitFrame.AurasFrame.ignoreParentAlpha == false, "Blizzard's debuff row hidden with its plate (no doubles)")
	check(table.concat(row.order, ",") == "cc,mine,purge" and row.groups.cc.filter == "HARMFUL|CROWD_CONTROL"
		and row.groups.mine.filter == "HARMFUL|PLAYER|!CROWD_CONTROL" and row.groups.purge.filter == "HELPFUL|RAID_PLAYER_DISPELLABLE",
		"three groups, left to right: crowd control, my debuffs (sheep shown once), purgeable buffs")
	check(row.groups.mine.max == 5 and row.groups.cc.max == 2 and row.groups.purge.max == 2
		and row.groups.cc.enabled and row.groups.mine.enabled and row.groups.purge.enabled, "counts, all on for an enemy")
	check(row.points[1].point == "BOTTOM" and row.points[1].rel == p.health and row.points[1].y == 20
		and row.flowAnchor == "BOTTOMLEFT" and row.growth[1] == 1, "centred above the name, growing right")
	local b = row.groups.mine.buttons[1]
	check(b.mouseEnabled == false and b.w == 20 and b.given.SetIcon and b.given.SetDurationCooldown
		and b.given.SetDurationText and b.given.SetApplicationCount and b.dispel.options.style == 3
		and b.dispel.options.showWithoutDispelType, "buttons dressed in StzxUI's look and handed to the game; never block clicks")
	check(b.given.SetIcon.texCoord[1] == 0.08 and b.stzxTimer.font.size == 8 and b.stzxCount.font.size == 7,
		"...cropped icon, numbers sized to the icon")

	-- Settings reach the row.
	log.settings.STZXUI_NAMEPLATES_SHOWCC:SetValue(false)
	check(not row.groups.cc.enabled and row.groups.mine.filter == "HARMFUL|PLAYER", "crowd control off: your sheep back in your debuffs")
	log.settings.STZXUI_NAMEPLATES_SHOWCC:SetValue(true)
	log.settings.STZXUI_NAMEPLATES_MAXDEBUFFS:SetValue(3)
	check(row.groups.mine.max == 3, "my debuffs shown: count follows the slider")
	-- A new size waits for the fight to end (the game locks the buttons then).
	aurasSecret = true
	log.settings.STZXUI_NAMEPLATES_DEBUFFSIZE:SetValue(26)
	check(b.w == 20, "icon size changed in a fight: buttons left alone")
	aurasSecret = false
	Fire("PLAYER_REGEN_ENABLED")
	check(b.w == 26 and b.stzxTimer.font.size == 10, "...resized when it ends")

	-- Friendly and name-only plates.
	local npF = BlizzardPlate("nameplate2")
	units.nameplate2 = { name = "Guard Thomas" }
	unitState.nameplate2 = { hp = 100, hpMax = 100, reaction = 5, level = 30, friendly = true }
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate2")
	local pF = PlateOf(npF)
	check(not (pF.auraRow and pF.auraRow.enabled), "name-only friendly plates: no aura row")
	log.settings.STZXUI_NAMEPLATES_FRIENDLYNAMEONLY:SetValue(false)
	check(pF.auraRow and pF.auraRow.enabled and not pF.auraRow.groups.purge.enabled,
		"full friendly plates get one, without purgeable buffs (only enemies)")
	log.settings.STZXUI_NAMEPLATES_FRIENDLYNAMEONLY:SetValue(true)

	-- Plates come and go; the row stays with its plate.
	Fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
	check(not row.enabled and not row.shown, "plate gone: its row stops")
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	check(p.auraRow == row and row.enabled and PlateRows() == 2, "back again: the same row, not a new one")

	-- Other sources.
	log.settings.STZXUI_NAMEPLATES_DEBUFFSOURCE:SetValue("BLIZZARD")
	check(not row.enabled and np.UnitFrame.AurasFrame.ignoreParentAlpha == true, "Blizzard's row picked: StzxUI's row off")
	log.settings.STZXUI_NAMEPLATES_DEBUFFSOURCE:SetValue("CONTAINER")
	check(row.enabled, "...and back")
	log.prints = {}
	SlashCmdList.STZXUI("auras")
	check(table.concat(log.prints, "\n"):find("aura rows the game fills in: available; nameplate icons from: StzxUI's aura row", 1, true),
		"/stzx auras says the aura row is in use")

	-- If building a row ever fails in game: say so once, use Blizzard's row.
	local npX = BlizzardPlate("nameplate3")
	units.nameplate3 = { name = "Murloc Raider" }
	unitState.nameplate3 = { hp = 100, hpMax = 100, reaction = 2, level = 12, attackable = true }
	FakeAuras.failNext = true
	log.prints = {}
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate3")
	check(lastPrint():find("aura rows unavailable", 1, true) and not PlateOf(npX).auraRow
		and npX.UnitFrame.AurasFrame.ignoreParentAlpha == true and np.UnitFrame.AurasFrame.ignoreParentAlpha == true
		and not row.enabled, "a row that can't be built: says so, every plate falls back to Blizzard's debuff row")

	C_UnitAuras.GetUnitAuras = realGet
	FakeAuras.Remove()
	nameplates = {}
	for i = 1, 3 do units["nameplate" .. i], unitState["nameplate" .. i] = nil, nil end
end

---------------------------------------------------------------------------
-- 27. Blizzard frames in move mode
---------------------------------------------------------------------------
StartGame(nil)
local BF = StzxUI:GetModule("BlizzardFrames")
check(BF.enabled and Category("Moving Frames") and #BF.FRAMES == 6, "Blizzard Frames section with six frames (on the Moving Frames page)")
local errBox, alertBox = StzxUI.movers.BlizzErrors, StzxUI.movers.BlizzAlerts
check(errBox and errBox.category == "Blizzard" and UIErrorsFrame.points[1].point == "TOP"
	and UIErrorsFrame.points[1].rel == errBox, "error messages hang from the top of their box")
check(errBox.points[1].point == "TOP" and errBox.points[1].y == -122, "...which starts where Blizzard puts them")
check(AlertFrame.points[1].point == "BOTTOM" and alertBox.points[1].point == "BOTTOM" and alertBox.points[1].y == 128,
	"alerts keep their bottom anchor (they stack upwards)")
DragTo(errBox, 800, 700)
check(StzxUI.profile.positions.BlizzErrors, "drag to move; saved in the profile")
Reload()
check(StzxUI.movers.BlizzErrors.points[1].point == "TOPLEFT", "...and kept after a reload")
StzxUI:EnterMoveMode()
local blizzFilter
for _, f in ipairs(StzxUIMoveToolbar.filters) do if f.category == "Blizzard" then blizzFilter = f end end
check(blizzFilter, "a Blizzard switch in move mode's Show row")
StzxUI:ExitMoveMode()
log.settings.STZXUI_BLIZZARDFRAMES_ERRORS:SetValue(false)
check(DialogShown() and DialogText():find("after a reload", 1, true), "switching one off asks for a reload")
StzxUIDialog.cancelButton:Click()
Reload()
check(not StzxUI.movers.BlizzErrors and StzxUI.movers.BlizzZoneText, "switched off: left to Blizzard; the others stay")
log.settings.STZXUI_BLIZZARDFRAMES_ERRORS:SetValue(true)
StzxUIDialog.cancelButton:Click()

---------------------------------------------------------------------------
-- 28. Inventory across characters
---------------------------------------------------------------------------
StzxUIInventoryDB = { chars = {
	["Sorchawyn Ashvale"] = { class = "DRUID", bags = { [2770] = 12 }, bank = { [2589] = 40 }, equipped = {} },
}, links = { [2770] = "[Copper Ore]", [2589] = "[Linen Cloth]" } }
containers = { [0] = { { 2770, 6, "[Copper Ore]" }, { 2770, 4, "[Copper Ore]" } }, [1] = { { 4306, 20, "[Silk Cloth]" } } }
gear = { [1] = 7997 }
StartGame(nil)
local INV = StzxUI:GetModule("Inventory")
local me = StzxUIInventoryDB.chars["Strikezx Kincrag"]
check(INV.enabled and Category("Inventory") and me, "Inventory section; this character noted at login")
check(me.bags[2770] == 10 and me.bags[4306] == 20 and me.equipped[7997] == 1, "bags (stacks added up) and gear")
local lines = ShowItemTooltip(2770)
check(#lines == 1 and lines[1] == "Sorchawyn Ashvale: 12 (bags)", "tooltip: who else has it (not you, by default)")
log.settings.STZXUI_INVENTORY_TOOLTIPTHISCHARACTER:SetValue(true)
lines = ShowItemTooltip(2770)
check(#lines == 2 and lines[1] == "Sorchawyn Ashvale: 12 (bags)" and lines[2] == "Strikezx Kincrag: 10 (bags)",
	"...and you too if you like, most first")
log.settings.STZXUI_INVENTORY_TOOLTIPTHISCHARACTER:SetValue(false)

-- The bank, when opened.
containers[6] = { { 2770, 5, "[Copper Ore]" } }
containers[15] = { { 2589, 10, "[Linen Cloth]" } }
Fire("BANKFRAME_OPENED")
check(me.bank[2770] == 5 and StzxUIInventoryDB.chars["Account bank"].bank[2589] == 10, "bank tabs and the account bank")
lines = ShowItemTooltip(2589)
check(lines[1] == "Sorchawyn Ashvale: 40 (bank)" and lines[2] == "Account bank: 10 (bank)", "bank counts in tooltips")
containers[6] = { { 2770, 9, "[Copper Ore]" } }
Fire("BAG_UPDATE", 6)
RunAfters()
check(me.bank[2770] == 9, "bank changes while open are picked up")
Fire("BANKFRAME_CLOSED")
containers[6] = {}
Fire("BAG_UPDATE", 6)
RunAfters()
check(me.bank[2770] == 9, "closed bank: last seen counts kept")

-- Bags change.
containers[0] = { { 2770, 6, "[Copper Ore]" } }
Fire("BAG_UPDATE_DELAYED")
check(me.bags[2770] == 6, "bags update as they change")

-- Search window.
SlashCmdList.STZXUI("items ore")
local IW = StzxUIItems
check(IW and IW.shown and IW.rows[1].name.text == "[Copper Ore]" and IW.rows[1].total.text == 27 and not IW.rows[2].shown,
	"/stzx items ore: one match, 27 across characters")
check(IW.rows[1].who.text == "Strikezx 15, Sorchawyn 12", "...with who has how many, most first")
IW.search:SetText("")
Script(IW.search, "OnTextChanged")
check(IW.rows[4] and IW.rows[4].shown, "empty search lists everything")
log.settings.STZXUI_INVENTORY_TOOLTIPS:SetValue(false)
check(#ShowItemTooltip(2770) == 0, "tooltip lines can be switched off")
log.settings.STZXUI_INVENTORY_TOOLTIPS:SetValue(true)
IW:Hide()
containers, gear, StzxUIInventoryDB = {}, {}, nil

---------------------------------------------------------------------------
-- 29. Minimap
---------------------------------------------------------------------------
StartGame(nil)
local MM = StzxUI:GetModule("Minimap")
check(MM.enabled and Category("Bars, Map & Bags"), "Minimap section and page")
check(Minimap.mask == "Interface\\Buttons\\WHITE8x8" and MinimapCompassTexture.alpha == 0, "square, round frame art hidden")
check(GetMinimapShape() == "SQUARE", "minimap-button addons are told it's square")
check(Minimap.ZoomIn.alpha == 0 and Minimap.ZoomIn.mouseEnabled == false, "zoom buttons hidden")
MinimapCluster:UpdateMinimapConfig() -- Blizzard redoes its setup (e.g. rotate minimap)
check(Minimap.mask == "Interface\\Buttons\\WHITE8x8" and MinimapCompassTexture.alpha == 0, "...and it stays square after")
local edge
for _, f in ipairs(frames) do if f.parent == Minimap and f.edges then edge = f.edges[1] end end
check(edge and edge.colour[1] == 0, "black 1-pixel border")
log.settings.STZXUI_MINIMAP_ACCENTBORDER:SetValue(true)
check(edge.colour[1] == StzxUI.ACCENT.r, "or StzxUI's accent colour")
log.settings.STZXUI_MINIMAP_HIDEZOOMBUTTONS:SetValue(false)
check(Minimap.ZoomIn.alpha == 1 and Minimap.ZoomIn.mouseEnabled, "zoom buttons can come back")
log.settings.STZXUI_MINIMAP_SQUARE:SetValue(false)
check(GetMinimapShape() == "ROUND" and DialogShown(), "round again: needs a reload, and says so")
StzxUIDialog.cancelButton:Click()
log.settings.STZXUI_MINIMAP_SQUARE:SetValue(true)

---------------------------------------------------------------------------
-- 30. Minimap: addon buttons in a fly-out
---------------------------------------------------------------------------
-- A fake LibDBIcon (the library most addons use) with two buttons, made
-- before StzxUI starts, like addons that load first.
local function FakeLibDBIcon()
	local dbi = { objects = {}, refreshed = {}, callbacks = {} }
	function dbi:GetButtonList() local t = {} for n in pairs(self.objects) do t[#t + 1] = n end return t end
	function dbi:GetMinimapButton(n) return self.objects[n] end
	function dbi:IsRegistered(n) return self.objects[n] ~= nil end
	function dbi:Refresh(n) self.refreshed[n] = true end
	function dbi.RegisterCallback(_, event, fn) dbi.callbacks[event] = fn end
	function dbi:Make(n, angle)
		local b = NewFrame("Button", "LibDBIcon10_" .. n, Minimap)
		b.addon = true
		b:SetSize(31, 31)
		b:SetPoint("CENTER", Minimap, "CENTER", angle, angle)
		b:SetScript("OnDragStart", function() end)
		b:SetScript("OnDragStop", function() end)
		b:SetScript("OnClick", function(self) self.clicked = true end)
		self.objects[n] = b
		if self.callbacks.LibDBIcon_IconCreated then self.callbacks.LibDBIcon_IconCreated("LibDBIcon_IconCreated", b, n) end
		return b
	end
	local pins = { minimapPins = {} }
	LibStub = function(name) return (name == "LibDBIcon-1.0" and dbi) or (name == "HereBeDragons-Pins-2.0" and pins) or nil end
	return dbi, pins
end

local dbi, pins, questie, details, other, pin, bigOverlay
StartGame(nil, function()
dbi, pins = FakeLibDBIcon()
questie = dbi:Make("Questie", 80)
details = dbi:Make("Details", -80)
details.showOnMouseover = true
-- An addon button made without LibDBIcon, and a Questie map pin (also a named button).
other = NewFrame("Button", "OtherAddonMinimapButton", Minimap)
other.addon = true
other:SetSize(24, 24)
other:SetPoint("TOPLEFT", Minimap, "TOPLEFT", 5, -5)
pin = NewFrame("Button", "QuestieFrame12", Minimap)
pin.addon = true
pin:SetSize(16, 16)
pins.minimapPins[pin] = true
bigOverlay = NewFrame("Button", "SomeAddonMapOverlay", Minimap)
bigOverlay.addon = true
bigOverlay:SetSize(198, 198)
end)
local flyout = StzxUIMinimapButtons
local corner
for _, f in ipairs(frames) do
	if f.parent == Minimap and f.kind == "Button" and f.glyph then corner = f end
end
check(corner and corner:IsShown() and corner.glyph:GetText() == "+", "corner button in the minimap's corner")
check(corner.points[1].point == "BOTTOMRIGHT", "...bottom right")
check(questie.parent == flyout and details.parent == flyout and other.parent == flyout, "addon buttons gathered into the panel")
check(MiniMapTrackingButton.parent == Minimap, "Blizzard's own buttons stay")
check(pin.parent == Minimap, "map pins (Questie, HandyNotes) stay")
check(bigOverlay.parent == Minimap, "things that aren't button-sized stay")
check(questie:GetScript("OnDragStart") == nil, "no dragging around the minimap while gathered")
check(details.showOnMouseover == false and details.alpha == 1, "'show on mouse-over' buttons are visible in the panel")
check(not flyout:IsShown(), "panel starts closed")
check(questie:GetLeft() ~= nil and other:GetLeft() ~= nil,
	"gathered buttons still have a place on screen while the panel is closed (addons ask)")
corner:Click()
check(flyout:IsShown() and corner.glyph:GetText() == "-", "corner button opens the panel")
check(flyout.points[1].point == "BOTTOMRIGHT" and flyout.points[1].relPoint == "BOTTOMLEFT", "...left of the minimap")
-- Sorted by name: LibDBIcon10_Details, LibDBIcon10_Questie, OtherAddonMinimapButton; 4 per row.
check(details.points[1].x < questie.points[1].x and questie.points[1].x < other.points[1].x
	and details.points[1].y == other.points[1].y, "laid out in a row, in name order")
check(flyout.w == 4 * 2 + 3 * 33 and flyout.h == 4 * 2 + 33, "panel sized to its buttons")
-- LibDBIcon puts a button back on the minimap's edge (it does at login).
questie:SetPoint("CENTER", Minimap, "CENTER", 80, 80)
check(questie.points[1].rel == flyout and #questie.points == 1, "an addon moving its button back: put back in the panel")
log.settings.STZXUI_MINIMAP_BUTTONCOLUMNS:SetValue(2)
check(flyout.w == 4 * 2 + 2 * 33 and flyout.h == 4 * 2 + 2 * 33, "buttons per row")
-- A hidden button (the addon hid its icon) leaves no gap.
questie:Hide()
corner:Click(); corner:Click()
check(flyout.w == 4 * 2 + 2 * 33 and flyout.h == 4 * 2 + 33, "hidden buttons leave no gap")
questie:Show()
-- A new LibDBIcon button made later is gathered too.
local late = dbi:Make("Bagnon", 30)
RunAfters()
check(late.parent == flyout, "buttons made later are gathered")
-- Clicking an addon button can close the panel.
other:Click()
check(other.clicked == nil and flyout:IsShown(), "panel stays open after a click by default")
log.settings.STZXUI_MINIMAP_CLOSEONCLICK:SetValue(true)
questie:Click()
check(questie.clicked and not flyout:IsShown(), "...or closes, if asked")
local onEscape = false
for _, n in ipairs(UISpecialFrames) do if n == "StzxUIMinimapButtons" then onEscape = true end end
check(onEscape, "Escape closes the panel")
details:SetAlpha(0.3)
SlashCmdList.STZXUI("buttons")
local said = table.concat(log.prints, "\n")
check(said:find("4 addon buttons gathered") and said:find("Details %(LibDBIcon%), see%-through 70%%")
	and said:find("OtherAddonMinimapButton %(other%), see%-through 0%%"), "/stzx buttons lists them, and how faded")
details:SetAlpha(1)
log.settings.STZXUI_MINIMAP_BUTTONSOPEN:SetValue("DOWN")
corner:Click()
check(flyout.points[1].point == "TOPRIGHT" and flyout.points[1].relPoint == "BOTTOMRIGHT", "panel can open below the minimap")
-- Only LibDBIcon ones.
log.settings.STZXUI_MINIMAP_COLLECTOTHERBUTTONS:SetValue(false)
check(other.parent == Minimap and other.points[1].point == "TOPLEFT" and questie.parent == flyout,
	"other addons' buttons can be left on the minimap")
-- Off: everything goes back.
log.settings.STZXUI_MINIMAP_COLLECTBUTTONS:SetValue(false)
check(questie.parent == Minimap and dbi.refreshed.Questie and details.showOnMouseover == true
	and questie:GetScript("OnDragStart") ~= nil, "gathering off: buttons go back, LibDBIcon re-places them")
check(not corner:IsShown() and not flyout:IsShown(), "...and the corner button goes")
log.settings.STZXUI_MINIMAP_COLLECTBUTTONS:SetValue(true)
check(questie.parent == flyout and corner:IsShown(), "on again: gathered again")
LibStub = nil

---------------------------------------------------------------------------
-- 31. Skins: Blizzard's windows in StzxUI's look
---------------------------------------------------------------------------
do
-- A Blizzard window built like the real templates (PortraitFrame /
-- ButtonFrame): frame art, portrait, title, close button, inset, tabs, and
-- a panel button and a scrollbar a level down.
local function FakeWindow(name)
	local w = NewFrame("Frame", name, UIParent)
	w:SetSize(338, 424)
	w:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 100, -100)
	w.NineSlice = NewFrame("Frame", nil, w)
	w.Bg = w:CreateTexture(nil, "BACKGROUND")
	w.TopTileStreaks = w:CreateTexture(nil, "BORDER")
	w.content = w:CreateTexture(nil, "ARTWORK") -- something the window shows: kept
	w.PortraitContainer = NewFrame("Frame", nil, w)
	w.TitleContainer = NewFrame("Frame", nil, w)
	w.TitleContainer.TitleText = w.TitleContainer:CreateFontString()
	w.CloseButton = NewFrame("Button", nil, w)
	w.CloseButton.normalTex = w.CloseButton:CreateTexture()
	w.CloseButton:SetSize(24, 24)
	w.Inset = NewFrame("Frame", nil, w)
	w.Inset.layoutType = "InsetFrameTemplate"
	w.Inset.NineSlice = NewFrame("Frame", nil, w.Inset)
	w.Inset.Bg = w.Inset:CreateTexture(nil, "BACKGROUND")
	w.Tabs = {}
	for i = 1, 2 do
		local t = NewFrame("Button", name .. "Tab" .. i, w)
		t:SetSize(80, 30)
		t.Left, t.Middle, t.Right = t:CreateTexture(), t:CreateTexture(), t:CreateTexture()
		t.LeftActive = t:CreateTexture()
		t.LeftActive.shown = (i == 1)
		t.TabTextures = { t.Left, t.Middle, t.Right, t.LeftActive }
		t.Text = t:CreateFontString()
		w.Tabs[i] = t
	end
	-- Side tabs (round icon tabs down the side, like the Character window's).
	w.ModeTabs = NewFrame("Frame", nil, w)
	w.ModeTabs.Tabs = {}
	for i = 1, 2 do
		local st = NewFrame("Frame", nil, w.ModeTabs)
		st.Background = st:CreateTexture(nil, "BACKGROUND")
		st.Icon = st:CreateTexture(nil, "ARTWORK")
		st.Mask = st:CreateMaskTexture()
		st.Icon.masks = { st.Mask }
		st.SelectedTexture = st:CreateTexture(nil, "OVERLAY")
		st.SelectedTexture.shown = (i == 1)
		function st:SetChecked(on) self.SelectedTexture:SetShown(on) end
		w.ModeTabs.Tabs[i] = st
	end
	local panel = NewFrame("Frame", nil, w)
	local b = NewFrame("Button", nil, panel)
	b:SetSize(100, 22)
	b.Left, b.Middle, b.Right = b:CreateTexture(), b:CreateTexture(), b:CreateTexture()
	-- Inside: a detail panel with Blizzard's frame art, a bar, a checkbox,
	-- an item slot and a protected button.
	local detail = NewFrame("Frame", nil, w)
	detail:SetSize(250, 400)
	detail:SetPoint("TOPLEFT", w, "TOPLEFT", 10, -20)
	detail.say = detail:CreateFontString()
	detail.say:SetTextColor(0.18, 0.12, 0.06) -- Blizzard's parchment brown
	-- A panel bigger than its window (like one in the gossip window).
	local big = NewFrame("Frame", nil, w)
	big:SetSize(400, 480)
	big:SetPoint("TOPLEFT", w, "TOPLEFT", 0, 0)
	big.Bg = big:CreateTexture(nil, "BACKGROUND")
	w.big = big
	detail.NineSlice = NewFrame("Frame", nil, detail)
	detail.parchment = detail:CreateTexture(nil, "BACKGROUND")
	detail.words = detail:CreateFontString()
	w.detail = detail
	local bar = NewFrame("StatusBar", nil, detail)
	bar.art = bar:CreateTexture(nil, "OVERLAY")
	function bar:GetStatusBarColor() return 0, 0.6, 0.1, 1 end
	w.bar = bar
	local tick = NewFrame("CheckButton", nil, detail)
	tick:SetSize(32, 32)
	tick.normalTex = tick:CreateTexture()
	function tick:SetCheckedTexture(t) self.checkedTex = self.checkedTex or self:CreateTexture(); self.checkedTex.texture = t end
	function tick:GetCheckedTexture() return self.checkedTex end
	w.tick = tick
	-- A scrolling list (like the AddOns list) that makes its rows later.
	local list = NewFrame("Frame", nil, detail)
	function list.ForEachFrame() end
	function list:GetScrollTarget() return self end
	function list:Update() end
	w.list = list
	local slot = NewFrame("Button", nil, detail)
	slot.icon = slot:CreateTexture(nil, "BORDER")
	w.slot = slot
	local secure = NewFrame("Button", nil, detail)
	secure.protected = true
	secure.art = secure:CreateTexture(nil, "BACKGROUND")
	w.secure = secure
	local sb = NewFrame("Frame", nil, panel)
	sb.Back = NewFrame("Button", nil, sb)
	sb.Back.arrow = sb.Back:CreateTexture()
	sb.Track = NewFrame("Frame", nil, sb)
	sb.Track.Begin, sb.Track.Middle, sb.Track.End = sb.Track:CreateTexture(), sb.Track:CreateTexture(), sb.Track:CreateTexture()
	sb.Track.Thumb = NewFrame("Button", nil, sb.Track)
	sb.Track.Thumb.Begin = sb.Track.Thumb:CreateTexture()
	return w, b, sb
end
-- 1-pixel lines StzxUI drew round `frame` (the top one first).
local function EdgesOf(frame)
	local list = {}
	for _, f in ipairs(frames) do
		if f.kind == "Texture" and f.colour and f.points[1] and f.points[1].rel == frame and f.h == 1
			and f.points[1].point == "TOPLEFT" and f.points[2] and f.points[2].point == "TOPRIGHT" then
			list[#list + 1] = f
		end
	end
	return list
end
local function FillOf(frame)
	for _, f in ipairs(frames) do
		if f.kind == "Texture" and f.parent == frame and f.allPointsOf == frame and f.colour and f.layer == "BACKGROUND" then return f end
	end
end

local charWin, charButton, charScroll
StartGame(nil, function()
	charWin, charButton, charScroll = FakeWindow("CharacterFrame")
	-- An old-style window: its frame art drawn straight onto it.
	local old = NewFrame("Frame", "TaxiFrame", UIParent)
	old.art = old:CreateTexture(nil, "BACKGROUND")
	old.text = old:CreateTexture(nil, "ARTWORK")
	-- The flight map is painted onto its InsetBg; routes are drawn on TaxiRouteMap.
	old.InsetBg = old:CreateTexture(nil, "BACKGROUND")
	local routes = NewFrame("Frame", "TaxiRouteMap", old)
	routes:SetSize(300, 300)
	routes.line = routes:CreateTexture(nil, "BACKGROUND")
	routes:SetPoint("TOPLEFT", old, "TOPLEFT", 0, 0)
	-- The gossip window: colours its own text (Blizzard's "quest text
	-- contrast"), parchment brown, and quest names written in black.
	local gossip = NewFrame("Frame", "GossipFrame", UIParent)
	gossip.fontStrings = {}
	function gossip:RegisterFontString(fs) self.fontStrings[fs] = true end
	function gossip:UpdateFontStrings()
		for fs in pairs(self.fontStrings) do fs:SetFixedColor(false); fs:SetTextColor(0.18, 0.12, 0.06) end
	end
	function gossip:Update() self:UpdateFontStrings() end
	-- Some quest givers' quest list: names in black inside the text.
	local greeting = NewFrame("Frame", "QuestFrameGreetingPanel", UIParent)
	greeting.shown = false
	greeting.active = {}
	greeting.titleButtonPool = { EnumerateActive = function() return pairs(greeting.active) end }
	-- Something StzxUI doesn't know: left alone.
	FakeWindow("SomeOtherAddonFrame")
	-- Blizzard's buff and debuff bar: aura buttons it fills in itself.
	AuraUtil = { SetAuraBorderAtlas = function(border, dispelType) border.atlas = "debuff-" .. tostring(dispelType) end }
	for _, name in ipairs({ "BuffFrame", "DebuffFrame" }) do
		local f = NewFrame("Frame", name, UIParent)
		f.auraFrames = {}
		for i = 1, 2 do
			local b = NewFrame("Button", nil, f)
			b:SetSize(30, 40)
			b.Icon = b:CreateTexture(nil, "BACKGROUND")
			b.DebuffBorder = b:CreateTexture(nil, "OVERLAY")
			b.TempEnchantBorder = b:CreateTexture(nil, "OVERLAY")
			function b:Update(info)
				self.auraType = info.auraType
				self.Icon:SetTexture(info.texture)
				if info.auraType == "Debuff" or info.auraType == "DeadlyDebuff" then
					AuraUtil.SetAuraBorderAtlas(self.DebuffBorder, info.debuffType)
				end
			end
			f.auraFrames[i] = b
		end
	end
	-- The Cooldown Manager: items from a pool, round masks and gold rings.
	local function Item(parent, bar)
		local item = NewFrame("Frame", nil, parent)
		local host = item
		if bar then
			host = NewFrame("Frame", nil, item)
			item.Icon = host
			item.Bar = NewFrame("StatusBar", nil, item)
			item.Bar.BarBG = item.Bar:CreateTexture(nil, "BACKGROUND")
			function item.Bar:GetStatusBarColor() return 1, 0.5, 0.25, 1 end
		end
		host.Icon = host:CreateTexture(nil, "ARTWORK")
		host.Icon.masks = { host:CreateMaskTexture() }
		local ring = host:CreateTexture(nil, "OVERLAY")
		ring.atlas = "UI-HUD-CoolDownManager-IconOverlay"
		item.ring = ring
		if not bar then item.Icon = host.Icon end
		item.Cooldown = NewFrame("Cooldown", nil, item)
		return item
	end
	for _, name in ipairs({ "BuffIconCooldownViewer", "BuffBarCooldownViewer" }) do
		local v = NewFrame("Frame", name, UIParent)
		local bar = name == "BuffBarCooldownViewer"
		v.active = { Item(v, bar) }
		v.itemFramePool = { EnumerateActive = function() return pairs({ [v.active[1]] = true }) end }
		function v:OnAcquireItemFrame(item) self.acquired = item end
		function v:NewItem() local item = Item(self, bar); self:OnAcquireItemFrame(item); return item end
	end
end)
local SK = StzxUI:GetModule("Skins")
check(SK.enabled and Category("Skins"), "Skins section and options page")
check(charWin.NineSlice.alpha == 0 and charWin.Bg.alpha == 0 and charWin.TopTileStreaks.alpha == 0
	and charWin.PortraitContainer.alpha == 0, "Blizzard's frame art and portrait gone")
check(charWin.content.alpha == nil, "what the window shows is kept")
local winFill = FillOf(charWin)
check(winFill and winFill.colour[4] == 0.92 and winFill.alpha == nil and EdgesOf(charWin)[1]
	and EdgesOf(charWin)[1].colour[1] == StzxUI.ACCENT.r and EdgesOf(charWin)[1].alpha == nil,
	"dark StzxUI background with a thin accent edge (both visible)")
check(charWin.TitleContainer.TitleText.color[1] == 1, "white title")
check(charWin.CloseButton.normalTex.alpha == 0, "flat close button")
check(charWin.Inset.NineSlice.alpha == 0 and charWin.Inset.Bg.alpha == 0, "inner panel flattened")
local tab1, tab2 = charWin.Tabs[1], charWin.Tabs[2]
check(tab1.Left.alpha == 0 and tab1.LeftActive.alpha == 0 and tab1.Text.color[1] == 1 and tab2.Text.color[1] < 1,
	"flat tabs; the chosen one stands out")
PanelTemplates_DeselectTab(tab1); PanelTemplates_SelectTab(tab2)
check(tab2.Text.color[1] == 1 and tab1.Text.color[1] < 1, "...and follows when you change tab")
check(charButton.Left.alpha == 0 and charButton.Middle.alpha == 0 and FillOf(charButton), "buttons inside flattened")
local btnEdge = EdgesOf(charButton)[1]
local softR = btnEdge.colour[1]
Script(charButton, "OnEnter")
check(btnEdge.colour[1] == StzxUI.ACCENT.r, "buttons light up in the accent on hover")
Script(charButton, "OnLeave")
check(btnEdge.colour[1] == softR, "...and settle back")
check(charScroll.Track.Begin.alpha == 0 and charScroll.Track.Thumb.Begin.alpha == 0, "slim scrollbars")
-- Full restyle: inside the window too.
check(charWin.detail.NineSlice.alpha == 0 and charWin.detail.parchment.alpha == 0 and FillOf(charWin.detail),
	"panels inside: Blizzard's art gone, black background")
check(charWin.big.Bg.alpha == 0 and not FillOf(charWin.big), "a panel bigger than its window: art gone, but no box sticking out")
check(charWin.detail.say.color[1] == 1 and charWin.detail.say.color[3] == 1, "dark brown text made white")
check(QuestFont.colour[1] == 1 and QuestTitleFont.colour[2] == 0.82, "Blizzard's dark quest fonts made white (titles gold)")
local questLine = NewFrame("FontString")
questLine:SetTextColor(0.18, 0.12, 0.06)
QuestFrame_SetTextColor(questLine, "Parchment")
check(questLine.color[1] == 1, "quest text re-coloured after Blizzard colours it")
log.settings.STZXUI_SKINS_TEXTCOLOUR:SetValue("ACCENT")
check(charWin.detail.say.color[1] == StzxUI.ACCENT.r and QuestFont.colour[3] == StzxUI.ACCENT.b,
	"dialogue text in StzxUI blue: text already shown and the fonts follow at once")
log.settings.STZXUI_SKINS_TEXTCOLOUR:SetValue("LIGHT")
check(charWin.detail.say.color[1] == 0.85, "...or light grey")
log.settings.STZXUI_SKINS_TEXTCOLOUR:SetValue("BLIZZARD")
check(DialogShown(), "Blizzard's own: asks for a reload")
StzxUIDialog.cancelButton:Click()
log.settings.STZXUI_SKINS_TEXTCOLOUR:SetValue("WHITE")
check(QuestFont.font[2] == 15 and QuestTitleFont.font[2] == 18 and GameFontBlack.font[2] == 13,
	"dialogue text bigger (15, titles 18); small labels keep their size")
check(QuestFont.shadow[4] == 1, "...with a black shadow so it stands out")
log.settings.STZXUI_SKINS_TEXTSIZE:SetValue(18)
check(QuestFont.font[2] == 18 and QuestTitleFont.font[2] == 21, "dialogue text size slider")
check(charWin.bar.art.alpha == 0 and charWin.bar.colour[2] == 0.6 and FillOf(charWin.bar), "bars: flat, on black, Blizzard's colour kept")
check(charWin.tick.normalTex.alpha == 0 and charWin.tick.checkedTex.texture == "Interface\\Buttons\\WHITE8x8"
	and charWin.tick.checkedTex.colour[1] == StzxUI.ACCENT.r, "checkboxes: flat box, accent tick")
do -- A row the scrolling list makes later (the list grew, a group opened, you scrolled).
	local row = NewFrame("Button", nil, charWin.list)
	local later = NewFrame("CheckButton", nil, row)
	later:SetSize(32, 32)
	later.normalTex = later:CreateTexture()
	function later:SetCheckedTexture(t) self.checkedTex = self.checkedTex or self:CreateTexture(); self.checkedTex.texture = t end
	function later:GetCheckedTexture() return self.checkedTex end
	check(later.checkedTex == nil, "(a new list row, not skinned yet)")
	charWin.list:Update()
	check(later.normalTex.alpha == 0 and later.checkedTex and later.checkedTex.texture == "Interface\\Buttons\\WHITE8x8",
		"...checkboxes in rows a list makes later get the StzxUI look too (no gold ticks next to StzxUI squares)")
end
check(charWin.slot.icon.alpha == nil, "item slots (anything with an icon) never touched")
check(charWin.secure.art.alpha == nil, "protected buttons never touched")
check(charScroll.Back.arrow.desaturated, "gold scroll arrows toned to grey")
local st1, st2 = charWin.ModeTabs.Tabs[1], charWin.ModeTabs.Tabs[2]
check(st1.Background.alpha == 0 and #st1.Icon.masks == 0 and st1.Icon.texCoord[1] == 0.08,
	"side tabs: square, cropped icons, no gold frame")
local function SideEdge(st)
	for _, f in ipairs(frames) do
		if f.kind == "Texture" and f.colour and f.h == 1 and f.parent and f.parent.parent == st then return f end
	end
end
check(SideEdge(st1).colour[4] == 1 and SideEdge(st2).colour[4] < 1, "the chosen side tab edged in the full accent")
st1:SetChecked(false); st2:SetChecked(true)
check(SideEdge(st2).colour[4] == 1 and SideEdge(st1).colour[4] < 1, "...following Blizzard when you switch")
local edgeHost = EdgesOf(charWin)[1].parent
check(edgeHost:GetFrameLevel() > charWin.detail:GetFrameLevel(), "the window's edge is drawn above its panels")
-- A button the window makes only when it opens (like the game menu's).
local late = NewFrame("Button", nil, charWin)
late.Left, late.Middle, late.Right = late:CreateTexture(), late:CreateTexture(), late:CreateTexture()
charWin:Hide(); charWin:Show()
check(late.Left.alpha == 0, "buttons a window makes when it opens are flattened too")
check(TaxiFrame.art.alpha == 0 and TaxiFrame.text.alpha == nil, "old-style windows: frame art hidden, content kept")
check(TaxiFrame.InsetBg.alpha == nil and TaxiRouteMap.line.alpha == nil, "flight map and its routes kept")
TaxiFrame:Hide(); TaxiFrame:Show()
check(TaxiRouteMap.line.alpha == nil, "...also after the flight map opens again")
do -- Gossip text: Blizzard colours it itself, again and again.
local greet = NewFrame("FontString")
GossipFrame:RegisterFontString(greet)
GossipFrame:Update()
check(greet.color[1] == 1 and greet.color[3] == 1 and greet.fixedColor == true,
	"gossip text white, even after Blizzard re-colours it (black colour codes ignored)")
local questButton = NewFrame("Button", nil, QuestFrameGreetingPanel)
questButton.text = NewFrame("FontString")
function questButton:GetFontString() return self.text end
questButton.text:SetTextColor(0, 0, 0)
QuestFrameGreetingPanel.active[questButton] = true
QuestFrameGreetingPanel:Show()
check(questButton.text.color[1] == 1 and questButton.text.fixedColor == true, "quest list names white too")
end
check(SomeOtherAddonFrame.NineSlice.alpha == nil, "windows not on the list are left alone")
-- Windows Blizzard loads later.
FakeWindow("AuctionHouseFrame")
Fire("ADDON_LOADED", "Blizzard_AuctionHouseUI")
check(AuctionHouseFrame.NineSlice.alpha == 0, "a window that loads later is skinned as it loads")
inCombat = true
FakeWindow("MacroFrame")
Fire("ADDON_LOADED", "Blizzard_MacroUI")
check(MacroFrame.NineSlice.alpha == nil, "in combat: waits")
inCombat = false
Fire("PLAYER_REGEN_ENABLED")
check(MacroFrame.NineSlice.alpha == 0, "...skinned when combat ends")
-- Colour and background.
local savedPlayer = unitState.player
unitState.player = { class = "DRUID" }
log.settings.STZXUI_SKINS_COLOUR:SetValue("CLASS")
check(EdgesOf(charWin)[1].colour[1] == 1 and EdgesOf(charWin)[1].colour[2] == 0.49, "edge in my class colour")
log.settings.STZXUI_SKINS_COLOUR:SetValue("BLACK")
check(EdgesOf(charWin)[1].colour[1] == 0, "or black")
log.settings.STZXUI_SKINS_OPACITY:SetValue(60)
check(winFill.colour[4] == 0.6, "background opacity")
log.settings.STZXUI_SKINS_COLOUR:SetValue("ACCENT")
log.settings.STZXUI_SKINS_OPACITY:SetValue(92)
-- Blizzard's coloured bars (Skills window, reputation, pet experience): the
-- fill is its own texture in a coloured picture Blizzard sets on each refresh.
;(function()
	local function ColouredBar(kind, parent)
		local bar = NewFrame(kind, nil, parent)
		bar:SetSize(160, 29)
		bar.FillArea = NewFrame("Frame", nil, bar)
		bar.track = bar:CreateTexture(nil, "BACKGROUND")
		bar.Fill = bar:CreateTexture(nil, "BORDER")
		bar.Mask = NewFrame("MaskTexture", nil, bar)
		bar.Fill.masks = { bar.Mask }
		bar.Text = bar:CreateFontString()
		function bar:SetFillPercent(p) self.Fill.w = p * 148 end
		function bar:SetFillTextureByColorType(t) self.Fill.texture = "atlas-" .. t; self.Fill.h = 15 end
		function bar:UpdateBarColor(c) self.Fill:SetVertexColor(c.r, c.g, c.b) end
		return bar
	end
	local panel = NewFrame("Frame", nil, UIParent)
	local row = NewFrame("Frame", nil, panel)
	local skill = ColouredBar("StatusBar", row)
	local rep = ColouredBar("Frame", row)
	local pet = ColouredBar("Frame", row)
	unitState.player = { class = "DRUID" }
	StzxUI.Skin.Controls(panel)
	check(skill.track.alpha == 0 and rep.track.alpha == 0, "coloured bars: Blizzard's rounded track hidden")
	check(skill.Fill.alpha ~= 0 and rep.Fill.alpha ~= 0, "...but the fill itself is kept (it shows progress)")
	check(skill.Fill.removedMask == skill.Mask, "...without its rounded mask")
	-- Skills: Blizzard's refresh sets the blue picture, then tints it white.
	skill:SetFillTextureByColorType(3); skill:UpdateBarColor(CreateColor(1, 1, 1)); skill:SetFillPercent(0.24)
	check(skill.Fill.texture == "Interface\\Buttons\\WHITE8x8", "skill bar: flat fill after Blizzard's refresh")
	check(math.abs(skill.Fill.vertex[1] - 0.75) < 0.01 and math.abs(skill.Fill.vertex[2] - 0.49 * 0.75) < 0.01,
		"skill bar in a deeper shade of my class colour, not white")
	check(skill.Fill.w == 0.24 * 148, "...still filled to the skill's progress")
	-- Reputation keeps its standing colour (setting on by default).
	rep:SetFillTextureByColorType(4); rep:UpdateBarColor(CreateColor(0.8, 0.13, 0.13))
	check(rep.Fill.vertex[1] == 0.8 and rep.Fill.vertex[2] == 0.13, "reputation bar keeps its standing colour")
	log.settings.STZXUI_SKINS_BARSTANDING:SetValue(false)
	check(math.abs(rep.Fill.vertex[1] - 0.75) < 0.01, "...or takes the bar colour with the setting off")
	log.settings.STZXUI_SKINS_BARSTANDING:SetValue(true)
	check(rep.Fill.vertex[1] == 0.8, "...and back")
	-- Pet experience: only a green picture, no tint: the bar colour.
	pet:SetFillTextureByColorType(2)
	check(math.abs(pet.Fill.vertex[1] - 0.75) < 0.01 and pet.Fill.texture == "Interface\\Buttons\\WHITE8x8",
		"pet experience bar in the bar colour too")
	log.settings.STZXUI_SKINS_BARCOLOUR:SetValue("ACCENT")
	local A = StzxUI.ACCENT
	check(math.abs(skill.Fill.vertex[3] - A.b * 0.75) < 0.01, "bar colour can be the StzxUI accent")
	log.settings.STZXUI_SKINS_BARCOLOUR:SetValue("CLASS")
end)()
unitState.player = savedPlayer
-- Zygor builds its window late; StzxUI waits for it, then re-colours it after each of Zygor's skin passes.
local zborder = NewFrame("Frame")
function zborder:SetBackdropColor(r, g, b, a) self.bg = { r, g, b, a } end
function zborder:GetBackdropColor() return unpack(self.bg) end
function zborder:SetBackdropBorderColor(r, g, b, a) self.edge = { r, g, b, a } end
function zborder:GetBackdropBorderColor() return unpack(self.edge) end
local zframe = NewFrame("Frame", "ZygorGuidesViewerFrame")
zframe.Border = zborder
function zframe:ApplySkin() -- Zygor's Stealth style, at its 80% opacity
	self.Border:SetBackdropColor(0, 0, 0, 0.8)
	self.Border:SetBackdropBorderColor(0.49, 0.49, 0.49, 0.8)
end
zframe:ApplySkin()
ZygorGuidesViewer = {}
TickAll(tickers)
check(zborder.edge[1] == 0.49, "Zygor not ready yet: left alone")
ZygorGuidesViewer.Frame = zframe
TickAll(tickers)
check(zborder.edge[1] == StzxUI.ACCENT.r and zborder.edge[4] == 0.8 and zborder.bg[1] == 0.06 and zborder.bg[4] == 0.8,
	"Zygor's window in StzxUI's colours, keeping Zygor's opacity")
zframe:ApplySkin() -- Zygor re-skins (e.g. style changed)
check(zborder.edge[1] == StzxUI.ACCENT.r, "...and again after Zygor re-skins")
log.settings.STZXUI_SKINS_COLOUR:SetValue("BLACK")
check(zborder.edge[1] == 0, "...following the edge colour setting")
log.settings.STZXUI_SKINS_COLOUR:SetValue("ACCENT")
ZygorGuidesViewer = nil
-- Blizzard's buff bar and Cooldown Manager in StzxUI's look (they work in fights; addons can't read auras then).
(function() -- its own function: this section is near Lua's 200-locals limit
	local buff, debuff = BuffFrame.auraFrames[1], DebuffFrame.auraFrames[1]
	buff:Update({ auraType = "Buff", texture = 1 })
	debuff:Update({ auraType = "Debuff", texture = 2, debuffType = "Magic" })
	local function EdgeOf(b)
		for _, t in ipairs(b.childList) do if t.kind == "Texture" and t.colour and t.layer == "BACKGROUND" then return t end end
	end
	check(buff.Icon.texCoord[1] == 0.08 and EdgeOf(buff).colour[1] == 0 and buff.TempEnchantBorder.alpha == 0,
		"buff bar: square cropped icons with a thin black edge")
	check(debuff.DebuffBorder.alpha == 0 and EdgeOf(debuff).colour[3] == 1, "debuffs edged in their type's colour (Magic: blue)")
	debuff:Update({ auraType = "Debuff", texture = 3, debuffType = SECRET })
	check(EdgeOf(debuff).colour[1] == 0.8, "...red when the game hides the type (in fights)")
	debuff:Update({ auraType = "DeadlyDebuff", texture = 4, debuffType = "Curse" })
	check(EdgeOf(debuff).colour[1] == 0.6 and EdgeOf(debuff).colour[3] == 1, "...deadly debuffs too (Curse: purple)")
	local icon = BuffIconCooldownViewer.active[1]
	check(icon.Icon.removedMask and icon.Icon.texCoord[1] == 0.08 and icon.ring.alpha == 0
		and icon.Cooldown.swipeTexture == "Interface\\Buttons\\WHITE8x8", "Cooldown Manager icons: square, no gold ring, flat swipe")
	local later = BuffIconCooldownViewer:NewItem()
	check(later.ring.alpha == 0 and later.Icon.texCoord[1] == 0.08, "...also icons Blizzard adds later")
	local barItem = BuffBarCooldownViewer.active[1]
	check(barItem.Icon.Icon.texCoord[1] == 0.08 and barItem.ring.alpha == 0 and barItem.Bar.BarBG.alpha == 0
		and barItem.Bar.colour[2] == 0.5, "Cooldown Manager bars: flat (Blizzard's colour kept), square icon")
	check(log.settings.STZXUI_SKINS_AURAS, "an option for it")
end)()
log.prints = {}
SlashCmdList.STZXUI("skins")
check(lastPrint():find("0 more windows skinned", 1, true), "/stzx skins")
end

---------------------------------------------------------------------------
-- 32. Tooltip
---------------------------------------------------------------------------
do
	StartGame(nil)
	local TT = StzxUI:GetModule("Tooltip")
	local function TopEdge(frame)
		for _, f in ipairs(frames) do
			if f.kind == "Texture" and f.colour and f.points[1] and f.points[1].rel == frame and f.h == 1
				and f.points[1].point == "TOPLEFT" and f.points[2] and f.points[2].point == "TOPRIGHT" then return f end
		end
	end
	check(TT.enabled and Category("Tooltip"), "Tooltip section and page")
	check(GameTooltip.NineSlice.alpha == 0 and ItemRefTooltip.NineSlice.alpha == 0 and TopEdge(GameTooltip),
		"tooltips in StzxUI's look")
	SharedTooltip_SetBackdropStyle(GameTooltip) -- Blizzard re-applies its art
	check(GameTooltip.NineSlice.alpha == 0, "...and it stays")
	check(GameTooltipStatusBar.barTex == "Interface\\Buttons\\WHITE8x8" and GameTooltipStatusBar.h == 5, "slim flat health bar")
	check(GameTooltipText.font[2] == 13 and GameTooltipHeaderText.font[2] == 15 and GameTooltipTextSmall.font[2] == 11,
		"bigger tooltip text (13)")
	log.settings.STZXUI_TOOLTIP_TEXTSIZE:SetValue(16)
	check(GameTooltipText.font[2] == 16 and GameTooltipHeaderText.font[2] == 18, "text size slider")
	-- Items: edge in the quality colour; back to the skin colour for the next.
	ShowItemTooltip(6256)
	check(TopEdge(GameTooltip).colour[1] == 0.64, "epic item: purple edge")
	local lines = ShowItemTooltip(2770)
	check(TopEdge(GameTooltip).colour[1] == StzxUI.ACCENT.r and #lines == 0, "plain item: skin edge again, no extra lines by default")
	log.settings.STZXUI_TOOLTIP_SHOWITEMLEVEL:SetValue(true)
	log.settings.STZXUI_TOOLTIP_SHOWIDS:SetValue(true)
	lines = table.concat(ShowItemTooltip(6256, "|Hitem:6256|h"), "/")
	check(lines:find("Item level 33", 1, true) and lines:find("Item ID 6256", 1, true), "item level and item ID")
	check(table.concat(ShowSpellTooltip(172), "/"):find("Spell ID 172", 1, true), "spell ID")
	-- Units: who they're targeting (out of combat), class-coloured edge for players.
	units.mouseover = { name = "Gorvak", isPlayer = true }
	unitState.mouseover = { class = "SHAMAN" }
	units.mouseovertarget = { name = "Strikezx", isPlayer = true }
	unitState.mouseovertarget = { class = "DRUID" }
	lines = table.concat(ShowUnitTooltip("mouseover"), "/")
	check(TopEdge(GameTooltip).colour[3] == 0.87, "player: edge in their class colour")
	check(lines:find("Target: Strikezx", 1, true) and GameTooltip.lastLineColour[1] == 1 and GameTooltip.lastLineColour[2] == 0.49,
		"who they're targeting, in that player's class colour")
	inCombat = true
	lines = table.concat(ShowUnitTooltip("mouseover"), "/")
	inCombat = false
	check(not lines:find("Target:", 1, true), "no target line in combat (names are hidden from addons)")
	units.mouseovertarget = { name = SECRET }
	lines = table.concat(ShowUnitTooltip("mouseover"), "/")
	check(not lines:find("Target:", 1, true), "a hidden (secret) name is never compared or shown")
	units.mouseover, units.mouseovertarget, unitState.mouseover, unitState.mouseovertarget = nil, nil, nil, nil
	-- Edge colour follows the Skins setting.
	log.settings.STZXUI_SKINS_COLOUR:SetValue("BLACK")
	ShowItemTooltip(2770)
	check(TopEdge(GameTooltip).colour[1] == 0, "tooltip edge follows the Skins edge colour")
	log.settings.STZXUI_SKINS_COLOUR:SetValue("ACCENT")
end

---------------------------------------------------------------------------
-- 33. Unit frames: length
---------------------------------------------------------------------------
do
	StartGame(nil)
	local pf, tf = StzxUIPlayerFrame, StzxUITargetFrame
	check(pf.w == 230 and tf.w == 230, "player and target frames start 230 long")
	log.settings.STZXUI_UNITFRAMESPLAYER_WIDTH:SetValue(300)
	check(pf.w == 300 and pf.auraContainer.w == 300 and StzxUI.movers.PlayerFrame.w == 300,
		"Length: the frame, its buffs row and its move-mode box follow")
	check(tf.w == 230, "...and only that frame (the target keeps its own length)")
	inCombat = true
	log.settings.STZXUI_UNITFRAMESPLAYER_WIDTH:SetValue(250)
	check(pf.w == 300, "in combat: waits (secure frame)")
	inCombat = false
	Fire("PLAYER_REGEN_ENABLED")
	check(pf.w == 250, "...changes when combat ends")
	-- Move mode: Ctrl + mouse wheel for length, plain wheel still scales.
	StzxUI:EnterMoveMode()
	local box = StzxUI.movers.PlayerFrame.overlay
	ctrlDown = true
	Script(box, "OnMouseWheel", 1)
	ctrlDown = false
	check(pf.w == 260 and StzxUI:GetModule("UnitFrames").db.player.width == 260, "Ctrl + mouse wheel: 10 px longer, saved")
	Script(box, "OnMouseWheel", 1)
	check(pf.w == 260 and StzxUI:GetMoverScale(StzxUI.movers.PlayerFrame) == 1.05, "plain mouse wheel still grows the whole frame")
	StzxUI:ExitMoveMode()
	StzxUI:ResetMover("PlayerFrame")
end

---------------------------------------------------------------------------
-- 8. Slash commands
---------------------------------------------------------------------------
SlashCmdList.STZXUI("profile")
check(lastPrint():find("'Default'", 1, true), "/stzx profile names the profile")
SlashCmdList.STZXUI("thanks Cheers %s!")
check(StzxUI:GetModule("Social").db.thankMessage == "Cheers %s!", "/stzx thanks still works")
SlashCmdList.STZXUI("help")
local helpText = table.concat(log.prints, "\n")
check(helpText:find("/stzx move", 1, true) and helpText:find("/stzx profile", 1, true), "/stzx help lists move and profile")
---------------------------------------------------------------------------
-- 26. StzxUI options window
---------------------------------------------------------------------------
SlashCmdList.STZXUI("")
local OW = StzxUIOptions
check(OW and OW.shown and OW.pageTitle.text == "General", "/stzx opens StzxUI's own window on General")
check(OW.pageText.text == "Colours, chat notices and the login splash.", "each page has a one-line description")
local titles = {}
for i, b in ipairs(OW.pageButtons) do titles[i] = b.entry.title end
check(titles[1] == "General" and titles[2] == "Modules" and titles[3] == "Profiles" and titles[4] == "Unit Frames"
	and #titles >= 12, "pages in tab order: General's three first, then Frames' pages")
;(function() -- (its own function: the main chunk is at Lua's 200-local limit)
-- Find a shown row by its label.
local function RowFor(label)
	for _, f in ipairs(frames) do
		if f.item and f.item.label == label and f.shown and f.parent == OW.content then return f end
	end
end
local function Pills()
	local list = {}
	for _, f in ipairs(frames) do
		if f.parent == OW.pills and f.shown and f.section then list[#list + 1] = f end
	end
	table.sort(list, function(a, b) return (a.points[1].y > b.points[1].y) or (a.points[1].y == b.points[1].y and a.points[1].x < b.points[1].x) end)
	return list
end
local function PillNames()
	local names = {}
	for _, pill in ipairs(Pills()) do names[#names + 1] = pill.section end
	return table.concat(names, ",")
end
local function Entry(title)
	for _, b in ipairs(OW.pageButtons) do if b.entry.title == title then return b.entry end end
end
local function SectionNames(title)
	local names = {}
	for _, section in ipairs(StzxUI.OptionSections(Entry(title))) do names[#names + 1] = section.name end
	return table.concat(names, ",")
end
do -- Tabs along the top; the sidebar lists the open tab's pages only.
	local byTitle, tabs = {}, {}
	for _, b in ipairs(OW.pageButtons) do byTitle[b.entry.title] = b end
	for _, tab in ipairs(OW.tabButtons) do tabs[tab.name] = tab end
	check(#tabs.More.pages == 0 and not tabs.More.shown, "every page sits in a named tab (no More tab)")
	check(tabs.General.shown and tabs.Frames.shown and tabs.History.shown
		and tabs.Frames.points[1].x > tabs.General.points[1].x and tabs.Look.points[1].x > tabs.Frames.points[1].x,
		"tabs in a row along the top: General, Frames, Look ...")
	check(tabs.General.points[1].x == 190 and tabs.History.points[1].x + tabs.History.w <= OW.w,
		"tabs start in line with the sidebar's edge and the last one fits inside the window")
	check(OW.w == 960 and OW.h == 640, "a roomier window (960 x 640)")
	local rounded = 0
	for _, region in ipairs({ tabs.Frames:GetRegions() }) do
		if region.texture and tostring(region.texture):find("tab%-rounded%.png") then rounded = rounded + 1 end
	end
	check(rounded == 3 and tostring(tabs.Frames.selected.texture):find("tab%-rounded%.png"),
		"tabs are drawn with the rounded-top texture (base, hover, open)")
	check(StzxUI.Skin.IsSkinned(OW.moveButton) and StzxUI.Skin.IsSkinned(OW.testButton) and StzxUI.Skin.IsSkinned(OW.search)
		and StzxUI.Skin.IsSkinned(OW.reloadButton), "Move mode, Test frames, Reload UI and the search box wear StzxUI's look")
	check(OW.profile.text:find("Default", 1, true), "the sidebar's foot names the profile")
	check(tabs.General.selected.shown and not tabs.Frames.selected.shown, "the General tab is open")
	check(byTitle.General.shown and byTitle.Modules.shown and byTitle.Profiles.shown and not byTitle.Skins.shown
		and not byTitle["Unit Frames"].shown, "the sidebar shows only General's pages")
	check(byTitle.General.mark.shown and not byTitle.Modules.mark.shown, "an accent bar marks the open page")
	StzxUI:ShowOptionsPage("Nameplates")
	check(tabs.Frames.selected.shown and not tabs.General.selected.shown and byTitle.Nameplates.shown
		and byTitle["Unit Frames"].shown and not byTitle.General.shown, "opening a page opens its tab (Frames)")
	StzxUI:ShowOptionsTab("Gameplay")
	check(OW.pageTitle.text == "Quests" and byTitle.Helpers.shown and not byTitle.Nameplates.shown,
		"a tab opens on its first page")
	local lowest = 0
	for _, b in ipairs(OW.pageButtons) do if b.shown then lowest = math.min(lowest, b.points[1].y) end end
	check(lowest > -(OW.h - 80), "...and the biggest tab's list fits above the profile and Reload UI")
	StzxUI:ShowOptionsTab("Frames")
	check(OW.pageTitle.text == "Nameplates", "...and each tab remembers the page you had open in it")
	Script(tabs.Look, "OnClick")
	check(tabs.Look.selected.shown and byTitle["Info Bar"].shown and not byTitle.Welcome,
		"clicking a tab opens it; Look has the Info Bar, Welcome is no page of its own")
	-- Fewer sidebar pages: small ones joined bigger ones as section tabs.
	for _, gone in ipairs({ "Sections", "Info & Data Bars", "Rare Alerts", "Action Bars", "Minimap", "Bags", "Fishing",
		"Reminders", "Threat Meter", "World PvP", "Battlegrounds", "Moving Windows", "Blizzard Frames", "Info" }) do
		check(not byTitle[gone], "no page of its own any more: " .. gone)
	end
	check(SectionNames("Bars, Map & Bags") == "Action Bars,Minimap,Bags", "Bars, Map & Bags: Action Bars, Minimap, Bags tabs")
	check(SectionNames("Helpers") == "Convenience,Reminders,Fishing", "Helpers: Convenience, Reminders, Fishing tabs")
	check(SectionNames("Combat") == "General,Threat,Swing Timer,Marker Wheel", "Combat: General, Threat, Swing Timer, Marker Wheel")
	check(SectionNames("PvP") == "World PvP,Battlegrounds", "PvP: World PvP, then Battlegrounds")
	check(SectionNames("Moving Frames") == "Windows,Move Mode,Blizzard Frames", "Moving Frames: Windows, Move Mode, Blizzard Frames")
	check(SectionNames("General") == "General,Splash", "General: General, then the splash")
	check(SectionNames("Party & Raid") == "General,Party,Raid,Click-casting", "Party & Raid: General, Party, Raid, Click-casting")
	local threatCards = {}
	for _, section in ipairs(StzxUI.OptionSections(Entry("Combat"))) do
		if section.name == "Threat" then
			for _, card in ipairs(section.cards) do threatCards[#threatCards + 1] = card.header.label end
		end
	end
	check(table.concat(threatCards, ",") == "Threat check,Threat meter,Aggro warning", "Combat's Threat tab holds three cards")
	StzxUI:ShowOptionsPage("General")
end

-- Section tabs (pills) and cards.
StzxUI:ShowOptionsPage("Unit Frames")
check(PillNames() == "General,HUD,Player,Target,Focus,ToT,Pet", "Unit Frames: a section tab per part")
check(Pills()[1].selected and StzxUI:OptionsSection() == "General" and RowFor("Frame style") and not RowFor("Portrait"),
	"the first section shows; the others wait behind their tabs")
for _, pill in ipairs(Pills()) do if pill.section == "Target" then Script(pill, "OnClick") end end
check(StzxUI:OptionsSection() == "Target" and RowFor("Enable") and RowFor("Combo points") and RowFor("Threat"),
	"clicking a section tab shows its card")
check(RowFor("Combo points").line.shown and not RowFor("Enable").line.shown,
	"options under a switch are indented with an accent line (fly-out)")
check(RowFor("Combo points").desc.text == "Five pips under the frame; the fifth is red.", "a grey line under each option says what it does")
-- Fly-outs: switching off hides what's under it.
local enable = RowFor("Enable")
check(enable.check.track and enable.check.knob, "switches are slide switches (a track and a knob)")
enable.check:SetChecked(false)
Script(enable.check, "OnClick")
check(StzxUIDB.profiles.Default.modules.UnitFrames.target.enabled == false and not RowFor("Combo points")
	and not RowFor("Portrait"), "a switch off: its options fold away")
if DialogShown() then StzxUIDialog:Hide() end
RowFor("Enable").check:SetChecked(true)
Script(RowFor("Enable").check, "OnClick")
if DialogShown() then StzxUIDialog:Hide() end

-- Key fields: click, then press the key (the marker wheel's Key).
StzxUI:ShowOptionsPage("Combat", "Marker Wheel")
local keyRow = RowFor("Key")
check(keyRow and keyRow.item.kind == "keybind" and keyRow.button.label.text == "None", "Marker wheel: a key field, not a dropdown")
local keyField = keyRow.button
Script(keyField, "OnMouseDown", "LeftButton")
check(keyField.listening and keyField.keyboard and keyField.propagate == false
	and keyField.label.text:find("Press a key"), "click it: it listens for a key")
Script(keyField, "OnKeyDown", "LSHIFT")
check(keyField.listening, "...a modifier alone waits for the key itself")
local oldAction = GetBindingAction
function GetBindingAction(key) if key == "SHIFT-F" then return "TOGGLEAUTORUN" end return "" end
log.prints = {}
shiftDown = true
Script(keyField, "OnKeyDown", "F")
shiftDown = false
GetBindingAction = oldAction
local mwdb = StzxUIDB.profiles.Default.modules.MarkerWheel
check(mwdb.key == "SHIFT-F" and not keyField.listening and keyField.label.text == "SHIFT-F",
	"Shift + F: saved as the game's SHIFT-F")
check(table.concat(log.prints, " "):find("also bound to TOGGLEAUTORUN"), "...and you're told what else that key did")
Script(keyField, "OnMouseDown", "LeftButton")
Script(keyField, "OnMouseDown", "Button4")
check(mwdb.key == "BUTTON4", "side mouse button 4 works")
Script(keyField, "OnMouseDown", "LeftButton")
Script(keyField, "OnKeyDown", "ESCAPE")
check(mwdb.key == "BUTTON4" and not keyField.listening and not keyField.keyboard, "Escape cancels")
Script(keyField, "OnMouseDown", "RightButton")
check(mwdb.key == "" and keyField.label.text == "None", "right-click clears")
inCombat = true; log.prints = {}
Script(keyField, "OnMouseDown", "LeftButton")
check(not keyField.listening and lastPrint():find("combat"), "no listening in a fight")
inCombat = false
StzxUI:ShowOptionsPage("Unit Frames", "Target")
check(RowFor("Combo points") and RowFor("Portrait"), "...and fly out again when it's on")
-- Merged dropdown: Auras writes the old switches.
local auras = RowFor("Auras")
check(auras and auras.button.text == "Buffs and debuffs", "Auras: one dropdown for buffs, debuffs and only mine")
Script(auras.button, "OnClick")
local tdb = StzxUIDB.profiles.Default.modules.UnitFrames.target
check(RowFor("Auras").button.text == "Buffs and my debuffs" and tdb.onlyMine == true and tdb.showBuffs == true
	and tdb.showDebuffs == true, "...picking one writes the saved switches as before")
log.settings.STZXUI_UNITFRAMESTARGET_AURAS:SetValue("NONE")
StzxUI:RefreshOptionsWindow()
check(tdb.showBuffs == false and tdb.showDebuffs == false and not RowFor("Icon size"), "None: aura size and position fold away")
log.settings.STZXUI_UNITFRAMESTARGET_AURAS:SetValue("ALL")
-- The HUD card only offers its options while a HUD style is picked.
for _, pill in ipairs(Pills()) do if pill.section == "HUD" then Script(pill, "OnClick") end end
check(not RowFor("Weight"), "HUD tab with Classic frames: no HUD options, just the card saying how to get them")
StzxUIDB.profiles.Default.modules.UnitFrames.hudStyle = "ARCS"
StzxUI:RefreshOptionsWindow()
check(RowFor("Weight") and RowFor("Height") and not RowFor("Target auras") == false, "a HUD style picked: its options show")
StzxUIDB.profiles.Default.modules.UnitFrames.hudStyle = "CLASSIC"

-- Writes go through the same settings as Blizzard's panel.
StzxUI:ShowOptionsPage("Nameplates")
local widthRow = RowFor("Width")
check(OW.pageTitle.text == "Nameplates" and widthRow and widthRow.slider.value == StzxUIDB.profiles.Default.modules.Nameplates.width,
	"a page shows its options with current values")
Script(widthRow.slider, "OnValueChanged", 150, true)
check(StzxUIDB.profiles.Default.modules.Nameplates.width == 150 and log.settings.STZXUI_NAMEPLATES_WIDTH:GetValue() == 150,
	"slider writes through the same setting as Blizzard's panel")
check(widthRow.value.text == "150", "...and shows its value in the box beside it")
log.settings.STZXUI_NAMEPLATES_HEALTHTEXT:SetValue("PERCENT")
local ht = RowFor("Health text")
Script(ht.button, "OnClick")
check(StzxUIDB.profiles.Default.modules.Nameplates.healthText == "NUMBER" and RowFor("Health text").button.text == "Number",
	"dropdown picks the next choice (the game's pop-up menu in game)")
for _, pill in ipairs(Pills()) do if pill.section == "Combat" then Script(pill, "OnClick") end end
local outline = RowFor("Target outline")
outline.check:SetChecked(false)
Script(outline.check, "OnClick")
check(StzxUIDB.profiles.Default.modules.Nameplates.targetOutline == false, "switch writes through too")
StzxUI:ShowOptionsPage("Modules")
check(PillNames() == "Frames,Look,Gameplay,PvP & History", "Modules page: a tab per group")
for _, pill in ipairs(Pills()) do if pill.section == "Gameplay" then Script(pill, "OnClick") end end
check(RowFor("Fishing") and RowFor("Fishing").check.checked, "Modules page: a switch per module")
-- Search: every page, fly-outs included; a result's card title opens its page and section.
OW.search:SetText("combo points")
Script(OW.search, "OnTextChanged")
check(OW.pageTitle.text:find("Search: ", 1, true) and RowFor("Combo points"), "search finds options on every page")
local jump
for _, f in ipairs(frames) do
	if f.parent == OW.content and f.shown and f.jump and f.jump.page == "Unit Frames" then jump = f end
end
check(jump and jump.title.text == "Unit Frames  >  Target frame", "a result card is titled page > card (the section too when the card's name doesn't say it)")
Script(jump.jump, "OnClick")
check(OW.pageTitle.text == "Unit Frames" and StzxUI:OptionsSection() == "Target" and OW.search:GetText() == "",
	"...and clicking it opens that page on that section")
end)()
StzxUI:ShowOptionsPage("General")
-- Esc > Options > AddOns > StzxUI: a welcome page with a way into the window.
local landing = Category("StzxUI").frame
check(landing == StzxUISettingsLanding and Category("General").parent == Category("StzxUI"),
	"StzxUI's AddOns entry is a welcome page; options are on sub-pages")
landing:Hide(); landing:Show()
-- The welcome page's title is now brand art (two white wordmark textures),
-- not a fontstring: STZX tinted to the accent, UI left white.
local function texturesOf(f)
	local t = {}
	for _, x in ipairs(frames) do if x.parent == f and x.kind == "Texture" then t[#t + 1] = x end end
	return t
end
local function hasWordmark(root)
	for _, tex in ipairs(texturesOf(root)) do
		if tex.texture and tex.texture:find("wordmark-stzx", 1, true) then return tex end
	end
end
local brandTex = hasWordmark(landing.title)
check(landing.title and brandTex
	and (brandTex.vertex[1] - StzxUI.ACCENT.r) ^ 2 < 1e-6 and (brandTex.vertex[3] - StzxUI.ACCENT.b) ^ 2 < 1e-6,
	"welcome page: the title is the brand art, tinted to the accent")
-- UI half stays white; and the art re-tints on show (accent changes after a reload).
local uiTex
for _, x in ipairs(texturesOf(landing.title)) do if x.texture:find("wordmark-ui", 1, true) then uiTex = x end end
check(uiTex and not uiTex.vertex, "...UI half stays white")
do
	local saved = { StzxUI.ACCENT.r, StzxUI.ACCENT.g, StzxUI.ACCENT.b }
	StzxUI.ACCENT.r, StzxUI.ACCENT.g, StzxUI.ACCENT.b = 1, 0, 0
	landing.title:GetScript("OnShow")()
	check(brandTex.vertex[1] == 1 and brandTex.vertex[2] == 0, "...and re-tints to a changed accent on show")
	StzxUI.ACCENT.r, StzxUI.ACCENT.g, StzxUI.ACCENT.b = saved[1], saved[2], saved[3]
end
check(not hasWordmark(landing) and landing.title.kind == "Frame", "the art title replaced the text title")
local landingText = {}
for _, f in ipairs(frames) do if f.parent == landing and f.kind == "FontString" then landingText[#landingText + 1] = f.text end end
local all = table.concat(landingText, " | ")
check(all:find("Version: development copy") and all:find("Unit frames, party"),
	"welcome page: version and what StzxUI does")
check(not all:find("Stzx|rUI", 1, true), "...and no text title left behind")
check(all:find("Modules on:|r Social, Info"), "...and which modules are on")
-- The options window's title bar carries the same brand art.
local owBrandTex = hasWordmark(StzxUIOptions.brand)
check(owBrandTex and (owBrandTex.vertex[1] - StzxUI.ACCENT.r) ^ 2 < 1e-6,
	"options window title bar: brand art tinted to the accent")
OW:Hide()
SettingsPanel.shown = true
landing.open:Click()
check(OW.shown and not SettingsPanel.shown, "its big button opens StzxUI's window (and closes Blizzard's)")
landing.move:Click()
check(StzxUI.moveMode, "...and it has a Move mode button")
StzxUI:ExitMoveMode()
StzxUI:OpenBlizzardSettings()
check(log.opened ~= nil, "Blizzard's panel still opens on StzxUI")

---------------------------------------------------------------------------
-- 34. Helpers: merchants, looting, NPC chat, errors
---------------------------------------------------------------------------
;(function()
	StzxUIDB = nil
	StartGame(nil)
	local H = StzxUI:GetModule("Helpers")
	check(H.enabled and Category("Helpers"), "Helpers section and options page")
	-- Grey items sold when a merchant opens, with a line saying so.
	containers[0] = { { 111, 2, "[Grey]", 0 }, { 222, 1, "[Green]", 2 }, { 333, 1, "[Worthless]", 0 } }
	extra.sellPrice = { [111] = 50, [222] = 500 }
	log.prints = {}
	Fire("MERCHANT_SHOW")
	TickAll(tickers)
	check(log.used and #log.used == 1 and log.used[1] == "0:1", "sells greys (only greys worth something)")
	check(lastPrint():find("sold 1 grey item for 100c", 1, true), "...and says what it got")
	Fire("MERCHANT_CLOSED")
	-- An item moved into a grey's slot while selling isn't sold.
	containers[0] = { { 111, 2, "[Grey]", 0 } }
	extra.sellPrice = { [111] = 50 }
	log.used = nil
	Fire("MERCHANT_CLOSED"); Fire("MERCHANT_SHOW")
	containers[0][1] = { 999, 1, "[Your epic]", 4 }
	TickAll(tickers)
	check(log.used == nil, "...and never an item you moved into that slot meanwhile")
	Fire("MERCHANT_CLOSED")
	containers[0], extra.sellPrice = nil, nil
	-- Repair: your gold, or the guild's.
	extra.canRepair, extra.repairCost, money = true, 500, 1000
	Fire("MERCHANT_SHOW")
	check(log.repaired == "own" and lastPrint():find("repaired for 500c", 1, true), "repairs, and says what it cost")
	log.repaired = nil
	H.db.repairGuild, extra.guildRepair = true, true
	Fire("MERCHANT_SHOW")
	check(log.repaired == "guild", "...with guild funds first when allowed")
	log.repaired, extra.guildAllowance = nil, 200
	Fire("MERCHANT_SHOW")
	check(log.repaired == "own", "...your own gold when the guild's daily limit is too low")
	extra.guildAllowance = nil
	log.repaired = nil
	H.db.repairGuild, extra.guildRepair, money = false, false, 100
	Fire("MERCHANT_SHOW")
	check(log.repaired == nil and lastPrint():find("not enough gold", 1, true), "...not when you can't afford it")
	extra.canRepair, extra.repairCost, money = nil, nil, 0
	Fire("MERCHANT_CLOSED")
	-- Faster looting (auto loot on).
	cvars.autoLootDefault = "1"
	lootWindow = { 1, 2, 3 }
	Fire("LOOT_READY")
	check(log.looted and #log.looted == 3, "faster looting: every slot taken at once")
	cvars.autoLootDefault, lootWindow, log.looted = nil, {}, nil
	now = now + 1
	Fire("LOOT_READY")
	check(log.looted == nil, "...only with auto loot on")
	-- One chat option, no quests: straight to it; Shift shows the chat.
	extra.gossipOptions = { { orderIndex = 1, name = "Show me where I can fly.", icon = 132057 } }
	Fire("GOSSIP_SHOW")
	check(log.gossipPicked == 1, "one-option NPC chat skipped (a flight master)")
	log.gossipPicked = nil
	extra.gossipOptions = { { orderIndex = 1, name = "I am ready.", icon = 132053 } }
	Fire("GOSSIP_SHOW")
	check(log.gossipPicked == nil, "...never a plain chat option (boss and event starters look like this)")
	extra.gossipOptions = { { orderIndex = 1, name = "Show me where I can fly.", icon = 132057 } }
	instance = { name = "Blackrock Depths", kind = "party", id = 230 }
	Fire("GOSSIP_SHOW")
	check(log.gossipPicked == nil, "...and never inside a dungeon or raid")
	instance = nil
	log.gossipPicked = nil
	shiftDown = true; Fire("GOSSIP_SHOW"); shiftDown = false
	check(log.gossipPicked == nil, "...not with Shift held")
	extra.gossipOptions = { { orderIndex = 1 }, { orderIndex = 2 } }
	Fire("GOSSIP_SHOW")
	check(log.gossipPicked == nil, "...not with two options")
	extra.gossipOptions = nil
	-- Quieter errors.
	check(UIErrorsFrame.typeOn[LE_GAME_ERR_OUT_OF_MANA] == false, "\"Not enough mana\" and friends hidden")
	log.settings.STZXUI_HELPERS_ERRORFILTER:SetValue(false)
	check(UIErrorsFrame.typeOn[LE_GAME_ERR_OUT_OF_MANA] == true, "...and back when switched off")
	UIErrorsFrame.typeOn = nil
	Reload()
	check(UIErrorsFrame.typeOn == nil, "...switched off, Blizzard's own choices aren't touched at all")
	log.settings.STZXUI_HELPERS_ERRORFILTER:SetValue(true)
	-- Blizzard's bank money display: stops listening for gold while the bank is closed.
	local bank = BankFrame or NewFrame("Frame", "BankFrame", UIParent)
	bank.BankPanel = bank.BankPanel or NewFrame("Frame", nil, bank)
	local display = NewFrame("Frame", nil, bank.BankPanel)
	bank.BankPanel.MoneyDisplay = display
	display:RegisterEvent("PLAYER_MONEY")
	bank.shown = true
	Fire("BANKFRAME_CLOSED")
	bank.shown = false
	RunAfters()
	check(not display.events.PLAYER_MONEY, "bank error fix: the bank's money display stops listening once the bank closes")
end)()

---------------------------------------------------------------------------
-- 35. Combat: timer, pet reminder, healers' mana
---------------------------------------------------------------------------
;(function()
	StzxUIDB = nil
	unitState.player.class = "WARLOCK"
	StartGame(nil)
	local C = StzxUI:GetModule("Combat")
	inCombat = true; Fire("PLAYER_REGEN_DISABLED")
	check(StzxUICombatTimer.shown, "combat timer shows when a fight starts")
	now = now + 65
	Script(StzxUICombatTimer, "OnUpdate", 1)
	check(StzxUICombatTimer.text.text == "1:05", "...counting the fight")
	inCombat = false; Fire("PLAYER_REGEN_ENABLED")
	now = now + 10
	Script(StzxUICombatTimer, "OnUpdate", 1)
	check(StzxUICombatTimer.shown and StzxUICombatTimer.text.text == "1:05", "...keeps the fight's length after it")
	RunAfters()
	check(not StzxUICombatTimer.shown, "...then goes")
	check(C.TimerText(3725) == "1:02:05", "long fights in hours")
	-- Pet reminder: warlock, no pet, out of combat.
	TickAll(tickers)
	check(StzxUIPetReminder.shown and StzxUIPetReminder.text.text == "Your pet is missing", "pet missing: reminder")
	unitState.pet = { hp = 100, hpMax = 100 }
	Fire("UNIT_PET", "player")
	check(not StzxUIPetReminder.shown, "...gone when the pet is out")
	unitState.pet.dead = true; TickAll(tickers)
	check(StzxUIPetReminder.text.text == "Your pet is dead", "...and says when it's dead")
	unitState.pet = nil
	extra.mounted = true; TickAll(tickers)
	check(not StzxUIPetReminder.shown, "...not while mounted")
	extra.mounted, extra.resting = nil, true; TickAll(tickers)
	check(not StzxUIPetReminder.shown, "...not in towns (unless you ask)")
	extra.resting = nil
	-- Healers' mana: the marked healer.
	group.kind, group.units = "party", { "party1", "party2" }
	units.party1 = { name = "Liala", surname = "Brightwood" }
	unitState.party1 = { class = "PRIEST", role = "HEALER", power = 50, powerMax = 100 }
	unitState.party2 = { class = "MAGE", power = 10, powerMax = 100 }
	Fire("GROUP_ROSTER_UPDATE")
	check(StzxUIHealerMana.shown and StzxUIHealerMana.rows[1].mana.text == "50%" and not StzxUIHealerMana.rows[2].shown,
		"healers' mana: the group's healer and their mana")
	unitState.party1.role = nil
	unitState.party2.class = "DRUID"
	Fire("GROUP_ROSTER_UPDATE")
	check(#C.Healers() == 2, "nobody marked: the classes that can heal")
	group.kind, group.units, unitState.party1, unitState.party2, units.party1 = nil, {}, nil, nil, nil
	Fire("GROUP_ROSTER_UPDATE")
	check(not StzxUIHealerMana.shown, "...gone out of a group")
	unitState.player.class = "SHAMAN"
end)()

---------------------------------------------------------------------------
-- 36. Reminders
---------------------------------------------------------------------------
;(function()
	StzxUIDB = nil
	unitState.player.class = "MAGE"
	extra.known = { [1459] = true, [2383] = true }
	extra.tracking = { { name = "Find Herbs", spellID = 2383, active = false } }
	auraState.player = { { auraInstanceID = 90, name = "Well Fed", duration = 1800, expirationTime = now + 70, icon = 1 } }
	StartGame(nil)
	local R = StzxUI:GetModule("Reminders")
	local text = table.concat(R.Lines(), " | ")
	check(text:find("Arcane Intellect is missing", 1, true), "reminder: a buff you know but don't have on")
	check(text:find("Well Fed runs out in 1m", 1, true), "...food running out")
	check(text:find("No herb or mineral tracking on", 1, true), "...gathering tracking off")
	check(StzxUIReminders.shown and StzxUIReminders.lines[1].text ~= nil, "shown in a small list")
	table.insert(auraState.player, { auraInstanceID = 91, name = "Spell 1459", duration = 1800, expirationTime = now + 1700 })
	extra.tracking[1].active = true
	text = table.concat(R.Lines(), " | ")
	check(not text:find("Arcane", 1, true) and not text:find("tracking", 1, true), "...gone once it's on")
	inCombat = true
	check(#R.Lines() == 0, "nothing in a fight")
	inCombat = false
	extra.resting = true
	check(#R.Lines() == 0, "nothing in towns (unless you ask)")
	extra.resting, extra.known, extra.tracking, auraState.player = nil, nil, nil, nil
	unitState.player.class = "SHAMAN"
end)()

---------------------------------------------------------------------------
-- 37. Quest helpers, gathering skill, mail to your alts
---------------------------------------------------------------------------
;(function()
	StzxUIDB = nil
	StartGame(nil)
	local Q = StzxUI:GetModule("Quests")
	check(not Q.db.autoAccept and not Q.db.autoTurnIn and Q.db.rewardValue, "auto quests off by default (reward values on)")
	Fire("QUEST_DETAIL")
	check(log.accepted == nil, "...so nothing is accepted until you switch it on")
	log.settings.STZXUI_QUESTS_AUTOACCEPT:SetValue(true)
	log.settings.STZXUI_QUESTS_AUTOTURNIN:SetValue(true)
	Fire("QUEST_DETAIL")
	check(log.accepted == 1, "quest accepted automatically once switched on")
	shiftDown = true; Fire("QUEST_DETAIL"); shiftDown = false
	check(log.accepted == 1, "...not with Shift held")
	extra.pvpQuest = true; Fire("QUEST_DETAIL"); extra.pvpQuest = nil
	check(log.accepted == 1, "...never a PvP-flagging quest")
	extra.completable = true; Fire("QUEST_PROGRESS"); extra.completable = nil
	check(log.completed == 1, "finished quest completed automatically")
	extra.choices = { { id = 101 }, { id = 102, count = 2 } }
	Fire("QUEST_COMPLETE")
	check(log.rewardTaken == nil, "...but never picks between reward choices")
	extra.choices = { { id = 101 } }
	Fire("QUEST_COMPLETE")
	check(log.rewardTaken == 1, "...takes the reward when there's no choice")
	log.rewardTaken = nil
	extra.questCost = 500; Fire("QUEST_COMPLETE"); extra.questCost = nil
	check(log.rewardTaken == nil, "...never pays gold to hand in")
	extra.gossipActive = { { questID = 4, isComplete = true, repeatable = true }, { questID = 5, isComplete = true } }
	Fire("GOSSIP_SHOW")
	check(log.questPicked == "active 5" and log.gossipPicked == nil,
		"NPC chat: a finished quest is handed in first (never a repeatable turn-in: it would use up your stacks)")
	extra.gossipActive, extra.gossipAvailable = nil, { { questID = 9, isTrivial = true }, { questID = 7 } }
	Fire("GOSSIP_SHOW")
	check(log.questPicked == "available 7", "...then a new quest is taken (not grey ones)")
	extra.gossipAvailable = nil
	-- Reward choices: what each sells for, the best with a coin.
	extra.choices = { { id = 101 }, { id = 102, count = 2 } }
	extra.sellPrice = { [101] = 100, [102] = 80 }
	QuestFrame.shown = true
	QuestInfoFrame.rewardsFrame = NewFrame("Frame", "QuestInfoRewardsFrame", QuestInfoFrame)
	QuestInfoFrame.rewardsFrame.RewardButtons = {}
	for i = 1, 2 do
		local b = NewFrame("Button", nil, QuestInfoFrame.rewardsFrame)
		b.type = "choice"; b:SetID(i)
		QuestInfoFrame.rewardsFrame.RewardButtons[i] = b
	end
	QuestInfo_Display()
	local function Marks(button)
		local price, coin
		for _, f in ipairs(button.childList) do
			if f.kind == "FontString" and f.shown ~= false then price = f.text end
			if f.kind == "Texture" and f.texture == "Interface\\MoneyFrame\\UI-GoldIcon" then coin = f.shown ~= false end
		end
		return price, coin
	end
	local p1, c1 = Marks(QuestInfoFrame.rewardsFrame.RewardButtons[1])
	local p2, c2 = Marks(QuestInfoFrame.rewardsFrame.RewardButtons[2])
	check(p1 == "100c" and p2 == "160c" and c2 and not c1, "reward choices show their vendor price; the best gets a coin")
	QuestFrame.shown = false
	extra.choices, extra.sellPrice = nil, nil
	check(Q.db.autoAccept and Q.db.rewardValue, "quest helpers each have their own switch")
	-- Gathering skill on tooltips.
	local T = StzxUI:GetModule("Tooltip")
	extra.skills = { { skillID = 186, rank = 130 } }
	GameTooltip.lines = {}
	T.OnObject(GameTooltip, { lines = { { leftText = "Iron Deposit" } } })
	check(GameTooltip.lines[#GameTooltip.lines] == "Requires Mining 125" and GameTooltip.lastLineColour[2] == 0.5,
		"ore vein: the skill it needs, orange (5 above it)")
	GameTooltip.lines = {}
	T.OnObject(GameTooltip, { lines = { { leftText = "Black Lotus" } } })
	check(GameTooltip.lines[1] == "Requires Herbalism 300" and GameTooltip.lastLineColour[1] == 0.8, "herb: needs a skill you don't have")
	check(T.SkinningNeeded(15) == 50 and T.SkinningNeeded(25) == 125 and T.SkinningNeeded(5) == 1, "skinning skill by level")
	extra.skills = nil
	-- Mail: your alts of the same faction, from the shared character list.
	StzxUIDB.characters["Alt Twoname"] = { class = "MAGE", faction = "Alliance" }
	StzxUIDB.characters["Grim Hordeling"] = { class = "WARRIOR", faction = "Horde" }
	Script(SendMailFrame, "OnShow")
	local names = {}
	for _, b in ipairs(StzxUIMailNames.buttons) do if b.shown ~= false then names[#names + 1] = b.name end end
	names = table.concat(names, ",")
	check(names:find("Alt Twoname", 1, true) and not names:find("Grim Hordeling", 1, true), "mail list: your same-faction alts")
end)()

---------------------------------------------------------------------------
-- 38. Skins round two: Questie, DBM, the quest tracker
---------------------------------------------------------------------------
;(function()
	StzxUIDB = nil
	StartGame(nil, function()
		-- Questie's tracker (a backdrop frame) and settings window.
		local qt = NewFrame("Frame", "Questie_BaseFrame", UIParent)
		function qt:SetBackdrop(b) self.backdrop = b end
		function qt:SetBackdropColor(r, g, b, a) self.bg = { r, g, b, a } end
		function qt:GetBackdropColor() return unpack(self.bg or { 0, 0, 0, 0.5 }) end
		function qt:SetBackdropBorderColor(r, g, b, a) self.edge = { r, g, b, a } end
		function qt:GetBackdropBorderColor() return unpack(self.edge or { 1, 1, 1, 0 }) end
		local qs = NewFrame("Frame", "QuestieStandaloneSettings", UIParent)
		qs:SetSize(675, 500)
		qs.NineSlice = NewFrame("Frame", nil, qs)
		-- Blizzard's quest tracker.
		local ot = NewFrame("Frame", "ObjectiveTrackerFrame", UIParent)
		ot.Header = NewFrame("Frame", nil, ot)
		ot.Header.Background = ot.Header:CreateTexture(nil, "BACKGROUND")
		ot.Header.Text = ot.Header:CreateFontString()
		local m = { Header = NewFrame("Frame", nil, ot) }
		m.Header.Background = m.Header:CreateTexture(nil, "BACKGROUND")
		m.Header.Text = m.Header:CreateFontString()
		ot.modules = { m }
		function ot:Update() self.Header.Background:SetAlpha(1) end
	end)
	check(QuestieStandaloneSettings.NineSlice.alpha == 0, "Questie's settings window in StzxUI's look")
	check(Questie_BaseFrame.backdrop.edgeSize == 1, "Questie's tracker: flat backdrop, thin edge")
	Questie_BaseFrame:SetBackdropBorderColor(1, 1, 1, 0.8) -- Questie shows its border
	check(Questie_BaseFrame.edge[1] == StzxUI.ACCENT.r and Questie_BaseFrame.edge[4] == 0.8, "...edge in the skin colour, Questie's alpha kept")
	-- DBM: its options window and bars appear later.
	local opt = NewFrame("Frame", "DBM_GUI_OptionsFrame", UIParent)
	opt:SetSize(800, 600)
	-- DBM lays Blizzard's border straight onto its window (pieces keyed on it, any layer).
	opt.TopLeftCorner = opt:CreateTexture(nil, "OVERLAY")
	opt.TopEdge = opt:CreateTexture(nil, "OVERLAY")
	local optClose = NewFrame("Button", "DBM_GUI_OptionsFrameClosePanelButton", opt)
	local bf = NewFrame("Frame", "DBT_Bar_1", UIParent)
	local bar = NewFrame("StatusBar", "DBT_Bar_1Bar", bf)
	local icon = NewFrame("Texture", "DBT_Bar_1BarIcon1", bar)
	TickAll(tickers)
	check(opt.TopLeftCorner.alpha == 0 and opt.TopEdge.alpha == 0, "DBM's options window skinned once it exists: no gold border")
	check(StzxUI.Skin.IsSkinned(optClose), "...and its close button in StzxUI's look")
	local edged = false
	for _, t in ipairs(bar.childList or {}) do if t.kind == "Texture" and t.colour and t.colour[4] == 1 and t.layer == "BACKGROUND" then edged = true end end
	check(edged and icon.texCoord[1] == 0.08, "DBM timer bars: thin black edge, square icons")
	-- Blizzard's tracker headers, kept that way after its updates.
	ObjectiveTrackerFrame:Update()
	check(ObjectiveTrackerFrame.Header.Background.alpha == 0 and ObjectiveTrackerFrame.Header.Text.color[1] == 1
		and ObjectiveTrackerFrame.modules[1].Header.Text.color[1] == StzxUI.ACCENT.r,
		"quest tracker: gold header art gone, white and accent headers")
end)()

---------------------------------------------------------------------------
-- 39. Battleground history
---------------------------------------------------------------------------
;(function()
	StzxUIDB, StzxUIBattlegroundsDB = nil, nil
	StartGame(nil)
	instance = { name = "Warsong Gulch", kind = "pvp", id = 489 }
	extra.scores = {
		{ name = "Someone Else", faction = 0, killingBlows = 9, honorableKills = 20, deaths = 1, honorGained = 300 },
		{ name = "Strikezx Kincrag", faction = 1, killingBlows = SECRET, honorableKills = SECRET, deaths = SECRET, honorGained = SECRET },
	}
	Fire("UPDATE_BATTLEFIELD_SCORE")
	check(#(StzxUIBattlegroundsDB and StzxUIBattlegroundsDB.matches or {}) == 0, "nothing noted while the match is on")
	extra.bgWinner = 1
	log.prints = {}
	Fire("UPDATE_BATTLEFIELD_SCORE")
	local m = StzxUIBattlegroundsDB.matches[1]
	check(m and m.map == "Warsong Gulch" and m.won and m.kb == nil and m.seconds == 900, "a win noted (numbers still hidden: result only)")
	check(lastPrint():find("Warsong Gulch", 1, true) and lastPrint():find("win", 1, true), "...and said in chat")
	extra.scores[2] = { name = "Strikezx Kincrag", faction = 1, killingBlows = 4, honorableKills = 12, deaths = 2, honorGained = 250 }
	Fire("UPDATE_BATTLEFIELD_SCORE")
	check(#StzxUIBattlegroundsDB.matches == 1 and m.kb == 4 and m.deaths == 2, "...numbers filled in once the game shows them (no double entry)")
	-- A second match, lost.
	Fire("PLAYER_ENTERING_WORLD")
	extra.bgWinner = 0
	Fire("UPDATE_BATTLEFIELD_SCORE")
	local report = StzxUI:GetModule("Battlegrounds").Report("Strikezx Kincrag")
	check(report:find("Warsong Gulch: 2 played, 1 won (50%)", 1, true) and report:find("Last matches:", 1, true),
		"history: win rate per battleground and the last matches")
	SlashCmdList.STZXUI("bg")
	check(DialogShown() and DialogText():find("Warsong Gulch", 1, true), "/stzx bg shows it")
	StzxUIDialog.cancelButton:Click()
	instance, extra.scores, extra.bgWinner = nil, nil, nil
end)()

---------------------------------------------------------------------------
-- 40. World PvP: enemies nearby, kill-on-sight
---------------------------------------------------------------------------
;(function()
	StzxUIDB, StzxUIWorldPvPDB = nil, nil
	StartGame(nil)
	local W = StzxUI:GetModule("WorldPvP")
	units.nameplate7 = { name = "Grim", surname = "Hordeling", isPlayer = true }
	unitState.nameplate7 = { enemy = true, level = 60, class = "ROGUE", guild = "Red Hand" }
	units.nameplate8 = { name = "Friendly", surname = "Fellow", isPlayer = true }
	unitState.nameplate8 = { level = 20, class = "MAGE" }
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate7")
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate8")
	check(StzxUIEnemiesNearby.shown and StzxUIEnemiesNearby.title.text == "Enemies nearby (1)"
		and StzxUIEnemiesNearby.rows[1].name.text:find("Grim Hordeling", 1, true), "enemies nearby: enemy players only, with full names")
	-- Right-click: kill-on-sight.
	Script(StzxUIEnemiesNearby.rows[1], "OnClick", "RightButton")
	check(W.OnList("grim hordeling") and StzxUIEnemiesNearby.rows[1].name.text:find("KoS", 1, true), "right-click puts them on the kill-on-sight list")
	log.raidWarning, log.prints = nil, {}
	now = now + 200 -- gone from the list, then seen again
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate7")
	check(log.raidWarning and log.raidWarning:find("Kill on sight: Grim Hordeling (60)", 1, true)
		and lastPrint():find("spotted", 1, true), "someone on the list seen: warning on screen and in chat")
	log.raidWarning = nil
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate7")
	check(log.raidWarning == nil, "...once a minute, not on every sighting")
	-- Names hidden by the game (in fights / PvP): nothing noted.
	units.nameplate9 = { name = SECRET, isPlayer = true }
	unitState.nameplate9 = { enemy = true }
	check(W.Note("nameplate9") == nil, "names the game hides aren't noted")
	-- First-name-only entries match any surname; slash commands.
	SlashCmdList.STZXUI("kos add Vex")
	check(W.OnList("Vex Darkmoon") and not W.OnList("Vexy Darkmoon"), "a first name on the list matches any surname")
	SlashCmdList.STZXUI("kos remove Vex")
	check(not W.OnList("Vex Darkmoon"), "/stzx kos add / remove")
	-- Editing the list in a box.
	SlashCmdList.STZXUI("kos")
	check(DialogShown() and StzxUIDialog.box:GetText():find("Grim Hordeling", 1, true), "/stzx kos opens the list to edit")
	StzxUIDialog.box:SetText("Grim Hordeling\nNew Enemy\n")
	StzxUIDialog.acceptButton:Click()
	check(W.OnList("new enemy") and W.OnList("grim hordeling") and #W.Names() == 2, "...one name per line")
	now = now + 400
	TickAll(tickers)
	check(not StzxUIEnemiesNearby.shown, "the list empties when nobody's been seen for a while")
	units.nameplate7, units.nameplate8, units.nameplate9 = nil, nil, nil
	unitState.nameplate7, unitState.nameplate8, unitState.nameplate9 = nil, nil, nil
end)()

---------------------------------------------------------------------------
-- 41. Rare and treasure alerts
---------------------------------------------------------------------------
;(function()
	StzxUIDB = nil
	StartGame(nil)
	units.nameplate11 = { name = "Foreman Rigger" }
	unitState.nameplate11 = { classification = "rareelite", level = 24 }
	log.raidWarning = nil
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate11")
	check(log.raidWarning == "Rare elite: Foreman Rigger (24)", "rare elite's nameplate: a warning")
	log.raidWarning = nil
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate11")
	check(log.raidWarning == nil, "...once, not every time its plate comes back")
	units.nameplate12 = { name = "Kobold Miner" }
	unitState.nameplate12 = { level = 7 }
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate12")
	check(log.raidWarning == nil, "ordinary creatures: nothing")
	extra.vignettes = { ["V-1"] = { name = "Battered Chest", type = 3, onMinimap = true, isDead = false, vignetteID = 77, objectGUID = "G1" } }
	Fire("VIGNETTE_MINIMAP_UPDATED", "V-1")
	check(log.raidWarning == "Treasure: Battered Chest", "a treasure on the minimap: a warning")
	log.raidWarning = nil
	log.settings.STZXUI_RARES_TREASURES:SetValue(false)
	extra.vignettes["V-2"] = { name = "Old Crate", type = 3, onMinimap = true, isDead = false, vignetteID = 78, objectGUID = "G2" }
	Fire("VIGNETTES_UPDATED")
	check(log.raidWarning == nil, "...with its own switch")
	extra.vignettes["V-3"] = { name = "Wanted: Bloodfist", type = 1, onMinimap = true, isDead = false, vignetteID = 79, objectGUID = "G3" }
	extra.vignettes["V-4"] = { name = "", type = 0, onMinimap = true, isDead = false, vignetteID = 80, objectGUID = "G4" }
	Fire("VIGNETTES_UPDATED")
	check(log.raidWarning == nil, "...never PvP bounty markers or nameless markers")
	extra.vignettes = nil
	units.nameplate11, units.nameplate12, unitState.nameplate11, unitState.nameplate12 = nil, nil, nil, nil
end)()

---------------------------------------------------------------------------
-- 41b. Rares found: the per-zone list, the StzxRares macro, map pins, the
-- info bar readout, the nameplate glow
---------------------------------------------------------------------------
;(function()
	StzxUIDB, StzxUIRaresDB = nil, nil
	-- The pretend Questie tracker from the skins test gets hooked again on every
	-- start; its stacked hooks make later starts very slow. Not needed from here.
	_G.Questie_BaseFrame = nil
	for i = #extra.macros, 1, -1 do extra.macros[i] = nil end
	mapPos = { 0.42, 0.61 }
	StartGame(nil)
	local R = StzxUI:GetModule("Rares")
	check(#extra.macros == 0, "rares: no macro made before the game has loaded yours")
	Fire("PLAYER_ENTERING_WORLD", false, true) -- (as after a /reload: no welcome splash)
	check(R.enabled and extra.macros[1] and extra.macros[1].name == "StzxRares" and extra.macros[1].perCharacter == true,
		"...it's made once you're in the world")
	check(extra.macros[1].body == "/stzx rares", "...saying 'none yet' while this zone has no rares")
	-- A rare's nameplate: remembered where you were, macro filled in.
	units.nameplate11 = { name = "Foreman Rigger" }
	unitState.nameplate11 = { classification = "rareelite", level = 24 }
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate11")
	local list = R.List(1429)
	check(#list == 1 and list[1].name == "Foreman Rigger" and list[1].kind == "Rare elite" and list[1].level == 24
		and list[1].x == 0.42 and list[1].y == 0.61, "a rare is remembered for this zone, where you were")
	check(StzxUIRaresDB.zones[1429].name == "Elwynn Forest", "...under the zone's name")
	check(extra.macros[1].body == "/cleartarget\n/targetexact Foreman Rigger\n/tm [exists] !4",
		"...and the macro targets it and puts a green triangle on it (cleared first, never toggled off)")
	-- A second one: newest last, so it wins if both are near.
	now = now + 120
	units.nameplate12 = { name = "Mother Fang" }
	unitState.nameplate12 = { classification = "rare", level = 10 }
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate12")
	check(extra.macros[1].body == "/cleartarget\n/targetexact Foreman Rigger\n/targetexact Mother Fang\n/tm [exists] !4",
		"...a second rare: one line each, the newest last")
	check(R.List(1429)[1].name == "Mother Fang", "the list: most recently seen first")
	-- Without marking.
	log.settings.STZXUI_RARES_MACROMARK:SetValue(false)
	check(extra.macros[1].body == "/targetexact Foreman Rigger\n/targetexact Mother Fang", "marking off: just the targeting lines")
	log.settings.STZXUI_RARES_MACROMARK:SetValue(true)
	-- Long lists stay inside the game's 255 characters, keeping the newest.
	local many = {}
	for i = 1, 20 do many[i] = { name = ("Rare Number %02d The Long Named"):format(i) } end
	local body = R.MacroBody(many, true)
	check(#body <= 255 and body:find("Number 01", 1, true) and not body:find("Number 20", 1, true)
		and body:find("^/cleartarget") and body:find("/tm %[exists%] !4$"), "a long list fits the 255-character limit, newest kept")
	-- In a fight: no macro edits; done when it ends.
	inCombat = true
	now = now + 60
	units.nameplate13 = { name = "Gruff Swiftbite" }
	unitState.nameplate13 = { classification = "rare", level = 12 }
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate13")
	check(#R.List(1429) == 3 and not extra.macros[1].body:find("Gruff", 1, true), "in a fight: remembered, macro left alone")
	inCombat = false
	Fire("PLAYER_REGEN_ENABLED")
	check(extra.macros[1].body:find("/targetexact Gruff Swiftbite\n/tm", 1, true), "...and filled in when the fight ends")
	-- The game hiding a rare's name in a fight: a nameless warning, the real one after.
	inCombat = true
	log.raidWarning = nil
	units.nameplate14 = { name = SECRET }
	unitState.nameplate14 = { classification = "rare", level = 15 }
	nameplates.nameplate14 = { namePlateUnitToken = "nameplate14" }
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate14")
	check(log.raidWarning == "A rare is nearby!" and #R.List(1429) == 3, "a rare whose name is hidden: a nameless warning")
	units.nameplate14 = { name = "Snarlflare" }
	now = now + 30
	inCombat = false
	log.raidWarning = nil
	Fire("PLAYER_REGEN_ENABLED")
	check(log.raidWarning == "Rare: Snarlflare (15)" and R.List(1429)[1].name == "Snarlflare",
		"...and its name, and the list, once the fight ends")
	nameplates.nameplate14 = nil
	-- Remembered for the account, through a reload.
	Reload()
	Fire("PLAYER_ENTERING_WORLD", false, true)
	R = StzxUI:GetModule("Rares")
	check(#R.List(1429) == 4, "the list survives a /reload")
	check(#extra.macros == 1, "...and the macro is reused, not made again")
	-- Another zone: its own (empty) list and macro.
	extra.mapID = 1436
	Fire("ZONE_CHANGED_NEW_AREA")
	check(extra.macros[1].body == "/stzx rares" and #R.List(1436) == 0, "a new zone: the macro follows it")
	log.prints = {}
	SlashCmdList.STZXUI("rares")
	check(lastPrint():find("no rares found in Westfall", 1, true), "/stzx rares: none here yet")
	extra.mapID = nil
	Fire("ZONE_CHANGED_NEW_AREA")
	log.prints = {}
	SlashCmdList.STZXUI("rares")
	check(table.concat(log.prints, "\n"):find("Foreman Rigger", 1, true), "/stzx rares lists this zone's rares")
	-- A minimap marker gets its own spot.
	extra.vignettes = { ["V-9"] = { name = "Lord Malathrom", type = 0, onMinimap = true, isDead = false, vignetteID = 90,
		objectGUID = "G9", vignetteGUID = "V-9", x = 0.7, y = 0.2 } }
	Fire("VIGNETTE_MINIMAP_UPDATED", "V-9")
	local lord
	for _, rare in ipairs(R.List(1429)) do if rare.name == "Lord Malathrom" then lord = rare end end
	check(lord and lord.x == 0.7 and lord.y == 0.2, "a rare marked on the minimap: filed at the marker's spot")
	extra.vignettes = nil
	-- Map pins: only this zone's map.
	check(#R.PinsFor(1429) == 5 and #R.PinsFor(1436) == 0, "map pins: this zone's rares only")
	log.settings.STZXUI_RARES_MAPPINS:SetValue(false)
	check(#R.PinsFor(1429) == 0, "...with their own switch")
	log.settings.STZXUI_RARES_MAPPINS:SetValue(true)
	-- Info bar readout and menu.
	Fire("PLAYER_ENTERING_WORLD")
	local readout = StzxUIInfoRares
	check(readout and readout.shown and readout.text.text:find("Rares", 1, true) and readout.text.text:find("5", 1, true),
		"info bar: 'Rares 5' for this zone")
	GameTooltip.lines = {}
	Script(readout, "OnEnter")
	local tip = table.concat(GameTooltip.lines, "\n")
	check(tip:find("Rares in Elwynn Forest", 1, true) and tip:find("Foreman Rigger", 1, true), "...hover: the list")
	Script(readout, "OnMouseUp", "LeftButton")
	check(StzxUIRareMenu and StzxUIRareMenu.shown and StzxUIRareButton5 and StzxUIRareButton5.shown,
		"...click: a menu with a row per rare")
	local row
	for i = 1, 5 do if _G["StzxUIRareButton" .. i].rare.name == "Foreman Rigger" then row = _G["StzxUIRareButton" .. i] end end
	check(row:GetAttribute("type1") == "macro"
		and row:GetAttribute("macrotext1") == "/cleartarget\n/targetexact Foreman Rigger\n/tm [exists] !4"
		and row:GetAttribute("type") == nil, "...left-click targets (and marks) it; nothing secure on right-click")
	Script(row, "PostClick", "RightButton")
	check(log.waypoint and log.waypoint.mapID == 1429 and log.waypoint.x == 0.42 and log.superTracked == true,
		"...right-click: a map waypoint where you saw it")
	check(not StzxUIRareMenu.shown, "...and the menu closes")
	inCombat = true; log.prints = {}
	Script(readout, "OnMouseUp", "LeftButton")
	check(not StzxUIRareMenu.shown and lastPrint():find("out of combat", 1, true), "...not in a fight")
	inCombat = false
	-- Forget.
	SlashCmdList.STZXUI("rares forget")
	check(#R.List(1429) == 0 and extra.macros[1].body == "/stzx rares" and readout.text.text:find("0", 1, true),
		"/stzx rares forget clears this zone (macro and readout follow)")
	-- Nameplate glow on rares (StzxUI plates).
	local NP = StzxUI:GetModule("Nameplates")
	local function GlowOf(unit)
		for _, f in ipairs(frames) do
			if f.parent == nameplates[unit] and f.rareGlow then return f.rareGlow end
		end
	end
	local npR = NewFrame("Frame", nil, UIParent)
	npR.namePlateUnitToken = "nameplate15"
	npR.UnitFrame = NewFrame("Button", nil, npR)
	nameplates.nameplate15 = npR
	units.nameplate15 = { name = "Old Murk-Eye" }
	unitState.nameplate15 = { classification = "rareelite", level = 20, hp = 100, hpMax = 100, reaction = 2, attackable = true }
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate15")
	local glow = GlowOf("nameplate15")
	check(glow and glow.shown and glow.strips[1].gradient, "nameplates: a glow round a living rare")
	unitState.nameplate15.dead = true
	unitState.nameplate15.hp = 0
	Fire("UNIT_HEALTH", "nameplate15")
	check(not glow.shown, "...gone when it dies")
	unitState.nameplate15.dead, unitState.nameplate15.hp = false, 100
	NP.db.rareGlow = false
	NP:RefreshAll()
	check(not glow.shown, "...and it has its own switch")
	NP.db.rareGlow = true
	NP:RefreshAll()
	check(glow.shown, "...back on")
	unitState.nameplate15.classification = "normal"
	NP:RefreshAll()
	check(not glow.shown, "ordinary mobs: no glow")
	nameplates.nameplate15 = nil
	mapPos = nil
	RunAfters()
	_G.StzxUIWelcome = nil
	for _, u in ipairs({ "nameplate11", "nameplate12", "nameplate13", "nameplate14", "nameplate15" }) do
		units[u], unitState[u] = nil, nil
	end
end)()

---------------------------------------------------------------------------
-- 41c. Moving windows (StzxUI_Blizzard/Windows.lua)
---------------------------------------------------------------------------
;(function()
	StzxUIDB, StzxUIWindowsDB = nil, nil
	_G.Questie_BaseFrame = nil
	StartGame(nil)
	local W = StzxUI:GetModule("Windows")
	check(W and W.enabled and StzxUIWindowsDB and StzxUIWindowsDB.positions, "windows: on by default, positions kept account-wide")
	-- A Blizzard window that loads later (like the character window's addon).
	local cf = NewFrame("Frame", "CharacterFrame", UIParent)
	cf.uiPanel = true
	cf:SetSize(400, 500)
	cf:Hide()
	Fire("ADDON_LOADED", "Blizzard_Something")
	check(cf.scripts.OnDragStart and cf.scripts.OnMouseWheel, "a window that appears later is picked up when its addon loads")
	ShowUIPanel(cf)
	check(cf:GetLeft() == 16, "...not moved: Blizzard places it as usual")
	-- Drag it.
	Script(cf, "OnDragStart")
	check(cf.moving, "drag starts moving it")
	cf:ClearAllPoints()
	cf:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", 600, 700)
	Script(cf, "OnDragStop")
	local spot = StzxUIWindowsDB.positions.CharacterFrame
	check(not cf.moving and spot and spot.x == 600 and spot.y == 700, "...and its spot is kept when you let go")
	HideUIPanel(cf)
	ShowUIPanel(cf)
	check(cf:GetLeft() == 600 and cf:GetTop() == 700, "it opens where you left it, after Blizzard has placed it")
	UpdateUIPanelPositions()
	check(cf:GetLeft() == 600, "...and stays there when Blizzard re-places its windows")
	-- Ctrl + wheel resizes.
	Script(cf, "OnMouseWheel", 1)
	check(cf:GetScale() == 1 and not spot.scale, "the wheel alone does nothing")
	ctrlDown = true
	Script(cf, "OnMouseWheel", 1)
	Script(cf, "OnMouseWheel", 1)
	ctrlDown = false
	check(cf:GetScale() == 1.1 and StzxUIWindowsDB.positions.CharacterFrame.scale == 1.1
		and cf:GetLeft() == 600 and cf:GetTop() == 700, "Ctrl + wheel makes it bigger, top-left corner kept")
	-- Shift-only dragging.
	W.db.shiftDrag = true
	cf.moving = false
	Script(cf, "OnDragStart")
	check(not cf.moving, "'only with Shift': a plain drag does nothing")
	shiftDown = true
	Script(cf, "OnDragStart")
	shiftDown = false
	check(cf.moving, "...a Shift-drag moves it")
	Script(cf, "OnDragStop")
	W.db.shiftDrag = false
	-- Protected windows in a fight.
	cf.protected, inCombat = true, true
	cf.moving = false
	log.prints = {}
	Script(cf, "OnDragStart")
	check(not cf.moving and lastPrint():find("can't be moved in a fight", 1, true), "a protected window in a fight: not moved, said why")
	HideUIPanel(cf)
	ShowUIPanel(cf)
	check(cf:GetLeft() == 16, "...Blizzard's spot while the fight lasts")
	inCombat = false
	Fire("PLAYER_REGEN_ENABLED")
	check(cf:GetLeft() == 600, "...moved back to your spot when it ends")
	cf.protected = false
	-- "Open where I left them" off: closing forgets it.
	W.db.remember = false
	HideUIPanel(cf)
	check(StzxUIWindowsDB.positions.CharacterFrame == nil and cf:GetScale() == 1, "remember off: closing puts it back to Blizzard's spot and size")
	ShowUIPanel(cf)
	check(cf:GetLeft() == 16, "...next time it opens there")
	W.db.remember = true
	-- Reset.
	Script(cf, "OnDragStart")
	cf:ClearAllPoints()
	cf:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", 300, 400)
	Script(cf, "OnDragStop")
	SlashCmdList.STZXUI("windows reset")
	check(next(StzxUIWindowsDB.positions) == nil and cf:GetLeft() == 16, "/stzx windows reset: every window back in Blizzard's place")
	-- Kept through a reload.
	Script(cf, "OnDragStart")
	cf:ClearAllPoints()
	cf:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", 500, 600)
	Script(cf, "OnDragStop")
	HideUIPanel(cf)
	Reload()
	_G.CharacterFrame = cf
	Fire("ADDON_LOADED", "Blizzard_Something")
	ShowUIPanel(cf)
	check(cf:GetLeft() == 500 and cf:GetTop() == 600, "positions survive a /reload")
	HideUIPanel(cf)
	_G.CharacterFrame = nil
	StzxUIWindowsDB = nil
	RunAfters()
	_G.StzxUIWelcome = nil
end)()

---------------------------------------------------------------------------
-- Welcome splash
---------------------------------------------------------------------------
;(function() -- leading ';': the section above ends with a call, and Lua
	-- would read our '(' as its argument list (ambiguous syntax)
	_G.StzxUIWelcome = nil
	Reload()
	Fire("PLAYER_ENTERING_WORLD", false, true) -- a /reload
	RunAfters()
	check(_G.StzxUIWelcome == nil, "welcome splash: not after a /reload")
	Reload()
	Fire("PLAYER_ENTERING_WORLD", true, false) -- logging in
	RunAfters()
	local f = _G.StzxUIWelcome
	check(f and f:IsShown(), "...opens a moment after logging in")
	check(f and f.art.texture == "Interface\\AddOns\\StzxUI\\Media\\welcome-2048.png",
		"...showing the brand art (with .png written out, as the game needs for PNG files)")
	check(f and f.dim.colour[4] == 0.6, "...over a lightly dimmed screen")
	-- The window keeps the sheet's on-screen scale (the Size setting is a
	-- share of the biggest 2:1 box, unchanged); it just shows 1088/2048 of
	-- that box wide, so the hex and cards stay the size they were and only
	-- the dead margin went.
	local fullW = math.min(UIParent:GetWidth(), UIParent:GetHeight() * 2)
	local frac = 1088 / 2048
	check(f and math.abs(f.art.w - fullW / 2 * frac) < 0.01,
		"...half the box the screen could fit, cropped to the window, by default")
	check(f and math.abs(f.art.h - f.art.w * 904 / 1088) < 0.01,
		"...the splash window keeps its 1088x904 shape")
	check(f and f.art.texCoord and f.art.texCoord[1] == 480 / 2048
		and f.art.texCoord[2] == 1568 / 2048 and f.art.texCoord[3] == 120 / 1024
		and f.art.texCoord[4] == 1,
		"...cropped to the grid window (4 in each side, 1 down from the top)")
	log.settings.STZXUI_WELCOME_SIZE:SetValue(80)
	check(math.abs(f.art.w - fullW * 0.8 * frac) < 0.01, "...the Size slider resizes it straight away")
	log.settings.STZXUI_WELCOME_DIM:SetValue(0)
	check(f.dim.colour[4] == 0, "...and dimming can be turned off")
	log.settings.STZXUI_WELCOME_SIZE:SetValue(50)
	log.settings.STZXUI_WELCOME_DIM:SetValue(0.6)
	f:Click("LeftButton")
	check(not f:IsShown(), "a click closes the splash")
	Fire("PLAYER_ENTERING_WORLD", false, false) -- zoning later: nothing
	RunAfters()
	check(not f:IsShown(), "...and it doesn't come back when you zone")
	SlashCmdList.STZXUI("splash")
	check(f:IsShown(), "/stzx splash opens it again")
	f:Click("RightButton")
	check(not f:IsShown(), "right-click closes it too")
	log.settings.STZXUI_WELCOME_SHOWONLOGIN:SetValue(false)
	_G.StzxUIWelcome = nil -- the old session's frame: forget it, so "no splash" really means "never built"
	Reload()
	Fire("PLAYER_ENTERING_WORLD", true, false)
	RunAfters()
	check(_G.StzxUIWelcome == nil, "...login splash has its own switch")
	SlashCmdList.STZXUI("splash")
	check(_G.StzxUIWelcome:IsShown(), ".../stzx splash still works with login off")
	-- The two cards are real buttons: each closes the splash and does
	-- its job (settings / move mode), instead of being dead art. The
	-- /stzx skins card came off — settings and layout are the two
	-- people actually reach for on the splash.
	f = _G.StzxUIWelcome
	check(#f.cardList == 2 and f.cardList[1].top.text == "/stzx"
		and f.cardList[2].top.text == "/stzx move",
		"...the two command cards are buttons on the splash")
	f.cardList[1]:Click("LeftButton")
	check(not f:IsShown() and _G.StzxUIOptions and _G.StzxUIOptions:IsShown(),
		"...the settings card closes the splash and opens StzxUI's options")
	_G.StzxUIOptions:Hide()
	SlashCmdList.STZXUI("splash") -- again
	f.cardList[2]:Click("LeftButton")
	check(not f:IsShown() and StzxUI.moveMode, "...the layout card enters move mode")
	StzxUI:ExitMoveMode()
end)()

;(function() -- Threat: the box on the target frame, the fight check, /stzx threat
	Reload()
	local savedTarget = unitState.target
	unitState.target = { hp = 100, hpMax = 100, reaction = 2, level = 12, attackable = true,
		tanking = false, threatStatus = 1, threatPercent = 87.4 }
	Fire("PLAYER_TARGET_CHANGED")
	local box = StzxUITargetFrame.threatBox
	check(box and box.shown and box.text.text == "87%", "threat: your % in a box on the target frame")
	check(box.fill.vertex[1] == 1 and box.fill.vertex[2] == 1, "...yellow when close to pulling")
	unitState.target.threatStatus, unitState.target.threatPercent = 2, 104
	Fire("UNIT_THREAT_LIST_UPDATE", "target")
	check(box.text.text == "104%" and box.fill.vertex[2] == 0.6, "...orange once you've pulled it")
	unitState.target.tanking, unitState.target.threatStatus, unitState.target.threatLead = true, 3, 130
	Fire("UNIT_THREAT_SITUATION_UPDATE", "player")
	check(box.text.text == "130%" and box.fill.vertex[2] == 0, "...tanking: red, and how far ahead of the next person")
	unitState.target.tanking, unitState.target.threatStatus, unitState.target.threatPercent = nil, nil, nil
	Fire("UNIT_THREAT_LIST_UPDATE", "target")
	check(not box.shown, "...gone when you're not on its threat list")
	unitState.target.tanking, unitState.target.threatStatus, unitState.target.threatPercent = SECRET, SECRET, SECRET
	Fire("UNIT_THREAT_LIST_UPDATE", "target")
	check(box.shown and box.fill.vertex == "secret" and box.text.text == SECRET_TEXT,
		"...secret threat (some fights): still shown, coloured only by whether you're tanking")
	unitState.target.tanking, unitState.target.threatStatus, unitState.target.threatPercent, unitState.target.threatLead =
		false, 1, 50, nil
	unitState.target.attackable = false
	Fire("UNIT_THREAT_LIST_UPDATE", "target")
	check(not box.shown, "...never on a friendly target")
	unitState.target.attackable = true
	log.settings.STZXUI_UNITFRAMESTARGET_THREAT:SetValue(false)
	check(not box.shown, "...and it has its own switch")
	log.settings.STZXUI_UNITFRAMESTARGET_THREAT:SetValue(true)
	check(box.shown, "(back on)")

	-- The automatic check: a moment into the fight and mid-fight, said once after.
	local function Fight(secret)
		extra.threatSecret = secret
		inCombat = true
		Fire("PLAYER_REGEN_DISABLED")
		RunAfters()
		inCombat = false
		log.prints = {}
		Fire("PLAYER_REGEN_ENABLED")
		return table.concat(log.prints, " ")
	end
	local said = Fight(false)
	check(said:find("threat check: start of fight: readable, mid-fight: readable.", 1, true),
		"threat check: after the first fight, a chat line says whether threat was readable")
	check(not Fight(false):find("threat check", 1, true), "...not again while the answer stays the same")
	check(Fight(true):find("start of fight: secret, mid-fight: secret", 1, true), "...and again when it changes")
	log.prints = {}
	SlashCmdList.STZXUI("threat")
	local out = table.concat(log.prints, " ")
	check(out:find("threat right now:", 1, true) and out:find("last fight: start of fight: secret", 1, true),
		"/stzx threat: checks now and shows the last fight")
	log.settings.STZXUI_COMBAT_THREATCHECK:SetValue(false)
	check(not Fight(false):find("threat check", 1, true), "...the check has its own switch")
	log.settings.STZXUI_COMBAT_THREATCHECK:SetValue(true)
	extra.threatSecret = nil
	unitState.target = savedTarget
	Fire("PLAYER_TARGET_CHANGED")
end)()

;(function() -- Threat meter
	Reload()
	local TM = StzxUI:GetModule("ThreatMeter")
	local meter = StzxUIThreatMeter
	local savedTarget, savedPet, savedPetUnit = unitState.target, unitState.pet, units.pet
	units.pet, unitState.pet = { name = "Volgup" }, { hp = 100, hpMax = 100 }
	unitState.target = { hp = 100, hpMax = 100, reaction = 2, level = 12, attackable = true, threatBy = {
		player = { tanking = false, status = 1, raw = 92 }, pet = { tanking = true, status = 3, raw = 100 } } }
	units.target = { name = "Defias Thug" }
	Fire("PLAYER_TARGET_CHANGED")
	inCombat = true
	Fire("PLAYER_REGEN_DISABLED")
	check(not meter.shown, "threat meter: not when you're solo (unless you ask for it)")
	log.settings.STZXUI_THREATMETER_SOLO:SetValue(true)
	check(meter.shown and meter.title.text == "Defias Thug", "...solo too when asked: titled with your target")
	check(meter.rows[1].name.text == "Volgup" and meter.rows[1].value.text == "100%"
		and meter.rows[2].name.text == "Strikezx" and meter.rows[2].value.text == "92%",
		"...highest first: whoever has aggro at 100%, then the rest")
	check(meter.rows[2].bar.value == 92 and not meter.rows[3].shown, "...each a bar of its share")
	check(StzxUIThreatWarning.shown and StzxUIThreatWarning.text.text == "Threat 92%",
		"...a warning as you pass 90% without aggro")
	StzxUIThreatWarning:Hide()
	TM.Update()
	check(not StzxUIThreatWarning.shown, "...once per climb, not every update")
	unitState.target.threatBy.player.raw = 60
	TM.Update()
	unitState.target.threatBy.player.raw = 95
	TM.Update()
	check(StzxUIThreatWarning.shown, "...and again after dropping well below and climbing back")
	StzxUIThreatWarning:Hide()
	unitState.target.threatBy.player = { tanking = true, status = 3, raw = 100, lead = 120 }
	unitState.target.threatBy.pet = { tanking = false, status = 1, raw = 70 }
	Fire("PLAYER_TARGET_CHANGED")
	check(not StzxUIThreatWarning.shown and meter.rows[1].name.text == "Strikezx", "...no warning when you're the one with aggro")
	unitState.target.threatBy.player = { tanking = SECRET, status = SECRET, raw = SECRET }
	unitState.target.threatBy.pet = { tanking = SECRET, status = SECRET, raw = SECRET }
	TM.Update()
	check(meter.shown and meter.rows[1].name.text == "Strikezx" and issecretvalue(meter.rows[1].bar.value)
		and meter.rows[2].shown and not StzxUIThreatWarning.shown,
		"...secret threat: bars still shown (group order, no warning)")
	inCombat = false
	Fire("PLAYER_REGEN_ENABLED")
	check(not meter.shown, "...hidden out of combat")
	StzxUI:SetTestMode(true)
	check(meter.shown and meter.title.text:find("(test)", 1, true) and meter.rows[5].shown, "...sample bars in test mode for placing it")
	StzxUI:SetTestMode(false)
	check(not meter.shown, "(test bars gone)")
	log.settings.STZXUI_THREATMETER_SOLO:SetValue(false)
	unitState.target, unitState.pet, units.pet = savedTarget, savedPet, savedPetUnit
	units.target = nil
	Fire("PLAYER_TARGET_CHANGED")
end)()

---------------------------------------------------------------------------
-- 42. Combo points: target frame and target nameplate
---------------------------------------------------------------------------
;(function()
	nameplates = {}
	local npT = BlizzardPlate("nameplate1")
	local npO = BlizzardPlate("nameplate2")
	units.nameplate1, units.nameplate2 = { name = "Defias Pillager" }, { name = "Defias Looter" }
	unitState.nameplate1 = { hp = 300, hpMax = 400, reaction = 2, level = 18, attackable = true }
	unitState.nameplate2 = { hp = 300, hpMax = 400, reaction = 2, level = 18, attackable = true }
	unitState.target = unitState.nameplate1 -- the Pillager is your target
	units.target = units.nameplate1
	StartGame(nil)
	local T = StzxUITargetFrame
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate2")
	Fire("PLAYER_TARGET_CHANGED")
	local pT, pO = PlateOf(npT), PlateOf(npO)
	local function Lit(row)
		local n = 0
		for _, pip in ipairs(row.pips) do
			if type(pip.value) == "number" and pip.value >= pip.max then n = n + 1 end
		end
		return n
	end
	check(T.combo and #T.combo.pips == 5 and not T.combo.shown and not pT.combo.shown,
		"combo points: hidden for a class without them (shaman)")
	check(T.combo.pips[1].colour[2] == 0.82 and T.combo.pips[5].colour[1] == 1 and T.combo.pips[5].colour[2] == 0.25,
		"...gold pips, the fifth red")

	-- A druid shifts into cat form (power becomes energy).
	unitState.player.class, unitState.player.powerType = "DRUID", 3
	Fire("UPDATE_SHAPESHIFT_FORM")
	check(T.combo.shown and Lit(T.combo) == 0, "cat form: empty pips under the target frame")
	check(pT.combo.shown and pT.combo.alpha == 1 and not pO.combo.shown, "...and under the target's nameplate only")
	check(pT.cast.points[1].y == -10 and pT.combo.points[1].rel == pT.health,
		"...enemy casts move down to keep the pips clear")
	unitState.player.combo = 3
	Fire("UNIT_POWER_UPDATE", "player", "COMBO_POINTS")
	check(Lit(T.combo) == 3 and Lit(pT.combo) == 3 and T.combo.pips[4].value == 3,
		"three combo points: three pips lit on both")
	unitState.player.combo = 5
	Fire("UNIT_POWER_UPDATE", "player", "ENERGY")
	check(Lit(T.combo) == 3, "...energy ticks don't redraw them")
	Fire("UNIT_POWER_FREQUENT", "player", "COMBO_POINTS")
	check(Lit(T.combo) == 5 and Lit(pT.combo) == 5, "five: all lit")

	-- The game hides the count: pips still get it, nothing is compared.
	unitState.player.combo = SECRET
	local ok = pcall(Fire, "UNIT_POWER_UPDATE", "player", "COMBO_POINTS")
	check(ok and issecretvalue(T.combo.pips[1].value) and issecretvalue(pT.combo.pips[5].value),
		"secret count: handed to the pips as it is")
	-- "Is this my target?" secret too: the plate's pips only fade.
	local realIsUnit = UnitIsUnit
	UnitIsUnit = function() return SECRET end
	Fire("PLAYER_TARGET_CHANGED")
	check(pT.combo.shown and pT.combo.alpha == "secret", "secret target: pips shown, see-through unless it's the target")
	UnitIsUnit = realIsUnit
	unitState.player.combo = 2

	-- Points move with you onto a new target (Forever keeps the count).
	Fire("COMBO_TARGET_CHANGED")
	check(Lit(T.combo) == 2, "combo points moved to a new target: redrawn")

	-- Friendly target: no pips.
	unitState.nameplate1.attackable = false
	Fire("PLAYER_TARGET_CHANGED")
	check(not T.combo.shown and not pT.combo.shown, "friendly target: no pips")
	unitState.nameplate1.attackable = true

	-- Settings.
	log.settings.STZXUI_UNITFRAMESTARGET_COMBOPOINTS:SetValue(false)
	check(not T.combo.shown, "target frame setting off: gone")
	log.settings.STZXUI_UNITFRAMESTARGET_COMBOPOINTS:SetValue(true)
	log.settings.STZXUI_NAMEPLATES_COMBOPOINTS:SetValue(false)
	check(not pT.combo.shown and pT.cast.points[1].y == -3, "nameplate setting off: gone, casts back in place")
	log.settings.STZXUI_NAMEPLATES_COMBOPOINTS:SetValue(true)

	-- Bear form (rage): no combo points.
	unitState.player.powerType = 1
	Fire("UNIT_DISPLAYPOWER", "player")
	check(not T.combo.shown and not pT.combo.shown and pT.cast.points[1].y == -3, "bear form: pips gone, casts back")

	unitState.player.class, unitState.player.powerType, unitState.player.combo = "SHAMAN", nil, nil
	unitState.target, units.target = nil, nil
	nameplates = {}
	for i = 1, 2 do units["nameplate" .. i], unitState["nameplate" .. i] = nil, nil end
end)()

---------------------------------------------------------------------------
-- 48. Flight timer: learn a route, then count it down
---------------------------------------------------------------------------
;(function()
	StzxUIFlightsDB = nil
	-- A small flight map: Ironforge (you are here) -> Thelsamar -> Lakeshire.
	local nodes = {
		{ name = "Ironforge, Dun Morogh", type = "CURRENT", x = 0.50, y = 0.30 },
		{ name = "Thelsamar, Loch Modan", type = "REACHABLE", x = 0.60, y = 0.30 },
		{ name = "Lakeshire, Redridge", type = "REACHABLE", x = 0.60, y = 0.70 },
	}
	local taken
	local function Taxi()
		function NumTaxiNodes() return #nodes end
		function TaxiNodeName(i) return nodes[i] and nodes[i].name end
		function TaxiNodeGetType(i) return nodes[i] and nodes[i].type or "NONE" end
		function TaxiNodePosition(i) return nodes[i].x, nodes[i].y end
		function GetNumRoutes(i) return i == 3 and 2 or 1 end -- to Lakeshire: two hops
		function TaxiGetNodeSlot(i, hop, source)
			if i == 3 then
				if hop == 1 then return source and 1 or 2 end
				return source and 2 or 3
			end
			return source and 1 or i
		end
		function TakeTaxiNode(i) taken = i end
		function TaxiRequestEarlyLanding() end
	end
	StartGame(StzxUIDB, Taxi)
	local FT = StzxUI:GetModule("FlightTimer")
	local bar = StzxUIFlightTimer
	local function Run(seconds)
		for _ = 1, math.floor(seconds / 0.1 + 0.5) do
			now = now + 0.1
			if bar.shown then bar.scripts.OnUpdate(bar, 0.1) end
		end
	end

	-- The small pieces.
	check(FT.ShortName("Ironforge, Dun Morogh") == "Ironforge" and FT.ShortName("Booty Bay") == "Booty Bay",
		"flight timer: short place names")
	check(FT.FormatTime(75) == "1:15" and FT.FormatTime(3725) == "1:02:05" and FT.FormatTime(-3) == "0:00",
		"flight timer: times as m:ss (h:mm:ss past an hour, never negative)")
	local f = FT.StopFractions({ { x = 0, y = 0 }, { x = 3, y = 0 }, { x = 3, y = 1 } })
	check(#f == 1 and math.abs(f[1] - 0.75) < 1e-9, "flight timer: a stop sits at its share of the distance flown")
	check(FT.RouteKey("A", "C", { { name = "B" } }) == "A > B > C", "flight timer: a route is its start, stops and end")
	check(not FT.Learn("short", 3) and FT.Known("short") == nil, "flight timer: a flight under 5 s isn't saved")

	-- First time on the route: the bar counts up and learns it.
	TakeTaxiNode(3)
	check(taken == 3 and bar.shown and not bar.wanted, "picking a flight: the bar waits for take-off (Blizzard's click still goes through)")
	extra.taxi = true
	Run(1)
	check(bar.wanted and bar:GetAlpha() > 0 and bar.fromText.text == "Ironforge" and bar.toText.text == "Lakeshire",
		"take-off: the bar fades in, from Ironforge to Lakeshire")
	check(bar.learning.shown and not bar.fill.shown and not bar.you.shown, "...a new route: \"learning this route\", no progress yet")
	check(bar.ticks[1] and bar.ticks[1].shown and math.abs(bar.ticks[1].points[1].x - 320 * 0.2) < 0.01,
		"...the Thelsamar stop is ticked a fifth of the way along (by map distance)")
	Run(59)
	check(bar.timeText.text == "1:00" or bar.timeText.text == "0:59", "...and counts up: about 1:00 flown (" .. bar.timeText.text .. ")")
	extra.taxi = false
	Run(1)
	local key = "Ironforge, Dun Morogh > Thelsamar, Loch Modan > Lakeshire, Redridge"
	local learned = FT.Known(key)
	check(learned and learned >= 59 and learned <= 61, "landing at the end saves the route's time (about 60 s)")
	check(not bar.shown, "...and the bar fades out")

	-- Second time: a countdown, progress and the next stop named.
	TakeTaxiNode(3)
	extra.taxi = true
	Run(6)
	check(bar.fill.shown and bar.you.shown and not bar.learning.shown, "same route again: real progress")
	check(bar.stopText.shown and bar.stopText.text == "Thelsamar", "...the next stop named under its tick")
	local left = learned - 6
	check(bar.timeText.text == FT.FormatTime(left) or bar.timeText.text == FT.FormatTime(left + 1),
		"...and a countdown (" .. bar.timeText.text .. ")")
	Run(20)
	check(not bar.stopText.shown and bar.ticks[1].vertex[1] == StzxUI.ACCENT.r, "past the stop: its tick turns accent, no stop name left to show")

	-- /reload mid-flight: picked up again, still counting down.
	StartGame(StzxUIDB, function() Taxi() extra.taxi = true end)
	bar, FT = StzxUIFlightTimer, StzxUI:GetModule("FlightTimer")
	Run(0.5)
	check(bar.wanted and bar.fill.shown and bar.toText.text == "Lakeshire", "/reload mid-flight: the bar comes back, still counting down")

	-- Landing early isn't the route's time.
	TaxiRequestEarlyLanding()
	extra.taxi = false
	Run(1)
	check(FT.Known(key) == learned, "landing early (Land button or Blizzard's) doesn't change the saved time")
	check(StzxUIFlightsDB.current == nil, "...and the flight in progress is cleared")

	-- Test frames: a sample flight to place it.
	StzxUI:SetTestMode(true)
	check(bar.wanted and bar.fill.shown and bar.toText.text == "Lakeshire" and not bar.land.shown,
		"test frames: a sample flight (no Land button)")
	StzxUI:SetTestMode(false)
	Run(1)
	check(not bar.shown, "...gone again with test frames off")

	-- Switched off: picking a flight does nothing.
	FT.db.enabled = false
	TakeTaxiNode(3)
	extra.taxi = true
	Run(2)
	check(not bar.wanted, "flight timer off: no bar")
	extra.taxi = false
	FT.db.enabled = true
	Run(1)
	check(FT.CountRoutes() == 1, "one route learned")
end)()

---------------------------------------------------------------------------
-- 49. Unit, party and raid frames: buff/debuff rows the game fills in
---------------------------------------------------------------------------
;(function()
	FakeAuras.made = {}
	StartGame(nil, FakeAuras.Install) -- fresh settings, a client with aura containers
	local P, T = StzxUIPlayerFrame, StzxUITargetFrame
	local pr, tr = P.auraRow, T.auraRow
	check(pr and tr and pr.parent == P and tr.parent == T, "unit frames: each gets a row the game fills in")
	check(table.concat(pr.order, ",") == "debuffs,buffs" and pr.groups.debuffs.filter == "HARMFUL"
		and pr.groups.buffs.filter == "HELPFUL" and pr.groups.buffs.layout.forceNewLine == true
		and pr.groups.debuffs.layout.forceNewLine == nil, "debuffs first, buffs on a line of their own")
	check(pr.unitToken == "player" and pr.enabled and pr.shown and pr.lineSize == P.dims.width,
		"player row: the player, on, wrapping at the frame's width")
	check(pr.flowAnchor == "BOTTOMLEFT" and pr.growth[1] == 1 and pr.growth[2] == 1,
		"player row: above the frame, growing right (away from the portrait)")
	local pb, pd, tb = pr.groups.buffs.buttons[1], pr.groups.debuffs.buttons[1], tr.groups.buffs.buttons[1]
	check(pb.mouseEnabled and pb.tooltipAnchor == "ANCHOR_BOTTOMRIGHT" and pb.given.SetIcon and pb.w == 24,
		"icons: hover for the tooltip, StzxUI's look, 24 px")
	check(pb.cancel == "RightButtonUp" and pd.cancel == nil and tb.cancel == nil,
		"right-click cancels only your own buffs on the player frame")

	-- The game keeps them up to date: StzxUI never reads auras for these frames.
	local asked = 0
	local realGet = C_UnitAuras.GetUnitAuras
	C_UnitAuras.GetUnitAuras = function(...) asked = asked + 1 return realGet(...) end
	auraState.player = { { auraInstanceID = 5, icon = 1, duration = 0, expirationTime = 0, applications = 0, helpful = true } }
	Fire("UNIT_AURA", "player")
	check(#P.auraContainer.buttons == 0, "UNIT_AURA: the frame draws no icons of its own (the game fills the row)")

	-- A new target: its row is told to refresh; the same target isn't.
	units.target = { name = "Murloc Raider", isPlayer = false }
	unitState.target = { hp = 100, hpMax = 100, reaction = 2, level = 12, attackable = true }
	Fire("PLAYER_TARGET_CHANGED")
	local n = tr.refreshes
	check(tr.unitToken == "target" and tr.enabled and n >= 1, "new target: the row refreshes for them")
	check(tr.flowAnchor == "BOTTOMRIGHT" and tr.growth[1] == -1, "target row: growing left (away from its portrait)")
	Fire("UNIT_FLAGS", "target")
	Fire("PLAYER_TARGET_CHANGED") -- same target again
	check(tr.refreshes == n, "...the same target: no needless refresh")
	unitState.target = { hp = 50, hpMax = 50, reaction = 2, level = 10, attackable = true }
	Fire("PLAYER_TARGET_CHANGED")
	check(tr.refreshes == n + 1, "...someone else: refreshed again")
	check(#T.auraContainer.buttons == 0, "...and still no icons of the frame's own")

	-- Settings.
	log.settings.STZXUI_UNITFRAMESTARGET_AURAS:SetValue("MINEBUFFS")
	check(tr.groups.debuffs.filter == "HARMFUL|PLAYER", "target: only my debuffs")
	log.settings.STZXUI_UNITFRAMESPLAYER_AURAS:SetValue("DEBUFFS")
	check(not pr.groups.buffs.enabled and pr.groups.debuffs.enabled, "buffs off: that group off")
	log.settings.STZXUI_UNITFRAMESPLAYER_AURAS:SetValue("NONE")
	check(not pr.enabled and not pr.shown, "both off: the row stops")
	log.settings.STZXUI_UNITFRAMESPLAYER_AURAS:SetValue("ALL")
	log.settings.STZXUI_UNITFRAMESPLAYER_AURAPOSITION:SetValue("BELOW")
	check(pr.flowAnchor == "TOPLEFT" and pr.growth[2] == -1 and pr.points[1].point == "TOPLEFT", "below the frame: grows down")
	log.settings.STZXUI_UNITFRAMESPLAYER_AURASPACING:SetValue(3)
	check(pr.groups.buffs.layout.elementSpacing == 3 and pr.groups.debuffs.layout.lineSpacing == 3, "spacing")
	inCombat = true
	log.settings.STZXUI_UNITFRAMESPLAYER_AURASIZE:SetValue(30)
	check(pb.w == 24, "a new size in a fight waits (the game locks the icons)")
	inCombat = false
	Fire("PLAYER_REGEN_ENABLED")
	check(pb.w == 30 and pd.w == 30, "...and applies when the fight ends")

	-- Party and raid.
	units.party1 = { name = "Liala", surname = "Brightwood", isPlayer = true }
	unitState.party1 = { class = "DRUID", hp = 300, hpMax = 400 }
	units.party2 = { name = "Gorr", isPlayer = true }
	unitState.party2 = { class = "SHAMAN", hp = 400, hpMax = 500 }
	group.kind, group.units = "party", { "party1" }
	local PH, RH = StzxUIPartyHeader, StzxUIRaidHeader
	PH:Show()
	PH.headerUpdate(PH)
	local liala = PH[2]
	local lr = liala.auraRow
	check(lr and lr.unitToken == "party1" and lr.enabled and lr.groups.debuffs.filter == "HARMFUL"
		and lr.groups.debuffs.max == 3, "party member: a debuff row for them (3 debuffs)")
	check(lr.flowAnchor == "TOPLEFT" and lr.growth[1] == 1 and lr.points[1].point == "LEFT" and lr.points[1].rel == liala,
		"...to the right of the frame, growing right")
	local li = lr.groups.debuffs.buttons[1]
	check(li.mouseEnabled and li.passClicks and li.w == 20, "...icons show tooltips but let clicks through to the member")
	local rr = RH[1].auraRow
	check(rr and rr.groups.debuffs.filter == "HARMFUL|RAID" and rr.groups.debuffs.max == 2 and rr.flowAnchor == "BOTTOMRIGHT"
		and rr.growth[1] == -1 and rr.groups.debuffs.buttons[1].w == 14, "raid cells: debuffs I can remove, 2, in the corner")
	check(not rr.enabled, "...and off while the cell has nobody in it")
	asked = 0
	Fire("UNIT_AURA", "party1")
	check(asked == 0 and not liala.debuffs[1].shown, "party UNIT_AURA: nothing read")
	local before = lr.refreshes
	group.units = { "party2" }
	PH.headerUpdate(PH)
	check(liala.unit == "party2" and lr.unitToken == "party2" and lr.refreshes == before + 1, "a different member: the row follows them")
	before = lr.refreshes
	unitState.party2 = { class = "MAGE", hp = 200, hpMax = 200 } -- "party2" is now someone else
	Fire("GROUP_ROSTER_UPDATE")
	check(lr.refreshes == before + 1, "...and when the same slot now means someone else (a roster change), it refreshes too")
	before = lr.refreshes
	Fire("UNIT_AURA", "party2")
	check(lr.refreshes == before, "...but a debuff change is left to the game (no refresh from StzxUI)")
	log.settings.STZXUI_GROUPPARTY_DEBUFFS:SetValue("DISPEL")
	check(lr.groups.debuffs.filter == "HARMFUL|RAID", "\"only debuffs I can remove\" reaches the row")
	log.settings.STZXUI_GROUPPARTY_DEBUFFS:SetValue("NONE")
	log.settings.STZXUI_GROUPPARTY_DISPELBORDER:SetValue(false)
	check(not lr.enabled and not lr.shown, "debuffs and dispel glow off: the row stops")
	log.settings.STZXUI_GROUPPARTY_DEBUFFS:SetValue("DISPEL")
	log.settings.STZXUI_GROUPPARTY_DISPELBORDER:SetValue(true)
	check(lr.enabled, "...and on again")

	local complaints = 0
	for _, line in ipairs(log.prints) do
		if line:find("debuff row", 1, true) or line:find("rows the game fills in unavailable", 1, true) then complaints = complaints + 1 end
	end
	check(complaints == 0, "no row ever failed to set up (no messages in chat)")

	-- Test frames still show pretend debuffs (StzxUI's own icons: no real units there).
	StzxUI:SetTestMode(true)
	check(PH.preview.cells[2].debuffs[1].shown, "test frames: pretend debuffs as before")
	StzxUI:SetTestMode(false)

	C_UnitAuras.GetUnitAuras = realGet
	group.kind, group.units = nil, {}
	units.party1, unitState.party1, units.party2, unitState.party2 = nil, nil, nil, nil
	units.target, unitState.target, auraState.player = nil, nil, nil
	FakeAuras.Remove()
end)()

---------------------------------------------------------------------------
-- 50. Healing on the party and raid frames: incoming heals, dispel glow
---------------------------------------------------------------------------
;(function()
	FakeAuras.made = {}
	local wraps = {}
	StartGame(nil, function()
		FakeAuras.Install()
		function SecureHandlerWrapScript(frame, script, owner, body)
			wraps[frame] = wraps[frame] or {}
			wraps[frame][script] = { owner = owner, body = body }
		end
		function UnitGetIncomingHeals(u) return unitState[u] and unitState[u].incoming end
		function UnitGetTotalAbsorbs(u) return unitState[u] and unitState[u].absorb or 0 end
	end)
	units.party1 = { name = "Liala", surname = "Brightwood", isPlayer = true }
	unitState.party1 = { class = "DRUID", hp = 300, hpMax = 400, incoming = 50, absorb = 20 }
	group.kind, group.units = "party", { "party1" }
	local PH = StzxUIPartyHeader
	PH:Show()
	PH.headerUpdate(PH)
	local liala = PH[2]

	-- Incoming heals and shields.
	check(liala.healClip and liala.healClip.clips and liala.healClip.shown, "incoming heals: a clipped layer over the health bar")
	check(liala.healBar.value == 50 and liala.healBar.max == 400 and liala.shieldBar.value == 20,
		"...a heal bar (50 of 400) and a shield bar (20), on the health bar's scale")
	check(liala.healBar.points[1].rel == liala.health:GetStatusBarTexture()
		and liala.shieldBar.points[1].rel == liala.healBar:GetStatusBarTexture(),
		"...each starts where the one before ends (no sums on secret numbers)")
	unitState.party1.incoming = SECRET
	Fire("UNIT_HEAL_PREDICTION", "party1")
	check(liala.healBar.value == SECRET, "secret incoming heals go straight into the bar")
	unitState.party1.incoming = nil
	Fire("UNIT_HEAL_PREDICTION", "party1")
	check(liala.healBar.value == 0, "...none: an empty bar")
	unitState.party1.dead = true
	Fire("UNIT_HEALTH", "party1")
	check(not liala.healClip.shown, "dead: no incoming heals shown")
	unitState.party1.dead = nil
	Fire("UNIT_HEALTH", "party1")
	log.settings.STZXUI_GROUPPARTY_HEALPREDICTION:SetValue(false)
	check(not liala.healClip.shown, "setting off: hidden")
	log.settings.STZXUI_GROUPPARTY_HEALPREDICTION:SetValue(true)
	check(liala.healClip.shown, "...and back")

	-- Dispel glow.
	local slot = liala.auraRow.slots.dispel
	check(slot and slot.filter == "HARMFUL|RAID" and slot.enabled, "dispel glow: a slot for a debuff I can remove, on")
	local edge = slot.frame
	check(not edge.mouseEnabled and #edge.dispelTextures == 4 and edge.allPointsOf == liala
		and edge.dispelTextures[1].options.showWithoutDispelType == false,
		"...four edges round the cell, tinted by debuff type, never in the way of clicks")
	log.settings.STZXUI_GROUPPARTY_DEBUFFS:SetValue("NONE")
	check(liala.auraRow.enabled and not liala.auraRow.groups.debuffs.enabled and slot.enabled,
		"debuff icons off: the glow keeps working on its own")
	log.settings.STZXUI_GROUPPARTY_DISPELBORDER:SetValue(false)
	check(not liala.auraRow.enabled, "...glow off too: the row stops")
	log.settings.STZXUI_GROUPPARTY_DEBUFFS:SetValue("DISPEL")
	log.settings.STZXUI_GROUPPARTY_DISPELBORDER:SetValue(true)
	check(liala.auraRow.enabled and slot.enabled, "...and back")

	-- Hover casting was taken out (Blizzard's Mouseover Cast covers it).
	check(not (wraps[liala] and wraps[liala].OnEnter) and liala.attributes["stzx-hk1"] == nil
		and not log.settings.STZXUI_GROUPHOVER_KEYA,
		"no hover casting: no key bindings on the frames, no settings for it")

	group.kind, group.units = nil, {}
	units.party1, unitState.party1 = nil, nil
	FakeAuras.Remove()
	SecureHandlerWrapScript, UnitGetIncomingHeals, UnitGetTotalAbsorbs = nil, nil, nil
end)()

---------------------------------------------------------------------------
-- 51. Bags: one window with sections
---------------------------------------------------------------------------
;(function()
	local open, sold, sorted, cleared = false, {}, 0, 0
	local classes = { [100] = 2, [101] = 4, [102] = 12, [103] = 0, [104] = 7, [105] = 15, [106] = 4 }
	local newOnes = {}
	containers = {
		[0] = {
			{ 100, 1, "[Sharp Axe]", 2 },        -- gear
			{ 102, 1, "[Murloc Fin]", 1 },       -- quest item
			{ 103, 5, "[Healing Potion]", 1 },   -- consumable
			false,                               -- empty
		},
		[1] = {
			{ 104, 20, "[Linen Cloth]", 1 },     -- trade goods
			{ 106, 1, "[Torn Boots]", 0 },       -- junk (grey armour)
			{ 105, 1, "[Hearthstone]", 1 },      -- other
			{ 101, 1, "[Fine Helm]", 3 },        -- gear, new
			false,
		},
	}
	newOnes["1:4"] = true
	BagFamilies = {} -- global: the harness is at Lua's limit of locals
	StartGame(nil, function()
		ContainerFrameCombinedBags = CreateFrame("Frame", "ContainerFrameCombinedBags", UIParent)
		NUM_CONTAINER_FRAMES = 2
		ContainerFrame1 = CreateFrame("Frame", "ContainerFrame1", UIParent)
		ContainerFrame2 = CreateFrame("Frame", "ContainerFrame2", UIParent)
		NUM_TOTAL_EQUIPPED_BAG_SLOTS = 1 -- this test: backpack and one bag
		function IsBagOpen(bag) return bag == 0 and open end
		function ToggleAllBags() open = not open end
		function OpenAllBags() open = true end
		function CloseAllBags() open = false end
		MerchantFrame = CreateFrame("Frame", "MerchantFrame", UIParent)
		MerchantFrame:Hide()
		local realInfo = C_Container.GetContainerItemInfo
		C_Container.GetContainerItemInfo = function(bag, slot)
			local i = containers[bag] and containers[bag][slot]
			if not i then return nil end
			return { itemID = i[1], stackCount = i[2], hyperlink = i[3], quality = i[4], iconFileID = 1000 + i[1] }
		end
		C_Container.GetContainerItemQuestInfo = function(bag, slot)
			local i = containers[bag] and containers[bag][slot]
			return { isQuestItem = i and i[1] == 102 or false }
		end
		C_Container.SortBags = function() sorted = sorted + 1 end
		C_Container.UseContainerItem = function(bag, slot) table.insert(sold, bag .. ":" .. slot) end
		C_Container.GetContainerNumSlots = function(bag) return containers[bag] and #containers[bag] or 0 end
		C_Container.GetContainerNumFreeSlots = function(bag)
			local n = 0
			for _, i in ipairs(containers[bag] or {}) do if not i then n = n + 1 end end
			return n, BagFamilies[bag] or 0
		end
		C_Container.CalculateTotalNumberOfFreeBagSlots = function() -- like the game: ordinary bags only
			local n = 0
			for bag = 0, 4 do
				local free, family = C_Container.GetContainerNumFreeSlots(bag)
				if family == 0 then n = n + free end
			end
			return n
		end
		C_Item.GetItemInfoInstant = function(id) return id, nil, nil, nil, nil, classes[id], 0 end
		C_NewItems = { IsNewItem = function(bag, slot) return newOnes[bag .. ":" .. slot] or false end,
			ClearAll = function() newOnes = {} cleared = cleared + 1 end }
		function SetItemButtonTexture(b, t) b.itemTexture = t end
		function SetItemButtonCount(b, n) b.itemCount = n end
		function SetItemButtonDesaturated(b, on) b.desaturated = on end
		function SetItemButtonQuality(b, q) b.quality = q end
		local realCreate = CreateFrame
		CreateFrame = function(kind, name, parent, template)
			local f = realCreate(kind, name, parent, template)
			if template == "ContainerFrameItemButtonTemplate" then
				f.template = template
				function f:SetBagID(id) self:SetAttribute("bagid", id) end
				function f:GetBagID() return self:GetAttribute("bagid") end
			end
			return f
		end
		_ = realInfo
	end)
	local W = StzxUIBags
	check(W and not W.shown and ContainerFrameCombinedBags.parent ~= UIParent and ContainerFrame2.parent ~= UIParent,
		"bags: StzxUI's window made; Blizzard's bag windows tucked away")

	-- B opens it (Blizzard's state and StzxUI's window agree).
	ToggleAllBags()
	check(W.shown, "pressing B opens StzxUI's bags")
	local function Heading(text)
		for _, r in ipairs({ W.content:GetRegions() }) do
			if r.text and r.shown and r.text:find("^" .. text) then return r end
		end
	end
	check(Heading("New items %(1%)") and Heading("Gear %(1%)") and Heading("Quest items %(1%)")
		and Heading("Consumables %(1%)") and Heading("Trade goods %(1%)") and Heading("Other %(1%)")
		and Heading("Junk %(1%)") and Heading("Empty %(2%)") and not Heading("Recipes"),
		"sections: new, gear, quest, consumables, trade goods, other, junk, empty (only those with something)")
	check(Heading("New items").points[1].y > Heading("Gear").points[1].y and Heading("Gear").points[1].y > Heading("Junk").points[1].y
		and Heading("Junk").points[1].y > Heading("Empty").points[1].y, "...in order, top to bottom")
	local function IconFor(name)
		for _, r in ipairs({ W.content:GetRegions() }) do
			if r.shown and type(r.texture) == "string" and r.texture:find("bag%-section%-" .. name .. "%.png$") then return r end
		end
	end
	check(IconFor("gear") and IconFor("junk") and IconFor("quest") and not IconFor("recipe")
		and Heading("Gear").points[1].x > Heading("Other").points[1].x,
		"section headings have Augure's icons (Other and Empty just their name)")
	local axe = StzxUIBagItem2_1
	check(axe and axe:GetBagID() == 0 and axe:GetID() == 1 and axe.shown and axe.itemTexture == 1100 and axe.quality == 2,
		"each slot has Blizzard's item button: bag and slot set, icon and quality shown")
	check(axe.template == "ContainerFrameItemButtonTemplate", "...Blizzard's own template (clicks, use, drag, tooltips)")
	check(W.free.text == "2 free" and StzxUIBagItem2_4.shown and not StzxUIBagItem3_5.shown,
		"empty slots: one to drop items on, and the count")
	BagFamilies[1] = 1 -- bag 1 is a quiver now
	ToggleAllBags() ToggleAllBags() -- close and open: read again
	check(W.free.text == "1 free" and Heading("Empty %(1%)  %+ 1 in quiver / special bags"),
		"a quiver's free slot isn't bag space (counted like Blizzard's backpack button), but is mentioned")
	local InfoMod = StzxUI:GetModule("Info")
	check(InfoMod.BagSpace() == 1 and InfoMod.BagText():find("Bags .-1"),
		"...and the info bar's Bags readout agrees")
	BagFamilies[1] = nil
	ToggleAllBags() ToggleAllBags()

	-- Search.
	W.search:SetText("cloth")
	Script(W.search, "OnTextChanged")
	check(StzxUIBagItem3_1.shown and not axe.shown and Heading("Trade goods") and not Heading("Gear"), "search: only matching items")
	W.search:SetText("")
	Script(W.search, "OnTextChanged")

	-- Not grouped.
	StzxUI:GetModule("Bags").db.grouped = false
	StzxUI.slashCommands.bags.run() -- close
	StzxUI.slashCommands.bags.run() -- and open: redrawn
	check(not Heading("Gear") and axe.shown and StzxUIBagItem3_2.shown, "sections off: one list")
	StzxUI:GetModule("Bags").db.grouped = true

	-- At a vendor: sell junk.
	StzxUI.slashCommands.bags.run()
	MerchantFrame:Show()
	StzxUI.slashCommands.bags.run()
	check(W.sellJunk.shown, "at a vendor: a Sell junk button by the junk")
	Script(W.sellJunk, "OnClick")
	check(sold[1] == "1:2" and #sold == 1, "...sells the grey item")
	MerchantFrame:Hide()

	Script(W.cleanUp, "OnClick")
	check(sorted == 1, "Clean up: the game's own sort")

	-- Closing: Esc / X closes Blizzard's too, and new items stop being new.
	W:Hide()
	check(not open and cleared >= 1, "closing StzxUI's window closes Blizzard's bags too; new items seen")
	ToggleAllBags()
	check(W.shown and not Heading("New items"), "...next time: no New items section")
	CloseAllBags()
	check(not W.shown, "a vendor closing (CloseAllBags) closes it")

	containers = {}
	MerchantFrame, ContainerFrameCombinedBags, ContainerFrame1, ContainerFrame2 = nil, nil, nil, nil
	IsBagOpen, ToggleAllBags, OpenAllBags, CloseAllBags, C_NewItems = nil, nil, nil, nil, nil
end)()

---------------------------------------------------------------------------
-- 52. Marker wheel
---------------------------------------------------------------------------
;(function()
	local wraps, refs, binds = {}, {}, {}
	StartGame(nil, function()
		function SecureHandlerWrapScript(frame, script, owner, pre, post)
			wraps[frame] = wraps[frame] or {}
			wraps[frame][script] = { owner = owner, pre = pre, post = post }
		end
		function SecureHandlerSetFrameRef(frame, name, ref) refs[frame] = refs[frame] or {}; refs[frame][name] = ref end
		function SetOverrideBindingClick(owner, prio, key, name) binds[key] = name end
		function ClearOverrideBindings() binds = {} end
	end)
	local MW = StzxUI:GetModule("MarkerWheel")
	local wheel, opener = StzxUIMarkerWheel, StzxUIMarkerWheelKey
	check(wheel and opener and not wheel.shown, "marker wheel: built, hidden")
	local s = wheel.slices
	check(#s == 8 and s[0] and s[1].attributes.type == "raidtarget" and s[1].attributes.marker == 1
		and s[1].attributes.action == "set" and s[1].attributes.unit == "target" and s[5].attributes.marker == 8
		and s[0].attributes.action == "clear", "8 marker slices (set, never toggle off) and a clear in the middle")
	check(wheel.disc.texture:find("wheel%-disc%.png$") and wheel.rim.texture:find("wheel%-rim%.png$")
		and wheel.rim.vertex[1] == StzxUI.ACCENT.r and s[1].glow.texture:find("wheel%-slot%-hover%.png$"),
		"Augure's wheel art: dark disc, accent rim, accent glow on the slot under the mouse")
	check(s[1].points[1].y > 70 and math.abs(s[1].points[1].x) < 1 and s[3].points[1].x > 70,
		"...in a ring: star at the top, clockwise")
	local w = wraps[opener] and wraps[opener].OnClick
	check(w and w.owner == wheel and w.pre:find('"$cursor"', 1, true) and w.pre:find("IsUnderMouse", 1, true)
		and refs[opener].wheel == wheel and refs[opener].slice8 == s[8],
		"key down: wheel at the mouse; key up: the slice under the mouse marks the target (secure code)")
	check(opener.attributes.useOnKeyDown == false and opener.attributes.unit == "target",
		"...the opener acts on key up")
	check(wraps[s[1]].OnClick.post:find("Hide", 1, true), "clicking a slice hides the wheel after marking")
	check(next(binds) == nil, "no key picked yet: nothing bound")
	log.settings.STZXUI_MARKERWHEEL_KEY:SetValue("Z")
	check(binds.Z == "StzxUIMarkerWheelKey", "key Z picked: bound to the wheel")
	inCombat = true
	log.settings.STZXUI_MARKERWHEEL_KEY:SetValue("X")
	check(binds.Z and not binds.X, "changing the key in a fight waits")
	inCombat = false
	Fire("PLAYER_REGEN_ENABLED")
	check(binds.X and not binds.Z, "...and applies after")
	log.settings.STZXUI_MARKERWHEEL_ENABLED:SetValue(false)
	check(next(binds) == nil, "wheel off: the key is free again")
	log.settings.STZXUI_MARKERWHEEL_SIZE:SetValue(1.2)
	check(wheel.scale == 1.2, "size")
	SecureHandlerWrapScript, SecureHandlerSetFrameRef, SetOverrideBindingClick, ClearOverrideBindings = nil, nil, nil, nil
	check(MW.db.size == 1.2, "...saved")
end)()

---------------------------------------------------------------------------
-- HUD styles: Arcs, Brackets and Slab stand in for the player and target frames
---------------------------------------------------------------------------
;(function()
	StartGame(nil)
	local saved = StzxUIDB.profiles.Default.modules.UnitFrames
	check(saved.hudStyle == "CLASSIC" and saved.hud.spread == 170, "HUD: classic frames by default, HUD settings saved")
	check(StzxUI:GetModule("UnitFrames").frames.player, "classic: the player frame is built")
	log.settings.STZXUI_UNITFRAMES_HUDSTYLE:SetValue("ARCS")
	check(DialogShown() and DialogText():find("reload"), "picking a HUD style asks for a reload")
	units.target, unitState.target = nil, nil
	Reload()
	local UF = StzxUI:GetModule("UnitFrames")
	check(StzxUIHUDPlayer and StzxUIHUDTarget and UF.frames.player == nil and UF.frames.target == nil, "Arcs: no player or target frame, the HUD instead")
	check(UF.frames.focus and UF.frames.pet, "...focus and pet frames stay")
	check(StzxUI.movers.HUDPlayer and StzxUI.movers.HUDTarget and not StzxUI.movers.HUD and not StzxUI.movers.PlayerFrame,
		"...two movable frames, HUD: you and HUD: target")
	check(StzxUI.movers.HUDPlayer.label == "HUD: you" and StzxUI.movers.HUDTarget.label == "HUD: target"
		and StzxUI.movers.HUDTarget.category == "Unit frames", "...named like that in move mode")
	check(StzxUI.movers.PlayerCastBar and StzxUI.movers.TargetCastBar, "...the cast bars stay")
	-- The HUD's parts, through the two frames it made.
	local you, them = StzxUIHUDPlayer, StzxUIHUDTarget
	local P, T, hp, mp, th
	local v = { P = {}, T = {} }
	local function BoxIn(frame)
		for _, child in ipairs(frame.childList or {}) do
			for _, r in ipairs(child.childList or {}) do
				if r.kind == "FontString" and r.font and r.font.size >= 42 then return child end
			end
		end
	end
	for _, child in ipairs(you.childList or {}) do
		if child.kind == "StatusBar" and child.file and child.file:find("left%-regular") then hp = child end
		if child.kind == "StatusBar" and child.file and child.file:find("left%-line") then mp = child end
	end
	for _, child in ipairs(them.childList or {}) do
		if child.kind == "StatusBar" and child.file and child.file:find("right%-regular") then th = child end
	end
	check(hp and mp and th, "Arcs: your health and power arcs in your frame, the target's arc in its own")
	P, T = BoxIn(you), BoxIn(them)
	check(P and T, "each frame holds its own numbers")
	for _, region in ipairs(P.childList or {}) do
		if region.kind == "FontString" and region.font and region.font.size == 42 then v.P.big = region end
		if region.kind == "FontString" and region.font and region.font.size == 12 then v.P.name = region end
		if region.kind == "FontString" and region.font and region.font.size == 16 then v.P.line = region end
		if region.kind == "FontString" and region.font and region.font.size == 18 and region.color[2] > 0.9 then v.P.heal = region end
		if region.kind == "FontString" and region.font and region.font.size == 18 and region.color[2] < 0.9 then v.P.pct = region end
	end
	for _, region in ipairs(T.childList or {}) do
		if region.kind == "FontString" and region.font and region.font.size == 42 then v.T.big = region end
		if region.kind == "FontString" and region.font and region.font.size == 12 then v.T.name = region end
		if region.kind == "FontString" and region.font and region.font.size == 16 then v.T.line = region end
		if region.kind == "FontString" and region.font and region.font.size == 11 and not v.T.status then v.T.status = region end
	end
	check(v.P.big.text == "530" and v.P.pct.text == "76%" and v.P.name.text == "STRIKEZX  ·  18",
		"player: big health number, percent, name and level")
	check(v.P.line.text == "MANA 83%", "player: mana as a percent")
	check(hp.value == 530 and hp.max == 700 and mp.value == 18200, "arcs filled from health and mana")
	check(hp.colour[1] == 0.93, "a shaman's blue health beside mana blue goes white, so the two read apart")
	check(not T.shown and not th.shown, "no target: the target side is hidden")

	-- Like Blizzard's frames: secure unit buttons that take clicks, the target one unit-watched
	for _, f in ipairs({ you, them }) do
		check(f.attributes.unit and f.attributes["*type1"] == "target" and f.attributes["*type2"] == "togglemenu"
			and f.mouseEnabled and f.scripts.OnEnter, "left-click targets, right-click menu, tooltip: " .. f.attributes.unit)
	end
	check(you.attributes.unit == "player" and them.attributes.unit == "target", "...one for you, one for your target")
	check(them.unitWatch and not you.unitWatch, "the target frame shows only while you have a target")
	check(you.w == 300 and you.h == 220 and them.w == 293 and them.h == 220,
		"each frame is sized to its own arcs and numbers")
	log.settings.STZXUI_UNITFRAMESHUD_CLICKTHROUGH:SetValue(true)
	check(not you.mouseEnabled and not them.mouseEnabled, "Click-through: clicks go to the world")
	log.settings.STZXUI_UNITFRAMESHUD_CLICKTHROUGH:SetValue(false)
	check(you.mouseEnabled and them.mouseEnabled, "...and back")

	-- Status icons: combat or resting by your name
	extra.resting = true
	Fire("PLAYER_UPDATE_RESTING")
	local function Icons(box)
		local list = {}
		for _, child in ipairs(box.childList or {}) do
			for _, r in ipairs(child.childList or {}) do
				if r.kind == "Texture" and r.shown and r.texture then list[#list + 1] = r end
			end
		end
		return list
	end
	local icons = Icons(P)
	check(#icons == 1 and icons[1].texture:find("UI%-StateIcon") and icons[1].texCoord[1] == 0, "resting: the zzz by your name")
	unitState.player.leader, unitState.player.marker = true, 8
	Fire("RAID_TARGET_UPDATE")
	icons = Icons(P)
	check(#icons == 3 and icons[1].texture:find("RaidTargetingIcons") and icons[1].texCoord[1] == 0.75
		and icons[2].texture:find("LeaderIcon"), "raid marker (skull) and the leader crown too")
	log.settings.STZXUI_UNITFRAMESHUD_STATUSICONS:SetValue(false)
	check(#Icons(P) == 0, "Status icons off: none")
	log.settings.STZXUI_UNITFRAMESHUD_STATUSICONS:SetValue(true)
	unitState.player.leader, unitState.player.marker, extra.resting = nil, nil, nil
	Fire("RAID_TARGET_UPDATE")

	-- Target: an elite hostile NPC that's after you
	units.target = { name = "Murloc Raider", isPlayer = false }
	unitState.target = { hp = 120, hpMax = 480, reaction = 2, level = 17, classification = "elite", attackable = true }
	units.targettarget, unitState.targettarget = units.player, unitState.player
	Fire("PLAYER_TARGET_CHANGED")
	check(T.shown and th.shown and v.T.big.text == "25%" and v.T.line.text == "120 HP", "target: percent big, health under it")
	check(v.T.name.text == "MURLOC RAIDER  ·  17+" and th.colour[1] == 0.85, "target: name, elite level, hostile red")
	check(v.T.status.text == "ON YOU", "target: ON YOU when it's after you")
	units.targettarget, unitState.targettarget = nil, nil
	Fire("UNIT_TARGET", "target")
	check(v.T.status.text == "", "...gone when it isn't")

	-- Secret values in a fight
	unitState.player.hp = SECRET
	Fire("UNIT_HEALTH", "player")
	check(hp.value == SECRET and v.P.big.text == SECRET_TEXT and v.P.pct.text == SECRET_TEXT,
		"secret health goes straight to the arc and the text, no errors")
	unitState.player.hp = 530

	-- Incoming heals: on Arcs, a heal arc filled to health + heals (plain numbers only)
	function UnitGetIncomingHeals(u) return unitState[u] and unitState[u].incoming end
	unitState.player.incoming = 100
	Fire("UNIT_HEAL_PREDICTION", "player")
	check(hp.healArc.shown and hp.healArc.value == 630 and v.P.heal.text == "+100", "incoming heal: green arc to 630, +100")
	unitState.player.incoming = SECRET
	Fire("UNIT_HEAL_PREDICTION", "player")
	check(not hp.healArc.shown and v.P.heal.text == "", "a secret heal can't be added up: the heal arc hides")
	unitState.player.incoming = nil

	-- Live settings
	local wide = you.w
	log.settings.STZXUI_UNITFRAMESHUD_GAP:SetValue(30)
	check(you.w == wide + 16 and StzxUI.movers.HUDPlayer.baseWidth == you.w, "text gap: your frame widens, its mover box too")
	log.settings.STZXUI_UNITFRAMESHUD_GAP:SetValue(14)
	log.settings.STZXUI_UNITFRAMESHUD_WEIGHT:SetValue("BOLD")
	check(hp.file:find("hud%-arc%-left%-bold%.png$") and th.file:find("hud%-arc%-right%-bold%.png$"), "weight: bold arcs")
	log.settings.STZXUI_UNITFRAMESHUD_SHOWPOWER:SetValue(false)
	check(not mp.shown and v.P.line.text == "", "power bar off")
	log.settings.STZXUI_UNITFRAMESHUD_SHOWPOWER:SetValue(true)

	-- Test frames in move mode: a made-up target to place
	units.target, unitState.target = nil, nil
	Fire("PLAYER_TARGET_CHANGED")
	StzxUI:SetTestMode(true)
	check(T.shown and v.T.name.text == "BURLY ROCKJAW TROGG  ·  12", "test frames: a sample target")
	check(not them.unitWatch and them.shown, "...its frame shown without a target, so it can be placed")
	StzxUI:SetTestMode(false)
	check(not T.shown and them.unitWatch, "...gone again, back to showing only with a target")

	-- Combo points for a rogue
	unitState.player.class = "ROGUE"
	unitState.player.combo = 3
	units.target = { name = "Kobold", isPlayer = false }
	unitState.target = { hp = 50, hpMax = 100, reaction = 2, level = 5, attackable = true }
	Fire("PLAYER_TARGET_CHANGED")
	local combo
	for _, child in ipairs(them.childList or {}) do if child.pips then combo = child end end
	check(combo and combo.shown and combo.pips[3].value == 3, "combo points on the target side")
	unitState.player.class = "SHAMAN"

	-- Brackets: straight bars, heals as a stretch that copes with secrets
	saved = StzxUIDB.profiles.Default.modules.UnitFrames
	saved.hudStyle = "BRACKETS"
	Reload()
	local bars = {}
	for _, f in ipairs({ StzxUIHUDPlayer, StzxUIHUDTarget }) do
		for _, child in ipairs(f.childList or {}) do if child.kind == "StatusBar" then bars[#bars + 1] = child end end
	end
	check(#bars == 3 and bars[1].heal and bars[3].heal, "Brackets: three upright bars, with heal stretches")
	unitState.player.incoming = SECRET
	Fire("UNIT_HEAL_PREDICTION", "player")
	check(bars[1].healClip.shown and bars[1].heal.value == SECRET, "Brackets: a secret heal still shows as a stretch")
	unitState.player.incoming = nil

	-- Slab: wide blocks; the target's power row says who it's after
	saved.hudStyle = "SLAB"
	units.targettarget, unitState.targettarget = units.player, unitState.player
	unitState.target.classification = "elite"
	Reload()
	local TS = StzxUIHUDTarget.childList[#StzxUIHUDTarget.childList] -- (found below by its text)
	for _, child in ipairs(StzxUIHUDTarget.childList) do if child.childList and #child.childList > 6 then TS = child end end
	local rowRight, level
	for _, region in ipairs(TS.childList or {}) do
		if region.kind == "FontString" and region.text == "YOU" then rowRight = region end
		if region.kind == "FontString" and region.text == "5+" then level = region end
	end
	check(rowRight and rowRight.color[1] == 1, "Slab: TARGETING YOU, in red")
	check(level and level.color[1] == 0.95, "Slab: an elite's level in gold")
	units.targettarget, unitState.targettarget = nil, nil
	UnitGetIncomingHeals = nil
	saved.hudStyle = "CLASSIC"
	units.target, unitState.target = nil, nil
	unitState.player.combo = nil
	Reload()
	check(StzxUI:GetModule("UnitFrames").frames.player, "back to classic: the player frame returns")
end)()

;(function()
	---------------------------------------------------------------------------
	-- Hairline: the Slab blocks with thin lines
	---------------------------------------------------------------------------
	StartGame(nil)
	local saved = StzxUIDB.profiles.Default.modules.UnitFrames
	saved.hudStyle = "HAIRLINE"
	units.target, unitState.target = nil, nil
	Reload()
	local box
	for _, child in ipairs(StzxUIHUDPlayer.childList or {}) do if child.childList and #child.childList > 6 then box = child end end
	local bars, big = {}, nil
	for _, child in ipairs(box and box.childList or {}) do
		if child.kind == "StatusBar" then bars[#bars + 1] = child end
		if child.kind == "FontString" and child.font and child.font.size == 52 then big = child end
	end
	check(#bars == 2 and bars[1].h == 2 and bars[2].h == 1, "Hairline: a 2 px health line and a 1 px power line")
	check(big and big.text == "530", "Hairline: the big number")
	log.settings.STZXUI_UNITFRAMESHUD_WEIGHT:SetValue("BOLD")
	check(bars[1].h == 3 and bars[2].h == 2, "Hairline: bold is 3 px and 2 px")

	-- An old single HUD position becomes two, each side where it was.
	saved.hudStyle = "ARCS"
	saved.hud.weight = "REGULAR"
	StzxUIDB.profiles.Default.positions = StzxUIDB.profiles.Default.positions or {}
	StzxUIDB.profiles.Default.positions.HUD = { x = -500, y = 100 }
	StzxUIDB.profiles.Default.positions.HUDPlayer, StzxUIDB.profiles.Default.positions.HUDTarget = nil, nil
	Reload()
	local pos = StzxUI.profile.positions
	-- Old box: 2 * (170 + 110 + 14 + 230) = 1048 wide, 220 tall; its middle at (24, -10).
	check(pos.HUD == nil and pos.HUDPlayer and pos.HUDTarget, "old HUD position moved over to the two frames")
	check(pos.HUDPlayer.x == 24 - 170 - 300 and pos.HUDPlayer.y == 100 and pos.HUDTarget.x == 24 + 170
		and pos.HUDTarget.y == 100, "...your frame ends where the left side did, the target's starts where the right did")
	pos.HUDPlayer, pos.HUDTarget = nil, nil

	---------------------------------------------------------------------------
	-- Flanks: the party either side of the HUD
	---------------------------------------------------------------------------
	local GF = StzxUIDB.profiles.Default.modules.GroupFrames
	check(GF.party.look == "CLASSIC", "Party look: classic by default")
	log.settings.STZXUI_GROUPPARTY_LOOK:SetValue("FLANKS")
	check(DialogShown(), "picking Flanks asks for a reload")
	saved.hudStyle = "ARCS"
	StzxUIDB.profiles.Default.modules.GroupFrames.clickCast.shift1 = "Healing Wave"
	function UnitThreatSituation(u) return unitState[u] and unitState[u].threat end
	function UnitGetIncomingHeals(u) return unitState[u] and unitState[u].incoming end
	units.party1 = { name = "Liala", surname = "Brightwood", isPlayer = true }
	unitState.party1 = { class = "DRUID", hp = 300, hpMax = 400, threat = 3, incoming = 50 }
	units.party3 = { name = "Gorr", isPlayer = true }
	unitState.party3 = { class = "SHAMAN", hp = 0, hpMax = 500, dead = true }
	group.kind, group.units = "party", { "party1", "party3" }
	Reload()
	check(StzxUIFlanks and StzxUI.movers.PartyFrames == nil, "Flanks built beside the HUD, instead of the party frames")
	check(StzxUIFlanks.stateDriver and StzxUIFlanks.stateDriver.condition:find("[group:raid] hide", 1, true),
		"...steps aside in a raid (secure state driver)")
	local b1 = StzxUIFlank1
	check(b1.attributes.unit == "party1" and b1.attributes["*type1"] == "target" and b1.unitWatch,
		"member buttons: party1, left-click targets, shown only while they're there")
	check(b1.attributes["shift-type1"] == "spell" and b1.attributes["shift-spell1"] == "Healing Wave",
		"click-casting works on the flanks")
	local face1, face3 = b1.allPointsOf, StzxUIFlank3.allPointsOf
	local function Texts(face)
		local t = {}
		for _, r in ipairs(face.childList or {}) do if r.kind == "FontString" then t[#t + 1] = r.text end end
		return table.concat(t, "|")
	end
	check(face1.shown and Texts(face1) == "LIALA|75%", "party1 on the left: name and percent")
	check(face3.shown and Texts(face3) == "GORR|DEAD", "party3 on the right: DEAD")
	check(not StzxUIFlank2.allPointsOf.shown, "an empty slot stays hidden")
	local bar1
	for _, c in ipairs(face1.childList or {}) do if c.kind == "StatusBar" then bar1 = c end end
	check(bar1.value == 300 and bar1.max == 400 and bar1.heal.value == 50, "health bar, with the incoming heal stretch")
	local dot
	for _, r in ipairs(face1.childList or {}) do if r.kind == "Texture" and r.w == 7 then dot = r end end
	check(dot and dot.shown, "red dot: something is attacking them")
	rangeOf.party1 = { false, true }
	unitState.party1.hp = 100
	Fire("UNIT_HEALTH", "party1")
	check(Texts(face1) == "LIALA|25%" and face1.alpha == 0.45, "updates live; fades out of range")
	rangeOf.party1 = nil
	log.settings.STZXUI_GROUPCLICK_SHIFT1:SetValue("Lesser Healing Wave")
	check(b1.attributes["shift-spell1"] == "Lesser Healing Wave", "changing click-casting reaches the flanks")
	group.kind, group.units = "raid", { "party1", "party3" }
	Fire("GROUP_ROSTER_UPDATE")
	check(not face1.shown, "in a raid the flanks step aside")
	group.kind, group.units = nil, {}
	units.party1, unitState.party1, units.party3, unitState.party3 = nil, nil, nil, nil
	Fire("GROUP_ROSTER_UPDATE")
	StzxUI:SetTestMode(true)
	check(face1.shown and Texts(face1) == "CORKY|92%" and Texts(StzxUIFlank4.allPointsOf) == "THISTLE|DEAD",
		"test frames: four sample members")
	StzxUI:SetTestMode(false)
	check(not face1.shown, "...gone again")

	-- Without a HUD style, Flanks falls back to the classic party frames.
	saved.hudStyle = "CLASSIC"
	Reload()
	check(StzxUIPartyHeader and StzxUI.movers.PartyFrames, "no HUD: the classic party frames instead")
	GF = StzxUIDB.profiles.Default.modules.GroupFrames
	GF.party.look = "CLASSIC"
	GF.clickCast.shift1 = ""
	UnitThreatSituation, UnitGetIncomingHeals = nil, nil

	---------------------------------------------------------------------------
	-- Swing timer
	---------------------------------------------------------------------------
	Reload()
	local ST = StzxUI:GetModule("SwingTimer")
	check(ST.enabled and StzxUI.movers.SwingTimer and StzxUI.movers.SwingTimer.category == "Helpers",
		"swing timer: on, movable under Helpers")
	check(log.settings.STZXUI_SWINGTIMER_ENABLED, "swing timer settings on the Combat page")
	check(extra.swingRangeChecks and extra.swingRangeChecks[0], "asks the game for range updates")
	local holder = StzxUISwingTimer
	check(not holder.shown, "nothing shows before you swing")
	Fire("PLAYER_SWING", 2.6, 0)
	local main, off = ST.rows[1], ST.rows[2]
	check(holder.shown and main.shown and not off.shown, "a main-hand swing: one line")
	check(main.label.text == "MAIN HAND" and main.time.text == "2.6", "label and time to the next swing")
	now = now + 1.3
	ST.Paint()
	check(main.time.text == "1.3" and math.abs(main.fill.w - 120) < 0.01, "half way: the line is half full")
	Fire("PLAYER_SWING", SECRET, 1)
	check(not off.shown, "a secret swing time and no off-hand weapon: no line")
	extra.speeds = { 2.6, 1.8 }
	Fire("PLAYER_SWING", SECRET, 1)
	check(off.shown and off.time.text == "1.8", "a secret swing time falls back to the off hand's own speed")
	extra.currentSpell = "Spell 78"
	unitState.player.class = "WARRIOR"
	Fire("ACTIONBAR_UPDATE_STATE")
	check(main.label.text == "SPELL 78" and main.fill.vertex[1] == 0.92, "a queued Heroic Strike: its name, warm red line")
	extra.currentSpell = nil
	unitState.player.class = "SHAMAN"
	Fire("ACTIONBAR_UPDATE_STATE")
	Fire("PLAYER_SWING_RANGE_UPDATE", 0, false, true)
	check(main.time.color[1] == 1 and main.time.color[2] == 0.35, "out of reach: the time turns red")
	Fire("PLAYER_SWING_RANGE_UPDATE", 0, true, true)
	now = now + 5
	ST.Paint()
	check(not holder.shown, "after the swing (and a moment's grace) it's gone")
	log.settings.STZXUI_SWINGTIMER_OFFHAND:SetValue(false)
	Fire("PLAYER_SWING", 1.8, 1)
	check(not holder.shown, "off hand switched off: no line")
	log.settings.STZXUI_SWINGTIMER_OFFHAND:SetValue(true)
	StzxUI:SetTestMode(true)
	check(main.shown and off.shown and ST.rows[3].shown, "test frames: three sample lines")
	StzxUI:SetTestMode(false)
	extra.speeds = nil
end)()

io.write(("%d passed, %d failed\n"):format(passes, failures))
os.exit(failures == 0 and 0 or 1)
