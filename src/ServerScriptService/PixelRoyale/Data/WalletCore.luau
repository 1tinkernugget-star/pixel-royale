-- WalletCore (ARCHITECTURE section 51): the ONLY code that changes a profile's balances, purchase ownership and claim days.
-- Pure: no services, no yields, no global state; it reads only EconomyConfig, ShopConfig and CosmeticConfig.
-- Every public call checks its arguments and the current state BEFORE it writes, so a refused call leaves data untouched.
-- Amounts are whole numbers from 1 to MAX_AMOUNT. Ensure is the only function that repairs stored values.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local shared = ReplicatedStorage:WaitForChild("PixelRoyale")
local EconomyConfig = require(shared:WaitForChild("Config"):WaitForChild("EconomyConfig"))
local ShopConfig = require(shared:WaitForChild("Config"):WaitForChild("ShopConfig"))
local CosmeticConfig = require(shared:WaitForChild("Config"):WaitForChild("CosmeticConfig"))

local DAY = 86400
local MAX_AMOUNT = 1e12
local MAX_ID = 64
local MAX_PURCHASE_ID = 128

local WalletCore = {}
WalletCore.MAX_AMOUNT = MAX_AMOUNT

local function finite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- Amount rule: whole, finite, 1 .. MAX_AMOUNT.
local function whole(v: any): boolean
	return finite(v) and v >= 1 and v % 1 == 0 and v <= MAX_AMOUNT
end

-- Stored number, repaired: broken or negative -> 0, fractions floored.
local function stored(v: any): number
	if not finite(v) or v < 0 then
		return 0
	end
	return math.floor(v)
end

local function validText(v: any, max: number): boolean
	return type(v) == "string" and #v >= 1 and #v <= max
end

local function currencyOk(c: any): boolean
	return type(c) == "string" and EconomyConfig.Currencies[c] ~= nil
end

local function isString(v: any): boolean
	return type(v) == "string"
end

local function isTable(v: any): boolean
	return type(v) == "table"
end

-- Copy of the array entries that pass check (keeps order). Non-table input gives an empty array.
local function keepArray(list: any, check: (any) -> boolean): { any }
	local out = {}
	if type(list) == "table" then
		for i = 1, #list do
			local v = list[i]
			if check(v) then
				table.insert(out, v)
			end
		end
	end
	return out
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

-- Optional arguments of Grant / Spend. nil table on bad types (the call is refused).
local function readOpts(opts: any): any
	if opts == nil then
		return { kind = nil, id = nil, now = os.time(), paid = false, history = true }
	end
	if type(opts) ~= "table" then
		return nil
	end
	local kind, id, now, paid, history = opts.kind, opts.id, opts.now, opts.paid, opts.history
	if kind ~= nil and not validText(kind, 32) then
		return nil
	end
	if id ~= nil and not validText(id, MAX_ID) then
		return nil
	end
	if now ~= nil and not finite(now) then
		return nil
	end
	if paid ~= nil and type(paid) ~= "boolean" then
		return nil
	end
	if history ~= nil and type(history) ~= "boolean" then
		return nil
	end
	return { kind = kind, id = id, now = now or os.time(), paid = paid == true, history = history ~= false }
end

local function newWallet(): { [string]: any }
	return { Coins = 0, GemsPaid = 0, GemsFree = 0, CoinsEarned = 0, Receipts = {}, Purchases = {}, History = {} }
end

-- Repairs data.Wallet and data.Claims in place: adds missing fields, fixes broken values, never removes a field.
local function ensure(data: any): { [string]: any }
	if type(data.Wallet) ~= "table" then
		data.Wallet = {}
	end
	local w = data.Wallet
	w.Coins = math.min(stored(w.Coins), EconomyConfig.MaxBalance)
	w.GemsPaid = stored(w.GemsPaid)
	w.GemsFree = math.min(stored(w.GemsFree), EconomyConfig.MaxBalance)
	w.CoinsEarned = stored(w.CoinsEarned)
	w.Receipts = keepArray(w.Receipts, isString)
	w.Purchases = keepArray(w.Purchases, isTable)
	w.History = keepArray(w.History, isTable)
	if type(data.Claims) ~= "table" then
		data.Claims = {}
	end
	local c = data.Claims
	c.DailyDay = stored(c.DailyDay)
	c.WeeklyWeek = stored(c.WeeklyWeek)
	c.Welcome = c.Welcome == true
	return w
