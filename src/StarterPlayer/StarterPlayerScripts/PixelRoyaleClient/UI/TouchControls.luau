-- TouchControls (screen, ARCHITECTURE sections 29 and 34). Touch-only controls for the match:
-- a right-side virtual aim stick (drag = aim; past 35 % deflection it holds Fire) and BUILD / MAT / RELOAD / USE
-- buttons (press and hold for USE). Every touch is tracked by its InputObject, so the stick and a button can be
-- held together. Visible only while LocalPlayer is Alive AND InputController.PreferredInput is Touch, and never
-- while SetVisible(false) was called. Side effects only in Init/Start, so require is safe in Edit mode.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local TouchControls = {
	Name = "TouchControls",
}

-- Sizes are effective screen pixels; the ScreenGui UIScale is divided out at layout time.
local STICK_SIZE = 120            -- radius 60 px
local KNOB_SIZE = 40
local KNOB_TRAVEL = 0.66          -- knob moves at most this fraction of the stick radius
local FIRE_DEFLECT = 0.35         -- deflection (fraction of the radius) that holds Fire
local AIM_MIN_DEFLECT = 0.06      -- smaller drags keep the previous aim
local BUTTON_SIZE = 56            -- >= 48 px tap target (56 px on phone)
local BUTTON_DEPTH = 4
-- Centre offsets from the bottom-right corner of the GUI (effective px). Compact cluster in the lower-right corner:
-- a 2x2 button grid sits left of the 120 px aim stick. Layout on the phone GUI (750 x 324 effective, UIScale 0.55):
-- stick centre (676, 254) box x 616-736 y 194-314; BUILD / MAT centres y 196, USE / RELOAD centres y 262 at x 520 / 582
-- (boxes x 492-548 and 554-610, y 168-224 and 234-290). Nearest button is 117 px from the screen centre (375, 162).
local STICK_CENTER = Vector2.new(74, 70)
local BUTTONS = {
	{ name = "Build", text = "BUILD", action = "BuildToggle", color = "Green", textColor = "White", at = Vector2.new(230, 128) },
	{ name = "Material", text = "MAT", action = "MaterialNext", color = "Purple", textColor = "White", at = Vector2.new(168, 128) },
	{ name = "Reload", text = "RELOAD", action = "Reload", color = "Blue", textColor = "White", at = Vector2.new(230, 62) },
	{ name = "Use", text = "USE", action = "Interact", color = "BorderGold", textColor = "BorderDark", at = Vector2.new(168, 62) },
	-- MovementController: tap to slide (sprinting on touch = the move stick pushed all the way).
	{ name = "Slide", text = "SLIDE", action = "Slide", color = "Orange", textColor = "White", at = Vector2.new(292, 62) },
}

local function isPress(input)
	local kind = input.UserInputType
	return kind == Enum.UserInputType.Touch or kind == Enum.UserInputType.MouseButton1
end

function TouchControls:Init(registry, playerGui)
	self.Registry = registry
	self.Input = registry and registry.InputController
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	self.Constants = require(pr:WaitForChild("Constants", 10))
	local uiFolder = script.Parent
	self.Theme = require(uiFolder:WaitForChild("Theme"))
	self.UIKit = require(uiFolder:WaitForChild("UIKit"))
	self.WantVisible = true
	self.held = {}           -- InputObject -> { kind = "Stick" } or { kind = "Button", button = btn }
	self.stickInput = nil
	self.buttons = {}

	local gui, scale = self.UIKit.ScreenGui("PR_TouchControls", playerGui)
	gui.DisplayOrder = 45 -- ARCHITECTURE 38 ladder: above toasts (30) and end/spectate (40)
	gui.Enabled = false
	pcall(function()
		gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	end)
	pcall(function()
		gui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	end)
	self.Gui = gui
	self.ScaleObj = scale
	self:_buildStick(gui)
	for _, def in BUTTONS do
		self:_buildButton(gui, def)
	end
end

function TouchControls:_scale()
	local s = self.ScaleObj and self.ScaleObj.Scale or 1
	if s <= 0 then
		return 1
	end
	return s
end

