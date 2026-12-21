-- CombatController (Priority 80)
-- Aim (mouse or right stick), fire pacing, consumables, reload, slot keys, drop, interact-target
-- detection and every client combat effect. Contract: ARCHITECTURE.md section 18.
-- Active only while LocalPlayer is Alive and the match Phase is InProgress.
-- Side effects only in Init/Start, so require is safe in Edit mode.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")

local TARGET_INTERVAL = 0.1        -- interact-target search rate (10 Hz)

local CombatController = {
	Name = "CombatController",
	Priority = 80,
}

local AIM_STICK_MIN = 0.3         -- stick magnitude that switches aim from mouse to stick
local AIM_SEND_DEG = 4            -- resend RequestAim when the aim moved this far
local AIM_SEND_INTERVAL = 1 / 15  -- max RequestAim rate
local RELOAD_RETRY = 0.5          -- auto reload retry spacing
local HOLD_TIME = 0.5             -- chest open hold
local CHEST_RANGE = 9
local TRACER_TIME = 0.07
local IMPACT_TIME = 0.3
local DAMAGE_TIME = 0.9
local HITMARK_TIME = 0.15
local HURT_TIME = 0.25
local PIXEL = 3                   -- crosshair pixel size (px)
local STICK_AIM_RANGE = 12        -- studs ahead used to place the crosshair for stick aim
local WHITE = Color3.new(1, 1, 1)
local MUZZLE_COLOR = Color3.fromRGB(255, 220, 80)
local MELEE_COLOR = Color3.fromRGB(245, 245, 245)
local SHIELD_COLOR = Color3.fromRGB(71, 168, 255)
local GOLD = Color3.fromRGB(255, 213, 74)
local HIT_COLOR = Color3.fromRGB(255, 80, 80)
local HURT_COLOR = Color3.fromRGB(217, 72, 72)
local INK = Color3.fromRGB(18, 12, 36)
local SHAKE = {
	LongLaser = { 0.25, 0.15 },
	ScatterCannon = { 0.4, 0.12 },
}
local CHEST_RARITY = { ChestCommon = "Common", ChestRare = "Rare", ChestEpic = "Epic", ChestLegendary = "Legendary", SupplyDrop = "Epic" }
local SLOT_ACTIONS = { Slot1 = 1, Slot2 = 2, Slot3 = 3, Slot4 = 4, Slot5 = 5, Slot6 = 6 }
local CROSS = { { 0, 0 }, { -2, 0 }, { -3, 0 }, { 2, 0 }, { 3, 0 }, { 0, -2 }, { 0, -3 }, { 0, 2 }, { 0, 3 } }
local HIT_X = { { -2, -2 }, { 2, 2 }, { -2, 2 }, { 2, -2 }, { -3, -3 }, { 3, 3 }, { -3, 3 }, { 3, -3 } }
-- Phase 4: while BuildController:IsBuilding(), these actions are ignored here (Slot keys also exit build mode there).
local BUILD_BLOCKED = { Fire = true, Reload = true, Drop = true, Interact = true, NextSlot = true, PrevSlot = true }
local HARVEST_COLORS = {
	Wood = Color3.fromRGB(214, 160, 90),
	Brick = Color3.fromRGB(220, 110, 90),
	Metal = Color3.fromRGB(170, 190, 210),
}
local FULL_COLOR = Color3.fromRGB(150, 150, 150)   -- "WOOD FULL" popup (harvest at the material cap)

local itemConfigCache = nil
local skinFxCache = nil -- SkinArt.Fx (skin muzzle bursts and swing colours), false when it failed to load
local pixelFxCache = nil

-- Skin effects for a player's equipped cosmetic (family "Blaster" | "Pickaxe"), or nil.
local function skinFx(player, family)
	if player == nil then
		return nil
	end
	if skinFxCache == nil then
		local ok, mod = pcall(function()
			return require(ReplicatedStorage.PixelRoyale.Sprites.SkinArt)
		end)
		skinFxCache = if ok and type(mod) == "table" and type(mod.Fx) == "table" then mod.Fx else false
	end
	if not skinFxCache then
		return nil
	end
	local key = player:GetAttribute(if family == "Pickaxe" then "PickaxeSkin" else "BlasterSkin")
	local list = skinFxCache[family]
	return if type(key) == "string" and list then list[key] else nil
end

local function pixelFx()
	if pixelFxCache == nil then
		local ok, mod = pcall(function()
			return require(script.Parent.Parent.UI.PixelFx)
		end)
		pixelFxCache = if ok and type(mod) == "table" then mod else false
	end
	return pixelFxCache or nil
end

-- One-shot skin particle burst at a world point (muzzle bursts, pickaxe hits).
local function playSkinBurst(spec, position)
	local fx = spec and pixelFx()
	if fx then
		pcall(fx.PlayWorld, position, spec, { maxDistance = 200 })
	end
