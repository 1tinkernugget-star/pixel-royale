-- ProgressService (server, Priority 57): account XP and levels, battle pass XP and tiers, quests, achievements,
-- statistics and chests (ARCHITECTURE.md sections 63 and 64). The rules live in Data.ProgressCore; this module decides
-- when they run. Each action is ONE DataService:Update, and events and syncs are sent only after that Update returned.
-- Stats come from StatBus while the player is in a match (a finished match flushes them first). A profile that is not
-- "ready" is never touched. Remote handlers always return a table; bad arguments give BAD_REQUEST, never an error.
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local shared = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
local ProgressConfig = require(shared.Config.ProgressConfig)
local BattlePassConfig = require(shared.Config.BattlePassConfig)
local Constants = require(shared.Constants)
local Net = require(shared.Net)
local RateLimiter = require(shared.Util.RateLimiter)

local ProgressService = {
	Name = "ProgressService",
	Priority = 57,
}

local ATTR = Constants.ProgressAttr
local INMATCH_ATTR = Constants.PlayerAttr.InMatch
local BOOST_PASS = "BattleBoost"
local MAX_STRING = 64
local MAX_REPORT = 1e6 -- largest single StatBus amount accepted
local SAVE_DELAY = 2 -- seconds after claims, purchases and chests before the background save
local REWARD_SYNC_DELAY = 0.5 -- debounce of the Cosmetic and Shop syncs
local MAX_TIER = BattlePassConfig.Tiers
local MAX_LEVEL = ProgressConfig.MaxLevel
local DEV_FOLDER_NAME = "PR_DevHooks"

local STAT_ORDER = {}
local STAT_SET = {}
for _, s in ipairs(ProgressConfig.Stats) do
	table.insert(STAT_ORDER, s.id)
	STAT_SET[s.id] = true
end

---------------------------------------------------------------------------
-- Pure helpers
---------------------------------------------------------------------------

