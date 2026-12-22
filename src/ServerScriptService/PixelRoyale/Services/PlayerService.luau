-- PlayerService (server, Priority 10): player attributes, character spawning, damage, lobby return.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local PlayerService = {
	Name = "PlayerService",
	Priority = 10,
}

local ARENA_LIFT = 3
local WATCH_INTERVAL = 0.25 -- seconds between character watchdog passes
local FALL_MARGIN = 10 -- studs above FallenPartsDestroyHeight that count as falling

local function toVector3(v: any): Vector3
	if typeof(v) == "CFrame" then
		return v.Position
	elseif typeof(v) == "Vector3" then
		return v
	end
	return Vector3.zero
end

local function toLobbyCFrame(v: any): CFrame
	if typeof(v) == "CFrame" then
		return v + Vector3.new(0, ARENA_LIFT, 0)
	elseif typeof(v) == "Vector3" then
		return CFrame.new(v + Vector3.new(0, ARENA_LIFT, 0))
	end
	return CFrame.new(0, ARENA_LIFT, 0)
end

function PlayerService:Init(registry)
	self.Registry = registry
	local shared = game:GetService("ReplicatedStorage"):WaitForChild("PixelRoyale", 10)
	self.Constants = require(shared.Constants)
	self.Net = require(shared.Net)
	self.GameConfig = require(shared.Config.GameConfig)
	self.Signal = require(shared.Util.Signal)
	self.RateLimiter = require(shared.Util.RateLimiter)
	self.Attr = self.Constants.PlayerAttr
	self.Modes = self.Constants.Modes

	self.Died = self.Signal.new()
	self.PlayerLeft = self.Signal.new()
	self.ArenaPending = {}
	self.Tracked = {} -- character Model -> Player, watched by _watchCharacters
	self.ReturnLimiter = self.RateLimiter.new(1, 1)

	Players.CharacterAutoLoads = false
end

function PlayerService:_applyDefaults(player: Player)
	local A = self.Attr
	player:SetAttribute(A.Queued, false)
	player:SetAttribute(A.ModeVote, self.Modes.Solo)
	player:SetAttribute(A.InMatch, false)
	player:SetAttribute(A.Alive, false)
	player:SetAttribute(A.TeamId, 0)
	player:SetAttribute(A.Shield, 0)
	player:SetAttribute(A.MaxShield, 100)
	player:SetAttribute(A.Eliminations, 0)
	player:SetAttribute(A.Placement, 0)
	player:SetAttribute(A.SkinId, "Default")
	-- Lobby top bar (section 29): defaults only when nil, so saved values from later phases win.
	if player:GetAttribute("Level") == nil then
		player:SetAttribute("Level", 1)
	end
	if player:GetAttribute("XP") == nil then
		player:SetAttribute("XP", 0)
	end
	if player:GetAttribute("XPToNext") == nil then
		player:SetAttribute("XPToNext", 100)
	end
	self:_watchParty(player)
end

-- Reads player.PartyId (server-only property). Pcall'd; "" when not in a party.
function PlayerService:_readParty(player: Player): string
	local ok, value = pcall(function()
		return player.PartyId
	end)
	if ok and typeof(value) == "string" then
		return value
	end
	return ""
end

-- Mirrors the party id into the PartyId player attribute (section 32).
function PlayerService:_syncParty(player: Player)
	local value = self:_readParty(player)
	if player:GetAttribute("PartyId") ~= value then
		player:SetAttribute("PartyId", value)
	end
end

function PlayerService:_watchParty(player: Player)
	self:_syncParty(player)
	local ok, err = pcall(function()
		player:GetPropertyChangedSignal("PartyId"):Connect(function()
			self:_syncParty(player)
		end)
	end)
	if not ok then
		warn("[PixelRoyale] PartyId watch failed: " .. tostring(err))
	end
end

function PlayerService:_lobbySpawn(): any
	local map = self.Registry.MapService
	if map and map.GetLobbySpawn then
		local ok, result = pcall(function()
			return map:GetLobbySpawn()
		end)
		if ok and result ~= nil then
			return result
		end
	end
	return Vector3.zero
end

-- Single source for the movement values on every spawn (JumpPower 0: the game has no jumping).
function PlayerService:_applyMovement(humanoid: Humanoid)
	humanoid.WalkSpeed = self.GameConfig.WalkSpeed
	humanoid.JumpPower = 0
end

-- Tells AntiCheatService about a move the server made (from = position just before it, when the move is done).
function PlayerService:_noteMove(player: Player, position: Vector3, from: Vector3?)
	local ac = self.Registry and self.Registry.AntiCheatService
	if ac and type(ac.NoteMove) == "function" then
		ac:NoteMove(player, position, from)
	end
end

function PlayerService:_onHumanoidDied(player: Player, humanoid: Humanoid)
	if player:GetAttribute(self.Attr.Alive) ~= true then
		return
	end
	local killer = nil
	local uid = humanoid:GetAttribute("LastDamagerUserId")
	if typeof(uid) == "number" and uid ~= player.UserId then
		killer = Players:GetPlayerByUserId(uid)
	end
	self.Died:Fire(player, killer)
end

