-- CosmeticService (server, Priority 52): saved cosmetic equips and favourites, the locker state, emotes,
-- elimination effects, and Studio-only dev hooks. Contract: ARCHITECTURE.md sections 39-43.
-- Cosmetics are visual only: nothing here touches Humanoid stats, collision, combat, loot or wall stats.
-- Every client request is type-checked, rate limited, catalog-checked and ownership-checked here.
-- Side effects live in Init/Start, so require() is safe in Edit mode.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local shared = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
local Config = require(shared.Config.CosmeticConfig)
local Constants = require(shared.Constants)
local Net = require(shared.Net)
local RateLimiter = require(shared.Util.RateLimiter)
local Attr = Constants.CosmeticAttr
local OwnerAccess = require(script.Parent.Parent:WaitForChild("OwnerAccess"))

local CosmeticService = {
	Name = "CosmeticService",
	Priority = 52,
}

local MAX_STRING = 64
local TOAST_THROTTLE = 1 -- seconds between reject toasts per player
local DEFAULT_EMOTE_KEY = "Wave"
local DEFAULT_ELIM_KEY = "Poof"
local DEV_FOLDER_NAME = "PR_DevHooks"

---------------------------------------------------------------------------
-- Pure helpers (no instances, no side effects). Exposed for tests.
---------------------------------------------------------------------------

local function validId(v: any): boolean
	return typeof(v) == "string" and #v >= 1 and #v <= MAX_STRING
end

local function ensureCosmetics(data: any)
	if typeof(data.Cosmetics) ~= "table" then
		data.Cosmetics = {}
	end
	local c = data.Cosmetics
	if typeof(c.Owned) ~= "table" then
		c.Owned = {}
	end
	if typeof(c.Equipped) ~= "table" then
		c.Equipped = {}
	end
	if typeof(c.Favorites) ~= "table" then
		c.Favorites = {}
	end
end

local function countTrue(map: any): number
	local n = 0
	if typeof(map) == "table" then
		for _, v in map do
			if v == true then
				n += 1
			end
		end
	end
	return n
end

-- True when the player owns the item: defaults always, every catalog item while the owner's UNLOCK EVERYTHING
-- switch is on (unlockAll), otherwise profile.Cosmetics.Owned[id] == true.
function CosmeticService._isOwned(data: any, itemId: any, unlockAll: boolean?): boolean
	if not validId(itemId) then
		return false
	end
	if Config.IsDefault(itemId) then
		return true
	end
	if unlockAll == true and Config.Get(itemId) ~= nil then
		return true
	end
	local cos = typeof(data) == "table" and data.Cosmetics or nil
	local owned = typeof(cos) == "table" and cos.Owned or nil
	return typeof(owned) == "table" and owned[itemId] == true
end

-- Shape, catalog, category and ownership checks for an equip request.
-- Returns true, nil or false, SHORT REASON (safe to show as a toast).
function CosmeticService._validateEquip(categoryId: any, itemId: any, ownedFn: ((string) -> boolean)?): (boolean, string?)
	if not validId(categoryId) or Config.GetCategory(categoryId) == nil then
		return false, "UNKNOWN CATEGORY"
	end
	if not validId(itemId) then
		return false, "BAD ITEM"
	end
	local item = Config.Get(itemId)
	if item == nil then
		return false, "UNKNOWN ITEM"
	end
	if item.category ~= categoryId then
		return false, "WRONG CATEGORY"
	end
	if not Config.IsDefault(itemId) and (ownedFn == nil or not ownedFn(itemId)) then
		return false, "NOT OWNED"
	end
	return true, nil
end

-- Resolves the equipped map for every category: the stored id when it exists, belongs to the category
-- and is owned; otherwise the category default. Returns resolved, changed (stored data must be rewritten).
function CosmeticService._resolveEquipped(data: any, unlockAll: boolean?): ({ [string]: string }, boolean)
	local stored = nil
	if typeof(data) == "table" and typeof(data.Cosmetics) == "table" and typeof(data.Cosmetics.Equipped) == "table" then
		stored = data.Cosmetics.Equipped
	end
	local resolved: { [string]: string } = {}
	local changed = stored == nil
	for _, cat in ipairs(Config.Categories) do
		local pick = cat.default
		local want = stored and stored[cat.id]
		if validId(want) then
			local ok = CosmeticService._validateEquip(cat.id, want, function(id: string): boolean
				return CosmeticService._isOwned(data, id, unlockAll)
			end)
			if ok then
				pick = want
			end
		end
		resolved[cat.id] = pick
		if stored and stored[cat.id] ~= pick then
			changed = true
		end
	end
	if stored then
		for key in pairs(stored) do
			if resolved[key] == nil then
				changed = true
			end
		end
	end
	return resolved, changed
