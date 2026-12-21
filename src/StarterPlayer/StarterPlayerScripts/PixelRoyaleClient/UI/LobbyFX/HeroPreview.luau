-- LobbyFX.HeroPreview (ARCHITECTURE section 31): the local player's pixel hero, drawn large on a pixel pedestal.
-- Component interface (section 29): HeroPreview.new(parent, registry), obj:SetActive(bool), obj:Destroy().
-- Crispness: every sprite pixel is a whole-number block of k x k screen pixels (k = 4..12, fitted to the panel),
-- so the hero is never blurred. Idle: the 2-frame loop at 1 fps (2 s). Every 6-9 s the hero walks in place for 1 s.
-- The pedestal glow pulses in 0.05 steps. Rebuilds when SkinId changes (palette); the name and LV badge read
-- the Level attribute ("LV --" while it is nil). SetActive(false) destroys the animator and stops the Heartbeat.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SettingsState = require(ReplicatedStorage.PixelRoyale.SettingsState)
local UIKit = require(script.Parent.Parent.UIKit)
local Theme = require(script.Parent.Parent.Theme)
local Colors = Theme.Colors

local SPRITE_W = 24
local SPRITE_H = 32
local PEDESTAL = {
	{ w = 20, color = Colors.BorderDark },
	{ w = 16, color = Colors.InnerFill },
	{ w = 12, color = Colors.Purple },
}
local PED_H = #PEDESTAL
local MIN_K = 4
local MAX_K = 12
local IDLE_FPS = 1
local WALK_FPS = 4
local WALK_SECONDS = 1
local WALK_GAP_MIN = 6
local WALK_GAP_MAX = 9
local GLOW_PERIOD = 3
local TWO_PI = math.pi * 2
-- 1-px stepped bob on top of the idle: 8 steps of 0.3 s = a 2.4 s loop. The figure moves at least every 0.3 s.
local BOB_STEP = 0.3
local BOB_UP = { 0, 0, 1, 1, 1, 1, 0, 0 } -- one breath per 2.4 s: rise 1 px, settle (never below the pedestal)

local HeroPreview = {}
HeroPreview.__index = HeroPreview

function HeroPreview.new(parent, registry)
	local self = setmetatable({}, HeroPreview)
	self.t = 0
	self.active = false
	self.conn = nil
	self.conns = {}
	self.k = 0
	self.set = nil
	self.animator = nil
	self.walking = false
	self.walkEnd = 0
	self.nextWalk = 0
	self.glowLevel = -1
	self.bob = 0
	self.k = 0
	self.rng = Random.new()
	self.Tiers = {}

	local root = UIKit.Frame({ Name = "HeroPreview", Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 5, Parent = parent })
	self.Root = root

	local figure = UIKit.Frame({ Name = "Figure", Size = UDim2.new(1, 0, 0.74, 0), Transparency = 1, ZIndex = 5, Parent = root })
	self.Figure = figure

	self.Glow = UIKit.Frame({ Name = "Glow", Size = UDim2.fromOffset(40, 6), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 1, -8), Color = Colors.Purple, Transparency = 0.7, ZIndex = 5, Parent = figure })
	for j, tier in ipairs(PEDESTAL) do
		local frame = UIKit.Frame({ Name = "Tier" .. j, Size = UDim2.fromOffset(tier.w, 8), AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, 0), Color = tier.color, ZIndex = 7, Parent = figure })
		UIKit.Stroke(frame, Colors.BorderDark, 2)
		table.insert(self.Tiers, frame)
	end
	self.Sprite = UIKit.Frame({ Name = "Hero", Size = UDim2.fromOffset(SPRITE_W, SPRITE_H), AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -PED_H * 8), Transparency = 1, ZIndex = 8, Parent = figure })

	local nameRow = UIKit.Frame({ Name = "NameRow", Size = UDim2.new(1, 0, 0.23, 0), Position = UDim2.new(0, 0, 0.77, 0), Transparency = 1, ZIndex = 6, Parent = root })
	self.NameLabel = UIKit.TextLabel({ Name = "HeroName", Size = UDim2.new(1, 0, 0.5, 0), TextColor = Colors.White, TextSize = 22, ZIndex = 6, Parent = nameRow })
	local badge = UIKit.Frame({ Name = "LVBadge", Size = UDim2.new(0.42, 0, 0, 28), AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.5, 0), Color = Colors.Gold, ZIndex = 6, Parent = nameRow })
	UIKit.Stroke(badge, Colors.BorderDark, 2)
	self.Badge = UIKit.TextLabel({ Name = "LVText", Size = UDim2.fromScale(1, 1), TextColor = Colors.BorderDark, StrokeTransparency = 1, TextSize = 18, ZIndex = 7, Parent = badge })

	self:_refreshText()
	self:_fitText()
	table.insert(self.conns, nameRow:GetPropertyChangedSignal("AbsoluteSize"):Connect(function() self:_fitText() end))
	table.insert(self.conns, figure:GetPropertyChangedSignal("AbsoluteSize"):Connect(function() self:_layout() end))
	local player = Players.LocalPlayer
	if player then
		table.insert(self.conns, player.AttributeChanged:Connect(function(name)
			if name == "SkinId" then
				self:_rebuildSkin()
			elseif name == "Level" then
				self:_refreshText()
			end
		end))
	end
	self:_layout()
	return self
