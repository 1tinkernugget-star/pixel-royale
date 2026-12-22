-- CombatService (server, Priority 80): RequestFire / RequestAim, hitscan weapons, bursts and melee.
-- Contract: ARCHITECTURE.md sections 13, 15, 16. Every shot is decided here; clients only request.
local StatBus = require(script.Parent.Parent:WaitForChild('StatBus'))
local FxCast = require(script.Parent.Parent:WaitForChild('FxCast'))
local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local CollectionService = game:GetService('CollectionService')

local CombatService = {
    Name = 'CombatService',
    Priority = 80,
}

-- Fraction of the range at which damage falloff starts (also: minimum damage factor at full range).
local MIN_FALLOFF = 0.6
-- Server accepts a shot no sooner than this fraction of the weapon's fire interval (10 % tolerance).
local FIRE_TOLERANCE = 0.9

-- ItemConfig is required lazily: another agent writes it.
local itemConfig = nil
local function getConfig()
    if itemConfig == nil then
        local shared = ReplicatedStorage:WaitForChild('PixelRoyale', 10)
        itemConfig = require(shared.Config.ItemConfig)
    end
    return itemConfig
end

local function isPlayer(value: any): boolean
    return typeof(value) == 'Instance' and value:IsA('Player')
end

local function isFinite(n: any): boolean
    return type(n) == 'number' and n == n and n > -math.huge and n < math.huge
end

-- Rounds to 0.1 studs so broadcast payloads stay small.
local function roundV(v: Vector3): Vector3
    return Vector3.new(math.round(v.X * 10) / 10, math.round(v.Y * 10) / 10, math.round(v.Z * 10) / 10)
end

-- AimAngle convention (section 14): 0 = +X, 90 = -Z (screen-up).
local function aimAngleOf(v: Vector3): number
    return math.deg(math.atan2(-v.Z, v.X)) % 360
end

local function angleDiff(a: number, b: number): number
    local d = math.abs(a - b) % 360
    if d > 180 then
        d = 360 - d
    end
    return d
end

-- Damage = base x RarityDamageMult x falloff (100 % up to FalloffStart of range, linear to 60 % at full range).
local function computeDamage(base: number, rarity: string, distance: number, range: number): number
    local cfg = getConfig()
    local mult = (cfg.RarityDamageMult and cfg.RarityDamageMult[rarity]) or 1
    local falloff = 1
    if range > 0 then
        local start = cfg.FalloffStart or 0.6
        local t = distance / range
        local a = math.clamp((t - start) / math.max(1e-6, 1 - start), 0, 1)
        falloff = 1 - (1 - MIN_FALLOFF) * a
    end
    local raw = base * mult * falloff
    return math.floor(raw * 10 + 0.5) / 10
end

-- Phase 4 building / harvesting. BuildConfig is optional (BUILD-DATA writes it): contract defaults otherwise.
local HARVEST_TAG = 'PR_Harvestable'
local ATTR_RESOURCE_HP = 'ResourceHP'
local ATTR_RESOURCE = 'ResourceType'
local ATTR_DESTROYED = 'Destroyed'
local ATTR_SPRITE = 'SpriteId'
local ATTR_MATERIAL = 'Material'
local DEFAULT_WALL_DAMAGE = 50
local DEFAULT_HARVEST_DAMAGE = 50
local DEFAULT_HARVEST_YIELD = {
    Tree = { 'Wood', 8 },
    PineTree = { 'Wood', 8 },
    Crate = { 'Wood', 12 },
    Rock = { 'Brick', 7 },
    MetalScrap = { 'Metal', 6 },
}

local buildConfig = nil
local function getBuildConfig(): any
    if buildConfig == nil then
        local ok, cfg = pcall(function()
            return require(ReplicatedStorage:WaitForChild('PixelRoyale', 10).Config.BuildConfig)
        end)
        if ok and type(cfg) == 'table' then
            buildConfig = cfg
        else
            return nil
        end
    end
    return buildConfig
end

