-- WallRenderController (Priority 95)
-- Pixel-art skins for every PR_Wall part. Only walls the camera can see (ViewCull group "Walls") have GUIs,
-- a shadow and an HP bar. A shown wall uses one visual from a pool: a cap SurfaceGui (Top) and one long-side
-- SurfaceGui, both adorned to the wall and parented in Workspace.PR_Sprites.
-- Damage-state swap, construction rise and scaffold blink while HP < MaxHP, a 2 s HP bar after damage,
-- and debris pops on CombatFx "Break" / "WallHit". Contract: ARCHITECTURE.md sections 26 and 81.
-- Side effects only in Init/Start, so require is safe in Edit mode.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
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
-- Pool limits: free visuals per key and in all, free HP bars.
local VISUAL_FREE_PER_KEY = 6
local VISUAL_FREE_TOTAL = 60
local BAR_FREE_MAX = 12
local SIDE_HYSTERESIS = 1             -- studs: a wall keeps its long-side face inside this band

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

local function spritesFolder()
	local f = Workspace:FindFirstChild("PR_Sprites")
	if not f then
		f = Instance.new("Folder")
		f.Name = "PR_Sprites"
		f.Parent = Workspace
	end
	return f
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

-- The long side that faces the camera. H walls (long in X): Back (+Z) or Front, V walls (long in Z): Right (+X) or
-- Left, by which side of the wall the camera is on; inside the hysteresis band the current face is kept. The camera
-- sits a little toward +Z, so H walls show Back everywhere but along the bottom edge of the screen.
local function sideFaceFor(isH: boolean, wallPos: Vector3, camPos: Vector3, current)
	local d = if isH then camPos.Z - wallPos.Z else camPos.X - wallPos.X
	if current ~= nil and math.abs(d) <= SIDE_HYSTERESIS then
		return current
	end
	if isH then
		return if d >= 0 then Enum.NormalId.Back else Enum.NormalId.Front
	end
	return if d >= 0 then Enum.NormalId.Right else Enum.NormalId.Left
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

-- Visual parts (pooled with the visual) --------------------------------------------

local function newGui(name, face, parent)
	local gui = Instance.new("SurfaceGui")
	gui.Name = name
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = PIXELS_PER_STUD
	gui.LightInfluence = 0
	gui.AlwaysOnTop = false
	gui.Enabled = false
	gui.Parent = parent
	return gui
end

local function newRise(gui)
	local rise = Instance.new("Frame")
	rise.Name = "Rise"
	rise.BackgroundTransparency = 1
	rise.BorderSizePixel = 0
	rise.Size = UDim2.fromScale(1, 1)
	rise.Parent = gui
	return rise
end

-- White tint frame, hidden until a damage swap or the completion flash.
local function newFlash(rise)
	local flash = Instance.new("Frame")
	flash.Name = "Flash"
	flash.BackgroundColor3 = Color3.new(1, 1, 1)
	flash.BackgroundTransparency = 0.4
	flash.BorderSizePixel = 0
	flash.Size = UDim2.fromScale(1, 1)
	flash.ZIndex = 5
	flash.Visible = false
	flash.Parent = rise
	return flash
end

local function newHolder(parent)
	local holder = Instance.new("Frame")
	holder.BackgroundTransparency = 1
	holder.BorderSizePixel = 0
	holder.Size = UDim2.fromScale(1, 1)
	holder.Parent = parent
	return holder
end

