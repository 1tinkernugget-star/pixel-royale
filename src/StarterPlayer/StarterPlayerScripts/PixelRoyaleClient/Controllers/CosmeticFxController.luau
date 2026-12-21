-- CosmeticFxController (Priority 47, ARCHITECTURE section 46).
-- Server -> client, remote CosmeticFx: "Elim" { x, y, z, key, killerId } plays the elimination effect at that spot
-- (PixelFx.PlayWorld, under 1 s); "Emote" { userId, key } plays an emote on that player's sprite
-- (CharacterSpriteController:PlayEmote).
-- Local input: the Emote action (Keybinds.Emote: B, gamepad R3) sends RequestEmote while the local player is Alive
-- and no TextBox has focus. InputController already drops gameProcessed input before it fires ActionBegan.
-- RequestEmote() is the same request for the touch EMOTE button.
-- Side effects only in Init/Start, so require is safe in Edit mode.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local CosmeticFxController = {
	Name = "CosmeticFxController",
	Priority = 47,
}

local EMOTE_COOLDOWN = 2 -- seconds between requests (server: one emote per 2 s)
local DEFAULT_ELIM = "Poof"

local function netModule()
	local ok, mod = pcall(function()
		return require(ReplicatedStorage.PixelRoyale.Net)
	end)
	if ok and type(mod) == "table" then
		return mod
	end
	return nil
end

-- Shared module lookup that never errors (nil while a module is missing).
local function sharedModule(folder, name)
	local ok, mod = pcall(function()
		return require(ReplicatedStorage.PixelRoyale[folder][name])
	end)
	if ok and type(mod) == "table" then
		return mod
	end
	return nil
end

function CosmeticFxController:Init(registry)
	self.Registry = registry
	self.Active = {}
	self.nextEmoteAt = 0
	self.EmoteRemote = nil
end

-- PixelFx lives in the client UI folder (PixelRoyaleClient.UI.PixelFx); looked up on every use until it loads.
function CosmeticFxController:_pixelFx()
	local ok, mod = pcall(function()
		return require(script.Parent.Parent.UI.PixelFx)
	end)
	if ok and type(mod) == "table" then
		return mod
	end
	return nil
end

-- Keeps a live PixelFx handle until it reports Finished (no leaked connections or handles).
function CosmeticFxController:_track(handle)
	if type(handle) ~= "table" or handle.Finished == nil then
		return
	end
	self.Active[handle] = true
	local conn
	local ok = pcall(function()
		conn = handle.Finished:Connect(function()
			self.Active[handle] = nil
			if conn then
				conn:Disconnect()
				conn = nil
			end
		end)
	end)
	if not ok then
		self.Active[handle] = nil
	end
end

function CosmeticFxController:_onElim(data)
	local x, y, z = tonumber(data.x), tonumber(data.y), tonumber(data.z)
	if not (x and y and z) then
		return
	end
	local arts = sharedModule("Sprites", "CosmeticArt")
	local fx = self:_pixelFx()
	if not (arts and fx and type(fx.PlayWorld) == "function" and type(arts.ElimEffects) == "table") then
		return
	end
	local spec = arts.ElimEffects[data.key] or arts.ElimEffects[DEFAULT_ELIM]
	if spec == nil then
		return
	end
	local ok, handle = pcall(fx.PlayWorld, Vector3.new(x, y, z), spec)
	if ok then
		self:_track(handle)
	else
		warn("[PixelRoyale] elim effect failed: " .. tostring(handle))
	end
end

function CosmeticFxController:_onEmote(data)
	local userId, key = data.userId, data.key
	if type(userId) ~= "number" or type(key) ~= "string" then
		return
	end
	local player = Players:GetPlayerByUserId(math.floor(userId))
	local sprites = self.Registry and self.Registry.CharacterSpriteController
	if not player or type(sprites) ~= "table" or type(sprites.PlayEmote) ~= "function" then
		return
	end
	local ok, err = pcall(sprites.PlayEmote, sprites, player, key)
	if not ok then
		warn("[PixelRoyale] emote failed: " .. tostring(err))
	end
end

-- Sends one emote request when the local player is Alive with a living character and the cooldown has passed.
-- Returns true when the request was sent. Used by the Emote action and by the touch EMOTE button.
function CosmeticFxController:RequestEmote()
	local player = Players.LocalPlayer
	if not player or player:GetAttribute("Alive") ~= true then
		return false
	end
	local now = os.clock()
	if now < self.nextEmoteAt then
		return false
	end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return false
	end
	if not self.EmoteRemote then
		local net = netModule()
		local ok, remote = pcall(function()
			return net.Event("RequestEmote")
		end)
		if ok then
			self.EmoteRemote = remote
		end
	end
	if not self.EmoteRemote then
		return false
	end
	self.nextEmoteAt = now + EMOTE_COOLDOWN
	self.EmoteRemote:FireServer()
	return true
end

function CosmeticFxController:_onAction(action)
	if action ~= "Emote" then
		return
	end
	if UserInputService:GetFocusedTextBox() ~= nil then
		return
	end
	self:RequestEmote()
end

function CosmeticFxController:Start()
	task.spawn(function()
		local net = netModule()
		local ok, remote = pcall(function()
			return net.Event("CosmeticFx")
		end)
		if ok and remote then
			remote.OnClientEvent:Connect(function(kind, data)
				if type(data) ~= "table" then
					return
				end
				if kind == "Elim" then
					self:_onElim(data)
				elseif kind == "Emote" then
					self:_onEmote(data)
				end
			end)
		else
			warn("[PixelRoyale] CosmeticFx remote unavailable")
		end
	end)

	local input = self.Registry and self.Registry.InputController
	if input and input.ActionBegan then
		input.ActionBegan:Connect(function(action)
			self:_onAction(action)
		end)
	end
end

return CosmeticFxController