function CombatService:Init(registry)
    self.Registry = registry
    local shared = ReplicatedStorage:WaitForChild('PixelRoyale', 10)
    self.Constants = require(shared.Constants)
    self.Net = require(shared.Net)
    self.RateLimiter = require(shared.Util.RateLimiter)
    self.Validate = require(shared.Util.Validate)
    self.PA = self.Constants.PlayerAttr
    self.SA = self.Constants.StateAttr
    self.CA = self.Constants.CharAttr
    self.Phases = self.Constants.Phases
    self.Modes = self.Constants.Modes
    self.Rng = Random.new()
    self.LastFire = {}
    self.Token = {}
    self.FireLimiter = self.RateLimiter.new(25, 25)
    self.AimLimiter = self.RateLimiter.new(15, 15)
end

function CombatService:_inventory()
    return self.Registry.InventoryService
end

-- AntiCheatService.CanAct (absent service = allowed).
function CombatService:_canAct(player: Player): boolean
    local ac = self.Registry and self.Registry.AntiCheatService
    if ac == nil or type(ac.CanAct) ~= 'function' then
        return true
    end
    return ac:CanAct(player) ~= false
end

function CombatService:_stateFolder()
    local shared = ReplicatedStorage:FindFirstChild('PixelRoyale')
    return shared and shared:FindFirstChild('State')
end

function CombatService:_mode()
    local state = self:_stateFolder()
    return state and state:GetAttribute(self.SA.Mode)
end

-- True when `target` can be shot by `shooter`: alive, not the shooter, and not a team-mate (team-mates only shielded in a team mode).
function CombatService:_isEnemy(shooter: Player, target: Player): boolean
    if target == shooter then
        return false
    end
    if target:GetAttribute(self.PA.Alive) ~= true then
        return false
    end
    local myTeam = shooter:GetAttribute(self.PA.TeamId)
    local theirTeam = target:GetAttribute(self.PA.TeamId)
    if type(myTeam) == 'number' and myTeam > 0 and self:_mode() ~= self.Modes.Solo and myTeam == theirTeam then
        return false
    end
    return true
end

-- Shooter may fire: alive, phase InProgress, a living character with a root part.
function CombatService:_canFire(player: Player): boolean
    if player:GetAttribute(self.PA.Alive) ~= true then
        return false
    end
    local state = self:_stateFolder()
    if not state or state:GetAttribute(self.SA.Phase) ~= self.Phases.InProgress then
        return false
    end
    local character = player.Character
    local humanoid = character and character:FindFirstChildOfClass('Humanoid')
    if not humanoid or humanoid.Health <= 0 then
        return false
    end
    local hrp = character:FindFirstChild('HumanoidRootPart')
    if hrp == nil then
        return false
    end
    -- No shot from inside a wall (only possible through a bug or a cheat).
    return not self:_insideWall(hrp.Position)
end

-- True when a point lies inside a BuildService wall.
function CombatService:_insideWall(pos: Vector3): boolean
    local folder = workspace:FindFirstChild('Walls')
    if not folder then
        return false
    end
    local overlap = OverlapParams.new()
    overlap.FilterType = Enum.RaycastFilterType.Include
    overlap.FilterDescendantsInstances = { folder }
    return #workspace:GetPartBoundsInBox(CFrame.new(pos), Vector3.new(0.2, 0.2, 0.2), overlap) > 0
end

-- True when a wall stands on the straight line between two points (ray against the Walls folder only).
function CombatService:_wallBetween(from: Vector3, to: Vector3): boolean
    local folder = workspace:FindFirstChild('Walls')
    if not folder then
        return false
    end
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Include
    params.FilterDescendantsInstances = { folder }
    return workspace:Raycast(from, to - from, params) ~= nil
end

-- Walks up from a hit part to the character Model of a player.
function CombatService:_playerForPart(part: Instance): Player?
    local node: Instance? = part
    while node and node ~= workspace do
        if node:IsA('Model') then
            local p = Players:GetPlayerFromCharacter(node)
            if p then
                return p
            end
        end
        node = node.Parent
    end
    return nil
end

-- Training dummy (tests only): a Model tagged PR_TargetDummy with a Humanoid that is not a player character.
function CombatService:_dummyForPart(part: Instance): Model?
    local node: Instance? = part
    while node and node ~= workspace do
        if node:IsA('Model') and CollectionService:HasTag(node, 'PR_TargetDummy') then
            if node:FindFirstChildOfClass('Humanoid') and not Players:GetPlayerFromCharacter(node) then
                return node
            end
            return nil
        end
        node = node.Parent
    end
    return nil