end

-- Locker state table (ARCHITECTURE section 40). Owned always includes every Default item, and every item while
-- the owner's UNLOCK EVERYTHING switch is on (unlockAll).
function CosmeticService._buildState(data: any, saveMode: string, equipped: any, unlockAll: boolean?): { [string]: any }
	local cos = typeof(data) == "table" and data.Cosmetics or nil
	local owned: { string } = {}
	for _, it in ipairs(Config.Items) do
		if it.source == "Default" then
			table.insert(owned, it.id)
		end
	end
	local storedOwned = typeof(cos) == "table" and cos.Owned or nil
	if unlockAll == true then
		for _, it in ipairs(Config.Items) do
			if it.source ~= "Default" then
				table.insert(owned, it.id)
			end
		end
	elseif typeof(storedOwned) == "table" then
		for id, v in storedOwned do
			if v == true and Config.Get(id) ~= nil and not Config.IsDefault(id) then
				table.insert(owned, id)
			end
		end
	end
	local favorites: { string } = {}
	local storedFav = typeof(cos) == "table" and cos.Favorites or nil
	if typeof(storedFav) == "table" then
		for id, v in storedFav do
			if v == true and Config.Get(id) ~= nil and #favorites < Config.MaxFavorites then
				table.insert(favorites, id)
			end
		end
	end
	return {
		ok = true,
		ready = true,
		owned = owned,
		equipped = table.clone(typeof(equipped) == "table" and equipped or {}),
		favorites = favorites,
		saveMode = saveMode,
	}
end

---------------------------------------------------------------------------
-- Service
---------------------------------------------------------------------------

function CosmeticService:Init(registry)
	self.Registry = registry
	self.Equipped = {} -- Player -> { [categoryId] = itemId } (resolved, in memory)
	self.Ready = {} -- Player -> true once cosmetics are applied
	self.LastToast = {} -- Player -> os.clock() of the last reject toast
	self.Limiters = {
		Locker = RateLimiter.new(1, 3),
		Equip = RateLimiter.new(2, 4),
		Favorite = RateLimiter.new(4, 6),
		Emote = RateLimiter.new(0.5, 1),
		Owner = RateLimiter.new(1, 3),
	}
end

function CosmeticService:_dataService(): any
	return self.Registry and self.Registry.DataService
end

function CosmeticService:_profile(player: Player): any
	local ds = self:_dataService()
	if ds == nil then
		return nil
	end
	return ds:GetProfile(player)
end

-- fn must not yield. Returns true when DataService accepted the write.
function CosmeticService:_update(player: Player, fn: (any) -> ()): boolean
	local ds = self:_dataService()
	if ds == nil then
		return false
	end
	return ds:Update(player, fn) == true
end

function CosmeticService:_setAttributes(player: Player, equipped: { [string]: string })
	for _, cat in ipairs(Config.Categories) do
		local itemId = equipped[cat.id]
		player:SetAttribute(Config.AttrFor(cat.id), itemId)
		if cat.renderAttr then
			local item = Config.Get(itemId)
			if item then
				player:SetAttribute(cat.renderAttr, item.visual.key)
			end
		end
	end
end

function CosmeticService:_lockerState(player: Player): { [string]: any }
	if self.Ready[player] ~= true then
		return { ok = false, reason = "LOADING" }
	end
	local profile = self:_profile(player)
	if typeof(profile) ~= "table" or typeof(profile.Data) ~= "table" then
		return { ok = false, reason = "LOADING" }
	end
	local saveMode = typeof(profile.SaveMode) == "string" and profile.SaveMode or "off"
	return CosmeticService._buildState(profile.Data, saveMode, self.Equipped[player] or {}, self:_unlockAll(player, profile.Data))
end

function CosmeticService:_sync(player: Player)
	if self.Ready[player] ~= true then
		return
	end
	self.Remotes.LockerSync:FireClient(player, self:_lockerState(player))
end

-- Public wrapper of _sync for other services (ShopService sends LockerSync after a purchase or claim).
function CosmeticService:SyncPlayer(player: Player)
	self:_sync(player)
end