-- Bar: a BillboardGui with a background and a fill; pooled, Adornee and Enabled set per use.
local function makeBar()
	local gui = Instance.new("BillboardGui")
	gui.Name = "PR_WallHP"
	gui.Size = UDim2.fromOffset(60, 8)
	gui.AlwaysOnTop = false
	gui.LightInfluence = 0
	gui.MaxDistance = MAX_DISTANCE
	gui.Enabled = false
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
	return { gui = gui, fill = fill }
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
	self.Walls = {}   -- wall part -> record (every tagged wall; GUIs only while shown)
	self.Particles = {}
	self.VisualFree = {}      -- visual key -> list of free visuals
	self.VisualFreeCount = 0
	self.BarFree = {}         -- free HP bars
	self.Config = nil
	self.Fx = nil
	self.Sprites = nil
	self.Debris = nil
	self.ShadowPool = nil
	-- Walls are shown by ViewCull (section 80): the group calls _show / _hide on the part.
	self.Group = require(script.Parent.Parent.ViewCull).new({
		name = "Walls",
		perFrame = 4,
		onShow = function(part)
			self:_show(part)
		end,
		onHide = function(part)
			self:_hide(part)
		end,
	})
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
	self.Sprites = spritesFolder()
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

	self:_bindDev()
end

-- Studio test function PlayerGui.PR_DevClient.WallStats (BindableFunction).
function WallRenderController:Stats()
	local walls, shown = 0, 0
	for _ in pairs(self.Walls) do
		walls += 1
	end
	for _ in pairs(self.Group.Shown) do
		shown += 1
	end
	return { walls = walls, shown = shown, free = self.VisualFreeCount }
end

function WallRenderController:_bindDev()
	if not RunService:IsStudio() then
		return
	end
	local player = Players.LocalPlayer
	local pg = player:FindFirstChildOfClass("PlayerGui") or player:WaitForChild("PlayerGui", 10)
	if pg == nil then
		return
	end
	local dev = pg:FindFirstChild("PR_DevClient")
	if dev == nil then
		dev = Instance.new("Folder")
		dev.Name = "PR_DevClient"
		dev.Parent = pg
	end
	local old = dev:FindFirstChild("WallStats")
	if old then
		old:Destroy()
	end
	local bf = Instance.new("BindableFunction")
	bf.Name = "WallStats"
	bf.OnInvoke = function()
		return self:Stats()
	end
	bf.Parent = dev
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
	local serverNow = workspace:GetServerTimeNow()
	if maxHp <= 0 or not self:_isConstructing(part, serverNow) then
		return maxHp
	end
	local attrs = self.Constants.WallAttr
	local mat = part:GetAttribute(attrs.Material)
	local def = self.Config and type(mat) == "string" and self.Config.Materials and self.Config.Materials[mat]
	local sf = (type(def) == "table" and tonumber(def.startFraction)) or 0.3
	local builtAt = tonumber(part:GetAttribute(attrs.BuiltAt)) or 0
	local buildTime = tonumber(part:GetAttribute(attrs.BuildTime)) or 1
	local progress = math.clamp((serverNow - builtAt) / buildTime, 0, 1)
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

-- Skin attribute into the record (also used by _skinFxAt while the wall is hidden).
function WallRenderController:_readSkin(rec)
	local skin = rec.part:GetAttribute(self.Constants.WallAttr.SkinId)
	if type(skin) ~= "string" then
		skin = "Default"
	end
	if rec.skin ~= skin then
		rec.skin = skin
		local amb = self.WallFx[skin] and self.WallFx[skin].ambient
		rec.nextAmbient = os.clock() + (if amb then math.random() * ((amb.every and amb.every[2]) or 2) else 0)
	end
end

-- Tracking -----------------------------------------------------------------------