end

-- Damage a training dummy through Humanoid:TakeDamage; Hit goes to the shooter.
function CombatService:_applyDummyHit(shooter: Player, model: Model, baseDamage: number, rarity: string, hitPos: Vector3, distance: number, range: number)
    local humanoid = model:FindFirstChildOfClass('Humanoid')
    if not humanoid or humanoid.Health <= 0 then
        return
    end
    local amount = computeDamage(baseDamage, rarity, distance, range)
    if amount <= 0 then
        return
    end
    humanoid:TakeDamage(amount)
    self.Net.Event('DamageFx'):FireClient(shooter, 'Hit', {
        pos = roundV(hitPos),
        amount = amount,
        shield = false,
        eliminated = humanoid.Health <= 0,
    })
end

-- Raycast filter: shooter, loot, client FX, and every character that is not an enemy (team-mates and dead bodies do not block shots).
function CombatService:_rayParams(player: Player): RaycastParams
    local exclude = {}
    if player.Character then
        table.insert(exclude, player.Character)
    end
    local loot = workspace:FindFirstChild('LootDrops')
    if loot then
        table.insert(exclude, loot)
    end
    local fx = workspace:FindFirstChild('PR_ClientFX')
    if fx then
        table.insert(exclude, fx)
    end
    for _, other in Players:GetPlayers() do
        if other ~= player and other.Character and not self:_isEnemy(player, other) then
            table.insert(exclude, other.Character)
        end
    end
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = exclude
    params.RespectCanCollide = true
    return params
end

-- Applies one hit: damage through PlayerService, then Hit to the shooter and Hurt to the victim.
function CombatService:_applyHit(shooter: Player, target: Player, baseDamage: number, rarity: string, origin: Vector3, hitPos: Vector3, distance: number, range: number)
    local amount = computeDamage(baseDamage, rarity, distance, range)
    if amount <= 0 then
        return
    end
    local playerService = self.Registry.PlayerService
    if not playerService then
        return
    end
    local shieldBefore = target:GetAttribute(self.PA.Shield)
    local hadShield = type(shieldBefore) == 'number' and shieldBefore > 0
    local character = target.Character
    local humanoid = character and character:FindFirstChildOfClass('Humanoid')
    playerService:ApplyDamage(target, amount, shooter)
    StatBus.Report(shooter, 'Damage', math.floor(amount + 0.5))
    local eliminated = humanoid ~= nil and humanoid.Health <= 0
    local DamageFx = self.Net.Event('DamageFx')
    DamageFx:FireClient(shooter, 'Hit', {
        pos = roundV(hitPos),
        amount = amount,
        shield = hadShield,
        eliminated = eliminated,
    })
    DamageFx:FireClient(target, 'Hurt', { amount = amount, fromPos = roundV(origin) })
end

-- One hitscan weapon shot: each pellet is a raycast with its own spread offset.
function CombatService:_fireWeapon(player: Player, itemId: string, def: any, rarity: string, origin: Vector3, dir: Vector3)
    local params = self:_rayParams(player)
    local pellets = def.pellets or 1
    local spread = def.spread or 0
    local ends = {}
    local hits = {}
    for _ = 1, pellets do
        local offset = (self.Rng:NextNumber() - 0.5) * spread
        local pelletDir = CFrame.Angles(0, math.rad(offset), 0):VectorToWorldSpace(dir)
        local range = def.range
        local endPos = origin + pelletDir * range
        local hitFlag = false
        local result = workspace:Raycast(origin, pelletDir * range, params)
        if result then
            endPos = result.Position
            local target = self:_playerForPart(result.Instance)
            if target and self:_isEnemy(player, target) then
                hitFlag = true
                self:_applyHit(player, target, def.damage, rarity, origin, endPos, (endPos - origin).Magnitude, range)
            elseif not target then
                local dummy = self:_dummyForPart(result.Instance)
                if dummy then
                    hitFlag = true
                    self:_applyDummyHit(player, dummy, def.damage, rarity, endPos, (endPos - origin).Magnitude, range)
                elseif self:_isWall(result.Instance) then
                    self:_hitWall(player, result.Instance :: BasePart, computeDamage(def.damage, rarity, (endPos - origin).Magnitude, range), endPos)
                end
            end
        end
        table.insert(ends, roundV(endPos))
        table.insert(hits, hitFlag)
    end
    FxCast.Near(self.Net.Unreliable('CombatFx'), 'Shot', {
        userId = player.UserId,
        itemId = itemId,
        rarity = rarity,
        origin = roundV(origin),
        ends = ends,
        hitPlayer = hits,
    }, origin, ends[1])
