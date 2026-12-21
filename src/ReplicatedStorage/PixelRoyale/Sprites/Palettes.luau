-- Palettes for the PIXEL ROYALE sprite system (ARCHITECTURE section 5).
-- Every slot is { base, shade, light }. Slots E and W are never shaded (SpriteForge).
local Palettes = {}

local SHADE_TARGET = Color3.fromRGB(28, 14, 46)
local LIGHT_TARGET = Color3.fromRGB(255, 255, 255)

local function ramp(r: number, g: number, b: number)
	local base = Color3.fromRGB(r, g, b)
	return {
		base = base,
		shade = base:Lerp(SHADE_TARGET, 0.38),
		light = base:Lerp(LIGHT_TARGET, 0.3),
	}
end

local function flat(r: number, g: number, b: number)
	local c = Color3.fromRGB(r, g, b)
	return { base = c, shade = c, light = c }
end

local function character(p)
	return {
		S = ramp(p.skin[1], p.skin[2], p.skin[3]),
		H = ramp(p.hair[1], p.hair[2], p.hair[3]),
		P = ramp(p.primary[1], p.primary[2], p.primary[3]),
		Q = ramp(p.secondary[1], p.secondary[2], p.secondary[3]),
		B = ramp(p.boots[1], p.boots[2], p.boots[3]),
		E = flat(30, 20, 40),
		W = flat(255, 255, 255),
		A = ramp(p.accent[1], p.accent[2], p.accent[3]),
	}
end

local SKIN = { 240, 186, 140 }

Palettes.Outline = Color3.fromRGB(26, 16, 32)

Palettes.Characters = {
	Default = character({
		skin = SKIN, hair = { 112, 66, 36 }, primary = { 60, 120, 220 },
		secondary = { 44, 50, 104 }, boots = { 92, 52, 34 }, accent = { 226, 170, 60 },
	}),
	Crimson = character({
		skin = SKIN, hair = { 26, 22, 30 }, primary = { 204, 44, 52 },
		secondary = { 120, 22, 34 }, boots = { 58, 30, 30 }, accent = { 240, 200, 80 },
	}),
	Forest = character({
		skin = SKIN, hair = { 236, 204, 96 }, primary = { 50, 140, 70 },
		secondary = { 74, 92, 52 }, boots = { 80, 50, 30 }, accent = { 170, 120, 60 },
	}),
	Shadow = character({
		skin = { 226, 182, 164 }, hair = { 236, 236, 244 }, primary = { 42, 42, 56 },
		secondary = { 84, 26, 112 }, boots = { 22, 22, 30 }, accent = { 200, 60, 60 },
	}),
	Gold = character({
		skin = SKIN, hair = { 230, 120, 40 }, primary = { 240, 190, 60 },
		secondary = { 250, 250, 240 }, boots = { 150, 100, 40 }, accent = { 150, 40, 40 },
	}),
}

Palettes.Props = {
	Tree = {
		L = ramp(124, 204, 92), G = ramp(62, 160, 72), D = ramp(30, 104, 52), T = ramp(122, 82, 50),
	},
	PineTree = {
		L = ramp(84, 170, 120), M = ramp(42, 122, 92), N = ramp(22, 82, 72), T = ramp(110, 76, 46),
	},
	Rock = {
		R = ramp(150, 152, 162), D = ramp(92, 94, 108), L = ramp(214, 216, 226),
	},
	Bush = {
		G = ramp(70, 170, 80), L = ramp(132, 216, 102), D = ramp(34, 110, 60), A = ramp(222, 52, 72),
	},
	Crate = {
		K = ramp(172, 112, 62), D = ramp(98, 58, 34), L = ramp(218, 168, 108),
	},
	ChestCommon = {
		K = ramp(150, 108, 70), D = ramp(70, 48, 34), M = ramp(176, 180, 190), G = ramp(255, 220, 90),
	},
	ChestRare = {
		K = ramp(54, 104, 200), D = ramp(24, 38, 90), M = ramp(206, 210, 222), G = ramp(255, 220, 90),
	},
	ChestEpic = {
		K = ramp(136, 68, 200), D = ramp(58, 24, 100), M = ramp(232, 206, 130), G = ramp(255, 220, 90),
	},
	ChestLegendary = {
		K = ramp(236, 170, 40), D = ramp(124, 72, 12), M = ramp(255, 248, 200), G = ramp(255, 242, 150),
	},
}

