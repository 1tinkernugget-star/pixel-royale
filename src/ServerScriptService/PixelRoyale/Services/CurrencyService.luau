-- CurrencyService (server, Priority 54): PIXEL COINS and ROYALE GEMS on each player (Coins / Gems attributes), match coin
-- rewards, the owner's wallet grant and Studio dev hooks. Balances change only through Data.WalletCore inside
-- DataService:Update. Contract: ARCHITECTURE.md section 51. Side effects live in Init/Start (require is safe in Edit mode).
-- ShopService (55) initialises after this module, so it is only ever reached at call time through the registry, and
-- every call to it is type-checked and pcall-guarded: a missing or failing ShopService never breaks a grant.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local HttpService = game:GetService("HttpService")
local AnalyticsService = game:GetService("AnalyticsService")

local CurrencyService = {
	Name = "CurrencyService",
	Priority = 54,
}

local DEV_FOLDER_NAME = "PR_DevHooks"

local function findPlayer(userId: any): Player?
	if typeof(userId) ~= "number" or userId % 1 ~= 0 then
		return nil
	end
	return Players:GetPlayerByUserId(userId)
end

function CurrencyService:Init(registry)
	self.Registry = registry
	local shared = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	self.Constants = require(shared.Constants)
	self.Net = require(shared.Net)
	self.RateLimiter = require(shared.Util.RateLimiter)
	self.EconomyConfig = require(shared.Config.EconomyConfig)
	local serverRoot = script.Parent.Parent
	self.Wallet = require(serverRoot:WaitForChild("Data"):WaitForChild("WalletCore"))
	self.OwnerAccess = require(serverRoot:WaitForChild("OwnerAccess"))
	self.Attr = self.Constants.EconomyAttr or { Coins = "Coins", Gems = "Gems", Vip = "PR_Vip" }
	self.OwnerLimiter = self.RateLimiter.new(0.5, 2)
	self.Ready = {} -- Player -> true while the wallet attributes are set for a ready profile
end

function CurrencyService:_dataService(): any
	return self.Registry and self.Registry.DataService
end

-- ShopService when it exists and is a table, else nil. Never called in Init.
function CurrencyService:_shop(): any
	local shop = self.Registry and self.Registry.ShopService
	if type(shop) == "table" then
		return shop
	end
	return nil
end

local VIP_PASS = "Vip"
local DOUBLE_PASS = "DoubleCoins"

-- One game pass of this player from ShopService:HasPass. Any problem means "not owned" for this match.
function CurrencyService:_hasPass(player: Player, key: string): boolean
	local shop = self:_shop()
	if shop == nil or typeof(shop.HasPass) ~= "function" then
		return false
	end
	local ok, result = pcall(shop.HasPass, shop, player, key)
	return ok and result == true
end

-- Match coin perks from the owned passes: { vip, double }. Both bonuses count from the base amount (EconomyConfig).
function CurrencyService:_perks(player: Player): { vip: boolean, double: boolean }
	return { vip = self:_hasPass(player, VIP_PASS), double = self:_hasPass(player, DOUBLE_PASS) }
end

-- Tells ShopService that this player's shop state changed. Guarded: a missing or failing ShopService is ignored.
function CurrencyService:_syncShop(player: Player)
	local shop = self:_shop()
	if shop == nil or typeof(shop.SyncPlayer) ~= "function" then
		return
	end
	pcall(shop.SyncPlayer, shop, player)
end

function CurrencyService:_fire(player: Player, kind: string, payload: any)
	if player.Parent ~= Players then
		return
	end
	pcall(function()
		self.Net.Event("WalletEvent"):FireClient(player, kind, payload)
	end)
end

function CurrencyService:_toast(player: Player, text: string, style: string)
	if player.Parent ~= Players then
		return
	end
	pcall(function()
		self.Net.Event("Notify"):FireClient(player, text, style)
	end)
end

-- Sets Coins and Gems on the player from a ready profile; clears them otherwise. profile is optional (read from DataService).
function CurrencyService:_sync(player: Player, profile: any?)
	if player.Parent ~= Players then
		return
	end
	if profile == nil then
		local ds = self:_dataService()
		profile = if ds then ds:GetProfile(player) else nil
	end
	local ready = typeof(profile) == "table" and profile.State == "ready" and typeof(profile.Data) == "table"
	if ready then
		player:SetAttribute(self.Attr.Coins, self.Wallet.Balance(profile.Data, "Coins"))
		player:SetAttribute(self.Attr.Gems, self.Wallet.Balance(profile.Data, "Gems"))
	else
		player:SetAttribute(self.Attr.Coins, nil)
		player:SetAttribute(self.Attr.Gems, nil)
	end
	self.Ready[player] = if ready then true else nil