end

-- ItemConfig is required lazily (it may load after this module).
local function getItemConfig()
	if itemConfigCache then
		return itemConfigCache
	end
	local ok, mod = pcall(function()
		return require(ReplicatedStorage.PixelRoyale.Config.ItemConfig)
	end)
	if ok and type(mod) == "table" then
		itemConfigCache = mod
		return mod
	end
	return { Items = {}, RarityColors = {}, PickupRange = 8, GetOdds = function()
		return {}
	end }
end

local function getItem(itemId)
	return getItemConfig().Items[itemId]
end

local function rarityColor(rarity)
	return getItemConfig().RarityColors[rarity] or WHITE
end

local function flatDist(a, b)
	local dx, dz = a.X - b.X, a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

local function angleDiff(a, b)
	return math.abs((a - b + 180) % 360 - 180)
end

local function makeFxPart(size, neon)
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = neon and Enum.Material.Neon or Enum.Material.SmoothPlastic
	p.Size = size
	p.Transparency = 1
	return p
end

local function resetFxPart(p)
	p.Parent = nil
	p.Transparency = 1
end

local function makeDamageRec()
	local part = makeFxPart(Vector3.new(0.2, 0.2, 0.2), false)
	local gui = Instance.new("BillboardGui")
	gui.Name = "PR_Damage"
	gui.Adornee = part
	gui.Size = UDim2.fromOffset(120, 40)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.MaxDistance = 300
	gui.Parent = part
	local label = Instance.new("TextLabel")
	label.Name = "Text"
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Size = UDim2.fromScale(1, 1)
	label.FontFace = Font.fromEnum(Enum.Font.Arcade)
	label.TextColor3 = WHITE
	label.TextStrokeColor3 = INK
	label.TextStrokeTransparency = 0
	label.TextSize = 20
	label.Parent = gui
	return { part = part, gui = gui, label = label }
end

local function resetDamageRec(rec)
	rec.part.Parent = nil
end

local function pixelFrame(parent, x, y, color)
	local f = Instance.new("Frame")
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.BackgroundColor3 = color
	f.BorderSizePixel = 0
	f.Position = UDim2.fromOffset(x * PIXEL, y * PIXEL)
	f.Size = UDim2.fromOffset(PIXEL, PIXEL)
	f.Parent = parent
	return f
end

function CombatController:Init(registry)
	self.Registry = registry
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	local util = pr:WaitForChild("Util", 10)
	local Signal = require(util:WaitForChild("Signal", 10))
	self.Pool = require(util:WaitForChild("Pool", 10))
	self.Net = require(pr:WaitForChild("Net", 10))
	self.Constants = require(pr:WaitForChild("Constants", 10))
	self.PR = pr
	self.Input = registry.InputController
	self.Inventory = registry.InventoryController
	self.Camera = registry.CameraController
	self.InteractTargetChanged = Signal.new()
	self.aimAngle = 0
	self.aimSource = "Mouse"
	-- Touch clients get the full state too (no early return): slot taps, loot and chest detection need it.
	self.lastAimSent = nil
	self.lastAimAt = 0
	self.nextFireAt = 0
	self.nextReloadAt = 0
	self.seq = 0
	self.active = false
	self.Target = nil
	self.holdT = 0
	self.holdDone = false
	self.Loot = {}
	self.Props = {}
	self.PropKind = {}
	self.hitToken = 0
	self.stateFolder = nil
	self.nextDryAt = 0
	self.AudioCue = require(pr:WaitForChild("AudioCue", 10))
	self.SettingsState = require(pr:WaitForChild("SettingsState", 10))
end

function CombatController:_buildHud(pg)
	local cross = Instance.new("ScreenGui")
	cross.Name = "PR_Crosshair"
	cross.IgnoreGuiInset = true
	cross.ResetOnSpawn = false
	cross.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	cross.DisplayOrder = 20
	cross.Enabled = false
	cross.Parent = pg
	local root = Instance.new("Frame")
	root.Name = "Root"
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.Size = UDim2.fromOffset(0, 0)
	root.Parent = cross
	for _, p in CROSS do
		pixelFrame(root, p[1], p[2], WHITE)
	end
	local hit = Instance.new("Frame")
	hit.Name = "Hit"
	hit.BackgroundTransparency = 1
	hit.BorderSizePixel = 0
	hit.Size = UDim2.fromOffset(0, 0)
	hit.Visible = false
	hit.Parent = root
	for _, p in HIT_X do
		pixelFrame(hit, p[1], p[2], HIT_COLOR)
	end
	self.CrossGui = cross
	self.CrossRoot = root
	self.HitFrame = hit

	local hurt = Instance.new("ScreenGui")
	hurt.Name = "PR_Hurt"
	hurt.IgnoreGuiInset = true
	hurt.ResetOnSpawn = false
	hurt.DisplayOrder = 19
	hurt.Parent = pg
	local edges = {}
	local function edge(pos, size)
		local f = Instance.new("Frame")
		f.BackgroundColor3 = HURT_COLOR
		f.BackgroundTransparency = 1
		f.BorderSizePixel = 0
		f.Position = pos
		f.Size = size
		f.Parent = hurt
		table.insert(edges, f)
	end
	edge(UDim2.fromScale(0, 0), UDim2.fromScale(1, 0.08))
	edge(UDim2.fromScale(0, 0.92), UDim2.fromScale(1, 0.08))
	edge(UDim2.fromScale(0, 0), UDim2.fromScale(0.06, 1))
	edge(UDim2.fromScale(0.94, 0), UDim2.fromScale(0.06, 1))
	self.HurtEdges = edges
