-- StzxUI Bags: which section an item goes in, and in what order
--
-- Plain rules from what the game says about the item (no lists of item IDs,
-- so it works for Forever's new items too):
--
--   New items      the game marks it new (C_NewItems), if "new items first" is on
--   Junk           poor quality (grey)
--   Quest items    item class "Quest", or the game says it's for a quest
--   Gear           weapons and armour
--   Consumables    potions, food, scrolls, bandages ...
--   Trade goods    trade goods, reagents and gems
--   Recipes        recipes and patterns
--   Bags & ammo    bags, quivers, arrows and bullets
--   Keys           keys
--   Other          everything else (hearthstone, toys, pets ...)
--
-- Item classes are Blizzard's Enum.ItemClass numbers (C_Item.GetItemInfoInstant's
-- sixth return), written out here so the rules read plainly.

local _, ns = ...

local CLASS = {
	CONSUMABLE = 0, CONTAINER = 1, WEAPON = 2, GEM = 3, ARMOR = 4, REAGENT = 5,
	PROJECTILE = 6, TRADEGOODS = 7, RECIPE = 9, QUIVER = 11, QUEST = 12, KEY = 13,
}
local POOR = 0

-- Sections, top to bottom. "Empty" is the free slots (one to drop items on).
ns.SECTIONS = {
	{ key = "NEW", label = "New items" },
	{ key = "GEAR", label = "Gear" },
	{ key = "QUEST", label = "Quest items" },
	{ key = "CONSUMABLE", label = "Consumables" },
	{ key = "TRADE", label = "Trade goods" },
	{ key = "RECIPE", label = "Recipes" },
	{ key = "BAGS", label = "Bags & ammo" },
	{ key = "KEYS", label = "Keys" },
	{ key = "OTHER", label = "Other" },
	{ key = "JUNK", label = "Junk" },
	{ key = "EMPTY", label = "Empty" },
}

-- item: { quality, classID, isQuest, isNew } (nil item = an empty slot).
-- opts: { newFirst = true/false, grouped = true/false }
function ns.SectionOf(item, opts)
	if not item then return "EMPTY" end
	opts = opts or {}
	if not opts.grouped then return "OTHER" end -- one big list (ungrouped)
	if opts.newFirst and item.isNew then return "NEW" end
	if item.quality == POOR then return "JUNK" end
	local class = item.classID
	if item.isQuest or class == CLASS.QUEST then return "QUEST" end
	if class == CLASS.WEAPON or class == CLASS.ARMOR then return "GEAR" end
	if class == CLASS.CONSUMABLE then return "CONSUMABLE" end
	if class == CLASS.TRADEGOODS or class == CLASS.REAGENT or class == CLASS.GEM then return "TRADE" end
	if class == CLASS.RECIPE then return "RECIPE" end
	if class == CLASS.CONTAINER or class == CLASS.QUIVER or class == CLASS.PROJECTILE then return "BAGS" end
	if class == CLASS.KEY then return "KEYS" end
	return "OTHER"
end

-- Within a section: best quality first, then like with like (class,
-- subclass, item), bigger stacks first, then bag order so it never jumps.
function ns.SortItems(a, b)
	if (a.quality or 0) ~= (b.quality or 0) then return (a.quality or 0) > (b.quality or 0) end
	if (a.classID or 99) ~= (b.classID or 99) then return (a.classID or 99) < (b.classID or 99) end
	if (a.subClassID or 99) ~= (b.subClassID or 99) then return (a.subClassID or 99) < (b.subClassID or 99) end
	if (a.itemID or 0) ~= (b.itemID or 0) then return (a.itemID or 0) < (b.itemID or 0) end
	if (a.count or 1) ~= (b.count or 1) then return (a.count or 1) > (b.count or 1) end
	if a.bag ~= b.bag then return a.bag < b.bag end
	return a.slot < b.slot
end

-- Does an item match the search words? (Its name is in its link: [Name].)
function ns.Matches(item, query)
	if not query or query == "" then return true end
	local name = item.link and item.link:match("%[(.-)%]") or ""
	return name:lower():find(query:lower(), 1, true) ~= nil
end
