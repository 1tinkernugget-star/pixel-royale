-- PropSpriteController (Priority 30)
-- Static pixel-sprite billboards for every part tagged PR_Prop.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local PropSpriteController = {
	Name = "PropSpriteController",
	Priority = 30,
}

local DEFAULT_PIXEL_SIZE = 0.2
local MAX_DISTANCE = 220
local DESTROYED_ATTR = "Destroyed"   -- PropAttr.Destroyed (harvestables): hide the billboard while true
local SHAKE_OFFSET = 0.15            -- studs, +-, on a Harvest hit
local CHIP_COUNT = 3
local CHIP_SIZE = 0.3
local CHIP_TIME = 0.3
local CHIP_COLORS = {
	Wood = Color3.fromRGB(214, 160, 90),
	Brick = Color3.fromRGB(220, 110, 90),
	Metal = Color3.fromRGB(170, 190, 210),
}
local DEFAULT_CHIP = CHIP_COLORS.Wood
local SHADOW_WIDTH = 0.8   -- prop shadow: 0.8 x the sprite's width, flat disc
local SHADOW_THICKNESS = 0.1
local SHADOW_LIFT = 0.05   -- studs above the ground under the prop
local SHADOW_BATCH = 25    -- shadow parts made per frame while props are added

local function makeChip()
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.SmoothPlastic
	p.Size = Vector3.new(CHIP_SIZE, CHIP_SIZE, CHIP_SIZE)
	p.Transparency = 1
	return p
end

local function resetChip(p)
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

function PropSpriteController:Init(registry)
	self.Registry = registry
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	local sprites = pr:WaitForChild("Sprites", 10)
	self.Trove = require(pr:WaitForChild("Util", 10):WaitForChild("Trove", 10))
	self.Constants = require(pr:WaitForChild("Constants", 10))
	self.SpriteForge = require(sprites:WaitForChild("SpriteForge", 10))
	self.SpriteRenderer = require(sprites:WaitForChild("SpriteRenderer", 10))
	self.Net = require(pr:WaitForChild("Net", 10))
	self.Pool = require(pr:WaitForChild("Util", 10):WaitForChild("Pool", 10))
	self.Chips = self.Pool.new(makeChip, resetChip)
	self.Props = {}
	self.SettingsState = require(pr:WaitForChild("SettingsState", 10))
	self.AudioCue = require(pr:WaitForChild("AudioCue", 10))
	-- One shared folder for every prop shadow (client only). Shadows setting off = folder out of the world.
	self.ShadowFolder = Instance.new("Folder")
	self.ShadowFolder.Name = "PR_PropShadows"
	self.ShadowQueue = {}
	self.ShadowBusy = false
end

function PropSpriteController:Start()
	self.StopShadowSetting = self.SettingsState.Observe("Shadows", function(on)
		self.ShadowFolder.Parent = if on then Workspace else nil
	end)
	local tag = self.Constants.Tags.Prop
	for _, inst in ipairs(CollectionService:GetTagged(tag)) do
		self:_addProp(inst)
	end
	CollectionService:GetInstanceAddedSignal(tag):Connect(function(inst)
		self:_addProp(inst)
	end)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(function(inst)
		self:_removeProp(inst)
	end)
	local okFx, fxRemote = pcall(function()
		return self.Net.Unreliable("CombatFx")
	end)
	if okFx and fxRemote then
		fxRemote.OnClientEvent:Connect(function(kind, data)
			self:_onCombatFx(kind, data)
		end)
	end
end