end

function CombatController:Start()
	local player = Players.LocalPlayer
	local Net = self.Net
	local tags = self.Constants.Tags

	self.Remote = {
		Equip = Net.Event("RequestEquip"),
		Fire = Net.Event("RequestFire"),
		Reload = Net.Event("RequestReload"),
		UseItem = Net.Event("RequestUseItem"),
		Drop = Net.Event("RequestDrop"),
		Pickup = Net.Event("RequestPickup"),
		OpenChest = Net.Event("RequestOpenChest"),
		Aim = Net.Unreliable("RequestAim"),
	}

	local fx = Workspace:FindFirstChild("PR_ClientFX")
	if not fx then
		fx = Instance.new("Folder")
		fx.Name = "PR_ClientFX"
		fx.Parent = Workspace
	end
	self.Fx = fx
	self.TracerPool = self.Pool.new(function()
		return makeFxPart(Vector3.one, true)
	end, resetFxPart)
	self.PixelPool = self.Pool.new(function()
		return makeFxPart(Vector3.new(0.3, 0.3, 0.3), false)
	end, resetFxPart)
	self.DamagePool = self.Pool.new(makeDamageRec, resetDamageRec)

	local pg = player:FindFirstChildOfClass("PlayerGui") or player:WaitForChild("PlayerGui", 10)
	self:_buildHud(pg)

	-- Prop tracking for interact detection: only chests and supply crates are kept, maintained by CollectionService and attribute signals.
	self.PropConns = {}
	local propAttr = self.Constants.PropAttr.SpriteId
	local function trackProp(inst)
		if not inst:IsA("BasePart") then
			return
		end
		local function refresh()
			local sprite = inst:GetAttribute(propAttr)
			if sprite == "Chest" or sprite == "SupplyDrop" then
				self.Props[inst] = true
			else
				self.Props[inst] = nil
				self.PropKind[inst] = nil
			end
		end
		refresh()
		if not self.PropConns[inst] then
			self.PropConns[inst] = inst:GetAttributeChangedSignal(propAttr):Connect(refresh)
		end
	end
	for _, inst in CollectionService:GetTagged(tags.Prop) do
		trackProp(inst)
	end
	CollectionService:GetInstanceAddedSignal(tags.Prop):Connect(trackProp)
	CollectionService:GetInstanceRemovedSignal(tags.Prop):Connect(function(inst)
		self.Props[inst] = nil
		self.PropKind[inst] = nil
		local conn = self.PropConns[inst]
		if conn then
			conn:Disconnect()
			self.PropConns[inst] = nil
		end
	end)
	for _, inst in CollectionService:GetTagged(tags.Loot) do
		if inst:IsA("BasePart") then
			self.Loot[inst] = true
		end
	end
	CollectionService:GetInstanceAddedSignal(tags.Loot):Connect(function(inst)
		if inst:IsA("BasePart") then
			self.Loot[inst] = true
		end
	end)
	CollectionService:GetInstanceRemovedSignal(tags.Loot):Connect(function(inst)
		self.Loot[inst] = nil
	end)

	self.Remote.Damage = Net.Event("DamageFx")
	self.Remote.Damage.OnClientEvent:Connect(function(kind, data)
		self:_onDamageFx(kind, data)
	end)
	Net.Unreliable("CombatFx").OnClientEvent:Connect(function(kind, data)
		self:_onCombatFx(kind, data)
	end)

	if self.Input and self.Input.ActionBegan then
		self.Input.ActionBegan:Connect(function(action)
			self:_onAction(action)
		end)
	end

	RunService.Heartbeat:Connect(function(dt)
		self:_onHeartbeat(dt)
	end)
	RunService.RenderStepped:Connect(function()
		self:_onRender()
	end)
end

-- Alive + Phase InProgress.
function CombatController:_stateFolder()
	local folder = self.stateFolder
	if folder and folder.Parent then
		return folder
	end
	folder = self.PR:FindFirstChild("State")
	self.stateFolder = folder
	return folder
end

