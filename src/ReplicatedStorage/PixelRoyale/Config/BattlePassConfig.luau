-- BattlePassConfig (ARCHITECTURE section 62): the seasonal battle pass. Pure data + pure functions.
-- A pass runs with its season (ShopConfig.Season: StartDay and days), so its countdown is real. To make the next pass,
-- add Seasons[2] and its products in ShopConfig.Products. A season without a pass shows NEXT PASS COMING SOON and sells
-- nothing. Never change or remove a pass that has run: profiles still settle against it.
-- Every reward is fixed and shown before buying. No chests and no random items on either track.
local CosmeticConfig = require(script.Parent.CosmeticConfig)
local ShopConfig = require(script.Parent.ShopConfig)

local BattlePassConfig = {}

local DAY = 86400
local TIERS = 100

BattlePassConfig.Tiers = TIERS
BattlePassConfig.Tracks = { "Free", "Premium" }

-- Battle pass XP. Tier 1 is unlocked at once; tiers 2-10 are quick, the rest cost the same.
BattlePassConfig.XP = { Early = 500, EarlyTiers = 10, Normal = 1000 }
-- After tier 100 every further 1,000 XP pays coins, so playing on is never wasted.
BattlePassConfig.Bonus = { xp = 1000, coins = 50 }
-- Battle pass XP is doubled for everyone in the last week of a season: late starters can still finish.
BattlePassConfig.FinalWeek = { days = 7, multiplier = 2 }
-- BATTLE BOOST game pass: extra battle pass XP in percent. It never touches account XP (see ProgressConfig: chests).
BattlePassConfig.BoostPercent = 50
-- One tier for gems (both tracks move together).
BattlePassConfig.TierGems = 50

local function item(id: string) return { kind = "item", id = id } end
local function coins(n: number) return { kind = "coins", n = n } end
local function gems(n: number) return { kind = "gems", n = n } end

local function build(items: { [number]: string }, gemTiers: { number }, coinsFor: (number) -> number?)
	local track = {}
	for t, id in pairs(items) do
		track[t] = item(id)
	end
	for _, t in ipairs(gemTiers) do
		assert(track[t] == nil, "BattlePassConfig: tier " .. t .. " has two rewards")
		track[t] = gems(50)
	end
	for t = 1, TIERS do
		if track[t] == nil then
			local n = coinsFor(t)
			if n then
				track[t] = coins(n)
			end
		end
	end
	return track
end

BattlePassConfig.Seasons = {
	[1] = {
		index = 1,
		name = "PIXEL DAWN",
		gems = 800, -- price of the premium track in ROYALE GEMS; the track itself holds 1,000
		product = "PassS1", plusProduct = "PassPlusS1", tiersProduct = "TiersS1", -- keys in ShopConfig.Products
		showcase = { "skin_eclipse", "skin_phoenix", "skin_mech", "skin_void", "skin_astro", "skin_shadow" }, -- best first
		highlights = { 1, 25, 50, 75, 90, 100 }, -- big cards and jump buttons
		Free = build({
			[1] = "icon_sun", [10] = "emote_groove", [25] = "pickaxe_frost", [40] = "banner_dawn",
			[55] = "wall_brick_frozenstone", [70] = "skin_slime", [100] = "victory_crownfall",
		}, { 20, 45, 65, 90 }, function(t)
			return if t % 3 == 1 then 50 else nil
		end),
		Premium = build({
			[1] = "skin_shadow", [5] = "icon_diamond", [10] = "blaster_toxic", [15] = "banner_circuit", [20] = "elim_lightning",
			[25] = "skin_astro", [30] = "wall_metal_galaxysteel", [40] = "pickaxe_royal", [45] = "victory_fireworks",
			[50] = "skin_void", [55] = "emote_sunrise", [60] = "wall_wood_goldenbamboo", [65] = "elim_sunburst",
			[75] = "skin_mech", [80] = "blaster_solar", [85] = "pickaxe_solar", [90] = "skin_phoenix",
			[95] = "victory_dawn", [100] = "skin_eclipse",
		}, { 3, 7, 12, 17, 22, 27, 33, 37, 43, 47, 52, 57, 62, 67, 70, 73, 78, 83, 88, 93 }, function(t)
			return if t <= 40 then 50 elseif t <= 80 then 75 else 100
		end),
	},
}

---------------------------------------------------------------------------
-- XP <-> tier (total XP of the season; tier 1 at 0 XP)
---------------------------------------------------------------------------

-- XP to go from tier - 1 to tier.
function BattlePassConfig.TierCost(tier: number): number
	if tier <= 1 then
		return 0
	end
	return if tier <= BattlePassConfig.XP.EarlyTiers then BattlePassConfig.XP.Early else BattlePassConfig.XP.Normal
end

local threshold = { 0 }
for t = 2, TIERS do
	threshold[t] = threshold[t - 1] + BattlePassConfig.TierCost(t)
end

-- Total XP at which a tier is reached.
function BattlePassConfig.XPForTier(tier: number): number
	return threshold[math.clamp(math.floor(tier), 1, TIERS)]
end