-- Rejected request: at most one toast per second per player, then a LockerSync so the UI resets.
function CosmeticService:_reject(player: Player, reason: string)
	local now = os.clock()
	local last = self.LastToast[player]
	if last == nil or now - last >= TOAST_THROTTLE then
		self.LastToast[player] = now
		self.Remotes.Notify:FireClient(player, reason, "bad")
	end
	self:_sync(player)
end

function CosmeticService:_equippedItem(player: Player, categoryId: string): any
	local map = self.Equipped[player]
	local id = map and map[categoryId]
	return Config.Get(id) or Config.Get(Config.DefaultFor(categoryId))
end

-- Applies the saved cosmetics of a ready or failed profile (DataService.ProfileReady).
function CosmeticService:_applyProfile(player: Player, profile: any)
	if player.Parent ~= Players then
		return
	end
	if typeof(profile) ~= "table" or typeof(profile.Data) ~= "table" then
		return
	end
	local data = profile.Data
	local unlockAll = self:_unlockAll(player, data)
	local resolved, changed = CosmeticService._resolveEquipped(data, unlockAll)
	if changed or typeof(data.Cosmetics) ~= "table" then
		self:_update(player, function(d)
			ensureCosmetics(d)
			d.Cosmetics.Equipped = table.clone(resolved)
		end)
	end
	self.Equipped[player] = resolved
	self:_setAttributes(player, resolved)
	self:_setOwnerAttributes(player, unlockAll)
	player:SetAttribute(Attr.ProfileReady, true)
	self.Ready[player] = true
	self:_sync(player)
end

function CosmeticService:_catchUp(player: Player)
	if self.Ready[player] == true or player.Parent ~= Players then
		return
	end
	local profile = self:_profile(player)
	if typeof(profile) == "table" and (profile.State == "ready" or profile.State == "failed") then
		self:_applyProfile(player, profile)
	end
end

function CosmeticService:_onEquip(player: Player, categoryId: any, itemId: any)
	if self.Ready[player] ~= true then
		return self:_reject(player, "NOT READY")
	end
	local profile = self:_profile(player)
	if typeof(profile) ~= "table" or typeof(profile.Data) ~= "table" then
		return self:_reject(player, "NOT READY")
	end
	local unlockAll = self:_unlockAll(player, profile.Data)
	local ok, reason = CosmeticService._validateEquip(categoryId, itemId, function(id: string): boolean
		return CosmeticService._isOwned(profile.Data, id, unlockAll)
	end)
	if not ok then
		return self:_reject(player, reason or "BAD REQUEST")
	end
	local item = Config.Get(itemId)
	local wrote = self:_update(player, function(d)
		ensureCosmetics(d)
		d.Cosmetics.Equipped[categoryId] = itemId
	end)
	if not wrote then
		return self:_reject(player, "COULD NOT SAVE")
	end
	self.Equipped[player][categoryId] = itemId
	player:SetAttribute(Config.AttrFor(categoryId), itemId)
	local cat = Config.GetCategory(categoryId)
	if cat and cat.renderAttr and item then
		player:SetAttribute(cat.renderAttr, item.visual.key)
	end
	self:_sync(player)
end

function CosmeticService:_onFavorite(player: Player, itemId: any, on: any)
	if typeof(on) ~= "boolean" then
		return self:_reject(player, "BAD REQUEST")
	end
	if not validId(itemId) or Config.Get(itemId) == nil then
		return self:_reject(player, "UNKNOWN ITEM")
	end
	if self.Ready[player] ~= true then
		return self:_reject(player, "NOT READY")
	end
	local full = false
	local wrote = self:_update(player, function(d)
		ensureCosmetics(d)
		local favs = d.Cosmetics.Favorites
		if on then
			if favs[itemId] ~= true and countTrue(favs) >= Config.MaxFavorites then
				full = true
				return
			end
			favs[itemId] = true
		else
			favs[itemId] = nil
		end
	end)
	if full then
		return self:_reject(player, "FAVORITES FULL")
	end
	if not wrote then
		return self:_reject(player, "COULD NOT SAVE")
	end
	self:_sync(player)
end

function CosmeticService:_onEmote(player: Player)
	if self.Ready[player] ~= true then
		return self:_reject(player, "CAN'T EMOTE NOW")
	end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return self:_reject(player, "CAN'T EMOTE NOW")
	end
	local item = self:_equippedItem(player, "Emote")
	local key = item and item.visual.key or DEFAULT_EMOTE_KEY
	self.Remotes.CosmeticFx:FireAllClients("Emote", { userId = player.UserId, key = key })
end

