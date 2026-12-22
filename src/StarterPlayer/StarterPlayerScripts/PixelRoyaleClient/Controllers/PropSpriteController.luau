-- PropSpriteController (Priority 30)
-- Static pixel-sprite billboards for every part tagged PR_Prop, drawn only while the camera can see them (ViewCull,
-- section 80). A prop is a light record until it is shown; its billboard, shadow and shake tween come from pools
-- and go back when the prop is hidden or removed. Side effects only in Init/Start.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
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
local SHOW_RANGE = 16      -- studs outside the view where a prop is shown
local HIDE_RANGE = 30      -- studs outside the view where a shown prop is hidden
local PER_FRAME = 6        -- props shown per frame (ViewCull uses a larger budget after a view jump)
local POOL_KEEP = 24       -- free visuals kept per pool (billboards per sprite set key)
local FREE_TOTAL = 64      -- free billboards kept in all
local FALL_TICK = 0.1      -- falling supply crates are moved at most 10 times a second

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

-- Every sprite GUI lives here for good and only its Adornee changes. Inside a prop it would be destroyed with the prop.
local function spritesFolder()
	local folder = Workspace:FindFirstChild("PR_Sprites")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "PR_Sprites"
		folder.Parent = Workspace
	end
	return folder
end

local function keepOrDestroy(list, obj, destroy)
	if #list < POOL_KEEP then
		table.insert(list, obj)
	else
		destroy(obj)
	end
end

-- Keeps a free sprite entry in pools[entry.key]. The pools hold at most FREE_TOTAL entries in all (counts.n): when
-- they are full, a spare of another sprite makes room, so sprites seen lately stay ready.
local function keepEntry(pools, counts, entry, destroy)
	local list = pools[entry.key]
	if not list then
		list = {}
		pools[entry.key] = list
	end
	if #list >= POOL_KEEP then
		destroy(entry)
		return
	end
	if counts.n >= FREE_TOTAL then
		for key, other in pools do
			if other ~= list and #other > 0 then
				destroy(table.remove(other))
				counts.n -= 1
				if #other == 0 then
					pools[key] = nil
				end
				break
			end
		end
	end
	if counts.n >= FREE_TOTAL then
		destroy(entry)
		return
	end
	table.insert(list, entry)
	counts.n += 1
end

-- Centre of a shadow disc under a prop. A falling crate's shadow waits on the ground where it will land (floorY).
local function shadowCFrame(part, floorY)
	local centre = part.Position
	local groundY = (floorY or centre.Y - part.Size.Y / 2) + SHADOW_LIFT
	return CFrame.new(centre.X, groundY, centre.Z) * CFrame.Angles(0, 0, math.rad(90))
end

function PropSpriteController:Init(registry)
	self.Registry = registry
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	local sprites = pr:WaitForChild("Sprites", 10)
	self.Constants = require(pr:WaitForChild("Constants", 10))
	self.SpriteForge = require(sprites:WaitForChild("SpriteForge", 10))
	self.SpriteRenderer = require(sprites:WaitForChild("SpriteRenderer", 10))
	self.Net = require(pr:WaitForChild("Net", 10))
	self.GroundY = require(pr:WaitForChild("Config", 10):WaitForChild("MapConfig", 10)).GroundY or 0
	self.Pool = require(pr:WaitForChild("Util", 10):WaitForChild("Pool", 10))
	self.Chips = self.Pool.new(makeChip, resetChip)
	self.ViewCull = require(script.Parent.Parent.ViewCull)
	self.Props = {}     -- part -> light record
	self.Vis = {}       -- part -> visuals, only while shown
	self.GuiFree = {}   -- sprite set key -> free billboard entries
	self.GuiFreeCount = { n = 0 }
	self.ShadowFree = {}
	self.Falling = {}   -- part -> true while Landed is false
	self.FallAcc = 0
	self.SettingsState = require(pr:WaitForChild("SettingsState", 10))
	self.AudioCue = require(pr:WaitForChild("AudioCue", 10))
	-- One shared folder for every prop shadow (client only). Shadows setting off = folder out of the world.
	self.ShadowFolder = Instance.new("Folder")
	self.ShadowFolder.Name = "PR_PropShadows"
end

