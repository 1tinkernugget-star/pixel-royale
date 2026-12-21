-- LobbyFX.Logo (ARCHITECTURE section 31): "PIXEL ROYALE" in chunky gold pixel letters with a dark outline
-- and a purple drop shadow. Component interface (section 29): Logo.new(parent, registry), obj:SetActive(bool), obj:Destroy().
-- Layout: the logo box keeps a 7.5 : 1 aspect inside the parent, so it scales from 844x390 to 1920x1080.
-- Motion: letters bob on a sine wave, stepped to whole pixels at 12 steps per second, each letter 0.08 s behind
-- its left neighbour. A white shine sweeps across every 4 s and tints the letters it passes in 3 steps.
-- The Heartbeat connection exists only while active.
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SettingsState = require(ReplicatedStorage.PixelRoyale.SettingsState)
local UIKit = require(script.Parent.Parent.UIKit)
local Theme = require(script.Parent.Parent.Theme)
local Colors = Theme.Colors

local TEXT = "PIXEL ROYALE"
local DESIGN_W = 900
local DESIGN_H = 120
local CELL = 66
local SPACE = 30
local HOLDER_H = 110 / DESIGN_H
local HOLDER_Y = 6 / DESIGN_H
local BOB_PX = 3
local BOB_PERIOD = 2.4
local LETTER_DELAY = 0.08
local STEP_RATE = 12
local SHINE_PERIOD = 4
local SHINE_SWEEP = 0.7
local SHINE_HALF = 60
local TWO_PI = math.pi * 2
local STROKE = { { -3, 0 }, { 3, 0 }, { 0, -3 }, { 0, 3 }, { -3, -3 }, { 3, 3 }, { -3, 3 }, { 3, -3 } }
local SHADOW = { 5, 6 }
local GLYPH_ADVANCE = 0.55 -- Arcade is monospaced: every glyph advance is 0.55 em (measured with TextService)
-- Glint: a white 4-point pixel star on the last letter, right after the shine sweep: 0.2 s (0.05 in, 0.15 out).
local GLINT_TIME = 0.2
local GLINT_BAR = 4 -- arm thickness (px)

local Logo = {}
Logo.__index = Logo

local function layer(parent, name, text, color, dx, dy, z)
	-- TextScaled is off: the size is set from the box height in Logo:_fit (crisp, predictable).
	return UIKit.TextLabel({
		Name = name,
		Text = text,
		TextColor = color,
		Size = UDim2.fromScale(1, 1),
		Position = UDim2.fromOffset(dx, dy),
		StrokeTransparency = 1,
		TextSize = 24, -- explicit: Logo:_fit sets the real size from the box
		ZIndex = z,
		Parent = parent,
	})
end

function Logo.new(parent, registry)
	local self = setmetatable({}, Logo)
	self.t = 0
	self.conn = nil

	local root = UIKit.Frame({ Name = "Logo", Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 5, Parent = parent })
	self.Root = root
	local box = UIKit.Frame({ Name = "Box", Size = UDim2.fromScale(1, 1), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Transparency = 1, ZIndex = 5, Parent = root })
	local ratio = Instance.new("UIAspectRatioConstraint")
	ratio.AspectRatio = DESIGN_W / DESIGN_H
	ratio.AspectType = Enum.AspectType.FitWithinMaxSize
	ratio.DominantAxis = Enum.DominantAxis.Width
	ratio.Parent = box
	self.Box = box
	self.Labels = {}
	self.glintArm = 0

	local total = 0
	for i = 1, #TEXT do
		total += (TEXT:sub(i, i) == " ") and SPACE or CELL
	end
	local x = (DESIGN_W - total) / 2
	self.Letters = {}
	for i = 1, #TEXT do
		local ch = TEXT:sub(i, i)
		local cell = (ch == " ") and SPACE or CELL
		if ch ~= " " then
			local holder = UIKit.Frame({
				Name = "Letter" .. i,
				Size = UDim2.new(cell / DESIGN_W, 0, HOLDER_H, 0),
				Position = UDim2.new(x / DESIGN_W, 0, HOLDER_Y, 0),
				Transparency = 1,
				ZIndex = 5,
				Parent = box,
			})
			layer(holder, "Shadow", ch, Colors.Purple, SHADOW[1], SHADOW[2], 1)
			for _, o in ipairs(STROKE) do
				layer(holder, "Stroke", ch, Colors.BorderDark, o[1], o[2], 2)
			end
			local main = layer(holder, "Main", ch, Colors.Gold, 0, 0, 3)
			table.insert(self.Letters, { holder = holder, main = main, xScale = x / DESIGN_W, cx = x + cell / 2, index = i, level = 0 })
		end
		x += cell
	end
	-- Glint: a 4-point pixel star (two Frame bars crossing), parented to the last letter, hidden until it plays.
	local last = self.Letters[#self.Letters]
	if last then
		local glint = UIKit.Frame({ Name = "Glint", Size = UDim2.fromOffset(40, 40), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.8, 0, 0.14, 0), Transparency = 1, Visible = false, ZIndex = 9, Parent = last.holder })
		self.Glint = glint
		self.GlintH = UIKit.Frame({ Name = "BarH", Size = UDim2.fromOffset(0, GLINT_BAR), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Color = Colors.White, ZIndex = 9, Parent = glint })
		self.GlintV = UIKit.Frame({ Name = "BarV", Size = UDim2.fromOffset(GLINT_BAR, 0), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Color = Colors.White, ZIndex = 9, Parent = glint })
	end
	for _, d in ipairs(box:GetDescendants()) do
		if d:IsA("TextLabel") then
			table.insert(self.Labels, d)
		end
	end
	self:_fit()
	self.sizeConn = box:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		self:_fit()
	end)
	return self