end

-- BuildService when it exists (tolerates nil: walls simply do not exist without it).
function CombatService:_buildService(): any
    local bs = self.Registry and self.Registry.BuildService
    if type(bs) == 'table' and type(bs.IsWall) == 'function' and type(bs.DamageWall) == 'function' then
        return bs
    end
    return nil
end

function CombatService:_isWall(part: Instance): boolean
    local bs = self:_buildService()
    if not bs or not part:IsA('BasePart') then
        return false
    end
    local ok, result = pcall(function()
        return bs:IsWall(part)
    end)
    return ok and result == true
end

-- A live harvestable prop (tagged PR_Harvestable, not Destroyed, ResourceHP > 0).
function CombatService:_isHarvestable(part: Instance): boolean
    return part:IsA('BasePart')
        and CollectionService:HasTag(part, HARVEST_TAG)
        and part:GetAttribute(ATTR_DESTROYED) ~= true
        and (part:GetAttribute(ATTR_RESOURCE_HP) or 0) > 0
end

-- Damages a wall through BuildService and broadcasts WallHit.
function CombatService:_hitWall(shooter: Player, part: BasePart, damage: number, pos: Vector3)
    local bs = self:_buildService()
    if not bs then
        return
    end
    local ok, err = pcall(function()
        bs:DamageWall(part, damage, shooter)
    end)
    if not ok then
        warn('[PixelRoyale] CombatService: DamageWall failed: ' .. tostring(err))
    end
    FxCast.Near(self.Net.Unreliable('CombatFx'), 'WallHit', {
        pos = roundV(pos),
        material = part:GetAttribute(ATTR_MATERIAL) or 'Wood',
    }, pos)
end

-- One pickaxe hit on a harvestable prop: ResourceHP down, material to the player, Harvest / PropBreak FX.
function CombatService:_harvest(player: Player, part: BasePart, pos: Vector3)
    local cfg = getBuildConfig()
    local harvestDamage = (cfg and type(cfg.HarvestDamage) == 'number' and cfg.HarvestDamage) or DEFAULT_HARVEST_DAMAGE
    local yields = (cfg and type(cfg.HarvestYield) == 'table' and cfg.HarvestYield) or DEFAULT_HARVEST_YIELD
    local yieldSpec = yields[part:GetAttribute(ATTR_SPRITE)]
    local material = (yieldSpec and yieldSpec[1]) or part:GetAttribute(ATTR_RESOURCE) or 'Wood'
    local amount = (yieldSpec and yieldSpec[2]) or 0

    local hp = math.max(0, (part:GetAttribute(ATTR_RESOURCE_HP) or 0) - harvestDamage)
    part:SetAttribute(ATTR_RESOURCE_HP, hp)

    local added = 0
    local inv = self:_inventory()
    if inv and amount > 0 and type(inv.AddMaterial) == 'function' then
        added = inv:AddMaterial(player, material, amount)
    end
    if type(added) == 'number' and added > 0 then
        StatBus.Report(player, 'Harvested', added)
        StatBus.Report(player, material, added) -- 'Wood' | 'Brick' | 'Metal'
    end
    local fxPos = roundV(pos)
    self.Net.Event('DamageFx'):FireClient(player, 'Harvest', { pos = fxPos, resource = material, amount = added })
    FxCast.Near(self.Net.Unreliable('CombatFx'), 'Harvest', { part = part, pos = fxPos, resource = material }, pos)

    if hp <= 0 then
        part:SetAttribute(ATTR_DESTROYED, true)
        part.CanCollide = false
        part.CanQuery = false
        FxCast.Near(self.Net.Unreliable('CombatFx'), 'PropBreak', { part = part, pos = fxPos }, pos)
    end
