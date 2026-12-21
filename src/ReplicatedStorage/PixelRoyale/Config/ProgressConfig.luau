-- ProgressConfig (ARCHITECTURE section 61): account XP and levels, quests, achievements, statistics, leaderboards and
-- the free cosmetic chests. Pure data + pure functions, shared by server and client.
-- Fairness: every reward here is cosmetic or a currency that only buys cosmetics.
-- Chests: they are only EARNED (levels, weekly quests, achievements). No currency, product, pass or pass boost leads to
-- one, and account XP has no paid boost, so no Robux can ever reach a random reward. Keep it that way.
local CosmeticConfig = require(script.Parent.CosmeticConfig)

local ProgressConfig = {}

local DAY = 86400

---------------------------------------------------------------------------
-- Rewards. One format everywhere (levels, quests, achievements, battle pass):
--   { kind = "item", id = cosmeticId } | { kind = "coins", n = 50 } | { kind = "gems", n = 50 } | { kind = "chest", id = "Pixel", n = 1 }
---------------------------------------------------------------------------
local function item(id: string) return { kind = "item", id = id } end
local function coins(n: number) return { kind = "coins", n = n } end
local function gems(n: number) return { kind = "gems", n = n } end
local function chest(id: string) return { kind = "chest", id = id, n = 1 } end
ProgressConfig.Reward = { item = item, coins = coins, gems = gems, chest = chest }

---------------------------------------------------------------------------
-- Match XP. The same amount goes to the account level and (before any pass bonus) to the battle pass.
---------------------------------------------------------------------------
ProgressConfig.Match = {
	MinSeconds = 60, -- shorter matches pay nothing and do not count as played
	Base = 50,
	PerMinute = 25, MinuteCap = 10,
	PerElimination = 50, MaxEliminations = 10,
	Win = 200, TopQuarter = 100, TopHalf = 50, -- matches with 4 or more teams
	SmallMatchTeams = 4, SmallWin = 75, -- 2 or 3 teams
	PracticePerMinute = 5, PracticeCap = 25, -- a match with a single team
}
ProgressConfig.FirstMatchXP = 250 -- first counted match of each UTC day

local function whole(v: any): number
	if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then
		return 0
	end
	return math.max(0, math.floor(v))
end

-- XP of one finished match. result = MatchService.PlayerFinished result { placement, total, eliminations, survived, victory }.
-- Returns total, lines = { { label, xp } } (only lines above 0).
function ProgressConfig.MatchXP(result: any, firstToday: boolean?): (number, { { label: string, xp: number } })
	local M = ProgressConfig.Match
	local lines, sum = {}, 0
	local function add(label: string, xp: number)
		if xp > 0 then
			table.insert(lines, { label = label, xp = xp })
			sum += xp
		end
	end
	if type(result) ~= "table" then
		return 0, lines
	end
	local survived, total, placement = whole(result.survived), whole(result.total), whole(result.placement)
	if survived < M.MinSeconds then
		return 0, lines
	end
	local minutes = math.floor(survived / 60)
	if total <= 1 then
		add("PRACTICE", math.min(minutes * M.PracticePerMinute, M.PracticeCap))
	else
		add("MATCH PLAYED", M.Base)
		add("SURVIVAL", math.min(minutes, M.MinuteCap) * M.PerMinute)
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
	if firstToday == true then
		add("FIRST MATCH TODAY", ProgressConfig.FirstMatchXP)
	end
	return sum, lines
end

---------------------------------------------------------------------------
-- Account levels
---------------------------------------------------------------------------
ProgressConfig.MaxLevel = 500

-- XP needed to go from `level` to the next one: 500, 550, 600 ... up to 3,000.
function ProgressConfig.XPToNext(level: number): number
	return math.min(500 + 50 * (math.max(1, math.floor(level)) - 1), 3000)
end

ProgressConfig.LevelItems = {
	[5] = "emote_gg", [10] = "icon_skull", [20] = "banner_veteran", [30] = "pickaxe_bone", [50] = "skin_skull", [100] = "skin_platinum",
}

