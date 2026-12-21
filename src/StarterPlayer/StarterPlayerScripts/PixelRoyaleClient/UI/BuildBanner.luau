-- BuildBanner: build-mode banner above the hotbar plus the hotbar dim (ARCHITECTURE section 27, 33).
-- It is a child of the hotbar's BottomStack with LayoutOrder 4 (ammo line 3, hotbar row 5), so it sits directly
-- above the slot row and takes no space while hidden. A red reason line appears under the plate while the
-- BuildController preview is invalid.
-- Glyphs follow PreferredInput: keyboard key, gamepad button or TAP (Hotbar.Mode / Hotbar.Glyph).
-- Refresh runs on build state, inventory and input-mode changes. Tick (per frame, build mode only) rewrites the reason
-- line only when its text changes: BuildController has no preview signal to subscribe to.
-- Cost comes from BuildConfig (lazy, nil-safe). Side-effect free at require time.
local ReplicatedStorage = game:GetService('ReplicatedStorage')

local Theme = require(script.Parent.Theme)
local UIKit = require(script.Parent.UIKit)
local Hotbar = require(script.Parent.Hotbar)
local Colors = Theme.Colors

local BAR_W = 616 -- same width as the six hotbar slots (6 * 96 + 5 * 8)
local BAR_H = 34
local REASON_H = 18
local DIM_TRANSPARENCY = 0.5
local NAVY = Color3.fromRGB(16, 18, 40)
local NAMES = { Wood = 'WOOD', Brick = 'BRICK', Metal = 'METAL' }

local cache = {}
local function lazy(key, getModule)
	local hit = cache[key]
	if hit ~= nil then return hit end
	local ok, mod = pcall(getModule)
	if ok and mod ~= nil then
		cache[key] = mod
		return mod
	end
	return nil
end

local function buildConfig()
	return lazy('BuildConfig', function()
		return require(ReplicatedStorage.PixelRoyale.Config.BuildConfig)
	end)
end


local function materialSpec(mat)
	local cfg = buildConfig()
	local mats = cfg and cfg.Materials
	return mats and mats[mat] or nil
end

local function textLabel(props)
	local label = UIKit.TextLabel(props)
	label.TextScaled = false
	label.TextSize = props.MaxTextSize or 18
	return label
end

local BuildBanner = {}
BuildBanner.__index = BuildBanner

-- parent: the hotbar's BottomStack. hotbar: the Hotbar object (its Slots are dimmed while building).
function BuildBanner.new(parent, registry, hotbar)
	local self = setmetatable({}, BuildBanner)
	self.Registry = registry
	self.Hotbar = hotbar
	self.Building = false
	self.Material = nil
	self.Snapshot = nil
	self.LastReason = nil
	-- Hints read the live bindings (InputController.ActionKeys) and refresh when they change.
	local input = registry and registry.InputController
	if input and input.BindingsChanged then
		self.BindConn = input.BindingsChanged:Connect(function()
			self:Refresh()
		end)
	end

	local root = UIKit.Frame({ Name = 'BuildBanner', Size = UDim2.new(1, 0, 0, BAR_H), Transparency = 1, LayoutOrder = 4, ZIndex = 6, Parent = parent })
	root.Visible = false
	local plate = UIKit.Frame({ Name = 'Plate', AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 0), Size = UDim2.fromOffset(BAR_W, BAR_H), Color = NAVY, ZIndex = 7, Parent = root })
	UIKit.Stroke(plate, Colors.BorderGold, 3)
	self.Label = textLabel({ Name = 'Text', Size = UDim2.new(1, -16, 1, 0), Position = UDim2.fromOffset(8, 0), MaxTextSize = 18, ZIndex = 8, Parent = plate })
	self.Label.RichText = true
	self.Reason = textLabel({ Name = 'Reason', Text = '', Position = UDim2.fromOffset(0, BAR_H), Size = UDim2.new(1, 0, 0, REASON_H), TextColor = Colors.Red, MaxTextSize = 16, ZIndex = 8, Parent = root })
	self.Reason.Visible = false
	self.Root = root
	return self
end

-- Live bindings of an action (InputController.ActionKeys), or {}.
function BuildBanner:_keys(id: string)
	local input = self.Registry and self.Registry.InputController
	local keys = input and input.ActionKeys
	return (keys and keys[id]) or {}
end

