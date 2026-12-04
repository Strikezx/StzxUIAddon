-- StzxUI: starter layouts
--
-- Ready-made setups a new StzxUI user can start from, on the Profiles page:
--
--   * a StzxUI profile string: one click adds it as a new profile (your own
--     profiles stay as they are) and switches to it;
--   * a Blizzard Edit Mode layout string: shown in a box to copy into Edit
--     Mode's own Import. StzxUI doesn't write Edit Mode layouts itself:
--     changing Edit Mode from addon code can "taint" it and cause "action
--     blocked" errors in fights, and Blizzard's Import is the safe way in.
--
-- To update a layout: export it again (/stzx > Profiles > Export; Edit Mode >
-- Layout > Share > Copy to Clipboard) and replace its string below.

local StzxUI = _G.StzxUI

StzxUI.STARTER_LAYOUTS = {
	{
		by = "Strikezx",
		screen = "2560x1440",
		profileName = "Strikezx's StzxUI layout",
		editModeName = "Strikezx's EditMode layout",
		profile = [==[!STZX1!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]==],
		editMode = [==[5 0 59 0 0 0 7 7 UIParent 1.1 31.4 -1 ##$$%/&&'%)$+#,$ 0 1 0 8 2 MainActionBar 0.0 4.0 -1 ##$$%/&&'%(#,$ 0 2 0 8 2 MultiBarBottomLeft 0.0 4.0 -1 ##$$%/&&'%(#,$ 0 3 0 4 4 UIParent 300.0 -520.8 -1 ##$&%/&%'%(#,$ 0 4 0 7 7 UIParent -297.0 32.2 -1 ##$&%/&%'%(#,$ 0 5 0 0 0 UIParent 1559.6 -1174.5 -1 ##$$%)&#'%(#,$ 0 6 1 1 4 UIParent 0.0 -50.0 -1 ##$$%/&('%(#,$ 0 7 1 1 4 UIParent 0.0 -100.0 -1 ##$$%/&('%(#,$ 0 10 0 6 0 MultiBarRight 0.0 4.0 -1 ##$$&%'% 0 11 0 7 7 UIParent -515.2 402.0 -1 ##$%&&'%,# 0 12 0 8 2 MultiBarLeft 0.0 4.0 -1 ##$$&%'% 1 -1 0 4 4 UIParent 4.8 -149.7 -1 ##$#%# 2 -1 0 0 0 UIParent 1883.7 -36.3 -1 #$$#%'&( 3 0 0 1 1 UIParent -398.0 -686.0 -1 $#3# 3 1 0 1 1 UIParent 400.0 -686.0 -1 %#3# 3 2 0 1 1 UIParent 573.5 -789.5 -1 %#&#3# 3 3 0 0 0 UIParent 768.7 -956.0 -1 '#(#)#-=.+/#1$3#5#6(7-7$8(9( 3 4 0 0 0 UIParent 682.7 -0.0 -1 ,%-;.+/#0%1#2(3#5#6(7-7$8(9( 3 5 0 2 2 UIParent -359.7 -865.5 -1 &#*$3# 3 6 1 5 5 UIParent 0.0 0.0 -1 -=.+/#4$5#6(7-7$8(9( 3 7 1 4 4 UIParent 0.0 0.0 -1 3# 4 -1 1 7 7 UIParent 0.0 -4.0 -1 # 5 -1 1 7 7 UIParent 0.0 -4.0 -1 # 6 0 0 4 4 UIParent 617.2 500.0 -1 ##$#%$&/(')( 6 1 0 0 6 BuffFrame 0.0 -4.0 -1 ##$#%$'-(')(-$ 6 2 1 1 1 UIParent 0.0 -25.0 -1 ##$#%$&.(()(+#,-,$ 7 -1 1 7 7 UIParent 0.0 -4.0 -1 # 8 -1 0 7 7 UIParent -799.8 34.0 -1 #'$($$%%&4 9 -1 0 6 0 MultiBarLeft 0.0 4.0 -1 # 10 -1 1 0 0 UIParent 16.0 -116.0 -1 # 11 -1 0 0 0 UIParent 318.7 -35.0 -1 # 12 -1 0 4 4 UIParent -882.0 250.0 -1 #:$<%% 13 -1 0 8 2 BagsBar 0.0 4.0 -1 ##$#%$ 14 -1 0 7 7 UIParent 947.0 1.5 -1 ##$#%# 15 0 0 4 4 UIParent 0.0 -584.7 -1 &$ 15 1 0 7 7 UIParent 0.0 2.0 -1 &# 16 -1 0 8 6 BagsBar -3.5 0.5 -1 #( 17 -1 0 1 1 UIParent 0.0 -202.0 -1 ## 18 -1 1 5 5 UIParent 0.0 0.0 -1 #- 19 -1 1 7 7 UIParent 0.0 0.0 -1 ## 20 0 0 4 4 UIParent 167.0 -131.0 -1 #$$-%$&$'%(-($)$+$,$-$ 20 1 0 1 1 UIParent -183.0 -702.0 -1 #$$*%$&('%(-($)$+$,$-$ 20 2 0 1 1 UIParent -0.0 -802.0 -1 ##$$%$&$'&(-($)#+$,$-$ 20 3 0 2 8 MinimapCluster 0.0 -4.0 -1 #$$$%#&&''(A)#*#+$,$-$.-.$ 21 -1 0 7 7 UIParent -0.0 401.6 -1 #$%#&$'((()#*-*$+$,$-#.$/(0$1# 22 0 1 8 7 UIParent -457.0 336.0 -1 #$$$%#&('((#)U*$+%,$-#.#/U0% 22 1 1 1 1 UIParent 0.0 -40.0 -1 &('()U*#+% 22 2 1 1 1 UIParent 0.0 -90.0 -1 &('()U*#+% 22 3 1 1 1 UIParent 0.0 -130.0 -1 &('()U*#+% 23 -1 0 6 0 DurabilityFrame 0.0 4.0 -1 ##$%%$&1&$'j(%)P+$,$-$.(/P 24 -1 1 1 1 UIParent 0.0 -182.0 -1 # 25 -1 0 4 4 UIParent -300.0 -200.0 -1 # 26 0 0 8 6 MultiBarLeft 30.0 -2.0 -1 #$ 26 1 0 7 7 UIParent 1229.2 0.0 -1 #$ 27 -1 1 4 4 Minimap -68.0 -68.0 -1 #- 28 -1 0 4 4 UIParent 4.0 100.0 -1 #& 29 0 0 7 7 UIParent -0.0 152.0 -1 #($U%#&A&$'%($)$ 29 1 0 7 7 UIParent 0.0 152.0 -1 #($U%#&7&$'#($)$ 29 2 0 7 7 UIParent 0.0 152.0 -1 #($U%#&A&$'#($)$]==],
	},
}

-- Settings that belong to one character or class, never shipped with a
-- starter layout (whatever the string holds, they start empty).
local function MakeImpersonal(data)
	local group = data.modules and data.modules.GroupFrames
	if group then group.clickCast = nil end -- click-cast spells are class-specific
	return data
end

-- Add `layout`'s StzxUI profile as a new profile and switch to it (asks to
-- reload). Returns the new profile's name, or nil plus a reason.
function StzxUI:UseStarterLayout(layout)
	local data, problem = self:DecodeProfile(layout.profile)
	if not data then return nil, problem end
	local name = self:FreeProfileName(layout.profileName)
	self.db.profiles[name] = MakeImpersonal(data) -- (the click-cast table refills with empty defaults on load)
	self:SwitchProfile(name)
	return name
end
