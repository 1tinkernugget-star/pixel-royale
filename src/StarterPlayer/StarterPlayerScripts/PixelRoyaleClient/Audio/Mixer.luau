-- Mixer (client, ARCHITECTURE section 75): builds the audio graph of the game once, in SoundService.PR_Audio.
--   voices -> Sfx / Ui / Music faders -> Master fader -> AudioLimiter -> AudioDeviceOutput
--   Master also feeds an AudioAnalyzer (used by the Studio test AudioInfo only).
--   3D sounds: AudioEmitter (interaction group "PR") in a world Attachment; one AudioListener (group "PR") at the
--   look point of the camera, wired into the Sfx fader. The engine's own listener and output are left alone.
-- Construction only: no connections and nothing runs at require time.
local SoundService = game:GetService("SoundService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AudioConfig = require(ReplicatedStorage.PixelRoyale.Config.AudioConfig)

local GROUP = "PR"
local Mixer = {}
Mixer.Group = GROUP

local function newFader(name: string, parent: Instance, volume: number): AudioFader
	local f = Instance.new("AudioFader")
	f.Name = name
	f.Volume = volume
	f.Parent = parent
	return f
end

-- Wire from source (its output pin) to target (its input pin). Every link of the graph goes through here.
function Mixer.Wire(graph, source: Instance, target: Instance, sourcePin: string?, targetPin: string?): Wire
	local w = Instance.new("Wire")
	w.SourceInstance = source
	w.TargetInstance = target
	if sourcePin then w.SourceName = sourcePin end
	if targetPin then w.TargetName = targetPin end
	w.Parent = graph.Folder
	table.insert(graph.Wires, w)
	return w
end

-- An Attachment in the world (anchorParent, Terrain) at position. Used by emitters and the listener.
function Mixer.Anchor(graph, position: Vector3): Attachment
	local a = Instance.new("Attachment")
	a.Name = "PR_Anchor"
	a.WorldPosition = position
	a.Parent = graph.AnchorParent
	table.insert(graph.Anchors, a)
	return a
end

-- parent: where the PR_Audio folder goes (SoundService live, a temporary Folder in tests).
-- anchorParent: where the world attachments go (workspace.Terrain).
function Mixer.Build(parent: Instance?, anchorParent: Instance?)
	local folder = Instance.new("Folder")
	folder.Name = "PR_Audio"
	folder.Parent = parent or SoundService
	local graph = {
		Folder = folder,
		AnchorParent = anchorParent or workspace.Terrain,
		Wires = {},
		Anchors = {},
	}

	local output = Instance.new("AudioDeviceOutput")
	output.Name = "Output"
	output.Parent = folder
	local limiter = Instance.new("AudioLimiter")
	limiter.Name = "Limiter"
	limiter.MaxLevel = -1
	limiter.Release = 0.01
	limiter.Parent = folder
	graph.Output = output
	graph.Limiter = limiter

	graph.Master = newFader("Master", folder, 1)
	graph.Sfx = newFader("Sfx", folder, 1)
	graph.Ui = newFader("Ui", folder, 1)
	graph.Music = newFader("Music", folder, 1)

	local analyzer = Instance.new("AudioAnalyzer")
	analyzer.Name = "Analyzer"
	analyzer.SpectrumEnabled = false
	analyzer.Parent = folder
	graph.Analyzer = analyzer

	Mixer.Wire(graph, graph.Master, limiter)
	Mixer.Wire(graph, limiter, output)
	Mixer.Wire(graph, graph.Sfx, graph.Master)
	Mixer.Wire(graph, graph.Ui, graph.Master)
	Mixer.Wire(graph, graph.Music, graph.Master)
	Mixer.Wire(graph, graph.Master, analyzer)

	graph.ListenerAnchor = Mixer.Anchor(graph, Vector3.zero)
	local listener = Instance.new("AudioListener")
	listener.Name = "Listener"
	listener.AudioInteractionGroup = GROUP
	listener.Parent = graph.ListenerAnchor
	graph.Listener = listener
	Mixer.Wire(graph, listener, graph.Sfx)

	return graph
end

-- get(key) -> the setting value (0..100). Bus volumes are AudioConfig.Gain (squared), so 100 = unity.
function Mixer.ApplyGains(graph, get: (string) -> any)
	local function g(key: string): number
		return AudioConfig.Gain(tonumber(get(key)) or 0)
	end
	graph.Master.Volume = g("MasterVolume")
	graph.Sfx.Volume = g("SfxVolume")
	graph.Ui.Volume = g("UiVolume")
	graph.Music.Volume = g("MusicVolume")
end

function Mixer.Destroy(graph)
	if graph.Folder then graph.Folder:Destroy() end
	for _, a in graph.Anchors do
		a:Destroy()
	end
	graph.Anchors = {}
end

return Mixer