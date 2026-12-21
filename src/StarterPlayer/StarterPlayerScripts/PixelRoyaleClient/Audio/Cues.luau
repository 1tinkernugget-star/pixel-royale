-- Cues (client, ARCHITECTURE section 75): plays one cue of Config.AudioConfig.Cues on the graph from Mixer.
-- Voices: an AudioPlayer per voice, made once (lazily, or by Preload) with its Asset already set. A cue with a range is
-- 3D when it is played with a position (AudioEmitter in its own Attachment, distance curve from the range); otherwise it
-- plays on its bus. Gaps, the random pitch, the per-cue voice count and the 24-sound limit are applied here.
-- Never yields in Play and never errors; a missing cue name does nothing.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AudioConfig = require(ReplicatedStorage.PixelRoyale.Config.AudioConfig)
local Mixer = require(script.Parent.Mixer)

local MAX_ACTIVE = 24
local PRELOAD_BATCH = 6
local PRELOAD_WAIT = 0.2

local Cues = {}
Cues.__index = Cues

function Cues.new(graph)
	local self = setmetatable({}, Cues)
	self.Graph = graph
	self.Pools = {}      -- key (cue .. "|2D" / "|3D") -> list of voices
	self.Voices = {}     -- every voice made
	self.LastStart = {}  -- cue -> os.clock() of its last start (gap)
	self.Counts = {}     -- cue -> plays (dev)
	self.ListenerPos = nil
	return self
end

local function busOf(graph, name: string?): Instance
	if name == "Ui" then return graph.Ui end
	return graph.Sfx
end

function Cues:_makeVoice(name: string, cue, positional: boolean, pool): any
	local g = self.Graph
	local ids = cue.ids
	local idx = #pool + 1
	local player = Instance.new("AudioPlayer")
	player.Name = name .. "_" .. tostring(idx)
	player.Asset = ids[(idx - 1) % #ids + 1]
	player.Looping = false
	player.Volume = 1
	player.Parent = g.Folder
	local voice = { player = player, startedAt = -math.huge, name = name }
	if positional then
		local anchor = Mixer.Anchor(g, Vector3.zero)
		local emitter = Instance.new("AudioEmitter")
		emitter.Name = "Emitter"
		emitter.AudioInteractionGroup = Mixer.Group
		local r = cue.range
		pcall(function()
			emitter:SetDistanceAttenuation({ [0] = 1, [r / 3] = 0.6, [r] = 0 })
		end)
		emitter.Parent = anchor
		Mixer.Wire(g, player, emitter)
		voice.anchor = anchor
	else
		Mixer.Wire(g, player, busOf(g, cue.bus))
	end
	table.insert(pool, voice)
	table.insert(self.Voices, voice)
	return voice
end

-- Stops the oldest playing voices so that at most MAX_ACTIVE play together (keep = the voice about to play).
function Cues:_limitActive(keep)
	local playing = {}
	for _, v in self.Voices do
		if v ~= keep and v.player.IsPlaying then
			table.insert(playing, v)
		end
	end
	table.sort(playing, function(a, b)
		return a.startedAt < b.startedAt
	end)
	while #playing >= MAX_ACTIVE do
		local v = table.remove(playing, 1)
		v.player:Stop()
	end
end

-- position: a Vector3 for a world sound (ignored for cues without a range). opts: { volume = m, pitch = m } multipliers.
function Cues:Play(name: string, position: Vector3?, opts: any?): boolean
	local cue = AudioConfig.Cues[name]
	if cue == nil then return false end
	local now = os.clock()
	local last = self.LastStart[name]
	if last and now - last < (cue.gap or 0) then return false end

	local positional = position ~= nil and cue.range ~= nil
	if positional then
		local lp = self.ListenerPos
		if lp == nil then return false end
		local d = position - lp
		if d:Dot(d) > cue.range * cue.range then return false end
	end

	local key = name .. (positional and "|3D" or "|2D")
	local pool = self.Pools[key]
	if pool == nil then
		pool = {}
		self.Pools[key] = pool
	end

	-- A free voice (from a random start so repeats vary); else a new one while the cue has room; else the oldest restarts.
	local voice = nil
	local n = #pool
	if n > 0 then
		local start = math.random(n)
		for k = 0, n - 1 do
			local v = pool[(start + k - 1) % n + 1]
			if not v.player.IsPlaying then
				voice = v
				break
			end
		end
	end
	if voice == nil and n < math.max(1, cue.voices or 1) then
		voice = self:_makeVoice(name, cue, positional, pool)
	end
	if voice == nil then
		voice = pool[1]
		for _, v in pool do
			if v.startedAt < voice.startedAt then voice = v end
		end
	end

	self:_limitActive(voice)
	self.LastStart[name] = now
	self.Counts[name] = (self.Counts[name] or 0) + 1

	local op = type(opts) == "table" and opts or {}
	local pitchRange = cue.pitch or { 1, 1 }
	local speed = pitchRange[1] + (pitchRange[2] - pitchRange[1]) * math.random()
	speed *= tonumber(op.pitch) or 1
	local volume = (cue.volume or 1) * (tonumber(op.volume) or 1)

	local p = voice.player
	if p.IsPlaying then p:Stop() end
	p.Volume = math.clamp(volume, 0, 10)
	p.PlaybackSpeed = math.clamp(speed, 0, 20)
	p.TimePosition = cue.at or 0
	if positional and voice.anchor then
		voice.anchor.WorldPosition = position
	end
	voice.startedAt = now
	p:Play()
	return true
end

-- Makes every voice of every cue (cue.voices each), in batches of PRELOAD_BATCH with a wait between batches.
-- Yields: call it from a spawned thread. Nothing plays.
function Cues:Preload()
	local names = {}
	for name in AudioConfig.Cues do
		table.insert(names, name)
	end
	table.sort(names)
	local batch = 0
	for _, name in names do
		local cue = AudioConfig.Cues[name]
		local positional = cue.range ~= nil
		local key = name .. (positional and "|3D" or "|2D")
		local pool = self.Pools[key]
		if pool == nil then
			pool = {}
			self.Pools[key] = pool
		end
		local target = math.max(1, cue.voices or 1)
		while #pool < target do
			self:_makeVoice(name, cue, positional, pool)
			batch += 1
			if batch % PRELOAD_BATCH == 0 then
				task.wait(PRELOAD_WAIT)
			end
		end
	end
end

function Cues:Playing(): number
	local n = 0
	for _, v in self.Voices do
		if v.player.IsPlaying then n += 1 end
	end
	return n
end

function Cues:VoiceCount(): number
	return #self.Voices
end

function Cues:Stats(): { [string]: number }
	local c = {}
	for k, v in self.Counts do
		c[k] = v
	end
	return c
end

return Cues