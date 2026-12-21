-- StormService (server, Priority 30): shrinking storm circle, drives State Storm* attributes and storm damage.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local StormService = {
	Name = "StormService",
	Priority = 30,
}

local TWO_PI = math.pi * 2

-- Circle at time t for segment seg: from (fx, fz, fr) to (tx, tz, tr) over [s0, s1].
local function circleAt(seg, t: number): (number, number, number)
	local a = 0
	if seg.s1 > seg.s0 then
		a = math.clamp((t - seg.s0) / (seg.s1 - seg.s0), 0, 1)
	end
	return seg.fx + (seg.tx - seg.fx) * a, seg.fz + (seg.tz - seg.fz) * a, seg.fr + (seg.tr - seg.fr) * a
end

function StormService:Init(registry)
	self.Registry = registry
	local shared = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	self.Constants = require(shared.Constants)
	self.Net = require(shared.Net)
	local Signal = require(shared.Util.Signal)
	self.StormConfig = require(shared.Config.StormConfig)
	self.MatchConfig = require(shared.Config.MatchConfig)
	self.SA = self.Constants.StateAttr
	self.PA = self.Constants.PlayerAttr
	self.FinalPhaseFinished = Signal.new()
	self.PhaseStarted = Signal.new()
	self.Rng = Random.new()
	self.Active = false
	self.Seg = nil
	self.PhaseIndex = 0
	self.Dps = 0
	self.Stage = "announce"
	self.NextAt = 0
	self.Tick = 0.5
	self.Thread = nil
end

function StormService:_stateFolder()
	local shared = ReplicatedStorage:FindFirstChild("PixelRoyale")
	return shared and shared:FindFirstChild("State")
end

function StormService:_writeAttrs()
	local state = self:_stateFolder()
	if not state then
		return
	end
	local s = self.Seg
	local SA = self.SA
	state:SetAttribute(SA.StormPhase, self.PhaseIndex)
	state:SetAttribute(SA.StormCenterX, s and s.fx or 0)
	state:SetAttribute(SA.StormCenterZ, s and s.fz or 0)
	state:SetAttribute(SA.StormRadius, s and s.fr or 0)
	state:SetAttribute(SA.StormTargetX, s and s.tx or 0)
	state:SetAttribute(SA.StormTargetZ, s and s.tz or 0)
	state:SetAttribute(SA.StormTargetRadius, s and s.tr or 0)
	state:SetAttribute(SA.StormShrinkStart, s and s.s0 or 0)
	state:SetAttribute(SA.StormShrinkEnd, s and s.s1 or 0)
	state:SetAttribute(SA.StormDamage, self.Dps)
end

-- center: Vector3 (XZ used), initialRadius: studs. Starts the phase loop.
function StormService:Begin(center: Vector3, initialRadius: number)
	self:Stop()
	if typeof(center) ~= "Vector3" or type(initialRadius) ~= "number" or initialRadius <= 0 then
		return
	end
	local useStudio = RunService:IsStudio() and self.MatchConfig.FastTimersInStudio == true
	local phases = self.StormConfig.Phases
	if useStudio and self.StormConfig.StudioPhases then
		phases = self.StormConfig.StudioPhases
	end
	self.Phases = phases
	self.InitialRadius = initialRadius
	self.Tick = self.StormConfig.TickSeconds or 0.5
	self.Seg = {
		fx = center.X, fz = center.Z, fr = initialRadius,
		tx = center.X, tz = center.Z, tr = initialRadius,
		s0 = 0, s1 = 0,
	}
	self.PhaseIndex = 0
	self.Dps = 0
	self.Stage = "announce"
	self.NextAt = workspace:GetServerTimeNow()
	self.Active = true
	self:_writeAttrs()
	self.Thread = task.spawn(function()
		self:_loop()
	end)
end

-- Cancels the loop and clears the Storm* State attributes.
function StormService:Stop()
	self.Active = false
	if self.Thread then
		task.cancel(self.Thread)
		self.Thread = nil
	end
	self.Seg = nil
	self.PhaseIndex = 0
	self.Dps = 0
	self:_writeAttrs()
end

-- Returns (centerXZ as Vector3, radius) at time t, or nil when inactive.
function StormService:GetCircle(t)
	if not self.Active or not self.Seg then
		return nil
	end
	local x, z, r = circleAt(self.Seg, t or workspace:GetServerTimeNow())
	return Vector3.new(x, 0, z), r
end

function StormService:_announce(now: number)
	self.PhaseIndex += 1
	local ph = self.Phases[self.PhaseIndex]
	local fx, fz, fr = circleAt(self.Seg, now)
	local nr = math.clamp(ph.radiusFraction, 0, 1) * self.InitialRadius
	local ang = self.Rng:NextNumber() * TWO_PI
	local dist = self.Rng:NextNumber() * math.max(0, fr - nr)
	local tx = fx + math.cos(ang) * dist
	local tz = fz + math.sin(ang) * dist
	local shrink = math.max(ph.shrink, 0.01)
	local s0 = now + ph.wait
	self.Seg = {
		fx = fx, fz = fz, fr = fr,
		tx = tx, tz = tz, tr = nr,
		s0 = s0, s1 = s0 + shrink,
	}
	self.Dps = ph.dps
	self.Stage = "shrink"
	self.NextAt = s0
	self:_writeAttrs()
	self.Net.Event("MatchEvent"):FireAllClients("StormPhase", {
		phase = self.PhaseIndex,
		waitSeconds = ph.wait,
		shrinkSeconds = ph.shrink,
	})
end

function StormService:_finishShrink()
	local s = self.Seg
	self.Seg = {
		fx = s.tx, fz = s.tz, fr = s.tr,
		tx = s.tx, tz = s.tz, tr = s.tr,
		s0 = 0, s1 = 0,
	}
	self.Stage = "announce"
	self:_writeAttrs()
end

function StormService:_applyDamage(now: number)
	local cx, cz, r = circleAt(self.Seg, now)
	local ps = self.Registry.PlayerService
	local amount = self.Dps * self.Tick
	for _, player in Players:GetPlayers() do
		if player:GetAttribute(self.PA.Alive) == true then
			local character = player.Character
			local hrp = character and character:FindFirstChild("HumanoidRootPart")
			if hrp then
				local dx = hrp.Position.X - cx
				local dz = hrp.Position.Z - cz
				if math.sqrt(dx * dx + dz * dz) > r then
					ps:ApplyDamage(player, amount, "Storm")
				end
			end
		end
	end
end

-- Single loop task: phase schedule (wait, shrink) and storm damage every Tick seconds.
function StormService:_loop()
	while self.Active do
		local now = workspace:GetServerTimeNow()
		if self.Stage == "announce" then
			if self.PhaseIndex >= #self.Phases then
				self.Stage = "done"
				task.defer(function()
					self.FinalPhaseFinished:Fire()
				end)
			else
				self:_announce(now)
			end
		elseif self.Stage == "shrink" and now >= self.NextAt then
			self.Stage = "shrinking"
			self.NextAt = self.Seg.s1
			task.defer(function()
				self.PhaseStarted:Fire(self.PhaseIndex)
			end)
		elseif self.Stage == "shrinking" and now >= self.NextAt then
			self:_finishShrink()
		end
		if self.Seg and self.PhaseIndex >= 1 and self.Dps > 0 then
			self:_applyDamage(now)
		end
		task.wait(self.Tick)
	end
end

function StormService:Start()
end

return StormService
