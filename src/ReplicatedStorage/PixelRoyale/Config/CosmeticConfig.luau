-- CosmeticConfig: the cosmetic catalog for PIXEL ROYALE (ARCHITECTURE section 39).
-- Pure data + pure functions: no side effects at require time, safe on server and client.
-- Cosmetics are visual only: nothing here changes hitboxes, speed, damage, loot or wall stats.
local CosmeticConfig = {}

local RGB = Color3.fromRGB

CosmeticConfig.Version = 2

-- Six rarities, lowest first. Weapon rarities (ItemConfig) use the same first five colours.
CosmeticConfig.Rarities = { "Common", "Uncommon", "Rare", "Epic", "Legendary", "Mythic" }

CosmeticConfig.RarityIndex = {}
for i, r in ipairs(CosmeticConfig.Rarities) do
	CosmeticConfig.RarityIndex[r] = i
end

-- Presentation per rarity (section 41): colour, dark border shade, border thickness in logical px,
-- background pattern of the card and its animation.
--   pattern: "plain" | "inner" (inner 1 px line) | "corners" (4 px corner notches) | "stripes" (diagonal steps)
--            | "checker" (2 px checker)
--   anim:    "none" | "glint" (white diagonal sweep every 2.4 s) | "cycle" (border steps through `cycle` every 0.25 s)
CosmeticConfig.RarityStyle = {
	Common = { label = "COMMON", color = RGB(176, 176, 176), dark = RGB(84, 84, 98), border = 2, pattern = "plain", anim = "none" },
	Uncommon = { label = "UNCOMMON", color = RGB(88, 200, 72), dark = RGB(34, 100, 40), border = 2, pattern = "inner", anim = "none" },
	Rare = { label = "RARE", color = RGB(64, 150, 255), dark = RGB(26, 66, 150), border = 3, pattern = "corners", anim = "none" },
	Epic = { label = "EPIC", color = RGB(176, 80, 240), dark = RGB(80, 28, 128), border = 3, pattern = "stripes", anim = "none" },
	Legendary = { label = "LEGENDARY", color = RGB(255, 176, 40), dark = RGB(146, 86, 10), border = 4, pattern = "stripes", anim = "glint" },
	Mythic = {
		label = "MYTHIC", color = RGB(255, 72, 120), dark = RGB(128, 20, 58), border = 4, pattern = "checker", anim = "cycle",
		cycle = { RGB(255, 72, 120), RGB(255, 176, 40), RGB(176, 80, 240), RGB(64, 150, 255) },
	},
}

-- Categories in locker order. renderAttr: the extra player attribute the renderers read (value = item.visual.key).
-- Every category also sets the player attribute "Cos_" .. id = equipped cosmetic id.
CosmeticConfig.Categories = {
	{ id = "PlayerSkin", label = "SKINS", default = "skin_default", renderAttr = "SkinId" },
	{ id = "BlasterSkin", label = "BLASTERS", default = "blaster_default", renderAttr = "BlasterSkin" },
	{ id = "PickaxeSkin", label = "PICKAXES", default = "pickaxe_default", renderAttr = "PickaxeSkin" },
	{ id = "WoodWall", label = "WOOD WALLS", default = "wall_wood_default", renderAttr = "WallSkin_Wood" },
	{ id = "BrickWall", label = "BRICK WALLS", default = "wall_brick_default", renderAttr = "WallSkin_Brick" },
	{ id = "MetalWall", label = "METAL WALLS", default = "wall_metal_default", renderAttr = "WallSkin_Metal" },
	{ id = "Emote", label = "EMOTES", default = "emote_wave" },
	{ id = "ElimEffect", label = "ELIM FX", default = "elim_default" },
	{ id = "Banner", label = "BANNERS", default = "banner_default" },
	{ id = "ProfileIcon", label = "ICONS", default = "icon_default" },
	{ id = "VictoryEffect", label = "VICTORY FX", default = "victory_default" },
}

CosmeticConfig.AttrPrefix = "Cos_"

