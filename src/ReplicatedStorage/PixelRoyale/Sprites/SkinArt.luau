-- SkinArt (Phase 6 cosmetics): the drawn designs of the player, blaster and pickaxe skins. SpriteForge paints them on
-- top of the base sprites (BuildCharacter / BuildItem); Fx holds each skin's particles and colours for the controllers.
-- Rarity ladder, what a skin of each rarity gets:
--   Common     the base look.
--   Uncommon   new colours plus one accessory or pattern.
--   Rare       a redrawn pattern plus new shape pieces (still frames).
--   Epic       a new silhouette, animated frames, glowing pixels and its own particles.
--   Legendary  a full redraw with an animated cape or shine sweep, sparkles and themed dust.
--   Mythic     all of that plus a floating part, a see-through aura, shimmer and trails.
-- Characters paint in body template coordinates, always facing right (the _flip anims are mirrors): ctx.up = upper
-- body rows 1..24 (moves with the body), ctx.legs = leg rows 1..8. Items paint in their Templates.Items grid.
-- Stamps: " " keeps a cell, "." clears it. Soft slots (alpha) are see-through and never outlined.
local Palettes = require(script.Parent.Palettes)

local SkinArt = { Characters = {}, Items = { Blaster = {}, Pickaxe = {} }, Fx = {} }

local TAU = 2 * math.pi

local function rgb(r, g, b)
	return Color3.fromRGB(r, g, b)
end
local function ramp(r, g, b)
	return Palettes.Ramp(rgb(r, g, b))
end
local function flat(r, g, b)
	local c = rgb(r, g, b)
	return { base = c, shade = c, light = c }
end
local function soft(r, g, b, a)
	local c = rgb(r, g, b)
	return { base = c, shade = c, light = c, alpha = a }
end

-- Stable pseudo-random 0..1 per cell (camo, sprinkles, star fields).
local function hash(x, y, s)
	local v = math.sin(x * 12.9898 + y * 78.233 + (s or 0) * 37.719) * 43758.5453
	return v - math.floor(v)
end

---------------------------------------------------------------------------------------------------
-- Character helpers
---------------------------------------------------------------------------------------------------
local function phase(ctx)
	return (ctx.i - 1) / math.max(1, ctx.n)
end

local function streaming(ctx)
	return ctx.anim == "run" or ctx.anim == "slidein" or ctx.anim == "slide" or ctx.anim == "slideout"
end

-- droop (rows per column) and wave amplitude of trailing cloth for an anim.
local function clothStyle(ctx)
	if ctx.anim == "idle" then
		return 0.55, 0.5
	elseif ctx.anim == "walk" then
		return 0.35, 0.9
	elseif ctx.anim == "slide" or ctx.anim == "slidein" then
		return -0.15, 0.8
	end
	return 0.08, 1.1
end

-- A cloth ribbon (scarf tail) from (x0, y0) trailing left: `thick` rows tall near the neck, one row thinner along
-- the tail, and a forked tip.
local function ribbon(u, x0, y0, len, droop, amp, ph, letter, thick)
	thick = thick or 2
	for k = 0, len - 1 do
		local x = x0 - k
		local y = y0 + math.floor(k * droop + 0.5) + math.round(amp * math.sin(ph * TAU + k * 0.8) * math.min(1, k / 3))
		local t = if k < len * 0.6 then thick else math.max(1, thick - 1)
		if k == len - 1 and t >= 2 then
			u:set(x, y, letter)
			u:set(x, y + t, letter)
		else
			for r = 0, t - 1 do
				u:set(x, y + r, letter)
			end
		end
	end
end

-- Cape hanging behind the body (idle / walk): it shows at both sides and between the legs, the hem sways.
-- paint(x, y, edge, k) -> letter; edge = "side" | "hem" | nil.
local function capeHanging(u, ctx, paint)
	local i = ctx.i
	local walk = ctx.anim == "walk"
	local sway = if walk then ({ 1, 2, 1, 2 })[i] or 1 else ({ 0, 0, 1, 1 })[i] or 0
	for y = 14, 29 do
		local k = y - 14
		local L = 3 - k // 4
		local R = 21 + k // 6
		if y >= 21 then
			L -= sway
			R -= if walk then 1 else sway
		end
		for x = L, R do
			if not (y == 29 and (x + i) % 3 == 0) then
				local edge = if x == L or x == R then "side" elseif y >= 28 then "hem" else nil
				u:set(x, y, paint(x, y, edge, nil))
			end
		end
	end
end

-- Cape streaming out behind (run / slide): a waving flag to the left of the shoulders, tapered at the tip.
local function capeStream(u, ctx, paint)
	local i = ctx.i
	local n = math.max(ctx.n, 1)
	local rise = if ctx.anim == "slide" or ctx.anim == "slidein" then 1 else 0
	for k = 0, 11 do
		local x = 5 - k
		local wave = math.round(1.2 * math.sin((i - 1) / n * TAU + k * 0.6) * math.min(1, k / 4))
		local top = 14 + k // 3 + wave - rise * (k // 2)
		local bottom = 22 + k // 4 + wave - rise * (k // 2)
		if k >= 8 then
			top += k - 7
			bottom -= (k - 7) // 2
		end
		for y = top, bottom do
			local edge = if y == bottom or k == 11 then "hem" elseif y == top then "top" else nil
			u:set(x, y, paint(x, y, edge, k))
		end
	end
end

local function cape(u, ctx, paint)
	if streaming(ctx) then
		capeStream(u, ctx, paint)
	else
		capeHanging(u, ctx, paint)
	end
end

-- Twinkling stars on the cells whose letter is in `letters` (region in view coordinates).
local function starfield(view, letters, i, density, seed, x1, y1, x2, y2)
	view:each(function(x, y, c)
		if letters[c] and hash(x, y, seed) < density then
			if (math.floor(hash(x, y, seed + 1) * 3) + i) % 3 ~= 0 then
				return if hash(x, y, seed + 2) < 0.45 then "z" else "Z"
			end
		end
		return nil
	end, x1, y1, x2, y2)
end

---------------------------------------------------------------------------------------------------
-- Characters (keys = Palettes.Characters ids = CosmeticConfig keys)
---------------------------------------------------------------------------------------------------

-- Forest Ranger (Uncommon): campaign hat with a leaf in the band, bandolier strap.
SkinArt.Characters.Forest = {
	pad = { x = 0, top = 5 },
	palette = {
		T = ramp(146, 112, 64), -- hat felt
		k = ramp(72, 48, 30), -- band and strap
		F = ramp(104, 192, 80), -- leaf
		f = ramp(214, 228, 96), -- leaf tip
	},
	front = function(_, ctx)
		local u = ctx.up
		u:line(18, 15, 8, 22, "k")
		u:stamp(1, -1, {
			"          TTTT          ",
			"         TTTTTT         ",
			"        TTTTTTTT        ",
			"       kkkkkkkkkk       ",
			"  TTTTTTTTTTTTTTTTTTTT  ",
			"   TTTT          TTTT   ",
		})
		u:stamp(17, -3, {
			"   f",
			"  Ff",
			" FF ",
			" F  ",
			"F   ",
		})
	end,
}

-- Crimson Ace (Uncommon): a leather flight cap with ear flaps and amber goggles, a white silk scarf streaming behind.
SkinArt.Characters.Crimson = {
	pad = { x = 7, top = 1 },
	palette = {
		L = ramp(98, 58, 36), -- leather cap
		k = ramp(62, 36, 24), -- seams
		f = ramp(238, 222, 190), -- fleece trim
		M = ramp(92, 94, 108), -- goggle rims
		g = ramp(255, 184, 70), -- amber lenses
		C = ramp(250, 248, 240), -- silk scarf
	},
	back = function(_, ctx)
		local droop, amp = clothStyle(ctx)
		ribbon(ctx.up, 6, 14, if streaming(ctx) then 14 else 11, droop, amp * 1.3, phase(ctx), "C", 3)
	end,
	front = function(_, ctx)
		local u = ctx.up
		u:stamp(1, 1, {
			"       LLLLkkLLLL       ",
			"     LLLLLLkkLLLLLL     ",
			"    LLLMMMMLLMMMMLLL    ",
			"    LLLMWgMMMMWgMLLL    ",
			"    LLLMggMLLMggMLLL    ",
			"    LLLMMMMLLMMMMLLL    ",
			"    ffffffffffffffff    ",
			"    LLf          fLL    ",
			"    LLf          fLL    ",
			"    LLf          fLL    ",
			"    LLf          fLL    ",
			"    LLLf        fLLL    ",
			"    kLLf        fLLk    ",
			"      CCCCCCCCCCCC      ",
			"      CCC               ",
		})
	end,
}

-- Tidecaller (Rare): a breaking-wave crest of hair, fin ears, scallop-shell pauldrons, coral sash, pearl belt.
SkinArt.Characters.Ocean = {
	pad = { x = 2, top = 7 },
	palette = {
		h = ramp(70, 172, 210), -- wave water
		f = ramp(228, 248, 255), -- foam
		n = ramp(56, 186, 198), -- fins
		c = ramp(252, 196, 180), -- shell
		r = ramp(214, 116, 122), -- shell ribs
		p = flat(250, 248, 236), -- pearls
	},
	front = function(_, ctx)
		local u = ctx.up
		u:stamp(1, -5, {
			"         hhhhhff        ",
			"       hhhhhhhhhff      ",
			"      hHHHhh    hff     ",
			"     hHHHh       ff     ",
			"     hHHHh         f    ",
			"      hHHHh             ",
			"      hHHHHhh           ",
		})
		for _, p in { { 7, 3 }, { 8, 3 }, { 9, 4 }, { 14, 3 }, { 15, 3 }, { 16, 4 }, { 17, 5 }, { 6, 6 } } do
			u:set(p[1], p[2], "h")
		end
		u:stamp(1, 6, {
			" n                    n ",
			" nn                  nn ",
			"  nn                nn  ",
			"   n                n   ",
			"   n                n   ",
		})
		for x = 6, 19 do
			if x % 2 == 0 then
				u:set(x, 18, "p")
			end
		end
		u:line(18, 15, 8, 22, "A")
		u:line(17, 15, 7, 22, "A")
		u:stamp(1, 13, {
			"  ccc              ccc  ",
			" ccrcc            ccrcc ",
			"crcrcrc          crcrcrc",
			" ccccc            ccccc ",
		})
	end,
}

