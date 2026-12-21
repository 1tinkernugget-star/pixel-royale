-- Music (client, ARCHITECTURE section 75): two AudioPlayer decks on the Music fader, crossfaded by tweening Volume.
-- Set(name): a state from Config.AudioConfig.Music plays its tracks in turn (a single track loops). Sting(name): a
-- once-state (Victory) that ends by itself and then calls OnStingEnd. SetAudible(false) stops the decks and remembers
-- the position (a 0 Master or Music volume pauses music instead of running it silently).
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AudioConfig = require(ReplicatedStorage.PixelRoyale.Config.AudioConfig)
local Mixer = require(script.Parent.Mixer)

local Music = {}
Music.__index = Music

function Music.new(graph)
	local self = setmetatable({}, Music)
	self.Graph = graph
	self.Decks = {}
	self.Tweens = {}
	self.Current = nil
	self.StateName = nil
	self.Tracks = {}
	self.Index = 1
	self.Target = 0
	self.Once = false
	self.Audible = true
	self.SavedTime = 0
	self.OnStingEnd = nil
	for i = 1, 2 do
		local deck = Instance.new("AudioPlayer")
		deck.Name = "Deck" .. tostring(i)
		deck.Looping = false
		deck.Volume = 0
		deck.Parent = graph.Folder
		Mixer.Wire(graph, deck, graph.Music)
		deck.Ended:Connect(function()
			self:_onEnded(deck)
		end)
		table.insert(self.Decks, deck)
	end
	return self
end

function Music:_tween(deck, to: number, onDone: (() -> ())?)
	local old = self.Tweens[deck]
	if old then old:Cancel() end
	local tw = TweenService:Create(deck, TweenInfo.new(AudioConfig.CrossfadeTime, Enum.EasingStyle.Linear), { Volume = to })
	self.Tweens[deck] = tw
	if onDone then
		tw.Completed:Connect(function(status)
			if status == Enum.PlaybackState.Completed then onDone() end
		end)
	end
	tw:Play()
end

function Music:_fadeOut(deck)
	self:_tween(deck, 0, function()
		if self.Current ~= deck then
			deck:Stop()
		end
	end)
end

function Music:_begin(name: string, once: boolean)
	local cfg = AudioConfig.Music[name]
	if cfg == nil or cfg.tracks == nil or #cfg.tracks == 0 then return end
	local old = self.Current
	local deck = self.Decks[1]
	if old == deck then deck = self.Decks[2] end
	local tw = self.Tweens[deck]
	if tw then tw:Cancel() end
	if deck.IsPlaying then deck:Stop() end

	self.Current = deck
	self.StateName = name
	self.Once = once == true
	self.Tracks = cfg.tracks
	self.Index = 1
	self.Target = cfg.volume or 1
	self.SavedTime = 0
	deck.Asset = self.Tracks[1]
	deck.Looping = (#self.Tracks == 1) and not self.Once
	deck.TimePosition = 0
	deck.Volume = 0
	if old and old ~= deck then
		self:_fadeOut(old)
	end
	if self.Audible then
		deck:Play()
		self:_tween(deck, self.Target)
	elseif self.Once then
		-- Muted: a sting has nothing to play, so it is over at once.
		task.defer(function()
			self:_finishSting()
		end)
	end
end

-- The state the game wants now (no-op while a sting plays or when it does not change).
function Music:Set(name: string)
	if self.Once then return end
	if name == self.StateName then return end
	self:_begin(name, false)
end

function Music:Sting(name: string)
	if self.Once then return end
	self:_begin(name, true)
end

function Music:_finishSting()
	if not self.Once then return end
	self.Once = false
	self.StateName = nil
	local deck = self.Current
	self.Current = nil
	if deck then
		self:_fadeOut(deck)
	end
	if self.OnStingEnd then
		self.OnStingEnd()
	end
end

function Music:_onEnded(deck)
	if deck ~= self.Current or not self.Audible then return end
	if self.Once then
		self:_finishSting()
		return
	end
	local n = #self.Tracks
	if n > 1 then
		self.Index = self.Index % n + 1
		deck.Asset = self.Tracks[self.Index]
		deck:Play()
	end
end

function Music:SetAudible(flag: boolean)
	flag = flag == true
	if flag == self.Audible then return end
	self.Audible = flag
	local deck = self.Current
	if not flag then
		for _, d in self.Decks do
			if d.IsPlaying then
				if d == deck then self.SavedTime = d.TimePosition end
				d:Stop()
			end
		end
		for _, tw in self.Tweens do
			tw:Cancel()
		end
		if self.Once then
			task.defer(function()
				self:_finishSting()
			end)
		end
	elseif deck and self.StateName then
		deck.TimePosition = self.SavedTime
		deck.Volume = self.Target
		deck:Play()
	end
end

function Music:GetState(): string
	return self.StateName or "none"
end

return Music