end

-- Nearest wall or harvestable inside the pickaxe range and arc. The aim ray is checked first, then a bounds query.
function CombatService:_findBlockTarget(player: Player, origin: Vector3, dir: Vector3, def: any): BasePart?
    local angle = aimAngleOf(dir)
    local range = def.range
    local half = def.arc / 2
    local best: BasePart? = nil
    local bestDist = math.huge
    local function consider(part: BasePart)
        if not (self:_isWall(part) or self:_isHarvestable(part)) then
            return
        end
        local v = Vector3.new(part.Position.X - origin.X, 0, part.Position.Z - origin.Z)
        local d = v.Magnitude
        if d <= range and d < bestDist and angleDiff(aimAngleOf(v), angle) <= half then
            best = part
            bestDist = d
        end
    end

    local rayParams = self:_rayParams(player)
    local ray = workspace:Raycast(origin, dir * range, rayParams)
    if ray and ray.Instance:IsA('BasePart') then
        consider(ray.Instance)
    end

    local overlap = OverlapParams.new()
    overlap.FilterType = rayParams.FilterType
    overlap.FilterDescendantsInstances = rayParams.FilterDescendantsInstances
    overlap.RespectCanCollide = false
    for _, part in workspace:GetPartBoundsInRadius(origin, range, overlap) do
        consider(part)
    end
    return best
end

-- Pickaxe: nearest enemy inside range and within +-arc/2 of the aim direction.
function CombatService:_melee(player: Player, def: any, rarity: string, origin: Vector3, dir: Vector3)
    local angle = aimAngleOf(dir)
    local best = nil
    local bestDist = math.huge
    local bestPos = origin
    for _, other in Players:GetPlayers() do
        if self:_isEnemy(player, other) then
            local character = other.Character
            local hrp = character and character:FindFirstChild('HumanoidRootPart')
            if hrp and not self:_wallBetween(origin, hrp.Position) then
                local v = Vector3.new(hrp.Position.X - origin.X, 0, hrp.Position.Z - origin.Z)
                local d = v.Magnitude
                if d <= def.range and d < bestDist and angleDiff(aimAngleOf(v), angle) <= def.arc / 2 then
                    best = other
                    bestDist = d
                    bestPos = hrp.Position
                end
            end
        end
    end
    local bestDummy = nil
    for _, model in CollectionService:GetTagged('PR_TargetDummy') do
        local hum = model:IsA('Model') and model:FindFirstChildOfClass('Humanoid')
        local hrp = model:IsA('Model') and model:FindFirstChild('HumanoidRootPart')
        if hum and hum.Health > 0 and hrp and hrp:IsA('BasePart') and not self:_wallBetween(origin, hrp.Position) then
            local v = Vector3.new(hrp.Position.X - origin.X, 0, hrp.Position.Z - origin.Z)
            local d = v.Magnitude
            if d <= def.range and d < bestDist and angleDiff(aimAngleOf(v), angle) <= def.arc / 2 then
                best = nil
                bestDummy = model
                bestDist = d
                bestPos = hrp.Position
            end
        end
    end
    FxCast.Near(self.Net.Unreliable('CombatFx'), 'Melee', {
        userId = player.UserId,
        origin = roundV(origin),
        angle = math.round(angle) % 360,
    }, origin)
    if best then
        self:_applyHit(player, best, def.damage, rarity, origin, bestPos, 0, def.range)
    elseif bestDummy then
        self:_applyDummyHit(player, bestDummy, def.damage, rarity, bestPos, 0, def.range)
    else
        -- No enemy in the arc: the pickaxe may hit a wall or a harvestable prop.
        local block = self:_findBlockTarget(player, origin, dir, def)
        if block then
            if self:_isWall(block) then
                local cfg = getBuildConfig()
                local wallDamage = (cfg and type(cfg.PickaxeWallDamage) == 'number' and cfg.PickaxeWallDamage) or DEFAULT_WALL_DAMAGE
                self:_hitWall(player, block, wallDamage, block.Position)
            else
                self:_harvest(player, block, block.Position)
            end
        end
    end