-- Rewards for reaching `level` (2 and up): coins every level, a chest every 5, gems and a better chest every 10.
function ProgressConfig.LevelRewards(level: number): { any }
	local out = {}
	if level < 2 or level > ProgressConfig.MaxLevel then
		return out
	end
	if ProgressConfig.LevelItems[level] then
		table.insert(out, item(ProgressConfig.LevelItems[level]))
	end
	if level % 10 == 0 then
		table.insert(out, gems(50))
		table.insert(out, chest("Royal"))
	elseif level % 5 == 0 then
		table.insert(out, chest("Pixel"))
	end
	table.insert(out, coins(50))
	return out
end

-- Next level above `level` that gives a cosmetic, and its id (nil after the last one).
function ProgressConfig.NextLevelItem(level: number): (number?, string?)
	local best = nil
	for at in pairs(ProgressConfig.LevelItems) do
		if at > level and (best == nil or at < best) then
			best = at
		end
	end
	if best then
		return best, ProgressConfig.LevelItems[best]
	end
	return nil, nil
end

---------------------------------------------------------------------------
-- Statistics. Counters that only go up, kept for life and per season. Seconds for TimeAlive.
---------------------------------------------------------------------------
ProgressConfig.Stats = {
	{ id = "Matches", label = "MATCHES PLAYED" },
	{ id = "Wins", label = "VICTORIES" },
	{ id = "TopHalf", label = "TOP 50% FINISHES" },
	{ id = "Eliminations", label = "ELIMINATIONS" },
	{ id = "Damage", label = "DAMAGE DEALT" },
	{ id = "TimeAlive", label = "TIME SURVIVED" },
	{ id = "WallsBuilt", label = "WALLS BUILT" },
	{ id = "WallsBroken", label = "WALLS BROKEN" },
	{ id = "Harvested", label = "MATERIALS HARVESTED" },
	{ id = "Wood", label = "WOOD HARVESTED", minor = true },
	{ id = "Brick", label = "BRICK HARVESTED", minor = true },
	{ id = "Metal", label = "METAL HARVESTED", minor = true },
	{ id = "Chests", label = "CHESTS OPENED" },
	{ id = "Drops", label = "SUPPLY DROPS OPENED" },
	{ id = "Items", label = "ITEMS PICKED UP" },
	{ id = "Heals", label = "HEALING ITEMS USED" },
	{ id = "Quests", label = "QUESTS COMPLETED" },
}
-- Personal records. Placement: lower is better (0 = none yet, matches with 2 or more teams only).
ProgressConfig.Records = {
	{ id = "BestPlacement", label = "BEST PLACEMENT" },
	{ id = "MostEliminations", label = "MOST ELIMINATIONS IN A MATCH" },
	{ id = "LongestSurvival", label = "LONGEST SURVIVAL" },
}

---------------------------------------------------------------------------
-- Quests. The same cards for everyone: they follow the UTC day and week, so every server agrees and timers are real.
-- Daily: one easy, one medium, one hard, never two of the same stat. Weekly: four, changing on Monday 00:00 UTC.
-- Ids are permanent (profiles hold them while a card is up).
---------------------------------------------------------------------------
local function quest(id: string, text: string, stat: string, goal: number)
	return { id = id, text = text, stat = stat, goal = goal }
end

