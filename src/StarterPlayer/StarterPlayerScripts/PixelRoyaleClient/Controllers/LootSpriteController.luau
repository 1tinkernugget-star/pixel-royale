-- LootSpriteController (Priority 90)
-- Renders the PR_Loot drops the camera can see (ViewCull, section 80): a bobbing item icon (SpriteForge.BuildItem),
-- a rarity-coloured glow square on the ground (client-only Neon part) and a count label for ammo and consumables.
-- A drop is a light record until it is shown; its visuals come from pools and go back when it is hidden or removed.
-- Side effects only in Init/Start.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local LootSpriteController = {
	Name = "LootSpriteController",
	Priority = 90,
}

local PIXEL_SIZE = 0.2
local MAX_DISTANCE = 220
local ICON_Y = 0.9          -- studs above the drop centre (icon centre); low, so it stays over its glow at the screen edge
local BOB_AMP = 0.25
local BOB_SPEED = 2.5       -- radians per second
local BOB_STEP = 1 / 30     -- bob and glow pulse are written 30 times a second
local COUNT_OFFSET = Vector3.new(1.9, -0.4, 0)
local COUNT_SIZE = UDim2.fromOffset(60, 18)
local GLOW_SIZE = Vector3.new(2.2, 0.05, 2.2)
local GLOW_TRANSPARENCY = 0.6
local GLOW_STEP = 0.05
local DEFAULT_RARITY = "Common"
local SHOW_RANGE = 16       -- studs outside the view where a drop is shown
local HIDE_RANGE = 30       -- studs outside the view where a shown drop is hidden
local PER_FRAME = 6         -- drops shown per frame (ViewCull uses a larger budget after a view jump)
local POOL_KEEP = 24        -- free visuals kept per pool (icons per sprite set key)
local FREE_TOTAL = 64       -- free icons kept in all

local itemConfigCache = nil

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
	return { Items = {}, RarityColors = {} }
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

-- Every sprite GUI lives here for good and only its Adornee changes. Inside a drop it would be destroyed with the drop.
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

local function setCountText(label, part, attrName)
	local n = part:GetAttribute(attrName)
	if type(n) == "number" then
		label.Text = "x" .. tostring(n)
	end
end

-- Position and pulse of one shown drop at time t (seconds, already scaled by the sprite rate).
local function place(vis, t)
	local y = ICON_Y + math.sin(t * BOB_SPEED + vis.phase) * BOB_AMP
	vis.icon.gui.StudsOffsetWorldSpace = Vector3.new(0, y, 0)
	if vis.count then
		vis.count.gui.StudsOffsetWorldSpace = Vector3.new(COUNT_OFFSET.X, y + COUNT_OFFSET.Y, 0)
	end
	local steps = math.floor((0.5 + 0.15 * math.sin(t * 2 + vis.phase)) / GLOW_STEP + 0.5)
	if steps ~= vis.glowSteps then
		vis.glowSteps = steps
		vis.glow.Transparency = steps * GLOW_STEP
	end
end

function LootSpriteController:Init(registry)
	self.Registry = registry
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	local sprites = pr:WaitForChild("Sprites", 10)
	self.Constants = require(pr:WaitForChild("Constants", 10))
	self.SpriteForge = require(sprites:WaitForChild("SpriteForge", 10))
	self.SpriteRenderer = require(sprites:WaitForChild("SpriteRenderer", 10))
	self.SettingsState = require(pr:WaitForChild("SettingsState", 10))
	self.ViewCull = require(script.Parent.Parent.ViewCull)
	self.Rate = 1 -- PixelArt setting (SpriteRate), kept current by Start: 0 = bob and glow pulse stand still
	self.Drops = {}     -- part -> light record
	self.Vis = {}       -- part -> visuals, only while shown
	self.GlowFree = {}
	self.IconFree = {}  -- sprite set key -> free icon entries
	self.IconFreeCount = { n = 0 }
	self.CountFree = {}
	self.Standing = false
	self.BobAcc = 0
end

