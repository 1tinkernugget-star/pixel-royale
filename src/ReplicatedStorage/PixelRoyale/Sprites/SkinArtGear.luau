-- SkinArtGear (Phase 8, ARCHITECTURE section 66): blasters, pickaxes and wall skins of season 1, the limited bundles,
-- the free chests and the MASTER BUILDER pass. Conventions as in SkinArt (Items, Walls, Fx).
return function(SkinArt)
	local K = SkinArt.Kit
	local ramp, flat, soft, hash, rgb, burst = K.ramp, K.flat, K.soft, K.hash, K.rgb, K.burst
	local inner, wallShine, sparkle = K.inner, K.wallShine, K.sparkle
	local TAU = 2 * math.pi
	local B, P, W = SkinArt.Items.Blaster, SkinArt.Items.Pickaxe, SkinArt.Walls
	local FB, FP, FW = SkinArt.Fx.Blaster, SkinArt.Fx.Pickaxe, SkinArt.Fx.Wall

	local function body(a)
		return a.body[1], a.body[2], a.body[3], a.body[4]
	end

	-- magazine cells: fn(x, y, rim) -> letter
	local function magazine(v, a, fn)
		if not a.mag then
			return
		end
		local x1, y1, x2, y2 = a.mag[1], a.mag[2], a.mag[3], a.mag[4]
		for y = y1, y2 do
			for x = x1, x2 do
				local c = fn(x, y, x == x1 or x == x2 or y == y2)
				if c then
					v:set(x, y, c)
				end
			end
		end
	end

	-----------------------------------------------------------------------------------------------
	-- BLASTERS
	-----------------------------------------------------------------------------------------------

	-- Dragonfire (Legendary): the barrel is a horned dragon head that breathes; red scales, gold spikes, ember magazine.
	local FLAME = {
		{ "ff  ", "FFf ", "ff  " },
		{ "fff ", "FFFf", "ff  " },
		{ "f f ", "FFff", "fff " },
		{ "ff f", "FFf ", " f  " },
	}
	B.Dragon = {
		pad = { 3, 10, 6, 2 },
		frames = 4,
		fps = 8,
		palette = {
			M = ramp(206, 38, 40),
			m = ramp(142, 18, 34),
			K = ramp(84, 26, 34),
			g = ramp(246, 196, 72),
			w = flat(255, 250, 232),
			y = flat(255, 238, 90),
			k = flat(28, 8, 18),
			f = flat(255, 138, 30),
			F = flat(255, 232, 130),
			G = flat(255, 200, 80),
			u = soft(255, 130, 30, 0.3),
		},
		paint = function(v, ctx)
			local a, i = ctx.a, ctx.i
			local x1, y1, x2 = body(a)
			v:each(function(x, y, c)
				if c == "M" and (x + (y % 2) * 2) % 4 == 0 then
					return "m"
				end
				return nil
			end)
			for x = x1 + 1, x2 - 2, 4 do
				v:stamp(x, y1 - 2, { "g  ", "gg " })
			end
			magazine(v, a, function(x, y, rim)
				return if rim then "g" elseif (x + y + i) % 2 == 0 then "f" else "F"
			end)
			local rx, ry = a.rear[1], a.rear[2]
			v:stamp(rx - 4, ry - 2, { "g    ", "Mg   ", " MM  ", "  MMM" })
			local ux, uy = a.muzzle[1], a.muzzle[2]
			v:stamp(ux - 6, uy - 5, {
				"gg        ",
				" ggg      ",
				"  MMMMM   ",
				" MMMykMMM ",
				" mMMMMMMMg",
				" mMMwkwkw ",
				" mMMkkkk  ",
				" mMMMwMw  ",
				"  mmmmm   ",
			})
			v:stamp(ux + 2, uy, FLAME[i])
			ctx.canvas:halo("u", 2, function(c)
				return c == "f" or c == "F"
			end)
		end,
	}
	FB.Dragon = {
		muzzle = {
			duration = 0.04,
			extent = 44,
			bursts = {
				burst(8, { rgb(255, 240, 150), rgb(255, 150, 30), rgb(220, 50, 20) }, { 0, 360 }, { 14, 36 }, { 1, 3 }, { 0.25, 0.45 }, -30),
				burst(3, { rgb(90, 60, 60) }, { -40, 40 }, { 6, 12 }, { 2, 3 }, { 0.4, 0.6 }, -20),
			},
		},
	}

	-- Neon Edge (Legendary): matte black with running neon and a plasma blade for a bayonet.
	B.Ronin = {
		pad = { 3, 10, 4, 3 },
		frames = 6,
		fps = 10,
		palette = {
			M = ramp(44, 46, 78),
			K = ramp(24, 22, 44),
			p = flat(255, 48, 148),
			q = flat(140, 24, 100),
			c = flat(90, 244, 255),
			C = flat(236, 255, 255),
			g = ramp(236, 190, 80),
			G = flat(255, 120, 190),
			u = soft(70, 220, 255, 0.34),
			U = soft(255, 60, 160, 0.26),
		},
		paint = function(v, ctx)
			local a, i = ctx.a, ctx.i
			local x1, y1, x2, y2 = body(a)
			local ux, uy = a.muzzle[1], a.muzzle[2]
			local mid = (y1 + y2) // 2
			for x = x1, ux - 1 do
				if v:get(x, mid) ~= "." then
					v:set(x, mid, if (x - i * 2) % 12 < 4 then "p" else "q")
				end
			end
			for x = x1 + 1, x2 - 1, 3 do
				v:set(x, y1 - 1, "K")
				v:set(x + 1, y1 - 1, "M")
			end
			magazine(v, a, function(x, y, rim)
				return if rim then "K" elseif (y + i) % 3 == 0 then "C" else "c"
			end)
			-- tassel at the stock
			local rx, ry = a.rear[1], a.rear[2]
			local sway = if i <= 3 then 0 else -1
			v:stamp(rx - 2, ry, { "gg", "p ", "pp" })
			v:set(rx - 2 + sway, ry + 3, "p")
			v:set(rx - 1 + sway, ry + 4, "q")
			-- plasma blade under the barrel
			local by = uy + 2
			v:rect(x2 - 1, by - 1, x2, by + 2, "g")
			for k = 1, ux - x2 + 8 do
				local x = x2 + k
				local up = if k > ux - x2 + 5 then 1 else 0
				v:set(x, by - up, if (k - i * 3) % 18 < 2 then "C" elseif k % 2 == 0 then "C" else "c")
				if k < ux - x2 + 7 then
					v:set(x, by + 1 - up, "c")
				end
			end
			v:set(ux, uy, "G")
			ctx.canvas:halo("u", 2, function(c)
				return c == "c" or c == "C"
			end)
			ctx.canvas:halo("U", 1, function(c)
				return c == "p"
			end)
		end,
	}
	FB.Ronin = {
		muzzle = {
			duration = 0.04,
			extent = 40,
			bursts = {
				burst(6, { rgb(255, 48, 148), rgb(90, 244, 255) }, { 60, 120 }, { 20, 46 }, { 1, 2 }, { 0.15, 0.3 }, 0),
				burst(2, { rgb(236, 255, 255) }, { 0, 360 }, { 10, 20 }, { 1, 1 }, { 0.2, 0.35 }, 0, "star"),
			},
		},
	}

	-- Foxfire (Legendary): white lacquer with vermilion marks, a fox mask on top, a bushy tail for a stock, a gold bell
	-- and a blue spirit flame at the muzzle.
	local FOXFLAME = {
		{ " c  ", "cCc ", "CCCc", " cc " },
		{ "  c ", " cC ", "cCCc", " cc " },
		{ " c  ", " Cc ", "cCCc", "cc  " },
		{ "c   ", " cc ", "cCCc", " cc " },
	}
	local BELL = { 0, 1, 0, -1 }
	B.Kitsune = {
		pad = { 7, 6, 6, 4 },
		frames = 4,
		fps = 6,
		palette = {
			M = ramp(246, 242, 248),
			K = ramp(196, 34, 52),
			r = ramp(226, 50, 62),
			w = ramp(255, 255, 255),
			o = ramp(255, 176, 190),
			k = flat(48, 20, 40),
			g = ramp(250, 204, 84),
			c = flat(70, 180, 255),
			C = flat(220, 250, 255),
			G = flat(150, 226, 255),
			u = soft(80, 180, 255, 0.32),
		},
		paint = function(v, ctx)
			local a, i = ctx.a, ctx.i
			local x1, y1, x2, y2 = body(a)
			v:each(function(x, y, c)
				if c == "M" and y == y2 and x >= x1 and x <= x2 then
					return "r"
				end
				if c == "M" and x > x2 - 5 and x <= x2 and (x - y) % 3 == 0 then
					return "r"
				end
				return nil
			end)
			magazine(v, a, function(x, y, rim)
				return if rim then "g" elseif (x + y + i) % 2 == 0 then "C" else "c"
			end)
			local rx, ry = a.rear[1], a.rear[2]
			v:stamp(rx - 7, ry - 4 + (if i == 2 or i == 3 then 1 else 0), {
				" rr     ",
				"rrww    ",
				"rwwww   ",
				" wwwwww ",
				"  wwwwww",
				"    www ",
			})
			local mx, my = a.mount[1], a.mount[2]
			v:stamp(mx - 3, my - 6, {
				"w     w",
				"ww   ww",
				"wowwwow",
				"wwwrwww",
				"wkkwkkw",
				"rwwwwwr",
				" wwkww ",
			})
			local dx, dy = a.drip[1], a.drip[2]
			local bx = x2 - 1
			v:set(bx, y2 + 1, "r")
			v:stamp(bx - 1 + BELL[i], y2 + 2, { " g ", "ggg", " k " })
			v:stamp(a.muzzle[1] + 1, a.muzzle[2] - 2, FOXFLAME[i])
			v:set(dx, dy, "C")
			ctx.canvas:halo("u", 2, function(c)
				return c == "c" or c == "C"
			end)
		end,
	}
	FB.Kitsune = {
		muzzle = {
			duration = 0.04,
			extent = 40,
			bursts = {
				burst(6, { rgb(120, 210, 255), rgb(230, 252, 255), rgb(60, 130, 240) }, { 0, 360 }, { 10, 26 }, { 1, 2 }, { 0.35, 0.6 }, -40),
				burst(2, { rgb(255, 170, 200) }, { 0, 360 }, { 8, 18 }, { 1, 2 }, { 0.4, 0.6 }, 20),
			},
		},
	}

	-- Retro Zapper (Epic): a 1950s ray gun: cream enamel, a red fin, teal rings that light up one by one, a glass bulb.
	B.Zapper = {
		pad = { 3, 6, 5, 1 },
		frames = 6,
		fps = 10,
		palette = {
			M = ramp(250, 226, 176),
			K = ramp(212, 74, 58),
			r = ramp(236, 88, 64),
			t = flat(34, 150, 158),
			T = flat(140, 255, 240),
			s = ramp(184, 190, 206),
			k = flat(40, 30, 60),
			n = flat(255, 214, 80),
			b = flat(150, 255, 220),
			w = flat(255, 255, 255),
			G = flat(190, 255, 230),
			u = soft(120, 255, 220, 0.34),
		},
		paint = function(v, ctx)
			local a, i = ctx.a, ctx.i
			local x1, y1, x2, y2 = body(a)
			local ux, uy = a.muzzle[1], a.muzzle[2]
			-- rounded back and a swept fin
			v:stamp(a.rear[1] - 2, y1 - 4, {
				"rrr    ",
				" rrrr  ",
				"  rrrrr",
				"   rrrr",
			})
			v:rect(x1, y1, x1, y2, "r")
			-- dial
			local cx = x1 + 5
			v:rect(cx - 1, y1, cx + 1, y1 + 2, "w")
			v:set(cx, y1 + 1, "k")
			v:set(cx + ({ -1, 0, 1, 1, 0, -1 })[i], y1, "r")
			for x = cx + 3, x2 - 1, 2 do
				v:set(x, y2, "n")
			end
			-- rings around the barrel
			local ring = 0
			for x = x2 + 1, ux - 1, 2 do
				ring += 1
				local on = (ring + 6 - i) % 3 == 0
				v:rect(x, uy - 2, x, uy + 2, if on then "T" else "t")
				v:rect(x + 1, uy - 1, x + 1, uy + 1, "s")
			end
			magazine(v, a, function(x, _, rim)
				return if rim then "s" elseif (x + i) % 2 == 0 then "T" else "t"
			end)
			v:stamp(ux, uy - 2, { "s bb ", "sbwbb", "sbbbb", "sbbbb", "s bb " })
			if i % 3 == 0 then
				v:stamp(ux + 4, uy - 3, { " w", "w " })
				v:stamp(ux + 4, uy + 2, { "w ", " w" })
			end
			ctx.canvas:halo("u", 2, function(c)
				return c == "b" or c == "T"
			end)
		end,
	}
	FB.Zapper = {
		muzzle = {
			duration = 0.04,
			extent = 36,
			bursts = {
				burst(4, { rgb(150, 255, 220), rgb(255, 255, 255) }, { 0, 360 }, { 14, 30 }, { 1, 1 }, { 0.2, 0.35 }, 0, "star"),
				burst(4, { rgb(60, 200, 200), rgb(255, 214, 80) }, { 40, 140 }, { 16, 34 }, { 1, 2 }, { 0.2, 0.3 }, 0),
			},
		},
	}

	-- Sunflare (Legendary): white gold with a small sun that turns on the rail and a corona at the muzzle.
	B.Solar = {
		pad = { 4, 5, 8, 1 },
		frames = 8,
		fps = 10,
		palette = {
			M = ramp(250, 240, 218),
			K = ramp(176, 92, 30),
			g = ramp(250, 190, 56),
			o = flat(255, 140, 30),
			y = flat(255, 224, 90),
			W = flat(255, 255, 236),
			r = ramp(228, 70, 36),
			G = flat(255, 250, 200),
			u = soft(255, 190, 60, 0.34),
			U = soft(255, 190, 60, 0.16),
		},
		paint = function(v, ctx)
			local a, i = ctx.a, ctx.i
			local x1, y1, x2, y2 = body(a)
			v:each(function(x, y, c)
				if c == "M" and (y == y1 or y == y2) and x >= x1 and x <= x2 then
					return "g"
				end
				if c == "M" and x > x2 then
					return if (x + i) % 4 == 0 then "y" else "g"
				end
				return nil
			end)
			for x = x1 + 2, x2 - 1, 3 do
				v:set(x, y1 + 1, "r")
			end
			magazine(v, a, function(x, y, rim)
				return if rim then "g" elseif (x + y + i) % 3 == 0 then "W" else "o"
			end)
			-- wing at the stock
			local rx, ry = a.rear[1], a.rear[2]
			v:stamp(rx - 4, ry - 3, { "g    ", "yg   ", "Myg  ", " MMgg" })
			-- the sun
			local mx, my = a.mount[1], a.mount[2] - 4
			for k = 0, 7 do
				local t = k / 8 * TAU + i / 8 * TAU / 8
				local long = k % 2 == 0
				for r = 3, if long then 5 else 4 do
					v:set(math.round(mx + r * math.cos(t)), math.round(my + r * math.sin(t)), if long then "o" else "y")
				end
			end
			v:stamp(mx - 2, my - 2, { " yyy ", "yWWyy", "yWyyo", "yyyoo", " yoo " })
			local ux, uy = a.muzzle[1], a.muzzle[2]
			v:rect(ux, uy - 2, ux, uy + 2, "g")
			v:stamp(ux + 1, uy - 2, if i % 2 == 0 then { "y  ", "oy ", "WWy", "oy ", "y  " } else { " y ", "o  ", "WWo", "o  ", " y " })
			ctx.canvas:halo("u", 2, function(c)
				return c == "y" or c == "W" or c == "o"
			end)
			ctx.canvas:halo("U", 1, function(c)
				return c == "u"
			end)
		end,
	}
	FB.Solar = {
		muzzle = {
			duration = 0.04,
			extent = 44,
			bursts = {
				burst(8, { rgb(255, 255, 220), rgb(255, 214, 80), rgb(255, 140, 30) }, { 0, 360 }, { 16, 38 }, { 1, 2 }, { 0.2, 0.35 }, 0),
				burst(2, { rgb(255, 250, 200) }, { 0, 360 }, { 8, 16 }, { 1, 1 }, { 0.3, 0.5 }, 0, "star"),
			},
		},
	}

	-- Bubble Blaster (Rare): a pink toy gun with a soap tank and a wand ring; bubbles swell and float off.
	B.Bubble = {
		pad = { 1, 8, 6, 1 },
		frames = 6,
		fps = 6,
		palette = {
			M = ramp(255, 138, 190),
			K = ramp(120, 92, 220),
			n = ramp(255, 226, 96),
			b = flat(112, 214, 255),
			B = flat(190, 242, 255),
			w = flat(255, 255, 255),
			G = flat(220, 250, 255),
			s = soft(190, 240, 255, 0.45),
		},
		paint = function(v, ctx)
			local a, i = ctx.a, ctx.i
			local x1, y1, x2, y2 = body(a)
			for x = x1 + 1, x2, 3 do
				v:set(x, y2, "w")
			end
			v:rect(x1, y1, x1 + 1, y2, "n")
			local mx, my = a.mount[1], a.mount[2]
			v:stamp(mx - 3, my - 5, { " nnnnn ", " BBBBB ", "bBwBBBb", "bBBBBBb", "bbbbbbb", " bbbbb " })
			for k = 0, 2 do
				v:set(mx - 2 + (k * 2 + i) % 5, my - 1 - (i + k * 2) % 4, "w")
			end
			magazine(v, a, function(x, y, rim)
				return if rim then "n" elseif (x + y + i) % 2 == 0 then "B" else "b"
			end)
			local ux, uy = a.muzzle[1], a.muzzle[2]
			v:stamp(ux, uy - 2, { " nn ", "n  n", "n  n", "n  n", " nn " })
			if i <= 2 then
				v:set(ux + 2, uy, "B")
			elseif i <= 4 then
				v:stamp(ux + 2, uy - 1, { "bb ", "wBb", "bb " })
			else
				v:stamp(ux + 4, uy - 2 - (i - 5), { " bb ", "bw b", "b  b", " bb " })
			end
			v:stamp(ux + 5, uy - 5 + i % 3, { "b" })
		end,
	}
	FB.Bubble = {
		muzzle = {
			duration = 0.04,
			extent = 36,
			bursts = { burst(7, { rgb(190, 242, 255), rgb(255, 255, 255), rgb(255, 170, 214) }, { 0, 360 }, { 6, 18 }, { 1, 3 }, { 0.4, 0.7 }, -24) },
		},
	}

	-----------------------------------------------------------------------------------------------
	-- PICKAXES (grip bottom left, head top right)
	-----------------------------------------------------------------------------------------------

	-- Dragon Fang (Legendary): a horned dragon skull grips two long ivory fangs; the eye glows and blinks.
	P.Dragon = {
		pad = { 3, 5, 6, 1 },
		frames = 4,
		fps = 6,
		palette = {
			H = ramp(120, 24, 34),
			M = ramp(206, 38, 40),
			r = ramp(206, 38, 40),
			m = ramp(142, 18, 34),
			w = ramp(236, 218, 180),
			W = ramp(255, 252, 236),
			g = ramp(246, 196, 72),
			y = flat(255, 238, 90),
			k = flat(28, 8, 18),
			u = soft(255, 130, 30, 0.3),
		},
		paint = function(v, ctx)
			local i = ctx.i
			v:each(function(x, y, c)
				if c == "M" then
					return "."
				end
				if c == "H" and y % 3 == 0 then
					return "g"
				end
				return nil
			end)
			v:stamp(-1, -3, {
				"       g       g     ",
				"       gg     gg     ",
				"   WWWW grrrrrg WW   ",
				" WWWWWWWrrrrrrrWWWWW ",
				"WWWwwwwrryyryyrrwwWWW",
				"Www    rrykrkyrr  wwW",
				"w       mrrrrrm     w",
				"         mWkWm       ",
				"          rrr        ",
			})
			if i == 4 then
				v:rect(8, 1, 13, 2, "m")
			end
			v:stamp(2, 14, { " gg", "gg " })
			ctx.canvas:halo("u", 2, function(c)
				return c == "y"
			end)
		end,
	}
	FP.Dragon = {
		arc = { rgb(255, 150, 40), rgb(255, 230, 140), rgb(220, 50, 30) },
		hit = {
			duration = 0.04,
			extent = 36,
			bursts = { burst(7, { rgb(255, 150, 40), rgb(255, 230, 140), rgb(210, 40, 30) }, { -80, 80 }, { 14, 34 }, { 1, 2 }, { 0.3, 0.5 }, 50) },
		},
	}

	-- Plasma Katana (Legendary): a humming cyan blade with a light running to the tip and a magenta wrapped grip.
	P.Ronin = {
		pad = { 2, 5, 7, 2 },
		frames = 6,
		fps = 12,
		palette = {
			H = ramp(30, 28, 54),
			M = ramp(90, 244, 255),
			p = ramp(236, 40, 130),
			k = ramp(34, 30, 60),
			g = ramp(246, 200, 84),
			c = flat(60, 214, 255),
			C = flat(168, 250, 255),
			W = flat(255, 255, 255),
			u = soft(70, 220, 255, 0.36),
			U = soft(255, 60, 170, 0.2),
		},
		paint = function(v, ctx)
			local i = ctx.i
			v:each(function()
				return "."
			end)
			for k = 0, 4 do
				local c = if k % 2 == 0 then "p" else "k"
				v:set(1 + k, 16 - k, c)
				v:set(2 + k, 16 - k, c)
			end
			v:set(0, 17, "g")
			v:set(1, 17, "g")
			v:stamp(4, 9, { "g   ", " gg ", " gg ", "   g" })
			for k = 0, 14 do
				local x, y = 7 + k, 10 - k
				if k > 10 then
					x -= (k - 10) // 2
				end
				local hot = (k - i * 3) % 18 < 3
				v:set(x, y, if hot then "W" else "C")
				v:set(x - 1, y, "W")
				if k < 14 then
					v:set(x + 1, y, "c")
				end
			end
			ctx.canvas:halo("u", 2, function(c)
				return c == "c" or c == "C" or c == "W"
			end)
			if i % 2 == 0 then
				ctx.canvas:halo("U", 1, function(c)
					return c == "u"
				end)
			end
		end,
	}
	FP.Ronin = {
		arc = { rgb(90, 244, 255), rgb(236, 255, 255), rgb(255, 48, 148) },
		hit = {
			duration = 0.04,
			extent = 36,
			bursts = { burst(6, { rgb(90, 244, 255), rgb(255, 48, 148), rgb(255, 255, 255) }, { 0, 360 }, { 18, 42 }, { 1, 1 }, { 0.15, 0.3 }, 0) },
		},
	}

	-- Spirit Fan (Legendary): an open war fan, white paper with a red sun, gold rim, foxfire on the tips.
	P.Kitsune = {
		pad = { 2, 5, 5, 2 },
		frames = 4,
		fps = 6,
		palette = {
			H = ramp(60, 34, 52),
			M = ramp(250, 246, 250),
			w = ramp(252, 248, 252),
			q = flat(202, 190, 220),
			r = ramp(222, 40, 58),
			k = ramp(84, 30, 44),
			g = ramp(250, 204, 84),
			c = flat(80, 190, 255),
			C = flat(226, 252, 255),
			u = soft(80, 180, 255, 0.34),
		},
		paint = function(v, ctx)
			local i = ctx.i
			v:each(function()
				return "."
			end)
			for y = -4, 17 do
				for x = 0, 21 do
					local dx, dy = x - 3, 15 - y
					local r = math.sqrt(dx * dx + dy * dy)
					local ang = math.deg(math.atan2(dy, dx))
					if r >= 3 and r <= 16.6 and ang >= -3 and ang <= 93 then
						local rib = (ang + 3) % 16 < (if r > 9 then 4 else 8)
						local c
						if r > 15.2 + (if rib then 0 else -0.8) then
							c = "g"
						elseif r > 7.5 then
							local sx, sy = x - 11, y - 7
							c = if sx * sx + sy * sy <= 10 then "r" elseif rib then "q" else "w"
						else
							c = if rib then "k" elseif r > 6.2 then "g" else nil
						end
						if c then
							v:set(x, y, c)
						end
					end
				end
			end
			v:stamp(1, 14, { " gg", "kgg", "rk ", "r  " })
			for k = 0, 2 do
				local t = math.rad(12 + k * 33)
				local fx, fy = math.round(3 + 17 * math.cos(t)), math.round(15 - 17 * math.sin(t))
				v:set(fx, fy, "C")
				v:set(fx, fy - 1, "c")
				if (i + k) % 2 == 0 then
					v:set(fx + (if i > 2 then 1 else 0), fy - 2, "c")
				end
			end
			ctx.canvas:halo("u", 2, function(c)
				return c == "c" or c == "C"
			end)
		end,
	}
	FP.Kitsune = {
		arc = { rgb(255, 255, 255), rgb(255, 120, 140), rgb(120, 210, 255) },
		hit = {
			duration = 0.04,
			extent = 36,
			bursts = {
				burst(5, { rgb(120, 210, 255), rgb(230, 252, 255) }, { 0, 360 }, { 8, 22 }, { 1, 2 }, { 0.35, 0.6 }, -40),
				burst(3, { rgb(255, 170, 200), rgb(255, 120, 140) }, { 0, 360 }, { 10, 22 }, { 1, 2 }, { 0.4, 0.6 }, 30),
			},
		},
	}

	-- Sunbreaker (Legendary): a blazing sun on a white gold staff; the corona turns.
	P.Solar = {
		pad = { 1, 7, 7, 1 },
		frames = 8,
		fps = 10,
		palette = {
			H = ramp(248, 238, 216),
			M = ramp(250, 190, 56),
			g = ramp(250, 190, 56),
			r = ramp(228, 70, 36),
			o = flat(255, 132, 28),
			y = flat(255, 216, 76),
			Y = flat(255, 240, 150),
			W = flat(255, 255, 240),
			u = soft(255, 180, 50, 0.36),
			U = soft(255, 180, 50, 0.16),
		},
		paint = function(v, ctx)
			local i = ctx.i
			v:each(function(_, y, c)
				if c == "M" then
					return "."
				end
				return if c == "H" and (y == 9 or y == 12) then "g" else nil
			end)
			local cx, cy = 14, 2
			for y = cy - 8, cy + 8 do
				for x = cx - 8, cx + 8 do
					local dx, dy = x - cx, y - cy
					local r = math.sqrt(dx * dx + dy * dy)
					local t = math.atan2(dy, dx) + (i - 1) / 8 * TAU / 8
					local tooth = (t / TAU * 8) % 1
					local reach = 5 + 3.2 * (1 - math.abs(tooth - 0.5) * 2)
					if r <= 4.3 then
						v:set(x, y, if dx + dy < -3 then "W" elseif dx + dy < 1 then "Y" else "y")
					elseif r <= 5.1 then
						v:set(x, y, "r")
					elseif r <= reach then
						v:set(x, y, if r > reach - 1.2 then "y" else "o")
					end
				end
			end
			v:stamp(9, 5, { "gg ", "ggg", " gg" })
			v:stamp(3, 14, { " gg", "gr " })
			ctx.canvas:halo("u", 2, function(c)
				return c == "o" or c == "y" or c == "Y"
			end)
			ctx.canvas:halo("U", 1, function(c)
				return c == "u"
			end)
		end,
	}
	FP.Solar = {
		arc = { rgb(255, 255, 220), rgb(255, 214, 80), rgb(255, 130, 30) },
		hit = {
			duration = 0.04,
			extent = 40,
			bursts = {
				burst(8, { rgb(255, 250, 200), rgb(255, 200, 60), rgb(255, 120, 30) }, { 0, 360 }, { 16, 38 }, { 1, 2 }, { 0.2, 0.4 }, 0),
				burst(2, { rgb(255, 255, 230) }, { 0, 360 }, { 8, 16 }, { 1, 1 }, { 0.3, 0.5 }, 0, "star"),
			},
		},
	}

	-- Bone Breaker (Epic): a grinning skull with two rib picks on a thigh bone.
	P.Bone = {
		pad = { 3, 5, 6, 2 },
		frames = 4,
		fps = 4,
		palette = {
			H = ramp(226, 214, 184),
			M = ramp(240, 232, 208),
			b = ramp(236, 226, 198),
			B = ramp(255, 252, 238),
			s = ramp(178, 160, 132),
			k = flat(34, 22, 34),
			v = flat(190, 90, 255),
			V = flat(240, 206, 255),
			n = ramp(110, 60, 150),
			u = soft(190, 90, 255, 0.34),
		},
		paint = function(v, ctx)
			local i = ctx.i
			v:each(function(x, y, c)
				if c == "M" then
					return "."
				end
				return if c == "H" and y >= 9 and y <= 11 and y ~= 10 then "n" else nil
			end)
			v:stamp(-1, -3, {
				"         bBBBBBb      ",
				"   bbb  bBBBBBBBb bb  ",
				" bBBBBbbBkkBBBkkBbBBb ",
				"bBBbbbbbBkkkBkkkBbbBBb",
				"bbs  ss bBkkBkkBb ssbb",
				"bs       bBBkBBb    sb",
				"b         BkBkB      b",
				"          BkBkB       ",
			})
			local e = if i == 3 then "V" else "v"
			v:set(9, 0, e)
			v:set(14, 0, e)
			v:stamp(1, 13, { "bb  ", "bBbb", " Bb ", "bbb ", "bb  " })
			ctx.canvas:halo("u", 2, function(c)
				return c == "v" or c == "V"
			end)
		end,
	}
	FP.Bone = {
		arc = { rgb(255, 252, 238), rgb(200, 120, 255) },
		hit = {
			duration = 0.04,
			extent = 32,
			bursts = { burst(6, { rgb(240, 232, 208), rgb(190, 90, 255), rgb(178, 160, 132) }, { -80, 80 }, { 12, 28 }, { 1, 2 }, { 0.3, 0.5 }, 70) },
		},
	}

	-- Candy Crusher (Rare): a candy cane with a hook on both sides and a green bow.
	P.CandyCane = {
		pad = { 1, 3, 4, 1 },
		palette = {
			H = ramp(255, 250, 250),
			M = ramp(255, 250, 250),
			r = ramp(232, 44, 66),
			w = ramp(255, 250, 250),
			n = ramp(64, 190, 96),
			N = flat(150, 240, 150),
		},
		paint = function(v)
			v:each(function(_, _, c)
				return if c == "M" then "." else nil
			end)
			v:stamp(1, -1, {
				"    wwwwwwwww    ",
				"  wwwwwwwwwwwww  ",
				" wwwwwwwwwwwwwww ",
				"wwww    www  wwww",
				"www     www   www",
				"ww      www    ww",
			})
			v:each(function(x, y, c)
				if c == "w" then
					return if (x + y) % 6 < 3 then "r" else nil
				end
				if c == "H" then
					return if (y * 2 + x) % 6 < 3 then "r" else nil
				end
				return nil
			end)
			v:stamp(7, 3, { "nn   nn", "nNnNnNn", "nn N nn", "  n n  ", " n   n " })
		end,
	}
	FP.CandyCane = {
		arc = { rgb(255, 255, 255), rgb(255, 90, 110) },
		hit = {
			duration = 0.04,
			extent = 32,
			bursts = { burst(5, { rgb(232, 44, 66), rgb(255, 255, 255), rgb(64, 190, 96) }, { -80, 80 }, { 10, 24 }, { 1, 2 }, { 0.3, 0.5 }, 60) },
		},
	}

	-----------------------------------------------------------------------------------------------
	-- WALLS (intact face 40x32 and cap 40x6; paint inside x 2..39, no see-through pixels)
	-----------------------------------------------------------------------------------------------

	-- Dragon Scale (Legendary, brick): rows of crimson scales in gold frames round a living eye that looks about.
	local LOOK = { 0, 0, 2, 2, 0, -2, -2, 0 }
	W.Brick.DragonScale = {
		frames = 8,
		fps = 5,
		palette = {
			A = flat(236, 74, 52), a = flat(190, 36, 42), d = flat(122, 18, 34), g = flat(236, 184, 64), G = flat(255, 236, 150),
			y = flat(255, 206, 60), Y = flat(255, 246, 170), o = flat(236, 120, 30), e = flat(22, 8, 16), q = flat(150, 100, 28),
		},
		face = function(g, ctx)
			local i = ctx.i
			inner(g, "d")
			for row = 0, 5 do
				local oy = 2 + row * 5
				for col = -1, 5 do
					local ox = 2 + col * 8 + (row % 2) * 4
					for y = 0, 5 do
						local half = if y < 3 then 4 else ({ 3.5, 2.5, 1 })[y - 2]
						for x = 0, 7 do
							local px, py = ox + x, oy + y
							if math.abs(x - 3.5) < half and px >= 2 and px <= 39 and py <= 31 then
								local edge = math.abs(x - 3.5) > half - 1
								local glow = (col * 3 + row * 5 + i) % 24 == 0
								g:set(px, py, if edge or y == 5 then "d" elseif glow then "y" elseif y < 2 and x < 4 then "A" else "a")
							end
						end
					end
				end
			end
			-- gold frame
			for x = 2, 39 do
				g:set(x, 2, if x % 6 == 2 then "G" else "g")
				g:set(x, 31, "q")
				g:set(x, 30, "g")
			end
			-- the eye
			local shut = i == 8
			for y = 9, 23 do
				for x = 8, 33 do
					local dx, dy = (x - 20.5) / 12.5, (y - 16) / 7.4
					local lens = math.abs(dy) + dx * dx
					if lens <= 1 then
						local c
						if lens > 0.78 then
							c = "g"
						elseif lens > 0.64 then
							c = "e"
						elseif shut then
							c = if y == 16 then "e" else "a"
						else
							local px = x - 20.5 - LOOK[i]
							local d = math.sqrt(px * px + (y - 16) ^ 2)
							c = if math.abs(px) < 1.2 then "e" elseif d < 3 then "Y" elseif d < 6 then "y" else "o"
						end
						g:set(x, y, c)
					end
				end
			end
			if not shut then
				g:rect(17 + LOOK[i], 13, 18 + LOOK[i], 14, "Y")
			end
		end,
		cap = function(g, ctx)
			inner(g, "a")
			for x = 2, 39 do
				g:set(x, 2, "g")
				g:set(x, 5, "q")
				if x % 6 == 2 then
					g:set(x, 3, "G")
					g:set(x, 4, "g")
				elseif x % 6 == 5 then
					g:set(x, 3, if (x // 6 + ctx.i) % 6 == 0 then "y" else "A")
				end
			end
		end,
	}
	FW.DragonScale = {
		debris = { rgb(206, 38, 40), rgb(122, 18, 34), rgb(246, 196, 72) },
		ambient = {
			every = { 1.2, 2.2 },
			spec = {
				duration = 0.05, extent = 40, ring = 8,
				bursts = { burst(3, { rgb(255, 150, 40), rgb(255, 226, 120) }, { -25, 25 }, { 6, 14 }, { 1, 1 }, { 0.6, 1.0 }, -10, "square", "ring") },
			},
		},
	}

	-- Synthwave (Legendary, metal): a striped sun sinks behind a neon grid that rolls towards you.
	W.Metal.Synthwave = {
		frames = 8,
		fps = 10,
		palette = {
			n = flat(24, 10, 52), N = flat(52, 16, 88), m = flat(104, 24, 120), q = flat(170, 36, 130),
			p = flat(255, 70, 190), P = flat(255, 190, 240), y = flat(255, 226, 92), o = flat(255, 144, 60), r = flat(255, 70, 110),
			c = flat(70, 230, 255), w = flat(255, 255, 255), k = flat(14, 6, 32),
		},
		face = function(g, ctx)
			local i = ctx.i
			for y = 2, 31 do
				for x = 2, 39 do
					local c
					if y <= 19 then
						c = if y < 7 then "n" elseif y < 12 then "N" elseif y < 16 then "m" else "q"
						if y < 10 and hash(x, y, 33) > 0.95 then
							c = if (x + i) % 4 < 2 then "w" else "P"
						end
						local dx, dy = x - 20.5, y - 14
						if dx * dx + dy * dy <= 92 then
							local cut = y >= 13 and (y - 13) % 3 == 2
							if not cut then
								c = if y < 9 then "y" elseif y < 14 then "o" else "r"
							end
						end
					else
						c = "n"
						local z = (y - 19) / 12
						local gx = (x - 20.5) / (0.35 + z * 1.5)
						if math.abs((gx + 40) % 8 - 4) < 0.62 / (0.35 + z) then
							c = "p"
						end
					end
					g:set(x, y, c)
				end
			end
			for x = 2, 39 do
				g:set(x, 20, if (x + i * 4) % 32 < 5 then "w" else "c")
			end
			for k = 0, 3 do
				local t = (k + (i - 1) / 8) / 4
				local y = 21 + math.floor(t * t * 10 + 0.5)
				for x = 2, 39 do
					g:set(x, y, if g:get(x, y) == "p" then "P" else "p")
				end
			end
			-- mountains
			for _, m in { { 5, 6 }, { 11, 4 }, { 31, 4 }, { 37, 7 } } do
				for h = 0, m[2] do
					for x = m[1] - (m[2] - h), m[1] + (m[2] - h) do
						if x >= 2 and x <= 39 then
							g:set(x, 19 - h, if x == m[1] - (m[2] - h) then "c" else "k")
						end
					end
				end
			end
		end,
		cap = function(g, ctx)
			inner(g, "k")
			for x = 2, 39 do
				g:set(x, 3, if (x - ctx.i * 2) % 16 < 5 then "P" else "p")
				g:set(x, 4, if (x + ctx.i * 2) % 16 < 5 then "w" else "c")
			end
		end,
	}
	FW.Synthwave = {
		debris = { rgb(255, 70, 190), rgb(70, 230, 255), rgb(52, 16, 88), rgb(255, 144, 60) },
		ambient = {
			every = { 1.2, 2.2 },
			spec = {
				duration = 0.05, extent = 40, ring = 8,
				bursts = { burst(3, { rgb(255, 120, 220), rgb(120, 240, 255), rgb(255, 226, 92) }, { -20, 20 }, { 5, 12 }, { 1, 1 }, { 0.5, 0.9 }, -6, "square", "ring") },
			},
		},
	}

	-- Moon Shrine (Legendary, wood): vermilion shrine gate with a straw rope, paper streamers that sway, a fox seal and two
	-- lanterns that flicker.
	local SWAY = { 0, 1, 1, 0, -1, -1 }
	W.Wood.Shrine = {
		frames = 6,
		fps = 5,
		palette = {
			r = flat(206, 44, 46), R = flat(236, 82, 66), d = flat(128, 20, 38), n = flat(40, 22, 58), b = flat(64, 38, 88),
			w = flat(252, 248, 252), q = flat(208, 200, 226), s = flat(236, 206, 130), t = flat(176, 136, 66), g = flat(250, 204, 84),
			y = flat(255, 232, 130), o = flat(255, 168, 60), k = flat(30, 12, 30), c = flat(110, 206, 255),
		},
		face = function(g, ctx)
			local i = ctx.i
			for y = 2, 31 do
				for x = 2, 39 do
					g:set(x, y, if (x - 2) % 6 == 5 then "n" else "b")
				end
			end
			-- posts and beams
			for _, x in { 4, 33 } do
				g:rect(x, 2, x + 4, 31, "r")
				g:rect(x, 2, x, 31, "R")
				g:rect(x + 4, 2, x + 4, 31, "d")
				g:rect(x, 28, x + 4, 31, "k")
			end
			g:rect(2, 2, 39, 3, "k")
			g:rect(2, 4, 39, 6, "r")
			g:rect(2, 4, 39, 4, "R")
			g:rect(2, 7, 39, 7, "d")
			-- rope and streamers
			for x = 9, 32 do
				local y = 10 + math.round(2 * math.sin((x - 9) / 23 * math.pi))
				g:set(x, y, if (x + y) % 3 == 0 then "t" else "s")
				g:set(x, y + 1, if (x + y) % 3 == 1 then "s" else "t")
			end
			for k, x in { 12, 18, 25, 30 } do
				local top = 12 + math.round(2 * math.sin((x - 9) / 23 * math.pi))
				local sw = SWAY[(i + k - 1) % 6 + 1]
				if k ~= 2 and k ~= 3 then
					g:stamp(x - 1, top, { "ww ", " ww" })
					g:stamp(x - 1 + sw, top + 2, { "ww ", " wq", " w " })
				end
			end
			-- fox seal
			g:stamp(15, 14, {
				"w         w",
				"ww       ww",
				"wrw     wrw",
				"wrwwwwwwwrw",
				"wwwwrrrwwww",
				"wwwwwrwwwww",
				"wkkwwwwwkkw",
				"wwkkwwwkkww",
				"rrwwwwwwwrr",
				" wwwwwwwww ",
				"  qwwkwwq  ",
				"   qwwwq   ",
				"    qwq    ",
			})
			if i == 4 then
				g:set(17, 20, "c")
				g:set(23, 20, "c")
			end
			-- lanterns on the posts
			for k, x in { 4, 33 } do
				local hot = (i + k) % 3 ~= 0
				g:stamp(x, 13, { " kkk ", "ooooo", if hot then "oyyyo" else "oyyoo", if hot then "yywyy" else "oywyo", "oyyyo", "ooooo", " kkk ", "  g  " })
			end
		end,
		cap = function(g)
			inner(g, "k")
			for x = 2, 39 do
				g:set(x, 2, if x % 4 == 0 then "b" else "n")
				g:set(x, 3, "R")
				g:set(x, 4, if x % 8 == 4 then "g" else "r")
				g:set(x, 5, "d")
			end
		end,
	}
	FW.Shrine = {
		debris = { rgb(206, 44, 46), rgb(64, 38, 88), rgb(252, 248, 252), rgb(236, 206, 130) },
		ambient = {
			every = { 1.3, 2.3 },
			spec = {
				duration = 0.05, extent = 40, ring = 9,
				bursts = { burst(2, { rgb(120, 210, 255), rgb(226, 252, 255) }, { -20, 20 }, { 4, 10 }, { 1, 2 }, { 0.7, 1.1 }, -8, "square", "ring") },
			},
		},
	}

	-- Hologram set (Epic, MASTER BUILDER pass): the wall as its own blueprint in light, one colour per material, with a
	-- scan line, drifting data and corner brackets. Opaque like every other wall.
	local function hologram(kind)
		local function plan(g)
			if kind == "Wood" then
				for x = 11, 31, 5 do
					g:rect(x, 8, x, 25, "c")
				end
				g:rect(11, 8, 31, 8, "c")
				g:rect(11, 25, 31, 25, "c")
				for k = 0, 18 do
					g:set(12 + k, 24 - math.floor(k * 0.85), "C")
				end
			elseif kind == "Brick" then
				for r = 0, 3 do
					local y = 8 + r * 6
					g:rect(10, y, 31, y, "c")
					if r < 3 then
						for x = 10 + (r % 2) * 3, 31, 7 do
							g:rect(x, y, x, y + 5, "C")
						end
						g:rect(10, y, 10, y + 5, "c")
						g:rect(31, y, 31, y + 5, "c")
					end
				end
			else
				for k = 0, 8 do
					for _, p in { { 12 + k, 16 - k }, { 29 - k, 16 - k }, { 12 + k, 17 + k }, { 29 - k, 17 + k } } do
						g:set(p[1], p[2], "c")
					end
				end
				g:rect(18, 14, 23, 19, "c")
				g:rect(19, 15, 22, 18, "C")
				for _, p in { { 10, 8 }, { 30, 8 }, { 10, 24 }, { 30, 24 } } do
					g:rect(p[1], p[2], p[1] + 1, p[2] + 1, "C")
				end
			end
		end
		return {
			frames = 8,
			fps = 8,
			face = function(g, ctx)
				local i = ctx.i
				for y = 2, 31 do
					for x = 2, 39 do
						local c = if y % 2 == 0 then "n" else "m"
						if (x - 2) % 6 == 0 or (y - 2) % 6 == 0 then
							c = "d"
						end
						g:set(x, y, c)
					end
				end
				plan(g)
				for _, q in { { 3, 3, 1, 1 }, { 38, 3, -1, 1 }, { 3, 30, 1, -1 }, { 38, 30, -1, -1 } } do
					for k = 0, 4 do
						g:set(q[1] + k * q[3], q[2], "C")
						g:set(q[1], q[2] + k * q[4], "C")
					end
				end
				for k = 0, 2 do
					local w = 2 + (hash(k, i // 2, 5) * 4) // 1
					g:rect(4, 12 + k * 3, 3 + w, 12 + k * 3, "c")
					g:rect(39 - w, 14 + k * 3, 37, 14 + k * 3, "c")
				end
				local sy = 2 + (i - 1) * 4
				for x = 2, 39 do
					for dy = 0, 1 do
						local y = sy + dy
						if y <= 31 then
							local c = g:get(x, y)
							g:set(x, y, if c == "C" or c == "c" then "w" elseif dy == 0 then "c" else "d")
						end
					end
				end
			end,
			cap = function(g, ctx)
				inner(g, "n")
				for x = 2, 39 do
					g:set(x, 2, "d")
					g:set(x, 3, if (x + ctx.i * 3) % 24 < 4 then "w" else "C")
					g:set(x, 4, if x % 4 == 0 then "c" else "d")
				end
			end,
		}
	end
	local HOLO = {
		Wood = { n = flat(44, 26, 14), m = flat(54, 32, 16), d = flat(120, 70, 26), c = flat(255, 170, 60), C = flat(255, 220, 130), w = flat(255, 252, 226) },
		Brick = { n = flat(48, 14, 28), m = flat(60, 18, 34), d = flat(128, 34, 60), c = flat(255, 92, 112), C = flat(255, 172, 176), w = flat(255, 240, 240) },
		Metal = { n = flat(10, 28, 52), m = flat(12, 36, 64), d = flat(22, 84, 126), c = flat(60, 214, 255), C = flat(170, 246, 255), w = flat(245, 255, 255) },
	}
	for kind, palette in HOLO do
		local design = hologram(kind)
		design.palette = palette
		W[kind].Hologram = design
	end
	FW.Hologram = {
		debris = { rgb(170, 246, 255), rgb(60, 214, 255), rgb(22, 84, 126) },
		ambient = {
			every = { 1.4, 2.4 },
			spec = {
				duration = 0.05, extent = 40, ring = 8,
				bursts = { burst(2, { rgb(170, 246, 255), rgb(255, 255, 255) }, { -10, 10 }, { 6, 12 }, { 1, 1 }, { 0.4, 0.7 }, 0, "square", "ring") },
			},
		},
	}
end
