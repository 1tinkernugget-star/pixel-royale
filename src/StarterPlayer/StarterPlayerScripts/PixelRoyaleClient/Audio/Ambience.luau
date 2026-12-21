-- Ambience (client, ARCHITECTURE section 75): the storm wind (a loop on the Sfx bus) and the storm's hurt cue.
-- Update(dt, ctx) runs at 15 Hz from AudioController. ctx = { active, alive, pos, center, radius }: active = a match is in
-- progress and the player takes part; center / radius = the storm circle now (nil = no storm). Wind: full when the
-- position is inside the storm (outside the circle), silent farther than Wind.range inside the safe zone, nothing when
-- not active (the lobby). StormHit cue while an alive player is inside the storm.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AudioConfig = require(ReplicatedStorage.PixelRoyale.Config.AudioConfig)
local Mixer = require(script.Parent.Mixer)

-- Loop in milliseconds: 0.5 s .. 2.0 s of the swell. Chosen with GetWaveformAsync in Edit: the level is about equal at
-- both ends (RMS 0.059 at 0.5 s and 0.057 at 2.0 s); the file itself starts and ends almost silent.
local LOOP_REGION = NumberRange.new(500, 2000)
local HURT_GAP = 0.5
local FOLLOW = 3 -- level easing per second

local Ambience = {}
Ambience.__index = Ambience

function Ambience.new(graph, cues)
	local self = setmetatable({}, Ambience)
	self.Graph = graph
	self.Cues = cues
	self.Level = 0
	self.LastHit = -math.huge
	local wind = Instance.new("AudioPlayer")
	wind.Name = "Wind"
	wind.Asset = AudioConfig.Wind.id
	wind.Looping = true
	wind.LoopRegion = LOOP_REGION
	wind.Volume = 0
	wind.Parent = graph.Folder
	Mixer.Wire(graph, wind, graph.Sfx)
	self.Wind = wind
	return self
end

function Ambience:Update(dt: number, ctx: any)
	local W = AudioConfig.Wind
	local target = 0
	local outside = false
	if ctx.active and ctx.pos and ctx.center and ctx.radius then
		local dx = ctx.pos.X - ctx.center.X
		local dz = ctx.pos.Z - ctx.center.Z
		local d = math.sqrt(dx * dx + dz * dz) - ctx.radius -- > 0: in the storm
		if d >= 0 then
			target = 1
			outside = true
		else
			target = math.max(0, 1 + d / W.range)
		end
	end
	self.Level += (target - self.Level) * math.min(1, dt * FOLLOW)
	local volume = self.Level * W.volume
	local wind = self.Wind
	if volume < 0.01 then
		if wind.IsPlaying then wind:Stop() end
	else
		if not wind.IsPlaying then
			wind.TimePosition = 0
			wind:Play()
		end
		wind.Volume = math.min(volume, 10)
	end

	if outside and ctx.alive then
		local now = os.clock()
		if now - self.LastHit >= HURT_GAP then
			self.LastHit = now
			self.Cues:Play("StormHit")
		end
	end
end

return Ambience