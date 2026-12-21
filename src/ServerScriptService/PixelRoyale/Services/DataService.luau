-- DataService (server, Priority 5): ARCHITECTURE section 42. Loads, autosaves and releases each player's profile.
-- Pure rules live in Data.ProfileCore; every DataStore call goes through Data.StoreAdapter.
-- Profile = { Player, UserId, Key, Token, Data, State = "ready" | "failed" | "released", SaveMode = "datastore" | "studio" | "off",
--              Reason?, Saving, Dirty? }. A profile that is not "ready" never saves.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local HttpService = game:GetService("HttpService")

local DataService = {
	Name = "DataService",
	Priority = 5,
}

local STORE_LIVE = "PR_Profile_v1"
local STORE_STUDIO = "PR_Profile_Studio_v1"
local CLAIM_WAITS = { 0.5, 1, 1.5, 2, 2.5 } -- 6 claim attempts, about 7.5 s in total
local AUTOSAVE_INTERVAL = 30 -- also renews the 90 s lease (a third of it)
local AUTOSAVE_STAGGER = 10 -- random 0-10 s first offset per player
local SAVE_TRIES = 3
local SHUTDOWN_BUDGET = 25 -- seconds of the 30 s BindToClose window
local LOCKED_KICK = "Your profile is still saving on another server. Please rejoin in a moment."
local LOST_TEXT = "Your data was opened on another server. Rejoin to keep playing safely."
local FAILED_TOAST = "YOUR LOCKER COULD NOT LOAD - CHANGES WON'T SAVE THIS VISIT"
local STUDIO_TOAST = "STUDIO TEST: PROGRESS IS KEPT ONLY UNTIL YOU STOP PLAYING"

function DataService:Init(registry)
	self.Registry = registry
	local root = game:GetService("ReplicatedStorage"):WaitForChild("PixelRoyale", 10)
	self.Constants = require(root.Constants)
	self.Net = require(root.Net)
	self.Signal = require(root.Util.Signal)
	local dataFolder = script.Parent.Parent:WaitForChild("Data")
	self.Core = require(dataFolder:WaitForChild("ProfileCore"))
	self.Adapter = require(dataFolder:WaitForChild("StoreAdapter"))
	self.Attr = self.Constants.CosmeticAttr

	self.IsStudio = RunService:IsStudio()
	self.JobId = if game.JobId ~= "" then game.JobId else "studio-" .. string.sub(HttpService:GenerateGUID(false), 1, 8)
	self.Store = self.Adapter.Open(if self.IsStudio then STORE_STUDIO else STORE_LIVE)

	self.ProfileReady = self.Signal.new() -- (player, profile)
	self.ProfileChanged = self.Signal.new() -- (player, profile)
	self.BeforeRelease = self.Signal.new() -- (player, profile): last chance to Update before the final save; must not yield
	self.Profiles = {} -- [Player] = profile (ready or failed)
	self.Loading = {} -- [Player] = true while claiming
	self.Leaving = {} -- [Player] = true once PlayerRemoving fired
	self.Outcomes = {} -- [Player] = last load outcome
	self.Toasted = {} -- [Player] = true once the Studio toast was shown
	self.InFlight = 0 -- saves currently running (BindToClose waits on this)
	self.FailSaves = false -- Studio dev hook Data_FailSaves: while on, non-release writes return "error"
end

-- "datastore" on a real store; "studio" on the Studio memory store; "off" otherwise (never a live memory store).
function DataService:_mode(): string
	if self.Store.Kind == "datastore" then
		return "datastore"
	end
	if self.IsStudio then
		return "studio"
	end
	return "off"
end

function DataService:_gone(player: Player): boolean
	return player.Parent ~= Players or self.Leaving[player] == true
end

function DataService:_toast(player: Player, text: string, kind: string)
	if player.Parent ~= Players then
		return
	end
	pcall(function()
		self.Net.Event("Notify"):FireClient(player, text, kind)
	end)
end

function DataService:_kick(player: Player, text: string)
	pcall(function()
		player:Kick(text)
	end)
end

-- Profile with session-only defaults. It has no save path. Returns the profile.
function DataService:_failed(player: Player, reason: string): any
	local profile = {
		Player = player,
		UserId = player.UserId,
		Key = "User_" .. tostring(player.UserId),
		Data = self.Core.NewData(os.time()),
		State = "failed",
		SaveMode = "off",
		Reason = reason,
		Saving = false,
	}
	self.Profiles[player] = profile
	player:SetAttribute(self.Attr.SaveMode, "off")
	self:_toast(player, FAILED_TOAST, "bad")
	return profile
