-- MovementController (Priority 30)
-- Sprint and slide for the local character.
--   Sprint: hold Shift (gamepad: click L3 to toggle, touch: push the move stick all the way). Runs at
--           SPRINT_MULT x the walk speed, only while moving on the ground and not just after a shot.
--   Slide:  C / Ctrl (gamepad L2, touch SLIDE) while moving. A burst that keeps its direction (steers a little),
--           loses speed toward the end, then hands back to sprint (key still held) or walk. Cooldown between slides.
-- Speed goes through Humanoid.WalkSpeed (only while this controller owns it, see _approachSpeed); during a slide
-- Humanoid:Move is called after the default controls (render step Input + 1) so the slide direction wins. The
-- player's own input is read from Humanoid.MoveDirection at that point, before the override (_moveInput).
-- Every state change is sent to the server (RequestMoveState) and comes back on the character as MoveState, which
-- CharacterSpriteController draws for everyone. Firing while sprinting lowers the gun first: see ReadyToFire.
-- Side effects only in Init/Start, so require is safe in Edit mode.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MovementController = {
	Name = "MovementController",
	Priority = 30,
}

local RENDER_NAME = "PR_Movement"
local SPRINT_MULT = 1.36         -- sprint speed = walk speed x this (22 -> 30 studs/s)
local SPEED_UP_TIME = 0.15       -- walk -> sprint ramp
local SPEED_DOWN_TIME = 0.1      -- sprint -> walk ramp (faster: stopping feels tight)
local SLIDE_TIME = 0.6
local SLIDE_SPEED = 50           -- slide entry speed out of a sprint (at walk speed 22; scales with it)
local SLIDE_SPEED_WALK = 42      -- slide entry speed out of a walk
local SLIDE_END_SPEED = 24       -- speed at the end of the slide
local SLIDE_STEER = math.rad(90) -- turn toward the held direction, per second
local SLIDE_COOLDOWN = 0.8       -- after a slide ends
local SLIDE_STUCK = 0.4          -- a slide stops when the real speed drops under this share of its target (a wall)
local SLIDE_AIR = 0.15           -- a slide stops after this long off the ground
local FIRE_LOCK = 0.35           -- no sprinting this long after the last shot or swing
local GUN_DOWN_TIME = 0.08       -- the gun comes down from the sprint pose before the first shot
local MOVE_MIN = 0.15            -- input size that counts as moving
local TOUCH_SPRINT = 0.92        -- touch move stick deflection that sprints by itself
local RESYNC_TIME = 0.5          -- resend the state when the server copy still differs after this long
local KICK_SPRINT = 1.5          -- camera FOV kick while sprinting (degrees)
local KICK_SLIDE = 3             -- camera FOV pulse when a slide starts
local REF_WALK = 22              -- walk speed the slide speeds above are tuned for

function MovementController:Init(registry)
	self.Registry = registry
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	self.Net = require(pr:WaitForChild("Net", 10))
	self.Constants = require(pr:WaitForChild("Constants", 10))
	local gameConfig = require(pr:WaitForChild("Config", 10):WaitForChild("GameConfig", 10))
	self.Input = registry.InputController
	self.Settings = require(pr:WaitForChild("SettingsState", 10))
	self.Attr = (self.Constants.CharAttr and self.Constants.CharAttr.MoveState) or "MoveState"
	self.BaseSpeed = gameConfig.WalkSpeed or REF_WALK
	self.State = "None"
	self.Speed = nil          -- the WalkSpeed this controller wrote last; nil = not owning WalkSpeed
	self.Toggle = false       -- gamepad L3 sprint toggle
	self.FireLockUntil = 0
	self.GunReadyAt = 0
	self.SlideReadyAt = 0
	self.Slide = nil
	self.SentAt = 0
	self.Humanoid = nil
	self.Root = nil
	self.Character = nil
end

function MovementController:Start()
	self.Remote = self.Net.Event("RequestMoveState")
	local player = Players.LocalPlayer
	if self.Input and self.Input.ActionBegan then
		self.Input.ActionBegan:Connect(function(action)
			self:_onAction(action)
		end)
	end
	player.CharacterAdded:Connect(function(character)
		self:_onCharacter(character)
	end)
	if player.Character then
		self:_onCharacter(player.Character)
	end
	RunService:BindToRenderStep(RENDER_NAME, Enum.RenderPriority.Input.Value + 1, function(dt)
		self:_step(math.min(dt, 0.1))
	end)
end

