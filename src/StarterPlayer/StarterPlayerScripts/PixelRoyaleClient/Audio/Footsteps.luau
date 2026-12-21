-- Footsteps (client, ARCHITECTURE section 75): one Footstep per AudioConfig.StepStuds walked on the ground, for every
-- character. Update(dt, localPlayer) runs at 15 Hz from AudioController. The own steps have no position (the bus);
-- the others are positional, and Cues drops those farther than the cue's range from the listener (squared test).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AudioConfig = require(ReplicatedStorage.PixelRoyale.Config.AudioConfig)

local MAX_STEP_SQ = 100 -- a move of more than 10 studs in one tick is a teleport: no steps

local Footsteps = {}
Footsteps.__index = Footsteps

function Footsteps.new(cues)
	local self = setmetatable({}, Footsteps)
	self.Cues = cues
	self.States = setmetatable({}, { __mode = "k" })
	return self
end

function Footsteps:Update(_dt: number, localPlayer: Player?)
	local step = AudioConfig.StepStuds
	for _, plr in Players:GetPlayers() do
		local char = plr.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		local st = self.States[plr]
		if st == nil then
			st = { Char = nil, Last = nil, Acc = 0 }
			self.States[plr] = st
		end
		if root == nil or hum == nil or hum.Health <= 0 or hum.FloorMaterial == Enum.Material.Air or st.Char ~= char
			or char:GetAttribute("MoveState") == "Slide" then -- a slide has its own sound
			st.Char = char
			st.Last = root and root.Position or nil
			st.Acc = 0
		else
			local pos = root.Position
			local last = st.Last
			if last then
				local dx = pos.X - last.X
				local dz = pos.Z - last.Z
				local dsq = dx * dx + dz * dz
				if dsq < MAX_STEP_SQ then
					st.Acc += math.sqrt(dsq)
				end
			end
			st.Last = pos
			if st.Acc >= step then
				st.Acc = math.min(st.Acc - step, step)
				if plr == localPlayer then
					self.Cues:Play("Footstep")
				else
					self.Cues:Play("Footstep", pos)
				end
			end
		end
	end
end

return Footsteps