end

-- One claim attempt inside UpdateAsync. Returns outcome, claimedRecord.
function DataService:_claim(key: string, userId: number, token: string): (string, any)
	local outcome, claimed = "error", nil
	local ok = self.Store:Update(key, function(old)
		local rec, out = self.Core.Claim(old, {
			JobId = self.JobId,
			Token = token,
			Now = os.time(),
			LeaseSeconds = self.Core.LEASE_SECONDS,
		})
		outcome = out or "error" -- set on every run: the transform may run again
		claimed = rec
		return rec
	end, { userId })
	if not ok then
		return "error", nil
	end
	return outcome, claimed
end

-- Clears our lease without writing data (used when a claimed profile cannot be used).
function DataService:_releaseClaim(key: string, token: string, userId: number)
	self.Store:Update(key, function(old)
		local rec = self.Core.Release(old, { Token = token })
		return rec
	end, { userId })
end

-- Loads a player's profile. Returns profile | nil, outcome. Sets Profiles[player] when it returns a profile.
function DataService:_load(player: Player): (any, string)
	local userId = player.UserId
	local key = "User_" .. tostring(userId)
	local token = HttpService:GenerateGUID(false)
	local mode = self:_mode()
	local outcome = "off"
	local claimed = nil
	if mode ~= "off" then
		self.Loading[player] = true
		for attempt = 1, #CLAIM_WAITS + 1 do
			if self:_gone(player) then
				break
			end
			outcome, claimed = self:_claim(key, userId, token)
			if outcome == "claimed" or outcome == "newer" or outcome == "malformed" then
				break
			end
			if attempt <= #CLAIM_WAITS then
				task.wait(CLAIM_WAITS[attempt])
			end
		end
		self.Loading[player] = nil
	end

	if self:_gone(player) then
		if outcome == "claimed" then
			self:_releaseClaim(key, token, userId)
		end
		return nil, "left"
	end
	self.Outcomes[player] = outcome

	if outcome == "claimed" then
		local now = os.time()
		local isNew = claimed.Data == nil
		local data, reason
		if isNew then
			data = self.Core.NewData(now)
		else
			data, reason = self.Core.Migrate(self.Core.DeepCopy(claimed.Data), now)
		end
		if data == nil then
			-- Unreadable or newer data: give the lease back, never write over the record.
			self:_releaseClaim(key, token, userId)
			self.Outcomes[player] = reason or "malformed"
			return self:_failed(player, reason or "malformed"), reason or "malformed"
		end
		data.Meta.Joins = (tonumber(data.Meta.Joins) or 0) + 1
		data.Meta.LastJoin = now
		local profile = {
			Player = player,
			UserId = userId,
			Key = key,
			Token = token,
			Data = data,
			State = "ready",
			SaveMode = mode,
			Saving = false,
			Dirty = false,
			IsNew = isNew,
		}
		self.Profiles[player] = profile
		player:SetAttribute(self.Attr.SaveMode, mode)
		if mode == "studio" and not self.Toasted[player] then
			self.Toasted[player] = true
			self:_toast(player, STUDIO_TOAST, "info")
		end
		return profile, "claimed"
	end

	if outcome == "locked" and mode == "datastore" then
		self:_kick(player, LOCKED_KICK)
		return nil, "locked"
	end
	return self:_failed(player, outcome), outcome
end

-- The write itself: one fenced UpdateAsync. Returns "saved" | "released" | "lost" | "error".
function DataService:_write(profile, release: boolean): string
	if self.IsStudio and self.FailSaves and not release then
		return "error" -- Studio test only: the store is not touched
	end
	local snapshot = self.Core.DeepCopy(profile.Data)
	local ctx = {
		JobId = self.JobId,
		Token = profile.Token,
		Now = os.time(),
		LeaseSeconds = self.Core.LEASE_SECONDS,
	}
	local outcome = "error"
	local ok = self.Store:Update(profile.Key, function(old)
		local rec, out = self.Core.Save(old, ctx, snapshot, release)
		outcome = out or "error"
		return rec
	end, { profile.UserId })
	if not ok then
		return "error"
	end
	if outcome == "saved" or outcome == "released" or outcome == "lost" then
		return outcome
	end
	return "error"
end

-- Someone else owns the key now (or a fenced write was refused): stop saving for good.
function DataService:_markLost(profile)
	profile.State = "failed"
	profile.Reason = "lost"
	profile.SaveMode = "off"
	local player = profile.Player
	if player.Parent == Players then
		player:SetAttribute(self.Attr.SaveMode, "off")
		self:_toast(player, LOST_TEXT, "bad")
		if self.Store.Kind == "datastore" then
			self:_kick(player, LOST_TEXT)
		end
	end
