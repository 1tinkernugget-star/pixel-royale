-- ShopConfig (ARCHITECTURE sections 49 and 60): prices, rotation, bundles, seasons, gem packs, Robux bundles and passes.
-- Pure data + pure functions: the server sells from it and the client displays from it, so both agree.
-- Rotation is a fixed schedule computed from UTC time: every server and every player sees the same offers, and the
-- countdowns are real (a window ends when its items leave; no item is offered in two windows in a row).
-- No random items anywhere: every offer says exactly what it gives.
local CosmeticConfig = require(script.Parent.CosmeticConfig)
local EconomyConfig = require(script.Parent.EconomyConfig)

local ShopConfig = {}

local DAY = 86400

-- Fixed prices. Every item can be bought with EITHER currency, so nothing is locked behind Robux.
local function price(coins: number, gems: number)
	return { Coins = coins, Gems = gems }
end
ShopConfig.Prices = {
	skin_crimson = price(500, 150), skin_ocean = price(900, 300), skin_gold = price(2400, 800),
	blaster_candy = price(800, 250), blaster_gilded = price(2200, 700),
	pickaxe_copper = price(400, 100), pickaxe_lava = price(1500, 500),
	wall_wood_cherryblossom = price(700, 200),
	wall_brick_ancienttemple = price(400, 100), wall_brick_neoncity = price(1200, 400), wall_brick_royalmarble = price(1800, 600),
	wall_metal_cyberpunk = price(700, 200), wall_metal_moltenalloy = price(1800, 600),
	emote_spin = price(600, 200), emote_pixelparty = price(1600, 550),
	elim_pixelpop = price(300, 100), elim_hearts = price(500, 150), elim_coinburst = price(1500, 500),
	banner_checker = price(400, 100), banner_royal = price(1200, 400),
	icon_star = price(200, 50), icon_bolt = price(300, 100), icon_crown = price(1000, 350),
	victory_confetti = price(300, 100), victory_rainbow = price(1000, 350),
	-- Season items
	blaster_galaxy = price(3500, 1200), wall_wood_hauntedtimber = price(1500, 500),
	banner_aurora = price(2000, 700), icon_phoenix = price(1800, 600),
	pickaxe_prism = price(3000, 1000), wall_metal_diamondchrome = price(3000, 1000),
	elim_blackhole = price(2500, 850), victory_supernova = price(2500, 850),
}

-- Daily rotations (change at 00:00 UTC). Each day shows the next `count` items of the list, wrapping around.
ShopConfig.Featured = {
	count = 2,
	items = {
		"skin_gold", "wall_brick_neoncity", "blaster_gilded", "victory_rainbow", "pickaxe_lava", "banner_royal",
		"wall_metal_moltenalloy", "emote_pixelparty", "wall_brick_royalmarble", "elim_coinburst", "icon_crown",
	},
}
ShopConfig.Daily = {
	count = 6,
	items = {
		"skin_crimson", "blaster_candy", "wall_brick_ancienttemple", "elim_pixelpop", "icon_bolt", "banner_checker",
		"skin_ocean", "pickaxe_copper", "wall_wood_cherryblossom", "emote_spin", "icon_star", "victory_confetti",
		"wall_metal_cyberpunk", "elim_hearts",
	},
}

