-- CosmeticController (client, Priority 45; ARCHITECTURE 45). The locker's view of the server's LockerState.
-- The client never decides ownership: IsOwned only drives button state; the server re-checks every request.
-- Requests RequestLockerData after PR_ProfileReady (3 tries, 1.5 s apart) and again on every Refresh() (the locker
-- calls it on each open). Follows LockerSync.
-- API: GetState(), GetStatus() ("loading" | "ready" | "failed"), GetReason(), Changed (Signal(state)), IsOwned(id),
--      GetEquipped(cat), GetPending(cat), IsFavorite(id), GetFavoriteCount(), Equip(cat, id), SetFavorite(id, on), Refresh().
local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')

local Signal = require(ReplicatedStorage.PixelRoyale.Util.Signal)
local Net = require(ReplicatedStorage.PixelRoyale.Net)
local CosmeticConfig = require(ReplicatedStorage.PixelRoyale.Config.CosmeticConfig)

local CosmeticController = { Name = 'CosmeticController', Priority = 45 }

local RETRY_TRIES = 3
local RETRY_GAP = 1.5
local EQUIP_TIMEOUT = 3
local FAV_QUIET = 1.5

local function setOf(list)
	local set = {}
	if type(list) == 'table' then
		for _, id in pairs(list) do
			if type(id) == 'string' then set[id] = true end
		end
	end
	return set
end

local function remoteEvent(name)
	local ok, ev = pcall(Net.Event, name)
	if ok then return ev end
	return nil
end

local function remoteFunction(name)
	local ok, fn = pcall(Net.Function, name)
	if ok then return fn end
	return nil
end

function CosmeticController:Init(registry)
	self.Registry = registry
	self.Changed = Signal.new()
	self.State = nil
	self.Status = 'loading'
	self.Reason = nil
	self.Owned = {}
	self.Favorites = {}
	self.Pending = {}
	self.Token = 0
	self.Requesting = false
	self.FavBusy = false
	self.FavToken = 0
end

-- Applies a LockerState (RequestLockerData reply or LockerSync). ok = false keeps the last good state.
function CosmeticController:_apply(state)
	if type(state) ~= 'table' then return end
	if state.ok == false then
		self.Reason = state.reason
		self.Status = (state.reason == 'LOADING') and 'loading' or 'failed'
		self.Changed:Fire(self.State)
		return
	end
	if self.FavBusy then
		-- Optimistic favourites stay until the quiet-time reconcile, so a late reply cannot flicker them back.
		state = table.clone(state)
		state.favorites = self:_favList()
	else
		self.Favorites = setOf(state.favorites)
	end
	self.State = state
	self.Status = 'ready'
	self.Reason = nil
	self.Owned = setOf(state.owned)
	self.Pending = {}
	self.Changed:Fire(state)
end

function CosmeticController:GetState()
	return self.State
end

function CosmeticController:GetStatus()
	return self.Status
end

function CosmeticController:GetReason()
	return self.Reason
end

function CosmeticController:IsOwned(itemId)
	if type(itemId) ~= 'string' then return false end
	return CosmeticConfig.IsDefault(itemId) or self.Owned[itemId] == true
end

function CosmeticController:GetEquipped(categoryId)
	local state = self.State
	local id = state and state.equipped and state.equipped[categoryId]
	if type(id) == 'string' then return id end
	return CosmeticConfig.DefaultFor(categoryId)
end

-- Item id waiting for the server's answer in this category, or nil.
function CosmeticController:GetPending(categoryId)
	local p = self.Pending[categoryId]
	return p and p.id or nil
end

function CosmeticController:IsFavorite(itemId)
	return self.Favorites[itemId] == true
end

function CosmeticController:GetFavoriteCount()
	local n = 0
	for _ in pairs(self.Favorites) do n += 1 end
	return n
end

-- Favourite set -> sorted list; written into State.favorites so GetState() agrees with IsFavorite().
function CosmeticController:_favList()
	local list = {}
	for id in pairs(self.Favorites) do table.insert(list, id) end
	table.sort(list)
	return list
end

function CosmeticController:_publishFavorites()
	if self.State == nil then return end
	local state = table.clone(self.State)
	state.favorites = self:_favList()
	self.State = state