function CombatController:_isActive()
	if Players.LocalPlayer:GetAttribute(self.Constants.PlayerAttr.Alive) ~= true then
		return false
	end
	local state = self:_stateFolder()
	return state ~= nil and state:GetAttribute(self.Constants.StateAttr.Phase) == self.Constants.Phases.InProgress
end

function CombatController:_hrp()
	local char = Players.LocalPlayer.Character
	return char and char:FindFirstChild("HumanoidRootPart")
end

-- Touch input: the virtual aim stick is the fire source, so semi-auto weapons repeat while Fire is held.
function CombatController:_isTouch()
	local input = self.Input
	return input ~= nil and input.PreferredInput == Enum.PreferredInput.Touch
end

-- True while the BuildController is in build mode.
function CombatController:_building()
	local bc = self.Registry and self.Registry.BuildController
	return bc ~= nil and type(bc.IsBuilding) == "function" and bc:IsBuilding() == true
end

function CombatController:_setActive(on)
	self.active = on
	self.CrossGui.Enabled = on
	UserInputService.MouseIconEnabled = not on
	if not on then
		self.pendingFire = false
		self.holdT = 0
		self:_setTarget(nil)
	end
end

-- Selected slot number, its spec (nil when empty) and the inventory snapshot.
function CombatController:_selected()
	local snap = self.Inventory and self.Inventory:GetSnapshot()
	if not snap then
		return nil, 1, nil
	end
	local slot = snap.selected or 1
	local spec = snap.slots and snap.slots[slot]
	if type(spec) ~= "table" then
		return nil, slot, snap
	end
	return spec, slot, snap
end

-- Aim priority: virtual (touch) aim, then the right stick when pushed past AIM_STICK_MIN, then the mouse point
-- on the ground plane. The virtual aim includes its 0.3 s hold after release (InputController:GetVirtualAim).
function CombatController:_updateAim(hrp)
	local vdir = self.Input and self.Input:GetVirtualAimDirection()
	if vdir then
		self.aimAngle = math.deg(math.atan2(-vdir.Z, vdir.X)) % 360
		self.aimSource = "Virtual"
		return
	end
	local input = self.Input
	local stick = input and input:GetAimStick() or Vector2.zero
	if stick.Magnitude > AIM_STICK_MIN then
		-- screen-up (+Y on the stick) is world -Z, so the angle is atan2(stick.Y, stick.X)
		self.aimAngle = math.deg(math.atan2(stick.Y, stick.X)) % 360
		self.aimSource = "Stick"
		return
	end
	self.aimSource = "Mouse"
	local wp = input and input:GetMouseWorldPoint()
	if not wp then
		return
	end
	local dx, dz = wp.X - hrp.Position.X, wp.Z - hrp.Position.Z
	if dx * dx + dz * dz < 0.0001 then
		return
	end
	self.aimAngle = math.deg(math.atan2(-dz, dx)) % 360
end

function CombatController:_sendAim(now)
	local last = self.lastAimSent
	if last ~= nil and angleDiff(self.aimAngle, last) < AIM_SEND_DEG then
		return
	end
	if now - self.lastAimAt < AIM_SEND_INTERVAL then
		return
	end
	self.lastAimSent = self.aimAngle
	self.lastAimAt = now
	self.Remote.Aim:FireServer(math.round(self.aimAngle) % 360)
end

function CombatController:_rayParams()
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local list = { self.Fx }
	local loot = Workspace:FindFirstChild("LootDrops")
	if loot then
		table.insert(list, loot)
	end
	local char = Players.LocalPlayer.Character
	if char then
		table.insert(list, char)
	end
	params.FilterDescendantsInstances = list
	params.RespectCanCollide = true
	return params
end

-- Tracer: thin Neon part from -> to, pooled, gone after TRACER_TIME.
function CombatController:_tracer(from, to, color)
	local delta = to - from
	local len = delta.Magnitude
	if len < 0.5 then
		return
	end
	local p = self.TracerPool:Get()
	p.Size = Vector3.new(0.12, 0.12, len)
	p.CFrame = CFrame.lookAt(from:Lerp(to, 0.5), to)
	p.Color = color
	p.Transparency = 0
	p.Parent = self.Fx
	task.delay(TRACER_TIME, function()
		self.TracerPool:Release(p)
	end)
end

-- Single pixel square that fades out over `time`.
function CombatController:_pixel(pos, color, time)
	local p = self.PixelPool:Get()
	p.Color = color
	p.Transparency = 0
	p.CFrame = CFrame.new(pos)
	p.Parent = self.Fx
	TweenService:Create(p, TweenInfo.new(time, Enum.EasingStyle.Linear), { Transparency = 1 }):Play()
	task.delay(time + 0.05, function()
		self.PixelPool:Release(p)
	end)
end

