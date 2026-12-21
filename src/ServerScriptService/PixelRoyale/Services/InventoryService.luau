-- InventoryService (server, Priority 60): per-player in-match inventory, equip, use, drop and reload.
-- Contract: ARCHITECTURE.md sections 13, 15 and 16. State lives in memory and is reset every match.
local StatBus = require(script.Parent.Parent:WaitForChild('StatBus'))
local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')

local InventoryService = {
    Name = 'InventoryService',
    Priority = 60,
}

local FIRST_ITEM_SLOT = 2

-- Building materials (Phase 4). Walls are paid with these; harvesting adds them.
local MATERIALS = { 'Wood', 'Brick', 'Metal' }
local DEFAULT_MATERIAL_CAP = 999

local function isMaterial(material: any): boolean
    return typeof(material) == 'string' and table.find(MATERIALS, material) ~= nil
end

local function newMaterials()
    local out = {}
    for _, mat in MATERIALS do
        out[mat] = 0
    end
    return out
end

-- BuildConfig is optional here (BUILD-DATA writes it); falls back to the contract default.
local function materialCap(): number
    local ok, build = pcall(function()
        return require(ReplicatedStorage:WaitForChild('PixelRoyale', 10).Config.BuildConfig)
    end)
    if ok and type(build) == 'table' and type(build.MaterialCap) == 'number' then
        return build.MaterialCap
    end
    return DEFAULT_MATERIAL_CAP
end

-- ItemConfig is required lazily: another agent writes it.
local itemConfig = nil
local function getConfig()
    if itemConfig == nil then
        local shared = ReplicatedStorage:WaitForChild('PixelRoyale', 10)
        itemConfig = require(shared.Config.ItemConfig)
    end
    return itemConfig
end

local function slotCount(): number
    return getConfig().SlotCount or 6
end

local function ammoTypes()
    return getConfig().AmmoTypes
end

local function defOf(itemId: any)
    if typeof(itemId) ~= 'string' then
        return nil
    end
    return getConfig().Items[itemId]
end

-- Copy of a spec holding only the contract fields.
local function copySpec(spec: any)
    if typeof(spec) ~= 'table' then
        return nil
    end
    local out = { itemId = spec.itemId, rarity = spec.rarity or 'Common' }
    if spec.count ~= nil then
        out.count = spec.count
    end
    if spec.mag ~= nil then
        out.mag = spec.mag
    end
    return out
end

local function isItemSpec(spec: any): boolean
    return typeof(spec) == 'table' and defOf(spec.itemId) ~= nil
end

-- Slot entry built from a spec: weapons carry mag, consumables carry count.
local function makeSlotSpec(spec: any, def: any)
    local out = { itemId = spec.itemId, rarity = spec.rarity or 'Common' }
    if def.kind == 'Weapon' then
        local mag = spec.mag
        if type(mag) ~= 'number' then
            mag = def.mag
        end
        out.mag = math.clamp(math.floor(mag), 0, def.mag)
    else
        local count = spec.count
        if type(count) ~= 'number' then
            count = 1
        end
        out.count = math.clamp(math.floor(count), 1, def.stack or 1)
    end
    return out
end

local function newState()
    local slots = {}
    for i = 1, slotCount() do
        slots[i] = false
    end
    slots[1] = { itemId = 'Pickaxe', rarity = 'Common' }
    local ammo = {}
    for _, ammoType in ammoTypes() do
        ammo[ammoType] = 0
    end
    return { selected = 1, slots = slots, ammo = ammo, materials = newMaterials(), using = nil, reloading = nil }
end

function InventoryService:Init(registry)
    self.Registry = registry
    local shared = ReplicatedStorage:WaitForChild('PixelRoyale', 10)
    self.Constants = require(shared.Constants)
    self.Net = require(shared.Net)
    self.Signal = require(shared.Util.Signal)
    self.RateLimiter = require(shared.Util.RateLimiter)
    self.Validate = require(shared.Util.Validate)
    self.PA = self.Constants.PlayerAttr
    self.CA = self.Constants.CharAttr
    self.State = {}
    self.Changed = self.Signal.new()
    self.Limiters = {
        Equip = self.RateLimiter.new(10, 10),
        Reload = self.RateLimiter.new(2, 2),
        Use = self.RateLimiter.new(2, 2),
        Drop = self.RateLimiter.new(4, 4),
    }
