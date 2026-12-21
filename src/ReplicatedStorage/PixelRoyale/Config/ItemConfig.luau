-- Item data for PIXEL ROYALE Phase 3 (ARCHITECTURE section 13).
-- Pure data + pure functions: no side effects at require time, safe to require anywhere.
local ItemConfig = {}

ItemConfig.Rarities = { "Common", "Uncommon", "Rare", "Epic", "Legendary" }

ItemConfig.RarityColors = {
	Common = Color3.fromRGB(176, 176, 176),
	Uncommon = Color3.fromRGB(88, 200, 72),
	Rare = Color3.fromRGB(64, 150, 255),
	Epic = Color3.fromRGB(176, 80, 240),
	Legendary = Color3.fromRGB(255, 176, 40),
}

ItemConfig.RarityDamageMult = { Common = 1, Uncommon = 1.08, Rare = 1.16, Epic = 1.25, Legendary = 1.35 }

-- Weapons: damage per hit (pellet), fireRate = shots (or bursts) per second, mag, reload seconds,
-- range studs, spread degrees (full cone), pellets per shot, burst count/interval, auto = hold to fire.
-- Melee: damage, fireRate, range, arc (degrees). Consumables: heal/shield, healCap/shieldCap, useTime, stack.
-- Ammo: ammo type and amount per pickup.
ItemConfig.Items = {
	PixelPistol = { kind = "Weapon", name = "Pixel Pistol", ammo = "Light", damage = 20, fireRate = 4, auto = false, mag = 12, reload = 1.2, range = 90, spread = 2, pellets = 1 },
	RapidRepeater = { kind = "Weapon", name = "Rapid Repeater", ammo = "Light", damage = 13, fireRate = 10, auto = true, mag = 30, reload = 1.8, range = 70, spread = 6, pellets = 1 },
	BurstBlaster = { kind = "Weapon", name = "Burst Blaster", ammo = "Medium", damage = 24, fireRate = 2.2, auto = false, mag = 27, reload = 2.0, range = 110, spread = 2, pellets = 1, burst = 3, burstInterval = 0.07 },
	ScatterCannon = { kind = "Weapon", name = "Scatter Cannon", ammo = "Shells", damage = 9, fireRate = 1.1, auto = false, mag = 5, reload = 3.0, range = 40, spread = 16, pellets = 8 },
	LongLaser = { kind = "Weapon", name = "Long Laser", ammo = "Heavy", damage = 95, fireRate = 0.6, auto = false, mag = 1, reload = 2.2, range = 220, spread = 0, pellets = 1 },
	Pickaxe = { kind = "Melee", name = "Pickaxe", damage = 20, fireRate = 1.6, range = 7, arc = 70 },
	Bandage = { kind = "Consumable", name = "Bandage", heal = 15, healCap = 75, useTime = 2.5, stack = 15 },
	MedKit = { kind = "Consumable", name = "Med Kit", heal = 100, healCap = 100, useTime = 7, stack = 3 },
	MiniShield = { kind = "Consumable", name = "Mini Shield", shield = 25, shieldCap = 50, useTime = 2, stack = 6 },
	ShieldPotion = { kind = "Consumable", name = "Shield Potion", shield = 50, shieldCap = 100, useTime = 4, stack = 3 },
	Ammo_Light = { kind = "Ammo", name = "Light Ammo", ammo = "Light", amount = 30 },
	Ammo_Medium = { kind = "Ammo", name = "Medium Ammo", ammo = "Medium", amount = 30 },
	Ammo_Shells = { kind = "Ammo", name = "Shells", ammo = "Shells", amount = 10 },
	Ammo_Heavy = { kind = "Ammo", name = "Heavy Ammo", ammo = "Heavy", amount = 6 },
	Mat_Wood = { kind = "Material", name = "Wood", material = "Wood", amount = 30 },
	Mat_Brick = { kind = "Material", name = "Brick", material = "Brick", amount = 30 },
	Mat_Metal = { kind = "Material", name = "Metal", material = "Metal", amount = 30 },
}

