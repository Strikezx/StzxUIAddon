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
		editMode = [==[5 0 59 0 0 0 7 7 UIParent 1.1 31.4 -1 ##$$%/&&'%)$+#,$ 0 1 0 8 2 MainActionBar 0.0 4.0 -1 ##$$%/&&'%(#,$ 0 2 0 8 2 MultiBarBottomLeft 0.0 4.0 -1 ##$$%/&&'%(#,$ 0 3 0 4 4 UIParent 300.0 -520.8 -1 ##$&%/&%'%(#,$ 0 4 0 4 4 UIParent -300.0 -519.2 -1 ##$&%/&%'%(#,$ 0 5 1 1 4 UIParent 0.0 0.0 -1 ##$$%/&('%(#,$ 0 6 1 1 4 UIParent 0.0 -50.0 -1 ##$$%/&('%(#,$ 0 7 1 1 4 UIParent 0.0 -100.0 -1 ##$$%/&('%(#,$ 0 10 0 8 2 MultiBarBottomRight 0.0 4.0 -1 ##$$&%'% 0 11 0 7 7 UIParent -515.2 402.0 -1 ##$%&&'%,# 0 12 0 6 0 MultiBarBottomRight 0.0 4.0 -1 ##$$&%'% 1 -1 0 7 7 UIParent 0.0 464.0 -1 ##$#%# 2 -1 0 0 0 UIParent 1883.7 -36.3 -1 #$$#%'&( 3 0 0 1 1 UIParent -398.0 -686.0 -1 $#3# 3 1 0 1 1 UIParent 400.0 -686.0 -1 %#3# 3 2 0 1 1 UIParent 573.5 -789.5 -1 %#&#3# 3 3 0 0 0 UIParent 768.7 -956.0 -1 '#(#)#-=.+/#1$3#5#6(7-7$8(9( 3 4 0 0 0 UIParent 682.7 -0.0 -1 ,%-;.+/#0%1#2(3#5#6(7-7$8(9( 3 5 0 2 2 UIParent -218.7 -402.0 -1 &#*$3# 3 6 1 5 5 UIParent 0.0 0.0 -1 -=.+/#4$5#6(7-7$8(9( 3 7 1 4 4 UIParent 0.0 0.0 -1 3# 4 -1 1 7 7 UIParent 0.0 -4.0 -1 # 5 -1 1 7 7 UIParent 0.0 -4.0 -1 # 6 0 0 4 4 UIParent 617.2 500.0 -1 ##$#%$&/(')( 6 1 0 0 6 BuffFrame 0.0 -4.0 -1 ##$#%$'-(')(-$ 6 2 1 1 1 UIParent 0.0 -25.0 -1 ##$#%$&.(()(+#,-,$ 7 -1 1 7 7 UIParent 0.0 -4.0 -1 # 8 -1 0 7 7 UIParent -799.8 34.0 -1 #'$($$%%&4 9 -1 0 6 0 MultiBarLeft 0.0 4.0 -1 # 10 -1 1 0 0 UIParent 16.0 -116.0 -1 # 11 -1 0 0 0 UIParent 318.7 -35.0 -1 # 12 -1 0 4 4 UIParent -882.0 250.0 -1 #:$<%% 13 -1 0 8 2 BagsBar 0.0 4.0 -1 ##$#%$ 14 -1 0 7 7 UIParent 947.0 1.5 -1 ##$#%# 15 0 0 4 4 UIParent 0.0 -584.7 -1 &$ 15 1 0 7 7 UIParent 0.0 2.0 -1 &# 16 -1 0 8 6 BagsBar -3.5 0.5 -1 #( 17 -1 0 1 1 UIParent 0.0 -202.0 -1 ## 18 -1 1 5 5 UIParent 0.0 0.0 -1 #- 19 -1 1 7 7 UIParent 0.0 0.0 -1 ## 20 0 0 4 4 UIParent 167.0 -150.0 -1 #$$-%$&$'%(-($)#+$,$-$ 20 1 0 1 1 UIParent -167.0 -702.0 -1 #$$*%$&('%(-($)#+$,$-$ 20 2 0 1 1 UIParent 0.0 -752.0 -1 ##$$%$&%'%(-($)#+$,$-$ 20 3 0 0 0 UIParent 1700.7 -711.0 -1 #$$$%#&&''(A)#*#+$,$-$.-.$ 21 -1 0 1 1 UIParent -0.0 -151.6 -1 ##%#&#'((()#*-*$+%,$-#.#/(0#1# 22 0 1 8 7 UIParent -457.0 336.0 -1 #$$$%#&('((#)U*$+%,$-#.#/U0% 22 1 1 1 1 UIParent 0.0 -40.0 -1 &('()U*#+% 22 2 1 1 1 UIParent 0.0 -90.0 -1 &('()U*#+% 22 3 1 1 1 UIParent 0.0 -130.0 -1 &('()U*#+% 23 -1 0 6 0 DurabilityFrame 0.0 4.0 -1 ##$%%$&1&$'j(%)P+$,$-$.(/P 24 -1 1 1 1 UIParent 0.0 -182.0 -1 # 25 -1 0 4 4 UIParent -300.0 -200.0 -1 # 26 0 0 8 6 MultiBarLeft 30.0 -2.0 -1 #$ 26 1 0 7 7 UIParent 1229.2 0.0 -1 #$ 27 -1 1 4 4 Minimap -68.0 -68.0 -1 #- 28 -1 1 4 4 UIParent 0.0 0.0 -1 #& 29 0 0 7 7 UIParent -0.0 152.0 -1 #($U%#&A&$'%($)$ 29 1 0 7 7 UIParent 0.0 152.0 -1 #($U%#&7&$'#($)$ 29 2 0 7 7 UIParent 0.0 152.0 -1 #($U%#&A&$'#($)$]==],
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
