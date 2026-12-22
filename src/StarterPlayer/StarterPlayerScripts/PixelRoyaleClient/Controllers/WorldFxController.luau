-- WorldFxController (Priority 96, ARCHITECTURE section 83): short pixel effects in the world, only for things the camera
-- sees: shield hit, broken and gained (Shield of every Alive player), healed (Humanoid health up by 5 or more in one
-- step), item in use (Using on the character, motes every 0.25 s), loot pickup (a drop removed next to an Alive player)
-- and chest or supply crate opened (Opened turns true). Effects go through PixelFx.PlayWorld, at most 8 new ones per
-- 0.1 s. It also owns UI.StormArrow: the arrow that points an Alive player out of the storm.
-- Spawning (attributes appearing, respawn, match start) never plays an effect; changes within 1 s after Alive turns on
-- or a character is added are ignored.
-- Studio only: BindableEvent PlayerGui.PR_DevClient.WorldFx, Fire(kind) plays one effect at the local character:
-- ShieldHit, ShieldBreak, ShieldGain, Heal, Use, Pickup, Chest.
-- Side effects only in Init / Start, so require is safe in Edit mode.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")

local WorldFxController = {
	Name = "WorldFxController",
	Priority = 96,
}

local QUIET = 1 -- seconds after Alive turns on or a character is added: no effects
local HEALTH_STEP = 5 -- health up by at least this in one step is a heal
local SHIELD_BROKEN = 0.5 -- a drop below this from at least this is a break
local PICKUP_RANGE = 9 -- studs, flat
local PICKUP_WINDOW = 0.1 -- seconds: loot removals are judged in batches of this length
local BATCH_MAX = 6 -- more removals than this in one window play nothing (match end clears all loot)
local FX_LIMIT = 8 -- new effects per FX_WINDOW
local FX_WINDOW = 0.1
local VIEW_MARGIN = 10 -- studs beyond the screen for ViewCull
local USE_INTERVAL = 0.25
local ARROW_STEP = 0.05 -- 20 Hz
local BODY = Vector3.new(0, 1.2, 0) -- sprite middle, above the root (the root is 2 studs above the ground)
local DROP_HEIGHT = Vector3.new(0, 0.8, 0)
local PICKUP_TRAVEL = 0.25 -- seconds for the squares to reach the player

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local C = {
	BlueDark = rgb(31, 92, 196),
	Blue = rgb(71, 168, 255),
	BlueLight = rgb(156, 214, 255),
	GreenDark = rgb(34, 128, 56),
	Green = rgb(75, 214, 90),
	GreenLight = rgb(180, 255, 170),
	Gold = rgb(255, 213, 74),
	GoldLight = rgb(255, 240, 160),
	GoldDark = rgb(196, 140, 26),
	White = rgb(255, 255, 255),
	Grey = rgb(150, 150, 160),
	Black = rgb(0, 0, 0),
}