end

-- Read-only wallet access: nil when missing.
local function readWallet(data: any): any
	if type(data) ~= "table" or type(data.Wallet) ~= "table" then
		return nil
	end
	return data.Wallet
end

local function readClaims(data: any): any
	if type(data) ~= "table" or type(data.Claims) ~= "table" then
		return {}
	end
	return data.Claims
end

-- Balance exactly as ensure would leave it (read-only).
local function balanceOf(w: any, currency: string): number
	if type(w) ~= "table" then
		return 0
	end
	if currency == "Coins" then
		return math.min(stored(w.Coins), EconomyConfig.MaxBalance)
	end
	return math.min(stored(w.GemsFree), EconomyConfig.MaxBalance) + stored(w.GemsPaid)
end

local function canPay(data: any, currency: string, amount: number): (boolean, string?)
	if balanceOf(readWallet(data), currency) >= amount then
		return true, nil
	end
	if currency == "Coins" then
		return false, "NOT_ENOUGH_COINS"
	end
	return false, "NOT_ENOUGH_GEMS"
end

-- Takes amount from an ensured wallet. Gems: free first, then paid. Returns the paid units used.
-- Callers check canPay first, so this never goes negative.
local function takePay(w: any, currency: string, amount: number): number
	if currency == "Coins" then
		w.Coins -= amount
		return 0
	end
	local fromFree = math.min(w.GemsFree, amount)
	w.GemsFree -= fromFree
	local fromPaid = amount - fromFree
	w.GemsPaid -= fromPaid
	return fromPaid
end

-- Appends a history entry (oldest first in storage) and keeps HistoryMax.
-- Entry: { t, k, id, c, a (signed), b (balance after), p (paid units, only when > 0) }.
local function pushHistory(w: any, t: number, kind: string, id: any, currency: string, delta: number, after: number, paidUnits: number?)
	local entry = { t = t, k = kind, id = id, c = currency, a = delta, b = after }
	if paidUnits ~= nil and paidUnits > 0 then
		entry.p = paidUnits
	end
	table.insert(w.History, entry)
	while #w.History > EconomyConfig.HistoryMax do
		table.remove(w.History, 1)
	end
end

local function ownedRaw(data: any, itemId: string): boolean
	local cos = if type(data) == "table" then data.Cosmetics else nil
	local owned = if type(cos) == "table" then cos.Owned else nil
	return type(owned) == "table" and owned[itemId] == true
end

-- Ensures data.Cosmetics.Owned exists and returns it. Only called after every check has passed.
local function ensureOwned(data: any): { [string]: boolean }
	if type(data.Cosmetics) ~= "table" then
		data.Cosmetics = {}
	end
	if type(data.Cosmetics.Owned) ~= "table" then
		data.Cosmetics.Owned = {}
	end
	return data.Cosmetics.Owned
end

local function hasReceipt(data: any, purchaseId: string): boolean
	local w = readWallet(data)
	if w == nil or type(w.Receipts) ~= "table" then
		return false
	end
	for i = 1, #w.Receipts do
		if w.Receipts[i] == purchaseId then
			return true
		end
	end
	return false
end

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------

-- Repairs and returns data.Wallet (creates data.Claims too). With nil or a non-table it returns a fresh wallet
-- that is not attached to anything.
function WalletCore.Ensure(data: any): { [string]: any }
	if type(data) ~= "table" then
		return newWallet()
	end
	return ensure(data)
end

-- Gems = GemsPaid + GemsFree. Coins: Coins. Unknown currency or bad data: 0. Read-only.
function WalletCore.Balance(data: any, currency: any): number
	if not currencyOk(currency) then
		return 0
	end
	return balanceOf(readWallet(data), currency)
end