local function isWhole(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge and v % 1 == 0
end

local function shortText(v: any): boolean
	return type(v) == "string" and #v >= 1 and #v <= MAX_STRING
end

local function seasonAt(now: number): number
	return BattlePassConfig.SeasonAt(now).index
end

-- The season record of a profile (data.Progress.Pass[season]) or nil. Read-only.
local function seasonRecord(data: any, season: number): any?
	local p = if type(data) == "table" then data.Progress else nil
	local passes = if type(p) == "table" then p.Pass else nil
	local e = if type(passes) == "table" then passes[tostring(season)] else nil
	if type(e) == "table" then
		return e
	end
	return nil
end

-- Tier and premium flag of a season (read-only). A season without a pass reads as tier 0.
local function passState(data: any, season: number): (number, boolean)
	if BattlePassConfig.GetPass(season) == nil then
		return 0, false
	end
	local e = seasonRecord(data, season)
	local xp = 0
	if e ~= nil and type(e.XP) == "number" and e.XP == e.XP then
		xp = e.XP
	end
	return BattlePassConfig.TierFor(xp), (e ~= nil and e.Premium == true)
end

-- Scales the quest events to battle pass XP (sets passXp on each), adds the match XP and the pass XP in ONE
-- AddPassXP call. Called inside the Update. Returns the result table used by the announcements.
local function creditPass(core: any, d: any, season: number, now: number, boosted: boolean, events: { any }, matchBase: number): { [string]: any }
	local questPx = 0
	for _, e in ipairs(events) do
		if e.kind == "quest" and type(e.xp) == "number" and e.xp > 0 then
			e.passXp = BattlePassConfig.ScaleXP(e.xp, boosted, now)
			questPx += e.passXp
		end
	end
	local matchPx = 0
	if matchBase > 0 then
		matchPx = BattlePassConfig.ScaleXP(matchBase, boosted, now)
	end
	local before = passState(d, season)
	local after, bonus = before, 0
	if questPx + matchPx > 0 then
		local r = core.AddPassXP(d, season, questPx + matchPx, now)
		before, after, bonus = r.before, r.after, r.bonusCoins
	end
	return { events = events, matchPx = matchPx, questPx = questPx, before = before, after = after, bonus = bonus }
end

-- Remote wrapper: type errors or anything thrown become BAD_REQUEST and a server warning.
local function guarded(name: string, fn: (any, ...any) -> any)
	return function(player, ...)
		local ok, result = pcall(fn, player, ...)
		if ok and type(result) == "table" then
			return result
		end
		warn("[PixelRoyale] ProgressService " .. name .. " failed: " .. tostring(result))
		return { ok = false, reason = "BAD_REQUEST" }
	end
end

local function devFolder(): Folder
	local folder = ServerStorage:FindFirstChild(DEV_FOLDER_NAME)
	if folder == nil then
		folder = Instance.new("Folder")
		folder.Name = DEV_FOLDER_NAME
		folder.Parent = ServerStorage
	end
	return folder :: Folder
end

local function bindHook(folder: Folder, name: string, fn: (...any) -> any)
	local bf = folder:FindFirstChild(name)
	if bf == nil then
		bf = Instance.new("BindableFunction")
		bf.Name = name
		bf.Parent = folder
	end
	if bf:IsA("BindableFunction") then
		bf.OnInvoke = fn
	end
end

local function findPlayer(userId: any): Player?
	if typeof(userId) ~= "number" or userId % 1 ~= 0 then
		return nil
	end
	return Players:GetPlayerByUserId(userId)
end

---------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------

function ProgressService:Init(registry)
	self.Registry = registry
	self.Core = require(script.Parent.Parent:WaitForChild("Data"):WaitForChild("ProgressCore", 10))
	self.Limiters = {
		Progress = RateLimiter.new(5, 10),
		Claim = RateLimiter.new(6, 12),
		Buy = RateLimiter.new(2, 4),
		Chest = RateLimiter.new(4, 8),
	}
	self._pending = {} -- Player -> { stats = { [stat] = amount } }: counted in a match, not yet in the profile
	self._done = {} -- Player -> true once the match finished (no counts until the next match)
	self._readied = {} -- Player -> profile whose login settlement has run
	self._syncDue = {} -- Player -> true: a throttled ProgressSync waits for the next tick
	self._lastSync = {} -- Player -> os.clock() of the last ProgressSync
	self._debounce = {} -- Player -> { [key] = token }
	self._clockKey = nil -- day|week|season seen by the last tick
	self._rng = Random.new()
	self.Remotes = nil
end

function ProgressService:_ds(): any
	return self.Registry and self.Registry.DataService
end

function ProgressService:_shop(): any
	return self.Registry and self.Registry.ShopService
end

-- Shop clock (dev offset included); os.time() when ShopService is missing.
function ProgressService:_now(): number
	local shop = self:_shop()
	if type(shop) == "table" and type(shop._now) == "function" then
		local ok, t = pcall(shop._now, shop)
		if ok and type(t) == "number" and t == t then
			return t
		end
	end
	return os.time()
end

-- The profile when it is ready (loaded and saved), else nil.
function ProgressService:_readyProfile(player)
	local ds = self:_ds()
	if ds == nil then
		return nil
	end
	local profile = ds:GetProfile(player)
	if type(profile) ~= "table" or profile.State ~= "ready" or type(profile.Data) ~= "table" then
		return nil
	end
	return profile
end

function ProgressService:_offReason(player): string
	local ds = self:_ds()
	local profile = if ds then ds:GetProfile(player) else nil
	if type(profile) == "table" then
		return "DATA_OFF"
	end
	return "LOADING"
end

-- One DataService:Update, only for a ready profile. fn must not yield.
function ProgressService:_update(player, fn): boolean
	local ds = self:_ds()
	if ds == nil or self:_readyProfile(player) == nil then
		return false
	end
	return ds:Update(player, fn) == true
end

function ProgressService:_boosted(player): boolean
	local shop = self:_shop()
	if type(shop) ~= "table" or type(shop.HasPass) ~= "function" then
		return false
	end
	local ok, res = pcall(shop.HasPass, shop, player, BOOST_PASS)
	return ok and res == true
end

-- Level, XP, XPToNext, PR_PassTier and PR_PassPremium on the Player (display only).
function ProgressService:_refreshAttrs(player, data, season: number)
	local p = if type(data) == "table" then data.Progress else nil
	if type(p) ~= "table" then
		return
	end
	local level = if type(p.Level) == "number" then p.Level else 1
	player:SetAttribute(ATTR.Level, level)
	player:SetAttribute(ATTR.XP, if type(p.XP) == "number" then p.XP else 0)
	player:SetAttribute(ATTR.XPToNext, if level < MAX_LEVEL then ProgressConfig.XPToNext(level) else 0)
	local tier, premium = passState(data, season)
	player:SetAttribute(ATTR.PassTier, tier)
	player:SetAttribute(ATTR.Premium, premium)
end

function ProgressService:_fire(player, kind: string, payload: any)
	local r = self.Remotes
	if r == nil then
		return
	end
	pcall(function()
		r.ProgressEvent:FireClient(player, kind, payload)
	end)
end

function ProgressService:_fireCore(player, e: any)
	if e.kind == "quest" then
		self:_fire(player, "Quest", { id = e.id, xp = e.xp, coins = e.coins, passXp = e.passXp or 0 })
	elseif e.kind == "questBonus" then
		self:_fire(player, "QuestBonus", { scope = e.scope, rewards = e.rewards })
	elseif e.kind == "level" then
		self:_fire(player, "Level", { level = e.level, rewards = e.rewards })
	elseif e.kind == "achievement" then
		self:_fire(player, "Achievement", { id = e.id, step = e.step, rewards = e.rewards })
	end
end

---------------------------------------------------------------------------
-- State and syncs
---------------------------------------------------------------------------

-- ProgressState (ARCHITECTURE 64) after Ensure. Pending counts are written first unless noFlush.
function ProgressService:_readState(player, noFlush: boolean?)
	if self:_readyProfile(player) == nil then
		return { ok = false, reason = self:_offReason(player) }
	end
	if noFlush ~= true then
		self:_flushPending(player, false)
	end
	local now = self:_now()
	local season = seasonAt(now)
	local boosted = self:_boosted(player)
	local out = nil
	local ok = self:_update(player, function(d)
		self.Core.Ensure(d, now)
		out = self.Core.State(d, season, now, { boost = boosted })
	end)
	if ok ~= true or out == nil then
		return { ok = false, reason = "DATA_OFF" }
	end
	local p = self:_readyProfile(player)
	if p ~= nil then
		self:_refreshAttrs(player, p.Data, season)
	end
	return out
end

function ProgressService:_sendSync(player)
	self._lastSync[player] = os.clock()
	local st = self:_readState(player, true)
	if st.ok == true and self.Remotes ~= nil then
		pcall(function()
			self.Remotes.ProgressSync:FireClient(player, st)
		end)
	end
end

-- One ProgressSync: at once in the lobby, at most one per tick (1 s) while the player is in a match.
function ProgressService:_requestSync(player)
	if player:GetAttribute(INMATCH_ATTR) == true then
		self._syncDue[player] = true
	else
		self:_sendSync(player)
	end
end

-- Runs fn after `delay` seconds unless the same key is asked again first (debounce per player).
function ProgressService:_debounced(player, key: string, delay: number, fn: () -> ())
	local map = self._debounce[player]
	if map == nil then
		map = {}
		self._debounce[player] = map
	end
	local token = (map[key] or 0) + 1
	map[key] = token
	task.delay(delay, function()
		local m = self._debounce[player]
		if m ~= nil and m[key] == token then
			m[key] = nil
			pcall(fn)
		end
	end)
end

function ProgressService:_syncRewards(player)
	self:_debounced(player, "rewards", REWARD_SYNC_DELAY, function()
		local reg = self.Registry or {}
		local cs = reg.CosmeticService
		if type(cs) == "table" and type(cs.SyncPlayer) == "function" then
			cs:SyncPlayer(player)
		end
		local shop = reg.ShopService
		if type(shop) == "table" and type(shop.SyncPlayer) == "function" then
			shop:SyncPlayer(player)
		end
	end)
end

function ProgressService:_syncShop(player)
	local shop = self:_shop()
	if type(shop) == "table" and type(shop.SyncPlayer) == "function" then
		pcall(function()
			shop:SyncPlayer(player)
		end)
	end
end

-- Background save two seconds after the last claim, purchase or chest.
function ProgressService:_scheduleSave(player)
	self:_debounced(player, "save", SAVE_DELAY, function()
		local ds = self:_ds()
		if ds ~= nil then
			ds:SaveNow(player)
		end
	end)
end

-- Announcements after a successful Update: Match, the core events in order, Tier, Bonus, then the sync.
-- quiet = true (profile being released): no events and no syncs.
function ProgressService:_afterWrite(player, season: number, res: any, matchInfo: any?, quiet: boolean)
	local p = self:_readyProfile(player)
	if p ~= nil then
		self:_refreshAttrs(player, p.Data, season)
	end
	if quiet then
		return
	end
	if matchInfo ~= nil then
		self:_fire(player, "Match", matchInfo)
	end
	for _, e in ipairs(res.events or {}) do
		self:_fireCore(player, e)
	end
	if res.before ~= res.after then
		self:_fire(player, "Tier", { tier = res.after, from = res.before })
	end
	if (res.bonus or 0) > 0 then
		self:_fire(player, "Bonus", { coins = res.bonus })
	end
	self:_syncRewards(player)
	self:_requestSync(player)
end

---------------------------------------------------------------------------
-- Statistics
---------------------------------------------------------------------------

-- Adds an amount to the player's pending counts (not yet in the profile).
function ProgressService:_countStat(player, stat: string, amount: number)
	local p = self._pending[player]
	if p == nil then
		p = { stats = {} }
		self._pending[player] = p
	end
	p.stats[stat] = (p.stats[stat] or 0) + amount
end

-- Whole pending amounts in ProgressConfig.Stats order: { { stat, n } }. Does not change the pending table.
function ProgressService:_pendingList(player)
	local out = {}
	local p = self._pending[player]
	if p == nil then
		return out
	end
	for _, stat in ipairs(STAT_ORDER) do
		local v = p.stats[stat]
		if v ~= nil and v >= 1 then
			table.insert(out, { stat = stat, n = math.floor(v) })
		end
	end
	return out
end

-- Removes the amounts that were written (the fractions stay pending).
function ProgressService:_consume(player, list)
	local p = self._pending[player]
	if p == nil then
		return
	end
	for _, item in ipairs(list) do
		local left = (p.stats[item.stat] or 0) - item.n
		p.stats[item.stat] = if left > 0 then left else nil
	end
	if next(p.stats) == nil then
		self._pending[player] = nil
	end
end

-- Writes the pending whole counts in ONE Update (quests, achievements, pass XP). Returns true when written.
function ProgressService:_flushPending(player, quiet: boolean): boolean
	local list = self:_pendingList(player)
	if #list == 0 or self:_readyProfile(player) == nil then
		return false
	end
	local now = self:_now()
	local season = seasonAt(now)
	local boosted = self:_boosted(player)
	local res = nil
	local wrote = self:_update(player, function(d)
		self.Core.Ensure(d, now)
		local events = {}
		for _, item in ipairs(list) do
			for _, e in ipairs(self.Core.AddStat(d, season, item.stat, item.n, now)) do
				table.insert(events, e)
			end
		end
		res = creditPass(self.Core, d, season, now, boosted, events, 0)
	end)
	if wrote ~= true or res == nil then
		return false
	end
	self:_consume(player, list)
	self:_afterWrite(player, season, res, nil, quiet == true)
	return true
end

---------------------------------------------------------------------------
-- Matches
---------------------------------------------------------------------------

local function cleanResult(payload: any): { [string]: any }
	local r = if type(payload) == "table" then payload else {}
	local function num(v: any): number
		return if isWhole(v) and v >= 0 then v else 0
	end
	return {
		placement = num(r.placement),
		total = num(r.total),
		eliminations = num(r.eliminations),
		survived = num(r.survived),
		victory = r.victory == true,
	}
end

-- Pending counts, the finished match and its pass XP in ONE Update. Returns the account XP of the match.
function ProgressService:_finishMatch(player, payload: any): number
	local profile = self:_readyProfile(player)
	if profile == nil then
		return 0
	end
	local result = cleanResult(payload)
	local now = self:_now()
	local season = seasonAt(now)
	local boosted = self:_boosted(player)
	local list = self:_pendingList(player)
	local fin = nil
	local res = nil
	local wrote = self:_update(player, function(d)
		self.Core.Ensure(d, now)
		local events = {}
		for _, item in ipairs(list) do
			for _, e in ipairs(self.Core.AddStat(d, season, item.stat, item.n, now)) do
				table.insert(events, e)
			end
		end
		fin = self.Core.FinishMatch(d, season, result, now)
		for _, e in ipairs(fin.events) do
			table.insert(events, e)
		end
		res = creditPass(self.Core, d, season, now, boosted, events, fin.xp)
	end)
	if wrote ~= true or res == nil or fin == nil then
		return 0
	end
	self:_consume(player, list)
	local matchInfo = nil
	if fin.xp > 0 then
		matchInfo = {
			xp = fin.xp,
			passXp = res.matchPx,
			lines = fin.lines,
			level = profile.Data.Progress.Level,
			boosted = boosted,
			finalWeek = BattlePassConfig.IsFinalWeek(now),
		}
	end
	self:_afterWrite(player, season, res, matchInfo, false)
	self:_submitBoards(player, profile, season)
	return fin.xp
end

function ProgressService:_onFinished(player, payload: any)
	self._done[player] = true
	self:_finishMatch(player, payload)
end

-- Leaderboard scores (read now, written on their own thread).
function ProgressService:_submitBoards(player, profile, season: number)
	local lb = if self.Registry then self.Registry.LeaderboardService else nil
	if type(lb) ~= "table" or type(lb.Submit) ~= "function" then
		return
	end
	pcall(function()
		lb:Submit(player, profile.Data, profile.SaveMode, season)
	end)
end

-- StatBus listener: counts only while the player is in a match and that match has not finished.
function ProgressService:_onStat(player, stat: any, amount: any)
	if player == nil or type(stat) ~= "string" or STAT_SET[stat] ~= true then
		return
	end
	if type(amount) ~= "number" or amount ~= amount or amount <= 0 or amount > MAX_REPORT then
		return
	end
	if player:GetAttribute(INMATCH_ATTR) ~= true or self._done[player] == true then
		return
	end
	self:_countStat(player, stat, amount)
end

---------------------------------------------------------------------------
-- Login and leave
---------------------------------------------------------------------------

-- ProfileReady: settles finished seasons once per profile (event Settled for season - 1 when something was paid).
function ProgressService:_onReady(player, profile: any)
	if type(profile) ~= "table" or profile.State ~= "ready" or type(profile.Data) ~= "table" then
		return
	end
	if self._readied[player] == profile then
		return
	end
	self._readied[player] = profile
	local now = self:_now()
	local season = seasonAt(now)
	local rewards = {}
	local wrote = self:_update(player, function(d)
		self.Core.Ensure(d, now)
		rewards = self.Core.Settle(d, now)
	end)
	if wrote ~= true then
		return
	end
	if #rewards > 0 then
		self:_fire(player, "Settled", { season = season - 1, rewards = rewards })
	end
	self:_afterWrite(player, season, { events = {}, before = 0, after = 0, bonus = 0 }, nil, false)
end

-- DataService.BeforeRelease: flush the counts into the profile (quiet), then submit the leaderboard scores.
function ProgressService:_onRelease(player, profile: any)
	if type(profile) ~= "table" or profile.State ~= "ready" then
		self._pending[player] = nil
		return
	end
	local ok, err = pcall(function()
		self:_flushPending(player, true)
	end)
	if not ok then
		warn("[PixelRoyale] ProgressService release flush: " .. tostring(err))
	end
	self._pending[player] = nil
	local now = self:_now()
	self:_submitBoards(player, profile, seasonAt(now))
end

-- Heartbeat once per second: clock changes, pending counts, throttled syncs.
function ProgressService:_tick()
	local now = self:_now()
	local key = tostring(ProgressConfig.DayOf(now)) .. "|" .. tostring(ProgressConfig.WeekOf(now)) .. "|" .. tostring(seasonAt(now))
	if key ~= self._clockKey then
		local first = self._clockKey == nil
		self._clockKey = key
		if not first then
			for _, player in ipairs(Players:GetPlayers()) do
				if self:_readyProfile(player) ~= nil then
					self:_sendSync(player)
				end
			end
		end
	end
	local flush = {}
	for player in pairs(self._pending) do
		table.insert(flush, player)
	end
	for _, player in ipairs(flush) do
		local ok, err = pcall(self._flushPending, self, player, false)
		if not ok then
			warn("[PixelRoyale] ProgressService flush: " .. tostring(err))
		end
	end
	local due = {}
	for player in pairs(self._syncDue) do
		table.insert(due, player)
	end
	for _, player in ipairs(due) do
		self._syncDue[player] = nil
		pcall(self._sendSync, self, player)
	end
end

-- Battle pass XP and tier of a receipt grant (ReceiptService._announce). info = ReceiptService info table.
function ProgressService:GrantReceipt(player, info: any)
	local profile = self:_readyProfile(player)
	if profile == nil then
		return
	end
	if type(info) ~= "table" then
		self:_requestSync(player)
		return
	end
	local now = self:_now()
	local season = seasonAt(now)
	local tier = passState(profile.Data, season)
	local n = if type(info.tiers) == "number" then info.tiers else 0
	if type(info.premium) == "number" then
		self:_fire(player, "Premium", { season = info.premium, tiers = n })
	end
	if n > 0 then
		self:_fire(player, "Tier", { tier = tier, from = math.max(1, tier - n) })
	end
	self:_refreshAttrs(player, profile.Data, season)
	self:_requestSync(player)
end

---------------------------------------------------------------------------
-- Remote handlers (each returns a table; arguments are checked before the rate limit)
---------------------------------------------------------------------------

function ProgressService:_hProgress(player, ...)
	if select("#", ...) ~= 0 then
		return { ok = false, reason = "BAD_REQUEST" }
	end
	if not self.Limiters.Progress:Check(player) then
		return { ok = false, reason = "RATE" }
	end
	local st = self:_readState(player)
	if st.ok ~= true then
		return { ok = false, reason = st.reason }
	end
	return { ok = true, state = st }
end

-- RequestPassClaim(track, tier) or RequestPassClaim("All").
function ProgressService:_hPassClaim(player, ...)
	local n = select("#", ...)
	local a, b = ...
	local all = false
	local track, tier = nil, nil
	if n == 1 and a == "All" then
		all = true
	elseif n == 2 and (a == "Free" or a == "Premium") and isWhole(b) and b >= 1 and b <= MAX_TIER then
		track, tier = a, b
	else
		return { ok = false, reason = "BAD_REQUEST" }
	end
	if not self.Limiters.Claim:Check(player) then
		return { ok = false, reason = "RATE" }
	end
	if self:_readyProfile(player) == nil then
		return { ok = false, reason = self:_offReason(player) }
	end
	local now = self:_now()
	local season = seasonAt(now)
	local granted = {}
	local ok = false
	local reason = nil
	local wrote = self:_update(player, function(d)
		self.Core.Ensure(d, now)
		if all then
			if BattlePassConfig.GetPass(season) == nil then
				reason = "NO_PASS"
				return
			end
			granted = self.Core.ClaimAll(d, season, now)
			ok = #granted > 0
			if not ok then
				reason = "NOTHING"
			end
		else
			-- A tier beyond the player's tier is LOCKED even when the track has no reward there (Core would say BAD_REQUEST).
			local rec = seasonRecord(d, season)
			local xpNow = if rec ~= nil and type(rec.XP) == "number" and rec.XP == rec.XP then rec.XP else 0
			if tier > BattlePassConfig.TierFor(xpNow) then
				ok, reason = false, "LOCKED"
				return
			end
			local g = nil
			ok, reason, g = self.Core.ClaimTier(d, season, track, tier, now)
			if g ~= nil then
				granted = { g }
			end
		end
	end)
	if wrote ~= true then
		return { ok = false, reason = "DATA_OFF" }
	end
	if ok ~= true then
		return { ok = false, reason = reason or "BAD_REQUEST", state = self:_readState(player, true) }
	end
	if #granted > 0 then
		self:_syncRewards(player)
		self:_scheduleSave(player)
	end
	self:_requestSync(player)
	return { ok = true, granted = granted, state = self:_readState(player, true) }
end

-- RequestPassBuy(kind, n, gems): kind "premium" (n = 1) or "tiers" (n = 1..25).
function ProgressService:_hPassBuy(player, ...)
	if select("#", ...) ~= 3 then
		return { ok = false, reason = "BAD_REQUEST" }
	end
	local kind, n, gems = ...
	if (kind ~= "premium" and kind ~= "tiers") or not isWhole(n) or not isWhole(gems) then
		return { ok = false, reason = "BAD_REQUEST" }
	end
	if not self.Limiters.Buy:Check(player) then
		return { ok = false, reason = "RATE" }
	end
	if self:_readyProfile(player) == nil then
		return { ok = false, reason = self:_offReason(player) }
	end
	local now = self:_now()
	local season = seasonAt(now)
	local ok = false
	local reason = nil
	local before, after = 0, 0
	local wrote = self:_update(player, function(d)
		self.Core.Ensure(d, now)
		before = passState(d, season)
		ok, reason = self.Core.BuyPass(d, season, kind, n, gems, now)
		after = passState(d, season)
	end)
	if wrote ~= true then
		return { ok = false, reason = "DATA_OFF" }
	end
	if ok ~= true then
		return { ok = false, reason = reason or "BAD_REQUEST", state = self:_readState(player, true) }
	end
	self:_fire(player, "Premium", { season = season, tiers = if kind == "tiers" then n else 0 })
	self:_afterWrite(player, season, { events = {}, before = before, after = after, bonus = 0 }, nil, false)
	self:_syncShop(player)
	self:_scheduleSave(player)
	return { ok = true, spent = gems, state = self:_readState(player, true) }
end

-- RequestChestOpen(chestId): the roll is the server's; a chest is only earned, never bought, and opening it adds no stat.
function ProgressService:_hChestOpen(player, ...)
	if select("#", ...) ~= 1 then
		return { ok = false, reason = "BAD_REQUEST" }
	end
	local chestId = ...
	if not shortText(chestId) or ProgressConfig.Chests[chestId] == nil then
		return { ok = false, reason = "BAD_REQUEST" }
	end
	if not self.Limiters.Chest:Check(player) then
		return { ok = false, reason = "RATE" }
	end
	if self:_readyProfile(player) == nil then
		return { ok = false, reason = self:_offReason(player) }
	end
	local now = self:_now()
	local season = seasonAt(now)
	local roll = self._rng:NextInteger(1, ProgressConfig.ChestWeight)
	local ok = false
	local reason = nil
	local granted = nil
	local wrote = self:_update(player, function(d)
		self.Core.Ensure(d, now)
		ok, reason, granted = self.Core.OpenChest(d, chestId, roll, now)
	end)
	if wrote ~= true then
		return { ok = false, reason = "DATA_OFF" }
	end
	if ok ~= true then
		return { ok = false, reason = reason or "BAD_REQUEST", state = self:_readState(player, true) }
	end
	self:_afterWrite(player, season, { events = {}, before = 0, after = 0, bonus = 0 }, nil, false)
	self:_scheduleSave(player)
	return { ok = true, granted = if granted ~= nil then { granted } else {}, state = self:_readState(player, true) }
end

---------------------------------------------------------------------------
-- Studio dev hooks (ServerStorage.PR_DevHooks)
---------------------------------------------------------------------------

function ProgressService:_bindDevHooks()
	local folder = devFolder()

	bindHook(folder, "Prog_State", function(userId: any): string
		local player = findPlayer(userId)
		if player == nil then
			return "{}"
		end
		local ok, text = pcall(function()
			return HttpService:JSONEncode(self:_readState(player))
		end)
		return if ok then text else "{}"
	end)

	-- Adds account XP and battle pass XP directly (no quest or match).
	bindHook(folder, "Prog_AddXP", function(userId: any, accountXp: any, passXp: any): boolean
		local player = findPlayer(userId)
		if player == nil or not isWhole(accountXp) or not isWhole(passXp) or accountXp < 0 or passXp < 0 then
			return false
		end
		local now = self:_now()
		local season = seasonAt(now)
		local res = nil
		local wrote = self:_update(player, function(d)
			self.Core.Ensure(d, now)
			local events = {}
			if accountXp > 0 then
				events = self.Core.AddAccountXP(d, accountXp, now)
			end
			local before = passState(d, season)
			local after, bonus = before, 0
			if passXp > 0 then
				local r = self.Core.AddPassXP(d, season, passXp, now)
				before, after, bonus = r.before, r.after, r.bonusCoins
			end
			res = { events = events, before = before, after = after, bonus = bonus }
		end)
		if wrote ~= true or res == nil then
			return false
		end
		self:_afterWrite(player, season, res, nil, false)
		return true
	end)

	-- Counts a stat at once (bypasses the InMatch gate) and writes it now: quests complete here.
	bindHook(folder, "Prog_Stat", function(userId: any, stat: any, n: any): boolean
		local player = findPlayer(userId)
		if player == nil or type(stat) ~= "string" or STAT_SET[stat] ~= true or not isWhole(n) or n < 1 or n > MAX_REPORT then
			return false
		end
		self:_countStat(player, stat, n)
		return self:_flushPending(player, false)
	end)

	-- Finishes a match with the JSON result { placement, total, eliminations, survived, victory }. Returns its account XP.
	bindHook(folder, "Prog_Finish", function(userId: any, resultJson: any): number
		local player = findPlayer(userId)
		if player == nil or type(resultJson) ~= "string" then
			return -1
		end
		local ok, result = pcall(function()
			return HttpService:JSONDecode(resultJson)
		end)
		if not ok or type(result) ~= "table" then
			return -1
		end
		return self:_finishMatch(player, result)
	end)

	-- Sets the battle pass XP of the running season (raises it through AddPassXP, lowers it directly). Returns the tier.
	bindHook(folder, "Prog_SetPassXP", function(userId: any, xp: any): number
		local player = findPlayer(userId)
		if player == nil or not isWhole(xp) or xp < 0 then
			return -1
		end
		local now = self:_now()
		local season = seasonAt(now)
		local res = nil
		local wrote = self:_update(player, function(d)
			self.Core.Ensure(d, now)
			local before = passState(d, season)
			local e = seasonRecord(d, season)
			local cur = if e ~= nil and type(e.XP) == "number" then e.XP else 0
			if xp > cur then
				self.Core.AddPassXP(d, season, xp - cur, now)
			elseif xp < cur and e ~= nil then
				e.XP = xp
			end
			local after = passState(d, season)
			res = { events = {}, before = before, after = after, bonus = 0 }
		end)
		if wrote ~= true or res == nil then
			return -1
		end
		self:_afterWrite(player, season, res, nil, false)
		local p = self:_readyProfile(player)
		if p == nil then
			return -1
		end
		return (passState(p.Data, season))
	end)

	-- Gives chests of one kind directly (Prog_Chest(userId, "Pixel", n)).
	bindHook(folder, "Prog_Chest", function(userId: any, chestId: any, n: any): boolean
		local player = findPlayer(userId)
		if player == nil or not shortText(chestId) or ProgressConfig.Chests[chestId] == nil or not isWhole(n) or n < 1 then
			return false
		end
		local now = self:_now()
		local season = seasonAt(now)
		local granted = nil
		local wrote = self:_update(player, function(d)
			self.Core.Ensure(d, now)
			granted = self.Core.ApplyReward(d, { kind = "chest", id = chestId, n = n }, { kind = "dev", id = "Prog_Chest", now = now })
		end)
		if wrote ~= true or granted == nil then
			return false
		end
		self:_afterWrite(player, season, { events = {}, before = 0, after = 0, bonus = 0 }, nil, false)
		self:_scheduleSave(player)
		return true
	end)

	-- Starts the profile's progress again (the owned cosmetics stay).
	bindHook(folder, "Prog_Reset", function(userId: any): boolean
		local player = findPlayer(userId)
		if player == nil then
			return false
		end
		local now = self:_now()
		local season = seasonAt(now)
		self._pending[player] = nil
		local wrote = self:_update(player, function(d)
			d.Progress = nil
			self.Core.Ensure(d, now)
		end)
		if wrote then
			self:_afterWrite(player, season, { events = {}, before = 0, after = 0, bonus = 0 }, nil, false)
		end
		return wrote
	end)
end

---------------------------------------------------------------------------
-- Start
---------------------------------------------------------------------------

function ProgressService:Start()
	local reg = self.Registry or {}
	self.Remotes = {
		ProgressSync = Net.Event("ProgressSync"),
		ProgressEvent = Net.Event("ProgressEvent"),
	}

	local StatBus = require(script.Parent.Parent:WaitForChild("StatBus", 10))
	StatBus.Listen(function(player, stat, amount)
		self:_onStat(player, stat, amount)
	end)

	local ds = reg.DataService
	if ds ~= nil then
		ds.ProfileReady:Connect(function(player, profile)
			local ok, err = pcall(self._onReady, self, player, profile)
			if not ok then
				warn("[PixelRoyale] ProgressService ready: " .. tostring(err))
			end
		end)
		ds.BeforeRelease:Connect(function(player, profile)
			local ok, err = pcall(self._onRelease, self, player, profile)
			if not ok then
				warn("[PixelRoyale] ProgressService release: " .. tostring(err))
			end
		end)
		for _, player in ipairs(Players:GetPlayers()) do
			local profile = ds:GetProfile(player)
			if profile ~= nil then
				task.spawn(function()
					pcall(self._onReady, self, player, profile)
				end)
			end
		end
	else
		warn("[PixelRoyale] ProgressService: DataService missing, progress stays off")
	end

	local mp = reg.MatchService
	if mp ~= nil and mp.PlayerFinished ~= nil then
		mp.PlayerFinished:Connect(function(player, payload)
			local ok, err = pcall(self._onFinished, self, player, payload)
			if not ok then
				warn("[PixelRoyale] ProgressService finish: " .. tostring(err))
			end
		end)
	end

	-- A new match clears the "finished" mark, so its counts are taken again.
	local function watch(player)
		player:GetAttributeChangedSignal(INMATCH_ATTR):Connect(function()
			if player:GetAttribute(INMATCH_ATTR) == true then
				self._done[player] = nil
			end
		end)
	end
	Players.PlayerAdded:Connect(watch)
	for _, player in ipairs(Players:GetPlayers()) do
		watch(player)
	end

	Players.PlayerRemoving:Connect(function(player)
		self._done[player] = nil
		self._readied[player] = nil
		self._syncDue[player] = nil
		self._lastSync[player] = nil
		self._debounce[player] = nil
		for _, limiter in pairs(self.Limiters) do
			limiter:Remove(player)
		end
		-- _pending is cleared by _onRelease (DataService.BeforeRelease), which runs before the profile is dropped.
	end)

	local handlers = {
		RequestProgress = "_hProgress",
		RequestPassClaim = "_hPassClaim",
		RequestPassBuy = "_hPassBuy",
		RequestChestOpen = "_hChestOpen",
	}
	for remote, method in pairs(handlers) do
		local fn = self[method]
		Net.Function(remote).OnServerInvoke = guarded(remote, function(player, ...)
			return fn(self, player, ...)
		end)
	end

	task.spawn(function()
		while true do
			task.wait(1)
			local ok, err = pcall(self._tick, self)
			if not ok then
				warn("[PixelRoyale] ProgressService tick: " .. tostring(err))
			end
		end
	end)

	if RunService:IsStudio() then
		self:_bindDevHooks()
	end
end

return ProgressService