-- Fixed specs (effect pixels, seconds). Squares only: chunky, 3 or 4 tones, quick start, short tail.
local SPEC = {
	ShieldHit = {
		duration = 0.3, extent = 40, ring = 15,
		bursts = {
			{ t = 0, count = 24, shape = "square", colors = { C.Blue, C.BlueLight, C.White },
				speed = { 16, 20 }, angle = { 0, 360 }, gravity = 0, life = { 0.22, 0.28 }, size = { 2, 2 }, from = "ring", inward = false },
		},
	},
	ShieldBreak = {
		duration = 0.45, extent = 48, ring = 16,
		bursts = {
			{ t = 0, count = 24, shape = "square", colors = { C.Blue, C.BlueLight, C.White },
				speed = { 34, 40 }, angle = { 0, 360 }, gravity = 0, life = { 0.24, 0.3 }, size = { 2, 4 }, from = "ring", inward = false },
			{ t = 0, count = 14, shape = "square", colors = { C.BlueDark, C.Blue, C.BlueLight, C.White },
				speed = { 16, 36 }, angle = { 0, 360 }, gravity = 90, life = { 0.35, 0.45 }, size = { 2, 3 }, from = "center" },
		},
	},
	ShieldGain = {
		duration = 0.5, extent = 40, ring = 17,
		bursts = {
			{ t = 0, count = 12, shape = "square", colors = { C.BlueDark, C.Blue, C.BlueLight },
				speed = { 12, 16 }, angle = { 0, 360 }, gravity = -40, life = { 0.4, 0.5 }, size = { 2, 3 }, from = "ring", inward = true },
			{ t = 0.15, count = 10, shape = "square", colors = { C.Blue, C.BlueLight, C.White },
				speed = { 12, 16 }, angle = { 0, 360 }, gravity = -40, life = { 0.35, 0.45 }, size = { 2, 2 }, from = "ring", inward = true },
		},
	},
	Heal = {
		duration = 0.5, extent = 40,
		bursts = {
			{ t = 0, count = 10, shape = "square", colors = { C.GreenDark, C.Green, C.GreenLight },
				speed = { 16, 28 }, angle = { -35, 35 }, gravity = -16, life = { 0.4, 0.5 }, size = { 2, 3 }, from = "center" },
			{ t = 0.15, count = 8, shape = "square", colors = { C.Green, C.GreenLight, C.White },
				speed = { 14, 24 }, angle = { -45, 45 }, gravity = -16, life = { 0.3, 0.4 }, size = { 2, 2 }, from = "center" },
		},
	},
}

local function chestSpec(rarityColor: Color3)
	return {
		duration = 0.6, extent = 48,
		bursts = {
			{ t = 0, count = 16, shape = "square", colors = { C.Gold, C.GoldLight, rarityColor },
				speed = { 60, 90 }, angle = { -30, 30 }, gravity = 140, life = { 0.5, 0.6 }, size = { 2, 3 }, from = "center" },
			{ t = 0.1, count = 12, shape = "square", colors = { C.GoldDark, C.Gold, C.White },
				speed = { 55, 85 }, angle = { -40, 40 }, gravity = 140, life = { 0.45, 0.55 }, size = { 2, 2 }, from = "center" },
		},
	}
end

local function moteSpec(colors)
	return {
		duration = 0.45, extent = 32, ring = 12,
		bursts = {
			{ t = 0, count = 3, shape = "square", colors = colors,
				speed = { 5, 9 }, angle = { 0, 360 }, gravity = -12, life = { 0.35, 0.45 }, size = { 1, 1 }, from = "ring", inward = false },
		},
	}
end

function WorldFxController:Init(registry)
	self.Registry = registry
	self.Player = Players.LocalPlayer
	local shared = ReplicatedStorage:WaitForChild("PixelRoyale")
	self.Constants = require(shared.Constants)
	self.ItemConfig = require(shared.Config.ItemConfig)
	self.GameConfig = require(shared.Config.GameConfig)
	self.SettingsState = require(shared.SettingsState)
	self.PA = self.Constants.PlayerAttr
	self.SA = self.Constants.StateAttr
	self.CA = self.Constants.CharAttr
	self.Phases = self.Constants.Phases
	self.Records = {}
	self.Drops = {}
	self.HookedProps = setmetatable({}, { __mode = "k" })
	self.Batch = nil
	self.Specs = {}
	self.FxWindowStart = 0
	self.FxCount = 0
	self.WarnedFx = false
	self.StateFolder = nil
	self.Arrow = nil
	self.ArrowAcc = 0

	local okFx, fx = pcall(function()
		return require(script.Parent.Parent.UI.PixelFx)
	end)
	self.PixelFx = if okFx and type(fx) == "table" then fx else nil
	if self.PixelFx == nil then
		warn("[PixelRoyale] WorldFxController: PixelFx missing, world effects off")
	end
	local okVc, vc = pcall(function()
		return require(script.Parent.Parent.ViewCull)
	end)
	self.ViewCull = if okVc and type(vc) == "table" then vc else nil
	if self.ViewCull == nil then
		warn("[PixelRoyale] WorldFxController: ViewCull missing, world effects are not culled")
	end