-- Adds an amount. Coins and free gems stop at MaxBalance (the rest is lost, not an error). Paid gems (opts.paid) are
-- added in full. Returns ok, reason, granted. opts = { kind, id, now, paid, history (default true) }.
function WalletCore.Grant(data: any, currency: any, amount: any, opts: any): (boolean, string?, number)
	local o = readOpts(opts)
	if type(data) ~= "table" or not currencyOk(currency) or not whole(amount) or o == nil then
		return false, "BAD_REQUEST", 0
	end
	if o.paid and currency ~= "Gems" then
		return false, "BAD_REQUEST", 0
	end
	local w = ensure(data)
	local granted = 0
	local paidUnits = nil
	if currency == "Coins" then
		granted = math.min(amount, EconomyConfig.MaxBalance - w.Coins)
		w.Coins += granted
		w.CoinsEarned += granted
	elseif o.paid then
		granted = amount
		w.GemsPaid += granted
		paidUnits = granted
	else
		granted = math.min(amount, EconomyConfig.MaxBalance - w.GemsFree)
		w.GemsFree += granted
	end
	if granted > 0 and o.history then
		pushHistory(w, o.now, o.kind or "grant", o.id, currency, granted, balanceOf(w, currency), paidUnits)
	end
	return true, nil, granted
end

-- Takes an amount. Gems: free first, then paid. Returns ok, reason, paidUsed. Nothing changes when refused.
-- opts = { kind, id, now, history (default true) }.
function WalletCore.Spend(data: any, currency: any, amount: any, opts: any): (boolean, string?, number)
	local o = readOpts(opts)
	if type(data) ~= "table" or not currencyOk(currency) or not whole(amount) or o == nil then
		return false, "BAD_REQUEST", 0
	end
	local enough, reason = canPay(data, currency, amount)
	if not enough then
		return false, reason, 0
	end
	local w = ensure(data)
	local paidUsed = takePay(w, currency, amount)
	if o.history then
		pushHistory(w, o.now, o.kind or "spend", o.id, currency, -amount, balanceOf(w, currency), paidUsed)
	end
	return true, nil, paidUsed
end

-- Buys one cosmetic: price must equal ShopConfig's price for that currency. Spends and sets Owned in one step.
-- Returns ok, reason. Reasons: OWNED | NOT_ENOUGH_COINS | NOT_ENOUGH_GEMS | BAD_REQUEST.
function WalletCore.BuyItem(data: any, itemId: any, currency: any, price: any, now: any): (boolean, string?)
	if type(data) ~= "table" or not validText(itemId, MAX_ID) or not currencyOk(currency) or not whole(price) then
		return false, "BAD_REQUEST"
	end
	local t = resolveNow(now)
	if t == nil then
		return false, "BAD_REQUEST"
	end
	if CosmeticConfig.Get(itemId) == nil then
		return false, "BAD_REQUEST"
	end
	if CosmeticConfig.IsDefault(itemId) or ownedRaw(data, itemId) then
		return false, "OWNED"
	end
	local prices = ShopConfig.PriceOf(itemId)
	if prices == nil or prices[currency] ~= price then
		return false, "BAD_REQUEST"
	end
	local enough, reason = canPay(data, currency, price)
	if not enough then
		return false, reason
	end
	local w = ensure(data)
	local owned = ensureOwned(data)
	local paidUsed = takePay(w, currency, price)
	owned[itemId] = true
	pushHistory(w, t, "buy", itemId, currency, -price, balanceOf(w, currency), paidUsed)
	return true, nil
end

-- Buys the listed items of a bundle (a subset of its items that are not owned yet). The price must equal the
-- ShopConfig.BundleQuote price for exactly those items. Grants only the listed ids. Returns ok, reason.
function WalletCore.BuyBundle(data: any, bundleId: any, itemIds: any, currency: any, price: any, now: any): (boolean, string?)
	if type(data) ~= "table" or not validText(bundleId, MAX_ID) or type(itemIds) ~= "table" or not currencyOk(currency) or not whole(price) then
		return false, "BAD_REQUEST"
	end
	local t = resolveNow(now)
	if t == nil then
		return false, "BAD_REQUEST"
	end
	local bundle = ShopConfig.GetBundle(bundleId)
	if bundle == nil then
		return false, "BAD_REQUEST"
	end
	local count = 0
	for _ in itemIds do
		count += 1
	end
	if count == 0 or count ~= #itemIds or count > #bundle.items then
		return false, "BAD_REQUEST"
	end
	local inBundle = {}
	for _, id in ipairs(bundle.items) do
		inBundle[id] = true
	end
	local list = {}
	local wanted = {}
	for i = 1, count do
		local id = itemIds[i]
		if type(id) ~= "string" or inBundle[id] ~= true or wanted[id] then
			return false, "BAD_REQUEST"
		end
		wanted[id] = true
		table.insert(list, id)
	end
	for _, id in ipairs(list) do
		if ownedRaw(data, id) then
			return false, "OWNED"
		end
	end
	-- Quote the listed ids only: every other item of the bundle counts as owned.
	local assumedOwned = {}
	for _, id in ipairs(bundle.items) do
		if wanted[id] ~= true then
			assumedOwned[id] = true
		end
	end
	local quote = ShopConfig.BundleQuote(bundleId, assumedOwned)
	if quote == nil or quote.price == nil or quote.price[currency] ~= price then
		return false, "BAD_REQUEST"
	end
	local enough, reason = canPay(data, currency, price)
	if not enough then
		return false, reason
	end
	local w = ensure(data)
	local owned = ensureOwned(data)
	local paidUsed = takePay(w, currency, price)
	for _, id in ipairs(list) do
		owned[id] = true
	end
	pushHistory(w, t, "bundle", bundleId, currency, -price, balanceOf(w, currency), paidUsed)
	return true, nil
