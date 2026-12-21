-- ShopService (server, Priority 55): the item shop, free gift claims, Robux prompts and game passes.
-- Contract: ARCHITECTURE.md sections 49-52 and 65. The server decides rotation, prices, ownership and balances.
-- The decisions are pure functions that take a ctx table (ShopService._buy, _claim, _robux, _state), so they can be
-- tested in Edit without players. Every change is ONE DataService:Update; WalletCore is the only code that changes a
-- balance. Side effects live in Init/Start, so require() is safe in Edit mode.
-- Game passes: one record per pass key (ShopConfig.Passes). HasPass(player, key) is the ownership read for gameplay;
-- PR_Vip mirrors HasPass("Vip").
local AnalyticsService = game:GetService("AnalyticsService")
local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local shared = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
local ShopConfig = require(shared.Config.ShopConfig)
local CosmeticConfig = require(shared.Config.CosmeticConfig)
local EconomyConfig = require(shared.Config.EconomyConfig)
local BattlePassConfig = require(shared.Config.BattlePassConfig)
local Constants = require(shared.Constants)
local Net = require(shared.Net)
local RateLimiter = require(shared.Util.RateLimiter)

local ShopService = {
	Name = "ShopService",
	Priority = 55,
}

local DAY = 86400
local MAX_STRING = 64
local HISTORY_SHOWN = 20
local SAVE_DELAY = 2 -- seconds after the last shop change before the background save
local PASS_TRIES = 3
local PASS_RETRY_SECONDS = 30
local PASS_WAIT_MAX = 20 -- seconds a second caller waits for the check that is already running
local ENDING_MARGIN = 60 -- Robux products stop being offered this many seconds before their end
local MAX_TIER = BattlePassConfig.Tiers
local DEV_FOLDER_NAME = "PR_DevHooks"
local VIP_ATTR = (Constants.EconomyAttr and Constants.EconomyAttr.Vip) or "PR_Vip"
local CURRENCIES = { Coins = true, Gems = true }
local analyticsWarned = false

-- Asks Roblox whether the player owns a game pass. Tests replace this field with a fake answer.
function ShopService._ownsPass(player, passId)
	return MarketplaceService:UserOwnsGamePassAsync(player.UserId, passId)
end

---------------------------------------------------------------------------
-- Pure helpers (no instances, no side effects)
---------------------------------------------------------------------------

