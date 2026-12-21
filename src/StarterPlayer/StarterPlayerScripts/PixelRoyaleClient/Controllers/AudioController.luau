-- AudioController (Priority 37, ARCHITECTURE section 75): owns the client audio graph (SoundService.PR_Audio), plays the
-- cues that AudioCue.Play asks for, the music states, the storm wind and footsteps, and the game events (GameEvents).
-- One shared Heartbeat: the listener follows the camera look point; the 15 Hz work (footsteps, wind) runs in it too.
-- Side effects only in Init/Start, so require is safe in Edit mode.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

local AudioController = {
	Name = "AudioController",
	Priority = 37,
}

local TICK = 1 / 15
local PRELOAD_WAIT_MAX = 10
local QUEUE_TICKS = 5
local GAIN_KEYS = { "MasterVolume", "MusicVolume", "SfxVolume", "UiVolume" }

function AudioController:Init(registry)
	self.Registry = registry
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	local audio = script.Parent.Parent:WaitForChild("Audio", 10)
	self.Config = require(pr.Config.AudioConfig)
	self.SettingsState = require(pr:WaitForChild("SettingsState", 10))
	self.AudioCue = require(pr:WaitForChild("AudioCue", 10))
	local Mixer = require(audio:WaitForChild("Mixer", 10))
	local Cues = require(audio:WaitForChild("Cues", 10))
	local Music = require(audio:WaitForChild("Music", 10))
	local Ambience = require(audio:WaitForChild("Ambience", 10))
	local Footsteps = require(audio:WaitForChild("Footsteps", 10))
	self.GameEvents = require(audio:WaitForChild("GameEvents", 10))
	self.Mixer = Mixer

	self.Graph = Mixer.Build(SoundService, workspace.Terrain)
	self.Cues = Cues.new(self.Graph)
	self.Music = Music.new(self.Graph)
	self.Music.OnStingEnd = function()
		self:Refresh()
	end
	self.Ambience = Ambience.new(self.Graph, self.Cues)
	self.Footsteps = Footsteps.new(self.Cues)
	self.Stops = {}
	self.Accum = 0
	self.MaxAlive = 0
	self.LastHarvest = nil
	self.AudioCue.SetHandler(function(name, position, opts)
		self.Cues:Play(name, position, opts)
	end)
end

-- Roblox's own character sounds (footsteps, jumps, landings) would play outside the volume settings and on top of ours.
-- Their script is switched off here (a same-named empty script in StarterPlayerScripts is replaced by the engine in Play),
-- and the Sound objects it had already made in characters are removed.
function AudioController:_silenceRobloxSounds()
	local me = Players.LocalPlayer
	task.spawn(function()
		local scripts = me:WaitForChild("PlayerScripts", 30)
		local default = scripts and scripts:WaitForChild("RbxCharacterSounds", 30)
		if default and default:IsA("LocalScript") then
			default.Enabled = false
		end
		for _, plr in Players:GetPlayers() do
			local root = plr.Character and plr.Character:FindFirstChild("HumanoidRootPart")
			if root then
				for _, s in root:GetChildren() do
					if s:IsA("Sound") and string.find(s.SoundId, "^rbxasset://sounds/") then
						s:Destroy()
					end
				end
			end
		end
	end)
end

function AudioController:_listenerPos(): Vector3?
	local cam = self.Registry and self.Registry.CameraController
	local p = cam and cam.Pos
	if typeof(p) == "Vector3" then
		return p
	end
	local camera = workspace.CurrentCamera
	if camera then
		return camera.CFrame.Position
	end
	return nil
end

-- The one Heartbeat: listener placement every frame, footsteps and wind at 15 Hz.
function AudioController:_step(dt: number)
	local pos = self:_listenerPos()
	if pos then
		self.Graph.ListenerAnchor.WorldCFrame = CFrame.new(pos)
	end
	self.Cues.ListenerPos = pos
	self.Accum += dt
	if self.Accum < TICK then return end
	local tick = self.Accum
	self.Accum = 0
	self.Footsteps:Update(tick, Players.LocalPlayer)
	self.Ambience:Update(tick, self:_context(pos))
	self:_queueTick()
end

-- One tick per second for a queued player during the last QUEUE_TICKS seconds of the countdown.
function AudioController:_queueTick()
	local state = self:_state()
	if state == nil or state:GetAttribute("Phase") ~= "Countdown" or Players.LocalPlayer:GetAttribute("Queued") ~= true then
		self.LastTick = nil
		return
	end
	local left = math.ceil((tonumber(state:GetAttribute("PhaseEndsAt")) or 0) - workspace:GetServerTimeNow())
	if left >= 1 and left <= QUEUE_TICKS and left ~= self.LastTick then
		self.LastTick = left
		self.Cues:Play("QueueTick", nil, { pitch = if left == 1 then 1.25 else 1 })
	end
end