-- Impact: 6-10 pixel squares flying out and fading.
function CombatController:_impact(pos, color)
	for _ = 1, math.random(6, 10) do
		local p = self.PixelPool:Get()
		p.Color = color
		p.Transparency = 0
		p.CFrame = CFrame.new(pos)
		p.Parent = self.Fx
		local dir = Vector3.new(math.random() * 2 - 1, math.random() * 0.8 + 0.2, math.random() * 2 - 1).Unit
		local out = dir * (1.5 + math.random() * 1.5)
		TweenService:Create(p, TweenInfo.new(IMPACT_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			CFrame = CFrame.new(pos + out),
			Transparency = 1,
		}):Play()
		task.delay(IMPACT_TIME + 0.05, function()
			self.PixelPool:Release(p)
		end)
	end
end

-- Melee swing: five pixels along the arc, in the pickaxe skin's colours (white by default), plus the skin's hit burst.
function CombatController:_meleeFx(origin, angleDeg, arc, fx)
	local colors = fx and fx.arc
	for i = 0, 4 do
		local a = math.rad(angleDeg - arc / 2 + arc * i / 4)
		local color = if colors and #colors > 0 then colors[i % #colors + 1] else MELEE_COLOR
		self:_pixel(origin + Vector3.new(math.cos(a) * 4, 0.5, -math.sin(a) * 4), color, 0.2)
	end
	if fx and fx.hit then
		local a = math.rad(angleDeg)
		playSkinBurst(fx.hit, origin + Vector3.new(math.cos(a) * 4, 0.5, -math.sin(a) * 4))
	end
end