end

-- Fires one shot with the item currently equipped in `slot`. Spends one round of the magazine.
function CombatService:_shoot(player: Player, itemId: string, slot: number, dir: Vector3): boolean
    if not self:_canFire(player) then
        return false
    end
    local inv = self:_inventory()
    if not inv then
        return false
    end
    local equipped, equippedSlot = inv:GetEquipped(player)
    if not equipped or equippedSlot ~= slot or equipped.itemId ~= itemId then
        return false
    end
    local def = getConfig().Items[itemId]
    if not def then
        return false
    end
    local character = player.Character
    local hrp = character and character:FindFirstChild('HumanoidRootPart')
    if not hrp then
        return false
    end
    local origin = hrp.Position
    local rarity = equipped.rarity or 'Common'
    if def.kind == 'Melee' then
        self:_melee(player, def, rarity, origin, dir)
        return true
    end
    if def.kind ~= 'Weapon' then
        return false
    end
    local mag = equipped.mag or 0
    if mag <= 0 or inv:IsReloading(player) then
        return false
    end
    inv:SetMag(player, slot, mag - 1)
    self:_fireWeapon(player, itemId, def, rarity, origin, dir)
    return true
end

-- RequestFire(dir, seq): dir is flattened (Y = 0) and normalised on the server.
function CombatService:_onFire(player: any, dir: any, seq: any)
    if not isPlayer(player) then
        return
    end
    if typeof(dir) ~= 'Vector3' or not self.Validate.number(seq, 0) then
        return
    end
    if not isFinite(dir.X) or not isFinite(dir.Z) then
        return
    end
    local flat = Vector3.new(dir.X, 0, dir.Z)
    if not (flat.Magnitude > 1e-3) then
        return
    end
    if not self.FireLimiter:Check(player) then
        return
    end
    if not self:_canAct(player) then
        return
    end
    if not self:_canFire(player) then
        return
    end
    local inv = self:_inventory()
    if not inv or inv:IsReloading(player) then
        return
    end
    local equipped, slot = inv:GetEquipped(player)
    if not equipped then
        return
    end
    local def = getConfig().Items[equipped.itemId]
    if not def or def.kind == 'Consumable' or def.kind == 'Ammo' then
        return
    end
    local now = os.clock()
    local last = self.LastFire[player]
    if last and now - last < (1 / def.fireRate) * FIRE_TOLERANCE then
        return
    end
    if def.kind == 'Weapon' and (equipped.mag or 0) <= 0 then
        return
    end
    local itemId = equipped.itemId
    local unit = flat.Unit
    -- Only a shot that actually fires counts: a dry click must not delay the next shot.
    if not self:_shoot(player, itemId, slot, unit) then
        return
    end
    self.LastFire[player] = now
    inv:CancelUse(player)

    local token = (self.Token[player] or 0) + 1
    self.Token[player] = token
    if def.kind == 'Weapon' and def.burst and def.burst > 1 then
        for i = 1, def.burst - 1 do
            task.delay(i * (def.burstInterval or 0.07), function()
                if self.Token[player] ~= token then
                    return
                end
                self:_shoot(player, itemId, slot, unit)
            end)
        end
    end
end

-- RequestAim(angle): integer degrees on the character as AimAngle.
function CombatService:_onAim(player: any, angle: any)
    if not isPlayer(player) then
        return
    end
    if not isFinite(angle) then
        return
    end
    if not self.AimLimiter:Check(player) then
        return
    end
    local character = player.Character
    if character then
        character:SetAttribute(self.CA.AimAngle, math.round(angle) % 360)
    end
end

function CombatService:Start()
    local Net = self.Net
    Net.Event('RequestFire').OnServerEvent:Connect(function(player, dir, seq)
        self:_onFire(player, dir, seq)
    end)
    Net.Unreliable('RequestAim').OnServerEvent:Connect(function(player, angle)
        self:_onAim(player, angle)
    end)
    Players.PlayerRemoving:Connect(function(player)
        self.LastFire[player] = nil
        self.Token[player] = nil
        self.FireLimiter:Remove(player)
        self.AimLimiter:Remove(player)
    end)
end

return CombatService
