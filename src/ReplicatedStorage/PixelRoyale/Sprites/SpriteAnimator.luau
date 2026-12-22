-- SpriteAnimator (client): advances SpriteRenderer handles (ARCHITECTURE sections 5 and 79).
-- All animators share ONE RunService.Heartbeat connection, created on first use and
-- disconnected when the last animator is destroyed. Nothing runs at require time.
local RunService = game:GetService("RunService")
local SpriteRenderer = require(script.Parent.SpriteRenderer)
local SettingsState = require(script.Parent.Parent.SettingsState)

local SpriteAnimator = {}
SpriteAnimator.__index = SpriteAnimator

local DEFAULT_FPS = 8
local animators = {}
local connection = nil

local function onHeartbeat(dt)
	local i = #animators
	while i >= 1 do
		local a = animators[i]
		if a.destroyed then
			-- swap-remove: the last one moves into this slot (it was already visited this pass)
			local last = #animators
			animators[i] = animators[last]
			animators[last] = nil
		elseif not a.paused then
			a:_step(dt)
		end
		i -= 1
	end
	if #animators == 0 and connection then
		connection:Disconnect()
		connection = nil
	end
end

-- Preload mode: one SpriteRenderer.MountFrames stack per anim, all mounted up front. Switching frame or anim only
-- changes which label is opaque, never a label's image. Returns nil when the renderer cannot (then Mount is used).
local function preloadedHandle(parent, set)
	if SpriteRenderer.MountFrames == nil then
		return nil
	end
	local stacks = {}
	for name in set.anims do
		local ok, stack = pcall(SpriteRenderer.MountFrames, parent, set, name)
		if not ok or stack == nil or stack.SetShown == nil then
			for _, s in stacks do
				s:Destroy()
			end
			if ok and stack then
				stack:Destroy()
			end
			return nil
		end
		stack:SetShown(false)
		stacks[name] = stack
	end
	local current = nil
	local handle = {}
	function handle:SetFrame(animName, frameIndex)
		local stack = stacks[animName]
		if stack == nil then
			return
		end
		stack:SetFrame(frameIndex)
		if animName ~= current then
			stack:SetShown(true) -- shown in the same step the old anim hides: never a frame with neither
			if current and stacks[current] then
				stacks[current]:SetShown(false)
			end
			current = animName
		end
	end
	function handle:Destroy()
		for _, s in stacks do
			s:Destroy()
		end
		table.clear(stacks)
	end
	return handle
end

-- Decorative = a set whose only anims are default (and default_flip): icons, shop art, item sprites. Their speed follows
-- SettingsState.SpriteRate() (0 = frozen on frame 1, 0.5 = half speed), read at every step. Walking, idle and other
-- character sets always run. opts.ambient = true / false overrides the rule.
local function isDecorative(set)
	for name in set.anims do
		if name ~= "default" and name ~= "default_flip" then
			return false
		end
	end
	return set.anims.default ~= nil
end

local function ensureLoop()
	if connection == nil then
		connection = RunService.Heartbeat:Connect(onHeartbeat)
	end
end

-- opts.preload = true mounts every frame of every anim once (see preloadedHandle). Use it for sprites inside a
-- CanvasGroup (lobby and locker screens): there, changing a label's image can draw the sprite blank for a frame.
-- Only in image mode: in mosaic mode the normal Mount handle does the same without mounting everything.
-- In-world sprites (BillboardGui) measured clean, so they keep the cheaper single label.
function SpriteAnimator.new(parent, set, opts)
	local self = setmetatable({}, SpriteAnimator)
	self.set = set
	self:_setBase(if set.anims.idle then "idle" else "default")
	self.fps = DEFAULT_FPS
	self.flipped = false
	self.playing = true
	self.paused = false
	self.frame = 1
	self.clock = 0
	self.destroyed = false
	self.ambient = isDecorative(set)
	if opts and opts.ambient ~= nil then
		self.ambient = opts.ambient == true
	end
	local wantPreload = opts ~= nil and opts.preload == true and SpriteRenderer.UsesImages()
	self.handle = if wantPreload then preloadedHandle(parent, set) else nil
	if self.handle then
		self.handle:SetFrame(self:_currentAnim(), 1)
	else
		self.handle = SpriteRenderer.Mount(parent, set, self:_currentAnim(), 1)
	end
	table.insert(animators, self)
	ensureLoop()
	return self
end

-- Sets the base anim and its _flip name once, so no string is built per frame.
function SpriteAnimator:_setBase(animName)
	self.baseAnim = animName
	self.flipAnim = if self.set.anims[animName .. "_flip"] then animName .. "_flip" else nil
end

function SpriteAnimator:_currentAnim()
	if self.flipped and self.flipAnim then
		return self.flipAnim
	end
	return self.baseAnim
end

function SpriteAnimator:_frameCount()
	return #self.set.anims[self:_currentAnim()]
end

function SpriteAnimator:_apply()
	self.handle:SetFrame(self:_currentAnim(), self.frame)
end

function SpriteAnimator:Play(animName, fps)
	if self.destroyed then
		return
	end
	if self.set.anims[animName] == nil then
		warn("[SpriteAnimator] no anim '" .. tostring(animName) .. "' in " .. tostring(self.set.key))
		return
	end
	self:_setBase(animName)
	self.fps = fps or self.fps
	self.frame = 1
	self.clock = 0
	self:_apply() -- also while paused: the new state shows at once
end

function SpriteAnimator:SetFlipped(flipped)
	flipped = flipped and true or false
	if self.flipped == flipped or self.destroyed then
		return
	end
	self.flipped = flipped
	if self.frame > self:_frameCount() then
		self.frame = 1
	end
	self:_apply() -- also while paused: shows at once
end

-- A paused animator is skipped by the shared Heartbeat and keeps its frame.
function SpriteAnimator:SetPaused(on)
	on = on and true or false
	if self.destroyed or self.paused == on then
		return
	end
	self.paused = on
end

function SpriteAnimator:_step(dt)
	if not self.playing or self.fps <= 0 then
		return
	end
	local rate = 1
	if self.ambient then
		rate = SettingsState.SpriteRate()
		if rate <= 0 then
			-- Frozen: a complete frame (the first) stays on screen.
			if self.frame ~= 1 then
				self.frame = 1
				self.clock = 0
				self:_apply()
			end
			return
		end
	end
	local n = self:_frameCount()
	if n <= 1 then
		return
	end
	self.clock += dt * rate
	local period = 1 / self.fps
	if self.clock < period then
		return
	end
	local steps = math.floor(self.clock / period)
	self.clock -= steps * period
	self.frame = (self.frame - 1 + steps) % n + 1
	self:_apply()
end

function SpriteAnimator:Destroy()
	if self.destroyed then
		return
	end
	self.destroyed = true
	self.handle:Destroy()
end

return SpriteAnimator
