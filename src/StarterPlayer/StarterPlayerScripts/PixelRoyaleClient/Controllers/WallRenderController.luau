-- WallRenderController (Priority 95)
-- Pixel-art skins for every PR_Wall part: SurfaceGuis (cap on Top, face sprite on the two long sides),
-- damage-state swap, construction rise + scaffold blink while HP < MaxHP, a 2 s HP bar after damage,
-- and debris pops on CombatFx "Break" / "WallHit". Contract: ARCHITECTURE.md section 26.
-- Side effects only in Init/Start, so require is safe in Edit mode.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local WallRenderController = {
	Name = "WallRenderController",
	Priority = 95,
}

local PIXELS_PER_STUD = 5          -- sprite px per stud (wall faces are 40 px = 8 studs)
local MAX_DISTANCE = 220
local HP_BAR_TIME = 2              -- seconds the HP bar shows after damage
local RISE_MAX = 0.28              -- construction rise: 8 frames at 30 fps, Quad Out, pixel-snapped
local RISE_FPS = 30
local SCAFFOLD_HALF_PERIOD = 0.125 -- scaffold stepped on/off, a switch every 1/8 s (about 4 Hz)
local FLASH_HIT_TIME = 2 / 30      -- white tint on a damage-state swap (2 frames)
local FLASH_DONE_TIME = 1 / 30     -- one-frame flash when construction finishes
local CHIP_MIN, CHIP_MAX = 3, 5
local DEBRIS_SIZE = 0.35
local DEFAULT_MATERIAL = "Wood"
local MATERIAL_COLORS = {
	Wood = Color3.fromRGB(150, 100, 55),
	Brick = Color3.fromRGB(170, 70, 55),
	Metal = Color3.fromRGB(140, 150, 165),
}
-- Cue names use Wood | Brick | Metal (AudioConfig); anything else plays the default material.
local function cueMaterial(m)
	if MATERIAL_COLORS[m] then
		return m
	end
	return DEFAULT_MATERIAL
end
local ANIM_DISTANCE = 140             -- animated wall skins step their frames only this close to the camera
local AMBIENT_DISTANCE = 90           -- ambient skin particles only play this close to the camera
local AMBIENT_RATE, AMBIENT_BURST = 6, 6 -- global cap on ambient wall effects: about 6 a second
local RECENT_TIME = 1.5               -- a removed wall's skin is remembered this long, for its Break debris
local SCAFFOLD_COLOR = Color3.fromRGB(255, 213, 74)
local BAR_BG = Color3.fromRGB(18, 12, 36)
local BAR_FILL = Color3.fromRGB(75, 214, 90)
local FALLBACK_STATES = {
	{ above = 0.66, state = "intact" },
	{ above = 0.33, state = "dmg1" },
	{ above = 0, state = "dmg2" },
}

local function makeDebris()
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.SmoothPlastic
	p.Size = Vector3.new(DEBRIS_SIZE, DEBRIS_SIZE, DEBRIS_SIZE)
	p.Transparency = 1
	return p
end

local function resetDebris(p)
	p.Parent = nil
	p.Transparency = 1
end

local function fxFolder()
	local fx = Workspace:FindFirstChild("PR_ClientFX")
	if not fx then
		fx = Instance.new("Folder")
		fx.Name = "PR_ClientFX"
		fx.Parent = Workspace
	end
	return fx
end

local pixelFxCache = nil
local function pixelFx()
	if pixelFxCache == nil then
		local ok, mod = pcall(function()
			return require(script.Parent.Parent.UI.PixelFx)
		end)
		pixelFxCache = if ok and type(mod) == "table" then mod else false
	end
	return pixelFxCache or nil
end

-- Distance from pos to a box (0 inside it).
local function boxDistance(cf, size, pos)
	local lp = cf:PointToObjectSpace(pos)
	local h = size * 0.5
	local c = Vector3.new(math.clamp(lp.X, -h.X, h.X), math.clamp(lp.Y, -h.Y, h.Y), math.clamp(lp.Z, -h.Z, h.Z))
	return (lp - c).Magnitude
end

-- A skin's ambient effect made bigger for the moment the wall breaks (more particles, flung faster).
local breakSpecs = {}
local function breakSpec(skin, spec)
	local cached = breakSpecs[skin]
	if cached then
		return cached
	end
	local out = table.clone(spec)
	out.extent = math.round((spec.extent or 40) * 1.5)
	out.bursts = {}
	for i, b in spec.bursts do
		local c = table.clone(b)
		c.count = math.min(24, (b.count or 1) * 5)
		if type(b.speed) == "table" then
			c.speed = { b.speed[1] * 1.6, b.speed[2] * 1.6 }
		end
		out.bursts[i] = c
	end
	breakSpecs[skin] = out
	return out
