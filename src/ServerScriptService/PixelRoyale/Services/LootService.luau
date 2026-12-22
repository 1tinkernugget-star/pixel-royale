-- LootService (server, Priority 70): loot drops on the ground, chest and supply-crate opening,
-- floor loot at the start of a match and supply crates on storm phases.
-- Contract: ARCHITECTURE.md sections 13-16. All side effects live in Init/Start, so require() is safe in Edit.

local StatBus = require(script.Parent.Parent:WaitForChild("StatBus"))
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local LootService = {
	Name = "LootService",
	Priority = 70,
}

local TWO_PI = math.pi * 2
local DROP_SIZE = Vector3.new(2, 1, 2)
local DROP_HEIGHT = 0.5 -- drop centre above GroundY
local RING_MIN = 3 -- drops placed around a point land 3..5 studs out
local RING_SPREAD = 3
local FLOOR_RING_MIN = 2 -- floor drops sit 2 studs from the spot, so a weapon and its ammo stay within pickup range
local DROP_CLEARANCE = 1.5 -- minimum XZ gap between two drops
local PICKUP_RATE = 8
local CHEST_RATE = 4
local CHEST_RANGE = 9
local DEFAULT_PICKUP_RANGE = 8
local FLOOR_SPACING = 10 -- minimum distance between floor spots
local FLOOR_YIELD_EVERY = 20 -- spots per frame while spawning floor loot
local SUPPLY_SIZE = Vector3.new(4, 4, 4)
local SUPPLY_START_Y = 90
local SUPPLY_FALL_SECONDS = 8
local SUPPLY_MARGIN = 3 -- landing point stays this far inside the target circle
local SUPPLY_TICK = 1 / 30
local SUPPLY_PALETTE = "SupplyDrop"
local CHEST_TABLES = { ChestCommon = true, ChestRare = true, ChestEpic = true, ChestLegendary = true }

local DEFAULT_LOOT_ATTR = { ItemId = "ItemId", Rarity = "Rarity", Count = "Count", Mag = "Mag", DropId = "DropId" }

local warned = {}
local sharedFolder = nil

local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn(message)
	end
end

local function getShared(): Instance?
	if sharedFolder == nil then
		sharedFolder = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	end
	return sharedFolder
end

-- Requires a ModuleScript by dot path under ReplicatedStorage.PixelRoyale, e.g. "Config.ItemConfig".
-- Returns nil (warning once) when the module is missing or fails to load.
local function requireShared(path: string): any
	local node: Instance? = getShared()
	for segment in string.gmatch(path, "[^%.]+") do
		if node then
			node = node:FindFirstChild(segment)
		end
	end
	if not node or not node:IsA("ModuleScript") then
		warnOnce("missing:" .. path, "[LootService] missing module " .. path)
		return nil
	end
	local ok, result = pcall(require, node)
	if not ok then
		warnOnce("fail:" .. path, "[LootService] could not require " .. path .. ": " .. tostring(result))
		return nil
	end
	return result
end

-- ItemConfig is read lazily (it may load after this module is required).
local function requireItemConfig(): any
	local cfg = requireShared("Config.ItemConfig")
	if type(cfg) == "table" and type(cfg.Items) == "table" then
		return cfg
	end
	return nil
end

local function toVector3(v: any): Vector3
	if typeof(v) == "CFrame" then
		return v.Position
	elseif typeof(v) == "Vector3" then
		return v
	end
	return Vector3.zero
end

local function characterRoot(player: Player): BasePart?
	local character = player.Character
	local hrp = character and character:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		return hrp
	end
	return nil
end

---------------------------------------------------------------------------
-- Pure loot logic (no instances; exposed as LootService._internal for unit tests)
---------------------------------------------------------------------------