function TouchControls:_buildStick(gui)
	local C = self.Theme.Colors
	local base = Instance.new("TextButton")
	base.Name = "AimStick"
	base.Text = ""
	base.AutoButtonColor = false
	base.Active = true
	base.AnchorPoint = Vector2.new(0.5, 0.5)
	base.BackgroundColor3 = C.InnerFill
	base.BackgroundTransparency = 0.2
	base.BorderSizePixel = 0
	base.ZIndex = 2
	base.Parent = gui
	self.UIKit.Stroke(base, C.BorderDark, 3)

	local ring = Instance.new("Frame")
	ring.Name = "Ring"
	ring.BackgroundTransparency = 1
	ring.BorderSizePixel = 0
	ring.Position = UDim2.fromOffset(6, 6)
	ring.Size = UDim2.new(1, -12, 1, -12)
	ring.ZIndex = 3
	ring.Parent = base
	self.UIKit.Stroke(ring, C.BorderGold, 2)

	local knob = Instance.new("Frame")
	knob.Name = "Knob"
	knob.AnchorPoint = Vector2.new(0.5, 0.5)
	knob.Position = UDim2.fromScale(0.5, 0.5)
	knob.BackgroundColor3 = C.BorderGold
	knob.BorderSizePixel = 0
	knob.ZIndex = 4
	knob.Parent = base
	self.UIKit.Stroke(knob, C.BorderDark, 3)

	self.stick = base
	self.knob = knob

	base.InputBegan:Connect(function(input)
		if not isPress(input) or self.stickInput or self.held[input] then
			return
		end
		self.stickInput = input
		self.held[input] = { kind = "Stick" }
		self:_stickMove(input.Position)
	end)
end

function TouchControls:_buildButton(gui, def)
	local C, T = self.Theme.Colors, self.Theme
	local container = Instance.new("Frame")
	container.Name = def.name .. "Button"
	container.AnchorPoint = Vector2.new(0.5, 0.5)
	container.BackgroundTransparency = 1
	container.BorderSizePixel = 0
	container.ZIndex = 3
	container.Parent = gui

	local shadow = Instance.new("Frame")
	shadow.Name = "Shadow"
	shadow.BackgroundColor3 = C.Shadow
	shadow.BackgroundTransparency = T.Alpha.Shadow
	shadow.BorderSizePixel = 0
	shadow.Size = UDim2.fromScale(1, 1)
	shadow.Position = UDim2.fromOffset(0, BUTTON_DEPTH)
	shadow.ZIndex = 3
	shadow.Parent = container

	local color = C[def.color] or C.Purple
	local face = Instance.new("TextButton")
	face.Name = "Face"
	face.Active = true
	face.AutoButtonColor = false
	face.Text = def.text
	face.FontFace = T.Font
	face.TextScaled = true
	face.TextColor3 = C[def.textColor] or C.White
	face.TextStrokeColor3 = C.BorderDark
	face.TextStrokeTransparency = 0
	face.BackgroundColor3 = color
	face.BorderSizePixel = 0
	face.Size = UDim2.fromScale(1, 1)
	face.ZIndex = 4
	face.Parent = container
	self.UIKit.Stroke(face, C.BorderDark, 3)
	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MinTextSize = 8
	constraint.MaxTextSize = 28 -- renders >= 14 px at the phone UIScale (ARCHITECTURE 38a)
	constraint.Parent = face

	local btn = { def = def, container = container, shadow = shadow, face = face, base = color, count = 0, action = def.action }
	table.insert(self.buttons, btn)

	face.InputBegan:Connect(function(input)
		if not isPress(input) or self.held[input] then
			return
		end
		self.held[input] = { kind = "Button", button = btn }
		btn.count += 1
		if btn.count == 1 then
			self:_setPressed(btn, true)
			self.Input:VirtualAction(btn.action, true)
		end
	end)
end

-- Pressed state: the face sinks onto its shadow and darkens (tweened like UIKit buttons).
function TouchControls:_setPressed(btn, down)
	local C, T = self.Theme.Colors, self.Theme
	local color = down and btn.base:Lerp(C.BorderDark, 0.2) or btn.base
	self.UIKit.Tween(btn.face, {
		BackgroundColor3 = color,
		Position = if down then UDim2.fromOffset(0, BUTTON_DEPTH) else UDim2.fromOffset(0, 0),
	}, T.TweenTime.Button)
	btn.shadow.BackgroundTransparency = if down then 1 else T.Alpha.Shadow
end

function TouchControls:_releaseButton(btn, input)
	self.held[input] = nil
	btn.count = math.max(0, btn.count - 1)
	if btn.count == 0 then
		self:_setPressed(btn, false)
		self.Input:VirtualAction(btn.action, false)
	end
end