end

-- Explicit text sizes from the label heights, in logical (authored) px, never below the 14 px phone floor.
function HeroPreview:_fitText()
	local floor = UIKit.TextFloor(self.Root)
	if self.NameLabel then
		local h = UIKit.LogicalSize(self.NameLabel).Y
		self.NameLabel.TextSize = math.clamp(math.floor(h * 0.6), floor, math.max(28, floor))
	end
	if self.Badge then
		local h = UIKit.LogicalSize(self.Badge).Y
		self.Badge.TextSize = math.clamp(math.floor(h * 0.55), floor, math.max(18, floor))
	end
end

-- Sprite size in sprite px: designed skins (SkinArt) pad the 24x32 body for capes, plumes and crowns.
function HeroPreview:_dims()
	local set = self.set
	if set and set.width and set.height then
		return set.width, set.height
	end
	return SPRITE_W, SPRITE_H
end

-- Fits k (whole screen pixels per sprite pixel) to the figure box.
function HeroPreview:_layout()
	local fig = self.Figure
	if not fig then return end
	-- Logical px: AbsoluteSize includes the UIScale, so the sprite pixel count is fitted in authored units.
	local size = UIKit.LogicalSize(fig)
	local w, h = size.X, size.Y
	if w <= 0 or h <= 0 then return end
	local sw, sh = self:_dims()
	local k = math.floor(h / (sh + PED_H + 1))
	k = math.min(k, math.floor(w * 0.8 / sw))
	k = math.clamp(k, MIN_K, MAX_K)
	if k == self.k and sw == self.spriteW and sh == self.spriteH then return end
	self.k, self.spriteW, self.spriteH = k, sw, sh
	self.Sprite.Size = UDim2.fromOffset(sw * k, sh * k)
	self:_placeSprite()
	for j, frame in ipairs(self.Tiers) do
		frame.Size = UDim2.fromOffset(PEDESTAL[j].w * k, k)
		frame.Position = UDim2.new(0.5, 0, 1, -(j - 1) * k)
	end
	self.Glow.Size = UDim2.fromOffset(PEDESTAL[1].w * k * 2, k * 2)
	self.Glow.Position = UDim2.new(0.5, 0, 1, -k)
end

-- Sprite position: standing on the pedestal, lifted by the bob (self.bob sprite px).
function HeroPreview:_placeSprite()
	if not self.Sprite or self.k <= 0 then return end
	self.Sprite.Position = UDim2.new(0.5, 0, 1, -(PED_H + self.bob) * self.k)
end

function HeroPreview:_refreshText()
	local player = Players.LocalPlayer
	if self.NameLabel then
		self.NameLabel.Text = player and string.upper(player.Name) or "PREVIEW"
	end
	if self.Badge then
		local level = player and tonumber(player:GetAttribute("Level"))
		self.Badge.Text = level and ("LV " .. tostring(math.floor(level))) or "LV --"
	end