-- Shadow Agent (Epic): deep hood with glowing red eyes, crossed sword hilts, a long red scarf that flutters.
SkinArt.Characters.Shadow = {
	pad = { x = 7, top = 3 },
	idleFrames = 4,
	palette = {
		h = ramp(54, 46, 78), -- hood
		m = ramp(22, 18, 30), -- face shadow
		r = flat(255, 56, 72), -- eye glow
		R = flat(150, 16, 40), -- eye glow, lower edge
		f = ramp(208, 30, 54), -- scarf
		k = ramp(60, 40, 48), -- grips
		i = ramp(200, 210, 226), -- steel
		a = ramp(210, 170, 84), -- guards
	},
	back = function(_, ctx)
		local u = ctx.up
		u:stamp(-1, 7, {
			"i                        i",
			" k                      k ",
			"  k                    k  ",
			"   k                  k   ",
			"    a                a    ",
		})
		local droop, amp = clothStyle(ctx)
		local long = streaming(ctx)
		ribbon(u, 6, 13, if long then 14 else 11, droop, amp, phase(ctx), "f", 3)
		ribbon(u, 6, 17, if long then 10 else 7, droop + 0.1, amp, phase(ctx) + 0.3, "f", 2)
	end,
	front = function(_, ctx)
		local u = ctx.up
		u:line(18, 15, 8, 22, "Q")
		for _, x in { 4, 5, 20, 21 } do
			u:set(x, 16, "Q")
		end
		u:stamp(1, 0, {
			"         hhhhhh         ",
			"       hhhhhhhhhh       ",
			"     hhhhhhhhhhhhhh     ",
			"    hhhhhhhhhhhhhhhh    ",
			"   hhhhhhhhhhhhhhhhhh   ",
			"   hhhhhhhhhhhhhhhhhh   ",
			"   hhhhhhhhhhhhhhhhhh   ",
			"   hhhhmmmmmmmmmmhhhh   ",
			"   hhhmmrrmmmmrrmmhhh   ",
			"   hhhmmmRmmmmRmmmhhh   ",
			"   hhhmmmmmmmmmmmmhhh   ",
			"   hhhmmmmmmmmmmmmhhh   ",
			"   hhhhmmmmmmmmmmhhhh   ",
			"    hhhhhhhhhhhhhhhh    ",
			"      ffffffffffff      ",
		})
		ctx.legs:each(function(_, y, c)
			if c == "Q" and (y == 2 or y == 4) then
				return "m"
			end
			return nil
		end, 1, 1, 24, 8)
	end,
}

-- Golden Hero (Legendary): gold great helm with a glowing T-visor and a swaying plume, big pauldrons, a lion-red
-- crest, gauntlets and greaves, and a gold-trimmed red cape that sways, flutters and streams.
local GOLD_HELM = {
	"        gggwwggg        ",
	"      gggggwwggggg      ",
	"    gggggggwwggggggg    ",
	"   ggggggggwwgggggggg   ",
	"   ggggggggwwgggggggg   ",
	"   ggggggggwwgggggggg   ",
	"   wwwwwwwwwwwwwwwwww   ",
	"   ggEEEyyEEEEyyEEEgg   ",
	"   ggggggggEEgggggggg   ",
	"   ggggggggEEgggggggg   ",
	"   gggggggggggggggggg   ",
	"    gggggggggggggggg    ",
	"     wwwwwwwwwwwwww     ",
}
local GOLD_PLUME = {
	"       LLll     ",
	"     LLllllll   ",
	"   LLlllllllll  ",
	"  Llll   llllll ",
	" Ll       lllll ",
	"          llll  ",
	"           ll   ",
}
local function goldPlume(u, ctx)
	local shear
	if ctx.anim == "idle" then
		shear = ({ 0, 0, -1, -1 })[ctx.i] or 0
	elseif ctx.anim == "walk" then
		shear = ({ -1, -2, -1, -2 })[ctx.i] or -1
	elseif ctx.anim == "run" then
		shear = -3 - ctx.i % 2
	else
		shear = -4
	end
	for j, row in GOLD_PLUME do
		local y = j - 7
		for k = 1, #row do
			local c = string.sub(row, k, k)
			if c ~= " " then
				u:set(k + math.round(shear * -y / 6), y, c)
			end
		end
	end
end

SkinArt.Characters.Gold = {
	pad = { x = 7, top = 8 },
	idleFrames = 4,
	palette = {
		g = ramp(248, 198, 64), -- armour gold
		w = ramp(252, 246, 226), -- ivory trim
		y = flat(255, 246, 176), -- visor glow, gems
		c = ramp(194, 28, 46), -- cape
		l = ramp(234, 46, 56), -- plume
		L = ramp(255, 132, 116), -- plume tips
		r = ramp(198, 26, 42), -- crest
	},
	back = function(_, ctx)
		local u = ctx.up
		cape(u, ctx, function(_, _, edge)
			return if edge then "g" else "c"
		end)
		goldPlume(u, ctx)
	end,
	front = function(_, ctx)
		local u = ctx.up
		u:recolor({ S = "g" }, 1, 15, 24, 24) -- gauntlets
		u:stamp(1, 1, GOLD_HELM)
		u:stamp(1, 13, {
			"   ggg            ggg   ",
			" gggggg          gggggg ",
			"ggggggg          ggggggg",
			"wwwwww            wwwwww",
		})
		u:stamp(1, 15, {
			"          rrrr          ",
			"         rryyrr         ",
			"          rrrr          ",
			"           yy           ",
		})
		ctx.legs:each(function(_, y, c)
			if c == "Q" then
				return if y == 2 then "w" else "g"
			end
			return nil
		end, 1, 1, 24, 8)
	end,
}

-- Void Monarch (Mythic): a void face with starlight eyes inside a gold-trimmed hood, a floating crown, a tall
-- collar, a star-cloth cape and tabard that twinkle, two orbiting motes and a see-through violet aura.
local VOID_HOOD = {
	"       hhhhhhhhhh       ",
	"     hhhhhhhhhhhhhh     ",
	"    hhhhhhhhhhhhhhhh    ",
	"   hhhhhhhhhhhhhhhhhh   ",
	"   hhhhhgggggggghhhhh   ",
	"   hhhhgvvvvvvvvghhhh   ",
	"   hhhgvvvvvvvvvvghhh   ",
	"   hhhgvvvvvvvvvvghhh   ",
	"   hhhgvzzvvvvzzvghhh   ",
	"   hhhgvllvvvvllvghhh   ",
	"   hhhgvvvvvvvvvvghhh   ",
	"   hhhgvvvvvvvvvvghhh   ",
	"    hhhgvvvvvvvvghhh    ",
}
local VOID_CROWN = {
	"m  MM  m",
	"g gggg g",
	"gggggggg",
	"gmgMMgmg",
}
local VOID_FACE_STARS = { { 12, 7 }, { 16, 7 }, { 9, 12 }, { 13, 11 }, { 15, 12 } }

local function voidCloth(i)
	return function(x, y, edge, k)
		if k and k >= 9 then
			return "q"
		end
		if edge == "hem" then
			return "g"
		end
		if hash(x, y, 5) < 0.13 then
			return if (math.floor(hash(x, y, 6) * 3) + i) % 3 == 0 then "k" else "z"
		end
		return "k"
	end
end

local function voidMotes(ctx, front)
	local u = ctx.up
	local ph = phase(ctx)
	for k = 0, 1 do
		local a = (ph + k * 0.5 + 0.06) * TAU
		local s = math.sin(a)
		if (s >= 0) == front then
			local x = math.round(12.5 + 12 * math.cos(a))
			local y = math.round(15 + 3 * s - k * 5)
			u:set(x, y, "O")
			u:set(x - 1, y, "o")
			u:set(x + 1, y, "o")
			u:set(x, y - 1, "o")
			u:set(x, y + 1, "o")
		end
	end
end

SkinArt.Characters.Void = {
	pad = { x = 8, top = 11 },
	idleFrames = 4,
	palette = {
		h = ramp(80, 38, 138), -- hood
		v = flat(14, 6, 32), -- void face
		z = flat(255, 255, 255), -- stars, eyes
		Z = flat(178, 162, 255), -- dim stars
		l = flat(196, 160, 255), -- eye glow
		g = ramp(252, 208, 92), -- gold
		m = flat(255, 84, 200), -- gems
		M = flat(110, 230, 255),
		k = ramp(42, 18, 88), -- star cloth
		o = flat(214, 190, 255), -- motes
		O = flat(255, 255, 255),
		q = soft(120, 64, 220, 0.5), -- cape tail fading out
		u = soft(150, 80, 255, 0.34), -- aura
		U = soft(150, 80, 255, 0.15),
	},
	back = function(_, ctx)
		local u = ctx.up
		cape(u, ctx, voidCloth(ctx.i))
		-- tall collar behind the hood
		for y = 7, 14 do
			local L = 2 + math.max(0, y - 11)
			local R = math.min(5 + (y - 11), 7)
			for x = L, math.max(L, R) do
				local c = if x == L then "g" else "k"
				u:set(x, y, c)
				u:set(25 - x, y, c)
			end
		end
		voidMotes(ctx, false)
	end,
	front = function(_, ctx)
		local u, i = ctx.up, ctx.i
		-- star-cloth robe: stars on the tunic, a tabard that swings between the legs
		starfield(u, { P = true }, i, 0.1, 31, 1, 14, 24, 24)
		u:set(12, 18, "M")
		u:set(13, 18, "M")
		local swing = 0
		if ctx.anim == "walk" then
			swing = ({ 0, 1, 0, -1 })[i] or 0
		elseif streaming(ctx) then
			swing = -1
		end
		local bottom = if ctx.anim == "slide" or ctx.anim == "slidein" then 24 else 28
		for y = 19, bottom + 2 do
			local dx = if y >= 24 then swing else 0
			local x1, x2 = 10, 15
			if y == bottom + 1 then
				x1, x2 = 11, 14
			elseif y == bottom + 2 then
				x1, x2 = 12, 13
			end
			for x = x1, x2 do
				local edge = y >= bottom
				local c = if edge then "g" else "k"
				if not edge and hash(x, y, 9) < 0.18 and (y + i) % 2 == 0 then
					c = "z"
				end
				u:set(x + dx, y, c)
			end
		end
		u:stamp(1, 1, VOID_HOOD)
		for k, p in VOID_FACE_STARS do
			if (k + i) % 3 ~= 0 then
				u:set(p[1], p[2], if k == 2 then "z" else "Z")
			end
		end
		-- floating crown, bobbing
		local bob
		if ctx.anim == "idle" then
			bob = ({ 0, -1, -1, 0 })[i] or 0
		else
			bob = if i % 2 == 0 then -1 else 0
		end
		u:stamp(9, -6 + bob, VOID_CROWN)
		voidMotes(ctx, true)
	end,
	post = function(g, ctx)
		g:halo("u", 2)
		if ctx.i % 2 == 0 then
			g:halo("U", 1, function(c)
				return c == "u"
			end)
		end
	end,
}

---------------------------------------------------------------------------------------------------
-- Items. Anchors per blaster (template coordinates): body = receiver rect { x1, y1, x2, y2 }, muzzle = the muzzle
-- pixel, rear = the back top corner, mount = where a part sits on top (its bottom row), sight = the sight spot,
-- drip = the first empty cell under the muzzle.
---------------------------------------------------------------------------------------------------
SkinArt.Anchors = {
	PixelPistol = { body = { 4, 4, 15, 5 }, muzzle = { 18, 5 }, rear = { 4, 4 }, mount = { 10, 3 }, sight = { 12, 3 }, drip = { 18, 6 } },
	RapidRepeater = { body = { 4, 4, 15, 5 }, muzzle = { 22, 5 }, rear = { 2, 4 }, mount = { 10, 3 }, sight = { 13, 3 }, drip = { 22, 6 }, mag = { 9, 9, 11, 10 } },
	BurstBlaster = { body = { 4, 4, 19, 5 }, muzzle = { 24, 5 }, rear = { 2, 4 }, mount = { 11, 3 }, sight = { 16, 3 }, drip = { 24, 6 }, mag = { 11, 7, 13, 9 } },
	ScatterCannon = { body = { 5, 3, 21, 7 }, muzzle = { 24, 5 }, rear = { 3, 4 }, mount = { 12, 2 }, sight = { 18, 2 }, drip = { 23, 8 }, mag = { 12, 9, 19, 9 } },
	LongLaser = { body = { 4, 5, 12, 7 }, muzzle = { 28, 6 }, rear = { 2, 5 }, mount = { 5, 4 }, sight = { 10, 2 }, drip = { 28, 8 } },
}