end

-- State for a player who is alive; nil otherwise.
function InventoryService:_aliveState(player: Player)
    local state = self.State[player]
    if state and player:GetAttribute(self.PA.Alive) == true then
        return state
    end
    return nil
end

-- Character attributes EquippedItem / EquippedRarity / Using (section 14).
function InventoryService:_applyCharAttrs(player: Player, character: Model?)
    local state = self.State[player]
    character = character or player.Character
    if not state or not character then
        return
    end
    local spec = state.slots[state.selected]
    character:SetAttribute(self.CA.EquippedItem, spec and spec.itemId or '')
    character:SetAttribute(self.CA.EquippedRarity, spec and spec.rarity or '')
    character:SetAttribute(self.CA.Using, state.using ~= nil)
end

function InventoryService:GetSnapshot(player: Player)
    local state = self.State[player]
    if not state then
        return nil
    end
    local slots = {}
    for i = 1, slotCount() do
        slots[i] = copySpec(state.slots[i]) or false
    end
    local ammo = {}
    for _, ammoType in ammoTypes() do
        ammo[ammoType] = state.ammo[ammoType] or 0
    end
    local materials = {}
    for _, mat in MATERIALS do
        materials[mat] = state.materials[mat] or 0
    end
    local snapshot = { selected = state.selected, slots = slots, ammo = ammo, materials = materials }
    if state.using then
        snapshot.using = {
            itemId = state.using.itemId,
            startedAt = state.using.startedAt,
            endsAt = state.using.endsAt,
        }
    end
    if state.reloading then
        snapshot.reloading = {
            startedAt = state.reloading.startedAt,
            endsAt = state.reloading.endsAt,
        }
    end
    return snapshot
end

-- Sends InventorySync to the owner and fires Changed(player).
function InventoryService:_push(player: Player)
    if player.Parent ~= Players then
        return
    end
    -- Keep the character attributes in step with the selected slot: a pickup can fill the selected (empty) slot.
    self:_applyCharAttrs(player)
    local snapshot = self:GetSnapshot(player)
    if snapshot then
        self.Net.Event('InventorySync'):FireClient(player, snapshot)
    end
    self.Changed:Fire(player)
end

-- Fresh match inventory: pickaxe in slot 1, everything else empty, no ammo.
function InventoryService:ResetPlayer(player: Player)
    if player.Parent ~= Players then
        return
    end
    self.State[player] = newState()
    self:_applyCharAttrs(player)
    self:_push(player)
end

-- Removes and returns every item and all ammo as specs (ammo as Ammo_* specs). Pickaxe stays.
function InventoryService:TakeAll(player: Player)
    local out = {}
    local state = self.State[player]
    if not state then
        return out
    end
    for i = FIRST_ITEM_SLOT, slotCount() do
        local spec = state.slots[i]
        if spec then
            table.insert(out, copySpec(spec))
        end
        state.slots[i] = false
    end
    for _, ammoType in ammoTypes() do
        local amount = state.ammo[ammoType] or 0
        if amount > 0 then
            table.insert(out, { itemId = 'Ammo_' .. ammoType, rarity = 'Common', count = amount })
        end
        state.ammo[ammoType] = 0
    end
    for _, mat in MATERIALS do
        local amount = state.materials[mat] or 0
        if amount > 0 then
            table.insert(out, { itemId = 'Mat_' .. mat, rarity = 'Common', count = amount })
        end
        state.materials[mat] = 0
    end
    state.selected = 1
    state.using = nil
    state.reloading = nil
    self:_applyCharAttrs(player)
    self:_push(player)
    return out
end