function LootSpriteController:Start()
	self.Group = self.ViewCull.new({
		name = "Loot",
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
	local tag = self.Constants.Tags.Loot
	for _, inst in CollectionService:GetTagged(tag) do
		self:_addDrop(inst)
	end
	CollectionService:GetInstanceAddedSignal(tag):Connect(function(inst)
		self:_addDrop(inst)
	end)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(function(inst)
		self:_removeDrop(inst)
	end)
	self.SettingsState.Observe("PixelArt", function()
		self.Rate = self.SettingsState.SpriteRate()
	end)
	RunService.RenderStepped:Connect(function(dt)
		self:_bob(dt)
	end)
end

-- Rate 0: shown drops are placed once and stand still. Otherwise they are written 30 times a second.
function LootSpriteController:_bob(dt)
	if self.Rate == 0 then
		if not self.Standing then
			self.Standing = true
			self:_placeAll(0)
		end
		return
	end
	self.Standing = false
	self.BobAcc = self.BobAcc + dt
	if self.BobAcc < BOB_STEP then
		return
	end
	self.BobAcc = self.BobAcc % BOB_STEP
	self:_placeAll(os.clock() * self.Rate)
end

function LootSpriteController:_placeAll(t)
	for part in pairs(self.Group.Shown) do
		local vis = self.Vis[part]
		if vis then
			place(vis, t)
		end
	end
end

function LootSpriteController:_addDrop(part)
	if not part:IsA("BasePart") or self.Drops[part] then
		return
	end
	local attrs = self.Constants.LootAttr
	local itemId = part:GetAttribute(attrs.ItemId)
	if type(itemId) ~= "string" then
		return
	end
	local rarity = part:GetAttribute(attrs.Rarity)
	if type(rarity) ~= "string" then
		rarity = DEFAULT_RARITY
	end
	local cfg = getItemConfig()
	local item = cfg.Items[itemId]
	local ok, set = pcall(self.SpriteForge.BuildItem, itemId, rarity)
	if not ok or type(set) ~= "table" then
		warn("[LootSpriteController] BuildItem failed for " .. tostring(itemId) .. ": " .. tostring(set))
		return
	end
	local count = part:GetAttribute(attrs.Count)
	local rec = {
		part = part,
		set = set,
		rarity = rarity,
		color = (cfg.RarityColors and cfg.RarityColors[rarity]) or Color3.new(1, 1, 1),
		phase = math.random() * math.pi * 2, -- kept for the drop's life: it looks the same when it comes back
		countable = item ~= nil and (item.kind == "Ammo" or item.kind == "Consumable" or item.kind == "Material") and type(count) == "number",
		count = if type(count) == "number" then count else nil,
	}
	rec.destroying = part.Destroying:Connect(function()
		self:_removeDrop(part)
	end)
	self.Drops[part] = rec
	self.Group:Add(part, part.Position, 0.5 * math.max(set.width, set.height) * PIXEL_SIZE)
end

function LootSpriteController:_removeDrop(part)
	local rec = self.Drops[part]
	if not rec then
		return
	end
	self.Group:Remove(part) -- frees the visuals (onHide) while the record still exists
	self.Drops[part] = nil
	rec.destroying:Disconnect()
end

function LootSpriteController:_show(part)
	local rec = self.Drops[part]
	if not rec then
		return
	end
	local vis = { phase = rec.phase }
	self.Vis[part] = vis
	local ok, err = pcall(self._build, self, part, rec, vis)
	if not ok then
		self.Vis[part] = nil
		self:_release(vis)
		warn("[LootSpriteController] could not show " .. part:GetFullName() .. ": " .. tostring(err))
	end
end

function LootSpriteController:_build(part, rec, vis)
	local attrs = self.Constants.LootAttr
	local set = rec.set

	-- Ground glow under the drop (flat, translucent, client-only).
	local glow = self:_takeGlow(rec.color)
	vis.glow = glow
	glow.CFrame = CFrame.new(part.Position.X, part.Position.Y - part.Size.Y / 2 + 0.03, part.Position.Z)
	glow.Parent = fxFolder()

	-- Item icon, billboarded above the drop.
	local icon = self:_takeIcon(set)
	vis.icon = icon
	local gui = icon.gui
	gui.Adornee = part
	gui.Size = UDim2.fromScale(set.width * PIXEL_SIZE, set.height * PIXEL_SIZE)
	gui.StudsOffsetWorldSpace = Vector3.new(0, ICON_Y, 0)
	gui.MaxDistance = MAX_DISTANCE
	gui.LightInfluence = 0
	gui.AlwaysOnTop = false
	gui.Enabled = true
	icon.handle:SetFrame("default", 1)

	-- Count label for ammo and consumables; connected to this drop's Count only while it is shown.
	if rec.countable then
		local count = self:_takeCount()
		vis.count = count
		local cg = count.gui
		cg.Adornee = part
		cg.Size = COUNT_SIZE
		cg.StudsOffsetWorldSpace = Vector3.new(COUNT_OFFSET.X, ICON_Y + COUNT_OFFSET.Y, 0)
		cg.MaxDistance = MAX_DISTANCE
		cg.AlwaysOnTop = false
		cg.LightInfluence = 0
		cg.Enabled = true
		setCountText(count.label, part, attrs.Count)
		vis.countConn = part:GetAttributeChangedSignal(attrs.Count):Connect(function()
			setCountText(count.label, part, attrs.Count)
		end)
	end

	place(vis, os.clock() * self.Rate)
end

function LootSpriteController:_takeGlow(color)
	local glow = table.remove(self.GlowFree)
	if not glow then
		glow = Instance.new("Part")
		glow.Name = "PR_LootGlow"
		glow.Anchored = true
		glow.CanCollide = false
		glow.CanQuery = false
		glow.CanTouch = false
		glow.CastShadow = false
		glow.Material = Enum.Material.Neon
		glow.Size = GLOW_SIZE
	end
	glow.Color = color
	glow.Transparency = GLOW_TRANSPARENCY
	return glow
end

function LootSpriteController:_takeIcon(set)
	local list = self.IconFree[set.key]
	local icon = list and table.remove(list)
	if icon then
		self.IconFreeCount.n -= 1
		return icon
	end
	local gui = Instance.new("BillboardGui")
	gui.Name = "PR_LootSprite"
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

function LootSpriteController:_takeCount()
	local entry = table.remove(self.CountFree)
	if entry then
		return entry
	end
	local gui = Instance.new("BillboardGui")
	gui.Name = "PR_LootCount"
	gui.LightInfluence = 0
	gui.AlwaysOnTop = false
	gui.MaxDistance = MAX_DISTANCE
	gui.Enabled = false
	gui.Parent = spritesFolder()
	local label = Instance.new("TextLabel")
	label.Name = "Count"
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Size = UDim2.fromScale(1, 1)
	label.FontFace = Font.fromEnum(Enum.Font.Arcade)
	label.Text = ""
	label.TextColor3 = Color3.new(1, 1, 1)
	label.TextStrokeColor3 = Color3.fromRGB(18, 12, 36)
	label.TextStrokeTransparency = 0
	label.TextSize = 16
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Parent = gui
	return { gui = gui, label = label }
end

function LootSpriteController:_release(vis)
	if vis.countConn then
		vis.countConn:Disconnect()
		vis.countConn = nil
	end
	if vis.glow then
		local glow = vis.glow
		glow.Parent = nil
		keepOrDestroy(self.GlowFree, glow, function(p)
			p:Destroy()
		end)
	end
	if vis.icon then
		local icon = vis.icon
		icon.gui.Adornee = nil
		icon.gui.Enabled = false
		keepEntry(self.IconFree, self.IconFreeCount, icon, function(e)
			if e.handle then
				e.handle:Destroy()
			end
			e.gui:Destroy()
		end)
	end
	if vis.count then
		local count = vis.count
		count.gui.Adornee = nil
		count.gui.Enabled = false
		keepOrDestroy(self.CountFree, count, function(e)
			e.gui:Destroy()
		end)
	end
end

function LootSpriteController:_hide(part)
	local vis = self.Vis[part]
	if not vis then
		return
	end
	self.Vis[part] = nil
	self:_release(vis)
end

return LootSpriteController