end

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

-- Real screen ViewCull check. Fails open (shows) when ViewCull is missing or errors.
function WorldFxController:_inView(pos: Vector3, margin: number): boolean
	local vc = self.ViewCull
	if vc == nil then
		return true
	end
	local ok, res = pcall(vc.InView, pos, margin)
	if not ok then
		if not self.WarnedFx then
			self.WarnedFx = true
			warn("[PixelRoyale] WorldFxController: ViewCull.InView failed: " .. tostring(res))
		end
		return true
	end
	return res == true
end

function WorldFxController:_visibleFor(player: Player, pos: Vector3): boolean
	if player == self.Player then
		return true
	end
	return self:_inView(pos, VIEW_MARGIN)
end

function WorldFxController:_root(player: Player): BasePart?
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

-- At most FX_LIMIT new effects per FX_WINDOW (fixed window).
function WorldFxController:_allowFx(): boolean
	local now = os.clock()
	if now - self.FxWindowStart >= FX_WINDOW then
		self.FxWindowStart = now
		self.FxCount = 0
	end
	if self.FxCount >= FX_LIMIT then
		return false
	end
	self.FxCount += 1
	return true
end

function WorldFxController:_fx(pos: Vector3, spec)
	local fx = self.PixelFx
	if fx == nil or not self:_allowFx() then
		return
	end
	local ok, err = pcall(fx.PlayWorld, pos, spec)
	if not ok then
		warn("[PixelRoyale] world effect failed: " .. tostring(err))
	end
end

function WorldFxController:_cachedSpec(key: string, build: () -> any)
	local spec = self.Specs[key]
	if spec == nil then
		spec = build()
		self.Specs[key] = spec
	end
	return spec
end

function WorldFxController:_rarityColor(rarity: any): Color3?
	if type(rarity) ~= "string" then
		return nil
	end
	return self.ItemConfig.RarityColors[rarity]
end

---------------------------------------------------------------------------
-- Shield and health
---------------------------------------------------------------------------

function WorldFxController:_onShield(rec)
	local player = rec.Player
	local new = player:GetAttribute(self.PA.Shield)
	local old = rec.Shield
	rec.Shield = new
	if type(new) ~= "number" or type(old) ~= "number" or new == old then
		return
	end
	if player:GetAttribute(self.PA.Alive) ~= true or os.clock() < rec.QuietUntil then
		return
	end
	local root = self:_root(player)
	if root == nil then
		return
	end
	local pos = root.Position + BODY
	if not self:_visibleFor(player, pos) then
		return
	end
	if new < SHIELD_BROKEN and old >= SHIELD_BROKEN then
		self:_fx(pos, SPEC.ShieldBreak)
	elseif new < old then
		self:_fx(pos, SPEC.ShieldHit)
	else
		self:_fx(pos, SPEC.ShieldGain)
	end
end

function WorldFxController:_onHealth(rec, hp: number)
	local old = rec.Health
	rec.Health = hp
	if old == nil or hp - old < HEALTH_STEP then
		return
	end
	local player = rec.Player
	if player:GetAttribute(self.PA.Alive) ~= true or os.clock() < rec.QuietUntil then
		return
	end
	local root = self:_root(player)
	if root == nil then
		return
	end
	local pos = root.Position + BODY
	if self:_visibleFor(player, pos) then
		self:_fx(pos, SPEC.Heal)
	end
end

---------------------------------------------------------------------------
-- Item in use
---------------------------------------------------------------------------