-- Weekly bundles (change on Monday 00:00 UTC). A bundle costs `percent` % of its items' shop prices, and only the items
-- you do not own yet are counted, so you never pay again for something you have.
ShopConfig.BundlePercent = 80
ShopConfig.Bundles = {
	count = 2,
	items = {
		{ id = "bundle_tide", name = "TIDECALLER SET", kind = "SKIN BUNDLE", rarity = "Rare", items = { "skin_ocean", "wall_wood_cherryblossom", "emote_spin" }, desc = "Ride in on a wave, build in bloom and twirl on the beach." },
		{ id = "bundle_fortress", name = "FORTRESS COLLECTION", kind = "WALL COLLECTION", rarity = "Legendary", items = { "wall_brick_ancienttemple", "wall_brick_royalmarble", "wall_metal_cyberpunk" }, desc = "Three wall skins from ancient stone to city tech." },
		{ id = "bundle_ace", name = "CRIMSON ACE SET", kind = "SKIN BUNDLE", rarity = "Uncommon", items = { "skin_crimson", "pickaxe_copper", "icon_bolt" }, desc = "Goggles down, scarf out, copper pick in hand." },
		{ id = "bundle_arsenal", name = "ARSENAL COLLECTION", kind = "BLASTER COLLECTION", rarity = "Legendary", items = { "blaster_candy", "blaster_gilded", "elim_coinburst" }, desc = "Two blaster skins and a golden finish." },
		{ id = "bundle_gold", name = "GOLDEN HERO SET", kind = "SKIN BUNDLE", rarity = "Legendary", items = { "skin_gold", "banner_royal", "icon_crown" }, desc = "Everything a champion needs, in gold." },
		{ id = "bundle_heat", name = "NEON HEAT SET", kind = "BUILDER COLLECTION", rarity = "Epic", items = { "wall_brick_neoncity", "wall_metal_moltenalloy", "pickaxe_lava" }, desc = "Neon signs, molten walls and a lava pick." },
	},
}

-- Seasons: `days` long, counted from StartDay (a Monday, in days since 1970-01-01 UTC). Season 1: 2027-01-04 to 2027-03-01.
-- StartDay is the Monday of the launch week. Do not move it once players have joined. Sets take turns, so season items can return.
ShopConfig.Season = {
	StartDay = 20822,
	days = 56,
	sets = {
		{ name = "PIXEL DAWN", items = { "blaster_galaxy", "wall_wood_hauntedtimber", "banner_aurora", "icon_phoenix" } },
		{ name = "NEON ECLIPSE", items = { "pickaxe_prism", "wall_metal_diamondchrome", "elim_blackhole", "victory_supernova" } },
	},
}

-- Gem packs (developer products) and the game pass. Created on Roblox 2026-12-21. Never create them twice:
-- an id of 0 shows COMING SOON and can never be prompted. Robux prices are never written here; the shop asks Roblox
-- for each player's real price. Never remove a pack that has been sold: its receipts still need this entry.
ShopConfig.Packs = {
	{ key = "GemsS", gems = 100, productId = 3749656998, name = "GEM POUCH", icon = "GemPackS" },
	{ key = "GemsM", gems = 550, productId = 3749657249, name = "GEM SACK", icon = "GemPackM" },
	{ key = "GemsL", gems = 1200, productId = 3749657252, name = "GEM CRATE", icon = "GemPackL" },
	{ key = "GemsXL", gems = 2500, productId = 3749657256, name = "GEM VAULT", icon = "GemPackXL" },
}
-- Game passes (bought once, kept forever). Cosmetics, coins and battle pass XP only: none of them helps in a match.
-- items and gemsNow are given once; the other perks are read by the server from pass ownership (ShopService:HasPass).
ShopConfig.Passes = {
	{
		key = "Vip", passId = 2130786479, name = "ROYALE VIP", icon = "Vip", color = "gold",
		items = { "skin_vip", "banner_vip", "icon_vip" },
		perks = { "BIG SHOT SKIN, VIP BANNER AND ICON", "+25% PIXEL COINS FROM EVERY MATCH", "DAILY GIFT DOUBLED TO 100 COINS", "GOLD NAME WITH A VIP TAG" },
	},
	{
		key = "GemPass", passId = 2130690290, name = "GEM PASS", icon = "GemPackL", color = "purple", gemsNow = 300,
		perks = { "300 ROYALE GEMS RIGHT NOW", "WEEKLY GIFT TRIPLED TO 150 GEMS", "EVERY WEEK, FOREVER" },
	},
	{
		key = "DoubleCoins", passId = 2132340225, name = "DOUBLE COINS", icon = "CoinPile", color = "orange",
		perks = { "2X PIXEL COINS FROM EVERY MATCH", "ADDS UP WITH ROYALE VIP", "WORKS FOREVER" },
	},
	{
		key = "BattleBoost", passId = 2130768664, name = "BATTLE BOOST", icon = "Boost", color = "blue",
		perks = { "+50% BATTLE PASS XP FROM EVERYTHING", "IN THIS SEASON AND EVERY NEXT ONE", "WORKS ON THE FREE TRACK TOO" },
	},
	{
		key = "Builder", passId = 2129560549, name = "MASTER BUILDER", icon = "Hologram", color = "cyan",
		items = { "wall_wood_hologram", "wall_brick_hologram", "wall_metal_hologram" },
		perks = { "ANIMATED HOLOGRAM WALLS", "FOR WOOD, BRICK AND METAL", "LOOKS ONLY: SAME HEALTH, SAME SIZE" },
	},
}
ShopConfig.Vip = ShopConfig.Passes[1]