end

-- Copy of the favourite set (itemId -> true). The locker filters from this, never from the last server reply.
function CosmeticController:GetFavorites()
	return table.clone(self.Favorites)
end

function CosmeticController:_toast(text, style)
	local uiFolder = script.Parent.Parent:FindFirstChild('UI')
	local toastModule = uiFolder and uiFolder:FindFirstChild('Toasts')
	if not toastModule then return end
	local ok, Toasts = pcall(require, toastModule)
	if ok and type(Toasts) == 'table' and Toasts.Show then
		pcall(Toasts.Show, Toasts, text, style, 3)
	end
end

function CosmeticController:Equip(categoryId, itemId)
	if self.State == nil then return false, 'NOT_READY' end
	if type(categoryId) ~= 'string' or type(itemId) ~= 'string' then return false, 'BAD' end
	local item = CosmeticConfig.Get(itemId)
	if item == nil or item.category ~= categoryId then return false, 'BAD' end
	if not self:IsOwned(itemId) then return false, 'LOCKED' end
	if self:GetEquipped(categoryId) == itemId then return false, 'EQUIPPED' end
	self.Token += 1
	local token = self.Token
	self.Pending[categoryId] = { id = itemId, token = token }
	local ev = remoteEvent('RequestEquipCosmetic')
	if ev then ev:FireServer(categoryId, itemId) end
	self.Changed:Fire(self.State)
	task.delay(EQUIP_TIMEOUT, function()
		local p = self.Pending[categoryId]
		if p and p.token == token then
			self.Pending[categoryId] = nil
			self:_toast('EQUIP DID NOT SAVE - TRY AGAIN', 'bad')
			self.Changed:Fire(self.State)
		end
	end)
	return true
end

function CosmeticController:SetFavorite(itemId, on)
	if self.State == nil then return false, 'NOT_READY' end
	if CosmeticConfig.Get(itemId) == nil or type(on) ~= 'boolean' then return false, 'BAD' end
	if on and not self.Favorites[itemId] and self:GetFavoriteCount() >= CosmeticConfig.MaxFavorites then
		self:_toast('FAVORITES ARE FULL - REMOVE ONE FIRST', 'info')
		return false, 'FULL'
	end
	self.Favorites[itemId] = on or nil
	self:_publishFavorites()
	local ev = remoteEvent('RequestFavorite')
	if ev then ev:FireServer(itemId, on) end
	self.FavBusy = true
	self.FavToken += 1
	local token = self.FavToken
	-- After the last toggle: FAV_QUIET seconds of quiet, then one Refresh() reconciles with the server.
	task.delay(FAV_QUIET, function()
		if self.FavToken ~= token then return end
		self.FavBusy = false
		self:Refresh()
	end)
	self.Changed:Fire(self.State)
	return true
end

-- Asks the server for the locker state. Safe to call on every locker open; one request runs at a time.
function CosmeticController:Refresh()
	if self.Requesting then return end
	self.Requesting = true
	task.spawn(function()
		local fn = remoteFunction('RequestLockerData')
		for attempt = 1, RETRY_TRIES do
			local ok, result = false, nil
			if fn then ok, result = pcall(fn.InvokeServer, fn) end
			if ok and type(result) == 'table' then
				self:_apply(result)
				if result.ok ~= false or result.reason ~= 'LOADING' then break end
			elseif not ok then
				self.Status = 'failed'
				self.Changed:Fire(self.State)
			end
			if attempt < RETRY_TRIES then task.wait(RETRY_GAP) end
		end
		self.Requesting = false
	end)
end

function CosmeticController:Start()
	local player = Players.LocalPlayer
	if not player then return end
	task.spawn(function()
		local sync = remoteEvent('LockerSync')
		if sync then
			sync.OnClientEvent:Connect(function(state) self:_apply(state) end)
		end
	end)
	local function maybeRefresh()
		if player:GetAttribute('PR_ProfileReady') == true then self:Refresh() end
	end
	player:GetAttributeChangedSignal('PR_ProfileReady'):Connect(maybeRefresh)
	maybeRefresh()
end

return CosmeticController