end

function DataService:_saveInner(profile, release: boolean): boolean
	if profile.State ~= "ready" then
		return false
	end
	while profile.Saving do
		task.wait(0.1) -- one write per profile at a time, in order
	end
	if profile.State ~= "ready" then
		return false
	end
	profile.Saving = true
	local outcome = "error"
	local delay = 1
	for attempt = 1, SAVE_TRIES do
		outcome = self:_write(profile, release)
		if outcome ~= "error" then
			break
		end
		if attempt < SAVE_TRIES then
			task.wait(delay * (0.5 + math.random()))
			delay = delay * 2
		end
	end
	profile.Saving = false

	if outcome == "lost" then
		self:_markLost(profile)
		return false
	end
	if release then
		-- Even after an error the profile is gone; the lease then expires on its own.
		profile.State = "released"
		if outcome ~= "released" then
			warn("[DataService] release of " .. profile.Key .. " failed; the lease expires in " .. tostring(self.Core.LEASE_SECONDS) .. " s")
			return false
		end
		return true
	end
	if outcome == "saved" then
		profile.Dirty = false
		return true
	end
	warn("[DataService] save failed for " .. profile.Key .. "; retry at the next autosave")
	return false
end

-- Every save goes through here so BindToClose can wait for all of them.
function DataService:_save(profile, release: boolean): boolean
	self.InFlight = self.InFlight + 1
	local ok, result = pcall(self._saveInner, self, profile, release)
	self.InFlight = self.InFlight - 1
	if not ok then
		warn("[DataService] save error: " .. tostring(result))
		return false
	end
	return result
end

function DataService:SaveNow(player: Player): boolean
	local profile = self.Profiles[player]
	if profile == nil then
		return false
	end
	return self:_save(profile, false)
end

-- Renews the lease and saves every AUTOSAVE_INTERVAL seconds, staggered per player.
function DataService:_startAutosave(profile)
	task.spawn(function()
		task.wait(math.random() * AUTOSAVE_STAGGER)
		while profile.State == "ready" and profile.Player.Parent == Players do
			self:_save(profile, false)
			task.wait(AUTOSAVE_INTERVAL)
		end
	end)
end

function DataService:_onPlayerAdded(player: Player)
	if self.Profiles[player] ~= nil or self.Loading[player] then
		return
	end
	local profile = self:_load(player)
	if profile ~= nil then
		self.ProfileReady:Fire(player, profile)
		if profile.State == "ready" then
			self:_startAutosave(profile)
		end
	end
	if not self.Loading[player] then
		self.Leaving[player] = nil
	end
end

function DataService:_onPlayerRemoving(player: Player)
	self.Leaving[player] = true
	self.Toasted[player] = nil
	self.Outcomes[player] = nil
	local profile = self.Profiles[player]
	if profile ~= nil then
		self.BeforeRelease:Fire(player, profile)
	end
	self.Profiles[player] = nil
	if profile ~= nil then
		-- Save and release now: nothing yields before the write starts.
		task.spawn(function()
			self:_save(profile, true)
		end)
	end
	if not self.Loading[player] then
		self.Leaving[player] = nil
	end
end

-- Returns the profile (ready or failed) or nil.
function DataService:GetProfile(player: Player)
	return self.Profiles[player]
end

-- Waits up to timeout seconds for the profile. Returns nil when it never arrives.
function DataService:WaitForProfile(player: Player, timeout: number?)
	local deadline = os.clock() + (timeout or 30)
	while self.Profiles[player] == nil and player.Parent == Players and os.clock() < deadline do
		task.wait(0.1)
	end
	return self.Profiles[player]
end

-- fn(data) edits the profile data in place. It must not yield. Returns false when there is no profile.
function DataService:Update(player: Player, fn: (any) -> ()): boolean
	local profile = self.Profiles[player]
	if profile == nil or type(fn) ~= "function" then
		return false
	end
	local ok, err = pcall(fn, profile.Data)
	if not ok then
		warn("[DataService] Update failed: " .. tostring(err))
		return false
	end
	profile.Dirty = true
	self.ProfileChanged:Fire(player, profile)
	return true
end