-- Ramp from an arbitrary colour (used for the rarity-coloured R slot of item icons).
function Palettes.Ramp(color: Color3)
	return {
		base = color,
		shade = color:Lerp(SHADE_TARGET, 0.38),
		light = color:Lerp(LIGHT_TARGET, 0.3),
	}
end

-- Item icon palettes (ARCHITECTURE section 17). Slot R is replaced per rarity by SpriteForge.BuildItem.
Palettes.Items = {
	PixelPistol = { M = ramp(150, 156, 170), K = ramp(60, 62, 80), G = ramp(90, 230, 255), R = ramp(176, 176, 176) },
	RapidRepeater = { M = ramp(150, 156, 170), K = ramp(60, 62, 80), G = ramp(90, 230, 255), R = ramp(176, 176, 176) },
	BurstBlaster = { M = ramp(150, 156, 170), K = ramp(60, 62, 80), G = ramp(90, 230, 255), R = ramp(176, 176, 176) },
	ScatterCannon = { M = ramp(150, 156, 170), K = ramp(60, 62, 80), G = ramp(90, 230, 255), R = ramp(176, 176, 176) },
	LongLaser = { M = ramp(150, 156, 170), K = ramp(60, 62, 80), G = ramp(90, 230, 255), R = ramp(176, 176, 176) },
	Pickaxe = { H = ramp(150, 96, 52), M = ramp(170, 176, 188) },
	Bandage = { C = ramp(244, 232, 200), K = ramp(170, 142, 96) },
	MedKit = { K = ramp(220, 60, 60), D = ramp(70, 72, 88), W = flat(255, 255, 255) },
	MiniShield = { B = ramp(70, 160, 255), G = ramp(200, 226, 240), C = ramp(140, 90, 50), W = flat(255, 255, 255) },
	ShieldPotion = { B = ramp(70, 160, 255), G = ramp(200, 226, 240), C = ramp(140, 90, 50), W = flat(255, 255, 255) },
	Ammo_Light = { M = ramp(120, 124, 140), K = ramp(60, 62, 80), L = ramp(250, 214, 60) },
	Ammo_Medium = { M = ramp(120, 124, 140), K = ramp(60, 62, 80), L = ramp(80, 200, 90) },
	Ammo_Shells = { M = ramp(120, 124, 140), K = ramp(60, 62, 80), L = ramp(220, 50, 50) },
	Ammo_Heavy = { M = ramp(120, 124, 140), K = ramp(60, 62, 80), L = ramp(60, 120, 230) },
}

-- Material icons (ARCHITECTURE section 25). Brick uses T/U for bricks because slot R is the rarity trim.
Palettes.Items.Mat_Wood = {
	A = ramp(176, 124, 72), B = ramp(162, 112, 62), L = ramp(208, 158, 100), S = ramp(88, 54, 30),
	G = ramp(138, 92, 52), F = ramp(220, 186, 130),
}
Palettes.Items.Mat_Brick = {
	T = ramp(176, 74, 58), U = ramp(160, 62, 50), h = ramp(204, 110, 88), k = ramp(120, 44, 38),
	M = ramp(190, 186, 178), S = ramp(88, 54, 30),
}
Palettes.Items.Mat_Metal = {
	M = ramp(150, 160, 176), H = ramp(206, 214, 226), K = ramp(96, 104, 120), V = flat(230, 234, 240),
	Y = flat(250, 200, 40), Z = flat(30, 30, 34),
}