ItemConfig.AmmoTypes = { "Light", "Medium", "Shells", "Heavy" }
ItemConfig.AmmoMax = { Light = 999, Medium = 999, Shells = 99, Heavy = 60 }
ItemConfig.SlotCount = 6 -- slot 1 = Pickaxe (fixed, cannot be dropped), slots 2..6 = items
ItemConfig.FalloffStart = 0.6 -- damage falls linearly from 100 % at 60 % of range to 60 % at full range
ItemConfig.PickupRange = 8 -- studs (server check), chest/supply open range 9
ItemConfig.FloorLootSpots = 140
ItemConfig.SupplyDropPhases = { 2, 3, 4 } -- storm phases that drop one supply crate

-- Loot tables. kinds = weight per item kind; rarity = weight per rarity; ammoDrops / ammoChance as specified.
ItemConfig.LootTables = {
	Floor = { rolls = 1, itemChance = 0.75, ammoChance = 0.6, kinds = { Weapon = 50, Consumable = 35, Ammo = 15 }, rarity = { Common = 45, Uncommon = 30, Rare = 17, Epic = 6, Legendary = 2 } },
	ChestCommon = { rolls = 2, kinds = { Weapon = 50, Consumable = 50 }, ammoDrops = 1, rarity = { Common = 40, Uncommon = 35, Rare = 18, Epic = 6, Legendary = 1 } },
	ChestRare = { rolls = 2, kinds = { Weapon = 55, Consumable = 45 }, ammoDrops = 1, rarity = { Common = 15, Uncommon = 35, Rare = 35, Epic = 12, Legendary = 3 } },
	ChestEpic = { rolls = 3, kinds = { Weapon = 60, Consumable = 40 }, ammoDrops = 2, rarity = { Common = 0, Uncommon = 20, Rare = 40, Epic = 32, Legendary = 8 } },
	ChestLegendary = { rolls = 3, kinds = { Weapon = 65, Consumable = 35 }, ammoDrops = 2, rarity = { Common = 0, Uncommon = 0, Rare = 35, Epic = 40, Legendary = 25 } },
	SupplyDrop = { rolls = 3, kinds = { Weapon = 60, Consumable = 40 }, ammoDrops = 2, rarity = { Common = 0, Uncommon = 0, Rare = 20, Epic = 50, Legendary = 30 } },
}

-- Pick weights inside each kind.
ItemConfig.WeaponWeights = { PixelPistol = 30, RapidRepeater = 22, BurstBlaster = 22, ScatterCannon = 18, LongLaser = 8 }
-- Consumables have no rarity (they use "Common").
ItemConfig.ConsumableWeights = { Bandage = 40, MiniShield = 30, ShieldPotion = 18, MedKit = 12 }
ItemConfig.AmmoWeights = { Light = 35, Medium = 35, Shells = 20, Heavy = 10 }

-- Item definition by id, or nil.
function ItemConfig.Get(itemId: string): { [string]: any }?
	if type(itemId) ~= "string" then
		return nil
	end
	return ItemConfig.Items[itemId]
end

-- Rarity odds for a loot table as percentages, e.g. { { rarity = "Rare", percent = 18.0 }, ... }.
-- Percentages are weight / total, rounded to 0.1; zero-weight rows are omitted. Unknown table -> {}.
function ItemConfig.GetOdds(tableName: string): { { rarity: string, percent: number } }
	local out = {}
	local def = ItemConfig.LootTables[tableName]
	if def == nil then
		return out
	end
	local total = 0
	for _, rarity in ItemConfig.Rarities do
		total += def.rarity[rarity] or 0
	end
	if total <= 0 then
		return out
	end
	for _, rarity in ItemConfig.Rarities do
		local weight = def.rarity[rarity] or 0
		if weight > 0 then
			table.insert(out, { rarity = rarity, percent = math.floor(weight / total * 1000 + 0.5) / 10 })
		end
	end
	return out
end

return ItemConfig