function DataService:_onClose()
	for player, profile in table.clone(self.Profiles) do
		self.BeforeRelease:Fire(player, profile)
		self.Profiles[player] = nil
		task.spawn(function()
			self:_save(profile, true)
		end)
	end
	if self.IsStudio then
		return -- Studio: do not hold the shutdown open
	end
	local deadline = os.clock() + SHUTDOWN_BUDGET
	while self.InFlight > 0 and os.clock() < deadline do
		task.wait(0.1)
	end
	if self.InFlight > 0 then
		warn("[DataService] shutdown ended with " .. tostring(self.InFlight) .. " saves still running")
	end
end

local function ensureHook(folder: Folder, name: string, fn: (...any) -> any)
	local hook = folder:FindFirstChild(name)
	if hook ~= nil and not hook:IsA("BindableFunction") then
		hook:Destroy()
		hook = nil
	end
	if hook == nil then
		hook = Instance.new("BindableFunction")
		hook.Name = name
		hook.Parent = folder
	end
	hook.OnInvoke = fn
end

-- Studio-only hooks in ServerStorage.PR_DevHooks (other services add their own hooks to the same folder).
function DataService:_installDevHooks()
	if not self.IsStudio then
		return
	end
	local folder = ServerStorage:FindFirstChild("PR_DevHooks")
	if folder == nil then
		folder = Instance.new("Folder")
		folder.Name = "PR_DevHooks"
		folder.Parent = ServerStorage
	end

	ensureHook(folder, "Data_Inspect", function(userId)
		if typeof(userId) ~= "number" then
			return "{}"
		end
		local player = Players:GetPlayerByUserId(userId)
		local profile = if player then self.Profiles[player] else nil
		local readOk, record = self.Store:Read("User_" .. tostring(userId))
		local payload = {
			saveMode = if profile then profile.SaveMode else "none",
			state = if profile then profile.State else "none",
			reason = if profile then profile.Reason else nil,
			outcome = if player then self.Outcomes[player] else nil,
			data = if profile then profile.Data else nil,
			record = if readOk then record else nil,
		}
		local encOk, text = pcall(function()
			return HttpService:JSONEncode(payload)
		end)
		return if encOk then text else "{}"
	end)

	ensureHook(folder, "Data_Rejoin", function(userId)
		if typeof(userId) ~= "number" then
			return "no-player"
		end
		local player = Players:GetPlayerByUserId(userId)
		if player == nil then
			return "no-player"
		end
		local profile = self.Profiles[player]
		if profile ~= nil then
			self.Profiles[player] = nil
			self:_save(profile, true)
		end
		local fresh, outcome = self:_load(player)
		if fresh ~= nil then
			self.ProfileReady:Fire(player, fresh)
			if fresh.State == "ready" then
				self:_startAutosave(fresh)
			end
		end
		return outcome
	end)

	ensureHook(folder, "Data_SeedRecord", function(userId, json)
		if typeof(userId) ~= "number" or type(json) ~= "string" or self.Store.Kind ~= "memory" then
			return false
		end
		local decOk, record = pcall(function()
			return HttpService:JSONDecode(json)
		end)
		if not decOk or type(record) ~= "table" then
			return false
		end
		local ok = self.Store:Update("User_" .. tostring(userId), function()
			return record
		end, { userId })
		return ok == true
	end)

	ensureHook(folder, "Data_ForeignLease", function(userId)
		if typeof(userId) ~= "number" or self.Store.Kind ~= "memory" then
			return false
		end
		local ok = self.Store:Update("User_" .. tostring(userId), function(old)
			local rec = if type(old) == "table" then old else {}
			rec.Lease = {
				JobId = "foreign-" .. string.sub(HttpService:GenerateGUID(false), 1, 8),
				Token = HttpService:GenerateGUID(false),
				ExpiresAt = os.time() + 300,
			}
			return rec
		end, { userId })
		return ok == true
	end)

	ensureHook(folder, "Data_FailSaves", function(on)
		if typeof(on) ~= "boolean" or not self.IsStudio then
			return false
		end
		self.FailSaves = on
		return true
	end)
end

function DataService:Start()
	self:_installDevHooks()

	Players.PlayerAdded:Connect(function(player)
		task.spawn(function()
			local ok, err = pcall(self._onPlayerAdded, self, player)
			if not ok then
				warn("[DataService] load failed: " .. tostring(err))
			end
		end)
	end)
	Players.PlayerRemoving:Connect(function(player)
		self:_onPlayerRemoving(player)
	end)
	game:BindToClose(function()
		self:_onClose()
	end)
	for _, player in Players:GetPlayers() do
		task.spawn(function()
			local ok, err = pcall(self._onPlayerAdded, self, player)
			if not ok then
				warn("[DataService] load failed: " .. tostring(err))
			end
		end)
	end
end

return DataService
