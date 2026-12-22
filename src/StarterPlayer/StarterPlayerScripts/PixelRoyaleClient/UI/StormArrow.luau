-- StormArrow (client, ARCHITECTURE section 83): the pixel arrow that points an Alive player out of the storm.
-- Created by Controllers.WorldFxController. StormArrow.new(playerGui) -> arrow
--   arrow:Set(shown, sx, sy, dx, dy, meters, red)  sx, sy: real screen pixels of the player; dx, dy: unit direction on
--                                                  the screen (x right, y down) toward the target circle; meters:
--                                                  distance label; red: also outside the present circle
--   arrow:Destroy()
-- Real pixels, no UIScale: 1 on a desktop, 0.75 on a phone. 16 directions of 22.5 degrees, each drawn on the pixel grid
-- from the arrow's outline (turning finished pixels tears holes into them), built once and shown one at a time.
-- Writes only on change.
local UIKit = require(script.Parent.UIKit)
local Theme = require(script.Parent.Theme)

local STEPS = 16
local STEP_ANGLE = (2 * math.pi) / STEPS
local ARROW_RADIUS = 120 -- logical px from the player to the arrow
local EDGE = 40 -- logical px kept clear of the screen edge
local LABEL_DROP = 30 -- logical px from the arrow centre down to the label
local LABEL_HIGH = 16 -- real px, the height of the label's text
local HEAD_ROOM = 34 -- real px above the player's centre that the label keeps clear
local WHITE = Color3.new(1, 1, 1)

-- The pointer's corners in cells (y down, tip up), clockwise: a compass needle with a notch, which keeps its shape at
-- every angle. The turning point is 0, 0.
local CORNERS = { { 0, -9.5 }, { 6.6, 7.5 }, { 0, 3.6 }, { -6.6, 7.5 } }
local REACH = 12 -- cells from the centre that are looked at (corners plus the outline)

local function inside(x: number, y: number): boolean
	local hit = false
	local j = #CORNERS
	for i = 1, #CORNERS do
		local a, b = CORNERS[i], CORNERS[j]
		if (a[2] > y) ~= (b[2] > y) and x < (b[1] - a[1]) * (y - a[2]) / (b[2] - a[2]) + a[1] then
			hit = not hit
		end
		j = i
	end
	return hit
end

-- Rows of the arrow turned by ang: fill and outline as runs { x, y, length } in cells.
local function raster(ang: number)
	local c, s = math.cos(ang), math.sin(ang)
	local function fill(x: number, y: number): boolean
		return inside(x * c + y * s, y * c - x * s)
	end
	local fills, outline = {}, {}
	for y = -REACH, REACH do
		local kind, start = nil, 0
		for x = -REACH, REACH + 1 do
			local k = nil
			if x <= REACH then
				if fill(x, y) then
					k = fills
				elseif fill(x - 1, y) or fill(x + 1, y) or fill(x, y - 1) or fill(x, y + 1) then
					k = outline
				end
			end
			if k ~= kind then
				if kind then
					table.insert(kind, { start, y, x - start })
				end
				kind, start = k, x
			end
		end
	end
	return fills, outline
end

local StormArrow = {}
StormArrow.__index = StormArrow

-- Builds the runs of one direction, hidden.
local function buildSet(self, step: number)
	local cell = self.Cell
	local container = Instance.new("Frame")
	container.Name = "Step" .. tostring(step)
	container.Size = UDim2.fromOffset(0, 0)
	container.BackgroundTransparency = 1
	container.BorderSizePixel = 0
	container.Visible = false
	container.Parent = self.Holder

	local function run(r, color: Color3): Frame
		local f = Instance.new("Frame")
		f.BorderSizePixel = 0
		f.BackgroundColor3 = color
		f.Size = UDim2.fromOffset(r[3] * cell, cell)
		f.Position = UDim2.fromOffset(r[1] * cell - 1, r[2] * cell - 1)
		f.Parent = container
		return f
	end

	local fills, outline = raster(step * STEP_ANGLE)
	local set = { container = container, fills = {}, color = nil }
	for _, r in outline do
		run(r, Theme.Colors.BorderDark)
	end
	for _, r in fills do
		table.insert(set.fills, run(r, WHITE))
	end
	self.Sets[step] = set
	return set
end

