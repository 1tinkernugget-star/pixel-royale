-- InputController (Priority 10)
-- Reads Config.Keybinds, fires ActionBegan(actionName), mouse wheel -> ZoomIn/ZoomOut,
-- IsDown(action), GetMouseWorldPoint() on the plane Y = GroundY.
-- Side effects only happen in Init/Start, so require is safe in Edit.

local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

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
	if self.BindingsChanged then
		self.BindingsChanged:Fire()
	end
end

function InputController:Init(registry)
	self.Registry = registry
	self.ActionBegan = nil
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	local config = pr:WaitForChild("Config", 10)
	local Signal = require(pr:WaitForChild("Util", 10):WaitForChild("Signal", 10))
	self.Settings = require(pr:WaitForChild("SettingsState", 10))
	self.Core = require(pr:WaitForChild("SettingsCore", 10))
	self.Config = require(config:WaitForChild("SettingsConfig", 10))
	self.Constants = require(pr:WaitForChild("Constants", 10))
	self.capture = nil -- set while Capture listens for a new key
	self.ActionBegan = Signal.new()
	self.ActionEnded = Signal.new()
	self.BindingsChanged = Signal.new() -- fired by SetBindings (settings menu, saved settings)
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
	-- Menu open: only OpenSettings reaches the game. Pad Select (gpe true from Roblox's own selection) still opens and closes it.
	UserInputService.InputBegan:Connect(function(input, gpe)
		-- The key that ended a capture must not also act (it may have just been bound to OpenSettings).
		if self.capture or os.clock() < (self.quietUntil or 0) then
			return
		end
		local selectPad = gpe == true and input.KeyCode == Enum.KeyCode.ButtonSelect
		if self:_blocked(gpe) and not selectPad then
			return
		end
		local menuOpen = self.Settings.IsMenuOpen()
		for _, action in ipairs(self:_actionsOf(input)) do
			if (not gpe or action == "OpenSettings") and (not menuOpen or action == "OpenSettings") then
				self.ActionBegan:Fire(action)
			end
		end
	end)

	UserInputService.InputEnded:Connect(function(input)
		for _, action in ipairs(self:_actionsOf(input)) do
			self.ActionEnded:Fire(action)
		end
	end)

	UserInputService.InputChanged:Connect(function(input, gpe)
		if self:_blocked(gpe) or self.capture or self.Settings.IsMenuOpen() then
			return
		end
		if input.UserInputType ~= Enum.UserInputType.MouseWheel then
			return
		end
		local z = input.Position.Z
		if z == 0 then
			return
		end
		-- WheelAction "Slots": up = previous item, down = next item (while alive); otherwise zoom.
		if self.Settings.Get("WheelAction") == "Slots" and self:_alive() then
			self.ActionBegan:Fire(z > 0 and "PrevSlot" or "NextSlot")
		else
			self.ActionBegan:Fire(z > 0 and "ZoomIn" or "ZoomOut")
		end
	end)

	-- Opening the menu ends every action that is held (real or virtual), once each, so nothing stays pressed behind it.
	-- The press that closes the menu (controller B) does nothing else: B is also the build button.
	self.Settings.MenuChanged:Connect(function(open)
		if not open then
			self.quietUntil = math.max(self.quietUntil or 0, os.clock() + 0.05)
			return
		end
		local held = {}
		for action in pairs(self.ActionKeys or {}) do
			if self:_rawDown(action) then
				held[action] = true
			end
		end
		for action in pairs(self.virtualDown or {}) do
			held[action] = true
			self.virtualDown[action] = nil
		end
		for action in pairs(held) do
			self.ActionEnded:Fire(action)
		end
	end)
end

-- Actions bound to an input object (key, mouse button or pad button).
function InputController:_actionsOf(input)
	return self.KeyToActions[input.KeyCode] or self.KeyToActions[input.UserInputType] or {}
end

function InputController:_alive(): boolean
	return Players.LocalPlayer:GetAttribute(self.Constants.PlayerAttr.Alive) == true
end

-- True while any key/button bound to actionName is held. Always false while the settings menu is open or a key is being captured.
function InputController:IsDown(actionName)
	if self.capture or self.Settings.IsMenuOpen() then
		return false
	end
	if self.virtualDown and self.virtualDown[actionName] then
		return true
	end
	return self:_rawDown(actionName)
end

-- Real keys, mouse buttons and connected gamepad buttons bound to actionName, held now (menu state ignored).
function InputController:_rawDown(actionName)
	for _, key in ipairs(self.ActionKeys[actionName] or {}) do
		if key.EnumType == Enum.KeyCode then
			if UserInputService:IsKeyDown(key) or UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, key) then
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
	if self.Settings.IsMenuOpen() then
		return Vector2.zero
	end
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