-- SupplyDrop prop palette: blue/gold crate, red-white parachute.
Palettes.Props.SupplyDrop = {
	K = ramp(70, 130, 230), G = ramp(255, 200, 60), D = ramp(30, 40, 80),
	P = ramp(214, 52, 58), W = flat(255, 255, 255),
}

-- MetalScrap prop palette.
Palettes.Props.MetalScrap = {
	M = ramp(150, 156, 170), K = ramp(92, 96, 110), L = ramp(214, 220, 228), R = ramp(170, 96, 50),
	D = ramp(60, 62, 80), P = ramp(120, 124, 136),
}

-- Wall skins (ARCHITECTURE section 25): flat colours per letter, Palettes.WallSkins[material][skinId].
-- Only "Default" exists now; SpriteForge falls back to Default for unknown skin ids.
Palettes.WallSkins = {
	Wood = {
		Default = {
			O = flat(26, 16, 32), A = flat(176, 124, 72), B = flat(162, 112, 62), L = flat(208, 158, 100),
			S = flat(88, 54, 30), G = flat(138, 92, 52), N = flat(200, 204, 210), X = flat(30, 16, 14),
		},
	},
	Brick = {
		Default = {
			O = flat(26, 16, 32), R = flat(176, 74, 58), r = flat(160, 62, 50), h = flat(204, 110, 88),
			k = flat(120, 44, 38), M = flat(190, 186, 178), X = flat(40, 20, 20),
		},
	},
	Metal = {
		Default = {
			O = flat(26, 16, 32), M = flat(150, 160, 176), H = flat(206, 214, 226), K = flat(96, 104, 120),
			S = flat(60, 66, 80), V = flat(230, 234, 240), Y = flat(250, 200, 40), Z = flat(30, 30, 34),
			X = flat(40, 40, 50),
		},
	},
}

-- Phase 6 (ART, ARCHITECTURE section 44): cosmetic character palettes. Same slots as every character.
Palettes.Characters.Ocean = character({
	skin = SKIN, hair = { 34, 76, 98 }, primary = { 30, 112, 172 },
	secondary = { 22, 62, 112 }, boots = { 44, 40, 72 }, accent = { 240, 124, 102 },
})
Palettes.Characters.Void = character({
	skin = SKIN, hair = { 64, 30, 88 }, primary = { 108, 48, 160 },
	secondary = { 58, 22, 96 }, boots = { 32, 20, 42 }, accent = { 250, 210, 90 },
})

