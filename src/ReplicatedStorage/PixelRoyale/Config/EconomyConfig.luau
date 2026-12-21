-- EconomyConfig (ARCHITECTURE section 48): currencies, earnings and free gifts. Pure data + pure functions.
-- PIXEL COINS are earned by playing. They are never sold on their own: passes add to what you earn and the premium battle
-- pass holds some. Coins must never buy a random reward (ProgressConfig chests are only earned), so no Robux reaches one.
-- ROYALE GEMS are sold for Robux and given in small amounts.
-- Both currencies only buy cosmetics, so neither one affects a match.
local EconomyConfig = {}

EconomyConfig.Currencies = {
	Coins = { id = "Coins", label = "PIXEL COINS", short = "COINS", icon = "Coin" },
	Gems = { id = "Gems", label = "ROYALE GEMS", short = "GEMS", icon = "Gem" },
}

EconomyConfig.MaxBalance = 1000000000 -- earned balances stop here; paid gems are never cut
EconomyConfig.HistoryMax = 50 -- wallet history entries kept in the profile
EconomyConfig.ReceiptsMax = 200 -- newest handled PurchaseIds kept in the profile
EconomyConfig.PurchasesMax = 100 -- Robux purchase log entries kept in the profile
EconomyConfig.Unit = 50 -- every gem price, pack and gem gift is a multiple of this, so no gems get stranded

EconomyConfig.Match = {
	SecondsPerCoin = 15, SurvivalCap = 40, -- 1 coin per 15 s survived
	PracticeCap = 5, -- a match with a single team only pays survival, up to this
	MinSecondsForBonus = 60, -- elimination and placement coins need at least this long in the match
	PerElimination = 12, MaxEliminations = 10,
	SmallMatchTeams = 4, SmallWin = 30, -- matches with 2-3 teams
	Win = 100, TopQuarter = 40, TopHalf = 20, -- matches with 4 or more teams
}
EconomyConfig.VipCoinPercent = 25 -- ROYALE VIP bonus on match coins
EconomyConfig.DoublePercent = 100 -- DOUBLE COINS pass bonus on match coins (both bonuses count from the base amount)

-- Free gifts (claimed in the shop's FREE tab). Daily resets at 00:00 UTC, weekly on Monday 00:00 UTC, welcome is once ever.
-- vipAmount is paid instead of amount to owners of the game pass `pass` (a ShopConfig.Passes key).
EconomyConfig.Claims = {
	Daily = { id = "Daily", label = "DAILY GIFT", currency = "Coins", amount = 50, vipAmount = 100, pass = "Vip", icon = "GiftDaily" },
	Weekly = { id = "Weekly", label = "WEEKLY GIFT", currency = "Gems", amount = 50, vipAmount = 150, pass = "GemPass", icon = "GiftWeekly" },
	Welcome = { id = "Welcome", label = "WELCOME GIFT", currency = "Coins", amount = 300, vipAmount = 300, icon = "GiftWelcome" },
}
EconomyConfig.ClaimOrder = { "Daily", "Weekly", "Welcome" }

-- Owner tool (Settings, OwnerAccess only).
EconomyConfig.OwnerGrant = { Coins = 10000, Gems = 1000 }

local function whole(v: any): number
	if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then
		return 0
	end
	return math.max(0, math.floor(v))
end

-- Coins for one finished match. result = { placement, total (teams), eliminations, survived (s), victory }.
-- perks: true = VIP (old form) or { vip = bool, double = bool }.
-- Returns total, lines = { { label, coins } } (only lines above 0).
function EconomyConfig.MatchCoins(result: any, perks: any): (number, { { label: string, coins: number } })
	local vip = perks == true or (type(perks) == "table" and perks.vip == true)
	local double = type(perks) == "table" and perks.double == true
	local M = EconomyConfig.Match
	local lines = {}
	local sum = 0
	local function add(label: string, coins: number)
		if coins > 0 then
			table.insert(lines, { label = label, coins = coins })
			sum += coins
		end
	end
	if type(result) ~= "table" then
		return 0, lines
	end
	local survived = whole(result.survived)
	local total = whole(result.total)
	local placement = whole(result.placement)
	local survival = math.min(math.floor(survived / M.SecondsPerCoin), M.SurvivalCap)
	if total <= 1 then
		add("PRACTICE", math.min(survival, M.PracticeCap))
	else
		add("SURVIVAL", survival)
		if survived >= M.MinSecondsForBonus then
			add("ELIMINATIONS", math.min(whole(result.eliminations), M.MaxEliminations) * M.PerElimination)
			if total < M.SmallMatchTeams then
				if result.victory == true then
					add("VICTORY", M.SmallWin)
				end
			elseif result.victory == true then
				add("VICTORY", M.Win)
			elseif placement >= 1 and placement <= math.ceil(total / 4) then
				add("TOP 25%", M.TopQuarter)
			elseif placement >= 1 and placement <= math.ceil(total / 2) then
				add("TOP 50%", M.TopHalf)
			end
		end
	end
	local base = sum
	if vip then
		add("VIP BONUS", math.floor(base * EconomyConfig.VipCoinPercent / 100))
	end
	if double then
		add("DOUBLE COINS", math.floor(base * EconomyConfig.DoublePercent / 100))
	end
	return sum, lines
end

return EconomyConfig