end

-- Four yellow stripes and two posts, shown while the wall is under construction.
local function makeScaffold(parent)
	local sc = Instance.new("Frame")
	sc.Name = "Scaffold"
	sc.BackgroundTransparency = 1
	sc.BorderSizePixel = 0
	sc.Size = UDim2.fromScale(1, 1)
	sc.Visible = false
	sc.Parent = parent
	for i = 1, 4 do
		local bar = Instance.new("Frame")
		bar.BackgroundColor3 = SCAFFOLD_COLOR
		bar.BackgroundTransparency = 0.35
		bar.BorderSizePixel = 0
		bar.Position = UDim2.fromScale(0, i * 0.2 - 0.12)
		bar.Size = UDim2.fromScale(1, 0.04)
		bar.Parent = sc
	end
	for _, x in ipairs({ 0.02, 0.96 }) do
		local post = Instance.new("Frame")
		post.BackgroundColor3 = SCAFFOLD_COLOR
		post.BackgroundTransparency = 0.35
		post.BorderSizePixel = 0
		post.Position = UDim2.fromScale(x, 0)
		post.Size = UDim2.fromScale(0.02, 1)
		post.Parent = sc
	end
	return sc
end

function WallRenderController:Init(registry)
	self.Registry = registry
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	self.PR = pr
	local util = pr:WaitForChild("Util", 10)
	self.Trove = require(util:WaitForChild("Trove", 10))
	self.Pool = require(util:WaitForChild("Pool", 10))
	self.Constants = require(pr:WaitForChild("Constants", 10))
	local sprites = pr:WaitForChild("Sprites", 10)
	self.SpriteForge = require(sprites:WaitForChild("SpriteForge", 10))
	self.SpriteRenderer = require(sprites:WaitForChild("SpriteRenderer", 10))
	-- Per-skin wall particles (SkinArt.Fx.Wall[skin] = { debris = { Color3 }, ambient = { every, spec } }).
	local okArt, art = pcall(function()
		return require(sprites:WaitForChild("SkinArt", 10))
	end)
	self.WallFx = if okArt and type(art) == "table" and type(art.Fx) == "table" and type(art.Fx.Wall) == "table" then art.Fx.Wall else {}
	self.Recent = {}  -- { cf, size, skin, t } of walls removed in the last RECENT_TIME seconds
	self.AmbientTokens = AMBIENT_BURST
	self.Net = require(pr:WaitForChild("Net", 10))
	self.SettingsState = require(pr:WaitForChild("SettingsState", 10))
	self.AudioCue = require(pr:WaitForChild("AudioCue", 10))
	self.ReducedFlashing = false -- kept current by Start (Observe)
	self.ShadowsOn = true
	self.SpriteRate = 1
	self.Walls = {}   -- wall part -> record
	self.Particles = {}
	self.Config = nil
	self.Fx = nil
	self.Debris = nil
end

function WallRenderController:Start()
	self.StopFlashSetting = self.SettingsState.Observe("ReducedFlashing", function(v)
		self.ReducedFlashing = v == true
	end)
	self.StopShadowSetting = self.SettingsState.Observe("Shadows", function(on)
		self.ShadowsOn = on == true
		for _, rec in pairs(self.Walls) do
			if rec.shadow then
				rec.shadow.Parent = if self.ShadowsOn then self.Fx else nil
			end
		end
	end)
	self.StopRateSetting = self.SettingsState.Observe("PixelArt", function()
		self.SpriteRate = self.SettingsState.SpriteRate()
	end)
	local okCfg, cfg = pcall(function()
		return require(self.PR:WaitForChild("Config", 10):WaitForChild("BuildConfig", 10))
	end)
	if okCfg and type(cfg) == "table" then
		self.Config = cfg
	else
		warn("[WallRenderController] BuildConfig unavailable: " .. tostring(cfg))
	end

	self.Fx = fxFolder()
	self.Debris = self.Pool.new(makeDebris, resetDebris)

	local tag = self.Constants.Tags.Wall or "PR_Wall"
	for _, inst in CollectionService:GetTagged(tag) do
		self:_addWall(inst)
	end
	CollectionService:GetInstanceAddedSignal(tag):Connect(function(inst)
		self:_addWall(inst)
	end)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(function(inst)
		self:_removeWall(inst)
	end)

	self.Net.Unreliable("CombatFx").OnClientEvent:Connect(function(kind, data)
		self:_onCombatFx(kind, data)
	end)

	RunService.RenderStepped:Connect(function(dt)
		self:_update(dt)
	end)
end