-- Colours of the motes: green for heals, blue for shields, otherwise the rarity colour of the item.
function WorldFxController:_useSpec(char: Model)
	local itemId = char:GetAttribute(self.CA.EquippedItem)
	local rarity = char:GetAttribute(self.CA.EquippedRarity)
	local def = if type(itemId) == "string" then self.ItemConfig.Get(itemId) else nil
	if def and (def.heal or 0) > 0 then
		return self:_cachedSpec("Use:heal", function()
			return moteSpec({ C.GreenDark, C.Green, C.GreenLight })
		end)
	elseif def and (def.shield or 0) > 0 then
		return self:_cachedSpec("Use:shield", function()
			return moteSpec({ C.BlueDark, C.Blue, C.BlueLight })
		end)
	end
	local base = self:_rarityColor(rarity) or C.Grey
	return self:_cachedSpec("Use:" .. tostring(rarity), function()
		return moteSpec({ base:Lerp(C.Black, 0.35), base, base:Lerp(C.White, 0.5) })
	end)
end

function WorldFxController:_playUseMote(player: Player, char: Model)
	if player:GetAttribute(self.PA.Alive) ~= true then
		return
	end
	local root = self:_root(player)
	if root == nil then
		return
	end
	local pos = root.Position + BODY
	if self:_visibleFor(player, pos) then
		self:_fx(pos, self:_useSpec(char))
	end
end

function WorldFxController:_stopUse(rec)
	rec.UseToken += 1
end

function WorldFxController:_startUse(rec, char: Model)
	rec.UseToken += 1
	local token = rec.UseToken
	task.spawn(function()
		while rec.UseToken == token and char.Parent ~= nil and char:GetAttribute(self.CA.Using) == true do
			self:_playUseMote(rec.Player, char)
			task.wait(USE_INTERVAL)
		end
	end)
end

---------------------------------------------------------------------------
-- Players and characters
---------------------------------------------------------------------------

function WorldFxController:_unbindChar(rec)
	for _, conn in rec.CharConns do
		conn:Disconnect()
	end
	table.clear(rec.CharConns)
	rec.Char = nil
	rec.Health = nil
	rec.UseToken += 1
end

function WorldFxController:_bindChar(rec, char: Model)
	self:_unbindChar(rec)
	rec.Char = char
	rec.QuietUntil = os.clock() + QUIET
	local conns = rec.CharConns
	table.insert(conns, char:GetAttributeChangedSignal(self.CA.Using):Connect(function()
		if char:GetAttribute(self.CA.Using) == true then
			self:_startUse(rec, char)
		else
			self:_stopUse(rec)
		end
	end))
	task.spawn(function()
		local hum = char:WaitForChild("Humanoid", 10)
		if hum == nil or rec.Char ~= char or not hum:IsA("Humanoid") then
			return
		end
		rec.Health = hum.Health
		table.insert(conns, hum.HealthChanged:Connect(function(hp)
			if rec.Char == char then
				self:_onHealth(rec, hp)
			end
		end))
	end)
end

function WorldFxController:_track(player: Player)
	if self.Records[player] ~= nil then
		return
	end
	local rec = {
		Player = player,
		Conns = {},
		CharConns = {},
		Char = nil,
		Shield = player:GetAttribute(self.PA.Shield),
		Health = nil,
		QuietUntil = 0,
		UseToken = 0,
	}
	self.Records[player] = rec
	local conns = rec.Conns
	table.insert(conns, player:GetAttributeChangedSignal(self.PA.Shield):Connect(function()
		self:_onShield(rec)
	end))
	table.insert(conns, player:GetAttributeChangedSignal(self.PA.Alive):Connect(function()
		if player:GetAttribute(self.PA.Alive) == true then
			rec.QuietUntil = os.clock() + QUIET
		end
		rec.Shield = player:GetAttribute(self.PA.Shield)
	end))
	table.insert(conns, player.CharacterAdded:Connect(function(char)
		self:_bindChar(rec, char)
	end))
	table.insert(conns, player.CharacterRemoving:Connect(function()
		self:_unbindChar(rec)
	end))
	if player.Character then
		self:_bindChar(rec, player.Character)
	end
end

function WorldFxController:_untrack(player: Player)
	local rec = self.Records[player]
	if rec == nil then
		return
	end
	for _, conn in rec.Conns do
		conn:Disconnect()
	end
	self:_unbindChar(rec)
	self.Records[player] = nil
