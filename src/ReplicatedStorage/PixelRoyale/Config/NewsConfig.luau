-- NewsConfig: cards shown by UI.LobbyFX.NewsPanel (ARCHITECTURE section 31).
-- Each entry: { id, title, body, accent = "Gold"|"Purple"|"Blue"|"Green",
-- icon = SpriteForge item id (optional), iconRarity = rarity for that icon (optional, default Common),
-- shopIcon = ShopArt key drawn with PageKit.Icon (optional), reward = { kind, id?, n? } drawn with PageKit.RewardArt (optional),
-- link = lobby screen key passed to NewsPanel.OnPick when the card is clicked (optional),
-- timer = "season" | "daily" | "limited": a live gold line under the title (optional; "limited" shows only while a bundle is on sale) }.
-- Order: season, limited, quests, welcome, walls, loot. Every number and name is computed from the configs, never typed.
-- A card whose config cannot be read is left out; the module still returns the rest.
-- Content must stay truthful: no dates, no prices, and only features that exist in the game now.

local function titleCase(s: string): string
	return (string.gsub(string.lower(s), "(%a)(%w*)", function(a, b)
		return string.upper(a) .. b
	end))
end

-- "A", "A and B", "A, B and C"
local function joinList(list: { string }): string
	local n = #list
	if n <= 1 then
		return list[1] or ""
	end
	if n == 2 then
		return list[1] .. " and " .. list[2]
	end
	return table.concat(list, ", ", 1, n - 1) .. " and " .. list[n]
end

local function seasonCard()
	local BattlePassConfig = require(script.Parent.BattlePassConfig)
	local index = BattlePassConfig.SeasonAt(os.time()).index
	local pass = BattlePassConfig.GetPass(index)
	if pass == nil then
		return nil
	end
	local free = BattlePassConfig.Totals(pass, "Free")
	local premium = BattlePassConfig.Totals(pass, "Premium")
	local cosmetics = free.items + premium.items
	return {
		id = "season",
		title = "SEASON " .. index .. ": " .. pass.name,
		body = "The battle pass is open: " .. BattlePassConfig.Tiers .. " tiers and " .. cosmetics
			.. " cosmetics to unlock by playing. Every player gets the free track.",
		accent = "Gold",
		link = "BATTLE PASS",
		timer = "season",
		shopIcon = "PassBadgePremium",
	}
end

local function limitedCard()
	local ShopConfig = require(script.Parent.ShopConfig)
	local names = {}
	for _, p in ipairs(ShopConfig.Products) do
		if p.kind == "limited" then
			table.insert(names, titleCase(p.name))
		end
	end
	if #names == 0 then
		return nil
	end
	return {
		id = "limited",
		title = "LIMITED BUNDLES",
		body = joinList(names) .. ": complete sets with their own skins, blasters and walls. Each one leaves the shop when its time is over.",
		accent = "Purple",
		link = "SHOP:Limited",
		timer = "limited",
		reward = { kind = "item", id = "skin_dragon" },
	}
end

local function questsCard()
	local ProgressConfig = require(script.Parent.ProgressConfig)
	local bonusName = "bonus"
	local bonus = ProgressConfig.WeeklyBonus[1]
	if bonus and bonus.kind == "chest" then
		bonusName = titleCase(ProgressConfig.Chests[bonus.id].name)
	end
	return {
		id = "quests",
		title = "DAILY AND WEEKLY QUESTS",
		body = #ProgressConfig.Daily .. " new quests every day and " .. ProgressConfig.Weekly.count
			.. " every week bring XP and Pixel Coins. Finish all weekly quests for a " .. bonusName .. ".",
		accent = "Green",
		link = "QUESTS",
		timer = "daily",
		shopIcon = "QuestScroll",
	}
end

-- Each card builder runs in a pcall: a broken config leaves out its card only.
local cards = {}
for _, build in ipairs({ seasonCard, limitedCard, questsCard }) do
	local ok, card = pcall(build)
	if ok and type(card) == "table" then
		table.insert(cards, card)
	elseif not ok then
		warn("[PixelRoyale] NewsConfig: a card was left out: " .. tostring(card))
	end
end

table.insert(cards, {
	id = "welcome",
	title = "WELCOME TO PIXEL ROYALE",
	body = "Up to 24 players drop into one arena. Loot up, build walls and outlast the storm. The last team standing wins.",
	accent = "Gold",
})
table.insert(cards, {
	id = "walls",
	title = "WALL BUILDING",
	body = "Press Q to build and F to switch material. Hit trees, rocks and scrap with the pickaxe to gather wood, brick and metal.",
	accent = "Blue",
	icon = "Mat_Wood",
})
table.insert(cards, {
	id = "loot",
	title = "LOOT AND CHESTS",
	body = "Weapons come in five rarity colours. Hold E at a chest to open it. Chests show their drop odds before you open them.",
	accent = "Purple",
	icon = "BurstBlaster",
	iconRarity = "Rare",
})

return cards