-- Returns (ok, leftover). ok = something was taken. Item stacks are all-or-nothing (on failure leftover = the whole spec).
-- Ammo is taken up to AmmoMax; any remainder comes back as leftover.
function InventoryService:TryAddItem(player: Player, spec: any): (boolean, any?)
    local state = self.State[player]
    if not state or not isItemSpec(spec) then
        return false, copySpec(spec)
    end
    local def = defOf(spec.itemId)
    local n = slotCount()

    if def.kind == 'Ammo' then
        local amount = spec.count
        if type(amount) ~= 'number' then
            amount = def.amount
        end
        amount = math.max(0, math.floor(amount))
        local cap = getConfig().AmmoMax[def.ammo] or 0
        local current = state.ammo[def.ammo] or 0
        local added = math.clamp(amount, 0, math.max(0, cap - current))
        if added <= 0 then
            return false, copySpec(spec)
        end
        state.ammo[def.ammo] = current + added
        self:_push(player)
        local remaining = amount - added
        if remaining > 0 then
            return true, { itemId = spec.itemId, rarity = spec.rarity or 'Common', count = remaining }
        end
        return true, nil
    end

    if def.kind == 'Material' then
        local amount = spec.count
        if type(amount) ~= 'number' then
            amount = def.amount
        end
        amount = math.max(0, math.floor(amount or 0))
        local added = self:AddMaterial(player, def.material, amount)
        if added <= 0 then
            return false, copySpec(spec)
        end
        local remaining = amount - added
        if remaining > 0 then
            return true, { itemId = spec.itemId, rarity = 'Common', count = remaining }
        end
        return true, nil
    end

    if def.kind == 'Weapon' then
        local target = nil
        for i = FIRST_ITEM_SLOT, n do
            if not state.slots[i] then
                target = i
                break
            end
        end
        if not target then
            return false, copySpec(spec)
        end
        state.slots[target] = makeSlotSpec(spec, def)
        self:_push(player)
        return true, nil
    end

    if def.kind == 'Consumable' then
        local stack = def.stack or 1
        local count = spec.count
        if type(count) ~= 'number' then
            count = 1
        end
        count = math.max(1, math.floor(count))
        local capacity = 0
        local freeSlots = 0
        for i = FIRST_ITEM_SLOT, n do
            local slot = state.slots[i]
            if not slot then
                freeSlots += 1
            elseif slot.itemId == spec.itemId then
                capacity += math.max(0, stack - (slot.count or 1))
            end
        end
        capacity += freeSlots * stack
        if count > capacity then
            return false, copySpec(spec)
        end
        local remaining = count
        for i = FIRST_ITEM_SLOT, n do
            local slot = state.slots[i]
            if slot and slot.itemId == spec.itemId and remaining > 0 then
                local put = math.min(stack - (slot.count or 1), remaining)
                if put > 0 then
                    slot.count = (slot.count or 1) + put
                    remaining -= put
                end
            end
        end
        for i = FIRST_ITEM_SLOT, n do
            if remaining <= 0 then
                break
            end
            if not state.slots[i] then
                local put = math.min(stack, remaining)
                state.slots[i] = { itemId = spec.itemId, rarity = spec.rarity or 'Common', count = put }
                remaining -= put
            end
        end
        self:_push(player)
        return true, nil
    end

    -- Melee and anything else cannot be picked up.
    return false, copySpec(spec)
end

-- Adds building material (capped by BuildConfig.MaterialCap). Returns the amount actually added.
function InventoryService:AddMaterial(player: Player, material: string, amount: number): number
    local state = self.State[player]
    if not state or not isMaterial(material) or typeof(amount) ~= 'number' or amount ~= amount then
        return 0
    end
    local want = math.max(0, math.floor(amount))
    local current = state.materials[material] or 0
    local added = math.clamp(want, 0, math.max(0, materialCap() - current))
    if added <= 0 then
        return 0
    end
    state.materials[material] = current + added
    self:_push(player)
    return added
end