end

---------------------------------------------------------------------------
-- Loot pickups: a drop removed next to an Alive player flies its squares to that player
---------------------------------------------------------------------------

function WorldFxController:_dropAdded(inst: Instance)
	local pos
	if inst:IsA("BasePart") then
		pos = inst.Position
	elseif inst:IsA("Model") then
		pos = inst:GetPivot().Position
	else
		return
	end
	self.Drops[inst] = { Pos = pos, Rarity = inst:GetAttribute(self.Constants.LootAttr.Rarity) }
end

-- Nearest Alive player's root position within PICKUP_RANGE of pos (flat), or nil.
function WorldFxController:_nearestAlive(pos: Vector3): Vector3?
	local best, bestD = nil, PICKUP_RANGE
	for _, p in Players:GetPlayers() do
		if p:GetAttribute(self.PA.Alive) == true then
			local root = self:_root(p)
			if root then
				local dx, dz = root.Position.X - pos.X, root.Position.Z - pos.Z
				local d = math.sqrt(dx * dx + dz * dz)
				if d <= bestD then
					best, bestD = root.Position, d
				end
			end
		end
	end
	return best
end

function WorldFxController:_dropRemoved(inst: Instance)
	local rec = self.Drops[inst]
	self.Drops[inst] = nil
	local batch = self.Batch
	if batch == nil then
		batch = { Count = 0, Items = {} }
		self.Batch = batch
		task.delay(PICKUP_WINDOW, function()
			self:_flushBatch(batch)
		end)
	end
	batch.Count += 1
	if rec then
		local target = self:_nearestAlive(rec.Pos)
		if target then
			table.insert(batch.Items, { Pos = rec.Pos, Rarity = rec.Rarity, Target = target })
		end
	end
end

function WorldFxController:_flushBatch(batch)
	if self.Batch == batch then
		self.Batch = nil
	end
	if batch.Count > BATCH_MAX then
		return -- match end or a clear-out: nothing plays
	end
	for _, item in batch.Items do
		self:_playPickup(item.Pos, item.Rarity, item.Target)
	end
end

function WorldFxController:_playPickup(dropPos: Vector3, rarity: any, target: Vector3)
	if not self:_inView(dropPos, VIEW_MARGIN) then
		return
	end
	local color = self:_rarityColor(rarity) or C.White
	local dx, dz = target.X - dropPos.X, target.Z - dropPos.Z
	local ps = self.GameConfig.PixelSize or 0.2
	local dpx = math.sqrt(dx * dx + dz * dz) / ps
	local speed = dpx / PICKUP_TRAVEL
	-- Screen: angle 0 = up (world -Z), 90 = right (world +X).
	local angle = math.deg(math.atan2(dx, -dz))
	local spec = {
		duration = PICKUP_TRAVEL,
		extent = math.clamp(math.ceil(dpx * 2) + 10, 40, 120),
		bursts = {
			{ t = 0, count = 6, shape = "square", colors = { color, color:Lerp(C.White, 0.5) },
				speed = { speed * 0.95, speed * 1.05 }, angle = { angle - 12, angle + 12 }, gravity = 0,
				life = { PICKUP_TRAVEL, PICKUP_TRAVEL + 0.02 }, size = { 1, 2 }, from = "center" },
		},
	}
	self:_fx(dropPos + DROP_HEIGHT, spec)
end

---------------------------------------------------------------------------
-- Chests and supply crates
---------------------------------------------------------------------------

function WorldFxController:_playChest(pos: Vector3, rarity: any)
	if not self:_inView(pos, VIEW_MARGIN) then
		return
	end
	local color = self:_rarityColor(rarity) or self.ItemConfig.RarityColors.Epic or C.White
	local key = "Chest:" .. tostring(rarity)
	self:_fx(pos, self:_cachedSpec(key, function()
		return chestSpec(color)
	end))
end

