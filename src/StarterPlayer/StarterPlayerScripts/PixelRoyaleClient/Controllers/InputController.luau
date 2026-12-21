-- InputController (Priority 10)
-- Reads Config.Keybinds, fires ActionBegan(actionName), mouse wheel -> ZoomIn/ZoomOut,
-- IsDown(action), GetMouseWorldPoint() on the plane Y = GroundY.
-- Side effects only happen in Init/Start, so require is safe in Edit.

local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local VIRTUAL_AIM_HOLD = 0.3   -- seconds a released virtual aim is still returned by GetVirtualAim

local function readPreferredInput()
	local ok, value = pcall(function()
		return UserInputService.PreferredInput
	end)
	if ok and typeof(value) == "EnumItem" then
		return value
	end
	return Enum.PreferredInput.KeyboardAndMouse
end

local InputController = {
	Name = "InputController",
	Priority = 10,
}

local function normalizeKeys(value)
	local list = {}
	if typeof(value) == "EnumItem" then
		table.insert(list, value)
	elseif typeof(value) == "table" then
		for _, v in ipairs(value) do
			if typeof(v) == "EnumItem" then
				table.insert(list, v)
			end
		end
	end
	return list
end

local function isMouseButton(key)
	return key.EnumType == Enum.UserInputType and string.sub(key.Name, 1, 11) == "MouseButton"
end

-- Replaceable at runtime (settings menu rebinding).
-- tbl: { ActionName = KeyCode | UserInputType | { ... } }
function InputController:SetBindings(tbl)
	local keyToActions, actionKeys = {}, {}
	for action, value in pairs(tbl or {}) do
		local keys = normalizeKeys(value)
		actionKeys[action] = keys
		for _, key in ipairs(keys) do
			local list = keyToActions[key]
			if not list then
				list = {}
				keyToActions[key] = list
			end
			table.insert(list, action)
		end
	end
	self.KeyToActions = keyToActions
	self.ActionKeys = actionKeys
end

function InputController:Init(registry)
	self.Registry = registry
	self.ActionBegan = nil
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	local config = pr:WaitForChild("Config", 10)
	local Signal = require(pr:WaitForChild("Util", 10):WaitForChild("Signal", 10))
	self.ActionBegan = Signal.new()
	self.ActionEnded = Signal.new()
	self.PreferredInputChanged = Signal.new()
	self.PreferredInput = readPreferredInput()
	self.virtualDown = {}
	self.virtualAim = nil
	self.lastVirtualAim = nil
	self.virtualAimReleasedAt = nil
	pcall(function()
		UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(function()
			self:_setPreferredInput(UserInputService.PreferredInput)
		end)
	end)

	local okKeys, bindings = pcall(function()
		return require(config:WaitForChild("Keybinds", 10))
	 end)
	if not okKeys then
		warn("[InputController] Keybinds failed to load: " .. tostring(bindings))
		bindings = {}
	end
	self:SetBindings(bindings)

	local okMap, map = pcall(function()
		return require(config:WaitForChild("MapConfig", 10))
	end)
	if okMap and type(map) == "table" and type(map.GroundY) == "number" then
		self.GroundY = map.GroundY
	else
		self.GroundY = 0
	end
end

function InputController:_blocked(gpe)
	return gpe == true or UserInputService:GetFocusedTextBox() ~= nil
end

function InputController:Start()
	UserInputService.InputBegan:Connect(function(input, gpe)
		if self:_blocked(gpe) then
			return
		end
		local actions = self.KeyToActions[input.KeyCode] or self.KeyToActions[input.UserInputType]
		if actions then
			for _, action in ipairs(actions) do
				self.ActionBegan:Fire(action)
			end
		end
	end)

	UserInputService.InputEnded:Connect(function(input)
		local actions = self.KeyToActions[input.KeyCode] or self.KeyToActions[input.UserInputType]
		if actions then
			for _, action in ipairs(actions) do
				self.ActionEnded:Fire(action)
			end
		end
	end)

	UserInputService.InputChanged:Connect(function(input, gpe)
		if self:_blocked(gpe) then
			return
		end
		if input.UserInputType ~= Enum.UserInputType.MouseWheel then
			return
		end
		if input.Position.Z > 0 then
			self.ActionBegan:Fire("ZoomIn")
		elseif input.Position.Z < 0 then
			self.ActionBegan:Fire("ZoomOut")
		end
	end)
end