-- Phase 8 characters (SkinArtHeroes, SkinArtMore). The drawn parts bring their own colours.
Palettes.Characters.Dragon = character({
	skin = SKIN, hair = { 120, 20, 30 }, primary = { 176, 26, 34 },
	secondary = { 88, 10, 30 }, boots = { 70, 20, 30 }, accent = { 240, 186, 70 },
})
Palettes.Characters.Ronin = character({
	skin = SKIN, hair = { 30, 30, 60 }, primary = { 38, 40, 78 },
	secondary = { 28, 30, 60 }, boots = { 24, 22, 44 }, accent = { 206, 26, 78 },
})
Palettes.Characters.Kitsune = character({
	skin = SKIN, hair = { 240, 238, 248 }, primary = { 250, 248, 252 },
	secondary = { 204, 30, 52 }, boots = { 60, 40, 70 }, accent = { 250, 204, 84 },
})
Palettes.Characters.Glitch = character({
	skin = SKIN, hair = { 92, 84, 112 }, primary = { 64, 40, 128 },
	secondary = { 100, 64, 190 }, boots = { 64, 232, 255 }, accent = { 255, 84, 170 },
})
Palettes.Characters.Phoenix = character({
	skin = SKIN, hair = { 246, 104, 26 }, primary = { 250, 240, 222 },
	secondary = { 226, 60, 34 }, boots = { 255, 132, 30 }, accent = { 240, 176, 48 },
})
Palettes.Characters.Eclipse = character({
	skin = SKIN, hair = { 104, 34, 190 }, primary = { 34, 26, 58 },
	secondary = { 150, 52, 220 }, boots = { 54, 42, 92 }, accent = { 236, 196, 90 },
})
Palettes.Characters.Astro = character({
	skin = SKIN, hair = { 240, 242, 250 }, primary = { 240, 242, 250 },
	secondary = { 178, 186, 210 }, boots = { 58, 62, 92 }, accent = { 250, 130, 40 },
})
Palettes.Characters.Mech = character({
	skin = SKIN, hair = { 92, 104, 132 }, primary = { 92, 104, 132 },
	secondary = { 48, 54, 74 }, boots = { 92, 104, 132 }, accent = { 252, 190, 40 },
})
Palettes.Characters.Slime = character({
	skin = { 96, 214, 92 }, hair = { 96, 214, 92 }, primary = { 70, 190, 80 },
	secondary = { 48, 156, 70 }, boots = { 40, 130, 62 }, accent = { 190, 255, 150 },
})
Palettes.Characters.Skull = character({
	skin = { 232, 226, 206 }, hair = { 232, 226, 206 }, primary = { 48, 50, 66 },
	secondary = { 34, 34, 48 }, boots = { 40, 40, 54 }, accent = { 120, 255, 120 },
})
Palettes.Characters.Platinum = character({
	skin = SKIN, hair = { 60, 120, 230 }, primary = { 208, 220, 238 },
	secondary = { 244, 248, 255 }, boots = { 150, 170, 204 }, accent = { 60, 120, 230 },
})
Palettes.Characters.Vip = character({
	skin = SKIN, hair = { 60, 36, 24 }, primary = { 34, 32, 44 },
	secondary = { 24, 22, 32 }, boots = { 24, 22, 30 }, accent = { 250, 200, 70 },
})
Palettes.Characters.Cactus = character({
	skin = { 84, 176, 84 }, hair = { 84, 176, 84 }, primary = { 84, 176, 84 },
	secondary = { 54, 136, 66 }, boots = { 176, 104, 62 }, accent = { 255, 120, 170 },
})

