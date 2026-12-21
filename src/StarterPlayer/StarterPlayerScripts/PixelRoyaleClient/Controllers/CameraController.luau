-- CameraController (Priority 20)
-- Near-top-down scriptable camera, fixed yaw (screen-up = world -Z), exponential follow,
-- eased zoom via InputController signals, decaying screen shake.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CameraController = {
	Name = "CameraController",
	Priority = 20,
}

local RENDER_NAME = "PR_Camera"
local ZOOM_EASE_RATE = 8      -- per second, zoom easing
local SNAP_DISTANCE = 100     -- studs; new focus further than this snaps
local ZOOM_MIN, ZOOM_MAX = 50, 110 -- view height range of CameraZoom and the zoom keys (ARCHITECTURE section 72)

function CameraController:Init(registry)
	self.Registry = registry
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	self.Config = require(pr:WaitForChild("Config", 10):WaitForChild("CameraConfig", 10))
	self.Settings = require(pr:WaitForChild("SettingsState", 10))
	self.Constants = require(pr:WaitForChild("Constants", 10))
	local cfg = self.Config
	self.ViewTarget = cfg.ViewHeight
	self.ViewHeight = cfg.ViewHeight
	self.ZoomStep = cfg.ZoomStep or 10
	self.Target = nil
	self.Pos = nil
	self.LastPart = nil
	self.ShakeIntensity = 0
	self.ShakeTime = 0
	self.ShakeDuration = 0
	self.Ortho = false
	-- Speed kick (MovementController): a few degrees of extra FieldOfView while the view distance keeps the base
	-- FOV, so sprinting and sliding show a little more around the player.
	self.Kick = 0
	self.KickTarget = 0
	self.KickPulse = 0
end

-- Held kick in degrees (0 = none); eases in and out.
function CameraController:SetSpeedKick(deg)
	self.KickTarget = deg or 0
end

-- One-off kick in degrees that decays by itself (slide start).
function CameraController:PulseSpeedKick(deg)
	self.KickPulse = math.max(self.KickPulse, deg or 0)
end

function CameraController:Start()
	local cfg = self.Config
	local camera = workspace.CurrentCamera
	if camera then
		camera.CameraType = Enum.CameraType.Scriptable
		camera.FieldOfView = cfg.FOV or 28
	end

	if cfg.UseOrthographicBeta then
		self.Ortho = pcall(function()
			workspace.CurrentCamera.ProjectionType = Enum.ProjectionType.Orthographic
		end)
	end

	local input = self.Registry.InputController
	if input and input.ActionBegan then
		input.ActionBegan:Connect(function(action)
			if action == "ZoomIn" then
				self:_adjustZoom(-self.ZoomStep)
			elseif action == "ZoomOut" then
				self:_adjustZoom(self.ZoomStep)
			end
		end)
	end

	-- CameraZoom: the view follows the setting now and on every change. Becoming alive sets it again.
	self.Settings.Observe("CameraZoom", function(value)
		if type(value) == "number" then
			self.ViewTarget = math.clamp(value, ZOOM_MIN, ZOOM_MAX)
		end
	end)
	Players.LocalPlayer:GetAttributeChangedSignal(self.Constants.PlayerAttr.Alive):Connect(function()
		if Players.LocalPlayer:GetAttribute(self.Constants.PlayerAttr.Alive) == true then
			local zoom = self.Settings.Get("CameraZoom")
			if type(zoom) == "number" then
				self.ViewTarget = math.clamp(zoom, ZOOM_MIN, ZOOM_MAX)
			end
		end
	end)

	RunService:BindToRenderStep(RENDER_NAME, Enum.RenderPriority.Camera.Value + 1, function(dt)
		self:_update(dt)
	end)
end

function CameraController:_adjustZoom(delta)
	local cfg = self.Config
	self.ViewTarget = math.clamp(self.ViewTarget + delta, ZOOM_MIN, ZOOM_MAX)
end