end

-- Letter size from the box, in logical (authored) px: fits both the holder height and the cell width.
function Logo:_fit()
	local box = self.Box
	if not box or box.AbsoluteSize.X <= 0 then return end
	local logical = UIKit.LogicalSize(box)
	local holderH = logical.Y * HOLDER_H
	local holderW = logical.X * CELL / DESIGN_W
	-- A glyph is 0.55 em wide, so the size is limited by the cell width / 0.55 (minus room for the 3 px outline).
	local size = math.clamp(math.floor(math.min(holderH * 0.95, (holderW - 8) / GLYPH_ADVANCE)), 8, 400)
	for _, label in ipairs(self.Labels) do
		label.TextSize = size
	end
end

-- Glint arm length (px) p seconds after the sweep ends: 0.05 s growing, then 0.15 s shrinking, then off.
local function glintArm(p)
	if p < 0 or p >= GLINT_TIME then return 0 end
	if p < 0.05 then return 8 end
	if p < 0.1 then return 12 end
	if p < 0.15 then return 8 end
	return 4
end

function Logo:_setGlint(arm)
	if not self.Glint then return end
	self.Glint.Visible = arm > 0
	self.GlintH.Size = UDim2.fromOffset(arm * 2 + GLINT_BAR, GLINT_BAR)
	self.GlintV.Size = UDim2.fromOffset(GLINT_BAR, arm * 2 + GLINT_BAR)
end

function Logo:_update(dt)
	-- PixelArt setting: bob and shine run at SpriteRate (0 = the logo stands still).
	self.t += dt * SettingsState.SpriteRate()
	local t = self.t
	local tq = math.floor(t * STEP_RATE) / STEP_RATE
	local phase = t % SHINE_PERIOD
	local sweeping = phase < SHINE_SWEEP
	local arm = glintArm(phase - SHINE_SWEEP)
	if arm ~= self.glintArm then
		self.glintArm = arm
		self:_setGlint(arm)
	end
	local shineX = -SHINE_HALF + (DESIGN_W + 2 * SHINE_HALF) * (phase / SHINE_SWEEP)
	for _, letter in ipairs(self.Letters) do
		local dy = math.round(BOB_PX * math.sin(TWO_PI * (tq - (letter.index - 1) * LETTER_DELAY) / BOB_PERIOD))
		letter.holder.Position = UDim2.new(letter.xScale, 0, HOLDER_Y, dy)
		local level = 0
		if sweeping then
			local d = math.abs(letter.cx - shineX)
			if d < SHINE_HALF then
				level = math.floor((1 - d / SHINE_HALF) * 3 + 0.5) / 3
			end
		end
		if level ~= letter.level then
			letter.level = level
			letter.main.TextColor3 = Colors.Gold:Lerp(Colors.White, level)
		end
	end
end

function Logo:SetActive(active)
	if active and not self.conn then
		self.conn = RunService.Heartbeat:Connect(function(dt)
			self:_update(dt)
		end)
	elseif not active and self.conn then
		self.conn:Disconnect()
		self.conn = nil
		self.glintArm = 0
		self:_setGlint(0)
	end
end

function Logo:Destroy()
	self:SetActive(false)
	if self.sizeConn then
		self.sizeConn:Disconnect()
		self.sizeConn = nil
	end
	if self.Root then
		self.Root:Destroy()
		self.Root = nil
	end
end

return Logo