-- tier (1..100), XP inside it, XP needed for the next one (nil at tier 100: then the second value counts towards the bonus).
function BattlePassConfig.TierFor(xp: any): (number, number, number?)
	local total = if type(xp) == "number" and xp == xp and xp > 0 then math.floor(xp) else 0
	local tier = 1
	while tier < TIERS and total >= threshold[tier + 1] do
		tier += 1
	end
	if tier >= TIERS then
		return TIERS, (total - threshold[TIERS]) % BattlePassConfig.Bonus.xp, nil
	end
	return tier, total - threshold[tier], threshold[tier + 1] - threshold[tier]
end

-- Bonus steps earned past tier 100.
function BattlePassConfig.BonusSteps(xp: number): number
	return math.max(0, math.floor((xp - threshold[TIERS]) / BattlePassConfig.Bonus.xp))
end

---------------------------------------------------------------------------
-- Season clock
---------------------------------------------------------------------------

-- { index, startsAt, endsAt } of the season running at `now` (season 1 until it has started).
function BattlePassConfig.SeasonAt(now: number)
	local S = ShopConfig.Season
	local index = math.max(1, math.floor((math.floor(now / DAY) - S.StartDay) / S.days) + 1)
	return { index = index, startsAt = (S.StartDay + (index - 1) * S.days) * DAY, endsAt = (S.StartDay + index * S.days) * DAY }
end

-- Pass definition running at `now` and its season clock. The definition is nil when the season has no pass.
function BattlePassConfig.Active(now: number)
	local season = BattlePassConfig.SeasonAt(now)
	return BattlePassConfig.Seasons[season.index], season
end

function BattlePassConfig.GetPass(index: any)
	return type(index) == "number" and BattlePassConfig.Seasons[index] or nil
end

function BattlePassConfig.IsFinalWeek(now: number): boolean
	local season = BattlePassConfig.SeasonAt(now)
	return now >= season.startsAt and now >= season.endsAt - BattlePassConfig.FinalWeek.days * DAY
end

-- Battle pass XP for an amount of base XP: the pass boost first, then the final week.
function BattlePassConfig.ScaleXP(base: number, boosted: boolean?, now: number): number
	local xp = base
	if boosted == true then
		xp = math.floor(xp * (100 + BattlePassConfig.BoostPercent) / 100)
	end
	if BattlePassConfig.IsFinalWeek(now) then
		xp *= BattlePassConfig.FinalWeek.multiplier
	end
	return xp
end

-- Reward of one cell or nil. track = "Free" | "Premium".
function BattlePassConfig.RewardAt(pass: any, track: any, tier: any)
	if type(pass) ~= "table" or (track ~= "Free" and track ~= "Premium") or type(tier) ~= "number" then
		return nil
	end
	return pass[track][tier]
end

-- What a track holds in total: { items, coins, gems }. Labels are computed from this, never typed.
function BattlePassConfig.Totals(pass: any, track: string)
	local out = { items = 0, coins = 0, gems = 0 }
	for _, r in pairs(pass[track]) do
		if r.kind == "item" then
			out.items += 1
		else
			out[r.kind] += r.n
		end
	end
	return out
end

-- Checks the whole configuration. Returns a list of problems (empty when valid).
function BattlePassConfig.Validate(): { string }
	local problems = {}
	local function bad(text: string) table.insert(problems, text) end
	local given = {}
	for index, pass in pairs(BattlePassConfig.Seasons) do
		if pass.index ~= index then bad("season " .. index .. ": wrong index") end
		for _, track in ipairs(BattlePassConfig.Tracks) do
			for t, r in pairs(pass[track]) do
				if type(t) ~= "number" or t < 1 or t > TIERS or t % 1 ~= 0 then bad("bad tier " .. tostring(t)) end
				if r.kind == "item" then
					local it = CosmeticConfig.Get(r.id)
					if not it or it.source ~= "BattlePass" then bad(tostring(r.id) .. ": not a BattlePass item") end
					if given[r.id] then bad(r.id .. ": given twice") end
					given[r.id] = true
				elseif r.kind == "gems" then
					if r.n % 50 ~= 0 then bad("gems must be a multiple of 50") end
				elseif r.kind ~= "coins" then
					bad("tier " .. t .. ": a pass may only hold items, coins and gems")
				end
			end
			if not pass[track][1] or not pass[track][TIERS] then bad(track .. ": first and last tier need a reward") end
		end
		for t = 1, TIERS do
			if not pass.Premium[t] then bad("premium tier " .. t .. " is empty") end
		end
		if pass.gems % 50 ~= 0 or pass.gems <= 0 then bad("bad gem price") end
		for _, id in ipairs(pass.showcase) do
			if not given[id] then bad("showcase " .. id .. " is not in the pass") end
		end
		for _, key in ipairs({ pass.product, pass.plusProduct, pass.tiersProduct }) do
			if not (ShopConfig.GetProduct and ShopConfig.GetProduct(key)) then bad("unknown product " .. tostring(key)) end
		end
	end
	for _, it in ipairs(CosmeticConfig.Items) do
		if it.source == "BattlePass" and not given[it.id] then bad(it.id .. ": not in any pass") end
	end
	return problems
end

return BattlePassConfig
