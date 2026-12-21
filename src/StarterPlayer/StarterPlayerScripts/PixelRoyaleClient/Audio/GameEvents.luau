-- GameEvents (client, ARCHITECTURE section 75): connects the game's events to cues. Bind(ctl) runs once, from the
-- AudioController's Start (it waits for the remotes and folders). Own shots, swings, reloads, hits and harvesting are
-- played by the EFFECTS controllers (section 73) and are not played here.
-- Uses ctl.Cues, ctl.Registry, ctl.LastHarvest (written here) and ctl:PlayVictory().
local GameEvents = {}

local HARVEST_GRACE = 0.3 -- supply gained this soon after a harvest hit is the harvest itself (no PickupSupply)
local AMMO = { "Light", "Medium", "Shells", "Heavy" }
local MATS = { "Wood", "Brick", "Metal" }
local CHEST_SPRITES = { Chest = true, SupplyDrop = true }

local function gainedIn(now: any, before: any, keys: { string }): boolean
	if type(now) ~= "table" then return false end
	for _, k in keys do
		local a = tonumber(now[k]) or 0
		local b = type(before) == "table" and (tonumber(before[k]) or 0) or 0
		if a > b then return true end
	end
	return false
end

function GameEvents.Bind(ctl)
	local Players = game:GetService("Players")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local CollectionService = game:GetService("CollectionService")
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 30)
	if pr == nil then return end
	local Net = require(pr:WaitForChild("Net", 10))
	local Constants = require(pr:WaitForChild("Constants", 10))
	local ItemConfig = require(pr:WaitForChild("Config", 10):WaitForChild("ItemConfig", 10))
	local cues = ctl.Cues
	local reg = ctl.Registry or {}
	local me = Players.LocalPlayer
	local lastSnap = nil

	local function remote(kind: string, name: string): any
		local ok, r = pcall(function()
			return Net[kind](name)
		end)
		if ok then return r end
		return nil
	end

	---------------------------------------------------------------------------
	-- Match events
	---------------------------------------------------------------------------
	local match = remote("Event", "MatchEvent")
	if match then
		match.OnClientEvent:Connect(function(kind, data)
			if type(data) ~= "table" then data = {} end
			if kind == "MatchStarted" then
				cues:Play("MatchStart")
			elseif kind == "StormPhase" then
				cues:Play("StormWarning")
			elseif kind == "SupplyDrop" then
				cues:Play("SupplyDrop")
			elseif kind == "Eliminated" then
				local killer = data.killerName
				if killer ~= nil and killer == me.Name then -- the server sends Player.Name
					cues:Play("Elimination")
				end
			elseif kind == "YouPlaced" then
				local place = tonumber(data.placement) or 0
				if data.victory == true or place == 1 then
					ctl:PlayVictory()
				elseif place > 1 then
					cues:Play("Defeat")
				end
			end
		end)
	end

	local cosmetic = remote("Event", "CosmeticFx")
	if cosmetic then
		cosmetic.OnClientEvent:Connect(function(kind, data)
			if kind == "Elim" and type(data) == "table" then
				local x, y, z = tonumber(data.x), tonumber(data.y), tonumber(data.z)
				if x and y and z then
					cues:Play("PlayerOut", Vector3.new(x, y, z))
				end
			end
		end)
	end

	-- Other players' shots and swings (own ones are played by CombatController).
	local combat = remote("Unreliable", "CombatFx")
	if combat then
		combat.OnClientEvent:Connect(function(kind, data)
			if type(data) ~= "table" then return end
			if kind == "Shot" then
				if data.userId ~= me.UserId and typeof(data.origin) == "Vector3" and type(data.itemId) == "string" then
					cues:Play("Shot_" .. data.itemId, data.origin)
				end
			elseif kind == "Melee" then
				if data.userId ~= me.UserId and typeof(data.origin) == "Vector3" then
					cues:Play("Swing", data.origin)
				end
			end
		end)
	end

	local damage = remote("Event", "DamageFx")
	if damage then
		damage.OnClientEvent:Connect(function(kind)
			if kind == "Harvest" then
				ctl.LastHarvest = os.clock()
			end
		end)
	end

	---------------------------------------------------------------------------
	-- Inventory: sounds from the difference between two snapshots. The first snapshot of a match is silent.
	---------------------------------------------------------------------------
	local function onSnapshot(snap: any)
		if type(snap) ~= "table" then return end
		local last = lastSnap
		lastSnap = snap
		if last == nil then return end

		local gotSupply = gainedIn(snap.ammo, last.ammo, AMMO) or gainedIn(snap.materials, last.materials, MATS)
		if gotSupply then
			-- The harvest event of the same hit arrives just after this snapshot, so decide a moment later.
			task.delay(0.08, function()
				if os.clock() - (ctl.LastHarvest or -math.huge) > HARVEST_GRACE then
					cues:Play("PickupSupply")
				end
			end)
		end

		local slots = type(snap.slots) == "table" and snap.slots or {}
		local old = type(last.slots) == "table" and last.slots or {}
		for i = 2, 6 do
			local a = slots[i]
			local b = old[i]
			if type(a) == "table" and (type(b) ~= "table" or a.itemId ~= b.itemId or (tonumber(a.count) or 0) > (tonumber(b.count) or 0)) then
				cues:Play("PickupItem")
				break
			end
		end

		-- Dropped: a slot lost its item (or some of it) while nothing was being used and the player is still in the match.
		if last.using == nil and me:GetAttribute("Alive") == true then
			for i = 2, 6 do
				local a, b = slots[i], old[i]
				if type(b) == "table" and (type(a) ~= "table" or (a.itemId == b.itemId and (tonumber(a.count) or 0) < (tonumber(b.count) or 0))) then
					cues:Play("DropItem")
					break
				end
			end
		end

		local sameSlot = snap.selected == last.selected
		if not sameSlot then
			cues:Play("SlotChange")
		end
		if sameSlot and last.reloading == nil and snap.reloading ~= nil then
			cues:Play("ReloadStart")
		elseif sameSlot and last.reloading ~= nil and snap.reloading == nil and (type(slots[snap.selected]) == "table" and tonumber(slots[snap.selected].mag) or 0) > (type(old[last.selected]) == "table" and tonumber(old[last.selected].mag) or 0) then
			cues:Play("ReloadDone")
		end
		if last.using ~= nil and snap.using == nil and sameSlot then
			local spec = old[last.selected]
			local now = slots[snap.selected]
			if type(spec) == "table" then
				local before = tonumber(spec.count) or 0
				local after = type(now) == "table" and (tonumber(now.count) or 0) or 0
				local def = ItemConfig.Items[spec.itemId]
				if after < before and def then
					if (def.heal or 0) > 0 then
						cues:Play("HealDone")
					elseif (def.shield or 0) > 0 then
						cues:Play("ShieldDone")
					end
				end
			end
		end
	end

	local inv = reg.InventoryController
	if inv and inv.Changed then
		inv.Changed:Connect(onSnapshot)
	end

	-- A new match or a respawn starts a new inventory: forget the last snapshot.
	local pr2 = ReplicatedStorage:FindFirstChild("PixelRoyale")
	local state = pr2 and pr2:WaitForChild("State", 60)
	if state then
		state:GetAttributeChangedSignal("MatchId"):Connect(function()
			lastSnap = nil
		end)
	end
	me:GetAttributeChangedSignal("Alive"):Connect(function()
		if me:GetAttribute("Alive") == true then
			lastSnap = nil
		end
	end)

	---------------------------------------------------------------------------
	-- Build mode
	---------------------------------------------------------------------------
	local build = reg.BuildController
	if build and build.BuildModeChanged then
		build.BuildModeChanged:Connect(function()
			cues:Play("BuildMode")
		end)
	end
	if build and build.MaterialChanged then
		build.MaterialChanged:Connect(function()
			cues:Play("MaterialChange")
		end)
	end

	---------------------------------------------------------------------------
	-- Chests and supply crates: the world prop opens (Opened goes true)
	---------------------------------------------------------------------------
	local function hookProp(part: Instance)
		if not part:IsA("BasePart") then return end
		part:GetAttributeChangedSignal("Opened"):Connect(function()
			if part:GetAttribute("Opened") == true and CHEST_SPRITES[part:GetAttribute("SpriteId")] then
				cues:Play("ChestOpen", part.Position)
			end
		end)
	end
	local propTag = Constants.Tags and Constants.Tags.Prop or "PR_Prop"
	for _, part in CollectionService:GetTagged(propTag) do
		hookProp(part)
	end
	CollectionService:GetInstanceAddedSignal(propTag):Connect(hookProp)

	---------------------------------------------------------------------------
	-- Movement: slides of every character (own: the bus, others: positional)
	---------------------------------------------------------------------------
	local moveAttr = (Constants.CharAttr and Constants.CharAttr.MoveState) or "MoveState"
	local function hookChar(plr: Player, char: Model)
		char:GetAttributeChangedSignal(moveAttr):Connect(function()
			if char:GetAttribute(moveAttr) ~= "Slide" then return end
			if plr == me then
				cues:Play("Slide")
				return
			end
			local root = char:FindFirstChild("HumanoidRootPart")
			if root then
				cues:Play("Slide", root.Position)
			end
		end)
	end
	local function hookPlayer(plr: Player)
		if plr.Character then
			hookChar(plr, plr.Character)
		end
		plr.CharacterAdded:Connect(function(char)
			hookChar(plr, char)
		end)
	end
	for _, plr in Players:GetPlayers() do
		hookPlayer(plr)
	end
	Players.PlayerAdded:Connect(hookPlayer)
end

return GameEvents