-- Melee swing for a player: the sprite's pickaxe swing (CharacterSpriteController.PlaySwing) now, the arc pixels
-- when the head comes down (the swing's strike moment). `getOrigin` returns where to draw the arc then.
function CombatController:_swing(player, getOrigin, angleDeg, arc)
	local sprites = self.Registry and self.Registry.CharacterSpriteController
	local strike = 0
	if sprites and sprites.PlaySwing then
		sprites:PlaySwing(player)
		strike = sprites.SwingStrikeTime or 0
	end
	local fx = skinFx(player, "Pickaxe")
	task.delay(strike, function()
		local origin = getOrigin()
		if origin then
			self:_meleeFx(origin, angleDeg, arc, fx)
		end
	end)
end

-- Own shot: every pellet traced from the muzzle, impacts at what was hit.
function CombatController:_fireLocal(itemId, item, rarity, angleDeg)
	-- Own shot sound: once per call (once per bullet of a burst). The server echo of this shot is skipped in _onCombatFx.
	self.AudioCue.Play("Shot_" .. itemId)
	local hrp = self:_hrp()
	if not hrp then
		return
	end
	local origin = hrp.Position
	local color = rarityColor(rarity)
	local params = self:_rayParams()
	local base = math.rad(angleDeg)
	local muzzle = nil
	for _ = 1, item.pellets or 1 do
		local a = base + math.rad((math.random() - 0.5) * (item.spread or 0))
		local dir = Vector3.new(math.cos(a), 0, -math.sin(a))
		local hit = Workspace:Raycast(origin, dir * item.range, params)
		local stop = hit and hit.Position or (origin + dir * item.range)
		local from = origin + dir * 1.5
		self:_tracer(from, stop, color)
		if hit then
			self:_impact(hit.Position, color)
		end
		muzzle = muzzle or from
	end
	if muzzle then
		self:_pixel(muzzle, MUZZLE_COLOR, 0.06)
		local fx = skinFx(Players.LocalPlayer, "Blaster")
		playSkinBurst(fx and fx.muzzle, muzzle)
	end
	local shake = SHAKE[itemId]
	if shake and self.Camera then
		self.Camera:Shake(shake[1], shake[2])
	end
end

-- Seconds until the gun is down from the sprint pose (MovementController.ReadyToFire also ends the sprint).
function CombatController:_gunWait()
	local move = self.Registry and self.Registry.MovementController
	if move and move.ReadyToFire then
		return move:ReadyToFire()
	end
	return 0
end

-- Sends the fire request (weapons, melee) or the consumable use; paces weapons by fireRate.
function CombatController:_tryFire(spec, item)
	local now = os.clock()
	if now < self.nextFireAt then
		return
	end
	if item.kind == "Weapon" and (spec.mag or 0) <= 0 then
		-- Empty magazine: a dry click, at most one every 0.3 s while Fire is held.
		if now >= self.nextDryAt then
			self.nextDryAt = now + 0.3
			self.AudioCue.Play("DryFire")
		end
		return
	end
	local hrp = self:_hrp()
	if not hrp then
		return
	end
	-- Sprinting: the gun comes down first. The shot is queued (pendingFire, fired from _onHeartbeat), not dropped.
	if self:_gunWait() > 0 then
		self.pendingFire = true
		return
	end
	self.pendingFire = false
	self.nextFireAt = now + 1 / item.fireRate
	self.seq += 1
	local angle = self.aimAngle
	local rad = math.rad(angle)
	self.Remote.Fire:FireServer(Vector3.new(math.cos(rad), 0, -math.sin(rad)), self.seq)
	if item.kind == "Melee" then
		self.AudioCue.Play("Swing")
		self:_swing(Players.LocalPlayer, function()
			return hrp.Parent and hrp.Position or nil
		end, angle, item.arc or 70)
		return
	end
	local shots = item.burst or 1
	local interval = item.burstInterval or 0
	for i = 1, shots do
		if i == 1 then
			self:_fireLocal(spec.itemId, item, spec.rarity, angle)
		else
			task.delay((i - 1) * interval, function()
				self:_fireLocal(spec.itemId, item, spec.rarity, angle)
			end)
		end
	end
end

function CombatController:_autoReload(spec, item, now)
	if item.kind ~= "Weapon" or (spec.mag or 0) > 0 then
		return
	end
	local snap = self.Inventory and self.Inventory:GetSnapshot()
	if not snap or snap.reloading then
		return
	end
	local reserve = snap.ammo and snap.ammo[item.ammo] or 0
	if reserve <= 0 or now < self.nextReloadAt then
		return
	end
	self.nextReloadAt = now + RELOAD_RETRY
	self.Remote.Reload:FireServer()
end

function CombatController:_onAction(action)
	if not self.active then
		return
	end
	local slotNum = SLOT_ACTIONS[action]
	-- Slots 1-3 pick build materials while building; slots 4-6 leave build mode and equip here (one RequestEquip).
	if (BUILD_BLOCKED[action] or (slotNum and slotNum <= 3)) and self:_building() then
		return
	end
	local spec, slot = self:_selected()
	slot = slot or 1
	local item = spec and getItem(spec.itemId) or nil
	if action == "Fire" then
		if item and item.kind == "Consumable" then
			self.Remote.UseItem:FireServer()
		elseif spec and item then
			self:_tryFire(spec, item)
		end
	elseif action == "Reload" then
		if item and item.kind == "Weapon" then
			self.Remote.Reload:FireServer()
		end
	elseif action == "Interact" then
		local t = self.Target
		if t and t.kind == "Loot" then
			self.Remote.Pickup:FireServer(t.instance:GetAttribute(self.Constants.LootAttr.DropId))
		end
	elseif action == "Drop" then
		if spec and slot >= 2 then
			self.Remote.Drop:FireServer(slot)
		end
	elseif SLOT_ACTIONS[action] then
		self.Remote.Equip:FireServer(SLOT_ACTIONS[action])
	elseif action == "NextSlot" then
		self.Remote.Equip:FireServer(slot % 6 + 1)
	elseif action == "PrevSlot" then
		self.Remote.Equip:FireServer((slot - 2) % 6 + 1)
	end
end

-- Chest / supply crate kind from SpriteId ("Chest" or "SupplyDrop"), cached per part.
function CombatController:_propKind(part)
	local cached = self.PropKind[part]
	if cached ~= nil then
		return cached or nil
	end
	local sprite = part:GetAttribute(self.Constants.PropAttr.SpriteId)
	if sprite == "Chest" or sprite == "SupplyDrop" then
		self.PropKind[part] = sprite
		return sprite
	end
	if sprite ~= nil then
		self.PropKind[part] = false
	end
	return nil
end

-- Nearest loot drop within PickupRange, else nearest openable chest / landed supply crate within 9 studs.
function CombatController:_findTarget(hrp)
	local pos = hrp.Position
	local propAttrs = self.Constants.PropAttr
	local pickupRange = getItemConfig().PickupRange or 8
	local bestDrop, bestDropD = nil, math.huge
	for drop in pairs(self.Loot) do
		if drop.Parent then
			local d = flatDist(drop.Position, pos)
			if d <= pickupRange and d < bestDropD then
				bestDrop, bestDropD = drop, d
			end
		end
	end
	if bestDrop then
		return "Loot", bestDrop
	end
	local bestChest, bestChestD = nil, math.huge
	for part in pairs(self.Props) do
		if part.Parent and part:GetAttribute(propAttrs.Opened) ~= true then
			local kind = self:_propKind(part)
			if kind and (kind == "Chest" or part:GetAttribute(propAttrs.Landed) == true) then
				local d = flatDist(part.Position, pos)
				if d <= CHEST_RANGE and d < bestChestD then
					bestChest, bestChestD = part, d
				end
			end
		end
	end
	if bestChest then
		return "Chest", bestChest
	end
	return nil, nil
end

-- Info table for InteractTargetChanged (shape from ARCHITECTURE.md section 18).
function CombatController:_buildInfo(kind, inst)
	local cfg = getItemConfig()
	local lootAttrs = self.Constants.LootAttr
	local propAttrs = self.Constants.PropAttr
	if kind == "Loot" then
		local itemId = inst:GetAttribute(lootAttrs.ItemId)
		local item = cfg.Items[itemId]
		local name = item and item.name or tostring(itemId)
		local rarity = inst:GetAttribute(lootAttrs.Rarity)
		if type(rarity) ~= "string" then
			rarity = "Common"
		end
		return { kind = "Loot", instance = inst, label = "PICK UP " .. string.upper(name), rarity = rarity }
	end
	local sprite = self.PropKind[inst] or inst:GetAttribute(propAttrs.SpriteId)
	local palette = inst:GetAttribute(propAttrs.PaletteId)
	local tableName = type(palette) == "string" and palette or (sprite == "SupplyDrop" and "SupplyDrop" or "ChestCommon")
	local rarity = CHEST_RARITY[tableName] or "Common"
	local label
	if sprite == "SupplyDrop" then
		label = "OPEN SUPPLY DROP"
	else
		label = "OPEN " .. string.upper(rarity) .. " CHEST"
	end
	local ok, odds = pcall(cfg.GetOdds, tableName)
	if not ok or type(odds) ~= "table" then
		odds = {}
	end
	return { kind = "Chest", instance = inst, label = label, rarity = rarity, odds = odds }
end

function CombatController:_setTarget(info)
	if self.Target == nil and info == nil then
		return
	end
	self.Target = info
	self.holdT = 0
	self.holdDone = false
	self.InteractTargetChanged:Fire(info)
end

function CombatController:_updateTarget(hrp)
	local kind, inst = self:_findTarget(hrp)
	local cur = self.Target
	if kind == nil then
		if cur then
			self:_setTarget(nil)
		end
		return
	end
	if cur and cur.instance == inst then
		return
	end
	self:_setTarget(self:_buildInfo(kind, inst))
end

-- Chest hold: 0.5 s while Interact is held on a chest, then RequestOpenChest once.
function CombatController:_updateHold(dt)
	local t = self.Target
	if t and t.kind == "Chest" and self.Input and self.Input:IsDown("Interact") then
		if not self.holdDone then
			self.holdT = math.min(self.holdT + dt, HOLD_TIME)
			if self.holdT >= HOLD_TIME then
				self.holdDone = true
				self.Remote.OpenChest:FireServer(t.instance)
			end
		end
	else
		self.holdT = 0
		self.holdDone = false
	end
end

function CombatController:_onHeartbeat(dt)
	local active = self:_isActive()
	if active ~= self.active then
		self:_setActive(active)
	end
	if not active then
		return
	end
	local hrp = self:_hrp()
	if not hrp then
		return
	end
	local now = os.clock()
	self:_updateAim(hrp)
	self:_sendAim(now)

	if self:_building() then
		-- Build mode: no firing, reloading, or interact target / chest hold.
		self.pendingFire = false
		self:_setTarget(nil)
		self.holdT = 0
		self.holdDone = false
		return
	end
	local spec = self:_selected()
	local item = spec and getItem(spec.itemId) or nil
	if spec and item then
		-- A shot queued while the gun came down from the sprint pose.
		if self.pendingFire then
			if item.kind == "Weapon" or item.kind == "Melee" then
				self:_tryFire(spec, item)
			else
				self.pendingFire = false
			end
		end
		-- Auto weapons repeat while Fire is held; semi-auto weapons repeat only on touch (aim stick past 35 %).
		if item.kind == "Weapon" and (item.auto or self:_isTouch()) and self.Input and self.Input:IsDown("Fire") then
			self:_tryFire(spec, item)
		end
		self:_autoReload(spec, item, now)
	end
	self.targetAcc = (self.targetAcc or 0) + dt
	if self.targetAcc >= TARGET_INTERVAL then
		self.targetAcc = 0
		self:_updateTarget(hrp)
	end
	self:_updateHold(dt)
end

-- Crosshair follows the mouse, or the stick aim point when aiming with the stick.
function CombatController:_onRender()
	if not self.active then
		return
	end
	local root = self.CrossRoot
	if self.aimSource ~= "Mouse" or (self.Input and self.Input.PreferredInput == Enum.PreferredInput.Touch) then
		local hrp = self:_hrp()
		local cam = Workspace.CurrentCamera
		if hrp and cam then
			local rad = math.rad(self.aimAngle)
			local target = hrp.Position + Vector3.new(math.cos(rad), 0, -math.sin(rad)) * STICK_AIM_RANGE
			local screen = cam:WorldToViewportPoint(target)
			if screen.Z > 0 then
				root.Position = UDim2.fromOffset(screen.X, screen.Y)
			end
		end
	else
		local m = UserInputService:GetMouseLocation()
		root.Position = UDim2.fromOffset(m.X, m.Y)
	end
end

-- Damage number: pops, floats up and fades (pooled BillboardGui).
function CombatController:_damageNumber(pos, text, color, size)
	local rec = self.DamagePool:Get()
	rec.part.CFrame = CFrame.new(pos + Vector3.new(0, 2.5, 0))
	rec.part.Parent = self.Fx
	local gui, label = rec.gui, rec.label
	gui.StudsOffsetWorldSpace = Vector3.zero
	gui.Size = UDim2.fromOffset(60, 24)
	label.Text = text
	label.TextColor3 = color
	label.TextSize = size
	label.TextTransparency = 0
	label.TextStrokeTransparency = 0
	TweenService:Create(gui, TweenInfo.new(0.12, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		Size = UDim2.fromOffset(120, 40),
	}):Play()
	TweenService:Create(gui, TweenInfo.new(DAMAGE_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		StudsOffsetWorldSpace = Vector3.new(0, 2, 0),
	}):Play()
	local fade = TweenInfo.new(DAMAGE_TIME * 0.5, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, 0, false, DAMAGE_TIME * 0.5)
	TweenService:Create(label, fade, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	task.delay(DAMAGE_TIME, function()
		self.DamagePool:Release(rec)
	end)
end

function CombatController:_hitMarker()
	self.hitToken += 1
	local token = self.hitToken
	self.HitFrame.Visible = true
	task.delay(HITMARK_TIME, function()
		if self.hitToken == token then
			self.HitFrame.Visible = false
		end
	end)
end

function CombatController:_hurtFlash()
	if Players.LocalPlayer:GetAttribute("ReducedFlashing") == true then
		return
	end
	for _, f in self.HurtEdges do
		f.BackgroundTransparency = 0.35
		TweenService:Create(f, TweenInfo.new(HURT_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 1,
		}):Play()
	end
end

function CombatController:_onDamageFx(kind, data)
	if type(data) ~= "table" then
		return
	end
	if kind == "Hit" then
		local pos = data.pos
		if typeof(pos) ~= "Vector3" then
			return
		end
		local amount = math.floor((tonumber(data.amount) or 0) + 0.5)
		local color, size = WHITE, 20
		if data.shield then
			color = SHIELD_COLOR
		end
		if data.eliminated then
			color, size = GOLD, 30
		end
		if self.SettingsState.Get("DamageNumbers") then -- setting off: no number; the hit marker and the harvest text stay
			self:_damageNumber(pos, tostring(amount), color, size)
		end
		self:_hitMarker()
		self.AudioCue.Play("HitPlayer")
	elseif kind == "Hurt" then
		self:_hurtFlash()
		self.AudioCue.Play("Hurt")
	elseif kind == "Harvest" then
		local pos = data.pos
		if typeof(pos) ~= "Vector3" then
			return
		end
		local resource = type(data.resource) == "string" and data.resource or "Wood"
		local amount = math.floor((tonumber(data.amount) or 0) + 0.5)
		if amount <= 0 then
			self:_damageNumber(pos, string.upper(resource) .. " FULL", FULL_COLOR, 20)
		else
			self:_damageNumber(pos, "+" .. tostring(amount) .. " " .. string.upper(resource), HARVEST_COLORS[resource] or WHITE, 20)
		end
	end
end

-- Other players' shots and melee swings (own shots were already drawn locally).
function CombatController:_onCombatFx(kind, data)
	if type(data) ~= "table" then
		return
	end
	local me = Players.LocalPlayer.UserId
	if kind == "Shot" then
		if data.userId == me or typeof(data.origin) ~= "Vector3" then
			return
		end
		local color = rarityColor(data.rarity)
		local origin = data.origin
		local ends = data.ends or {}
		local hits = data.hitPlayer or {}
		local shooterId = tonumber(data.userId)
		local fx = skinFx(shooterId and Players:GetPlayerByUserId(shooterId), "Blaster")
		if fx and fx.muzzle and typeof(ends[1]) == "Vector3" and (ends[1] - origin).Magnitude > 0.01 then
			playSkinBurst(fx.muzzle, origin + (ends[1] - origin).Unit * 1.5)
		end
		for i, e in ends do
			if typeof(e) == "Vector3" then
				self:_tracer(origin, e, color)
				if #ends == 1 or hits[i] then
					self:_impact(e, color)
				end
			end
		end
	elseif kind == "Melee" then
		if data.userId ~= me and typeof(data.origin) == "Vector3" then
			local origin = data.origin
			local userId = tonumber(data.userId)
			self:_swing(userId and Players:GetPlayerByUserId(userId), function()
				return origin
			end, tonumber(data.angle) or 0, 70)
		end
	end
end

function CombatController:GetAimAngle()
	return self.aimAngle
end

-- 0..1 progress of the chest open hold.
function CombatController:GetHoldProgress()
	return math.clamp(self.holdT / HOLD_TIME, 0, 1)
end

function CombatController:GetTarget()
	return self.Target
end

return CombatController