end

-- Players whose profile became ready before Start connected to DataService (see CosmeticService._catchUp).
function CurrencyService:_catchUp(player: Player)
	if self.Ready[player] == true or player.Parent ~= Players then
		return
	end
	local ds = self:_dataService()
	local profile = if ds then ds:GetProfile(player) else nil
	if typeof(profile) == "table" and (profile.State == "ready" or profile.State == "failed") then
		self:_sync(player, profile)
	end
end

-- Server-side grant of PIXEL COINS or ROYALE GEMS (free gems) to a ready profile. Returns true when it was applied.
-- Coins and free gems stop at MaxBalance inside WalletCore; a grant that is capped to 0 still returns true.
function CurrencyService:GrantCurrency(player: any, currency: any, amount: any, kind: any, id: any): boolean
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return false
	end
	local ds = self:_dataService()
	local profile = if ds then ds:GetProfile(player) else nil
	if typeof(profile) ~= "table" or profile.State ~= "ready" then
		return false
	end
	local granted = false
	local wrote = ds:Update(player, function(data)
		local ok = self.Wallet.Grant(data, currency, amount, { kind = kind, id = id })
		granted = ok == true
	end)
	return wrote == true and granted
end

-- Pays the coins of one finished match (MatchCoins, VIP bonus included) without writing history. Returns total, lines, vip,
-- or nil when the player has no ready profile (then nothing is granted and nothing is sent).
function CurrencyService:_payMatch(player: Player, result: any): (number?, any, boolean?)
	local ds = self:_dataService()
	local profile = if ds then ds:GetProfile(player) else nil
	if typeof(profile) ~= "table" or profile.State ~= "ready" then
		return nil, nil, nil
	end
	local perks = self:_perks(player)
	local total, lines = self.EconomyConfig.MatchCoins(result, perks)
	local after = self.Wallet.Balance(profile.Data, "Coins")
	if total > 0 then
		ds:Update(player, function(data)
			self.Wallet.Grant(data, "Coins", total, { kind = "match", id = "match", history = false })
		end)
		after = self.Wallet.Balance(profile.Data, "Coins")
		self:_logCoins(player, total, after)
	end
	return total, lines, perks.vip
end

-- Economy analytics for match coins: outside Studio only, in pcall, never affects the grant.
-- Signature: LogEconomyEvent(player, flowType, currencyType, amount, endingBalance, transactionType, itemSku).
-- A failure is warned once per server with the error text (the grant has already happened).
local analyticsWarned = false

function CurrencyService:_logCoins(player: Player, amount: number, after: number)
	if RunService:IsStudio() then
		return
	end
	local ok, err = pcall(function()
		AnalyticsService:LogEconomyEvent(
			player,
			Enum.AnalyticsEconomyFlowType.Source,
			"Coins",
			amount,
			after,
			Enum.AnalyticsEconomyTransactionType.Gameplay.Name,
			"match"
		)
	end)
	if not ok and not analyticsWarned then
		analyticsWarned = true
		warn("[PixelRoyale] CurrencyService: LogEconomyEvent failed (further failures are silent): " .. tostring(err))
	end
end

-- A finished participant: pay the match coins and tell the player. Returns the total (nil when nothing was paid).
function CurrencyService:_onMatchFinished(player: Player, result: any): number?
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return nil
	end
	local total, lines, vip = self:_payMatch(player, result)
	if total == nil then
		return nil
	end
	self:_fire(player, "MatchReward", { coins = total, lines = lines, vip = vip == true })
	return total
end