-- Phase 6 wall skins. Each skin uses EXACTLY the letters of its material's Default (slot R is never used here).
Palettes.WallSkins.Wood.DarkOak = {
	O = flat(26, 16, 32), A = flat(86, 58, 36), B = flat(74, 50, 30), L = flat(120, 84, 52),
	S = flat(40, 26, 16), G = flat(66, 44, 26), N = flat(168, 172, 180), X = flat(20, 12, 10),
}
Palettes.WallSkins.Wood.CherryBlossom = {
	O = flat(26, 16, 32), A = flat(236, 164, 186), B = flat(222, 140, 168), L = flat(252, 208, 222),
	S = flat(156, 70, 100), G = flat(200, 120, 150), N = flat(120, 110, 120), X = flat(80, 30, 50),
}
Palettes.WallSkins.Wood.HauntedTimber = {
	O = flat(26, 16, 32), A = flat(150, 156, 160), B = flat(132, 138, 144), L = flat(184, 190, 192),
	S = flat(72, 84, 80), G = flat(96, 128, 92), N = flat(60, 64, 72), X = flat(40, 30, 40),
}
Palettes.WallSkins.Wood.GoldenBamboo = {
	O = flat(26, 16, 32), A = flat(226, 190, 90), B = flat(206, 164, 64), L = flat(248, 226, 140),
	S = flat(96, 120, 44), G = flat(180, 150, 60), N = flat(110, 84, 40), X = flat(70, 50, 20),
}
Palettes.WallSkins.Brick.AncientTemple = {
	O = flat(26, 16, 32), R = flat(214, 186, 130), r = flat(196, 164, 108), h = flat(234, 212, 160),
	k = flat(156, 126, 84), M = flat(120, 100, 76), X = flat(80, 60, 40),
}
Palettes.WallSkins.Brick.FrozenStone = {
	O = flat(26, 16, 32), R = flat(150, 200, 228), r = flat(124, 176, 210), h = flat(184, 224, 242),
	k = flat(86, 130, 168), M = flat(120, 150, 176), X = flat(50, 76, 104),
}
Palettes.WallSkins.Brick.NeonCity = {
	O = flat(26, 16, 32), R = flat(52, 40, 70), r = flat(44, 32, 60), h = flat(74, 58, 96),
	k = flat(28, 20, 40), M = flat(236, 40, 200), X = flat(20, 10, 24),
}
Palettes.WallSkins.Brick.RoyalMarble = {
	O = flat(26, 16, 32), R = flat(214, 204, 190), r = flat(196, 186, 172), h = flat(232, 224, 210),
	k = flat(160, 148, 134), M = flat(196, 150, 60), X = flat(96, 84, 80),
}
Palettes.WallSkins.Metal.Cyberpunk = {
	O = flat(26, 16, 32), M = flat(52, 58, 70), H = flat(56, 170, 172), K = flat(34, 38, 48),
	S = flat(24, 26, 34), V = flat(90, 220, 210), Y = flat(230, 60, 140), Z = flat(20, 20, 26), X = flat(18, 18, 24),
}
Palettes.WallSkins.Metal.GalaxySteel = {
	O = flat(26, 16, 32), M = flat(86, 60, 128), H = flat(140, 110, 190), K = flat(60, 40, 96),
	S = flat(40, 26, 70), V = flat(190, 170, 230), Y = flat(240, 200, 90), Z = flat(24, 16, 40), X = flat(28, 18, 44),
}
Palettes.WallSkins.Metal.MoltenAlloy = {
	O = flat(26, 16, 32), M = flat(44, 40, 44), H = flat(70, 64, 70), K = flat(28, 24, 28),
	S = flat(18, 16, 20), V = flat(255, 120, 40), Y = flat(255, 150, 40), Z = flat(18, 16, 18), X = flat(24, 20, 24),
}
Palettes.WallSkins.Metal.DiamondChrome = {
	O = flat(26, 16, 32), M = flat(190, 198, 210), H = flat(222, 228, 238), K = flat(140, 148, 164),
	S = flat(110, 118, 134), V = flat(160, 240, 255), Y = flat(200, 210, 230), Z = flat(90, 96, 112), X = flat(96, 102, 118),
}

-- Phase 6 item skins (ART section 44): ramps for the slots each family recolours. Never slot R (rarity trim).
-- Default equals the base item colours, so a Default skin renders exactly like no skin.
Palettes.ItemSkins = {
	Blaster = {
		Default = { M = ramp(150, 156, 170), K = ramp(60, 62, 80), G = ramp(90, 230, 255) },
		Jungle = { M = ramp(92, 124, 62), K = ramp(84, 60, 36), G = ramp(176, 230, 110) },
		Candy = { M = ramp(255, 150, 200), K = ramp(196, 58, 128), G = ramp(255, 236, 130) },
		Toxic = { M = ramp(44, 48, 52), K = ramp(24, 26, 30), G = ramp(150, 255, 60) },
		Gilded = { M = ramp(232, 180, 60), K = ramp(150, 100, 30), G = ramp(210, 30, 60) },
		Galaxy = { M = ramp(72, 40, 120), K = ramp(30, 18, 60), G = ramp(255, 236, 160) },
	},
	Pickaxe = {
		Default = { H = ramp(150, 96, 52), M = ramp(170, 176, 188) },
		Copper = { H = ramp(50, 38, 36), M = ramp(204, 118, 64) },
		Frost = { H = ramp(110, 84, 58), M = ramp(150, 220, 246) },
		Lava = { H = ramp(34, 30, 38), M = ramp(250, 120, 30) },
		Royal = { H = ramp(110, 50, 150), M = ramp(240, 190, 60) },
		Prism = { H = ramp(60, 60, 90), M = ramp(180, 140, 255) },
	},
}