-- Where an item comes from. Shop and Event items are sold in the item shop for coins or gems. Limited, Pack, Vip and
-- Builder items come with Robux products and passes (Config.ShopConfig); BattlePass items with the season pass
-- (Config.BattlePassConfig); Level, Achievement and Chest items are earned by playing only (Config.ProgressConfig).
CosmeticConfig.SourceText = {
	Default = "DEFAULT ITEM",
	Starter = "WELCOME GIFT",
	Shop = "ITEM SHOP",
	BattlePass = "SEASON 1 BATTLE PASS",
	Event = "SEASON SHOP",
	Limited = "LIMITED BUNDLE",
	Pack = "STARTER PACK",
	Vip = "ROYALE VIP PASS",
	Builder = "MASTER BUILDER PASS",
	Level = "ACCOUNT LEVEL REWARD",
	Achievement = "ACHIEVEMENT REWARD",
	Chest = "FREE COSMETIC CHEST",
}

-- Granted once to every new profile (DataService template) and to migrated profiles that never had them.
CosmeticConfig.StarterIds = { "skin_forest", "blaster_jungle", "wall_wood_darkoak", "emote_hop", "banner_sunset", "icon_heart" }

CosmeticConfig.MaxFavorites = 200

-- visual.key is the renderer key: Palettes.Characters / Palettes.ItemSkins.Blaster / Palettes.ItemSkins.Pickaxe /
-- Palettes.WallSkins[material] / CosmeticArt.Emotes / CosmeticArt.ElimEffects / CosmeticArt.Banners /
-- CosmeticArt.Icons / CosmeticArt.VictoryEffects.
local function item(id, name, category, rarity, source, key, desc)
	return { id = id, name = name, category = category, rarity = rarity, source = source, visual = { key = key }, desc = desc }
end