-- Watchdog: a character whose HumanoidRootPart is gone or below the kill plane is treated as dead
-- (alive players: Humanoid.Health = 0 so the normal elimination path runs; lobby players: moved back to the plaza).
function PlayerService:_watchCharacters()
	local fallLimit = workspace.FallenPartsDestroyHeight + FALL_MARGIN
	for character, player in self.Tracked do
		if character.Parent == nil or player.Parent ~= Players then
			self.Tracked[character] = nil
		else
			local humanoid = character:FindFirstChildOfClass("Humanoid")
			if humanoid and humanoid.Health > 0 then
				local hrp = character:FindFirstChild("HumanoidRootPart")
				if hrp == nil or hrp.Position.Y < fallLimit then
					if player:GetAttribute(self.Attr.Alive) == true then
						humanoid.Health = 0
						-- A Humanoid with no root part does not step its state machine, so Died may never fire: report the death directly.
						self:_onHumanoidDied(player, humanoid)
					elseif not self.ArenaPending[player] then
						if hrp then
							local from = hrp.Position
							local target = toLobbyCFrame(self:_lobbySpawn())
							character:PivotTo(target)
							self:_noteMove(player, target.Position, from)
						else
							self.Tracked[character] = nil
							self:SendToLobby(player)
						end
					end
				end
			end
		end
	end
end

function PlayerService:_onCharacterAdded(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid", 10)
	if humanoid and humanoid:IsA("Humanoid") then
		self:_applyMovement(humanoid)
		humanoid.Died:Connect(function()
			self:_onHumanoidDied(player, humanoid)
		end)
	end
	local hrp = character:WaitForChild("HumanoidRootPart", 10)
	if not hrp then
		return
	end
	if self.ArenaPending[player] then
		return
	end
	if player:GetAttribute(self.Attr.Alive) ~= true then
		local from = hrp.Position
		local target = toLobbyCFrame(self:_lobbySpawn())
		character:PivotTo(target)
		self:_noteMove(player, target.Position, from)
	end
end

function PlayerService:_onPlayerAdded(player: Player)
	self:_applyDefaults(player)
	player.CharacterAdded:Connect(function(character)
		self.Tracked[character] = player
		self:_onCharacterAdded(player, character)
	end)
	player.CharacterRemoving:Connect(function(character)
		self.Tracked[character] = nil
	end)
	task.spawn(function()
		if player.Parent == Players then
			pcall(function()
				player:LoadCharacter()
			end)
		end
	end)
end

-- Loads a fresh character and moves it to a point inside the arena.
function PlayerService:SpawnInArena(player: Player, position: any)
	if player.Parent ~= Players then
		return
	end
	local target = toVector3(position) + Vector3.new(0, ARENA_LIFT, 0)
	self.ArenaPending[player] = true
	-- Armed before the load so the old character is not judged while the new one loads.
	self:_noteMove(player, target, nil)
	local ok, err = pcall(function()
		player:LoadCharacter()
	end)
	if not ok then
		warn("[PixelRoyale] SpawnInArena LoadCharacter failed: " .. tostring(err))
	end
	local character = player.Character
	if ok and character then
		local hrp = character:WaitForChild("HumanoidRootPart", 10)
		if hrp then
			local from = hrp.Position
			character:PivotTo(CFrame.new(target))
			self:_noteMove(player, target, from)
		end
	end
	self.ArenaPending[player] = nil
end

-- Reloads a character on the lobby plaza.
function PlayerService:SendToLobby(player: Player)
	if player.Parent ~= Players then
		return
	end
	self.ArenaPending[player] = nil
	task.spawn(function()
		pcall(function()
			player:LoadCharacter()
		end)
	end)
end

-- source: Player, "Storm", or nil. Shield absorbs first except for Storm damage.
function PlayerService:ApplyDamage(target: Player, amount: number, source: any)
	if typeof(target) ~= "Instance" or not target:IsA("Player") then
		return
	end
	if typeof(amount) ~= "number" or amount ~= amount or amount <= 0 or amount == math.huge then
		return
	end
	if target:GetAttribute(self.Attr.Alive) ~= true then
		return
	end
	local character = target.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return
	end

	local isStorm = source == "Storm"
	local remaining = amount
	if not isStorm then
		local shield = target:GetAttribute(self.Attr.Shield)
		if typeof(shield) == "number" and shield > 0 then
			local absorbed = math.min(shield, remaining)
			target:SetAttribute(self.Attr.Shield, shield - absorbed)
			remaining -= absorbed
		end
	end

	if typeof(source) == "Instance" and source:IsA("Player") then
		humanoid:SetAttribute("LastDamagerUserId", source.UserId)
	elseif isStorm then
		humanoid:SetAttribute("LastDamagerUserId", nil)
	end

	if remaining > 0 then
		humanoid:TakeDamage(remaining)
	end
end

function PlayerService:Start()
	local accum = 0
	RunService.Heartbeat:Connect(function(dt)
		accum += dt
		if accum < WATCH_INTERVAL then
			return
		end
		accum = 0
		self:_watchCharacters()
	end)

	local returnEvent = self.Net.Event("RequestReturnToLobby")
	returnEvent.OnServerEvent:Connect(function(player)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			return
		end
		if not self.ReturnLimiter:Check(player) then
			return
		end
		if player:GetAttribute(self.Attr.Alive) == true then
			return
		end
		self:SendToLobby(player)
	end)

	Players.PlayerAdded:Connect(function(player)
		self:_onPlayerAdded(player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		self.PlayerLeft:Fire(player)
		self.ReturnLimiter:Remove(player)
		self.ArenaPending[player] = nil
	end)
	for _, player in Players:GetPlayers() do
		task.spawn(function()
			self:_onPlayerAdded(player)
		end)
	end
end

return PlayerService