end

-- Whether a free gift can be claimed now, and when it next can (unix seconds, nil = never again). Read-only.
-- Daily: day stamp must be behind today. Weekly: week stamp must be behind this week. Welcome: once ever.
function WalletCore.CanClaim(data: any, kind: any, now: any): (boolean, number?)
	local t = resolveNow(now)
	if t == nil or type(data) ~= "table" or type(kind) ~= "string" or EconomyConfig.Claims[kind] == nil then
		return false, nil
	end
	local c = readClaims(data)
	if kind == "Daily" then
		local day = ShopConfig.DayOf(t)
		return stored(c.DailyDay) < day, (day + 1) * DAY
	elseif kind == "Weekly" then
		local week = ShopConfig.WeekOf(t)
		return stored(c.WeeklyWeek) < week, ShopConfig.Rotation(t).endsAt.weekly
	end
	return c.Welcome ~= true, nil
end

-- Claims a free gift: amount must be the gift's amount or its VIP amount, currency must match. Returns ok, reason.
-- Reasons: ALREADY_CLAIMED | BAD_REQUEST.
function WalletCore.Claim(data: any, kind: any, currency: any, amount: any, now: any): (boolean, string?)
	local t = resolveNow(now)
	local def = nil
	if type(kind) == "string" then
		def = EconomyConfig.Claims[kind]
	end
	if t == nil or type(data) ~= "table" or def == nil or currency ~= def.currency or not whole(amount) then
		return false, "BAD_REQUEST"
	end
	if amount ~= def.amount and amount ~= def.vipAmount then
		return false, "BAD_REQUEST"
	end
	local ready = WalletCore.CanClaim(data, kind, t)
	if not ready then
		return false, "ALREADY_CLAIMED"
	end
	ensure(data)
	local c = data.Claims
	if kind == "Daily" then
		c.DailyDay = ShopConfig.DayOf(t)
	elseif kind == "Weekly" then
		c.WeeklyWeek = ShopConfig.WeekOf(t)
	else
		c.Welcome = true
	end
	WalletCore.Grant(data, currency, amount, { kind = "claim", id = kind, now = t })
	return true, nil
end

