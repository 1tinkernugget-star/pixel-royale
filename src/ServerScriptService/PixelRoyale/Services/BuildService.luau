-- BuildService (server, Priority 85): wall placement, HP growth, damage and destruction.
-- Contract: ARCHITECTURE.md sections 21-24. Every placement is decided here; clients only request.
-- All side effects live in Init/Start, so require() is safe in Edit.
local StatBus = require(script.Parent.Parent:WaitForChild("StatBus"))
local FxCast = require(script.Parent.Parent:WaitForChild("FxCast"))
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local BuildService = {
	Name = "BuildService",
	Priority = 85,
}

local BUILD_RATE = 12 -- RequestBuild per second per player
local PLACE_TOLERANCE = 0.9 -- server accepts a placement no sooner than this fraction of PlaceInterval
local NOTIFY_THROTTLE = 1 -- seconds between "NOT ENOUGH" notices per player
local FOLDER_NAME = "Walls"
local DEFAULT_COLOR = Color3.fromRGB(150, 100, 55)
local MATERIAL_COLORS = {
	Wood = Color3.fromRGB(150, 100, 55),
	Brick = Color3.fromRGB(170, 70, 55),
	Metal = Color3.fromRGB(140, 150, 165),
}

---------------------------------------------------------------------------
-- Pure helpers (no instances; exposed as BuildService._internal for checks)
---------------------------------------------------------------------------

-- Growth curve: linear from maxHP*startFraction to maxHP over buildTime; buildTime <= 0 means done.
local function growthHP(maxHP: number, startFraction: number, buildTime: number, builtAt: number, now: number): number
	local a = 1
	if buildTime > 0 then
		a = math.clamp((now - builtAt) / buildTime, 0, 1)
	end
	local start = maxHP * startFraction
	return math.min(maxHP, start + (maxHP - start) * a)
end

-- HP = min(maxHP, growthHP) - damageTaken, clamped to [0, maxHP].
local function currentHP(maxHP: number, startFraction: number, buildTime: number, builtAt: number, damageTaken: number, now: number): number
	return math.clamp(growthHP(maxHP, startFraction, buildTime, builtAt, now) - damageTaken, 0, maxHP)
end

local function isBuilding(builtAt: number, buildTime: number, now: number): boolean
	return buildTime > 0 and now < builtAt + buildTime
end

BuildService._internal = {
	growthHP = growthHP,
	currentHP = currentHP,
	isBuilding = isBuilding,
}

local function roundV(v: Vector3): Vector3
	return Vector3.new(math.round(v.X * 10) / 10, math.round(v.Y * 10) / 10, math.round(v.Z * 10) / 10)
end