-- Aim from the stick touch position: aim direction (screen up = world -Z) and Fire past FIRE_DEFLECT.
function TouchControls:_stickMove(pos)
	local base = self.stick
	local size = base.AbsoluteSize
	local radius = size.X * 0.5
	if radius < 1 then
		return
	end
	local center = base.AbsolutePosition + size * 0.5
	local d = Vector2.new(pos.X, pos.Y) - center
	local len = d.Magnitude
	local deflect = math.min(len / radius, 1)
	local clamped = d * (math.min(len, radius) / math.max(len, 1e-6))
	local travel = clamped * KNOB_TRAVEL
	local s = self:_scale()
	self.knob.Position = UDim2.new(0.5, travel.X / s, 0.5, travel.Y / s)
	if deflect >= AIM_MIN_DEFLECT then
		self.Input:SetVirtualAim(Vector2.new(d.X, -d.Y))
	end
	self.Input:VirtualAction("Fire", deflect >= FIRE_DEFLECT)
end

function TouchControls:_releaseStick(input)
	self.held[input] = nil
	if self.stickInput ~= input then
		return
	end
	self.stickInput = nil
	self.knob.Position = UDim2.fromScale(0.5, 0.5)
	self.Input:SetVirtualAim(nil)
	self.Input:VirtualAction("Fire", false)
end

-- Releases every held touch (hide, death, mode change) so no virtual action stays stuck down.
function TouchControls:_releaseAll()
	local list = {}
	for input, rec in self.held do
		table.insert(list, { input = input, rec = rec })
	end
	for _, item in list do
		if item.rec.kind == "Stick" then
			self:_releaseStick(item.input)
		elseif item.rec.kind == "Button" then
			self:_releaseButton(item.rec.button, item.input)
		end
	end
	self.held = {}
	if self.stickInput then
		self:_releaseStick(self.stickInput)
	end
	for _, btn in self.buttons do
		if btn.count > 0 then
			btn.count = 0
			self:_setPressed(btn, false)
			self.Input:VirtualAction(btn.action, false)
		end
	end
end

-- Sizes and positions in logical units (effective px / UIScale).
function TouchControls:_layout()
	local s = self:_scale()
	self.stick.Size = UDim2.fromOffset(STICK_SIZE / s, STICK_SIZE / s)
	self.stick.Position = UDim2.new(1, -STICK_CENTER.X / s, 1, -STICK_CENTER.Y / s)
	self.knob.Size = UDim2.fromOffset(KNOB_SIZE / s, KNOB_SIZE / s)
	local size = UDim2.fromOffset(BUTTON_SIZE / s, BUTTON_SIZE / s)
	for _, btn in self.buttons do
		btn.container.Size = size
		btn.container.Position = UDim2.new(1, -btn.def.at.X / s, 1, -btn.def.at.Y / s)
	end
end

-- Shows the screen only while Alive, in Touch mode, and not hidden by SetVisible(false).
function TouchControls:_refresh()
	if not self.Gui then
		return
	end
	local player = Players.LocalPlayer
	local alive = player ~= nil and player:GetAttribute(self.Constants.PlayerAttr.Alive) == true
	local touch = self.Input ~= nil and self.Input.PreferredInput == Enum.PreferredInput.Touch
	local show = self.WantVisible and alive and touch
	if not show then
		self:_releaseAll()
	end
	self.Gui.Enabled = show
	if show then
		self:_layout()
	end
end

function TouchControls:Start()
	local player = Players.LocalPlayer
	if player then
		player:GetAttributeChangedSignal(self.Constants.PlayerAttr.Alive):Connect(function()
			self:_refresh()
		end)
	end
	if self.Input then
		self.Input.PreferredInputChanged:Connect(function()
			self:_refresh()
		end)
	end

	UserInputService.InputChanged:Connect(function(input)
		if self.stickInput and input == self.stickInput then
			self:_stickMove(input.Position)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		local rec = self.held[input]
		if not rec then
			return
		end
		if rec.kind == "Stick" then
			self:_releaseStick(input)
		elseif rec.kind == "Button" then
			self:_releaseButton(rec.button, input)
		end
	end)

	-- Relayout when the viewport changes (deferred so UIKit updates the UIScale first).
	local viewportConn = nil
	local function bindViewport()
		if viewportConn then
			viewportConn:Disconnect()
			viewportConn = nil
		end
		local camera = workspace.CurrentCamera
		if camera then
			viewportConn = camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
				task.defer(function()
					if self.Gui and self.Gui.Enabled then
						self:_layout()
					end
				end)
			end)
		end
	end
	bindViewport()
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindViewport)

	self:_refresh()
end

-- Screen interface (UIController): false always hides; true lets the Alive / Touch rules decide.
function TouchControls:SetVisible(visible)
	self.WantVisible = visible == true
	self:_refresh()
end

return TouchControls