function StormArrow.new(playerGui: Instance)
	local self = setmetatable({}, StormArrow)
	self.Scale = UIKit.IsPhone() and 0.75 or 1
	self.Cell = self.Scale < 1 and 2 or 3
	self.Sets = {}
	self.Shown = false
	self.Step = nil
	self.Current = nil
	self.PX, self.PY = nil, nil
	self.Text = nil
	self.Beside = nil -- true while the label sits beside the pointer

	local gui = Instance.new("ScreenGui")
	gui.Name = "PR_StormArrow"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 4 -- under the HUD (5 to 20)
	pcall(function()
		-- The space of WorldToViewportPoint. With None, a phone with a notch would draw the arrow beside its place.
		gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
		gui.ClipToDeviceSafeArea = false
	end)
	gui.Parent = playerGui
	self.Gui = gui

	local holder = Instance.new("Frame")
	holder.Name = "Arrow"
	holder.Size = UDim2.fromOffset(0, 0)
	holder.BackgroundTransparency = 1
	holder.BorderSizePixel = 0
	holder.Visible = false
	holder.Parent = gui
	self.Holder = holder

	local label = Instance.new("TextLabel")
	label.Name = "Distance"
	label.AnchorPoint = Vector2.new(0.5, 0)
	label.Position = UDim2.fromOffset(0, math.round(LABEL_DROP * self.Scale))
	label.Size = UDim2.fromOffset(120, 20)
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.FontFace = Theme.Font
	label.TextSize = 15
	label.TextColor3 = Theme.Colors.White
	label.TextStrokeColor3 = Theme.Colors.BorderDark
	label.TextStrokeTransparency = 0
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Top
	label.Text = ""
	label.Parent = holder
	self.Label = label
	return self
end

-- The free band between the storm timer and the hotbar, in this gui's pixels (nil, nil before the HUD exists). On a phone
-- the circle around the player is taller than this band.
function StormArrow:_band(): (number?, number?)
	if not (self.Top and self.Top.Parent and self.Bottom and self.Bottom.Parent) then
		local hud = self.Gui.Parent and self.Gui.Parent:FindFirstChild("PR_HUD")
		local root = hud and hud:FindFirstChild("Root")
		self.Top = root and root:FindFirstChild("StormPanel")
		self.Bottom = root and root:FindFirstChild("BottomStack")
		if not (self.Top and self.Bottom) then
			return nil, nil
		end
	end
	local zero = self.Gui.AbsolutePosition.Y
	return self.Top.AbsolutePosition.Y + self.Top.AbsoluteSize.Y - zero, self.Bottom.AbsolutePosition.Y - zero
end

-- Shows the arrow on a circle of ARROW_RADIUS around the player, pointing along (dx, dy); hides it when shown is false.
function StormArrow:Set(shown: boolean, sx: number?, sy: number?, dx: number?, dy: number?, meters: number?, red: boolean?)
	if not shown or sx == nil or sy == nil or dx == nil or dy == nil then
		if self.Shown then
			self.Holder.Visible = false
			self.Shown = false
		end
		return
	end
	local step = math.floor(math.atan2(dx, -dy) / STEP_ANGLE + 0.5) % STEPS
	local radius = ARROW_RADIUS * self.Scale
	local cam = workspace.CurrentCamera
	local vs = cam and cam.ViewportSize or Vector2.new(1280, 720)
	local edge = EDGE * self.Scale
	local x = math.round(math.clamp(sx + dx * radius, edge, vs.X - edge))
	local low, high = edge, vs.Y - edge
	local top, bottom = self:_band()
	if top and bottom then
		local half = 10 * self.Cell
		local a = math.max(low, top + half)
		local b = math.min(high, bottom - math.max(half, LABEL_DROP * self.Scale + LABEL_HIGH))
		if a < b then
			low, high = a, b
		end
	end
	local y = math.round(math.clamp(sy + dy * radius, low, high))
	-- Pushed down onto the player's head: the distance goes beside the pointer instead of below it.
	local beside = dy < 0 and math.abs(x - sx) < 60 and y + LABEL_DROP * self.Scale + LABEL_HIGH > sy - HEAD_ROOM
	if self.Beside ~= beside then
		self.Beside = beside
		local label = self.Label
		label.AnchorPoint = if beside then Vector2.new(0, 0.5) else Vector2.new(0.5, 0)
		label.Position = if beside then UDim2.fromOffset(11 * self.Cell, 0) else UDim2.fromOffset(0, math.round(LABEL_DROP * self.Scale))
		label.TextXAlignment = if beside then Enum.TextXAlignment.Left else Enum.TextXAlignment.Center
		label.TextYAlignment = if beside then Enum.TextYAlignment.Center else Enum.TextYAlignment.Top
	end

	if not self.Shown then
		self.Holder.Visible = true
		self.Shown = true
	end
	if self.PX ~= x or self.PY ~= y then
		self.PX, self.PY = x, y
		self.Holder.Position = UDim2.fromOffset(x, y)
	end
	local set = self.Sets[step] or buildSet(self, step)
	if self.Step ~= step then
		if self.Current then
			self.Current.Visible = false
		end
		self.Current = set.container
		set.container.Visible = true
		self.Step = step
	end
	local color = if red then Theme.Colors.Red else WHITE
	if set.color ~= color then
		set.color = color
		for _, f in set.fills do
			f.BackgroundColor3 = color
		end
	end
	local text = string.format("%d M", math.max(0, math.floor((meters or 0) + 0.5)))
	if self.Text ~= text then
		self.Text = text
		self.Label.Text = text
	end
end

function StormArrow:Destroy()
	self.Gui:Destroy()
	self.Sets = {}
	self.Current = nil
end

return StormArrow
