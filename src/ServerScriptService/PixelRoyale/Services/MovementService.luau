-- MovementService (server, Priority 85): RequestMoveState(state) from the client MovementController puts the
-- player's sprint / slide state on their character as the MoveState attribute ("Sprint" | "Slide"; nil = walking),
-- so every client draws the run and slide poses. The speed itself is simulated by the owning client like all
-- character movement. AntiCheatService checks the resulting positions (speed, height, walls) on the server.
local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')

local MovementService = {
    Name = 'MovementService',
    Priority = 85,
}

local STATES = { None = true, Sprint = true, Slide = true }

function MovementService:Init(registry)
    self.Registry = registry
    local shared = ReplicatedStorage:WaitForChild('PixelRoyale', 10)
    self.Constants = require(shared.Constants)
    self.Net = require(shared.Net)
    -- A state change costs one token: sprint / stop / slide while fighting stays well under 8 a second.
    self.Limiter = require(shared.Util.RateLimiter).new(8, 12)
    self.Attr = (self.Constants.CharAttr and self.Constants.CharAttr.MoveState) or 'MoveState'
end

function MovementService:_onState(player: any, state: any)
    if typeof(player) ~= 'Instance' or not player:IsA('Player') then
        return
    end
    if type(state) ~= 'string' or not STATES[state] then
        return
    end
    if not self.Limiter:Check(player) then
        return
    end
    local character = player.Character
    local humanoid = character and character:FindFirstChildOfClass('Humanoid')
    if not humanoid then
        return
    end
    if humanoid.Health <= 0 then
        state = 'None'
    end
    character:SetAttribute(self.Attr, if state == 'None' then nil else state)
end

function MovementService:Start()
    self.Net.Event('RequestMoveState').OnServerEvent:Connect(function(player, state)
        self:_onState(player, state)
    end)
    Players.PlayerRemoving:Connect(function(player)
        self.Limiter:Remove(player)
    end)
end

return MovementService