-- Returns the focus position and the part it came from, or nil.
function CameraController:_resolveFocus()
	if self.Target and self.Target.Parent then
		return self.Target.Position, self.Target
	end
	local player = Players.LocalPlayer
	local character = player and player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root then
		return root.Position, root
	end
	return nil, nil
end

function CameraController:_shakeOffset(dt)
	if self.ShakeTime <= 0 then
		return Vector2.zero
	end
	self.ShakeTime = self.ShakeTime - dt
	local k = math.max(self.ShakeTime, 0) / math.max(self.ShakeDuration, 1e-3)
	local amp = self.ShakeIntensity * k
	return Vector2.new((math.random() * 2 - 1) * amp, (math.random() * 2 - 1) * amp)
end

function CameraController:_update(dt)
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local cfg = self.Config
	local sens = self:_sensitivity()

	-- The default camera module flips CameraType back to Custom; re-assert Scriptable every frame.
	if camera.CameraType ~= Enum.CameraType.Scriptable then
		camera.CameraType = Enum.CameraType.Scriptable
	end

	local focus, part = self:_resolveFocus()
	if focus then
		if not self.Pos then
			self.Pos = focus
		elseif part ~= self.LastPart and (focus - self.Pos).Magnitude > SNAP_DISTANCE then
			self.Pos = focus
		else
			local follow = 1 - math.exp(-(cfg.FollowSharpness or 12) * sens * dt)
			self.Pos = self.Pos:Lerp(focus, follow)
		end
		self.LastPart = part
	end
	if not self.Pos then
		return
	end

	self.ViewHeight = self.ViewHeight + (self.ViewTarget - self.ViewHeight) * (1 - math.exp(-ZOOM_EASE_RATE * sens * dt))
	if self.Ortho then
		camera.OrthographicSize = self.ViewHeight
	end

	local fov = cfg.FOV or 28
	self.KickPulse = self.KickPulse * math.exp(-5 * dt)
	local kickGoal = self.KickTarget + self.KickPulse
	self.Kick = self.Kick + (kickGoal - self.Kick) * (1 - math.exp(-10 * dt))
	local fovNow = fov + self.Kick
	if math.abs(camera.FieldOfView - fovNow) > 1e-3 then
		camera.FieldOfView = fovNow
	end
	local distance = (self.ViewHeight / 2) / math.tan(math.rad(fov / 2))
	-- Camera sits above and toward +Z, looking down at Pos; screen-up is world -Z.
	local base = CFrame.new(self.Pos) * CFrame.Angles(math.rad(cfg.Pitch or -78), 0, 0) * CFrame.new(0, 0, distance)
	local shake = self:_shakeOffset(dt)
	camera.CFrame = base * CFrame.new(shake.X, shake.Y, 0)
end

-- CameraSensitivity setting as a factor (100 % = 1): scales how fast the camera follows and zooms.
function CameraController:_sensitivity(): number
	local v = self.Settings.Get("CameraSensitivity")
	if type(v) == "number" and v > 0 then
		return v / 100
	end
	return 1
end

-- Attach the camera to a part, or nil to follow the local character again.
function CameraController:SetTarget(part)
	if typeof(part) == "Instance" and part:IsA("BasePart") then
		self.Target = part
	else
		self.Target = nil
	end
end

function CameraController:Shake(intensity, duration)
	if self.Settings.Get("ScreenShake") == false then
		return
	end
	if type(intensity) ~= "number" or type(duration) ~= "number" or duration <= 0 then
		return
	end
	local currentAmp = 0
	if self.ShakeTime > 0 then
		currentAmp = self.ShakeIntensity * self.ShakeTime / self.ShakeDuration
	end
	if intensity >= currentAmp then
		self.ShakeIntensity = intensity
		self.ShakeTime = duration
		self.ShakeDuration = duration
	end
end

-- Current zoom level in visible height (studs); the eased value follows this.
function CameraController:GetZoom()
	return self.ViewTarget
end

return CameraController
