-- ShopController (client, Priority 46; ARCHITECTURE 54). The shop's view of the server's ShopState. The client never
-- decides ownership, prices, time or balances: it shows the last ShopState and asks the server for every change.
-- API: GetState(), GetStatus() ("loading" | "ready" | "failed"), GetReason(), Changed: Signal(state), IsOwned(id),
--      Now(), SecondsLeft(kind) ("daily" | "weekly" | "season"), ClaimSecondsLeft(kind), Buy(kind, id, currency, expectedPrice),
--      Claim(kind), PromptRobux(kind, key), GetRobuxPrice(kind, key) -> status, price?, Refresh().
-- Pure helpers (also used by the screen): FormatCountdown(seconds), Commas(n), PriceText(currency, amount).
-- Side effects only in Init/Start, so require is safe in Edit.
local MarketplaceService = game:GetService('MarketplaceService')
local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')

local Signal = require(ReplicatedStorage.PixelRoyale.Util.Signal)
local Net = require(ReplicatedStorage.PixelRoyale.Net)
local ShopConfig = require(ReplicatedStorage.PixelRoyale.Config.ShopConfig)

local ShopController = { Name = 'ShopController', Priority = 46 }

local DAY = 86400
local RETRY_TRIES = 3
local RETRY_GAP = 1.5
local ROBUX_RETRY = 30
local FUNCTIONS = { RequestShopData = true, RequestShopBuy = true, RequestShopClaim = true, RequestRobuxPrompt = true }
local CLAIM_KINDS = { Daily = true, Weekly = true, Welcome = true }
local TIMERS = { 'daily', 'weekly', 'season' }

---------------------------------------------------------------------------
-- Pure helpers
---------------------------------------------------------------------------