-- Jungle Camo (Uncommon): blotch camo, cloth-wrapped barrel, a leaf tucked in at the back.
SkinArt.Items.Blaster.Jungle = {
	pad = { 0, 0, 1, 0 },
	palette = {
		M = ramp(100, 130, 62),
		n = ramp(52, 86, 40),
		o = ramp(160, 138, 88),
		K = ramp(84, 60, 38),
		c = ramp(200, 180, 124),
		G = ramp(176, 230, 110),
		l = ramp(96, 180, 64),
	},
	paint = function(v, ctx)
		local a = ctx.a
		local x2 = a.body[3]
		v:each(function(x, y, c)
			if c == "M" then
				local h = hash(x // 3, (y + x // 5) // 2, 11)
				return if h < 0.34 then "n" elseif h < 0.56 then "o" else nil
			elseif c == "K" and x > x2 and x % 2 == 0 then
				return "c"
			end
			return nil
		end)
		local rx, ry = a.rear[1], a.rear[2]
		v:set(rx + 2, ry - 1, "l")
		v:set(rx + 3, ry - 1, "l")
		v:set(rx + 3, ry - 2, "l")
		v:set(rx + 4, ry - 2, "l")
	end,
}

-- Candy Swirl (Rare): candy-cane stripes, mint gummy grip with sprinkles, a lollipop sight.
SkinArt.Items.Blaster.Candy = {
	pad = { 0, 0, 3, 0 },
	palette = {
		w = ramp(255, 244, 248),
		p = ramp(240, 64, 106),
		K = ramp(104, 214, 172),
		G = ramp(255, 232, 120),
		y = flat(255, 222, 70),
		b = flat(90, 184, 255),
		q = flat(255, 120, 206),
	},
	paint = function(v, ctx)
		v:each(function(x, y, c)
			if c == "M" then
				return if (x + y) % 4 < 2 then "p" else "w"
			elseif c == "K" and hash(x, y, 3) < 0.22 then
				local h = hash(x, y, 4)
				return if h < 0.33 then "y" elseif h < 0.66 then "b" else "q"
			end
			return nil
		end)
		local sx, sy = ctx.a.sight[1], ctx.a.sight[2]
		v:set(sx, sy, "w")
		v:stamp(sx - 1, sy - 3, { "wpp", "pwp", "ppw" })
	end,
}

-- Toxic Glow (Epic): black hazard casing, a glass canister of glowing goo with rising bubbles, pulsing vents and
-- coil rings, goo dripping from the muzzle, a soft green glow.
local TOXIC_BUBBLES = {
	{ { -1, -1 } },
	{ { -1, -2 }, { 1, -1 } },
	{ { -1, -3 }, { 1, -2 }, { 0, -1 } },
	{ { 1, -3 }, { 0, -2 } },
}
SkinArt.Items.Blaster.Toxic = {
	pad = { 1, 2, 5, 5 },
	frames = 4,
	fps = 6,
	palette = {
		M = ramp(52, 58, 62),
		K = ramp(30, 32, 36),
		y = ramp(240, 202, 40),
		i = ramp(160, 170, 180),
		L = flat(150, 255, 60),
		l = flat(62, 156, 40),
		b = flat(228, 255, 200),
		G = flat(190, 255, 110),
		h = soft(140, 255, 60, 0.3),
	},
	paint = function(v, ctx)
		local a, i = ctx.a, ctx.i
		local x1, y1, x2, y2 = a.body[1], a.body[2], a.body[3], a.body[4]
		v:each(function(x, y, c)
			if c == "M" and x <= x1 + 3 and y >= y1 and (x + y) % 4 < 2 then
				return "y"
			end
			if c == "M" and x > x2 and x % 3 == 0 then
				return if (x // 3 + i) % 2 == 0 then "L" else "l"
			end
			if c == "K" and x > x2 and y >= y1 and y <= y2 + 1 then
				return if (x + i) % 2 == 0 then "L" else "l"
			end
			return nil
		end)
		local mx, my = a.mount[1], a.mount[2]
		v:stamp(mx - 2, my - 4, {
			" iii ",
			"iLLLi",
			"iLLLi",
			"iLLLi",
			"iiiii",
		})
		for _, p in TOXIC_BUBBLES[i] do
			v:set(mx + p[1], my + p[2], "b")
		end
		-- goo pipe from the canister along the top, a pulse running through it
		for x = mx + 3, x2 - 1 do
			v:set(x, y1 - 1, if (x - i) % 3 == 0 then "L" else "i")
		end
		-- glowing energy cell in the magazine
		if a.mag then
			local gx1, gy1, gx2, gy2 = a.mag[1], a.mag[2], a.mag[3], a.mag[4]
			for y = gy1, gy2 do
				for x = gx1, gx2 do
					local rim = gy1 ~= gy2 and (x == gx1 or x == gx2 or y == gy2)
					if gy1 == gy2 then
						v:set(x, y, if (x + i) % 2 == 0 then "L" else "i")
					else
						v:set(x, y, if rim then "i" elseif (y + i) % 2 == 0 then "L" else "l")
					end
				end
			end
		end
		v:set(a.muzzle[1], a.muzzle[2], "G")
		local dx, dy = a.drip[1], a.drip[2]
		v:set(dx, dy, "L")
		if i == 2 then
			v:set(dx, dy + 1, "L")
		elseif i == 3 then
			v:set(dx, dy + 2, "L")
		elseif i == 4 then
			v:set(dx, dy + 3, "l")
		end
		ctx.canvas:halo("h", 2, function(c)
			return c == "L" or c == "G" or c == "b"
		end)
	end,
}

-- Gilded (Legendary): engraved gold, ivory grip, a ruby in a bezel, angel wings over the stock, a crown sight, a
-- flared muzzle and a shine that sweeps across.
SkinArt.Items.Blaster.Gilded = {
	pad = { 5, 2, 6, 1 },
	frames = 8,
	fps = 12,
	palette = {
		M = ramp(246, 194, 64),
		e = ramp(178, 112, 26),
		K = ramp(166, 108, 34),
		v = ramp(250, 240, 214),
		j = ramp(226, 26, 66),
		f = ramp(255, 252, 240),
		W = flat(255, 255, 244),
		h = flat(255, 248, 206),
		G = flat(255, 236, 160),
	},
	paint = function(v, ctx)
		local a, i = ctx.a, ctx.i
		local x1, y1, x2, y2 = a.body[1], a.body[2], a.body[3], a.body[4]
		v:each(function(x, y, c)
			if c == "M" and x >= x1 and x <= x2 and y >= y1 and y <= y2 and (x + (y - y1) * 2) % 4 == 1 then
				return "e"
			end
			if c == "K" and y > y2 then
				return "v"
			end
			return nil
		end)
		local cx, cy = (x1 + x2) // 2, y1 + (y2 - y1) // 2
		v:rect(cx - 1, cy, cx + 1, cy + 1, "e")
		v:set(cx, cy, "j")
		v:set(cx, cy + 1, "j")
		local rx, ry = a.rear[1], a.rear[2]
		v:stamp(rx - 5, ry - 5, {
			"f      ",
			"Mf     ",
			"Mff    ",
			"MMfff  ",
			" MMffff",
		})
		local sx, sy = a.sight[1], a.sight[2]
		v:stamp(sx - 2, sy - 1, { "M j M", "MMMMM" })
		local ux, uy = a.muzzle[1], a.muzzle[2]
		v:rect(ux + 1, uy - 1, ux + 1, uy + 1, "M")
		v:set(ux + 1, uy, "G")
		if i <= 6 then
			local p = math.floor((i - 1) * (ctx.w + 14) / 5) - 4
			v:each(function(x, y, c)
				if (c == "M" or c == "e" or c == "K" or c == "f") and (x + y == p or x + y == p + 1) then
					return "h"
				end
				return nil
			end)
		end
		if i == 7 then
			v:set(cx, cy, "W")
		end
	end,
}

-- Galaxy (Mythic): a nebula body that shimmers, twinkling stars, crystal shards, a glowing core with an orbiting
-- spark, a four-point star at the muzzle and a soft violet halo.
local GALAXY_RING = { { 0, -1 }, { 1, -1 }, { 2, 0 }, { 2, 1 }, { 1, 2 }, { 0, 2 }, { -1, 1 }, { -1, 0 } }
SkinArt.Items.Blaster.Galaxy = {
	pad = { 2, 5, 5, 4 },
	frames = 8,
	fps = 8,
	palette = {
		n = ramp(46, 26, 110),
		m = ramp(160, 54, 180),
		c = ramp(46, 114, 210),
		z = flat(255, 255, 255),
		K = ramp(28, 18, 58),
		x = ramp(166, 232, 255),
		X = flat(236, 252, 255),
		o = flat(255, 236, 255),
		O = flat(120, 240, 255),
		G = flat(255, 250, 214),
		u = soft(150, 90, 255, 0.32),
		U = soft(150, 90, 255, 0.15),
	},
	paint = function(v, ctx)
		local a, i = ctx.a, ctx.i
		local x1, y1, x2, y2 = a.body[1], a.body[2], a.body[3], a.body[4]
		local t = (i - 1) / 8 * TAU
		v:each(function(x, y, c)
			if c == "M" then
				if hash(x, y, 21) < 0.14 and (math.floor(hash(x, y, 22) * 4) + i) % 4 ~= 0 then
					return "z"
				end
				local s = math.sin(x * 0.45 + y * 0.7 - t)
				return if s > 0.5 then "m" elseif s < -0.45 then "c" else "n"
			end
			return nil
		end)
		local function shard(x, y, h, lean)
			for k = 0, h - 1 do
				local sx = x + math.floor(k * lean)
				v:set(sx, y - k, if k == h - 1 then "X" else "x")
				if k < h - 2 then
					v:set(sx + 1, y - k, "x")
				end
			end
		end
		local mx, my = a.mount[1], a.mount[2]
		shard(mx - 2, my, 3, -0.5)
		shard(mx + 1, my, 4, -0.34)
		local bx, by = x2 - 1, y2 + 1
		while v:get(bx, by) ~= "." and by < y2 + 6 do
			by += 1
		end
		v:set(bx, by, "x")
		v:set(bx, by + 1, "X")
		local cx = (x1 + x2) // 2
		v:rect(cx, y1, cx + 1, y1 + 1, "o")
		local r = GALAXY_RING[(i - 1) % #GALAXY_RING + 1]
		v:set(cx + r[1], y1 + r[2], "O")
		local ux, uy = a.muzzle[1] + 1, a.muzzle[2]
		local rad = if i % 2 == 1 then 1 else 2
		v:set(ux, uy, "G")
		for k = 1, rad do
			local c = if k == 2 then "z" else "G"
			v:set(ux + k, uy, c)
			v:set(ux, uy - k, c)
			v:set(ux, uy + k, c)
		end
		ctx.canvas:halo("u", 2)
		if i % 2 == 0 then
			ctx.canvas:halo("U", 1, function(c)
				return c == "u"
			end)
		end
	end,
}

-- Pickaxes (Templates.Items.Pickaxe, 16x16): head M rows 2..4, handle H from (12..13, 5) down to (4..5, 14).

-- Copper (Uncommon): copper head with rivets, banded collar, leather-wrapped grip.
SkinArt.Items.Pickaxe.Copper = {
	palette = {
		M = ramp(208, 122, 66),
		H = ramp(58, 42, 38),
		r = flat(255, 214, 160),
		l = ramp(134, 84, 46),
		e = ramp(150, 74, 36),
	},
	paint = function(v)
		v:each(function(_, y, c)
			if c == "H" and y >= 9 and y % 2 == 1 then
				return "l"
			end
			return nil
		end)
		v:set(8, 3, "r")
		v:set(11, 3, "r")
		v:set(12, 5, "e")
		v:set(13, 5, "e")
	end,
}

-- Frostbite (Rare): an ice-crystal head with spikes and icicles, frost bands, a snowflake glint.
SkinArt.Items.Pickaxe.Frost = {
	pad = { 1, 1, 2, 0 },
	palette = {
		M = ramp(150, 222, 248),
		i = ramp(214, 246, 255),
		b = ramp(80, 150, 224),
		H = ramp(112, 86, 60),
		w = ramp(232, 248, 255),
		W = flat(255, 255, 255),
	},
	paint = function(v)
		v:each(function(x, y, c)
			if c == "M" then
				if y == 2 then
					return "i"
				end
				if (x + y) % 5 == 0 then
					return "b"
				end
			elseif c == "H" and (y == 8 or y == 11) then
				return "w"
			end
			return nil
		end)
		for _, p in { { 8, 1 }, { 10, 0 }, { 10, 1 }, { 12, 1 }, { 2, 4 }, { 1, 4 }, { 14, 3 }, { 4, 5 }, { 4, 6 }, { 6, 5 }, { 9, 5 } } do
			v:set(p[1], p[2], "i")
		end
		v:set(9, 3, "W")
	end,
}

-- Lava Breaker (Epic): jagged obsidian with a molten crack that pulses, a glowing ring, a lava drip, rising
-- embers and a heat glow.
local LAVA_EMBERS = {
	{ { 5, -1 }, { 12, -1 } },
	{ { 6, -2 }, { 11, -2 } },
	{ { 6, -3 }, { 12, -3 } },
	{ { 7, -4 }, { 11, -4 } },
}
SkinArt.Items.Pickaxe.Lava = {
	pad = { 2, 1, 5, 2 },
	frames = 4,
	fps = 6,
	palette = {
		M = ramp(50, 42, 58),
		H = ramp(42, 36, 48),
		L = flat(255, 150, 40),
		l = flat(188, 58, 22),
		y = flat(255, 238, 150),
		e = soft(255, 176, 70, 1),
		h = soft(255, 110, 30, 0.3),
	},
	paint = function(v, ctx)
		local i = ctx.i
		for _, p in { { 8, 1 }, { 11, 1 }, { 2, 3 }, { 2, 4 }, { 1, 4 }, { 14, 3 }, { 5, 2 } } do
			v:set(p[1], p[2], "M")
		end
		local hot = ({ "L", "y", "L", "l" })[i] or "L"
		for _, p in { { 3, 4 }, { 4, 3 }, { 5, 4 }, { 6, 3 }, { 7, 3 }, { 8, 4 }, { 9, 3 }, { 10, 2 }, { 11, 3 }, { 12, 4 } } do
			v:set(p[1], p[2], hot)
		end
		v:each(function(_, y, c)
			if c == "H" and y == 8 then
				return if i % 2 == 1 then "L" else "l"
			end
			return nil
		end)
		v:set(6, 5, "L")
		if i == 2 then
			v:set(6, 6, "L")
		elseif i == 3 then
			v:set(6, 7, "L")
		elseif i == 4 then
			v:set(6, 8, "l")
		end
		for _, p in LAVA_EMBERS[i] or {} do
			v:set(p[1], p[2], "e")
		end
		ctx.canvas:halo("h", 2, function(c)
			return c == "L" or c == "y"
		end)
	end,
}

-- Royal Scepter (Legendary): a crowned gold head with a ruby orb, a velvet grip with gold bands, a jewelled pommel
-- and a shine that sweeps across.
SkinArt.Items.Pickaxe.Royal = {
	pad = { 1, 1, 3, 1 },
	frames = 8,
	fps = 12,
	palette = {
		M = ramp(246, 194, 64),
		e = ramp(178, 112, 26),
		H = ramp(126, 42, 178),
		j = ramp(226, 26, 66),
		b = ramp(64, 126, 255),
		W = flat(255, 255, 244),
		h = flat(255, 248, 206),
	},
	paint = function(v, ctx)
		local i = ctx.i
		v:each(function(x, y, c)
			if c == "M" and y == 3 and x % 3 == 0 then
				return "e"
			end
			if c == "H" and y % 3 == 0 then
				return "M"
			end
			return nil
		end)
		v:stamp(7, -1, { "  jj  ", "b MM b", "M MM M" })
		v:rect(9, 3, 10, 4, "j")
		v:set(9, 3, "W")
		v:stamp(3, 15, { "MbM", " M " })
		if i <= 6 then
			local p = math.floor((i - 1) * 30 / 5) - 2
			v:each(function(x, y, c)
				if (c == "M" or c == "e") and (x + y == p or x + y == p + 1) then
					return "h"
				end
				return nil
			end)
		end
	end,
}

-- Prism Pick (Mythic): a floating crystal head that bobs above the handle, rainbow facets that cycle, glowing runes,
-- a spark in the gap and a soft halo.
local PRISM_LIFT = { 2, 2, 3, 3, 3, 2 }
SkinArt.Items.Pickaxe.Prism = {
	pad = { 2, 1, 6, 1 },
	frames = 6,
	fps = 8,
	palette = {
		["1"] = ramp(255, 84, 112),
		["2"] = ramp(255, 164, 64),
		["3"] = ramp(255, 232, 92),
		["4"] = ramp(112, 240, 132),
		["5"] = ramp(92, 210, 255),
		["6"] = ramp(182, 124, 255),
		H = ramp(56, 54, 88),
		r = flat(150, 240, 255),
		W = flat(255, 255, 255),
		s = soft(255, 255, 255, 1),
		u = soft(214, 200, 255, 0.3),
		U = soft(214, 200, 255, 0.14),
	},
	paint = function(v, ctx)
		local i = ctx.i
		local head = {}
		v:each(function(x, y, c)
			if c == "M" then
				table.insert(head, { x, y })
				return "."
			end
			return nil
		end)
		for _, p in { { 2, 4 }, { 14, 3 }, { 10, 1 } } do
			table.insert(head, p)
		end
		v:rect(12, 5, 13, 6, ".")
		local lift = PRISM_LIFT[i] or 2
		for _, p in head do
			v:set(p[1], p[2] - lift, tostring((p[1] + p[2] + i) % 6 + 1))
		end
		v:set(4, 3 - lift, "W")
		v:each(function(x, y, c)
			if c == "H" and (x + y) % 4 == 0 and (y + i) % 2 == 0 then
				return "r"
			end
			return nil
		end)
		v:set(12, 5 - lift + 1, "s")
		ctx.canvas:halo("u", 2)
		if i % 2 == 0 then
			ctx.canvas:halo("U", 1, function(c)
				return c == "u"
			end)
		end
	end,
}

---------------------------------------------------------------------------------------------------
-- Fx: particles and colours by skin (PixelFx spec format; angle 0 = up, 90 = right; effect pixels).
--   Character[skin] = { dust = { colors }, ambient = { every = { min, max } seconds, spec } }
--   Blaster[skin] = { muzzle = spec }      Pickaxe[skin] = { arc = { colors }, hit = spec? }
---------------------------------------------------------------------------------------------------
local function burst(count, colors, angle, speed, size, life, gravity, shape, from)
	return { t = 0, count = count, shape = shape or "square", colors = colors, angle = angle, speed = speed, size = size, life = life, gravity = gravity, from = from }
end

SkinArt.Fx.Character = {
	Shadow = {
		dust = { rgb(74, 52, 100), rgb(38, 30, 52), rgb(232, 52, 72) },
		ambient = {
			every = { 0.7, 1.2 },
			spec = {
				duration = 0.05,
				extent = 48,
				ring = 8,
				bursts = {
					burst(3, { rgb(70, 52, 96), rgb(44, 34, 60) }, { -25, 25 }, { 4, 10 }, { 1, 2 }, { 0.6, 1.0 }, -8, "square", "ring"),
					burst(1, { rgb(255, 60, 80) }, { -40, 40 }, { 8, 16 }, { 1, 1 }, { 0.3, 0.5 }, -10),
				},
			},
		},
	},
	Gold = {
		dust = { rgb(255, 214, 90), rgb(255, 244, 196), rgb(224, 160, 52) },
		ambient = {
			every = { 0.55, 1.0 },
			spec = {
				duration = 0.05,
				extent = 56,
				ring = 12,
				bursts = {
					burst(1, { rgb(255, 240, 150), rgb(255, 255, 230) }, { 0, 360 }, { 0, 3 }, { 1, 1 }, { 0.35, 0.55 }, 0, "star", "ring"),
					burst(2, { rgb(255, 220, 110) }, { -30, 30 }, { 4, 9 }, { 1, 1 }, { 0.4, 0.6 }, -6, "square", "ring"),
				},
			},
		},
	},
	Void = {
		dust = { rgb(170, 110, 255), rgb(90, 50, 170), rgb(255, 255, 255) },
		trail = true, -- Mythic: a stardust trail behind the sprint too
		ambient = {
			every = { 0.25, 0.45 },
			spec = {
				duration = 0.05,
				extent = 60,
				ring = 11,
				bursts = {
					burst(2, { rgb(200, 170, 255), rgb(150, 90, 255), rgb(255, 255, 255) }, { -20, 20 }, { 6, 14 }, { 1, 1 }, { 0.6, 1.0 }, -12, "square", "ring"),
				},
			},
		},
	},
}

SkinArt.Fx.Blaster = {
	Toxic = {
		muzzle = {
			duration = 0.04,
			extent = 32,
			bursts = { burst(7, { rgb(150, 255, 60), rgb(90, 200, 40), rgb(226, 255, 170) }, { 0, 360 }, { 10, 28 }, { 1, 2 }, { 0.25, 0.45 }, 70) },
		},
	},
	Gilded = {
		muzzle = {
			duration = 0.04,
			extent = 36,
			bursts = {
				burst(2, { rgb(255, 226, 120) }, { 0, 360 }, { 12, 26 }, { 1, 1 }, { 0.3, 0.45 }, 20, "star"),
				burst(5, { rgb(255, 214, 90), rgb(255, 250, 210) }, { 0, 360 }, { 14, 32 }, { 1, 2 }, { 0.2, 0.35 }, 30),
			},
		},
	},
	Galaxy = {
		muzzle = {
			duration = 0.04,
			extent = 40,
			bursts = {
				burst(3, { rgb(255, 255, 255), rgb(140, 230, 255), rgb(255, 140, 230) }, { 0, 360 }, { 10, 24 }, { 1, 1 }, { 0.3, 0.5 }, 0, "star"),
				burst(6, { rgb(170, 110, 255), rgb(110, 220, 255) }, { 0, 360 }, { 12, 30 }, { 1, 2 }, { 0.25, 0.4 }, 0),
			},
		},
	},
}

SkinArt.Fx.Pickaxe = {
	Copper = { arc = { rgb(255, 190, 130) } },
	Frost = { arc = { rgb(200, 244, 255), rgb(255, 255, 255) } },
	Lava = {
		arc = { rgb(255, 150, 40), rgb(255, 230, 140) },
		hit = {
			duration = 0.04,
			extent = 32,
			bursts = { burst(6, { rgb(255, 150, 40), rgb(255, 220, 120), rgb(200, 60, 20) }, { -70, 70 }, { 12, 30 }, { 1, 2 }, { 0.3, 0.5 }, 60) },
		},
	},
	Royal = { arc = { rgb(255, 214, 90), rgb(255, 248, 206) } },
	Prism = {
		arc = { rgb(255, 84, 112), rgb(255, 164, 64), rgb(255, 232, 92), rgb(112, 240, 132), rgb(92, 210, 255), rgb(182, 124, 255) },
		hit = {
			duration = 0.04,
			extent = 36,
			bursts = { burst(5, { rgb(255, 84, 112), rgb(255, 232, 92), rgb(92, 210, 255), rgb(182, 124, 255) }, { 0, 360 }, { 10, 26 }, { 1, 1 }, { 0.3, 0.5 }, 0, "star") },
		},
	},
}

---------------------------------------------------------------------------------------------------
-- Walls (keys = Palettes.WallSkins[material] ids). SkinArt.Walls[material][skin] = { frames, fps, palette,
-- face = paint(g, ctx), cap = paint(g, ctx) }. g is the whole face (40x32) or cap (40x6), pre-filled with the
-- material's intact template: the first and last row and column are the outline ring, so designs paint inside
-- x 2..39. ctx = { i, n, kind, material, skin, state }. SpriteForge cuts the damage holes and cracks of dmg1 / dmg2
-- in afterwards, so a design only draws the intact wall. No soft (see-through) pixels on walls: a gap would show
-- the bare part behind the face.
---------------------------------------------------------------------------------------------------
SkinArt.Walls = { Wood = {}, Brick = {}, Metal = {} }

local function inner(g, c)
	g:rect(2, 2, g.w - 1, g.h - 1, c)
end

-- Polyline through points { { x, y }, ... }; fn(x, y, k) -> letter or nil (k counts cells along the line from 0).
local function polyline(g, pts, fn)
	local k = 0
	for p = 1, #pts - 1 do
		local a, b = pts[p], pts[p + 1]
		local n = math.max(math.abs(b[1] - a[1]), math.abs(b[2] - a[2]))
		for s = if p == 1 then 0 else 1, n do
			local t = if n == 0 then 0 else s / n
			local x = math.round(a[1] + (b[1] - a[1]) * t)
			local y = math.round(a[2] + (b[2] - a[2]) * t)
			local c = fn(x, y, k)
			if c then
				g:set(x, y, c)
			end
			k += 1
		end
	end
end

-- A slanted shine band sweeping left to right over frames 1..sweep (none after): cells whose letter is in map get
-- the mapped (brighter) letter.
local function wallShine(g, ctx, map, sweep, width)
	if ctx.i > sweep then
		return
	end
	local span = g.w + g.h * 0.5 + width * 2
	local pos = -width + (ctx.i - 1) / math.max(1, sweep - 1) * span
	g:each(function(x, y, c)
		local d = x + y * 0.5 - pos
		if d >= 0 and d < width then
			return map[c]
		end
		return nil
	end, 2, 2, g.w - 1, g.h - 1)
end

-- A four-point sparkle: core letter at (x, y), arms 1 px long (2 when big).
local function sparkle(g, x, y, big, arm, core)
	g:set(x, y, core)
	for r = 1, if big then 2 else 1 do
		g:set(x - r, y, arm)
		g:set(x + r, y, arm)
		g:set(x, y - r, arm)
		g:set(x, y + r, arm)
	end
end

-- Cells within Manhattan distance r of the seed cells (isSeed(x, y, c)), inside the outline ring:
-- fn(x, y, c, d) -> letter or nil, d = distance to the nearest seed.
local function around(g, isSeed, r, fn)
	local seeds = {}
	for y = 2, g.h - 1 do
		for x = 2, g.w - 1 do
			if isSeed(x, y, g:get(x, y)) then
				seeds[y * 64 + x] = true
			end
		end
	end
	local best = {}
	for key in seeds do
		local sx, sy = key % 64, key // 64
		for dy = -r, r do
			local rem = r - math.abs(dy)
			for dx = -rem, rem do
				local x, y = sx + dx, sy + dy
				local k = y * 64 + x
				if x >= 2 and y >= 2 and x <= g.w - 1 and y <= g.h - 1 and not seeds[k] then
					local d = math.abs(dx) + math.abs(dy)
					if best[k] == nil or d < best[k] then
						best[k] = d
					end
				end
			end
		end
	end
	for k, d in best do
		local x, y = k % 64, k // 64
		local c = fn(x, y, g:get(x, y), d)
		if c then
			g:set(x, y, c)
		end
	end
end

-- Dark Oak (Uncommon): a barn door, planks with a diagonal brace and two riveted iron straps.
SkinArt.Walls.Wood.DarkOak = {
	palette = { I = flat(52, 52, 60), i = flat(106, 106, 118), n = flat(176, 176, 188) },
	face = function(g)
		for t = -2, 2 do
			local c = if t == -2 or t == 2 then "S" elseif t == -1 then "L" else "A"
			g:line(3, 26 + t, 38, 9 + t, c)
		end
		for _, y in { 4, 27 } do
			for x = 2, 39 do
				g:set(x, y, "i")
				g:set(x, y + 1, "I")
			end
			for x = 4, 38, 7 do
				g:set(x, y + 1, "n")
			end
		end
	end,
	cap = function(g)
		for _, x in { 10, 20, 30 } do
			g:rect(x, 2, x, 5, "i")
			g:rect(x + 1, 2, x + 1, 5, "I")
			g:set(x + 1, 3, "n")
		end
	end,
}

-- Cherry Blossom (Rare): pale cherry wood with a dark branch in full bloom and drifting petals.
local function blossom(g, x, y, big)
	if big then
		g:stamp(x - 1, y - 1, { " WP ", "PPYP", "PYPp", " pp " })
	else
		g:stamp(x - 1, y - 1, { " W ", "PYP", " p " })
	end
end

SkinArt.Walls.Wood.CherryBlossom = {
	palette = {
		A = flat(244, 216, 202), B = flat(232, 198, 184), L = flat(252, 236, 226), S = flat(170, 112, 104),
		G = flat(220, 182, 170), N = flat(150, 110, 104),
		K = flat(86, 40, 38), k = flat(140, 72, 62), P = flat(255, 150, 192), p = flat(224, 84, 138),
		W = flat(255, 232, 242), Y = flat(255, 212, 90),
	},
	face = function(g)
		polyline(g, { { 2, 28 }, { 7, 25 }, { 12, 24 }, { 17, 20 }, { 22, 18 }, { 27, 14 }, { 32, 11 }, { 39, 7 } }, function(x, y, k)
			if k < 22 then
				g:set(x, y + 1, "K") -- thicker towards the trunk
				return "k"
			end
			return "K"
		end)
		local twig = function()
			return "K"
		end
		polyline(g, { { 17, 21 }, { 20, 25 }, { 22, 28 } }, twig)
		polyline(g, { { 27, 14 }, { 29, 9 }, { 28, 5 } }, twig)
		polyline(g, { { 12, 24 }, { 10, 19 }, { 11, 16 } }, twig)
		polyline(g, { { 32, 11 }, { 35, 14 } }, twig)
		for _, b in { { 8, 23, true }, { 22, 16, true }, { 29, 7, true }, { 36, 8, true }, { 11, 15 }, { 17, 18 }, { 21, 26 }, { 27, 12 }, { 33, 12 }, { 35, 15 }, { 4, 26 } } do
			blossom(g, b[1], b[2], b[3])
		end
		for _, p in { { 6, 10, "P" }, { 15, 7, "W" }, { 20, 11, "p" }, { 31, 21, "P" }, { 36, 26, "p" }, { 26, 30, "P" }, { 10, 30, "W" }, { 3, 14, "P" } } do
			g:set(p[1], p[2], p[3])
		end
	end,
	cap = function(g)
		for _, x in { 6, 16, 26, 35 } do
			blossom(g, x, 3, false)
		end
	end,
}

-- Haunted Timber (Epic): grey ghost wood carved with a face whose eyes glow and look around, glowing knots and a
-- fog that rolls along the foot.
SkinArt.Walls.Wood.HauntedTimber = {
	frames = 4,
	fps = 5,
	palette = {
		A = flat(136, 142, 148), B = flat(118, 124, 132), L = flat(168, 174, 178), S = flat(58, 64, 70),
		G = flat(98, 104, 112), N = flat(72, 76, 84),
		V = flat(14, 12, 20), E = flat(214, 255, 180), e = flat(104, 226, 110), g = flat(70, 180, 90),
		d = flat(48, 104, 62), F = flat(162, 226, 184), f = flat(96, 156, 124),
	},
	face = function(g, ctx)
		local i = ctx.i
		-- carved face: two hollow eye sockets under angry brows and a long wailing mouth
		local socket = { "  VVVVV  ", " VVVVVVV ", "VVVVVVVVV", "VVVVVVVVV", " VVVVVVV ", "  VVVVV  " }
		g:stamp(7, 8, socket)
		g:stamp(24, 8, socket)
		g:stamp(16, 16, { "  VVVV  ", " VVVVVV ", "VVVVVVVV", "VVVVVVVV", "VVVVVVVV", "VVVVVVVV", "VVVVVVVV", " VVVVVV ", "  VVVV  " })
		if i % 2 == 0 then -- the wail stretches
			g:stamp(16, 25, { "  VVVV  " })
		end
		for t = 0, 1 do
			g:line(5, 5 + t, 14, 7 + t, "V")
			g:line(34, 5 + t, 25, 7 + t, "V")
		end
		local rim = if i == 2 then "g" else "d"
		around(g, function(_, _, c)
			return c == "V"
		end, 1, function()
			return rim
		end)
		-- glowing pupils that look around (narrowed on the last frame)
		local look = ({ 0, 1, 0, -1 })[i]
		for _, ex in { 10, 27 } do
			local px = ex + look
			if i == 4 then
				g:rect(px - 1, 11, px + 2, 11, "e")
				g:rect(px, 11, px + 1, 11, "E")
			else
				g:rect(px - 1, 9, px + 2, 12, "e")
				g:rect(px, 10, px + 1, 11, "E")
				g:set(px - 1, 9, "V")
				g:set(px + 2, 9, "V")
				g:set(px - 1, 12, "V")
				g:set(px + 2, 12, "V")
			end
		end
		-- ectoplasm dripping from the sockets
		for k, x in { 9, 14, 25, 30 } do
			local len = ({ 1, 2, 3, 2 })[(i + k) % 4 + 1]
			for d = 1, len do
				g:set(x, 13 + d, if d == len then "e" else "g")
			end
		end
		-- the wail glows from deep in the throat
		local throat = if i == 2 or i == 4 then "E" else "e"
		g:rect(18, 21, 21, 23, "g")
		g:rect(19, 22, 20, 23, throat)
		for k, p in { { 4, 16 }, { 36, 18 }, { 35, 3 }, { 4, 3 } } do
			local on = (i + k) % 4 < 2
			g:stamp(p[1] - 1, p[2] - 1, { "dgd", if on then "gEg" else "ggg", "dgd" })
		end
		for x = 2, 39 do
			local h = 2 + math.round(1.3 * math.sin((x + i * 3) * 0.45)) + (if hash(x, 7, 0) > 0.75 then 1 else 0)
			for y = 32 - h, 31 do
				g:set(x, y, if y == 32 - h then "F" else "f")
			end
			local s = math.sin((x - i * 4) * 0.3)
			if s > 0.8 then
				g:set(x, 25, "F")
			elseif s > 0.55 then
				g:set(x, 26, "f")
			end
		end
	end,
	cap = function(g, ctx)
		g:recolor({ G = "d" })
		for k, x in { 8, 21, 33 } do
			local on = (ctx.i + k) % 4 < 2
			g:set(x, 3, "g")
			g:set(x, 4, if on then "E" else "g")
			g:set(x - 1, 4, "d")
			g:set(x + 1, 4, "d")
		end
	end,
}

-- Golden Bamboo (Legendary): gold bamboo stalks with nodes, leaves and a red rope lashing; a shine sweeps across.
SkinArt.Walls.Wood.GoldenBamboo = {
	frames = 8,
	fps = 10,
	palette = {
		D = flat(150, 104, 28), Q = flat(226, 178, 60), q = flat(246, 214, 112), H = flat(255, 240, 172),
		N = flat(108, 70, 22), J = flat(84, 160, 56), j = flat(146, 212, 86), R = flat(196, 58, 48),
		r = flat(128, 34, 30), W = flat(255, 253, 230),
	},
	face = function(g, ctx)
		local widths = { 6, 6, 7, 6, 6, 7 }
		local nodes = { 5, 9, 3, 7, 4, 8 }
		local x0 = 2
		for s, w in widths do
			for x = x0, x0 + w - 1 do
				local c = if x == x0 or x == x0 + w - 1 then "D" elseif x == x0 + 1 then "H" elseif x == x0 + 2 then "q" else "Q"
				for y = 2, 31 do
					g:set(x, y, c)
				end
			end
			for y = nodes[s], 31, 9 do
				for x = x0, x0 + w - 1 do
					g:set(x, y, "N")
					if x > x0 and x < x0 + w - 1 then
						g:set(x, y - 1, "q")
					end
				end
			end
			x0 += w
		end
		for x = 2, 39 do
			g:set(x, 20, if x % 4 == 0 then "r" else "R")
			g:set(x, 21, "r")
		end
		g:stamp(18, 19, { " RR ", "RrrR", " rr ", " r r", " r  " })
		local leaf = { "   jj", " jJJJ", "JJJ  ", "J    " }
		for _, p in { { 9, 6 }, { 27, 4 }, { 13, 24 }, { 31, 13 }, { 3, 13 } } do
			g:stamp(p[1], p[2], leaf)
		end
		wallShine(g, ctx, { D = "Q", Q = "q", q = "H", H = "W", N = "Q", J = "j", j = "H" }, 6, 4)
		if ctx.i == 7 then
			sparkle(g, 12, 8, true, "H", "W")
		elseif ctx.i == 8 then
			sparkle(g, 30, 25, true, "H", "W")
		end
	end,
	cap = function(g, ctx)
		inner(g, "J")
		for k = 0, 6 do
			g:stamp(3 + k * 5, 2, { " QQ ", "QNNq", "QNNq", " DD " })
		end
		wallShine(g, ctx, { Q = "q", q = "H", D = "Q", J = "j" }, 6, 4)
	end,
}

-- Ancient Temple (Uncommon): big sandstone blocks and a carved frieze of glyphs.
SkinArt.Walls.Brick.AncientTemple = {
	palette = { T = flat(160, 116, 66), t = flat(104, 70, 40) },
	face = function(g)
		for _, row in { 7, 13, 20, 26 } do
			for x = 2, 39 do
				g:set(x, row, "M")
			end
		end
		for ci, c in { { 2, 6, 0 }, { 8, 12, 6 }, { 21, 25, 0 }, { 27, 31, 6 } } do
			for y = c[1], c[2] do
				for x = 2, 39 do
					local col = (x - 2 + c[3]) % 12
					local block = (x - 2 + c[3]) // 12
					local letter
					if col == 11 then
						letter = "M"
					elseif y == c[1] or col == 0 then
						letter = "h"
					elseif y == c[2] then
						letter = "k"
					else
						letter = if (block + ci) % 2 == 0 then "R" else "r"
					end
					g:set(x, y, letter)
				end
			end
		end
		for x = 2, 39 do
			g:set(x, 14, "T")
			g:set(x, 19, "T")
			for y = 15, 18 do
				g:set(x, y, "h")
			end
		end
		local glyphs = {
			{ " tt ", "t tt", " tt ", "  t " },
			{ " tt ", "t  t", " tt ", "tttt" },
			{ "t t ", " t t", "t t ", " t t" },
			{ "tt  ", " ttt", " tt ", "t  t" },
		}
		for k = 0, 5 do
			g:stamp(4 + k * 6, 15, glyphs[k % 4 + 1])
		end
	end,
	cap = function(g)
		for x = 2, 39 do
			if (x - 2) % 10 == 9 then
				for y = 2, 5 do
					g:set(x, y, "M")
				end
			else
				g:set(x, if x % 4 < 2 then 3 else 4, "t")
			end
		end
	end,
}

-- Frozen Stone (Rare): ice stone under a snow ledge, icicles hanging down, frost specks and ice crystals.
SkinArt.Walls.Brick.FrozenStone = {
	palette = {
		I = flat(228, 247, 255), i = flat(156, 210, 238), w = flat(248, 252, 255), c = flat(130, 232, 255),
		C = flat(62, 150, 212),
	},
	face = function(g)
		g:each(function(x, y, c)
			if y >= 9 and (c == "R" or c == "r") and hash(x, y, 3) > 0.92 then
				return "w"
			end
			return nil
		end, 2, 2, 39, 31)
		for x = 2, 39 do
			g:set(x, 2, "w")
			g:set(x, 3, "w")
			if hash(x, 4, 1) > 0.45 then
				g:set(x, 4, "w")
			end
		end
		local long = { [6] = 8, [7] = 6, [13] = 9, [21] = 7, [22] = 5, [30] = 9, [31] = 6, [36] = 7 }
		for x = 2, 39 do
			local len = long[x] or (if hash(x, 9, 2) > 0.5 then 1 + math.floor(hash(x, 10, 2) * 4) else 0)
			for k = 1, len do
				g:set(x, 4 + k, if k == len then "i" else "I")
			end
		end
		g:stamp(30, 26, { "    c   ", "   cCc  ", " c cCc c", " cCcCcCc", "cCcCcCcC", "wwwwwwww" })
		g:stamp(3, 28, { " c  ", "cCc ", "cCcc", "wwww" })
	end,
	cap = function(g)
		for x = 2, 39 do
			g:set(x, 2, "w")
			g:set(x, 3, "w")
			g:set(x, 4, if hash(x, 4, 5) > 0.3 then "w" else "i")
			if hash(x, 5, 5) > 0.7 then
				g:set(x, 5, "I")
			end
		end
	end,
}

-- Neon City (Epic): dark bricks with magenta mortar that pulses upward and a neon sign: a cyan frame with chase
-- lights around a pink lightning bolt that flickers.
SkinArt.Walls.Brick.NeonCity = {
	frames = 4,
	fps = 6,
	palette = {
		M = flat(244, 64, 214), m = flat(120, 28, 112), C = flat(225, 255, 255), c = flat(60, 220, 255),
		P = flat(255, 222, 248), p = flat(255, 64, 200), q = flat(104, 38, 104), V = flat(18, 12, 28),
	},
	face = function(g, ctx)
		local i = ctx.i
		g:each(function(_, y, c)
			if c == "M" then
				return if (31 - y + i * 4) % 16 < 4 then "M" else "m"
			end
			return nil
		end, 2, 2, 39, 31)
		g:rect(9, 7, 32, 24, "V")
		around(g, function(_, _, c)
			return c == "V"
		end, 1, function(_, _, c)
			if c == "R" or c == "r" or c == "h" or c == "k" then
				return "q"
			end
			return nil
		end)
		local k = 0
		local function tube(x, y)
			k += 1
			g:set(x, y, if (k + i * 2) % 6 < 2 then "C" else "c")
		end
		for x = 11, 30 do
			tube(x, 8)
		end
		for y = 9, 22 do
			tube(31, y)
		end
		for x = 30, 11, -1 do
			tube(x, 23)
		end
		for y = 22, 9, -1 do
			tube(10, y)
		end
		g:stamp(15, 10, {
			"      ppppp",
			"     pPPPp ",
			"    pPPPp  ",
			"   pPPPp   ",
			"  pPPPPPPp ",
			"  ppppPPPp ",
			"     pPPp  ",
			"    pPPp   ",
			"   pPPp    ",
			"  pPPp     ",
			"  pPp      ",
			"  pp       ",
		}, if i == 3 then { p = "q", P = "m" } else nil)
	end,
	cap = function(g, ctx)
		for x = 2, 39 do
			g:set(x, 2, "k")
			g:set(x, 3, if (x + ctx.i * 3) % 8 < 2 then "P" else "p")
			g:set(x, 4, if (x - ctx.i * 3) % 8 < 2 then "C" else "c")
			g:set(x, 5, "k")
		end
	end,
}

-- Royal Marble (Legendary): veined marble slabs with gold seams, gold pilasters and a crowned royal crest with a
-- ruby; a shine sweeps across and the crown sparkles.
SkinArt.Walls.Brick.RoyalMarble = {
	frames = 8,
	fps = 10,
	palette = {
		R = flat(234, 228, 218), r = flat(222, 216, 206), h = flat(248, 244, 238), k = flat(184, 176, 166),
		M = flat(216, 168, 62), v = flat(170, 162, 172), D = flat(150, 104, 30), Q = flat(234, 188, 72),
		H = flat(255, 234, 146), W = flat(255, 255, 242), U = flat(228, 40, 72), u = flat(140, 16, 44),
		B = flat(52, 72, 172), b = flat(30, 40, 112), l = flat(120, 150, 236),
	},
	face = function(g, ctx)
		inner(g, "R")
		for x = 2, 39 do
			g:set(x, 11, "M")
			g:set(x, 22, "M")
		end
		for y = 2, 10 do
			g:set(14, y, "M")
			g:set(27, y, "M")
		end
		for y = 23, 31 do
			g:set(14, y, "M")
			g:set(27, y, "M")
		end
		for s, v in { { 4, 0.0 }, { 17, 1.7 }, { 27, 3.1 }, { 8, 4.4 } } do
			for x = 2, 39 do
				local y = v[1] + math.round(2 * math.sin(x * 0.35 + v[2]) + math.sin(x * 0.9 + s))
				if hash(x, s, 9) > 0.2 and g:get(x, y) == "R" then
					g:set(x, y, "v")
				end
			end
		end
		g:each(function(x, y, c)
			if c == "R" and hash(x, y, 11) > 0.6 then
				return "r"
			end
			return nil
		end, 2, 2, 39, 31)
		for _, x0 in { 2, 35 } do
			for y = 2, 31 do
				g:set(x0, y, "D")
				g:set(x0 + 1, y, "H")
				g:set(x0 + 2, y, "Q")
				g:set(x0 + 3, y, "Q")
				g:set(x0 + 4, y, "D")
			end
			for x = x0, x0 + 4 do
				g:set(x, 2, "H")
				g:set(x, 3, "Q")
				g:set(x, 4, "D")
				g:set(x, 29, "H")
				g:set(x, 30, "Q")
				g:set(x, 31, "D")
			end
		end
		g:stamp(15, 5, {
			" H   HH   H ",
			" QQ QQQQ QQ ",
			" QQQQUUQQQQ ",
			" QQQQQQQQQQ ",
			" DDDDDDDDDD ",
		})
		g:stamp(15, 10, {
			"DQQQQQQQQQQD",
			"QBBBBBBBBBBQ",
			"QBBBBBBBBBBQ",
			"QBBBbUUbBBBQ",
			"QBBBUUUUBBBQ",
			"QBBBUuuUBBBQ",
			"QBBBbUUbBBBQ",
			"QBBBBBBBBBBQ",
			"QbBBBBBBBBbQ",
			"DQbBBBBBBbQD",
			" DQbBBBBbQD ",
			"  DQbbbbQD  ",
			"   DQQQQD   ",
			"     DD     ",
		})
		wallShine(g, ctx, { R = "h", r = "h", v = "R", k = "R", h = "W", M = "H", D = "Q", Q = "H", H = "W", B = "l", b = "B", U = "W" }, 6, 3)
		if ctx.i == 7 then
			sparkle(g, 20, 4, true, "H", "W")
		elseif ctx.i == 8 then
			sparkle(g, 21, 15, false, "H", "W")
		end
	end,
	cap = function(g, ctx)
		for x = 2, 39 do
			g:set(x, 2, "Q")
			g:set(x, 3, "R")
			g:set(x, 4, "R")
			g:set(x, 5, "D")
		end
		for _, x in { 8, 20, 32 } do
			g:set(x, 3, "U")
			g:set(x + 1, 3, "U")
			g:set(x, 4, "u")
			g:set(x + 1, 4, "u")
		end
		wallShine(g, ctx, { R = "h", Q = "H", D = "Q", U = "W" }, 6, 3)
	end,
}

-- Cyberpunk (Rare): dark panels with a teal light strip, pink chevrons, a glyph sign, status lights, a vent grille
-- and a screen.
SkinArt.Walls.Metal.Cyberpunk = {
	palette = {
		G = flat(72, 78, 98), g = flat(14, 14, 20), T = flat(10, 26, 32), t = flat(90, 255, 222), P = flat(255, 150, 212),
	},
	face = function(g)
		inner(g, "M")
		for x = 2, 39 do
			g:set(x, 12, "S")
			g:set(x, 21, "S")
			g:set(x, 3, "V")
			g:set(x, 4, "H")
		end
		for y = 5, 11 do
			g:set(14, y, "S")
		end
		for y = 22, 31 do
			g:set(20, y, "S")
		end
		for y = 13, 20 do
			for x = 2, 39 do
				local c
				if y == 13 or y == 20 then
					c = "K"
				else
					c = if (x + math.abs(y - 16.5)) % 8 < 3 then "Y" else "Z"
				end
				g:set(x, y, c)
			end
		end
		g:stamp(4, 6, { "YYYYY", "  Y  ", "YYYYY", "Y Y Y", "YYYYY" })
		for k = 0, 3 do
			g:set(30 + k * 2, 8, if k % 2 == 0 then "V" else "Y")
		end
		for y = 23, 30 do
			for x = 4, 16 do
				g:set(x, y, if y % 2 == 1 then "G" else "g")
			end
		end
		g:rect(23, 23, 37, 30, "K")
		g:rect(24, 24, 36, 29, "T")
		for x = 25, 35 do
			if hash(x, 25, 13) > 0.3 then
				g:set(x, 25, "t")
			end
		end
		for x = 25, 31 do
			if hash(x, 27, 13) > 0.3 then
				g:set(x, 27, "t")
			end
		end
		g:set(33, 27, "P")
	end,
	cap = function(g)
		for x = 2, 39 do
			g:set(x, 2, "K")
			g:set(x, 3, "V")
			g:set(x, 4, if x % 8 == 0 then "Y" else "M")
			g:set(x, 5, "K")
		end
	end,
}

-- Galaxy Steel (Epic): purple steel round a gold-rimmed porthole onto deep space: a nebula, a ringed planet, stars
-- that twinkle and a shooting star.
SkinArt.Walls.Metal.GalaxySteel = {
	frames = 4,
	fps = 5,
	palette = {
		n = flat(84, 38, 136), m = flat(172, 72, 172), c = flat(70, 150, 222), w = flat(255, 255, 255),
		z = flat(168, 168, 222), P = flat(242, 152, 72), p = flat(168, 80, 52), o = flat(244, 224, 172),
	},
	face = function(g, ctx)
		local i = ctx.i
		inner(g, "M")
		for x = 2, 39 do
			g:set(x, 2, "H")
			g:set(x, 31, "K")
		end
		local x1, y1, x2, y2 = 7, 5, 34, 28
		local function inside(x, y, inset)
			local a, b, c, d = x1 + inset, y1 + inset, x2 - inset, y2 - inset
			if x < a or x > c or y < b or y > d then
				return false
			end
			return math.min(x - a, c - x) + math.min(y - b, d - y) >= 2
		end
		for y = y1, y2 do
			for x = x1, x2 do
				if inside(x, y, 0) then
					g:set(x, y, if inside(x, y, 1) then "Z" else "Y")
				end
			end
		end
		for y = y1 + 1, y2 - 1 do
			for x = x1 + 1, x2 - 1 do
				if g:get(x, y) == "Z" then
					local s = math.sin(x * 0.33 + y * 0.21) + math.sin(y * 0.47 - x * 0.16 + 1.3)
					if s > 1.25 then
						g:set(x, y, "m")
					elseif s > 0.45 then
						g:set(x, y, "n")
					elseif s < -1.35 then
						g:set(x, y, "c")
					end
				end
			end
		end
		for y = y1 + 1, y2 - 1 do
			for x = x1 + 1, x2 - 1 do
				local c = g:get(x, y)
				if (c == "Z" or c == "n") and hash(x, y, 17) < 0.07 then
					local t = (math.floor(hash(x, y, 18) * 4) + i) % 4
					if t == 0 then
						g:set(x, y, "w")
					elseif t == 1 then
						g:set(x, y, "z")
					end
				end
			end
		end
		for y = 10, 18 do
			for x = 21, 29 do
				local dx, dy = x - 25, y - 14
				if dx * dx + dy * dy <= 16 then
					g:set(x, y, if dx + dy > 1 then "p" else "P")
				end
			end
		end
		for x = 17, 33 do
			g:set(x, 14 + math.round((x - 25) * 0.3), "o")
		end
		local sx, sy = 7 + i * 3, 25 - i
		g:set(sx, sy, "w")
		g:set(sx - 1, sy, "z")
		g:set(sx - 2, sy + 1, "z")
		for _, p in { { 3, 4 }, { 38, 4 }, { 3, 29 }, { 38, 29 }, { 3, 16 }, { 38, 16 } } do
			g:set(p[1], p[2], "V")
		end
	end,
	cap = function(g, ctx)
		for x = 2, 39 do
			g:set(x, 2, "H")
			g:set(x, 5, "K")
			local c = "Z"
			if hash(x, 3, 19) < 0.18 then
				local t = (math.floor(hash(x, 3, 20) * 4) + ctx.i) % 4
				c = if t == 0 then "w" elseif t == 1 then "z" else "n"
			end
			g:set(x, 3, c)
			g:set(x, 4, if hash(x, 4, 21) > 0.6 then "n" else "Z")
		end
	end,
}

-- Molten Alloy (Legendary): black alloy plates split by cracks of lava whose heat flows along them, a furnace grate
-- glowing behind its bars and molten drips.
local LAVA_CYCLE = { "L", "Y", "V", "V", "l", "l" }

SkinArt.Walls.Metal.MoltenAlloy = {
	frames = 6,
	fps = 10,
	palette = {
		L = flat(255, 246, 196), l = flat(196, 40, 20), r = flat(86, 30, 24), F = flat(88, 80, 84),
	},
	face = function(g, ctx)
		local i = ctx.i
		inner(g, "M")
		for x = 2, 39 do
			g:set(x, 2, "H")
			g:set(x, 31, "K")
			g:set(x, 11, "S")
			g:set(x, 22, "S")
		end
		for y = 3, 10 do
			g:set(13, y, "S")
		end
		for y = 23, 30 do
			g:set(20, y, "S")
		end
		for y = 12, 21 do
			g:set(6, y, "S")
			g:set(35, y, "S")
		end
		for _, p in { { 3, 4 }, { 38, 4 }, { 3, 29 }, { 38, 29 }, { 3, 13 }, { 38, 13 }, { 3, 20 }, { 38, 20 } } do
			g:set(p[1], p[2], "H")
		end
		-- furnace mouth: an arched opening behind vertical bars, white-hot at the bottom, flames licking up
		g:rect(12, 9, 29, 21, "K")
		for x = 12, 29 do
			g:set(x, 9, "H")
		end
		local pulse = ({ 0, 1, 2, 2, 1, 0 })[i]
		for y = 11, 20 do
			for x = 13, 28 do
				local arch = (y == 11 and (x <= 15 or x >= 26)) or (y == 12 and (x <= 13 or x >= 28))
				if not arch then
					local flick = ({ 0, 2, 1, 3, 1 })[(x * 3 + i) % 5 + 1]
					local heat = (y - 11) + pulse + flick
					local c = if heat >= 11 then "L" elseif heat >= 8 then "Y" elseif heat >= 5 then "V" elseif heat >= 3 then "l" else "r"
					if (x - 13) % 3 == 1 then
						c = if y >= 19 then "r" else "F"
					end
					g:set(x, y, c)
				end
			end
		end
		for _, pts in {
			{ { 2, 6 }, { 6, 8 }, { 9, 6 }, { 12, 8 } },
			{ { 39, 5 }, { 35, 7 }, { 32, 5 }, { 29, 7 } },
			{ { 2, 26 }, { 6, 24 }, { 9, 27 }, { 14, 25 }, { 18, 28 } },
			{ { 39, 27 }, { 35, 25 }, { 31, 28 }, { 27, 26 }, { 23, 29 } },
			{ { 21, 21 }, { 22, 25 }, { 20, 28 }, { 21, 31 } },
		} do
			polyline(g, pts, function(_, _, k)
				return LAVA_CYCLE[(k - i) % 6 + 1]
			end)
		end
		around(g, function(_, _, c)
			return c == "L" or c == "Y" or c == "V" or c == "l"
		end, 1, function(_, _, c)
			if c == "M" then
				return "r"
			end
			return nil
		end)
		for _, d in { { 10, 8 }, { 31, 7 } } do
			local y = d[2] + i
			g:set(d[1], y - 1, "V")
			g:set(d[1], y, "Y")
		end
	end,
	cap = function(g, ctx)
		for x = 2, 39 do
			g:set(x, 2, "H")
			g:set(x, 3, "M")
			g:set(x, 4, "M")
			g:set(x, 5, "K")
		end
		polyline(g, { { 2, 4 }, { 8, 3 }, { 15, 4 }, { 22, 3 }, { 30, 4 }, { 39, 3 } }, function(_, _, k)
			return LAVA_CYCLE[(k - ctx.i) % 6 + 1]
		end)
	end,
}

-- Diamond Chrome (Mythic): polished chrome with mirror streaks and diamond studs that sparkle in turn; a big
-- diamond floats in the middle, bobbing over its shadow, ringed in a glow with a rainbow shimmer running through it.
SkinArt.Walls.Metal.DiamondChrome = {
	frames = 8,
	fps = 10,
	palette = {
		M = flat(186, 196, 210), H = flat(228, 234, 244), K = flat(124, 134, 152), S = flat(96, 104, 122),
		Y = flat(246, 250, 255), W = flat(255, 255, 255), d = flat(56, 112, 214), D = flat(112, 192, 252),
		a = flat(196, 244, 255), b = flat(150, 226, 250),
		["1"] = flat(255, 96, 118), ["2"] = flat(255, 172, 76), ["3"] = flat(255, 236, 104),
		["4"] = flat(116, 238, 146), ["5"] = flat(96, 204, 255), ["6"] = flat(192, 134, 255),
	},
	face = function(g, ctx)
		local i = ctx.i
		for y = 2, 31 do
			local c = "M"
			if y <= 4 or y == 11 or y == 12 or y == 22 or y == 23 then
				c = "H"
			elseif y == 10 or y == 21 or y >= 30 then
				c = "K"
			end
			for x = 2, 39 do
				local s = (x + y) % 23
				g:set(x, y, if s == 0 or s == 1 then "Y" else c)
			end
		end
		local dy = ({ 0, -1, -1, -2, -2, -1, -1, 0 })[i]
		local hw = 5 + dy
		for x = 21 - hw, 20 + hw do
			g:set(x, 25, "S")
		end
		for x = 22 - hw, 19 + hw do
			g:set(x, 26, "K")
		end
		wallShine(g, ctx, { M = "H", H = "Y", K = "M", S = "K" }, 6, 3)
		for s, p in { { 5, 6 }, { 12, 6 }, { 29, 6 }, { 36, 6 }, { 5, 16 }, { 36, 16 }, { 5, 26 }, { 12, 26 }, { 29, 26 }, { 36, 26 } } do
			g:stamp(p[1] - 1, p[2] - 1, { " D ", "dWD", " d " })
			if (s + i) % 8 == 0 then
				sparkle(g, p[1], p[2], true, "a", "W")
			end
		end
		local top = 9 + dy
		local gem = {}
		local function put(x, y, c)
			g:set(x, y, c)
			gem[y * 64 + x] = true
		end
		for j = 0, 3 do
			local left, right = 17 - j, 24 + j
			for x = left, right do
				put(x, top + j, if x - left < 2 then "a" elseif (x + j) % 4 == 0 then "W" elseif x > 21 then "D" else "b")
			end
		end
		for x = 14, 27 do
			put(x, top + 4, "d")
		end
		for j = 0, 6 do
			for x = 14 + j, 27 - j do
				put(x, top + 5 + j, if (x + j) % 3 == 0 then "b" elseif x <= 20 then "D" else "d")
			end
		end
		for key in gem do
			local x, y = key % 64, key // 64
			local band = (x - y + i * 3) % 14
			if band < 6 then
				g:set(x, y, tostring(band + 1))
			end
		end
		around(g, function(x, y)
			return gem[y * 64 + x] == true
		end, 2, function(_, _, _, d)
			if d == 1 then
				return "a"
			end
			return if i % 2 == 0 then "b" else nil
		end)
	end,
	cap = function(g, ctx)
		for x = 2, 39 do
			g:set(x, 2, "H")
			g:set(x, 3, "M")
			g:set(x, 4, "M")
			g:set(x, 5, "K")
		end
		wallShine(g, ctx, { M = "H", H = "Y", K = "M" }, 6, 3)
		for s, x in { 6, 14, 22, 30, 36 } do
			g:stamp(x - 1, 2, { " D ", "dWD", " d " })
			if (s + ctx.i) % 5 == 0 then
				g:set(x - 1, 3, "a")
				g:set(x + 1, 3, "a")
			end
		end
	end,
}

-- Wall particles: debris = break and hit chip colours; ambient (Epic and up) = an effect played now and then at a
-- random spot on the wall face, every = { min, max } seconds.
SkinArt.Fx.Wall = {
	DarkOak = { debris = { rgb(86, 58, 36), rgb(52, 52, 60), rgb(120, 84, 52) } },
	CherryBlossom = { debris = { rgb(255, 150, 192), rgb(244, 216, 202), rgb(255, 232, 242), rgb(140, 72, 62) } },
	HauntedTimber = {
		debris = { rgb(136, 142, 148), rgb(104, 226, 110), rgb(58, 64, 70) },
		ambient = {
			every = { 1.6, 2.8 },
			spec = {
				duration = 0.05,
				extent = 40,
				ring = 6,
				bursts = {
					burst(3, { rgb(170, 255, 190), rgb(104, 226, 110), rgb(60, 140, 80) }, { -20, 20 }, { 4, 9 }, { 1, 2 }, { 0.9, 1.4 }, -6, "square", "ring"),
				},
			},
		},
	},
	GoldenBamboo = {
		debris = { rgb(226, 178, 60), rgb(150, 104, 28), rgb(84, 160, 56) },
		ambient = {
			every = { 1.4, 2.4 },
			spec = {
				duration = 0.05,
				extent = 40,
				ring = 8,
				bursts = {
					burst(1, { rgb(255, 240, 150), rgb(255, 255, 230) }, { 0, 360 }, { 0, 3 }, { 1, 1 }, { 0.4, 0.6 }, 0, "star", "ring"),
					burst(2, { rgb(146, 212, 86), rgb(246, 214, 112) }, { 150, 210 }, { 2, 6 }, { 1, 1 }, { 0.8, 1.2 }, 8, "square", "ring"),
				},
			},
		},
	},
	AncientTemple = { debris = { rgb(214, 186, 130), rgb(234, 212, 160), rgb(156, 126, 84) } },
	FrozenStone = { debris = { rgb(150, 200, 228), rgb(248, 252, 255), rgb(130, 232, 255) } },
	NeonCity = {
		debris = { rgb(52, 40, 70), rgb(244, 64, 214), rgb(60, 220, 255) },
		ambient = {
			every = { 1.2, 2.2 },
			spec = {
				duration = 0.05,
				extent = 40,
				bursts = {
					burst(5, { rgb(255, 120, 230), rgb(120, 240, 255), rgb(255, 255, 255) }, { 100, 260 }, { 8, 20 }, { 1, 1 }, { 0.25, 0.45 }, 50),
				},
			},
		},
	},
	RoyalMarble = {
		debris = { rgb(234, 228, 218), rgb(216, 168, 62), rgb(52, 72, 172) },
		ambient = {
			every = { 1.2, 2.0 },
			spec = {
				duration = 0.05,
				extent = 40,
				ring = 8,
				bursts = {
					burst(2, { rgb(255, 234, 146), rgb(255, 255, 242) }, { 0, 360 }, { 0, 4 }, { 1, 1 }, { 0.35, 0.6 }, 0, "star", "ring"),
				},
			},
		},
	},
	Cyberpunk = { debris = { rgb(44, 48, 62), rgb(120, 255, 240), rgb(255, 60, 160) } },
	GalaxySteel = {
		debris = { rgb(70, 48, 112), rgb(172, 72, 172), rgb(255, 255, 255) },
		ambient = {
			every = { 1.0, 1.8 },
			spec = {
				duration = 0.05,
				extent = 40,
				ring = 9,
				bursts = {
					burst(2, { rgb(255, 255, 255), rgb(200, 180, 255), rgb(120, 200, 255) }, { 0, 360 }, { 0, 4 }, { 1, 1 }, { 0.4, 0.8 }, 0, "star", "ring"),
				},
			},
		},
	},
	MoltenAlloy = {
		debris = { rgb(44, 40, 44), rgb(255, 120, 40), rgb(255, 210, 90) },
		ambient = {
			every = { 0.7, 1.3 },
			spec = {
				duration = 0.05,
				extent = 44,
				ring = 8,
				bursts = {
					burst(3, { rgb(255, 170, 50), rgb(255, 120, 40), rgb(255, 240, 180) }, { -25, 25 }, { 6, 14 }, { 1, 1 }, { 0.6, 1.0 }, -12, "square", "ring"),
				},
			},
		},
	},
	DiamondChrome = {
		debris = { rgb(228, 234, 244), rgb(112, 192, 252), rgb(255, 255, 255) },
		ambient = {
			every = { 0.5, 0.9 },
			spec = {
				duration = 0.05,
				extent = 44,
				ring = 10,
				bursts = {
					burst(2, { rgb(255, 96, 118), rgb(255, 236, 104), rgb(116, 238, 146), rgb(96, 204, 255), rgb(192, 134, 255) }, { 0, 360 }, { 2, 7 }, { 1, 1 }, { 0.5, 0.9 }, 0, "star", "ring"),
					burst(2, { rgb(255, 255, 255), rgb(196, 244, 255) }, { -30, 30 }, { 4, 10 }, { 1, 1 }, { 0.5, 0.8 }, -6, "square", "ring"),
				},
			},
		},
	},
}

-- Phase 8 designs live in their own modules (script size). They draw with this kit; a missing or broken module only
-- turns its skins back into plain recolours.
SkinArt.Kit = {
	rgb = rgb, ramp = ramp, flat = flat, soft = soft, hash = hash, phase = phase, streaming = streaming,
	clothStyle = clothStyle, ribbon = ribbon, cape = cape, starfield = starfield, burst = burst,
	inner = inner, polyline = polyline, wallShine = wallShine, sparkle = sparkle, around = around,
}
for _, name in { "SkinArtHeroes", "SkinArtMore", "SkinArtGear" } do
	local module = script.Parent:FindFirstChild(name)
	if module then
		local ok, err = pcall(function()
			require(module)(SkinArt)
		end)
		if not ok then
			warn("[SkinArt] " .. name .. " failed to load: " .. tostring(err))
		end
	end
end

return SkinArt
