-- LobbyFX.Background (ARCHITECTURE section 31): 3-layer parallax pixel background.
--   far:  twinkling star field (fixed positions, stepped blink, 4 or 8 px squares)
--   mid:  drifting pixel clouds (9 px/s)
--   near: pixel skyline hills, scrolling slowly (14 px/s), with a ground band at the bottom
-- Scrolling layers are rows of 960 px tiles that wrap; each layer moves in whole-pixel steps (one Position write
-- per step). Component interface (section 29): Background.new(parent, registry), obj:SetActive(bool), obj:Destroy().
-- One Heartbeat connection, created by SetActive(true) and disconnected by SetActive(false).
-- GuiObject budget: about 107 instances in total (limit 120).
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SettingsState = require(ReplicatedStorage.PixelRoyale.SettingsState)
local UIKit = require(script.Parent.Parent.UIKit)
local Theme = require(script.Parent.Parent.Theme)
local Colors = Theme.Colors

local TILE_W = 960
local TILES = 4 -- wrap coverage: screens up to 2880 px wide
local STAR_COUNT = 30
local CLOUD_SPEED = 9
local HILL_SPEED = 14
local CLOUDS_PER_TILE = 2
local HILLS_PER_TILE = 5
local HILL_BASE = 0.1
local HILL_PEAKS = { 0.16, 0.22, 0.13, 0.19, 0.15 }
local HILL_BASE_W = 170
local HILL_PEAK_W = 80
local BLINK = { 0.1, 0.45, 0.8 }
local CLOUD_COLOR = Colors.Purple:Lerp(Colors.White, 0.35)
local HILL_COLOR = Colors.BorderDark:Lerp(Colors.Purple, 0.22)
-- Cloud blocks in design pixels (x, y from the cloud origin; the origin y is a fraction of the layer height).
local CLOUD_BLOCKS = {
	{ x = 0, y = 8, w = 64, h = 12 },
	{ x = 12, y = 0, w = 40, h = 8 },
	{ x = 20, y = -8, w = 24, h = 8 },
}

local Background = {}
Background.__index = Background

local function layerFrame(parent, name, z)
	return UIKit.Frame({ Name = name, Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = z, Parent = parent })
end

function Background.new(parent, registry)
	local self = setmetatable({}, Background)
	self.t = 0
	self.conn = nil
	self.cloudStep = -1
	self.hillStep = -1
	self.stars = {}

	local root = UIKit.Frame({ Name = "Background", Size = UDim2.fromScale(1, 1), Color = Colors.Backdrop, ZIndex = 1, Parent = parent })
	self.Root = root
	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new(Colors.BackdropLow, Colors.Backdrop)
	gradient.Rotation = 90
	gradient.Parent = root

	-- Far: stars (static positions, twinkle).
	local starLayer = layerFrame(root, "Stars", 2)
	local rng = Random.new(7)
	for i = 1, STAR_COUNT do
		local size = (rng:NextNumber() < 0.3) and 8 or 4
		local frame = UIKit.Frame({
			Name = "Star" .. i,
			Size = UDim2.fromOffset(size, size),
			Position = UDim2.new(rng:NextNumber(), 0, rng:NextNumber() * 0.85, 0),
			Color = (i % 3 == 0) and Colors.Gold or Colors.White,
			Transparency = BLINK[1],
			ZIndex = 2,
			Parent = starLayer,
		})
		table.insert(self.stars, { frame = frame, phase = rng:NextNumber() * 3, rate = 0.5 + rng:NextNumber() * 0.8, level = -1 })
	end

	-- Mid: clouds, in wrapping tiles.
	self.cloudLayer = layerFrame(root, "Clouds", 3)
	for tile = 0, TILES - 1 do
		local tf = UIKit.Frame({ Name = "CloudTile" .. tile, Size = UDim2.new(0, TILE_W, 1, 0), Position = UDim2.new(0, tile * TILE_W, 0, 0), Transparency = 1, ZIndex = 3, Parent = self.cloudLayer })
		for c = 1, CLOUDS_PER_TILE do
			local cx = (c - 1) * (TILE_W / CLOUDS_PER_TILE) + 90 + ((tile + c) % 2) * 70
			local cy = 0.08 + ((tile * 2 + c) % 4) * 0.09
			for _, b in ipairs(CLOUD_BLOCKS) do
				UIKit.Frame({ Name = "Cloud", Size = UDim2.fromOffset(b.w, b.h), Position = UDim2.new(0, cx + b.x, cy, b.y), Color = CLOUD_COLOR, Transparency = 0.25, ZIndex = 3, Parent = tf })
			end
		end
	end

	-- Near: skyline hills (base block + peak block per hill), in wrapping tiles.
	self.hillLayer = layerFrame(root, "Hills", 4)
	local spacing = TILE_W / HILLS_PER_TILE
	for tile = 0, TILES - 1 do
		local tf = UIKit.Frame({ Name = "HillTile" .. tile, Size = UDim2.new(0, TILE_W, 1, 0), Position = UDim2.new(0, tile * TILE_W, 0, 0), Transparency = 1, ZIndex = 4, Parent = self.hillLayer })
		for h = 1, HILLS_PER_TILE do
			local x0 = (h - 1) * spacing + 20
			UIKit.Frame({ Name = "HillBase", Size = UDim2.new(0, HILL_BASE_W, HILL_BASE, 0), Position = UDim2.new(0, x0, 1 - HILL_BASE, 0), Color = HILL_COLOR, ZIndex = 4, Parent = tf })
			local peak = HILL_PEAKS[h]
			UIKit.Frame({ Name = "HillPeak", Size = UDim2.new(0, HILL_PEAK_W, peak, 0), Position = UDim2.new(0, x0 + (HILL_BASE_W - HILL_PEAK_W) / 2, 1 - peak, 0), Color = HILL_COLOR, ZIndex = 4, Parent = tf })
		end
	end
	UIKit.Frame({ Name = "Ground", Size = UDim2.new(1, 0, 0.05, 0), Position = UDim2.new(0, 0, 0.95, 0), Color = Colors.BorderDark, ZIndex = 5, Parent = root })
	return self
end

function Background:_update(dt)
	-- PixelArt setting: the whole background (clouds, hills, twinkling stars) runs at SpriteRate; 0 = still.
	self.t += dt * SettingsState.SpriteRate()
	local t = self.t
	local cs = math.floor(t * CLOUD_SPEED) % TILE_W
	if cs ~= self.cloudStep then
		self.cloudStep = cs
		self.cloudLayer.Position = UDim2.fromOffset(-cs, 0)
	end
	local hs = math.floor(t * HILL_SPEED) % TILE_W
	if hs ~= self.hillStep then
		self.hillStep = hs
		self.hillLayer.Position = UDim2.fromOffset(-hs, 0)
	end
	for _, s in ipairs(self.stars) do
		local level = math.floor(t * s.rate + s.phase) % 3 + 1
		if level ~= s.level then
			s.level = level
			s.frame.BackgroundTransparency = BLINK[level]
		end
	end
end

function Background:SetActive(active)
	if active and not self.conn then
		self.conn = RunService.Heartbeat:Connect(function(dt)
			self:_update(dt)
		end)
	elseif not active and self.conn then
		self.conn:Disconnect()
		self.conn = nil
	end
end

function Background:Destroy()
	self:SetActive(false)
	if self.Root then
		self.Root:Destroy()
		self.Root = nil
	end
end

return Background