function WorldFxController:_hookProp(part: Instance)
	if not part:IsA("BasePart") or self.HookedProps[part] then
		return -- a prop that streams out and in again can be the same instance: one listener is enough
	end
	self.HookedProps[part] = true
	part:GetAttributeChangedSignal(self.Constants.PropAttr.Opened):Connect(function()
		if part:GetAttribute(self.Constants.PropAttr.Opened) == true then
			self:_playChest(part.Position + Vector3.new(0, 1.5, 0), part:GetAttribute("Rarity"))
		end
	end)
end

---------------------------------------------------------------------------
-- Storm arrow
---------------------------------------------------------------------------

function WorldFxController:_state(): Instance?
	local state = self.StateFolder
	if state == nil or state.Parent == nil then
		local pr = ReplicatedStorage:FindFirstChild("PixelRoyale")
		state = pr and pr:FindFirstChild("State")
		self.StateFolder = state
	end
	return state
end

-- The present storm circle, same formula as StormController. Returns (centre Vector3, radius) or nil when inactive.
function WorldFxController:_readCircle(now: number)
	local state = self:_state()
	if state == nil then
		return nil
	end
	local phase = state:GetAttribute(self.SA.StormPhase)
	if type(phase) ~= "number" or phase <= 0 then
		return nil
	end
	local s0 = state:GetAttribute(self.SA.StormShrinkStart) or 0
	local s1 = state:GetAttribute(self.SA.StormShrinkEnd) or 0
	local a = 0
	if s1 > s0 then
		a = math.clamp((now - s0) / (s1 - s0), 0, 1)
	end
	local c0x = state:GetAttribute(self.SA.StormCenterX) or 0
	local c0z = state:GetAttribute(self.SA.StormCenterZ) or 0
	local r0 = state:GetAttribute(self.SA.StormRadius) or 0
	local c1x = state:GetAttribute(self.SA.StormTargetX) or c0x
	local c1z = state:GetAttribute(self.SA.StormTargetZ) or c0z
	local r1 = state:GetAttribute(self.SA.StormTargetRadius) or r0
	local cx = c0x + (c1x - c0x) * a
	local cz = c0z + (c1z - c0z) * a
	local r = r0 + (r1 - r0) * a
	return Vector3.new(cx, 0, cz), r
end

function WorldFxController:_updateArrow()
	local arrow = self.Arrow
	if arrow == nil then
		return
	end
	local player = self.Player
	local state = self:_state()
	local root = self:_root(player)
	if state == nil or root == nil or player:GetAttribute(self.PA.Alive) ~= true
		or self.SettingsState.IsMenuOpen() or state:GetAttribute(self.SA.Phase) ~= self.Phases.InProgress then
		arrow:Set(false)
		return
	end
	local phase = state:GetAttribute(self.SA.StormPhase)
	local tx = state:GetAttribute(self.SA.StormTargetX)
	local tz = state:GetAttribute(self.SA.StormTargetZ)
	local tr = state:GetAttribute(self.SA.StormTargetRadius)
	if type(phase) ~= "number" or phase < 1 or type(tx) ~= "number" or type(tz) ~= "number" or type(tr) ~= "number" then
		arrow:Set(false)
		return
	end
	local p = root.Position
	local ex, ez = tx - p.X, tz - p.Z
	local dist = math.sqrt(ex * ex + ez * ez)
	if dist <= tr then
		arrow:Set(false) -- inside the target circle
		return
	end
	local cam = workspace.CurrentCamera
	if cam == nil then
		arrow:Set(false)
		return
	end
	local screen = cam:WorldToViewportPoint(p)
	if screen.Z <= 0 then
		arrow:Set(false)
		return
	end
	local red = false
	local cc, cr = self:_readCircle(workspace:GetServerTimeNow())
	if cc and cr then
		local qx, qz = p.X - cc.X, p.Z - cc.Z
		red = math.sqrt(qx * qx + qz * qz) > cr
	end
	-- Screen direction: world +X is right, world +Z is down (the camera looks from +Z).
	arrow:Set(true, screen.X, screen.Y, ex / dist, ez / dist, dist - tr, red)
