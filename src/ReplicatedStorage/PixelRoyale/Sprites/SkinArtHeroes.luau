-- SkinArtHeroes (Phase 8, ARCHITECTURE section 66): the player skins of the limited bundles, the season 1 battle pass,
-- the level and VIP rewards and the free chests. Loaded by SkinArt, which passes itself and its drawing kit.
-- Same rules as SkinArt: characters face right, ctx.up = body rows 1..24, ctx.legs = leg rows 1..8, "." clears a cell,
-- soft slots are see-through. Everything here is looks only.
return function(SkinArt)
	local K = SkinArt.Kit
	local ramp, flat, soft, hash = K.ramp, K.flat, K.soft, K.hash
	local phase, streaming, clothStyle, ribbon, cape, starfield = K.phase, K.streaming, K.clothStyle, K.ribbon, K.cape, K.starfield
	local burst, rgb = K.burst, K.rgb
	local TAU = 2 * math.pi
	local C = SkinArt.Characters
	local Fx = SkinArt.Fx.Character

	-- Swing of a loop: a sine over the anim, 0.5 turns ahead per `lag`.
	local function wave(ctx, lag)
		return math.sin((phase(ctx) + (lag or 0)) * TAU)
	end

	-- A fan-shaped wing. side = 1 right | -1 left, (sx, sy) = shoulder, fingers = { { degrees, length }, ... } from low to
	-- high (0 = outward, 90 = up), notch pulls the edge in between two fingers, lift turns the whole wing.
	-- paint(q, bone, k, r): q = 0..1 along the finger, bone = distance to the nearest finger in px.
	local function wing(u, side, sx, sy, fingers, notch, lift, paint)
		local far = 0
		for _, f in fingers do
			far = math.max(far, math.ceil(f[2]))
		end
		for dy = -far, far do
			for dx = 0, far do
				local r = math.sqrt(dx * dx + dy * dy)
				local a = math.deg(math.atan2(-dy, dx)) - lift
				for k = 1, #fingers - 1 do
					local f0, f1 = fingers[k], fingers[k + 1]
					if a >= f0[1] and a <= f1[1] then
						local t = (a - f0[1]) / (f1[1] - f0[1])
						local len = (f0[2] + (f1[2] - f0[2]) * t) * (1 - notch * math.sin(math.pi * t))
						if r <= len then
							local c = paint(r / len, math.rad(math.min(a - f0[1], f1[1] - a)) * r, k, r)
							if c then
								u:set(sx + side * dx, sy + dy, c)
							end
						end
						break
					end
				end
			end
		end
	end

	-- A bushy tail or plume: starts at (x0, y0) heading `angle` degrees and turns by `bend` on the way; widest at 70 %.
	-- rim = letter of a 1 px dark rim that keeps neighbours apart. paint(t, d) -> letter, t along, d = 0 centre .. 1 edge.
	local function plume(u, x0, y0, angle, len, bend, width, rim, paint)
		local pts = {}
		local x, y = x0, y0
		local n = len * 2
		for s = 0, n do
			local t = s / n
			local a = math.rad(angle + bend * t)
			local w = if t < 0.7 then 0.8 + (width - 0.8) * (t / 0.7) else width * math.max(0, 1 - ((t - 0.7) / 0.3) ^ 1.6)
			pts[s + 1] = { x, y, w, t }
			x += math.cos(a) * 0.5
			y -= math.sin(a) * 0.5
		end
		for pass = 1, 2 do
			for _, p in pts do
				local r = p[3] + (if pass == 1 then 0.9 else 0)
				local m = math.ceil(r)
				for dy = -m, m do
					for dx = -m, m do
						local d = math.sqrt(dx * dx + dy * dy)
						if d <= r then
							if pass == 1 then
								if rim then
									u:set(p[1] + dx, p[2] + dy, rim)
								end
							else
								u:set(p[1] + dx, p[2] + dy, paint(p[4], d / math.max(r, 0.5)))
							end
						end
					end
				end
			end
		end
	end

	-- Filled disc; paint(d, a) -> letter or nil, d = distance, a = angle in turns (0 = right, 0.25 = up).
	local function disc(u, cx, cy, r, paint)
		local m = math.ceil(r)
		for y = math.floor(cy - m), math.ceil(cy + m) do
			for x = math.floor(cx - m), math.ceil(cx + m) do
				local dx, dy = x - cx, y - cy
				local d = math.sqrt(dx * dx + dy * dy)
				if d <= r then
					local c = paint(d, (math.atan2(-dy, dx) / TAU) % 1, x, y)
					if c then
						u:set(x, y, c)
					end
				end
			end
		end
	end

	-- Little orbs circling the body. fn(x, y, k) draws one; front = true draws the near half only.
	local function orbit(ctx, count, rx, ry, cy, front, fn)
		local ph = phase(ctx)
		for k = 0, count - 1 do
			local a = (ph + k / count + 0.06) * TAU
			local s = math.sin(a)
			if (s >= 0) == front then
				fn(math.round(12.5 + rx * math.cos(a)), math.round(cy + ry * s), k)
			end
		end
	end

	local function legs(ctx, map)
		ctx.legs:each(function(x, y, c)
			local m = map[c]
			return if type(m) == "function" then m(x, y) else m
		end, 1, 1, 24, 8)
	end

	local function aura(g, ctx, r)
		g:halo("u", r or 2)
		if ctx.i % 2 == 0 then
			g:halo("U", 1, function(c)
				return c == "u"
			end)
		end
	end

	local WING_LIFT = { 9, 1, -10, -2 }
	local function flap(ctx, big)
		if ctx.anim == "idle" then
			return WING_LIFT[ctx.i] or 0
		end
		return (big or 16) * wave(ctx)
	end

	-----------------------------------------------------------------------------------------------
	-- Dragon Lord (Mythic, limited): the helm is a dragon's head with your eyes glowing in its mouth, gold horns, bat wings
	-- that beat, a lashing spade tail, scale mail and ember smoke.
	-----------------------------------------------------------------------------------------------
	local DRAGON_HELM = {
		"  o                  o  ",
		" oO                  Oo ",
		" oOo                oOo ",
		" oOOo      rr      oOOo ",
		"  oOOo   rrRRrr   oOOo  ",
		"   oOOo rrrRRrrr oOOo   ",
		"    ooorrrrRRrrrrooo    ",
		"    rrrrrrrRRrrrrrrr    ",
		"   rrdddrrrrrrrrdddrr   ",
		"   rdYYYdrrrrrrdYYYdr   ",
		"   rrdYkddrrrrddkYdrr   ",
		"   rrrdddrrnnrrdddrrr   ",
		"   rrrrrrrnrrnrrrrrrr   ",
		"   rWrWrWrWWWWrWrWrWr   ",
		"   rWvWvWvvvvvvWvWvWr   ",
		"   rvvvFFvvvvvvFFvvvr   ",
		"   rrvvFFvvvvvvFFvvrr   ",
		"    rrWvvvvvvvvvvWrr    ",
		"     rrrWrWrrWrWrrr     ",
	}
	local DRAGON_WING = { { -32, 10 }, { 4, 15 }, { 36, 17.5 }, { 68, 17 } }
	C.Dragon = {
		pad = { x = 13, top = 9 },
		idleFrames = 4,
		palette = {
			r = ramp(176, 26, 34), -- scales
			R = ramp(244, 92, 44), -- crest
			d = ramp(88, 10, 30), -- dark scales
			o = ramp(240, 186, 70), -- horns, claws
			O = ramp(255, 232, 160),
			m = ramp(214, 66, 30), -- wing skin
			M = ramp(255, 146, 46),
			b = ramp(250, 196, 96), -- belly plates
			B = ramp(206, 128, 46),
			v = flat(26, 6, 14),
			Y = flat(255, 226, 70),
			k = flat(30, 6, 12),
			n = flat(60, 6, 20),
			F = flat(255, 244, 150), -- your eyes
			f = flat(255, 150, 40),
			u = soft(255, 96, 24, 0.3),
			U = soft(255, 96, 24, 0.14),
		},
		back = function(_, ctx)
			local u = ctx.up
			local sway = wave(ctx)
			-- tail with a gold spade
			local tx, ty = 7, 23
			for k = 0, 13 do
				local t = k / 13
				tx = 7 - k
				ty = 23 + math.round(3.2 * math.sin(t * 3.4) - t * t * (5 + 2 * sway))
				local h = if k < 5 then 2 elseif k < 10 then 1 else 0
				for j = 0, h do
					u:set(tx, ty + j, if k % 3 == 0 then "d" else "r")
				end
			end
			u:stamp(tx - 3, ty - 2, { "  o ", " oO ", "oOOo", " oO ", "  o " })
			local lift = flap(ctx)
			local function skin(q, bone, _, r)
				if bone < 0.75 and r > 2 then
					return if q > 0.93 then "o" else "d"
				end
				return if q > 0.8 then "M" elseif q < 0.3 then "d" else "m"
			end
			wing(u, 1, 18, 15, DRAGON_WING, 0.26, lift, skin)
			wing(u, -1, 7, 15, DRAGON_WING, 0.26, lift, skin)
		end,
		front = function(_, ctx)
			local u, i = ctx.up, ctx.i
			u:each(function(x, y, c)
				if c == "P" or c == "Q" or c == "A" then
					return if (x + (y % 2) * 2) % 4 == 0 then "d" else "r"
				elseif c == "S" then
					return if y >= 19 then "o" else "r"
				end
				return nil
			end, 1, 14, 24, 24)
			for y = 15, 23 do
				local w = if y < 17 then 2 elseif y < 21 then 3 else 2
				for x = 13 - w, 12 + w do
					u:set(x, y, if y % 2 == 0 then "B" else "b")
				end
			end
			u:stamp(1, 13, {
				"  oo                oo  ",
				" oOoo              ooOo ",
				" rrrrr            rrrrr ",
				" drrrd            drrrd ",
			})
			u:stamp(1, -5, DRAGON_HELM)
			-- ember breath at the jaw
			local puff = { { 11, 12 }, { 13, 11 }, { 12, 10 }, { 14, 12 } }
			local p = puff[(i - 1) % 4 + 1]
			u:set(p[1], p[2], "f")
			u:set(p[1] + 1, p[2], "F")
			legs(ctx, {
				Q = function(x, y)
					return if (x + y) % 3 == 0 then "d" else "r"
				end,
				B = function(_, y)
					return if y >= 7 then "o" else "d"
				end,
			})
		end,
		post = function(g, ctx)
			aura(g, ctx, 2)
		end,
	}
	Fx.Dragon = {
		dust = { rgb(255, 140, 40), rgb(200, 40, 30), rgb(60, 30, 40) },
		trail = true,
		ambient = {
			every = { 0.22, 0.4 },
			spec = {
				duration = 0.05, extent = 64, ring = 12,
				bursts = {
					burst(2, { rgb(255, 170, 50), rgb(255, 90, 30), rgb(255, 240, 160) }, { -25, 25 }, { 8, 18 }, { 1, 2 }, { 0.5, 0.9 }, -14, "square", "ring"),
					burst(1, { rgb(70, 50, 56) }, { -20, 20 }, { 6, 10 }, { 1, 2 }, { 0.7, 1.1 }, -8, "square", "ring"),
				},
			},
		},
	}

	-----------------------------------------------------------------------------------------------
	-- Cyber Ronin (Mythic, limited): a kabuto with a gold crescent, a cyan visor with a scan light, an oni jaw, layered neon
	-- plates, a plasma blade across the back and two light scarves.
	-----------------------------------------------------------------------------------------------
	local KABUTO = {
		"  y                  y  ",
		" yY                  Yy ",
		" yYy                yYy ",
		"  yYy              yYy  ",
		"  yYYy    mmmm    yYYy  ",
		"   yYYyy mMMMMm yyYYy   ",
		"    yYYYyyMMMMyyYYYy    ",
		"     nyyYYYYYYYYyyn     ",
		"    nnnnyyYYYYyynnnn    ",
		"   nnnNnnnyYYynnnNnnn   ",
		"   nnNnnnnnyynnnnnNnn   ",
		"   cccccccccccccccccc   ",
		"  nnnnnnnnnnnnnnnnnnnn  ",
		" cnnkkkkkkkkkkkkkkkknnc ",
		" nnnkVVVVVVVVVVVVVVknnn ",
		" cnnkkVVVVVkkVVVVVkknnc ",
		"cnnnkkkkkkkkkkkkkkkknnnc",
		" cnn mmWmmMMMMmmWmm nnc ",
		"  c   mWkWkWWkWkWm   c  ",
		"       mmmmmmmmmm       ",
	}
	C.Ronin = {
		pad = { x = 9, top = 9 },
		idleFrames = 4,
		palette = {
			n = ramp(38, 40, 78), -- lacquer
			N = ramp(84, 92, 160),
			c = flat(52, 226, 255), -- cyan light
			C = flat(206, 252, 255),
			m = ramp(206, 26, 78), -- oni red / magenta
			M = ramp(255, 78, 140),
			y = ramp(236, 178, 50), -- crescent
			Y = ramp(255, 230, 130),
			k = flat(14, 12, 30),
			V = flat(40, 208, 246),
			p = flat(255, 70, 190), -- scarf light
			q = flat(170, 40, 190),
			u = soft(60, 220, 255, 0.28),
			U = soft(255, 70, 190, 0.16),
		},
		back = function(_, ctx)
			local u, i = ctx.up, ctx.i
			local droop, amp = clothStyle(ctx)
			ribbon(u, 6, 14, 13, droop * 0.7, amp, phase(ctx), "p", 2)
			ribbon(u, 6, 17, 10, droop, amp, phase(ctx) + 0.35, "q", 2)
			-- plasma blade: low left to high right, hilt over the right shoulder
			for k = 0, 33 do
				local x = -4 + k
				local y = 28 - math.floor(k * 0.82)
				if k <= 23 then
					local hot = (k + i * 6) % 24 < 4
					u:set(x, y, if hot then "W" else "C")
					u:set(x, y + 1, if hot then "C" else "c")
				elseif k <= 25 then
					for r = -2, 2 do
						u:set(x, y + r, "y")
					end
				else
					u:set(x, y, if k % 2 == 0 then "m" else "k")
					u:set(x, y + 1, if k % 2 == 0 then "k" else "m")
				end
			end
		end,
		front = function(_, ctx)
			local u, i = ctx.up, ctx.i
			u:recolor({ P = "n", Q = "n", S = "k", A = "m" }, 1, 14, 24, 24)
			for y = 15, 23 do
				if y ~= 18 then
					local hot = (y + i) % 4 == 0
					u:set(12, y, if hot then "C" else "c")
					u:set(13, y, if hot then "C" else "c")
				end
			end
			for _, y in { 16, 20, 22 } do
				u:rect(8, y, 11, y, "N")
				u:rect(14, y, 17, y, "N")
			end
			u:stamp(9, 17, { " mMMMMm ", "mMMYYMMm", " m mm m " })
			u:stamp(1, 13, {
				" NNNN              NNNN ",
				"nnnnnn            nnnnnn",
				"cccccc            cccccc",
				"nnnnnn            nnnnnn",
				"pppppp            pppppp",
				" nnnn              nnnn ",
			})
			u:stamp(1, -6, KABUTO)
			local scan = 6 + ((i - 1) * 4) % 14
			for x = scan, scan + 2 do
				if u:get(x, 8) == "V" then
					u:set(x, 8, "W")
				end
			end
			legs(ctx, {
				Q = function(x, y)
					return if y == 3 then "c" elseif x == 8 or x == 17 then "N" else "n"
				end,
				B = function(_, y)
					return if y == 5 then "m" else "k"
				end,
			})
		end,
		post = function(g, ctx)
			aura(g, ctx, 2)
		end,
	}
	Fx.Ronin = {
		dust = { rgb(60, 226, 255), rgb(255, 70, 190), rgb(60, 60, 120) },
		trail = true,
		ambient = {
			every = { 0.25, 0.45 },
			spec = {
				duration = 0.05, extent = 60, ring = 12,
				bursts = {
					burst(2, { rgb(80, 230, 255), rgb(255, 90, 200), rgb(255, 255, 255) }, { -10, 10 }, { 10, 20 }, { 1, 1 }, { 0.4, 0.7 }, 0, "square", "ring"),
				},
			},
		},
	}

	-----------------------------------------------------------------------------------------------
	-- Kitsune Spirit (Mythic, limited): a white fox mask with tall ears, five tails that sway one after the other, a shrine
	-- robe with a gold bell and blue foxfire circling the body.
	-----------------------------------------------------------------------------------------------
	local FOX_MASK = {
		"   ww              ww   ",
		"   wpw            wpw   ",
		"   wppw          wppw   ",
		"   wpppw        wpppw   ",
		"   wwpppw wwww wpppww   ",
		"   wwwppwwwwwwwwppwww   ",
		"    wwwwwwwrrwwwwwww    ",
		"   wwwwwwwrrrrwwwwwww   ",
		"   wwwwwwwwrrwwwwwwww   ",
		"   wwrrwwwwrrwwwwrrww   ",
		"   wwwrrwwwwwwwwrrwww   ",
		"   wwwwwwwwwwwwwwwwww   ",
		"   wkkkkwwwwwwwwkkkkw   ",
		"   wwkBBkwwwwwwkBBkww   ",
		"   wwwkkkwwkkwwkkkwww   ",
		"   rrwwwwwwkkwwwwwwrr   ",
		"   wrrwwwwkwwkwwwwrrw   ",
		"    wwwwwwwkkwwwwwww    ",
		"     swwwwwwwwwwwws     ",
	}
	local TAILS = { { 163, 19, -34 }, { 131, 22, -22 }, { 49, 22, 22 }, { 17, 19, 34 }, { 90, 27, 0 } }
	local function foxfire(u, i)
		return function(x, y, k)
			local tall = (i + k) % 2
			u:set(x, y - 2 - tall, "f")
			u:set(x, y - 1, "B")
			u:set(x - 1, y, "f")
			u:set(x, y, "W")
			u:set(x + 1, y, "f")
			u:set(x, y + 1, "B")
		end
	end
	C.Kitsune = {
		pad = { x = 10, top = 8 },
		idleFrames = 4,
		palette = {
			w = ramp(250, 248, 252), -- fur, mask
			s = ramp(198, 196, 222),
			q = flat(104, 96, 150), -- rims between tails
			p = ramp(255, 146, 172), -- inner ear
			r = flat(222, 34, 58), -- markings
			R = ramp(204, 30, 52), -- skirt, trim
			k = flat(38, 24, 56),
			B = flat(92, 206, 255), -- spirit light
			b = ramp(98, 178, 255), -- tail tips
			f = flat(40, 132, 255),
			g = ramp(250, 204, 84), -- bell, cord
			u = soft(90, 170, 255, 0.28),
			U = soft(90, 170, 255, 0.13),
		},
		back = function(_, ctx)
			local u = ctx.up
			local low = streaming(ctx)
			for k = #TAILS, 1, -1 do
				local t = TAILS[k]
				local s = 7 * wave(ctx, k * 0.17)
				local angle, bend = t[1] + s * 0.5, t[3] + s
				if low then -- tails stream back (left) while running
					angle = 118 + k * 15 + s
					bend = 20 + s
				end
				plume(u, 12.5, 22, angle, if low then math.min(t[2], 20) else t[2], bend, 3.4, "q", function(along, d)
					if along > 0.8 then
						return "b"
					end
					return if d > 0.75 and along > 0.2 then "s" else "w"
				end)
			end
			orbit(ctx, 3, 14, 4, 12, false, foxfire(u, ctx.i))
		end,
		front = function(_, ctx)
			local u = ctx.up
			u:recolor({ P = "w", Q = "s", A = "R" }, 1, 14, 24, 24)
			-- crossed collar, red cord, bell, sleeves with red hems
			u:stamp(8, 14, {
				"R        R",
				"RR      RR",
				"wRR    RRw",
				"wwRRggRRww",
				"RRRggggRRR",
				"RRRgkkgRRR",
				"wwRRggRRww",
				"wRRwRRwRRw",
				"RRRRRRRRRR",
				"RRRRRRRRRR",
			})
			u:stamp(2, 17, { "wwww", "RRRR" })
			u:stamp(20, 17, { "wwww", "RRRR" })
			if ctx.anim ~= "slide" and ctx.anim ~= "slidein" then
				local sw = math.round(wave(ctx) * 0.6)
				for y = 24, 27 do
					local grow = y - 23
					for x = 7 - grow // 2, 18 + grow // 2 do
						u:set(x + (if y >= 26 then sw else 0), y, if y == 27 then "g" elseif (x + y) % 4 == 0 then "r" else "R")
					end
				end
			end
			u:stamp(1, -5, FOX_MASK)
			legs(ctx, { Q = "s", B = function(_, y)
				return if y == 5 then "R" else "k"
			end })
			orbit(ctx, 3, 14, 4, 12, true, foxfire(u, ctx.i))
		end,
		post = function(g, ctx)
			aura(g, ctx, 1)
		end,
	}
	Fx.Kitsune = {
		dust = { rgb(120, 210, 255), rgb(255, 255, 255), rgb(222, 60, 80) },
		trail = true,
		ambient = {
			every = { 0.3, 0.5 },
			spec = {
				duration = 0.05, extent = 60, ring = 13,
				bursts = {
					burst(2, { rgb(110, 200, 255), rgb(220, 244, 255), rgb(255, 170, 200) }, { -30, 30 }, { 5, 12 }, { 1, 1 }, { 0.6, 1.1 }, -7, "square", "ring"),
				},
			},
		},
	}

	-----------------------------------------------------------------------------------------------
	-- Glitch (Epic, starter pack): an arcade monitor for a head. The face on the screen changes and the picture tears.
	-----------------------------------------------------------------------------------------------
	local FACES = {
		happy = {
			"  ff     ff  ",
			" f  f   f  f ",
			" f  f   f  f ",
			"             ",
			"  f       f  ",
			"   f     f   ",
			"    fffff    ",
		},
		wink = {
			"  ff         ",
			"  ff    ffff ",
			"  ff         ",
			"             ",
			"  fffffffff  ",
			"  fpppppppf  ",
			"   fffffff   ",
		},
		cool = {
			"fffffffffffff",
			"ffWfff fWffff",
			" fffff  ffff ",
			"  fff    ff  ",
			"             ",
			"        ff   ",
			"   ffffff    ",
		},
		love = {
			" pp pp pp pp ",
			" ppppp ppppp ",
			"  ppp   ppp  ",
			"   p     p   ",
			"             ",
			"   f     f   ",
			"    fffff    ",
		},
	}
	local GLITCH_LOOP = { "happy", "happy", "happy", "static", "cool", "cool", "cool", "static", "wink", "wink", "love", "static" }
	C.Glitch = {
		pad = { x = 8, top = 7 },
		idleFrames = 12,
		idleDy = { 0, 0, 1, 1, 0, 0, 1, 1, 0, 0, 1, 1 },
		fps = { idle = 5 },
		palette = {
			t = ramp(92, 84, 112), -- case
			T = ramp(146, 136, 170),
			k = flat(16, 14, 30),
			s = flat(18, 46, 58), -- screen
			z = flat(26, 66, 78), -- scan lines
			f = flat(96, 255, 214), -- phosphor
			p = flat(255, 84, 170),
			r = flat(255, 64, 72),
			y = flat(255, 220, 70),
			b = ramp(64, 40, 128), -- hoodie
			B = ramp(100, 64, 190),
			c = flat(64, 232, 255),
		},
		back = function(_, ctx)
			local u, i = ctx.up, ctx.i
			u:line(9, 0, 5, -5, "t")
			u:line(16, 0, 20, -5, "t")
			local on = i % 2 == 0
			u:rect(4, -6, 5, -5, if on then "r" else "y")
			u:rect(20, -6, 21, -5, if on then "c" else "p")
		end,
		front = function(g, ctx)
			local u, i = ctx.up, ctx.i
			u:recolor({ P = "b", Q = "B", A = "k" }, 1, 14, 24, 24)
			u:stamp(9, 14, {
				" c    p ",
				" c    p ",
				" c    p ",
				"        ",
				"        ",
				"BBBBBBBB",
				"BffBBppB",
				"BffBBppB",
				"BBBBBBBB",
			})
			u:rect(2, 0, 23, 13, "t")
			u:rect(3, 0, 22, 0, "T")
			u:set(2, 0, ".")
			u:set(23, 0, ".")
			u:set(2, 13, ".")
			u:set(23, 13, ".")
			u:rect(4, 2, 19, 12, "k")
			for y = 2, 12 do
				for x = 4, 19 do
					if not ((x == 4 or x == 19) and (y == 2 or y == 12)) then
						u:set(x, y, if y % 2 == 0 then "z" else "s")
					end
				end
			end
			u:rect(21, 3, 22, 4, if i % 3 == 0 then "y" else "r")
			u:rect(21, 6, 22, 7, "T")
			for y = 9, 12 do
				u:rect(21, y, 22, y, if y % 2 == 0 then "k" else "t")
			end
			local key
			if ctx.anim == "idle" then
				key = GLITCH_LOOP[i]
			elseif ctx.anim == "walk" then
				key = "happy"
			elseif ctx.anim == "run" then
				key = "cool"
			else
				key = "wink"
			end
			if key == "static" then
				for y = 2, 12 do
					for x = 5, 18 do
						local h = hash(x, y, i)
						if h < 0.5 then
							u:set(x, y, if h < 0.13 then "f" elseif h < 0.24 then "p" elseif h < 0.34 then "c" else "k")
						end
					end
				end
				-- the picture tears: some rows of the whole sprite jump sideways
				local rows = g.cells
				for y = 1, g.h do
					local h = hash(y // 2, i, 7)
					local dx = if h < 0.16 then 2 elseif h < 0.3 then -2 else 0
					if dx ~= 0 then
						local row = table.create(g.w, ".")
						for x = 1, g.w do
							row[x] = rows[y][x - dx] or "."
						end
						rows[y] = row
					end
				end
			else
				u:stamp(5, 4, FACES[key])
			end
			legs(ctx, { Q = "k", B = function(x, y)
				return if y == 7 then "W" elseif x < 13 then "c" else "p"
			end })
		end,
	}
	Fx.Glitch = {
		dust = { rgb(96, 255, 214), rgb(255, 84, 170), rgb(64, 232, 255) },
		ambient = {
			every = { 0.5, 0.9 },
			spec = {
				duration = 0.05, extent = 52, ring = 11,
				bursts = {
					burst(3, { rgb(96, 255, 214), rgb(255, 84, 170), rgb(64, 232, 255) }, { 80, 100 }, { 4, 14 }, { 1, 2 }, { 0.15, 0.3 }, 0, "square", "ring"),
				},
			},
		},
	}

	-----------------------------------------------------------------------------------------------
	-- Solar Phoenix (Mythic, battle pass tier 90): feathered fire wings, a flame crest that burns, a gold beaked helm, tail
	-- feathers and a turning sun behind the head. Eclipse Phoenix (tier 100) is the same bird after dark: violet fire,
	-- black plumage and a black sun with a burning ring.
	-----------------------------------------------------------------------------------------------
	local BIRD_HELM = {
		"       gggggggggg       ",
		"     gggggggggggggg     ",
		"    gGgggggggggggggg    ",
		"   gGggggggggggggrggg   ",
		"   grrgggggggggggrrgg   ",
		"   ggrrrggggggggrrrgg   ",
		"   ggkkkkrggggrkkkkgg   ",
		"   ggkEYYkggggkYYEkgg   ",
		"   gggkkkkgoogkkkkggg   ",
		"   gggggggooooggggggg   ",
		"    rgggggOooOgggggr    ",
		"     rrgggOooOgggrr     ",
		"       rrggoOggrr       ",
	}
	local PHOENIX_WING = { { -46, 9 }, { -20, 13 }, { 4, 15.5 }, { 28, 16.5 }, { 52, 16 }, { 74, 13 } }
	local function phoenix(eclipse)
		local function fire(q, flick)
			local v = q + flick
			return if v < 0.34 then "1" elseif v < 0.6 then "2" elseif v < 0.84 then "3" else "4"
		end
		return {
			pad = { x = 12, top = 10 },
			idleFrames = 4,
			palette = {
				g = if eclipse then ramp(54, 42, 92) else ramp(250, 196, 62),
				G = if eclipse then ramp(150, 120, 230) else ramp(255, 238, 168),
				r = if eclipse then ramp(150, 52, 220) else ramp(226, 60, 34),
				o = if eclipse then ramp(232, 196, 96) else ramp(255, 132, 30),
				O = if eclipse then ramp(168, 120, 40) else ramp(206, 78, 14),
				k = flat(28, 8, 30),
				Y = if eclipse then flat(226, 190, 255) else flat(255, 250, 190),
				E = if eclipse then flat(190, 110, 255) else flat(255, 150, 40),
				["1"] = if eclipse then ramp(36, 16, 74) else ramp(196, 34, 28),
				["2"] = if eclipse then ramp(104, 34, 190) else ramp(246, 104, 26),
				["3"] = if eclipse then ramp(196, 74, 255) else ramp(255, 190, 52),
				["4"] = if eclipse then flat(246, 206, 255) else flat(255, 248, 190),
				a = if eclipse then ramp(34, 26, 58) else ramp(250, 240, 222), -- armour
				A = if eclipse then ramp(236, 196, 90) else ramp(240, 176, 48),
				j = if eclipse then flat(226, 150, 255) else flat(255, 246, 150),
				v = flat(12, 6, 26),
				u = if eclipse then soft(170, 70, 255, 0.32) else soft(255, 170, 40, 0.32),
				U = if eclipse then soft(170, 70, 255, 0.15) else soft(255, 170, 40, 0.15),
			},
			back = function(_, ctx)
				local u, i = ctx.up, ctx.i
				local ph = phase(ctx)
				-- the sun behind the head
				if eclipse then
					disc(u, 12.5, 3, 11.8, function(d, a)
						if d < 9.4 then
							return "v"
						elseif d < 10.6 then
							return if ((a + ph * 0.5) * 8) % 1 < 0.3 then "4" else "3"
						end
						return if ((a - ph * 0.25) * 12) % 1 < 0.45 then "2" else nil
					end)
				else
					disc(u, 12.5, 3, 11.8, function(d, a)
						if d < 9.4 then
							return nil
						elseif d < 10.6 then
							return "A"
						end
						return if ((a + ph * 0.25) * 12) % 1 < 0.45 then "4" else nil
					end)
				end
				-- tail feathers
				for k = 1, 3 do
					local s = 10 * wave(ctx, k * 0.2)
					local angle = if streaming(ctx) then 168 + k * 10 + s * 0.5 else 214 + (k - 1) * 22 + s * 0.6
					plume(u, 10 + k, 22, angle, if k == 2 then 15 else 13, 16 + s, 2, nil, function(t, d)
						return fire(t * 0.95 + (1 - d) * 0.15, 0.08 * math.sin(i * 2 + k))
					end)
				end
				local lift = flap(ctx, 18)
				local function feather(q, bone, k)
					if bone < 0.5 and q > 0.35 and q < 0.6 then
						return "1"
					end
					return fire(q, 0.1 * math.sin(k * 1.7 + i * TAU / 4))
				end
				wing(u, 1, 18, 16, PHOENIX_WING, 0.14, lift, feather)
				wing(u, -1, 7, 16, PHOENIX_WING, 0.14, lift, feather)
			end,
			front = function(_, ctx)
				local u, i = ctx.up, ctx.i
				u:recolor({ P = "a", Q = "r", S = "A" }, 1, 14, 24, 24)
				u:stamp(8, 14, {
					"A   AA   A",
					"AA AjjA AA",
					" AAjjjjAA ",
					"  AAjjAA  ",
					"AAAAAAAAAA",
					"  r AA r  ",
					" rr AA rr ",
					" r  rr  r ",
					"   rrrr   ",
				})
				u:stamp(1, 13, {
					"  AAA              AAA  ",
					" AAAAA            AAAAA ",
					" 33333            33333 ",
					"  2 2              2 2  ",
				})
				u:stamp(1, 1, BIRD_HELM)
				-- flame crest
				for x = 6, 19 do
					local mid = 1 - math.abs(x - 12.5) / 8
					local h = math.round(mid * 7 + 1.6 * math.sin(x * 1.9 + i * TAU / math.max(ctx.n, 1) * 1) + (if x % 3 == 0 then 1.5 else 0))
					for k = 0, h do
						u:set(x, 1 - k + math.floor((1 - mid) * 2), fire(1 - k / math.max(h, 1) * 0.85, 0))
					end
				end
				legs(ctx, {
					Q = function(_, y)
						return if y <= 2 then "a" else "r"
					end,
					B = function(_, y)
						return if y == 5 then "A" elseif y == 7 then "O" else "o"
					end,
				})
			end,
			post = function(g, ctx)
				aura(g, ctx, 2)
			end,
		}
	end
	C.Phoenix = phoenix(false)
	C.Eclipse = phoenix(true)
	local function phoenixFx(a, b, c)
		return {
			dust = { a, b, c },
			trail = true,
			ambient = {
				every = { 0.2, 0.35 },
				spec = {
					duration = 0.05, extent = 64, ring = 13,
					bursts = {
						burst(2, { a, b, c }, { -25, 25 }, { 8, 18 }, { 1, 2 }, { 0.5, 0.9 }, -12, "square", "ring"),
						burst(1, { c }, { 0, 360 }, { 0, 4 }, { 1, 1 }, { 0.35, 0.6 }, 0, "star", "ring"),
					},
				},
			},
		}
	end
	Fx.Phoenix = phoenixFx(rgb(255, 120, 30), rgb(255, 200, 60), rgb(255, 250, 200))
	Fx.Eclipse = phoenixFx(rgb(120, 40, 220), rgb(200, 80, 255), rgb(246, 210, 255))

	-----------------------------------------------------------------------------------------------
	-- Star Cadet (Legendary, battle pass tier 25): a round glass helmet with a galaxy turning inside, a white suit with
	-- orange trim, blinking chest lights, a jetpack that burns on the run and a tiny ringed planet in orbit.
	-----------------------------------------------------------------------------------------------
	local function planet(u)
		return function(x, y)
			u:stamp(x - 2, y - 1, { " OO  ", "rOorr", " oo  " })
		end
	end
	C.Astro = {
		pad = { x = 8, top = 7 },
		idleFrames = 4,
		palette = {
			w = ramp(240, 242, 250), -- suit
			s = ramp(178, 186, 210),
			o = ramp(250, 130, 40), -- trim
			O = ramp(255, 190, 110),
			r = ramp(255, 224, 160), -- planet ring
			n = flat(22, 14, 66), -- glass
			m = flat(86, 34, 138),
			c = flat(34, 92, 190),
			p = flat(206, 70, 178),
			z = flat(255, 255, 255),
			Z = flat(150, 176, 255),
			h = flat(206, 234, 255), -- glass shine
			l = flat(90, 255, 150),
			L = flat(255, 70, 80),
			k = ramp(58, 62, 92),
			f = flat(120, 220, 255),
			F = flat(255, 255, 255),
		},
		back = function(_, ctx)
			local u, i = ctx.up, ctx.i
			-- jetpack
			u:rect(2, 14, 5, 22, "k")
			u:rect(20, 14, 23, 22, "k")
			u:rect(2, 14, 5, 14, "o")
			u:rect(20, 14, 23, 14, "o")
			local burn = if streaming(ctx) then 5 + i % 2 elseif ctx.anim == "walk" then 2 + i % 2 else i % 2
			for k = 1, burn do
				local half = if k <= burn // 2 then 1 else 0
				for _, cx in { 3, 21 } do
					for x = cx - half + (if half == 0 then (k + i) % 2 else 0), cx + 1 do
						u:set(x, 22 + k, if k <= 2 then "F" else "f")
					end
				end
			end
			orbit(ctx, 1, 14, 5, 5, false, planet(u))
		end,
		front = function(_, ctx)
			local u, i = ctx.up, ctx.i
			u:recolor({ P = "w", Q = "s", A = "o", S = "o" }, 1, 14, 24, 24)
			u:stamp(8, 16, { " kkkkkkk  ", " k     k  " })
			u:rect(9, 16, 16, 20, "k")
			for k = 0, 2 do
				u:rect(10 + k * 2, 17, 10 + k * 2, 17, if (i + k) % 3 == 0 then "l" else "s")
			end
			u:rect(10, 19, 12, 19, if i % 2 == 0 then "L" else "o")
			u:rect(14, 19, 15, 19, "f")
			-- glass ball
			local turn = phase(ctx) * TAU
			disc(u, 12.5, 5.5, 10.6, function(d, _, x, y)
				if d > 9.2 then
					return "w"
				end
				if hash(x, y, 61) < 0.1 then
					return if (math.floor(hash(x, y, 62) * 3) + i) % 3 == 0 then "Z" else "z"
				end
				local dx, dy = x - 12.5, y - 5.5
				local swirl = math.sin(math.atan2(dy, dx) * 2 + d * 0.75 - turn)
				return if d < 1.6 then "z" elseif d < 3 then "p" elseif swirl > 0.55 then "p" elseif swirl > 0.1 then "m" elseif swirl < -0.75 then "c" else "n"
			end)
			for _, p in { { 6, 1 }, { 7, 0 }, { 8, -1 }, { 5, 2 }, { 5, 3 }, { 9, -1 }, { 19, 10 }, { 18, 11 } } do
				u:set(p[1], p[2], "h")
			end
			u:stamp(6, 13, { "oOoooooooooo" })
			u:rect(21, -2, 21, 2, "s")
			u:rect(21, -4, 22, -3, if i % 2 == 0 then "L" else "o")
			u:rect(1, 4, 2, 8, "o")
			u:rect(23, 4, 24, 8, "o")
			legs(ctx, {
				Q = function(_, y)
					return if y == 3 then "o" else "w"
				end,
				B = function(_, y)
					return if y == 5 then "s" else "k"
				end,
			})
			orbit(ctx, 1, 14, 5, 5, true, planet(u))
		end,
	}
	Fx.Astro = {
		dust = { rgb(120, 220, 255), rgb(255, 255, 255), rgb(250, 130, 40) },
		ambient = {
			every = { 0.5, 0.9 },
			spec = {
				duration = 0.05, extent = 56, ring = 13,
				bursts = { burst(2, { rgb(255, 255, 255), rgb(150, 190, 255), rgb(255, 190, 120) }, { 0, 360 }, { 0, 4 }, { 1, 1 }, { 0.4, 0.8 }, 0, "star", "ring") },
			},
		},
	}

	-----------------------------------------------------------------------------------------------
	-- Titan Mech (Legendary, battle pass tier 75): a war machine with a scanning eye, shoulder cannons, hazard plates, a
	-- reactor that pulses and exhaust pipes that glow.
	-----------------------------------------------------------------------------------------------
	local MECH_HELM = {
		"       aaaaaaaaaa       ",
		"     aaAAAAAAAAAAaa     ",
		"    aAAAAyyyyyyAAAAa    ",
		"   aaAAAAykkkkyAAAAaa   ",
		"   aaaaaaayyyyaaaaaaa   ",
		"  yaaaaaaaaaaaaaaaaaay  ",
		"  ykkkkkkkkkkkkkkkkkky  ",
		"  ykkkkkkkkkkkkkkkkkky  ",
		"  yakkkkkkkkkkkkkkkkay  ",
		"   aaaakaakaakaakaaaa   ",
		"   aAAakaakaakaakaAAa   ",
		"    aaakaakaakaakaaa    ",
		"      dddddddddddd      ",
	}
	C.Mech = {
		pad = { x = 8, top = 8 },
		idleFrames = 4,
		palette = {
			a = ramp(92, 104, 132), -- armour
			A = ramp(150, 166, 198),
			d = ramp(48, 54, 74),
			y = ramp(252, 190, 40), -- hazard
			k = flat(18, 18, 30),
			e = flat(255, 60, 60), -- eye
			E = flat(255, 210, 190),
			c = flat(70, 230, 255), -- reactor
			C = flat(224, 255, 255),
			f = flat(255, 140, 40), -- exhaust
			F = flat(255, 230, 140),
			u = soft(80, 220, 255, 0.3),
		},
		back = function(_, ctx)
			local u, i = ctx.up, ctx.i
			local hot = i % 2 == 0
			-- exhaust pipes
			for _, x in { -2, 25 } do
				u:rect(x, 4, x + 2, 16, "d")
				u:rect(x, 7, x + 2, 7, "A")
				u:rect(x, 3, x + 2, 3, "k")
				u:rect(x, 1 - (if hot then 1 else 0), x + 2, 2, "f")
				u:set(x + 1, 2, "F")
				u:set(x + 1, 0 - (if hot then 1 else 0), "f")
			end
		end,
		front = function(_, ctx)
			local u, i = ctx.up, ctx.i
			u:recolor({ P = "a", Q = "d", A = "y", S = "d" }, 1, 14, 24, 24)
			-- chest plates and reactor
			u:rect(7, 14, 18, 22, "a")
			u:rect(7, 14, 18, 14, "A")
			for x = 7, 18 do
				u:set(x, 22, if (x // 2) % 2 == 0 then "y" else "k")
			end
			local big = i == 2 or i == 3
			disc(u, 12.5, 17.5, 3.3, function(d)
				return if d < (if big then 1.8 else 1.1) then "C" elseif d < 2.6 then "c" else "k"
			end)
			-- shoulder blocks with cannons
			u:stamp(-1, 8, {
				"  kkk                  kkk  ",
				"  AAA                  AAA  ",
				"  ada                  ada  ",
				"  ada                  ada  ",
				" aaaaa                aaaaa ",
				"aAAAAAa              aAAAAAa",
				"aAyyAAa              aAAyyAa",
				"aaaaaaa              aaaaaaa",
				"ykykyky              ykykyky",
				" aaaaa                aaaaa ",
			})
			u:stamp(2, 19, { "AAAA", "aaaa", "dkdk" })
			u:stamp(20, 19, { "AAAA", "aaaa", "kdkd" })
			u:stamp(1, 1, MECH_HELM)
			-- scanning eye
			local pos
			if ctx.anim == "idle" then
				pos = ({ 6, 11, 16, 11 })[i]
			else
				pos = 13 + i % 3
			end
			u:rect(pos - 1, 7, pos + 3, 8, "e")
			u:rect(pos, 7, pos + 1, 8, "E")
			legs(ctx, {
				Q = function(_, y)
					return if y == 3 then "y" elseif y == 1 then "d" else "a"
				end,
				B = function(_, y)
					return if y == 5 then "A" elseif y == 7 then "d" else "a"
				end,
			})
		end,
	}
	Fx.Mech = {
		dust = { rgb(150, 160, 190), rgb(255, 150, 50), rgb(90, 96, 120) },
		ambient = {
			every = { 0.45, 0.8 },
			spec = {
				duration = 0.05, extent = 56, ring = 13,
				bursts = {
					burst(2, { rgb(190, 196, 214), rgb(130, 136, 156) }, { -15, 15 }, { 8, 16 }, { 1, 3 }, { 0.5, 0.9 }, -6, "square", "top"),
					burst(2, { rgb(255, 220, 120), rgb(90, 230, 255) }, { 0, 360 }, { 10, 24 }, { 1, 1 }, { 0.2, 0.35 }, 50, "square", "ring"),
				},
			},
		},
	}
end
