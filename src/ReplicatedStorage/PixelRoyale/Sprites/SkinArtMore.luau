-- SkinArtMore (Phase 8, ARCHITECTURE section 66): the player skins of the battle pass (Slimey), account levels (Skull
-- Knight, Platinum Hero), the VIP pass (Big Shot) and the free chests (Cactus Buddy). Same rules as SkinArtHeroes.
return function(SkinArt)
	local K = SkinArt.Kit
	local ramp, flat, soft, hash = K.ramp, K.flat, K.soft, K.hash
	local phase, streaming, cape = K.phase, K.streaming, K.cape
	local burst, rgb = K.burst, K.rgb
	local TAU = 2 * math.pi
	local C = SkinArt.Characters
	local Fx = SkinArt.Fx.Character

	local function legs(ctx, map)
		ctx.legs:each(function(x, y, c)
			local m = map[c]
			return if type(m) == "function" then m(x, y) else m
		end, 1, 1, 24, 8)
	end

	-----------------------------------------------------------------------------------------------
	-- Slimey (Epic, battle pass tier 70): a see-through slime dome with bubbles rising inside, a swallowed gold coin, big
	-- shiny eyes that blink, a slime crown of drips and a puddle that wobbles.
	-----------------------------------------------------------------------------------------------
	local SLIME_WOBBLE = { 0, 1, 1, 0 }
	C.Slime = {
		pad = { x = 6, top = 6 },
		idleFrames = 4,
		palette = {
			g = ramp(84, 214, 96), -- slime
			G = ramp(150, 246, 140),
			d = ramp(44, 156, 84), -- deep slime
			D = flat(28, 112, 70),
			h = flat(226, 255, 214), -- shine
			k = flat(18, 42, 40),
			w = flat(255, 255, 255),
			p = flat(255, 130, 150), -- cheeks, tongue
			r = flat(150, 34, 60),
			y = ramp(252, 202, 64), -- coin
			Y = flat(255, 240, 160),
			b = flat(190, 255, 180), -- bubbles
		},
		front = function(_, ctx)
			local u, i = ctx.up, ctx.i
			local wob = SLIME_WOBBLE[(i - 1) % 4 + 1]
			u:recolor({ P = "g", Q = "d", S = "g", A = "d" }, 1, 14, 24, 24)
			-- dome head
			for y = 0 + wob, 13 do
				local t = (y - wob) / (13 - wob)
				local half = 10.4 * math.sqrt(math.max(0, 1 - (1 - t) ^ 2.6)) + (if y > 10 then wob * 0.6 else 0)
				for x = 1, 24 do
					local dx = math.abs(x - 12.5)
					if dx <= half then
						local edge = half - dx
						u:set(x, y, if edge < 1.2 or y >= 13 then "d" elseif x < 8 and y < 7 then "G" else "g")
					end
				end
			end
			-- shine
			for _, p in { { 7, 2 }, { 8, 2 }, { 6, 3 }, { 7, 3 }, { 5, 4 }, { 6, 4 }, { 5, 5 }, { 5, 7 } } do
				u:set(p[1], p[2] + wob, "h")
			end
			-- drips over the shoulders
			for _, d in { { 3, 3 }, { 4, 2 }, { 6, 4 }, { 7, 2 }, { 10, 2 }, { 14, 3 }, { 15, 2 }, { 18, 4 }, { 19, 3 }, { 21, 2 } } do
				local len = d[2] + (if (d[1] + i) % 4 == 0 then 1 else 0)
				for k = 1, len do
					u:set(d[1], 13 + k, if k == len then "G" else "d")
				end
			end
			-- a swallowed coin floats in the belly, bubbles rise past it
			local cy = 18 + (if i % 4 < 2 then 0 else 1)
			u:stamp(11, cy, { " yy ", "yYyy", "yYyy", " yy " })
			for k = 0, 3 do
				local bx = 8 + (k * 5) % 11
				local by = 23 - ((i * 2 + k * 3) % 9)
				if u:get(bx, by) == "g" or u:get(bx, by) == "d" then
					u:set(bx, by, "b")
				end
			end
			-- face
			local blink = ctx.anim == "idle" and i == 4
			for _, ex in { 8, 15 } do
				if blink then
					u:rect(ex, 7, ex + 2, 7, "k")
				else
					u:rect(ex, 5 + wob, ex + 2, 8 + wob, "k")
					u:rect(ex, 5 + wob, ex + 1, 6 + wob, "w")
					u:set(ex + 2, 8 + wob, "b")
				end
			end
			u:rect(5, 9 + wob, 6, 9 + wob, "p")
			u:rect(19, 9 + wob, 20, 9 + wob, "p")
			u:stamp(10, 9 + wob, { "krrrrk", " krpk " })
			legs(ctx, { Q = "d", B = function(_, y)
				return if y == 5 then "G" else "g"
			end })
			-- puddle
			if ctx.anim == "idle" or ctx.anim == "walk" then
				local w = 8 + wob
				for x = 13 - w, 12 + w do
					ctx.legs:under(x, 8, if hash(x, i, 5) < 0.2 then "G" else "d")
				end
			end
		end,
	}
	Fx.Slime = {
		dust = { rgb(84, 214, 96), rgb(190, 255, 180), rgb(44, 156, 84) },
		ambient = {
			every = { 0.5, 0.9 },
			spec = {
				duration = 0.05, extent = 44, ring = 9,
				bursts = { burst(2, { rgb(150, 246, 140), rgb(84, 214, 96) }, { 150, 210 }, { 3, 8 }, { 1, 2 }, { 0.4, 0.7 }, 30, "square", "ring") },
			},
		},
	}

	-----------------------------------------------------------------------------------------------
	-- Skull Knight (Legendary, account level 50): a bare skull with green ghost fire for eyes and a burning crest, black
	-- plate with rib bars, bone pauldrons and a torn dark cape.
	-----------------------------------------------------------------------------------------------
	local SKULL = {
		"      bbbbbbbbbbbb      ",
		"    bbBBBBBBBBBBBBbb    ",
		"   bBBBBbbbbbbbbBBBBb   ",
		"   bBBbbbbbbbbbbbbbbb   ",
		"   bBkkkkkbbbbkkkkkbb   ",
		"   bkkkkkkkbbkkkkkkkb   ",
		"   bkkffFkkbbkkffFkkb   ",
		"   bkkfFFkkbbkkfFFkkb   ",
		"   bbkkkkkbkkbkkkkkbb   ",
		"    bbbbbbbkkbbbbbbb    ",
		"    sbbbbbbbbbbbbbbs    ",
		"     bkbkbkbbkbkbkb     ",
		"      kbkbkbbkbkbk      ",
		"      ssssssssssss      ",
	}
	C.Skull = {
		pad = { x = 7, top = 9 },
		idleFrames = 4,
		palette = {
			b = ramp(232, 226, 204), -- bone
			B = ramp(255, 252, 238),
			s = ramp(176, 164, 144),
			k = flat(20, 16, 28),
			a = ramp(46, 48, 66), -- plate
			A = ramp(90, 94, 122),
			f = flat(60, 226, 110), -- ghost fire
			F = flat(214, 255, 200),
			g = flat(24, 140, 84),
			c = ramp(44, 30, 66), -- cape
			v = ramp(26, 18, 42),
			u = soft(70, 240, 130, 0.22),
		},
		back = function(_, ctx)
			local u, i = ctx.up, ctx.i
			cape(u, ctx, function(x, y, edge)
				if edge == "hem" then
					return if (x + i // 2) % 3 == 0 then "." else "v"
				end
				return if edge then "v" else "c"
			end)
			-- ghost fire crest
			local lean = if streaming(ctx) then 4 elseif ctx.anim == "walk" then 2 else 0
			for x = 7, 18 do
				local mid = 1 - math.abs(x - 12.5) / 7
				local h = math.round(3 + mid * 5 + 1.7 * math.sin(x * 2.1 + i * TAU / 4) + (if x % 3 == 1 then 1.5 else 0))
				for k = 0, h do
					local t = k / math.max(h, 1)
					u:set(x - math.round(lean * t * t), 2 - k, if t > 0.8 then "F" elseif t > 0.4 then "f" else "g")
				end
			end
		end,
		front = function(_, ctx)
			local u, i = ctx.up, ctx.i
			u:recolor({ P = "a", Q = "k", A = "b", S = "b" }, 1, 14, 24, 24)
			-- ribs
			u:rect(12, 14, 13, 22, "b")
			for k, y in { 15, 17, 19, 21 } do
				local w = ({ 4, 4, 3, 2 })[k]
				u:rect(12 - w, y, 11, y, "b")
				u:rect(14, y, 13 + w, y, "b")
				u:set(12 - w, y + 1, "s")
				u:set(13 + w, y + 1, "s")
			end
			u:rect(12, 18, 13, 18, if i % 2 == 0 then "F" else "f")
			u:stamp(1, 12, {
				"  B                  B  ",
				" bBb                bBb ",
				"bbBBb              bBBbb",
				"bBbbb              bbbBb",
				"sbbss              ssbbs",
			})
			u:stamp(1, 0, SKULL)
			if i % 4 == 0 then -- the eyes flare
				u:rect(7, 6, 9, 7, "F")
				u:rect(16, 6, 18, 7, "F")
			end
			legs(ctx, {
				Q = function(_, y)
					return if y == 3 then "b" else "a"
				end,
				B = function(_, y)
					return if y == 5 then "s" else "b"
				end,
			})
		end,
		post = function(g)
			g:halo("u", 1)
		end,
	}
	Fx.Skull = {
		dust = { rgb(60, 226, 110), rgb(214, 255, 200), rgb(60, 50, 80) },
		ambient = {
			every = { 0.35, 0.6 },
			spec = {
				duration = 0.05, extent = 56, ring = 10,
				bursts = { burst(2, { rgb(60, 226, 110), rgb(190, 255, 190) }, { -25, 25 }, { 6, 14 }, { 1, 2 }, { 0.5, 0.9 }, -10, "square", "top") },
			},
		},
	}

	-----------------------------------------------------------------------------------------------
	-- Platinum Hero (Mythic, account level 100): the Golden Hero's armour in polished platinum with a sapphire cape, a
	-- crystal halo and stars that twinkle over the steel.
	-----------------------------------------------------------------------------------------------
	local gold = C.Gold
	local platinum = table.clone(gold)
	platinum.pad = { x = 9, top = 11 }
	platinum.palette = {
		g = ramp(196, 210, 232),
		w = ramp(250, 252, 255),
		y = flat(130, 240, 255),
		c = ramp(38, 70, 190),
		l = ramp(70, 150, 255),
		L = ramp(186, 232, 255),
		r = ramp(40, 90, 214),
		h = flat(150, 236, 255), -- halo
		H = flat(255, 255, 255),
		u = soft(150, 220, 255, 0.3),
		U = soft(150, 220, 255, 0.14),
	}
	platinum.back = function(g, ctx)
		local u, i = ctx.up, ctx.i
		-- crystal halo with eight points, turning
		for a = 0, 95 do
			local t = a / 96 * TAU
			local tip = (a + i * 3) % 12 < 2
			for r = 11, if tip then 13 else 11 do
				u:set(math.round(12.5 + r * math.cos(t)), math.round(4 + r * math.sin(t)), if tip and r == 13 then "H" else "h")
			end
		end
		gold.back(g, ctx)
	end
	platinum.front = function(g, ctx)
		gold.front(g, ctx)
		local u, i = ctx.up, ctx.i
		u:each(function(x, y, c)
			if c == "g" and hash(x, y, 91) < 0.1 and (math.floor(hash(x, y, 92) * 4) + i) % 4 == 0 then
				return "H"
			end
			return nil
		end, 1, 1, 24, 24)
	end
	platinum.post = function(g, ctx)
		g:halo("u", 2)
		if ctx.i % 2 == 0 then
			g:halo("U", 1, function(c)
				return c == "u"
			end)
		end
	end
	C.Platinum = platinum
	Fx.Platinum = {
		dust = { rgb(196, 220, 255), rgb(255, 255, 255), rgb(70, 150, 255) },
		trail = true,
		ambient = {
			every = { 0.3, 0.5 },
			spec = {
				duration = 0.05, extent = 60, ring = 13,
				bursts = {
					burst(1, { rgb(255, 255, 255), rgb(150, 236, 255) }, { 0, 360 }, { 0, 4 }, { 1, 1 }, { 0.4, 0.7 }, 0, "star", "ring"),
					burst(2, { rgb(150, 220, 255), rgb(90, 150, 255) }, { -30, 30 }, { 5, 11 }, { 1, 1 }, { 0.5, 0.8 }, -7, "square", "ring"),
				},
			},
		},
	}

	-----------------------------------------------------------------------------------------------
	-- Big Shot (Legendary, VIP pass): a tall top hat with a gold band and a star, gold shades that flash, a curled
	-- moustache, a black tuxedo with gold lapels, white gloves, a gold chain and a purple-lined cape.
	-----------------------------------------------------------------------------------------------
	local TOP_HAT = {
		"      kKkkkkkkkkkk      ",
		"      kKKkkkkkkkkk      ",
		"      kKKkkkkkkkkk      ",
		"      kKKkkkkkkkkk      ",
		"      kKKkkkkkkkkk      ",
		"      kKKkkkkkkkkk      ",
		"      gGGggyYyyggg      ",
		"      gGggyYYYyggg      ",
		"   kkkkkkkkkkkkkkkkkk   ",
		"  kKKKKkkkkkkkkkkkkkkk  ",
	}
	C.Vip = {
		pad = { x = 7, top = 10 },
		idleFrames = 4,
		palette = {
			k = ramp(36, 32, 46), -- black cloth
			K = ramp(84, 78, 106),
			g = ramp(246, 194, 64), -- gold
			G = flat(255, 238, 160),
			y = flat(170, 60, 214), -- star field
			Y = flat(255, 252, 220),
			o = flat(58, 26, 88), -- lenses
			O = flat(236, 190, 255),
			m = flat(92, 52, 30), -- moustache
			w = ramp(252, 252, 255), -- shirt, gloves
			r = flat(214, 36, 66), -- bow tie
			c = ramp(30, 26, 40), -- cape
			p = ramp(136, 50, 186), -- lining
		},
		back = function(_, ctx)
			cape(ctx.up, ctx, function(_, _, edge)
				return if edge == "hem" then "g" elseif edge then "c" else "p"
			end)
		end,
		front = function(_, ctx)
			local u, i = ctx.up, ctx.i
			u:recolor({ P = "k", Q = "k", A = "k" }, 1, 14, 24, 24)
			u:recolor({ S = "w" }, 1, 18, 24, 24)
			u:stamp(7, 14, {
				"ggwrwwrwgg",
				" ggrrrrgg ",
				" ggwrrwgg ",
				"  ggwwgg  ",
				"  Kggggk  ",
				"  kkGGkk  ",
				"  kkkkkk  ",
				"   kggk   ",
			})
			u:stamp(1, -8, TOP_HAT)
			-- gold shades with a glint that runs across
			u:stamp(5, 6, {
				"gggggggggggggggg",
				" goooooggooooog ",
				" goooooggooooog ",
				"  ooooo  ooooo  ",
			})
			local gl = 5 + ((i - 1) * 5) % 16
			for k = 0, 1 do
				if u:get(gl + k, 7) == "o" then
					u:set(gl + k, 7, "O")
				end
				if u:get(gl + k - 1, 8) == "o" then
					u:set(gl + k - 1, 8, "O")
				end
			end
			u:stamp(7, 10, {
				"m    mm    m",
				"mm mmmmmm mm",
				" mmm    mmm ",
			})
			legs(ctx, { Q = "k", B = function(_, y)
				return if y == 5 then "w" elseif y == 7 then "g" else "K"
			end })
		end,
	}
	Fx.Vip = {
		dust = { rgb(255, 214, 90), rgb(170, 60, 214), rgb(255, 244, 196) },
		ambient = {
			every = { 0.5, 0.9 },
			spec = {
				duration = 0.05, extent = 56, ring = 12,
				bursts = {
					burst(1, { rgb(255, 240, 150), rgb(255, 255, 230) }, { 0, 360 }, { 0, 3 }, { 1, 1 }, { 0.35, 0.55 }, 0, "star", "ring"),
					burst(1, { rgb(255, 206, 70) }, { 150, 210 }, { 4, 9 }, { 1, 2 }, { 0.5, 0.8 }, 24, "square", "ring"),
				},
			},
		},
	}

	-----------------------------------------------------------------------------------------------
	-- Cactus Buddy (Epic, free chests): a ribbed cactus with white spines, a flower that opens, a bandana, and a clay pot
	-- for boots. It smiles.
	-----------------------------------------------------------------------------------------------
	C.Cactus = {
		pad = { x = 6, top = 7 },
		idleFrames = 4,
		palette = {
			g = ramp(86, 184, 88),
			G = ramp(140, 222, 120),
			d = ramp(48, 134, 70),
			w = flat(250, 250, 226), -- spines
			k = flat(26, 40, 34),
			p = ramp(255, 110, 170), -- flower
			P = ramp(255, 184, 214),
			y = flat(255, 224, 90),
			c = flat(255, 140, 130), -- cheeks
			r = ramp(222, 60, 56), -- bandana
			R = flat(255, 226, 190),
			o = ramp(196, 112, 64), -- pot
			O = ramp(230, 150, 94),
		},
		front = function(_, ctx)
			local u, i = ctx.up, ctx.i
			u:recolor({ P = "g", Q = "d", S = "g", A = "d" }, 1, 14, 24, 24)
			-- rounded head with ribs
			for y = -1, 13 do
				local half = if y < 0 then 5 elseif y < 1 then 7 elseif y < 3 then 8.5 else 9.5
				for x = 1, 24 do
					if math.abs(x - 12.5) <= half then
						u:set(x, y, if x % 4 == 0 then "d" elseif x % 4 == 2 and y < 12 then "G" else "g")
					end
				end
			end
			u:rect(7, 5, 18, 10, "g")
			-- side arms of the cactus
			u:stamp(-1, 5, { " gg", "gGg", "gGg", "ggggg", " gggg" })
			u:stamp(22, 2, { "  gg ", "  gGg", "  gGg", " gggg", "gggg " })
			-- spines
			for _, p in { { 5, 2 }, { 9, 1 }, { 17, 1 }, { 20, 4 }, { 4, 11 }, { 21, 10 }, { 13, 3 }, { 8, 17 }, { 16, 19 }, { 9, 21 } } do
				u:set(p[1], p[2], "w")
			end
			-- flower
			if i % 4 < 2 then
				u:stamp(8, -5, { "  pp pp", " pPPpPPp", " pPyyyPp", "  ppypp ", "   pp   " })
			else
				u:stamp(8, -6, { "  pp pp", " pPPpPPp", "pPPyyyPPp", " pPyyyPp", "  ppppp ", "   dd   " })
			end
			-- face
			local blink = ctx.anim == "idle" and i == 3
			for _, ex in { 8, 15 } do
				if blink then
					u:rect(ex, 7, ex + 1, 7, "k")
				else
					u:rect(ex, 6, ex + 1, 8, "k")
					u:set(ex, 6, "w")
				end
			end
			u:rect(5, 9, 6, 10, "c")
			u:rect(19, 9, 20, 10, "c")
			u:stamp(10, 9, { "k    k", " kkkk " })
			-- bandana
			u:stamp(5, 13, {
				"rrrrrrrrrrrrrrrr",
				" rRrrRrrRrrRrrr ",
				"    rrrRrrr     ",
				"      rrr       ",
			})
			legs(ctx, { Q = "o", B = function(_, y)
				return if y == 5 then "O" else "o"
			end })
		end,
	}
	Fx.Cactus = {
		dust = { rgb(230, 180, 120), rgb(86, 184, 88), rgb(255, 150, 190) },
		ambient = {
			every = { 0.9, 1.6 },
			spec = {
				duration = 0.05, extent = 48, ring = 11,
				bursts = { burst(1, { rgb(255, 110, 170), rgb(255, 184, 214) }, { 150, 210 }, { 2, 6 }, { 1, 2 }, { 0.9, 1.3 }, 8, "square", "top") },
			},
		},
	}
end