-- Text: BUILD MODE - WOOD (10)  [Q] EXIT  [F] SWITCH (touch: TAP EXIT  TAP SWITCH). Cost turns red when short.
function BuildBanner:_refreshText()
	if not self.Building or not self.Root then return end
	local mat = self.Material or 'Wood'
	local spec = materialSpec(mat)
	local name = (spec and spec.name) or NAMES[mat] or string.upper(tostring(mat))
	local snap = self.Snapshot
	local mats = {}
	if type(snap) == 'table' and type(snap.materials) == 'table' then
		mats = snap.materials
	end
	local have = tonumber(mats[mat]) or 0
	local cost = spec and tonumber(spec.cost)
	local costText, costColor = '--', Colors.White
	if cost then
		costText = tostring(cost)
		costColor = have < cost and Colors.Red or Colors.Gold
	end
	local mode = Hotbar.Mode()
	local exitGlyph = mode == 'Touch' and 'TAP EXIT' or (Hotbar.Hint(self:_keys('BuildToggle'), mode) .. 'EXIT')
	local switchGlyph = mode == 'Touch' and 'TAP SWITCH' or (Hotbar.Hint(self:_keys('MaterialNext'), mode) .. 'SWITCH')
	self.Label.Text = string.format('BUILD MODE \u{2014} <font color="#%s">%s</font> (<font color="#%s">%s</font>)  %s  %s', Colors.Gold:ToHex(), name, costColor:ToHex(), costText, exitGlyph, switchGlyph)
end

-- The preview's reason while it is invalid, else nil.
function BuildBanner:_currentReason()
	if not self.Building then return nil end
	local bc = self.Registry and self.Registry.BuildController
	if type(bc) == 'table' and type(bc.GetPreview) == 'function' then
		local ok, preview = pcall(bc.GetPreview, bc)
		if ok and type(preview) == 'table' and preview.valid == false and type(preview.reason) == 'string' and preview.reason ~= '' then
			return preview.reason
		end
	end
	return nil
end

function BuildBanner:_applyReason(reason)
	self.LastReason = reason
	self.Reason.Visible = reason ~= nil
	if reason then
		self.Reason.Text = reason
	end
	self.Root.Size = UDim2.new(1, 0, 0, reason and (BAR_H + REASON_H) or BAR_H)
end

-- Text and reason line from the current state. Runs on state, inventory and input-mode changes.
function BuildBanner:Refresh()
	if not self.Root then return end
	self:_refreshText()
	self:_applyReason(self:_currentReason())
end

-- Per frame while build mode is on: only touches the reason line when its text changes.
function BuildBanner:Tick()
	if not self.Building or not self.Root then return end
	local reason = self:_currentReason()
	if reason ~= self.LastReason then
		self:_applyReason(reason)
	end
end

-- snapshot = InventorySync table (materials for the cost colour).
function BuildBanner:Update(snapshot)
	self.Snapshot = snapshot
	self:Refresh()
end

-- Plate width: the desktop 616 px, or the touch hotbar width passed by HUDScreen:Layout (nil = desktop).
function BuildBanner:SetWidth(width)
	local plate = self.Root and self.Root:FindFirstChild("Plate")
	if plate then
		plate.Size = UDim2.fromOffset(width or BAR_W, BAR_H)
	end
end

-- Dims the six hotbar slots with a black overlay child of each slot Body (Hotbar itself is not edited).
function BuildBanner:SetDim(on)
	local hotbar = self.Hotbar
	if type(hotbar) ~= 'table' or type(hotbar.Slots) ~= 'table' then return end
	for _, slot in ipairs(hotbar.Slots) do
		local body = slot.Body
		if body then
			local overlay = body:FindFirstChild('BuildDim')
			if not overlay then
				overlay = UIKit.Frame({ Name = 'BuildDim', Size = UDim2.fromScale(1, 1), Color = Colors.Shadow, Transparency = 1, ZIndex = 12, Parent = body })
			end
			UIKit.Tween(overlay, { BackgroundTransparency = on and DIM_TRANSPARENCY or 1 }, Theme.TweenTime.Fade)
		end
	end
end

function BuildBanner:SetBuildState(isBuilding, material)
	self.Building = isBuilding == true
	if material ~= nil then
		self.Material = material
	end
	if self.Root then
		self.Root.Visible = self.Building
	end
	self:SetDim(self.Building)
	self.LastReason = nil
	self:Refresh()
end

function BuildBanner:Destroy()
	local hotbar = self.Hotbar
	if type(hotbar) == 'table' and type(hotbar.Slots) == 'table' then
		for _, slot in ipairs(hotbar.Slots) do
			local overlay = slot.Body and slot.Body:FindFirstChild('BuildDim')
			if overlay then overlay:Destroy() end
		end
	end
	if self.Root then
		self.Root:Destroy()
		self.Root = nil
	end
end

return BuildBanner