-- Spends `amount` of a material only if the player has enough. Atomic: returns false and changes nothing otherwise.
function InventoryService:SpendMaterial(player: Player, material: string, amount: number): boolean
    local state = self.State[player]
    if not state or not isMaterial(material) or typeof(amount) ~= 'number' or amount ~= amount then
        return false
    end
    local cost = math.floor(amount)
    if cost <= 0 then
        return false
    end
    local have = state.materials[material] or 0
    if have < cost then
        return false
    end
    state.materials[material] = have - cost
    self:_push(player)
    return true
end

function InventoryService:GetMaterial(player: Player, material: string): number
    local state = self.State[player]
    if not state or not isMaterial(material) then
        return 0
    end
    return state.materials[material] or 0
end

-- Puts a weapon or consumable into the SELECTED slot if it is 2..6, else into slot 2.
-- Returns the spec that was replaced (nil if the slot was empty or the spec is not a weapon/consumable).
function InventoryService:Swap(player: Player, spec: any)
    local state = self.State[player]
    if not state or not isItemSpec(spec) then
        return nil
    end
    local def = defOf(spec.itemId)
    if def.kind ~= 'Weapon' and def.kind ~= 'Consumable' then
        return nil
    end
    local index = state.selected
    if index < FIRST_ITEM_SLOT or index > slotCount() then
        index = FIRST_ITEM_SLOT
    end
    local dropped = copySpec(state.slots[index])
    state.slots[index] = makeSlotSpec(spec, def)
    if index == state.selected then
        state.using = nil
        state.reloading = nil
        self:_applyCharAttrs(player)
    end
    self:_push(player)
    return dropped
end

-- Returns (copy of the selected spec or nil, selected slot index).
function InventoryService:GetEquipped(player: Player)
    local state = self.State[player]
    if not state then
        return nil, 1
    end
    return copySpec(state.slots[state.selected]), state.selected
end

function InventoryService:GetAmmo(player: Player, ammoType: string): number
    local state = self.State[player]
    if not state then
        return 0
    end
    return state.ammo[ammoType] or 0
end

function InventoryService:IsReloading(player: Player): boolean
    local state = self.State[player]
    return state ~= nil and state.reloading ~= nil
end

-- Sets the magazine of the weapon in `slot` (CombatService spends one round per shot).
function InventoryService:SetMag(player: Player, slot: number, mag: number): boolean
    local state = self.State[player]
    if not state then
        return false
    end
    local spec = state.slots[slot]
    if not spec then
        return false
    end
    local def = defOf(spec.itemId)
    if not def or def.kind ~= 'Weapon' then
        return false
    end
    if typeof(mag) ~= 'number' or mag ~= mag then
        return false
    end
    spec.mag = math.clamp(math.floor(mag), 0, def.mag)
    self:_push(player)
    return true
end

-- Spends `amount` rounds from the reserve of `ammoType`. False if there are not enough.
function InventoryService:ConsumeAmmo(player: Player, ammoType: string, amount: number): boolean
    local state = self.State[player]
    if not state or typeof(amount) ~= 'number' or amount <= 0 then
        return false
    end
    local have = state.ammo[ammoType] or 0
    if have < amount then
        return false
    end
    state.ammo[ammoType] = have - amount
    self:_push(player)
    return true
end

-- Cancels a consumable in use (CombatService calls this when the player fires).
function InventoryService:CancelUse(player: Player)
    local state = self.State[player]
    if not state or state.using == nil then
        return
    end
    state.using = nil
    self:_applyCharAttrs(player)
    self:_push(player)
end

function InventoryService:_equip(player: Player, state, slot: number)
    if state.selected == slot then
        return
    end
    state.selected = slot
    state.using = nil
    state.reloading = nil
    self:_applyCharAttrs(player)
    self:_push(player)
end