-- Elimination effect at the victim's position, styled by the killer's equipped ElimEffect.
function CosmeticService:_onDied(victim: any, killer: any)
	if typeof(victim) ~= "Instance" or not victim:IsA("Player") then
		return
	end
	local character = victim.Character
	local hrp = character and character:FindFirstChild("HumanoidRootPart")
	if not (hrp and hrp:IsA("BasePart")) then
		return
	end
	local key = DEFAULT_ELIM_KEY
	local killerId = nil
	if typeof(killer) == "Instance" and killer:IsA("Player") and killer ~= victim then
		local item = self:_equippedItem(killer, "ElimEffect")
		if item then
			key = item.visual.key
		end
		killerId = killer.UserId
	end
	local p = hrp.Position
	self.Remotes.CosmeticFx:FireAllClients("Elim", { x = p.X, y = p.Y, z = p.Z, key = key, killerId = killerId })
end

---------------------------------------------------------------------------
-- Owner tools (lobby Settings). OwnerAccess decides who the owner is; nobody else can reach any of this.
---------------------------------------------------------------------------

-- The owner's UNLOCK EVERYTHING switch, saved in the profile as Owner.UnlockAll. Honoured only while OwnerAccess
-- still lists the player, so a copied or edited profile cannot unlock anything for anyone else.
function CosmeticService:_unlockAll(player: Player, data: any): boolean
	if not OwnerAccess.IsOwner(player) then
		return false
	end
	local owner = typeof(data) == "table" and data.Owner or nil
	return typeof(owner) == "table" and owner.UnlockAll == true
end

-- UI hints only (the Settings button and the switch state). Never set for anyone but the owner.
function CosmeticService:_setOwnerAttributes(player: Player, unlockAll: boolean)
	if OwnerAccess.IsOwner(player) then
		player:SetAttribute(Attr.IsOwner, true)
		player:SetAttribute(Attr.OwnerUnlockAll, unlockAll == true)
	else
		player:SetAttribute(Attr.IsOwner, nil)
		player:SetAttribute(Attr.OwnerUnlockAll, nil)
	end
end

-- RequestOwnerUnlock(on): on makes every cosmetic owned; off restores the real collection and puts anything equipped
-- that it does not own back to the category default.
function CosmeticService:_onOwnerUnlock(player: Player, on: any)
	if not OwnerAccess.IsOwner(player) then
		return -- not the owner: ignored without a reply (the switch is never shown to them)
	end
	if typeof(on) ~= "boolean" then
		return self:_reject(player, "BAD REQUEST")
	end
	if self.Ready[player] ~= true then
		return self:_reject(player, "NOT READY")
	end
	local wrote = self:_update(player, function(d)
		if typeof(d.Owner) ~= "table" then
			d.Owner = {}
		end
		d.Owner.UnlockAll = if on then true else nil
	end)
	if not wrote then
		return self:_reject(player, "COULD NOT SAVE")
	end
	local profile = self:_profile(player)
	if typeof(profile) ~= "table" or typeof(profile.Data) ~= "table" then
		return self:_reject(player, "NOT READY")
	end
	local resolved, changed = CosmeticService._resolveEquipped(profile.Data, on)
	if changed then
		self:_update(player, function(d)
			ensureCosmetics(d)
			d.Cosmetics.Equipped = table.clone(resolved)
		end)
	end
	self.Equipped[player] = resolved
	self:_setAttributes(player, resolved)
	self:_setOwnerAttributes(player, on)
	self.Remotes.Notify:FireClient(player, if on then "EVERYTHING UNLOCKED" else "UNLOCK EVERYTHING OFF", if on then "good" else "info")
	self:_sync(player)
end

-- Server-side grant for later phases (Shop, Battle Pass). Not reachable from any remote.
function CosmeticService:Grant(player: Player, itemId: any, source: any): boolean
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return false
	end
	if not validId(itemId) then
		return false
	end
	local item = Config.Get(itemId)
	if item == nil or item.source == "Default" then
		return false
	end
	if typeof(source) ~= "string" or Config.SourceText[source] == nil then
		return false
	end
	if self.Ready[player] ~= true then
		return false
	end
	local ok = self:_update(player, function(d)
		ensureCosmetics(d)
		d.Cosmetics.Owned[itemId] = true
	end)
	if ok then
		self:_sync(player)
	end
	return ok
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

local function findPlayer(userId: any): Player?
	if typeof(userId) ~= "number" or userId % 1 ~= 0 then
		return nil
	end
	return Players:GetPlayerByUserId(userId)
end