-- RequestOwnerWallet: owner only (ignored silently for everyone else), zero arguments, rate limited.
function CurrencyService:_onOwnerWallet(player: any, ...)
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return
	end
	if not self.OwnerAccess.IsOwner(player) then
		return
	end
	if select("#", ...) ~= 0 or not self.OwnerLimiter:Check(player) then
		return
	end
	local ds = self:_dataService()
	local profile = if ds then ds:GetProfile(player) else nil
	if typeof(profile) ~= "table" or profile.State ~= "ready" then
		self:_toast(player, "YOUR DATA IS STILL LOADING", "bad")
		return
	end
	local grant = self.EconomyConfig.OwnerGrant
	local wrote = ds:Update(player, function(data)
		self.Wallet.Grant(data, "Coins", grant.Coins, { kind = "owner", id = "owner" })
		self.Wallet.Grant(data, "Gems", grant.Gems, { kind = "owner", id = "owner" })
	end)
	if not wrote then
		return
	end
	local function commas(n: number): string
		local s = tostring(math.floor(n))
		local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
		return (out:gsub("^,", ""))
	end
	self:_toast(player, "OWNER: +" .. commas(grant.Coins) .. " COINS, +" .. commas(grant.Gems) .. " GEMS", "gold")
	self:_syncShop(player)
end

---------------------------------------------------------------------------
-- Studio-only dev hooks (ServerStorage.PR_DevHooks)
---------------------------------------------------------------------------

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

function CurrencyService:_bindDevHooks()
	local folder = devFolder()
	local MAX = self.EconomyConfig.MaxBalance

	bindHook(folder, "Eco_Grant", function(userId: any, currency: any, amount: any): boolean
		local player = findPlayer(userId)
		if player == nil then
			return false
		end
		return self:GrantCurrency(player, currency, amount, "dev", "Eco_Grant")
	end)

	-- Sets Coins and free gems to the given numbers (paid gems are kept). Goes through WalletCore Grant / Spend only.
	bindHook(folder, "Eco_Set", function(userId: any, coins: any, gems: any): boolean
		local player = findPlayer(userId)
		if player == nil then
			return false
		end
		local function valid(v: any): boolean
			return typeof(v) == "number" and v % 1 == 0 and v >= 0 and v <= MAX
		end
		if not valid(coins) or not valid(gems) then
			return false
		end
		local ds = self:_dataService()
		local profile = if ds then ds:GetProfile(player) else nil
		if typeof(profile) ~= "table" or profile.State ~= "ready" then
			return false
		end
		local ok = ds:Update(player, function(data)
			local w = self.Wallet.Ensure(data)
			local opts = { kind = "dev", id = "Eco_Set", history = false }
			local c = self.Wallet.Balance(data, "Coins")
			if coins > c then
				self.Wallet.Grant(data, "Coins", coins - c, opts)
			elseif coins < c then
				self.Wallet.Spend(data, "Coins", c - coins, opts)
			end
			local free = w.GemsFree
			if gems > free then
				self.Wallet.Grant(data, "Gems", gems - free, opts)
			elseif gems < free then
				self.Wallet.Spend(data, "Gems", free - gems, opts)
			end
		end)
		return ok == true
	end)

	bindHook(folder, "Eco_MatchReward", function(userId: any, resultJson: any): number
		local player = findPlayer(userId)
		if player == nil or type(resultJson) ~= "string" then
			return 0
		end
		local decOk, result = pcall(function()
			return HttpService:JSONDecode(resultJson)
		end)
		if not decOk or type(result) ~= "table" then
			return 0
		end
		return self:_onMatchFinished(player, result) or 0
	end)
end

---------------------------------------------------------------------------
-- Start
---------------------------------------------------------------------------

function CurrencyService:Start()
	local ds = self:_dataService()
	if ds then
		ds.ProfileReady:Connect(function(player, profile)
			self:_sync(player, profile)
		end)
		ds.ProfileChanged:Connect(function(player, profile)
			self:_sync(player, profile)
		end)
		for _, player in Players:GetPlayers() do
			task.spawn(function()
				self:_catchUp(player)
			end)
		end
	else
		warn("[PixelRoyale] CurrencyService: DataService missing, wallet attributes stay empty")
	end

	local mp = self.Registry and self.Registry.MatchService
	if mp and mp.PlayerFinished then
		mp.PlayerFinished:Connect(function(player, result)
			self:_onMatchFinished(player, result)
		end)
	else
		warn("[PixelRoyale] CurrencyService: MatchService.PlayerFinished missing, no match coins")
	end

	self.Net.Event("RequestOwnerWallet").OnServerEvent:Connect(function(player, ...)
		self:_onOwnerWallet(player, ...)
	end)

	Players.PlayerRemoving:Connect(function(player)
		self.Ready[player] = nil
		self.OwnerLimiter:Remove(player)
	end)

	if RunService:IsStudio() then
		self:_bindDevHooks()
	end
end

return CurrencyService