end

function WorldFxController:_heartbeat(dt: number)
	self.ArrowAcc += dt
	if self.ArrowAcc < ARROW_STEP then
		return
	end
	self.ArrowAcc = 0
	self:_updateArrow()
end

---------------------------------------------------------------------------
-- Studio test hook
---------------------------------------------------------------------------

function WorldFxController:_devPlay(kind: any)
	local root = self:_root(self.Player)
	if root == nil then
		return
	end
	local p = root.Position
	local body = p + BODY
	if kind == "ShieldHit" then
		self:_fx(body, SPEC.ShieldHit)
	elseif kind == "ShieldBreak" then
		self:_fx(body, SPEC.ShieldBreak)
	elseif kind == "ShieldGain" then
		self:_fx(body, SPEC.ShieldGain)
	elseif kind == "Heal" then
		self:_fx(body, SPEC.Heal)
	elseif kind == "Use" then
		local char = self.Player.Character
		if char then
			self:_fx(body, self:_useSpec(char))
		end
	elseif kind == "Pickup" then
		self:_playPickup(p + Vector3.new(4, 0, 0), "Rare", p)
	elseif kind == "Chest" then
		self:_playChest(p + Vector3.new(4, 0, 0), "Epic")
	end
end

function WorldFxController:_bindDev()
	if not RunService:IsStudio() then
		return
	end
	local pg = self.Player:FindFirstChildOfClass("PlayerGui") or self.Player:WaitForChild("PlayerGui", 10)
	if pg == nil then
		return
	end
	local dev = pg:FindFirstChild("PR_DevClient")
	if dev == nil then
		dev = Instance.new("Folder")
		dev.Name = "PR_DevClient"
		dev.Parent = pg
	end
	local old = dev:FindFirstChild("WorldFx")
	if old then
		old:Destroy()
	end
	local event = Instance.new("BindableEvent")
	event.Name = "WorldFx"
	event.Event:Connect(function(kind)
		self:_devPlay(kind)
	end)
	event.Parent = dev
end

---------------------------------------------------------------------------
-- Start
---------------------------------------------------------------------------

function WorldFxController:Start()
	local lootTag = self.Constants.Tags.Loot
	local propTag = self.Constants.Tags.Prop

	for _, p in Players:GetPlayers() do
		self:_track(p)
	end
	Players.PlayerAdded:Connect(function(p)
		self:_track(p)
	end)
	Players.PlayerRemoving:Connect(function(p)
		self:_untrack(p)
	end)

	for _, inst in CollectionService:GetTagged(lootTag) do
		self:_dropAdded(inst)
	end
	CollectionService:GetInstanceAddedSignal(lootTag):Connect(function(inst)
		self:_dropAdded(inst)
	end)
	CollectionService:GetInstanceRemovedSignal(lootTag):Connect(function(inst)
		self:_dropRemoved(inst)
	end)

	for _, inst in CollectionService:GetTagged(propTag) do
		self:_hookProp(inst)
	end
	CollectionService:GetInstanceAddedSignal(propTag):Connect(function(inst)
		self:_hookProp(inst)
	end)

	local playerGui = self.Player:WaitForChild("PlayerGui")
	local okArrow, StormArrow = pcall(function()
		return require(script.Parent.Parent.UI.StormArrow)
	end)
	if okArrow and type(StormArrow) == "table" then
		local okNew, arrow = pcall(StormArrow.new, playerGui)
		if okNew then
			self.Arrow = arrow
		else
			warn("[PixelRoyale] StormArrow failed: " .. tostring(arrow))
		end
	else
		warn("[PixelRoyale] StormArrow missing: " .. tostring(StormArrow))
	end

	RunService.Heartbeat:Connect(function(dt)
		self:_heartbeat(dt)
	end)
	self:_bindDev()
end

return WorldFxController