-- 9:12:44 under a day, 5D 14H from a day up (whole seconds, floored).
function ShopController.FormatCountdown(seconds: any): string
	local s = math.max(0, math.floor(tonumber(seconds) or 0))
	if s >= DAY then
		return string.format('%dD %dH', s // DAY, (s % DAY) // 3600)
	end
	return string.format('%d:%02d:%02d', s // 3600, (s % 3600) // 60, s % 60)
end

-- 1250 -> "1,250".
function ShopController.Commas(n: any): string
	local s = tostring(math.floor(tonumber(n) or 0))
	local out = s:reverse():gsub('(%d%d%d)', '%1,'):reverse()
	return (out:gsub('^,', ''))
end

function ShopController.PriceText(currency: any, amount: any): string
	return ShopController.Commas(amount) .. ' ' .. (currency == 'Gems' and 'GEMS' or 'COINS')
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------

function ShopController:Init(registry)
	self.Registry = registry
	self.Changed = Signal.new()
	self.GemsBought = Signal.new() -- Fire(gems, packKey) on the server's WalletEvent "GemsBought" only
	self.ProductBought = Signal.new() -- Fire(payload) on WalletEvent "ProductBought" (limited, starter, pass, tiers): { key, name, gems, items, premium, tiers, duplicate }
	self.State = nil
	self.Owned = {}
	self.Status = 'loading'
	self.Reason = nil
	self.ArrivedAt = 0
	self.Token = 0
	self.Busy = false
	self.Requesting = false
	self.RobuxCache = {}
	self.Started = false
	-- Test hooks (overridden only by tests): Resolve(name) -> remote, ClockFn() -> server time.
	self.Resolve = nil
	self.ClockFn = nil
end

function ShopController:_serverNow(): number
	if self.ClockFn then
		return self.ClockFn()
	end
	return workspace:GetServerTimeNow()
end

local function resolveRemote(name: string)
	local ok, obj = pcall(function()
		if FUNCTIONS[name] then
			return Net.Function(name)
		end
		return Net.Event(name)
	end)
	if ok then return obj end
	return nil
end

function ShopController:_remote(name: string)
	if self.Resolve then
		return self.Resolve(name)
	end
	return resolveRemote(name)
end

-- Calls a RemoteFunction; returns true and the answer table, or false.
function ShopController:_invoke(name: string, ...): (boolean, any)
	local fn = self:_remote(name)
	if not fn then return false, nil end
	local ok, res = pcall(fn.InvokeServer, fn, ...)
	if ok and type(res) == 'table' then return true, res end
	return false, nil
end

function ShopController:_scheduleRefresh()
	local token = self.Token
	local soonest = nil
	for _, kind in ipairs(TIMERS) do
		local left = self:SecondsLeft(kind)
		if soonest == nil or left < soonest then soonest = left end
	end
	if soonest == nil then return end
	-- Rotation changed: refresh 1 to 3 s after the countdown reaches zero.
	task.delay(soonest + 1 + math.random() * 2, function()
		if self.Token == token then self:Refresh() end
	end)
end

-- Applies a ShopState (RequestShopData reply, ShopSync, or the state inside a buy/claim answer).
function ShopController:_apply(state)
	if type(state) ~= 'table' then return end
	if state.ok == false then
		self.Reason = state.reason
		if state.reason == 'LOADING' then
			self.Status = 'loading'
		elseif state.reason == 'RATE' then
			-- keep the last good state and status
		else
			self.Status = 'failed'
			if state.reason == 'DATA_OFF' then self.State = nil end
		end
		self.Changed:Fire(self.State)
		return
	end
	local owned = {}
	if type(state.owned) == 'table' then
		for _, id in pairs(state.owned) do
			if type(id) == 'string' then owned[id] = true end
		end
	end
	self.Owned = owned
	self.State = state
	self.Status = 'ready'
	self.Reason = nil
	self.ArrivedAt = self:_serverNow()
	self.Token += 1
	self:_scheduleRefresh()
	self.Changed:Fire(state)
end

function ShopController:GetState()
	return self.State
end

function ShopController:GetStatus(): string
	return self.Status
end

function ShopController:GetReason()
	return self.Reason
end

function ShopController:IsOwned(itemId: any): boolean
	return type(itemId) == 'string' and self.Owned[itemId] == true
end

-- Shop clock (unix seconds): the server's state.now plus the time since it arrived.
function ShopController:Now(): number
	if self.State == nil then return 0 end
	return self.State.now + (self:_serverNow() - self.ArrivedAt)
end

-- Seconds until the daily / weekly / season window ends (0 without a state).
function ShopController:SecondsLeft(kind: string): number
	local st = self.State
	if st == nil or type(st.endsAt) ~= 'table' or type(st.endsAt[kind]) ~= 'number' then return 0 end
	return math.max(0, st.endsAt[kind] - self:Now())
end

function ShopController:ClaimSecondsLeft(kind: string): number
	local st = self.State
	local claim = st and st.claims and st.claims[kind]
	if type(claim) ~= 'table' or type(claim.nextAt) ~= 'number' then return 0 end
	return math.max(0, claim.nextAt - self:Now())
end

function ShopController:Refresh()
	if self.Requesting then return end
	self.Requesting = true
	task.spawn(function()
		local answered = false
		for attempt = 1, RETRY_TRIES do
			local ok, res = self:_invoke('RequestShopData')
			if ok then
				answered = true
				self:_apply(res)
				if res.ok ~= false or res.reason ~= 'LOADING' then break end
			end
			if attempt < RETRY_TRIES then task.wait(RETRY_GAP) end
		end
		if not answered and self.State == nil then
			self.Status = 'failed'
			self.Reason = 'BAD_REQUEST'
			self.Changed:Fire(nil)
		end
		self.Requesting = false
	end)
end

-- Buy: one request at a time. Returns the server's answer table (ok, reason, granted, state...).
function ShopController:Buy(kind: any, id: any, currency: any, expectedPrice: any)
	if self.Busy then return { ok = false, reason = 'BUSY' } end
	if (kind ~= 'item' and kind ~= 'bundle') or type(id) ~= 'string' or not (currency == 'Coins' or currency == 'Gems')
		or type(expectedPrice) ~= 'number' or expectedPrice <= 0 or expectedPrice ~= math.floor(expectedPrice) then
		return { ok = false, reason = 'BAD_REQUEST' }
	end
	self.Busy = true
	local ok, res = self:_invoke('RequestShopBuy', kind, id, currency, expectedPrice)
	self.Busy = false
	if not ok then return { ok = false, reason = 'BAD_REQUEST' } end
	if type(res.state) == 'table' then self:_apply(res.state) end
	return res
end

function ShopController:IsBusy(): boolean
	return self.Busy
end

-- Claim: one request at a time. kind = "Daily" | "Weekly" | "Welcome".
function ShopController:Claim(kind: any)
	if self.Busy then return { ok = false, reason = 'BUSY' } end
	if type(kind) ~= 'string' or not CLAIM_KINDS[kind] then
		return { ok = false, reason = 'BAD_REQUEST' }
	end
	self.Busy = true
	local ok, res = self:_invoke('RequestShopClaim', kind)
	self.Busy = false
	if not ok then return { ok = false, reason = 'BAD_REQUEST' } end
	if type(res.state) == 'table' then self:_apply(res.state) end
	return res
end

-- Opens the Roblox prompt for a gem pack ("pack"), a product ("product": limited, starter, pass, tiers) or a game pass ("pass").
-- The server decides what may be prompted.
function ShopController:PromptRobux(kind: any, key: any)
	if (kind ~= 'pack' and kind ~= 'product' and kind ~= 'pass') or type(key) ~= 'string' then
		return { ok = false, reason = 'BAD_REQUEST' }
	end
	local ok, res = self:_invoke('RequestRobuxPrompt', kind, key)
	if not ok then return { ok = false, reason = 'PROMPT_FAILED' } end
	return res
end

-- Live Robux price of a pack, a product or a game pass: "soon" (no product id yet), "loading", "failed" or ("price", n).
function ShopController:GetRobuxPrice(kind: any, key: any)
	local st = self.State
	if st == nil then return 'loading' end
	local productId, onSale = 0, false
	if kind == 'pack' then
		for _, p in ipairs(st.packs or {}) do
			if p.key == key then
				productId = p.productId
				onSale = p.onSale == true
			end
		end
	elseif kind == 'product' then
		for _, p in ipairs(st.products or {}) do
			if p.key == key then
				productId = p.productId
				onSale = p.onSale == true
			end
		end
	elseif kind == 'pass' then
		local entry = type(st.passes) == 'table' and st.passes[key] or nil
		if type(entry) == 'table' then
			productId = entry.passId
			onSale = entry.onSale == true
		elseif key == 'Vip' and type(st.vip) == 'table' then
			productId = st.vip.passId
			onSale = st.vip.onSale == true
		end
	end
	if not onSale or type(productId) ~= 'number' or productId <= 0 then return 'soon' end
	local cache = self.RobuxCache[productId]
	if cache == nil then
		cache = { status = 'loading' }
		self.RobuxCache[productId] = cache
		self:_fetchRobux(productId, kind == 'pass')
	elseif cache.status == 'failed' and self:_serverNow() >= (cache.retryAt or 0) then
		cache.status = 'loading'
		self:_fetchRobux(productId, kind == 'pass')
	end
	if cache.status == 'price' then return 'price', cache.price end
	return cache.status
end

function ShopController:_fetchRobux(productId: number, isPass: boolean)
	task.spawn(function()
		local ok, info = pcall(function()
			local infoType = isPass and Enum.InfoType.GamePass or Enum.InfoType.Product
			return MarketplaceService:GetProductInfoAsync(productId, infoType)
		end)
		local cache = self.RobuxCache[productId]
		if cache == nil then return end
		if ok and type(info) == 'table' and type(info.PriceInRobux) == 'number' then
			cache.status = 'price'
			cache.price = info.PriceInRobux
		else
			cache.status = 'failed'
			cache.retryAt = self:_serverNow() + ROBUX_RETRY
		end
		self.Changed:Fire(self.State)
	end)
end

function ShopController:Start()
	if self.Started then return end
	self.Started = true
	local player = Players.LocalPlayer
	if not player then return end
	task.spawn(function()
		local ev = self:_remote('ShopSync')
		if ev and ev.OnClientEvent then
			ev.OnClientEvent:Connect(function(state) self:_apply(state) end)
		end
	end)
	local function maybeRefresh()
		if player:GetAttribute('PR_ProfileReady') == true then self:Refresh() end
	end
	player:GetAttributeChangedSignal('PR_ProfileReady'):Connect(maybeRefresh)
	maybeRefresh()
	-- Balances move outside the shop (match rewards, receipts, dev grants): keep the shown wallet on the live Coins / Gems attributes.
	local function syncWallet()
		local st = self.State
		if st == nil or type(st.wallet) ~= 'table' then return end
		local coins, gems = player:GetAttribute('Coins'), player:GetAttribute('Gems')
		if type(coins) ~= 'number' or type(gems) ~= 'number' then return end
		if st.wallet.Coins == coins and st.wallet.Gems == gems then return end
		st.wallet.Coins = coins
		st.wallet.Gems = gems
		self.Changed:Fire(st)
	end
	player:GetAttributeChangedSignal('Coins'):Connect(syncWallet)
	player:GetAttributeChangedSignal('Gems'):Connect(syncWallet)

	-- Robux gem pack delivered (server event, after the receipt is saved): one gold toast, and the shop plays its gem burst.
	task.spawn(function()
		local ev = self:_remote('WalletEvent')
		if not (ev and ev.OnClientEvent) then return end
		ev.OnClientEvent:Connect(function(kind, payload)
			if kind == 'ProductBought' and type(payload) == 'table' then
				self.ProductBought:Fire(payload)
				return
			end
			if kind ~= 'GemsBought' or type(payload) ~= 'table' then return end
			local gems = tonumber(payload.gems)
			if gems == nil or gems <= 0 or gems ~= math.floor(gems) then return end
			local packKey = type(payload.packKey) == 'string' and payload.packKey or nil
			local okT, Toasts = pcall(function() return require(script.Parent.Parent.UI.Toasts) end)
			if okT and type(Toasts) == 'table' and type(Toasts.Show) == 'function' then
				pcall(Toasts.Show, Toasts, '+' .. ShopController.Commas(gems) .. ' ROYALE GEMS', 'gold', 2.5, 'UiPurchase')
			end
			self.GemsBought:Fire(gems, packKey)
		end)
	end)
end

return ShopController