function WallRenderController:_addWall(part)
	if not part:IsA("BasePart") or self.Walls[part] then
		return
	end
	local attrs = self.Constants.WallAttr
	local trove = self.Trove.new()
	local rec = {
		part = part,
		trove = trove,
		shown = false,
		visual = nil,
		bar = nil,
		fillValue = nil,
		shadow = nil,
		state = nil,
		lastHp = nil,
		hpBarUntil = 0,
		flashUntil = 0,
		wasBuilding = false,
		riseDue = false,      -- the first show after being placed plays the construction rise
		skin = "Default",
		isH = true,
		sideFace = nil,
		nextAmbient = 0,
	}
	self.Walls[part] = rec

	trove:Add(part.Destroying:Connect(function()
		self:_removeWall(part)
	end))
	trove:Add(part:GetAttributeChangedSignal(attrs.HP):Connect(function()
		self:_onHpChanged(rec)
	end))
	trove:Add(part:GetAttributeChangedSignal(attrs.Material):Connect(function()
		self:_onLookChanged(rec)
	end))
	trove:Add(part:GetAttributeChangedSignal(attrs.SkinId):Connect(function()
		self:_onLookChanged(rec)
	end))

	self:_readSkin(rec)
	rec.lastHp = self:_hpValues(part)
	local building = self:_isConstructing(part, workspace:GetServerTimeNow())
	rec.wasBuilding = building
	rec.riseDue = building
	if building then
		-- The one Build cue of a wall: at the moment it is placed, shown or not. Walls that were there before stay silent.
		self.AudioCue.Play("Build_" .. cueMaterial(part:GetAttribute(attrs.Material)), part.Position)
	end
	local size = part.Size
	self.Group:Add(part, part.Position, math.max(size.X, size.Z) * 0.5)
end

function WallRenderController:_removeWall(part)
	local rec = self.Walls[part]
	if not rec then
		return
	end
	self.Group:Remove(part)
	self:_hide(part) -- frees the visuals even if the group did not call onHide
	self.Walls[part] = nil
	if rec.skin ~= "Default" and self.WallFx[rec.skin] then
		self:_pruneRecent(os.clock())
		table.insert(self.Recent, { cf = part.CFrame, size = part.Size, skin = rec.skin, t = os.clock() })
	end
	rec.trove:Clean()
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

-- Shown / hidden ----------------------------------------------------------------

-- ViewCull callback: the wall came into view. Takes a visual, a shadow and (on damage) an HP bar.
function WallRenderController:_show(part)
	local rec = self.Walls[part]
	if not rec or rec.shown then
		return
	end
	rec.shown = true
	local size = part.Size
	rec.isH = size.X >= size.Z
	local cam = Workspace.CurrentCamera
	rec.sideFace = sideFaceFor(rec.isH, part.Position, if cam then cam.CFrame.Position else part.Position, nil)
	local building = self:_isConstructing(part, workspace:GetServerTimeNow())
	rec.state = self:_stateFor(part)
	rec.wasBuilding = building
	local animate = rec.riseDue and building
	rec.riseDue = false
	rec.flashUntil = 0
	rec.shadow = self:_acquireShadow(part)
	self:_attachVisual(rec, animate)
end

-- ViewCull callback: the wall left the view. Everything the wall held goes back to its pool.
function WallRenderController:_hide(part)
	local rec = self.Walls[part]
	if not rec or not rec.shown then
		return
	end
	rec.shown = false
	if rec.visual then
		self:_releaseVisual(rec.visual)
		rec.visual = nil
	end
	self:_releaseBar(rec)
	if rec.shadow then
		local s = rec.shadow
		rec.shadow = nil
		self:_releaseShadow(s)
	end
	rec.hpBarUntil = 0
	rec.flashUntil = 0
end

-- HP bar -------------------------------------------------------------------------

function WallRenderController:_acquireBar(rec)
	local bar = table.remove(self.BarFree) or makeBar()
	local part = rec.part
	bar.gui.StudsOffsetWorldSpace = Vector3.new(0, part.Size.Y / 2 + 0.8, 0)
	bar.gui.Parent = self.Sprites
	bar.gui.Adornee = part
	bar.gui.Enabled = true
	rec.bar = bar
	rec.fillValue = nil
	self:_setBarFill(rec)
end

function WallRenderController:_releaseBar(rec)
	local bar = rec.bar
	if not bar then
		return
	end
	rec.bar = nil
	rec.fillValue = nil
	bar.gui.Enabled = false
	bar.gui.Adornee = nil
	if #self.BarFree < BAR_FREE_MAX then
		table.insert(self.BarFree, bar)
	else
		bar.gui:Destroy()
	end
