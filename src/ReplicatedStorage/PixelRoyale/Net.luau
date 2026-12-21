-- Remote registry. Contract: ARCHITECTURE.md section 3.
-- Server: Net.Setup() creates every defined remote under ReplicatedStorage.PixelRoyale.Remotes.
-- Client: Net.Event(name) waits for the server-created remote.
-- Names not listed in Definitions raise an error.
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = {}

Net.Definitions = {
	Events = {
		"RequestQueue", "RequestModeVote", "RequestReturnToLobby", "MatchEvent", "Notify",
		-- Phase 3 (section 15)
		"RequestEquip", "RequestFire", "RequestReload", "RequestUseItem", "RequestDrop",
		"RequestPickup", "RequestOpenChest", "InventorySync", "DamageFx",
		-- Phase 4 (section 23)
		"RequestBuild",
		-- Phase 6 (section 40)
		"RequestEquipCosmetic", "RequestFavorite", "RequestEmote", "LockerSync", "CosmeticFx",
		-- Sprint / slide state (MovementController -> MovementService)
		"RequestMoveState",
		-- Owner tools (lobby Settings, CosmeticService + OwnerAccess)
		"RequestOwnerUnlock",
		-- Phase 7 (section 50): shop state and wallet events, server to client; RequestOwnerWallet is an owner tool
		"ShopSync", "WalletEvent", "RequestOwnerWallet",
		-- Phase 8 (section 63): progression state and moments (XP, quest, tier, level, achievement), server to client
		"ProgressSync", "ProgressEvent",
	},
	Functions = {
		"RequestLockerData",
		-- Phase 7 (section 50)
		"RequestShopData", "RequestShopBuy", "RequestShopClaim", "RequestRobuxPrompt",
		-- Phase 8 (section 63)
		"RequestProgress", "RequestPassClaim", "RequestPassBuy", "RequestChestOpen", "RequestLeaderboard",
		-- Phase 9 (section 73): the saved settings of the caller, and saving them
		"RequestSettings", "RequestSaveSettings",
	},
	-- UnreliableRemoteEvents (section 15)
	Unreliable = { "RequestAim", "CombatFx" },
}

local function isDefined(name: string, list: { string }): boolean
	for _, n in ipairs(list) do
		if n == name then
			return true
		end
	end
	return false
end

local function getRemotesFolder(): Folder
	local root = ReplicatedStorage:WaitForChild("PixelRoyale")
	if RunService:IsServer() then
		local folder = root:FindFirstChild("Remotes")
		if not folder then
			folder = Instance.new("Folder")
			folder.Name = "Remotes"
			folder.Parent = root
		end
		return folder
	end
	return root:WaitForChild("Remotes", 30)
end

local function getOrCreate(name: string, className: string): Instance
	if RunService:IsServer() then
		local folder = getRemotesFolder()
		local existing = folder:FindFirstChild(name)
		if existing and existing:IsA(className) then
			return existing
		end
		if existing then
			existing:Destroy()
		end
		local remote = Instance.new(className)
		remote.Name = name
		remote.Parent = folder
		return remote
	end
	local remote = getRemotesFolder():WaitForChild(name, 10)
	assert(remote, "[PixelRoyale] Remote not found: " .. name)
	return remote
end

-- Returns the RemoteEvent with this name.
function Net.Event(name: string): RemoteEvent
	if not isDefined(name, Net.Definitions.Events) then
		error("[PixelRoyale] Net: unknown event '" .. tostring(name) .. "'", 2)
	end
	return getOrCreate(name, "RemoteEvent") :: RemoteEvent
end

-- Returns the RemoteFunction with this name.
function Net.Function(name: string): RemoteFunction
	if not isDefined(name, Net.Definitions.Functions) then
		error("[PixelRoyale] Net: unknown function '" .. tostring(name) .. "'", 2)
	end
	return getOrCreate(name, "RemoteFunction") :: RemoteFunction
end

-- Returns the UnreliableRemoteEvent with this name.
function Net.Unreliable(name: string): UnreliableRemoteEvent
	if not isDefined(name, Net.Definitions.Unreliable) then
		error("[PixelRoyale] Net: unknown unreliable event '" .. tostring(name) .. "'", 2)
	end
	return getOrCreate(name, "UnreliableRemoteEvent") :: UnreliableRemoteEvent
end

-- Server only: creates every defined remote. Call first thing in the server bootstrap.
function Net.Setup()
	assert(RunService:IsServer(), "[PixelRoyale] Net.Setup must run on the server")
	getRemotesFolder()
	for _, name in ipairs(Net.Definitions.Events) do
		Net.Event(name)
	end
	for _, name in ipairs(Net.Definitions.Functions) do
		Net.Function(name)
	end
	for _, name in ipairs(Net.Definitions.Unreliable) do
		Net.Unreliable(name)
	end
end

return Net