function MovementController:_onCharacter(character)
	self.Character = character
	self.Humanoid = nil
	self.Root = nil
	self.Slide = nil
	self.State = "None"
	self.Toggle = false
	self.Speed = nil
	task.spawn(function()
		local humanoid = character:WaitForChild("Humanoid", 10)
		local root = character:WaitForChild("HumanoidRootPart", 10)
		if not humanoid or not root or self.Character ~= character then
			return
		end
		self.BaseSpeed = humanoid.WalkSpeed
		-- Someone else changing WalkSpeed (a slow, a freeze) sets the new walk speed; sprint and slide scale from it.
		humanoid:GetPropertyChangedSignal("WalkSpeed"):Connect(function()
			if self.Humanoid ~= humanoid then
				return
			end
			local ws = humanoid.WalkSpeed
			if self.Speed == nil or math.abs(ws - self.Speed) > 0.01 then
				self.BaseSpeed = ws
				self.Speed = nil
			end
		end)
		self.Humanoid = humanoid
		self.Root = root
	end)
end

function MovementController:_onAction(action)
	if action == "Sprint" then
		-- SprintMode "Hold": keyboard sprint is hold-to-run (IsDown); a gamepad L3 click toggles it until the stick is let go.
		-- SprintMode "Toggle": every press of the key switches sprint on or off.
		local toggleMode = self.Settings.Get("SprintMode") == "Toggle"
		if toggleMode or (self.Input and self.Input.PreferredInput == Enum.PreferredInput.Gamepad) then
			self.Toggle = not self.Toggle
		end
	elseif action == "Slide" then
		self:TrySlide()
	end
end

-- World-space move direction (unit, flat) and its size 0..1. Runs after the default controls' Humanoid:Move for
-- this frame (render step Input + 1), so MoveDirection is the player's input even during a slide.
function MovementController:_moveInput()
	local humanoid = self.Humanoid
	local md = humanoid and humanoid.MoveDirection or Vector3.zero
	local flat = Vector3.new(md.X, 0, md.Z)
	local mag = math.min(flat.Magnitude, 1)
	if mag < 1e-3 then
		return Vector3.zero, 0
	end
	return flat.Unit, mag
end

function MovementController:_wantSprint(mag)
	local input = self.Input
	-- Toggle mode on the keyboard: holding the key means nothing, only presses count (gamepad L3 always toggled).
	local pressOnly = self.Settings.Get("SprintMode") == "Toggle" and not (input and input.PreferredInput == Enum.PreferredInput.Gamepad)
	if input and not pressOnly and input:IsDown("Sprint") then
		return true
	end
	if self.Toggle then
		return true
	end
	return input ~= nil and input.PreferredInput == Enum.PreferredInput.Touch and mag >= TOUCH_SPRINT
end

function MovementController:_writeSpeed(humanoid, speed)
	self.Speed = speed
	if math.abs(humanoid.WalkSpeed - speed) > 1e-3 then
		humanoid.WalkSpeed = speed
	end
end

-- Eases WalkSpeed toward target. Back at the walk speed, the controller lets go of WalkSpeed again.
function MovementController:_approachSpeed(humanoid, target, dt)
	if self.Speed == nil then
		if math.abs(humanoid.WalkSpeed - target) < 1e-3 then
			return
		end
		self.Speed = humanoid.WalkSpeed
	end
	local cur = self.Speed
	local span = math.max(self.BaseSpeed * (SPRINT_MULT - 1), 1)
	local nextSpeed
	if target > cur then
		nextSpeed = math.min(target, cur + span / SPEED_UP_TIME * dt)
	else
		nextSpeed = math.max(target, cur - span / SPEED_DOWN_TIME * dt)
	end
	self:_writeSpeed(humanoid, nextSpeed)
	if nextSpeed == self.BaseSpeed then
		self.Speed = nil
	end
end

function MovementController:_setState(state)
	if self.State == state then
		return
	end
	self.State = state
	self:_send()
	local cam = self.Registry and self.Registry.CameraController
	if cam and cam.SetSpeedKick then
		cam:SetSpeedKick(state == "Sprint" and KICK_SPRINT or 0)
		if state == "Slide" and cam.PulseSpeedKick then
			cam:PulseSpeedKick(KICK_SLIDE)
		end
	end
end

function MovementController:_send()
	if self.Remote then
		self.SentAt = os.clock()
		self.Remote:FireServer(self.State)
	end
end

-- A dropped request (rate limit) would leave the server copy behind: resend while it still differs.
function MovementController:_resync(now)
	local character = self.Character
	if not character or now - self.SentAt < RESYNC_TIME then
		return
	end
	local server = character:GetAttribute(self.Attr) or "None"
	if server ~= self.State then
		self:_send()
	end