ProgressConfig.Daily = {
	{ level = "EASY", xp = 200, coins = 25, pool = {
		quest("d_play2", "PLAY 2 MATCHES", "Matches", 2),
		quest("d_wood150", "HARVEST 150 WOOD", "Wood", 150),
		quest("d_chests3", "OPEN 3 CHESTS", "Chests", 3),
		quest("d_walls15", "BUILD 15 WALLS", "WallsBuilt", 15),
		quest("d_items10", "PICK UP 10 ITEMS", "Items", 10),
		quest("d_time6", "SURVIVE FOR 6 MINUTES IN TOTAL", "TimeAlive", 360),
	} },
	{ level = "MEDIUM", xp = 250, coins = 40, pool = {
		quest("d_damage250", "DEAL 250 DAMAGE TO OPPONENTS", "Damage", 250),
		quest("d_brick120", "HARVEST 120 BRICK", "Brick", 120),
		quest("d_break8", "BREAK 8 WALLS", "WallsBroken", 8),
		quest("d_heal4", "USE 4 HEALING ITEMS", "Heals", 4),
		quest("d_metal80", "HARVEST 80 METAL", "Metal", 80),
		quest("d_chests7", "OPEN 7 CHESTS", "Chests", 7),
		quest("d_walls35", "BUILD 35 WALLS", "WallsBuilt", 35),
	} },
	{ level = "HARD", xp = 300, coins = 60, pool = {
		quest("d_elims3", "ELIMINATE 3 OPPONENTS", "Eliminations", 3),
		quest("d_harvest500", "HARVEST 500 MATERIALS", "Harvested", 500),
		quest("d_top2", "FINISH IN THE TOP HALF TWICE", "TopHalf", 2),
		quest("d_drop1", "OPEN A SUPPLY DROP", "Drops", 1),
		quest("d_damage600", "DEAL 600 DAMAGE TO OPPONENTS", "Damage", 600),
	} },
}
ProgressConfig.DailyBonus = { coins(50) } -- all three done

ProgressConfig.Weekly = {
	count = 4, xp = 800, coins = 150,
	pool = {
		quest("w_matches15", "PLAY 15 MATCHES", "Matches", 15),
		quest("w_harvest2500", "HARVEST 2,500 MATERIALS", "Harvested", 2500),
		quest("w_elims12", "ELIMINATE 12 OPPONENTS", "Eliminations", 12),
		quest("w_chests30", "OPEN 30 CHESTS", "Chests", 30),
		quest("w_time60", "SURVIVE FOR 60 MINUTES IN TOTAL", "TimeAlive", 3600),
		quest("w_walls200", "BUILD 200 WALLS", "WallsBuilt", 200),
		quest("w_damage2500", "DEAL 2,500 DAMAGE TO OPPONENTS", "Damage", 2500),
		quest("w_drops3", "OPEN 3 SUPPLY DROPS", "Drops", 3),
		quest("w_top5", "FINISH IN THE TOP HALF 5 TIMES", "TopHalf", 5),
		quest("w_break40", "BREAK 40 WALLS", "WallsBroken", 40),
		quest("w_items80", "PICK UP 80 ITEMS", "Items", 80),
		quest("w_heal20", "USE 20 HEALING ITEMS", "Heals", 20),
	},
}
ProgressConfig.WeeklyBonus = { chest("Royal") } -- all four done

local questById = {}
for _, tier in ipairs(ProgressConfig.Daily) do
	for _, q in ipairs(tier.pool) do
		questById[q.id] = { quest = q, scope = "daily", level = tier.level, xp = tier.xp, coins = tier.coins }
	end
end
for _, q in ipairs(ProgressConfig.Weekly.pool) do
	questById[q.id] = { quest = q, scope = "weekly", level = "WEEKLY", xp = ProgressConfig.Weekly.xp, coins = ProgressConfig.Weekly.coins }
end

-- { quest, scope, level, xp, coins } or nil.
function ProgressConfig.GetQuest(id: any)
	return type(id) == "string" and questById[id] or nil
end

function ProgressConfig.DayOf(now: number): number
	return math.floor(now / DAY)
end

-- Weeks start on Monday (day 0, 1970-01-01, was a Thursday).
function ProgressConfig.WeekOf(now: number): number
	return math.floor((math.floor(now / DAY) + 3) / 7)
end

