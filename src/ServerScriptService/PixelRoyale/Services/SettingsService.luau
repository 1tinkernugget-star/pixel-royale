-- SettingsService (server, Priority 46, ARCHITECTURE section 72): the saved settings of each player. Two remote functions:
-- RequestSettings() sends the saved (sparse) settings; RequestSaveSettings(raw) checks the raw table with SettingsCore and
-- stores what is accepted in profile.Data.Settings. The client is never trusted: names, ranges, keys and touch positions
-- are checked by SettingsCore. A bad request gets a reason, never an error.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local shared = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
local Config = require(shared:WaitForChild("Config"):WaitForChild("SettingsConfig"))
local Core = require(shared:WaitForChild("SettingsCore"))
local Net = require(shared:WaitForChild("Net"))
local RateLimiter = require(shared:WaitForChild("Util"):WaitForChild("RateLimiter"))

local SettingsService = {
	Name = "SettingsService",
	Priority = 46,
}

function SettingsService:Init(registry)
	self.Registry = registry
	self.DataService = registry.DataService
	self.Limiters = {
		Load = RateLimiter.new(1, 3),
		Save = RateLimiter.new(Config.SaveRate, Config.SaveBurst),
	}
end

-- The profile when it is ready (not failed). With wait, waits for it first.
function SettingsService:_profile(player: Player, wait: boolean)
	local ds = self.DataService
	local profile = nil
	if wait then
		profile = ds:WaitForProfile(player, 20)
	else
		profile = ds:GetProfile(player)
	end
	if type(profile) ~= "table" or profile.State ~= "ready" or type(profile.Data) ~= "table" then
		return nil
	end
	return profile
end

function SettingsService:_onLoad(player: Player)
	if not self.Limiters.Load:Check(player) then
		return { ok = false, reason = "RATE" }
	end
	local profile = self:_profile(player, true)
	if profile == nil then
		return { ok = false, reason = "NOT_READY" }
	end
	local sparse = Core.Sanitize(profile.Data.Settings)
	return { ok = true, settings = sparse }
end

function SettingsService:_onSave(player: Player, raw: any)
	if not self.Limiters.Save:Check(player) then
		return { ok = false, reason = "RATE" }
	end
	if type(raw) ~= "table" then
		return { ok = false, reason = "BAD_REQUEST" }
	end
	if self:_profile(player, false) == nil then
		return { ok = false, reason = "NOT_READY" }
	end
	local clean, refused = nil, nil
	local done = self.DataService:Update(player, function(data)
		clean, refused = Core.Accept(data.Settings, raw)
		data.Settings = clean
	end)
	if not done or clean == nil then
		return { ok = false, reason = "NOT_READY" }
	end
	return { ok = true, settings = clean, refused = refused or {} }
end

function SettingsService:Start()
	-- pcall: a handler error becomes a reason for the client, never an error on the server.
	Net.Function("RequestSettings").OnServerInvoke = function(player: Player)
		local ok, res = pcall(self._onLoad, self, player)
		if not ok then
			warn("[SettingsService] load failed: " .. tostring(res))
			return { ok = false, reason = "ERROR" }
		end
		return res
	end
	Net.Function("RequestSaveSettings").OnServerInvoke = function(player: Player, raw: any)
		local ok, res = pcall(self._onSave, self, player, raw)
		if not ok then
			warn("[SettingsService] save failed: " .. tostring(res))
			return { ok = false, reason = "ERROR" }
		end
		return res
	end

	Players.PlayerRemoving:Connect(function(player)
		for _, limiter in pairs(self.Limiters) do
			limiter:Remove(player)
		end
	end)
end

return SettingsService