-- True while any key/button bound to actionName is held.
function InputController:IsDown(actionName)
	if self.virtualDown and self.virtualDown[actionName] then
		return true
	end
	for _, key in ipairs(self.ActionKeys[actionName] or {}) do
		if key.EnumType == Enum.KeyCode then
			if UserInputService:IsKeyDown(key) then
				return true
			end
		elseif isMouseButton(key) then
			if UserInputService:IsMouseButtonPressed(key) then
				return true
			end
		end
	end
	return false
end

-- Input mode (UserInputService.PreferredInput), updated by the property signal set up in Init.
function InputController:_setPreferredInput(value)
	if typeof(value) ~= "EnumItem" or value == self.PreferredInput then
		return
	end
	self.PreferredInput = value
	self.PreferredInputChanged:Fire(value)
end

-- Virtual input (touch controls). Fires the same ActionBegan / ActionEnded signals as real input, and held
-- virtual actions count for IsDown(). Keyboard, mouse and gamepad paths are unchanged.

-- Screen vector (X right, Y up) -> flat world direction on the ground plane, from the camera's forward and
-- right vectors (flattened). Fixed yaw: up -> -Z, right -> +X. Pure function, also used by the unit checks.
function InputController.ScreenToWorldDirection(v, forward, right)
	local f = Vector3.new(forward.X, 0, forward.Z)
	if f.Magnitude < 1e-6 then
		f = Vector3.new(0, 0, -1)
	else
		f = f.Unit
	end
	local r = Vector3.new(right.X, 0, right.Z)
	if r.Magnitude < 1e-6 then
		r = Vector3.new(1, 0, 0)
	else
		r = r.Unit
	end
	local d = r * v.X + f * v.Y
	if d.Magnitude < 1e-6 then
		return Vector3.zero
	end
	return d.Unit
end

-- dir: screen-space Vector2 (X right, Y up; any length) to set the aim, nil to release it.
-- A released aim is still returned by GetVirtualAim for VIRTUAL_AIM_HOLD seconds.
function InputController:SetVirtualAim(dir)
	if typeof(dir) == "Vector2" and dir.Magnitude > 1e-3 then
		self.virtualAim = dir.Unit
		self.lastVirtualAim = dir.Unit
		self.virtualAimReleasedAt = nil
	elseif self.virtualAim then
		self.virtualAim = nil
		self.virtualAimReleasedAt = os.clock()
	end
end

function InputController:GetVirtualAim()
	if self.virtualAim then
		return self.virtualAim
	end
	local at = self.virtualAimReleasedAt
	if at and os.clock() - at <= VIRTUAL_AIM_HOLD then
		return self.lastVirtualAim
	end
	return nil
end

-- Flat world direction (Y = 0) of the virtual aim, or nil when there is none.
function InputController:GetVirtualAimDirection()
	local v = self:GetVirtualAim()
	if not v then
		return nil
	end
	local camera = workspace.CurrentCamera
	if camera then
		return InputController.ScreenToWorldDirection(v, camera.CFrame.LookVector, camera.CFrame.RightVector)
	end
	return InputController.ScreenToWorldDirection(v, Vector3.new(0, 0, -1), Vector3.new(1, 0, 0))
end

-- isDown true: press (fires ActionBegan once); false: release (fires ActionEnded once). Repeats are ignored.
function InputController:VirtualAction(actionName, isDown)
	local virtualDown = self.virtualDown
	if not virtualDown then
		return
	end
	local down = isDown == true
	if down == (virtualDown[actionName] == true) then
		return
	end
	virtualDown[actionName] = down or nil
	if down then
		self.ActionBegan:Fire(actionName)
	else
		self.ActionEnded:Fire(actionName)
	end
end

-- Ray from the camera through the mouse, intersected with the plane Y = GroundY.
-- Returns nil when the ray points away from or parallel to the plane.
function InputController:GetMouseWorldPoint()
	local camera = workspace.CurrentCamera
	if not camera then
		return nil
	end
	local mouse = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(mouse.X, mouse.Y)
	local dy = ray.Direction.Y
	if math.abs(dy) < 1e-6 then
		return nil
	end
	local t = ((self.GroundY or 0) - ray.Origin.Y) / dy
	if t < 0 then
		return nil
	end
	return ray.Origin + ray.Direction * t
end

-- Right thumbstick as a Vector2 (X right, Y up); zero inside the 0.2 deadzone.
function InputController:GetAimStick()
	local states = UserInputService:GetGamepadState(Enum.UserInputType.Gamepad1)
	for _, state in ipairs(states) do
		if state.KeyCode == Enum.KeyCode.Thumbstick2 then
			local v = Vector2.new(state.Position.X, state.Position.Y)
			if v.Magnitude < 0.2 then
				return Vector2.zero
			end
			return v
		end
	end
	return Vector2.zero
end

return InputController