-- The cards that are up at `now`: { day, week, daily = { id, id, id }, weekly = { id x4 }, dailyEndsAt, weeklyEndsAt }.
function ProgressConfig.Board(now: number)
	local day, week = ProgressConfig.DayOf(now), ProgressConfig.WeekOf(now)
	local daily, used = {}, {}
	for _, tier in ipairs(ProgressConfig.Daily) do
		local n = #tier.pool
		for step = 0, n - 1 do
			local q = tier.pool[(day + step) % n + 1]
			if not used[q.stat] then
				used[q.stat] = true
				table.insert(daily, q.id)
				break
			end
		end
	end
	local W = ProgressConfig.Weekly
	local weekly = {}
	for i = 0, W.count - 1 do
		table.insert(weekly, W.pool[(week * W.count + i) % #W.pool + 1].id)
	end
	return {
		day = day, week = week, daily = daily, weekly = weekly,
		dailyEndsAt = (day + 1) * DAY, weeklyEndsAt = ((week + 1) * 7 - 3) * DAY,
	}
end

---------------------------------------------------------------------------
-- Achievements: steps on a lifetime stat (or a record). Each step is paid once, automatically, forever.
---------------------------------------------------------------------------
local function steps(goals: { number }, extra: any?)
	local ladder = {
		{ coins(100) },
		{ coins(250), chest("Pixel") },
		{ gems(50), chest("Royal") },
		{ gems(100), chest("Royal") },
	}
	local out = {}
	for i, goal in ipairs(goals) do
		local rewards = table.clone(ladder[i])
		if extra and extra[i] then
			table.insert(rewards, 1, item(extra[i]))
		end
		out[i] = { goal = goal, rewards = rewards }
	end
	return out
end

ProgressConfig.Achievements = {
	{ id = "a_wins", name = "CHAMPION", text = "WIN %s MATCHES", one = "WIN A MATCH", stat = "Wins", icon = "crown", steps = steps({ 1, 10, 50, 200 }, { "icon_trophy" }) },
	{ id = "a_elims", name = "SHARPSHOOTER", text = "ELIMINATE %s OPPONENTS", stat = "Eliminations", icon = "star", steps = steps({ 10, 100, 500, 2500 }) },
	{ id = "a_matches", name = "REGULAR", text = "PLAY %s MATCHES", stat = "Matches", icon = "heart", steps = steps({ 10, 100, 500, 1500 }) },
	{ id = "a_damage", name = "HEAVY HITTER", text = "DEAL %s DAMAGE", stat = "Damage", icon = "bolt", steps = steps({ 1000, 15000, 75000, 300000 }) },
	{ id = "a_walls", name = "ARCHITECT", text = "BUILD %s WALLS", stat = "WallsBuilt", icon = "wall", steps = steps({ 100, 1000, 5000, 20000 }, { [2] = "banner_blueprint" }) },
	{ id = "a_break", name = "WRECKING CREW", text = "BREAK %s WALLS", stat = "WallsBroken", icon = "pick", steps = steps({ 50, 500, 2500, 10000 }) },
	{ id = "a_harvest", name = "GATHERER", text = "HARVEST %s MATERIALS", stat = "Harvested", icon = "wood", steps = steps({ 1000, 15000, 75000, 300000 }) },
	{ id = "a_chests", name = "TREASURE HUNTER", text = "OPEN %s CHESTS", stat = "Chests", icon = "chest", steps = steps({ 25, 250, 1000, 4000 }) },
	{ id = "a_drops", name = "SPECIAL DELIVERY", text = "OPEN %s SUPPLY DROPS", stat = "Drops", icon = "drop", steps = steps({ 3, 25, 100, 400 }) },
	{ id = "a_time", name = "SURVIVOR", text = "SURVIVE FOR %s MINUTES", stat = "TimeAlive", unit = 60, icon = "heart", steps = steps({ 3600, 36000, 180000, 600000 }) },
	{ id = "a_streak", name = "ON FIRE", text = "%s ELIMINATIONS IN ONE MATCH", record = "MostEliminations", icon = "flame", steps = steps({ 3, 5, 8, 12 }) },
	{ id = "a_quests", name = "ERRAND RUNNER", text = "COMPLETE %s QUESTS", stat = "Quests", icon = "scroll", steps = steps({ 10, 100, 300, 1000 }) },
}

local achById = {}
for _, a in ipairs(ProgressConfig.Achievements) do
	achById[a.id] = a
end
-- Goal line of an achievement. shown = the number as text; `one` is used when the goal is 1.
function ProgressConfig.GoalText(a: any, goal: number?, shown: string): string
	if goal == 1 and a.one then
		return a.one
	end
	return string.format(a.text, shown)
end

function ProgressConfig.GetAchievement(id: any)
	return type(id) == "string" and achById[id] or nil
end

---------------------------------------------------------------------------
-- Free cosmetic chests. `weight` is the chance in tenths of a percent: every table adds up to 1,000 = 100%.
-- The server rolls exactly these numbers and the screen shows exactly these numbers.
-- An item you already own turns into the coins in DuplicateCoins; the chances never change.
---------------------------------------------------------------------------
ProgressConfig.DuplicateCoins = { Uncommon = 75, Rare = 150, Epic = 300 }

local function row(weight: number, reward: any)
	return { weight = weight, reward = reward }
end
ProgressConfig.Chests = {
	Pixel = { id = "Pixel", name = "PIXEL CHEST", sprite = "ChestRare", from = "LEVELS 5, 15, 25 ... AND ACHIEVEMENTS", table = {
		row(300, coins(50)), row(200, coins(100)), row(80, coins(200)),
		row(60, item("banner_clouds")), row(60, item("icon_mushroom")), row(60, item("elim_bubbles")), row(60, item("victory_bubbles")),
		row(28, item("blaster_bubble")), row(28, item("pickaxe_candycane")), row(28, item("banner_lava")), row(28, item("icon_ghost")), row(28, item("emote_laugh")),
		row(15, item("banner_invaders")), row(15, item("icon_cat")), row(10, item("skin_cactus")),
	} },
	Royal = { id = "Royal", name = "ROYAL CHEST", sprite = "ChestLegendary", from = "ALL 4 WEEKLY QUESTS, LEVELS 10, 20, 30 ... AND ACHIEVEMENTS", table = {
		row(200, coins(200)), row(120, coins(400)),
		row(40, item("banner_clouds")), row(40, item("icon_mushroom")), row(40, item("elim_bubbles")), row(40, item("victory_bubbles")),
		row(72, item("blaster_bubble")), row(72, item("pickaxe_candycane")), row(72, item("banner_lava")), row(72, item("icon_ghost")), row(72, item("emote_laugh")),
		row(60, item("banner_invaders")), row(60, item("icon_cat")), row(40, item("skin_cactus")),
	} },
}
ProgressConfig.ChestOrder = { "Pixel", "Royal" }
ProgressConfig.ChestWeight = 1000

-- Row of a chest for a roll 1..1000 (the server passes Random:NextInteger(1, 1000)).
function ProgressConfig.ChestRow(chestId: any, roll: number)
	local c = type(chestId) == "string" and ProgressConfig.Chests[chestId] or nil
	if not c then
		return nil
	end
	local at = 0
	for _, r in ipairs(c.table) do
		at += r.weight
		if roll <= at then
			return r
		end
	end
	return c.table[#c.table]
end

-- "6%" / "2.8%": the exact chance of a row as text.
function ProgressConfig.ChanceText(weight: number): string
	local p = weight * 100 / ProgressConfig.ChestWeight
	return (if p % 1 == 0 then string.format("%d%%", p) else string.format("%.1f%%", p))
end

---------------------------------------------------------------------------
-- Leaderboards (global, saved). season = true: the board starts again every season.
---------------------------------------------------------------------------
ProgressConfig.Boards = {
	{ id = "SeasonWins", label = "WINS THIS SEASON", stat = "Wins", season = true },
	{ id = "SeasonElims", label = "ELIMINATIONS THIS SEASON", stat = "Eliminations", season = true },
	{ id = "Level", label = "ACCOUNT LEVEL" },
}
ProgressConfig.BoardSize = 50
ProgressConfig.BoardRefresh = 120 -- seconds between reads of one board per server

-- Checks the whole configuration. Returns a list of problems (empty when valid).
function ProgressConfig.Validate(): { string }
	local problems = {}
	local function bad(text: string) table.insert(problems, text) end
	local stats = {}
	for _, s in ipairs(ProgressConfig.Stats) do stats[s.id] = true end
	local given = {}
	local function check(where: string, list: { any }, source: string?)
		for _, r in ipairs(list) do
			if r.kind == "item" then
				local it = CosmeticConfig.Get(r.id)
				if not it then bad(where .. ": unknown item " .. tostring(r.id))
				elseif source and it.source ~= source then bad(where .. ": " .. r.id .. " has source " .. it.source) end
				given[r.id] = true
			elseif r.kind == "chest" then
				if not ProgressConfig.Chests[r.id] then bad(where .. ": unknown chest") end
			elseif (r.kind ~= "coins" and r.kind ~= "gems") or type(r.n) ~= "number" or r.n < 1 or r.n % 1 ~= 0 or (r.kind == "gems" and r.n % 50 ~= 0) then
				bad(where .. ": bad reward")
			end
		end
	end
	for level in pairs(ProgressConfig.LevelItems) do check("level " .. level, ProgressConfig.LevelRewards(level), "Level") end
	local seen = {}
	for id, q in pairs(questById) do
		if not stats[q.quest.stat] then bad(id .. ": unknown stat") end
		if q.quest.goal < 1 then bad(id .. ": bad goal") end
	end
	local total = #ProgressConfig.Weekly.pool
	for _, t in ipairs(ProgressConfig.Daily) do total += #t.pool end
	local n = 0
	for _ in pairs(questById) do n += 1 end
	if n ~= total then bad("duplicate quest id") end
	if #ProgressConfig.Weekly.pool % ProgressConfig.Weekly.count ~= 0 then bad("weekly pool must be a multiple of count") end
	for i = 0, 7 * 12 - 1 do
		local b = ProgressConfig.Board((20801 + i) * DAY)
		if #b.daily ~= 3 then bad("day " .. i .. ": not 3 daily quests") end
		local w = {}
		for _, id in ipairs(b.weekly) do
			local s = questById[id].quest.stat
			if w[s] then bad("week of day " .. i .. ": stat twice") end
			w[s] = true
		end
	end
	for _, a in ipairs(ProgressConfig.Achievements) do
		if seen[a.id] then bad("duplicate " .. a.id) end
		seen[a.id] = true
		if not (a.record or stats[a.stat]) then bad(a.id .. ": unknown stat") end
		local last = 0
		for i, s in ipairs(a.steps) do
			if s.goal <= last then bad(a.id .. ": goals must rise") end
			last = s.goal
			check(a.id .. " " .. i, s.rewards, "Achievement")
		end
	end
	for id, c in pairs(ProgressConfig.Chests) do
		local sum = 0
		for _, r in ipairs(c.table) do
			sum += r.weight
			check("chest " .. id, { r.reward }, "Chest")
			if r.reward.kind == "item" then
				local it = CosmeticConfig.Get(r.reward.id)
				if it and not ProgressConfig.DuplicateCoins[it.rarity] then bad(r.reward.id .. ": no duplicate coins") end
			end
		end
		if sum ~= ProgressConfig.ChestWeight then bad("chest " .. id .. ": weights add up to " .. sum) end
	end
	for _, it in ipairs(CosmeticConfig.Items) do
		if (it.source == "Level" or it.source == "Achievement" or it.source == "Chest") and not given[it.id] then
			bad(it.id .. ": nothing gives this item")
		end
	end
	return problems
end

return ProgressConfig