-- Anything held right now: mouse buttons, keyboard keys or pad buttons.
function InputController:_anyHeld(): boolean
	for _, button in ipairs({ Enum.UserInputType.MouseButton1, Enum.UserInputType.MouseButton2, Enum.UserInputType.MouseButton3 }) do
		if UserInputService:IsMouseButtonPressed(button) then
			return true
		end
	end
	if #UserInputService:GetKeysPressed() > 0 then
		return true
	end
	for _, key in ipairs(self.Config.PadKeys) do
		if UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode[key]) then
			return true
		end
	end
	return false
end

-- Waits for the next key or button for a rebinding. device "kb" or "pad". callback(result, keyName):
--   "key" (keyName: the key to bind), "cancel" (Escape, or pad Select), "reserved" and "device" (keeps listening),
--   "timeout" (after `timeout` seconds, default 6).
-- The press that started the capture never counts: listening starts once nothing is held. While capturing the game gets
-- no input and the GUI selection is off (restored afterwards). Returns cancel(), which stops quietly.
function InputController:Capture(device: string, callback: (string, string?) -> (), timeout: number?): () -> ()
	self:CancelCapture()
	local started = os.clock()
	local limit = timeout or 6
	local armed = false
	local navWas = GuiService.GuiNavigationEnabled
	local selectedWas = GuiService.SelectedObject
	GuiService.SelectedObject = nil
	GuiService.GuiNavigationEnabled = false
	local cap = { conns = {} }
	self.capture = cap

	local function finish()
		if self.capture ~= cap then
			return
		end
		self.capture = nil
		self.quietUntil = os.clock() + 0.1
		for _, conn in cap.conns do
			conn:Disconnect()
		end
		GuiService.GuiNavigationEnabled = navWas
		if selectedWas and selectedWas.Parent then
			GuiService.SelectedObject = selectedWas
		end
	end
	cap.finish = finish

	local function stop(result: string, name: string?)
		finish()
		callback(result, name)
	end

	table.insert(cap.conns, RunService.Heartbeat:Connect(function()
		if self.capture ~= cap then
			return
		end
		if os.clock() - started > limit then
			stop("timeout")
			return
		end
		if not armed and not self:_anyHeld() then
			armed = true
		end
	end))

	table.insert(cap.conns, UserInputService.InputBegan:Connect(function(input)
		if self.capture ~= cap or not armed then
			return
		end
		if input.KeyCode == Enum.KeyCode.Escape or input.KeyCode == Enum.KeyCode.ButtonSelect then
			stop("cancel")
			return
		end
		local item = nil
		if input.KeyCode ~= Enum.KeyCode.Unknown then
			item = input.KeyCode
		elseif input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.MouseButton2 or input.UserInputType == Enum.UserInputType.MouseButton3 then
			item = input.UserInputType
		end
		if item == nil then
			return
		end
		local name = item.Name
		if self.Core.DeviceOf(item) ~= device then
			callback("device", name)
			return
		end
		if self.Core.IsReserved(name) then
			callback("reserved", name)
			return
		end
		stop("key", name)
	end))

	return function()
		finish()
	end
end

-- Stops a running Capture quietly (no callback).
function InputController:CancelCapture()
	local cap = self.capture
	if cap and cap.finish then
		cap.finish()
	end
	self.capture = nil
end

return InputController
