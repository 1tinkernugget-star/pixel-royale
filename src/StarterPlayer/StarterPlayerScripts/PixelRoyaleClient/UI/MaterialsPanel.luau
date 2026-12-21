-- MaterialsPanel: bottom-right Wood / Brick / Metal counts with item icons (ARCHITECTURE section 27).
-- HUDScreen shows it while Alive. Icons mount lazily and are retried on later updates, so a Mat_* sprite that
-- arrives late never errors. Side-effect free at require time.
local ReplicatedStorage = game:GetService('ReplicatedStorage')

local Theme = require(script.Parent.Theme)
local UIKit = require(script.Parent.UIKit)
local Colors = Theme.Colors

local PANEL_W = 200
local PANEL_H = 164
local ROW_H = 44
local ROW_GAP = 6
local ROW_PAD = 10
local ICON_SCALE = 2
local NAVY = Color3.fromRGB(16, 18, 40)
local ROW_BORDER = Color3.fromRGB(64, 62, 92)
local ORDER = { 'Wood', 'Brick', 'Metal' }
local NAMES = { Wood = 'WOOD', Brick = 'BRICK', Metal = 'METAL' }

local rendererCache = nil
local function spriteRenderer()
	if rendererCache == nil then
		local ok, mod = pcall(function()
			return require(ReplicatedStorage.PixelRoyale.Sprites.SpriteRenderer)
		end)
		if ok then rendererCache = mod end
	end
	return rendererCache
end

-- UIKit.TextLabel with fixed pixel text (TextScaled off), like Hotbar.
local function textLabel(props)
	local label = UIKit.TextLabel(props)
	label.TextScaled = false
	label.TextWrapped = false   -- names like BRICK / METAL must never break mid-word
	label.TextSize = props.MaxTextSize or 20
	return label
end

local function mountIcon(row, mat)
	local renderer = spriteRenderer()
	local sprites = UIKit.Sprites()
	local forge = sprites and sprites.Forge
	if not renderer or not forge or type(forge.BuildItem) ~= 'function' then
		return false
	end
	local ok, set = pcall(forge.BuildItem, 'Mat_' .. mat)
	if not ok or type(set) ~= 'table' or not set.width or not set.height then
		return false
	end
	row.Icon.Size = UDim2.fromOffset(set.width * ICON_SCALE, set.height * ICON_SCALE)
	local okMount, handle = pcall(renderer.Mount, row.Icon, set, 'default', 1)
	if okMount then
		row.Handle = handle
		return true
	end
	return false
end

local function makeRow(parent, index, mat)
	local row = {}
	row.Frame = UIKit.Frame({ Name = mat .. 'Row', Position = UDim2.fromOffset(ROW_PAD, ROW_PAD + (index - 1) * (ROW_H + ROW_GAP)), Size = UDim2.new(1, -2 * ROW_PAD, 0, ROW_H), Color = NAVY, ZIndex = 6, Parent = parent })
	row.Stroke = UIKit.Stroke(row.Frame, ROW_BORDER, 2)
	row.Icon = UIKit.Frame({ Name = 'Icon', AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 8, 0.5, 0), Size = UDim2.fromOffset(28, 28), Transparency = 1, ZIndex = 7, Parent = row.Frame })
	row.Label = textLabel({ Name = 'Name', Text = NAMES[mat] or string.upper(mat), Position = UDim2.fromOffset(46, 0), Size = UDim2.new(1, -108, 1, 0), XAlign = Enum.TextXAlignment.Left, TextColor = Colors.White, MaxTextSize = 16, ZIndex = 7, Parent = row.Frame })
	row.Count = textLabel({ Name = 'Count', Text = '0', AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -8, 0, 0), Size = UDim2.new(0, 70, 1, 0), XAlign = Enum.TextXAlignment.Right, TextColor = Colors.Gold, MaxTextSize = 24, ZIndex = 7, Parent = row.Frame })
	row.Value = nil
	row.Handle = nil
	return row
end

local MaterialsPanel = {}
MaterialsPanel.__index = MaterialsPanel

-- parent: HUD root (Frame). registry: client controller registry (not required yet, kept for symmetry).
function MaterialsPanel.new(parent, registry)
	local self = setmetatable({}, MaterialsPanel)
	self.Registry = registry
	self.Building = false
	self.Material = nil
	self.Rows = {}
	local root, content = UIKit.Panel({ Name = 'MaterialsPanel', AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -24, 1, -24), Size = UDim2.fromOffset(PANEL_W, PANEL_H), ZIndex = 5, Parent = parent })
	root.Visible = false
	self.Root = root
	for i, mat in ipairs(ORDER) do
		self.Rows[mat] = makeRow(content, i, mat)
	end
	return self
end

-- snapshot = InventorySync table; missing materials count as 0. Counts pop when they increase.
function MaterialsPanel:Update(snapshot)
	local mats = {}
	if type(snapshot) == 'table' and type(snapshot.materials) == 'table' then
		mats = snapshot.materials
	end
	-- Phone: names and counts 20 px authored (11 px rendered, the secondary floor). Desktop keeps 16 / 24.
	local phone = UIKit.IsPhone()
	for _, mat in ipairs(ORDER) do
		local row = self.Rows[mat]
		row.Label.TextSize = phone and UIKit.PhoneText.Secondary or 16
		row.Count.TextSize = phone and UIKit.PhoneText.Secondary or 24
		if not row.Handle then
			mountIcon(row, mat)
		end
		local n = math.max(0, math.floor(tonumber(mats[mat]) or 0))
		if n ~= row.Value then
			local increased = row.Value ~= nil and n > row.Value
			row.Value = n
			row.Count.Text = tostring(n)
			if increased then
				UIKit.PopIn(row.Count)
			end
		end
	end
end

-- Gold border on the selected row while in build mode; no row highlighted otherwise.
function MaterialsPanel:SetBuildState(isBuilding, material)
	self.Building = isBuilding == true
	self.Material = material
	for _, mat in ipairs(ORDER) do
		local row = self.Rows[mat]
		local selected = self.Building and mat == self.Material
		row.Stroke.Color = selected and Colors.BorderGold or ROW_BORDER
		row.Stroke.Thickness = selected and 3 or 2
	end
end

function MaterialsPanel:Destroy()
	if self.Root then
		self.Root:Destroy()
		self.Root = nil
	end
	self.Rows = {}
end

return MaterialsPanel