end

-- Writes the fill only when the fraction changed.
function WallRenderController:_setBarFill(rec)
	local hp, maxHp = self:_hpValues(rec.part)
	if maxHp <= 0 then
		return
	end
	local frac = math.clamp(hp / maxHp, 0, 1)
	if frac ~= rec.fillValue then
		rec.fillValue = frac
		rec.bar.fill.Size = UDim2.fromScale(frac, 1)
	end
end

-- Visuals ------------------------------------------------------------------------

-- Mounts a wall sprite. An animated skin (several frames) gets every frame mounted at once (MountFrames) and is
-- stepped by _update, which only toggles which frame is opaque, so the loop never flickers.
function WallRenderController:_mount(visual, holder, set)
	local frames = set.anims and set.anims.default
	local n = if type(frames) == "table" then #frames else 1
	if n > 1 and self.SpriteRenderer.MountFrames then
		local stack = self.SpriteRenderer.MountFrames(holder, set, "default")
		table.insert(visual.handles, stack)
		local fps = (type(set.fps) == "table" and set.fps.default) or 8
		table.insert(visual.anims, { handle = stack, n = n, fps = fps, last = nil })
		return
	end
	table.insert(visual.handles, self.SpriteRenderer.Mount(holder, set, "default", 1))
end

-- One wall visual: cap (Top) and long side, both parented to PR_Sprites and not yet adorned.
function WallRenderController:_newVisual(material, skin, state, isH, along, thick)
	local okF, faceSet = pcall(self.SpriteForge.BuildWallFace, material, skin, state)
	local okC, capSet = pcall(self.SpriteForge.BuildWallCap, material, skin, state)
	if not okF or not okC or type(faceSet) ~= "table" or type(capSet) ~= "table" then
		warn("[WallRenderController] wall sprites failed: " .. tostring(faceSet) .. " / " .. tostring(capSet))
		return nil
	end
	local visual = {
		key = "",
		isH = isH,
		gen = 0,            -- bumped on release: a rise task of an older use stops
		sideH = faceSet.height,
		capH = capSet.height,
		handles = {},
		anims = {},
		flashes = {},
	}

	local side = newGui("PR_WallFace", if isH then Enum.NormalId.Back else Enum.NormalId.Right, self.Sprites)
	local sideRise = newRise(side)
	table.insert(visual.flashes, newFlash(sideRise))
	local sideHolder = newHolder(sideRise)
	self:_mount(visual, sideHolder, faceSet)
	visual.scaffold = makeScaffold(sideRise)
	visual.sideGui = side
	visual.sideRise = sideRise

	-- The cap canvas is part Z wide and part X tall for an H wall; the cap sprite (40 x 6) is turned 90 degrees
	-- there so it runs along the wall. A V canvas is already right, so the cap is not turned.
	local cap = newGui("PR_WallCap", Enum.NormalId.Top, self.Sprites)
	local capRise = newRise(cap)
	table.insert(visual.flashes, newFlash(capRise))
	local capHolder = newHolder(capRise)
	if isH then
		capHolder.AnchorPoint = Vector2.new(0.5, 0.5)
		capHolder.Position = UDim2.fromScale(0.5, 0.5)
		capHolder.Size = UDim2.fromOffset(math.round(along * PIXELS_PER_STUD), math.round(thick * PIXELS_PER_STUD))
		capHolder.Rotation = 90
	end
	self:_mount(visual, capHolder, capSet)
	visual.capGui = cap
	visual.capRise = capRise
	visual.capHolder = capHolder
	return visual
end

function WallRenderController:_takeVisual(key, material, skin, state, isH, along, thick)
	local list = self.VisualFree[key]
	if list and #list > 0 then
		self.VisualFreeCount -= 1
		return table.remove(list)
	end
	local visual = self:_newVisual(material, skin, state, isH, along, thick)
	if visual then
		visual.key = key
	end
	return visual
end