function InventoryService:_applyUse(player: Player, def)
    local character = player.Character
    local humanoid = character and character:FindFirstChildOfClass('Humanoid')
    if def.heal and humanoid and humanoid.Health > 0 then
        local cap = math.min(def.healCap or humanoid.MaxHealth, humanoid.MaxHealth)
        local target = math.min(cap, humanoid.Health + def.heal)
        humanoid.Health = math.max(humanoid.Health, target)
    end
    if def.shield then
        local maxShield = player:GetAttribute(self.PA.MaxShield)
        if typeof(maxShield) ~= 'number' then
            maxShield = 100
        end
        local shield = player:GetAttribute(self.PA.Shield)
        if typeof(shield) ~= 'number' then
            shield = 0
        end
        local cap = math.min(def.shieldCap or maxShield, maxShield)
        player:SetAttribute(self.PA.Shield, math.max(shield, math.min(cap, shield + def.shield)))
    end
end

function InventoryService:_startUse(player: Player, state)
    local spec = state.slots[state.selected]
    local def = spec and defOf(spec.itemId)
    if not def or def.kind ~= 'Consumable' or state.using then
        return
    end
    local useTime = def.useTime or 1
    local now = workspace:GetServerTimeNow()
    local record = { itemId = spec.itemId, slot = state.selected, startedAt = now, endsAt = now + useTime }
    state.using = record
    self:_applyCharAttrs(player)
    self:_push(player)
    task.delay(useTime, function()
        self:_finishUse(player, state, record)
    end)
end

function InventoryService:_finishUse(player: Player, state, record)
    if self.State[player] ~= state or state.using ~= record then
        return
    end
    state.using = nil
    local spec = state.slots[record.slot]
    local def = spec and defOf(spec.itemId)
    if def and def.kind == 'Consumable' and spec.itemId == record.itemId and player:GetAttribute(self.PA.Alive) == true then
        self:_applyUse(player, def)
        StatBus.Report(player, 'Heals')
        spec.count = (spec.count or 1) - 1
        if spec.count <= 0 then
            state.slots[record.slot] = false
        end
    end
    self:_applyCharAttrs(player)
    self:_push(player)
end

function InventoryService:_startReload(player: Player, state)
    local index = state.selected
    local spec = state.slots[index]
    local def = spec and defOf(spec.itemId)
    if not def or def.kind ~= 'Weapon' or state.reloading or state.using then
        return
    end
    if (spec.mag or 0) >= def.mag or (state.ammo[def.ammo] or 0) <= 0 then
        return
    end
    local now = workspace:GetServerTimeNow()
    local record = { slot = index, itemId = spec.itemId, startedAt = now, endsAt = now + def.reload }
    state.reloading = record
    self:_push(player)
    task.delay(def.reload, function()
        self:_finishReload(player, state, record)
    end)
end

function InventoryService:_finishReload(player: Player, state, record)
    if self.State[player] ~= state or state.reloading ~= record then
        return
    end
    state.reloading = nil
    local spec = state.slots[record.slot]
    local def = spec and defOf(spec.itemId)
    if def and def.kind == 'Weapon' and spec.itemId == record.itemId then
        local reserve = state.ammo[def.ammo] or 0
        local take = math.min(def.mag - (spec.mag or 0), reserve)
        if take > 0 then
            spec.mag = (spec.mag or 0) + take
            state.ammo[def.ammo] = reserve - take
        end
    end
    self:_push(player)
end

-- Drops the item in `slot` at the player's feet via LootService. The slot is cleared only if the drop succeeded.
function InventoryService:_drop(player: Player, state, slot: number)
    local spec = state.slots[slot]
    if not spec then
        return
    end
    local loot = self.Registry.LootService
    local character = player.Character
    local hrp = character and character:FindFirstChild('HumanoidRootPart')
    if not hrp or not loot or type(loot.SpawnDrop) ~= 'function' then
        return
    end
    local dropSpec = copySpec(spec)
    local ok, err = pcall(function()
        local part = loot:SpawnDrop(dropSpec, hrp.Position)
        if part then
            part:SetAttribute('FromPlayer', true) -- picking it up again does not count for quests
        end
    end)
    if not ok then
        warn('[PixelRoyale] InventoryService: drop failed: ' .. tostring(err))
        return
    end
    state.slots[slot] = false
    if state.selected == slot then
        state.selected = 1
        state.using = nil
        state.reloading = nil
    end
    self:_applyCharAttrs(player)
    self:_push(player)
