-- FxCast (server ModuleScript, sibling of Services): sends a combat effect only to players who can see or hear it.
-- Near(remote, kind, data, posA, posB?) keeps the wire format of FireAllClients: remote:FireClient(player, kind, data).
-- Spectators (in a match, not alive) always get it. Everybody else gets it when their root is within FxRadius (flat)
-- of posA or posB. Radius comes from SecurityConfig.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local FxCast = {}

local DEFAULT_RADIUS = 260
local radiusCache = nil
local attrCache = nil

local function radius(): number
	if radiusCache == nil then
		radiusCache = DEFAULT_RADIUS
		local config = script.Parent:FindFirstChild("SecurityConfig")
		if config and config:IsA("ModuleScript") then
			local ok, cfg = pcall(require, config)
			if ok and type(cfg) == "table" and type(cfg.FxRadius) == "number" then
				radiusCache = cfg.FxRadius
			end
		end
	end
	return radiusCache
end

local function playerAttr()
	if attrCache == nil then
		attrCache = require(ReplicatedStorage:WaitForChild("PixelRoyale", 10).Constants).PlayerAttr
	end
	return attrCache
end

local function flatNear(p: Vector3, centre: Vector3, r: number): boolean
	local dx = p.X - centre.X
	local dz = p.Z - centre.Z
	return dx * dx + dz * dz <= r * r
end

function FxCast.Near(remote: any, kind: string, data: any, posA: Vector3?, posB: Vector3?)
	if remote == nil then
		return
	end
	local r = radius()
	local attrs = playerAttr()
	for _, player in Players:GetPlayers() do
		local send = false
		if player:GetAttribute(attrs.InMatch) == true and player:GetAttribute(attrs.Alive) ~= true then
			send = true
		else
			local character = player.Character
			local hrp = character and character:FindFirstChild("HumanoidRootPart")
			if hrp and hrp:IsA("BasePart") then
				local p = hrp.Position
				send = (posA ~= nil and flatNear(p, posA, r)) or (posB ~= nil and flatNear(p, posB, r))
			end
		end
		if send then
			remote:FireClient(player, kind, data)
		end
	end
end

return FxCast
