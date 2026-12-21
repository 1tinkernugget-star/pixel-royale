-- Build-mode tuning (ARCHITECTURE section 21). Pure data plus one pure helper: safe to require anywhere.
local BuildConfig = {}

BuildConfig.GridSize = 8
BuildConfig.WallHeight = 6.4
BuildConfig.WallThickness = 1.2
BuildConfig.PlaceDistance = 6
BuildConfig.MaxBuildDistance = 16
BuildConfig.PlaceInterval = 0.15
BuildConfig.MaxWallsPerPlayer = 80
BuildConfig.MaxWallsTotal = 800
BuildConfig.PickaxeWallDamage = 50
BuildConfig.HarvestDamage = 50
BuildConfig.MaterialCap = 999

BuildConfig.Materials = {
	Wood = { name = "WOOD", cost = 10, maxHP = 150, buildTime = 1.5, startFraction = 0.3, order = 1 },
	Brick = { name = "BRICK", cost = 10, maxHP = 300, buildTime = 3.0, startFraction = 0.3, order = 2 },
	Metal = { name = "METAL", cost = 10, maxHP = 500, buildTime = 5.0, startFraction = 0.3, order = 3 },
}
BuildConfig.MaterialOrder = { "Wood", "Brick", "Metal" }

BuildConfig.HarvestYield = {
	Tree = { "Wood", 8 },
	PineTree = { "Wood", 8 },
	Crate = { "Wood", 12 },
	Rock = { "Brick", 7 },
	MetalScrap = { "Metal", 6 },
}

BuildConfig.DamageStates = {
	{ above = 0.66, state = "intact" },
	{ above = 0.33, state = "dmg1" },
	{ above = 0, state = "dmg2" },
}

-- Damage state for a wall at hp / maxHP: "intact" | "dmg1" | "dmg2".
function BuildConfig.GetDamageState(hp: number, maxHP: number): string
	local ratio = 0
	if maxHP > 0 then
		ratio = hp / maxHP
	end
	for _, entry in BuildConfig.DamageStates do
		if ratio > entry.above then
			return entry.state
		end
	end
	return "dmg2"
end

return BuildConfig