CosmeticConfig.Items = {
	-- Player skins (Palettes.Characters)
	item("skin_default", "Rookie", "PlayerSkin", "Common", "Default", "Default", "Blue jacket, brown boots. Every legend starts here."),
	item("skin_forest", "Forest Ranger", "PlayerSkin", "Uncommon", "Starter", "Forest", "Ranger hat with a fresh leaf and a satchel strap."),
	item("skin_crimson", "Crimson Ace", "PlayerSkin", "Uncommon", "Shop", "Crimson", "Aviator cap, amber goggles and a scarf that flies when you run."),
	item("skin_ocean", "Tidecaller", "PlayerSkin", "Rare", "Shop", "Ocean", "A breaking wave for hair, shell pauldrons and a pearl belt."),
	item("skin_shadow", "Shadow Agent", "PlayerSkin", "Epic", "BattlePass", "Shadow", "Hooded ninja with glowing red eyes, twin blades and a living scarf."),
	item("skin_gold", "Golden Hero", "PlayerSkin", "Legendary", "Shop", "Gold", "Plumed gold helm, ruby crest and a cape that streams behind you."),
	item("skin_void", "Void Monarch", "PlayerSkin", "Mythic", "BattlePass", "Void", "Floating crown, starry robes, a void for a face and a cape of night."),

	-- Blaster skins (Palettes.ItemSkins.Blaster recolour, then Sprites.SkinArt redraws parts per rarity: Uncommon and
	-- Rare add a pattern and pieces, Epic and up are animated with their own particles); the rarity trim stays readable.
	item("blaster_default", "Standard Issue", "BlasterSkin", "Common", "Default", "Default", "Grey steel with a cyan core."),
	item("blaster_jungle", "Jungle Camo", "BlasterSkin", "Uncommon", "Starter", "Jungle", "Camo wrap, cloth tape and a leaf tucked in the barrel."),
	item("blaster_candy", "Candy Swirl", "BlasterSkin", "Rare", "Shop", "Candy", "Candy stripes, sprinkles and a lollipop for a sight."),
	item("blaster_toxic", "Toxic Glow", "BlasterSkin", "Epic", "BattlePass", "Toxic", "Bubbling canister, hazard stripes and a muzzle that drips goo."),
	item("blaster_gilded", "Gilded", "BlasterSkin", "Legendary", "Shop", "Gilded", "Winged gold, a crowned sight and a shine that never stops."),
	item("blaster_galaxy", "Galaxy", "BlasterSkin", "Mythic", "Event", "Galaxy", "Living nebula, floating crystals and an orbiting star core."),

	-- Pickaxe skins (Palettes.ItemSkins.Pickaxe)
	item("pickaxe_default", "Trusty Pick", "PickaxeSkin", "Common", "Default", "Default", "Wooden handle, iron head."),
	item("pickaxe_copper", "Copper Pick", "PickaxeSkin", "Uncommon", "Shop", "Copper", "Riveted copper head with a leather grip."),
	item("pickaxe_frost", "Frostbite", "PickaxeSkin", "Rare", "BattlePass", "Frost", "Spiky ice head dripping icicles that never melt."),
	item("pickaxe_lava", "Lava Breaker", "PickaxeSkin", "Epic", "Shop", "Lava", "Jagged obsidian with a molten crack that pulses and drips."),
	item("pickaxe_royal", "Royal Scepter", "PickaxeSkin", "Legendary", "BattlePass", "Royal", "Crowned gold head, ruby orb and a shine across the velvet grip."),
	item("pickaxe_prism", "Prism Pick", "PickaxeSkin", "Mythic", "Event", "Prism", "A floating crystal head that cycles every colour."),

	-- Wall skins (Palettes.WallSkins[material]); same size, HP and collision as the default wall.
	item("wall_wood_default", "Default Wood", "WoodWall", "Common", "Default", "Default", "Plain planks."),
	item("wall_wood_darkoak", "Dark Oak", "WoodWall", "Uncommon", "Starter", "DarkOak", "A dark oak barn door, braced and strapped with riveted iron."),
	item("wall_wood_cherryblossom", "Cherry Blossom", "WoodWall", "Rare", "Shop", "CherryBlossom", "Pale cherry wood with a branch in full bloom and petals drifting down."),
	item("wall_wood_hauntedtimber", "Haunted Timber", "WoodWall", "Epic", "Event", "HauntedTimber", "A carved ghost face whose eyes glow, drip and follow you. Fog rolls along the foot and wisps float off."),
	item("wall_wood_goldenbamboo", "Golden Bamboo", "WoodWall", "Legendary", "BattlePass", "GoldenBamboo", "Gold bamboo stalks lashed with red rope. A shine sweeps across and gold sparkles fall."),
	item("wall_brick_default", "Default Brick", "BrickWall", "Common", "Default", "Default", "Red clay bricks."),
	item("wall_brick_ancienttemple", "Ancient Temple", "BrickWall", "Uncommon", "Shop", "AncientTemple", "Huge sandstone blocks with a frieze of ancient carved glyphs."),
	item("wall_brick_frozenstone", "Frozen Stone", "BrickWall", "Rare", "BattlePass", "FrozenStone", "Ice stone under a snow ledge, hung with icicles and crusted with ice crystals."),
	item("wall_brick_neoncity", "Neon City", "BrickWall", "Epic", "Shop", "NeonCity", "Night-city bricks with pulsing magenta mortar and a flickering neon bolt sign that throws sparks."),
	item("wall_brick_royalmarble", "Royal Marble", "BrickWall", "Legendary", "Shop", "RoyalMarble", "Veined marble, gold pilasters and a crowned royal crest. A shine sweeps across and gold sparkles drift."),
	item("wall_metal_default", "Default Metal", "MetalWall", "Common", "Default", "Default", "Riveted steel plates."),
	item("wall_metal_cyberpunk", "Cyberpunk", "MetalWall", "Rare", "Shop", "Cyberpunk", "Dark tech panels: a teal light strip, pink chevrons, a vent and a live screen."),
	item("wall_metal_galaxysteel", "Galaxy Steel", "MetalWall", "Epic", "BattlePass", "GalaxySteel", "Purple steel round a porthole onto deep space: a ringed planet, a nebula, twinkling stars and a shooting star."),
	item("wall_metal_moltenalloy", "Molten Alloy", "MetalWall", "Legendary", "Shop", "MoltenAlloy", "Black alloy split by flowing lava cracks round a roaring furnace. Molten drips and rising embers."),
	item("wall_metal_diamondchrome", "Diamond Chrome", "MetalWall", "Mythic", "Event", "DiamondChrome", "Mirror chrome with sparkling diamond studs and a floating diamond that shimmers through the rainbow."),

	-- Emotes (CosmeticArt.Emotes). Played with B / D-pad up / the touch EMOTE button; moving cancels them.
	item("emote_wave", "Wave", "Emote", "Common", "Default", "Wave", "Say hi."),
	item("emote_hop", "Bunny Hop", "Emote", "Uncommon", "Starter", "Hop", "Three quick hops."),
	item("emote_spin", "Twirl", "Emote", "Rare", "Shop", "Spin", "Spin on the spot with sparkles."),
	item("emote_groove", "Groove", "Emote", "Epic", "BattlePass", "Groove", "A little dance with music notes."),
	item("emote_pixelparty", "Pixel Party", "Emote", "Legendary", "Shop", "PixelParty", "Dance under falling confetti."),

	-- Elimination effects (CosmeticArt.ElimEffects): play where your opponent was eliminated, under 1 s.
	item("elim_default", "Poof", "ElimEffect", "Common", "Default", "Poof", "A small grey puff."),
	item("elim_pixelpop", "Pixel Pop", "ElimEffect", "Uncommon", "Shop", "PixelPop", "Coloured pixels burst outward."),
	item("elim_hearts", "Heartbreak", "ElimEffect", "Rare", "Shop", "Hearts", "Pixel hearts float away."),
	item("elim_lightning", "Thunderclap", "ElimEffect", "Epic", "BattlePass", "Lightning", "A yellow zig-zag strike."),
	item("elim_coinburst", "Jackpot", "ElimEffect", "Legendary", "Shop", "CoinBurst", "A shower of gold pixels."),
	item("elim_blackhole", "Black Hole", "ElimEffect", "Mythic", "Event", "BlackHole", "Purple pixels spiral inward."),

	-- Banners (CosmeticArt.Banners): pixel pattern behind your player card and end screen.
	item("banner_default", "Night Sky", "Banner", "Common", "Default", "NightSky", "Navy with a few stars."),
	item("banner_sunset", "Sunset Stripes", "Banner", "Uncommon", "Starter", "Sunset", "Orange to purple bands."),
	item("banner_checker", "Arcade Checker", "Banner", "Rare", "Shop", "Checker", "Purple and blue checkerboard."),
	item("banner_circuit", "Circuit Board", "Banner", "Epic", "BattlePass", "Circuit", "Green traces on dark board."),
	item("banner_royal", "Royal Crest", "Banner", "Legendary", "Shop", "Royal", "Gold diamonds on purple."),
	item("banner_aurora", "Aurora", "Banner", "Mythic", "Event", "Aurora", "Slowly shifting northern lights."),

	-- Profile icons (CosmeticArt.Icons): shown on your player card and party rows.
	item("icon_default", "Initial", "ProfileIcon", "Common", "Default", "Initial", "The first letter of your name."),
	item("icon_heart", "Heart", "ProfileIcon", "Uncommon", "Starter", "Heart", "A red pixel heart."),
	item("icon_star", "Star", "ProfileIcon", "Uncommon", "Shop", "Star", "A gold star."),
	item("icon_bolt", "Bolt", "ProfileIcon", "Rare", "Shop", "Bolt", "A lightning bolt."),
	item("icon_diamond", "Diamond", "ProfileIcon", "Epic", "BattlePass", "Diamond", "A cut purple gem."),
	item("icon_crown", "Crown", "ProfileIcon", "Legendary", "Shop", "Crown", "A golden crown."),
	item("icon_phoenix", "Phoenix", "ProfileIcon", "Mythic", "Event", "Phoenix", "A fire bird."),

	-- Victory effects (CosmeticArt.VictoryEffects): play on your end screen when you finish first.
	item("victory_default", "Gold Rain", "VictoryEffect", "Common", "Default", "GoldRain", "Gold pixels fall around the banner."),
	item("victory_confetti", "Confetti", "VictoryEffect", "Uncommon", "Shop", "Confetti", "Colourful confetti."),
	item("victory_fireworks", "Fireworks", "VictoryEffect", "Rare", "BattlePass", "Fireworks", "Pixel fireworks burst overhead."),
	item("victory_rainbow", "Rainbow Road", "VictoryEffect", "Epic", "Shop", "Rainbow", "A rainbow sweeps across."),
	item("victory_crownfall", "Crown Fall", "VictoryEffect", "Legendary", "BattlePass", "CrownFall", "Golden crowns rain down."),
	item("victory_supernova", "Supernova", "VictoryEffect", "Mythic", "Event", "Supernova", "A star explodes behind you."),

	-- Phase 8 (section 60). LIMITED BUNDLE: DRAGON LORD
	item("skin_dragon", "Dragon Lord", "PlayerSkin", "Mythic", "Limited", "Dragon", "Beating wings, a lashing tail, curved horns and embers in every breath."),
	item("blaster_dragon", "Dragonfire", "BlasterSkin", "Legendary", "Limited", "Dragon", "A dragon's head that breathes fire with every shot."),
	item("pickaxe_dragon", "Dragon Fang", "PickaxeSkin", "Legendary", "Limited", "Dragon", "A burning fang set in black scales and gold."),
	item("wall_brick_dragonscale", "Dragon Scale", "BrickWall", "Legendary", "Limited", "DragonScale", "Overlapping scales with fire behind them and a dragon eye that blinks."),
	item("elim_inferno", "Inferno", "ElimEffect", "Legendary", "Limited", "Inferno", "A pillar of fire and drifting embers."),
	item("banner_dragon", "Dragon Crest", "Banner", "Epic", "Limited", "Dragon", "Red scales under rolling flames."),
	item("icon_dragon", "Dragon Eye", "ProfileIcon", "Epic", "Limited", "Dragon", "It never blinks first."),
	-- LIMITED BUNDLE: CYBER RONIN
	item("skin_ronin", "Cyber Ronin", "PlayerSkin", "Mythic", "Limited", "Ronin", "A samurai from next century: neon visor, crescent crest, plasma blade on the back."),
	item("blaster_ronin", "Neon Edge", "BlasterSkin", "Legendary", "Limited", "Ronin", "Black chrome with a blade of light running under the barrel."),
	item("pickaxe_ronin", "Plasma Katana", "PickaxeSkin", "Legendary", "Limited", "Ronin", "One clean line of plasma. Mines like a pick, shines like a star."),
	item("wall_metal_synthwave", "Synthwave", "MetalWall", "Legendary", "Limited", "Synthwave", "A striped sun over an endless neon grid that rolls toward you."),
	item("emote_bladedance", "Blade Dance", "Emote", "Legendary", "Limited", "BladeDance", "Spin through a storm of neon slashes."),
	item("banner_synthwave", "Synth Sunset", "Banner", "Epic", "Limited", "Synthwave", "Neon sun, neon grid, endless night."),
	item("icon_oni", "Oni Mask", "ProfileIcon", "Epic", "Limited", "Oni", "A grinning red oni with golden horns."),
	-- LIMITED BUNDLE: KITSUNE SPIRIT
	item("skin_kitsune", "Kitsune Spirit", "PlayerSkin", "Mythic", "Limited", "Kitsune", "A fox mask, five swaying tails and blue foxfire circling you."),
	item("blaster_kitsune", "Foxfire", "BlasterSkin", "Legendary", "Limited", "Kitsune", "White lacquer and gold with a blue spirit flame inside."),
	item("pickaxe_kitsune", "Spirit Fan", "PickaxeSkin", "Legendary", "Limited", "Kitsune", "A folding fan of moonlight tipped with foxfire."),
	item("wall_wood_shrine", "Torii Shrine", "WoodWall", "Legendary", "Limited", "Shrine", "A red torii gate under the moon with swaying charms and spirit flames."),
	item("elim_spirit", "Spirit Flames", "ElimEffect", "Legendary", "Limited", "Spirit", "Blue foxfire rises and fades away."),
	item("banner_moon", "Moonlit Torii", "Banner", "Epic", "Limited", "Moon", "A full moon behind a shrine gate."),
	item("icon_fox", "Fox Mask", "ProfileIcon", "Epic", "Limited", "Fox", "A white fox mask with red markings."),
	-- STARTER PACK
	item("skin_glitch", "Glitch", "PlayerSkin", "Epic", "Pack", "Glitch", "A walking arcade screen. Its face changes while you play."),
	item("blaster_zapper", "Retro Zapper", "BlasterSkin", "Epic", "Pack", "Zapper", "Chunky 8-bit light gun with running bulbs."),
	item("icon_tv", "Game On", "ProfileIcon", "Rare", "Pack", "Tv", "A little screen with a big smile."),

	-- SEASON 1 BATTLE PASS: PIXEL DAWN
	item("skin_slime", "Slimey", "PlayerSkin", "Epic", "BattlePass", "Slime", "See-through, wobbly and always dripping."),
	item("skin_astro", "Star Cadet", "PlayerSkin", "Legendary", "BattlePass", "Astro", "A glass helmet with a galaxy inside and a jetpack that burns when you run."),
	item("skin_mech", "Titan Mech", "PlayerSkin", "Legendary", "BattlePass", "Mech", "Heavy armour, shoulder cannons, a scanning eye and a pulsing reactor."),
	item("skin_phoenix", "Solar Phoenix", "PlayerSkin", "Mythic", "BattlePass", "Phoenix", "Wings of living fire and a crown of dawn."),
	item("skin_eclipse", "Eclipse Phoenix", "PlayerSkin", "Mythic", "BattlePass", "Eclipse", "The phoenix after dark: violet flame, black feathers and a ring of light."),
	item("blaster_solar", "Sunflare", "BlasterSkin", "Legendary", "BattlePass", "Solar", "A captured sun spins in its chamber and flares at the muzzle."),
	item("pickaxe_solar", "Sunbreaker", "PickaxeSkin", "Legendary", "BattlePass", "Solar", "A blazing sun disc on a golden haft."),
	item("emote_sunrise", "Sunrise", "Emote", "Legendary", "BattlePass", "Sunrise", "Raise the sun and float in its light."),
	item("elim_sunburst", "Sunburst", "ElimEffect", "Legendary", "BattlePass", "Sunburst", "A flash of dawn in every direction."),
	item("banner_dawn", "Pixel Dawn", "Banner", "Legendary", "BattlePass", "Dawn", "The sun comes up over pixel hills."),
	item("icon_sun", "First Light", "ProfileIcon", "Uncommon", "BattlePass", "Sun", "A small bright sun."),
	item("victory_dawn", "New Dawn", "VictoryEffect", "Mythic", "BattlePass", "NewDawn", "Sunbeams and golden feathers fill the sky."),

	-- ACCOUNT LEVELS
	item("emote_gg", "Good Game", "Emote", "Uncommon", "Level", "GG", "Say GG and mean it."),
	item("icon_skull", "Bonehead", "ProfileIcon", "Rare", "Level", "Skull", "A cheerful skull."),
	item("banner_veteran", "Battle Scars", "Banner", "Epic", "Level", "Veteran", "Scratched steel with a red stripe."),
	item("pickaxe_bone", "Bone Breaker", "PickaxeSkin", "Epic", "Level", "Bone", "A jawbone on a spine. It rattles."),
	item("skin_skull", "Skull Knight", "PlayerSkin", "Legendary", "Level", "Skull", "Dark plate, a skull helm and green soulfire eyes."),
	item("skin_platinum", "Platinum Hero", "PlayerSkin", "Mythic", "Level", "Platinum", "For level 100 only: platinum armour, a blue plume and a halo of light."),
	-- ACHIEVEMENTS
	item("icon_trophy", "Champion's Cup", "ProfileIcon", "Rare", "Achievement", "Trophy", "You won. Show it."),
	item("banner_blueprint", "Blueprint", "Banner", "Epic", "Achievement", "Blueprint", "The plans of a master builder."),
	-- GAME PASSES
	item("skin_vip", "Big Shot", "PlayerSkin", "Legendary", "Vip", "Vip", "Top hat, gold shades, black suit and coins that glitter as you walk."),
	item("banner_vip", "VIP Gold", "Banner", "Legendary", "Vip", "Vip", "Black velvet and moving gold."),
	item("icon_vip", "VIP Star", "ProfileIcon", "Legendary", "Vip", "Vip", "A gold star on black."),
	item("wall_wood_hologram", "Hologram Wood", "WoodWall", "Legendary", "Builder", "Hologram", "An orange light blueprint with a scan line running through it."),
	item("wall_brick_hologram", "Hologram Brick", "BrickWall", "Legendary", "Builder", "Hologram", "A magenta light blueprint with a scan line running through it."),
	item("wall_metal_hologram", "Hologram Metal", "MetalWall", "Legendary", "Builder", "Hologram", "A cyan light blueprint with a scan line running through it."),
	-- FREE COSMETIC CHESTS
	item("skin_cactus", "Cactus Buddy", "PlayerSkin", "Epic", "Chest", "Cactus", "Prickly outside, soft inside. Flower included."),
	item("blaster_bubble", "Bubble Blaster", "BlasterSkin", "Rare", "Chest", "Bubble", "Bath-toy blue with a tank of bubbles."),
	item("pickaxe_candycane", "Candy Cane", "PickaxeSkin", "Rare", "Chest", "CandyCane", "Minty, stripy and surprisingly hard."),
	item("banner_clouds", "Pixel Clouds", "Banner", "Uncommon", "Chest", "Clouds", "A calm blue sky."),
	item("banner_lava", "Lava Lamp", "Banner", "Rare", "Chest", "Lava", "Warm blobs that rise and fall."),
	item("banner_invaders", "Space Bugs", "Banner", "Epic", "Chest", "Invaders", "Rows of little aliens on the march."),
	item("icon_mushroom", "Toadstool", "ProfileIcon", "Uncommon", "Chest", "Mushroom", "Red cap, white spots."),
	item("icon_ghost", "Boo", "ProfileIcon", "Rare", "Chest", "Ghost", "A friendly ghost."),
	item("icon_cat", "Cool Cat", "ProfileIcon", "Epic", "Chest", "Cat", "A cat in sunglasses."),
	item("elim_bubbles", "Bubble Pop", "ElimEffect", "Uncommon", "Chest", "Bubbles", "Pop. Gone."),
	item("emote_laugh", "LOL", "Emote", "Rare", "Chest", "Laugh", "Laugh out loud, in pixels."),
	item("victory_bubbles", "Bubble Bath", "VictoryEffect", "Uncommon", "Chest", "Bubbles", "Bubbles everywhere."),
}