-- Wall state helpers -------------------------------------------------------------

function WallRenderController:_hpValues(part)
	local attrs = self.Constants.WallAttr
	local hp = tonumber(part:GetAttribute(attrs.HP)) or 0
	local maxHp = tonumber(part:GetAttribute(attrs.MaxHP)) or 0
	return hp, maxHp
end

-- True while the wall is still being built: server clock inside [BuiltAt, BuiltAt + BuildTime).
function WallRenderController:_isConstructing(part, serverNow: number): boolean
	local attrs = self.Constants.WallAttr
	local buildTime = tonumber(part:GetAttribute(attrs.BuildTime)) or 0
	local builtAt = tonumber(part:GetAttribute(attrs.BuiltAt))
	return buildTime > 0 and builtAt ~= nil and serverNow < builtAt + buildTime
end

-- Expected HP: maxHP * (sf + (1 - sf) * progress) while constructing (sf = startFraction, progress over BuildTime),
-- otherwise maxHP. Damage state is HP / expected, so a fresh wall at 30 % HP is not shown as cracked.
function WallRenderController:_expectedHP(part, maxHp: number): number
	if maxHp <= 0 or not self:_isConstructing(part, workspace:GetServerTimeNow()) then
		return maxHp
	end
	local attrs = self.Constants.WallAttr
	local mat = part:GetAttribute(attrs.Material)
	local def = self.Config and type(mat) == "string" and self.Config.Materials and self.Config.Materials[mat]
	local sf = (type(def) == "table" and tonumber(def.startFraction)) or 0.3
	local builtAt = tonumber(part:GetAttribute(attrs.BuiltAt)) or 0
	local buildTime = tonumber(part:GetAttribute(attrs.BuildTime)) or 1
	local progress = math.clamp((workspace:GetServerTimeNow() - builtAt) / buildTime, 0, 1)
	return maxHp * (sf + (1 - sf) * progress)
end

