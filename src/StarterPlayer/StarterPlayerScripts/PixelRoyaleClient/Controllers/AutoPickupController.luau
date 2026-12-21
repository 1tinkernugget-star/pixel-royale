-- AutoPickupController (Priority 86, ARCHITECTURE section 72): picks up loot the player stands next to, by the AutoPickup setting.
--   "Supplies": ammo and building materials below their caps.
--   "All": also weapons and consumables, only when a slot is free (or a consumable stack has room), never a drop the player dropped.
-- Never causes a swap or an INVENTORY FULL message: the inventory snapshot is checked first, and after a weapon or consumable
-- request nothing of that kind is asked again until the next InventorySync (the server swaps when no slot is free).
-- Sends RequestPickup like CombatController. Side effects only in Init/Start, so require is safe in Edit mode.
local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AutoPickupController = {
	Name = "AutoPickupController",
	Priority = 86,
}

local TICK = 0.15          -- seconds between checks
local RANGE = 5            -- studs, flat distance
local REQUEST_GAP = 0.25   -- seconds between two requests
local SAME_DROP_GAP = 1.5  -- seconds before the same drop is asked again
local SYNC_WAIT = 1        -- seconds to wait for a fresh InventorySync after a weapon or consumable request

function AutoPickupController:Init(registry)
	self.Registry = registry
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	self.Constants = require(pr:WaitForChild("Constants", 10))
	local config = pr:WaitForChild("Config", 10)
	self.ItemConfig = require(config:WaitForChild("ItemConfig", 10))
	self.BuildConfig = require(config:WaitForChild("BuildConfig", 10))
	self.Settings = require(pr:WaitForChild("SettingsState", 10))
	self.Net = require(pr:WaitForChild("Net", 10))
	self.asked = {}          -- DropId -> os.clock() of the last request for it
	self.lastRequestAt = 0
	self.waitSync = false    -- a weapon or consumable was asked: wait for the inventory to change
	self.waitSyncAt = 0
end

function AutoPickupController:Start()
	self.Remote = self.Net.Event("RequestPickup")
	local inv = self.Registry.InventoryController
	if inv and inv.Changed then
		inv.Changed:Connect(function()
			self.waitSync = false
		end)
	end
	task.spawn(function()
		while true do
			task.wait(TICK)
			local ok, err = pcall(self._tick, self)
			if not ok then
				warn("[PixelRoyale] AutoPickupController: " .. tostring(err))
			end
		end
	end)
end

-- The local character can pick up now: alive, not dead, with a snapshot of the inventory.
function AutoPickupController:_ready(): (any?, any?)
	local player = Players.LocalPlayer
	if player:GetAttribute(self.Constants.PlayerAttr.Alive) ~= true then
		return nil
	end
	local char = player.Character
	local humanoid = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not humanoid or not root or humanoid.Health <= 0 then
		return nil
	end
	local inv = self.Registry.InventoryController
	local snap = inv and inv:GetSnapshot()
	if type(snap) ~= "table" then
		return nil
	end
	return root, snap
end

-- True when a drop of this kind is worth taking now, given the snapshot.
function AutoPickupController:_wanted(mode: string, drop: BasePart, snap: any, slotsOpen: boolean): boolean
	local itemId = drop:GetAttribute(self.Constants.LootAttr.ItemId)
	local def = if type(itemId) == "string" then self.ItemConfig.Items[itemId] else nil
	if type(def) ~= "table" then
		return false
	end
	if def.kind == "Ammo" then
		local cap = self.ItemConfig.AmmoMax[def.ammo] or 0
		local have = (type(snap.ammo) == "table" and tonumber(snap.ammo[def.ammo])) or 0
		return have < cap
	end
	if def.kind == "Material" then
		local have = (type(snap.materials) == "table" and tonumber(snap.materials[def.material])) or 0
		return have < self.BuildConfig.MaterialCap
	end
	if mode ~= "All" or not slotsOpen or drop:GetAttribute("FromPlayer") == true then
		return false
	end
	if type(snap.slots) ~= "table" then
		return false
	end
	if def.kind == "Weapon" then
		for i = 2, self.ItemConfig.SlotCount do
			if not snap.slots[i] then
				return true
			end
		end
		return false
	end
	if def.kind == "Consumable" then
		local stack = def.stack or 1
		for i = 2, self.ItemConfig.SlotCount do
			local s = snap.slots[i]
			if not s then
				return true
			end
			if s.itemId == itemId and (s.count or 1) < stack then
				return true
			end
		end
		return false
	end
	return false
end

function AutoPickupController:_tick()
	local mode = self.Settings.Get("AutoPickup")
	if mode ~= "Supplies" and mode ~= "All" then
		return
	end
	local now = os.clock()
	for id, at in self.asked do
		if now - at >= SAME_DROP_GAP then
			self.asked[id] = nil
		end
	end
	if now - self.lastRequestAt < REQUEST_GAP then
		return
	end
	local root, snap = self:_ready()
	if not root then
		return
	end
	local slotsOpen = not (self.waitSync and now - self.waitSyncAt < SYNC_WAIT)
	local LA = self.Constants.LootAttr
	local best, bestD = nil, math.huge
	for _, drop in CollectionService:GetTagged(self.Constants.Tags.Loot) do
		if drop:IsA("BasePart") and drop.Parent ~= nil then
			local dx, dz = drop.Position.X - root.Position.X, drop.Position.Z - root.Position.Z
			local d = math.sqrt(dx * dx + dz * dz)
			local id = drop:GetAttribute(LA.DropId)
			if d <= RANGE and d < bestD and type(id) == "number" and self.asked[id] == nil and self:_wanted(mode, drop, snap, slotsOpen) then
				best, bestD = drop, d
			end
		end
	end
	if best == nil then
		return
	end
	local id = best:GetAttribute(LA.DropId)
	local itemId = best:GetAttribute(LA.ItemId)
	local def = if type(itemId) == "string" then self.ItemConfig.Items[itemId] else nil
	self.lastRequestAt = now
	self.asked[id] = now
	if def and (def.kind == "Weapon" or def.kind == "Consumable") then
		self.waitSync = true
		self.waitSyncAt = now
	end
	self.Remote:FireServer(id)
end

return AutoPickupController