function CosmeticService:_bindDevHooks()
	local folder = devFolder()
	bindHook(folder, "Cos_Grant", function(userId: any, itemId: any): boolean
		local player = findPlayer(userId)
		if player == nil or not validId(itemId) then
			return false
		end
		local item = Config.Get(itemId)
		if item == nil then
			return false
		end
		return self:Grant(player, itemId, item.source)
	end)
	bindHook(folder, "Cos_GrantAll", function(userId: any): number
		local player = findPlayer(userId)
		if player == nil then
			return 0
		end
		local count = 0
		for _, item in ipairs(Config.Items) do
			if item.source ~= "Default" and self:Grant(player, item.id, item.source) then
				count += 1
			end
		end
		return count
	end)
	bindHook(folder, "Cos_TestFx", function(userId: any, kind: any, key: any): boolean
		local player = findPlayer(userId)
		if player == nil then
			return false
		end
		if kind == "Elim" then
			if not validId(key) then
				return false
			end
			local character = player.Character
			local hrp = character and character:FindFirstChild("HumanoidRootPart")
			if not (hrp and hrp:IsA("BasePart")) then
				return false
			end
			local p = hrp.Position
			self.Remotes.CosmeticFx:FireAllClients("Elim", { x = p.X, y = p.Y, z = p.Z, key = key, killerId = player.UserId })
			return true
		elseif kind == "Victory" then
			self.Remotes.MatchEvent:FireClient(player, "YouPlaced", {
				placement = 1, total = 1, eliminations = 0, survived = 60, victory = true,
			})
			return true
		end
		return false
	end)
end

---------------------------------------------------------------------------
-- Start: remotes, DataService and PlayerService hooks
---------------------------------------------------------------------------

function CosmeticService:Start()
	self.Remotes = {
		Notify = Net.Event("Notify"),
		LockerSync = Net.Event("LockerSync"),
		CosmeticFx = Net.Event("CosmeticFx"),
		MatchEvent = Net.Event("MatchEvent"),
	}

	local ds = self:_dataService()
	if ds then
		ds.ProfileReady:Connect(function(player, profile)
			self:_applyProfile(player, profile)
		end)
		for _, player in Players:GetPlayers() do
			task.spawn(function()
				self:_catchUp(player)
			end)
		end
	else
		warn("[PixelRoyale] CosmeticService: DataService missing, locker stays on LOADING")
	end

	local ps = self.Registry.PlayerService
	if ps and ps.Died then
		ps.Died:Connect(function(victim, killer)
			self:_onDied(victim, killer)
		end)
	end

	Net.Event("RequestEquipCosmetic").OnServerEvent:Connect(function(player, ...)
		if not self.Limiters.Equip:Check(player) then
			return
		end
		if select("#", ...) ~= 2 then
			return self:_reject(player, "BAD REQUEST")
		end
		local categoryId, itemId = ...
		self:_onEquip(player, categoryId, itemId)
	end)

	Net.Event("RequestFavorite").OnServerEvent:Connect(function(player, ...)
		if not self.Limiters.Favorite:Check(player) then
			return
		end
		if select("#", ...) ~= 2 then
			return self:_reject(player, "BAD REQUEST")
		end
		local itemId, on = ...
		self:_onFavorite(player, itemId, on)
	end)

	Net.Event("RequestEmote").OnServerEvent:Connect(function(player, ...)
		if not self.Limiters.Emote:Check(player) then
			return
		end
		if select("#", ...) ~= 0 then
			return self:_reject(player, "BAD REQUEST")
		end
		self:_onEmote(player)
	end)

	Net.Event("RequestOwnerUnlock").OnServerEvent:Connect(function(player, ...)
		if not self.Limiters.Owner:Check(player) then
			return
		end
		if select("#", ...) ~= 1 then
			return
		end
		self:_onOwnerUnlock(player, (...))
	end)

	Net.Function("RequestLockerData").OnServerInvoke = function(player)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			return { ok = false, reason = "LOADING" }
		end
		if not self.Limiters.Locker:Check(player) then
			return { ok = false, reason = "RATE" }
		end
		local ok, state = pcall(self._lockerState, self, player)
		if ok and typeof(state) == "table" then
			return state
		end
		return { ok = false, reason = "LOADING" }
	end

	Players.PlayerRemoving:Connect(function(player)
		for _, limiter in pairs(self.Limiters) do
			limiter:Remove(player)
		end
		self.Equipped[player] = nil
		self.Ready[player] = nil
		self.LastToast[player] = nil
	end)

	if RunService:IsStudio() then
		self:_bindDevHooks()
	end
end

return CosmeticService