end

-- Death: everything the player carried is dropped around the death position.
function InventoryService:_onDied(victim: Player)
    local deathPos = Vector3.zero
    local character = victim.Character
    local hrp = character and character:FindFirstChild('HumanoidRootPart')
    if hrp then
        deathPos = hrp.Position
    end
    local specs = self:TakeAll(victim)
    if #specs == 0 then
        return
    end
    local loot = self.Registry.LootService
    if not loot or type(loot.SpawnDropsAround) ~= 'function' then
        warn('[PixelRoyale] InventoryService: LootService missing, death items lost')
        return
    end
    local ok, err = pcall(function()
        loot:SpawnDropsAround(specs, deathPos)
    end)
    if not ok then
        warn('[PixelRoyale] InventoryService: SpawnDropsAround failed: ' .. tostring(err))
    end
end

function InventoryService:_onPlayerAdded(player: Player)
    if self.State[player] then
        return
    end
    self.State[player] = newState()
    player:GetAttributeChangedSignal(self.PA.Alive):Connect(function()
        if player:GetAttribute(self.PA.Alive) == true then
            self:ResetPlayer(player)
        end
    end)
    player.CharacterAdded:Connect(function(character)
        local state = self.State[player]
        if state then
            state.using = nil
            state.reloading = nil
        end
        self:_applyCharAttrs(player, character)
        self:_push(player)
    end)
end

function InventoryService:_onPlayerRemoving(player: Player)
    self.State[player] = nil
    for _, limiter in self.Limiters do
        limiter:Remove(player)
    end
end

function InventoryService:Start()
    local Net = self.Net
    local validate = self.Validate

    local function isPlayer(value: any): boolean
        return typeof(value) == 'Instance' and value:IsA('Player')
    end

    Net.Event('RequestEquip').OnServerEvent:Connect(function(player, slot)
        if not isPlayer(player) then
            return
        end
        if not validate.number(slot, 1, slotCount()) or slot ~= math.floor(slot) then
            return
        end
        if not self.Limiters.Equip:Check(player) then
            return
        end
        local state = self:_aliveState(player)
        if state then
            self:_equip(player, state, slot)
        end
    end)

    Net.Event('RequestUseItem').OnServerEvent:Connect(function(player)
        if not isPlayer(player) or not self.Limiters.Use:Check(player) then
            return
        end
        local state = self:_aliveState(player)
        if state then
            self:_startUse(player, state)
        end
    end)

    Net.Event('RequestReload').OnServerEvent:Connect(function(player)
        if not isPlayer(player) or not self.Limiters.Reload:Check(player) then
            return
        end
        local state = self:_aliveState(player)
        if state then
            self:_startReload(player, state)
        end
    end)

    Net.Event('RequestDrop').OnServerEvent:Connect(function(player, slot)
        if not isPlayer(player) then
            return
        end
        if not validate.number(slot, FIRST_ITEM_SLOT, slotCount()) or slot ~= math.floor(slot) then
            return
        end
        if not self.Limiters.Drop:Check(player) then
            return
        end
        local state = self:_aliveState(player)
        if state then
            self:_drop(player, state, slot)
        end
    end)

    local playerService = self.Registry.PlayerService
    if playerService and playerService.Died then
        playerService.Died:Connect(function(victim)
            self:_onDied(victim)
        end)
    end

    Players.PlayerAdded:Connect(function(player)
        self:_onPlayerAdded(player)
    end)
    Players.PlayerRemoving:Connect(function(player)
        self:_onPlayerRemoving(player)
    end)
    for _, player in Players:GetPlayers() do
        self:_onPlayerAdded(player)
    end
end

return InventoryService