-- Robux products other than gem packs. `grant` is exactly what the receipt gives:
--   gems = n | items = { ids } | premium = season (battle pass) | tiers = { season = s, n = n }
-- dupGems: gems given instead when a receipt arrives and the player already has everything in it (two purchases at
-- once), so a paid purchase always gives something. The shop never offers a product the player already has.
-- Limited bundles are on sale from day `from` to day `to` of a season (UTC, the same for everyone); the countdown is
-- real and never restarts. Receipts are honoured after the end. Never remove a product that has been sold.
ShopConfig.Products = {
	{
		key = "BundleDragon", kind = "limited", productId = 3749657321, name = "DRAGON LORD", tag = "LIMITED BUNDLE", rarity = "Mythic", theme = "fire",
		desc = "WINGS, FIRE AND A WALL THAT WATCHES THEM.", season = 1, from = 0, to = 56, dupGems = 1500,
		grant = { gems = 700, items = { "skin_dragon", "blaster_dragon", "pickaxe_dragon", "wall_brick_dragonscale", "elim_inferno", "banner_dragon", "icon_dragon" } },
	},
	{
		key = "BundleRonin", kind = "limited", productId = 3749657325, name = "CYBER RONIN", tag = "LIMITED BUNDLE", rarity = "Mythic", theme = "neon",
		desc = "A PLASMA BLADE, A NEON SUN, NO MERCY.", season = 1, from = 0, to = 42, dupGems = 1200,
		grant = { gems = 500, items = { "skin_ronin", "blaster_ronin", "pickaxe_ronin", "wall_metal_synthwave", "emote_bladedance", "banner_synthwave", "icon_oni" } },
	},
	{
		key = "BundleKitsune", kind = "limited", productId = 3749657330, name = "KITSUNE SPIRIT", tag = "LIMITED BUNDLE", rarity = "Mythic", theme = "spirit",
		desc = "FIVE TAILS AND A RING OF FOXFIRE.", season = 1, from = 0, to = 28, dupGems = 1200,
		grant = { gems = 500, items = { "skin_kitsune", "blaster_kitsune", "pickaxe_kitsune", "wall_wood_shrine", "elim_spirit", "banner_moon", "icon_fox" } },
	},
	{
		key = "StarterPack", kind = "starter", productId = 3749657338, name = "STARTER PACK", tag = "ONE PER PLAYER", rarity = "Epic", theme = "arcade",
		desc = "A FACE THAT CHANGES WHILE YOU PLAY.", dupGems = 300,
		grant = { gems = 250, items = { "skin_glitch", "blaster_zapper", "icon_tv" } },
	},
	{ key = "PassS1", kind = "pass", productId = 3749657342, name = "PREMIUM BATTLE PASS", dupGems = 800, grant = { premium = 1 } },
	{ key = "PassPlusS1", kind = "pass", productId = 3749657344, name = "PREMIUM PASS + 20 TIERS", dupGems = 800, grant = { premium = 1, tiers = { season = 1, n = 20 } } },
	{ key = "TiersS1", kind = "tiers", productId = 3749657345, name = "10 TIERS", dupGems = 500, grant = { tiers = { season = 1, n = 10 } } },
}