-- Robux product, recorded once per PurchaseId: receipt, purchase log, history entry and grant, in one update.
-- key = any ShopConfig.GetProduct key (gem packs included). progress = ProgressCore, passed in (WalletCore never requires it).
-- The grant: gems (GemsPaid), items (Owned), a battle pass premium track and tiers. When everything in the grant is owned
-- already (a second purchase at once), dupGems are given instead, so a paid purchase always gives something. Tiers are
-- never "owned": they are given in both cases.
-- Late receipts are honoured: sale windows are not checked here.
-- Returns status "applied" | "duplicate" | "bad" and info (nil when bad):
-- info = { key, gems = n, items = { new ids }, premium = season (when given), tiers = n (when given), duplicate = bool }.
function WalletCore.ApplyReceipt(data: any, purchaseId: any, key: any, robux: any, now: any, progress: any): (string, { [string]: any }?)
	if type(data) ~= "table" or not validText(purchaseId, MAX_PURCHASE_ID) or type(key) ~= "string" then
		return "bad", nil
	end
	local product = ShopConfig.GetProduct(key)
	local t = resolveNow(now)
	if product == nil or t == nil or type(progress) ~= "table" or type(progress.HasPremium) ~= "function" then
		return "bad", nil
	end
	if not finite(robux) or robux < 0 or robux % 1 ~= 0 or robux > MAX_AMOUNT then
		return "bad", nil
	end
	if hasReceipt(data, purchaseId) then
		return "duplicate", { key = key, gems = 0, items = {}, duplicate = true }
	end
	local grant = product.grant
	local season = grant.premium
	local tiers = grant.tiers
	local items = grant.items or {}
	-- Nothing new: the grant holds items or premium, and every one of them is owned already.
	local nothingNew = #items > 0 or season ~= nil
	for _, id in ipairs(items) do
		if not ownedRaw(data, id) then
			nothingNew = false
		end
	end
	if season ~= nil and progress.HasPremium(data, season) ~= true then
		nothingNew = false
	end
	local w = ensure(data)
	table.insert(w.Receipts, purchaseId)
	while #w.Receipts > EconomyConfig.ReceiptsMax do
		table.remove(w.Receipts, 1)
	end
	local info = { key = key, gems = 0, items = {}, duplicate = nothingNew }
	local gemsGiven = 0
	if nothingNew then
		gemsGiven = product.dupGems or 0
	else
		gemsGiven = grant.gems or 0
		if #items > 0 then
			local owned = ensureOwned(data)
			for _, id in ipairs(items) do
				if owned[id] ~= true then
					owned[id] = true
					table.insert(info.items, id)
				end
			end
		end
		if season ~= nil and progress.GrantPremium(data, season) == true then
			info.premium = season
		end
	end
	if tiers ~= nil then
		progress.GrantTiers(data, tiers.season, tiers.n, t)
		info.tiers = tiers.n
	end
	info.gems = gemsGiven
	if gemsGiven > 0 then
		WalletCore.Grant(data, "Gems", gemsGiven, { kind = "robux", id = key, now = t, paid = true })
	else
		pushHistory(w, t, "robux", key, "Gems", 0, balanceOf(w, "Gems"), nil)
	end
	table.insert(w.Purchases, { t = t, key = key, gems = gemsGiven, robux = robux, id = purchaseId })
	while #w.Purchases > EconomyConfig.PurchasesMax do
		table.remove(w.Purchases, 1)
	end
	return "applied", info
end

-- Game pass ownership (ShopConfig.Passes, one record per key): owns its items (owned ones give no coins) and gives its
-- gemsNow once, recorded in data.PassGifts. Returns info { key, items = { new ids }, gems = n } or nil when nothing changed.
function WalletCore.ApplyPass(data: any, passKey: any, now: any): { [string]: any }?
	local pass = if type(passKey) == "string" then ShopConfig.GetPass(passKey) else nil
	local t = resolveNow(now)
	if type(data) ~= "table" or pass == nil or t == nil then
		return nil
	end
	local gifts = if type(data.PassGifts) == "table" then data.PassGifts else {}
	local giftDue = pass.gemsNow ~= nil and gifts[passKey] ~= true
	local missing = {}
	for _, id in ipairs(pass.items or {}) do
		if not ownedRaw(data, id) then
			table.insert(missing, id)
		end
	end
	if not giftDue and #missing == 0 then
		return nil
	end
	ensure(data)
	data.PassGifts = gifts
	local owned = ensureOwned(data)
	for _, id in ipairs(missing) do
		owned[id] = true
	end
	local gems = 0
	if giftDue then
		gifts[passKey] = true
		WalletCore.Grant(data, "Gems", pass.gemsNow, { kind = "pass", id = passKey, now = t, paid = true })
		gems = pass.gemsNow
	end
	return { key = passKey, items = missing, gems = gems }
end

-- Newest-first copies of up to n history entries (default and maximum: HistoryMax). Read-only.
function WalletCore.RecentHistory(data: any, n: any): { any }
	local out = {}
	local w = readWallet(data)
	if w == nil or type(w.History) ~= "table" then
		return out
	end
	local limit = EconomyConfig.HistoryMax
	if finite(n) then
		limit = math.min(math.floor(n), EconomyConfig.HistoryMax)
	end
	for i = #w.History, 1, -1 do
		if #out >= limit then
			break
		end
		if type(w.History[i]) == "table" then
			table.insert(out, table.clone(w.History[i]))
		end
	end
	return out
end

return WalletCore