-- Damage state from the HP fraction, using the BuildConfig.DamageStates thresholds.
function WallRenderController:_stateFor(part)
	local hp, maxHp = self:_hpValues(part)
	local denom = self:_expectedHP(part, maxHp)
	if self.Config and type(self.Config.GetDamageState) == "function" then
		return self.Config.GetDamageState(hp, denom)
	end
	local frac = if denom > 0 then hp / denom else 0
	for _, entry in ipairs(FALLBACK_STATES) do
		if frac > entry.above then
			return entry.state
		end
	end
	return FALLBACK_STATES[#FALLBACK_STATES].state
end

-- Tracking -----------------------------------------------------------------------

function WallRenderController:_makeBar(part)
	local gui = Instance.new("BillboardGui")
	gui.Name = "PR_WallHP"
	gui.Adornee = part
	gui.Size = UDim2.fromOffset(60, 8)
	gui.StudsOffsetWorldSpace = Vector3.new(0, part.Size.Y / 2 + 0.8, 0)
	gui.AlwaysOnTop = false
	gui.LightInfluence = 0
	gui.MaxDistance = MAX_DISTANCE
	gui.Enabled = false
	gui.Parent = part
	local bg = Instance.new("Frame")
	bg.BackgroundColor3 = BAR_BG
	bg.BorderSizePixel = 0
	bg.Size = UDim2.fromScale(1, 1)
	bg.Parent = gui
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BackgroundColor3 = BAR_FILL
	fill.BorderSizePixel = 0
	fill.Size = UDim2.fromScale(1, 1)
	fill.Parent = bg
	return gui, fill
end

function WallRenderController:_addWall(part)
	if not part:IsA("BasePart") or self.Walls[part] then
		return
	end
	local attrs = self.Constants.WallAttr
	local trove = self.Trove.new()
	local rec = {
		part = part,
		trove = trove,
		buildTrove = self.Trove.new(),
		scaffolds = {},
		flashes = {},
		flashUntil = 0,
		wasBuilding = false,
		state = nil,
		lastHp = nil,
		hpBarUntil = 0,
		skin = "Default",
		isH = true,
		anims = {},       -- { handle, n, fps } for every mounted sprite with more than one frame
		nextAmbient = 0,
	}
	self.Walls[part] = rec
	trove:Add(rec.buildTrove)

	local bar, fill = self:_makeBar(part)
	trove:Add(bar)
	rec.bar = bar
	rec.fill = fill

	-- Client-only drop shadow under the wall, pooled and released with the wall (Clean on untag / Destroying).
	local shadow = self:_acquireShadow(part)
	rec.shadow = shadow
	trove:Add(function()
		rec.shadow = nil
		self:_releaseShadow(shadow)
	end)

	trove:Add(part.Destroying:Connect(function()
		self:_removeWall(part)
	end))
	trove:Add(part:GetAttributeChangedSignal(attrs.HP):Connect(function()
		self:_onHpChanged(rec)
	end))
	trove:Add(part:GetAttributeChangedSignal(attrs.Material):Connect(function()
		self:_build(rec, false)
	end))
	trove:Add(part:GetAttributeChangedSignal(attrs.SkinId):Connect(function()
		self:_build(rec, false)
	end))

	rec.lastHp = self:_hpValues(part)
	rec.wasBuilding = self:_isConstructing(part, workspace:GetServerTimeNow())
	self:_build(rec, rec.wasBuilding)
	if rec.wasBuilding then
		-- The one Build cue of a wall: at the moment it is placed. Walls that were there before stay silent.
		self.AudioCue.Play("Build_" .. cueMaterial(part:GetAttribute(attrs.Material)), part.Position)
	end
end

function WallRenderController:_removeWall(part)
	local rec = self.Walls[part]
	if rec then
		self.Walls[part] = nil
		if rec.skin ~= "Default" and self.WallFx[rec.skin] then
			self:_pruneRecent(os.clock())
			table.insert(self.Recent, { cf = part.CFrame, size = part.Size, skin = rec.skin, t = os.clock() })
		end
		rec.trove:Clean()
	end
end

function WallRenderController:_pruneRecent(now)
	local list = self.Recent
	for i = #list, 1, -1 do
		if now - list[i].t > RECENT_TIME then
			table.remove(list, i)
		end
	end
end

-- Particle look of the wall nearest to pos (live, or removed in the last RECENT_TIME seconds), or nil for a
-- default skin or no wall within 3 studs.
function WallRenderController:_skinFxAt(pos)
	local bestSkin, bestD = nil, 3
	for part, rec in pairs(self.Walls) do
		local d = boxDistance(part.CFrame, part.Size, pos)
		if d < bestD then
			bestSkin, bestD = rec.skin, d
		end
	end
	self:_pruneRecent(os.clock())
	for _, r in ipairs(self.Recent) do
		local d = boxDistance(r.cf, r.size, pos)
		if d < bestD then
			bestSkin, bestD = r.skin, d
		end
	end
	return bestSkin and self.WallFx[bestSkin], bestSkin
end

-- Drop shadows: pooled, client-only, anchored, no collision or queries. Black at 60 % transparency,
-- footprint of the wall, offset +0.7 X and +0.7 Z (light from the top-left).
local SHADOW_OFFSET_X, SHADOW_OFFSET_Z = 0.7, 0.7
local SHADOW_Y = 0.06
local SHADOW_THICKNESS = 0.1
local SHADOW_TRANSPARENCY = 0.6

local function makeShadow()
	local p = Instance.new("Part")
	p.Name = "PR_WallShadow"
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.SmoothPlastic
	p.Color = Color3.new(0, 0, 0)
	p.Transparency = SHADOW_TRANSPARENCY
	p.Size = Vector3.new(1, SHADOW_THICKNESS, 1)
	return p
end

local function resetShadow(p)
	p.Parent = nil
end

function WallRenderController:_acquireShadow(part)
	if not self.ShadowPool then
		self.ShadowPool = self.Pool.new(makeShadow, resetShadow)
	end
	local s = self.ShadowPool:Get()
	local size = part.Size
	s.Size = Vector3.new(size.X, SHADOW_THICKNESS, size.Z)
	s.CFrame = CFrame.new(part.Position.X + SHADOW_OFFSET_X, SHADOW_Y, part.Position.Z + SHADOW_OFFSET_Z)
	s.Transparency = SHADOW_TRANSPARENCY
	s.Parent = if self.ShadowsOn then self.Fx else nil
	return s
end

function WallRenderController:_releaseShadow(s)
	if self.ShadowPool and s then
		self.ShadowPool:Release(s)
	end
end

function WallRenderController:_onHpChanged(rec)
	local hp = self:_hpValues(rec.part)
	local prev = rec.lastHp
	rec.lastHp = hp
	if prev ~= nil and hp < prev then
		rec.hpBarUntil = os.clock() + HP_BAR_TIME
	end
	local state = self:_stateFor(rec.part)
	if state ~= rec.state then
		self:_build(rec, false)
		rec.flashUntil = os.clock() + FLASH_HIT_TIME
	end
end

-- Sprites ------------------------------------------------------------------------

function WallRenderController:_surfaceGui(rec, normal, name)
	local gui = Instance.new("SurfaceGui")
	gui.Name = name
	gui.Face = normal
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = PIXELS_PER_STUD
	gui.LightInfluence = 0
	gui.AlwaysOnTop = false
	gui.Parent = rec.part
	rec.buildTrove:Add(gui)
	local rise = Instance.new("Frame")
	rise.Name = "Rise"
	rise.BackgroundTransparency = 1
	rise.BorderSizePixel = 0
	rise.Size = UDim2.fromScale(1, 1)
	rise.Parent = gui
	-- White tint frame, hidden until a damage swap or the completion flash.
	local flash = Instance.new("Frame")
	flash.Name = "Flash"
	flash.BackgroundColor3 = Color3.new(1, 1, 1)
	flash.BackgroundTransparency = 0.4
	flash.BorderSizePixel = 0
	flash.Size = UDim2.fromScale(1, 1)
	flash.ZIndex = 5
	flash.Visible = false
	flash.Parent = rise
	table.insert(rec.flashes, flash)
	return rise
end

-- Builds (or rebuilds) every SurfaceGui of the wall for its material, skin and damage state.
-- animate = true plays the construction rise and shows the scaffold overlay.
function WallRenderController:_build(rec, animate)
	local part = rec.part
	local attrs = self.Constants.WallAttr
	local material = part:GetAttribute(attrs.Material)
	if type(material) ~= "string" then
		material = DEFAULT_MATERIAL
	end
	local skin = part:GetAttribute(attrs.SkinId)
	if type(skin) ~= "string" then
		skin = "Default"
	end
	local state = self:_stateFor(part)
	local okF, faceSet = pcall(self.SpriteForge.BuildWallFace, material, skin, state)
	local okC, capSet = pcall(self.SpriteForge.BuildWallCap, material, skin, state)
	if not okF or not okC or type(faceSet) ~= "table" or type(capSet) ~= "table" then
		warn("[WallRenderController] wall sprites failed: " .. tostring(faceSet) .. " / " .. tostring(capSet))
		return
	end

	rec.state = state
	rec.buildTrove:Clean()
	rec.scaffolds = {}
	rec.flashes = {}
	rec.anims = {}
	if rec.skin ~= skin then
		rec.skin = skin
		local amb = self.WallFx[skin] and self.WallFx[skin].ambient
		rec.nextAmbient = os.clock() + (if amb then math.random() * ((amb.every and amb.every[2]) or 2) else 0)
	end

	local buildTime = tonumber(part:GetAttribute(attrs.BuildTime)) or RISE_MAX
	local riseTime = if buildTime > 0 then math.min(RISE_MAX, buildTime) else RISE_MAX
	local size = part.Size
	local isH = size.X >= size.Z
	rec.isH = isH
	local along = if isH then size.X else size.Z
	local thick = if isH then size.Z else size.X
	local normals = if isH then { Enum.NormalId.Front, Enum.NormalId.Back } else { Enum.NormalId.Left, Enum.NormalId.Right }

	for _, normal in ipairs(normals) do
		local rise = self:_surfaceGui(rec, normal, "PR_WallFace")
		local holder = Instance.new("Frame")
		holder.BackgroundTransparency = 1
		holder.BorderSizePixel = 0
		holder.Size = UDim2.fromScale(1, 1)
		holder.Parent = rise
		self:_mount(rec, holder, faceSet)
		local sc = makeScaffold(rise)
		table.insert(rec.scaffolds, sc)
		self:_rise(rise, animate, riseTime, faceSet.height)
	end

	local rise = self:_surfaceGui(rec, Enum.NormalId.Top, "PR_WallCap")
	local holder = Instance.new("Frame")
	holder.BackgroundTransparency = 1
	holder.BorderSizePixel = 0
	-- The Top SurfaceGui canvas is part Z wide and part X tall (readback: a V wall, long in Z, gives 40 x 6 px; an
	-- H wall gives 6 x 40 px). The cap sprite is 40 x 6 (length x thickness): it fills a V canvas unrotated, and an H
	-- canvas after a 90 degree turn, so the cap runs along the wall in both cases.
	if isH then
		holder.AnchorPoint = Vector2.new(0.5, 0.5)
		holder.Position = UDim2.fromScale(0.5, 0.5)
		holder.Size = UDim2.fromOffset(math.round(along * PIXELS_PER_STUD), math.round(thick * PIXELS_PER_STUD))
		holder.Rotation = 90
	else
		holder.Size = UDim2.fromScale(1, 1)
	end
	holder.Parent = rise
	self:_mount(rec, holder, capSet)
	self:_rise(rise, animate, riseTime, capSet.height)
end

-- Mounts a wall sprite. An animated skin (several frames) gets every frame mounted at once (MountFrames) and is
-- stepped by _update, which only toggles which frame is opaque, so the loop never flickers.
function WallRenderController:_mount(rec, holder, set)
	local frames = set.anims and set.anims.default
	local n = if type(frames) == "table" then #frames else 1
	if n > 1 and self.SpriteRenderer.MountFrames then
		local stack = self.SpriteRenderer.MountFrames(holder, set, "default")
		rec.buildTrove:Add(stack)
		local fps = (type(set.fps) == "table" and set.fps.default) or 8
		table.insert(rec.anims, { handle = stack, n = n, fps = fps })
		return
	end
	rec.buildTrove:Add(self.SpriteRenderer.Mount(holder, set, "default", 1))
end

-- Ambient skin particles (Epic and up): now and then at a random spot on the face the camera sees.
function WallRenderController:_ambient(rec, now, camPos)
	if now < rec.nextAmbient then
		return
	end
	local fx = self.WallFx[rec.skin]
	local amb = fx and fx.ambient
	if not amb then
		rec.nextAmbient = math.huge
		return
	end
	local every = amb.every or { 1, 2 }
	rec.nextAmbient = now + every[1] + math.random() * (every[2] - every[1])
	local part = rec.part
	if camPos == nil or self.AmbientTokens < 1 or (part.Position - camPos).Magnitude > AMBIENT_DISTANCE or self.SettingsState.ParticleScale() <= 0 then
		return
	end
	local fxMod = pixelFx()
	if not fxMod then
		return
	end
	self.AmbientTokens -= 1
	local size = part.Size
	local cf = part.CFrame
	local lc = cf:PointToObjectSpace(camPos)
	local halfLen = (if rec.isH then size.X else size.Z) * 0.5
	local halfThick = (if rec.isH then size.Z else size.X) * 0.5
	local t = (math.random() * 2 - 1) * halfLen * 0.8
	local y = (math.random() * 2 - 1) * size.Y * 0.35
	local side = if (if rec.isH then lc.Z else lc.X) >= 0 then 1 else -1
	local off = if rec.isH then Vector3.new(t, y, side * (halfThick + 0.3)) else Vector3.new(side * (halfThick + 0.3), y, t)
	pcall(fxMod.PlayWorld, cf:PointToWorldSpace(off), amb.spec, { maxDistance = AMBIENT_DISTANCE + 20 })
end

-- Construction rise: Quad Out over riseTime, stepped per frame at RISE_FPS, offsets rounded to whole
-- sprite pixels so the content stays crisp. pixelH = sprite height in pixels (= canvas pixels).
function WallRenderController:_rise(rise, animate, riseTime, pixelH)
	if not animate then
		return
	end
	rise.Position = UDim2.fromOffset(0, pixelH)
	local frames = math.max(2, math.round(riseTime * RISE_FPS))
	task.spawn(function()
		for f = 1, frames do
			task.wait(riseTime / frames)
			if rise.Parent == nil then
				return
			end
			local t = f / frames
			local eased = 1 - (1 - t) * (1 - t)
			rise.Position = UDim2.fromOffset(0, math.round(pixelH * (1 - eased)))
		end
		if rise.Parent ~= nil then
			rise.Position = UDim2.fromOffset(0, 0)
		end
	end)
end

-- Update loop: scaffold blink while building, HP bar visibility -----------------

function WallRenderController:_update(dt)
	self:_stepParticles(dt)
	local now = os.clock()
	local serverNow = workspace:GetServerTimeNow()
	local blink = self.ReducedFlashing or math.floor(now / SCAFFOLD_HALF_PERIOD) % 2 == 0 -- reduced flashing: steady scaffold
	local cam = Workspace.CurrentCamera
	local camPos = cam and cam.CFrame.Position
	self.AmbientTokens = math.min(AMBIENT_BURST, self.AmbientTokens + AMBIENT_RATE * dt)
	for part, rec in pairs(self.Walls) do
		if #rec.anims > 0 and camPos and (part.Position - camPos).Magnitude < ANIM_DISTANCE then
			for _, a in ipairs(rec.anims) do
				a.handle:SetFrame("default", math.floor(now * a.fps * self.SpriteRate) % a.n + 1) -- PixelArt setting: 0 = still
			end
		end
		self:_ambient(rec, now, camPos)
		local hp, maxHp = self:_hpValues(part)
		-- Scaffold and rise belong to construction only: a damaged finished wall never heals, so it must not blink forever.
		local building = self:_isConstructing(part, serverNow)
		if rec.wasBuilding and not building then
			-- Construction finished: completion flash, landing dust, and the damage sprite for the real HP.
			rec.flashUntil = now + FLASH_DONE_TIME
			self:_landDust(part)
			if self:_stateFor(part) ~= rec.state then
				self:_build(rec, false)
			end
		end
		rec.wasBuilding = building
		local show = building and blink
		for _, sc in ipairs(rec.scaffolds) do
			sc.Visible = show
		end
		local flashOn = now < rec.flashUntil
		-- Reduced flashing: the white flash becomes a faint steady tint over the same time.
		local flashAlpha = if self.ReducedFlashing then 0.8 else 0.4
		for _, f in ipairs(rec.flashes) do
			f.Visible = flashOn
			if f.BackgroundTransparency ~= flashAlpha then
				f.BackgroundTransparency = flashAlpha
			end
		end
		local showBar = now < rec.hpBarUntil
		rec.bar.Enabled = showBar
		if showBar and maxHp > 0 then
			rec.fill.Size = UDim2.fromScale(math.clamp(hp / maxHp, 0, 1), 1)
		end
	end
end

-- Debris ---------------------------------------------------------------------------

-- Particles: pooled square parts with gravity, drag and a lifetime, stepped every RenderStepped.
-- Chunks pop when their lifetime ends; dust grows and fades. Y never goes below FLOOR_Y.
local GRAVITY = 20
local DRAG = 4                   -- horizontal velocity decay (per second)
local FLOOR_Y = 0.5
local FLASH_TIME = 0.05
local LAND_DUST_COUNT_MIN, LAND_DUST_COUNT_MAX = 4, 6   -- landing dust puffs when construction completes
local LAND_DUST_LIFE = 0.4
local LAND_DUST_DRAG = 8                              -- heavy horizontal drag (per second)
local LAND_DUST_ALPHA = 0.5                           -- starting transparency (low opacity), fades to 1
local LAND_DUST_COLOR = Color3.fromRGB(160, 140, 110)

function WallRenderController:_spawn(pos, color, size, vel, life, kind, drag, alpha)
	local p = self.Debris:Get()
	p.Size = Vector3.new(size, size, size)
	p.Color = color
	p.Transparency = 0
	p.Parent = self.Fx
	-- Snapped rotation in 90 degree steps (pixel art, no smooth spin).
	local rot = CFrame.Angles(0, math.rad(90 * math.random(0, 3)), 0)
	self.Particles[#self.Particles + 1] = {
		part = p, pos = pos, vel = vel, age = 0, life = life, size = size, kind = kind, rot = rot, drag = drag or DRAG, alpha = alpha or 0,
	}
end

function WallRenderController:_stepParticles(dt)
	local list = self.Particles
	local i = #list
	while i >= 1 do
		local q = list[i]
		q.age += dt
		if q.age >= q.life then
			self.Debris:Release(q.part)
			table.remove(list, i)
		else
			local v = q.vel
			if q.kind ~= "flash" then
				local k = math.exp(-q.drag * dt)
				v = Vector3.new(v.X * k, v.Y - GRAVITY * dt, v.Z * k)
				q.vel = v
			end
			q.pos = q.pos + v * dt
			if q.pos.Y < FLOOR_Y then
				q.pos = Vector3.new(q.pos.X, FLOOR_Y, q.pos.Z)
				q.vel = Vector3.new(q.vel.X, 0, q.vel.Z)
			end
			local p = q.part
			p.CFrame = CFrame.new(q.pos) * q.rot
			if q.kind == "dust" then
				local t = q.age / q.life
				local s = q.size + (1.2 - q.size) * t
				p.Size = Vector3.new(s, s, s)
				p.Transparency = q.alpha + (1 - q.alpha) * t
			end
		end
		i -= 1
	end
end

-- Break: a one-frame flash, 10-14 chunks in 2-3 shades (0.25-0.6 s), 3-4 grey dust puffs (0.4 s).
function WallRenderController:_break(pos, material)
	self.AudioCue.Play("Break_" .. cueMaterial(material), pos)
	local base = MATERIAL_COLORS[material] or MATERIAL_COLORS.Wood
	local shades = { base, base:Lerp(Color3.new(0, 0, 0), 0.2), base:Lerp(Color3.new(1, 1, 1), 0.25) }
	local fx, skin = self:_skinFxAt(pos)
	if fx and type(fx.debris) == "table" and #fx.debris > 0 then
		shades = fx.debris
		base = fx.debris[1]
	end
	if fx and fx.ambient and fx.ambient.spec then
		-- Epic and up: the wall's own particles burst out as it breaks (ghost wisps, embers, stars ...).
		local fxMod = pixelFx()
		if fxMod then
			pcall(fxMod.PlayWorld, pos + Vector3.new(0, 1.5, 0), breakSpec(skin, fx.ambient.spec), { maxDistance = 200 })
		end
	end
	if not self.ReducedFlashing then
		self:_spawn(pos, base:Lerp(Color3.new(1, 1, 1), 0.7), 3, Vector3.zero, FLASH_TIME, "flash")
	end
	for _ = 1, self.SettingsState.ParticleCount(math.random(10, 14)) do
		local ang = math.random() * math.pi * 2
		local speed = 6 + math.random() * 8
		local vel = Vector3.new(math.cos(ang) * speed, 4 + math.random() * 4, math.sin(ang) * speed)
		local size = 0.3 + math.random() * 0.6
		local color = shades[math.random(1, #shades)]
		self:_spawn(pos, color, size, vel, 0.25 + math.random() * 0.35, "chunk")
	end
	for _ = 1, self.SettingsState.ParticleCount(math.random(3, 4)) do
		local ang = math.random() * math.pi * 2
		local vel = Vector3.new(math.cos(ang) * 1.5, 0.5, math.sin(ang) * 1.5)
		self:_spawn(pos + Vector3.new(0, 0.5, 0), Color3.fromRGB(150, 150, 150), 0.4, vel, 0.4, "dust")
	end
end

-- Construction complete: 4-6 low-opacity brown/grey dust squares spread outward from the wall base along both faces.
-- Heavy drag, fade over LAND_DUST_LIFE, pooled, client-only. Y never goes below FLOOR_Y (0.5).
function WallRenderController:_landDust(part)
	local size = part.Size
	local isH = size.X >= size.Z
	local along = if isH then Vector3.new(1, 0, 0) else Vector3.new(0, 0, 1)
	local normal = if isH then Vector3.new(0, 0, 1) else Vector3.new(1, 0, 0)
	local halfLen = (if isH then size.X else size.Z) * 0.5
	local halfThick = (if isH then size.Z else size.X) * 0.5
	local centre = part.Position
	for _ = 1, self.SettingsState.ParticleCount(math.random(LAND_DUST_COUNT_MIN, LAND_DUST_COUNT_MAX)) do
		local t = (math.random() * 2 - 1) * halfLen
		local side = if math.random() < 0.5 then -1 else 1
		local pos = Vector3.new(centre.X, FLOOR_Y + 0.1, centre.Z) + along * t + normal * (side * halfThick)
		local speed = 2.5 + math.random() * 2
		local vel = normal * (side * speed) + along * ((math.random() * 2 - 1) * 1)
		self:_spawn(pos, LAND_DUST_COLOR, 0.3 + math.random() * 0.15, vel, LAND_DUST_LIFE, "dust", LAND_DUST_DRAG, LAND_DUST_ALPHA)
	end
end

-- WallHit: 3-5 tiny chips (0.2-0.35 studs, 0.2-0.3 s) and a one-frame tint on the nearest wall.
function WallRenderController:_hit(pos, material)
	self.AudioCue.Play("Harvest_" .. cueMaterial(material), pos, { volume = 0.6 }) -- the same knock as harvesting, softer
	local base = MATERIAL_COLORS[material] or MATERIAL_COLORS.Wood
	local fx = self:_skinFxAt(pos)
	local themed = fx and type(fx.debris) == "table" and #fx.debris > 0 and fx.debris or nil
	for _ = 1, self.SettingsState.ParticleCount(math.random(CHIP_MIN, CHIP_MAX)) do
		local ang = math.random() * math.pi * 2
		local speed = 3 + math.random() * 3
		local vel = Vector3.new(math.cos(ang) * speed, 2 + math.random() * 2, math.sin(ang) * speed)
		local color = if themed then themed[math.random(1, #themed)] else base:Lerp(Color3.new(1, 1, 1), math.random() * 0.3)
		self:_spawn(pos, color, 0.2 + math.random() * 0.15, vel, 0.2 + math.random() * 0.1, "chunk")
	end
	local best, bestD = nil, 3.5
	for part in pairs(self.Walls) do
		local d = (part.Position - pos).Magnitude
		if d < bestD then
			best, bestD = part, d
		end
	end
	if best and best.Parent and not self.ReducedFlashing then
		local original = best.Color
		best.Color = original:Lerp(Color3.new(1, 1, 1), 0.5)
		task.defer(function()
			task.wait()
			if best.Parent then
				best.Color = original
			end
		end)
	end
end


function WallRenderController:_onCombatFx(kind, data)
	if type(data) ~= "table" or typeof(data.pos) ~= "Vector3" then
		return
	end
	local material = if type(data.material) == "string" then data.material else DEFAULT_MATERIAL
	if kind == "Break" then
		self:_break(data.pos, material)
	elseif kind == "WallHit" then
		self:_hit(data.pos, material)
	end
end

return WallRenderController