-- COLLECTIONS tab: every rotating shop item by type.
ShopConfig.Groups = {
	{ id = "Skins", label = "PLAYER SKINS", categories = { "PlayerSkin" } },
	{ id = "Blasters", label = "BLASTER SKINS", categories = { "BlasterSkin" } },
	{ id = "Pickaxes", label = "PICKAXE SKINS", categories = { "PickaxeSkin" } },
	{ id = "Walls", label = "WALL SKINS", categories = { "WoodWall", "BrickWall", "MetalWall" } },
	{ id = "Moves", label = "EMOTES AND EFFECTS", categories = { "Emote", "ElimEffect", "VictoryEffect" } },
	{ id = "Profile", label = "BANNERS AND ICONS", categories = { "Banner", "ProfileIcon" } },
}

-- Reason codes returned by the shop remotes -> text for the player.
ShopConfig.ReasonText = {
	LOADING = "YOUR DATA IS STILL LOADING",
	DATA_OFF = "YOUR DATA DID NOT LOAD, SO THE SHOP IS CLOSED THIS VISIT",
	RATE = "TOO FAST - TRY AGAIN",
	BAD_REQUEST = "SOMETHING WENT WRONG - TRY AGAIN",
	UNKNOWN_ITEM = "THAT ITEM DOES NOT EXIST",
	NOT_IN_SHOP = "THAT ITEM HAS LEFT THE SHOP",
	OWNED = "YOU ALREADY OWN THIS",
	PRICE_CHANGED = "THE PRICE CHANGED - CHECK IT AND TRY AGAIN",
	NOT_ENOUGH_COINS = "NOT ENOUGH PIXEL COINS",
	NOT_ENOUGH_GEMS = "NOT ENOUGH ROYALE GEMS",
	ALREADY_CLAIMED = "ALREADY CLAIMED",
	NOT_ON_SALE = "NOT ON SALE YET",
	ENDED = "THIS OFFER HAS ENDED",
	LOCKED = "YOU HAVE NOT REACHED THIS TIER YET",
	NEEDS_PREMIUM = "THIS REWARD NEEDS THE PREMIUM PASS",
	NO_PASS = "THE NEXT BATTLE PASS IS NOT OUT YET",
	MAX_TIER = "YOU ARE AT TIER 100 ALREADY",
	TOO_MANY_TIERS = "YOU HAVE FEWER TIERS LEFT THAN THIS GIVES",
	NO_CHEST = "YOU HAVE NO CHEST OF THIS KIND",
	NOTHING = "NOTHING TO CLAIM",
	PROMPT_FAILED = "ROBLOX COULD NOT OPEN THE PURCHASE - TRY AGAIN",
}

---------------------------------------------------------------------------
-- Time and rotation (pure: pass unix seconds)
---------------------------------------------------------------------------

local function dayOf(now: number): number
	return math.floor(now / DAY)
end

-- Weeks start on Monday (day 0, 1970-01-01, was a Thursday).
local function weekOf(day: number): number
	return math.floor((day + 3) / 7)
end

ShopConfig.DayOf = dayOf
function ShopConfig.WeekOf(now: number): number
	return weekOf(dayOf(now))
end

local function window(list: { any }, count: number, step: number): { any }
	local out = {}
	local n = #list
	for i = 0, count - 1 do
		out[i + 1] = list[(step * count + i) % n + 1]
	end
	return out
end

local function seasonOf(day: number): number
	return math.max(1, math.floor((day - ShopConfig.Season.StartDay) / ShopConfig.Season.days) + 1)
end