-- Phase 8 items and walls (SkinArtGear). The designs bring their own colours; these are the base slots.
do
	local blaster, pickaxe = Palettes.ItemSkins.Blaster, Palettes.ItemSkins.Pickaxe
	blaster.Dragon = { M = ramp(206, 38, 40), K = ramp(84, 26, 34), G = ramp(255, 200, 80) }
	blaster.Ronin = { M = ramp(44, 46, 78), K = ramp(24, 22, 44), G = ramp(255, 120, 190) }
	blaster.Kitsune = { M = ramp(246, 242, 248), K = ramp(196, 34, 52), G = ramp(150, 226, 255) }
	blaster.Zapper = { M = ramp(250, 226, 176), K = ramp(212, 74, 58), G = ramp(190, 255, 230) }
	blaster.Solar = { M = ramp(250, 240, 218), K = ramp(176, 92, 30), G = ramp(255, 250, 200) }
	blaster.Bubble = { M = ramp(255, 138, 190), K = ramp(120, 92, 220), G = ramp(220, 250, 255) }
	pickaxe.Dragon = { H = ramp(120, 24, 34), M = ramp(206, 38, 40) }
	pickaxe.Ronin = { H = ramp(30, 28, 54), M = ramp(90, 244, 255) }
	pickaxe.Kitsune = { H = ramp(60, 34, 52), M = ramp(250, 246, 250) }
	pickaxe.Solar = { H = ramp(248, 238, 216), M = ramp(250, 190, 56) }
	pickaxe.Bone = { H = ramp(226, 214, 184), M = ramp(240, 232, 208) }
	pickaxe.CandyCane = { H = ramp(255, 250, 250), M = ramp(232, 44, 66) }

	local walls = Palettes.WallSkins
	walls.Brick.DragonScale = {
		O = flat(26, 16, 32), R = flat(190, 36, 42), r = flat(160, 28, 38), h = flat(236, 74, 52),
		k = flat(122, 18, 34), M = flat(236, 184, 64), X = flat(40, 8, 18),
	}
	walls.Metal.Synthwave = {
		O = flat(26, 16, 32), M = flat(52, 16, 88), H = flat(170, 36, 130), K = flat(24, 10, 52),
		S = flat(14, 6, 32), V = flat(255, 190, 240), Y = flat(255, 70, 190), Z = flat(70, 230, 255), X = flat(20, 8, 40),
	}
	walls.Wood.Shrine = {
		O = flat(26, 16, 32), A = flat(206, 44, 46), B = flat(170, 34, 44), L = flat(236, 82, 66),
		S = flat(128, 20, 38), G = flat(64, 38, 88), N = flat(250, 204, 84), X = flat(30, 12, 30),
	}
	walls.Wood.Hologram = {
		O = flat(26, 16, 32), A = flat(120, 70, 26), B = flat(54, 32, 16), L = flat(255, 170, 60),
		S = flat(44, 26, 14), G = flat(90, 52, 22), N = flat(255, 220, 130), X = flat(24, 14, 10),
	}
	walls.Brick.Hologram = {
		O = flat(26, 16, 32), R = flat(128, 34, 60), r = flat(60, 18, 34), h = flat(255, 92, 112),
		k = flat(48, 14, 28), M = flat(255, 172, 176), X = flat(28, 10, 18),
	}
	walls.Metal.Hologram = {
		O = flat(26, 16, 32), M = flat(22, 84, 126), H = flat(60, 214, 255), K = flat(12, 36, 64),
		S = flat(10, 28, 52), V = flat(170, 246, 255), Y = flat(60, 214, 255), Z = flat(10, 28, 52), X = flat(6, 16, 32),
	}
end

return Palettes