-- What the ambience needs right now.
function AudioController:_context(listenerPos: Vector3?): any
	local me = Players.LocalPlayer
	local state = self:_state()
	local phase = state and state:GetAttribute("Phase")
	local active = me:GetAttribute("InMatch") == true and phase == "InProgress"
	local alive = me:GetAttribute("Alive") == true
	local center, radius = nil, nil
	local storm = self.Registry and self.Registry.StormController
	if active and storm and storm.GetCircle then
		local ok, c, r = pcall(storm.GetCircle, storm)
		if ok and typeof(c) == "Vector3" and type(r) == "number" then
			center, radius = c, r
		end
	end
	local pos = listenerPos
	local char = me.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if alive and root then
		pos = root.Position
	end
	return { active = active, alive = alive, pos = pos, center = center, radius = radius }
end

function AudioController:_state(): Folder?
	local pr = ReplicatedStorage:FindFirstChild("PixelRoyale")
	return pr and pr:FindFirstChild("State")
end

-- Music state the game wants now: Lobby (not in a match), Final (few left or late storm), else Match.
function AudioController:_desiredMusic(): string
	local me = Players.LocalPlayer
	local state = self:_state()
	if me:GetAttribute("InMatch") ~= true or state == nil then
		return "Lobby"
	end
	if state:GetAttribute("Phase") == "InProgress" then
		local storm = tonumber(state:GetAttribute("StormPhase")) or 0
		local alive = tonumber(state:GetAttribute("AliveCount")) or 0
		if storm >= 4 then
			return "Final"
		end
		if alive <= self.Config.FinalAlive and self.MaxAlive > self.Config.FinalAlive then
			return "Final"
		end
	end
	return "Match"
end

-- Applies the music rules: the desired state, and paused while the Master or Music volume is 0.
function AudioController:Refresh()
	local SS = self.SettingsState
	local gain = self.Config.Gain
	local audible = gain(tonumber(SS.Get("MasterVolume")) or 0) > 0 and gain(tonumber(SS.Get("MusicVolume")) or 0) > 0
	self.Music:SetAudible(audible)
	self.Music:Set(self:_desiredMusic())
end

function AudioController:PlayVictory()
	self.Music:Sting("Victory")
end

function AudioController:_applyGains()
	local SS = self.SettingsState
	self.Mixer.ApplyGains(self.Graph, function(key)
		return SS.Get(key)
	end)
	self:Refresh()
end

function AudioController:_watch()
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 30)
	if pr == nil then return end
	local state = pr:WaitForChild("State", 60)
	if state == nil then return end
	self.MaxAlive = tonumber(state:GetAttribute("AliveCount")) or 0
	local me = Players.LocalPlayer
	me.AttributeChanged:Connect(function(name)
		if name == "InMatch" or name == "Alive" then
			self:Refresh()
		end
	end)
	state.AttributeChanged:Connect(function(name)
		if name == "MatchId" then
			self.MaxAlive = 0
		elseif name == "AliveCount" then
			self.MaxAlive = math.max(self.MaxAlive, tonumber(state:GetAttribute("AliveCount")) or 0)
		end
		self:Refresh()
	end)
	self:Refresh()
end

-- Studio test function PlayerGui.PR_DevClient.AudioInfo (BindableFunction).
function AudioController:Info(): any
	local g = self.Graph
	return {
		buses = { Master = g.Master.Volume, Music = g.Music.Volume, Sfx = g.Sfx.Volume, Ui = g.Ui.Volume },
		music = self.Music:GetState(),
		counts = self.Cues:Stats(),
		voices = self.Cues:VoiceCount(),
		playing = self.Cues:Playing(),
		peak = g.Analyzer.PeakLevel,
	}
end

function AudioController:_bindDev()
	if not RunService:IsStudio() then return end
	local player = Players.LocalPlayer
	local pg = player:FindFirstChildOfClass("PlayerGui") or player:WaitForChild("PlayerGui", 10)
	if pg == nil then return end
	local dev = pg:FindFirstChild("PR_DevClient")
	if dev == nil then
		dev = Instance.new("Folder")
		dev.Name = "PR_DevClient"
		dev.Parent = pg
	end
	local old = dev:FindFirstChild("AudioInfo")
	if old then old:Destroy() end
	local bf = Instance.new("BindableFunction")
	bf.Name = "AudioInfo"
	bf.OnInvoke = function()
		return self:Info()
	end
	bf.Parent = dev
end

function AudioController:Start()
	self:_silenceRobloxSounds()
	for _, key in GAIN_KEYS do
		table.insert(self.Stops, self.SettingsState.Observe(key, function()
			self:_applyGains()
		end))
	end
	RunService.Heartbeat:Connect(function(dt)
		self:_step(dt)
	end)
	task.spawn(function()
		self:_watch()
	end)
	task.spawn(function()
		self.GameEvents.Bind(self)
	end)
	-- Preload after the lobby is up (PR_ClientReady is set by the client Main after every Start).
	task.spawn(function()
		local me = Players.LocalPlayer
		local waited = 0
		while me:GetAttribute("PR_ClientReady") ~= true and waited < PRELOAD_WAIT_MAX do
			task.wait(0.25)
			waited += 0.25
		end
		self.Cues:Preload()
	end)
	self:_bindDev()
end

return AudioController