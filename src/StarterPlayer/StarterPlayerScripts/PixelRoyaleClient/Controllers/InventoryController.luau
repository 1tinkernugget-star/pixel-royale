-- InventoryController (Priority 70)
-- Mirrors the latest InventorySync snapshot pushed by InventoryService (ARCHITECTURE.md section 18).
-- API: Changed(snapshot) Signal, :GetSnapshot(), :GetSelectedSpec(), :GetSelectedSlot().
-- Side effects only in Init/Start, so require is safe in Edit mode.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local InventoryController = {
	Name = "InventoryController",
	Priority = 70,
}

function InventoryController:Init(registry)
	self.Registry = registry
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	local Signal = require(pr:WaitForChild("Util", 10):WaitForChild("Signal", 10))
	self.Changed = Signal.new()
	self.Snapshot = nil
end

function InventoryController:Start()
	local Net = require(ReplicatedStorage:WaitForChild("PixelRoyale", 10):WaitForChild("Net", 10))
	local sync = Net.Event("InventorySync")
	sync.OnClientEvent:Connect(function(snapshot)
		if type(snapshot) ~= "table" then
			return
		end
		self.Snapshot = snapshot
		self.Changed:Fire(snapshot)
	end)
end

function InventoryController:GetSnapshot()
	return self.Snapshot
end

-- Slot number currently selected (1 when there is no snapshot yet).
function InventoryController:GetSelectedSlot()
	local snap = self.Snapshot
	return (snap and snap.selected) or 1
end

-- Spec of the selected slot, or nil when that slot is empty.
function InventoryController:GetSelectedSpec()
	local snap = self.Snapshot
	if not snap or type(snap.slots) ~= "table" then
		return nil
	end
	local spec = snap.slots[snap.selected or 1]
	if type(spec) ~= "table" then
		return nil
	end
	return spec
end

return InventoryController
