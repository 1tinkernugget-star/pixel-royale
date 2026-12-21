-- ReceiptService (server, Priority 56): the ONLY receipt code in the game (ARCHITECTURE 52 and 65).
-- One catch-all developer product handler (BindReceiptHandler); if that bind is unavailable, ProcessReceipt is used.
-- A purchase is granted at most once per PurchaseId: WalletCore.ApplyReceipt records it in the profile in the same
-- update as the grant. The purchase is acknowledged only after DataService:SaveNow returns true. A failed save leaves the
-- receipt recorded in memory, so the retry saves again without granting twice.
-- _process takes its dependencies as a table, so it is testable in Edit with fakes. Side effects live in Init/Start.
local AnalyticsService = game:GetService("AnalyticsService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local shared = game:GetService("ReplicatedStorage"):WaitForChild("PixelRoyale", 10)
local ShopConfig = require(shared.Config.ShopConfig)
local Net = require(shared.Net)

local ReceiptService = {
	Name = "ReceiptService",
	Priority = 56,
}

local MAX_ID = 128
local WAIT_PROFILE = 60
local MAX_ROBUX_LOG = 1e9
local DEV_FOLDER_NAME = "PR_DevHooks"
local analyticsWarned = false

-- Module state (per server). inFlight stops two calls for one PurchaseId from granting at the same time.
-- pending holds receipts that are recorded but whose save has not succeeded yet, so the announcement happens once.
local inFlight = {}
local pending = {}

-- CurrencySpent is only a log value: anything odd becomes 0, so it can never refuse a paid purchase.
local function cleanRobux(v: any): number
	if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge or v < 0 then
		return 0
	end
	return math.min(math.floor(v), MAX_ROBUX_LOG)
end

-- Why a product cannot grant anything, or nil when its grant is usable (startup check and tests).
function ReceiptService._grantProblem(product: any): string?
	if type(product) ~= "table" then
		return "not in ShopConfig"
	end
	if product.kind == "gems" then
		local pack = product.pack
		if type(pack) ~= "table" or type(pack.gems) ~= "number" or pack.gems <= 0 then
			return "no gems"
		end
		return nil
	end
	local g = product.grant
	if type(g) ~= "table" then
		return "no grant"
	end
	local gives = (type(g.gems) == "number" and g.gems > 0)
		or (type(g.items) == "table" and #g.items > 0)
		or type(g.premium) == "number"
		or type(g.tiers) == "table"
	if not gives then
		return "grant gives nothing"
	end
	if type(product.dupGems) ~= "number" or product.dupGems <= 0 then
		return "no dupGems"
	end
	return nil
end

-- Runs one receipt. Returns true only after the save succeeded. Called inside pcall by _process.
local function run(deps, userId: number, product: any, purchaseId: string, robux: number): boolean
	local ds = deps.DataService
	local player = deps.FindPlayer(userId)
	if player == nil then
		return false
	end
	local profile = ds:WaitForProfile(player, WAIT_PROFILE)
	if type(profile) ~= "table" or profile.State ~= "ready" then
		return false
	end
	if deps.FindPlayer(userId) == nil then
		return false -- left while the profile was loading
	end

	local now = deps.Now()
	local status = "bad"
	local info = nil
	local wrote = ds:Update(player, function(data)
		status, info = deps.Wallet.ApplyReceipt(data, purchaseId, product.key, robux, now, deps.Progress)
	end)
	if wrote ~= true or status == "bad" then
		return false
	end

	if status == "applied" then
		pending[purchaseId] = { userId = userId, key = product.key, info = info }
	end
	if ds:SaveNow(player) ~= true then
		return false -- stays recorded in memory; the retry saves again without granting
	end

	local announce = pending[purchaseId]
	if announce ~= nil then
		pending[purchaseId] = nil
		local ok, err = pcall(deps.Announce, announce.userId, announce.key, announce.info)
		if not ok then
			warn("[PixelRoyale] ReceiptService announce failed: " .. tostring(err))
		end
	end
	return true
end

-- Handles one receipt. Returns true = Processed (granted and saved), false = NotProcessedYet.
-- deps = { DataService, FindPlayer(userId) -> Player?, Wallet (WalletCore), Progress (ProgressCore or nil),
--          Now() -> number, Announce(userId, key, info) }
function ReceiptService._process(userId: any, key: any, purchaseId: any, robux: any, deps: any): boolean
	if type(userId) ~= "number" or userId % 1 ~= 0 or userId <= 0 then
		return false
	end
	if type(purchaseId) ~= "string" or #purchaseId < 1 or #purchaseId > MAX_ID then
		return false
	end
	local product = if type(key) == "string" then ShopConfig.GetProduct(key) else nil
	if product == nil then
		return false
	end
	if deps == nil or inFlight[purchaseId] then
		return false
	end
	inFlight[purchaseId] = true
	local ok, result = pcall(run, deps, userId, product, purchaseId, cleanRobux(robux))
	inFlight[purchaseId] = nil
	if not ok then
		warn("[PixelRoyale] ReceiptService: " .. tostring(result))
		return false
	end
	return result == true
end

function ReceiptService:Init(registry)
	self.Registry = registry
	local dataFolder = script.Parent.Parent:WaitForChild("Data", 10)
	local Wallet = require(dataFolder:WaitForChild("WalletCore", 10))
	local okProgress, Progress = pcall(function()
		return require(dataFolder:WaitForChild("ProgressCore", 10))
	end)
	if not okProgress then
		warn("[PixelRoyale] ReceiptService: ProgressCore did not load: " .. tostring(Progress))
		Progress = nil
	end
	self._deps = {
		DataService = registry.DataService,
		FindPlayer = function(userId: number): Player?
			return Players:GetPlayerByUserId(userId)
		end,
		Wallet = Wallet,
		Progress = Progress,
		Now = function(): number
			local shop = registry.ShopService
			if shop ~= nil and shop._now ~= nil then
				local ok, t = pcall(shop._now, shop)
				if ok and type(t) == "number" then
					return t
				end
			end
			return os.time()
		end,
		Announce = function(userId: number, key: string, info: any)
			self:_announce(userId, key, info)
		end,
	}
end

-- Once per purchase, after the save: the WalletEvent for the buyer (GemsBought for gem packs, ProductBought for the
-- rest), the Gems analytics event (outside Studio, only when gems were given), fresh ShopSync and CosmeticService
-- state, and ProgressService:GrantReceipt for battle pass products. Every service call is guarded.
function ReceiptService:_announce(userId: number, key: string, info: any)
	local player = Players:GetPlayerByUserId(userId)
	local product = ShopConfig.GetProduct(key)
	if player == nil or product == nil then
		return
	end
	local data = if type(info) == "table" then info else {}
	local gems = if type(data.gems) == "number" then data.gems else 0
	if product.kind == "gems" then
		Net.Event("WalletEvent"):FireClient(player, "GemsBought", { gems = gems, packKey = key })
	else
		local items = {}
		if type(data.items) == "table" then
			for _, id in data.items do
				if type(id) == "string" then
					table.insert(items, id)
				end
			end
		end
		Net.Event("WalletEvent"):FireClient(player, "ProductBought", {
			key = key,
			name = product.name,
			gems = gems,
			items = items,
			premium = data.premium,
			tiers = data.tiers,
			duplicate = data.duplicate == true,
		})
	end

	if gems > 0 and not RunService:IsStudio() then
		local ok, err = pcall(function()
			local ds = if self.Registry then self.Registry.DataService else nil
			local profile = if ds then ds:GetProfile(player) else nil
			local balance = 0
			if profile ~= nil and type(profile.Data) == "table" then
				balance = self._deps.Wallet.Balance(profile.Data, "Gems")
			end
			AnalyticsService:LogEconomyEvent(
				player,
				Enum.AnalyticsEconomyFlowType.Source,
				"Gems",
				gems,
				balance,
				Enum.AnalyticsEconomyTransactionType.IAP.Name,
				key
			)
		end)
		if not ok and not analyticsWarned then
			analyticsWarned = true
			warn("[PixelRoyale] ReceiptService analytics: " .. tostring(err))
		end
	end

	local reg = self.Registry or {}
	local cs = reg.CosmeticService
	if cs ~= nil and cs.SyncPlayer ~= nil then
		pcall(cs.SyncPlayer, cs, player)
	end
	local shop = reg.ShopService
	if shop ~= nil and shop.SyncPlayer ~= nil then
		pcall(shop.SyncPlayer, shop, player)
	end
	local grant = product.grant
	if type(grant) == "table" and (grant.premium ~= nil or grant.tiers ~= nil) then
		local progress = reg.ProgressService
		if progress ~= nil and progress.GrantReceipt ~= nil then
			pcall(progress.GrantReceipt, progress, player, info)
		end
	end
end

-- Adapter for both receipt entry points. Unknown products are never acknowledged.
local function onReceipt(info: any): boolean
	local ok, granted = pcall(function(): boolean
		if type(info) ~= "table" then
			return false
		end
		local product = ShopConfig.ProductForId(info.ProductId)
		if product == nil then
			warn("[PixelRoyale] ReceiptService: unknown product " .. tostring(info.ProductId))
			return false
		end
		return ReceiptService._process(info.PlayerId, product.key, info.PurchaseId, info.CurrencySpent, ReceiptService._deps)
	end)
	if not ok then
		warn("[PixelRoyale] ReceiptService error: " .. tostring(granted))
		return false
	end
	return granted
end

-- Startup check: warns (never errors) about a gem pack or product with no usable grant.
function ReceiptService:_checkGrants()
	local ok, err = pcall(function()
		for _, pack in ShopConfig.Packs do
			local problem = ReceiptService._grantProblem(ShopConfig.GetProduct(pack.key))
			if problem ~= nil then
				warn("[PixelRoyale] ReceiptService: gem pack " .. tostring(pack.key) .. " has no usable grant (" .. problem .. ")")
			end
		end
		for _, product in ShopConfig.Products do
			local problem = ReceiptService._grantProblem(product)
			if problem ~= nil then
				warn("[PixelRoyale] ReceiptService: product " .. tostring(product.key) .. " has no usable grant (" .. problem .. ")")
			end
		end
	end)
	if not ok then
		warn("[PixelRoyale] ReceiptService: grant check failed: " .. tostring(err))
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

function ReceiptService:Start()
	self:_checkGrants()

	local bound = pcall(function()
		MarketplaceService:BindReceiptHandler(Enum.ReceiptType.DeveloperProduct, function(info)
			if onReceipt(info) then
				return Enum.ReceiptDecision.Processed
			end
			return Enum.ReceiptDecision.NotProcessedYet
		end)
	end)
	if bound then
		print("[PixelRoyale] receipts: BindReceiptHandler (developer products)")
	else
		warn("[PixelRoyale] ReceiptService: BindReceiptHandler unavailable, using ProcessReceipt")
		MarketplaceService.ProcessReceipt = function(receipt)
			if onReceipt(receipt) then
				return Enum.ProductPurchaseDecision.PurchaseGranted
			end
			return Enum.ProductPurchaseDecision.NotProcessedYet
		end
	end

	if RunService:IsStudio() then
		bindHook(devFolder(), "Shop_FakeReceipt", function(userId: any, key: any, purchaseId: any, robux: any): string
			if ReceiptService._process(userId, key, purchaseId, robux, self._deps) then
				return "Processed"
			end
			return "NotProcessedYet"
		end)
	end
end

return ReceiptService