function WallRenderController:_destroyVisual(visual)
	for _, h in ipairs(visual.handles) do
		h:Destroy()
	end
	visual.handles = {}
	visual.anims = {}
	visual.sideGui:Destroy()
	visual.capGui:Destroy()
end

-- Back to the pool: GUIs off and unadorned, rise at 0, flash and scaffold hidden, every rise task stopped.
function WallRenderController:_releaseVisual(visual)
	visual.gen += 1
	visual.sideGui.Enabled = false
	visual.capGui.Enabled = false
	visual.sideGui.Adornee = nil
	visual.capGui.Adornee = nil
	visual.sideRise.Position = UDim2.fromOffset(0, 0)
	visual.capRise.Position = UDim2.fromOffset(0, 0)
	visual.scaffold.Visible = false
	for _, f in ipairs(visual.flashes) do
		f.Visible = false
	end
	local list = self.VisualFree[visual.key]
	if not list then
		list = {}
		self.VisualFree[visual.key] = list
	end
	if #list < VISUAL_FREE_PER_KEY and self.VisualFreeCount < VISUAL_FREE_TOTAL then
		table.insert(list, visual)
		self.VisualFreeCount += 1
	else
		self:_destroyVisual(visual)
	end
end

-- Gives a shown wall its visual (key = material | skin | state | orientation) and adorns it.
function WallRenderController:_attachVisual(rec, animate)
	local part = rec.part
	local attrs = self.Constants.WallAttr
	local size = part.Size
	local along = if rec.isH then size.X else size.Z
	local thick = if rec.isH then size.Z else size.X
	local material = part:GetAttribute(attrs.Material)
	if type(material) ~= "string" then
		material = DEFAULT_MATERIAL
	end
	local key = material .. "|" .. rec.skin .. "|" .. rec.state .. "|" .. (if rec.isH then "H" else "V")
	local visual = self:_takeVisual(key, material, rec.skin, rec.state, rec.isH, along, thick)
	if not visual then
		return
	end
	rec.visual = visual
	if rec.isH then
		visual.capHolder.Size = UDim2.fromOffset(math.round(along * PIXELS_PER_STUD), math.round(thick * PIXELS_PER_STUD))
	end
	visual.sideGui.Face = rec.sideFace
	visual.sideGui.Adornee = part
	visual.capGui.Adornee = part
	visual.sideGui.Enabled = true
	visual.capGui.Enabled = true
	local buildTime = tonumber(part:GetAttribute(attrs.BuildTime)) or RISE_MAX
	local riseTime = if buildTime > 0 then math.min(RISE_MAX, buildTime) else RISE_MAX
	self:_rise(visual, animate, riseTime)
end

-- Swaps the visual after a look or damage-state change (no rise).
function WallRenderController:_refreshVisual(rec)
	if rec.visual then
		self:_releaseVisual(rec.visual)
		rec.visual = nil
	end
	rec.state = self:_stateFor(rec.part)
	self:_attachVisual(rec, false)
end

-- Construction rise: Quad Out over riseTime, stepped per frame at RISE_FPS, offsets rounded to whole
-- sprite pixels so the content stays crisp. The task stops as soon as its visual has been released.
function WallRenderController:_rise(visual, animate, riseTime)
	visual.sideRise.Position = UDim2.fromOffset(0, if animate then visual.sideH else 0)
	visual.capRise.Position = UDim2.fromOffset(0, if animate then visual.capH else 0)
	if not animate then
		return
	end
	local gen = visual.gen
	local sideH, capH = visual.sideH, visual.capH
	local frames = math.max(2, math.round(riseTime * RISE_FPS))
	task.spawn(function()
		for f = 1, frames do
			task.wait(riseTime / frames)
			if visual.gen ~= gen then
				return
			end
			local t = f / frames
			local eased = 1 - (1 - t) * (1 - t)
			visual.sideRise.Position = UDim2.fromOffset(0, math.round(sideH * (1 - eased)))
			visual.capRise.Position = UDim2.fromOffset(0, math.round(capH * (1 - eased)))
		end
	end)