function PropSpriteController:Start()
	self.Group = self.ViewCull.new({
		name = "Prop",
		show = SHOW_RANGE,
		hide = HIDE_RANGE,
		perFrame = PER_FRAME,
		onShow = function(part)
			self:_show(part)
		end,
		onHide = function(part)
			self:_hide(part)
		end,
	})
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
	RunService.Heartbeat:Connect(function(dt)
		self:_moveFalling(dt)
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

-- Falling supply crates: the view is told where they are, 10 times a second at most, until they land.
function PropSpriteController:_moveFalling(dt)
	if next(self.Falling) == nil then
		return
	end
	self.FallAcc = self.FallAcc + dt
	if self.FallAcc < FALL_TICK then
		return
	end
	self.FallAcc = self.FallAcc % FALL_TICK
	local attrs = self.Constants.PropAttr
	for part in pairs(self.Falling) do
		self.Group:Move(part, part.Position)
		if part:GetAttribute(attrs.Landed) ~= false then
			self.Falling[part] = nil
		end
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
	local vis = typeof(part) == "Instance" and self.Vis[part] or nil
	if vis then
		self:_shake(vis)
	end
	if typeof(data.pos) == "Vector3" then
		self:_chips(data.pos, data.resource)
		-- The one Harvest cue of a hit: the chips are drawn here (CombatController only writes the number).
		local material = if type(data.resource) == "string" and CHIP_COLORS[data.resource] then data.resource else "Wood"
		self.AudioCue.Play("Harvest_" .. material, data.pos)
	end
end

-- Two-step shake of a shown billboard. A newer shake, or a release of the billboard, cancels the older steps.
function PropSpriteController:_shake(vis)
	local gui = vis.entry.gui
	vis.shakeId = (vis.shakeId or 0) + 1
	local id = vis.shakeId
	local base = vis.baseOffset
	if vis.tween then
		vis.tween:Cancel()
	end
	local dx = if math.random() < 0.5 then -SHAKE_OFFSET else SHAKE_OFFSET
	vis.tween = TweenService:Create(gui, TweenInfo.new(0.05, Enum.EasingStyle.Linear), {
		StudsOffsetWorldSpace = base + Vector3.new(dx, 0, 0),
	})
	vis.tween:Play()
	task.delay(0.05, function()
		if vis.released or vis.shakeId ~= id then
			return
		end
		if vis.tween then
			vis.tween:Cancel()
		end
		vis.tween = TweenService:Create(gui, TweenInfo.new(0.1, Enum.EasingStyle.Linear), {
			StudsOffsetWorldSpace = base,
		})
		vis.tween:Play()
	end)
end

function PropSpriteController:_chips(pos, resource)
	-- Chips are drawn only when the spot is on screen; the sound is not affected.
	if not self.ViewCull.InView(pos, 0) then
		return
	end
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
	local vis = self.Vis[part]
	if not vis then
		return
	end
	local shown = part:GetAttribute(DESTROYED_ATTR) ~= true
	vis.entry.gui.Enabled = shown
	vis.shadow.Parent = if shown then self.ShadowFolder else nil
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

	local spriteW = set.width * ps
	local spriteH = set.height * ps
	-- Billboard centre sits at (bottom + half height); part centre is Size.Y/2 above the bottom.
	local rec = {
		part = part,
		set = set,
		spriteW = spriteW,
		spriteH = spriteH,
		baseOffset = Vector3.new(0, -part.Size.Y / 2 + spriteH / 2, 0),
		shadowWidth = spriteW * SHADOW_WIDTH,
	}
	rec.destroying = part.Destroying:Connect(function()
		self:_removeProp(part)
	end)
	self.Props[part] = rec
	if part:GetAttribute(attrs.Landed) == false then
		self.Falling[part] = true
	end
	-- Tall sprites stand on their part: the key radius is about half the larger sprite size.
	self.Group:Add(part, part.Position, 0.5 * math.max(spriteW, spriteH))
end

function PropSpriteController:_removeProp(part)
	local rec = self.Props[part]
	if not rec then
		return
	end
	self.Group:Remove(part) -- frees the visuals (onHide) while the record still exists
	self.Props[part] = nil
	self.Falling[part] = nil
	rec.destroying:Disconnect()
end

function PropSpriteController:_show(part)
	local rec = self.Props[part]
	if not rec then
		return
	end
	local vis = { baseOffset = rec.baseOffset }
	self.Vis[part] = vis
	local ok, err = pcall(self._build, self, part, rec, vis)
	if not ok then
		self.Vis[part] = nil
		self:_release(vis)
		warn("[PropSpriteController] could not show " .. part:GetFullName() .. ": " .. tostring(err))
	end
end

function PropSpriteController:_build(part, rec, vis)
	local attrs = self.Constants.PropAttr

	local entry = self:_takeGui(rec.set)
	vis.entry = entry
	local gui = entry.gui
	gui.Adornee = part
	gui.Size = UDim2.fromScale(rec.spriteW, rec.spriteH)
	gui.StudsOffsetWorldSpace = rec.baseOffset
	gui.MaxDistance = MAX_DISTANCE
	gui.LightInfluence = 0
	gui.AlwaysOnTop = false
	gui.Enabled = true

	vis.shadow = self:_takeShadow(part, rec.shadowWidth)

	vis.conns = {
		part:GetAttributeChangedSignal(attrs.Opened):Connect(function()
			self:_syncAnim(part)
		end),
		part:GetAttributeChangedSignal(DESTROYED_ATTR):Connect(function()
			self:_syncDestroyed(part)
		end),
	}
	self:_syncDestroyed(part)
	self:_syncAnim(part)
end

function PropSpriteController:_takeGui(set)
	local list = self.GuiFree[set.key]
	local entry = list and table.remove(list)
	if entry then
		self.GuiFreeCount.n -= 1
		return entry
	end
	local gui = Instance.new("BillboardGui")
	gui.Name = "PR_PropSprite"
	gui.LightInfluence = 0
	gui.AlwaysOnTop = false
	gui.MaxDistance = MAX_DISTANCE
	gui.Enabled = false
	gui.Parent = spritesFolder()
	local frame = Instance.new("Frame")
	frame.Name = "Sprite"
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Size = UDim2.fromScale(1, 1)
	frame.Parent = gui
	local handle = self.SpriteRenderer.Mount(frame, set, "default", 1)
	return { gui = gui, handle = handle, key = set.key }
end

function PropSpriteController:_takeShadow(part, width)
	local p = table.remove(self.ShadowFree)
	if not p then
		p = Instance.new("Part")
		p.Name = "PR_PropShadow"
		p.Shape = Enum.PartType.Cylinder
		p.Color = Color3.new(0, 0, 0)
		p.Transparency = 0.7
		p.Material = Enum.Material.SmoothPlastic
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.Massless = true
	end
	p.Size = Vector3.new(SHADOW_THICKNESS, width, width)
	p.CFrame = shadowCFrame(part, if self.Falling[part] then self.GroundY else nil)
	return p
end

-- Switch a prop's shown animation, e.g. "open" for an opened chest. Hidden props get the live state on show.
function PropSpriteController:SetPropAnim(part, animName)
	local rec = self.Props[part]
	if not rec or type(animName) ~= "string" then
		return
	end
	if not rec.set.anims or not rec.set.anims[animName] then
		warn("[PropSpriteController] unknown anim " .. animName)
		return
	end
	local vis = self.Vis[part]
	if vis then
		vis.entry.handle:SetFrame(animName, 1)
	end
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

function PropSpriteController:_release(vis)
	for _, conn in ipairs(vis.conns or {}) do
		conn:Disconnect()
	end
	vis.conns = nil
	vis.released = true
	vis.shakeId = (vis.shakeId or 0) + 1 -- invalidates a pending second shake step
	if vis.tween then
		vis.tween:Cancel()
		vis.tween = nil
	end
	if vis.shadow then
		local p = vis.shadow
		p.Parent = nil
		keepOrDestroy(self.ShadowFree, p, function(x)
			x:Destroy()
		end)
		vis.shadow = nil
	end
	if vis.entry then
		local e = vis.entry
		e.gui.Adornee = nil
		e.gui.Enabled = false
		e.gui.StudsOffsetWorldSpace = vis.baseOffset or Vector3.zero -- a shake never leaves an offset behind
		keepEntry(self.GuiFree, self.GuiFreeCount, e, function(x)
			if x.handle then
				x.handle:Destroy()
			end
			x.gui:Destroy()
		end)
		vis.entry = nil
	end
end

function PropSpriteController:_hide(part)
	local vis = self.Vis[part]
	if not vis then
		return
	end
	self.Vis[part] = nil
	self:_release(vis)
end

return PropSpriteController