local function seasonSet(index: number)
	local sets = ShopConfig.Season.sets
	return sets[(index - 1) % #sets + 1]
end

-- Everything on sale at `now`.
function ShopConfig.Rotation(now: number)
	local day = dayOf(now)
	local week = weekOf(day)
	local season = seasonOf(day)
	local set = seasonSet(season)
	local bundles = {}
	for i, b in ipairs(window(ShopConfig.Bundles.items, ShopConfig.Bundles.count, week)) do
		bundles[i] = b.id
	end
	return {
		key = day .. "|" .. week .. "|" .. season,
		day = day, week = week, season = season, seasonName = set.name,
		featured = window(ShopConfig.Featured.items, ShopConfig.Featured.count, day),
		daily = window(ShopConfig.Daily.items, ShopConfig.Daily.count, day),
		bundles = bundles,
		seasonal = table.clone(set.items),
		endsAt = {
			daily = (day + 1) * DAY,
			weekly = ((week + 1) * 7 - 3) * DAY,
			season = (ShopConfig.Season.StartDay + season * ShopConfig.Season.days) * DAY,
		},
	}
end

-- "featured" | "daily" | "season" when the item is on sale on its own, else nil.
function ShopConfig.SectionOf(itemId: any, rotation: any): string?
	if table.find(rotation.featured, itemId) then
		return "featured"
	elseif table.find(rotation.daily, itemId) then
		return "daily"
	elseif table.find(rotation.seasonal, itemId) then
		return "season"
	end
	return nil
end

-- Unix time the item is next on sale: `now` when it is on sale already, nil when the shop never sells it.
function ShopConfig.NextSale(itemId: any, now: number): number?
	local rotation = ShopConfig.Rotation(now)
	if ShopConfig.SectionOf(itemId, rotation) then
		return now
	end
	local day = rotation.day
	for _, shelf in ipairs({ ShopConfig.Featured, ShopConfig.Daily }) do
		if table.find(shelf.items, itemId) then
			for d = day + 1, day + #shelf.items do
				if table.find(window(shelf.items, shelf.count, d), itemId) then
					return d * DAY
				end
			end
		end
	end
	for ahead = 1, #ShopConfig.Season.sets do
		if table.find(seasonSet(rotation.season + ahead).items, itemId) then
			return (ShopConfig.Season.StartDay + (rotation.season + ahead - 1) * ShopConfig.Season.days) * DAY
		end
	end
	return nil
end

---------------------------------------------------------------------------
-- Lookups and prices
---------------------------------------------------------------------------

-- { Coins, Gems } or nil.
function ShopConfig.PriceOf(itemId: any)
	return type(itemId) == "string" and ShopConfig.Prices[itemId] or nil
end

function ShopConfig.GetBundle(bundleId: any)
	for _, b in ipairs(ShopConfig.Bundles.items) do
		if b.id == bundleId then
			return b
		end
	end
	return nil
end

function ShopConfig.GetPack(key: any)
	for _, p in ipairs(ShopConfig.Packs) do
		if p.key == key then
			return p
		end
	end
	return nil
end

-- Gem pack or other product by key, in one shape: { key, kind ("gems" | "limited" | "starter" | "pass" | "tiers"), name,
-- productId, dupGems, grant, ... }. Unknown keys return nil.
local products = {}
for _, p in ipairs(ShopConfig.Products) do
	products[p.key] = p
end
for _, p in ipairs(ShopConfig.Packs) do
	products[p.key] = { key = p.key, kind = "gems", name = p.name, pack = p, grant = { gems = p.gems } }
end
function ShopConfig.GetProduct(key: any)
	return type(key) == "string" and products[key] or nil
end

-- Developer product id of a key (0 = not created yet).
function ShopConfig.ProductId(key: any): number
	local p = ShopConfig.GetProduct(key)
	if not p then
		return 0
	end
	return if p.pack then p.pack.productId else p.productId
end

-- Product sold under a developer product id. 0 and unknown ids return nil.
function ShopConfig.ProductForId(productId: any)
	if type(productId) ~= "number" or productId <= 0 then
		return nil
	end
	for key, p in pairs(products) do
		if ShopConfig.ProductId(key) == productId then
			return p
		end
	end
	return nil
end

-- Sale window of a limited bundle: startsAt, endsAt (unix seconds). nil for products that are always on sale.
function ShopConfig.Window(product: any): (number?, number?)
	if type(product) ~= "table" or product.kind ~= "limited" then
		return nil, nil
	end
	local S = ShopConfig.Season
	local first = S.StartDay + (product.season - 1) * S.days
	return (first + product.from) * DAY, (first + product.to) * DAY
end

-- Whether the calendar allows selling a product now (pass products: only while their season runs).
function ShopConfig.InWindow(product: any, now: number): boolean
	if type(product) ~= "table" then
		return false
	end
	if product.kind == "limited" then
		local from, to = ShopConfig.Window(product)
		return now < to and (now >= from or product.from == 0) -- a season 1 opening bundle is up before StartDay too
	elseif product.kind == "pass" or product.kind == "tiers" then
		local season = if product.grant.premium then product.grant.premium else product.grant.tiers.season
		return seasonOf(dayOf(now)) == season
	end
	return true
end

function ShopConfig.GetPass(key: any)
	for _, p in ipairs(ShopConfig.Passes) do
		if p.key == key then
			return p
		end
	end
	return nil
end

function ShopConfig.PassForId(passId: any)
	if type(passId) ~= "number" or passId <= 0 then
		return nil
	end
	for _, p in ipairs(ShopConfig.Passes) do
		if p.passId == passId then
			return p
		end
	end
	return nil
end

-- Pack sold under a developer product id. 0 and unknown ids return nil.
function ShopConfig.PackForProduct(productId: any)
	if type(productId) ~= "number" or productId <= 0 then
		return nil
	end
	for _, p in ipairs(ShopConfig.Packs) do
		if p.productId == productId then
			return p
		end
	end
	return nil
end

-- What a bundle costs this player. owned = { [itemId] = true } (items really owned).
-- Returns { missing = { ids }, full = { Coins, Gems } (missing items one by one), price = { Coins, Gems } }; nil if unknown.
-- price is nil when nothing is missing.
function ShopConfig.BundleQuote(bundleId: any, owned: any)
	local bundle = ShopConfig.GetBundle(bundleId)
	if not bundle then
		return nil
	end
	local missing = {}
	local full = { Coins = 0, Gems = 0 }
	for _, id in ipairs(bundle.items) do
		if not (type(owned) == "table" and owned[id] == true) then
			table.insert(missing, id)
			full.Coins += ShopConfig.Prices[id].Coins
			full.Gems += ShopConfig.Prices[id].Gems
		end
	end
	if #missing == 0 then
		return { missing = missing, full = full, price = nil }
	end
	local unit = EconomyConfig.Unit
	local function cut(sum: number): number
		return math.max(unit, math.floor(sum * ShopConfig.BundlePercent / 100 / unit) * unit)
	end
	return { missing = missing, full = full, price = { Coins = cut(full.Coins), Gems = cut(full.Gems) } }
end

-- Checks the whole configuration. Returns a list of problems (empty when valid).
function ShopConfig.Validate(): { string }
	local problems = {}
	local function bad(text: string)
		table.insert(problems, text)
	end
	local shelf = {} -- itemId -> number of places it rotates through
	for name, list in pairs({ Featured = ShopConfig.Featured, Daily = ShopConfig.Daily }) do
		if list.count * 2 > #list.items then
			bad(name .. ": an item could be offered two days in a row")
		end
		for _, id in ipairs(list.items) do
			shelf[id] = (shelf[id] or 0) + 1
		end
	end
	if ShopConfig.Bundles.count * 2 > #ShopConfig.Bundles.items then
		bad("Bundles: a bundle could be offered two weeks in a row")
	end
	if #ShopConfig.Season.sets < 2 then
		bad("Season: needs two sets, or the same items would be offered again when the timer ends")
	end
	if (ShopConfig.Season.StartDay + 3) % 7 ~= 0 then
		bad("Season: StartDay is not a Monday")
	end
	local seasonal = {}
	for _, set in ipairs(ShopConfig.Season.sets) do
		for _, id in ipairs(set.items) do
			seasonal[id] = (seasonal[id] or 0) + 1
		end
	end
	for _, it in ipairs(CosmeticConfig.Items) do
		local p = ShopConfig.Prices[it.id]
		if it.source == "Shop" and (shelf[it.id] ~= 1 or seasonal[it.id]) then
			bad(it.id .. ": a Shop item must be in exactly one daily list")
		elseif it.source == "Event" and (seasonal[it.id] ~= 1 or shelf[it.id]) then
			bad(it.id .. ": an Event item must be in exactly one season set")
		elseif it.source ~= "Shop" and it.source ~= "Event" and (shelf[it.id] or seasonal[it.id] or p) then
			bad(it.id .. ": source " .. it.source .. " must not be sold")
		end
		if (it.source == "Shop" or it.source == "Event") and not p then
			bad(it.id .. ": no price")
		end
	end
	for id, p in pairs(ShopConfig.Prices) do
		if not CosmeticConfig.Get(id) then
			bad(id .. ": price for an unknown item")
		end
		for _, cur in ipairs({ "Coins", "Gems" }) do
			local v = p[cur]
			if type(v) ~= "number" or v <= 0 or v % EconomyConfig.Unit ~= 0 then
				bad(id .. ": bad " .. cur .. " price")
			end
		end
	end
	local seen = {}
	for _, b in ipairs(ShopConfig.Bundles.items) do
		if seen[b.id] then
			bad("duplicate bundle " .. b.id)
		end
		seen[b.id] = true
		for _, id in ipairs(b.items) do
			local it = CosmeticConfig.Get(id)
			if not it or it.source ~= "Shop" then
				bad(b.id .. ": " .. tostring(id) .. " is not a Shop item")
			end
		end
	end
	local productIds = {}
	for _, p in ipairs(ShopConfig.Packs) do
		if seen[p.key] then
			bad("duplicate pack " .. p.key)
		end
		seen[p.key] = true
		if p.gems <= 0 or p.gems % EconomyConfig.Unit ~= 0 then
			bad(p.key .. ": bad gem amount")
		end
		if p.productId ~= 0 then
			if productIds[p.productId] then
				bad(p.key .. ": product id used twice")
			end
			productIds[p.productId] = true
		end
	end
	local sold = {}
	local function sells(where: string, list: any, source: string)
		for _, id in ipairs(list or {}) do
			local it = CosmeticConfig.Get(id)
			if not it or it.source ~= source then
				bad(where .. ": " .. tostring(id) .. " is not a " .. source .. " item")
			end
			if sold[id] then
				bad(id .. ": sold twice")
			end
			sold[id] = true
		end
	end
	for _, p in ipairs(ShopConfig.Products) do
		if seen[p.key] then
			bad("duplicate product " .. p.key)
		end
		seen[p.key] = true
		if p.productId ~= 0 then
			if productIds[p.productId] then
				bad(p.key .. ": product id used twice")
			end
			productIds[p.productId] = true
		end
		local g = p.grant
		if g.gems and g.gems % EconomyConfig.Unit ~= 0 or type(p.dupGems) ~= "number" or p.dupGems % EconomyConfig.Unit ~= 0 then
			bad(p.key .. ": bad gem amount")
		end
		if p.kind == "limited" then
			sells(p.key, g.items, "Limited")
			if p.from < 0 or p.to <= p.from or p.to > ShopConfig.Season.days then
				bad(p.key .. ": bad sale window")
			end
		elseif p.kind == "starter" then
			sells(p.key, g.items, "Pack")
		elseif g.items then
			bad(p.key .. ": only bundles hold items")
		end
	end
	local passIds = {}
	for _, p in ipairs(ShopConfig.Passes) do
		if seen[p.key] then
			bad("duplicate pass " .. p.key)
		end
		seen[p.key] = true
		if p.passId ~= 0 then
			if passIds[p.passId] then
				bad(p.key .. ": pass id used twice")
			end
			passIds[p.passId] = true
		end
		sells(p.key, p.items, if p.key == "Builder" then "Builder" else "Vip")
	end
	for _, it in ipairs(CosmeticConfig.Items) do
		if (it.source == "Limited" or it.source == "Pack" or it.source == "Vip" or it.source == "Builder") and not sold[it.id] then
			bad(it.id .. ": no product or pass gives this item")
		end
	end
	return problems
end

return ShopConfig