-- Harvest hit on a prop: shake its billboard and throw 3 chips in the resource colour.
function PropSpriteController:_onCombatFx(kind, data)
	if type(data) ~= "table" then
		return
	end
	if kind == "PropBreak" and typeof(data.pos) == "Vector3" then
		local res = typeof(data.part) == "Instance" and data.part:GetAttribute(self.Constants.PropAttr.ResourceType) or nil
		self.AudioCue.Play("Break_" .. (if type(res) == "string" and CHIP_COLORS[res] then res else "Wood"), data.pos)
		return
	end
	if kind ~= "Harvest" then
		return
	end
	local part = data.part
	local rec = typeof(part) == "Instance" and self.Props[part] or nil
	if rec and rec.gui then
		self:_shake(rec)
	end
	if typeof(data.pos) == "Vector3" then
		self:_chips(data.pos, data.resource)
		-- The one Harvest cue of a hit: the chips are drawn here (CombatController only writes the number).
		local material = if type(data.resource) == "string" and CHIP_COLORS[data.resource] then data.resource else "Wood"
		self.AudioCue.Play("Harvest_" .. material, data.pos)
	end
end

function PropSpriteController:_shake(rec)
	local gui = rec.gui
	rec.shakeId = (rec.shakeId or 0) + 1
	local id = rec.shakeId
	local base = rec.baseOffset
	local dx = if math.random() < 0.5 then -SHAKE_OFFSET else SHAKE_OFFSET
	TweenService:Create(gui, TweenInfo.new(0.05, Enum.EasingStyle.Linear), {
		StudsOffsetWorldSpace = base + Vector3.new(dx, 0, 0),
	}):Play()
	task.delay(0.05, function()
		if rec.shakeId == id and gui.Parent then
			TweenService:Create(gui, TweenInfo.new(0.1, Enum.EasingStyle.Linear), {
				StudsOffsetWorldSpace = base,
			}):Play()
		end
	end)
end

function PropSpriteController:_chips(pos, resource)
	local fx = fxFolder()
	local color = (type(resource) == "string" and CHIP_COLORS[resource]) or DEFAULT_CHIP
	for _ = 1, CHIP_COUNT do
		local p = self.Chips:Get()
		p.Color = color
		p.Transparency = 0
		p.CFrame = CFrame.new(pos)
		p.Parent = fx
		local dir = Vector3.new(math.random() * 2 - 1, math.random() * 0.8 + 0.4, math.random() * 2 - 1)
		local out = pos + dir.Unit * (1 + math.random() * 1.2)
		TweenService:Create(p, TweenInfo.new(CHIP_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			CFrame = CFrame.new(out),
			Transparency = 1,
		}):Play()
		task.delay(CHIP_TIME + 0.05, function()
			self.Chips:Release(p)
		end)
	end
end

-- Destroyed (harvestable depleted) hides the billboard; false shows it again.
function PropSpriteController:_syncDestroyed(part)
	local rec = self.Props[part]
	if rec and rec.gui then
		rec.gui.Enabled = part:GetAttribute(DESTROYED_ATTR) ~= true
	end
	if rec and rec.shadow then
		rec.shadow.Parent = if part:GetAttribute(DESTROYED_ATTR) ~= true then self.ShadowFolder else nil
	end
end

-- Shadows are made in small batches: one task loop runs while the queue has work, then it ends (no per-frame work).
function PropSpriteController:_queueShadow(part, rec, width)
	table.insert(self.ShadowQueue, { part = part, rec = rec, width = width })
	if self.ShadowBusy then
		return
	end
	self.ShadowBusy = true
	task.spawn(function()
		while #self.ShadowQueue > 0 do
			for _ = 1, SHADOW_BATCH do
				local job = table.remove(self.ShadowQueue, 1)
				if job == nil then
					break
				end
				self:_makeShadow(job.part, job.rec, job.width)
			end
			task.wait()
		end
		self.ShadowBusy = false
	end)
end

function PropSpriteController:_makeShadow(part, rec, width)
	-- Skipped when the prop was removed meanwhile, or the shadow exists already.
	if self.Props[part] ~= rec or rec.shadow or part.Parent == nil then
		return
	end
	local p = Instance.new("Part")
	p.Name = "PR_PropShadow"
	p.Shape = Enum.PartType.Cylinder
	p.Size = Vector3.new(SHADOW_THICKNESS, width, width)
	p.Color = Color3.new(0, 0, 0)
	p.Transparency = 0.7
	p.Material = Enum.Material.SmoothPlastic
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Massless = true
	local centre = part.Position
	local groundY = centre.Y - part.Size.Y / 2 + SHADOW_LIFT
	p.CFrame = CFrame.new(centre.X, groundY, centre.Z) * CFrame.Angles(0, 0, math.rad(90))
	rec.shadow = p
	rec.trove:Add(p)
	p.Parent = if part:GetAttribute(DESTROYED_ATTR) == true then nil else self.ShadowFolder
