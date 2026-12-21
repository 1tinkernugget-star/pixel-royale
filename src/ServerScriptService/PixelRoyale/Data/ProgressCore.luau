-- ProgressCore (ARCHITECTURE section 62): account XP and levels, quests, achievements, statistics, battle pass progress,
-- chest rolls and the rewards they grant. Pure like WalletCore: no services except ReplicatedStorage (to find the configs),
-- no yields, no global state. Every time is passed in (`now`, unix seconds).
-- Every public call checks its arguments and the current state BEFORE it writes, so a refused call leaves data untouched.
-- Ensure is the only function that repairs stored values; the other functions read stored values defensively.
-- WalletCore is required here. WalletCore never requires this module: ApplyReceipt gets it as an argument.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local configFolder = ReplicatedStorage:WaitForChild("PixelRoyale"):WaitForChild("Config")
local ProgressConfig = require(configFolder:WaitForChild("ProgressConfig"))
local BattlePassConfig = require(configFolder:WaitForChild("BattlePassConfig"))
local ShopConfig = require(configFolder:WaitForChild("ShopConfig"))
local CosmeticConfig = require(configFolder:WaitForChild("CosmeticConfig"))
local WalletCore = require(script.Parent:WaitForChild("WalletCore"))

local DAY = 86400
local TIERS = BattlePassConfig.Tiers
local MAX_LEVEL = ProgressConfig.MaxLevel
local MAX_AMOUNT = WalletCore.MAX_AMOUNT
local TRACKS = { "Free", "Premium" }
-- Claimed maps are stored under these names (the Premium track's map is "Prem", see section 61).
local CLAIM_MAP = { Free = "Free", Premium = "Prem" }
local CHEST_IDS = ProgressConfig.ChestOrder
local STAT_IDS, RECORD_IDS = {}, {}
for _, s in ipairs(ProgressConfig.Stats) do
	table.insert(STAT_IDS, s.id)
end
for _, r in ipairs(ProgressConfig.Records) do
	table.insert(RECORD_IDS, r.id)
end
local STAT_SET = {}
for _, id in ipairs(STAT_IDS) do
	STAT_SET[id] = true
end

local ProgressCore = {}

---------------------------------------------------------------------------
-- Argument and stored-value helpers
---------------------------------------------------------------------------

local function finite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- Stored number, repaired: broken or negative -> 0, fractions floored.
local function stored(v: any): number
	if not finite(v) or v < 0 then
		return 0
	end
	return math.floor(v)
end

-- Amount argument: whole, finite, 1 .. MAX_AMOUNT.
local function whole(v: any): boolean
	return finite(v) and v >= 1 and v % 1 == 0 and v <= MAX_AMOUNT
end

-- Season argument: a whole number >= 1, else nil.
local function seasonIndex(season: any): number?
	if finite(season) and season >= 1 and season % 1 == 0 then
		return season
	end
	return nil
end

-- Time argument: nil -> os.time(), finite number -> itself, anything else -> nil (refuse).
local function resolveNow(now: any): number?
	if now == nil then
		return os.time()
	end
	if finite(now) then
		return now
	end
	return nil
end

local function freshSeason(): { [string]: any }
	return { XP = 0, Premium = false, Free = {}, Prem = {}, BonusPaid = 0, Settled = false, Stats = {} }
end

-- Claimed map repaired: only `true` entries survive.
local function repairClaims(m: any): { [string]: boolean }
	if type(m) ~= "table" then
		return {}
	end
	for k, v in pairs(m) do
		if v ~= true then
			m[k] = nil
		end
	end
	return m
end

-- Counter map repaired: every stored value a whole number >= 0, known ids present (0).
local function repairCounters(map: any, ids: { string }): { [string]: number }
	if type(map) ~= "table" then
		map = {}
	end
	for k, v in pairs(map) do
		map[k] = stored(v)
	end
	for _, id in ipairs(ids) do
		map[id] = stored(map[id])
	end
	return map
end

local function repairAch(map: any): { [string]: number }
	if type(map) ~= "table" then
		map = {}
	end
	for k, v in pairs(map) do
		map[k] = stored(v)
	end
	for _, a in ipairs(ProgressConfig.Achievements) do
		map[a.id] = math.min(stored(map[a.id]), #a.steps)
	end
	return map
end

-- Quest cards of one board. A card is rebuilt (base = current stat, not done) when it is missing or its base is broken.
local function fillCards(map: any, ids: { string }, stats: any)
	for _, id in ipairs(ids) do
		local card = map[id]
		if type(card) ~= "table" or not finite(card.base) or card.base < 0 then
			local info = ProgressConfig.GetQuest(id)
			map[id] = { base = stored(stats[info.quest.stat]), done = false }
		else
			card.base = stored(card.base)
			card.done = card.done == true
		end
	end
end

-- Quests follow the UTC day and week: a new day (or week) starts with new cards, the same day keeps its cards.
local function repairQuests(q: any, t: number, stats: any): { [string]: any }
	if type(q) ~= "table" then
		q = {}
	end
	local board = ProgressConfig.Board(t)
	q.Day = stored(q.Day)
	q.Week = stored(q.Week)
	q.DailyBonus = q.DailyBonus == true
	q.WeeklyBonus = q.WeeklyBonus == true
	if q.Day ~= board.day then
		q.Daily = {}
		q.DailyBonus = false
		q.Day = board.day
	elseif type(q.Daily) ~= "table" then
		q.Daily = {}
	end
	if q.Week ~= board.week then
		q.Weekly = {}
		q.WeeklyBonus = false
		q.Week = board.week
	elseif type(q.Weekly) ~= "table" then
		q.Weekly = {}
	end
	fillCards(q.Daily, board.daily, stats)
	fillCards(q.Weekly, board.weekly, stats)
	return q
end

local function repairSeason(e: any): { [string]: any }
	if type(e) ~= "table" then
		e = freshSeason()
	end
	e.XP = stored(e.XP)
	e.Premium = e.Premium == true
	e.BonusPaid = stored(e.BonusPaid)
	e.Settled = e.Settled == true
	e.Free = repairClaims(e.Free)
	e.Prem = repairClaims(e.Prem)
	if type(e.Stats) ~= "table" then
		e.Stats = {}
	end
	for k, v in pairs(e.Stats) do
		e.Stats[k] = stored(v)
	end
	return e
end

local function repairPass(pass: any): { [string]: any }
	if type(pass) ~= "table" then
		return {}
	end
	for key, e in pairs(pass) do
		pass[key] = repairSeason(e)
	end
	return pass
end

-- Repairs data.Progress in place (creates it when missing) and returns it. Never removes a field.
local function repairProgress(data: any, t: number): { [string]: any }
	if type(data.Progress) ~= "table" then
		data.Progress = {}
	end
	local p = data.Progress
	p.Level = math.clamp(stored(p.Level), 1, MAX_LEVEL)
	p.XP = stored(p.XP)
	if p.Level >= MAX_LEVEL then
		p.XP = 0
	elseif p.XP >= ProgressConfig.XPToNext(p.Level) then
		-- Only a broken value gets here: AddAccountXP always carries into the next level.
		p.XP = ProgressConfig.XPToNext(p.Level) - 1
	end
	p.Stats = repairCounters(p.Stats, STAT_IDS)
	p.Records = repairCounters(p.Records, RECORD_IDS)
	p.Quests = repairQuests(p.Quests, t, p.Stats)
	p.Ach = repairAch(p.Ach)
	p.Chests = repairCounters(p.Chests, CHEST_IDS)
	p.FirstMatchDay = stored(p.FirstMatchDay)
	p.Pass = repairPass(p.Pass)
	return p
end

-- Season entry for reading: the stored one, or a detached fresh one when missing.
local function seasonRead(data: any, season: number?): { [string]: any }
	local p = if type(data) == "table" then data.Progress else nil
	local pass = if type(p) == "table" then p.Pass else nil
	local e = if type(pass) == "table" and season ~= nil then pass[tostring(season)] else nil
	if type(e) == "table" then
		return e
	end
	return freshSeason()
end

-- Season entry for writing: created on demand (also for seasons without a pass, so season stats work).
-- Only called after the checks of the public call have passed.
local function seasonWrite(data: any, season: number): { [string]: any }
	if type(data.Progress) ~= "table" then
		data.Progress = {}
	end
	local p = data.Progress
	if type(p.Pass) ~= "table" then
		p.Pass = {}
	end
	local key = tostring(season)
	if type(p.Pass[key]) ~= "table" then
		p.Pass[key] = freshSeason()
	end
	return p.Pass[key]
end

local function isClaimed(e: any, track: string, tier: number): boolean
	local m = e[CLAIM_MAP[track]]
	return type(m) == "table" and m[tostring(tier)] == true
end

-- Sorted tier numbers of a claimed map (plain array, never sparse).
local function claimedList(m: any): { number }
	local out = {}
	if type(m) == "table" then
		for k, v in pairs(m) do
			local n = tonumber(k)
			if v == true and n ~= nil and n % 1 == 0 and n >= 1 and n <= TIERS then
				table.insert(out, n)
			end
		end
	end
	table.sort(out)
	return out
end

local function ownedMap(data: any): { [string]: boolean }
	if type(data.Cosmetics) ~= "table" then
		data.Cosmetics = {}
	end
	if type(data.Cosmetics.Owned) ~= "table" then
		data.Cosmetics.Owned = {}
	end
	return data.Cosmetics.Owned
end

local function chestsOf(data: any): { [string]: number }
	if type(data.Progress) ~= "table" then
		data.Progress = {}
	end
	data.Progress.Chests = repairCounters(data.Progress.Chests, CHEST_IDS)
	return data.Progress.Chests
end

-- Gives one reward (section 62 format). kind and id are the history labels. Returns granted, or nil when nothing changed.
local function applyReward(data: any, reward: any, kind: string, id: string?, t: number): { [string]: any }?
	if reward.kind == "item" then
		if type(reward.id) ~= "string" then
			return nil
		end
		local it = CosmeticConfig.Get(reward.id)
		if it == nil then
			return nil
		end
		local owned = ownedMap(data)
		if owned[reward.id] == true then
			local coins = ProgressConfig.DuplicateCoins[it.rarity] or 100
			local _, _, got = WalletCore.Grant(data, "Coins", coins, { kind = kind, id = reward.id, now = t })
			return { kind = "item", id = reward.id, duplicate = true, coins = got }
		end
		owned[reward.id] = true
		return { kind = "item", id = reward.id, duplicate = false }
	elseif reward.kind == "coins" or reward.kind == "gems" then
		local currency = if reward.kind == "coins" then "Coins" else "Gems"
		local ok, _, got = WalletCore.Grant(data, currency, reward.n, { kind = kind, id = id, now = t })
		if not ok then
			return nil
		end
		return { kind = reward.kind, n = got }
	elseif reward.kind == "chest" then
		if ProgressConfig.Chests[reward.id] == nil or not whole(reward.n) then
			return nil
		end
		local chests = chestsOf(data)
		chests[reward.id] += reward.n
		return { kind = "chest", id = reward.id, n = reward.n }
	end
	return nil
end

-- Gives a list of rewards in order. Returns the granted list.
local function payRewards(data: any, list: { any }, kind: string, id: string?, t: number): { any }
	local out = {}
	for _, r in ipairs(list) do
		local g = applyReward(data, r, kind, id, t)
		if g ~= nil then
			table.insert(out, g)
		end
	end
	return out
end

-- Adds account XP and pays every level reached, each one once. Stops at MaxLevel, where XP stays 0.
local function addXP(data: any, n: number, t: number, events: { any })
	local p = data.Progress
	if p.Level >= MAX_LEVEL then
		p.XP = 0
		return
	end
	p.XP += n
	while p.Level < MAX_LEVEL do
		local need = ProgressConfig.XPToNext(p.Level)
		if p.XP < need then
			break
		end
		p.XP -= need
		p.Level += 1
		table.insert(events, {
			kind = "level",
			level = p.Level,
			rewards = payRewards(data, ProgressConfig.LevelRewards(p.Level), "level", tostring(p.Level), t),
		})
	end
	if p.Level >= MAX_LEVEL then
		p.XP = 0
	end
end

-- Battle pass steps past tier 100 pay Bonus.coins each, once per step (BonusPaid). Returns the coins granted.
local function payPassBonus(data: any, season: number, e: any, t: number): number
	local steps = BattlePassConfig.BonusSteps(e.XP)
	local coinsTotal = 0
	while e.BonusPaid < steps do
		e.BonusPaid += 1
		local _, _, got = WalletCore.Grant(data, "Coins", BattlePassConfig.Bonus.coins, { kind = "passBonus", id = "S" .. season, now = t })
		coinsTotal += got
	end
	return coinsTotal
end

---------------------------------------------------------------------------
-- Quests, achievements and statistics
---------------------------------------------------------------------------

-- Finishes every card of today's and this week's boards whose stat reached its goal. Each card is paid once.
-- Returns how many finished.
local function checkQuests(data: any, stat: string, t: number, events: { any }): number
	local p = data.Progress
	local board = ProgressConfig.Board(t)
	local completed = 0
	local function scan(ids: { string }, map: any)
		for _, id in ipairs(ids) do
			local info = ProgressConfig.GetQuest(id)
			local card = map[id]
			if info ~= nil and info.quest.stat == stat and type(card) == "table" and card.done ~= true then
				if p.Stats[stat] - card.base >= info.quest.goal then
					card.done = true
					completed += 1
					WalletCore.Grant(data, "Coins", info.coins, { kind = "quest", id = id, now = t })
					table.insert(events, { kind = "quest", id = id, scope = info.scope, xp = info.xp, coins = info.coins })
					addXP(data, info.xp, t, events)
				end
			end
		end
	end
	scan(board.daily, p.Quests.Daily)
	scan(board.weekly, p.Quests.Weekly)
	return completed
end

-- All cards of a board done -> its bonus, once per day or week.
local function checkBonuses(data: any, t: number, events: { any })
	local p = data.Progress
	local board = ProgressConfig.Board(t)
	local function allDone(ids: { string }, map: any): boolean
		for _, id in ipairs(ids) do
			local card = map[id]
			if type(card) ~= "table" or card.done ~= true then
				return false
			end
		end
		return true
	end
	if p.Quests.DailyBonus ~= true and allDone(board.daily, p.Quests.Daily) then
		p.Quests.DailyBonus = true
		table.insert(events, {
			kind = "questBonus",
			scope = "daily",
			rewards = payRewards(data, ProgressConfig.DailyBonus, "questBonus", "daily" .. board.day, t),
		})
	end
	if p.Quests.WeeklyBonus ~= true and allDone(board.weekly, p.Quests.Weekly) then
		p.Quests.WeeklyBonus = true
		table.insert(events, {
			kind = "questBonus",
			scope = "weekly",
			rewards = payRewards(data, ProgressConfig.WeeklyBonus, "questBonus", "weekly" .. board.week, t),
		})
	end
end

-- Pays every step reached by a stat (kind "stat") or a record (kind "record"), in order. Ach = highest step paid.
local function checkAchievements(data: any, kind: string, key: string, value: number, t: number, events: { any })
	local p = data.Progress
	for _, a in ipairs(ProgressConfig.Achievements) do
		local match = if kind == "stat" then a.stat == key else a.record == key
		if match then
			local paid = stored(p.Ach[a.id])
			local reached = 0
			for i, s in ipairs(a.steps) do
				if value >= s.goal then
					reached = i
				end
			end
			if reached > paid then
				for i = paid + 1, reached do
					local rewards = payRewards(data, a.steps[i].rewards, "achievement", a.id .. ":" .. i, t)
					table.insert(events, { kind = "achievement", id = a.id, step = i, rewards = rewards })
				end
				p.Ach[a.id] = reached
			end
		end
	end
end

-- Adds to a statistic (life, and the season when given), then checks quests and achievements.
-- Finished quests add 1 to the Quests stat; that bump only checks achievements (no endless chain).
local function bump(data: any, season: number?, stat: string, n: number, t: number, events: { any })
	local p = data.Progress
	p.Stats[stat] = stored(p.Stats[stat]) + n
	if season ~= nil then
		local e = seasonWrite(data, season)
		e.Stats[stat] = stored(e.Stats[stat]) + n
	end
	local completed = 0
	if stat ~= "Quests" then
		completed = checkQuests(data, stat, t, events)
	end
	if completed > 0 then
		bump(data, season, "Quests", completed, t, events)
	end
	checkBonuses(data, t, events)
	checkAchievements(data, "stat", stat, p.Stats[stat], t, events)
end

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------

-- Repairs and returns data.Progress, and rolls the quest boards to `now`. Idempotent: a second call changes nothing.
-- Without a usable data table or time it returns a fresh progress table that is not attached to anything.
function ProgressCore.Ensure(data: any, now: any): { [string]: any }
	local t = resolveNow(now)
	if type(data) ~= "table" or t == nil then
		return repairProgress({}, os.time())
	end
	return repairProgress(data, t)
end

-- Gives one reward (section 62 format) with a history label ctx = { kind, id, now }. Returns granted or nil.
function ProgressCore.ApplyReward(data: any, reward: any, ctx: any): { [string]: any }?
	if type(data) ~= "table" or type(reward) ~= "table" or type(ctx) ~= "table" then
		return nil
	end
	local t = resolveNow(ctx.now)
	if t == nil then
		return nil
	end
	local kind = if type(ctx.kind) == "string" then ctx.kind else "reward"
	local id = if type(ctx.id) == "string" then ctx.id else nil
	return applyReward(data, reward, kind, id, t)
end

-- Adds account XP (carries over levels). Returns the events: { kind = "level", level, rewards } in order.
function ProgressCore.AddAccountXP(data: any, amount: any, now: any): { any }
	local events = {}
	local t = resolveNow(now)
	if type(data) ~= "table" or t == nil or not whole(amount) then
		return events
	end
	ProgressCore.Ensure(data, t)
	addXP(data, amount, t, events)
	return events
end

-- Adds battle pass XP (amount is already scaled by the caller). Pays new bonus steps. Season without a pass: nothing.
-- Returns { before = tier, after = tier, bonusCoins = n } (all 0 when nothing was done).
function ProgressCore.AddPassXP(data: any, season: any, amount: any, now: any): { [string]: number }
	local t = resolveNow(now)
	local idx = seasonIndex(season)
	if type(data) ~= "table" or t == nil or idx == nil or not whole(amount) or BattlePassConfig.GetPass(idx) == nil then
		return { before = 0, after = 0, bonusCoins = 0 }
	end
	ProgressCore.Ensure(data, t)
	local e = seasonWrite(data, idx)
	local before = BattlePassConfig.TierFor(e.XP)
	e.XP += amount
	local after = BattlePassConfig.TierFor(e.XP)
	return { before = before, after = after, bonusCoins = payPassBonus(data, idx, e, t) }
end

-- Adds a statistic (floor of amount). Checks the quests on today's and this week's boards and the achievements on it.
-- Returns the events: quest, questBonus, achievement, level (in order).
function ProgressCore.AddStat(data: any, season: any, statId: any, amount: any, now: any): { any }
	local events = {}
	local t = resolveNow(now)
	if type(data) ~= "table" or t == nil or type(statId) ~= "string" or STAT_SET[statId] ~= true or not finite(amount) then
		return events
	end
	local n = math.floor(amount)
	if n < 1 or n > MAX_AMOUNT then
		return events
	end
	ProgressCore.Ensure(data, t)
	bump(data, seasonIndex(season), statId, n, t, events)
	return events
end

-- A finished match. Under Match.MinSeconds only TimeAlive counts (xp 0, no match). Returns
-- { xp = account XP added (the caller scales it for the battle pass), lines, events, firstToday }.
function ProgressCore.FinishMatch(data: any, season: any, result: any, now: any): { [string]: any }
	local out = { xp = 0, lines = {}, events = {}, firstToday = false }
	local t = resolveNow(now)
	if type(data) ~= "table" or t == nil then
		return out
	end
	local r = if type(result) == "table" then result else {}
	local survived = stored(r.survived)
	local total = stored(r.total)
	local placement = stored(r.placement)
	local eliminations = stored(r.eliminations)
	local victory = r.victory == true
	ProgressCore.Ensure(data, t)
	local s = seasonIndex(season)
	local events = out.events
	if survived < ProgressConfig.Match.MinSeconds then
		if survived > 0 then
			bump(data, s, "TimeAlive", survived, t, events)
		end
		return out
	end
	local p = data.Progress
	local day = ProgressConfig.DayOf(t)
	local firstToday = p.FirstMatchDay ~= day
	local xp, lines = ProgressConfig.MatchXP({
		survived = survived, total = total, placement = placement, eliminations = eliminations, victory = victory,
	}, firstToday)
	if firstToday then
		p.FirstMatchDay = day
	end
	bump(data, s, "Matches", 1, t, events)
	if victory and total >= 2 then
		bump(data, s, "Wins", 1, t, events)
	end
	if total >= 4 and placement >= 1 and placement <= math.ceil(total / 2) then
		bump(data, s, "TopHalf", 1, t, events)
	end
	if eliminations > 0 then
		bump(data, s, "Eliminations", eliminations, t, events)
	end
	bump(data, s, "TimeAlive", survived, t, events)
	local rec = p.Records
	if total >= 2 and placement >= 1 and (rec.BestPlacement == 0 or placement < rec.BestPlacement) then
		rec.BestPlacement = placement
	end
	if eliminations > rec.MostEliminations then
		rec.MostEliminations = eliminations
	end
	if survived > rec.LongestSurvival then
		rec.LongestSurvival = survived
	end
	checkAchievements(data, "record", "MostEliminations", rec.MostEliminations, t, events)
	checkAchievements(data, "record", "LongestSurvival", rec.LongestSurvival, t, events)
	out.xp = xp
	out.lines = lines
	out.firstToday = firstToday
	if xp > 0 then
		addXP(data, xp, t, events)
	end
	return out
end

-- True when the season's premium track is owned. Read-only.
function ProgressCore.HasPremium(data: any, season: any): boolean
	local idx = seasonIndex(season)
	if type(data) ~= "table" or idx == nil then
		return false
	end
	return seasonRead(data, idx).Premium == true
end

-- Owns the premium track of a season with a pass. Returns false when it already owned it (or there is no pass).
function ProgressCore.GrantPremium(data: any, season: any): boolean
	local idx = seasonIndex(season)
	if type(data) ~= "table" or idx == nil or BattlePassConfig.GetPass(idx) == nil then
		return false
	end
	if ProgressCore.HasPremium(data, idx) then
		return false
	end
	local e = seasonWrite(data, idx)
	e.Premium = true
	e.Settled = false -- bought after the season was settled (late receipt): the next load settles again
	return true
end

-- Adds the XP of the next n tiers (past tier 100: Bonus.xp per tier). Returns { before, after, bonusCoins } (tiers).
function ProgressCore.GrantTiers(data: any, season: any, n: any, now: any): { [string]: number }
	local t = resolveNow(now)
	local idx = seasonIndex(season)
	if type(data) ~= "table" or t == nil or idx == nil or not whole(n) or n > TIERS or BattlePassConfig.GetPass(idx) == nil then
		return { before = 0, after = 0, bonusCoins = 0 }
	end
	ProgressCore.Ensure(data, t)
	local e = seasonWrite(data, idx)
	local before = BattlePassConfig.TierFor(e.XP)
	local add = 0
	for k = 1, n do
		local tier = before + k
		add += if tier <= TIERS then BattlePassConfig.TierCost(tier) else BattlePassConfig.Bonus.xp
	end
	e.XP += add
	e.Settled = false -- late receipt for a finished season: the next load settles again
	local after = BattlePassConfig.TierFor(e.XP)
	return { before = before, after = after, bonusCoins = payPassBonus(data, idx, e, t) }
end

-- Claims one tier of a track. Returns ok, reason, granted. Checks in this order: NO_PASS, BAD_REQUEST (track, tier, reward),
-- LOCKED, NEEDS_PREMIUM, ALREADY_CLAIMED.
function ProgressCore.ClaimTier(data: any, season: any, track: any, tier: any, now: any): (boolean, string?, { [string]: any }?)
	local t = resolveNow(now)
	if type(data) ~= "table" or t == nil then
		return false, "BAD_REQUEST", nil
	end
	local idx = seasonIndex(season)
	local pass = if idx ~= nil then BattlePassConfig.GetPass(idx) else nil
	if pass == nil or idx == nil then
		return false, "NO_PASS", nil
	end
	if (track ~= "Free" and track ~= "Premium") or not finite(tier) or tier < 1 or tier > TIERS or tier % 1 ~= 0 then
		return false, "BAD_REQUEST", nil
	end
	local reward = BattlePassConfig.RewardAt(pass, track, tier)
	if reward == nil then
		return false, "BAD_REQUEST", nil
	end
	local e = seasonRead(data, idx)
	if tier > BattlePassConfig.TierFor(stored(e.XP)) then
		return false, "LOCKED", nil
	end
	if track == "Premium" and e.Premium ~= true then
		return false, "NEEDS_PREMIUM", nil
	end
	if isClaimed(e, track, tier) then
		return false, "ALREADY_CLAIMED", nil
	end
	ProgressCore.Ensure(data, t)
	local w = seasonWrite(data, idx)
	w[CLAIM_MAP[track]][tostring(tier)] = true
	local granted = applyReward(data, reward, "pass", "S" .. idx .. ":" .. track .. ":" .. tier, t)
	return true, nil, granted
end

-- Claims everything claimable on both tracks, lowest tier first. Returns the granted list (empty when nothing).
function ProgressCore.ClaimAll(data: any, season: any, now: any): { any }
	local out = {}
	local t = resolveNow(now)
	if type(data) ~= "table" or t == nil then
		return out
	end
	local idx = seasonIndex(season)
	local pass = if idx ~= nil then BattlePassConfig.GetPass(idx) else nil
	if pass == nil or idx == nil then
		return out
	end
	local e = seasonRead(data, idx)
	local reached = BattlePassConfig.TierFor(stored(e.XP))
	local todo = {}
	for tier = 1, reached do
		for _, track in ipairs(TRACKS) do
			local reward = BattlePassConfig.RewardAt(pass, track, tier)
			if reward ~= nil and not isClaimed(e, track, tier) and (track == "Free" or e.Premium == true) then
				table.insert(todo, { track = track, tier = tier, reward = reward })
			end
		end
	end
	if #todo == 0 then
		return out
	end
	ProgressCore.Ensure(data, t)
	local w = seasonWrite(data, idx)
	for _, c in ipairs(todo) do
		w[CLAIM_MAP[c.track]][tostring(c.tier)] = true
		local g = applyReward(data, c.reward, "pass", "S" .. idx .. ":" .. c.track .. ":" .. c.tier, t)
		if g ~= nil then
			table.insert(out, g)
		end
	end
	return out
end

-- Buys the premium track (n = 1, price = pass.gems) or n tiers (price = n * TierGems). Refusals, in order:
-- BAD_REQUEST, NO_PASS, OWNED, MAX_TIER (tier + n > 100), PRICE_CHANGED, then WalletCore.Spend's NOT_ENOUGH_GEMS.
-- Nothing changes on refusal. Returns ok, reason.
function ProgressCore.BuyPass(data: any, season: any, kind: any, n: any, gems: any, now: any): (boolean, string?)
	local t = resolveNow(now)
	local idx = seasonIndex(season)
	if type(data) ~= "table" or t == nil or idx == nil or not finite(n) or not whole(gems) then
		return false, "BAD_REQUEST"
	end
	local pass = BattlePassConfig.GetPass(idx)
	if pass == nil then
		return false, "NO_PASS"
	end
	local e = seasonRead(data, idx)
	local price: number
	local spendKind: string
	if kind == "premium" then
		if n ~= 1 then
			return false, "BAD_REQUEST"
		end
		if e.Premium == true then
			return false, "OWNED"
		end
		price = pass.gems
		spendKind = "pass"
	elseif kind == "tiers" then
		if n % 1 ~= 0 or n < 1 or n > 25 then
			return false, "BAD_REQUEST"
		end
		if BattlePassConfig.TierFor(stored(e.XP)) + n > TIERS then
			return false, "MAX_TIER"
		end
		price = n * BattlePassConfig.TierGems
		spendKind = "tiers"
	else
		return false, "BAD_REQUEST"
	end
	if gems ~= price then
		return false, "PRICE_CHANGED"
	end
	local spent, reason = WalletCore.Spend(data, "Gems", gems, { kind = spendKind, id = "S" .. idx, now = t })
	if not spent then
		return false, reason
	end
	if kind == "premium" then
		ProgressCore.GrantPremium(data, idx)
	else
		ProgressCore.GrantTiers(data, idx, n, t)
	end
	return true, nil
end

-- Season settlement: every stored season that has ended and is not settled yet gets its unclaimed rewards (ClaimAll),
-- once. Premium rewards only with the premium track. Returns the granted list.
function ProgressCore.Settle(data: any, now: any): { any }
	local out = {}
	local t = resolveNow(now)
	if type(data) ~= "table" or t == nil or type(data.Progress) ~= "table" or type(data.Progress.Pass) ~= "table" then
		return out
	end
	local current = BattlePassConfig.SeasonAt(t).index
	ProgressCore.Ensure(data, t)
	local due = {}
	for key in pairs(data.Progress.Pass) do
		local n = tonumber(key)
		if n ~= nil and n % 1 == 0 and n >= 1 and n < current then
			table.insert(due, { season = n, key = key })
		end
	end
	table.sort(due, function(a, b)
		return a.season < b.season
	end)
	for _, d in ipairs(due) do
		local e = data.Progress.Pass[d.key]
		if e.Settled ~= true then
			for _, g in ipairs(ProgressCore.ClaimAll(data, d.season, t)) do
				table.insert(out, g)
			end
			e.Settled = true
		end
	end
	return out
end

-- Opens one stored chest with a roll 1..ChestWeight. Returns ok, reason, granted.
-- Reasons: BAD_REQUEST (chest or roll), NO_CHEST (none of this kind to open).
function ProgressCore.OpenChest(data: any, chestId: any, roll: any, now: any): (boolean, string?, { [string]: any }?)
	local t = resolveNow(now)
	if type(data) ~= "table" or t == nil or type(chestId) ~= "string" or ProgressConfig.Chests[chestId] == nil then
		return false, "BAD_REQUEST", nil
	end
	if not finite(roll) or roll < 1 or roll > ProgressConfig.ChestWeight or roll % 1 ~= 0 then
		return false, "BAD_REQUEST", nil
	end
	local p = data.Progress
	local have = 0
	if type(p) == "table" and type(p.Chests) == "table" then
		have = stored(p.Chests[chestId])
	end
	if have < 1 then
		return false, "NO_CHEST", nil
	end
	local row = ProgressConfig.ChestRow(chestId, roll)
	if row == nil then
		return false, "BAD_REQUEST", nil
	end
	ProgressCore.Ensure(data, t)
	local chests = chestsOf(data)
	chests[chestId] = have - 1
	local granted = applyReward(data, row.reward, "chest", chestId, t)
	if granted == nil then
		chests[chestId] = have
		return false, "BAD_REQUEST", nil
	end
	return true, nil, granted
end

-- Profile view for the client (section 64). Pure read: call Ensure first. `season` = season index (nil: the running one).
-- perks = { boost = bool } (BATTLE BOOST owned) or a boolean.
function ProgressCore.State(data: any, season: any, now: any, perks: any): { [string]: any }
	local t = resolveNow(now) or os.time()
	local p = if type(data) == "table" and type(data.Progress) == "table" then data.Progress else {}
	local stats = if type(p.Stats) == "table" then p.Stats else {}
	local records = if type(p.Records) == "table" then p.Records else {}
	local q = if type(p.Quests) == "table" then p.Quests else {}
	local achMap = if type(p.Ach) == "table" then p.Ach else {}
	local chests = if type(p.Chests) == "table" then p.Chests else {}
	local level = math.clamp(stored(p.Level), 1, MAX_LEVEL)
	local xp = stored(p.XP)
	local boosted = perks == true or (type(perks) == "table" and perks.boost == true)
	local clock = BattlePassConfig.SeasonAt(t)
	local idx = seasonIndex(season) or clock.index
	local S = ShopConfig.Season
	local passDef = BattlePassConfig.GetPass(idx)
	local ex = {}
	if type(p.Pass) == "table" and type(p.Pass[tostring(idx)]) == "table" then
		ex = p.Pass[tostring(idx)]
	end
	local exStats = if type(ex.Stats) == "table" then ex.Stats else {}

	local seasonOut = {
		index = idx,
		name = S.sets[(idx - 1) % #S.sets + 1].name,
		startsAt = (S.StartDay + (idx - 1) * S.days) * DAY,
		endsAt = (S.StartDay + idx * S.days) * DAY,
		finalWeek = idx == clock.index and BattlePassConfig.IsFinalWeek(t),
		hasPass = passDef ~= nil,
	}

	local passOut = nil
	if passDef ~= nil then
		local totalXP = stored(ex.XP)
		local reached, inside, need = BattlePassConfig.TierFor(totalXP)
		local freeList, premList = claimedList(ex.Free), claimedList(ex.Prem)
		local freeSet, premSet = {}, {}
		for _, n in ipairs(freeList) do
			freeSet[n] = true
		end
		for _, n in ipairs(premList) do
			premSet[n] = true
		end
		local premium = ex.Premium == true
		local claimable = 0
		for th = 1, reached do
			if BattlePassConfig.RewardAt(passDef, "Free", th) ~= nil and not freeSet[th] then
				claimable += 1
			end
			if premium and BattlePassConfig.RewardAt(passDef, "Premium", th) ~= nil and not premSet[th] then
				claimable += 1
			end
		end
		local function onSale(key: string): boolean
			local product = ShopConfig.GetProduct(key)
			return product ~= nil and ShopConfig.ProductId(key) > 0 and ShopConfig.InWindow(product, t)
		end
		passOut = {
			index = idx,
			name = passDef.name,
			tier = reached,
			xp = inside,
			need = need,
			total = totalXP,
			premium = premium,
			boosted = boosted,
			claimed = { Free = freeList, Premium = premList },
			claimable = claimable,
			products = {
				premium = onSale(passDef.product),
				plus = onSale(passDef.plusProduct),
				tiers = onSale(passDef.tiersProduct),
			},
		}
	end

	local board = ProgressConfig.Board(t)
	local dayOk = stored(q.Day) == board.day
	local weekOk = stored(q.Week) == board.week
	local function cards(ids: { string }, map: any, current: boolean): { any }
		local out = {}
		for _, id in ipairs(ids) do
			local info = ProgressConfig.GetQuest(id)
			local card = nil
			if current and type(map) == "table" and type(map[id]) == "table" then
				card = map[id]
			end
			local base = if card ~= nil then stored(card.base) else stored(stats[info.quest.stat])
			local have = math.min(info.quest.goal, stored(stored(stats[info.quest.stat]) - base))
			table.insert(out, { id = id, have = have, goal = info.quest.goal, done = card ~= nil and card.done == true })
		end
		return out
	end
	local questOut = {
		daily = cards(board.daily, q.Daily, dayOk),
		weekly = cards(board.weekly, q.Weekly, weekOk),
		dailyEndsAt = board.dailyEndsAt,
		weeklyEndsAt = board.weeklyEndsAt,
		dailyBonus = dayOk and q.DailyBonus == true,
		weeklyBonus = weekOk and q.WeeklyBonus == true,
	}

	local achOut = {}
	for _, a in ipairs(ProgressConfig.Achievements) do
		local value = if a.record ~= nil then stored(records[a.record]) else stored(stats[a.stat])
		local step = math.min(stored(achMap[a.id]), #a.steps)
		local at = if step < #a.steps then step + 1 else #a.steps
		achOut[a.id] = { step = step, have = math.min(value, a.steps[at].goal) }
	end

	local life, seasonStats, recOut = {}, {}, {}
	for _, s in ipairs(ProgressConfig.Stats) do
		life[s.id] = stored(stats[s.id])
		seasonStats[s.id] = stored(exStats[s.id])
	end
	for _, r in ipairs(ProgressConfig.Records) do
		recOut[r.id] = stored(records[r.id])
	end

	return {
		ok = true,
		now = t,
		level = level,
		xp = xp,
		xpToNext = if level < MAX_LEVEL then ProgressConfig.XPToNext(level) else 0,
		maxLevel = MAX_LEVEL,
		season = seasonOut,
		pass = passOut,
		quests = questOut,
		ach = achOut,
		stats = { life = life, season = seasonStats, records = recOut },
		chests = { Pixel = stored(chests.Pixel), Royal = stored(chests.Royal) },
	}
end

return ProgressCore