end

function MovementController:_step(dt)
	local humanoid, root = self.Humanoid, self.Root
	if not humanoid or not root or not root.Parent or humanoid.Health <= 0 then
		self.Slide = nil
		if self.State ~= "None" then
			self.State = "None"
			local cam = self.Registry and self.Registry.CameraController
			if cam and cam.SetSpeedKick then
				cam:SetSpeedKick(0)
			end
		end
		return
	end
	local now = os.clock()
	local dir, mag = self:_moveInput()
	local grounded = humanoid.FloorMaterial ~= Enum.Material.Air
	if mag < MOVE_MIN then
		self.Toggle = false
	end

	if self.State == "Slide" and self.Slide then
		self:_stepSlide(dt, now, humanoid, root, dir, mag, grounded)
	else
		local sprint = self:_wantSprint(mag) and mag >= MOVE_MIN and grounded and now >= self.FireLockUntil and self.BaseSpeed > 1
		self:_setState(sprint and "Sprint" or "None")
		self:_approachSpeed(humanoid, self.BaseSpeed * (self.State == "Sprint" and SPRINT_MULT or 1), dt)
	end
	self:_resync(now)
end

function MovementController:_stepSlide(dt, now, humanoid, root, input, mag, grounded)
	local s = self.Slide
	local t = now - s.t0
	local a = math.clamp(t / SLIDE_TIME, 0, 1)
	-- Steer: turn the slide toward the held direction, at most SLIDE_STEER per second.
	if mag >= MOVE_MIN then
		local cur = s.dir
		local cross = cur.X * input.Z - cur.Z * input.X
		local diff = math.atan2(cross, cur:Dot(input))
		local turn = math.clamp(diff, -SLIDE_STEER * dt, SLIDE_STEER * dt)
		local c, sn = math.cos(turn), math.sin(turn)
		s.dir = Vector3.new(cur.X * c - cur.Z * sn, 0, cur.X * sn + cur.Z * c).Unit
	end
	-- Holds most of its speed, then friction catches it: v0 -> end speed along 1 - a^2.
	local speed = (SLIDE_END_SPEED + (s.v0 - SLIDE_END_SPEED) * (1 - a * a)) * s.scale
	local v = root.AssemblyLinearVelocity
	local real = Vector3.new(v.X, 0, v.Z).Magnitude
	s.air = grounded and 0 or (s.air + dt)
	if a >= 1 or (t > 0.12 and real < speed * SLIDE_STUCK) or s.air > SLIDE_AIR then
		self:_endSlide(now, mag)
		return
	end
	self:_writeSpeed(humanoid, speed)
	humanoid:Move(s.dir, false)
end

function MovementController:_endSlide(now, mag)
	self.Slide = nil
	self.SlideReadyAt = now + SLIDE_COOLDOWN
	local sprint = self:_wantSprint(mag) and mag >= MOVE_MIN and now >= self.FireLockUntil
	self:_setState(sprint and "Sprint" or "None")
end

-- Starts a slide when moving on the ground and off cooldown. Returns true when it started.
function MovementController:TrySlide()
	local humanoid, root = self.Humanoid, self.Root
	if not humanoid or not root or humanoid.Health <= 0 or self.State == "Slide" then
		return false
	end
	local now = os.clock()
	if now < self.SlideReadyAt or self.BaseSpeed <= 1 or humanoid.FloorMaterial == Enum.Material.Air then
		return false
	end
	local dir, mag = self:_moveInput()
	if mag < MOVE_MIN then
		return false
	end
	self.Slide = {
		t0 = now,
		dir = dir,
		v0 = self.State == "Sprint" and SLIDE_SPEED or SLIDE_SPEED_WALK,
		scale = self.BaseSpeed / REF_WALK,
		air = 0,
	}
	self:_setState("Slide")
	return true
end

-- Called by CombatController before every shot or swing. Ends a sprint and returns the seconds until the gun is
-- down and the shot may go (0 = fire now). Sprinting stays off for FIRE_LOCK after the last call.
function MovementController:ReadyToFire()
	local now = os.clock()
	self.FireLockUntil = now + FIRE_LOCK
	if self.State == "Sprint" then
		self:_setState("None")
		self.GunReadyAt = now + GUN_DOWN_TIME
	end
	return math.max(0, self.GunReadyAt - now)
end

-- "None" | "Sprint" | "Slide"
function MovementController:GetState()
	return self.State
end

function MovementController:IsSprinting()
	return self.State == "Sprint"
end

function MovementController:IsSliding()
	return self.State == "Slide"
end

return MovementController
