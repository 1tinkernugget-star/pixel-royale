-- LootSpriteController (Priority 90)
-- Renders every PR_Loot drop: a bobbing item icon (SpriteForge.BuildItem), a rarity-coloured glow
-- square on the ground (client-only Neon part) and a count label for ammo and consumables.
-- Everything is removed when the drop is removed. Side effects only in Init/Start.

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
local ICON_Y = 1.6          -- studs above the drop centre (icon centre)
local BOB_AMP = 0.3
local BOB_SPEED = 2.5       -- radians per second
local COUNT_OFFSET = Vector3.new(1.9, -0.4, 0)
local GLOW_SIZE = Vector3.new(2.2, 0.05, 2.2)
local DEFAULT_RARITY = "Common"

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

function LootSpriteController:Init(registry)
	self.Registry = registry
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	local sprites = pr:WaitForChild("Sprites", 10)
	self.Trove = require(pr:WaitForChild("Util", 10):WaitForChild("Trove", 10))
	self.Constants = require(pr:WaitForChild("Constants", 10))
	self.SpriteForge = require(sprites:WaitForChild("SpriteForge", 10))
	self.SpriteRenderer = require(sprites:WaitForChild("SpriteRenderer", 10))
	self.SettingsState = require(pr:WaitForChild("SettingsState", 10))
	self.Rate = 1 -- PixelArt setting (SpriteRate), kept current by Start: 0 = bob and glow pulse stand still
	self.Drops = {}
end

function LootSpriteController:Start()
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
	RunService.RenderStepped:Connect(function()
		self:_bob()
	end)
end

function LootSpriteController:_bob()
	local still = self.Rate == 0
	local t = os.clock() * self.Rate -- Rate 0: the drop stops at its bob height and the glow stops pulsing
	for _, rec in pairs(self.Drops) do
		if still and rec.still then
			continue -- placed once, nothing to do any more
		end
		rec.still = still
		local y = ICON_Y + math.sin(t * BOB_SPEED + rec.phase) * BOB_AMP
		rec.gui.StudsOffsetWorldSpace = Vector3.new(0, y, 0)
		if rec.count then
			rec.count.StudsOffsetWorldSpace = Vector3.new(COUNT_OFFSET.X, y + COUNT_OFFSET.Y, 0)
		end
		-- Glow pulse: soft, 0.35 .. 0.65 transparency.
		rec.glow.Transparency = 0.5 + 0.15 * math.sin(t * 2 + rec.phase)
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
	local color = (cfg.RarityColors and cfg.RarityColors[rarity]) or Color3.new(1, 1, 1)
	local trove = self.Trove.new()
	local ps = PIXEL_SIZE

	-- Ground glow under the drop (flat, translucent, client-only).
	local glow = Instance.new("Part")
	glow.Name = "PR_LootGlow"
	glow.Anchored = true
	glow.CanCollide = false
	glow.CanQuery = false
	glow.CanTouch = false
	glow.CastShadow = false
	glow.Material = Enum.Material.Neon
	glow.Color = color
	glow.Transparency = 0.6
	glow.Size = GLOW_SIZE
	glow.CFrame = CFrame.new(part.Position.X, part.Position.Y - part.Size.Y / 2 + 0.03, part.Position.Z)
	glow.Parent = fxFolder()
	trove:Add(glow)

	-- Item icon, billboarded above the drop.
	local gui = Instance.new("BillboardGui")
	gui.Name = "PR_LootSprite"
	gui.Adornee = part
	gui.Size = UDim2.fromScale(set.width * ps, set.height * ps)
	gui.StudsOffsetWorldSpace = Vector3.new(0, ICON_Y, 0)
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
	trove:Add(self.SpriteRenderer.Mount(frame, set, "default", 1))

	-- Count label for ammo and consumables.
	local countGui = nil
	local count = part:GetAttribute(attrs.Count)
	if item and (item.kind == "Ammo" or item.kind == "Consumable" or item.kind == "Material") and type(count) == "number" then
		countGui = Instance.new("BillboardGui")
		countGui.Name = "PR_LootCount"
		countGui.Adornee = part
		countGui.Size = UDim2.fromOffset(60, 18)
		countGui.AlwaysOnTop = false
		countGui.LightInfluence = 0
		countGui.MaxDistance = MAX_DISTANCE
		countGui.Parent = part
		trove:Add(countGui)
		local label = Instance.new("TextLabel")
		label.Name = "Count"
		label.BackgroundTransparency = 1
		label.BorderSizePixel = 0
		label.Size = UDim2.fromScale(1, 1)
		label.FontFace = Font.fromEnum(Enum.Font.Arcade)
		label.Text = "x" .. tostring(count)
		label.TextColor3 = Color3.new(1, 1, 1)
		label.TextStrokeColor3 = Color3.fromRGB(18, 12, 36)
		label.TextStrokeTransparency = 0
		label.TextSize = 16
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.Parent = countGui
	end

	-- LootService lowers Count when an ammo pickup is partial: keep the label in step.
	if countGui then
		local countLabel = countGui:FindFirstChild("Count")
		trove:Add(part:GetAttributeChangedSignal(attrs.Count):Connect(function()
			local n = part:GetAttribute(attrs.Count)
			if countLabel and type(n) == "number" then
				countLabel.Text = "x" .. tostring(n)
			end
		end))
	end

	trove:Add(part.Destroying:Connect(function()
		self:_removeDrop(part)
	end))
	self.Drops[part] = {
		trove = trove,
		gui = gui,
		glow = glow,
		count = countGui,
		phase = math.random() * math.pi * 2,
	}
end

function LootSpriteController:_removeDrop(part)
	local rec = self.Drops[part]
	if rec then
		self.Drops[part] = nil
		rec.trove:Clean()
	end
end

return LootSpriteController