local function flatDistance(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

local function isFiniteNumber(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

---------------------------------------------------------------------------
-- Lazy shared modules (BuildConfig / BuildGrid may load after this module)
---------------------------------------------------------------------------

function BuildService:_config(): any
	if self.Config == nil and self.Shared then
		local mod = self.Shared:FindFirstChild("Config") and self.Shared.Config:FindFirstChild("BuildConfig")
		if mod and mod:IsA("ModuleScript") then
			local ok, result = pcall(require, mod)
			if ok and type(result) == "table" then
				self.Config = result
			end
		end
	end
	return self.Config
end

function BuildService:_grid(): any
	if self.Grid == nil and self.Shared then
		local mod = self.Shared:FindFirstChild("BuildGrid")
		if mod and mod:IsA("ModuleScript") then
			local ok, result = pcall(require, mod)
			if ok and type(result) == "table" then
				self.Grid = result
			end
		end
	end
	return self.Grid
end

function BuildService:_stateFolder(): Instance?
	if self.State == nil and self.Shared then
		self.State = self.Shared:FindFirstChild("State")
	end
	return self.State
end

---------------------------------------------------------------------------
-- Wall bookkeeping
---------------------------------------------------------------------------

-- Writes the HP attribute. Only when the rounded HP changed by >= 1 (or force).
function BuildService:_syncHP(rec, now: number, force: boolean): number
	local hp = currentHP(rec.maxHP, rec.startFraction, rec.buildTime, rec.builtAt, rec.damageTaken, now)
	local shown = math.floor(hp + 0.5)
	if force or math.abs(shown - rec.shownHP) >= 1 then
		rec.shownHP = shown
		rec.part:SetAttribute(self.WA.HP, shown)
	end
	return hp
end

-- Removes a wall from every index. Does not touch the instance.
function BuildService:_unlink(part: BasePart, rec)
	self.Records[part] = nil
	self.Building[part] = nil
	if self.EdgeMap[rec.edge] == part then
		self.EdgeMap[rec.edge] = nil
	end
	local n = (self.Counts[rec.owner] or 0) - 1
	if n > 0 then
		self.Counts[rec.owner] = n
	else
		self.Counts[rec.owner] = nil
	end
	self.Total = math.max(0, self.Total - 1)
	CollectionService:RemoveTag(part, self.TagWall)
end

-- Destroys a wall: optional Break broadcast, then the part goes back to the pool.
function BuildService:_removeWall(part: BasePart, rec, broadcast: boolean)
	self:_unlink(part, rec)
	if broadcast then
		FxCast.Near(self.CombatFx, "Break", { pos = roundV(part.Position), material = rec.material }, part.Position)
	end
	self.Pool:Release(part)
end

function BuildService:_createPart(): BasePart
	local part = Instance.new("Part")
	part.Name = "Wall"
	part.Anchored = true
	part.CanCollide = true
	part.CanQuery = true
	part.CanTouch = false
	part.Material = Enum.Material.SmoothPlastic
	part.Transparency = 0
	return part
end

-- Heartbeat: HP growth for walls still building; one final exact sync when a build completes.
function BuildService:_onHeartbeat()
	local now = workspace:GetServerTimeNow()
	for part, rec in self.Building do
		if part.Parent == nil or self.Records[part] ~= rec then
			self.Building[part] = nil
		else
			local done = not isBuilding(rec.builtAt, rec.buildTime, now)
			self:_syncHP(rec, now, done)
			if done then
				self.Building[part] = nil
			end
		end
	end
end

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------

-- Applies damage to a live wall. Returns true when this call destroyed it.
function BuildService:DamageWall(wall: any, amount: any, attacker: any?): boolean
	if typeof(wall) ~= "Instance" or not wall:IsA("BasePart") then
		return false
	end
	local rec = self.Records[wall]
	if not rec or wall.Parent == nil then
		return false
	end
	if not isFiniteNumber(amount) or amount <= 0 then
		return false
	end
	rec.damageTaken += amount
	local hp = self:_syncHP(rec, workspace:GetServerTimeNow(), true)
	if hp <= 0 then
		self:_removeWall(wall, rec, true)
		StatBus.Report(attacker, "WallsBroken")
		return true
	end
	return false
end

function BuildService:IsWall(part: any): boolean
	return typeof(part) == "Instance" and self.Records[part] ~= nil
end

-- The wall part standing on an edge string ("H:i:k" / "V:i:k"), or nil. Used by AntiCheatService.
function BuildService:GetWallAt(edge: any): BasePart?
	if type(edge) ~= "string" then
		return nil
	end
	return self.EdgeMap[edge]
end

-- AntiCheatService.CanAct (absent service = allowed).
function BuildService:_canAct(player: Player): boolean
	local ac = self.Registry and self.Registry.AntiCheatService
	if ac == nil or type(ac.CanAct) ~= "function" then
		return true
	end
	return ac:CanAct(player) ~= false
end

-- Reports a refused distance to AntiCheatService (logs only when far beyond the limit).
function BuildService:_reach(player: Player, action: string, distance: number, limit: number)
	local ac = self.Registry and self.Registry.AntiCheatService
	if ac and type(ac.Reach) == "function" then
		ac:Reach(player, action, distance, limit)
	end
end

-- Walls owned by a player (accepts a Player or a UserId). Walls stay when the owner leaves.
function BuildService:GetWallCount(player: any): number
	local uid = nil
	if typeof(player) == "Instance" and player:IsA("Player") then
		uid = player.UserId
	elseif type(player) == "number" then
		uid = player
	end
	if uid == nil then
		return 0
	end
	return self.Counts[uid] or 0
end

-- Removes every wall silently (no Break effect). Used when a match returns to Waiting.
function BuildService:ClearAll()
	local list = {}
	for part, rec in self.Records do
		table.insert(list, { part, rec })
	end
	for _, entry in list do
		self:_removeWall(entry[1], entry[2], false)
	end
	self.Records = {}
	self.Building = {}
	self.EdgeMap = {}
	self.Counts = {}
	self.Total = 0
end

---------------------------------------------------------------------------
-- RequestBuild
---------------------------------------------------------------------------

-- Spends material through InventoryService. Returns (spent, insufficient). Missing method = not spent, not a shortage.
function BuildService:_spend(player: Player, material: string, cost: number): (boolean, boolean)
	local inv = self.Registry and self.Registry.InventoryService
	if not inv or type(inv.SpendMaterial) ~= "function" then
		return false, false
	end
	local ok, result = pcall(function()
		return inv:SpendMaterial(player, material, cost)
	end)
	if not ok then
		warn("[PixelRoyale] BuildService: SpendMaterial failed: " .. tostring(result))
		return false, false
	end
	if result == true then
		return true, false
	end
	return false, true
end

function BuildService:_notifyNotEnough(player: Player, def: any)
	local now = os.clock()
	local last = self.LastNotify[player]
	if last and now - last < NOTIFY_THROTTLE then
		return
	end
	self.LastNotify[player] = now
	self.Notify:FireClient(player, "NOT ENOUGH " .. tostring(def.name), "bad")
end

-- Creates the wall for a validated, paid placement.
function BuildService:_place(player: Player, edge: string, material: string, def: any)
	local grid = self:_grid()
	local cf, size = grid.EdgeToCFrame(edge)
	local part: BasePart = self.Pool:Get()
	part.Size = size
	part.CFrame = cf
	part.Color = MATERIAL_COLORS[material] or DEFAULT_COLOR
	part.Anchored = true
	part.CanCollide = true
	part.CanQuery = true
	part.CanTouch = false
	part.Transparency = 0

	local now = workspace:GetServerTimeNow()
	local skin = player:GetAttribute("WallSkin_" .. material)
	if type(skin) ~= "string" or skin == "" then
		skin = "Default"
	end
	local WA = self.WA
	part:SetAttribute(WA.Material, material)
	part:SetAttribute(WA.SkinId, skin)
	part:SetAttribute(WA.MaxHP, def.maxHP)
	part:SetAttribute(WA.OwnerUserId, player.UserId)
	part:SetAttribute(WA.BuiltAt, now)
	part:SetAttribute(WA.BuildTime, def.buildTime)
	part:SetAttribute(WA.Edge, edge)
	CollectionService:AddTag(part, self.TagWall)

	local rec = {
		part = part,
		edge = edge,
		material = material,
		owner = player.UserId,
		maxHP = def.maxHP,
		startFraction = def.startFraction,
		buildTime = def.buildTime,
		builtAt = now,
		damageTaken = 0,
		shownHP = -1,
	}
	self:_syncHP(rec, now, true)
	part.Parent = self.Folder
	self.Records[part] = rec
	self.EdgeMap[edge] = part
	self.Counts[rec.owner] = (self.Counts[rec.owner] or 0) + 1
	self.Total += 1
	if isBuilding(now, rec.buildTime, now) then
		self.Building[part] = rec
	end
	StatBus.Report(player, "WallsBuilt")
end

function BuildService:_onRequestBuild(player: any, edge: any, material: any)
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return
	end
	if type(edge) ~= "string" or #edge > 32 or type(material) ~= "string" or #material > 16 then
		return
	end
	local cfg = self:_config()
	local grid = self:_grid()
	if not cfg or not grid or type(cfg.MaterialOrder) ~= "table" or type(cfg.Materials) ~= "table" then
		return
	end
	if grid.Parse(edge) == nil then
		return
	end
	if not self.Validate.oneOf(material, cfg.MaterialOrder) then
		return
	end
	local def = cfg.Materials[material]
	if type(def) ~= "table" then
		return
	end
	if not self.RateLimiter:Check(player) then
		return
	end
	if not self:_canAct(player) then
		return
	end

	-- Cooldown per player (PlaceInterval x 0.9). Stamped on every attempt that gets this far.
	local clock = os.clock()
	local last = self.LastPlace[player]
	if last and clock - last < cfg.PlaceInterval * PLACE_TOLERANCE then
		return
	end
	self.LastPlace[player] = clock

	if player:GetAttribute(self.PA.Alive) ~= true then
		return
	end
	local state = self:_stateFolder()
	if not state or state:GetAttribute(self.SA.Phase) ~= self.Phases.InProgress then
		return
	end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local hrp = character and character:FindFirstChild("HumanoidRootPart")
	if not humanoid or humanoid.Health <= 0 or not hrp or not hrp:IsA("BasePart") then
		return
	end

	if not grid.IsInsideArena(edge) then
		return
	end
	local center = grid.EdgeToCFrame(edge).Position
	local reach = flatDistance(hrp.Position, center)
	if reach > cfg.MaxBuildDistance then
		self:_reach(player, "Build", reach, cfg.MaxBuildDistance)
		return
	end
	if self.EdgeMap[edge] ~= nil then
		return
	end
	if #grid.GetOverlapParts(edge, {}) > 0 then
		return
	end
	if (self.Counts[player.UserId] or 0) >= cfg.MaxWallsPerPlayer then
		return
	end
	if self.Total >= cfg.MaxWallsTotal then
		return
	end

	local spent, insufficient = self:_spend(player, material, def.cost)
	if not spent then
		if insufficient then
			self:_notifyNotEnough(player, def)
		end
		return
	end
	self:_place(player, edge, material, def)
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------

function BuildService:Init(registry)
	self.Registry = registry
	local shared = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	self.Shared = shared
	self.Constants = require(shared.Constants)
	self.Net = require(shared.Net)
	self.Validate = require(shared.Util.Validate)
	local RateLimiter = require(shared.Util.RateLimiter)
	local PoolLib = require(shared.Util.Pool)
	self.PA = self.Constants.PlayerAttr
	self.SA = self.Constants.StateAttr
	self.WA = self.Constants.WallAttr
	self.Phases = self.Constants.Phases
	self.TagWall = self.Constants.Tags.Wall or "PR_Wall"

	self.RateLimiter = RateLimiter.new(BUILD_RATE, BUILD_RATE)
	self.Pool = PoolLib.new(function()
		return self:_createPart()
	end, function(part)
		part.Parent = nil
	end)
	self.Notify = self.Net.Event("Notify")
	self.CombatFx = self.Net.Unreliable("CombatFx")

	self.Records = {} -- part -> record
	self.Building = {} -- part -> record, walls whose HP is still growing
	self.EdgeMap = {} -- edge string -> part
	self.Counts = {} -- UserId -> wall count
	self.Total = 0
	self.LastPlace = {} -- Player -> os.clock of last attempt
	self.LastNotify = {} -- Player -> os.clock of last NOT ENOUGH notice

	local folder = Workspace:FindFirstChild(FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = FOLDER_NAME
		folder.Parent = Workspace
	end
	self.Folder = folder
end

function BuildService:Start()
	self.Net.Event("RequestBuild").OnServerEvent:Connect(function(player, edge, material)
		self:_onRequestBuild(player, edge, material)
	end)
	RunService.Heartbeat:Connect(function()
		self:_onHeartbeat()
	end)
	Players.PlayerRemoving:Connect(function(player)
		self.RateLimiter:Remove(player)
		self.LastPlace[player] = nil
		self.LastNotify[player] = nil
		-- Walls stay in the world and keep counting for the owner's UserId.
	end)

	local state = self:_stateFolder()
	if not state and self.Shared then
		state = self.Shared:WaitForChild("State", 10)
		self.State = state
	end
	if not state then
		warn("[PixelRoyale] BuildService: State folder missing; phase handling disabled")
		return
	end
	local SA = self.SA
	state:GetAttributeChangedSignal(SA.Phase):Connect(function()
		if state:GetAttribute(SA.Phase) == self.Phases.Waiting then
			self:ClearAll()
		end
	end)
end

return BuildService