end

-- Events from the wall part ------------------------------------------------------

function WallRenderController:_onHpChanged(rec)
	local part = rec.part
	local hp = self:_hpValues(part)
	local prev = rec.lastHp
	rec.lastHp = hp
	if not rec.shown then
		-- A hidden wall only remembers its HP; its state is worked out again on show.
		return
	end
	if prev ~= nil and hp < prev then
		rec.hpBarUntil = os.clock() + HP_BAR_TIME
		if not rec.bar then
			self:_acquireBar(rec)
		end
	end
	if rec.bar then
		self:_setBarFill(rec)
	end
	if self:_stateFor(part) ~= rec.state then
		self:_refreshVisual(rec)
		rec.flashUntil = os.clock() + FLASH_HIT_TIME
	end
end

function WallRenderController:_onLookChanged(rec)
	self:_readSkin(rec)
	if rec.shown then
		self:_refreshVisual(rec)
	end
end

-- Update loop: only shown walls ---------------------------------------------------

function WallRenderController:_update(dt)
	self:_stepParticles(dt)
	local now = os.clock()
	local serverNow = workspace:GetServerTimeNow()
	local blink = self.ReducedFlashing or math.floor(now / SCAFFOLD_HALF_PERIOD) % 2 == 0 -- reduced flashing: steady scaffold
	local cam = Workspace.CurrentCamera
	local camPos = cam and cam.CFrame.Position
	self.AmbientTokens = math.min(AMBIENT_BURST, self.AmbientTokens + AMBIENT_RATE * dt)
	-- Reduced flashing: the white flash becomes a faint steady tint over the same time.
	local flashAlpha = if self.ReducedFlashing then 0.8 else 0.4
	for part in pairs(self.Group.Shown) do
		local rec = self.Walls[part]
		if rec then
			self:_updateShown(rec, now, serverNow, blink, camPos, flashAlpha)
		end
	end
end

function WallRenderController:_updateShown(rec, now, serverNow, blink, camPos, flashAlpha)
	local part = rec.part
	local visual = rec.visual
	if visual and #visual.anims > 0 and camPos and (part.Position - camPos).Magnitude < ANIM_DISTANCE then
		for _, a in ipairs(visual.anims) do
			local f = math.floor(now * a.fps * self.SpriteRate) % a.n + 1 -- PixelArt setting: 0 = still
			if f ~= a.last then
				a.last = f
				a.handle:SetFrame("default", f)
			end
		end
	end
	self:_ambient(rec, now, camPos)

	-- Scaffold and rise belong to construction only: a damaged finished wall never heals, so it must not blink forever.
	local building = self:_isConstructing(part, serverNow)
	if rec.wasBuilding and not building then
		-- Construction finished: completion flash, landing dust, and the damage sprite for the real HP.
		rec.flashUntil = now + FLASH_DONE_TIME
		self:_landDust(part)
		if self:_stateFor(part) ~= rec.state then
			self:_refreshVisual(rec)
		end
	end
	rec.wasBuilding = building

	visual = rec.visual
	if visual then
		local showScaffold = building and blink
		if visual.scaffold.Visible ~= showScaffold then
			visual.scaffold.Visible = showScaffold
		end
		local flashOn = now < rec.flashUntil
		for _, f in ipairs(visual.flashes) do
			if f.Visible ~= flashOn then
				f.Visible = flashOn
			end
			if f.BackgroundTransparency ~= flashAlpha then
				f.BackgroundTransparency = flashAlpha
			end
		end
		if camPos then
			local face = sideFaceFor(rec.isH, part.Position, camPos, rec.sideFace)
			if face ~= rec.sideFace then
				rec.sideFace = face
				visual.sideGui.Face = face
			end
		end
	end

	if rec.bar and now >= rec.hpBarUntil then
		self:_releaseBar(rec)
	end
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