end

function PropSpriteController:_addProp(part)
	if not part:IsA("BasePart") or self.Props[part] then
		return
	end
	local attrs = self.Constants.PropAttr
	local spriteId = part:GetAttribute(attrs.SpriteId)
	if type(spriteId) ~= "string" then
		warn("[PropSpriteController] " .. part:GetFullName() .. " has no SpriteId")
		return
	end
	local paletteId = part:GetAttribute(attrs.PaletteId)
	if type(paletteId) ~= "string" then
		paletteId = spriteId
	end
	local ps = tonumber(part:GetAttribute(attrs.PixelSize)) or DEFAULT_PIXEL_SIZE

	local ok, set = pcall(self.SpriteForge.BuildProp, spriteId, paletteId)
	if not ok or type(set) ~= "table" then
		warn("[PropSpriteController] BuildProp failed for " .. spriteId .. ": " .. tostring(set))
		return
	end

	local trove = self.Trove.new()
	local spriteH = set.height * ps
	local spriteW = set.width * ps

	-- Billboard centre sits at (bottom + half height); part centre is Size.Y/2 above the bottom.
	local gui = Instance.new("BillboardGui")
	gui.Name = "PR_PropSprite"
	gui.Adornee = part
	gui.Size = UDim2.fromScale(spriteW, spriteH)
	gui.StudsOffsetWorldSpace = Vector3.new(0, -part.Size.Y / 2 + spriteH / 2, 0)
	gui.LightInfluence = 0
	gui.AlwaysOnTop = false
	gui.MaxDistance = MAX_DISTANCE
	gui.Parent = part
	trove:Add(gui)

	local frame = Instance.new("Frame")
	frame.Name = "Sprite"
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Size = UDim2.fromScale(1, 1)
	frame.Parent = gui

	local handle = self.SpriteRenderer.Mount(frame, set, "default", 1)
	if handle then
		trove:Add(handle)
	end

	trove:Add(part.Destroying:Connect(function()
		self:_removeProp(part)
	end))

	local rec = { trove = trove, handle = handle, set = set, gui = gui, baseOffset = gui.StudsOffsetWorldSpace }
	self.Props[part] = rec
	self:_queueShadow(part, rec, spriteW * SHADOW_WIDTH)
	trove:Add(part:GetAttributeChangedSignal(attrs.Opened):Connect(function()
		self:_syncAnim(part)
	end))
	trove:Add(part:GetAttributeChangedSignal(DESTROYED_ATTR):Connect(function()
		self:_syncDestroyed(part)
	end))
	self:_syncDestroyed(part)
	self:_syncAnim(part)
end

function PropSpriteController:_removeProp(part)
	local rec = self.Props[part]
	if rec then
		self.Props[part] = nil
		rec.trove:Clean()
	end
end

-- Switch a prop's shown animation, e.g. "open" for an opened chest.
function PropSpriteController:SetPropAnim(part, animName)
	local rec = self.Props[part]
	if not rec or not rec.handle or type(animName) ~= "string" then
		return
	end
	if not rec.set.anims or not rec.set.anims[animName] then
		warn("[PropSpriteController] unknown anim " .. animName)
		return
	end
	rec.handle:SetFrame(animName, 1)
end

-- Chests and supply crates: "open" while their Opened attribute is true, else "default".
function PropSpriteController:_syncAnim(part)
	local rec = self.Props[part]
	if not rec then
		return
	end
	local wantOpen = part:GetAttribute(self.Constants.PropAttr.Opened) == true and rec.set.anims.open ~= nil
	self:SetPropAnim(part, wantOpen and "open" or "default")
end

return PropSpriteController