local byId = {}
local byCategory = {}
local categoryById = {}
for _, cat in ipairs(CosmeticConfig.Categories) do
	categoryById[cat.id] = cat
	byCategory[cat.id] = {}
end
for _, it in ipairs(CosmeticConfig.Items) do
	byId[it.id] = it
	if byCategory[it.category] then
		table.insert(byCategory[it.category], it)
	end
end
for _, list in pairs(byCategory) do
	table.sort(list, function(a, b)
		local ra, rb = CosmeticConfig.RarityIndex[a.rarity] or 0, CosmeticConfig.RarityIndex[b.rarity] or 0
		if ra ~= rb then
			return ra < rb
		end
		return a.name < b.name
	end)
end

-- Item by id, or nil. Rejects non-strings and strings over 64 characters.
function CosmeticConfig.Get(id: any)
	if type(id) ~= "string" or #id > 64 then
		return nil
	end
	return byId[id]
end

-- Category definition by id, or nil.
function CosmeticConfig.GetCategory(categoryId: any)
	if type(categoryId) ~= "string" then
		return nil
	end
	return categoryById[categoryId]
end

-- Items of a category sorted by rarity then name (a shared list: do not modify it).
function CosmeticConfig.ItemsIn(categoryId: string)
	return byCategory[categoryId] or {}