end

function HeroPreview:_skin()
	local player = Players.LocalPlayer
	local skin = player and player:GetAttribute("SkinId")
	if type(skin) ~= "string" or skin == "" then
		skin = "Default"
	end
	return skin
end

function HeroPreview:_buildSet()
	local sprites = UIKit.Sprites()
	if not sprites then return nil end
	local ok, set = pcall(sprites.Forge.BuildCharacter, self:_skin())
	if not ok or type(set) ~= "table" then
		ok, set = pcall(sprites.Forge.BuildCharacter, "Default")
	end
	if ok and type(set) == "table" then
		return set
	end
	warn("[PixelRoyale] LobbyFX HeroPreview: could not build character sprite")
	return nil
end

function HeroPreview:_stopAnimator()
	if self.animator then
		self.animator:Destroy()
		self.animator = nil
	end
	self.walking = false
end

function HeroPreview:_startAnimator()
	self:_stopAnimator()
	if not self.set then
		self.set = self:_buildSet()
	end
	if not self.set then return end
	local sprites = UIKit.Sprites()
	if not sprites then return end
	self:_layout() -- the box follows the set's size
	local ok, animator = pcall(sprites.Animator.new, self.Sprite, self.set, { preload = true })
	if ok and animator then
		self.animator = animator
		animator:Play("idle", self:_idleFps())
	else
		warn("[PixelRoyale] LobbyFX HeroPreview: animator failed: " .. tostring(animator))
	end
end

-- Designed skins have a 4-frame idle (breathing, cape sway) with its own speed.
function HeroPreview:_idleFps()
	local fps = self.set and self.set.fps
	return fps and fps.idle or IDLE_FPS
end

-- Palette changed: drop the cached set and redraw when active.
function HeroPreview:_rebuildSkin()
	self.set = nil
	if self.active then
		self:_startAnimator()
	end
end

function HeroPreview:_update(dt)
	self.t += dt
	local t = self.t
	-- PixelArt setting: the pedestal glow pulse runs at SpriteRate (0 = steady). The hero's idle and walk always run.
	local glow = 0.6 + 0.3 * (0.5 + 0.5 * math.sin(TWO_PI * t * SettingsState.SpriteRate() / GLOW_PERIOD))
	glow = math.round(glow * 20) / 20
	if glow ~= self.glowLevel then
		self.glowLevel = glow
		self.Glow.BackgroundTransparency = glow
	end
	local bob = BOB_UP[math.floor(t / BOB_STEP) % #BOB_UP + 1]
	if bob ~= self.bob then
		self.bob = bob
		self:_placeSprite()
	end
	if not self.animator then return end
	if self.walking then
		if t >= self.walkEnd then
			self.walking = false
			self.animator:Play("idle", self:_idleFps())
			self.nextWalk = t + self.rng:NextNumber(WALK_GAP_MIN, WALK_GAP_MAX)
		end
	elseif t >= self.nextWalk then
		self.walking = true
		self.walkEnd = t + WALK_SECONDS
		self.animator:Play("walk", WALK_FPS)
	end
end

function HeroPreview:SetActive(active)
	active = active and true or false
	if active == self.active then return end
	self.active = active
	if active then
		self.nextWalk = self.t + self.rng:NextNumber(WALK_GAP_MIN, WALK_GAP_MAX)
		self:_startAnimator()
		self.conn = RunService.Heartbeat:Connect(function(dt)
			self:_update(dt)
		end)
	else
		if self.conn then
			self.conn:Disconnect()
			self.conn = nil
		end
		self:_stopAnimator()
		self.bob = 0
		self:_placeSprite()
	end
end

function HeroPreview:Destroy()
	self:SetActive(false)
	for _, c in ipairs(self.conns) do
		c:Disconnect()
	end
	self.conns = {}
	if self.Root then
		self.Root:Destroy()
		self.Root = nil
	end
end

return HeroPreview