-- Sorted list of { key, weight } for every positive numeric weight in a map.
local function weightList(map: { [any]: any }): { { any } }
	local keys = {}
	for key, weight in map do
		if type(weight) == "number" and weight > 0 then
			table.insert(keys, key)
		end
	end
	table.sort(keys, function(a, b)
		return tostring(a) < tostring(b)
	end)
	local list = {}
	for _, key in keys do
		table.insert(list, { key, map[key] })
	end
	return list
end

local function pickWeighted(rng: Random, list: { { any } }): any
	local total = 0
	for _, entry in list do
		total += entry[2]
	end
	if total <= 0 then
		return nil
	end
	local roll = rng:NextNumber(0, total)
	local acc = 0
	for _, entry in list do
		acc += entry[2]
		if roll < acc then
			return entry[1]
		end
	end
	return list[#list][1]
end

-- Equal-weight fallback: every item of one kind.
local function kindList(cfg, kind: string): { { any } }
	local ids = {}
	for id, def in cfg.Items do
		if type(def) == "table" and def.kind == kind then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	local list = {}
	for _, id in ids do
		table.insert(list, { id, 1 })
	end
	return list
end

local function weaponPicks(cfg): { { any } }
	if type(cfg.WeaponWeights) == "table" then
		return weightList(cfg.WeaponWeights)
	end
	warnOnce("WeaponWeights", "[LootService] ItemConfig.WeaponWeights missing, using equal weights")
	return kindList(cfg, "Weapon")
end

local function consumablePicks(cfg): { { any } }
	if type(cfg.ConsumableWeights) == "table" then
		return weightList(cfg.ConsumableWeights)
	end
	warnOnce("ConsumableWeights", "[LootService] ItemConfig.ConsumableWeights missing, using equal weights")
	return kindList(cfg, "Consumable")
end

-- Keys are ammo types ("Light") or ammo item ids ("Ammo_Light"); resolved by ammoItemId.
local function ammoPicks(cfg): { { any } }
	if type(cfg.AmmoWeights) == "table" then
		return weightList(cfg.AmmoWeights)
	end
	warnOnce("AmmoWeights", "[LootService] ItemConfig.AmmoWeights missing, using equal weights")
	local list = {}
	for _, ammoType in ((cfg.AmmoTypes or {}) :: any) do
		table.insert(list, { ammoType, 1 })
	end
	return list
end

local function ammoItemId(cfg, key: any): string
	local def = cfg.Items[key]
	if type(def) == "table" and def.kind == "Ammo" then
		return key
	end
	return "Ammo_" .. tostring(key)
end

-- Item spec: { itemId, rarity, count, mag }. Returns nil for unknown item ids.
local function makeSpec(cfg, itemId: string, rarity: string?): any
	local def = cfg.Items[itemId]
	if type(def) ~= "table" then
		return nil
	end
	local spec = { itemId = itemId, rarity = rarity or "Common", count = 1 }
	if def.kind == "Ammo" or def.kind == "Material" then
		spec.count = def.amount or 1
	end
	if def.kind == "Weapon" then
		spec.mag = def.mag
	end
	return spec
end

local function push(out: { any }, spec: any)
	if spec then
		table.insert(out, spec)
	end
end

-- Rolls one loot table. Returns a list of item specs (possibly empty), or nil for an unknown table.
local function rollTable(cfg, name: string, rng: Random): { any }?
	local tbl = cfg.LootTables and cfg.LootTables[name]
	if type(tbl) ~= "table" then
		return nil
	end
	local out = {}
	local kinds = weightList(tbl.kinds or {})
	local rarities = weightList(tbl.rarity or {})
	local hadWeapon = false
	for _ = 1, tbl.rolls or 1 do
		if tbl.itemChance == nil or rng:NextNumber() < tbl.itemChance then
			local kind = pickWeighted(rng, kinds)
			if kind == "Weapon" then
				local weaponId = pickWeighted(rng, weaponPicks(cfg))
				local def = weaponId and cfg.Items[weaponId]
				if type(def) == "table" then
					local rarity = pickWeighted(rng, rarities) or "Common"
					push(out, makeSpec(cfg, weaponId, rarity))
					hadWeapon = true
					-- Floor (ammoChance set): EVERY floor weapon gets a matching ammo drop next to it.
					if tbl.ammoChance and def.ammo then
						push(out, makeSpec(cfg, ammoItemId(cfg, def.ammo)))
					end
				end
			elseif kind == "Consumable" then
				push(out, makeSpec(cfg, pickWeighted(rng, consumablePicks(cfg)) or "", "Common"))
			elseif kind == "Ammo" then
				local key = pickWeighted(rng, ammoPicks(cfg))
				if key ~= nil then
					push(out, makeSpec(cfg, ammoItemId(cfg, key)))
				end
			end
		end
	end
	-- Floor: ammoChance also rolls for spots that did not produce a weapon.
	if tbl.ammoChance and not hadWeapon and rng:NextNumber() < tbl.ammoChance then
		local key = pickWeighted(rng, ammoPicks(cfg))
		if key ~= nil then
			push(out, makeSpec(cfg, ammoItemId(cfg, key)))
		end
	end
	for _ = 1, tbl.ammoDrops or 0 do
		local key = pickWeighted(rng, ammoPicks(cfg))
		if key ~= nil then
			push(out, makeSpec(cfg, ammoItemId(cfg, key)))
		end
	end
	return out
end

---------------------------------------------------------------------------
-- Service
---------------------------------------------------------------------------

function LootService:Init(registry)
	self.Registry = registry
	local cs = requireShared("Constants")
	assert(cs, "[LootService] Constants missing")
	self.Constants = cs
	self.TagProp = cs.Tags.Prop
	self.TagLoot = (cs.Tags and cs.Tags.Loot) or "PR_Loot"
	self.LA = cs.LootAttr or DEFAULT_LOOT_ATTR
	self.PropAttr = cs.PropAttr
	self.PA = cs.PlayerAttr
	self.SA = cs.StateAttr
	self.Phases = cs.Phases

	self.Net = requireShared("Net")
	self.Validate = requireShared("Util.Validate")
	local RateLimiter = requireShared("Util.RateLimiter")
	assert(self.Net and self.Validate and RateLimiter, "[LootService] shared utilities missing")
	self.PickupLimiter = RateLimiter.new(PICKUP_RATE)
	self.ChestLimiter = RateLimiter.new(CHEST_RATE)

	self.Rng = Random.new()
	self.NextDropId = 0
	self.Threads = {}
	self.Supplies = {}
	self.GroundY = nil
	self.State = nil
	self:_folder()

	LootService._internal = { rollTable = rollTable }
end

function LootService:_folder(): Folder
	local folder = Workspace:FindFirstChild("LootDrops")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "LootDrops"
		folder.Parent = Workspace
	end
	return folder :: Folder
end

-- Supply crates go next to the arena props (so CombatService's LootDrops exclusion does not hide them).
function LootService:_propFolder(): Instance
	local map = self.Registry and self.Registry.MapService
	if map and map.GetPropFolder then
		local ok, folder = pcall(function()
			return map:GetPropFolder()
		end)
		if ok and folder then
			return folder
		end
	end
	return self:_folder()
end

function LootService:_groundY(): number
	if self.GroundY == nil then
		local mc = requireShared("Config.MapConfig")
		if type(mc) == "table" and type(mc.GroundY) == "number" then
			self.GroundY = mc.GroundY
		else
			self.GroundY = 0
		end
	end
	return self.GroundY
end

-- Runs fn in a tracked thread so it can be cancelled when the match phase changes.
function LootService:_spawnTask(fn: () -> ()): thread
	local thread
	thread = task.spawn(function()
		local me = coroutine.running()
		fn()
		self.Threads[me] = nil
	end)
	if coroutine.status(thread) ~= "dead" then
		self.Threads[thread] = true
	end
	return thread
end

function LootService:_stopTasks()
	for thread in self.Threads do
		if coroutine.status(thread) ~= "dead" then
			task.cancel(thread)
		end
	end
	self.Threads = {}
end

function LootService:_destroySupplies()
	for crate in self.Supplies do
		crate:Destroy()
	end
	self.Supplies = {}
end

-- True when no existing drop is closer than DROP_CLEARANCE to p (XZ).
function LootService:_isFree(folder: Folder, p: Vector3): boolean
	for _, child in folder:GetChildren() do
		if child:IsA("BasePart") then
			local dx = child.Position.X - p.X
			local dz = child.Position.Z - p.Z
			if dx * dx + dz * dz < DROP_CLEARANCE * DROP_CLEARANCE then
				return false
			end
		end
	end
	return true
end

function LootService:_findDrop(dropId: number): BasePart?
	for _, child in self:_folder():GetChildren() do
		if child:IsA("BasePart") and child:GetAttribute(self.LA.DropId) == dropId and CollectionService:HasTag(child, self.TagLoot) then
			return child
		end
	end
	return nil
end

function LootService:_dropSpec(drop: BasePart)
	local LA = self.LA
	local spec: { [string]: any } = {
		itemId = drop:GetAttribute(LA.ItemId),
		rarity = drop:GetAttribute(LA.Rarity) or "Common",
	}
	local count = drop:GetAttribute(LA.Count)
	if count ~= nil then
		spec.count = count
	end
	local mag = drop:GetAttribute(LA.Mag)
	if mag ~= nil then
		spec.mag = mag
	end
	return spec
end

-- Public: spawn one drop for an item spec at a world position (ground height from MapConfig).
function LootService:SpawnDrop(spec: any, position: any): BasePart?
	local cfg = requireItemConfig()
	if not cfg or type(spec) ~= "table" then
		return nil
	end
	local def = cfg.Items[spec.itemId]
	if type(def) ~= "table" then
		return nil
	end
	local pos = toVector3(position)
	local LA = self.LA
	self.NextDropId += 1

	local part = Instance.new("Part")
	part.Name = "Drop"
	part.Size = DROP_SIZE
	part.Anchored = true
	part.Transparency = 1
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.CFrame = CFrame.new(pos.X, self:_groundY() + DROP_HEIGHT, pos.Z)
	part:SetAttribute(LA.ItemId, spec.itemId)
	part:SetAttribute(LA.Rarity, spec.rarity or "Common")
	part:SetAttribute(LA.DropId, self.NextDropId)
	if type(spec.count) == "number" then
		part:SetAttribute(LA.Count, spec.count)
	end
	if def.kind == "Weapon" then
		part:SetAttribute(LA.Mag, spec.mag or def.mag)
	end
	CollectionService:AddTag(part, self.TagLoot)
	part.Parent = self:_folder()
	return part
end

-- Public: spread specs in a ring (radius 3..5 studs) around a point, avoiding overlaps with existing drops.
function LootService:SpawnDropsAround(specs: any, position: any, ringMin: number?, ringSpread: number?)
	if type(specs) ~= "table" or #specs == 0 then
		return
	end
	local center = toVector3(position)
	local folder = self:_folder()
	local n = #specs
	local rMin = ringMin or RING_MIN
	local rSpread = ringSpread or RING_SPREAD
	for i, spec in specs do
		local base = (i - 1) / n * TWO_PI + self.Rng:NextNumber() * 0.5
		local chosen = center
		for attempt = 0, 8 do
			local ang = base + attempt * 0.45
			local r = rMin + ((i + attempt) % rSpread)
			chosen = Vector3.new(center.X + math.cos(ang) * r, 0, center.Z + math.sin(ang) * r)
			if self:_isFree(folder, chosen) then
				break
			end
		end
		self:SpawnDrop(spec, chosen)
	end
end

-- Public: rolls a loot table by name (ItemConfig.LootTables). Returns a list of item specs.
function LootService:RollTable(name: string, rng: Random?): { any }
	local cfg = requireItemConfig()
	if not cfg then
		return {}
	end
	return rollTable(cfg, name, rng or self.Rng) or {}
end

---------------------------------------------------------------------------
-- Player requests
---------------------------------------------------------------------------

-- AntiCheatService.CanAct (absent service = allowed).
function LootService:_canAct(player: Player): boolean
	local ac = self.Registry and self.Registry.AntiCheatService
	if ac == nil or type(ac.CanAct) ~= "function" then
		return true
	end
	return ac:CanAct(player) ~= false
end

-- Reports a refused distance to AntiCheatService (logs only when far beyond the limit).
function LootService:_reach(player: Player, action: string, distance: number, limit: number)
	local ac = self.Registry and self.Registry.AntiCheatService
	if ac and type(ac.Reach) == "function" then
		ac:Reach(player, action, distance, limit)
	end
end

-- Toast for a pickup that could not be taken. Materials only fail at MaterialCap, so they name the material.
function LootService:_notifyFull(player: Player, def: any)
	local text = "INVENTORY FULL"
	if type(def) == "table" and def.kind == "Material" and type(def.material) == "string" then
		text = string.upper(def.material) .. " FULL"
	end
	self.Notify:FireClient(player, text, "bad")
end

function LootService:_onRequestPickup(player: any, dropId: any)
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return
	end
	if not self.Validate.number(dropId, 1, 1e12) or dropId ~= math.floor(dropId) then
		return
	end
	if not self.PickupLimiter:Check(player) then
		return
	end
	if not self:_canAct(player) then
		return
	end
	if player:GetAttribute(self.PA.Alive) ~= true then
		return
	end
	local cfg = requireItemConfig()
	local inventory = self.Registry and self.Registry.InventoryService
	local hrp = characterRoot(player)
	if not cfg or not inventory or not hrp then
		return
	end
	local drop = self:_findDrop(dropId)
	if not drop then
		return
	end
	local reach = cfg.PickupRange or DEFAULT_PICKUP_RANGE
	local dist = (hrp.Position - drop.Position).Magnitude
	if dist > reach then
		self:_reach(player, "Pickup", dist, reach)
		return
	end
	local spec = self:_dropSpec(drop)
	local def = cfg.Items[spec.itemId]
	if type(def) ~= "table" then
		return
	end
	local ok, leftover = inventory:TryAddItem(player, spec)
	-- Only fresh loot counts for quests: items a player dropped are marked by InventoryService and below.
	local fresh = drop:GetAttribute("FromPlayer") ~= true
	if ok and fresh then
		StatBus.Report(player, "Items")
	end

	if def.kind == "Ammo" or def.kind == "Material" then
		-- TryAddItem takes what fits; leftover.count stays on the ground. Nothing taken = inventory full.
		local remaining = (leftover and leftover.count) or 0
		if ok and remaining > 0 then
			drop:SetAttribute(self.LA.Count, remaining)
		elseif ok then
			drop:Destroy()
		else
			self:_notifyFull(player, def)
		end
		return
	end

	if ok then
		drop:Destroy()
		return
	end
	-- Weapon or consumable with no free slot: swap with the selected item and drop the old one at our feet.
	local dropped = inventory:Swap(player, spec)
	if not dropped then
		self.Notify:FireClient(player, "INVENTORY FULL", "bad")
		return
	end
	drop:Destroy()
	if fresh then
		StatBus.Report(player, "Items")
	end
	local old = self:SpawnDrop(dropped, hrp.Position)
	if old then
		old:SetAttribute("FromPlayer", true)
	end
end

function LootService:_onRequestOpenChest(player: any, part: any)
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return
	end
	if typeof(part) ~= "Instance" or not part:IsA("BasePart") or not part:IsDescendantOf(workspace) then
		return
	end
	if not self.ChestLimiter:Check(player) then
		return
	end
	if not self:_canAct(player) then
		return
	end
	if player:GetAttribute(self.PA.Alive) ~= true then
		return
	end
	if not CollectionService:HasTag(part, self.TagProp) then
		return
	end
	local PAT = self.PropAttr
	if part:GetAttribute(PAT.Opened) == true then
		return
	end
	local sprite = part:GetAttribute(PAT.SpriteId)
	local tableName = nil
	if sprite == "Chest" then
		local palette = part:GetAttribute(PAT.PaletteId)
		if type(palette) == "string" and CHEST_TABLES[palette] then
			tableName = palette
		end
	elseif sprite == "SupplyDrop" and part:GetAttribute(PAT.Landed) == true then
		tableName = "SupplyDrop"
	end
	if not tableName then
		return
	end
	local hrp = characterRoot(player)
	if not hrp then
		return
	end
	local dist = (hrp.Position - part.Position).Magnitude
	if dist > CHEST_RANGE then
		self:_reach(player, "Chest", dist, CHEST_RANGE)
		return
	end
	part:SetAttribute(PAT.Opened, true)
	self:SpawnDropsAround(self:RollTable(tableName), part.Position)
	StatBus.Report(player, if tableName == "SupplyDrop" then "Drops" else "Chests")
end

---------------------------------------------------------------------------
-- Match phases and storm supply drops
---------------------------------------------------------------------------

function LootService:_startMatch()
	self:_stopTasks()
	self:_destroySupplies()
	self:_folder():ClearAllChildren()
	for _, prop in CollectionService:GetTagged(self.TagProp) do
		if prop:GetAttribute(self.PropAttr.SpriteId) == "Chest" then
			prop:SetAttribute(self.PropAttr.Opened, false)
		end
	end
	local cfg = requireItemConfig()
	if not cfg then
		return
	end
	local rng = Random.new()
	local count = cfg.FloorLootSpots or 140
	self:_spawnTask(function()
		self:_spawnFloor(rng, count)
	end)
end

function LootService:_spawnFloor(rng: Random, count: number)
	local map = self.Registry and self.Registry.MapService
	if not map or not map.GetRandomSpawnPoint then
		return
	end
	local taken = {}
	for i = 1, count do
		local ok, pos = pcall(function()
			return map:GetRandomSpawnPoint(rng, taken, FLOOR_SPACING)
		end)
		if ok and typeof(pos) == "Vector3" then
			table.insert(taken, pos)
			self:SpawnDropsAround(self:RollTable("Floor", rng), pos, FLOOR_RING_MIN, 1)
		end
		if i % FLOOR_YIELD_EVERY == 0 then
			task.wait()
		end
	end
end

function LootService:_onPhase(phase: any)
	local P = self.Phases
	if phase == P.InProgress then
		self:_startMatch()
	elseif phase == P.Ending then
		self:_stopTasks()
		self:_destroySupplies()
	elseif phase == P.Waiting then
		self:_stopTasks()
		self:_destroySupplies()
		self:_folder():ClearAllChildren()
	end
end

function LootService:_onStormPhase(value: any)
	if type(value) ~= "number" or value <= 0 then
		return
	end
	local cfg = requireItemConfig()
	if not cfg or not table.find((cfg.SupplyDropPhases or {}) :: any, value) then
		return
	end
	-- StormService writes the target circle attributes right after StormPhase: read them a moment later.
	task.defer(function()
		if self.State:GetAttribute(self.SA.Phase) ~= self.Phases.InProgress then
			return
		end
		if self.State:GetAttribute(self.SA.StormPhase) ~= value then
			return
		end
		self:_spawnSupply()
	end)
end

function LootService:_spawnSupply()
	local st = self.State
	local SA = self.SA
	local cx = st:GetAttribute(SA.StormTargetX) or 0
	local cz = st:GetAttribute(SA.StormTargetZ) or 0
	local tr = st:GetAttribute(SA.StormTargetRadius) or 0
	local radius = math.max(0, tr - SUPPLY_MARGIN)
	local ang = self.Rng:NextNumber() * TWO_PI
	local dist = math.sqrt(self.Rng:NextNumber()) * radius
	local x = cx + math.cos(ang) * dist
	local z = cz + math.sin(ang) * dist
	local landY = self:_groundY() + SUPPLY_SIZE.Y / 2
	local PAT = self.PropAttr

	local crate = Instance.new("Part")
	crate.Name = "SupplyDrop"
	crate.Anchored = true
	crate.Size = SUPPLY_SIZE
	crate.Transparency = 1
	crate.CanCollide = false
	crate.CanQuery = true
	crate.CanTouch = false
	crate.CastShadow = false
	crate.Material = Enum.Material.SmoothPlastic
	crate.CFrame = CFrame.new(x, SUPPLY_START_Y, z)
	CollectionService:AddTag(crate, self.TagProp)
	crate:SetAttribute(PAT.SpriteId, "SupplyDrop")
	crate:SetAttribute(PAT.PaletteId, SUPPLY_PALETTE)
	crate:SetAttribute(PAT.PixelSize, 0.2)
	crate:SetAttribute(PAT.Landed, false)
	crate:SetAttribute(PAT.Opened, false)
	crate.Parent = self:_propFolder()
	self.Supplies[crate] = true
	-- Announce the crate to every client: HUD banner "SUPPLY DROP INCOMING" (ARCHITECTURE 38).
	if self.MatchEvent then
		self.MatchEvent:FireAllClients("SupplyDrop", { kind = "SupplyDrop" })
	end

	self:_spawnTask(function()
		local t0 = workspace:GetServerTimeNow()
		while crate.Parent ~= nil do
			local a = math.clamp((workspace:GetServerTimeNow() - t0) / SUPPLY_FALL_SECONDS, 0, 1)
			if a >= 1 then
				crate.CFrame = CFrame.new(x, landY, z)
				crate:SetAttribute(PAT.Landed, true)
				crate.CanCollide = true
				self.Notify:FireAllClients("SUPPLY DROP LANDED!", "gold")
				return
			end
			crate.CFrame = CFrame.new(x, SUPPLY_START_Y + (landY - SUPPLY_START_Y) * a * a, z)
			task.wait(SUPPLY_TICK)
		end
	end)
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------

function LootService:Start()
	local Net = self.Net
	self.Notify = Net.Event("Notify")
	self.MatchEvent = Net.Event("MatchEvent")
	Net.Event("RequestPickup").OnServerEvent:Connect(function(player, dropId)
		self:_onRequestPickup(player, dropId)
	end)
	Net.Event("RequestOpenChest").OnServerEvent:Connect(function(player, part)
		self:_onRequestOpenChest(player, part)
	end)

	local root = getShared()
	local state = root and root:FindFirstChild("State")
	if not state and root then
		state = root:WaitForChild("State", 10)
	end
	if not state then
		warn("[LootService] State folder missing; phase handling disabled")
		return
	end
	self.State = state
	local SA = self.SA
	state:GetAttributeChangedSignal(SA.Phase):Connect(function()
		self:_onPhase(state:GetAttribute(SA.Phase))
	end)
	state:GetAttributeChangedSignal(SA.StormPhase):Connect(function()
		self:_onStormPhase(state:GetAttribute(SA.StormPhase))
	end)
	Players.PlayerRemoving:Connect(function(player)
		self.PickupLimiter:Remove(player)
		self.ChestLimiter:Remove(player)
	end)
	self:_onPhase(state:GetAttribute(SA.Phase))
end

return LootService