end

function CosmeticConfig.DefaultFor(categoryId: string): string?
	local cat = categoryById[categoryId]
	return cat and cat.default
end

-- Default items are owned by everyone and never stored in profiles.
function CosmeticConfig.IsDefault(id: string): boolean
	local it = byId[id]
	return it ~= nil and it.source == "Default"
end

-- Player attribute that holds the equipped id of a category, e.g. "Cos_Emote".
function CosmeticConfig.AttrFor(categoryId: string): string
	return CosmeticConfig.AttrPrefix .. categoryId
end

-- Checks the catalog. Returns a list of problems (empty when valid).
function CosmeticConfig.Validate(): { string }
	local problems = {}
	local seen = {}
	for _, it in ipairs(CosmeticConfig.Items) do
		if seen[it.id] then
			table.insert(problems, "duplicate id " .. it.id)
		end
		seen[it.id] = true
		if not categoryById[it.category] then
			table.insert(problems, it.id .. ": unknown category " .. tostring(it.category))
		end
		if not CosmeticConfig.RarityStyle[it.rarity] then
			table.insert(problems, it.id .. ": unknown rarity " .. tostring(it.rarity))
		end
		if not CosmeticConfig.SourceText[it.source] then
			table.insert(problems, it.id .. ": unknown source " .. tostring(it.source))
		end
		if #it.id > 64 or #it.name > 24 then
			table.insert(problems, it.id .. ": id or name too long")
		end
	end
	for _, cat in ipairs(CosmeticConfig.Categories) do
		local d = byId[cat.default]
		if not d or d.category ~= cat.id or d.source ~= "Default" then
			table.insert(problems, cat.id .. ": default item missing or wrong")
		end
	end
	for _, id in ipairs(CosmeticConfig.StarterIds) do
		local it = byId[id]
		if not it or it.source ~= "Starter" then
			table.insert(problems, "starter id " .. id .. " missing or not source Starter")
		end
	end
	return problems
end

return CosmeticConfig