local function isWhole(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge and v % 1 == 0
end

local function validId(v: any): boolean
	return type(v) == "string" and #v >= 1 and #v <= MAX_STRING
end

local function numberOr(v: any): number
	if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
		return v
	end
	return 0
end

local function textOf(v: any): string
	if type(v) == "string" then
		return v
	end
	return ""
end

local function isPlayer(v: any): boolean
	return typeof(v) == "Instance" and v:IsA("Player")
end

-- { [itemId] = true } for every item the profile really owns (the owner's UNLOCK EVERYTHING switch is ignored).
local function ownedMap(data: any): { [string]: boolean }
	local out = {}
	local cos = type(data) == "table" and data.Cosmetics or nil
	local owned = type(cos) == "table" and cos.Owned or nil
	if type(owned) == "table" then
		for id, v in owned do
			if v == true then
				out[id] = true
			end
		end
	end
	return out
end

local function buyArgsOk(kind: any, id: any, currency: any, expectedPrice: any): boolean
	return (kind == "item" or kind == "bundle")
		and validId(id)
		and CURRENCIES[currency] == true
		and isWhole(expectedPrice)
		and expectedPrice >= 1
end

-- Gift amount for a claim: the VIP-style amount goes to the owners of the claim's pass (EconomyConfig.Claims[kind].pass).
-- owners = { [passKey] = true }.
local function claimAmount(spec: any, owners: any): number
	if spec.pass ~= nil and type(owners) == "table" and owners[spec.pass] == true then
		return spec.vipAmount
	end
	return spec.amount
end

-- Claim state for one free gift (ARCHITECTURE 50 ShopState.claims).
local function claimState(wallet: any, data: any, kind: string, now: number, owners: any)
	local spec = EconomyConfig.Claims[kind]
	local ready, nextAt = wallet.CanClaim(data, kind, now)
	local amount = claimAmount(spec, owners)
	if kind == "Welcome" then
		local claimed = type(data.Claims) == "table" and data.Claims.Welcome == true
		return { ready = ready == true, claimed = claimed, amount = amount, currency = spec.currency }
	end
	return { ready = ready == true, nextAt = numberOr(nextAt), amount = amount, currency = spec.currency }
end

-- Season index of a pass product (premium track or tiers), or nil.
local function productSeason(p: any): number?
	local g = p.grant
	if type(g) ~= "table" then
		return nil
	end
	if type(g.premium) == "number" then
		return g.premium
	end
	if type(g.tiers) == "table" then
		return g.tiers.season
	end
	return nil
end

-- Sale start and end of a product (unix seconds). 0 and 0 when the product has no end.
local function productSpan(p: any): (number, number)
	if p.kind == "limited" then
		local from, to = ShopConfig.Window(p)
		return from or 0, to or 0
	end
	local season = productSeason(p)
	if (p.kind == "pass" or p.kind == "tiers") and season ~= nil then
		local S = ShopConfig.Season
		local info = BattlePassConfig.SeasonAt((S.StartDay + (season - 1) * S.days) * DAY)
		return info.startsAt, info.endsAt
	end
	return 0, 0
end

-- Why a Robux product is refused by the calendar right now: "ENDED", "NOT_ON_SALE", or nil when it may be sold.
-- Limited bundles end at their window end; pass and tier products end with their season. Both stop 60 s before the end.
local function productTiming(p: any, now: number): string?
	if p.kind == "limited" then
		if not ShopConfig.InWindow(p, now) then
			local _, to = ShopConfig.Window(p)
			if to ~= nil and now >= to then
				return "ENDED"
			end
			return "NOT_ON_SALE"
		end
	elseif p.kind == "pass" or p.kind == "tiers" then
		local season = productSeason(p)
		if season == nil then
			return "NOT_ON_SALE"
		end
		local current = BattlePassConfig.SeasonAt(now).index
		if current > season then
			return "ENDED"
		end
		if current < season then
			return "NOT_ON_SALE"
		end
	end
	local _, ends = productSpan(p)
	if ends > 0 and now >= ends - ENDING_MARGIN then
		return "ENDED"
	end
	return nil
end

-- Season record of the profile's battle pass (data.Progress.Pass[season]) or nil.
local function seasonRecord(data: any, season: number): any?
	local progress = if type(data) == "table" then data.Progress else nil
	local passes = if type(progress) == "table" then progress.Pass else nil
	local rec = if type(passes) == "table" then passes[tostring(season)] else nil
	if type(rec) == "table" then
		return rec
	end
	return nil
end

local function premiumOwned(data: any, season: number): boolean
	local rec = seasonRecord(data, season)
	return rec ~= nil and rec.Premium == true
end

-- Tier (1..100) of the profile in a season. 0 when the profile has no record for it.
local function tierOf(data: any, season: number): number
	local rec = seasonRecord(data, season)
	if rec == nil then
		return 0
	end
	local tier = BattlePassConfig.TierFor(rec.XP)
	return tier
end

-- Whether a product's items (bundles) or premium track are all owned already. Tiers products are never "owned".
local function productOwned(p: any, data: any, owned: any): boolean
	local g = p.grant
	if type(g) ~= "table" then
		return false
	end
	if type(g.items) == "table" and #g.items > 0 then
		for _, id in g.items do
			if owned[id] ~= true then
				return false
			end
		end
		return true
	end
	if type(g.premium) == "number" then
		return premiumOwned(data, g.premium)
	end
	return false
end

---------------------------------------------------------------------------
-- Pure decisions. ctx = { data, ready, now, wallet, allow?() -> bool, update(fn) -> bool, passes?, saveMode? }
-- ctx.passes = { [passKey] = true } for the passes the player owns.
---------------------------------------------------------------------------

-- Buy decision (ARCHITECTURE 52), in this order: arguments, rate, profile loaded, profile ready, known id, on sale
-- now, not owned, price equal to what the player saw, then ONE update that calls WalletCore (which checks the balance).
-- Returns ok, reason, info = { granted = { ids }, spent = n, currency = c }.
function ShopService._buy(ctx: any, kind: any, id: any, currency: any, expectedPrice: any): (boolean, string?, any?)
	if not buyArgsOk(kind, id, currency, expectedPrice) then
		return false, "BAD_REQUEST"
	end
	if ctx.allow ~= nil and ctx.allow() ~= true then
		return false, "RATE"
	end
	if type(ctx.data) ~= "table" then
		return false, "LOADING"
	end
	if ctx.ready ~= true then
		return false, "DATA_OFF"
	end

	local now = ctx.now
	local rotation = ShopConfig.Rotation(now)
	local owned = ownedMap(ctx.data)
	local price = nil
	local missing = nil

	if kind == "item" then
		local item = CosmeticConfig.Get(id)
		local prices = ShopConfig.PriceOf(id)
		if item == nil or prices == nil then
			return false, "UNKNOWN_ITEM"
		end
		if ShopConfig.SectionOf(id, rotation) == nil then
			return false, "NOT_IN_SHOP"
		end
		if owned[id] == true then
			return false, "OWNED"
		end
		price = prices[currency]
		if expectedPrice ~= price then
			return false, "PRICE_CHANGED"
		end
		missing = { id }
	else
		if ShopConfig.GetBundle(id) == nil then
			return false, "UNKNOWN_ITEM"
		end
		if table.find(rotation.bundles, id) == nil then
			return false, "NOT_IN_SHOP"
		end
		local quote = ShopConfig.BundleQuote(id, owned)
		if quote == nil or quote.price == nil then
			return false, "OWNED"
		end
		price = quote.price[currency]
		if expectedPrice ~= price then
			return false, "PRICE_CHANGED"
		end
		missing = quote.missing
	end

	local wallet = ctx.wallet
	local ok = false
	local reason = nil
	local wrote = ctx.update(function(d)
		if kind == "item" then
			ok, reason = wallet.BuyItem(d, id, currency, price, now)
		else
			ok, reason = wallet.BuyBundle(d, id, missing, currency, price, now)
		end
	end)
	if wrote ~= true then
		return false, "DATA_OFF"
	end
	if ok ~= true then
		return false, reason or "BAD_REQUEST"
	end
	return true, nil, { granted = missing, spent = price, currency = currency }
end

-- Free gift claim. Returns ok, reason, info = { currency, amount }.
function ShopService._claim(ctx: any, kind: any): (boolean, string?, any?)
	if type(kind) ~= "string" or EconomyConfig.Claims[kind] == nil then
		return false, "BAD_REQUEST"
	end
	if ctx.allow ~= nil and ctx.allow() ~= true then
		return false, "RATE"
	end
	if type(ctx.data) ~= "table" then
		return false, "LOADING"
	end
	if ctx.ready ~= true then
		return false, "DATA_OFF"
	end
	local spec = EconomyConfig.Claims[kind]
	local now = ctx.now
	local wallet = ctx.wallet
	if wallet.CanClaim(ctx.data, kind, now) ~= true then
		return false, "ALREADY_CLAIMED"
	end
	local amount = claimAmount(spec, ctx.passes)
	local ok = false
	local reason = nil
	local wrote = ctx.update(function(d)
		ok, reason = wallet.Claim(d, kind, spec.currency, amount, now)
	end)
	if wrote ~= true then
		return false, "DATA_OFF"
	end
	if ok ~= true then
		return false, reason or "ALREADY_CLAIMED"
	end
	return true, nil, { currency = spec.currency, amount = amount }
end

-- Robux prompt decision (nothing is prompted here). kind "pack" (gem pack) | "product" (ShopConfig.Products) | "pass"
-- (game pass). Returns ok, reason, info = { kind = "product" | "pass", id = productId | passId, key = key }.
-- Refused with ENDED in the last 60 s of a limited bundle or a season, and after it. Refused with OWNED when the
-- player already has everything in the product (or the pass).
function ShopService._robux(ctx: any, kind: any, key: any): (boolean, string?, any?)
	if (kind ~= "pack" and kind ~= "product" and kind ~= "pass") or not validId(key) then
		return false, "BAD_REQUEST"
	end
	if ctx.allow ~= nil and ctx.allow() ~= true then
		return false, "RATE"
	end
	if type(ctx.data) ~= "table" then
		return false, "LOADING"
	end
	if ctx.ready ~= true or ctx.saveMode == "off" then
		return false, "DATA_OFF"
	end
	if type(ctx.now) ~= "number" then
		return false, "BAD_REQUEST"
	end
	local now = ctx.now
	local passes = if type(ctx.passes) == "table" then ctx.passes else {}

	if kind == "pack" then
		local pack = ShopConfig.GetPack(key)
		if pack == nil or not isWhole(pack.productId) or pack.productId <= 0 then
			return false, "NOT_ON_SALE"
		end
		return true, nil, { kind = "product", id = pack.productId, key = key }
	end

	if kind == "product" then
		local p = ShopConfig.GetProduct(key)
		if p == nil or p.kind == "gems" then
			return false, "NOT_ON_SALE"
		end
		if not isWhole(p.productId) or p.productId <= 0 then
			return false, "NOT_ON_SALE"
		end
		local timing = productTiming(p, now)
		if timing ~= nil then
			return false, timing
		end
		if productOwned(p, ctx.data, ownedMap(ctx.data)) then
			return false, "OWNED"
		end
		-- Every tier that is paid for must still be ahead (the screens hide the offer by the same rule).
		if type(p.grant) == "table" and p.grant.tiers ~= nil then
			local tier = tierOf(ctx.data, p.grant.tiers.season)
			if tier >= MAX_TIER then
				return false, "MAX_TIER"
			elseif tier + p.grant.tiers.n > MAX_TIER then
				return false, "TOO_MANY_TIERS"
			end
		end
		return true, nil, { kind = "product", id = p.productId, key = key }
	end

	local pass = ShopConfig.GetPass(key)
	if pass == nil or not isWhole(pass.passId) or pass.passId <= 0 then
		return false, "NOT_ON_SALE"
	end
	if passes[key] == true then
		return false, "OWNED"
	end
	return true, nil, { kind = "pass", id = pass.passId, key = key }
end

-- ShopState (ARCHITECTURE 50 and 65), JSON-safe.
-- ctx = { data, now, wallet, saveMode, passes = { [passKey] = { owned, known, onSale, passId } } }.
function ShopService._state(ctx: any): { [string]: any }
	local data = ctx.data
	local wallet = ctx.wallet
	local now = ctx.now
	local passCtx = if type(ctx.passes) == "table" then ctx.passes else {}
	local passes = {}
	local owners = {}
	for _, pass in ShopConfig.Passes do
		local s = passCtx[pass.key]
		if type(s) ~= "table" then
			s = {}
		end
		local onSale = isWhole(pass.passId) and pass.passId > 0
		local ownsIt = s.owned == true
		if ownsIt then
			owners[pass.key] = true
		end
		passes[pass.key] = {
			owned = ownsIt,
			known = s.known == true or not onSale,
			onSale = onSale,
			passId = if onSale then pass.passId else 0,
		}
	end
	local vip = passes[ShopConfig.Vip.key]
	local rotation = ShopConfig.Rotation(now)

	local owned = ownedMap(data)
	local ownedIds = {}
	for id in pairs(ShopConfig.Prices) do
		if owned[id] == true then
			table.insert(ownedIds, id)
		end
	end
	table.sort(ownedIds)

	local history = {}
	for _, h in ipairs(wallet.RecentHistory(data, HISTORY_SHOWN)) do
		table.insert(history, {
			t = numberOr(h.t),
			k = textOf(h.k),
			id = textOf(h.id),
			c = textOf(h.c),
			a = numberOr(h.a),
			b = numberOr(h.b),
		})
	end

	local packs = {}
	for _, p in ShopConfig.Packs do
		table.insert(packs, { key = p.key, productId = numberOr(p.productId), onSale = p.productId > 0 })
	end

	local products = {}
	for _, p in ShopConfig.Products do
		local startsAt, endsAt = productSpan(p)
		table.insert(products, {
			key = p.key,
			kind = p.kind,
			productId = numberOr(p.productId),
			onSale = isWhole(p.productId) and p.productId > 0 and productTiming(p, now) == nil,
			owned = productOwned(p, data, owned),
			startsAt = numberOr(startsAt),
			endsAt = numberOr(endsAt),
		})
	end

	return {
		ok = true,
		now = numberOr(now),
		key = rotation.key,
		season = { index = rotation.season, name = rotation.seasonName },
		featured = table.clone(rotation.featured),
		daily = table.clone(rotation.daily),
		seasonal = table.clone(rotation.seasonal),
		bundles = table.clone(rotation.bundles),
		endsAt = {
			daily = rotation.endsAt.daily,
			weekly = rotation.endsAt.weekly,
			season = rotation.endsAt.season,
		},
		owned = ownedIds,
		wallet = {
			Coins = wallet.Balance(data, "Coins"),
			Gems = wallet.Balance(data, "Gems"),
		},
		claims = {
			Daily = claimState(wallet, data, "Daily", now, owners),
			Weekly = claimState(wallet, data, "Weekly", now, owners),
			Welcome = claimState(wallet, data, "Welcome", now, owners),
		},
		vip = {
			owned = vip.owned == true,
			known = vip.known == true,
			onSale = vip.onSale == true,
			passId = numberOr(vip.passId),
		},
		passes = passes,
		products = products,
		packs = packs,
		history = history,
		saveMode = if type(ctx.saveMode) == "string" then ctx.saveMode else "off",
	}
end

---------------------------------------------------------------------------
-- Service
---------------------------------------------------------------------------

function ShopService:Init(registry)
	self.Registry = registry
	local dataFolder = script.Parent.Parent:WaitForChild("Data", 10)
	self._wallet = require(dataFolder:WaitForChild("WalletCore", 10))
	self._clockOffset = 0 -- Studio dev offset (Shop_SetClock)
	self._passes = {} -- Player -> { [passKey] = { owned, known, checkedAt } }
	self._passChecking = {} -- Player -> { [passKey] = true } while a game pass query is running
	self._passOverride = {} -- userId -> { [passKey] = true | false } (Studio dev hooks only)
	self._saveToken = {} -- Player -> latest debounce token
	self.Limiters = {
		Buy = RateLimiter.new(2, 4),
		Claim = RateLimiter.new(1, 2),
		Data = RateLimiter.new(2, 6),
		Prompt = RateLimiter.new(1, 2),
	}
end

function ShopService:_ds(): any
	return self.Registry and self.Registry.DataService
end

function ShopService:_profile(player: Player): any
	local ds = self:_ds()
	if ds == nil then
		return nil
	end
	return ds:GetProfile(player)
end

-- Shop clock: os.time() plus the Studio dev offset. Rotation always comes from here, never from the client.
function ShopService:_now(): number
	return os.time() + (self._clockOffset or 0)
end

-- The per-pass record of a player (created on demand).
function ShopService:_rec(player: Player, key: string): { [string]: any }
	local per = self._passes[player]
	if per == nil then
		per = {}
		self._passes[player] = per
	end
	local rec = per[key]
	if rec == nil then
		rec = {}
		per[key] = rec
	end
	return rec
end

-- Pass state as shown and used: a Studio override wins in every case, including when passId is 0.
-- passId 0 is never queried: known and not owned (unless overridden).
function ShopService:_passState(player: Player, key: string): { [string]: any }
	local pass = ShopConfig.GetPass(key)
	local passId = if pass then pass.passId else 0
	local onSale = isWhole(passId) and passId > 0
	local per = self._passes[player]
	local rec = if per then per[key] or {} else {}
	local owned = rec.owned == true
	local known = rec.known == true or not onSale
	local overrides = self._passOverride[player.UserId]
	local override = if overrides then overrides[key] else nil
	if override ~= nil then
		owned = override
		known = true
	end
	return { owned = owned, known = known, onSale = onSale, passId = if onSale then passId else 0 }
end

-- Whether the player owns a game pass (by key). Used by gameplay, CurrencyService and the claims.
function ShopService:HasPass(player: Player, key: string): boolean
	return self:_passState(player, key).owned == true
end

function ShopService:IsVip(player: Player): boolean
	return self:HasPass(player, ShopConfig.Vip.key)
end

-- { [passKey] = true } for every pass the player owns.
function ShopService:_ownedPassMap(player: Player): { [string]: boolean }
	local out = {}
	for _, pass in ShopConfig.Passes do
		if self:HasPass(player, pass.key) then
			out[pass.key] = true
		end
	end
	return out
end

-- { [passKey] = { owned, known, onSale, passId } } for every pass.
function ShopService:_passStates(player: Player): { [string]: any }
	local out = {}
	for _, pass in ShopConfig.Passes do
		out[pass.key] = self:_passState(player, pass.key)
	end
	return out
end

-- The PR_Vip attribute always mirrors HasPass("Vip") (override included).
function ShopService:_setPassAttr(player: Player)
	player:SetAttribute(VIP_ATTR, self:IsVip(player))
end

-- Asks Roblox whether the player owns one pass. One query at a time per player and pass: a second caller waits for the
-- running query. Ownership gained in this session (a purchase event) is never taken away by a late answer.
-- An error leaves known = false (never "not owned"). Returns true when ownership was gained by this answer.
function ShopService:_checkPass(player: Player, key: string): boolean
	local pass = ShopConfig.GetPass(key)
	if pass == nil or not isWhole(pass.passId) or pass.passId <= 0 then
		return false
	end
	local passId = pass.passId
	local checking = self._passChecking[player]
	if checking == nil then
		checking = {}
		self._passChecking[player] = checking
	end
	if checking[key] == true then
		local deadline = os.clock() + PASS_WAIT_MAX
		while checking[key] == true and os.clock() < deadline do
			task.wait(0.05)
		end
		return false
	end
	checking[key] = true
	local answered = false
	local owned = false
	for attempt = 1, PASS_TRIES do
		local ok, res = pcall(self._ownsPass, player, passId)
		if ok and type(res) == "boolean" then
			answered = true
			owned = res
			break
		end
		if attempt < PASS_TRIES then
			task.wait(0.5 * attempt)
		end
	end
	checking[key] = nil
	if player.Parent ~= Players then
		return false
	end
	local rec = self:_rec(player, key)
	rec.checkedAt = os.clock()
	local gained = false
	if answered then
		rec.known = true
		if owned and rec.owned ~= true then
			rec.owned = true
			gained = true
		elseif rec.owned ~= true then
			rec.owned = false
		end
	else
		rec.known = false
		warn("[PixelRoyale] ShopService: could not check the " .. key .. " pass for " .. tostring(player.UserId))
	end
	self:_setPassAttr(player)
	return gained
end

-- Checks every pass (unknown ones are asked again), then grants what is owned.
function ShopService:_refreshPasses(player: Player)
	for _, pass in ShopConfig.Passes do
		if player.Parent ~= Players then
			return
		end
		self:_checkPass(player, pass.key)
	end
	self:_applyPasses(player)
end

-- Sends a PassBought notice to the buyer (after the grant).
function ShopService:_firePass(player: Player, key: string, info: any)
	local pass = ShopConfig.GetPass(key)
	local items = {}
	if type(info) == "table" and type(info.items) == "table" then
		for _, id in info.items do
			if type(id) == "string" then
				table.insert(items, id)
			end
		end
	end
	local payload = {
		key = key,
		name = if pass then pass.name else key,
		gems = numberOr(if type(info) == "table" then info.gems else nil),
		items = items,
	}
	if self.Remotes ~= nil then
		pcall(function()
			self.Remotes.WalletEvent:FireClient(player, "PassBought", payload)
		end)
	end
end

-- Grants every owned pass in ONE profile update (WalletCore.ApplyPass, idempotent). Needs a ready profile: without one
-- nothing is granted here, and the ProfileReady path grants it later. Returns true when something was granted.
function ShopService:_applyPasses(player: Player): boolean
	local ds = self:_ds()
	local profile = self:_profile(player)
	local owned = {}
	for _, pass in ShopConfig.Passes do
		if self:HasPass(player, pass.key) then
			table.insert(owned, pass.key)
		end
	end
	local granted = {}
	local apply = if self._wallet then self._wallet.ApplyPass else nil
	if ds ~= nil and profile ~= nil and profile.State == "ready" and type(profile.Data) == "table" and #owned > 0 and type(apply) == "function" then
		local now = self:_now()
		local wrote = ds:Update(player, function(d)
			for _, key in owned do
				local ok, info = pcall(apply, d, key, now)
				if ok and type(info) == "table" then
					table.insert(granted, { key = key, info = info })
				end
			end
		end)
		if wrote ~= true then
			granted = {}
		end
	end
	if #granted > 0 then
		for _, g in granted do
			self:_firePass(player, g.key, g.info)
		end
		self:_afterChange(player)
		return true
	end
	self:SyncPlayer(player)
	return false
end

-- Purchase event from Roblox (PromptGamePassPurchaseFinished): ownership is set now and never taken back.
function ShopService:_onPassPurchased(player: Player, passId: any, wasPurchased: any)
	if wasPurchased ~= true then
		return
	end
	local pass = ShopConfig.PassForId(passId)
	if pass == nil or typeof(player) ~= "Instance" or player.Parent ~= Players then
		return
	end
	local rec = self:_rec(player, pass.key)
	rec.owned = true
	rec.known = true
	rec.checkedAt = os.clock()
	self:_setPassAttr(player)
	self:_applyPasses(player)
end

function ShopService:BuildState(player: Player): { [string]: any }
	local profile = self:_profile(player)
	if profile == nil then
		return { ok = false, reason = "LOADING" }
	end
	if profile.State ~= "ready" or type(profile.Data) ~= "table" then
		return { ok = false, reason = "DATA_OFF" }
	end
	return ShopService._state({
		data = profile.Data,
		now = self:_now(),
		wallet = self._wallet,
		saveMode = profile.SaveMode,
		passes = self:_passStates(player),
	})
end

function ShopService:_stateOrNil(player: Player): { [string]: any }?
	local state = self:BuildState(player)
	if state.ok == true then
		return state
	end
	return nil
end

-- Sends ShopSync (the full state) to one player when their profile is ready.
function ShopService:SyncPlayer(player: Player)
	if not isPlayer(player) or player.Parent ~= Players then
		return
	end
	local state = self:BuildState(player)
	if state.ok == true then
		self.Remotes.ShopSync:FireClient(player, state)
	end
end

-- Background save, one per player, two seconds after the last change (debounced).
function ShopService:_scheduleSave(player: Player)
	local token = (self._saveToken[player] or 0) + 1
	self._saveToken[player] = token
	task.delay(SAVE_DELAY, function()
		if self._saveToken[player] ~= token then
			return
		end
		self._saveToken[player] = nil
		local ds = self:_ds()
		if ds ~= nil then
			pcall(ds.SaveNow, ds, player)
		end
	end)
end

function ShopService:_afterChange(player: Player)
	local cs = self.Registry and self.Registry.CosmeticService
	if cs ~= nil and cs.SyncPlayer ~= nil then
		pcall(cs.SyncPlayer, cs, player)
	end
	self:SyncPlayer(player)
	self:_scheduleSave(player)
end

-- Economy analytics, outside Studio only. flow = "Sink" | "Source"; txType = a AnalyticsEconomyTransactionType name.
-- An error never affects the purchase; it is warned once per server.
function ShopService:_logEconomy(player: Player, flow: string, currency: string, amount: number, sku: string, txType: string)
	if RunService:IsStudio() then
		return
	end
	local ok, err = pcall(function()
		local profile = self:_profile(player)
		if profile == nil or type(profile.Data) ~= "table" then
			return
		end
		local balance = self._wallet.Balance(profile.Data, currency)
		AnalyticsService:LogEconomyEvent(
			player,
			Enum.AnalyticsEconomyFlowType[flow],
			currency,
			amount,
			balance,
			Enum.AnalyticsEconomyTransactionType[txType].Name,
			sku
		)
	end)
	if not ok and not analyticsWarned then
		analyticsWarned = true
		warn("[PixelRoyale] ShopService analytics: " .. tostring(err))
	end
end

-- Each function below turns one remote call into a table. The context is built from the live profile.
function ShopService:_handleData(player: Player): { [string]: any }
	if self.Limiters.Data:Check(player) ~= true then
		return { ok = false, reason = "RATE" }
	end
	for _, pass in ShopConfig.Passes do
		local st = self:_passState(player, pass.key)
		local per = self._passes[player]
		local rec = if per then per[pass.key] else nil
		if st.onSale and st.known ~= true and rec ~= nil and os.clock() - (rec.checkedAt or 0) >= PASS_RETRY_SECONDS then
			task.spawn(function()
				self:_refreshPasses(player)
			end)
			break
		end
	end
	return self:BuildState(player)
end

function ShopService:_handleBuy(player: Player, kind: any, id: any, currency: any, expectedPrice: any): { [string]: any }
	local ds = self:_ds()
	local profile = self:_profile(player)
	local ctx = {
		data = if profile then profile.Data else nil,
		ready = profile ~= nil and profile.State == "ready",
		now = self:_now(),
		wallet = self._wallet,
		allow = function(): boolean
			return self.Limiters.Buy:Check(player)
		end,
		update = function(fn): boolean
			return ds ~= nil and ds:Update(player, fn) == true
		end,
	}
	local ok, reason, info = ShopService._buy(ctx, kind, id, currency, expectedPrice)
	if not ok then
		return { ok = false, reason = reason, state = self:_stateOrNil(player) }
	end
	self:_afterChange(player)
	self:_logEconomy(player, "Sink", currency, info.spent, id, "Shop")
	return {
		ok = true,
		granted = info.granted,
		spent = info.spent,
		currency = currency,
		state = self:BuildState(player),
	}
end

function ShopService:_handleClaim(player: Player, kind: any): { [string]: any }
	-- A pass the claim depends on that is not known yet is checked first (this yields), so the bigger gift is not lost.
	local spec = if type(kind) == "string" then EconomyConfig.Claims[kind] else nil
	if spec ~= nil and spec.pass ~= nil and self:_passState(player, spec.pass).known ~= true then
		if self:_checkPass(player, spec.pass) then
			self:_applyPasses(player)
		end
	end
	-- Nothing below yields before the update: profile, context and write are read together.
	local ds = self:_ds()
	local profile = self:_profile(player)
	local ctx = {
		data = if profile then profile.Data else nil,
		ready = profile ~= nil and profile.State == "ready",
		now = self:_now(),
		wallet = self._wallet,
		passes = self:_ownedPassMap(player),
		allow = function(): boolean
			return self.Limiters.Claim:Check(player)
		end,
		update = function(fn): boolean
			return ds ~= nil and ds:Update(player, fn) == true
		end,
	}
	local ok, reason, info = ShopService._claim(ctx, kind)
	if not ok then
		return { ok = false, reason = reason, state = self:_stateOrNil(player) }
	end
	self:_afterChange(player)
	self:_logEconomy(player, "Source", info.currency, info.amount, kind, "TimedReward")
	return { ok = true, currency = info.currency, amount = info.amount, state = self:BuildState(player) }
end

function ShopService:_handleRobux(player: Player, kind: any, key: any): { [string]: any }
	local profile = self:_profile(player)
	local ctx = {
		data = if profile then profile.Data else nil,
		ready = profile ~= nil and profile.State == "ready",
		saveMode = if profile then profile.SaveMode else nil,
		now = self:_now(),
		passes = self:_ownedPassMap(player),
		allow = function(): boolean
			return self.Limiters.Prompt:Check(player)
		end,
	}
	local ok, reason, info = ShopService._robux(ctx, kind, key)
	if not ok then
		return { ok = false, reason = reason }
	end
	local prompted = pcall(function()
		if info.kind == "product" then
			MarketplaceService:PromptProductPurchase(player, info.id)
		else
			MarketplaceService:PromptGamePassPurchase(player, info.id)
		end
	end)
	if not prompted then
		return { ok = false, reason = "PROMPT_FAILED" }
	end
	return { ok = true }
end

-- Remote handlers never throw to the client: any error becomes BAD_REQUEST and a server warning.
local function guarded(name: string, fn: (Player, ...any) -> any)
	return function(player, ...)
		local ok, result = pcall(fn, player, ...)
		if ok and type(result) == "table" then
			return result
		end
		warn("[PixelRoyale] ShopService " .. name .. " failed: " .. tostring(result))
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

-- Studio override of one pass for one userId (nil = back to the real answer). Turning a pass on grants it at once.
function ShopService:_setOverride(userId: number, key: string, value: boolean?)
	local overrides = self._passOverride[userId]
	if value == nil then
		if overrides ~= nil then
			overrides[key] = nil
		end
	else
		if overrides == nil then
			overrides = {}
			self._passOverride[userId] = overrides
		end
		overrides[key] = value
	end
	local player = Players:GetPlayerByUserId(userId)
	if player then
		self:_setPassAttr(player)
		if value == true then
			self:_applyPasses(player)
		else
			self:SyncPlayer(player)
		end
	end
end

function ShopService:_bindDevHooks()
	local folder = devFolder()
	bindHook(folder, "Shop_SetClock", function(offset: any): boolean
		if type(offset) ~= "number" or offset ~= offset or math.abs(offset) > 1e10 then
			return false
		end
		self._clockOffset = offset
		return true
	end)
	bindHook(folder, "Shop_SetVip", function(userId: any, value: any): boolean
		if not isWhole(userId) or (value ~= nil and type(value) ~= "boolean") then
			return false
		end
		self:_setOverride(userId, ShopConfig.Vip.key, value)
		return true
	end)
	bindHook(folder, "Shop_SetPass", function(userId: any, key: any, value: any): boolean
		if not isWhole(userId) or type(key) ~= "string" or ShopConfig.GetPass(key) == nil then
			return false
		end
		if value ~= nil and type(value) ~= "boolean" then
			return false
		end
		self:_setOverride(userId, key, value)
		return true
	end)
	bindHook(folder, "Shop_State", function(userId: any): string
		local player = if isWhole(userId) then Players:GetPlayerByUserId(userId) else nil
		local state = if player then self:BuildState(player) else { ok = false, reason = "NO_PLAYER" }
		local ok, text = pcall(function()
			return HttpService:JSONEncode(state)
		end)
		return if ok then text else "{}"
	end)
end

function ShopService:Start()
	self.Remotes = {
		ShopSync = Net.Event("ShopSync"),
		WalletEvent = Net.Event("WalletEvent"),
	}

	for _, problem in ShopConfig.Validate() do
		warn("[PixelRoyale] ShopConfig: " .. problem)
	end
	for _, pack in ShopConfig.Packs do
		assert(type(pack.key) == "string" and type(pack.gems) == "number" and pack.gems > 0, "[PixelRoyale] ShopService: a gem pack needs a key and gems")
	end

	local ds = self:_ds()
	if ds ~= nil then
		ds.ProfileReady:Connect(function(player, _profile)
			task.spawn(function()
				self:_refreshPasses(player)
			end)
		end)
		for _, player in Players:GetPlayers() do
			if ds:GetProfile(player) ~= nil then
				task.spawn(function()
					self:_refreshPasses(player)
				end)
			end
		end
	else
		warn("[PixelRoyale] ShopService: DataService missing, the shop stays on LOADING")
	end

	MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, passId, wasPurchased)
		self:_onPassPurchased(player, passId, wasPurchased)
	end)

	Players.PlayerRemoving:Connect(function(player)
		for _, limiter in pairs(self.Limiters) do
			limiter:Remove(player)
		end
		self._passes[player] = nil
		self._passChecking[player] = nil
		self._saveToken[player] = nil
	end)

	Net.Function("RequestShopData").OnServerInvoke = guarded("RequestShopData", function(player, ...)
		if not isPlayer(player) or select("#", ...) ~= 0 then
			return { ok = false, reason = "BAD_REQUEST" }
		end
		return self:_handleData(player)
	end)

	Net.Function("RequestShopBuy").OnServerInvoke = guarded("RequestShopBuy", function(player, ...)
		if not isPlayer(player) or select("#", ...) ~= 4 then
			return { ok = false, reason = "BAD_REQUEST" }
		end
		local kind, id, currency, expectedPrice = ...
		return self:_handleBuy(player, kind, id, currency, expectedPrice)
	end)

	Net.Function("RequestShopClaim").OnServerInvoke = guarded("RequestShopClaim", function(player, ...)
		if not isPlayer(player) or select("#", ...) ~= 1 then
			return { ok = false, reason = "BAD_REQUEST" }
		end
		local kind = ...
		return self:_handleClaim(player, kind)
	end)

	Net.Function("RequestRobuxPrompt").OnServerInvoke = guarded("RequestRobuxPrompt", function(player, ...)
		if not isPlayer(player) or select("#", ...) ~= 2 then
			return { ok = false, reason = "BAD_REQUEST" }
		end
		local kind, key = ...
		return self:_handleRobux(player, kind, key)
	end)

	-- Rotation change: push a fresh ShopSync to everyone once the schedule moves on.
	task.spawn(function()
		local last = ShopConfig.Rotation(self:_now()).key
		while true do
			task.wait(1)
			local key = ShopConfig.Rotation(self:_now()).key
			if key ~= last then
				last = key
				for _, player in Players:GetPlayers() do
					pcall(self.SyncPlayer, self, player)
				end
			end
		end
	end)

	if RunService:IsStudio() then
		self:_bindDevHooks()
	end
end

return ShopService
